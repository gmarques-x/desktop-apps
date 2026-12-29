import NotesCore
import SwiftUI

public struct NotesTopBarView: View {
    public static let inlineSearchMinWidth: CGFloat = 540

    @Bindable var store: NotesWorkspaceStore
    let theme: NotesThemePalette
    private let showSidebarControls: Bool
    private let availableWidth: CGFloat
    private let onToggleSidebar: (() -> Void)?
    private let headerSearchController: NotesHeaderSearchController?
    @StateObject private var fallbackSearchController = NotesHeaderSearchController()

    public init(
        store: NotesWorkspaceStore,
        theme: NotesThemePalette,
        showSidebarControls: Bool = false,
        availableWidth: CGFloat = 960,
        onToggleSidebar: (() -> Void)? = nil
    ) {
        self.store = store
        self.theme = theme
        self.showSidebarControls = showSidebarControls
        self.availableWidth = availableWidth
        self.onToggleSidebar = onToggleSidebar
        self.headerSearchController = nil
    }

    internal init(
        store: NotesWorkspaceStore,
        theme: NotesThemePalette,
        showSidebarControls: Bool = false,
        availableWidth: CGFloat = 960,
        headerSearchController: NotesHeaderSearchController?,
        onToggleSidebar: (() -> Void)? = nil
    ) {
        self.store = store
        self.theme = theme
        self.showSidebarControls = showSidebarControls
        self.availableWidth = availableWidth
        self.onToggleSidebar = onToggleSidebar
        self.headerSearchController = headerSearchController
    }

    private var activeSearchController: NotesHeaderSearchController {
        headerSearchController ?? fallbackSearchController
    }

    private var isMaximizedDiagram: Bool {
        if case .maximizedDiagram = store.activeMode { return true }
        return false
    }

    private var isPageMode: Bool {
        if case .page = store.activeMode { return true }
        return false
    }

    private var showInlineSearch: Bool {
        availableWidth >= Self.inlineSearchMinWidth
    }

    private var isCompact: Bool {
        availableWidth < NotesChromeMetrics.compactBreakpoint
    }

    private var isCompactTrailing: Bool {
        availableWidth < 720
    }

    private var isUltraCompact: Bool {
        availableWidth < NotesChromeMetrics.ultraCompactBreakpoint
    }

    private var useCompactBreadcrumb: Bool {
        !showInlineSearch || (showSidebarControls && availableWidth < 680)
    }

    private var bookTitleMaxWidth: CGFloat {
        if availableWidth >= 960 { return 140 }
        if availableWidth >= 720 { return 110 }
        return 84
    }

    private var chapterTitleMaxWidth: CGFloat {
        if useCompactBreadcrumb {
            return showInlineSearch ? 112 : 148
        }
        if availableWidth >= 960 { return 160 }
        if availableWidth >= 720 { return 124 }
        return 102
    }

    private var diagramTitleMaxWidth: CGFloat {
        availableWidth >= 960 ? 140 : 96
    }

    private var searchMinWidth: CGFloat {
        if availableWidth >= 960 { return 200 }
        if availableWidth >= 720 { return 170 }
        return 148
    }

    private var searchIdealWidth: CGFloat {
        if availableWidth >= 960 { return 260 }
        if availableWidth >= 720 { return 220 }
        return 192
    }

    private var searchMaxWidth: CGFloat {
        if availableWidth >= 960 { return 300 }
        if availableWidth >= 720 { return 250 }
        return 216
    }

    private var searchPlaceholder: String {
        availableWidth >= 720 ? "Search notes or > commands…" : "Search notes…"
    }

    private var activeLocation: (book: NotesBookEntry, chapter: NotesChapterEntry)? {
        if case let .maximizedDiagram(url, _, returnURL) = store.activeMode {
            if let returnURL, let loc = NotesQuickSearchSupport.locateBookAndChapter(for: returnURL, in: store.books) {
                return loc
            }
            if let loc = NotesQuickSearchSupport.locateBookAndChapter(for: url, in: store.books) {
                return loc
            }
        }
        guard let selected = store.selectedEntry else { return nil }
        return NotesQuickSearchSupport.locateBookAndChapter(for: selected.url, in: store.books)
    }

