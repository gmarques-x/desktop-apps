import Foundation
import Testing
@testable import NotesCore
@testable import NotesUI

@MainActor
@Suite("NotesVaultSettings")
struct NotesVaultSettingsTests {
    private struct TestFixture {
        let rootDir: URL
        let homeDir: URL
        let xdgStateDir: URL
        let suiteName: String
        let userDefaults: UserDefaults

        func makeSettings(environment extraEnv: [String: String] = [:]) -> NotesVaultSettings {
            var env = extraEnv
            if env["XDG_STATE_HOME"] == nil {
                env["XDG_STATE_HOME"] = xdgStateDir.path
            }
            return NotesVaultSettings(
                userDefaults: userDefaults,
                environment: env,
                homeDirectory: homeDir
            )
        }

        func cleanup() {
            userDefaults.removePersistentDomain(forName: suiteName)
            try? FileManager.default.removeItem(at: rootDir)
        }
    }

    private func makeFixture() throws -> TestFixture {
        let rootDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("NotesVaultTests-\(UUID().uuidString)", isDirectory: true)
        let homeDir = rootDir.appendingPathComponent("home", isDirectory: true)
        let xdgStateDir = rootDir.appendingPathComponent("xdg-state", isDirectory: true)
        try FileManager.default.createDirectory(at: homeDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: xdgStateDir, withIntermediateDirectories: true)

        let suiteName = "NotesVaultTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)

        return TestFixture(
            rootDir: rootDir,
            homeDir: homeDir,
            xdgStateDir: xdgStateDir,
            suiteName: suiteName,
            userDefaults: defaults
        )
    }

    @Test("Default launch preserves ~/Notes state/history path and writes nothing to UserDefaults")
    func testDefaultLaunchPreservesDefaultStateAndDoesNotMutateDefaults() throws {
        let fixture = try makeFixture()
        defer { fixture.cleanup() }

        let settings = fixture.makeSettings()
        let config = settings.resolveLaunchConfiguration()

        #expect(config.source == .defaultVault)
        #expect(config.isDefaultVault)
        #expect(config.rootURL == fixture.homeDir.appendingPathComponent("Notes", isDirectory: true).standardizedFileURL)
        #expect(
            config.stateURL == NotesStateStore.defaultStateURL(
                environment: ["XDG_STATE_HOME": fixture.xdgStateDir.path],
                homeDirectory: fixture.homeDir
            ).standardizedFileURL
        )
        #expect(config.historyDirectoryURL == NotesStateStore.historyDirectoryURL(forStateURL: config.stateURL))
        #expect(fixture.userDefaults.string(forKey: NotesVaultSettings.vaultRootDefaultsKey) == nil)

