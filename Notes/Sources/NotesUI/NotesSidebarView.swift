import NotesCore
import SwiftUI
import UniformTypeIdentifiers

public struct NotesSidebarView: View {
    @Bindable var store: NotesWorkspaceStore
    let theme: NotesThemePalette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(store: NotesWorkspaceStore, theme: NotesThemePalette) {
        self.store = store
        self.theme = theme
    }

    public var body: some View {
        VStack(spacing: 0) {
            // Header (matching EditorSidebarView 30pt paneTabBarHeight)
            HStack(spacing: 4) {
                DotfilesSectionHeader("BOOKS", theme: theme)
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
            .padding(.horizontal, 10)
            .frame(height: DotfilesDesignTokens.paneTabBarHeight)
            .overlay(alignment: .bottom) {
                DotfilesDivider(theme: theme, subtle: true)
            }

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
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(theme.accentForegroundColor)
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
                    .buttonStyle(.plain)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(theme.accentForegroundColor)
                }
                .padding(.horizontal, 16)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(store.books) { book in
                            BookSectionRow(store: store, book: book, theme: theme)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 8)
                }
            }

            // Footer strip
            HStack(spacing: 6) {
                Button {
                    store.promptNewBook()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "plus.circle")
                            .font(.system(size: 11.5, weight: .medium))
                        Text("New Book")
                            .font(.system(size: 11.5, weight: .medium))
                    }
                    .foregroundStyle(theme.fgMutedColor)
                }
                .buttonStyle(.plain)

                Spacer()

                Text("\(store.totalItemCount)")
                    .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(theme.fgSubtleColor)
            }
            .padding(.horizontal, 12)
            .frame(height: DotfilesDesignTokens.subBarHeight)
            .overlay(alignment: .top) {
                DotfilesDivider(theme: theme, subtle: true)
            }
        }
        .frame(width: store.sidebarWidth)
        .background(theme.bgDimColor)
        .overlay(alignment: .trailing) {
            DotfilesDivider(theme: theme, axis: .vertical)
        }
        .animation(DotfilesMotion.animation(.easeInOut(duration: 0.14), reduceMotion: reduceMotion), value: store.expandedBookURLs)
        .animation(DotfilesMotion.animation(.easeInOut(duration: 0.14), reduceMotion: reduceMotion), value: store.expandedChapterURLs)
    }
}

private struct BookSectionRow: View {
    @Bindable var store: NotesWorkspaceStore
    let book: NotesBookEntry
    let theme: NotesThemePalette
    @StateObject private var hoverModel = DotfilesHoverModel()

    private var isExpanded: Bool { store.expandedBookURLs.contains(book.url) }

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                Button {
                    store.toggleBookExpanded(book.url)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(theme.fgSubtleColor)
                            .frame(width: 10)
                        Image(systemName: book.icon ?? "book.closed")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(theme.statusForegroundColor(for: .green))
                            .frame(width: 15)
                        Text(book.name)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(theme.fgOnBgDimColor)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Spacer(minLength: 2)
                    }
                    .padding(.vertical, 5)
                    .padding(.horizontal, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if hoverModel.isHovered {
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
            .background(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                    .fill(hoverModel.isHovered ? theme.bg1Color.opacity(0.65) : .clear)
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
                Divider()
                Button("Reveal in Finder") { store.revealInFinder(book.url) }
                Divider()
                Button("Delete Book…", role: .destructive) {
                    store.requestDelete(url: book.url, title: book.name, kind: .book)
                }
            }

            if isExpanded {
                ForEach(book.chapters) { chapter in
                    ChapterSectionRow(store: store, book: book, chapter: chapter, theme: theme)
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
    @StateObject private var hoverModel = DotfilesHoverModel()

    private var isExpanded: Bool { store.expandedChapterURLs.contains(chapter.url) }

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                Button {
                    store.toggleChapterExpanded(chapter.url)
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 8.5, weight: .bold))
                            .foregroundStyle(theme.fgSubtleColor)
                            .frame(width: 10)
                        Image(systemName: chapter.icon ?? "folder")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(theme.statusForegroundColor(for: .blue))
                            .frame(width: 14)
                        Text(chapter.name)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(theme.fgOnBgDimColor.opacity(0.92))
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Spacer(minLength: 2)
                    }
                    .padding(.leading, 14)
                    .padding(.trailing, 4)
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if hoverModel.isHovered {
                    DotfilesIconButton(
                        systemName: "plus",
                        tooltip: "New Page in \(chapter.name)",
                        accessibilityLabel: "New Page",
                        size: .inline,
                        iconSize: 10,
                        surface: .bgDim,
                        theme: theme
                    ) {
                        store.promptNewPage(in: chapter.url)
                    }
                }
            }
            .background(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                    .fill(hoverModel.isHovered ? theme.bg1Color.opacity(0.60) : .clear)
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
                Button("New Page") { store.promptNewPage(in: chapter.url) }
                Button("New Diagram") { store.promptNewDiagram(in: chapter.url) }
                Divider()
                Button("Rename…") { store.promptRename(url: chapter.url, title: chapter.name, kind: .chapter) }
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
                    PageLeafRow(store: store, chapter: chapter, item: item, theme: theme)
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
    @StateObject private var hoverModel = DotfilesHoverModel()

    private var isSelected: Bool { store.selectedEntry?.url == item.url }

    var body: some View {
        Button {
            store.selectEntry(item)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: item.icon ?? (item.isStandaloneDiagram ? "point.3.connected.trianglepath.dotted" : "doc.text"))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(
                        item.isStandaloneDiagram
                            ? theme.statusForegroundColor(for: .aqua)
                            : (isSelected ? theme.accentForegroundColor : theme.fgMutedColor)
                    )
                    .frame(width: 14)
                Text(item.title)
                    .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? theme.sidebarSelectionFgColor : theme.fgOnBgDimColor)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
            }
            .padding(.leading, 30)
            .padding(.trailing, 8)
            .padding(.vertical, 4.5)
            .background(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                    .fill(
                        isSelected
                            ? theme.selectionBgColor
                            : (hoverModel.isHovered ? theme.bg1Color.opacity(0.60) : .clear)
                    )
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
            Button("Rename…") { store.promptRename(url: item.url, title: item.title, kind: kind) }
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
