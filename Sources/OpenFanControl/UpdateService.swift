import Foundation
import AppKit

struct GitHubRelease: Decodable {
    struct Asset: Decodable {
        let name: String
        let browser_download_url: String
    }
    let tag_name: String
    let name: String?
    let body: String?
    let html_url: String
    let assets: [Asset]
}

@MainActor
final class UpdateService: ObservableObject {
    static let shared = UpdateService()

    private let repoAPI = URL(string: "https://api.github.com/repos/bcraavi/OpenFanControl/releases/latest")!
    private let releasesPage = URL(string: "https://github.com/bcraavi/OpenFanControl/releases")!

    @Published var isChecking: Bool = false
    @Published var isInstalling: Bool = false

    var currentVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
    }

    func checkForUpdates(onBeforeRelaunch: (() -> Void)? = nil) {
        guard !isChecking && !isInstalling else { return }
        isChecking = true

        var request = URLRequest(url: repoAPI)
        request.setValue("OpenFanControl/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.timeoutInterval = 12

        Task {
            defer { self.isChecking = false }
            do {
                let (data, response) = try await URLSession.shared.data(for: request)
                guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                    self.showInfoAlert(
                        title: "Could Not Check for Updates",
                        message: "GitHub returned an unexpected response. Please try again later."
                    )
                    return
                }
                let release = try JSONDecoder().decode(GitHubRelease.self, from: data)
                let latestVersion = release.tag_name.trimmingCharacters(in: CharacterSet(charactersIn: "vV "))

                if self.isVersion(latestVersion, newerThan: self.currentVersion) {
                    self.promptToInstall(release: release, latestVersion: latestVersion, onBeforeRelaunch: onBeforeRelaunch)
                } else {
                    self.showInfoAlert(
                        title: "You're Up to Date",
                        message: "Open Fan Control \(self.currentVersion) is currently the latest version available on GitHub."
                    )
                }
            } catch {
                self.showInfoAlert(
                    title: "Update Check Failed",
                    message: error.localizedDescription
                )
            }
        }
    }

    private func promptToInstall(release: GitHubRelease, latestVersion: String, onBeforeRelaunch: (() -> Void)?) {
        let dmgAsset = release.assets.first { $0.name.lowercased().hasSuffix(".dmg") }

        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = "Open Fan Control \(latestVersion) is Available"
        let notesPreview = (release.body ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .prefix(260)
        var body = "You are currently running version \(currentVersion)."
        if !notesPreview.isEmpty {
            body += "\n\n\(notesPreview)"
        }
        alert.informativeText = body

        if dmgAsset != nil {
            alert.addButton(withTitle: "Update to Latest Version")
            alert.addButton(withTitle: "View on GitHub")
            alert.addButton(withTitle: "Later")
        } else {
            alert.addButton(withTitle: "View on GitHub")
            alert.addButton(withTitle: "Later")
        }

        NSApp.activate(ignoringOtherApps: true)
        let response = alert.runModal()

        if let dmg = dmgAsset, let dmgURL = URL(string: dmg.browser_download_url) {
            if response == .alertFirstButtonReturn {
                downloadAndInstall(dmgURL: dmgURL, onBeforeRelaunch: onBeforeRelaunch)
            } else if response == .alertSecondButtonReturn {
                if let pageURL = URL(string: release.html_url) {
                    NSWorkspace.shared.open(pageURL)
                } else {
                    NSWorkspace.shared.open(releasesPage)
                }
            }
        } else if response == .alertFirstButtonReturn {
            if let pageURL = URL(string: release.html_url) {
                NSWorkspace.shared.open(pageURL)
            } else {
                NSWorkspace.shared.open(releasesPage)
            }
        }
    }

    private func downloadAndInstall(dmgURL: URL, onBeforeRelaunch: (() -> Void)?) {
        isInstalling = true
        Task {
            do {
                let (tempDownloadURL, response) = try await URLSession.shared.download(from: dmgURL)
                guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                    self.isInstalling = false
                    self.showInfoAlert(title: "Download Failed", message: "Could not download the latest DMG from GitHub.")
                    return
                }

                let workDir = FileManager.default.temporaryDirectory
                    .appendingPathComponent("OpenFanControl-Update-\(UUID().uuidString)")
                try FileManager.default.createDirectory(at: workDir, withIntermediateDirectories: true)
                let localDMG = workDir.appendingPathComponent("OpenFanControl.dmg")
                try FileManager.default.moveItem(at: tempDownloadURL, to: localDMG)

                let mountPoint = workDir.appendingPathComponent("mount")
                try FileManager.default.createDirectory(at: mountPoint, withIntermediateDirectories: true)

                // Restore auto fan control safely before replacing app bundle
                onBeforeRelaunch?()

                // Run detached updater script so the running app can exit cleanly before replacement
                let currentAppPath = Bundle.main.bundleURL.path
                let targetAppPath = currentAppPath.hasPrefix("/Applications/")
                    ? currentAppPath
                    : "/Applications/OpenFanControl.app"
                let pid = ProcessInfo.processInfo.processIdentifier

                let script = """
                #!/bin/bash
                set -e
                while kill -0 \(pid) 2>/dev/null; do sleep 0.2; done
                hdiutil attach "\(localDMG.path)" -mountpoint "\(mountPoint.path)" -nobrowse -quiet
                if [ -d "\(mountPoint.path)/OpenFanControl.app" ]; then
                    rm -rf "\(targetAppPath)"
                    cp -R "\(mountPoint.path)/OpenFanControl.app" "\(targetAppPath)"
                    xattr -cr "\(targetAppPath)" 2>/dev/null || true
                fi
                hdiutil detach "\(mountPoint.path)" -quiet || true
                rm -rf "\(workDir.path)"
                open "\(targetAppPath)"
                """

                let scriptURL = workDir.appendingPathComponent("apply_update.sh")
                try script.write(to: scriptURL, atomically: true, encoding: .utf8)
                try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: scriptURL.path)

                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: "/bin/bash")
                proc.arguments = [scriptURL.path]
                proc.standardOutput = Pipe()
                proc.standardError = Pipe()
                try proc.run()

                NSApp.terminate(nil)
            } catch {
                self.isInstalling = false
                self.showInfoAlert(title: "Update Failed", message: error.localizedDescription)
            }
        }
    }

    private func isVersion(_ lhs: String, newerThan rhs: String) -> Bool {
        let l = lhs.split(separator: ".").compactMap { Int($0) }
        let r = rhs.split(separator: ".").compactMap { Int($0) }
        let count = max(l.count, r.count)
        for i in 0..<count {
            let lv = i < l.count ? l[i] : 0
            let rv = i < r.count ? r[i] : 0
            if lv != rv { return lv > rv }
        }
        return false
    }

    private func showInfoAlert(title: String, message: String) {
        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: "OK")
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }
}
