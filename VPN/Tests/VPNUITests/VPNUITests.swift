import AppKit
import DotfilesUI
import Foundation
import SwiftUI
import Testing
@testable import VPNCore
@testable import VPNUI

private let uiSamplePrivateKey = Data(repeating: 0x11, count: 32).base64EncodedString()
private let uiSamplePublicKey = Data(repeating: 0x22, count: 32).base64EncodedString()

private var uiSampleConfig: String {
    """
    [Interface]
    PrivateKey = \(uiSamplePrivateKey)
    Address = 10.20.0.5/24

    [Peer]
    PublicKey = \(uiSamplePublicKey)
    Endpoint = 203.0.113.10:51820
    AllowedIPs = 10.20.0.0/24
    """
}

private final class MockVPNUIBackend: VPNBackendProtocol, @unchecked Sendable {
    let protocolKind: VPNProtocolKind = .wireguard
    var activeInterfaces: [String: String] = [:]
    var pauseNextConnect = false
    private let lock = NSLock()
    private var connectDidStart = false
    private var connectStartedContinuation: CheckedContinuation<Void, Never>?
    private var connectReleaseContinuation: CheckedContinuation<Void, Never>?

    func toolchainStatus() -> WireGuardToolchainStatus {
        WireGuardToolchainStatus(
            wgQuickPath: "/opt/homebrew/bin/wg-quick",
            wgPath: "/opt/homebrew/bin/wg",
            wireguardGoPath: "/opt/homebrew/bin/wireguard-go",
            bashPath: "/opt/homebrew/bin/bash",
            opensslPath: "/opt/homebrew/bin/openssl",
            seamlessHelperInstalled: true
        )
    }

    func waitUntilConnectStarts() async {
        await withCheckedContinuation { cont in
            let alreadyStarted = lock.withLock { () -> Bool in
                if connectDidStart {
                    connectDidStart = false
                    return true
                }
                connectStartedContinuation = cont
                return false
            }
            if alreadyStarted {
                cont.resume()
            }
        }
    }

    func releasePausedConnect() {
        let cont = lock.withLock { () -> CheckedContinuation<Void, Never>? in
            let current = connectReleaseContinuation
            connectReleaseContinuation = nil
            return current
        }
        cont?.resume()
    }

    func connect(profile: VPNProfile, configFileURL: URL) async throws -> ActiveTunnelInfo {
        if pauseNextConnect {
            pauseNextConnect = false
            await withCheckedContinuation { cont in
                let startedCont = lock.withLock { () -> CheckedContinuation<Void, Never>? in
                    connectReleaseContinuation = cont
                    if let waiter = connectStartedContinuation {
                        connectStartedContinuation = nil
                        return waiter
                    }
                    connectDidStart = true
                    return nil
                }
                startedCont?.resume()
            }
        }
        activeInterfaces[profile.interfaceName] = "utun8"
        return ActiveTunnelInfo(
            profileID: profile.id,
            interfaceName: profile.interfaceName,
            utunInterface: "utun8",
            connectedAt: Date()
        )
    }

    func disconnect(profile: VPNProfile, configFileURL: URL) async throws {
        activeInterfaces.removeValue(forKey: profile.interfaceName)
    }

    func detectActiveInterface(interfaceName: String) async -> String? {
        activeInterfaces[interfaceName]
    }

    func fetchTelemetry(interfaceName: String, utunInterface: String, previous: TunnelTelemetry?) async -> TunnelTelemetry? {
        nil
    }
}

@Test @MainActor func encryptedImportFormStateDefaultsAndResetWipesPassphrase() {
    let form = EncryptedImportFormState(displayName: "Home Lab")
    #expect(form.displayName == "Home Lab")
    #expect(form.passphrase == "")
    #expect(form.errorMessage == nil)
    #expect(form.isPassphraseVisible == false)
    #expect(form.isDecrypting == false)

    form.passphrase = "super-secret-passphrase"
    form.errorMessage = "Wrong passphrase"
    form.isPassphraseVisible = true
    form.isDecrypting = true

    form.reset()
    #expect(form.passphrase == "")
    #expect(form.errorMessage == nil)
    #expect(form.isPassphraseVisible == false)
    #expect(form.isDecrypting == false)
    #expect(form.displayName == "Home Lab")
}

