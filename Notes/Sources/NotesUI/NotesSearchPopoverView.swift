import AppKit
import NotesCore
import SwiftUI

// MARK: - Shared Header Search Controller

@MainActor
internal final class NotesHeaderSearchController: ObservableObject {
    @Published var selectedIndex: Int = 0
    @Published var isSearching: Bool = false

    var currentItemCount: Int = 0
    var onSubmitCurrentSelection: (@MainActor () -> Void)?

    func moveSelection(delta: Int) {
        selectedIndex = NotesQuickSearchSupport.wrapSelectionIndex(
            current: selectedIndex,
            delta: delta,
            count: currentItemCount
        )
    }

    func resetSelection() {
        selectedIndex = 0
    }
}

@MainActor
internal func resignSpotlightSearchFirstResponderIfNeeded() {
    guard let window = NSApp.keyWindow ?? NSApp.mainWindow else { return }
    if window.firstResponder is SpotlightNSTextField {
        window.makeFirstResponder(nil)
    } else if let textView = window.firstResponder as? NSTextView,
              textView.isFieldEditor,
              let delegate = textView.delegate as AnyObject?,
              delegate is SpotlightNSTextField {
        window.makeFirstResponder(nil)
    }
}

// MARK: - Inline Header Search Box (Matches DotfilesSearchContainer)

internal struct NotesHeaderSearchField: View {
    @Bindable var store: NotesWorkspaceStore
    @ObservedObject var controller: NotesHeaderSearchController
    let theme: NotesThemePalette
    let placeholder: String

    @StateObject private var focusModel = DotfilesHoverModel()

    var body: some View {
        HStack(spacing: 6) {
            Group {
                if controller.isSearching {
                    ProgressView()
                        .controlSize(.mini)
                } else {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(theme.fgMutedColor)
                }
            }
            .frame(width: 14, height: 14)
            .contentShape(Rectangle())
            .onTapGesture {
                store.focusQuickSearch()
            }
            .accessibilityHidden(true)

            NotesSpotlightTextField(
                text: $store.searchQuery,
                placeholder: placeholder,
                theme: theme,
                fontSize: 12,
                focusTrigger: store.searchFocusTrigger,
                focusOnAttach: false,
                onFocusChange: { focused in
                    focusModel.isFocused = focused
                    if focused && !store.isSearchPopoverOpen {
                        store.isSearchPopoverOpen = true
                    }
                },
                onTextChange: {
                    if !store.isSearchPopoverOpen {
                        store.isSearchPopoverOpen = true
                    }
                },
                onMoveUp: {
                    if !store.isSearchPopoverOpen {
                        store.isSearchPopoverOpen = true
                    } else {
                        controller.moveSelection(delta: -1)
                    }
                },
                onMoveDown: {
                    if !store.isSearchPopoverOpen {
                        store.isSearchPopoverOpen = true
                    } else {
                        controller.moveSelection(delta: 1)
                    }
                },
                onSubmit: {
                    if store.isSearchPopoverOpen {
                        controller.onSubmitCurrentSelection?()
                    } else {
                        store.isSearchPopoverOpen = true
                    }
                },
                onDismiss: {
                    store.isSearchPopoverOpen = false
                    store.searchQuery = ""
                    controller.resetSelection()
                    resignSpotlightSearchFirstResponderIfNeeded()
                }
            )
            .frame(height: 18)

            if !store.searchQuery.isEmpty {
                Button {
                    store.searchQuery = ""
                    controller.resetSelection()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(theme.fgMutedColor)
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
                .accessibilityLabel("Clear search")
                .help("Clear search")
            }
        }
        .padding(.leading, 9)
        .padding(.trailing, store.searchQuery.isEmpty ? 9 : 4)
        .frame(height: 26)
        .background(
            RoundedRectangle(cornerRadius: DotfilesDesignTokens.tileRadius, style: .continuous)
                .fill(theme.bg1Color)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DotfilesDesignTokens.tileRadius, style: .continuous)
                .strokeBorder(
                    focusModel.isFocused ? theme.accentColor : theme.cardBorderColor,
                    lineWidth: focusModel.isFocused ? DotfilesDesignTokens.focusRingWidth : 1
                )
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Search notes and commands")
    }
}

public struct NotesSearchPopoverView: View {
    internal enum Presentation {
        case modal
        case dropdown
    }

