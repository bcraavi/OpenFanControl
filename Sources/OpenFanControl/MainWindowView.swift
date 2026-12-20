import SwiftUI
import AppKit
import UniformTypeIdentifiers

struct MainWindowView: View {
    @ObservedObject var vm: FanMonitorViewModel
    let onHideToMenuBar: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            // Top bar matching Macs Fan Control screenshot
            topToolbar
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(Color(nsColor: .windowBackgroundColor))

            Divider()

            // Main Split View: Left = Fans + Auto-Cool Rule, Right = Temperature sensors
            HSplitView {
                leftFanPane
                    .frame(minWidth: 440, idealWidth: 485, maxWidth: .infinity)

                rightSensorPane
                    .frame(minWidth: 320, idealWidth: 350, maxWidth: .infinity)
            }

            Divider()

            // Bottom bar matching screenshot
            bottomBar
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(Color(nsColor: .windowBackgroundColor))
        }
        .frame(minWidth: 780, minHeight: 580)
        .sheet(item: $vm.editingFan) { fan in
            CustomFanControlSheet(vm: vm, fan: fan)
        }
        .sheet(isPresented: $vm.showPreferences) {
            PreferencesSheet(vm: vm)
        }
        .sheet(isPresented: $vm.showHelp) {
            HelpSheet(vm: vm)
        }
        .sheet(isPresented: $vm.showNewPresetSheet) {
            PresetNameSheet(title: "Save New Preset", initialName: "") { name in
                vm.createPreset(named: name)
            }
        }
        .sheet(isPresented: $vm.showRenamePresetSheet) {
            PresetNameSheet(title: "Rename Preset", initialName: vm.activePreset?.name ?? "") { name in
                vm.renameActivePreset(to: name)
            }
        }
    }

    // MARK: - Top Toolbar

    private var topToolbar: some View {
        HStack(spacing: 10) {
            Text("Active preset:")
                .font(.system(size: 13))
                .foregroundColor(.primary)

            Picker("", selection: Binding(
                get: { vm.activePresetID },
                set: { vm.selectPreset($0) }
            )) {
                ForEach(vm.presets) { preset in
                    Text(preset.name + (preset.id == vm.activePresetID && vm.hasUnsavedChanges ? " *" : ""))
                        .tag(preset.id)
                }
            }
            .labelsHidden()
            .frame(width: 210)

            // Preset actions menu (•••)
            Menu {
                Button(vm.canCreateMorePresets ? "Save New Preset... (\(vm.presets.count)/\(FanMonitorViewModel.maxPresetCount))" : "Preset Limit Reached (\(FanMonitorViewModel.maxPresetCount)/\(FanMonitorViewModel.maxPresetCount))") {
                    vm.showNewPresetSheet = true
                }
                .disabled(!vm.canCreateMorePresets)
                if let active = vm.activePreset, !active.isBuiltIn {
                    Button("Save Changes") { vm.saveChangesToActivePreset() }
                        .disabled(!vm.hasUnsavedChanges)
                    Button("Rename...") { vm.showRenamePresetSheet = true }
                }
                Button("Duplicate") { vm.duplicateActivePreset() }
                    .disabled(!vm.canCreateMorePresets)
                if let active = vm.activePreset, !active.isBuiltIn {
                    Divider()
                    Button("Delete Preset", role: .destructive) { vm.deleteActivePreset() }
                }
                Divider()
                Button("Export Custom Presets...") { exportPresets() }
                Button("Import Presets...") { importPresets() }
                    .disabled(!vm.canCreateMorePresets)
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.system(size: 14))
                    .foregroundColor(.secondary)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Manage custom fan presets")

            Spacer()

            // Live helper authorization badge if not yet enabled
            if !vm.isHelperAuthorized {
                Button {
                    vm.installFanControlHelper()
                } label: {
                    HStack(spacing: 5) {
                        if vm.isInstallingHelper {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "lock.open.fill")
                                .font(.system(size: 11))
                        }
                        Text("Enable Fan Control")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(Color.orange.opacity(0.16))
                    .foregroundColor(.orange)
                    .cornerRadius(10)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10)
                            .stroke(Color.orange.opacity(0.35), lineWidth: 0.75)
                    )
                }
                .buttonStyle(.plain)
                .help("One-time admin authorization to write AppleSMC fan speeds")
            }

            Text("Temperature sensors:")
                .font(.system(size: 13))
                .foregroundColor(.primary)
                .frame(width: 200, alignment: .trailing)
        }
    }

    // MARK: - Left Fan Pane

    private var leftFanPane: some View {
        VStack(spacing: 0) {
            // Table header row
            HStack(spacing: 0) {
                Text("Fan")
                    .frame(width: 155, alignment: .center)
                tableHeaderDivider
                Text("Min/Current/Max RPM")
                    .frame(width: 150, alignment: .center)
                tableHeaderDivider
                Text("Control")
                    .frame(maxWidth: .infinity, alignment: .center)
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundColor(.secondary)
            .frame(height: 26)
            .background(Color(nsColor: .controlBackgroundColor))

            Divider()

            // Fan rows with alternating striping matching screenshot
            VStack(spacing: 0) {
                ForEach(Array(vm.fans.enumerated()), id: \.element.id) { index, fan in
                    FanRowView(
                        fan: fan,
                        mode: vm.fanModes[fan.id] ?? .auto,
                        isAutoCoolOverriding: vm.settings.autoCoolRule.isEnabled && vm.isAutoCoolingActive,
                        overrideTargetRPM: vm.desiredRPM(for: fan).rpm,
                        isStriped: index % 2 == 1,
                        onSelectAuto: { vm.setFanMode(.auto, for: fan.id) },
                        onSelectCustom: { vm.editingFan = fan }
                    )
                }

                // Subtle warning banner when a manual preset (e.g. Full blast) overrides Automatic
                if vm.isManualPresetOverrideActive, let active = vm.activePreset {
                    HStack(spacing: 7) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 11.5))
                            .foregroundColor(.orange)
                        Text("Preset \"\(active.name)\" is overriding Automatic fan control.")
                            .font(.system(size: 11.5))
                            .foregroundColor(.primary)
                        Spacer()
                        Button("Switch to Automatic") {
                            vm.selectPreset(FanPreset.automatic.id)
                        }
                        .controlSize(.small)
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 7)
                    .background(Color.orange.opacity(0.12))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(Color.orange.opacity(0.32), lineWidth: 0.75)
                    )
                    .cornerRadius(8)
                    .padding(.horizontal, 14)
                    .padding(.top, 10)
                }

                // Smart Auto-Cool Rule Card (58°C -> 45°C hysteresis feature)
                autoCoolCard
                    .padding(.horizontal, 14)
                    .padding(.top, 12)

                // Lightweight live temperature history sparkline
                temperatureSparklineCard
                    .padding(.horizontal, 14)
                    .padding(.top, 10)

                Spacer()

                // Compact recent cooling activity strip if any events exist
                if let latest = vm.coolingLog.first {
                    HStack(spacing: 6) {
                        Image(systemName: latest.isActivation ? "flame.fill" : "checkmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundColor(latest.isActivation ? .orange : .green)
                        Text(latest.message)
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Spacer()
                        Text(latest.timestamp, style: .time)
                            .font(.system(size: 10).monospacedDigit())
                            .foregroundColor(.secondary.opacity(0.8))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(Color(nsColor: .controlBackgroundColor).opacity(0.7))
                    Divider()
                }
            }
            .background(Color(nsColor: .textBackgroundColor))
        }
    }

    private var autoCoolCard: some View {
        let rule = vm.settings.autoCoolRule
        let isCooling = rule.isEnabled && vm.isAutoCoolingActive
        let peak = vm.peakSensor
        let unit = vm.settings.temperatureUnit

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: isCooling ? "fanblades.fill" : (rule.isEnabled ? "thermometer.high" : "pause.circle"))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundColor(isCooling ? .blue : (rule.isEnabled ? .accentColor : .secondary))

                Text("Smart Auto-Cool Rule")
                    .font(.system(size: 12.5, weight: .semibold))

                Spacer()

                // Status pill
                Text(isCooling ? "COOLING" : (rule.isEnabled ? "STANDBY" : "OFF"))
                    .font(.system(size: 10, weight: .bold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(
                        isCooling ? Color.blue.opacity(0.18) :
                        (rule.isEnabled ? Color.green.opacity(0.15) : Color.secondary.opacity(0.15))
                    )
                    .foregroundColor(
                        isCooling ? .blue : (rule.isEnabled ? .green : .secondary)
                    )
                    .cornerRadius(6)

                Toggle("", isOn: Binding(
                    get: { vm.settings.autoCoolRule.isEnabled },
                    set: {
                        vm.settings.autoCoolRule.isEnabled = $0
                        vm.saveState()
                    }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
            }

            // Thresholds summary + quick steppers
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Start above")
                        .font(.system(size: 10.5))
                        .foregroundColor(.secondary)
                    Stepper(
                        value: Binding(
                            get: { vm.settings.autoCoolRule.triggerHighTempC },
                            set: { val in
                                vm.settings.autoCoolRule.triggerHighTempC = val
                                if vm.settings.autoCoolRule.triggerLowTempC >= val - 1 {
                                    vm.settings.autoCoolRule.triggerLowTempC = val - 2
                                }
                                vm.saveState()
                            }
                        ),
                        in: 35...95,
                        step: 1
                    ) {
                        Text(unit.formatWithUnit(rule.triggerHighTempC))
                            .font(.system(size: 13, weight: .semibold).monospacedDigit())
                            .foregroundColor(.orange)
                    }
                }

                Image(systemName: "arrow.right")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .padding(.top, 12)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Stop at/below")
                        .font(.system(size: 10.5))
                        .foregroundColor(.secondary)
                    Stepper(
                        value: Binding(
                            get: { vm.settings.autoCoolRule.triggerLowTempC },
                            set: { val in
                                vm.settings.autoCoolRule.triggerLowTempC = min(val, vm.settings.autoCoolRule.triggerHighTempC - 1)
                                vm.saveState()
                            }
                        ),
                        in: 25...90,
                        step: 1
                    ) {
                        Text(unit.formatWithUnit(rule.triggerLowTempC))
                            .font(.system(size: 13, weight: .semibold).monospacedDigit())
                            .foregroundColor(.blue)
                    }
                }

                Spacer()

                Button {
                    vm.forceAutoCoolToggle()
                } label: {
                    Text(isCooling ? "Stop Now" : "Cool Now")
                        .font(.system(size: 11.5, weight: .medium))
                }
                .controlSize(.small)
            }

            // Progress bar showing peak sensor relative to Low..High range
            if let peak = peak {
                let low = rule.triggerLowTempC
                let high = rule.triggerHighTempC
                let progress = max(0.0, min(1.0, (peak.temperatureC - (low - 10)) / max(1.0, (high + 10) - (low - 10))))

                VStack(spacing: 4) {
                    HStack {
                        Text("Peak: \(peak.name)")
                            .font(.system(size: 11))
                            .foregroundColor(.secondary)
                        Spacer()
                        Text(unit.formatWithUnit(peak.temperatureC, decimals: 1))
                            .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                            .foregroundColor(
                                peak.temperatureC > high ? .red :
                                (peak.temperatureC > low ? .orange : .green)
                            )
                    }
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            RoundedRectangle(cornerRadius: 3)
                                .fill(Color.secondary.opacity(0.16))
                            RoundedRectangle(cornerRadius: 3)
                                .fill(
                                    LinearGradient(
                                        colors: [.green, .orange, .red],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                                .frame(width: max(6, geo.size.width * progress))
                        }
                    }
                    .frame(height: 5)
                }
            }

            if !vm.isHelperAuthorized {
                HStack(spacing: 5) {
                    Image(systemName: "info.circle")
                        .font(.system(size: 10.5))
                        .foregroundColor(.orange)
                    Text("Preview mode: click \"Enable Fan Control\" above once to let this app spin your Mac's fans.")
                        .font(.system(size: 10.5))
                        .foregroundColor(.secondary)
                }
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(isCooling ? Color.blue.opacity(0.06) : Color(nsColor: .controlBackgroundColor).opacity(0.75))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(isCooling ? Color.blue.opacity(0.35) : Color.secondary.opacity(0.18), lineWidth: 1)
        )
    }

    // MARK: - Live Temperature Sparkline Card

    private var temperatureSparklineCard: some View {
        let samples = vm.tempHistory
        let rule = vm.settings.autoCoolRule
        let unit = vm.settings.temperatureUnit
        let minPlot = min(30.0, rule.triggerLowTempC - 10.0)
        let maxPlot = max(75.0, rule.triggerHighTempC + 12.0, (samples.map(\.peakC).max() ?? 0) + 4.0)
        let span = max(10.0, maxPlot - minPlot)

        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Image(systemName: "chart.xyaxis.line")
                    .font(.system(size: 11.5))
                    .foregroundColor(.secondary)
                Text("Temperature History")
                    .font(.system(size: 11.5, weight: .semibold))
                Spacer()
                HStack(spacing: 10) {
                    Label("Peak", systemImage: "circle.fill")
                        .font(.system(size: 10))
                        .foregroundColor(.orange)
                    Label("CPU Avg", systemImage: "circle.fill")
                        .font(.system(size: 10))
                        .foregroundColor(.blue)
                }
            }

            GeometryReader { geo in
                let w = geo.size.width
                let h = geo.size.height

                ZStack {
                    // Subtle baseline grid + Start/Stop threshold lines
                    let highY = h * (1.0 - CGFloat((rule.triggerHighTempC - minPlot) / span))
                    let lowY = h * (1.0 - CGFloat((rule.triggerLowTempC - minPlot) / span))

                    Path { p in
                        p.move(to: CGPoint(x: 0, y: highY))
                        p.addLine(to: CGPoint(x: w, y: highY))
                    }
                    .stroke(Color.red.opacity(0.35), style: StrokeStyle(lineWidth: 0.8, dash: [4, 3]))

                    Path { p in
                        p.move(to: CGPoint(x: 0, y: lowY))
                        p.addLine(to: CGPoint(x: w, y: lowY))
                    }
                    .stroke(Color.blue.opacity(0.30), style: StrokeStyle(lineWidth: 0.8, dash: [4, 3]))

                    // Peak temperature curve
                    if samples.count >= 2 {
                        Path { p in
                            for (i, s) in samples.enumerated() {
                                let x = w * CGFloat(i) / CGFloat(max(1, samples.count - 1))
                                let y = h * (1.0 - CGFloat((s.peakC - minPlot) / span))
                                if i == 0 { p.move(to: CGPoint(x: x, y: y)) }
                                else { p.addLine(to: CGPoint(x: x, y: y)) }
                            }
                        }
                        .stroke(Color.orange, style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))

                        // CPU average curve
                        Path { p in
                            for (i, s) in samples.enumerated() {
                                let x = w * CGFloat(i) / CGFloat(max(1, samples.count - 1))
                                let y = h * (1.0 - CGFloat((s.cpuAvgC - minPlot) / span))
                                if i == 0 { p.move(to: CGPoint(x: x, y: y)) }
                                else { p.addLine(to: CGPoint(x: x, y: y)) }
                            }
                        }
                        .stroke(Color.blue.opacity(0.85), style: StrokeStyle(lineWidth: 1.4, lineCap: .round, lineJoin: .round))
                    } else {
                        Text("Collecting samples...")
                            .font(.system(size: 10.5))
                            .foregroundColor(.secondary)
                    }
                }
            }
            .frame(height: 64)

            HStack {
                Text("Start \(unit.formatWithUnit(rule.triggerHighTempC))")
                    .font(.system(size: 9.5).monospacedDigit())
                    .foregroundColor(.red.opacity(0.8))
                Text("•")
                    .foregroundColor(.secondary.opacity(0.5))
                Text("Stop \(unit.formatWithUnit(rule.triggerLowTempC))")
                    .font(.system(size: 9.5).monospacedDigit())
                    .foregroundColor(.blue.opacity(0.8))
                Spacer()
                Text("Last ~\(max(2, samples.count * Int(vm.settings.refreshIntervalSeconds)))s")
                    .font(.system(size: 9.5).monospacedDigit())
                    .foregroundColor(.secondary)
            }
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: 10)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.65))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10)
                .stroke(Color.secondary.opacity(0.16), lineWidth: 1)
        )
    }

    // MARK: - Right Sensor Pane

    private var rightSensorPane: some View {
        let regularSensors = vm.sensors.filter { !$0.isDiskSection }
        let diskSensors = vm.sensors.filter { $0.isDiskSection }
        let unit = vm.settings.temperatureUnit
        let highThreshold = vm.settings.autoCoolRule.triggerHighTempC

        return VStack(spacing: 0) {
            // Table header row
            HStack(spacing: 0) {
                Text("Sensor")
                    .frame(maxWidth: .infinity, alignment: .center)
                tableHeaderDivider
                Text("Value \(unit.rawValue)")
                    .frame(width: 78, alignment: .center)
            }
            .font(.system(size: 12, weight: .medium))
            .foregroundColor(.secondary)
            .frame(height: 26)
            .background(Color(nsColor: .controlBackgroundColor))

            Divider()

            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(regularSensors.enumerated()), id: \.element.id) { index, sensor in
                        SensorRowView(
                            sensor: sensor,
                            unit: unit,
                            isHot: sensor.temperatureC > highThreshold,
                            isExcluded: vm.settings.autoCoolRule.excludedSensorIDs.contains(sensor.id),
                            isStriped: index % 2 == 1
                        )
                    }

                    if !diskSensors.isEmpty {
                        // Disk Drives section header matching screenshot
                        HStack {
                            Text("Disk Drives:")
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundColor(.secondary)
                            Spacer()
                        }
                        .padding(.horizontal, 34)
                        .frame(height: 22)
                        .background(Color(nsColor: .textBackgroundColor))

                        ForEach(Array(diskSensors.enumerated()), id: \.element.id) { index, sensor in
                            SensorRowView(
                                sensor: sensor,
                                unit: unit,
                                isHot: sensor.temperatureC > highThreshold,
                                isExcluded: vm.settings.autoCoolRule.excludedSensorIDs.contains(sensor.id),
                                isStriped: index % 2 == 0
                            )
                        }
                    }
                }
            }
            .background(Color(nsColor: .textBackgroundColor))
        }
    }

    // MARK: - Bottom Bar

    private var bottomBar: some View {
        HStack(spacing: 10) {
            Text(vm.isHelperAuthorized ? "SMC write: Enabled" : "SMC write: Read-only")
                .font(.system(size: 11))
                .foregroundColor(vm.isHelperAuthorized ? .green : .secondary)

            if let hottest = vm.peakSensor {
                Text("•  Max: \(vm.settings.temperatureUnit.formatWithUnit(hottest.temperatureC)) (\(hottest.name))")
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }

            Spacer()

            Button("Hide to menu bar") {
                onHideToMenuBar()
            }
            .controlSize(.regular)

            Button("Preferences...") {
                vm.showPreferences = true
            }
            .controlSize(.regular)

            Button {
                vm.showHelp = true
            } label: {
                Text("?")
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 22, height: 22)
            }
            .buttonStyle(.bordered)
            .clipShape(Circle())
            .help("Help & Keyboard Shortcuts")
        }
    }

    private var tableHeaderDivider: some View {
        Rectangle()
            .fill(Color.secondary.opacity(0.25))
            .frame(width: 1, height: 14)
    }

    // MARK: - Export / Import Presets

    private func exportPresets() {
        guard let data = vm.exportPresetsJSON() else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = "OpenFanControl-Presets.json"
        if panel.runModal() == .OK, let url = panel.url {
            try? data.write(to: url)
        }
    }

    private func importPresets() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url, let data = try? Data(contentsOf: url) {
            vm.importPresetsJSON(data)
        }
    }
}

