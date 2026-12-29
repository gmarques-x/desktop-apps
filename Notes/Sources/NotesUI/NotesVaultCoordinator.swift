import Foundation
import NotesCore
import Observation

public enum NotesVaultSwitchError: LocalizedError, Equatable, Sendable {
    case validation(NotesVaultValidationError)
    case unsavedQuickCaptureDraft
    case externalConflict
    case unsavedPageChanges(String?)
    case libraryLoadFailed(String)

    public var errorDescription: String? {
        switch self {
        case let .validation(err):
            return err.errorDescription
        case .unsavedQuickCaptureDraft:
            return "Save or discard your Quick Capture draft before switching vaults."
        case .externalConflict:
            return "Resolve the disk conflict on the current page (Reload or Keep Mine) before switching vaults."
        case let .unsavedPageChanges(detail):
            if let detail, !detail.isEmpty {
                return "Could not save pending changes before switching vaults: \(detail)"
            }
            return "Pending changes on the current page could not be saved. Vault switch was cancelled to protect your edits."
        case let .libraryLoadFailed(message):
            return "Could not open the selected vault: \(message)"
        }
    }
}

/// Coordinates vault resolution, safe pre-flight checks, store rebuilding, and recovery state
/// without mutating `NotesWorkspaceStore` or moving/deleting any files.
@MainActor
@Observable
public final class NotesVaultCoordinator {
    @ObservationIgnored public let settings: NotesVaultSettings
    @ObservationIgnored private let enableWatcher: Bool

    public private(set) var activeStore: NotesWorkspaceStore?
    public private(set) var activeRootURL: URL
    public private(set) var activeSource: NotesVaultSource
    public private(set) var recoveryError: NotesVaultValidationError?
    public var statusMessage: String?
    public var errorMessage: String?

    @ObservationIgnored public var hasUnsavedQuickCaptureDraft: () -> Bool = { false }
    @ObservationIgnored public var onStoreActivated: ((NotesWorkspaceStore) -> Void)?

    public init(
        settings: NotesVaultSettings = NotesVaultSettings(),
        enableWatcher: Bool = true
    ) {
        self.settings = settings
        self.enableWatcher = enableWatcher
        let launchConfig = settings.resolveLaunchConfiguration()
        self.activeRootURL = launchConfig.rootURL
        self.activeSource = launchConfig.source
    }

    public var isInStartupRecovery: Bool {
        activeStore == nil && recoveryError != nil
    }

    public var isUsingDefaultVault: Bool {
        settings.isDefaultVault(activeRootURL)
            && settings.savedCustomRootURL == nil
            && activeSource == .defaultVault
            && recoveryError == nil
    }

    public var isEnvironmentOverrideActive: Bool {
        activeSource == .environmentOverride && settings.environmentOverrideRootURL != nil
    }

    public var environmentOverridePath: String? {
        settings.environmentOverrideRootURL.map { settings.displayPath(for: $0) }
    }

    public var displayPath: String {
        settings.displayPath(for: activeRootURL)
    }

    public var fullPath: String {
        activeRootURL.standardizedFileURL.path
    }

    public var canRevealInFinder: Bool {
        FileManager.default.fileExists(atPath: activeRootURL.path)
    }

    public var revealableParentURL: URL? {
        let parent = activeRootURL.deletingLastPathComponent()
        return FileManager.default.fileExists(atPath: parent.path) ? parent : nil
    }

    // MARK: - Lifecycle

    @discardableResult
    public func startInitialSession() -> Result<NotesWorkspaceStore, NotesVaultSwitchError> {
        let launchConfig = settings.resolveLaunchConfiguration()
        activeRootURL = launchConfig.rootURL
        activeSource = launchConfig.source

        let allowCreate = launchConfig.source == .defaultVault
        switch settings.validateVaultDirectory(at: launchConfig.rootURL, allowCreateIfDefault: allowCreate) {
        case let .failure(validationError):
            recoveryError = validationError
            errorMessage = nil
            statusMessage = nil
            return .failure(.validation(validationError))

        case let .success(validURL):
            let stateURL = settings.stateURL(for: validURL)
            let store = buildStore(rootURL: validURL, stateURL: stateURL)
            if let loadError = store.sidebarLoadError {
                store.stopWatcher()
                let err = NotesVaultValidationError.notReadable(validURL, loadError)
                recoveryError = err
                return .failure(.libraryLoadFailed(loadError))
            }

            recoveryError = nil
            errorMessage = nil
            activeRootURL = validURL
            activeStore = store
            onStoreActivated?(store)
            return .success(store)
        }
    }

    // MARK: - Switching & Recovery