    @Bindable var store: NotesWorkspaceStore
    let theme: NotesThemePalette
    private let modalWidth: CGFloat
    private let presentation: Presentation
    private let headerController: NotesHeaderSearchController?

    @NotesViewState private var asyncResults: [NotesSearchResult] = []
    @NotesViewState private var isSearching: Bool = false
    @NotesViewState private var localSelectedIndex: Int = 0
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    public init(
        store: NotesWorkspaceStore,
        theme: NotesThemePalette,
        maxWidth: CGFloat = 500
    ) {
        self.store = store
        self.theme = theme
        self.modalWidth = maxWidth
        self.presentation = .modal
        self.headerController = nil
    }

    internal init(
        store: NotesWorkspaceStore,
        theme: NotesThemePalette,
        maxWidth: CGFloat = 500,
        presentation: Presentation,
        headerController: NotesHeaderSearchController?
    ) {
        self.store = store
        self.theme = theme
        self.modalWidth = maxWidth
        self.presentation = presentation
        self.headerController = headerController
    }

    private var currentSelectedIndex: Int {
        headerController?.selectedIndex ?? localSelectedIndex
    }

    private func setSelectedIndex(_ value: Int) {
        if let headerController {
            headerController.selectedIndex = value
        } else {
            localSelectedIndex = value
        }
    }

    private var isSelectedPinned: Bool {
        guard let selected = store.selectedEntry else { return false }
        return store.isPinned(selected)
    }

    private var sections: [NotesSpotlightSection] {
        NotesQuickSearchSupport.buildSections(
            query: store.searchQuery,
            recentEntries: store.recentEntries,
            pinnedEntries: store.pinnedEntries,
            books: store.books,
            searchResults: asyncResults,
            selectedEntry: store.selectedEntry,
            isSelectedPinned: isSelectedPinned,
            focusMode: store.focusMode,
            sidebarVisible: store.sidebarVisible,
            openTasks: store.taskSummary.openTasks
        )
    }

    private var flattenedItems: [NotesSpotlightItem] {
        sections.flatMap(\.items)
    }

    private var highlightQuery: String {
        if let taskFilter = NotesQuickSearchSupport.taskFilterQuery(from: store.searchQuery) {
            return taskFilter
        }
        return NotesQuickSearchSupport.normalizedSearchQuery(store.searchQuery)
    }

    public var body: some View {
        if let headerController {
            ObservedHeaderControllerBridge(controller: headerController) { selectedIdx in
                popoverContent(rawSelectedIndex: selectedIdx)
            }
        } else {
            popoverContent(rawSelectedIndex: localSelectedIndex)
        }
    }

