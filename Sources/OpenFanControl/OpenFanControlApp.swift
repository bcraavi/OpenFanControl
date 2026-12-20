import SwiftUI
import AppKit
import Combine

@main
struct OpenFanControlApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    var body: some Scene {
        Settings {
            PreferencesSheet(vm: appDelegate.viewModel)
        }
        .commands {
            CommandGroup(after: .appInfo) {
                Button("Update to Latest Version...") {
                    UpdateService.shared.checkForUpdates {
                        appDelegate.viewModel.restoreAllAutoForQuit()
                    }
                }
            }
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    lazy var viewModel = FanMonitorViewModel()
    private var mainWindow: NSWindow?
    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private var cancellables = Set<AnyCancellable>()

    func applicationDidFinishLaunching(_ notification: Notification) {
        _ = viewModel
        setupMainWindow()
        setupMenuBarItem()
        observeMenuBarLabel()
        showMainWindow()
    }

    func applicationWillTerminate(_ notification: Notification) {
        viewModel.restoreAllAutoForQuit()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        // Keep running in the menu bar when the main window is closed
        return false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            showMainWindow()
        }
        return true
    }

    // MARK: - Main Window (macOS 12.0+ compatible)

    private func setupMainWindow() {
        let rootView = MainWindowView(vm: viewModel) { [weak self] in
            self?.hideMainWindow()
        }
        let hostingController = NSHostingController(rootView: rootView)
        let window = NSWindow(contentViewController: hostingController)
        window.title = viewModel.appTitle
        window.setContentSize(NSSize(width: 840, height: 700))
        window.minSize = NSSize(width: 780, height: 580)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.isReleasedWhenClosed = false
        window.setFrameAutosaveName("OpenFanControlMainWindow")
        if !window.setFrameUsingName("OpenFanControlMainWindow") {
            window.center()
        }
        self.mainWindow = window
    }

    private func showMainWindow() {
        NSApp.setActivationPolicy(.regular)
        popover?.performClose(nil)
        mainWindow?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    private func hideMainWindow() {
        mainWindow?.orderOut(nil)
        NSApp.setActivationPolicy(.accessory)
    }

    // MARK: - Menu Bar Status Item + Popover (macOS 12.0+ compatible)

    private func setupMenuBarItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        if let button = item.button {
            button.imagePosition = .imageLeading
            button.action = #selector(togglePopover(_:))
            button.target = self
            updateStatusButton(button)
        }
        self.statusItem = item

        let pop = NSPopover()
        pop.behavior = .transient
        pop.contentViewController = NSHostingController(
            rootView: MenuBarView(
                vm: viewModel,
                onShowMainWindow: { [weak self] in
                    self?.showMainWindow()
                },
                onQuit: { [weak self] in
                    self?.viewModel.restoreAllAutoForQuit()
                    NSApp.terminate(nil)
                }
            )
        )
        self.popover = pop
    }

    private func observeMenuBarLabel() {
        viewModel.$lastUpdated
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, let button = self.statusItem?.button else { return }
                self.updateStatusButton(button)
            }
            .store(in: &cancellables)
    }

    private func updateStatusButton(_ button: NSStatusBarButton) {
        let iconName = viewModel.isAutoCoolingActive ? "fanblades.fill" : "fanblades"
        button.image = NSImage(systemSymbolName: iconName, accessibilityDescription: "Open Fan Control")
        button.title = " " + viewModel.menuBarLabel
        button.font = .monospacedDigitSystemFont(ofSize: NSFont.systemFontSize(for: .regular) - 1, weight: .regular)
    }

    @objc private func togglePopover(_ sender: AnyObject?) {
        guard let button = statusItem?.button, let popover = popover else { return }
        if popover.isShown {
            popover.performClose(sender)
        } else {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            NSApp.activate(ignoringOtherApps: true)
        }
    }
}