    public var body: some View {
        ZStack {
            DotfilesWindowDragArea()

            HStack(spacing: isUltraCompact ? 4 : 8) {
                HStack(spacing: isUltraCompact ? 3 : 5) {
                    if showSidebarControls {
                        Color.clear
                            .frame(width: NotesChromeMetrics.trafficLightInset - 12, height: 1)

                        DotfilesIconButton(
                            systemName: "sidebar.left",
                            tooltip: "Show Sidebar (⌥⌘S)",
                            accessibilityLabel: "Show Sidebar",
                            size: .toolbar,
                            iconSize: 12.5,
                            surface: .bg,
                            theme: theme
                        ) {
                            if let onToggleSidebar {
                                onToggleSidebar()
                            } else {
                                store.toggleSidebar()
                            }
                        }
                    }

                    if !showInlineSearch {
                        DotfilesIconButton(
                            systemName: "magnifyingglass",
                            tooltip: "Search Notes (⌘P)",
                            accessibilityLabel: "Search Notes",
                            size: .toolbar,
                            iconSize: 12.5,
                            surface: .bg,
                            theme: theme
                        ) {
                            store.focusQuickSearch()
                        }
                    }

                    breadcrumbsView
                }
                .layoutPriority(0)

                Spacer(minLength: 6)

                if showInlineSearch {
                    NotesHeaderSearchField(
                        store: store,
                        controller: activeSearchController,
                        theme: theme,
                        placeholder: searchPlaceholder
                    )
                    .frame(
                        minWidth: searchMinWidth,
                        idealWidth: searchIdealWidth,
                        maxWidth: searchMaxWidth
                    )
                    .layoutPriority(1)

                    Spacer(minLength: 6)
                }

                trailingControls
                    .layoutPriority(2)
            }
            .padding(.leading, showSidebarControls ? 12 : (isCompactTrailing ? 14 : 18))
            .padding(.trailing, isUltraCompact ? 10 : (isCompactTrailing ? 12 : 16))
        }
        .frame(height: NotesChromeMetrics.headerHeight)
        .background(theme.bgColor)
        .overlay(alignment: .bottom) {
            DotfilesDivider(theme: theme, subtle: true)
        }
    }

    // MARK: - Breadcrumbs

