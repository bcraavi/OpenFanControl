import Foundation
import IOKit

// Minimal root-privileged AppleSMC fan writer CLI for Open Fan Control.
// Usage:
//   smc-helper set <fanIndex> <targetRPM>
//   smc-helper auto <fanIndex>
//   smc-helper auto-all

private let KERNEL_INDEX_SMC: UInt32 = 2
private let SMC_CMD_READ_BYTES: UInt8 = 5
private let SMC_CMD_WRITE_BYTES: UInt8 = 6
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
    var key: UInt32 = 0
    var vers = SMCKeyData_vers_t()
    var padVers: UInt16 = 0
    var pLimitData = SMCKeyData_pLimitData_t()
    var keyInfo = SMCKeyData_keyInfo_t()
    var result: UInt8 = 0
    var status: UInt8 = 0
    var data8: UInt8 = 0
    var padData: UInt8 = 0
    var data32: UInt32 = 0
    var bytes: (
        UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
        UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
        UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
        UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8
    ) = (0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0,0)
}

func fourCC(_ s: String) -> UInt32 {
    var r: UInt32 = 0
    for b in s.utf8.prefix(4) { r = (r << 8) | UInt32(b) }
    return r
}

func fourCCStr(_ v: UInt32) -> String {
    String(bytes: [UInt8((v >> 24) & 0xFF), UInt8((v >> 16) & 0xFF), UInt8((v >> 8) & 0xFF), UInt8(v & 0xFF)], encoding: .ascii) ?? "????"
}

private func callSMC(_ conn: io_connect_t, _ input: inout SMCKeyData_t) -> (kern_return_t, SMCKeyData_t) {
    var output = SMCKeyData_t()
    var outSize = MemoryLayout<SMCKeyData_t>.stride
    let r = IOConnectCallStructMethod(conn, KERNEL_INDEX_SMC, &input, MemoryLayout<SMCKeyData_t>.stride, &output, &outSize)
    return (r, output)
}

func readKeyInfo(_ conn: io_connect_t, _ key: String) -> (size: UInt32, type: String)? {
    var inp = SMCKeyData_t()
    inp.key = fourCC(key)
    inp.data8 = SMC_CMD_READ_KEYINFO
    let (r, out) = callSMC(conn, &inp)
    guard r == kIOReturnSuccess, out.result == 0, out.keyInfo.dataSize > 0 else { return nil }
    return (out.keyInfo.dataSize, fourCCStr(out.keyInfo.dataType))
}

func writeBytes(_ conn: io_connect_t, _ key: String, _ payload: [UInt8]) -> Bool {
    guard let info = readKeyInfo(conn, key), info.size == UInt32(payload.count) else { return false }
    var inp = SMCKeyData_t()
    inp.key = fourCC(key)
    inp.keyInfo.dataSize = info.size
    inp.data8 = SMC_CMD_WRITE_BYTES
    withUnsafeMutableBytes(of: &inp.bytes) { buf in
        for i in 0..<min(payload.count, 32) {
            buf[i] = payload[i]
        }
    }
    let (r, out) = callSMC(conn, &inp)
    return r == kIOReturnSuccess && out.result == 0
}

func readUInt8(_ conn: io_connect_t, _ key: String) -> UInt8? {
    guard let info = readKeyInfo(conn, key), info.size == 1 else { return nil }
    var inp = SMCKeyData_t()
    inp.key = fourCC(key)
    inp.keyInfo.dataSize = 1
    inp.data8 = SMC_CMD_READ_BYTES
    let (r, out) = callSMC(conn, &inp)
    guard r == kIOReturnSuccess, out.result == 0 else { return nil }
    return out.bytes.0
}

func setFanMode(_ conn: io_connect_t, fanIndex: Int, manual: Bool) {
    // Apple Silicon unlock key (Ftst) if present on older M1-M3 Macs
    if readKeyInfo(conn, "Ftst") != nil {
        _ = writeBytes(conn, "Ftst", [manual ? 1 : 0])
    }
    // Modern Apple Silicon (e.g. Mac17,8) uses lowercase 'F0md' / 'F1md'
    let lowerMdKey = "F\(fanIndex)md"
    if readKeyInfo(conn, lowerMdKey) != nil {
        _ = writeBytes(conn, lowerMdKey, [manual ? 1 : 0])
    }
    // Fallback for Macs using uppercase 'F0Md' / 'F1Md'
    let upperMdKey = "F\(fanIndex)Md"
    if readKeyInfo(conn, upperMdKey) != nil {
        _ = writeBytes(conn, upperMdKey, [manual ? 1 : 0])
    }
}

func setFanTargetRPM(_ conn: io_connect_t, fanIndex: Int, rpm: Float) -> Bool {
    let key = "F\(fanIndex)Tg"
    guard let info = readKeyInfo(conn, key) else { return false }
    if info.type == "flt " && info.size == 4 {
        var val = rpm
        let bytes = withUnsafeBytes(of: &val) { Array($0) }
        return writeBytes(conn, key, bytes)
    } else if info.type == "fpe2" && info.size == 2 {
        let raw = UInt16(max(0, min(65535, Int(rpm * 4.0))))
        return writeBytes(conn, key, [UInt8((raw >> 8) & 0xFF), UInt8(raw & 0xFF)])
    }
    return false
}

let args = CommandLine.arguments
guard args.count >= 2 else {
    fputs("Usage: smc-helper <set fan rpm | auto fan | auto-all>\n", stderr)
    exit(2)
}

var conn: io_connect_t = 0
let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
guard service != 0, IOServiceOpen(service, mach_task_self_, 0, &conn) == kIOReturnSuccess else {
    fputs("Failed to open AppleSMC\n", stderr)
    exit(1)
}
IOObjectRelease(service)
defer { IOServiceClose(conn) }

let cmd = args[1]
switch cmd {
case "set":
    guard args.count == 4, let fan = Int(args[2]), let rpm = Float(args[3]), fan >= 0, rpm >= 0 else {
        fputs("Invalid arguments for set\n", stderr)
        exit(2)
    }
    setFanMode(conn, fanIndex: fan, manual: true)
    if setFanTargetRPM(conn, fanIndex: fan, rpm: rpm) {
        exit(0)
    } else {
        fputs("Failed to write F\(fan)Tg\n", stderr)
        exit(3)
    }
case "auto":
    guard args.count == 3, let fan = Int(args[2]), fan >= 0 else {
        fputs("Invalid arguments for auto\n", stderr)
        exit(2)
    }
    setFanMode(conn, fanIndex: fan, manual: false)
    exit(0)
case "auto-all":
    let count = Int(readUInt8(conn, "FNum") ?? 2)
    for i in 0..<count {
        setFanMode(conn, fanIndex: i, manual: false)
    }
    if readKeyInfo(conn, "Ftst") != nil {
        _ = writeBytes(conn, "Ftst", [0])
    }
    exit(0)
default:
    fputs("Unknown command: \(cmd)\n", stderr)
    exit(2)
}
