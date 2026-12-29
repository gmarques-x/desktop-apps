import AppKit
import NotesCore
import Observation
import SwiftUI
import UniformTypeIdentifiers

@MainActor
@Observable
public final class PageEditorViewModel {
    public var focusedBlockID: UUID?
    public var focusRequestToken: UInt64 = 0
    public var focusCaretTarget: BlockCaretTarget = .end
    public var selectedBlockIDs: Set<UUID> = []
    public var selectionRange: NSRange = NSRange(location: 0, length: 0)
    public var slashQuery: String?
    public var slashBlockID: UUID?
    public var slashSelectedIndex: Int = 0
    public var wikiAutocomplete: NotesWikiLinkHelper.WikiLinkAutocompleteMatch?
    public var wikiBlockID: UUID?
    public var wikiSelectedIndex: Int = 0
    public var draggingBlockID: UUID?
    public var titleDraft: String = ""
    public var isTitleDirty: Bool = false
    public var pendingFocusFirstBlockAfterRename: Bool = false
    public var lastPageURL: URL?
    public var highlightedOutlineBlockID: UUID?
    public var linkPromptVisible: Bool = false
    public var linkPromptURL: String = ""
    public var linkTargetBlockID: UUID?
    public var linkTargetRange: NSRange = NSRange(location: 0, length: 0)
    public var findMatchIndex: Int = 0
    public var lightboxImage: (url: URL, alt: String)?

    @ObservationIgnored private var outlineHighlightTask: Task<Void, Never>?

    public init() {}

    public var canAcceptEditorPaste: Bool {
        lightboxImage == nil && !linkPromptVisible
    }

    public static func canCommitImages(
        forPageURL pageURL: URL,
        selectedPageURL: URL?,
        hasActiveDocument: Bool
    ) -> Bool {
        hasActiveDocument && selectedPageURL == pageURL
    }

    public func requestFocus(blockID: UUID, caret: BlockCaretTarget = .end) {
        selectedBlockIDs.removeAll()
        focusedBlockID = blockID
        focusCaretTarget = caret
        focusRequestToken &+= 1
    }

    public func updateTitleDraft(_ newValue: String, for pageURL: URL) {
        guard lastPageURL == pageURL else { return }
        if titleDraft != newValue {
            titleDraft = newValue
            isTitleDirty = true
        }
    }

    /// Returns a validated rename target ONLY when the draft was edited for this exact page
    /// and the store is still viewing this page (prevents stale title renames on page switches).
    public func pendingTitleRename(
        for pageURL: URL,
        selectedPageURL: URL?,
        activeDocumentTitle: String?
    ) -> String? {
        guard isTitleDirty,
              lastPageURL == pageURL,
              selectedPageURL == pageURL else {
            return nil
        }
        let trimmed = titleDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != activeDocumentTitle else {
            return nil
        }
        return trimmed
    }

    public func markTitleRenameCommitted() {
        isTitleDirty = false
    }

    public func highlightOutlineBlock(_ blockID: UUID) {
        outlineHighlightTask?.cancel()
        highlightedOutlineBlockID = blockID
        outlineHighlightTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(1200))
            guard !Task.isCancelled else { return }
            if self?.highlightedOutlineBlockID == blockID {
                self?.highlightedOutlineBlockID = nil
            }
        }
    }

    public static func insertingImageBlocks(
        _ imageBlocks: [MarkdownBlock],
        into document: MarkdownDocument,
        targetBlockID: UUID?,
        forceReplaceTarget: Bool = false
    ) -> (document: MarkdownDocument, focusBlockID: UUID) {
        var updated = document
        guard !imageBlocks.isEmpty else {
            let fallback = targetBlockID ?? updated.blocks.last?.id ?? UUID()
            return (updated, fallback)
        }

        let trailingParagraph = MarkdownBlock(kind: .paragraph([]))

        if let targetBlockID,
           let idx = updated.blocks.firstIndex(where: { $0.id == targetBlockID }) {
            let isEmptyParagraph: Bool = {
                if case let .paragraph(spans) = updated.blocks[idx].kind {
                    return spans.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                }
                return false
            }()

            if forceReplaceTarget || isEmptyParagraph {
                updated.blocks.remove(at: idx)
                updated.blocks.insert(contentsOf: imageBlocks, at: idx)
                updated.blocks.insert(trailingParagraph, at: idx + imageBlocks.count)
            } else {
                updated.blocks.insert(contentsOf: imageBlocks, at: idx + 1)
                updated.blocks.insert(trailingParagraph, at: idx + 1 + imageBlocks.count)
            }
            return (updated, trailingParagraph.id)
        }

        if let last = updated.blocks.last,
           case let .paragraph(spans) = last.kind,
           spans.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            updated.blocks.removeLast()
        }
        updated.blocks.append(contentsOf: imageBlocks)
        updated.blocks.append(trailingParagraph)
        return (updated, trailingParagraph.id)
    }

    public static func matchingBlockIDs(in document: MarkdownDocument, query: String) -> [UUID] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        return document.blocks.compactMap { block in
            let text = block.kind.plainText
            return text.localizedCaseInsensitiveContains(trimmed) ? block.id : nil
        }
    }

    public func syncPage(url: URL, title: String) {
        if lastPageURL != url {
            lastPageURL = url
            titleDraft = title
            isTitleDirty = false
            focusedBlockID = nil
            focusCaretTarget = .end
            selectionRange = NSRange(location: 0, length: 0)
            selectedBlockIDs.removeAll()
            slashQuery = nil
            slashBlockID = nil
            wikiAutocomplete = nil
            wikiBlockID = nil
            wikiSelectedIndex = 0
            draggingBlockID = nil
            linkPromptVisible = false
            lightboxImage = nil
            highlightedOutlineBlockID = nil
            outlineHighlightTask?.cancel()
        } else if !isTitleDirty && titleDraft != title {
            titleDraft = title
        }
    }
}

public struct PageEditorView: View {
    @Bindable var store: NotesWorkspaceStore
    let pageURL: URL
    let theme: NotesThemePalette
    @StateObject private var vmHolder = ViewModelHolder()
    @FocusState private var isTitleFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(store: NotesWorkspaceStore, pageURL: URL, theme: NotesThemePalette) {
        self.store = store
        self.pageURL = pageURL
        self.theme = theme
    }

    private var vm: PageEditorViewModel { vmHolder.model }
    private var reorder: BlockReorderController { vmHolder.reorder }

