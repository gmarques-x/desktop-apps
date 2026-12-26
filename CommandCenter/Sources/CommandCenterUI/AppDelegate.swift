import AppKit
import Foundation

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private let themeMonitor = DotfilesThemeMonitor()
    private var windowController: CommandCenterWindowController?
    private var appActiveObserver: NSObjectProtocol?
    private var keyMonitor: Any?

    public func applicationDidFinishLaunching(_ notification: Notification) {
        signal(SIGPIPE, SIG_IGN)
        setupMainMenu()

        themeMonitor.onPaletteChanged = { [weak self] palette in
            self?.applyTheme(palette)
        }
        themeMonitor.startWatching()

        appActiveObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                _ = self?.themeMonitor.reloadNow()
            }
        }

        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self else { return event }
            return self.handleLocalKeyDown(event)
        }

        openMainWindow()
        NSApp.activate(ignoringOtherApps: true)
    }

    public func applicationWillTerminate(_ notification: Notification) {
        themeMonitor.stopWatching()
        if let appActiveObserver {
            NotificationCenter.default.removeObserver(appActiveObserver)
            self.appActiveObserver = nil
        }
        if let keyMonitor {
            NSEvent.removeMonitor(keyMonitor)
            self.keyMonitor = nil
        }
        windowController?.store.shutdown()
    }

    public func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag || windowController == nil {
            openMainWindow()
        } else {
            windowController?.window?.makeKeyAndOrderFront(nil)
        }
        return true
    }

    public func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    private func openMainWindow() {
        if let wc = windowController {
            wc.window?.makeKeyAndOrderFront(nil)
            return
        }
        let wc = CommandCenterWindowController(themeMonitor: themeMonitor) { [weak self] _ in
            self?.windowController = nil
        }
        windowController = wc
        wc.showWindow(nil)
        wc.window?.makeKeyAndOrderFront(nil)
        applyTheme(themeMonitor.palette)
    }

    private func applyTheme(_ palette: DotfilesThemePalette) {
        NSApp.appearance = palette.nsAppearance
        windowController?.applyTheme(palette)
    }

    public static func shouldIgnoreLocalKeyDown(firstResponder: NSResponder?, hasAttachedSheet: Bool) -> Bool {
        if hasAttachedSheet {
            return true
        }
        guard let responder = firstResponder else {
            return false
        }
        if responder is NSTextView || responder is NSTextField || responder is NSControl || responder is NSButton {
            return true
        }
        return false
    }

    private func handleLocalKeyDown(_ event: NSEvent) -> NSEvent? {
        guard let wc = windowController,
              let window = wc.window,
              NSApp.keyWindow === window
        else {
            return event
        }
        let store = wc.store
        if store.hasActiveModal {
            return event
        }
        let hasSheet = window.attachedSheet?.isVisible == true
        if Self.shouldIgnoreLocalKeyDown(firstResponder: window.firstResponder, hasAttachedSheet: hasSheet) {
            return event
        }

        let mods = event.modifierFlags.intersection([.command, .control, .option, .shift])
        guard mods.isEmpty else {
            return event
        }

        switch event.keyCode {
        case 126: // Up arrow
            return store.stepSelection(delta: -1) ? nil : event
        case 125: // Down arrow
            return store.stepSelection(delta: 1) ? nil : event
        case 53: // Escape
            return store.handleEscape() ? nil : event
        default:
            return event
        }
    }

    public func buildMainMenu() -> NSMenu {
        DotfilesMainMenu.build(
            appName: "Command Center",
            editTrailingItems: [
                makeItem("Search", #selector(menuFocusSearch), key: "f")
            ],
            trailingMenus: [makeViewMenuItem()]
        )
    }

    private func setupMainMenu() {
        DotfilesMainMenu.install(
            appName: "Command Center",
            editTrailingItems: [
                makeItem("Search", #selector(menuFocusSearch), key: "f")
            ],
            trailingMenus: [makeViewMenuItem()]
        )
    }

    private func makeViewMenuItem() -> NSMenuItem {
        let viewItem = NSMenuItem()
        let viewMenu = NSMenu(title: "View")
        viewMenu.addItem(makeItem("Overview", #selector(menuOverview), key: "1"))
        viewMenu.addItem(makeItem("Processes", #selector(menuProcesses), key: "2"))
        viewMenu.addItem(makeItem("Network", #selector(menuNetwork), key: "3"))
        viewMenu.addItem(makeItem("Live Logs", #selector(menuLogs), key: "4"))
        viewMenu.addItem(makeItem("Launch Agents", #selector(menuAgents), key: "5"))
        viewMenu.addItem(.separator())
        viewMenu.addItem(makeItem("Toggle Sidebar", #selector(menuToggleSidebar), key: "s", mods: [.command, .option]))
        viewMenu.addItem(makeItem("Toggle Process Inspector", #selector(menuToggleInspector), key: "i", mods: [.command, .option]))
        viewMenu.addItem(.separator())
        viewMenu.addItem(makeItem("Pause / Resume Live Sampling", #selector(menuToggleLive), key: "p"))
        viewMenu.addItem(makeItem("Refresh Now", #selector(menuRefresh), key: "r"))
        viewMenu.addItem(makeItem("Clear Logs", #selector(menuClearLogs), key: "k"))
        viewItem.submenu = viewMenu
        return viewItem
    }

    private func makeItem(
        _ title: String,
        _ action: Selector,
        key: String,
        mods: NSEvent.ModifierFlags = [.command]
    ) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        if !key.isEmpty {
            item.keyEquivalentModifierMask = mods
        }
        return item
    }

    public func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        guard let store = windowController?.store else { return true }
        if menuItem.action == #selector(menuToggleInspector) {
            return store.activeSection == .processes
        }
        if menuItem.action == #selector(menuClearLogs) {
            return store.activeSection == .logs
        }
        return true
    }

    @objc private func menuFocusSearch() { windowController?.store.focusSearch() }
    @objc private func menuOverview() { windowController?.store.activeSection = .overview }
    @objc private func menuProcesses() { windowController?.store.activeSection = .processes }
    @objc private func menuNetwork() { windowController?.store.activeSection = .network }
    @objc private func menuLogs() { windowController?.store.activeSection = .logs }
    @objc private func menuAgents() { windowController?.store.activeSection = .agents }
    @objc private func menuToggleSidebar() { windowController?.store.toggleSidebar() }
    @objc private func menuToggleInspector() { windowController?.store.toggleInspector() }
    @objc private func menuToggleLive() { windowController?.store.toggleLiveSampling() }
    @objc private func menuRefresh() { windowController?.store.refreshNow() }
    @objc private func menuClearLogs() {
        guard let store = windowController?.store, store.activeSection == .logs else { return }
        store.clearLogs()
    }
}
