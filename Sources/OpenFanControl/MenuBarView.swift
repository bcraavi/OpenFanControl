import SwiftUI

struct MenuBarView: View {
    @ObservedObject var vm: FanMonitorViewModel
    let onShowMainWindow: () -> Void
    let onQuit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Header
            HStack {
                Image(systemName: vm.isAutoCoolingActive ? "fanblades.fill" : "fanblades")
                    .foregroundColor(vm.isAutoCoolingActive ? .blue : .secondary)
                Text("Open Fan Control")
                    .font(.system(size: 13, weight: .semibold))
                Spacer()
                Text(vm.isAutoCoolingActive ? "COOLING" : "STANDBY")
                    .font(.system(size: 9.5, weight: .bold))
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(vm.isAutoCoolingActive ? Color.blue.opacity(0.18) : Color.green.opacity(0.15))
                    .foregroundColor(vm.isAutoCoolingActive ? .blue : .green)
                    .cornerRadius(5)
            }

            Divider()

            // Quick stats
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("CPU Avg")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                    Text(vm.settings.temperatureUnit.formatWithUnit(vm.cpuAverageC))
                        .font(.system(size: 14, weight: .semibold).monospacedDigit())
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("GPU Avg")
                        .font(.caption2)
                        .foregroundColor(.secondary)
                    Text(vm.settings.temperatureUnit.formatWithUnit(vm.gpuAverageC))
                        .font(.system(size: 14, weight: .semibold).monospacedDigit())
                }
                if let peak = vm.peakSensor {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Peak")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                        Text(vm.settings.temperatureUnit.formatWithUnit(peak.temperatureC))
                            .font(.system(size: 14, weight: .semibold).monospacedDigit())
                            .foregroundColor(peak.temperatureC > vm.settings.autoCoolRule.triggerHighTempC ? .red : .primary)
                    }
                }
                Spacer()
            }

            // Fans quick list
            VStack(spacing: 4) {
                ForEach(vm.fans) { fan in
                    HStack {
                        Text(fan.name)
                            .font(.system(size: 12))
                        Spacer()
                        Text("\(Int(fan.currentRPM.rounded())) RPM")
                            .font(.system(size: 12, weight: .medium).monospacedDigit())
                            .foregroundColor(fan.currentRPM > 0 ? .blue : .secondary)
                    }
                }
            }

            Divider()

            // Auto-Cool Rule Toggle
            Toggle(isOn: Binding(
                get: { vm.settings.autoCoolRule.isEnabled },
                set: {
                    vm.settings.autoCoolRule.isEnabled = $0
                    vm.saveState()
                }
            )) {
                Text("Auto-Cool (\(vm.settings.temperatureUnit.format(vm.settings.autoCoolRule.triggerHighTempC))° → \(vm.settings.temperatureUnit.format(vm.settings.autoCoolRule.triggerLowTempC))°)")
                    .font(.system(size: 12))
            }
            .toggleStyle(.switch)
            .controlSize(.mini)

            // Quick Preset Picker
            Picker("Preset", selection: Binding(
                get: { vm.activePresetID },
                set: { vm.selectPreset($0) }
            )) {
                ForEach(vm.presets) { preset in
                    Text(preset.name).tag(preset.id)
                }
            }
            .controlSize(.small)

            Divider()

            HStack {
                Button("Show Window") {
                    onShowMainWindow()
                }
                .controlSize(.small)

                Button(vm.isAutoCoolingActive ? "Stop Cool" : "Cool Now") {
                    vm.forceAutoCoolToggle()
                }
                .controlSize(.small)

                Spacer()

                Button("Quit") {
                    onQuit()
                }
                .controlSize(.small)
            }
        }
        .padding(12)
        .frame(width: 280)
    }
}