    @ViewBuilder
    private var breadcrumbsView: some View {
        if let loc = activeLocation {
            HStack(spacing: 2) {
                if useCompactBreadcrumb {
                    Menu {
                        Section(loc.chapter.name) {
                            if loc.chapter.items.isEmpty {
                                Text("No pages in this chapter")
                            } else {
                                ForEach(loc.chapter.items) { page in
                                    Button {
                                        store.selectEntry(page)
                                    } label: {
                                        if store.selectedEntry?.url == page.url {
                                            Label(NotesQuickSearchSupport.displayTitle(page.title), systemImage: "checkmark")
                                        } else {
                                            Text(NotesQuickSearchSupport.displayTitle(page.title))
                                        }
                                    }
                                }
                            }
                            Button("New Page in \(loc.chapter.name)") {
                                store.startDraft(in: loc.chapter.url)
                            }
                        }
                        Divider()
                        Menu(loc.book.name) {
                            ForEach(loc.book.chapters) { chapter in
                                Section(chapter.name) {
                                    if chapter.items.isEmpty {
                                        Text("Empty chapter")
                                    } else {
                                        ForEach(chapter.items) { page in
                                            Button {
                                                store.selectEntry(page)
                                            } label: {
                                                if store.selectedEntry?.url == page.url {
                                                    Label(NotesQuickSearchSupport.displayTitle(page.title), systemImage: "checkmark")
                                                } else {
                                                    Text(NotesQuickSearchSupport.displayTitle(page.title))
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                            Divider()
                            Button("New Chapter in \(loc.book.name)…") {
                                store.promptNewChapter(in: loc.book.url)
                            }
                        }
                    } label: {
                        HStack(spacing: 5) {
                            NotesBookSpineIcon(
                                bookName: loc.book.name,
                                customIcon: loc.book.icon,
                                theme: theme,
                                scale: 0.84
                            )
                            Text(loc.chapter.name)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(theme.fgMutedColor)
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .frame(maxWidth: chapterTitleMaxWidth, alignment: .leading)
                        }
                        .padding(.horizontal, 5)
                        .padding(.vertical, 4)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize(horizontal: true, vertical: false)
                    .help("\(loc.book.name) › \(loc.chapter.name)")
                } else {
                    Menu {
                        ForEach(loc.book.chapters) { chapter in
                            Section(chapter.name) {
                                if chapter.items.isEmpty {
                                    Text("Empty chapter")
                                } else {
                                    ForEach(chapter.items) { page in
                                        Button {
                                            store.selectEntry(page)
                                        } label: {
                                            if store.selectedEntry?.url == page.url {
                                                Label(NotesQuickSearchSupport.displayTitle(page.title), systemImage: "checkmark")
                                            } else {
                                                Text(NotesQuickSearchSupport.displayTitle(page.title))
                                            }
                                        }
                                    }
                                }
                            }
                        }
                        Divider()
                        Button("New Chapter in \(loc.book.name)…") {
                            store.promptNewChapter(in: loc.book.url)
                        }
                    } label: {
                        HStack(spacing: 5) {
                            NotesBookSpineIcon(
                                bookName: loc.book.name,
                                customIcon: loc.book.icon,
                                customColor: loc.book.color,
                                theme: theme,
                                scale: 0.88
                            )
                            Text(loc.book.name)
                                .font(.system(size: 12.5, weight: .medium))
                                .foregroundStyle(theme.fgMutedColor)
                                .lineLimit(1)
                                .truncationMode(.tail)
                                .frame(maxWidth: bookTitleMaxWidth, alignment: .leading)
                        }
                        .padding(.horizontal, 5)
                        .padding(.vertical, 4)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize(horizontal: true, vertical: false)
                    .help("Browse pages in \(loc.book.name)")

                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(theme.fgSubtleColor)
                        .accessibilityHidden(true)

                    Menu {
                        if loc.chapter.items.isEmpty {
                            Text("No pages in this chapter")
                        } else {
                            ForEach(loc.chapter.items) { page in
                                Button {
                                    store.selectEntry(page)
                                } label: {
                                    if store.selectedEntry?.url == page.url {
                                        Label(NotesQuickSearchSupport.displayTitle(page.title), systemImage: "checkmark")
                                    } else {
                                        Text(NotesQuickSearchSupport.displayTitle(page.title))
                                    }
                                }
                            }
                        }
                        Divider()
                        Button("New Page in \(loc.chapter.name)") {
                            store.startDraft(in: loc.chapter.url)
                        }
                    } label: {
                        Text(loc.chapter.name)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(theme.fgMutedColor)
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .frame(maxWidth: chapterTitleMaxWidth, alignment: .leading)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 4)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize(horizontal: true, vertical: false)
                    .help("Browse pages in \(loc.chapter.name)")
                }

                if case let .maximizedDiagram(_, diagramTitle, _) = store.activeMode, !useCompactBreadcrumb {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(theme.fgSubtleColor)
                        .accessibilityHidden(true)

                    Text(diagramTitle)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(theme.fgOnBgColor)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: diagramTitleMaxWidth, alignment: .leading)
                        .fixedSize(horizontal: true, vertical: false)
                        .padding(.horizontal, 4)
                }
            }
            .fixedSize(horizontal: true, vertical: false)
        } else if let crumb = store.activeBreadcrumb {
            HStack(spacing: 4) {
                if !useCompactBreadcrumb {
                    Text(crumb.bookName)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(theme.fgMutedColor)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: bookTitleMaxWidth, alignment: .leading)
                }
                if let chapter = crumb.chapterName {
                    if !useCompactBreadcrumb {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(theme.fgSubtleColor)
                    }
                    Text(chapter)
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(theme.fgMutedColor)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: chapterTitleMaxWidth, alignment: .leading)
                }
                if isMaximizedDiagram, let itemTitle = crumb.itemTitle, !useCompactBreadcrumb {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(theme.fgSubtleColor)
                    Text(itemTitle)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(theme.fgOnBgColor)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: diagramTitleMaxWidth, alignment: .leading)
                }
            }
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 4)
            .allowsHitTesting(false)
        } else {
            Text("Notes")
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(theme.fgMutedColor)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 4)
                .allowsHitTesting(false)
        }
    }

    // MARK: - Trailing Controls

    @ViewBuilder
    private var trailingControls: some View {
        HStack(spacing: 3) {
            if isPageMode || store.externalConflictDetected {
                saveFeedbackView
            }

            if !isCompactTrailing {
                if isPageMode || store.externalConflictDetected {
                    DotfilesDivider(theme: theme, axis: .vertical)
                        .frame(height: 15)
                        .padding(.horizontal, 5)
                }

                if isPageMode {
                    outlineMenuButton
                    textSizingMenuButton
                }

                if let selected = store.selectedEntry {
                    DotfilesIconButton(
                        systemName: "clock.arrow.circlepath",
                        tooltip: "Page History",
                        accessibilityLabel: "Page History",
                        isActive: store.historyVisible,
                        size: .toolbar,
                        iconSize: 12.5,
                        surface: .bg,
                        theme: theme
                    ) {
                        store.historyVisible.toggle()
                    }

                    let pinned = store.isPinned(selected)
                    DotfilesIconButton(
                        systemName: pinned ? "pin.fill" : "pin",
                        tooltip: pinned ? "Unpin this page" : "Pin this page",
                        accessibilityLabel: pinned ? "Unpin this page" : "Pin this page",
                        isActive: pinned,
                        size: .toolbar,
                        iconSize: 12,
                        surface: .bg,
                        theme: theme
                    ) {
                        store.togglePin(selected)
                    }
                }
            } else if store.selectedEntry != nil || isPageMode {
                compactPageToolsMenu
            }

            plusCreateMenuButton

            DotfilesIconButton(
                systemName: isMaximizedDiagram
                    ? "arrow.down.right.and.arrow.up.left"
                    : "arrow.up.left.and.arrow.down.right",
                tooltip: isMaximizedDiagram ? "Exit Diagram (⇧⌘M)" : "Focus Mode (⇧⌘F)",
                accessibilityLabel: isMaximizedDiagram ? "Exit Diagram" : "Focus Mode",
                isActive: store.focusMode || isMaximizedDiagram,
                size: .toolbar,
                iconSize: 11.5,
                surface: .bg,
                theme: theme
            ) {
                if isMaximizedDiagram {
                    store.exitMaximizedDiagram()
                } else {
                    store.toggleFocusMode()
                }
            }
        }
    }

    // MARK: - Save / Conflict Feedback

    @ViewBuilder
    private var saveFeedbackView: some View {
        let state = NotesSaveFeedbackState.resolve(
            isDirty: store.isPageDirty,
            hasConflict: store.externalConflictDetected
        )

        switch state {
        case .conflict:
            Menu {
                Button("Reload from Disk") {
                    store.reloadActivePageFromDisk()
                }
                Button("Keep Local Edits") {
                    store.dismissConflictKeepMine()
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: state.systemImage)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(theme.statusForegroundColor(for: .orange))
                    Text(state.label)
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(theme.statusForegroundColor(for: .orange))
                }
                .padding(.horizontal, 7)
                .padding(.vertical, 3.5)
                .background(
                    Capsule()
                        .fill(theme.semanticColor(for: .orange).opacity(0.14))
                )
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help(state.tooltip)
            .accessibilityLabel(state.label)

        case .saving:
            HStack(spacing: 5) {
                Image(systemName: state.systemImage)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(theme.statusForegroundColor(for: .orange))
                if !isCompact {
                    Text(state.label)
                        .font(.system(size: 11.5, weight: .regular))
                        .foregroundStyle(theme.fgMutedColor)
                }
            }
            .fixedSize()
            .help(state.tooltip)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(state.label)

        case .saved:
            HStack(spacing: 5) {
                Image(systemName: state.systemImage)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(theme.statusForegroundColor(for: .green))
                if !isCompact {
                    Text(state.label)
                        .font(.system(size: 11.5, weight: .regular))
                        .foregroundStyle(theme.fgMutedColor)
                }
            }
            .fixedSize()
            .help(state.tooltip)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(state.label)
        }
    }

    // MARK: - Outline Heading Menu

    private var outlineMenuButton: some View {
        let headings = NotesOutlineHelper.extractHeadings(from: store.activeDocument)
        return TopBarMenuButton(
            systemName: "list.bullet.indent",
            tooltip: "Page Outline",
            accessibilityLabel: "Page Outline",
            theme: theme
        ) {
            Section("On this page") {
                if headings.isEmpty {
                    Text("No headings on this page")
                } else {
                    ForEach(headings) { heading in
                        let indent = String(repeating: "   ", count: max(0, heading.level - 1))
                        Button("\(indent)\(heading.title)") {
                            store.outlineTarget = heading.id
                        }
                    }
                }
            }

            if !store.backlinks.isEmpty {
                Section("Backlinks (\(store.backlinks.count))") {
                    ForEach(store.backlinks) { linked in
                        Button(NotesQuickSearchSupport.displayTitle(linked.title)) {
                            store.selectEntry(linked)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Text Sizing Menu

    private var textSizingMenuButton: some View {
        let current = Int(round(store.editorFontSize))
        return TopBarMenuButton(
            systemName: "textformat.size",
            tooltip: "Text Size (\(current) pt)",
            accessibilityLabel: "Text Size",
            theme: theme
        ) {
            Button("Smaller") {
                store.setEditorFontSize(NotesChromeMetrics.clampedEditorFontSize(store.editorFontSize - 1))
            }
            .disabled(store.editorFontSize <= NotesChromeMetrics.editorFontSizeRange.lowerBound)

            Button("Default (\(Int(NotesChromeMetrics.defaultEditorFontSize)) pt)") {
                store.setEditorFontSize(NotesChromeMetrics.defaultEditorFontSize)
            }

            Button("Larger") {
                store.setEditorFontSize(NotesChromeMetrics.clampedEditorFontSize(store.editorFontSize + 1))
            }
            .disabled(store.editorFontSize >= NotesChromeMetrics.editorFontSizeRange.upperBound)

            Divider()

            ForEach(NotesChromeMetrics.editorFontSizePresets, id: \.self) { size in
                Button {
                    store.setEditorFontSize(size)
                } label: {
                    if Int(round(size)) == current {
                        Label("\(Int(size)) pt", systemImage: "checkmark")
                    } else {
                        Text("\(Int(size)) pt")
                    }
                }
            }
        }
    }

    // MARK: - Plus Create Menu

    private var plusCreateMenuButton: some View {
        TopBarMenuButton(
            systemName: "plus",
            tooltip: "Create New…",
            accessibilityLabel: "Create New",
            theme: theme
        ) {
            Button("New Page") {
                store.createPageInActiveContext()
            }
            Button("Today’s Daily Note") {
                store.openDailyNote()
            }
            Button("New Diagram") {
                store.createDiagramInActiveContext()
            }
            Divider()
            if let activeBook = activeLocation?.book ?? store.books.first {
                Button("New Chapter in \(activeBook.name)…") {
                    store.promptNewChapter(in: activeBook.url)
                }
            }
            Button("New Book…") {
                store.promptNewBook()
            }
        }
    }

    // MARK: - Ultra-Compact Overflow Menu

    private var compactPageToolsMenu: some View {
        let headings = NotesOutlineHelper.extractHeadings(from: store.activeDocument)
        let currentSize = Int(round(store.editorFontSize))
        return TopBarMenuButton(
            systemName: "ellipsis.circle",
            tooltip: "Page Tools",
            accessibilityLabel: "Page Tools",
            theme: theme
        ) {
            if let selected = store.selectedEntry {
                let pinned = store.isPinned(selected)
                Button(pinned ? "Unpin Page" : "Pin Page") {
                    store.togglePin(selected)
                }
                Button("Page History") {
                    store.historyVisible = true
                }
                Divider()
            }

            if isPageMode {
                Menu("Page Outline") {
                    if headings.isEmpty {
                        Text("No headings on this page")
                    } else {
                        ForEach(headings) { heading in
                            let indent = String(repeating: "   ", count: max(0, heading.level - 1))
                            Button("\(indent)\(heading.title)") {
                                store.outlineTarget = heading.id
                            }
                        }
                    }
                }

                Menu("Text Size (\(currentSize) pt)") {
                    Button("Smaller") {
                        store.setEditorFontSize(NotesChromeMetrics.clampedEditorFontSize(store.editorFontSize - 1))
                    }
                    Button("Default (\(Int(NotesChromeMetrics.defaultEditorFontSize)) pt)") {
                        store.setEditorFontSize(NotesChromeMetrics.defaultEditorFontSize)
                    }
                    Button("Larger") {
                        store.setEditorFontSize(NotesChromeMetrics.clampedEditorFontSize(store.editorFontSize + 1))
                    }
                }

                if !store.backlinks.isEmpty {
                    Menu("Backlinks (\(store.backlinks.count))") {
                        ForEach(store.backlinks) { linked in
                            Button(NotesQuickSearchSupport.displayTitle(linked.title)) {
                                store.selectEntry(linked)
                            }
                        }
                    }
                }
            }
        }
    }
}

private struct TopBarMenuButton<MenuContent: View>: View {
    let systemName: String
    let tooltip: String
    let accessibilityLabel: String
    let theme: NotesThemePalette
    @ViewBuilder let content: () -> MenuContent
    @StateObject private var hoverModel = DotfilesHoverModel()

    var body: some View {
        Menu {
            content()
        } label: {
            Image(systemName: systemName)
                .font(.system(size: 12.5, weight: .medium))
                .foregroundStyle(hoverModel.isHovered ? theme.fgOnBgColor : theme.fgMutedColor)
                .frame(
                    width: DotfilesDesignTokens.toolbarIconHitSize.width,
                    height: DotfilesDesignTokens.toolbarIconHitSize.height
                )
                .background(
                    RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                        .fill(hoverModel.isHovered ? theme.rowHoverColor : Color.clear)
                )
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .onHover { hoverModel.isHovered = $0 }
        .help(tooltip)
        .accessibilityLabel(accessibilityLabel)
    }
}
