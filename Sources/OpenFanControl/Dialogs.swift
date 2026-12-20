import SwiftUI

// MARK: - Custom Fan Control Sheet (Constant RPM or Sensor-based)

struct CustomFanControlSheet: View {
    @ObservedObject var vm: FanMonitorViewModel
    let fan: FanInfo
    @Environment(\.dismiss) private var dismiss

    @State private var controlKind: Int = 0  // 0 = Constant, 1 = Sensor-based
    @State private var constantRPM: Double = 3000
    @State private var selectedSensorID: String = "CALC:CPU_AVG"
    @State private var minTempC: Double = 45
    @State private var maxTempC: Double = 75

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Fan control for '\(fan.name)'")
                .font(.headline)

            Picker("", selection: $controlKind) {
                Text("Constant RPM value").tag(0)
                Text("Sensor-based value").tag(1)
            }
            .pickerStyle(.radioGroup)

            if controlKind == 0 {
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("Target speed:")
                        Spacer()
                        Text("\(Int(constantRPM.rounded())) RPM")
                            .font(.system(.body, design: .monospaced).weight(.semibold))
                    }
                    Slider(value: $constantRPM, in: fan.minRPM...fan.maxRPM, step: 50)
                    HStack {
                        Text("Min: \(Int(fan.minRPM)) RPM")
                            .font(.caption)
                            .foregroundColor(.secondary)
                        Spacer()
                        Text("Max: \(Int(fan.maxRPM)) RPM")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
                .padding(.leading, 20)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    Picker("Sensor:", selection: $selectedSensorID) {
                        Text("Hottest Sensor (Any)").tag("CALC:MAX")
                        ForEach(vm.sensors) { s in
                            Text("\(s.name) (\(vm.settings.temperatureUnit.formatWithUnit(s.temperatureC)))")
                                .tag(s.id)
                        }
                    }

                    HStack {
                        Text("Temperature fan speed starts to increase from:")
                        Spacer()
                        Stepper("\(vm.settings.temperatureUnit.formatWithUnit(minTempC))", value: $minTempC, in: 25...90, step: 1)
                    }

                    HStack {
                        Text("Maximum temperature (100% fan speed):")
                        Spacer()
                        Stepper("\(vm.settings.temperatureUnit.formatWithUnit(maxTempC))", value: $maxTempC, in: max(30, minTempC + 1)...105, step: 1)
                    }
                }
                .padding(.leading, 20)
            }

            Divider()

            HStack {
                Button("Reset to Auto") {
                    vm.setFanMode(.auto, for: fan.id)
                    dismiss()
                }
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("OK") {
                    if controlKind == 0 {
                        vm.setFanMode(.constant(rpm: Int(constantRPM.rounded())), for: fan.id)
                    } else {
                        vm.setFanMode(.sensorBased(sensorID: selectedSensorID, minTempC: minTempC, maxTempC: max(minTempC + 1, maxTempC)), for: fan.id)
                    }
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 460)
        .onAppear {
            let current = vm.fanModes[fan.id] ?? .auto
            switch current {
            case .auto:
                constantRPM = (fan.minRPM + fan.maxRPM) / 2.0
                controlKind = 0
            case .constant(let rpm):
                constantRPM = Double(rpm)
                controlKind = 0
            case .sensorBased(let sensorID, let minT, let maxT):
                selectedSensorID = sensorID
                minTempC = minT
                maxTempC = maxT
                controlKind = 1
            }
        }
    }
}

// MARK: - Preset Name Sheet

struct PresetNameSheet: View {
    let title: String
    let initialName: String
    let onSave: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var name: String = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title)
                .font(.headline)
            TextField("Preset name (e.g., Video Editing, Silent Night)", text: $name)
                .textFieldStyle(.roundedBorder)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Save") {
                    onSave(name)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 360)
        .onAppear { name = initialName }
    }
}

// MARK: - Preferences Sheet (Full Pro Config)