// MARK: - Fan Row

private struct SpinningFanIcon: NSViewRepresentable {
    let rpm: Double

    func makeNSView(context: Context) -> NSView {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 34, height: 34))
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.82).cgColor
        container.layer?.cornerRadius = 6
        container.layer?.masksToBounds = true

        let imageView = NSImageView(frame: NSRect(x: 5, y: 5, width: 24, height: 24))
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.wantsLayer = true
        imageView.layer?.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        imageView.layer?.position = CGPoint(x: 17, y: 17)
        if let sym = NSImage(systemSymbolName: "fanblades.fill", accessibilityDescription: "Fan") {
            let cfg = NSImage.SymbolConfiguration(pointSize: 20, weight: .regular)
                .applying(.init(paletteColors: [.white]))
            imageView.image = sym.withSymbolConfiguration(cfg)
        }
        container.addSubview(imageView)
        context.coordinator.imageView = imageView
        return container
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        guard let imageView = context.coordinator.imageView,
              let layer = imageView.layer else { return }

        // Ensure anchorPoint and position stay locked to center
        layer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        layer.position = CGPoint(x: 17, y: 17)
        layer.opacity = rpm > 0 ? 1.0 : 0.72

        let shouldSpin = rpm > 50
        let animKey = "openfancontrol.spin"
        let isAnimating = layer.animation(forKey: animKey) != nil

        if shouldSpin {
            let targetDuration = max(0.35, min(2.2, 3600.0 / max(100.0, rpm)))
            if !isAnimating || abs(context.coordinator.currentDuration - targetDuration) > 0.25 {
                context.coordinator.currentDuration = targetDuration
                let anim = CABasicAnimation(keyPath: "transform.rotation.z")
                anim.fromValue = 0
                anim.toValue = -Double.pi * 2.0
                anim.duration = targetDuration
                anim.repeatCount = .infinity
                anim.isRemovedOnCompletion = false
                layer.add(anim, forKey: animKey)
            }
        } else if isAnimating {
            layer.removeAnimation(forKey: animKey)
            context.coordinator.currentDuration = 0
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        var imageView: NSImageView?
        var currentDuration: Double = 0
    }
}

