import FilesCore
import Foundation

public enum CommandPaletteCategory: String, Equatable, Sendable {
    case openTab = "Open Tabs"
    case favorite = "Favorites"
    case recent = "Recent"
    case folder = "Folders"
    case workspace = "Workspaces"
    case savedSearch = "Saved Searches"
    case action = "Actions"
}

public struct CommandPaletteItem: Identifiable, Equatable, Sendable {
    public enum Target: Equatable, Sendable {
        case openTab(paneID: UUID, tabID: UUID)
        case navigateDirectory(URL)
        case loadWorkspace(UUID)
        case runSavedSearch(UUID)
        case action(String)
    }

    public let id: String
    public let title: String
    public let subtitle: String
    public let category: CommandPaletteCategory
    public let symbolName: String
    public let shortcutHint: String?
    public let target: Target

    public init(
        id: String,
        title: String,
        subtitle: String,
        category: CommandPaletteCategory,
        symbolName: String,
        shortcutHint: String? = nil,
        target: Target
    ) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.category = category
        self.symbolName = symbolName
        self.shortcutHint = shortcutHint
        self.target = target
    }
}

public enum CommandPaletteMatcher {
    public static func score(query: String, title: String, subtitle: String) -> Int? {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if q.isEmpty { return 1 }

        let lTitle = title.lowercased()
        let lSub = subtitle.lowercased()

        if lTitle == q { return 10_000 }
        if lTitle.hasPrefix(q) { return 5_000 - lTitle.count }
        if let range = lTitle.range(of: q) {
            let offset = lTitle.distance(from: lTitle.startIndex, to: range.lowerBound)
            return 3_000 - offset * 10
        }
        if let subScore = fuzzySubsequenceScore(query: q, text: lTitle) {
            return 1_500 + subScore
        }
        if lSub.contains(q) { return 800 }
        if let subFuzzy = fuzzySubsequenceScore(query: q, text: lSub) {
            return 300 + subFuzzy
        }
        return nil
    }

    private static func fuzzySubsequenceScore(query: String, text: String) -> Int? {
        var textIndex = text.startIndex
        var consecutiveBonus = 0
        var totalScore = 0
        var lastMatched = false

        for ch in query {
            var found = false
            while textIndex < text.endIndex {
                if text[textIndex] == ch {
                    found = true
                    totalScore += lastMatched ? (15 + consecutiveBonus) : 5
                    consecutiveBonus = lastMatched ? consecutiveBonus + 5 : 0
                    lastMatched = true
                    textIndex = text.index(after: textIndex)
                    break
                } else {
                    lastMatched = false
                    textIndex = text.index(after: textIndex)
                }
            }
            if !found { return nil }
        }
        return totalScore
    }
}

@MainActor
@Observable
public final class CommandPaletteModel {
    public var isPresented: Bool = false
    public var query: String = "" {
        didSet {
            if query != oldValue {
                recomputeMatches()
            }
        }
    }
    public private(set) var allItems: [CommandPaletteItem] = []
    public private(set) var filteredItems: [CommandPaletteItem] = []
    public var selectedIndex: Int = 0

    public init() {}

    public func open(items: [CommandPaletteItem]) {
        self.allItems = items
        self.query = ""
        self.selectedIndex = 0
        recomputeMatches()
        self.isPresented = true
    }

    public func close() {
        isPresented = false
        query = ""
        selectedIndex = 0
    }

    public func moveSelection(delta: Int) {
        guard !filteredItems.isEmpty else {
            selectedIndex = 0
            return
        }
        let next = (selectedIndex + delta + filteredItems.count) % filteredItems.count
        selectedIndex = next
    }

    public var selectedItem: CommandPaletteItem? {
        guard filteredItems.indices.contains(selectedIndex) else { return nil }
        return filteredItems[selectedIndex]
    }

    private func recomputeMatches() {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            filteredItems = Array(allItems.prefix(40))
            selectedIndex = 0
            return
        }

        var directPathMatches: [CommandPaletteItem] = []
        if trimmed.hasPrefix("/") || trimmed.hasPrefix("~") {
            let resolved = PathResolver.resolve(
                input: trimmed,
                relativeTo: FileManager.default.homeDirectoryForCurrentUser
            )
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: resolved.path, isDirectory: &isDir), isDir.boolValue {
                directPathMatches.append(CommandPaletteItem(
                    id: "direct-path.\(resolved.path)",
                    title: "Go to \(resolved.lastPathComponent.isEmpty ? resolved.path : resolved.lastPathComponent)",
                    subtitle: resolved.path,
                    category: .folder,
                    symbolName: "arrow.right.circle",
                    target: .navigateDirectory(resolved)
                ))
            }
        }

        let scored: [(item: CommandPaletteItem, score: Int)] = allItems.compactMap { item in
            guard let s = CommandPaletteMatcher.score(query: trimmed, title: item.title, subtitle: item.subtitle) else {
                return nil
            }
            return (item, s)
        }
        let ranked = scored
            .sorted { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                return lhs.item.title.localizedStandardCompare(rhs.item.title) == .orderedAscending
            }
            .prefix(40)
            .map(\.item)
        filteredItems = directPathMatches + ranked.filter { item in
            !directPathMatches.contains(where: { $0.id == item.id })
        }
        selectedIndex = 0
    }
}