struct PreferencesSheet: View {
    @ObservedObject var vm: FanMonitorViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            TabView {
                generalTab
                    .tabItem { Label("General", systemImage: "gearshape") }

                autoCoolTab
                    .tabItem { Label("Auto-Cool", systemImage: "thermometer.high") }

                presetsTab
                    .tabItem { Label("Presets", systemImage: "slider.horizontal.3") }

                sensorsExclusionTab
                    .tabItem { Label("Sensors", systemImage: "sensor.tag.radiowaves.forward") }

                menuBarTab
                    .tabItem { Label("Menu Bar", systemImage: "menubar.rectangle") }

                activityLogTab
                    .tabItem { Label("Log", systemImage: "list.bullet.rectangle") }
            }
            .padding(16)

            Divider()

            HStack {
                Spacer()
                Button("Done") {
                    vm.saveState()
                    vm.startTimer()
                    dismiss()
                    NSApp.keyWindow?.close()
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .frame(width: 560, height: 430)
    }

    private var generalTab: some View {
        Form {
            Picker("Temperature unit:", selection: $vm.settings.temperatureUnit) {
                ForEach(TemperatureUnit.allCases) { unit in
                    Text(unit == .celsius ? "Celsius (°C)" : "Fahrenheit (°F)").tag(unit)
                }
            }
            .pickerStyle(.segmented)

            Slider(value: $vm.settings.refreshIntervalSeconds, in: 1...5, step: 0.5) {
                Text("Refresh interval: \(String(format: "%.1f", vm.settings.refreshIntervalSeconds)) s")
            }

            Toggle("Restore automatic fan control when quitting", isOn: $vm.settings.restoreAutoOnQuit)

            Toggle("Launch automatically at login", isOn: Binding(
                get: { vm.settings.startAtLogin },
                set: { vm.updateStartAtLogin($0) }
            ))

            Section("Hardware Control Helper") {
                HStack {
                    Image(systemName: vm.isHelperAuthorized ? "checkmark.shield.fill" : "exclamationmark.shield.fill")
                        .foregroundColor(vm.isHelperAuthorized ? .green : .orange)
                    Text(vm.isHelperAuthorized ? "Installed & Authorized (live SMC writes active)" : "Not installed (read-only monitoring)")
                    Spacer()
                    if !vm.isHelperAuthorized {
                        Button("Enable Fan Control...") {
                            vm.installFanControlHelper()
                        }
                    }
                }
                if let err = vm.helperInstallError {
                    Text(err)
                        .font(.caption)
                        .foregroundColor(.red)
                }
            }

            Section("Updates") {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Open Fan Control \(UpdateService.shared.currentVersion)")
                            .font(.subheadline.weight(.medium))
                        Text("Checks GitHub Releases directly for the latest DMG.")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    Button("Update to Latest Version...") {
                        UpdateService.shared.checkForUpdates {
                            vm.restoreAllAutoForQuit()
                        }
                    }
                }
            }
        }
        .compatibleGroupedForm()
    }

    private var autoCoolTab: some View {
        Form {
            Toggle("Enable Smart Auto-Cool Rule", isOn: $vm.settings.autoCoolRule.isEnabled)

            Stepper(value: $vm.settings.autoCoolRule.triggerHighTempC, in: 35...95, step: 1) {
                HStack {
                    Text("Start cooling when ANY sensor exceeds:")
                    Spacer()
                    Text(vm.settings.temperatureUnit.formatWithUnit(vm.settings.autoCoolRule.triggerHighTempC))
                        .bold()
                        .foregroundColor(.orange)
                }
            }

            Stepper(value: $vm.settings.autoCoolRule.triggerLowTempC, in: 25...90, step: 1) {
                HStack {
                    Text("Stop cooling when ALL sensors drop ≤:")
                    Spacer()
                    Text(vm.settings.temperatureUnit.formatWithUnit(vm.settings.autoCoolRule.triggerLowTempC))
                        .bold()
                        .foregroundColor(.blue)
                }
            }

            Picker("Cooling fan mode:", selection: $vm.settings.autoCoolRule.targetMode) {
                ForEach(AutoCoolTargetMode.allCases) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }

            if vm.settings.autoCoolRule.targetMode == .fixedPercent {
                Slider(value: $vm.settings.autoCoolRule.fixedSpeedPercent, in: 25...100, step: 5) {
                    Text("Fixed fan speed: \(Int(vm.settings.autoCoolRule.fixedSpeedPercent))%")
                }
            }

            Stepper(value: $vm.settings.autoCoolRule.minHoldSeconds, in: 0...60, step: 5) {
                HStack {
                    Text("Minimum hold duration:")
                    Spacer()
                    Text("\(Int(vm.settings.autoCoolRule.minHoldSeconds)) s")
                }
            }

            Toggle("Send macOS notification when cooling starts/stops", isOn: $vm.settings.autoCoolRule.notifyOnStateChange)
        }
        .compatibleGroupedForm()
    }