    public var body: some View {
        let doc = store.activeDocument ?? MarkdownDocument(title: NotesLibraryStore.displayTitle(for: pageURL), blocks: [])
        let typography = NotesEditorTypography(editorFontSize: store.editorFontSize)
        let checklistProgress = NotesChecklistMetrics.analyze(blocks: doc.blocks)

        VStack(spacing: 0) {
            if store.externalConflictDetected {
                DotfilesBannerCard(
                    title: "This page changed on disk",
                    message: "Reload to see external edits, or keep your local version.",
                    systemImage: "exclamationmark.triangle",
                    semantic: .orange,
                    theme: theme
                ) {
                    HStack(spacing: 8) {
                        Button("Reload") { store.reloadActivePageFromDisk() }
                            .buttonStyle(.plain)
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(theme.statusForegroundColor(for: .orange))
                        Button("Keep Mine") { store.dismissConflictKeepMine() }
                            .buttonStyle(.plain)
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(theme.fgMutedColor)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
            }

            if store.pageFindVisible {
                let findMatches = PageEditorViewModel.matchingBlockIDs(in: doc, query: store.pageFindQuery)
                HStack(spacing: 8) {
                    DotfilesSearchContainer(
                        text: Binding(
                            get: { store.pageFindQuery },
                            set: {
                                store.pageFindQuery = $0
                                vm.findMatchIndex = 0
                            }
                        ),
                        placeholder: "Find in page",
                        theme: theme,
                        focusTrigger: store.pageFindFocusTrigger,
                        onSubmit: {
                            if !findMatches.isEmpty {
                                vm.findMatchIndex = (vm.findMatchIndex + 1) % findMatches.count
                            }
                        },
                        onCancel: {
                            store.pageFindVisible = false
                            store.pageFindQuery = ""
                            vm.findMatchIndex = 0
                        }
                    )
                    .frame(maxWidth: 280)

                    if !store.pageFindQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text(findMatches.isEmpty ? "No matches" : "\(min(vm.findMatchIndex + 1, findMatches.count)) of \(findMatches.count)")
                            .font(.system(size: 11, weight: .medium).monospacedDigit())
                            .foregroundStyle(theme.fgMutedColor)
                        DotfilesIconButton(systemName: "chevron.up", tooltip: "Previous Match", size: .inline, iconSize: 10, surface: .bg1, theme: theme) {
                            guard !findMatches.isEmpty else { return }
                            vm.findMatchIndex = (vm.findMatchIndex - 1 + findMatches.count) % findMatches.count
                        }
                        .disabled(findMatches.isEmpty)
                        DotfilesIconButton(systemName: "chevron.down", tooltip: "Next Match", size: .inline, iconSize: 10, surface: .bg1, theme: theme) {
                            guard !findMatches.isEmpty else { return }
                            vm.findMatchIndex = (vm.findMatchIndex + 1) % findMatches.count
                        }
                        .disabled(findMatches.isEmpty)
                    }

                    Spacer()
                    DotfilesIconButton(
                        systemName: "xmark",
                        tooltip: "Close Find",
                        size: .inline,
                        surface: .bg1,
                        theme: theme
                    ) {
                        store.pageFindVisible = false
                        store.pageFindQuery = ""
                        vm.findMatchIndex = 0
                    }
                }
                .padding(.horizontal, 16)
                .frame(height: DotfilesDesignTokens.subBarHeight + 6)
                .background(theme.bgDimColor)
                .overlay(alignment: .bottom) {
                    DotfilesDivider(theme: theme, subtle: true)
                }
            }

            // Multi-block selection toolbar
            if vm.selectedBlockIDs.count > 1 {
                HStack(spacing: 12) {
                    Text("\(vm.selectedBlockIDs.count) blocks selected")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(theme.fgOnBg1Color)
                    Spacer()
                    Button("Copy") { copySelectedBlocks(doc: doc) }
                        .buttonStyle(.plain)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(theme.fgOnBg1Color)
                    Button("Delete", role: .destructive) { deleteSelectedBlocks(doc: doc) }
                        .buttonStyle(.plain)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(theme.statusForegroundColor(for: .red))
                    Button("Clear") { vm.selectedBlockIDs.removeAll() }
                        .buttonStyle(.plain)
                        .font(.system(size: 12))
                        .foregroundStyle(theme.fgMutedColor)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 8)
                .background(theme.bg1Color)
                .overlay(alignment: .bottom) { DotfilesDivider(theme: theme, subtle: true) }
            }

            ZStack(alignment: .top) {
                let findMatches = store.pageFindVisible ? PageEditorViewModel.matchingBlockIDs(in: doc, query: store.pageFindQuery) : []
                let findMatchSet = Set(findMatches)
                let activeFindBlockID = findMatches.isEmpty ? nil : findMatches[min(vm.findMatchIndex, findMatches.count - 1)]

                ScrollViewReader { scrollProxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 0) {
                            // Editorial serif Page Title (synced to filename on submit/blur, no divider)
                            TextField(
                                "Untitled",
                                text: Binding(
                                    get: { vm.lastPageURL == pageURL ? vm.titleDraft : doc.title },
                                    set: { vm.updateTitleDraft($0, for: pageURL) }
                                )
                            )
                            .textFieldStyle(.plain)
                            .font(.system(size: typography.titleSize, weight: .bold, design: .serif))
                            .tracking(-0.6)
                            .foregroundStyle(theme.fgOnBgColor)
                            .focused($isTitleFocused)
                            .padding(.leading, NotesEditorMetrics.gutterWidth + 12)
                            .padding(.bottom, 14)
                            .accessibilityLabel("Page title")
                            .onSubmit {
                                let didRenameToNewURL = commitTitleRename()
                                if didRenameToNewURL {
                                    vm.pendingFocusFirstBlockAfterRename = true
                                } else {
                                    focusFirstBlockOrCreate(doc: store.activeDocument ?? doc)
                                }
                            }
                            .onChange(of: isTitleFocused) { wasFocused, nowFocused in
                                if wasFocused && !nowFocused {
                                    _ = commitTitleRename()
                                }
                            }

                            // Empty-page writing invitation
                            if doc.blocks.isEmpty {
                                Button {
                                    appendEmptyParagraph()
                                } label: {
                                    Text("Start writing, or type '/' for blocks…")
                                        .font(.system(size: typography.bodySize))
                                        .foregroundStyle(theme.fgSubtleColor)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .padding(.vertical, 6)
                                }
                                .buttonStyle(.plain)
                                .padding(.leading, NotesEditorMetrics.gutterWidth + 12)
                                .accessibilityLabel("Start writing")
                            }

                            // Blocks
                            let numberedMap = computeNumberedIndices(blocks: doc.blocks)
                            VStack(alignment: .leading, spacing: 0) {
                                ForEach(Array(doc.blocks.enumerated()), id: \.element.id) { idx, block in
                                    let isSlashActiveOnBlock = (vm.slashQuery != nil && vm.slashBlockID == block.id && !reorder.isDragging)
                                    let isWikiActiveOnBlock = (vm.wikiAutocomplete != nil && vm.wikiBlockID == block.id && !reorder.isDragging)
                                    let isDraggedRow = reorder.isDraggingBlock(block.id)
                                    let displacement = reorder.displacement(forIndex: idx)
                                    VStack(alignment: .leading, spacing: 4) {
                                        BlockRowView(
                                            block: block,
                                            index: idx,
                                            numberedIndex: numberedMap[block.id] ?? 1,
                                            pageURL: pageURL,
                                            bodyFontSize: store.editorFontSize,
                                            headingChecklistStats: checklistProgress.headingStats[block.id],
                                            standaloneChecklistStats: checklistProgress.standaloneLeadStats[block.id],
                                            isFocused: vm.focusedBlockID == block.id,
                                            focusRequestToken: vm.focusRequestToken,
                                            focusCaretTarget: vm.focusCaretTarget,
                                            isSlashMenuActive: isSlashActiveOnBlock,
                                            isWikiMenuActive: isWikiActiveOnBlock,
                                            preserveSelectionWhenUnfocused: vm.linkPromptVisible && vm.linkTargetBlockID == block.id,
                                            isMultiSelected: vm.selectedBlockIDs.contains(block.id),
                                            isFindMatch: findMatchSet.contains(block.id),
                                            isActiveFindMatch: activeFindBlockID == block.id,
                                            isOutlineHighlighted: vm.highlightedOutlineBlockID == block.id,
                                            isFocusMode: store.focusMode,
                                            canMoveUp: idx > 0,
                                            canMoveDown: idx < doc.blocks.count - 1,
                                            isBeingDragged: isDraggedRow,
                                            isAnyDragActive: reorder.isDragging,
                                            store: store,
                                            theme: theme,
                                            onFocus: { shift in
                                                if shift {
                                                    if vm.selectedBlockIDs.isEmpty,
                                                       let current = vm.focusedBlockID,
                                                       current != block.id {
                                                        vm.selectedBlockIDs.insert(current)
                                                    }
                                                    if vm.selectedBlockIDs.contains(block.id) {
                                                        vm.selectedBlockIDs.remove(block.id)
                                                    } else {
                                                        vm.selectedBlockIDs.insert(block.id)
                                                    }
                                                } else {
                                                    vm.selectedBlockIDs.removeAll()
                                                    if vm.slashBlockID != block.id {
                                                        vm.slashQuery = nil
                                                        vm.slashBlockID = nil
                                                    }
                                                    if vm.wikiBlockID != block.id {
                                                        vm.wikiAutocomplete = nil
                                                        vm.wikiBlockID = nil
                                                    }
                                                    if block.kind.isTextEditable {
                                                        vm.focusedBlockID = block.id
                                                    }
                                                }
                                            },
                                            onUpdate: { newKind, coalesce in
                                                updateBlock(id: block.id, kind: newKind, coalesceKey: coalesce)
                                            },
                                            onSelectionChange: { range in
                                                if vm.focusedBlockID == block.id {
                                                    vm.selectionRange = range
                                                }
                                            },
                                            onPrefixConvert: { result in
                                                handlePrefixConvert(blockID: block.id, result: result)
                                            },
                                            onSlashTrigger: { query in
                                                if let query {
                                                    vm.slashBlockID = block.id
                                                    vm.slashQuery = query
                                                    vm.slashSelectedIndex = 0
                                                } else if vm.slashBlockID == block.id {
                                                    vm.slashQuery = nil
                                                    vm.slashBlockID = nil
                                                }
                                            },
                                            onWikiTrigger: { match in
                                                if let match {
                                                    if vm.wikiBlockID != block.id || vm.wikiAutocomplete?.query != match.query {
                                                        vm.wikiSelectedIndex = 0
                                                    }
                                                    vm.wikiBlockID = block.id
                                                    vm.wikiAutocomplete = match
                                                } else if vm.wikiBlockID == block.id {
                                                    vm.wikiAutocomplete = nil
                                                    vm.wikiBlockID = nil
                                                }
                                            },
                                            onSplit: { before, after in
                                                if let query = vm.slashQuery, vm.slashBlockID == block.id {
                                                    let matches = SlashCommandItem.filtered(query: query)
                                                    if let chosen = matches.indices.contains(vm.slashSelectedIndex) ? matches[vm.slashSelectedIndex] : matches.first {
                                                        applySlashCommand(chosen, onBlockID: block.id)
                                                        return
                                                    }
                                                }
                                                if let wikiMatch = vm.wikiAutocomplete, vm.wikiBlockID == block.id {
                                                    let candidates = WikiLinkAutocompletePopover.filteredCandidates(
                                                        books: store.books,
                                                        excludingPageURL: pageURL,
                                                        query: wikiMatch.query
                                                    )
                                                    if let chosen = candidates.indices.contains(vm.wikiSelectedIndex) ? candidates[vm.wikiSelectedIndex] : candidates.first {
                                                        applyWikiAutocomplete(chosen, match: wikiMatch, onBlockID: block.id)
                                                        return
                                                    }
                                                    vm.wikiAutocomplete = nil
                                                    vm.wikiBlockID = nil
                                                }
                                                splitBlock(id: block.id, before: before, after: after)
                                            },
                                            onMergePrevious: {
                                                mergeWithPrevious(blockID: block.id)
                                            },
                                            onMoveFocusUp: { preferredX in
                                                if let q = vm.slashQuery, vm.slashBlockID == block.id {
                                                    let count = SlashCommandItem.filtered(query: q).count
                                                    if count > 0 {
                                                        vm.slashSelectedIndex = (vm.slashSelectedIndex - 1 + count) % count
                                                        return
                                                    }
                                                }
                                                if let wikiMatch = vm.wikiAutocomplete, vm.wikiBlockID == block.id {
                                                    let count = WikiLinkAutocompletePopover.filteredCandidates(
                                                        books: store.books,
                                                        excludingPageURL: pageURL,
                                                        query: wikiMatch.query
                                                    ).count
                                                    if count > 0 {
                                                        vm.wikiSelectedIndex = (vm.wikiSelectedIndex - 1 + count) % count
                                                        return
                                                    }
                                                }
                                                moveFocus(from: idx, delta: -1, blocks: doc.blocks, caret: .visualLine(fromTop: false, x: preferredX))
                                            },
                                            onMoveFocusDown: { preferredX in
                                                if let q = vm.slashQuery, vm.slashBlockID == block.id {
                                                    let count = SlashCommandItem.filtered(query: q).count
                                                    if count > 0 {
                                                        vm.slashSelectedIndex = (vm.slashSelectedIndex + 1) % count
                                                        return
                                                    }
                                                }
                                                if let wikiMatch = vm.wikiAutocomplete, vm.wikiBlockID == block.id {
                                                    let count = WikiLinkAutocompletePopover.filteredCandidates(
                                                        books: store.books,
                                                        excludingPageURL: pageURL,
                                                        query: wikiMatch.query
                                                    ).count
                                                    if count > 0 {
                                                        vm.wikiSelectedIndex = (vm.wikiSelectedIndex + 1) % count
                                                        return
                                                    }
                                                }
                                                moveFocus(from: idx, delta: 1, blocks: doc.blocks, caret: .visualLine(fromTop: true, x: preferredX))
                                            },
                                            onMoveFocusLeft: {
                                                moveFocus(from: idx, delta: -1, blocks: doc.blocks, caret: .end)
                                            },
                                            onMoveFocusRight: {
                                                moveFocus(from: idx, delta: 1, blocks: doc.blocks, caret: .start)
                                            },
                                            onIndentChange: { delta in
                                                changeIndent(blockID: block.id, delta: delta)
                                            },
                                            onInsertBelow: {
                                                insertBlockBelow(index: idx)
                                            },
                                            onInsertBlock: { cmdID in
                                                insertBlock(commandID: cmdID, afterIndex: idx)
                                            },
                                            onDuplicate: {
                                                duplicateBlock(index: idx)
                                            },
                                            onMoveUp: {
                                                moveBlock(from: idx, to: max(0, idx - 1))
                                            },
                                            onMoveDown: {
                                                moveBlock(from: idx, to: min(doc.blocks.count - 1, idx + 1))
                                            },
                                            onDelete: {
                                                deleteBlock(id: block.id)
                                            },
                                            onTurnInto: { cmdID in
                                                turnInto(blockID: block.id, commandID: cmdID)
                                            },
                                            onMaximizeDiagram: { diagURL, diagTitle in
                                                store.openMaximizedDiagram(url: diagURL, title: diagTitle, returnToPageURL: pageURL)
                                            },
                                            onPasteImages: { sources in
                                                guard vm.canAcceptEditorPaste else { return }
                                                _ = insertImages(sources, targetBlockID: block.id)
                                            },
                                            onZoomImage: { imageURL, alt in
                                                NSApp.keyWindow?.makeFirstResponder(nil)
                                                vm.lightboxImage = (url: imageURL, alt: alt)
                                            },
                                            onCopyImage: { imageURL in
                                                if NotesImagePasteboard.copyImage(at: imageURL) {
                                                    store.showToast("Copied image")
                                                } else {
                                                    store.showToast("Could not copy image", isWarning: true)
                                                }
                                            },
                                            onDropImageURLs: { urls, rejectedCount in
                                                reorder.cancelDrag()
                                                vm.draggingBlockID = nil
                                                return handleDroppedImages(urls: urls, rejectedCount: rejectedCount, targetBlockID: block.id)
                                            },
                                            onOpenWikiLink: { targetTitle in
                                                store.openWikiLink(targetTitle)
                                            },
                                            onUndo: { store.undoActivePage() },
                                            onRedo: { store.redoActivePage() },
                                            onStartBlockDrag: { downScreenPoint in
                                                vm.slashQuery = nil
                                                vm.slashBlockID = nil
                                                vm.selectedBlockIDs.removeAll()
                                                let liveBlocks = store.activeDocument?.blocks ?? doc.blocks
                                                return reorder.beginDrag(
                                                    blockID: block.id,
                                                    pageURL: pageURL,
                                                    blocks: liveBlocks,
                                                    numberedIndex: numberedMap[block.id] ?? 1,
                                                    downScreenPoint: downScreenPoint
                                                )
                                            },
                                            onUpdateBlockDrag: { screenPoint in
                                                let liveBlocks = store.activeDocument?.blocks ?? doc.blocks
                                                reorder.updateDrag(screenPoint: screenPoint, blocks: liveBlocks)
                                            },
                                            onEndBlockDrag: { screenPoint in
                                                let liveBlocks = store.activeDocument?.blocks ?? doc.blocks
                                                reorder.finishDrag(
                                                    screenPoint: screenPoint,
                                                    currentPageURL: store.selectedEntry?.url,
                                                    blocks: liveBlocks
                                                ) { reordered in
                                                    commitReorderedBlocks(reordered)
                                                }
                                            },
                                            onCancelBlockDrag: {
                                                reorder.cancelDrag()
                                            }
                                        )

                                        if let q = vm.slashQuery, vm.slashBlockID == block.id, !reorder.isDragging {
                                            SlashCommandPopover(query: q, selectedIndex: vm.slashSelectedIndex, theme: theme) { item in
                                                applySlashCommand(item, onBlockID: block.id)
                                            }
                                            .padding(.leading, NotesEditorMetrics.gutterWidth + 12)
                                        } else if let wikiMatch = vm.wikiAutocomplete, vm.wikiBlockID == block.id, !reorder.isDragging {
                                            let candidates = WikiLinkAutocompletePopover.filteredCandidates(
                                                books: store.books,
                                                excludingPageURL: pageURL,
                                                query: wikiMatch.query
                                            )
                                            WikiLinkAutocompletePopover(
                                                query: wikiMatch.query,
                                                candidates: candidates,
                                                selectedIndex: vm.wikiSelectedIndex,
                                                theme: theme
                                            ) { chosen in
                                                applyWikiAutocomplete(chosen, match: wikiMatch, onBlockID: block.id)
                                            }
                                            .padding(.leading, NotesEditorMetrics.gutterWidth + 12)
                                        }
                                    }
                                    .offset(y: displacement)
                                    .animation(
                                        reorder.isDragging
                                            ? DotfilesMotion.animation(DotfilesMotion.springQuick, reduceMotion: reduceMotion)
                                            : nil,
                                        value: displacement
                                    )
                                    .background(BlockReorderAnchorView(registry: reorder.registry, role: .row(block.id)))
                                    .id(block.id)
                                }
                            }
                            .background(BlockReorderAnchorView(registry: reorder.registry, role: .container))
                            .overlay(alignment: .topLeading) {
                                if let session = reorder.activeSession {
                                    blockReorderDropSlot(height: session.draggedHeight)
                                        .offset(y: session.slotMinY)
                                        .animation(
                                            DotfilesMotion.animation(DotfilesMotion.springQuick, reduceMotion: reduceMotion),
                                            value: session.slotMinY
                                        )
                                        .allowsHitTesting(false)
                                }
                            }

                            // Accessible Insert block menu (matching design.html, hidden in focus mode)
                            if !store.focusMode {
                                insertBlockFooterMenu(blockCount: doc.blocks.count)
                                    .padding(.leading, NotesEditorMetrics.gutterWidth + 6)
                                    .padding(.top, 14)
                            }

                            // Backlinks footer (driven by store.backlinks)
                            if !store.backlinks.isEmpty {
                                backlinksFooterSection
                                    .padding(.leading, NotesEditorMetrics.gutterWidth + 12)
                                    .padding(.top, 28)
                            }

                            // Clickable trailing blank area to append a new paragraph seamlessly or drop images
                            Color.clear
                                .frame(maxWidth: .infinity, minHeight: 160)
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    appendEmptyParagraph()
                                }
                                .onDrop(of: [.fileURL], isTargeted: nil) { providers in
                                    BlockRowView.loadDroppedImageURLs(from: providers) { urls, rejectedCount in
                                        vm.draggingBlockID = nil
                                        _ = handleDroppedImages(urls: urls, rejectedCount: rejectedCount, targetBlockID: nil)
                                    }
                                }
                        }
                        .frame(
                            maxWidth: store.focusMode
                                ? NotesEditorMetrics.focusArticleMaxWidth
                                : NotesEditorMetrics.articleColumnMaxWidth,
                            alignment: .leading
                        )
                        .padding(.horizontal, NotesEditorMetrics.horizontalPadding)
                        .padding(.top, 34)
                        .padding(.bottom, 64)
                        .frame(maxWidth: .infinity)
                    }
                    .onAppear {
                        consumeOutlineTarget(scrollProxy: scrollProxy)
                    }
                    .onChange(of: activeFindBlockID) { _, matchID in
                        if let matchID {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                scrollProxy.scrollTo(matchID, anchor: .center)
                            }
                        }
                    }
                    .onChange(of: store.outlineTarget) { _, _ in
                        consumeOutlineTarget(scrollProxy: scrollProxy)
                    }
                    .onChange(of: pageURL) { _, _ in
                        DispatchQueue.main.async {
                            consumeOutlineTarget(scrollProxy: scrollProxy)
                        }
                    }
                }

