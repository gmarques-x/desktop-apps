import NotesCore
import SwiftUI

public struct WikiLinkAutocompleteCandidate: Identifiable, Equatable, Sendable {
    public var id: URL { entry.url }
    public let entry: NotesPageEntry
    public let bookName: String
    public let chapterName: String

    public init(entry: NotesPageEntry, bookName: String, chapterName: String) {
        self.entry = entry
        self.bookName = bookName
        self.chapterName = chapterName
    }
}

public struct WikiLinkAutocompletePopover: View {
    public let query: String
    public let candidates: [WikiLinkAutocompleteCandidate]
    public let selectedIndex: Int
    public let theme: NotesThemePalette
    public let onSelect: (WikiLinkAutocompleteCandidate) -> Void

    public init(
        query: String,
        candidates: [WikiLinkAutocompleteCandidate],
        selectedIndex: Int,
        theme: NotesThemePalette,
        onSelect: @escaping (WikiLinkAutocompleteCandidate) -> Void
    ) {
        self.query = query
        self.candidates = candidates
        self.selectedIndex = selectedIndex
        self.theme = theme
        self.onSelect = onSelect
    }

    public static func filteredCandidates(
        books: [NotesBookEntry],
        excludingPageURL: URL?,
        query: String
    ) -> [WikiLinkAutocompleteCandidate] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let excludedPath = excludingPageURL?.standardizedFileURL.path
        var all: [WikiLinkAutocompleteCandidate] = []

        for book in books {
            for chapter in book.chapters {
                for item in chapter.items where !item.isStandaloneDiagram {
                    if item.url.standardizedFileURL.path == excludedPath { continue }
                    all.append(
                        WikiLinkAutocompleteCandidate(
                            entry: item,
                            bookName: book.name,
                            chapterName: chapter.name
                        )
                    )
                }
            }
        }

        guard !trimmed.isEmpty else {
            return Array(all.prefix(12))
        }

        let opts: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        let matched = all.filter { cand in
            cand.entry.title.range(of: trimmed, options: opts) != nil
                || cand.chapterName.range(of: trimmed, options: opts) != nil
                || cand.bookName.range(of: trimmed, options: opts) != nil
        }

        let lower = trimmed.lowercased()
        let sorted = matched.sorted { lhs, rhs in
            let lt = lhs.entry.title.lowercased()
            let rt = rhs.entry.title.lowercased()
            let ls = lt == lower ? 3 : (lt.hasPrefix(lower) ? 2 : (lt.contains(lower) ? 1 : 0))
            let rs = rt == lower ? 3 : (rt.hasPrefix(lower) ? 2 : (rt.contains(lower) ? 1 : 0))
            if ls != rs { return ls > rs }
            return lhs.entry.title.localizedStandardCompare(rhs.entry.title) == .orderedAscending
        }
        return Array(sorted.prefix(12))
    }

    public var body: some View {
        let clampedSelected = candidates.isEmpty ? 0 : min(max(0, selectedIndex), candidates.count - 1)

        VStack(alignment: .leading, spacing: 2) {
            if candidates.isEmpty {
                Text(query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? "No other pages yet"
                    : "No pages match “\(query)”")
                    .font(.system(size: 12))
                    .foregroundStyle(theme.fgMutedColor)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
            } else {
                HStack {
                    Text("LINK PAGE")
                        .font(.system(size: 10, weight: .semibold))
                        .tracking(0.55)
                        .foregroundStyle(theme.fgSubtleColor)
                    Spacer()
                    Text("↑↓ · ↩")
                        .font(.system(size: 10, weight: .medium).monospaced())
                        .foregroundStyle(theme.fgSubtleColor)
                }
                .padding(.horizontal, 10)
                .padding(.top, 7)
                .padding(.bottom, 3)

                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(Array(candidates.enumerated()), id: \.element.id) { idx, candidate in
                                let isSelected = (idx == clampedSelected)
                                Button {
                                    onSelect(candidate)
                                } label: {
                                    HStack(spacing: 9) {
                                        Image(systemName: candidate.entry.icon ?? "doc.text")
                                            .font(.system(size: 12, weight: .medium))
                                            .foregroundStyle(isSelected ? theme.accentForegroundColor : theme.fgMutedColor)
                                            .frame(width: 18)

                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(NotesQuickSearchSupport.displayTitle(candidate.entry.title))
                                                .font(.system(size: 12.5, weight: .semibold))
                                                .foregroundStyle(isSelected ? theme.fgOnSelectionColor : theme.fgOnBg1Color)
                                                .lineLimit(1)
                                            Text("\(candidate.bookName) / \(candidate.chapterName)")
                                                .font(.system(size: 10.5))
                                                .foregroundStyle(
                                                    isSelected
                                                        ? theme.fgOnSelectionColor.opacity(0.78)
                                                        : theme.fgMutedColor
                                                )
                                                .lineLimit(1)
                                        }

                                        Spacer(minLength: 6)

                                        if isSelected {
                                            Image(systemName: "return")
                                                .font(.system(size: 10.5, weight: .semibold))
                                                .foregroundStyle(theme.accentForegroundColor)
                                                .accessibilityHidden(true)
                                        }
                                    }
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 5)
                                    .background(
                                        RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                                            .fill(isSelected ? theme.selectionBgColor : .clear)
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
                                .id(candidate.id)
                            }
                        }
                        .padding(.horizontal, 5)
                        .padding(.bottom, 6)
                    }
                    .frame(maxHeight: 248)
                    .onChange(of: clampedSelected) { _, newIdx in
                        if candidates.indices.contains(newIdx) {
                            withAnimation(.easeOut(duration: 0.1)) {
                                proxy.scrollTo(candidates[newIdx].id, anchor: .center)
                            }
                        }
                    }
                }
            }
        }
        .frame(width: 310)
        .background(
            RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius + 2, style: .continuous)
                .fill(theme.bg1Color)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius + 2, style: .continuous)
                .strokeBorder(theme.cardBorderColor, lineWidth: 1)
        )
        .shadow(color: theme.adaptiveShadowColor(darkOpacity: 0.36, lightOpacity: 0.16), radius: 18, y: 6)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Wiki link page suggestions")
    }
}
