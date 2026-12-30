import AppKit
import CryptoKit
import EditorCore
import SwiftUI

/// Point-in-time on-disk identity and content snapshot used to detect external edits,
/// atomic file replacements, and deletions before saving.
public struct EmbeddedEditorFileSnapshot: Equatable, Sendable {
    public let modifiedDate: Date?
    public let fileSize: Int64
    public let fileIdentifier: UInt64?
    public let deviceIdentifier: UInt64?
    public let contentHash: String

    public init(
        modifiedDate: Date?,
        fileSize: Int64,
        fileIdentifier: UInt64?,
        deviceIdentifier: UInt64?,
        contentHash: String
    ) {
        self.modifiedDate = modifiedDate
        self.fileSize = fileSize
        self.fileIdentifier = fileIdentifier
        self.deviceIdentifier = deviceIdentifier
        self.contentHash = contentHash
    }

    public static func sha256Hex(of data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    public static func capture(at url: URL, fileManager: FileManager = .default) -> EmbeddedEditorFileSnapshot? {
        let stdURL = EditorFileNode.standardize(url)
        guard fileManager.fileExists(atPath: stdURL.path),
              let data = try? Data(contentsOf: stdURL) else {
            return nil
        }
        return capture(at: stdURL, data: data, fileManager: fileManager)
    }

    public static func capture(
        at url: URL,
        data: Data,
        fileManager: FileManager = .default
    ) -> EmbeddedEditorFileSnapshot {
        let stdURL = EditorFileNode.standardize(url)
        let attrs = try? fileManager.attributesOfItem(atPath: stdURL.path)
        let modDate = attrs?[.modificationDate] as? Date
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? Int64(data.count)
        let fileNum = (attrs?[.systemFileNumber] as? NSNumber)?.uint64Value
        let devNum = (attrs?[.systemNumber] as? NSNumber)?.uint64Value
        return EmbeddedEditorFileSnapshot(
            modifiedDate: modDate,
            fileSize: size,
            fileIdentifier: fileNum,
            deviceIdentifier: devNum,
            contentHash: sha256Hex(of: data)
        )
    }
}

public enum EmbeddedEditorConflictKind: Equatable, Sendable {
    case modifiedExternally
    case replacedExternally
    case deletedExternally
}

public struct EmbeddedEditorExternalConflict: Equatable, Sendable {
    public let kind: EmbeddedEditorConflictKind
    public let fileURL: URL
    public let diskModifiedDate: Date?
    public let expectedModifiedDate: Date?

    public init(
        kind: EmbeddedEditorConflictKind,
        fileURL: URL,
        diskModifiedDate: Date? = nil,
        expectedModifiedDate: Date? = nil
    ) {
        self.kind = kind
        self.fileURL = EditorFileNode.standardize(fileURL)
        self.diskModifiedDate = diskModifiedDate
        self.expectedModifiedDate = expectedModifiedDate
    }

    public var canReload: Bool {
        kind != .deletedExternally
    }

    public var title: String {
        switch kind {
        case .modifiedExternally:
            return "File Modified on Disk"
        case .replacedExternally:
            return "File Replaced on Disk"
        case .deletedExternally:
            return "File Deleted on Disk"
        }
    }

    public var message: String {
        let name = fileURL.lastPathComponent
        switch kind {
        case .modifiedExternally:
            return "“\(name)” was changed by another process since you opened it. Choose Reload, Overwrite, Save As, or Cancel."
        case .replacedExternally:
            return "“\(name)” was replaced on disk by another process. Choose Reload, Overwrite, Save As, or Cancel."
        case .deletedExternally:
            return "“\(name)” was deleted or moved on disk. Choose Overwrite to recreate it, Save As to write elsewhere, or Cancel."
        }
    }
}

public enum EmbeddedEditorSaveResult: Equatable, Sendable {
    case saved(URL)
    case conflict(EmbeddedEditorExternalConflict)
    case failed(String)
}

/// Reusable embedded editor model used inside Files.app for side-by-side New File & Edit workflows.
@MainActor
@Observable
public final class EmbeddedEditorModel {
    public var fileURL: URL?
    public let targetDirectory: URL
    public var filenameDraft: String
    public var isEditingFilename: Bool
    public var text: String {
        didSet {
            if text != oldValue {
                lineCount = EditorTextMetrics.lineCount(in: text)
            }
        }
    }
    public var savedText: String
    public private(set) var diskSnapshot: EmbeddedEditorFileSnapshot?
    public var externalConflict: EmbeddedEditorExternalConflict?
    public var pendingCloseAfterConflictResolution: Bool = false
    public private(set) var lineCount: Int
    public var cursorLine: Int = 1
    public var cursorColumn: Int = 1
    public var languageOverride: EditorLanguage?
    public var errorMessage: String?
    public var loadError: String?
    public var isLoading: Bool = false
    public var showUnsavedCloseConfirm = false
    public var copiedPathFeedback = false
    public var editorFocusTrigger: Int = 0
    public var wordWrap = true
    public var fontSize: CGFloat
    public var isFindBarVisible = false
    public var searchQuery: String = "" {
        didSet {
            if searchQuery != oldValue {
                activeSearchMatchIndex = 0
            }
        }
    }
    public var searchFocusTrigger: Int = 0
    public var searchMatchCount: Int = 0
    public var activeSearchMatchIndex: Int = 0