        // Starting initial session with no saved preference creates ~/Notes without writing a custom pref.
        let coordinator = NotesVaultCoordinator(settings: settings, enableWatcher: false)
        let result = coordinator.startInitialSession()
        if case .failure(let error) = result {
            Issue.record("Expected default launch to succeed, got: \(error)")
        }
        #expect(coordinator.activeStore != nil)
        #expect(coordinator.recoveryError == nil)
        #expect(fixture.userDefaults.string(forKey: NotesVaultSettings.vaultRootDefaultsKey) == nil)
    }

    @Test("Custom vault persists in UserDefaults and scopes state/history by stable canonical root hash")
    func testCustomVaultPersistsAndScopesStateByStableCanonicalHash() throws {
        let fixture = try makeFixture()
        defer { fixture.cleanup() }

        let vaultA = fixture.rootDir.appendingPathComponent("VaultA", isDirectory: true)
        let vaultB = fixture.rootDir.appendingPathComponent("VaultB", isDirectory: true)
        let symlinkToA = fixture.rootDir.appendingPathComponent("VaultA-Link", isDirectory: true)
        try FileManager.default.createDirectory(at: vaultA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: vaultB, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: symlinkToA, withDestinationURL: vaultA)

        let settings = fixture.makeSettings()
        let hashA = NotesVaultSettings.stableVaultHash(for: vaultA)
        let hashSymlink = NotesVaultSettings.stableVaultHash(for: symlinkToA)
        let hashB = NotesVaultSettings.stableVaultHash(for: vaultB)

        #expect(hashA.count == 16)
        #expect(hashA == hashSymlink)
        #expect(hashA != hashB)

        settings.saveCustomRootURL(vaultA)
        let config = settings.resolveLaunchConfiguration()
        #expect(config.source == .savedPreference)
        #expect(!config.isDefaultVault)
        #expect(config.stateURL.path.hasPrefix(fixture.xdgStateDir.path))
        #expect(config.stateURL.path.contains("notes-vaults/\(hashA)/notes-state.json"))
        #expect(config.historyDirectoryURL.path.contains("notes-vaults/\(hashA)/.notes-state-history"))

        // State/history remain outside the vault directory.
        let canonicalVaultAPath = NotesVaultSettings.canonicalPath(for: vaultA)
        #expect(!config.stateURL.path.hasPrefix(canonicalVaultAPath))
        #expect(!config.historyDirectoryURL.path.hasPrefix(canonicalVaultAPath))

        // Clearing custom preference restores default ~/Notes.
        settings.clearCustomRootURL()
        let resetConfig = settings.resolveLaunchConfiguration()
        #expect(resetConfig.source == .defaultVault)
        #expect(resetConfig.isDefaultVault)
    }

    @Test("NOTES_ROOT launch override takes precedence without overwriting saved UserDefaults")
    func testNotesRootLaunchOverrideTakesPrecedence() throws {
        let fixture = try makeFixture()
        defer { fixture.cleanup() }

        let savedVault = fixture.rootDir.appendingPathComponent("SavedVault", isDirectory: true)
        let envVault = fixture.rootDir.appendingPathComponent("EnvVault", isDirectory: true)
        try FileManager.default.createDirectory(at: savedVault, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: envVault, withIntermediateDirectories: true)

        let baseSettings = fixture.makeSettings()
        baseSettings.saveCustomRootURL(savedVault)

        let envSettings = fixture.makeSettings(environment: ["NOTES_ROOT": envVault.path])
        let config = envSettings.resolveLaunchConfiguration()
        #expect(config.source == .environmentOverride)
        #expect(config.rootURL == envVault.standardizedFileURL)
        #expect(config.environmentOverrideURL == envVault.standardizedFileURL)
        #expect(envSettings.savedCustomRootURL?.path == NotesVaultSettings.canonicalPath(for: savedVault))
        #expect(config.stateURL == envSettings.stateURL(for: envVault))
    }

    @Test("Unavailable saved external folder enters recovery without recreating folder or clearing preference")
    func testUnavailableSavedVaultEntersRecoveryWithoutRecreating() throws {
        let fixture = try makeFixture()
        defer { fixture.cleanup() }

        let missingVault = fixture.rootDir
            .appendingPathComponent("DisconnectedVolume", isDirectory: true)
            .appendingPathComponent("ExternalNotes", isDirectory: true)
        let settings = fixture.makeSettings()
        settings.saveCustomRootURL(missingVault)

        let coordinator = NotesVaultCoordinator(settings: settings, enableWatcher: false)
        let launchResult = coordinator.startInitialSession()
        if case .success = launchResult {
            Issue.record("Expected launch to fail for unavailable saved vault")
        }

        #expect(coordinator.activeStore == nil)
        #expect(coordinator.isInStartupRecovery)
        #expect(coordinator.recoveryError == .missing(missingVault.standardizedFileURL))
        // Must NOT silently recreate the missing external folder or erase the saved preference.
        #expect(!FileManager.default.fileExists(atPath: missingVault.path))
        #expect(settings.savedCustomRootURL != nil)

        // Once the external folder becomes available, Retry opens it cleanly.
        try FileManager.default.createDirectory(at: missingVault, withIntermediateDirectories: true)
        let retryResult = coordinator.retryUnavailableVault()
        if case .failure(let error) = retryResult {
            Issue.record("Expected retry to succeed after folder reappeared, got: \(error)")
        }
        #expect(coordinator.activeStore != nil)
        #expect(coordinator.recoveryError == nil)
        #expect(
            NotesVaultSettings.canonicalPath(for: coordinator.activeRootURL)
                == NotesVaultSettings.canonicalPath(for: missingVault)
        )
    }

    @Test("Validation rejects regular files and non-writable folders")
    func testValidationRejectsFileAndReadOnlyFolder() throws {
        let fixture = try makeFixture()
        defer { fixture.cleanup() }

        let settings = fixture.makeSettings()

        let fileURL = fixture.rootDir.appendingPathComponent("not-a-folder.md")
        try Data("hello".utf8).write(to: fileURL)
        let fileResult = settings.validateVaultDirectory(at: fileURL)
        #expect(fileResult == .failure(.notADirectory(fileURL.standardizedFileURL)))

        let readOnlyDir = fixture.rootDir.appendingPathComponent("ReadOnlyVault", isDirectory: true)
        try FileManager.default.createDirectory(at: readOnlyDir, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: readOnlyDir.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: readOnlyDir.path)
        }

        let roResult = settings.validateVaultDirectory(at: readOnlyDir)
        if case .failure(.notWritable) = roResult {
            // Expected
        } else {
            Issue.record("Expected .notWritable for 0o500 folder, got: \(roResult)")
        }
    }

    @Test("Switching vaults flushes pending edits, isolates state, and does not move or delete files")
    func testVaultSwitchFlushesPendingEditsAndPreservesFiles() throws {
        let fixture = try makeFixture()
        defer { fixture.cleanup() }

        let vaultA = fixture.rootDir.appendingPathComponent("VaultA", isDirectory: true)
        let vaultB = fixture.rootDir.appendingPathComponent("VaultB", isDirectory: true)
        try FileManager.default.createDirectory(at: vaultA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: vaultB, withIntermediateDirectories: true)

        let libB = NotesLibraryStore(rootURL: vaultB)
        let bookB = try libB.createBook(named: "Work")
        let chB = try libB.createChapter(named: "Specs", in: bookB.url)
        _ = try libB.createPage(named: "Roadmap", in: chB.url, initialContent: "Vault B content")

        let settings = fixture.makeSettings()
        settings.saveCustomRootURL(vaultA)

        var activatedStores: [NotesWorkspaceStore] = []
        let coordinator = NotesVaultCoordinator(settings: settings, enableWatcher: false)
        coordinator.onStoreActivated = { activatedStores.append($0) }

        let initialStore = try coordinator.startInitialSession().get()
        initialStore.createBook(named: "Personal")
        let bookAURL = try #require(initialStore.books.first?.url)
        initialStore.createChapter(named: "Journal", in: bookAURL)
        let chAURL = try #require(initialStore.books.first?.chapters.first?.url)
        initialStore.createPage(named: "Today", in: chAURL)
        let pageAURL = try #require(initialStore.selectedEntry?.url)

        // Make a pending dirty edit in Vault A before switching.
        initialStore.updateActiveDocument(
            MarkdownDocument(
                title: "Today",
                blocks: [MarkdownBlock(kind: .paragraph([InlineSpan(text: "Flushed before switch")]))]
            ),
            coalesceKey: nil
        )
        #expect(initialStore.isPageDirty)

        // Switch immediately to Vault B.
        let switchedStore = try coordinator.switchVault(to: vaultB).get()
        #expect(activatedStores.count == 2)
        #expect(switchedStore !== initialStore)
        #expect(switchedStore.books.map(\.name) == ["Work"])
        #expect(switchedStore.selectedEntry?.title == "Roadmap")

        // Pending edit in Vault A was flushed to disk, and Vault A files remain untouched (no migration/deletion).
        let savedA = try String(contentsOf: pageAURL, encoding: .utf8)
        #expect(savedA.contains("Flushed before switch"))
        #expect(FileManager.default.fileExists(atPath: pageAURL.path))
        #expect(!FileManager.default.fileExists(atPath: vaultB.appendingPathComponent("Personal").path))

        // State stores are isolated per vault.
        #expect(initialStore.stateStore.stateURL != switchedStore.stateStore.stateURL)
        #expect(initialStore.historyStore.directoryURL != switchedStore.historyStore.directoryURL)

        // Use Default switches back to ~/Notes and clears custom preference.
        let defaultStore = try coordinator.useDefaultVault().get()
        #expect(settings.savedCustomRootURL == nil)
        #expect(coordinator.isUsingDefaultVault)
        #expect(
            defaultStore.stateStore.stateURL == NotesStateStore.defaultStateURL(
                environment: ["XDG_STATE_HOME": fixture.xdgStateDir.path],
                homeDirectory: fixture.homeDir
            ).standardizedFileURL
        )
    }

    @Test("Vault switch aborts on unsaved Quick Capture draft, disk conflict, or save failure")
    func testVaultSwitchAbortsOnUnsafeStates() throws {
        let fixture = try makeFixture()
        defer { fixture.cleanup() }

        let vaultA = fixture.rootDir.appendingPathComponent("VaultA", isDirectory: true)
        let vaultB = fixture.rootDir.appendingPathComponent("VaultB", isDirectory: true)
        try FileManager.default.createDirectory(at: vaultA, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: vaultB, withIntermediateDirectories: true)

        let settings = fixture.makeSettings()
        settings.saveCustomRootURL(vaultA)

        var hasDraft = true
        let coordinator = NotesVaultCoordinator(settings: settings, enableWatcher: false)
        coordinator.hasUnsavedQuickCaptureDraft = { hasDraft }

        let storeA = try coordinator.startInitialSession().get()

        // 1. Abort on unsaved Quick Capture draft.
        let draftResult = coordinator.switchVault(to: vaultB)
        if case .failure(.unsavedQuickCaptureDraft) = draftResult {
            // Expected
        } else {
            Issue.record("Expected .unsavedQuickCaptureDraft when Quick Capture has unsaved draft, got: \(draftResult)")
        }
        #expect(coordinator.activeStore === storeA)
        #expect(settings.savedCustomRootURL?.path == NotesVaultSettings.canonicalPath(for: vaultA))

        hasDraft = false

        // 2. Abort on external disk conflict.
        storeA.createBook(named: "Work")
        let bookURL = try #require(storeA.books.first?.url)
        storeA.createChapter(named: "Notes", in: bookURL)
        let chURL = try #require(storeA.books.first?.chapters.first?.url)
        storeA.createPage(named: "Spec", in: chURL)
        let pageURL = try #require(storeA.selectedEntry?.url)

        storeA.updateActiveDocument(
            MarkdownDocument(
                title: "Spec",
                blocks: [MarkdownBlock(kind: .paragraph([InlineSpan(text: "Local unsaved edit")]))]
            ),
            coalesceKey: nil
        )
        try Data("Conflicting external edit".utf8).write(to: pageURL, options: .atomic)

        let conflictResult = coordinator.switchVault(to: vaultB)
        if case .failure(.externalConflict) = conflictResult {
            // Expected
        } else {
            Issue.record("Expected .externalConflict when external disk conflict exists, got: \(conflictResult)")
        }
        #expect(storeA.externalConflictDetected)
        #expect(coordinator.activeStore === storeA)

        // Resolve conflict by reloading from disk, then verify save error also aborts switch.
        storeA.reloadActivePageFromDisk()
        #expect(!storeA.externalConflictDetected)

        // Make chapter directory read-only so atomic page save fails.
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: chURL.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: chURL.path)
        }

        storeA.updateActiveDocument(
            MarkdownDocument(
                title: "Spec",
                blocks: [MarkdownBlock(kind: .paragraph([InlineSpan(text: "Cannot write this")]))]
            ),
            coalesceKey: nil
        )

        let saveErrorResult = coordinator.switchVault(to: vaultB)
        if case .failure(.unsavedPageChanges) = saveErrorResult {
            // Expected
        } else {
            Issue.record("Expected .unsavedPageChanges when flush fails, got: \(saveErrorResult)")
        }
        #expect(coordinator.activeStore === storeA)
        #expect(settings.savedCustomRootURL?.path == NotesVaultSettings.canonicalPath(for: vaultA))
    }
}
