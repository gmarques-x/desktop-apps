import NotesCore
import SwiftUI
import UniformTypeIdentifiers

public struct NotesSidebarView: View {
    @Bindable var store: NotesWorkspaceStore
    let theme: NotesThemePalette
    private let explicitWidth: CGFloat?
    private let resizable: Bool
    private let maxResizableWidth: CGFloat?
    private let onToggleSidebar: (() -> Void)?
    private let onAfterSelect: (() -> Void)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(
        store: NotesWorkspaceStore,
        theme: NotesThemePalette,
        width: CGFloat? = nil,
        resizable: Bool = false,
        maxResizableWidth: CGFloat? = nil,
        onToggleSidebar: (() -> Void)? = nil,
        onAfterSelect: (() -> Void)? = nil
    ) {
        self.store = store
        self.theme = theme
        self.explicitWidth = width
        self.resizable = resizable
        self.maxResizableWidth = maxResizableWidth
        self.onToggleSidebar = onToggleSidebar
        self.onAfterSelect = onAfterSelect
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Top titlebar strip matching paper header height (traffic lights on leading, toggle on trailing)
            ZStack {
                DotfilesWindowDragArea()

                HStack(spacing: 6) {
                    Color.clear
                        .frame(width: NotesChromeMetrics.trafficLightInset - 10, height: 1)

                    Spacer(minLength: 4)

                    DotfilesIconButton(
                        systemName: "sidebar.left",
                        tooltip: "Toggle Sidebar (⌥⌘S)",
                        accessibilityLabel: "Toggle Sidebar",
                        size: .toolbar,
                        iconSize: 12.5,
                        surface: .bgDim,
                        theme: theme
                    ) {
                        if let onToggleSidebar {
                            onToggleSidebar()
                        } else {
                            store.toggleSidebar()
                        }
                    }
                }
                .padding(.horizontal, 10)
            }
            .frame(height: NotesChromeMetrics.headerHeight)

            DotfilesSidebarBrandHeader(
                title: "Notes",
                systemImage: "note.text",
                theme: theme
            )
            .padding(.horizontal, 14)
            .padding(.top, 2)
            .padding(.bottom, 8)

            if let errorMessage = store.sidebarLoadError {
                Spacer()
                VStack(spacing: 8) {
                    Image(systemName: "lock.shield")
                        .font(.system(size: 20))
                        .foregroundStyle(theme.statusForegroundColor(for: .orange))
                    Text(errorMessage)
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(theme.fgOnBgDimColor)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 14)
                    Button("Retry") {
                        store.reloadLibrary()
                    }
                    .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
                }
                Spacer()
            } else if store.books.isEmpty {
                Spacer()
                VStack(spacing: 8) {
                    Image(systemName: "books.vertical")
                        .font(.system(size: 22))
                        .foregroundStyle(theme.fgSubtleColor)
                    Text("No books yet")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(theme.fgMutedColor)
                    Button("Create Starter Book") {
                        store.createStarterBook()
                    }
                    .buttonStyle(SuiteButtonStyle(.primary, size: .compact, theme: theme))
                }
                .padding(.horizontal, 16)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        if !store.pinnedEntries.isEmpty {
                            HStack(spacing: 4) {
                                DotfilesSectionHeader("Pinned", style: .sidebar, theme: theme)
                                Spacer()
                            }
                            .padding(.horizontal, 8)
                            .padding(.top, 8)
                            .padding(.bottom, 3)

                            ForEach(store.pinnedEntries) { pinned in
                                PinnedPageRow(
                                    store: store,
                                    item: pinned,
                                    theme: theme,
                                    onAfterSelect: onAfterSelect
                                )
                            }
                        }

                        HStack(spacing: 4) {
                            DotfilesSectionHeader("Books", style: .sidebar, theme: theme)
                            Spacer()
                            DotfilesIconButton(
                                systemName: "arrow.down.right.and.arrow.up.left",
                                tooltip: "Collapse All",
                                accessibilityLabel: "Collapse All",
                                size: .inline,
                                iconSize: 10,
                                surface: .bgDim,
                                theme: theme
                            ) {
                                store.collapseAll()
                            }
                            DotfilesIconButton(
                                systemName: "plus",
                                tooltip: "New Book (⇧⌘N)",
                                accessibilityLabel: "New Book",
                                size: .inline,
                                iconSize: 11,
                                surface: .bgDim,
                                theme: theme
                            ) {
                                store.promptNewBook()
                            }
                        }
                        .padding(.leading, 8)
                        .padding(.trailing, 2)
                        .padding(.top, store.pinnedEntries.isEmpty ? 6 : 14)
                        .padding(.bottom, 3)

                        ForEach(store.books) { book in
                            BookSectionRow(
                                store: store,
                                book: book,
                                theme: theme,
                                onAfterSelect: onAfterSelect
                            )
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.bottom, 12)
                }
            }

            // Bottom New Page footer
            VStack(spacing: 0) {
                DotfilesDivider(theme: theme, subtle: true)

                Button {
                    store.createPageInActiveContext()
                    onAfterSelect?()
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "square.and.pencil")
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(theme.fgMutedColor)
                        Text("New page")
                            .font(DotfilesTypography.sidebarItem)
                            .foregroundStyle(theme.fgOnBgDimColor)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        NotesKeycapView("⌘N", theme: theme)
                    }
                    .padding(.horizontal, 8)
                    .frame(height: 32)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .buttonStyle(
                    DotfilesPlainFocusButtonStyle(
                        theme: theme,
                        cornerRadius: DotfilesDesignTokens.tileRadius,
                        hoverTint: theme.sidebarHoverColor
                    )
                )
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .accessibilityLabel("New page")
                .help("Create a new page (⌘N)")
            }
        }
        .frame(width: explicitWidth ?? store.sidebarWidth)
        .background(theme.bgDimColor)
        .overlay(alignment: .trailing) {
            if resizable {
                SidebarResizeHandle(
                    currentWidth: explicitWidth ?? store.sidebarWidth,
                    maxWidth: maxResizableWidth,
                    theme: theme,
                    onLiveResize: { nextWidth in
                        store.setSidebarWidth(nextWidth, maxAvailableWidth: maxResizableWidth, persist: false)
                    },
                    onEndResize: { finalWidth in
                        store.setSidebarWidth(finalWidth, maxAvailableWidth: maxResizableWidth, persist: true)
                    },
                    onDoubleClickReset: {
                        store.resetSidebarWidth()
                    }
                )
            } else {
                DotfilesDivider(theme: theme, axis: .vertical)
            }
        }
        .animation(DotfilesMotion.animation(.easeInOut(duration: 0.14), reduceMotion: reduceMotion), value: store.expandedBookURLs)
        .animation(DotfilesMotion.animation(.easeInOut(duration: 0.14), reduceMotion: reduceMotion), value: store.expandedChapterURLs)
    }
}

