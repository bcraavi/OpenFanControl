import Foundation
import IOKit

// MARK: - Exact 80-byte AppleSMC Structs

private let KERNEL_INDEX_SMC: UInt32 = 2
private let SMC_CMD_READ_BYTES: UInt8 = 5
private let SMC_CMD_READ_INDEX: UInt8 = 8
private let SMC_CMD_READ_KEYINFO: UInt8 = 9

private struct SMCKeyData_vers_t {
    var major: UInt8 = 0
    var minor: UInt8 = 0
    var build: UInt8 = 0
    var reserved: UInt8 = 0
    var release: UInt16 = 0
}

private struct SMCKeyData_pLimitData_t {
    var version: UInt16 = 0
    var length: UInt16 = 0
    var cpuPLimit: UInt32 = 0
    var gpuPLimit: UInt32 = 0
    var memPLimit: UInt32 = 0
}

private struct SMCKeyData_keyInfo_t {
    var dataSize: UInt32 = 0
    var dataType: UInt32 = 0
    var dataAttributes: UInt8 = 0
    var pad0: UInt8 = 0
    var pad1: UInt8 = 0
    var pad2: UInt8 = 0
}

private struct SMCKeyData_t {
    var key: UInt32 = 0                         // 0..3
    var vers = SMCKeyData_vers_t()              // 4..9
    var padVers: UInt16 = 0                     // 10..11
    var pLimitData = SMCKeyData_pLimitData_t()  // 12..27
    var keyInfo = SMCKeyData_keyInfo_t()        // 28..39
    var result: UInt8 = 0                       // 40
    var status: UInt8 = 0                       // 41
    var data8: UInt8 = 0                        // 42
    var padData: UInt8 = 0                      // 43
    var data32: UInt32 = 0                      // 44..47
    var bytes: (
        UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
        UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
        UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
        UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8
    ) = (0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0) // 48..79
}

private func fourCC(_ s: String) -> UInt32 {
    var result: UInt32 = 0
    for byte in s.utf8.prefix(4) {
        result = (result << 8) | UInt32(byte)
    }
    return result
}

private func fourCCString(_ value: UInt32) -> String {
    let bytes: [UInt8] = [
        UInt8((value >> 24) & 0xFF),
        UInt8((value >> 16) & 0xFF),
        UInt8((value >> 8) & 0xFF),
        UInt8(value & 0xFF)
    ]
    return String(bytes: bytes, encoding: .ascii) ?? "????"
}

// MARK: - SMCService

final class SMCService {
    private var connection: io_connect_t = 0
    private var keyInfoCache: [String: (size: UInt32, type: String)] = [:]
    private var availableKeys: Set<String> = []
    private let lock = NSLock()
    let modelIdentifier: String
    let ssdDisplayName: String

    // Discovered key groups (sorted for stable display)
    private var perfCoreKeys: [String] = []
    private var superCoreKeys: [String] = []
    private var gpuClusterKeys: [String] = []
    private var hasBatteryGasGaugeHID = false

    // IOHID dynamic symbols for gas gauge battery fallback
    private typealias IOHIDEventSystemClientCreateFn = @convention(c) (CFAllocator?) -> Unmanaged<CFTypeRef>?
    private typealias IOHIDEventSystemClientSetMatchingFn = @convention(c) (CFTypeRef, CFDictionary) -> Void
    private typealias IOHIDEventSystemClientCopyServicesFn = @convention(c) (CFTypeRef) -> Unmanaged<CFArray>?
    private typealias IOHIDServiceClientCopyPropertyFn = @convention(c) (CFTypeRef, CFString) -> Unmanaged<CFTypeRef>?
    private typealias IOHIDServiceClientCopyEventFn = @convention(c) (CFTypeRef, Int64, Int32, Int64) -> Unmanaged<CFTypeRef>?
    private typealias IOHIDEventGetFloatValueFn = @convention(c) (CFTypeRef, Int32) -> Double

