import Foundation

enum HelperStatus: Equatable {
    case installed
    case notInstalled
}

final class FanControlService {
    // Space-free path so /etc/sudoers.d matching works reliably without escaping issues
    static let installedHelperPath = "/Library/PrivilegedHelperTools/openfancontrol-smc-helper"
    static let sudoersPath = "/etc/sudoers.d/openfancontrol-smc-helper"

    private let queue = DispatchQueue(label: "org.openfancontrol.fancontrol", qos: .utility)

    var helperStatus: HelperStatus {
        let fm = FileManager.default
        if fm.isExecutableFile(atPath: Self.installedHelperPath) && fm.fileExists(atPath: Self.sudoersPath) {
            return .installed
        }
        return .notInstalled
    }

    var isAuthorized: Bool {
        helperStatus == .installed
    }

    private var bundledHelperPath: String? {
        if let path = Bundle.main.executableURL?.deletingLastPathComponent().appendingPathComponent("smc-helper").path,
           FileManager.default.isExecutableFile(atPath: path) {
            return path
        }
        return nil
    }

    /// Prompts the user once for macOS administrator credentials to install the tiny root-owned
    /// `smc-helper` binary so Open Fan Control can adjust fan speeds without further password prompts.
    func installHelper(completion: @escaping (Result<Void, Error>) -> Void) {
        guard let sourcePath = bundledHelperPath else {
            completion(.failure(NSError(
                domain: "OpenFanControl",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "Bundled smc-helper binary was not found inside the app bundle."]
            )))
            return
        }

        let currentUser = NSUserName()
        let installDir = "/Library/PrivilegedHelperTools"
        let destPath = Self.installedHelperPath
        let sudoers = Self.sudoersPath

        let shellScript = """
        mkdir -p '\(installDir)' && \
        cp '\(sourcePath)' '\(destPath)' && \
        chown root:wheel '\(destPath)' && \
        chmod 755 '\(destPath)' && \
        printf '%s ALL=(root) NOPASSWD: %s\\n' '\(currentUser)' '\(destPath)' > '\(sudoers)' && \
        chmod 440 '\(sudoers)' && \
        rm -rf '/Library/Application Support/MacsFanPro' '/Library/PrivilegedHelperTools/macsfanpro-smc-helper' '/etc/sudoers.d/macsfanpro-smc-helper'
        """

        let escaped = shellScript
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let appleScript = "do shell script \"\(escaped)\" with administrator privileges"

        queue.async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            process.arguments = ["-e", appleScript]
            let errPipe = Pipe()
            process.standardError = errPipe
            do {
                try process.run()
                process.waitUntilExit()
                if process.terminationStatus == 0 {
                    DispatchQueue.main.async { completion(.success(())) }
                } else {
                    let msg = String(data: errPipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8)?
                        .trimmingCharacters(in: .whitespacesAndNewlines) ?? "Authorization cancelled."
                    DispatchQueue.main.async {
                        completion(.failure(NSError(domain: "OpenFanControl", code: Int(process.terminationStatus), userInfo: [NSLocalizedDescriptionKey: msg])))
                    }
                }
            } catch {
                DispatchQueue.main.async { completion(.failure(error)) }
            }
        }
    }

    func setFanRPM(fanIndex: Int, rpm: Int) {
        guard isAuthorized else { return }
        runHelper(arguments: ["set", "\(fanIndex)", "\(rpm)"])
    }

    func setFanAuto(fanIndex: Int) {
        guard isAuthorized else { return }
        runHelper(arguments: ["auto", "\(fanIndex)"])
    }

    func restoreAllFansAuto(synchronous: Bool = false) {
        guard isAuthorized else { return }
        if synchronous {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
            p.arguments = ["-n", Self.installedHelperPath, "auto-all"]
            p.standardOutput = Pipe()
            p.standardError = Pipe()
            try? p.run()
            p.waitUntilExit()
        } else {
            runHelper(arguments: ["auto-all"])
        }
    }

    private func runHelper(arguments: [String]) {
        queue.async {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
            process.arguments = ["-n", Self.installedHelperPath] + arguments
            process.standardOutput = Pipe()
            process.standardError = Pipe()
            try? process.run()
            process.waitUntilExit()
        }
    }
}