private struct SidebarResizeHandle: View {
    let currentWidth: CGFloat
    let maxWidth: CGFloat?
    let theme: NotesThemePalette
    let onLiveResize: (CGFloat) -> Void
    let onEndResize: (CGFloat) -> Void
    let onDoubleClickReset: () -> Void

    @StateObject private var hoverModel = DotfilesHoverModel()
    @NotesViewState private var dragStartWidth: CGFloat? = nil

    private var isActive: Bool {
        hoverModel.isHovered || dragStartWidth != nil
    }

    var body: some View {
        ZStack(alignment: .trailing) {
            Rectangle()
                .fill(isActive ? theme.accentColor.opacity(dragStartWidth != nil ? 0.85 : 0.55) : theme.dividerColor)
                .frame(width: isActive ? 2 : 1)
                .allowsHitTesting(false)

            Color.clear
                .frame(width: 9)
                .contentShape(Rectangle())
                .background(DotfilesCursorArea(.resizeLeftRight))
                .onHover { hoverModel.isHovered = $0 }
                .onTapGesture(count: 2) {
                    onDoubleClickReset()
                }
                .gesture(
                    DragGesture(minimumDistance: 1, coordinateSpace: .global)
                        .onChanged { value in
                            let start = dragStartWidth ?? currentWidth
                            if dragStartWidth == nil {
                                dragStartWidth = start
                            }
                            onLiveResize(start + value.translation.width)
                        }
                        .onEnded { value in
                            let start = dragStartWidth ?? currentWidth
                            dragStartWidth = nil
                            onEndResize(start + value.translation.width)
                        }
                )
        }
        .frame(width: 9)
        .offset(x: 4)
        .accessibilityLabel("Resize sidebar")
        .help("Drag to resize sidebar (double-click to reset)")
    }
}