    public var isReadOnly: Bool { loadError != nil }

    @ObservationIgnored private let stateStore: EditorStateStore
    @ObservationIgnored public var onDidSave: ((URL) -> Void)?
    @ObservationIgnored public var onRequestClose: (() -> Void)?
    @ObservationIgnored private var feedbackTask: Task<Void, Never>?

    nonisolated private static func readFileWithSnapshot(
        at url: URL
    ) -> (text: String, loadError: String?, snapshot: EmbeddedEditorFileSnapshot?) {
        do {
            let data = try Data(contentsOf: url)
            let snapshot = EmbeddedEditorFileSnapshot.capture(at: url, data: data)
            guard let decoded = String(data: data, encoding: .utf8) else {
                return (
                    "",
                    "“\(url.lastPathComponent)” is not valid UTF-8 and was opened in read-only mode.",
                    snapshot
                )
            }
            return (decoded, nil, snapshot)
        } catch {
            return (
                "",
                "Could not read “\(url.lastPathComponent)”: \(error.localizedDescription) (read-only).",
                nil
            )
        }
    }

    public init(
        targetDirectory: URL,
        existingFileURL: URL? = nil,
        defaultFilename: String = "untitled.txt",
        stateStore: EditorStateStore = EditorStateStore()
    ) {
        self.stateStore = stateStore
        let persisted = stateStore.load()
        self.fontSize = CGFloat(min(max(persisted.fontSize, 10), 26))
        self.targetDirectory = EditorFileNode.standardize(targetDirectory)
        let stdExisting = existingFileURL.map(EditorFileNode.standardize)
        self.fileURL = stdExisting
        if let stdExisting {
            self.filenameDraft = stdExisting.lastPathComponent
            self.isEditingFilename = false
            let fileSize = (try? stdExisting.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
            if fileSize > EditorWorkspaceStore.largeFileThresholdBytes {
                self.text = ""
                self.savedText = ""
                self.diskSnapshot = nil
                self.lineCount = 1
                self.isLoading = true
                Task.detached(priority: .userInitiated) {
                    let loaded = Self.readFileWithSnapshot(at: stdExisting)
                    await MainActor.run { [weak self] in
                        guard let self else { return }
                        self.text = loaded.text
                        self.savedText = loaded.text
                        self.diskSnapshot = loaded.snapshot
                        self.lineCount = EditorTextMetrics.lineCount(in: loaded.text)
                        self.loadError = loaded.loadError
                        self.isLoading = false
                    }
                }
            } else {
                let loaded = Self.readFileWithSnapshot(at: stdExisting)
                self.text = loaded.text
                self.savedText = loaded.text
                self.diskSnapshot = loaded.snapshot
                self.lineCount = EditorTextMetrics.lineCount(in: loaded.text)
                self.loadError = loaded.loadError
            }
            self.editorFocusTrigger = 1
        } else {
            self.filenameDraft = defaultFilename
            self.isEditingFilename = true
            self.text = ""
            self.savedText = ""
            self.diskSnapshot = nil
            self.lineCount = 1
        }
    }

    public var isDirty: Bool {
        !isReadOnly && !isLoading && (text != savedText || (fileURL == nil && !text.isEmpty))
    }

    public var effectiveLanguage: EditorLanguage {
        if let languageOverride { return languageOverride }
        let firstLine = text.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init)
        if let fileURL {
            return EditorLanguage.detect(for: fileURL, firstLine: firstLine)
        }
        return EditorLanguage.detect(filename: filenameDraft, firstLine: firstLine)
    }