@Test @MainActor func managerNavigationStateCancelsRenameAndWipesImportSheet() {
    let nav = VPNManagerNavigationState(selectedTab: .profiles)
    nav.renamingProfileID = UUID()
    nav.renameDraft = "Draft Name"
    nav.cancelRename()
    #expect(nav.renamingProfileID == nil)
    #expect(nav.renameDraft == "")

    let form = EncryptedImportFormState(displayName: "Office")
    form.passphrase = "plaintext-secret"
    let monitor = DotfilesThemeMonitor(themeFileURL: URL(fileURLWithPath: "/nonexistent/theme.json"))
    nav.encryptedImportSheet = VPNEncryptedImportSheet(
        fileURL: URL(fileURLWithPath: "/tmp/office.conf.enc"),
        form: form,
        themeMonitor: monitor,
        onImport: { _, _ in nil }
    )
    nav.dismissEncryptedImportSheet()
    #expect(nav.encryptedImportSheet == nil)
    #expect(form.passphrase == "")
}

@Test @MainActor func statusMenuControllerConnectingLookupMultiProfileAndImport() async throws {
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("vpn-ui-menu-test-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let confA = tempDir.appendingPathComponent("lab-a.conf")
    let confB = tempDir.appendingPathComponent("lab-b.conf")
    try Data(uiSampleConfig.utf8).write(to: confA)
    try Data(uiSampleConfig.utf8).write(to: confB)

    let backend = MockVPNUIBackend()
    let manager = VPNConnectionManager(store: VPNProfileStore(baseDirectory: tempDir), backend: backend)
    let profileA = try manager.importPlainProfile(from: confA, displayName: "Lab A")
    let profileB = try manager.importPlainProfile(from: confB, displayName: "Lab B")

    var importTapped = false
    let controller = VPNStatusMenuController(
        manager: manager,
        onOpenManager: { _ in },
        onImportProfile: { importTapped = true },
        onQuit: {}
    )

    // Verify "Import Profile…" item exists and dispatches onImportProfile
    let importItem = try #require(controller.menu.items.first(where: { $0.title == "Import Profile…" }))
    #expect(importItem.isEnabled == true)
    _ = importItem.target?.perform(importItem.action, with: importItem)
    #expect(importTapped == true)

    // Connect profile B while selectedProfileID is explicitly pointed at profile A;
    // while connecting, menu must show "Lab B" (from .connecting(id)), NOT "Lab A".
    manager.selectedProfileID = profileA.id
    backend.pauseNextConnect = true
    let waitStart = Task { await backend.waitUntilConnectStarts() }
    let connectTask = Task { await manager.connect(profileID: profileB.id) }
    await waitStart.value

    controller.sync()
    let titlesWhileConnecting = controller.menu.items.map(\.title)
    #expect(titlesWhileConnecting.contains("Connecting to Lab B…"))
    #expect(titlesWhileConnecting.contains("Connecting Lab B…"))
    #expect(!titlesWhileConnecting.contains("Connecting Lab A…"))

    backend.releasePausedConnect()
    await connectTask.value

    controller.sync()
    let activeItem = try #require(controller.menu.items.first(where: { ($0.representedObject as? UUID) == profileB.id }))
    let inactiveItem = try #require(controller.menu.items.first(where: { ($0.representedObject as? UUID) == profileA.id }))
    #expect(activeItem.state == .on)
    #expect(inactiveItem.state == .off)
}

@Test @MainActor func managerWindowViewAndEncryptedImportDialogRenderCleanlyAcrossTabsAndSheetHeader() throws {
    _ = NSApplication.shared
    let tempDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("vpn-ui-render-test-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tempDir) }

    let backend = MockVPNUIBackend()
    let manager = VPNConnectionManager(store: VPNProfileStore(baseDirectory: tempDir), backend: backend)
    let nav = VPNManagerNavigationState(selectedTab: .profiles)

    // Render empty state, backend tab, and general tab
    let managerView = VPNManagerWindowView(
        manager: manager,
        navigation: nav,
        onImportProfile: {},
        onToggleLaunchAtLogin: { _ in }
    )
    let hosting = NSHostingController(rootView: managerView)
    hosting.view.frame = NSRect(x: 0, y: 0, width: 740, height: 520)
    for tab in VPNSettingsTab.allCases {
        nav.selectedTab = tab
        hosting.view.layoutSubtreeIfNeeded()
    }

    // Import profile, show banner, and lay out populated profile card
    let confURL = tempDir.appendingPathComponent("home.conf")
    try Data(uiSampleConfig.utf8).write(to: confURL)
    _ = try manager.importPlainProfile(from: confURL, displayName: "Home Lab")
    manager.lastNotice = "Imported Home Lab"
    nav.selectedTab = .profiles
    hosting.view.layoutSubtreeIfNeeded()

    // Render EncryptedImportDialogView in both standalone (showsHeader: false) and sheet (showsHeader: true) modes
    let monitor = DotfilesThemeMonitor(themeFileURL: tempDir.appendingPathComponent("theme.json"))
    let form = EncryptedImportFormState(displayName: "Office")
    form.errorMessage = "Incorrect passphrase."
    let standaloneDialog = EncryptedImportDialogView(
        fileURL: tempDir.appendingPathComponent("office.conf.enc"),
        form: form,
        themeMonitor: monitor,
        onImport: { _, _ in nil },
        onCancel: {}
    )
    let sheetDialog = EncryptedImportDialogView(
        fileURL: tempDir.appendingPathComponent("office.conf.enc"),
        form: form,
        themeMonitor: monitor,
        showsHeader: true,
        onImport: { _, _ in nil },
        onCancel: {}
    )
    #expect(standaloneDialog.showsHeader == false)
    #expect(sheetDialog.showsHeader == true)

    let sheetHost = NSHostingController(rootView: sheetDialog)
    sheetHost.view.frame = NSRect(x: 0, y: 0, width: 460, height: 420)
    sheetHost.view.layoutSubtreeIfNeeded()

    // Exercise error banner transition & VoiceOver announcement helper
    manager.lastNotice = nil
    manager.lastError = "Failed to bring up tunnel."
    hosting.view.layoutSubtreeIfNeeded()
    VPNManagerWindowView.postAccessibilityAnnouncement("Failed to bring up tunnel.")
}

@Test @MainActor func vpnMainMenuWiresImportSettingsAndViewTabShortcuts() throws {
    _ = NSApplication.shared
    let delegate = AppDelegate()
    let menu = delegate.buildMainMenu()

    let appMenu = try #require(menu.items.first?.submenu)
    let settingsItem = try #require(appMenu.items.first(where: { $0.title == "General Settings" }))
    #expect(settingsItem.keyEquivalent == ",")
    #expect(settingsItem.keyEquivalentModifierMask == [.command])

    let fileMenu = try #require(menu.items.first(where: { $0.submenu?.title == "File" })?.submenu)
    let importItem = try #require(fileMenu.items.first(where: { $0.title == "Import Profile…" }))
    #expect(importItem.keyEquivalent == "i")
    #expect(importItem.keyEquivalentModifierMask == [.command])

    let viewMenu = try #require(menu.items.first(where: { $0.submenu?.title == "View" })?.submenu)
    let expectedTabs: [(String, String)] = [
        ("Profiles", "1"),
        ("WireGuard", "2"),
        ("General", "3")
    ]
    for (title, key) in expectedTabs {
        let item = try #require(viewMenu.items.first(where: { $0.title == title }))
        #expect(item.keyEquivalent == key)
        #expect(item.keyEquivalentModifierMask == [.command])
    }
}