private struct PinnedPageRow: View {
    @Bindable var store: NotesWorkspaceStore
    let item: NotesPageEntry
    let theme: NotesThemePalette
    let onAfterSelect: (() -> Void)?
    @StateObject private var hoverModel = DotfilesHoverModel()

    private var isSelected: Bool { store.selectedEntry?.url == item.url }

    var body: some View {
        HStack(spacing: 4) {
            Button {
                store.selectEntry(item)
                onAfterSelect?()
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(theme.accentForegroundColor)
                        .frame(width: 15)
                    Text(NotesQuickSearchSupport.displayTitle(item.title))
                        .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? theme.sidebarSelectionFgColor : theme.fgOnBgDimColor)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 2)
                }
                .padding(.vertical, 5.5)
                .padding(.leading, 8)
                .padding(.trailing, hoverModel.isHovered ? 2 : 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(DotfilesPlainFocusButtonStyle(theme: theme, cornerRadius: DotfilesDesignTokens.tileRadius))

            if hoverModel.isHovered {
                DotfilesIconButton(
                    systemName: "pin.slash",
                    tooltip: "Unpin",
                    accessibilityLabel: "Unpin \(NotesQuickSearchSupport.displayTitle(item.title))",
                    size: .inline,
                    iconSize: 9.5,
                    surface: .bgDim,
                    theme: theme
                ) {
                    store.togglePin(item)
                }
                .padding(.trailing, 2)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: DotfilesDesignTokens.tileRadius, style: .continuous)
                .fill(
                    isSelected
                        ? theme.sidebarSelectionBgColor
                        : (hoverModel.isHovered ? theme.sidebarHoverColor : .clear)
                )
        )
        .onHover { hoverModel.isHovered = $0 }
        .contextMenu {
            let kind: NotesEntryKind = item.isStandaloneDiagram ? .standaloneDiagram : .page
            Button("Unpin Page") { store.togglePin(item) }
            Divider()
            Button("Rename…") { store.promptRename(url: item.url, title: item.title, kind: kind) }
            Menu("Icon") {
                NotesIconPickerMenuContent(store: store, itemURL: item.url, currentIcon: item.icon)
            }
            Button("Duplicate") { store.duplicatePage(item) }
            Button("Move to…") {
                store.pendingMove = NotesPendingMove(url: item.url, title: item.title, kind: kind)
            }
            Divider()
            Button("Reveal in Finder") { store.revealInFinder(item.url) }
            Divider()
            Button("Delete…", role: .destructive) {
                store.requestDelete(url: item.url, title: item.title, kind: kind)
            }
        }
    }
}

private struct BookSectionRow: View {
    @Bindable var store: NotesWorkspaceStore
    let book: NotesBookEntry
    let theme: NotesThemePalette
    let onAfterSelect: (() -> Void)?
    @StateObject private var hoverModel = DotfilesHoverModel()

