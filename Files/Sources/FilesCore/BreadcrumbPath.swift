import Foundation

public struct BreadcrumbSegment: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let url: URL
    public let isHome: Bool
    public let isSystemRoot: Bool

    public init(id: String, title: String, url: URL, isHome: Bool = false, isSystemRoot: Bool = false) {
        self.id = id
        self.title = title
        self.url = url
        self.isHome = isHome
        self.isSystemRoot = isSystemRoot
    }
}

public enum BreadcrumbDisplayItem: Identifiable, Equatable, Sendable {
    case segment(BreadcrumbSegment, isActive: Bool, isParent: Bool)
    case collapsedMenu(id: String, hiddenSegments: [BreadcrumbSegment])

    public var id: String {
        switch self {
        case let .segment(seg, _, _): return seg.id
        case let .collapsedMenu(id, _): return id
        }
    }
}

public enum BreadcrumbBuilder {
    public static func segments(
        for url: URL,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser,
        bootVolumeName: String = "Macintosh HD"
    ) -> [BreadcrumbSegment] {
        let normalizedURL = normalize(url)
        let normalizedHome = normalize(homeDirectory)
        let trashURL = normalize(normalizedHome.appendingPathComponent(".Trash", isDirectory: true))

        let path = normalizedURL.path
        let homePath = normalizedHome.path
        let trashPath = trashURL.path

        if path == trashPath {
            return [BreadcrumbSegment(id: trashPath, title: "Trash", url: trashURL)]
        }

        if path == homePath || path.hasPrefix(homePath + "/") {
            var result: [BreadcrumbSegment] = [
                BreadcrumbSegment(id: homePath, title: "~", url: normalizedHome, isHome: true)
            ]
            if path != homePath {
                let relative = String(path.dropFirst(homePath.count + 1))
                let parts = relative.split(separator: "/").map(String.init)
                var current = normalizedHome
                for part in parts {
                    current = current.appendingPathComponent(part, isDirectory: true)
                    result.append(BreadcrumbSegment(id: current.path, title: part, url: current))
                }
            }
            return result
        }

        let rootURL = URL(fileURLWithPath: "/", isDirectory: true)
        var result: [BreadcrumbSegment] = [
            BreadcrumbSegment(id: "/", title: bootVolumeName, url: rootURL, isSystemRoot: true)
        ]

        if path != "/" {
            let parts = path.split(separator: "/").map(String.init)
            var current = rootURL
            for part in parts {
                current = current.appendingPathComponent(part, isDirectory: true)
                result.append(BreadcrumbSegment(id: current.path, title: part, url: current))
            }
        }

        return result
    }

    /// Builds a breadcrumb display list that ALWAYS keeps the active location and its immediate parent
    /// visible on the trailing end, collapsing intermediate ancestors into an ellipsis menu when
    /// `segments` exceed `maxVisibleSegments` or `availableWidth`.
    public static func compactDisplayItems(
        from segments: [BreadcrumbSegment],
        availableWidth: Double,
        keepLeadingRoot: Bool = true
    ) -> [BreadcrumbDisplayItem] {
        guard !segments.isEmpty else { return [] }
        if segments.count <= 2 {
            return segments.enumerated().map { idx, seg in
                .segment(seg, isActive: idx == segments.count - 1, isParent: segments.count == 2 && idx == 0)
            }
        }

        func estimatedWidth(of seg: BreadcrumbSegment) -> Double {
            let title = seg.isHome ? "~" : seg.title
            let iconExtra: Double = seg.isSystemRoot ? 14 : 0
            return min(160, Double(title.count) * 6.8 + 14 + iconExtra)
        }
        let chevronWidth: Double = 14
        let ellipsisWidth: Double = 26

        let fullWidth = segments.reduce(0.0) { $0 + estimatedWidth(of: $1) }
            + Double(max(0, segments.count - 1)) * chevronWidth
        if fullWidth <= availableWidth {
            return segments.enumerated().map { idx, seg in
                .segment(seg, isActive: idx == segments.count - 1, isParent: idx == segments.count - 2)
            }
        }

        // Always keep trailing [parent, active]
        let active = segments[segments.count - 1]
        let parent = segments[segments.count - 2]
        let trailingMandatoryWidth = estimatedWidth(of: active) + estimatedWidth(of: parent) + chevronWidth

        // Decide whether leading root fits alongside ellipsis + parent + active
        let first = segments[0]
        let leadingWidth = estimatedWidth(of: first) + chevronWidth
        let includeLeading = keepLeadingRoot
            && segments.count >= 4
            && (leadingWidth + ellipsisWidth + chevronWidth + trailingMandatoryWidth <= availableWidth)

        let prefixStart = includeLeading ? 1 : 0
        var remainingBudget = availableWidth
            - trailingMandatoryWidth
            - (includeLeading ? leadingWidth : 0)
            - (ellipsisWidth + chevronWidth)

        // Include as many additional trailing ancestors before `parent` as fit
        var extraTrailing: [BreadcrumbSegment] = []
        var hiddenEndIndex = segments.count - 2
        while hiddenEndIndex > prefixStart {
            let candidate = segments[hiddenEndIndex - 1]
            let cost = estimatedWidth(of: candidate) + chevronWidth
            if cost <= remainingBudget {
                extraTrailing.insert(candidate, at: 0)
                remainingBudget -= cost
                hiddenEndIndex -= 1
            } else {
                break
            }
        }

        let hidden = Array(segments[prefixStart..<hiddenEndIndex])
        var items: [BreadcrumbDisplayItem] = []
        if includeLeading {
            items.append(.segment(first, isActive: false, isParent: false))
        }
        if !hidden.isEmpty {
            items.append(.collapsedMenu(id: "collapsed-\(hidden.first?.id ?? "")-\(hidden.count)", hiddenSegments: hidden))
        }
        for seg in extraTrailing {
            items.append(.segment(seg, isActive: false, isParent: false))
        }
        items.append(.segment(parent, isActive: false, isParent: true))
        items.append(.segment(active, isActive: true, isParent: false))
        return items
    }

    private static func normalize(_ url: URL) -> URL {
        let path = url.standardizedFileURL.path
        if path.count > 1, path.hasSuffix("/") {
            return URL(fileURLWithPath: String(path.dropLast()), isDirectory: true)
        }
        return URL(fileURLWithPath: path, isDirectory: true)
    }
}

public enum PathResolver {
    public static func resolve(
        input: String,
        relativeTo currentDirectory: URL,
        homeDirectory: URL = FileManager.default.homeDirectoryForCurrentUser
    ) -> URL {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return currentDirectory.standardizedFileURL
        }

        let expanded: String
        if trimmed == "~" {
            expanded = homeDirectory.path
        } else if trimmed.hasPrefix("~/") {
            let suffix = String(trimmed.dropFirst(2))
            expanded = homeDirectory.appendingPathComponent(suffix).path
        } else if trimmed.hasPrefix("/") {
            expanded = trimmed
        } else {
            expanded = currentDirectory.appendingPathComponent(trimmed).path
        }

        let url = URL(fileURLWithPath: expanded).standardizedFileURL
        let path = url.path
        if path.count > 1, path.hasSuffix("/") {
            return URL(fileURLWithPath: String(path.dropLast()), isDirectory: true)
        }
        return url
    }
}