private struct FanRowView: View {
    let fan: FanInfo
    let mode: FanControlMode
    let isAutoCoolOverriding: Bool
    let overrideTargetRPM: Int
    let isStriped: Bool
    let onSelectAuto: () -> Void
    let onSelectCustom: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            // Fan icon + name (Core Animation centered spinner — never slides or clips)
            HStack(spacing: 12) {
                SpinningFanIcon(rpm: fan.currentRPM)
                    .frame(width: 34, height: 34)

                Text(fan.name)
                    .font(.system(size: 13))
                    .foregroundColor(.primary)
                Spacer()
            }
            .padding(.leading, 14)
            .frame(width: 155)

            // Min / Current / Max RPM
            HStack(spacing: 4) {
                Text("\(Int(fan.minRPM))")
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundColor(.secondary)
                Text("—")
                    .foregroundColor(.secondary.opacity(0.6))
                Text("\(Int(fan.currentRPM.rounded()))")
                    .font(.system(size: 12.5, weight: .bold).monospacedDigit())
                    .foregroundColor(fan.currentRPM > 0 ? .blue : .orange)
                Text("—")
                    .foregroundColor(.secondary.opacity(0.6))
                Text("\(Int(fan.maxRPM))")
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundColor(.secondary)
            }
            .frame(width: 150)

