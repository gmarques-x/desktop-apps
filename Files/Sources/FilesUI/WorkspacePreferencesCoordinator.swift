import AppKit
import FilesCore
import Foundation

public enum SFTPHandoffOutcome: Equatable, Sendable {
    case openedExternalClient(appName: String, url: URL)
    case launchedTerminal(appName: String, command: String)
    case copiedCommandFallback(command: String)
}

/// Coordinates multi-window shared preference persistence, external change synchronization,
/// persistence error reporting, opt-in network credential storage, and SFTP handoffs.
@MainActor
@Observable
public final class WorkspacePreferencesCoordinator {
    public var persistenceErrorMessage: String?

    @ObservationIgnored public let stateStore: FilesStateStore
    @ObservationIgnored public let credentialStore: any NetworkCredentialStoring
    @ObservationIgnored private let originToken = UUID()
    @ObservationIgnored private var notificationObserver: NSObjectProtocol?
    @ObservationIgnored public var onExternalSharedStateChanged: ((FilesPersistedState) -> Void)?

    public init(
        stateStore: FilesStateStore = FilesStateStore(),
        credentialStore: any NetworkCredentialStoring = KeychainNetworkCredentialStore()
    ) {
        self.stateStore = stateStore
        self.credentialStore = credentialStore

        self.notificationObserver = NotificationCenter.default.addObserver(
            forName: FilesStateStore.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let path = notification.userInfo?[FilesStateStore.stateFilePathUserInfoKey] as? String else {
                return
            }
            let senderToken = notification.userInfo?[FilesStateStore.originTokenUserInfoKey] as? UUID
            MainActor.assumeIsolated {
                guard let self else { return }
                guard path == self.stateStore.stateFileURL.path else { return }
                if let senderToken, senderToken == self.originToken {
                    return
                }
                let latest = self.stateStore.load()
                self.onExternalSharedStateChanged?(latest)
            }
        }
    }

    public func stopObserving() {
        if let observer = notificationObserver {
            NotificationCenter.default.removeObserver(observer)
            notificationObserver = nil
        }
    }

    public func loadInitialState() -> FilesPersistedState {
        stateStore.load()
    }

    /// Atomically updates only the mutated slice of `FilesPersistedState` on disk while preserving
    /// concurrent edits from sibling windows. Surfaces failures via `persistenceErrorMessage`.
    @discardableResult
    public func updateSharedState(
        _ transform: (inout FilesPersistedState) -> Void
    ) -> FilesPersistedState? {
        do {
            let updated = try stateStore.update(originToken: originToken, transform)
            persistenceErrorMessage = nil
            return updated
        } catch {
            persistenceErrorMessage = "Could not save Files preferences: \(error.localizedDescription)"
            return nil
        }
    }

    // MARK: - Preferred Terminal & SFTP Handoff

    public static let ghosttyAppPath = "/Applications/Ghostty.app"
    public static let ghosttyBundleIdentifier = "com.mitchellh.ghostty"
    public static let appleTerminalBundleIdentifier = "com.apple.Terminal"

    /// Resolves the preferred terminal application URL: Ghostty first, falling back to macOS Terminal.
    public static func preferredTerminalAppURL(
        fileExists: (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
        urlForBundleID: (String) -> URL? = { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) }
    ) -> URL? {
        if fileExists(ghosttyAppPath) {
            return URL(fileURLWithPath: ghosttyAppPath)
        }
        return urlForBundleID(ghosttyBundleIdentifier)
            ?? urlForBundleID(appleTerminalBundleIdentifier)
    }

    /// Resolves and performs a compatible handoff for discovered or manually entered SFTP servers,
    /// avoiding macOS NetFS (which rejects `sftp://`).
    public static func handoffSFTP(
        target: SFTPHandoffTarget,
        workspace: NSWorkspace = .shared,
        selfBundleID: String = Bundle.main.bundleIdentifier ?? "com.dotfiles.files",
        dryRun: Bool = false
    ) -> SFTPHandoffOutcome {
        // 1. Prefer a dedicated installed SFTP client registered for `sftp://` (excluding Files itself)
        if let appURL = workspace.urlForApplication(toOpen: target.url) {
            let appBundleID = Bundle(url: appURL)?.bundleIdentifier
            if appBundleID != selfBundleID {
                let appName = OpenWithResolver.cleanAppDisplayName(url: appURL)
                if !dryRun {
                    let config = NSWorkspace.OpenConfiguration()
                    workspace.open([target.url], withApplicationAt: appURL, configuration: config)
                }
                return .openedExternalClient(appName: appName, url: target.url)
            }
        }

        // 2. Otherwise copy the `sftp` command and launch Ghostty or macOS Terminal
        let command = target.cliCommand
        if !dryRun {
            let pb = NSPasteboard.general
            pb.clearContents()
            pb.setString(command, forType: .string)
        }

        let terminalAppURL = preferredTerminalAppURL(
            urlForBundleID: { workspace.urlForApplication(withBundleIdentifier: $0) }
        )

        if let terminalAppURL {
            let appName = OpenWithResolver.cleanAppDisplayName(url: terminalAppURL)
            if !dryRun {
                if Bundle(url: terminalAppURL)?.bundleIdentifier == appleTerminalBundleIdentifier {
                    let script = "tell application \"Terminal\"\nactivate\ndo script \"\(command.replacingOccurrences(of: "\"", with: "\\\""))\"\nend tell"
                    if let appleScript = NSAppleScript(source: script) {
                        var err: NSDictionary?
                        appleScript.executeAndReturnError(&err)
                    } else {
                        workspace.openApplication(at: terminalAppURL, configuration: NSWorkspace.OpenConfiguration())
                    }
                } else {
                    workspace.openApplication(at: terminalAppURL, configuration: NSWorkspace.OpenConfiguration())
                }
            }
            return .launchedTerminal(appName: appName, command: command)
        }

        return .copiedCommandFallback(command: command)
    }
}