    public var displayPath: String {
        let raw = fileURL?.path ?? targetDirectory.appendingPathComponent(filenameDraft).path
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if raw.hasPrefix(home + "/") { return "~" + String(raw.dropFirst(home.count)) }
        return raw
    }

    public func detectExternalConflict(fileManager: FileManager = .default) -> EmbeddedEditorExternalConflict? {
        guard let fileURL, let baseline = diskSnapshot else {
            return nil
        }
        let stdURL = EditorFileNode.standardize(fileURL)
        guard fileManager.fileExists(atPath: stdURL.path) else {
            return EmbeddedEditorExternalConflict(
                kind: .deletedExternally,
                fileURL: stdURL,
                diskModifiedDate: nil,
                expectedModifiedDate: baseline.modifiedDate
            )
        }
        guard let current = EmbeddedEditorFileSnapshot.capture(at: stdURL, fileManager: fileManager) else {
            return EmbeddedEditorExternalConflict(
                kind: .modifiedExternally,
                fileURL: stdURL,
                diskModifiedDate: nil,
                expectedModifiedDate: baseline.modifiedDate
            )
        }

        let identityChanged: Bool = {
            if let oldID = baseline.fileIdentifier, let newID = current.fileIdentifier, oldID != newID {
                return true
            }
            if let oldDev = baseline.deviceIdentifier, let newDev = current.deviceIdentifier, oldDev != newDev {
                return true
            }
            return false
        }()

        if identityChanged {
            return EmbeddedEditorExternalConflict(
                kind: .replacedExternally,
                fileURL: stdURL,
                diskModifiedDate: current.modifiedDate,
                expectedModifiedDate: baseline.modifiedDate
            )
        }
        if current.contentHash != baseline.contentHash || current.fileSize != baseline.fileSize {
            return EmbeddedEditorExternalConflict(
                kind: .modifiedExternally,
                fileURL: stdURL,
                diskModifiedDate: current.modifiedDate,
                expectedModifiedDate: baseline.modifiedDate
            )
        }
        return nil
    }