    private var isExpanded: Bool { store.expandedBookURLs.contains(book.url) }

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                Button {
                    store.toggleBookExpanded(book.url)
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(theme.fgSubtleColor)
                            .frame(width: 10)
                        NotesBookSpineIcon(
                            bookName: book.name,
                            customIcon: book.icon,
                            customColor: book.color,
                            theme: theme
                        )
                        Text(book.name)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(theme.fgOnBgDimColor)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Spacer(minLength: 2)
                    }
                    .padding(.vertical, 5.5)
                    .padding(.horizontal, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(DotfilesPlainFocusButtonStyle(theme: theme, cornerRadius: DotfilesDesignTokens.tileRadius))

                if hoverModel.isHovered {
                    HStack(spacing: 2) {
                        NotesBookColorHoverButton(
                            store: store,
                            book: book,
                            theme: theme
                        )
                        DotfilesIconButton(
                            systemName: "plus",
                            tooltip: "New Chapter in \(book.name)",
                            accessibilityLabel: "New Chapter",
                            size: .inline,
                            iconSize: 10,
                            surface: .bgDim,
                            theme: theme
                        ) {
                            store.promptNewChapter(in: book.url)
                        }
                    }
                }
            }
            .background(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.tileRadius, style: .continuous)
                    .fill(hoverModel.isHovered ? theme.sidebarHoverColor : .clear)
            )
            .onHover { hoverModel.isHovered = $0 }
            .onDrop(of: [.plainText], isTargeted: nil) { providers in
                handleDrop(providers: providers, targetBook: book)
            }
            .onDrag {
                store.draggingURL = book.url
                return NSItemProvider(object: book.url.path as NSString)
            }
            .contextMenu {
                Button("New Chapter") { store.promptNewChapter(in: book.url) }
                Button("Rename…") { store.promptRename(url: book.url, title: book.name, kind: .book) }
                Menu("Book Color") {
                    NotesBookColorMenuContent(store: store, book: book, theme: theme)
                }
                Menu("Icon") {
                    NotesIconPickerMenuContent(store: store, itemURL: book.url, currentIcon: book.icon)
                }
                Divider()
                Button("Reveal in Finder") { store.revealInFinder(book.url) }
                Divider()
                Button("Delete Book…", role: .destructive) {
                    store.requestDelete(url: book.url, title: book.name, kind: .book)
                }
            }

            if isExpanded {
                ForEach(book.chapters) { chapter in
                    ChapterSectionRow(
                        store: store,
                        book: book,
                        chapter: chapter,
                        theme: theme,
                        onAfterSelect: onAfterSelect
                    )
                }
            }
        }
    }

    private func handleDrop(providers: [NSItemProvider], targetBook: NotesBookEntry) -> Bool {
        guard let dragged = store.draggingURL else { return false }
        let pathToMatch = dragged.path
        store.draggingURL = nil

        guard let provider = providers.first else { return false }
        let isBook = store.books.contains(where: { $0.url == dragged })
        let isChapter = store.books.flatMap(\.chapters).contains(where: { $0.url == dragged })
        guard (isBook && dragged != targetBook.url) || isChapter else { return false }

        provider.loadObject(ofClass: NSString.self) { [weak store] reading, _ in
            guard let text = reading as? String, text == pathToMatch else { return }
            Task { @MainActor in
                guard let store else { return }
                if isBook {
                    var order = store.books.map { $0.url.lastPathComponent }
                    let draggedName = dragged.lastPathComponent
                    let targetName = targetBook.url.lastPathComponent
                    order.removeAll { $0 == draggedName }
                    if let idx = order.firstIndex(of: targetName) {
                        order.insert(draggedName, at: idx)
                        store.reorderEntries(in: store.library.rootURL, orderedFileNames: order)
                    }
                } else if isChapter {
                    store.moveEntry(url: dragged, toParent: targetBook.url)
                }
            }
        }
        return true
    }
}

private struct ChapterSectionRow: View {
    @Bindable var store: NotesWorkspaceStore
    let book: NotesBookEntry
    let chapter: NotesChapterEntry
    let theme: NotesThemePalette
    let onAfterSelect: (() -> Void)?
    @StateObject private var hoverModel = DotfilesHoverModel()

