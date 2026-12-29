import NotesCore
import SwiftUI

public struct NotesIconPreset: Identifiable, Equatable, Sendable {
    public var id: String { symbol }
    public let symbol: String
    public let label: String

    public init(symbol: String, label: String) {
        self.symbol = symbol
        self.label = label
    }
}

public struct NotesIconCategory: Identifiable, Equatable, Sendable {
    public var id: String { title }
    public let title: String
    public let items: [NotesIconPreset]

    public init(title: String, items: [NotesIconPreset]) {
        self.title = title
        self.items = items
    }
}

public enum NotesIconCatalog {
    public static let categories: [NotesIconCategory] = [
        NotesIconCategory(
            title: "Structure & Docs",
            items: [
                .init(symbol: "doc.text", label: "Document"),
                .init(symbol: "book.closed", label: "Book"),
                .init(symbol: "folder", label: "Folder"),
                .init(symbol: "tray.full", label: "Archive"),
                .init(symbol: "list.bullet.rectangle", label: "Reference"),
                .init(symbol: "checklist", label: "Checklist")
            ]
        ),
        NotesIconCategory(
            title: "Engineering & Cloud",
            items: [
                .init(symbol: "terminal", label: "Terminal"),
                .init(symbol: "network", label: "Network"),
                .init(symbol: "cloud", label: "Cloud"),
                .init(symbol: "server.rack", label: "Infrastructure"),
                .init(symbol: "cpu", label: "Systems"),
                .init(symbol: "hammer", label: "Build & Lab"),
                .init(symbol: "shield.checkered", label: "Security")
            ]
        ),
        NotesIconCategory(
            title: "Strategy & Planning",
            items: [
                .init(symbol: "compass.drawing", label: "Command Center"),
                .init(symbol: "map", label: "Roadmap"),
                .init(symbol: "chart.line.uptrend.xyaxis", label: "Strategy"),
                .init(symbol: "award", label: "Certification"),
                .init(symbol: "flag.checkered", label: "Milestone"),
                .init(symbol: "calendar", label: "Schedule")
            ]
        ),
        NotesIconCategory(
            title: "Ideas & Visuals",
            items: [
                .init(symbol: "sparkles", label: "AI & Ideas"),
                .init(symbol: "lightbulb", label: "Insights"),
                .init(symbol: "graduationcap", label: "Learning"),
                .init(symbol: "point.3.connected.trianglepath.dotted", label: "Diagram"),
                .init(symbol: "star", label: "Featured"),
                .init(symbol: "bookmark", label: "Bookmark")
            ]
        )
    ]
}

public struct NotesIconPickerMenuContent: View {
    @Bindable var store: NotesWorkspaceStore
    let itemURL: URL
    let currentIcon: String?

    public init(store: NotesWorkspaceStore, itemURL: URL, currentIcon: String?) {
        self.store = store
        self.itemURL = itemURL
        self.currentIcon = currentIcon
    }

    public var body: some View {
        Toggle(
            isOn: Binding(
                get: { currentIcon == nil || currentIcon?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == true },
                set: { _ in
                    store.setIcon(nil, forItemAt: itemURL)
                }
            )
        ) {
            Label("Default Icon", systemImage: "arrow.uturn.backward")
        }

        Divider()

        ForEach(NotesIconCatalog.categories) { category in
            Menu(category.title) {
                ForEach(category.items) { preset in
                    Toggle(
                        isOn: Binding(
                            get: { currentIcon == preset.symbol },
                            set: { _ in
                                store.setIcon(preset.symbol, forItemAt: itemURL)
                            }
                        )
                    ) {
                        Label(preset.label, systemImage: preset.symbol)
                    }
                }
            }
        }
    }
}