    private var presetsTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Saved Presets (\(vm.presets.count) / \(FanMonitorViewModel.maxPresetCount))")
                    .font(.subheadline.weight(.medium))
                Spacer()
                Button {
                    vm.showNewPresetSheet = true
                } label: {
                    Label("New Preset", systemImage: "plus")
                }
                .controlSize(.small)
                .disabled(!vm.canCreateMorePresets)
            }

            if !vm.canCreateMorePresets {
                Text("Maximum of \(FanMonitorViewModel.maxPresetCount) presets reached. Delete a custom preset to add another.")
                    .font(.caption)
                    .foregroundColor(.orange)
            }

            List(vm.presets) { preset in
                HStack(spacing: 10) {
                    Image(systemName: preset.id == vm.activePresetID ? "checkmark.circle.fill" : "circle")
                        .foregroundColor(preset.id == vm.activePresetID ? .accentColor : .secondary.opacity(0.5))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(preset.name)
                            .font(.system(size: 12.5, weight: preset.id == vm.activePresetID ? .semibold : .regular))
                        Text(preset.isBuiltIn ? "Built-in" : presetSummary(preset))
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    if preset.id != vm.activePresetID {
                        Button("Use") {
                            vm.selectPreset(preset.id)
                        }
                        .controlSize(.mini)
                    }
                    if !preset.isBuiltIn {
                        Button("Rename") {
                            vm.selectPreset(preset.id)
                            vm.showRenamePresetSheet = true
                        }
                        .controlSize(.mini)

                        Button(role: .destructive) {
                            vm.deletePreset(preset.id)
                        } label: {
                            Image(systemName: "trash")
                        }
                        .controlSize(.mini)
                    }
                }
                .padding(.vertical, 2)
            }
            .listStyle(.inset(alternatesRowBackgrounds: true))

            Text("Tip: Adjust any fan's Auto / Custom... curve in the main window, then click \"New Preset\" or \"Save Changes\" in the ••• menu to customize it.")
                .font(.caption2)
                .foregroundColor(.secondary)
        }
    }

    private func presetSummary(_ preset: FanPreset) -> String {
        if preset.fanModes.isEmpty { return "Automatic" }
        return preset.fanModes.sorted(by: { $0.key < $1.key })
            .map { "Fan \($0.key + 1): \($0.value.shortLabel)" }
            .joined(separator: "  •  ")
    }

    private var sensorsExclusionTab: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Uncheck any sensor you want excluded from triggering the Smart Auto-Cool Rule:")
                .font(.caption)
                .foregroundColor(.secondary)

            List(vm.sensors) { sensor in
                HStack {
                    Toggle(isOn: Binding(
                        get: { !vm.settings.autoCoolRule.excludedSensorIDs.contains(sensor.id) },
                        set: { _ in vm.toggleSensorExcludedFromAutoCool(sensor.id) }
                    )) {
                        Text(sensor.name)
                    }
                    Spacer()
                    Text(vm.settings.temperatureUnit.formatWithUnit(sensor.temperatureC, decimals: 1))
                        .font(.body.monospacedDigit())
                        .foregroundColor(.secondary)
                }
            }
            .listStyle(.inset(alternatesRowBackgrounds: true))
        }
    }

    private var menuBarTab: some View {
        Form {
            Toggle("Show temperature in menu bar", isOn: $vm.settings.menuBar.showTemperature)
            Toggle("Show fan RPM in menu bar", isOn: $vm.settings.menuBar.showFanRPM)

            Picker("Tracked temperature sensor:", selection: $vm.settings.menuBar.trackedSensorID) {
                Text("Hottest Sensor (Peak)").tag("CALC:MAX")
                ForEach(vm.sensors) { sensor in
                    Text(sensor.name).tag(sensor.id)
                }
            }

            Text("Preview:  \(vm.menuBarLabel)")
                .font(.system(.body, design: .monospaced))
                .foregroundColor(.secondary)
        }
        .compatibleGroupedForm()
    }

    private var activityLogTab: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Auto-Cool Event History")
                    .font(.subheadline.weight(.medium))
                Spacer()
                Button("Clear Log") { vm.clearCoolingLog() }
                    .disabled(vm.coolingLog.isEmpty)
            }

            if vm.coolingLog.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "fanblades")
                        .font(.system(size: 32))
                        .foregroundColor(.secondary.opacity(0.6))
                    Text("No cooling events yet")
                        .font(.headline)
                    Text("Events appear here whenever Smart Auto-Cool activates or completes.")
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(vm.coolingLog) { event in
                    HStack(spacing: 8) {
                        Image(systemName: event.isActivation ? "flame.fill" : "checkmark.circle.fill")
                            .foregroundColor(event.isActivation ? .orange : .green)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(event.message)
                                .font(.system(size: 12))
                            Text(event.timestamp.formatted(date: .abbreviated, time: .standard))
                                .font(.system(size: 10))
                                .foregroundColor(.secondary)
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Help Sheet

private extension View {
    @ViewBuilder
    func compatibleGroupedForm() -> some View {
        if #available(macOS 13.0, *) {
            self.formStyle(.grouped)
        } else {
            self.padding(12)
        }
    }
}

struct HelpSheet: View {
    @ObservedObject var vm: FanMonitorViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Image(systemName: "fanblades.fill")
                    .font(.system(size: 28))
                    .foregroundColor(.accentColor)
                VStack(alignment: .leading) {
                    Text("Open Fan Control")
                        .font(.title3.bold())
                    Text("Model: \(vm.smc.modelIdentifier)  •  SSD: \(vm.smc.ssdDisplayName)")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Label("Smart Hysteresis Auto-Cool (65°C → 48°C)", systemImage: "thermometer.high")
                    .font(.subheadline.bold())
                Text("Whenever ANY monitored sensor exceeds the Start threshold (default 65°C), fans ramp up smoothly (default Smart ramp) until ALL monitored sensors fall at or below the Stop threshold (default 48°C), then return to automatic control (0 RPM when cool on Apple Silicon).")
                    .font(.caption)
                    .foregroundColor(.secondary)

                Label("Custom Presets (Up to 10 Total)", systemImage: "slider.horizontal.3")
                    .font(.subheadline.bold())
                    .padding(.top, 4)
                Text("Create, edit, rename, duplicate, export, and import up to 10 total presets using the Active preset dropdown, the ••• menu, or Preferences → Presets.")
                    .font(.caption)
                    .foregroundColor(.secondary)

                Label("AppleSMC Privileges", systemImage: "lock.shield")
                    .font(.subheadline.bold())
                    .padding(.top, 4)
                Text("Reading temperatures and fan RPM works without root. To actively write fan speeds on Apple Silicon, click \"Enable Fan Control\" once to authorize the bundled smc-helper binary. Automatic control is restored when you quit.")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            Spacer()

            HStack {
                Spacer()
                Button("Close") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 460, height: 340)
    }
}