    private var hidCreate: IOHIDEventSystemClientCreateFn?
    private var hidSetMatching: IOHIDEventSystemClientSetMatchingFn?
    private var hidCopyServices: IOHIDEventSystemClientCopyServicesFn?
    private var hidCopyProperty: IOHIDServiceClientCopyPropertyFn?
    private var hidCopyEvent: IOHIDServiceClientCopyEventFn?
    private var hidGetFloat: IOHIDEventGetFloatValueFn?

    // Cached IOHID client & service references to avoid re-enumerating 77+ services every poll
    private var cachedHIDClient: CFTypeRef?
    private var cachedBatteryHIDService: CFTypeRef?
    private var cachedNANDHIDService: CFTypeRef?

    init() {
        self.modelIdentifier = Self.readModelIdentifier()
        self.ssdDisplayName = Self.readSSDModelName()
        loadIOHIDSymbols()
        openSMC()
        discoverKeys()
    }

    deinit {
        if connection != 0 {
            IOServiceClose(connection)
            connection = 0
        }
    }

    // MARK: - Connection

    private func openSMC() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return }
        defer { IOObjectRelease(service) }
        let res = IOServiceOpen(service, mach_task_self_, 0, &connection)
        if res != kIOReturnSuccess {
            connection = 0
        }
    }

    private func callSMC(_ input: inout SMCKeyData_t) -> (kern_return_t, SMCKeyData_t) {
        var output = SMCKeyData_t()
        var outSize = MemoryLayout<SMCKeyData_t>.stride
        let r = IOConnectCallStructMethod(
            connection,
            KERNEL_INDEX_SMC,
            &input,
            MemoryLayout<SMCKeyData_t>.stride,
            &output,
            &outSize
        )
        return (r, output)
    }

    private func readKeyInfo(_ key: String) -> (size: UInt32, type: String)? {
        if let cached = keyInfoCache[key] { return cached }
        var input = SMCKeyData_t()
        input.key = fourCC(key)
        input.data8 = SMC_CMD_READ_KEYINFO
        let (r, output) = callSMC(&input)
        guard r == kIOReturnSuccess, output.result == 0, output.keyInfo.dataSize > 0 else { return nil }
        let info = (size: output.keyInfo.dataSize, type: fourCCString(output.keyInfo.dataType))
        keyInfoCache[key] = info
        return info
    }

    func readDouble(_ key: String) -> Double? {
        lock.lock()
        defer { lock.unlock() }
        return readDoubleUnlocked(key)
    }

    private func readDoubleUnlocked(_ key: String) -> Double? {
        guard connection != 0, let info = readKeyInfo(key) else { return nil }
        var input = SMCKeyData_t()
        input.key = fourCC(key)
        input.keyInfo.dataSize = info.size
        input.data8 = SMC_CMD_READ_BYTES
        let (r, output) = callSMC(&input)
        guard r == kIOReturnSuccess, output.result == 0 else { return nil }

        let bytes = withUnsafeBytes(of: output.bytes) { Array($0.prefix(Int(info.size))) }
        switch info.type {
        case "flt " where bytes.count == 4:
            let val = bytes.withUnsafeBytes { $0.load(as: Float32.self) }
            return val.isFinite ? Double(val) : nil
        case "fpe2" where bytes.count == 2:
            return Double((UInt16(bytes[0]) << 8) | UInt16(bytes[1])) / 4.0
        case "sp78" where bytes.count == 2:
            return Double(Int16(bitPattern: (UInt16(bytes[0]) << 8) | UInt16(bytes[1]))) / 256.0
        case "ui8 " where bytes.count == 1:
            return Double(bytes[0])
        case "ui16" where bytes.count == 2:
            return Double((UInt16(bytes[0]) << 8) | UInt16(bytes[1]))
        case "ui32" where bytes.count == 4:
            return Double((UInt32(bytes[0]) << 24) | (UInt32(bytes[1]) << 16) | (UInt32(bytes[2]) << 8) | UInt32(bytes[3]))
        default:
            return nil
        }
    }

    private func discoverKeys() {
        lock.lock()
        defer { lock.unlock() }
        guard connection != 0 else { return }

        guard let totalVal = readDoubleUnlocked("#KEY"), totalVal > 0 else { return }
        let total = min(Int(totalVal), 5000)

        var discovered = Set<String>()
        for idx in 0..<total {
            var input = SMCKeyData_t()
            input.data8 = SMC_CMD_READ_INDEX
            input.data32 = UInt32(idx)
            let (r, output) = callSMC(&input)
            if r == kIOReturnSuccess && output.result == 0 {
                discovered.insert(fourCCString(output.key))
            }
        }
        self.availableKeys = discovered

        // Group CPU Performance cores (Tp00, Tp04, ...)
        let tpCandidates = discovered
            .filter { $0.hasPrefix("Tp") && $0.count == 4 }
            .sorted()
            .filter { key in
                if let v = readDoubleUnlocked(key), v > 10 && v < 125 { return true }
                return false
            }
        // Pick evenly spread representative cores up to 12 (matching Macs Fan Control)
        perfCoreKeys = pickEvenly(tpCandidates, maxCount: 12)

        // Group CPU Super/Efficiency cores (Ts00, Ts04, ..., excluding trackpad Ts0P/Ts1P)
        let tsCandidates = discovered
            .filter { $0.hasPrefix("Ts") && $0.count == 4 && $0 != "Ts0P" && $0 != "Ts1P" }
            .sorted()
            .filter { key in
                if let v = readDoubleUnlocked(key), v > 10 && v < 125 { return true }
                return false
            }
        superCoreKeys = pickEvenly(tsCandidates, maxCount: 6)

        // Group GPU cluster sensors (Tg*)
        let tgClusters = ["Tg08", "Tg12", "Tg29", "Tg3B"].filter { discovered.contains($0) }
        if !tgClusters.isEmpty {
            gpuClusterKeys = tgClusters
        } else {
            let allTg = discovered.filter { $0.hasPrefix("Tg") && $0.count == 4 }.sorted()
            gpuClusterKeys = pickEvenly(allTg, maxCount: 4)
        }

        // Cache IOHID gas gauge battery & NAND services once at startup
        cacheHIDServices()
        hasBatteryGasGaugeHID = cachedBatteryHIDService != nil
    }

    private func pickEvenly(_ sortedKeys: [String], maxCount: Int) -> [String] {
        guard sortedKeys.count > maxCount, maxCount > 0 else { return sortedKeys }
        var picked: [String] = []
        let step = Double(sortedKeys.count - 1) / Double(max(1, maxCount - 1))
        for i in 0..<maxCount {
            let idx = Int((Double(i) * step).rounded())
            let k = sortedKeys[min(idx, sortedKeys.count - 1)]
            if !picked.contains(k) {
                picked.append(k)
            }
        }
        return picked
    }

    // MARK: - Public Fan Reading

    func readFans() -> [FanInfo] {
        lock.lock()
        defer { lock.unlock() }
        guard connection != 0 else { return [] }

        let count = Int(readDoubleUnlocked("FNum") ?? 0)
        guard count > 0 else { return [] }

        var fans: [FanInfo] = []
        for i in 0..<count {
            let actual = readDoubleUnlocked("F\(i)Ac") ?? 0
            let minRPM = readDoubleUnlocked("F\(i)Mn") ?? 1350
            let maxRPM = readDoubleUnlocked("F\(i)Mx") ?? 5500
            let target = readDoubleUnlocked("F\(i)Tg") ?? actual

            let name: String
            if count == 1 {
                name = "Internal fan"
            } else if count == 2 {
                name = (i == 0) ? "Left side" : "Right side"
            } else {
                name = "Fan \(i + 1)"
            }

            fans.append(FanInfo(
                id: i,
                name: name,
                currentRPM: max(0, actual),
                minRPM: minRPM,
                maxRPM: maxRPM,
                targetRPM: max(0, target)
            ))
        }
        return fans
    }

    // MARK: - Public Sensor Reading

    func readSensors() -> [SensorInfo] {
        var result: [SensorInfo] = []

        // 1. Airport Proximity
        if let v = readValidTemp("TW0P") {
            result.append(SensorInfo(id: "TW0P", name: "Airport Proximity", category: .airport, temperatureC: v))
        }

        // 2. Battery
        let batteryVals = ["TB0T", "TB1T", "TB2T"].compactMap { readValidTemp($0) }
        if !batteryVals.isEmpty {
            let avg = batteryVals.reduce(0, +) / Double(batteryVals.count)
            result.append(SensorInfo(id: "TB0T", name: "Battery", category: .battery, temperatureC: avg))
        }

        // 3. Battery Gas Gauge (cached IOHID service)
        if hasBatteryGasGaugeHID, let v = readCachedHIDTemp(cachedBatteryHIDService), isValidTemp(v) {
            result.append(SensorInfo(id: "HID:gas gauge battery", name: "Battery Gas Gauge", category: .battery, temperatureC: v))
        } else if let v = readValidTemp("TB1T") {
            result.append(SensorInfo(id: "TB1T", name: "Battery Gas Gauge", category: .battery, temperatureC: v))
        }

        // 4. CPU Performance Cores + Average
        var perfTemps: [(String, Double)] = []
        for k in perfCoreKeys {
            if let v = readValidTemp(k) {
                perfTemps.append((k, v))
            }
        }

        // 5. CPU Super Cores
        var superTemps: [(String, Double)] = []
        for k in superCoreKeys {
            if let v = readValidTemp(k) {
                superTemps.append((k, v))
            }
        }

        // CPU Core Average (placed before individual cores, matching screenshot)
        let allCPUTemps = (perfTemps + superTemps).map { $0.1 }
        if !allCPUTemps.isEmpty {
            let avg = allCPUTemps.reduce(0, +) / Double(allCPUTemps.count)
            result.append(SensorInfo(id: "CALC:CPU_AVG", name: "CPU Core Average", category: .cpu, temperatureC: avg))
        }

        for (index, pair) in perfTemps.enumerated() {
            result.append(SensorInfo(
                id: pair.0,
                name: "CPU Performance Core \(index + 1)",
                category: .cpu,
                temperatureC: pair.1
            ))
        }

        for (index, pair) in superTemps.enumerated() {
            result.append(SensorInfo(
                id: pair.0,
                name: "CPU Super Core \(index + 1)",
                category: .cpu,
                temperatureC: pair.1
            ))
        }

        // 6. GPU Clusters + Average
        var gpuTemps: [(String, Double)] = []
        for k in gpuClusterKeys {
            if let v = readValidTemp(k) {
                gpuTemps.append((k, v))
            }
        }
        for (index, pair) in gpuTemps.enumerated() {
            result.append(SensorInfo(
                id: pair.0,
                name: "GPU Cluster \(index + 1)",
                category: .gpu,
                temperatureC: pair.1
            ))
        }
        if !gpuTemps.isEmpty {
            let avg = gpuTemps.map { $0.1 }.reduce(0, +) / Double(gpuTemps.count)
            result.append(SensorInfo(id: "CALC:GPU_AVG", name: "GPU Cluster Average", category: .gpu, temperatureC: avg))
        }

        // 7. Power Manager Die Average
        if let v = readValidTemp("TPMP") ?? readValidTemp("TPDX") {
            result.append(SensorInfo(id: "TPMP", name: "Power Manager Die Average", category: .power, temperatureC: v))
        }

        // 8. Power Supply Proximity
        if let v = readValidTemp("TPSP") {
            result.append(SensorInfo(id: "TPSP", name: "Power Supply Proximity", category: .power, temperatureC: v))
        }

        // 9. Trackpad & Actuator
        if let v = readValidTemp("Ts0P") {
            result.append(SensorInfo(id: "Ts0P", name: "Trackpad", category: .trackpad, temperatureC: v))
        }
        if let v = readValidTemp("Ts1P") {
            result.append(SensorInfo(id: "Ts1P", name: "Trackpad Actuator", category: .trackpad, temperatureC: v))
        }

        // 10. Disk Drive (SSD)
        if let v = readValidTemp("TH0x") ?? readValidTemp("TH0a") ?? readValidTemp("TH0b") ?? readCachedHIDTemp(cachedNANDHIDService) {
            result.append(SensorInfo(
                id: "TH0x",
                name: ssdDisplayName,
                category: .disk,
                temperatureC: v,
                isDiskSection: true
            ))
        }

        return result
    }

    private func readValidTemp(_ key: String) -> Double? {
        guard availableKeys.contains(key) || keyInfoCache[key] != nil else { return nil }
        guard let v = readDouble(key), isValidTemp(v) else { return nil }
        return v
    }

    private func isValidTemp(_ value: Double) -> Bool {
        value.isFinite && value > 5.0 && value < 125.0
    }

    // MARK: - IOHID Dynamic Loader

    private func loadIOHIDSymbols() {
        guard let handle = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY) else { return }
        if let sym = dlsym(handle, "IOHIDEventSystemClientCreate") {
            hidCreate = unsafeBitCast(sym, to: IOHIDEventSystemClientCreateFn.self)
        }
        if let sym = dlsym(handle, "IOHIDEventSystemClientSetMatching") {
            hidSetMatching = unsafeBitCast(sym, to: IOHIDEventSystemClientSetMatchingFn.self)
        }
        if let sym = dlsym(handle, "IOHIDEventSystemClientCopyServices") {
            hidCopyServices = unsafeBitCast(sym, to: IOHIDEventSystemClientCopyServicesFn.self)
        }
        if let sym = dlsym(handle, "IOHIDServiceClientCopyProperty") {
            hidCopyProperty = unsafeBitCast(sym, to: IOHIDServiceClientCopyPropertyFn.self)
        }
        if let sym = dlsym(handle, "IOHIDServiceClientCopyEvent") {
            hidCopyEvent = unsafeBitCast(sym, to: IOHIDServiceClientCopyEventFn.self)
        }
        if let sym = dlsym(handle, "IOHIDEventGetFloatValue") {
            hidGetFloat = unsafeBitCast(sym, to: IOHIDEventGetFloatValueFn.self)
        }
    }

    private func cacheHIDServices() {
        guard let create = hidCreate,
              let setMatch = hidSetMatching,
              let copyServices = hidCopyServices,
              let copyProp = hidCopyProperty else { return }

        guard let client = create(kCFAllocatorDefault)?.takeRetainedValue() else { return }
        cachedHIDClient = client
        let matching: [String: Any] = ["PrimaryUsagePage": 0xFF00, "PrimaryUsage": 5]
        setMatch(client, matching as CFDictionary)
        guard let services = copyServices(client)?.takeRetainedValue() as? [CFTypeRef] else { return }

        for svc in services {
            guard let prod = copyProp(svc, "Product" as CFString)?.takeRetainedValue() as? String else { continue }
            if cachedBatteryHIDService == nil && prod.localizedCaseInsensitiveContains("gas gauge battery") {
                cachedBatteryHIDService = svc
            } else if cachedNANDHIDService == nil && prod.localizedCaseInsensitiveContains("NAND CH0 temp") {
                cachedNANDHIDService = svc
            }
        }
    }

    private func readCachedHIDTemp(_ service: CFTypeRef?) -> Double? {
        guard let svc = service,
              let copyEvent = hidCopyEvent,
              let getFloat = hidGetFloat,
              let ev = copyEvent(svc, 15, 0, 0)?.takeRetainedValue() else { return nil }
        let temp = getFloat(ev, 15 << 16)
        return isValidTemp(temp) ? temp : nil
    }

    // MARK: - System Metadata

    static func readModelIdentifier() -> String {
        var size = 0
        sysctlbyname("hw.model", nil, &size, nil, 0)
        guard size > 0 else { return "Mac" }
        var model = [CChar](repeating: 0, count: size)
        sysctlbyname("hw.model", &model, &size, nil, 0)
        return String(cString: model)
    }

    static func readSSDModelName() -> String {
        // Query diskutil info disk0 for exact APPLE SSD model string
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/diskutil")
        process.arguments = ["info", "disk0"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        do {
            try process.run()
            process.waitUntilExit()
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            if let text = String(data: data, encoding: .utf8) {
                for line in text.split(separator: "\n") {
                    if line.contains("Device / Media Name:") {
                        let name = line.components(separatedBy: ":").dropFirst().joined(separator: ":").trimmingCharacters(in: .whitespaces)
                        if !name.isEmpty { return name }
                    }
                }
            }
        } catch {}
        return "APPLE SSD"
    }
}
