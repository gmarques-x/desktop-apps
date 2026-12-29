import NotesCore
import SwiftUI

public struct SlashCommandItem: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String
    public let systemImage: String
    public let keywords: [String]
    public let semantic: DotfilesSemanticColor

    public static let all: [SlashCommandItem] = [
        SlashCommandItem(id: "paragraph", title: "Text", subtitle: "Plain paragraph", systemImage: "text.alignleft", keywords: ["text", "paragraph", "plain"], semantic: .neutral),
        SlashCommandItem(id: "h1", title: "Heading 1", subtitle: "Large section heading", systemImage: "textformat.size.larger", keywords: ["h1", "heading", "title"], semantic: .purple),
        SlashCommandItem(id: "h2", title: "Heading 2", subtitle: "Medium section heading", systemImage: "textformat.size", keywords: ["h2", "heading", "subtitle"], semantic: .purple),
        SlashCommandItem(id: "h3", title: "Heading 3", subtitle: "Compact heading", systemImage: "textformat.size.smaller", keywords: ["h3", "heading"], semantic: .purple),
        SlashCommandItem(id: "bullet", title: "Bullet List", subtitle: "Simple unordered list", systemImage: "list.bullet", keywords: ["bullet", "list", "unordered"], semantic: .blue),
        SlashCommandItem(id: "numbered", title: "Numbered List", subtitle: "Ordered numbered list", systemImage: "list.number", keywords: ["number", "ordered", "list"], semantic: .blue),
        SlashCommandItem(id: "checklist", title: "Checklist", subtitle: "Interactive to-do item", systemImage: "checklist", keywords: ["todo", "task", "check", "list"], semantic: .green),
        SlashCommandItem(id: "quote", title: "Quote", subtitle: "Highlighted quotation", systemImage: "text.quote", keywords: ["quote", "blockquote"], semantic: .yellow),
        SlashCommandItem(id: "callout", title: "Callout", subtitle: "Info / tip note card", systemImage: "info.circle", keywords: ["callout", "note", "tip", "warning"], semantic: .aqua),
        SlashCommandItem(id: "code", title: "Code Block", subtitle: "Monospace code snippet", systemImage: "chevron.left.forwardslash.chevron.right", keywords: ["code", "snippet", "fence"], semantic: .orange),
        SlashCommandItem(id: "divider", title: "Divider", subtitle: "Horizontal rule", systemImage: "minus", keywords: ["divider", "line", "rule", "hr"], semantic: .neutral),
        SlashCommandItem(id: "image", title: "Image", subtitle: "Insert image from disk", systemImage: "photo", keywords: ["image", "photo", "picture", "png", "jpg", "screenshot", "img"], semantic: .green),
        SlashCommandItem(id: "diagram", title: "Diagram", subtitle: "Inline shapes & connectors", systemImage: "point.3.connected.trianglepath.dotted", keywords: ["diagram", "chart", "flow", "draw", "shapes"], semantic: .aqua)
    ]

    public static func filtered(query: String) -> [SlashCommandItem] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !trimmed.isEmpty else { return all }
        return all.filter { item in
            item.title.lowercased().contains(trimmed)
                || item.subtitle.lowercased().contains(trimmed)
                || item.keywords.contains(where: { $0.contains(trimmed) })
        }
    }
}

public struct SlashCommandPopover: View {
    public let query: String
    public let selectedIndex: Int
    public let theme: NotesThemePalette
    public let onSelect: (SlashCommandItem) -> Void

    public init(
        query: String,
        selectedIndex: Int,
        theme: NotesThemePalette,
        onSelect: @escaping (SlashCommandItem) -> Void
    ) {
        self.query = query
        self.selectedIndex = selectedIndex
        self.theme = theme
        self.onSelect = onSelect
    }

    public var body: some View {
        let items = SlashCommandItem.filtered(query: query)
        VStack(alignment: .leading, spacing: 2) {
            if items.isEmpty {
                Text("No matching blocks")
                    .font(.system(size: 12))
                    .foregroundStyle(theme.fgMutedColor)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
            } else {
                Text("INSERT BLOCK")
                    .font(.system(size: 10, weight: .semibold))
                    .tracking(0.5)
                    .foregroundStyle(theme.fgSubtleColor)
                    .padding(.horizontal, 10)
                    .padding(.top, 6)
                    .padding(.bottom, 2)

                ScrollView {
                    VStack(alignment: .leading, spacing: 1) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { idx, item in
                            Button {
                                onSelect(item)
                            } label: {
                                HStack(spacing: 10) {
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(theme.bg2Color)
                                        .frame(width: 28, height: 28)
                                        .overlay(
                                            Image(systemName: item.systemImage)
                                                .font(.system(size: 12.5, weight: .medium))
                                                .foregroundStyle(theme.statusForegroundColor(for: item.semantic))
                                        )
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(item.title)
                                            .font(.system(size: 12.5, weight: .semibold))
                                            .foregroundStyle(theme.fgOnBg1Color)
                                        Text(item.subtitle)
                                            .font(.system(size: 11))
                                            .foregroundStyle(theme.fgMutedColor)
                                    }
                                    Spacer()
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(
                                    RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                                        .fill(idx == selectedIndex ? theme.selectionBgColor : .clear)
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 4)
                    .padding(.bottom, 6)
                }
                .frame(maxHeight: 280)
            }
        }
        .frame(width: 270)
        .background(
            RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                .fill(theme.bg1Color)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                .strokeBorder(theme.cardBorderColor, lineWidth: 1)
        )
        .shadow(color: theme.adaptiveShadowColor(darkOpacity: 0.36, lightOpacity: 0.16), radius: 16, y: 6)
    }
}