    public func saveWithResult(forceOverwrite: Bool = false) -> EmbeddedEditorSaveResult {
        guard !isReadOnly && !isLoading else {
            let msg = loadError ?? (isLoading ? "Document is still loading." : "This file is read-only and cannot be saved.")
            errorMessage = msg
            return .failed(msg)
        }

        let trimmed = filenameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != ".", trimmed != "..", !trimmed.contains("/"), !trimmed.contains(":") else {
            let msg = (trimmed == "." || trimmed == "..")
                ? "Invalid file name."
                : "Filename cannot be empty or contain “/” or “:”."
            errorMessage = msg
            isEditingFilename = true
            return .failed(msg)
        }

        let destination = fileURL ?? targetDirectory.appendingPathComponent(trimmed)
        if fileURL == nil && !forceOverwrite && FileManager.default.fileExists(atPath: destination.path) {
            let msg = "A file named “\(trimmed)” already exists in this folder."
            errorMessage = msg
            isEditingFilename = true
            return .failed(msg)
        }

        if fileURL != nil && !forceOverwrite, let conflict = detectExternalConflict() {
            externalConflict = conflict
            errorMessage = nil
            return .conflict(conflict)
        }

        do {
            let stdDestination = EditorFileNode.standardize(destination)
            try FileManager.default.createDirectory(at: stdDestination.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = Data(text.utf8)
            try data.write(to: stdDestination, options: [.atomic])
            fileURL = stdDestination
            filenameDraft = stdDestination.lastPathComponent
            savedText = text
            diskSnapshot = EmbeddedEditorFileSnapshot.capture(at: stdDestination, data: data)
            externalConflict = nil
            isEditingFilename = false
            errorMessage = nil
            onDidSave?(stdDestination)
            return .saved(stdDestination)
        } catch {
            errorMessage = error.localizedDescription
            return .failed(error.localizedDescription)
        }
    }

    @discardableResult
    public func save(forceOverwrite: Bool = false) -> Bool {
        if case .saved = saveWithResult(forceOverwrite: forceOverwrite) {
            return true
        }
        return false
    }

    public func saveAndClose() {
        switch saveWithResult(forceOverwrite: false) {
        case .saved:
            pendingCloseAfterConflictResolution = false
            onRequestClose?()
        case .conflict:
            pendingCloseAfterConflictResolution = true
        case .failed:
            pendingCloseAfterConflictResolution = false
        }
    }

    @discardableResult
    public func overwriteAfterConflict() -> Bool {
        let shouldClose = pendingCloseAfterConflictResolution
        if save(forceOverwrite: true) {
            pendingCloseAfterConflictResolution = false
            if shouldClose {
                onRequestClose?()
            }
            return true
        }
        return false
    }

    @discardableResult
    public func reloadFromDisk() -> Bool {
        guard let fileURL else { return false }
        let stdURL = EditorFileNode.standardize(fileURL)
        guard FileManager.default.fileExists(atPath: stdURL.path) else {
            errorMessage = "“\(stdURL.lastPathComponent)” no longer exists on disk."
            return false
        }
        let loaded = Self.readFileWithSnapshot(at: stdURL)
        self.text = loaded.text
        self.savedText = loaded.text
        self.diskSnapshot = loaded.snapshot
        self.lineCount = EditorTextMetrics.lineCount(in: loaded.text)
        self.loadError = loaded.loadError
        self.externalConflict = nil
        self.pendingCloseAfterConflictResolution = false
        self.errorMessage = nil
        return loaded.loadError == nil
    }

    @discardableResult
    public func saveAs(to destinationURL: URL) -> Bool {
        guard !isReadOnly && !isLoading else {
            errorMessage = loadError ?? (isLoading ? "Document is still loading." : "This file is read-only and cannot be saved.")
            return false
        }
        let stdDestination = EditorFileNode.standardize(destinationURL)
        let name = stdDestination.lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name != ".", name != ".." else {
            errorMessage = "Invalid file name."
            return false
        }
        let shouldClose = pendingCloseAfterConflictResolution
        do {
            try FileManager.default.createDirectory(at: stdDestination.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = Data(text.utf8)
            try data.write(to: stdDestination, options: [.atomic])
            fileURL = stdDestination
            filenameDraft = stdDestination.lastPathComponent
            savedText = text
            diskSnapshot = EmbeddedEditorFileSnapshot.capture(at: stdDestination, data: data)
            externalConflict = nil
            pendingCloseAfterConflictResolution = false
            isEditingFilename = false
            errorMessage = nil
            onDidSave?(stdDestination)
            if shouldClose {
                onRequestClose?()
            }
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    @discardableResult
    public func presentSaveAsPanel() -> Bool {
        let panel = NSSavePanel()
        panel.title = "Save Copy As"
        panel.prompt = "Save As"
        panel.canCreateDirectories = true
        let baseDir = fileURL?.deletingLastPathComponent() ?? targetDirectory
        panel.directoryURL = baseDir
        let baseName = fileURL?.lastPathComponent ?? filenameDraft
        let ext = (baseName as NSString).pathExtension
        let stem = ext.isEmpty ? baseName : (baseName as NSString).deletingPathExtension
        panel.nameFieldStringValue = ext.isEmpty ? "\(stem) copy" : "\(stem) copy.\(ext)"
        if panel.runModal() == .OK, let chosenURL = panel.url {
            return saveAs(to: chosenURL)
        }
        return false
    }

    public func cancelExternalConflict() {
        externalConflict = nil
        pendingCloseAfterConflictResolution = false
    }

    public enum ConflictResolutionAction: Equatable, Sendable {
        case reload
        case overwrite
        case saveAs(URL?)
        case cancel
    }

    /// Saves before closing a window or quitting the app, routing external conflicts through
    /// an explicit resolution handler instead of silently overwriting disk changes.
    /// Returns `true` only when it is safe to proceed with closing/quitting.
    public func resolveSaveForCloseOrQuit(
        promptConflict: (EmbeddedEditorExternalConflict) -> ConflictResolutionAction
    ) -> Bool {
        switch saveWithResult(forceOverwrite: false) {
        case .saved:
            return true
        case let .conflict(conflict):
            switch promptConflict(conflict) {
            case .overwrite:
                return save(forceOverwrite: true)
            case let .saveAs(explicitURL):
                if let explicitURL {
                    return saveAs(to: explicitURL)
                }
                return presentSaveAsPanel()
            case .reload:
                _ = reloadFromDisk()
                return false
            case .cancel:
                cancelExternalConflict()
                return false
            }
        case .failed:
            return false
        }
    }

    /// Presents a native AppKit modal alert for resolving an external-edit conflict during window close or app quit.
    public static func promptConflictAlert(for conflict: EmbeddedEditorExternalConflict) -> ConflictResolutionAction {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = conflict.title
        alert.informativeText = conflict.message
        alert.addButton(withTitle: "Save As…")
        alert.addButton(withTitle: "Overwrite")
        if conflict.canReload {
            alert.addButton(withTitle: "Reload")
            alert.addButton(withTitle: "Cancel")
            switch alert.runModal() {
            case .alertFirstButtonReturn:
                return .saveAs(nil)
            case .alertSecondButtonReturn:
                return .overwrite
            case .alertThirdButtonReturn:
                return .reload
            default:
                return .cancel
            }
        } else {
            alert.addButton(withTitle: "Cancel")
            switch alert.runModal() {
            case .alertFirstButtonReturn:
                return .saveAs(nil)
            case .alertSecondButtonReturn:
                return .overwrite
            default:
                return .cancel
            }
        }
    }

    public func requestClose() {
        if isDirty {
            showUnsavedCloseConfirm = true
        } else {
            onRequestClose?()
        }
    }

    public func discardAndClose() {
        showUnsavedCloseConfirm = false
        externalConflict = nil
        pendingCloseAfterConflictResolution = false
        onRequestClose?()
    }

    public func copyPath() {
        let raw = fileURL?.path ?? targetDirectory.appendingPathComponent(filenameDraft).path
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(raw, forType: .string)
        copiedPathFeedback = true
        feedbackTask?.cancel()
        feedbackTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1200))
            guard !Task.isCancelled else { return }
            self?.copiedPathFeedback = false
        }
    }

    public func focusSearch() {
        if !isFindBarVisible {
            DotfilesMotion.withReducedMotion(
                DotfilesMotion.systemReduceMotion,
                animation: DotfilesMotion.springQuick
            ) {
                isFindBarVisible = true
            }
        }
        searchFocusTrigger &+= 1
    }

    public func toggleFindBar() {
        DotfilesMotion.withReducedMotion(
            DotfilesMotion.systemReduceMotion,
            animation: DotfilesMotion.springQuick
        ) {
            isFindBarVisible.toggle()
        }
        if isFindBarVisible {
            searchFocusTrigger &+= 1
        }
    }

    public func closeFindBar() {
        DotfilesMotion.withReducedMotion(
            DotfilesMotion.systemReduceMotion,
            animation: DotfilesMotion.springQuick
        ) {
            isFindBarVisible = false
        }
    }

    public func findNext() {
        guard searchMatchCount > 0 else { return }
        activeSearchMatchIndex = (activeSearchMatchIndex + 1) % searchMatchCount
    }

    public func findPrevious() {
        guard searchMatchCount > 0 else { return }
        activeSearchMatchIndex = (activeSearchMatchIndex - 1 + searchMatchCount) % searchMatchCount
    }

    public func adjustFontSize(delta: CGFloat) {
        fontSize = min(max(fontSize + delta, 10), 26)
        persistFontSize()
    }

    public func resetFontSize() {
        fontSize = 12.5
        persistFontSize()
    }

    private func persistFontSize() {
        var state = stateStore.load()
        state.fontSize = Double(fontSize)
        try? stateStore.save(state)
    }
}

public struct EmbeddedEditorView: View {
    @Bindable var model: EmbeddedEditorModel
    let theme: EditorThemePalette
    let isFocused: Bool
    let onActivate: (() -> Void)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @StateObject private var copyHoverModel = DotfilesHoverModel()

