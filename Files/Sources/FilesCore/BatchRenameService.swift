import Foundation

public enum BatchRenameAddPosition: String, Codable, CaseIterable, Sendable, Identifiable {
    case prefix
    case suffixBeforeExtension
    case suffixAfterExtension

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .prefix: return "Before Name"
        case .suffixBeforeExtension: return "Before Extension"
        case .suffixAfterExtension: return "After Extension"
        }
    }
}

public enum BatchRenameCaseKind: String, Codable, CaseIterable, Sendable, Identifiable {
    case lowercase
    case uppercase
    case titleCase

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .lowercase: return "lowercase"
        case .uppercase: return "UPPERCASE"
        case .titleCase: return "Title Case"
        }
    }
}

public enum BatchRenameNumberPosition: String, Codable, CaseIterable, Sendable, Identifiable {
    case afterBaseName
    case beforeBaseName

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .afterBaseName: return "After Name"
        case .beforeBaseName: return "Before Name"
        }
    }
}

public enum BatchRenameMode: Equatable, Sendable {
    case findReplace(find: String, replace: String, isRegex: Bool, caseSensitive: Bool, stemOnly: Bool)
    case addText(text: String, position: BatchRenameAddPosition)
    case formatNumbering(baseName: String, startIndex: Int, zeroPadding: Int, separator: String, position: BatchRenameNumberPosition)
    case caseTransform(kind: BatchRenameCaseKind, stemOnly: Bool)
}

public enum BatchRenameItemError: Equatable, Sendable {
    case invalidName(String)
    case invalidRegex(String)
    case duplicateInBatch(String)
    case conflictsWithExisting(String)

    public var message: String {
        switch self {
        case let .invalidName(msg): return msg
        case let .invalidRegex(msg): return "Invalid regex: \(msg)"
        case let .duplicateInBatch(name): return "Duplicate name in batch: “\(name)”"
        case let .conflictsWithExisting(name): return "Already exists: “\(name)”"
        }
    }
}

public struct BatchRenamePreviewRow: Identifiable, Equatable, Sendable {
    public var id: String { sourceURL.path }
    public let sourceURL: URL
    public let originalName: String
    public let proposedName: String
    public let isChanged: Bool
    public let error: BatchRenameItemError?

    public init(
        sourceURL: URL,
        originalName: String,
        proposedName: String,
        isChanged: Bool,
        error: BatchRenameItemError?
    ) {
        self.sourceURL = FileEntry.standardize(sourceURL)
        self.originalName = originalName
        self.proposedName = proposedName
        self.isChanged = isChanged
        self.error = error
    }
}

public struct BatchRenamePlan: Equatable, Sendable {
    public let rows: [BatchRenamePreviewRow]

    public init(rows: [BatchRenamePreviewRow]) {
        self.rows = rows
    }

    public var hasErrors: Bool {
        rows.contains { $0.error != nil }
    }

    public var changedCount: Int {
        rows.filter(\.isChanged).count
    }

    public var canApply: Bool {
        !hasErrors && changedCount > 0
    }

    public var firstErrorMessage: String? {
        rows.compactMap(\.error?.message).first
    }
}

public enum BatchRenameService {
    /// Snapshots existing sibling entry names (lowercased) for each parent directory of `urls`
    /// so live batch-rename preview updates require zero filesystem I/O on the main thread.
    public static func snapshotExistingSiblings(
        for urls: [URL],
        fileManager fm: FileManager = .default
    ) -> [String: Set<String>] {
        let parents = Set(urls.map { FileEntry.standardize($0).deletingLastPathComponent().path })
        var map: [String: Set<String>] = [:]
        for parent in parents {
            let names = (try? fm.contentsOfDirectory(atPath: parent)) ?? []
            map[parent] = Set(names.map { $0.lowercased() })
        }
        return map
    }

    public static func preview(
        urls: [URL],
        mode: BatchRenameMode,
        existingSiblingsByParent: [String: Set<String>]? = nil,
        fileManager fm: FileManager = .default
    ) -> BatchRenamePlan {
        let standardized = urls.map(FileEntry.standardize)
        let sourceLowerSet = Set(standardized.map { $0.path.lowercased() })

        // Precompile regex if needed
        var compiledRegex: NSRegularExpression?
        var regexError: String?
        if case let .findReplace(find, _, isRegex, caseSensitive, _) = mode, isRegex, !find.isEmpty {
            let options: NSRegularExpression.Options = caseSensitive ? [] : [.caseInsensitive]
            do {
                compiledRegex = try NSRegularExpression(pattern: find, options: options)
            } catch {
                regexError = error.localizedDescription
            }
        }

        // Compute proposed names
        var rawProposed: [(url: URL, original: String, proposed: String, error: BatchRenameItemError?)] = []
        rawProposed.reserveCapacity(standardized.count)

        for (index, url) in standardized.enumerated() {
            let original = url.lastPathComponent
            if let regexError {
                rawProposed.append((url, original, original, .invalidRegex(regexError)))
                continue
            }
            let proposed = applyMode(mode, to: original, index: index, regex: compiledRegex)
            let nameError = validateProposedName(proposed)
            rawProposed.append((url, original, proposed, nameError))
        }

        // Detect intra-batch duplicates (case-insensitive per parent directory)
        var countByDestLower: [String: Int] = [:]
        for entry in rawProposed {
            let destPathLower = entry.url.deletingLastPathComponent()
                .appendingPathComponent(entry.proposed).path.lowercased()
            countByDestLower[destPathLower, default: 0] += 1
        }

        var rows: [BatchRenamePreviewRow] = []
        rows.reserveCapacity(rawProposed.count)

        for entry in rawProposed {
            let isChanged = entry.proposed != entry.original
            var finalError = entry.error
            if finalError == nil {
                let parentURL = entry.url.deletingLastPathComponent()
                let destURL = parentURL.appendingPathComponent(entry.proposed)
                let destLower = destURL.path.lowercased()
                let existsAtDest: Bool
                if let cached = existingSiblingsByParent?[parentURL.path] {
                    existsAtDest = cached.contains(entry.proposed.lowercased())
                } else {
                    existsAtDest = FileTreeService.itemExistsOnDisk(atPath: destURL.path)
                }
                if (countByDestLower[destLower] ?? 0) > 1 {
                    finalError = .duplicateInBatch(entry.proposed)
                } else if isChanged && !sourceLowerSet.contains(destLower) && existsAtDest {
                    finalError = .conflictsWithExisting(entry.proposed)
                }
            }
            rows.append(BatchRenamePreviewRow(
                sourceURL: entry.url,
                originalName: entry.original,
                proposedName: entry.proposed,
                isChanged: isChanged,
                error: finalError
            ))
        }

        return BatchRenamePlan(rows: rows)
    }