                // Floating inline formatting bar overlaid without shifting scroll content
                if vm.focusedBlockID != nil && vm.selectionRange.length > 0 && !vm.linkPromptVisible && !reorder.isDragging {
                    formattingBar(doc: doc)
                        .padding(.top, 10)
                        .transition(.opacity)
                        .zIndex(20)
                }

                // Floating block preview following pointer during native drag reorder
                if let session = reorder.activeSession {
                    Color.clear
                        .overlay(alignment: .topLeading) {
                            BlockDragPreviewView(
                                block: session.block,
                                numberedIndex: session.numberedIndex,
                                bodyFontSize: store.editorFontSize,
                                theme: theme
                            )
                            .frame(width: session.floatingWidth, alignment: .leading)
                            .scaleEffect(reduceMotion ? 1.0 : 1.01, anchor: .center)
                            .offset(x: session.floatingX, y: session.floatingTopY)
                        }
                        .clipped()
                        .allowsHitTesting(false)
                        .zIndex(25)
                }

                if vm.linkPromptVisible {
                    linkPromptModal
                        .zIndex(30)
                }

                if let lightbox = vm.lightboxImage {
                    ImageLightboxView(
                        fileURL: lightbox.url,
                        alt: lightbox.alt,
                        theme: theme,
                        onCopy: {
                            if NotesImagePasteboard.copyImage(at: lightbox.url) {
                                store.showToast("Copied image")
                            } else {
                                store.showToast("Could not copy image", isWarning: true)
                            }
                        },
                        onReveal: {
                            store.revealInFinder(lightbox.url)
                        },
                        onDismiss: {
                            vm.lightboxImage = nil
                        }
                    )
                    .zIndex(40)
                }
            }
            .background(BlockReorderAnchorView(registry: reorder.registry, role: .viewport))
        }
        .background(theme.bgColor)
        .onAppear {
            vm.syncPage(url: pageURL, title: doc.title)
            wireStoreHooks()
            consumeDraftFocusIfNeeded()
        }
        .onChange(of: pageURL) { _, newURL in
            reorder.cancelDrag()
            let shouldFocusBodyAfterRename = vm.pendingFocusFirstBlockAfterRename
            vm.pendingFocusFirstBlockAfterRename = false
            isTitleFocused = false
            vm.syncPage(url: newURL, title: store.activeDocument?.title ?? NotesLibraryStore.displayTitle(for: newURL))
            wireStoreHooks()
            if shouldFocusBodyAfterRename {
                focusFirstBlockOrCreate(doc: store.activeDocument ?? MarkdownDocument(title: vm.titleDraft, blocks: []))
            } else {
                consumeDraftFocusIfNeeded()
            }
        }
        .onChange(of: doc.blocks.map(\.id)) { _, newIDs in
            let idSet = Set(newIDs)
            reorder.registry.pruneDeadRows(keeping: idSet)
            if let draggedID = reorder.activeSession?.blockID, !idSet.contains(draggedID) {
                reorder.cancelDrag()
            }
        }
        .onChange(of: store.draftFocusURL) { _, _ in
            consumeDraftFocusIfNeeded()
        }
        .onChange(of: doc.title) { _, newTitle in
            if vm.lastPageURL == pageURL && !vm.isTitleDirty {
                vm.titleDraft = newTitle
            }
        }
        .onDisappear {
            reorder.cancelDrag()
            if store.activeMode != .page {
                store.activePagePasteImageAction = nil
            }
        }
    }

    // MARK: - Insert Block Footer & Backlinks

    private func insertBlockFooterMenu(blockCount: Int) -> some View {
        let appendIndex = max(0, blockCount) - 1
        return Menu {
            Section("Text & Structure") {
                insertBlockMenuButton("paragraph", title: "Text", icon: "text.alignleft", afterIndex: appendIndex)
                insertBlockMenuButton("h1", title: "Heading 1", icon: "textformat.size.larger", afterIndex: appendIndex)
                insertBlockMenuButton("h2", title: "Heading 2", icon: "textformat.size", afterIndex: appendIndex)
                insertBlockMenuButton("h3", title: "Heading 3", icon: "textformat.size.smaller", afterIndex: appendIndex)
                insertBlockMenuButton("h4", title: "Heading 4", icon: "textformat", afterIndex: appendIndex)
                insertBlockMenuButton("quote", title: "Quote", icon: "text.quote", afterIndex: appendIndex)
                insertBlockMenuButton("callout", title: "Callout", icon: "info.circle", afterIndex: appendIndex)
                insertBlockMenuButton("toggle", title: "Toggle", icon: "chevron.right.square", afterIndex: appendIndex)
                insertBlockMenuButton("divider", title: "Divider", icon: "minus", afterIndex: appendIndex)
            }
            Section("Lists") {
                insertBlockMenuButton("checklist", title: "Checklist", icon: "checklist", afterIndex: appendIndex)
                insertBlockMenuButton("bullet", title: "Bullet List", icon: "list.bullet", afterIndex: appendIndex)
                insertBlockMenuButton("numbered", title: "Numbered List", icon: "list.number", afterIndex: appendIndex)
            }
            Section("Code & Media") {
                insertBlockMenuButton("code", title: "Code Block", icon: "chevron.left.forwardslash.chevron.right", afterIndex: appendIndex)
                insertBlockMenuButton("table", title: "Table", icon: "tablecells", afterIndex: appendIndex)
                insertBlockMenuButton("image", title: "Image…", icon: "photo", afterIndex: appendIndex)
                insertBlockMenuButton("diagram", title: "Diagram", icon: "point.3.connected.trianglepath.dotted", afterIndex: appendIndex)
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "plus")
                    .font(.system(size: 11.5, weight: .medium))
                Text("Insert block")
                    .font(.system(size: 12.5, weight: .medium))
            }
            .foregroundStyle(theme.fgMutedColor)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("Insert block")
        .help("Insert a block at the bottom of the page")
    }

    private func insertBlockMenuButton(_ commandID: String, title: String, icon: String, afterIndex: Int) -> some View {
        Button {
            insertBlock(commandID: commandID, afterIndex: afterIndex)
        } label: {
            Label(title, systemImage: icon)
        }
    }

    private var backlinksFooterSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            DotfilesDivider(theme: theme, subtle: true)

            HStack(spacing: 6) {
                Image(systemName: "link")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(theme.fgSubtleColor)
                    .accessibilityHidden(true)
                Text("Backlinks")
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(theme.fgMutedColor)
                Text("\(store.backlinks.count)")
                    .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(theme.fgSubtleColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1)
                    .background(Capsule().fill(theme.bg1Color))
            }

            DotfilesFlowLayout(spacing: 8, lineSpacing: 8) {
                ForEach(store.backlinks) { entry in
                    Button {
                        store.selectEntry(entry)
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: entry.isStandaloneDiagram ? "point.3.connected.trianglepath.dotted" : "doc.text")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(theme.accentForegroundColor)
                                .accessibilityHidden(true)
                            Text(entry.title)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(theme.fgOnBg1Color)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                                .fill(theme.bg1Color)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                                .strokeBorder(theme.cardBorderColor, lineWidth: 1)
                        )
                    }
                    .buttonStyle(
                        DotfilesPlainFocusButtonStyle(
                            theme: theme,
                            cornerRadius: DotfilesDesignTokens.controlRadius,
                            hoverTint: theme.cardRowHoverColor
                        )
                    )
                    .accessibilityLabel("Open backlink \(entry.title)")
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Backlinks")
    }

    private func formattingBar(doc: MarkdownDocument) -> some View {
        HStack(spacing: 4) {
            formatButton("bold", tooltip: "Bold (⌘B)") { applyFormat(.bold) }
            formatButton("italic", tooltip: "Italic (⌘I)") { applyFormat(.italic) }
            formatButton("chevron.left.forwardslash.chevron.right", tooltip: "Inline Code (⌘E)") { applyFormat(.code) }
            formatButton("strikethrough", tooltip: "Strikethrough (⇧⌘X)") { applyFormat(.strikethrough) }
            DotfilesDivider(theme: theme, axis: .vertical).frame(height: 14).padding(.horizontal, 2)
            formatButton("link", tooltip: "Add Link (⌘K)") { openLinkPrompt() }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                .fill(theme.bg1Color)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                .strokeBorder(theme.cardBorderColor, lineWidth: 1)
        )
        .shadow(color: theme.adaptiveShadowColor(darkOpacity: 0.25, lightOpacity: 0.12), radius: 8, y: 3)
    }

    private func formatButton(_ icon: String, tooltip: String, action: @escaping () -> Void) -> some View {
        DotfilesIconButton(
            systemName: icon,
            tooltip: tooltip,
            size: .inline,
            iconSize: 11.5,
            surface: .bg1,
            theme: theme,
            action: action
        )
    }

    private var linkPromptModal: some View {
        ZStack {
            Color.black.opacity(0.24)
                .ignoresSafeArea()
                .onTapGesture { vm.linkPromptVisible = false }
            VStack(alignment: .leading, spacing: 12) {
                Text("Insert Link")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(theme.fgOnBg1Color)
                TextField("https://example.com", text: Binding(
                    get: { vm.linkPromptURL },
                    set: { vm.linkPromptURL = $0 }
                ))
                .textFieldStyle(.roundedBorder)
                .onSubmit { applyPendingLink() }
                HStack {
                    Spacer()
                    Button("Cancel") { vm.linkPromptVisible = false }
                        .buttonStyle(.plain)
                        .foregroundStyle(theme.fgMutedColor)
                        .keyboardShortcut(.cancelAction)
                    Button("Apply") { applyPendingLink() }
                        .buttonStyle(.plain)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(theme.accentForegroundColor)
                }
            }
            .padding(16)
            .frame(width: 320)
            .background(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                    .fill(theme.bg1Color)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                    .strokeBorder(theme.cardBorderColor, lineWidth: 1)
            )
            .padding(.top, 90)
        }
    }

    // MARK: - Focus, Outline & Store Hooks

    private func consumeDraftFocusIfNeeded() {
        guard store.draftFocusURL == pageURL else { return }
        store.draftFocusURL = nil
        vm.focusedBlockID = nil
        DispatchQueue.main.async {
            isTitleFocused = true
        }
    }

    private func consumeOutlineTarget(scrollProxy: ScrollViewProxy) {
        guard let targetID = store.outlineTarget else { return }
        guard let doc = store.activeDocument,
              let block = doc.blocks.first(where: { $0.id == targetID }) else {
            return
        }
        store.outlineTarget = nil
        withAnimation(.easeInOut(duration: 0.22)) {
            scrollProxy.scrollTo(targetID, anchor: .top)
        }
        vm.highlightOutlineBlock(targetID)
        if block.kind.isTextEditable {
            vm.requestFocus(blockID: targetID, caret: .start)
        }
    }

    private func wireStoreHooks() {
        let boundPageURL = pageURL
        reorder.currentBlocksProvider = { [weak store] in
            store?.activeDocument?.blocks ?? []
        }
        store.activePageFormatAction = { style in
            applyFormat(style)
        }
        store.activePageLinkAction = {
            openLinkPrompt()
        }
        store.activePageCommitTitleAction = { [weak store, weak vmHolder] in
            guard let store, let vm = vmHolder?.model else { return }
            guard let newTitle = vm.pendingTitleRename(
                for: boundPageURL,
                selectedPageURL: store.selectedEntry?.url,
                activeDocumentTitle: store.activeDocument?.title
            ) else {
                return
            }
            vm.markTitleRenameCommitted()
            store.renameEntry(url: boundPageURL, kind: .page, to: newTitle)
        }
        store.activePagePasteImageAction = { [weak store, weak vmHolder] in
            guard let store, let vm = vmHolder?.model,
                  PageEditorViewModel.canCommitImages(
                      forPageURL: boundPageURL,
                      selectedPageURL: store.selectedEntry?.url,
                      hasActiveDocument: store.activeDocument != nil
                  ),
                  vm.canAcceptEditorPaste else {
                return false
            }
            let images = NotesImagePasteboard.extractImages()
            guard !images.isEmpty else { return false }
            return insertImages(images, targetBlockID: vm.focusedBlockID)
        }
        store.activeDiagramMaximizeRequest = {
            guard let doc = store.activeDocument else { return }
            let chapterURL = boundPageURL.deletingLastPathComponent()
            for block in doc.blocks {
                if case let .diagram(title, rel) = block.kind,
                   let url = NotesLibraryStore.validatedInlineDiagramURL(relativePath: rel, inChapter: chapterURL) {
                    store.openMaximizedDiagram(url: url, title: title.isEmpty ? "Diagram" : title, returnToPageURL: boundPageURL)
                    return
                }
            }
        }
    }

    @discardableResult
    private func commitTitleRename() -> Bool {
        guard let newTitle = vm.pendingTitleRename(
            for: pageURL,
            selectedPageURL: store.selectedEntry?.url,
            activeDocumentTitle: store.activeDocument?.title
        ) else {
            return false
        }
        let previousURL = pageURL
        vm.markTitleRenameCommitted()
        store.renameEntry(url: pageURL, kind: .page, to: newTitle)
        return store.selectedEntry?.url != previousURL
    }

    private func focusFirstBlockOrCreate(doc: MarkdownDocument) {
        if let firstEditable = doc.blocks.first(where: { $0.kind.isTextEditable }) {
            vm.requestFocus(blockID: firstEditable.id, caret: .start)
        } else {
            appendEmptyParagraph()
        }
    }

    private func updateBlock(id: UUID, kind: MarkdownBlockKind, coalesceKey: String?) {
        guard var doc = store.activeDocument,
              let idx = doc.blocks.firstIndex(where: { $0.id == id }) else { return }
        doc.blocks[idx].kind = kind
        store.updateActiveDocument(doc, coalesceKey: coalesceKey)
    }

    private func handlePrefixConvert(blockID: UUID, result: PrefixConversionResult) {
        guard var doc = store.activeDocument,
              let idx = doc.blocks.firstIndex(where: { $0.id == blockID }) else { return }
        let remSpans = result.remainder.isEmpty ? [] : [InlineSpan(text: result.remainder)]
        switch result.kind {
        case .divider:
            doc.blocks[idx].kind = .divider
            let next = MarkdownBlock(kind: .paragraph([]))
            doc.blocks.insert(next, at: idx + 1)
            store.updateActiveDocument(doc, coalesceKey: nil)
            vm.requestFocus(blockID: next.id, caret: .start)
            return
        case .codeBlock:
            doc.blocks[idx].kind = .codeBlock(language: "", code: result.remainder)
            vm.focusedBlockID = nil
        default:
            doc.blocks[idx].kind = replaceSpans(in: result.kind, with: remSpans)
            store.updateActiveDocument(doc, coalesceKey: nil)
            vm.requestFocus(blockID: blockID, caret: .start)
            return
        }
        store.updateActiveDocument(doc, coalesceKey: nil)
    }

    private func applyWikiAutocomplete(
        _ candidate: WikiLinkAutocompleteCandidate,
        match: NotesWikiLinkHelper.WikiLinkAutocompleteMatch,
        onBlockID blockID: UUID
    ) {
        vm.wikiAutocomplete = nil
        vm.wikiBlockID = nil
        vm.wikiSelectedIndex = 0
        guard var doc = store.activeDocument,
              let idx = doc.blocks.firstIndex(where: { $0.id == blockID }) else { return }
        let existingSpans = extractSpans(from: doc.blocks[idx].kind)
        let updatedSpans = NotesWikiLinkHelper.applyingAutocomplete(
            title: candidate.entry.title,
            to: existingSpans,
            replacing: match.replaceUTF16Range
        )
        doc.blocks[idx].kind = replaceSpans(in: doc.blocks[idx].kind, with: updatedSpans)
        store.updateActiveDocument(doc, coalesceKey: nil)
        let newCaretOffset = match.replaceUTF16Range.location + ("[[\(candidate.entry.title)]]" as NSString).length
        vm.requestFocus(blockID: blockID, caret: .offset(newCaretOffset))
    }

    private func applySlashCommand(_ item: SlashCommandItem, onBlockID blockID: UUID) {
        vm.slashQuery = nil
        vm.slashBlockID = nil
        guard var doc = store.activeDocument,
              let idx = doc.blocks.firstIndex(where: { $0.id == blockID }) else { return }

        if item.id == "image" {
            presentImagePicker(forBlockID: blockID)
            return
        }

        if item.id == "diagram" {
            do {
                let created = try store.library.createInlineDiagram(title: "Diagram", forPageAt: pageURL)
                doc.blocks[idx].kind = .diagram(title: "Diagram", relativePath: created.relativePath)
                let next = MarkdownBlock(kind: .paragraph([]))
                doc.blocks.insert(next, at: idx + 1)
                store.updateActiveDocument(doc, coalesceKey: nil)
                store.saveActivePageImmediately()
                vm.requestFocus(blockID: next.id, caret: .start)
            } catch {
                store.alertErrorMessage = error.localizedDescription
            }
            return
        }

        if item.id == "divider" {
            doc.blocks[idx].kind = .divider
            let next = MarkdownBlock(kind: .paragraph([]))
            doc.blocks.insert(next, at: idx + 1)
            store.updateActiveDocument(doc, coalesceKey: nil)
            vm.requestFocus(blockID: next.id, caret: .start)
            return
        }

        doc.blocks[idx].kind = blockKind(for: item.id, existingSpans: [])
        store.updateActiveDocument(doc, coalesceKey: nil)
        if doc.blocks[idx].kind.isTextEditable {
            vm.requestFocus(blockID: blockID, caret: .start)
        } else {
            vm.focusedBlockID = nil
        }
    }

    private func insertBlock(commandID: String, afterIndex: Int) {
        guard var doc = store.activeDocument else { return }
        let insertionIndex = max(0, min(afterIndex + 1, doc.blocks.count))

        if commandID == "image" {
            let placeholder = MarkdownBlock(kind: .paragraph([]))
            doc.blocks.insert(placeholder, at: insertionIndex)
            store.updateActiveDocument(doc, coalesceKey: nil)
            presentImagePicker(forBlockID: placeholder.id)
            return
        }

        if commandID == "diagram" {
            do {
                let created = try store.library.createInlineDiagram(title: "Diagram", forPageAt: pageURL)
                let diag = MarkdownBlock(kind: .diagram(title: "Diagram", relativePath: created.relativePath))
                let next = MarkdownBlock(kind: .paragraph([]))
                doc.blocks.insert(diag, at: insertionIndex)
                doc.blocks.insert(next, at: insertionIndex + 1)
                store.updateActiveDocument(doc, coalesceKey: nil)
                store.saveActivePageImmediately()
                vm.requestFocus(blockID: next.id, caret: .start)
            } catch {
                store.alertErrorMessage = error.localizedDescription
            }
            return
        }

        if commandID == "divider" {
            let divider = MarkdownBlock(kind: .divider)
            let next = MarkdownBlock(kind: .paragraph([]))
            doc.blocks.insert(divider, at: insertionIndex)
            doc.blocks.insert(next, at: insertionIndex + 1)
            store.updateActiveDocument(doc, coalesceKey: nil)
            vm.requestFocus(blockID: next.id, caret: .start)
            return
        }

        let newBlock = MarkdownBlock(kind: blockKind(for: commandID, existingSpans: []))
        doc.blocks.insert(newBlock, at: insertionIndex)
        store.updateActiveDocument(doc, coalesceKey: nil)
        if newBlock.kind.isTextEditable {
            vm.requestFocus(blockID: newBlock.id, caret: .start)
        } else {
            vm.focusedBlockID = nil
        }
    }

    private func turnInto(blockID: UUID, commandID: String) {
        guard var doc = store.activeDocument,
              let idx = doc.blocks.firstIndex(where: { $0.id == blockID }) else { return }
        let existingSpans = extractSpans(from: doc.blocks[idx].kind)
        doc.blocks[idx].kind = blockKind(for: commandID, existingSpans: existingSpans)
        store.updateActiveDocument(doc, coalesceKey: nil)
        if doc.blocks[idx].kind.isTextEditable {
            vm.requestFocus(blockID: blockID, caret: .end)
        }
    }

    private func splitBlock(id: UUID, before: [InlineSpan], after: [InlineSpan]) {
        guard var doc = store.activeDocument,
              let idx = doc.blocks.firstIndex(where: { $0.id == id }) else { return }
        let currentKind = doc.blocks[idx].kind
        // Pressing Enter on an empty list/quote item exits back to paragraph.
        if before.isEmpty && after.isEmpty && !isParagraph(currentKind) {
            doc.blocks[idx].kind = .paragraph([])
            store.updateActiveDocument(doc, coalesceKey: nil)
            vm.requestFocus(blockID: id, caret: .start)
            return
        }
        doc.blocks[idx].kind = replaceSpans(in: currentKind, with: before)
        let nextKind: MarkdownBlockKind = {
            switch currentKind {
            case let .bulletItem(indent, _): return .bulletItem(indent: indent, after)
            case let .numberedItem(indent, _): return .numberedItem(indent: indent, after)
            case let .checklistItem(indent, _, _): return .checklistItem(indent: indent, checked: false, after)
            default: return .paragraph(after)
            }
        }()
        let nextBlock = MarkdownBlock(kind: nextKind)
        doc.blocks.insert(nextBlock, at: idx + 1)
        store.updateActiveDocument(doc, coalesceKey: nil)
        vm.requestFocus(blockID: nextBlock.id, caret: .start)
    }

    private func mergeWithPrevious(blockID: UUID) {
        guard var doc = store.activeDocument,
              let idx = doc.blocks.firstIndex(where: { $0.id == blockID }) else { return }
        let kind = doc.blocks[idx].kind
        // If indented or non-paragraph, first outdent / convert to paragraph.
        switch kind {
        case let .bulletItem(indent, spans) where indent > 0:
            doc.blocks[idx].kind = .bulletItem(indent: indent - 1, spans)
            store.updateActiveDocument(doc, coalesceKey: nil)
            return
        case let .numberedItem(indent, spans) where indent > 0:
            doc.blocks[idx].kind = .numberedItem(indent: indent - 1, spans)
            store.updateActiveDocument(doc, coalesceKey: nil)
            return
        case let .checklistItem(indent, checked, spans) where indent > 0:
            doc.blocks[idx].kind = .checklistItem(indent: indent - 1, checked: checked, spans)
            store.updateActiveDocument(doc, coalesceKey: nil)
            return
        default:
            if !isParagraph(kind) {
                doc.blocks[idx].kind = .paragraph(extractSpans(from: kind))
                store.updateActiveDocument(doc, coalesceKey: nil)
                vm.requestFocus(blockID: blockID, caret: .start)
                return
            }
        }
        guard idx > 0 else { return }
        let prev = doc.blocks[idx - 1]
        guard prev.kind.isTextEditable else {
            doc.blocks.remove(at: idx)
            store.updateActiveDocument(doc, coalesceKey: nil)
            vm.focusedBlockID = nil
            return
        }
        let mergeOffset = (prev.kind.plainText as NSString).length
        let merged = extractSpans(from: prev.kind) + extractSpans(from: kind)
        doc.blocks[idx - 1].kind = replaceSpans(in: prev.kind, with: merged)
        doc.blocks.remove(at: idx)
        store.updateActiveDocument(doc, coalesceKey: nil)
        vm.requestFocus(blockID: prev.id, caret: .offset(mergeOffset))
    }

    private func moveFocus(from index: Int, delta: Int, blocks: [MarkdownBlock], caret: BlockCaretTarget) {
        var next = index + delta
        while blocks.indices.contains(next) {
            if blocks[next].kind.isTextEditable {
                vm.requestFocus(blockID: blocks[next].id, caret: caret)
                return
            }
            next += delta
        }
    }

    private func changeIndent(blockID: UUID, delta: Int) {
        guard var doc = store.activeDocument,
              let idx = doc.blocks.firstIndex(where: { $0.id == blockID }) else { return }
        switch doc.blocks[idx].kind {
        case let .bulletItem(indent, spans):
            doc.blocks[idx].kind = .bulletItem(indent: max(0, min(3, indent + delta)), spans)
        case let .numberedItem(indent, spans):
            doc.blocks[idx].kind = .numberedItem(indent: max(0, min(3, indent + delta)), spans)
        case let .checklistItem(indent, checked, spans):
            doc.blocks[idx].kind = .checklistItem(indent: max(0, min(3, indent + delta)), checked: checked, spans)
        default:
            return
        }
        store.updateActiveDocument(doc, coalesceKey: nil)
    }

    private func insertBlockBelow(index: Int) {
        guard var doc = store.activeDocument else { return }
        let newBlock = MarkdownBlock(kind: .paragraph([]))
        doc.blocks.insert(newBlock, at: min(index + 1, doc.blocks.count))
        store.updateActiveDocument(doc, coalesceKey: nil)
        vm.requestFocus(blockID: newBlock.id, caret: .start)
    }

    private func appendEmptyParagraph() {
        guard var doc = store.activeDocument else { return }
        if let last = doc.blocks.last, last.kind == .paragraph([]) {
            vm.requestFocus(blockID: last.id, caret: .end)
            return
        }
        let block = MarkdownBlock(kind: .paragraph([]))
        doc.blocks.append(block)
        store.updateActiveDocument(doc, coalesceKey: nil)
        vm.requestFocus(blockID: block.id, caret: .start)
    }

    private func duplicateBlock(index: Int) {
        guard var doc = store.activeDocument, doc.blocks.indices.contains(index) else { return }
        let copy = MarkdownBlock(kind: doc.blocks[index].kind)
        doc.blocks.insert(copy, at: index + 1)
        store.updateActiveDocument(doc, coalesceKey: nil)
    }

    private func blockReorderDropSlot(height: CGFloat) -> some View {
        ZStack(alignment: .top) {
            RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                .fill(theme.accentColor.opacity(theme.isDark ? 0.10 : 0.08))
                .overlay(
                    RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                        .strokeBorder(
                            theme.accentColor.opacity(0.45),
                            style: StrokeStyle(lineWidth: 1, dash: [4, 3])
                        )
                )

            Capsule()
                .fill(theme.accentColor.opacity(0.85))
                .frame(height: 2)
                .padding(.horizontal, 8)
                .padding(.top, 1)
        }
        .padding(.leading, NotesEditorMetrics.gutterWidth + 6)
        .padding(.trailing, 6)
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity)
        .frame(height: max(24, height))
    }

    private func moveBlock(from: Int, to: Int) {
        guard var doc = store.activeDocument,
              doc.blocks.indices.contains(from),
              doc.blocks.indices.contains(to),
              from != to else { return }
        let moved = doc.blocks.remove(at: from)
        doc.blocks.insert(moved, at: to)
        store.updateActiveDocument(doc, coalesceKey: nil)
    }

    private func commitReorderedBlocks(_ reordered: [MarkdownBlock]) {
        guard store.selectedEntry?.url == pageURL,
              var doc = store.activeDocument else {
            return
        }
        guard doc.blocks.count == reordered.count,
              Set(doc.blocks.map(\.id)) == Set(reordered.map(\.id)),
              doc.blocks != reordered else {
            return
        }
        doc.blocks = reordered
        store.updateActiveDocument(doc, coalesceKey: nil)
    }

    private func deleteBlock(id: UUID) {
        guard var doc = store.activeDocument else { return }
        doc.blocks.removeAll { $0.id == id }
        if vm.focusedBlockID == id { vm.focusedBlockID = nil }
        store.updateActiveDocument(doc, coalesceKey: nil)
    }

    private func copySelectedBlocks(doc: MarkdownDocument) {
        let selected = doc.blocks.filter { vm.selectedBlockIDs.contains($0.id) }
        let tempDoc = MarkdownDocument(title: doc.title, blocks: selected)
        let text = MarkdownBlockCodec.serialize(tempDoc)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        store.showToast("Copied \(selected.count) blocks")
    }

    private func deleteSelectedBlocks(doc: MarkdownDocument) {
        var updated = doc
        updated.blocks.removeAll { vm.selectedBlockIDs.contains($0.id) }
        vm.selectedBlockIDs.removeAll()
        store.updateActiveDocument(updated, coalesceKey: nil)
    }

    private func applyFormat(_ style: InlineStyle) {
        guard let blockID = vm.focusedBlockID,
              vm.selectionRange.length > 0,
              var doc = store.activeDocument,
              let idx = doc.blocks.firstIndex(where: { $0.id == blockID }) else { return }
        let spans = extractSpans(from: doc.blocks[idx].kind)
        let toggled = PageEditorPrefixHelper.toggleStyle(style, in: spans, range: vm.selectionRange)
        doc.blocks[idx].kind = replaceSpans(in: doc.blocks[idx].kind, with: toggled)
        store.updateActiveDocument(doc, coalesceKey: nil)
    }

    private func openLinkPrompt() {
        guard let blockID = vm.focusedBlockID, vm.selectionRange.length > 0 else { return }
        vm.linkTargetBlockID = blockID
        vm.linkTargetRange = vm.selectionRange
        vm.linkPromptURL = ""
        NSApp.keyWindow?.makeFirstResponder(nil)
        vm.linkPromptVisible = true
    }

    private func applyPendingLink() {
        vm.linkPromptVisible = false
        guard let blockID = vm.linkTargetBlockID,
              var doc = store.activeDocument,
              let idx = doc.blocks.firstIndex(where: { $0.id == blockID }) else { return }
        let spans = extractSpans(from: doc.blocks[idx].kind)
        let updated = PageEditorPrefixHelper.applyLink(vm.linkPromptURL, in: spans, range: vm.linkTargetRange)
        doc.blocks[idx].kind = replaceSpans(in: doc.blocks[idx].kind, with: updated)
        store.updateActiveDocument(doc, coalesceKey: nil)
    }

    private func handleDroppedImages(urls: [URL], rejectedCount: Int, targetBlockID: UUID?) -> Bool {
        guard !urls.isEmpty else {
            if rejectedCount > 0 {
                store.showToast("Could not import \(rejectedCount) unsupported or invalid file(s)", isWarning: true)
            }
            return false
        }
        return insertImages(
            urls.map { .fileURL($0) },
            targetBlockID: targetBlockID,
            preRejectedCount: rejectedCount
        )
    }

    private func insertImages(
        _ sources: [PastedImageSource],
        targetBlockID: UUID?,
        forceReplaceTarget: Bool = false,
        preRejectedCount: Int = 0
    ) -> Bool {
        guard !sources.isEmpty,
              PageEditorViewModel.canCommitImages(
                  forPageURL: pageURL,
                  selectedPageURL: store.selectedEntry?.url,
                  hasActiveDocument: store.activeDocument != nil
              ),
              let doc = store.activeDocument else {
            return false
        }
        var newBlocks: [MarkdownBlock] = []
        var skippedCount = preRejectedCount
        var lastErrorMessage: String?

        for source in sources {
            do {
                switch source {
                case let .fileURL(url):
                    let saved = try store.library.importInlineImage(from: url, forPageAt: pageURL)
                    let alt = Self.sanitizedImageAlt(from: url.deletingPathExtension().lastPathComponent)
                    newBlocks.append(MarkdownBlock(kind: .image(alt: alt, relativePath: saved.relativePath)))
                case let .data(data, preferredName, fileExtension):
                    let saved = try store.library.saveInlineImage(
                        data: data,
                        preferredName: preferredName,
                        fileExtension: fileExtension,
                        forPageAt: pageURL
                    )
                    let alt = preferredName == "pasted-image" ? "" : Self.sanitizedImageAlt(from: preferredName)
                    newBlocks.append(MarkdownBlock(kind: .image(alt: alt, relativePath: saved.relativePath)))
                }
            } catch {
                skippedCount += 1
                lastErrorMessage = error.localizedDescription
            }
        }

        guard !newBlocks.isEmpty else {
            store.showToast(lastErrorMessage ?? "Could not paste image — unsupported or invalid image data", isWarning: true)
            return false
        }

        vm.slashQuery = nil
        vm.slashBlockID = nil

        let result = PageEditorViewModel.insertingImageBlocks(
            newBlocks,
            into: doc,
            targetBlockID: targetBlockID,
            forceReplaceTarget: forceReplaceTarget
        )
        store.updateActiveDocument(result.document, coalesceKey: nil)
        store.saveActivePageImmediately()
        vm.requestFocus(blockID: result.focusBlockID, caret: .start)

        if skippedCount > 0 {
            store.showToast("Inserted \(newBlocks.count) image(s); skipped \(skippedCount) unsupported or unreadable file(s)", isWarning: true)
        }
        return true
    }

    private func presentImagePicker(forBlockID blockID: UUID) {
        let panel = NSOpenPanel()
        panel.title = "Insert Image"
        panel.prompt = "Insert"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = NotesImagePasteboard.supportedContentTypes

        let response = panel.runModal()
        var inserted = false
        if response == .OK, !panel.urls.isEmpty {
            inserted = insertImages(panel.urls.map { .fileURL($0) }, targetBlockID: blockID, forceReplaceTarget: true)
        }
        if !inserted,
           var doc = store.activeDocument,
           let idx = doc.blocks.firstIndex(where: { $0.id == blockID }) {
            // Clear the `/image` slash trigger text if the user cancelled or import failed.
            doc.blocks[idx].kind = .paragraph([])
            store.updateActiveDocument(doc, coalesceKey: nil)
            vm.requestFocus(blockID: blockID, caret: .start)
        }
    }

    private static func sanitizedImageAlt(from raw: String) -> String {
        let cleaned = raw
            .replacingOccurrences(of: "[", with: " ")
            .replacingOccurrences(of: "]", with: " ")
            .replacingOccurrences(of: "(", with: " ")
            .replacingOccurrences(of: ")", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return cleaned
    }

    // MARK: - Block Kind Helpers

    private func computeNumberedIndices(blocks: [MarkdownBlock]) -> [UUID: Int] {
        var map: [UUID: Int] = [:]
        var counters: [Int: Int] = [:]
        for block in blocks {
            if case let .numberedItem(indent, _) = block.kind {
                for key in counters.keys where key > indent { counters.removeValue(forKey: key) }
                let next = (counters[indent] ?? 0) + 1
                counters[indent] = next
                map[block.id] = next
            } else {
                counters.removeAll()
            }
        }
        return map
    }

    private func isParagraph(_ kind: MarkdownBlockKind) -> Bool {
        if case .paragraph = kind { return true }
        return false
    }

    private func extractSpans(from kind: MarkdownBlockKind) -> [InlineSpan] {
        switch kind {
        case let .paragraph(s), let .heading(_, s), let .bulletItem(_, s),
             let .numberedItem(_, s), let .checklistItem(_, _, s),
             let .quote(s), let .callout(_, _, s):
            return s
        case let .toggle(summary, _):
            return summary
        case let .codeBlock(_, code):
            return code.isEmpty ? [] : [InlineSpan(text: code)]
        default:
            return []
        }
    }

    private func replaceSpans(in kind: MarkdownBlockKind, with spans: [InlineSpan]) -> MarkdownBlockKind {
        switch kind {
        case .paragraph: return .paragraph(spans)
        case let .heading(level, _): return .heading(level: level, spans)
        case let .bulletItem(indent, _): return .bulletItem(indent: indent, spans)
        case let .numberedItem(indent, _): return .numberedItem(indent: indent, spans)
        case let .checklistItem(indent, checked, _): return .checklistItem(indent: indent, checked: checked, spans)
        case .quote: return .quote(spans)
        case let .callout(k, title, _): return .callout(kind: k, title: title, body: spans)
        case let .toggle(_, body): return .toggle(summary: spans, body: body)
        default: return kind
        }
    }

    private func blockKind(for commandID: String, existingSpans: [InlineSpan]) -> MarkdownBlockKind {
        switch commandID {
        case "h1": return .heading(level: 1, existingSpans)
        case "h2": return .heading(level: 2, existingSpans)
        case "h3": return .heading(level: 3, existingSpans)
        case "h4": return .heading(level: 4, existingSpans)
        case "bullet": return .bulletItem(indent: 0, existingSpans)
        case "numbered": return .numberedItem(indent: 0, existingSpans)
        case "checklist": return .checklistItem(indent: 0, checked: false, existingSpans)
        case "quote": return .quote(existingSpans)
        case "callout": return .callout(kind: .note, title: nil, body: existingSpans)
        case "toggle": return .toggle(summary: existingSpans, body: [])
        case "code": return .codeBlock(language: "", code: existingSpans.map(\.text).joined())
        case "table": return .rawMarkdown(NotesTable.starter().markdown())
        case "divider": return .divider
        default: return .paragraph(existingSpans)
        }
    }
}

@MainActor
private final class ViewModelHolder: ObservableObject {
    let model = PageEditorViewModel()
    let reorder = BlockReorderController()

    init() {
        reorder.onDraggingBlockIDChange = { [weak model] blockID in
            model?.draggingBlockID = blockID
        }
    }
}