    @discardableResult
    public func switchVault(to url: URL) -> Result<NotesWorkspaceStore, NotesVaultSwitchError> {
        let isDefaultTarget = settings.isDefaultVault(url)
        return performSwitch(to: url, persistPreference: true, allowCreateIfDefault: isDefaultTarget)
    }

    @discardableResult
    public func useDefaultVault() -> Result<NotesWorkspaceStore, NotesVaultSwitchError> {
        performSwitch(
            to: settings.defaultVaultRootURL,
            persistPreference: true,
            allowCreateIfDefault: true
        )
    }

    @discardableResult
    public func retryUnavailableVault() -> Result<NotesWorkspaceStore, NotesVaultSwitchError> {
        let allowCreate = activeSource == .defaultVault
        return performSwitch(
            to: activeRootURL,
            persistPreference: false,
            allowCreateIfDefault: allowCreate
        )
    }

    private func performSwitch(
        to targetURL: URL,
        persistPreference: Bool,
        allowCreateIfDefault: Bool
    ) -> Result<NotesWorkspaceStore, NotesVaultSwitchError> {
        errorMessage = nil
        statusMessage = nil

        let validatedURL: URL
        switch settings.validateVaultDirectory(at: targetURL, allowCreateIfDefault: allowCreateIfDefault) {
        case let .failure(validationError):
            let switchError = NotesVaultSwitchError.validation(validationError)
            if activeStore == nil {
                recoveryError = validationError
            } else {
                errorMessage = switchError.localizedDescription
            }
            return .failure(switchError)

        case let .success(valid):
            validatedURL = valid
        }

        let targetIsDefault = settings.isDefaultVault(validatedURL)

        // No-op when re-selecting the already active vault.
        if let current = activeStore,
           NotesVaultSettings.canonicalPath(for: current.library.rootURL)
            == NotesVaultSettings.canonicalPath(for: validatedURL) {
            if persistPreference {
                if targetIsDefault {
                    settings.clearCustomRootURL()
                    activeSource = .defaultVault
                } else {
                    settings.saveCustomRootURL(validatedURL)
                    activeSource = .savedPreference
                }
            }
            recoveryError = nil
            statusMessage = targetIsDefault ? "Already using the default vault." : "This folder is already open."
            return .success(current)
        }

        // Pre-flight safety checks on the active session before tearing anything down.
        if let current = activeStore {
            if hasUnsavedQuickCaptureDraft() {
                let err = NotesVaultSwitchError.unsavedQuickCaptureDraft
                errorMessage = err.localizedDescription
                return .failure(err)
            }

            let priorAlert = current.alertErrorMessage
            current.flushPendingSaves()

            if current.externalConflictDetected {
                let err = NotesVaultSwitchError.externalConflict
                errorMessage = err.localizedDescription
                return .failure(err)
            }

            if current.isPageDirty {
                let err = NotesVaultSwitchError.unsavedPageChanges(current.alertErrorMessage)
                errorMessage = err.localizedDescription
                return .failure(err)
            }

            if let newAlert = current.alertErrorMessage, !newAlert.isEmpty, newAlert != priorAlert {
                let err = NotesVaultSwitchError.unsavedPageChanges(newAlert)
                errorMessage = err.localizedDescription
                return .failure(err)
            }
        }

        let stateURL = settings.stateURL(for: validatedURL)
        let newStore = buildStore(rootURL: validatedURL, stateURL: stateURL)
        if let loadError = newStore.sidebarLoadError {
            newStore.stopWatcher()
            let err = NotesVaultSwitchError.libraryLoadFailed(loadError)
            errorMessage = err.localizedDescription
            return .failure(err)
        }

        let previousStore = activeStore
        previousStore?.stopWatcher()

        if persistPreference {
            if targetIsDefault {
                settings.clearCustomRootURL()
                activeSource = .defaultVault
            } else {
                settings.saveCustomRootURL(validatedURL)
                activeSource = .savedPreference
            }
        }

        activeRootURL = validatedURL
        activeStore = newStore
        recoveryError = nil
        errorMessage = nil
        statusMessage = targetIsDefault
            ? "Switched to default vault (~/Notes)."
            : "Switched vault to \(validatedURL.lastPathComponent)."

        onStoreActivated?(newStore)

        if previousStore != nil {
            newStore.showToast("Opened vault “\(validatedURL.lastPathComponent)”")
        }

        return .success(newStore)
    }

    private func buildStore(rootURL: URL, stateURL: URL) -> NotesWorkspaceStore {
        let library = NotesLibraryStore(rootURL: rootURL)
        let stateStore = NotesStateStore(stateURL: stateURL)
        return NotesWorkspaceStore(
            library: library,
            stateStore: stateStore,
            enableWatcher: enableWatcher
        )
    }
}
