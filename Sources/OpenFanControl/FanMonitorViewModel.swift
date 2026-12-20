import Foundation
import Combine
import SwiftUI
import UserNotifications
import ServiceManagement

@MainActor
final class FanMonitorViewModel: ObservableObject {
    // Hardware services
    let smc = SMCService()
    let fanController = FanControlService()

    // Live telemetry
    @Published var fans: [FanInfo] = []
    @Published var sensors: [SensorInfo] = []
    @Published var peakSensor: SensorInfo?
    @Published var cpuAverageC: Double = 0
    @Published var gpuAverageC: Double = 0
    @Published var tempHistory: [TempSample] = []
    @Published var lastUpdated: Date = Date()

    static let maxPresetCount = 10

    // Presets & control modes
    @Published var presets: [FanPreset] = []
    @Published var activePresetID: UUID = FanPreset.automatic.id
    @Published var fanModes: [Int: FanControlMode] = [:]  // Active mode per fan
    @Published var hasUnsavedChanges: Bool = false

    // Smart Auto-Cool Hysteresis state (50°C -> 40°C)
    @Published var isAutoCoolingActive: Bool = false
    @Published var autoCoolTriggerSensorName: String?
    @Published var autoCoolTriggerPeakC: Double = 0
    @Published var autoCoolLastTransition: Date?
    @Published var coolingLog: [CoolingEvent] = []

    // Settings & authorization state
    @Published var settings: AppSettings = AppSettings()
    @Published var isHelperAuthorized: Bool = false
    @Published var helperInstallError: String?
    @Published var isInstallingHelper: Bool = false

    // Navigation / sheets
    @Published var editingFan: FanInfo?
    @Published var showPreferences: Bool = false
    @Published var showHelp: Bool = false
    @Published var showNewPresetSheet: Bool = false
    @Published var showRenamePresetSheet: Bool = false

    private var timer: Timer?
    private var lastWrittenRPMs: [Int: Int] = [:]
    private var lastWrittenAuto: Set<Int> = []

    private let settingsKey = "OpenFanControl.Settings.v1"
    private let presetsKey = "OpenFanControl.Presets.v1"
    private let activePresetKey = "OpenFanControl.ActivePresetID.v1"
    private let logKey = "OpenFanControl.CoolingLog.v1"

    var appTitle: String {
        "Open Fan Control 1.2.1 (\(smc.modelIdentifier))"
    }

    var activePreset: FanPreset? {
        presets.first { $0.id == activePresetID }
    }

    var menuBarLabel: String {
        var parts: [String] = []
        if settings.menuBar.showTemperature {
            let temp = trackedMenuBarTemperatureC()
            parts.append(settings.temperatureUnit.formatWithUnit(temp))
        }
        if settings.menuBar.showFanRPM {
            let rpm = Int((fans.map { $0.currentRPM }.max() ?? 0).rounded())
            parts.append("\(rpm) rpm")
        }
        return parts.isEmpty ? "Fans" : parts.joined(separator: "  ")
    }

    init() {
        loadState()
        isHelperAuthorized = fanController.isAuthorized
        requestNotificationPermissionIfNeeded()
        pollHardware()
        startTimer()
    }

    // MARK: - Polling Loop