    public init(
        model: EmbeddedEditorModel,
        theme: EditorThemePalette,
        isFocused: Bool = true,
        onActivate: (() -> Void)? = nil
    ) {
        self.model = model
        self.theme = theme
        self.isFocused = isFocused
        self.onActivate = onActivate
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Header bar with inline filename editing, Find, Save, Save & Close, Close
            HStack(spacing: 6) {
                Image(systemName: "doc.text")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(isFocused ? theme.accentForegroundColor : theme.fgMutedColor)

                if model.isEditingFilename {
                    InlineFilenameTextField(
                        text: $model.filenameDraft,
                        theme: theme,
                        autoFocus: true,
                        selectStemOnly: true,
                        onCommit: {
                            model.isEditingFilename = false
                            model.errorMessage = nil
                            model.editorFocusTrigger &+= 1
                        },
                        onCancel: {
                            model.isEditingFilename = false
                            model.editorFocusTrigger &+= 1
                        }
                    )
                    .frame(minWidth: 110, maxWidth: 220, maxHeight: 20)
                    .padding(.horizontal, 6)
                    .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(theme.bgDimColor))
                    .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(theme.accentColor.opacity(0.85), lineWidth: 1.5))
                } else if model.fileURL == nil {
                    Button {
                        model.isEditingFilename = true
                    } label: {
                        HStack(spacing: 5) {
                            Text(model.filenameDraft)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(theme.fgOnBgDimColor)
                                .lineLimit(1)
                            if model.isDirty {
                                Circle()
                                    .fill(theme.statusForegroundColor(for: .orange))
                                    .frame(width: 6, height: 6)
                                    .accessibilityLabel("Unsaved changes")
                            }
                        }
                        .padding(.horizontal, 6)
                        .frame(height: 24)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(
                        DotfilesPlainFocusButtonStyle(
                            theme: theme,
                            cornerRadius: DotfilesDesignTokens.controlRadius,
                            hoverTint: theme.sidebarHoverColor
                        )
                    )
                    .accessibilityLabel("Rename file \(model.filenameDraft)")
                    .help("Click to rename before saving")
                } else {
                    HStack(spacing: 5) {
                        Text(model.filenameDraft)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(theme.fgOnBgDimColor)
                            .lineLimit(1)
                        if model.isDirty {
                            Circle()
                                .fill(theme.statusForegroundColor(for: .orange))
                                .frame(width: 6, height: 6)
                                .accessibilityLabel("Unsaved changes")
                        }
                    }
                    .help(model.filenameDraft)
                }

                Spacer(minLength: 8)

                DotfilesIconButton(
                    systemName: "magnifyingglass",
                    tooltip: model.isFindBarVisible ? "Hide Find (⌘F)" : "Find in File (⌘F)",
                    accessibilityLabel: model.isFindBarVisible ? "Hide Find" : "Find in File",
                    isActive: model.isFindBarVisible,
                    size: .inline,
                    iconSize: 10.5,
                    surface: .bgDim,
                    theme: theme
                ) {
                    onActivate?()
                    model.toggleFindBar()
                }

                Button("Save") {
                    _ = model.save()
                }
                .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
                .disabled(model.isReadOnly || model.isLoading)
                .help(model.isLoading ? "Loading document…" : (model.isReadOnly ? "Read-only document cannot be saved" : "Save (⌘S)"))

                Button("Save & Close") {
                    model.saveAndClose()
                }
                .buttonStyle(SuiteButtonStyle(.primary, size: .compact, theme: theme))
                .disabled(model.isReadOnly || model.isLoading)
                .help(model.isLoading ? "Loading document…" : (model.isReadOnly ? "Read-only document cannot be saved" : "Save and restore Files layout (⇧⌘S)"))

                DotfilesIconButton(
                    systemName: "xmark",
                    tooltip: "Close Editor (⌘W)",
                    accessibilityLabel: "Close Editor",
                    isDestructive: true,
                    size: .inline,
                    iconSize: 10,
                    surface: .bgDim,
                    theme: theme
                ) {
                    model.requestClose()
                }
            }
            .padding(.horizontal, 8)
            .frame(height: DotfilesDesignTokens.paneTabBarHeight)
            .background(isFocused || reduceTransparency ? theme.bgDimColor : theme.bgDimColor.opacity(0.82))
            .overlay(alignment: .bottom) {
                DotfilesDivider(theme: theme)
            }