    private func popoverContent(rawSelectedIndex: Int) -> some View {
        let currentSections = sections
        let allItems = currentSections.flatMap(\.items)
        let activeIndex = allItems.isEmpty ? 0 : min(max(rawSelectedIndex, 0), allItems.count - 1)
        let activeItemID: String? = allItems.indices.contains(activeIndex) ? allItems[activeIndex].id : nil
        let cornerRadius: CGFloat = presentation == .dropdown ? 12 : 14

        return VStack(spacing: 0) {
            // Search header (modal fallback only; inline header mode uses NotesHeaderSearchField in top bar)
            if presentation == .modal {
                HStack(spacing: 10) {
                    if isSearching {
                        ProgressView()
                            .controlSize(.small)
                            .frame(width: 17, height: 17)
                    } else {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(theme.fgMutedColor)
                            .frame(width: 17, height: 17)
                    }

                    NotesSpotlightTextField(
                        text: $store.searchQuery,
                        placeholder: "Search pages, text, or type > for commands…",
                        theme: theme,
                        fontSize: 15,
                        focusTrigger: store.searchFocusTrigger,
                        focusOnAttach: true,
                        onMoveUp: {
                            moveSelection(delta: -1, count: allItems.count)
                        },
                        onMoveDown: {
                            moveSelection(delta: 1, count: allItems.count)
                        },
                        onSubmit: {
                            if allItems.indices.contains(activeIndex) {
                                execute(item: allItems[activeIndex])
                            }
                        },
                        onDismiss: {
                            dismissSearch()
                        }
                    )
                    .frame(height: 22)

                    if !store.searchQuery.isEmpty {
                        DotfilesIconButton(
                            systemName: "xmark.circle.fill",
                            tooltip: "Clear Search",
                            accessibilityLabel: "Clear Search",
                            size: .inline,
                            iconSize: 12,
                            surface: .bg1,
                            theme: theme
                        ) {
                            store.searchQuery = ""
                            setSelectedIndex(0)
                        }
                    }

                    DotfilesIconButton(
                        systemName: "xmark",
                        tooltip: "Close (Esc)",
                        accessibilityLabel: "Close Search",
                        size: .inline,
                        iconSize: 11,
                        surface: .bg1,
                        theme: theme
                    ) {
                        dismissSearch()
                    }
                }
                .padding(.horizontal, 15)
                .padding(.vertical, 12)
                .overlay(alignment: .bottom) {
                    DotfilesDivider(theme: theme, subtle: true)
                }
            }

            // Results list
            if allItems.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 18))
                        .foregroundStyle(theme.fgSubtleColor)
                    Text(
                        highlightQuery.isEmpty
                            ? "No pages yet — use a command or press ⌘N to start"
                            : "No matching pages or commands"
                    )
                    .font(.system(size: 12.5))
                    .foregroundStyle(theme.fgMutedColor)
                    .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 32)
                .padding(.horizontal, 16)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(currentSections) { section in
                                Text(section.title)
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(theme.fgMutedColor)
                                    .padding(.horizontal, 10)
                                    .padding(.top, section.id == currentSections.first?.id ? 6 : 10)
                                    .padding(.bottom, 3)

                                ForEach(section.items) { item in
                                    let flatIdx = allItems.firstIndex(where: { $0.id == item.id }) ?? 0
                                    let isActive = item.id == activeItemID

                                    SpotlightResultRow(
                                        item: item,
                                        query: highlightQuery,
                                        isActive: isActive,
                                        theme: theme,
                                        onHoverSelect: {
                                            if currentSelectedIndex != flatIdx {
                                                setSelectedIndex(flatIdx)
                                            }
                                        },
                                        onActivate: {
                                            execute(item: item)
                                        }
                                    )
                                    .id(item.id)
                                }
                            }
                        }
                        .padding(.horizontal, 7)
                        .padding(.bottom, 7)
                    }
                    .frame(maxHeight: 360)
                    .onChange(of: activeItemID) { _, newID in
                        if let newID {
                            proxy.scrollTo(newID, anchor: .center)
                        }
                    }
                }
            }

            // Quiet keyboard legend footer
            if modalWidth >= 380 {
                HStack(spacing: 14) {
                    legendItem("↑↓", "Navigate")
                    legendItem("↩", "Open")
                    legendItem(">", "Commands")
                    Spacer()
                    legendItem("Esc", "Close")
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .background(theme.bgDimColor.opacity(reduceTransparency ? 1.0 : 0.55))
                .overlay(alignment: .top) {
                    DotfilesDivider(theme: theme, subtle: true)
                }
            }
        }
        .frame(width: modalWidth)
        .background(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(theme.bg1Color.opacity(reduceTransparency ? 1.0 : 0.98))
        )
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(theme.cardBorderColor, lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .shadow(color: theme.adaptiveShadowColor(darkOpacity: 0.45, lightOpacity: 0.18), radius: 28, y: 12)
        .shadow(color: theme.adaptiveShadowColor(darkOpacity: 0.20, lightOpacity: 0.08), radius: 6, y: 2)
        .onAppear {
            syncHeaderController(items: allItems)
        }
        .onDisappear {
            headerController?.isSearching = false
            headerController?.currentItemCount = 0
            headerController?.onSubmitCurrentSelection = nil
        }
        .onChange(of: allItems.map(\.id)) { _, _ in
            syncHeaderController(items: allItems)
        }
        .onChange(of: store.searchQuery) { _, _ in
            setSelectedIndex(0)
        }
        .task(id: store.searchQuery) {
            await performAsyncSearch(rawQuery: store.searchQuery)
        }
        .onKeyPress(.escape) {
            dismissSearch()
            return .handled
        }
        .onKeyPress(.downArrow) {
            moveSelection(delta: 1, count: flattenedItems.count)
            return .handled
        }
        .onKeyPress(.upArrow) {
            moveSelection(delta: -1, count: flattenedItems.count)
            return .handled
        }
        .onKeyPress(.return) {
            let items = flattenedItems
            let idx = items.isEmpty ? 0 : min(max(currentSelectedIndex, 0), items.count - 1)
            if items.indices.contains(idx) {
                execute(item: items[idx])
                return .handled
            }
            return .ignored
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Spotlight search")
    }

    private func syncHeaderController(items: [NotesSpotlightItem]) {
        guard let headerController else { return }
        headerController.currentItemCount = items.count
        let clampedIndex = items.isEmpty ? 0 : min(max(headerController.selectedIndex, 0), items.count - 1)
        if headerController.selectedIndex != clampedIndex {
            headerController.selectedIndex = clampedIndex
        }
        headerController.onSubmitCurrentSelection = {
            let idx = items.isEmpty ? 0 : min(max(headerController.selectedIndex, 0), items.count - 1)
            if items.indices.contains(idx) {
                execute(item: items[idx])
            }
        }
    }

    // MARK: - Helpers

    private func legendItem(_ key: String, _ label: String) -> some View {
        HStack(spacing: 4) {
            Text(key)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(theme.fgMutedColor)
            Text(label)
                .font(.system(size: 10.5))
                .foregroundStyle(theme.fgSubtleColor)
        }
    }

    private func moveSelection(delta: Int, count: Int) {
        let next = NotesQuickSearchSupport.wrapSelectionIndex(
            current: currentSelectedIndex,
            delta: delta,
            count: count
        )
        setSelectedIndex(next)
    }

    private func dismissSearch() {
        store.isSearchPopoverOpen = false
        store.searchQuery = ""
        setSelectedIndex(0)
        resignSpotlightSearchFirstResponderIfNeeded()
    }

    private func performAsyncSearch(rawQuery: String) async {
        let trimmed = NotesQuickSearchSupport.normalizedSearchQuery(rawQuery)
        if trimmed.isEmpty
            || NotesQuickSearchSupport.isCommandOnlyQuery(rawQuery)
            || NotesQuickSearchSupport.taskFilterQuery(from: rawQuery) != nil {
            asyncResults = []
            isSearching = false
            headerController?.isSearching = false
            return
        }

        // Instant zero-latency in-memory title matches while disk search debounces
        asyncResults = NotesQuickSearchSupport.instantTitleMatches(query: rawQuery, books: store.books)
        isSearching = true
        headerController?.isSearching = true

        try? await Task.sleep(for: .milliseconds(65))
        guard !Task.isCancelled else {
            isSearching = false
            headerController?.isSearching = false
            return
        }

        let library = store.library
        let booksSnapshot = store.books
        let detached = Task.detached(priority: .userInitiated) {
            library.search(query: trimmed, in: booksSnapshot)
        }

        let results = await withTaskCancellationHandler {
            await detached.value
        } onCancel: {
            detached.cancel()
        }

        guard !Task.isCancelled else { return }
        asyncResults = results
        isSearching = false
        headerController?.isSearching = false
    }

    private func execute(item: NotesSpotlightItem) {
        switch item {
        case let .page(entry, _, _, _, _):
            dismissSearch()
            store.selectEntry(entry)

        case let .task(task):
            dismissSearch()
            store.openTask(task)

        case let .command(command):
            if command.commandID == .showOpenTasks {
                store.searchQuery = "todo: "
                setSelectedIndex(0)
                return
            }
            dismissSearch()
            switch command.commandID {
            case .newPage:
                store.createPageInActiveContext()

            case .dailyNote:
                store.openDailyNote()

            case .newDiagram:
                store.createDiagramInActiveContext()

            case .moveCurrentPage:
                if let entry = store.selectedEntry {
                    let kind: NotesEntryKind = entry.isStandaloneDiagram ? .standaloneDiagram : .page
                    store.pendingMove = NotesPendingMove(url: entry.url, title: entry.title, kind: kind)
                }

            case .togglePinCurrentPage:
                if let entry = store.selectedEntry {
                    store.togglePin(entry)
                }

            case .openHistory:
                store.historyVisible = true

            case .toggleFocusMode:
                store.toggleFocusMode()

            case .toggleSidebar:
                store.toggleSidebar()

            case .newBook:
                store.promptNewBook()

            case .captureQuickNote:
                if let payload = command.payload, !payload.isEmpty {
                    store.captureNote(payload)
                }

            case .showOpenTasks:
                break

            case .createPageNamed:
                if let payload = command.payload, !payload.isEmpty {
                    if let chapterURL = store.selectedEntry?.url.deletingLastPathComponent()
                        ?? store.books.first?.chapters.first?.url {
                        store.createPage(named: payload, in: chapterURL)
                    } else if let book = store.books.first {
                        store.promptNewChapter(in: book.url)
                    } else {
                        store.promptNewBook()
                    }
                }
            }
        }
    }
}