    func startTimer() {
        timer?.invalidate()
        let interval = max(1.0, settings.refreshIntervalSeconds)
        let t = Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.pollHardware()
            }
        }
        t.tolerance = min(0.5, interval * 0.15)
        timer = t
    }

    func pollHardware() {
        let newFans = smc.readFans()
        let newSensors = smc.readSensors()

        self.fans = newFans
        self.sensors = newSensors
        self.lastUpdated = Date()

        self.cpuAverageC = newSensors.first(where: { $0.id == "CALC:CPU_AVG" })?.temperatureC ?? 0
        self.gpuAverageC = newSensors.first(where: { $0.id == "CALC:GPU_AVG" })?.temperatureC ?? 0

        let monitored = newSensors.filter { !settings.autoCoolRule.excludedSensorIDs.contains($0.id) }
        self.peakSensor = monitored.max(by: { $0.temperatureC < $1.temperatureC })

        if let peak = self.peakSensor {
            tempHistory.append(TempSample(peakC: peak.temperatureC, cpuAvgC: self.cpuAverageC))
            if tempHistory.count > 60 {
                tempHistory.removeFirst(tempHistory.count - 60)
            }
        }

        evaluateAutoCoolHysteresis(monitoredSensors: monitored)
        applyCurrentFanTargets()
    }

    // MARK: - Smart Hysteresis Auto-Cool Engine (> 50°C → cool to ≤ 40°C → stop)

    private func evaluateAutoCoolHysteresis(monitoredSensors: [SensorInfo]) {
        let rule = settings.autoCoolRule
        guard rule.isEnabled else {
            if isAutoCoolingActive {
                isAutoCoolingActive = false
                autoCoolTriggerSensorName = nil
                autoCoolLastTransition = Date()
                appendLog("Auto-Cool disabled — returned to normal control.", sensor: nil, tempC: nil, isActivation: false)
            }
            return
        }

        guard let hottest = monitoredSensors.max(by: { $0.temperatureC < $1.temperatureC }) else { return }
        let now = Date()
        let high = rule.triggerHighTempC
        let low = min(rule.triggerLowTempC, high - 1.0) // Guarantee hysteresis gap

        if !isAutoCoolingActive {
            if hottest.temperatureC > high {
                isAutoCoolingActive = true
                autoCoolTriggerSensorName = hottest.name
                autoCoolTriggerPeakC = hottest.temperatureC
                autoCoolLastTransition = now
                let msg = "Cooling started: \(hottest.name) reached \(settings.temperatureUnit.formatWithUnit(hottest.temperatureC, decimals: 1)) (> \(settings.temperatureUnit.formatWithUnit(high)))"
                appendLog(msg, sensor: hottest.name, tempC: hottest.temperatureC, isActivation: true)
                if rule.notifyOnStateChange {
                    sendNotification(title: "❄️ Auto-Cool Active", body: msg)
                }
            }
        } else {
            if hottest.temperatureC > autoCoolTriggerPeakC {
                autoCoolTriggerPeakC = hottest.temperatureC
                autoCoolTriggerSensorName = hottest.name
            }
            let elapsed = now.timeIntervalSince(autoCoolLastTransition ?? .distantPast)
            let allCool = monitoredSensors.allSatisfy { $0.temperatureC <= low }
            if allCool && elapsed >= rule.minHoldSeconds {
                isAutoCoolingActive = false
                autoCoolLastTransition = now
                let msg = "Cooling stopped: all sensors ≤ \(settings.temperatureUnit.formatWithUnit(low)). Returned to Auto."
                appendLog(msg, sensor: hottest.name, tempC: hottest.temperatureC, isActivation: false)
                if rule.notifyOnStateChange {
                    sendNotification(title: "✅ Auto-Cool Complete", body: msg)
                }
                autoCoolTriggerSensorName = nil
                autoCoolTriggerPeakC = 0
                // Clear cached writes so auto command definitely fires
                lastWrittenRPMs.removeAll()
                lastWrittenAuto.removeAll()
            }
        }
    }

    // MARK: - Applying Fan Speeds

    func desiredRPM(for fan: FanInfo) -> (isAuto: Bool, rpm: Int) {
        // Priority 1: Hysteresis Auto-Cool override when active
        if settings.autoCoolRule.isEnabled && isAutoCoolingActive {
            let rule = settings.autoCoolRule
            let peak = peakSensor?.temperatureC ?? rule.triggerHighTempC
            switch rule.targetMode {
            case .fullBlast:
                return (false, Int(fan.maxRPM.rounded()))
            case .fixedPercent:
                let pct = max(0.0, min(1.0, rule.fixedSpeedPercent / 100.0))
                let target = fan.minRPM + (fan.maxRPM - fan.minRPM) * pct
                return (false, Int(target.rounded()))
            case .smartRamp:
                let span = max(1.0, rule.triggerHighTempC - rule.triggerLowTempC)
                let progress = max(0.25, min(1.0, (peak - rule.triggerLowTempC) / span))
                let target = fan.minRPM + (fan.maxRPM - fan.minRPM) * progress
                return (false, Int(target.rounded()))
            }
        }

        // Priority 2: Active fan control mode (preset or manual override)
        let mode = fanModes[fan.id] ?? .auto
        switch mode {
        case .auto:
            return (true, 0)
        case .constant(let rpm):
            let clamped = max(Int(fan.minRPM), min(Int(fan.maxRPM), rpm))
            return (false, clamped)
        case .sensorBased(let sensorID, let minT, let maxT):
            let temp = sensorValue(for: sensorID)
            let range = max(1.0, maxT - minT)
            let fraction = max(0.0, min(1.0, (temp - minT) / range))
            let target = fan.minRPM + (fan.maxRPM - fan.minRPM) * fraction
            return (false, Int(target.rounded()))
        }
    }

    private func applyCurrentFanTargets() {
        guard isHelperAuthorized else { return }
        for fan in fans {
            let desired = desiredRPM(for: fan)
            if desired.isAuto {
                if !lastWrittenAuto.contains(fan.id) {
                    fanController.setFanAuto(fanIndex: fan.id)
                    lastWrittenAuto.insert(fan.id)
                    lastWrittenRPMs.removeValue(forKey: fan.id)
                }
            } else {
                let prev = lastWrittenRPMs[fan.id]
                // Write only if changed by >= 30 RPM to keep SMC traffic low
                if prev == nil || abs((prev ?? 0) - desired.rpm) >= 30 {
                    fanController.setFanRPM(fanIndex: fan.id, rpm: desired.rpm)
                    lastWrittenRPMs[fan.id] = desired.rpm
                    lastWrittenAuto.remove(fan.id)
                }
            }
        }
    }

    func setFanMode(_ mode: FanControlMode, for fanID: Int) {
        fanModes[fanID] = mode
        hasUnsavedChanges = true
        lastWrittenRPMs.removeValue(forKey: fanID)
        lastWrittenAuto.remove(fanID)
        applyCurrentFanTargets()
    }

    func forceAutoCoolToggle() {
        if isAutoCoolingActive {
            isAutoCoolingActive = false
            autoCoolTriggerSensorName = nil
            autoCoolLastTransition = Date()
            lastWrittenRPMs.removeAll()
            lastWrittenAuto.removeAll()
            appendLog("Cooling manually stopped.", sensor: nil, tempC: nil, isActivation: false)
            applyCurrentFanTargets()
        } else {
            isAutoCoolingActive = true
            autoCoolTriggerSensorName = peakSensor?.name ?? "Manual"
            autoCoolTriggerPeakC = peakSensor?.temperatureC ?? settings.autoCoolRule.triggerHighTempC
            autoCoolLastTransition = Date()
            lastWrittenRPMs.removeAll()
            lastWrittenAuto.remove(fan.idOrDefault)
            appendLog("Manual cooling burst started.", sensor: peakSensor?.name, tempC: peakSensor?.temperatureC, isActivation: true)
            applyCurrentFanTargets()
        }
    }

    func restoreAllAutoForQuit() {
        if settings.restoreAutoOnQuit {
            fanController.restoreAllFansAuto(synchronous: true)
        }
    }

    // MARK: - Helper Authorization

    func installFanControlHelper() {
        isInstallingHelper = true
        helperInstallError = nil
        fanController.installHelper { [weak self] result in
            guard let self else { return }
            self.isInstallingHelper = false
            switch result {
            case .success:
                self.isHelperAuthorized = true
                self.lastWrittenRPMs.removeAll()
                self.lastWrittenAuto.removeAll()
                self.applyCurrentFanTargets()
            case .failure(let error):
                self.helperInstallError = error.localizedDescription
                self.isHelperAuthorized = self.fanController.isAuthorized
            }
        }
    }

    // MARK: - Pro Presets CRUD

    func selectPreset(_ id: UUID) {
        guard let preset = presets.first(where: { $0.id == id }) else { return }
        activePresetID = id
        fanModes = preset.fanModes
        hasUnsavedChanges = false
        lastWrittenRPMs.removeAll()
        lastWrittenAuto.removeAll()
        saveState()
        applyCurrentFanTargets()
    }

    var canCreateMorePresets: Bool {
        presets.count < Self.maxPresetCount
    }

    var isManualPresetOverrideActive: Bool {
        guard let active = activePreset else { return false }
        if active.id == FanPreset.automatic.id { return false }
        return fanModes.values.contains { !$0.isAuto }
    }

    func createPreset(named rawName: String) {
        guard canCreateMorePresets else { return }
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let newPreset = FanPreset(id: UUID(), name: name, isBuiltIn: false, fanModes: fanModes)
        presets.append(newPreset)
        activePresetID = newPreset.id
        hasUnsavedChanges = false
        saveState()
    }

    func saveChangesToActivePreset() {
        guard let idx = presets.firstIndex(where: { $0.id == activePresetID }), !presets[idx].isBuiltIn else { return }
        presets[idx].fanModes = fanModes
        hasUnsavedChanges = false
        saveState()
    }

    func renameActivePreset(to rawName: String) {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty,
              let idx = presets.firstIndex(where: { $0.id == activePresetID }),
              !presets[idx].isBuiltIn else { return }
        presets[idx].name = name
        saveState()
    }

    func duplicateActivePreset() {
        guard canCreateMorePresets, let current = activePreset else { return }
        let copy = FanPreset(id: UUID(), name: "\(current.name) Copy", isBuiltIn: false, fanModes: fanModes)
        presets.append(copy)
        activePresetID = copy.id
        hasUnsavedChanges = false
        saveState()
    }

    func deletePreset(_ id: UUID) {
        guard let idx = presets.firstIndex(where: { $0.id == id }), !presets[idx].isBuiltIn else { return }
        let wasActive = (activePresetID == id)
        presets.remove(at: idx)
        if wasActive {
            selectPreset(FanPreset.automatic.id)
        } else {
            saveState()
        }
    }

    func renamePreset(_ id: UUID, to rawName: String) {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty,
              let idx = presets.firstIndex(where: { $0.id == id }),
              !presets[idx].isBuiltIn else { return }
        presets[idx].name = name
        saveState()
    }

    func deleteActivePreset() {
        deletePreset(activePresetID)
    }

    func exportPresetsJSON() -> Data? {
        let custom = presets.filter { !$0.isBuiltIn }
        return try? JSONEncoder().encode(custom)
    }

    func importPresetsJSON(_ data: Data) {
        guard let imported = try? JSONDecoder().decode([FanPreset].self, from: data) else { return }
        for var p in imported {
            guard canCreateMorePresets else { break }
            p.id = UUID()
            p.isBuiltIn = false
            presets.append(p)
        }
        saveState()
    }

    // MARK: - Helpers

    func sensorValue(for id: String) -> Double {
        if id == "CALC:MAX" {
            return peakSensor?.temperatureC ?? 0
        }
        return sensors.first(where: { $0.id == id })?.temperatureC ?? 0
    }

    func sensorName(for id: String) -> String {
        if id == "CALC:MAX" { return "Hottest Sensor" }
        return sensors.first(where: { $0.id == id })?.name ?? id
    }

    private func trackedMenuBarTemperatureC() -> Double {
        let id = settings.menuBar.trackedSensorID
        if id == "CALC:MAX" { return peakSensor?.temperatureC ?? 0 }
        return sensors.first(where: { $0.id == id })?.temperatureC ?? cpuAverageC
    }

    func updateStartAtLogin(_ enabled: Bool) {
        settings.startAtLogin = enabled
        if #available(macOS 13.0, *) {
            do {
                if enabled {
                    try SMAppService.mainApp.register()
                } else {
                    try SMAppService.mainApp.unregister()
                }
            } catch {
                // Silently ignore if unsigned/ad-hoc bundle blocks login item registration
            }
        }
        saveState()
    }

    func toggleSensorExcludedFromAutoCool(_ sensorID: String) {
        if settings.autoCoolRule.excludedSensorIDs.contains(sensorID) {
            settings.autoCoolRule.excludedSensorIDs.remove(sensorID)
        } else {
            settings.autoCoolRule.excludedSensorIDs.insert(sensorID)
        }
        saveState()
    }

    func clearCoolingLog() {
        coolingLog.removeAll()
        saveState()
    }

    private func appendLog(_ message: String, sensor: String?, tempC: Double?, isActivation: Bool) {
        let event = CoolingEvent(message: message, peakSensorName: sensor, peakTempC: tempC, isActivation: isActivation)
        coolingLog.insert(event, at: 0)
        if coolingLog.count > 100 {
            coolingLog = Array(coolingLog.prefix(100))
        }
        saveState()
    }

    private func requestNotificationPermissionIfNeeded() {
        guard settings.autoCoolRule.notifyOnStateChange else { return }
        // Only call UNUserNotificationCenter when running from a real .app bundle
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func sendNotification(title: String, body: String) {
        guard Bundle.main.bundleURL.pathExtension == "app" else { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req)
    }

    // MARK: - Persistence

    func saveState() {
        let defaults = UserDefaults.standard
        if let data = try? JSONEncoder().encode(settings) {
            defaults.set(data, forKey: settingsKey)
        }
        if let data = try? JSONEncoder().encode(presets) {
            defaults.set(data, forKey: presetsKey)
        }
        defaults.set(activePresetID.uuidString, forKey: activePresetKey)
        if let data = try? JSONEncoder().encode(coolingLog) {
            defaults.set(data, forKey: logKey)
        }
    }

    private func loadState() {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: settingsKey),
           let decoded = try? JSONDecoder().decode(AppSettings.self, from: data) {
            self.settings = decoded
        }
        if let data = defaults.data(forKey: presetsKey),
           let decoded = try? JSONDecoder().decode([FanPreset].self, from: data),
           !decoded.isEmpty {
            self.presets = decoded
        } else {
            self.presets = [
                .automatic,
                .fullBlast,
                .quietOffice,
                .gaming
            ]
        }
        if let idStr = defaults.string(forKey: activePresetKey),
           let uuid = UUID(uuidString: idStr),
           let match = presets.first(where: { $0.id == uuid }) {
            self.activePresetID = uuid
            self.fanModes = match.fanModes
        } else {
            self.activePresetID = FanPreset.automatic.id
            self.fanModes = [:]
        }
        if let data = defaults.data(forKey: logKey),
           let decoded = try? JSONDecoder().decode([CoolingEvent].self, from: data) {
            self.coolingLog = decoded
        }
    }
}

private extension FanMonitorViewModel {
    var fan: (idOrDefault: Int, placeholder: Bool) {
        (fans.first?.id ?? 0, false)
    }
}