    public static func execute(
        plan: BatchRenamePlan,
        fileManager fm: FileManager = .default
    ) throws -> (renamedURLs: [URL], affectedDirectories: Set<String>, undoOperation: UndoableFileOperation) {
        guard !plan.hasErrors else {
            throw FileOperationError.operationFailed(plan.firstErrorMessage ?? "Batch rename plan contains errors.")
        }
        let changedRows = plan.rows.filter(\.isChanged)
        guard !changedRows.isEmpty else {
            return ([], [], .rename(pairs: []))
        }

        let pairs: [(from: URL, to: URL)] = changedRows.map { row in
            let dst = FileEntry.standardize(row.sourceURL.deletingLastPathComponent().appendingPathComponent(row.proposedName))
            return (from: row.sourceURL, to: dst)
        }

        try FileUndoStack.executeSafeBatchMove(pairs, fileManager: fm)

        var affectedDirs = Set<String>()
        for pair in pairs {
            affectedDirs.insert(pair.from.deletingLastPathComponent().path)
        }
        let undoPairs = pairs.map { UndoMovePair(originalURL: $0.from, currentURL: $0.to) }
        return (pairs.map(\.to), affectedDirs, .rename(pairs: undoPairs))
    }

    // MARK: - Helpers

    private static func splitStemAndExtension(_ filename: String) -> (stem: String, extWithDot: String) {
        let ns = filename as NSString
        let dotRange = ns.range(of: ".", options: .backwards)
        // Preserve dotfiles like ".gitignore" as stem with empty extension
        if dotRange.location > 0 && dotRange.location != NSNotFound {
            let stem = ns.substring(to: dotRange.location)
            let extWithDot = ns.substring(from: dotRange.location)
            return (stem, extWithDot)
        }
        return (filename, "")
    }

    private static func applyMode(
        _ mode: BatchRenameMode,
        to filename: String,
        index: Int,
        regex: NSRegularExpression?
    ) -> String {
        let (stem, extWithDot) = splitStemAndExtension(filename)

        switch mode {
        case let .findReplace(find, replace, isRegex, caseSensitive, stemOnly):
            guard !find.isEmpty else { return filename }
            let target = stemOnly ? stem : filename
            let replaced: String
            if isRegex, let regex {
                let range = NSRange(location: 0, length: (target as NSString).length)
                replaced = regex.stringByReplacingMatches(in: target, options: [], range: range, withTemplate: replace)
            } else {
                let options: String.CompareOptions = caseSensitive ? [] : [.caseInsensitive]
                replaced = target.replacingOccurrences(of: find, with: replace, options: options)
            }
            return stemOnly ? (replaced + extWithDot) : replaced

        case let .addText(text, position):
            guard !text.isEmpty else { return filename }
            switch position {
            case .prefix:
                return text + filename
            case .suffixBeforeExtension:
                return stem + text + extWithDot
            case .suffixAfterExtension:
                return filename + text
            }

        case let .formatNumbering(baseName, startIndex, zeroPadding, separator, position):
            let number = startIndex + index
            let width = max(1, min(zeroPadding, 8))
            let numStr = String(format: "%0\(width)d", number)
            let trimmedBase = baseName.trimmingCharacters(in: .whitespacesAndNewlines)
            let effectiveBase = trimmedBase.isEmpty ? stem : trimmedBase
            let combined: String
            switch position {
            case .afterBaseName:
                combined = "\(effectiveBase)\(separator)\(numStr)"
            case .beforeBaseName:
                combined = "\(numStr)\(separator)\(effectiveBase)"
            }
            return combined + extWithDot

        case let .caseTransform(kind, stemOnly):
            let target = stemOnly ? stem : filename
            let transformed: String
            switch kind {
            case .lowercase:
                transformed = target.lowercased()
            case .uppercase:
                transformed = target.uppercased()
            case .titleCase:
                transformed = target.localizedCapitalized
            }
            return stemOnly ? (transformed + extWithDot) : transformed
        }
    }

    private static func validateProposedName(_ name: String) -> BatchRenameItemError? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return .invalidName("Name cannot be empty.")
        }
        if trimmed == "." || trimmed == ".." {
            return .invalidName("Name cannot be “.” or “..”.")
        }
        if name.contains("/") || name.contains(":") {
            return .invalidName("Name cannot contain “/” or “:”.")
        }
        return nil
    }
}