            // Segmented Auto / Custom... buttons
            HStack(spacing: 0) {
                Button(action: onSelectAuto) {
                    Text("Auto")
                        .font(.system(size: 12, weight: mode.isAuto && !isAutoCoolOverriding ? .medium : .regular))
                        .frame(maxWidth: .infinity)
                        .frame(height: 23)
                        .background(
                            mode.isAuto && !isAutoCoolOverriding
                            ? Color(nsColor: .selectedControlColor).opacity(0.28)
                            : Color(nsColor: .controlBackgroundColor)
                        )
                }
                .buttonStyle(.plain)

                Rectangle()
                    .fill(Color.secondary.opacity(0.3))
                    .frame(width: 1, height: 23)

                Button(action: onSelectCustom) {
                    Text(isAutoCoolOverriding ? "Auto-Cool \(overrideTargetRPM)" : (mode.isAuto ? "Custom..." : mode.shortLabel))
                        .font(.system(size: 12, weight: (!mode.isAuto || isAutoCoolOverriding) ? .medium : .regular))
                        .foregroundColor(isAutoCoolOverriding ? .blue : .primary)
                        .frame(maxWidth: .infinity)
                        .frame(height: 23)
                        .background(
                            isAutoCoolOverriding
                            ? Color.blue.opacity(0.14)
                            : (!mode.isAuto ? Color.accentColor.opacity(0.16) : Color(nsColor: .controlBackgroundColor))
                        )
                }
                .buttonStyle(.plain)
            }
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .stroke(Color.secondary.opacity(0.3), lineWidth: 0.75)
            )
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity)
        }
        .frame(height: 46)
        .background(isStriped ? Color(nsColor: .alternatingContentBackgroundColors[1]) : Color(nsColor: .textBackgroundColor))
    }
}