    private var isExpanded: Bool { store.expandedChapterURLs.contains(chapter.url) }

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                Button {
                    store.toggleChapterExpanded(chapter.url)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(theme.fgSubtleColor)
                            .frame(width: 10)
                        Image(systemName: chapter.icon ?? "folder")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(theme.fgMutedColor)
                            .frame(width: 14)
                        Text(chapter.name)
                            .font(.system(size: 12.5, weight: .medium))
                            .foregroundStyle(theme.fgOnBgDimColor.opacity(0.94))
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Spacer(minLength: 2)
                        if let stats = store.chapterTaskStats(for: chapter), stats.total > 0, !hoverModel.isHovered {
                            HStack(spacing: 3) {
                                if stats.isComplete {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.system(size: 9))
                                        .foregroundStyle(theme.statusForegroundColor(for: .green))
                                }
                                Text(stats.compactLabel)
                                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                                    .foregroundStyle(stats.isComplete ? theme.statusForegroundColor(for: .green) : theme.fgSubtleColor)
                            }
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(theme.fgColor.opacity(theme.isDark ? 0.07 : 0.06))
                            )
                            .help("\(stats.completed) of \(stats.total) tasks completed in \(chapter.name)")
                        }
                    }
                    .padding(.leading, 16)
                    .padding(.trailing, 4)
                    .padding(.vertical, 5)
                    .contentShape(Rectangle())
                }
                .buttonStyle(DotfilesPlainFocusButtonStyle(theme: theme, cornerRadius: DotfilesDesignTokens.tileRadius))

                if hoverModel.isHovered {
                    DotfilesIconButton(
                        systemName: "plus",
                        tooltip: "New Page in \(chapter.name)",
                        accessibilityLabel: "New Page in \(chapter.name)",
                        size: .inline,
                        iconSize: 10,
                        surface: .bgDim,
                        theme: theme
                    ) {
                        store.startDraft(in: chapter.url)
                        onAfterSelect?()
                    }
                }
            }
            .background(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.tileRadius, style: .continuous)
                    .fill(hoverModel.isHovered ? theme.sidebarHoverColor : .clear)
            )
            .onHover { hoverModel.isHovered = $0 }
            .onDrag {
                store.draggingURL = chapter.url
                return NSItemProvider(object: chapter.url.path as NSString)
            }
            .onDrop(of: [.plainText], isTargeted: nil) { providers in
                handleDrop(providers: providers)
            }
            .contextMenu {
                Button("New Page") {
                    store.startDraft(in: chapter.url)
                    onAfterSelect?()
                }
                Button("New Named Page…") { store.promptNewPage(in: chapter.url) }
                Button("New Diagram…") { store.promptNewDiagram(in: chapter.url) }
                Divider()
                Button("Rename…") { store.promptRename(url: chapter.url, title: chapter.name, kind: .chapter) }
                Menu("Icon") {
                    NotesIconPickerMenuContent(store: store, itemURL: chapter.url, currentIcon: chapter.icon)
                }
                Button("Move to…") {
                    store.pendingMove = NotesPendingMove(url: chapter.url, title: chapter.name, kind: .chapter)
                }
                Divider()
                Button("Reveal in Finder") { store.revealInFinder(chapter.url) }
                Divider()
                Button("Delete Chapter…", role: .destructive) {
                    store.requestDelete(url: chapter.url, title: chapter.name, kind: .chapter)
                }
            }

            if isExpanded {
                ForEach(chapter.items) { item in
                    PageLeafRow(
                        store: store,
                        chapter: chapter,
                        item: item,
                        theme: theme,
                        onAfterSelect: onAfterSelect
                    )
                }
            }
        }
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        guard let dragged = store.draggingURL else { return false }
        let pathToMatch = dragged.path
        store.draggingURL = nil

        let isSameBookChapter = book.chapters.contains(where: { $0.url == dragged }) && dragged != chapter.url
        let isItem = store.books.flatMap { $0.chapters.flatMap(\.items) }.contains(where: { $0.url == dragged })
        guard isSameBookChapter || isItem, let provider = providers.first else { return false }

        provider.loadObject(ofClass: NSString.self) { [weak store] reading, _ in
            guard let text = reading as? String, text == pathToMatch else { return }
            Task { @MainActor in
                guard let store else { return }
                if isSameBookChapter {
                    var order = book.chapters.map { $0.url.lastPathComponent }
                    let dName = dragged.lastPathComponent
                    let tName = chapter.url.lastPathComponent
                    order.removeAll { $0 == dName }
                    if let idx = order.firstIndex(of: tName) {
                        order.insert(dName, at: idx)
                        store.reorderEntries(in: book.url, orderedFileNames: order)
                    }
                } else if isItem {
                    store.moveEntry(url: dragged, toParent: chapter.url)
                }
            }
        }
        return true
    }
}

