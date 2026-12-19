import SwiftUI
import AppKit

@main
struct OpenFanControlApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate
    @StateObject private var vm = FanMonitorViewModel()
    @Environment(\.openWindow) private var openWindow

    var body: some Scene {
        Window(vm.appTitle, id: "main") {
            MainWindowView(vm: vm) {
                hideMainWindow()
            }
            .onAppear {
                appDelegate.viewModel = vm
                NSApp.setActivationPolicy(.regular)
                NSApp.activate(ignoringOtherApps: true)
            }
        }
        .defaultSize(width: 840, height: 700)
        .windowResizability(.contentMinSize)

        MenuBarExtra {
            MenuBarView(
                vm: vm,
                onShowMainWindow: {
                    NSApp.setActivationPolicy(.regular)
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                },
                onQuit: {
                    vm.restoreAllAutoForQuit()
                    NSApp.terminate(nil)
                }
            )
        } label: {
            HStack(spacing: 4) {
                Image(systemName: vm.isAutoCoolingActive ? "fanblades.fill" : "fanblades")
                Text(vm.menuBarLabel)
                    .monospacedDigit()
            }
        }
        .menuBarExtraStyle(.window)
    }

    private func hideMainWindow() {
        for window in NSApp.windows where window.title.contains("Open Fan Control") {
            window.orderOut(nil)
        }
        NSApp.setActivationPolicy(.accessory)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var viewModel: FanMonitorViewModel?

    func applicationWillTerminate(_ notification: Notification) {
        viewModel?.restoreAllAutoForQuit()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Keep running in the menu bar when the main window is closed
        return false
    }
}