// MARK: - Sensor Row

private struct SensorRowView: View {
    let sensor: SensorInfo
    let unit: TemperatureUnit
    let isHot: Bool
    let isExcluded: Bool
    let isStriped: Bool

    private var iconColor: Color {
        switch sensor.category {
        case .airport: return .cyan
        case .battery: return .green
        case .cpu: return Color(red: 0.25, green: 0.62, blue: 0.25)
        case .gpu: return Color(red: 0.20, green: 0.56, blue: 0.30)
        case .power: return .yellow
        case .trackpad: return .secondary
        case .disk: return Color(red: 0.22, green: 0.58, blue: 0.28)
        case .other: return .blue
        }
    }

    var body: some View {
        HStack(spacing: 8) {
            Group {
                if sensor.category == .battery || sensor.category == .trackpad {
                    Color.clear
                        .frame(width: 18, height: 18)
                } else {
                    Image(systemName: sensor.category.symbolName)
                        .font(.system(size: 12.5))
                        .foregroundColor(iconColor)
                        .frame(width: 18, height: 18)
                }
            }

            Text(sensor.name)
                .font(.system(size: 12.5))
                .foregroundColor(isExcluded ? .secondary : .primary)
                .lineLimit(1)

            if isExcluded {
                Image(systemName: "bell.slash")
                    .font(.system(size: 9))
                    .foregroundColor(.secondary.opacity(0.6))
                    .help("Excluded from Auto-Cool trigger")
            }

            Spacer()

            Text(unit.format(sensor.temperatureC))
                .font(.system(size: 12.5, weight: isHot ? .bold : .regular).monospacedDigit())
                .foregroundColor(isHot ? .red : .primary)
                .frame(width: 58, alignment: .trailing)
                .padding(.trailing, 14)
        }
        .padding(.leading, 10)
        .frame(height: 23)
        .background(
            isHot
            ? Color.red.opacity(0.08)
            : (isStriped ? Color(nsColor: .alternatingContentBackgroundColors[1]) : Color(nsColor: .textBackgroundColor))
        )
    }
}
