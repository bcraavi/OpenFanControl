import Foundation

// MARK: - Temperature Unit

enum TemperatureUnit: String, Codable, CaseIterable, Identifiable {
    case celsius = "°C"
    case fahrenheit = "°F"

    var id: String { rawValue }

    func format(_ celsius: Double, decimals: Int = 0) -> String {
        let val = self == .celsius ? celsius : (celsius * 9.0 / 5.0 + 32.0)
        if decimals == 0 {
            return "\(Int(val.rounded()))"
        }
        return String(format: "%.\(decimals)f", val)
    }

    func formatWithUnit(_ celsius: Double, decimals: Int = 0) -> String {
        "\(format(celsius, decimals: decimals))\(rawValue)"
    }
}

// MARK: - Fan Models

struct FanInfo: Identifiable, Equatable {
    let id: Int              // 0, 1, ...
    let name: String         // "Left side", "Right side"
    var currentRPM: Double
    var minRPM: Double
    var maxRPM: Double
    var targetRPM: Double
}

enum FanControlMode: Codable, Equatable, Hashable {
    case auto
    case constant(rpm: Int)
    case sensorBased(sensorID: String, minTempC: Double, maxTempC: Double)

    var isAuto: Bool {
        if case .auto = self { return true }
        return false
    }

    var shortLabel: String {
        switch self {
        case .auto:
            return "Auto"
        case .constant(let rpm):
            return "\(rpm) RPM"
        case .sensorBased(_, let minT, let maxT):
            return "\(Int(minT))°–\(Int(maxT))°"
        }
    }
}

// MARK: - Sensor Models

enum SensorCategory: String, Codable, CaseIterable {
    case airport
    case battery
    case cpu
    case gpu
    case power
    case trackpad
    case disk
    case other

    var symbolName: String {
        switch self {
        case .airport: return "wifi"
        case .battery: return "battery.100"
        case .cpu: return "cpu"
        case .gpu: return "rectangle.3.group.fill"
        case .power: return "bolt.fill"
        case .trackpad: return "rectangle.and.hand.point.up.left"
        case .disk: return "internaldrive.fill"
        case .other: return "thermometer.medium"
        }
    }
}

struct SensorInfo: Identifiable, Equatable {
    let id: String           // e.g. "TW0P", "Tp00", "HID:gas gauge battery"
    let name: String         // Human-readable name matching Macs Fan Control
    let category: SensorCategory
    let temperatureC: Double
    let isDiskSection: Bool

    init(id: String, name: String, category: SensorCategory, temperatureC: Double, isDiskSection: Bool = false) {
        self.id = id
        self.name = name
        self.category = category
        self.temperatureC = temperatureC
        self.isDiskSection = isDiskSection
    }
}

// MARK: - Pro Presets

struct FanPreset: Identifiable, Codable, Equatable, Hashable {
    var id: UUID
    var name: String
    var isBuiltIn: Bool
    var fanModes: [Int: FanControlMode]   // fan index -> control mode

    static let automatic = FanPreset(
        id: UUID(uuidString: "00000000-0000-0000-0000-000000000001")!,
        name: "Automatic",
        isBuiltIn: true,
        fanModes: [:]
    )

    static let fullBlast = FanPreset(
        id: UUID(uuidString: "00000000-0000-0000-0000-000000000002")!,
        name: "Full blast",
        isBuiltIn: true,
        fanModes: [0: .constant(rpm: 5349), 1: .constant(rpm: 5777)]
    )

    static let quietOffice = FanPreset(
        id: UUID(uuidString: "00000000-0000-0000-0000-000000000003")!,
        name: "Quiet (CPU 60°–85°)",
        isBuiltIn: false,
        fanModes: [
            0: .sensorBased(sensorID: "CALC:CPU_AVG", minTempC: 60, maxTempC: 85),
            1: .sensorBased(sensorID: "CALC:CPU_AVG", minTempC: 60, maxTempC: 85)
        ]
    )

    static let gaming = FanPreset(
        id: UUID(uuidString: "00000000-0000-0000-0000-000000000004")!,
        name: "Heavy Load (CPU 45°–70°)",
        isBuiltIn: false,
        fanModes: [
            0: .sensorBased(sensorID: "CALC:CPU_AVG", minTempC: 45, maxTempC: 70),
            1: .sensorBased(sensorID: "CALC:GPU_AVG", minTempC: 45, maxTempC: 70)
        ]
    )
}

// MARK: - Smart Hysteresis Auto-Cool Rule (User's Requested Feature)

enum AutoCoolTargetMode: String, Codable, CaseIterable, Identifiable {
    case fullBlast = "Full blast"
    case smartRamp = "Smart ramp"
    case fixedPercent = "Fixed speed"

    var id: String { rawValue }
}

struct AutoCoolRule: Codable, Equatable {
    var isEnabled: Bool = true
    var triggerHighTempC: Double = 58.0   // Start fans when ANY monitored sensor exceeds this
    var triggerLowTempC: Double = 45.0    // Stop / return to Auto when ALL monitored sensors drop <= this
    var targetMode: AutoCoolTargetMode = .fullBlast
    var fixedSpeedPercent: Double = 75.0  // Used when targetMode == .fixedPercent
    var excludedSensorIDs: Set<String> = []
    var notifyOnStateChange: Bool = true
    var minHoldSeconds: Double = 10.0     // Prevent rapid flapping near threshold
}

// MARK: - Temperature History Sample (Sparkline)

struct TempSample: Identifiable, Equatable {
    let id = UUID()
    let peakC: Double
    let cpuAvgC: Double
}

// MARK: - Cooling Event Log

struct CoolingEvent: Identifiable, Codable, Equatable {
    var id: UUID = UUID()
    var timestamp: Date = Date()
    var message: String
    var peakSensorName: String?
    var peakTempC: Double?
    var isActivation: Bool
}

// MARK: - Menu Bar Display Config

struct MenuBarSettings: Codable, Equatable {
    var showTemperature: Bool = true
    var showFanRPM: Bool = true
    var trackedSensorID: String = "CALC:MAX"  // "CALC:MAX", "CALC:CPU_AVG", "CALC:GPU_AVG", or specific sensor id
    var useMonochromeIcon: Bool = false
}

// MARK: - Overall App Settings

struct AppSettings: Codable, Equatable {
    var temperatureUnit: TemperatureUnit = .celsius
    var refreshIntervalSeconds: Double = 2.0
    var autoCoolRule: AutoCoolRule = AutoCoolRule()
    var menuBar: MenuBarSettings = MenuBarSettings()
    var restoreAutoOnQuit: Bool = true
    var startAtLogin: Bool = false
    var showFahrenheitInTooltip: Bool = false
}
