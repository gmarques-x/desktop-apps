import NotesCore
import SwiftUI

public struct NotesSearchPopoverView: View {
    @Bindable var store: NotesWorkspaceStore
    let theme: NotesThemePalette

    public init(store: NotesWorkspaceStore, theme: NotesThemePalette) {
        self.store = store
        self.theme = theme
    }

    public var body: some View {
        let results = store.searchResults
        VStack(alignment: .leading, spacing: 0) {
            if results.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 12))
                        .foregroundStyle(theme.fgSubtleColor)
                    Text("No notes matching “\(store.searchQuery)”")
                        .font(.system(size: 12))
                        .foregroundStyle(theme.fgMutedColor)
                }
                .padding(14)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(results.prefix(20)) { result in
                            Button {
                                if let entry = findEntry(url: result.url) {
                                    store.selectEntry(entry)
                                }
                            } label: {
                                HStack(alignment: .top, spacing: 10) {
                                    Image(systemName: result.isStandaloneDiagram ? "point.3.connected.trianglepath.dotted" : "doc.text")
                                        .font(.system(size: 12.5))
                                        .foregroundStyle(result.isStandaloneDiagram ? theme.statusForegroundColor(for: .aqua) : theme.accentForegroundColor)
                                        .padding(.top, 2)
                                    VStack(alignment: .leading, spacing: 2) {
                                        HStack(spacing: 6) {
                                            Text(result.title)
                                                .font(.system(size: 12.5, weight: .semibold))
                                                .foregroundStyle(theme.fgOnBg1Color)
                                                .lineLimit(1)
                                            Spacer()
                                            Text("\(result.bookName) / \(result.chapterName)")
                                                .font(.system(size: 10.5))
                                                .foregroundStyle(theme.fgSubtleColor)
                                                .lineLimit(1)
                                        }
                                        if !result.snippet.isEmpty {
                                            Text(result.snippet)
                                                .font(.system(size: 11.5))
                                                .foregroundStyle(theme.fgMutedColor)
                                                .lineLimit(1)
                                        }
                                    }
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 4)
                }
                .frame(maxHeight: 320)
            }
        }
        .frame(width: 440)
        .background(
            RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                .fill(theme.bg1Color)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                .strokeBorder(theme.cardBorderColor, lineWidth: 1)
        )
        .shadow(color: theme.adaptiveShadowColor(darkOpacity: 0.36, lightOpacity: 0.16), radius: 18, y: 8)
    }

    private func findEntry(url: URL) -> NotesPageEntry? {
        for book in store.books {
            for chapter in book.chapters {
                if let match = chapter.items.first(where: { $0.url == url }) {
                    return match
                }
            }
        }
        return nil
    }
}
