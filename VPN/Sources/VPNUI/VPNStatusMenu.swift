import AppKit
import Foundation
import VPNCore

/// Manages a native macOS `NSMenu` attached directly to `NSStatusItem.menu`.
@MainActor
public final class VPNStatusMenuController: NSObject, NSMenuDelegate {
    public let menu: NSMenu

    private let manager: VPNConnectionManager
    private let onOpenManager: (VPNSettingsTab) -> Void
    private let onImportProfile: (() -> Void)?
    private let onQuit: () -> Void

    public init(
        manager: VPNConnectionManager,
        onOpenManager: @escaping (VPNSettingsTab) -> Void,
        onImportProfile: (() -> Void)? = nil,
        onQuit: @escaping () -> Void
    ) {
        self.manager = manager
        self.onOpenManager = onOpenManager
        self.onImportProfile = onImportProfile
        self.onQuit = onQuit

        self.menu = NSMenu(title: "VPN")
        self.menu.autoenablesItems = false
        super.init()
        self.menu.delegate = self
        rebuildMenu()
    }

    public func sync() {
        rebuildMenu()
    }

    public func menuWillOpen(_ menu: NSMenu) {
        manager.refreshToolchain()
        rebuildMenu()
    }

    private func rebuildMenu() {
        menu.removeAllItems()

        // 1. Live connection status & uptime summary
        addStatusSummaryItems()

        menu.addItem(.separator())

        // 2. Primary Connect / Disconnect action
        switch manager.state {
        case .connected(let info):
            let name = manager.profiles.first(where: { $0.id == info.profileID })?.displayName
            let title = name.map { "Disconnect \($0)" } ?? "Disconnect"
            let disconnectItem = NSMenuItem(
                title: title,
                action: #selector(handleDisconnect),
                keyEquivalent: ""
            )
            disconnectItem.target = self
            disconnectItem.image = Self.symbolImage("power", description: "Disconnect")
            menu.addItem(disconnectItem)

        case .disconnecting(let id):
            let target = manager.profiles.first(where: { $0.id == id }) ?? manager.activeProfile
            let title = target.map { "Disconnecting \($0.displayName)…" } ?? "Disconnecting…"
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.image = Self.symbolImage("arrow.triangle.2.circlepath", description: "Disconnecting")
            item.isEnabled = false
            menu.addItem(item)

        case .connecting(let id):
            let target = manager.profiles.first(where: { $0.id == id })
            let title = target.map { "Connecting \($0.displayName)…" } ?? "Connecting…"
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.image = Self.symbolImage("arrow.triangle.2.circlepath", description: "Connecting")
            item.isEnabled = false
            menu.addItem(item)

        case .disconnected, .error:
            if let target = manager.selectedProfile {
                let connectItem = NSMenuItem(
                    title: "Connect \(target.displayName)",
                    action: #selector(handleConnectSelected),
                    keyEquivalent: ""
                )
                connectItem.target = self
                connectItem.image = Self.symbolImage("power", description: "Connect")
                connectItem.isEnabled = manager.toolchain.isReady
                menu.addItem(connectItem)
            } else {
                let connectItem = NSMenuItem(title: "Connect", action: nil, keyEquivalent: "")
                connectItem.image = Self.symbolImage("power", description: "Connect")
                connectItem.isEnabled = false
                menu.addItem(connectItem)
            }
        }

        // 3. Multi-profile picker
        if !manager.profiles.isEmpty {
            menu.addItem(.separator())

            let header = NSMenuItem.sectionHeader(title: "Profiles")
            menu.addItem(header)

            let activeID = manager.state.activeProfileID
            for profile in manager.profiles {
                let isConnectedToProfile = manager.state.isConnected && activeID == profile.id
                let isTransitioningProfile = manager.state.isTransitioning && activeID == profile.id
                let isDefault = manager.config.defaultProfileID == profile.id
                let title = isDefault ? "\(profile.displayName) (Default)" : profile.displayName

                let item = NSMenuItem(
                    title: title,
                    action: #selector(handleSelectProfile(_:)),
                    keyEquivalent: ""
                )
                item.target = self
                item.representedObject = profile.id
                if isConnectedToProfile {
                    item.state = .on
                    item.image = Self.symbolImage("checkmark.shield.fill", description: "Connected profile")
                } else if isTransitioningProfile {
                    item.state = .mixed
                    item.image = Self.symbolImage("arrow.triangle.2.circlepath", description: "Connecting profile")
                } else {
                    item.state = .off
                    item.image = Self.symbolImage("shield", description: "Profile")
                }
                item.isEnabled = !manager.state.isTransitioning && manager.toolchain.isReady && !isConnectedToProfile
                menu.addItem(item)
            }
        }

        menu.addItem(.separator())

        // 4. Import Profile & Settings
        let importItem = NSMenuItem(
            title: "Import Profile…",
            action: #selector(handleImportProfile),
            keyEquivalent: "i"
        )
        importItem.keyEquivalentModifierMask = [.command]
        importItem.image = NSImage(systemSymbolName: "square.and.arrow.down", accessibilityDescription: "Import Profile")
        importItem.target = self
        importItem.isEnabled = (onImportProfile != nil)
        menu.addItem(importItem)

        let settingsItem = NSMenuItem(
            title: "Settings…",
            action: #selector(handleOpenSettings),
            keyEquivalent: ","
        )
        settingsItem.keyEquivalentModifierMask = [.command]
        settingsItem.image = NSImage(systemSymbolName: "gearshape", accessibilityDescription: "Settings")
        settingsItem.target = self
        menu.addItem(settingsItem)

        menu.addItem(.separator())

        let quitItem = NSMenuItem(
            title: "Quit VPN",
            action: #selector(handleQuit),
            keyEquivalent: "q"
        )
        quitItem.keyEquivalentModifierMask = [.command]
        quitItem.image = NSImage(systemSymbolName: "power", accessibilityDescription: "Quit VPN")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    private func addStatusSummaryItems() {
        switch manager.state {
        case .connected(let info):
            let name = manager.profiles.first(where: { $0.id == info.profileID })?.displayName ?? info.interfaceName
            let uptime = VPNFormatters.formatDuration(since: info.connectedAt)
            let summary = NSMenuItem(
                title: "Connected: \(name) · \(uptime)",
                action: nil,
                keyEquivalent: ""
            )
            summary.image = NSImage(systemSymbolName: "checkmark.shield.fill", accessibilityDescription: "Connected")
            summary.isEnabled = false
            menu.addItem(summary)

            if let telemetry = info.telemetry, telemetry.hasDetailedStats {
                let stats = NSMenuItem(
                    title: "\(telemetry.utunInterface) · ↓ \(VPNFormatters.formatBytes(telemetry.rxBytes)) · ↑ \(VPNFormatters.formatBytes(telemetry.txBytes))",
                    action: nil,
                    keyEquivalent: ""
                )
                stats.isEnabled = false
                menu.addItem(stats)
            } else if let utun = info.utunInterface {
                let ifaceItem = NSMenuItem(title: "Interface: \(utun)", action: nil, keyEquivalent: "")
                ifaceItem.isEnabled = false
                menu.addItem(ifaceItem)
            }

        case .connecting(let id):
            let name = manager.profiles.first(where: { $0.id == id })?.displayName
            let title = name.map { "Connecting to \($0)…" } ?? "Connecting…"
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.image = NSImage(systemSymbolName: "arrow.triangle.2.circlepath", accessibilityDescription: "Connecting")
            item.isEnabled = false
            menu.addItem(item)

        case .disconnecting(let id):
            let name = (manager.profiles.first(where: { $0.id == id }) ?? manager.activeProfile)?.displayName
            let title = name.map { "Disconnecting \($0)…" } ?? "Disconnecting…"
            let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            item.image = NSImage(systemSymbolName: "arrow.triangle.2.circlepath", accessibilityDescription: "Disconnecting")
            item.isEnabled = false
            menu.addItem(item)

        case .error(let message):
            let item = NSMenuItem(title: "Error: \(message)", action: nil, keyEquivalent: "")
            item.image = NSImage(systemSymbolName: "exclamationmark.shield.fill", accessibilityDescription: "Error")
            item.isEnabled = false
            menu.addItem(item)

        case .disconnected:
            let item = NSMenuItem(title: "Disconnected", action: nil, keyEquivalent: "")
            item.image = NSImage(systemSymbolName: "shield.slash", accessibilityDescription: "Disconnected")
            item.isEnabled = false
            menu.addItem(item)
        }
    }

    // MARK: - Menu Actions

    private static func symbolImage(_ name: String, description: String) -> NSImage? {
        let image = NSImage(systemSymbolName: name, accessibilityDescription: description)
        image?.isTemplate = true
        return image
    }

    @objc private func handleConnectSelected() {
        guard let target = manager.selectedProfile else { return }
        Task { await manager.connect(profileID: target.id) }
    }

    @objc private func handleDisconnect() {
        Task { await manager.disconnect() }
    }

    @objc private func handleSelectProfile(_ sender: NSMenuItem) {
        guard let profileID = sender.representedObject as? UUID else { return }
        Task { await manager.connect(profileID: profileID) }
    }

    @objc private func handleImportProfile() {
        onImportProfile?()
    }

    @objc private func handleOpenSettings() {
        onOpenManager(.profiles)
    }

    @objc private func handleQuit() {
        onQuit()
    }
}
