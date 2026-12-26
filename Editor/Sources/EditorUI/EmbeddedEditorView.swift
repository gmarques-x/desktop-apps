import AppKit
import EditorCore
import SwiftUI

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
                self.lineCount = 1
                self.isLoading = true
                Task.detached(priority: .userInitiated) {
                    let loaded = EditorTabModel.readFileSync(at: stdExisting)
                    await MainActor.run { [weak self] in
                        guard let self else { return }
                        self.text = loaded.text
                        self.savedText = loaded.text
                        self.lineCount = EditorTextMetrics.lineCount(in: loaded.text)
                        self.loadError = loaded.loadError
                        self.isLoading = false
                    }
                }
            } else {
                let loaded = EditorTabModel.readFileSync(at: stdExisting)
                self.text = loaded.text
                self.savedText = loaded.text
                self.lineCount = EditorTextMetrics.lineCount(in: loaded.text)
                self.loadError = loaded.loadError
            }
            self.editorFocusTrigger = 1
        } else {
            self.filenameDraft = defaultFilename
            self.isEditingFilename = true
            self.text = ""
            self.savedText = ""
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

    @discardableResult
    public func save() -> Bool {
        guard !isReadOnly && !isLoading else {
            errorMessage = loadError ?? (isLoading ? "Document is still loading." : "This file is read-only and cannot be saved.")
            return false
        }

        let trimmed = filenameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != ".", trimmed != "..", !trimmed.contains("/"), !trimmed.contains(":") else {
            errorMessage = (trimmed == "." || trimmed == "..")
                ? "Invalid file name."
                : "Filename cannot be empty or contain “/” or “:”."
            isEditingFilename = true
            return false
        }

        let destination = fileURL ?? targetDirectory.appendingPathComponent(trimmed)
        if fileURL == nil && FileManager.default.fileExists(atPath: destination.path) {
            errorMessage = "A file named “\(trimmed)” already exists in this folder."
            isEditingFilename = true
            return false
        }

        do {
            try FileManager.default.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: destination, atomically: true, encoding: .utf8)
            fileURL = EditorFileNode.standardize(destination)
            filenameDraft = destination.lastPathComponent
            savedText = text
            isEditingFilename = false
            errorMessage = nil
            onDidSave?(destination)
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    public func saveAndClose() {
        if save() {
            onRequestClose?()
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
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(theme.fgMutedColor)
                    .lineLimit(1)
                    .truncationMode(.head)
                    .help(model.displayPath)

                Spacer()
            }
            .padding(.horizontal, 8)
            .frame(height: DotfilesDesignTokens.tableHeaderHeight)
            .background(reduceTransparency ? theme.bg1Color : theme.bg1Color.opacity(0.55))
            .overlay(alignment: .bottom) {
                DotfilesDivider(theme: theme, subtle: true)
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
                    lineWidth: isFocused ? 1.25 : 1
                )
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

        return HStack(spacing: 10) {
            Text("Ln \(model.cursorLine), Col \(model.cursorColumn)")
                .font(.system(size: 10.5).monospacedDigit())
                .foregroundStyle(theme.fgMutedColor)

            Text("\(model.lineCount) lines")
                .font(.system(size: 10.5).monospacedDigit())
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
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(theme.fgOnBgDimColor)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .accessibilityLabel("Syntax language: \(model.effectiveLanguage.displayName)")

            Text(statusLabel)
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(statusColor)
        }
        .padding(.horizontal, 10)
        .frame(height: DotfilesDesignTokens.paneStatusBarHeight)
        .background(reduceTransparency ? theme.bgDimColor : theme.bgDimColor.opacity(0.82))
        .overlay(alignment: .top) {
            DotfilesDivider(theme: theme, subtle: true)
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