            // Compact path sub-bar
            HStack(spacing: 6) {
                Button {
                    model.copyPath()
                } label: {
                    Image(systemName: model.copiedPathFeedback ? "checkmark" : "doc.on.doc")
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(
                            model.copiedPathFeedback
                                ? theme.statusForegroundColor(for: .green)
                                : (copyHoverModel.isHovered ? theme.fgOnBg1Color : theme.fgMutedColor)
                        )
                        .frame(
                            minWidth: DotfilesDesignTokens.inlineIconHitSize.width,
                            minHeight: DotfilesDesignTokens.inlineIconHitSize.height
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(
                    DotfilesPlainFocusButtonStyle(
                        theme: theme,
                        cornerRadius: DotfilesDesignTokens.controlRadius,
                        hoverTint: theme.cardRowHoverColor
                    )
                )
                .accessibilityLabel("Copy File Path")
                .help("Copy Path")
                .onHover { copyHoverModel.isHovered = $0 }

                Text(model.displayPath)
                    .font(DotfilesTypography.mono)
                    .foregroundStyle(theme.fgMutedColor)
                    .lineLimit(1)
                    .truncationMode(.head)
                    .help(model.displayPath)

                Spacer()
            }
            .padding(.horizontal, 8)
            .frame(height: DotfilesDesignTokens.tableHeaderHeight)
            .background(theme.bgColor)
            .overlay(alignment: .bottom) {
                DotfilesDivider(theme: theme, subtle: true)
                    .allowsHitTesting(false)
            }

            if model.isFindBarVisible {
                findBar
                    .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
            }

            if let loadError = model.loadError {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.statusForegroundColor(for: .red))
                    Text(loadError)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(theme.statusForegroundColor(for: .red))
                        .lineLimit(2)
                        .help(loadError)
                    Spacer()
                    DotfilesStatusPill("Read-Only", semantic: .red, systemImage: "lock.fill", theme: theme)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(theme.redColor.opacity(0.14))
                .overlay(alignment: .bottom) {
                    Rectangle().fill(theme.redColor.opacity(0.35)).frame(height: 1)
                }
            } else if let conflict = model.externalConflict {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 11.5))
                            .foregroundStyle(theme.statusForegroundColor(for: .orange))
                        Text(conflict.title)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(theme.statusForegroundColor(for: .orange))
                        Spacer()
                    }
                    Text(conflict.message)
                        .font(.system(size: 11))
                        .foregroundStyle(theme.fgOnBgColor)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 6) {
                        if conflict.canReload {
                            Button("Reload") {
                                _ = model.reloadFromDisk()
                            }
                            .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
                            .help("Discard local edits and reload the file from disk")
                        }
                        Button("Save As…") {
                            _ = model.presentSaveAsPanel()
                        }
                        .buttonStyle(SuiteButtonStyle(.primary, size: .compact, theme: theme))
                        .help("Save your changes to a new file without overwriting disk changes")
                        Button("Overwrite") {
                            _ = model.overwriteAfterConflict()
                        }
                        .buttonStyle(SuiteButtonStyle(.dangerSubtle, size: .compact, theme: theme))
                        .help("Explicitly overwrite the file on disk with your editor buffer")
                        Spacer()
                        Button("Cancel") {
                            model.cancelExternalConflict()
                        }
                        .buttonStyle(SuiteButtonStyle(.ghost, size: .compact, theme: theme))
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(theme.orangeColor.opacity(0.14))
                .overlay(alignment: .bottom) {
                    Rectangle().fill(theme.orangeColor.opacity(0.38)).frame(height: 1)
                }
            } else if let errorMessage = model.errorMessage {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.statusForegroundColor(for: .red))
                    Text(errorMessage)
                        .font(.system(size: 11))
                        .foregroundStyle(theme.statusForegroundColor(for: .red))
                        .lineLimit(1)
                    Spacer()
                    Button("Dismiss") { model.errorMessage = nil }
                        .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
                }
                .padding(.horizontal, 10)
                .frame(height: 28)
                .background(theme.redColor.opacity(0.12))
            }

            // Main editor surface (numbered lines + live syntax highlighting)
            if model.isLoading {
                VStack(spacing: 10) {
                    ProgressView()
                        .scaleEffect(0.8)
                    Text("Loading \(model.filenameDraft)…")
                        .font(.system(size: 12))
                        .foregroundStyle(theme.fgMutedColor)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(theme.bgColor)
            } else {
                CodeTextView(
                    text: Binding(
                        get: { model.text },
                        set: {
                            guard !model.isReadOnly && !model.isLoading else { return }
                            model.text = $0
                        }
                    ),
                    language: model.effectiveLanguage,
                    theme: theme,
                    fontSize: model.fontSize,
                    wordWrap: model.wordWrap,
                    isReadOnly: model.isReadOnly || model.isLoading,
                    searchQuery: model.isFindBarVisible ? model.searchQuery : "",
                    activeSearchMatchIndex: model.activeSearchMatchIndex,
                    focusTrigger: model.editorFocusTrigger,
                    onCursorChange: { line, col in
                        model.cursorLine = line
                        model.cursorColumn = col
                    },
                    onSearchMatchCountChanged: { count in
                        if model.searchMatchCount != count {
                            model.searchMatchCount = count
                        }
                    }
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
            }

            // Status bar
            statusBar
        }
        .background(theme.bgColor)
        .clipShape(RoundedRectangle(cornerRadius: DotfilesDesignTokens.paneRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DotfilesDesignTokens.paneRadius, style: .continuous)
                .strokeBorder(
                    isFocused ? theme.accentColor.opacity(0.65) : theme.cardBorderColor,
                    lineWidth: isFocused ? 1.5 : 1
                )
                .allowsHitTesting(false)
        )
        .background(
            EditorPaneActivationOverlay(isEnabled: onActivate != nil) {
                onActivate?()
            }
        )
        .confirmationDialog(
            "Unsaved Changes",
            isPresented: $model.showUnsavedCloseConfirm,
            titleVisibility: .visible
        ) {
            Button("Save & Close") { model.saveAndClose() }
            Button("Discard Changes", role: .destructive) { model.discardAndClose() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Save “\(model.filenameDraft)” before closing?")
        }
    }

    private var statusBar: some View {
        let statusLabel: String
        let statusColor: Color
        if model.isLoading {
            statusLabel = "Loading…"
            statusColor = theme.fgMutedColor
        } else if model.isReadOnly {
            statusLabel = "Read-Only"
            statusColor = theme.statusForegroundColor(for: .red)
        } else if model.isDirty {
            statusLabel = "Unsaved"
            statusColor = theme.statusForegroundColor(for: .orange)
        } else if model.fileURL == nil {
            statusLabel = "Untitled"
            statusColor = theme.fgMutedColor
        } else {
            statusLabel = "Saved"
            statusColor = theme.statusForegroundColor(for: .green)
        }

        return HStack(spacing: 12) {
            Text("Ln \(model.cursorLine), Col \(model.cursorColumn)")
                .font(DotfilesTypography.statusBar.monospacedDigit())
                .foregroundStyle(theme.fgMutedColor)

            Text("\(model.lineCount) lines")
                .font(DotfilesTypography.statusBar.monospacedDigit())
                .foregroundStyle(theme.fgMutedColor)

            Spacer()

            Menu {
                Button("Auto-Detect") { model.languageOverride = nil }
                Divider()
                ForEach(EditorLanguage.allCases) { lang in
                    Button(lang.displayName) { model.languageOverride = lang }
                }
            } label: {
                Text(model.effectiveLanguage.displayName)
                    .font(DotfilesTypography.statusBar.weight(.medium))
                    .foregroundStyle(theme.fgOnBgColor)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .accessibilityLabel("Syntax language: \(model.effectiveLanguage.displayName)")

            Text(statusLabel)
                .font(DotfilesTypography.statusBar.weight(.medium))
                .foregroundStyle(statusColor)
        }
        .padding(.horizontal, 12)
        .frame(height: DotfilesDesignTokens.paneStatusBarHeight)
        .background(theme.bgColor)
        .overlay(alignment: .top) {
            DotfilesDivider(theme: theme)
                .allowsHitTesting(false)
        }
    }

    private var findBar: some View {
        let hasMatches = model.searchMatchCount > 0

        return HStack(spacing: 6) {
            DotfilesSearchContainer(
                text: $model.searchQuery,
                placeholder: "Find in file",
                theme: theme,
                focusTrigger: model.searchFocusTrigger,
                onSubmit: { model.findNext() }
            )
            .frame(minWidth: 130, idealWidth: 185, maxWidth: 240)

            if !model.searchQuery.isEmpty {
                if hasMatches {
                    let displayIdx = ((model.activeSearchMatchIndex % model.searchMatchCount) + model.searchMatchCount) % model.searchMatchCount
                    Text("\(displayIdx + 1)/\(model.searchMatchCount)")
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(theme.fgMutedColor)
                        .lineLimit(1)
                } else {
                    Text("0/0 · No matches")
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(theme.statusForegroundColor(for: .orange))
                        .lineLimit(1)
                }
            }

            HStack(spacing: 2) {
                DotfilesIconButton(
                    systemName: "chevron.up",
                    tooltip: "Previous Match (⇧⌘G)",
                    accessibilityLabel: "Previous match",
                    size: .inline,
                    iconSize: 10.5,
                    surface: .bgDim,
                    theme: theme
                ) {
                    model.findPrevious()
                }
                .disabled(!hasMatches)

                DotfilesIconButton(
                    systemName: "chevron.down",
                    tooltip: "Next Match (⌘G)",
                    accessibilityLabel: "Next match",
                    size: .inline,
                    iconSize: 10.5,
                    surface: .bgDim,
                    theme: theme
                ) {
                    model.findNext()
                }
                .disabled(!hasMatches)
            }

            Spacer(minLength: 4)

            DotfilesIconButton(
                systemName: "xmark",
                tooltip: "Close Find Bar",
                accessibilityLabel: "Close Find Bar",
                size: .inline,
                iconSize: 10.5,
                surface: .bgDim,
                theme: theme
            ) {
                model.closeFindBar()
            }
        }
        .padding(.horizontal, 8)
        .frame(height: DotfilesDesignTokens.subBarHeight)
        .background(theme.bgDimColor)
        .overlay(alignment: .bottom) {
            DotfilesDivider(theme: theme)
        }
    }
}