// MARK: - Result Row

private struct SpotlightResultRow: View {
    let item: NotesSpotlightItem
    let query: String
    let isActive: Bool
    let theme: NotesThemePalette
    let onHoverSelect: () -> Void
    let onActivate: () -> Void

    var body: some View {
        let primaryColor = isActive ? theme.sidebarSelectionFgColor : theme.fgOnBg1Color
        let secondaryColor = isActive ? theme.sidebarSelectionFgColor.opacity(0.78) : theme.fgMutedColor
        let highlightBg = theme.semanticColor(for: .yellow).opacity(theme.isDark ? 0.34 : 0.42)

        Button(action: onActivate) {
            HStack(alignment: .center, spacing: 11) {
                leadingIcon
                    .frame(width: 18)

                VStack(alignment: .leading, spacing: 2) {
                    switch item {
                    case let .page(entry, bookName, chapterName, snippet, _):
                        let titleText = NotesQuickSearchSupport.displayTitle(entry.title)
                        Text(
                            NotesQuickSearchSupport.highlightedAttributedString(
                                text: titleText,
                                query: query,
                                baseColor: primaryColor,
                                highlightBackground: highlightBg,
                                highlightForeground: primaryColor
                            )
                        )
                        .font(.system(size: 13, weight: isActive ? .semibold : .medium))
                        .lineLimit(1)
                        .truncationMode(.tail)

                        if !bookName.isEmpty || !chapterName.isEmpty {
                            let pathText = [bookName, chapterName].filter { !$0.isEmpty }.joined(separator: "  /  ")
                            Text(pathText)
                                .font(.system(size: 11.5))
                                .foregroundStyle(secondaryColor)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }

                        if !snippet.isEmpty {
                            Text(
                                NotesQuickSearchSupport.highlightedAttributedString(
                                    text: snippet,
                                    query: query,
                                    baseColor: secondaryColor,
                                    highlightBackground: highlightBg,
                                    highlightForeground: primaryColor
                                )
                            )
                            .font(.system(size: 11.5))
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .padding(.top, 1)
                        }

                    case let .command(command):
                        Text(
                            NotesQuickSearchSupport.highlightedAttributedString(
                                text: command.title,
                                query: query,
                                baseColor: primaryColor,
                                highlightBackground: highlightBg,
                                highlightForeground: primaryColor
                            )
                        )
                        .font(.system(size: 13, weight: isActive ? .semibold : .medium))
                        .lineLimit(1)
                        .truncationMode(.tail)

                        if !command.subtitle.isEmpty {
                            Text(command.subtitle)
                                .font(.system(size: 11.5))
                                .foregroundStyle(secondaryColor)
                                .lineLimit(1)
                                .truncationMode(.tail)
                        }

                    case let .task(task):
                        Text(
                            NotesQuickSearchSupport.highlightedAttributedString(
                                text: task.text,
                                query: query,
                                baseColor: primaryColor,
                                highlightBackground: highlightBg,
                                highlightForeground: primaryColor
                            )
                        )
                        .font(.system(size: 13, weight: isActive ? .semibold : .medium))
                        .lineLimit(1)
                        .truncationMode(.tail)

                        Text("\(task.bookName)  /  \(task.chapterName)  ·  \(task.pageTitle)")
                            .font(.system(size: 11.5))
                            .foregroundStyle(secondaryColor)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }

                Spacer(minLength: 8)

                if case let .command(command) = item, let shortcut = command.shortcut {
                    NotesKeycapView(shortcut, theme: theme)
                }

                if isActive {
                    Image(systemName: "return")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(theme.accentForegroundColor)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(isActive ? theme.sidebarSelectionBgColor : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            if hovering {
                onHoverSelect()
            }
        }
    }

    @ViewBuilder
    private var leadingIcon: some View {
        switch item {
        case let .page(entry, _, _, _, isRecent):
            if entry.isStandaloneDiagram {
                Image(systemName: "point.3.connected.trianglepath.dotted")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(theme.statusForegroundColor(for: .aqua))
            } else {
                Image(systemName: isRecent ? "clock" : "doc.text")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(isActive ? theme.accentForegroundColor : theme.fgMutedColor)
            }
        case let .command(command):
            Image(systemName: command.systemImage)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(isActive ? theme.accentForegroundColor : theme.fgMutedColor)
        case .task:
            Image(systemName: "square")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(isActive ? theme.accentForegroundColor : theme.statusForegroundColor(for: .green))
        }
    }
}

// MARK: - Observed Controller Bridge

private struct ObservedHeaderControllerBridge<Content: View>: View {
    @ObservedObject var controller: NotesHeaderSearchController
    @ViewBuilder let content: (Int) -> Content

    var body: some View {
        content(controller.selectedIndex)
    }
}

// MARK: - AppKit-Backed Spotlight Text Field (Zero-Beep Keyboard Navigation)

internal final class SpotlightNSTextField: NSTextField {
    var onDismiss: (() -> Void)?
    var onFocusChange: ((Bool) -> Void)?
    var onWindowChanged: ((NSWindow?) -> Void)?
    var shouldFocusOnAttach: Bool = true

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        onWindowChanged?(window)
        guard shouldFocusOnAttach, let window else { return }
        shouldFocusOnAttach = false
        Task { @MainActor [weak self, weak window] in
            guard let self, let window else { return }
            window.makeFirstResponder(self)
            self.currentEditor()?.selectAll(nil)
        }
    }

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted {
            onFocusChange?(true)
        }
        return accepted
    }

    override func cancelOperation(_ sender: Any?) {
        onDismiss?()
    }
}

internal struct NotesSpotlightTextField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let theme: NotesThemePalette
    var fontSize: CGFloat = 15
    let focusTrigger: Int
    var focusOnAttach: Bool = true
    var onFocusChange: (@MainActor (Bool) -> Void)? = nil
    var onTextChange: (@MainActor () -> Void)? = nil
    let onMoveUp: @MainActor () -> Void
    let onMoveDown: @MainActor () -> Void
    let onSubmit: @MainActor () -> Void
    let onDismiss: @MainActor () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> SpotlightNSTextField {
        let field = SpotlightNSTextField()
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = NSFont.systemFont(ofSize: fontSize, weight: .regular)
        field.textColor = theme.nsFgOnBg1Color
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.placeholderAttributedString = placeholderAttributed()
        field.stringValue = text
        field.shouldFocusOnAttach = focusOnAttach
        field.delegate = context.coordinator
        field.onFocusChange = { [weak coordinator = context.coordinator] focused in
            coordinator?.handleFocusChanged(focused)
        }
        field.onWindowChanged = { [weak coordinator = context.coordinator, weak field] win in
            coordinator?.observeWindow(win, for: field)
        }
        field.onDismiss = { [weak coordinator = context.coordinator] in
            coordinator?.parent.onDismiss()
        }
        return field
    }

    func updateNSView(_ nsView: SpotlightNSTextField, context: Context) {
        context.coordinator.parent = self
        nsView.font = NSFont.systemFont(ofSize: fontSize, weight: .regular)
        nsView.textColor = theme.nsFgOnBg1Color
        nsView.placeholderAttributedString = placeholderAttributed()
        if nsView.stringValue != text {
            nsView.stringValue = text
        }
        context.coordinator.observeWindow(nsView.window, for: nsView)
        if context.coordinator.lastFocusTrigger != focusTrigger {
            context.coordinator.lastFocusTrigger = focusTrigger
            Task { @MainActor [weak nsView, weak coordinator = context.coordinator] in
                guard let nsView, let window = nsView.window else { return }
                window.makeFirstResponder(nsView)
                nsView.currentEditor()?.selectAll(nil)
                coordinator?.evaluateFirstResponder(window: window)
            }
        }
    }

    static func dismantleNSView(_ nsView: SpotlightNSTextField, coordinator: Coordinator) {
        coordinator.stopObservingWindow()
    }

    private func placeholderAttributed() -> NSAttributedString {
        NSAttributedString(
            string: placeholder,
            attributes: [
                .foregroundColor: theme.nsFgMutedColor,
                .font: NSFont.systemFont(ofSize: fontSize, weight: .regular)
            ]
        )
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: NotesSpotlightTextField
        var lastFocusTrigger: Int

        private weak var observedField: NSTextField?
        private weak var observedWindow: NSWindow?
        nonisolated(unsafe) private var firstResponderObservation: NSKeyValueObservation?
        private var desiredFocus: Bool = false
        private var reportedFocus: Bool = false
        private var focusDispatchPending: Bool = false

        init(parent: NotesSpotlightTextField) {
            self.parent = parent
            self.lastFocusTrigger = parent.focusTrigger
        }

        deinit {
            firstResponderObservation?.invalidate()
        }

        func observeWindow(_ window: NSWindow?, for field: NSTextField?) {
            observedField = field
            guard let window else {
                stopObservingWindow()
                return
            }
            if observedWindow === window {
                evaluateFirstResponder(window: window)
                return
            }
            stopObservingWindow()
            observedWindow = window
            firstResponderObservation = window.observe(\.firstResponder, options: [.initial, .new]) { [weak self] win, _ in
                MainActor.assumeIsolated {
                    self?.evaluateFirstResponder(window: win)
                }
            }
        }

        func stopObservingWindow() {
            firstResponderObservation?.invalidate()
            firstResponderObservation = nil
            observedWindow = nil
            setDesiredFocus(false)
        }

        func evaluateFirstResponder(window: NSWindow?) {
            guard let window, let field = observedField else {
                setDesiredFocus(false)
                return
            }
            let responder = window.firstResponder
            let isField = (responder === field)
            let isEditor = (field.currentEditor() != nil && responder === field.currentEditor())
            let isTextViewDelegate = ((responder as? NSTextView)?.delegate as AnyObject?) === field
            setDesiredFocus(isField || isEditor || isTextViewDelegate)
        }

        func handleFocusChanged(_ focused: Bool) {
            if focused {
                setDesiredFocus(true)
            } else {
                evaluateFirstResponder(window: observedWindow)
            }
        }

        private func setDesiredFocus(_ focused: Bool) {
            desiredFocus = focused
            guard !focusDispatchPending else { return }
            focusDispatchPending = true
            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.focusDispatchPending = false
                guard self.reportedFocus != self.desiredFocus else { return }
                self.reportedFocus = self.desiredFocus
                self.parent.onFocusChange?(self.reportedFocus)
            }
        }

        func controlTextDidBeginEditing(_ obj: Notification) {
            setDesiredFocus(true)
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            evaluateFirstResponder(window: observedWindow)
        }

        func controlTextDidChange(_ obj: Notification) {
            guard let field = obj.object as? NSTextField else { return }
            parent.text = field.stringValue
            parent.onTextChange?()
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            switch commandSelector {
            case #selector(NSResponder.moveDown(_:)):
                parent.onMoveDown()
                return true
            case #selector(NSResponder.moveUp(_:)):
                parent.onMoveUp()
                return true
            case #selector(NSResponder.insertNewline(_:)):
                parent.onSubmit()
                return true
            case #selector(NSResponder.cancelOperation(_:)):
                parent.onDismiss()
                return true
            default:
                return false
            }
        }
    }
}
