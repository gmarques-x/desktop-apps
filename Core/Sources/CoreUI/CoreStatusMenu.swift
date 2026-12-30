import AppKit
import DotfilesUI
import SwiftUI

/// Live engine status rendered in the native status menu header and Settings top bar/sidebar.
public enum CoreEngineStatus: Equatable, Sendable {
    case active
    case paused
    case configError

    public var shortLabel: String {
        switch self {
        case .active: return "Active"
        case .paused: return "Paused"
        case .configError: return "Config Error"
        }
    }

    public var sidebarLabel: String {
        switch self {
        case .active: return "Engine Active"
        case .paused: return "Engine Paused"
        case .configError: return "Config Error"
        }
    }

    public var systemImage: String {
        switch self {
        case .active: return "checkmark.circle.fill"
        case .paused: return "pause.circle.fill"
        case .configError: return "exclamationmark.triangle.fill"
        }
    }

    public var semantic: DotfilesSemanticColor {
        switch self {
        case .active: return .green
        case .paused: return .orange
        case .configError: return .red
        }
    }

    public func color(in theme: DotfilesThemePalette) -> Color {
        theme.statusForegroundColor(for: semantic)
    }
}

/// Manages a standard system-styled `NSMenu` attached directly to `NSStatusItem.menu`.
@MainActor
public final class CoreStatusMenuController: NSObject, NSMenuDelegate {
    public let menu: NSMenu
    public var onMenuWillOpen: (() -> Void)?

    private let onToggleRedBull: () -> Void
    private let onOpenThemes: () -> Void
    private let onOpenSettings: () -> Void
    private let onReloadConfig: () -> Void
    private let onQuit: () -> Void

    private let statusMenuItem: NSMenuItem
    private let themeMenuItem: NSMenuItem
    private let redBullMenuItem: NSMenuItem

    public init(
        onToggleRedBull: @escaping () -> Void = {},
        onOpenThemes: @escaping () -> Void,
        onOpenSettings: @escaping () -> Void,
        onReloadConfig: @escaping () -> Void,
        onQuit: @escaping () -> Void,
        status: CoreEngineStatus = .active,
        themeName: String = DotfilesThemePalette.everforestDark.name,
        redBullEnabled: Bool = false
    ) {
        self.onToggleRedBull = onToggleRedBull
        self.onOpenThemes = onOpenThemes
        self.onOpenSettings = onOpenSettings
        self.onReloadConfig = onReloadConfig
        self.onQuit = onQuit

        let menu = NSMenu(title: "Core")
        menu.autoenablesItems = false
        self.menu = menu

        let statusItem = NSMenuItem(
            title: "Status: \(status.shortLabel)",
            action: nil,
            keyEquivalent: ""
        )
        statusItem.isEnabled = false
        statusItem.image = NSImage(systemSymbolName: status.systemImage, accessibilityDescription: status.shortLabel)
        self.statusMenuItem = statusItem

        let themeItem = NSMenuItem(
            title: "Theme: \(themeName)",
            action: nil,
            keyEquivalent: ""
        )
        themeItem.isEnabled = false
        themeItem.image = NSImage(systemSymbolName: "swatchpalette", accessibilityDescription: "Active theme")
        self.themeMenuItem = themeItem

        let redBull = NSMenuItem(
            title: Self.redBullTitle(enabled: redBullEnabled, transitioning: false),
            action: #selector(handleToggleRedBull(_:)),
            keyEquivalent: ""
        )
        redBull.state = redBullEnabled ? .on : .off
        redBull.image = Self.symbolImage(
            redBullEnabled ? "cup.and.saucer.fill" : "cup.and.saucer",
            description: "Red Bull Mode"
        )
        self.redBullMenuItem = redBull

        let themes = NSMenuItem(
            title: "Themes",
            action: #selector(handleOpenThemes(_:)),
            keyEquivalent: "t"
        )
        themes.keyEquivalentModifierMask = [.control, .option, .shift, .command]
        themes.image = NSImage(systemSymbolName: "paintpalette", accessibilityDescription: "Themes")

        let settings = NSMenuItem(
            title: "Settings…",
            action: #selector(handleOpenSettings(_:)),
            keyEquivalent: ","
        )
        settings.keyEquivalentModifierMask = [.command]
        settings.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: "Settings")

        let reload = NSMenuItem(
            title: "Reload Config",
            action: #selector(handleReloadConfig(_:)),
            keyEquivalent: "r"
        )
        reload.keyEquivalentModifierMask = [.command]
        reload.image = NSImage(systemSymbolName: "arrow.clockwise", accessibilityDescription: "Reload Config")

        let quit = NSMenuItem(
            title: "Quit Core",
            action: #selector(handleQuit(_:)),
            keyEquivalent: "q"
        )
        quit.keyEquivalentModifierMask = [.command]
        quit.image = NSImage(systemSymbolName: "power", accessibilityDescription: "Quit Core")

        super.init()

        menu.delegate = self

        redBull.target = self
        themes.target = self
        settings.target = self
        reload.target = self
        quit.target = self

        menu.addItem(statusItem)
        menu.addItem(themeItem)
        menu.addItem(.separator())
        menu.addItem(redBull)
        menu.addItem(.separator())
        menu.addItem(themes)
        menu.addItem(settings)
        menu.addItem(reload)
        menu.addItem(.separator())
        menu.addItem(quit)
    }

    private static func redBullTitle(enabled: Bool, transitioning: Bool) -> String {
        if transitioning {
            return "Red Bull: Switching…"
        }
        return enabled ? "Red Bull: On" : "Red Bull: Off"
    }

    private static func symbolImage(_ name: String, description: String) -> NSImage? {
        let image = NSImage(systemSymbolName: name, accessibilityDescription: description)
        image?.isTemplate = true
        return image
    }

    public func update(
        status: CoreEngineStatus,
        themeName: String,
        redBullEnabled: Bool? = nil,
        redBullTransitioning: Bool = false
    ) {
        statusMenuItem.title = "Status: \(status.shortLabel)"
        statusMenuItem.image = Self.symbolImage(status.systemImage, description: status.shortLabel)
        themeMenuItem.title = "Theme: \(themeName)"
        if let redBullEnabled {
            redBullMenuItem.title = Self.redBullTitle(enabled: redBullEnabled, transitioning: redBullTransitioning)
            redBullMenuItem.state = redBullEnabled ? .on : .off
            redBullMenuItem.isEnabled = !redBullTransitioning
            redBullMenuItem.image = Self.symbolImage(
                redBullEnabled ? "cup.and.saucer.fill" : "cup.and.saucer",
                description: "Red Bull Mode"
            )
        }
    }

    public func menuWillOpen(_ menu: NSMenu) {
        onMenuWillOpen?()
    }

    @objc private func handleToggleRedBull(_ sender: Any?) {
        onToggleRedBull()
    }

    @objc private func handleOpenThemes(_ sender: Any?) {
        onOpenThemes()
    }

    @objc private func handleOpenSettings(_ sender: Any?) {
        onOpenSettings()
    }

    @objc private func handleReloadConfig(_ sender: Any?) {
        onReloadConfig()
    }

    @objc private func handleQuit(_ sender: Any?) {
        onQuit()
    }
}