private struct PageLeafRow: View {
    @Bindable var store: NotesWorkspaceStore
    let chapter: NotesChapterEntry
    let item: NotesPageEntry
    let theme: NotesThemePalette
    let onAfterSelect: (() -> Void)?
    @StateObject private var hoverModel = DotfilesHoverModel()

    private var isSelected: Bool { store.selectedEntry?.url == item.url }
    private var isPinned: Bool { store.isPinned(item) }

    var body: some View {
        Button {
            store.selectEntry(item)
            onAfterSelect?()
        } label: {
            HStack(spacing: 7) {
                Image(systemName: item.icon ?? (item.isStandaloneDiagram ? "point.3.connected.trianglepath.dotted" : "doc.text"))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(
                        item.isStandaloneDiagram
                            ? theme.statusForegroundColor(for: .aqua)
                            : (isSelected ? theme.sidebarSelectionFgColor : theme.fgMutedColor)
                    )
                    .frame(width: 14)
                Text(NotesQuickSearchSupport.displayTitle(item.title))
                    .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                    .foregroundStyle(isSelected ? theme.sidebarSelectionFgColor : theme.fgOnBgDimColor)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
                if isPinned {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(theme.accentForegroundColor.opacity(0.85))
                        .accessibilityLabel("Pinned")
                }
            }
            .padding(.leading, 32)
            .padding(.trailing, 8)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.tileRadius, style: .continuous)
                    .fill(
                        isSelected
                            ? theme.sidebarSelectionBgColor
                            : (hoverModel.isHovered ? theme.sidebarHoverColor : .clear)
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(DotfilesPlainFocusButtonStyle(theme: theme, cornerRadius: DotfilesDesignTokens.tileRadius))
        .onHover { hoverModel.isHovered = $0 }
        .onDrag {
            store.draggingURL = item.url
            return NSItemProvider(object: item.url.path as NSString)
        }
        .onDrop(of: [.plainText], isTargeted: nil) { providers in
            handleDrop(providers: providers)
        }
        .contextMenu {
            let kind: NotesEntryKind = item.isStandaloneDiagram ? .standaloneDiagram : .page
            Button(isPinned ? "Unpin Page" : "Pin Page") {
                store.togglePin(item)
            }
            Divider()
            Button("Rename…") { store.promptRename(url: item.url, title: item.title, kind: kind) }
            Menu("Icon") {
                NotesIconPickerMenuContent(store: store, itemURL: item.url, currentIcon: item.icon)
            }
            Button("Duplicate") { store.duplicatePage(item) }
            Button("Move to…") {
                store.pendingMove = NotesPendingMove(url: item.url, title: item.title, kind: kind)
            }
            Divider()
            Button("Reveal in Finder") { store.revealInFinder(item.url) }
            Divider()
            Button("Delete…", role: .destructive) {
                store.requestDelete(url: item.url, title: item.title, kind: kind)
            }
        }
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        guard let dragged = store.draggingURL else { return false }
        let pathToMatch = dragged.path
        store.draggingURL = nil
        guard dragged != item.url else { return false }

        // Only allow page/standalone-diagram drops onto a page leaf; never Books or Chapters.
        let isSameChapterItem = chapter.items.contains(where: { $0.url == dragged })
        let isAnyItem = store.books.flatMap { $0.chapters.flatMap(\.items) }.contains(where: { $0.url == dragged })
        guard isSameChapterItem || isAnyItem, let provider = providers.first else { return false }

        provider.loadObject(ofClass: NSString.self) { [weak store] reading, _ in
            guard let text = reading as? String, text == pathToMatch else { return }
            Task { @MainActor in
                guard let store else { return }
                if isSameChapterItem {
                    var order = chapter.items.map { $0.url.lastPathComponent }
                    let dName = dragged.lastPathComponent
                    let tName = item.url.lastPathComponent
                    order.removeAll { $0 == dName }
                    if let idx = order.firstIndex(of: tName) {
                        order.insert(dName, at: idx)
                        store.reorderEntries(in: chapter.url, orderedFileNames: order)
                    }
                } else if isAnyItem {
                    store.moveEntry(url: dragged, toParent: chapter.url)
                }
            }
        }
        return true
    }
}
