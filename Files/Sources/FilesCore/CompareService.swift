import CryptoKit
import Foundation

public enum TextDiffLineKind: Equatable, Sendable {
    case unchanged
    case added
    case removed
}

public struct TextDiffLine: Identifiable, Equatable, Sendable {
    public let id: Int
    public let kind: TextDiffLineKind
    public let leftLineNumber: Int?
    public let rightLineNumber: Int?
    public let text: String

    public init(
        id: Int,
        kind: TextDiffLineKind,
        leftLineNumber: Int?,
        rightLineNumber: Int?,
        text: String
    ) {
        self.id = id
        self.kind = kind
        self.leftLineNumber = leftLineNumber
        self.rightLineNumber = rightLineNumber
        self.text = text
    }
}

public struct FileComparisonResult: Equatable, Sendable {
    public let leftURL: URL
    public let rightURL: URL
    public let leftSize: Int64
    public let rightSize: Int64
    public let leftModified: Date?
    public let rightModified: Date?
    public let leftSHA256: String
    public let rightSHA256: String
    public let areIdentical: Bool
    public let isBinary: Bool
    public let truncatedForDiff: Bool
    public let diffLines: [TextDiffLine]
    public let addedLineCount: Int
    public let removedLineCount: Int

    public init(
        leftURL: URL,
        rightURL: URL,
        leftSize: Int64,
        rightSize: Int64,
        leftModified: Date?,
        rightModified: Date?,
        leftSHA256: String,
        rightSHA256: String,
        areIdentical: Bool,
        isBinary: Bool,
        truncatedForDiff: Bool,
        diffLines: [TextDiffLine],
        addedLineCount: Int,
        removedLineCount: Int
    ) {
        self.leftURL = FileEntry.standardize(leftURL)
        self.rightURL = FileEntry.standardize(rightURL)
        self.leftSize = leftSize
        self.rightSize = rightSize
        self.leftModified = leftModified
        self.rightModified = rightModified
        self.leftSHA256 = leftSHA256
        self.rightSHA256 = rightSHA256
        self.areIdentical = areIdentical
        self.isBinary = isBinary
        self.truncatedForDiff = truncatedForDiff
        self.diffLines = diffLines
        self.addedLineCount = addedLineCount
        self.removedLineCount = removedLineCount
    }
}

public enum FolderDiffStatus: String, CaseIterable, Equatable, Sendable {
    case onlyInLeft
    case onlyInRight
    case different
    case identical

    public var label: String {
        switch self {
        case .onlyInLeft: return "Only in Left"
        case .onlyInRight: return "Only in Right"
        case .different: return "Different"
        case .identical: return "Identical"
        }
    }
}

public struct FolderDiffItem: Identifiable, Equatable, Sendable {
    public var id: String { relativePath }
    public let relativePath: String
    public let status: FolderDiffStatus
    public let isDirectory: Bool
    public let leftURL: URL?
    public let rightURL: URL?
    public let leftSize: Int64?
    public let rightSize: Int64?
    public let leftModified: Date?
    public let rightModified: Date?

    public init(
        relativePath: String,
        status: FolderDiffStatus,
        isDirectory: Bool,
        leftURL: URL?,
        rightURL: URL?,
        leftSize: Int64?,
        rightSize: Int64?,
        leftModified: Date?,
        rightModified: Date?
    ) {
        self.relativePath = relativePath
        self.status = status
        self.isDirectory = isDirectory
        self.leftURL = leftURL.map(FileEntry.standardize)
        self.rightURL = rightURL.map(FileEntry.standardize)
        self.leftSize = leftSize
        self.rightSize = rightSize
        self.leftModified = leftModified
        self.rightModified = rightModified
    }
}

public struct FolderComparisonResult: Equatable, Sendable {
    public let leftRoot: URL
    public let rightRoot: URL
    public let items: [FolderDiffItem]

    public init(leftRoot: URL, rightRoot: URL, items: [FolderDiffItem]) {
        self.leftRoot = FileEntry.standardize(leftRoot)
        self.rightRoot = FileEntry.standardize(rightRoot)
        self.items = items
    }

    public var onlyInLeftCount: Int { items.filter { $0.status == .onlyInLeft }.count }
    public var onlyInRightCount: Int { items.filter { $0.status == .onlyInRight }.count }
    public var differentCount: Int { items.filter { $0.status == .different }.count }
    public var identicalCount: Int { items.filter { $0.status == .identical }.count }
}

public enum ComparisonOutcome: Equatable, Sendable {
    case files(FileComparisonResult)
    case folders(FolderComparisonResult)
}

public enum CompareError: LocalizedError, Equatable, Sendable {
    case requiresTwoItems
    case mismatchedTypes
    case cancelled
    case unreadable(String)

    public var errorDescription: String? {
        switch self {
        case .requiresTwoItems:
            return "Select exactly two files or two folders to compare."
        case .mismatchedTypes:
            return "Cannot compare a file with a folder. Select either two files or two folders."
        case .cancelled:
            return "Comparison was cancelled."
        case let .unreadable(msg):
            return msg
        }
    }
}

public enum CompareService {
    private static let maxTextDiffBytes: Int64 = 1_500_000
    private static let maxDiffLines = 2_500

    public static func compare(
        lhs: URL,
        rhs: URL,
        cancellation: SearchCancellationToken = SearchCancellationToken()
    ) throws -> ComparisonOutcome {
        let fm = FileManager.default
        let stdLeft = FileEntry.standardize(lhs)
        let stdRight = FileEntry.standardize(rhs)

        var leftIsDir: ObjCBool = false
        var rightIsDir: ObjCBool = false
        guard fm.fileExists(atPath: stdLeft.path, isDirectory: &leftIsDir) else {
            throw CompareError.unreadable("“\(stdLeft.lastPathComponent)” does not exist.")
        }
        guard fm.fileExists(atPath: stdRight.path, isDirectory: &rightIsDir) else {
            throw CompareError.unreadable("“\(stdRight.lastPathComponent)” does not exist.")
        }
        guard leftIsDir.boolValue == rightIsDir.boolValue else {
            throw CompareError.mismatchedTypes
        }

        if leftIsDir.boolValue {
            let folderResult = try compareFolders(leftRoot: stdLeft, rightRoot: stdRight, cancellation: cancellation)
            return .folders(folderResult)
        } else {
            let fileResult = try compareFiles(lhs: stdLeft, rhs: stdRight, cancellation: cancellation)
            return .files(fileResult)
        }
    }

    public static func compareFiles(
        lhs: URL,
        rhs: URL,
        cancellation: SearchCancellationToken = SearchCancellationToken()
    ) throws -> FileComparisonResult {
        let leftReport = try ChecksumService.compute(for: lhs, algorithms: [.sha256], cancellation: cancellation)
        let rightReport = try ChecksumService.compute(for: rhs, algorithms: [.sha256], cancellation: cancellation)
        if cancellation.isCancelled { throw CompareError.cancelled }

        let leftHash = leftReport.digests[.sha256] ?? ""
        let rightHash = rightReport.digests[.sha256] ?? ""
        let identical = !leftHash.isEmpty && leftHash == rightHash

        let leftAttrs = try? FileManager.default.attributesOfItem(atPath: lhs.path)
        let rightAttrs = try? FileManager.default.attributesOfItem(atPath: rhs.path)
        let leftMod = leftAttrs?[.modificationDate] as? Date
        let rightMod = rightAttrs?[.modificationDate] as? Date

        if leftReport.fileSize > maxTextDiffBytes || rightReport.fileSize > maxTextDiffBytes {
            return FileComparisonResult(
                leftURL: lhs,
                rightURL: rhs,
                leftSize: leftReport.fileSize,
                rightSize: rightReport.fileSize,
                leftModified: leftMod,
                rightModified: rightMod,
                leftSHA256: leftHash,
                rightSHA256: rightHash,
                areIdentical: identical,
                isBinary: false,
                truncatedForDiff: true,
                diffLines: [],
                addedLineCount: 0,
                removedLineCount: 0
            )
        }

        let leftData = try Data(contentsOf: lhs)
        let rightData = try Data(contentsOf: rhs)
        let isBinary = leftData.prefix(1024).contains(0) || rightData.prefix(1024).contains(0)

        guard !isBinary,
              let leftText = String(data: leftData, encoding: .utf8),
              let rightText = String(data: rightData, encoding: .utf8) else {
            return FileComparisonResult(
                leftURL: lhs,
                rightURL: rhs,
                leftSize: leftReport.fileSize,
                rightSize: rightReport.fileSize,
                leftModified: leftMod,
                rightModified: rightMod,
                leftSHA256: leftHash,
                rightSHA256: rightHash,
                areIdentical: identical,
                isBinary: true,
                truncatedForDiff: false,
                diffLines: [],
                addedLineCount: 0,
                removedLineCount: 0
            )
        }

        let leftLines = splitLines(leftText)
        let rightLines = splitLines(rightText)
        let truncated = leftLines.count > maxDiffLines || rightLines.count > maxDiffLines
        let boundedLeft = Array(leftLines.prefix(maxDiffLines))
        let boundedRight = Array(rightLines.prefix(maxDiffLines))

        let diff = computeLineDiff(left: boundedLeft, right: boundedRight)
        let added = diff.filter { $0.kind == .added }.count
        let removed = diff.filter { $0.kind == .removed }.count

        return FileComparisonResult(
            leftURL: lhs,
            rightURL: rhs,
            leftSize: leftReport.fileSize,
            rightSize: rightReport.fileSize,
            leftModified: leftMod,
            rightModified: rightMod,
            leftSHA256: leftHash,
            rightSHA256: rightHash,
            areIdentical: identical,
            isBinary: false,
            truncatedForDiff: truncated,
            diffLines: diff,
            addedLineCount: added,
            removedLineCount: removed
        )
    }

    public static func compareFolders(
        leftRoot: URL,
        rightRoot: URL,
        cancellation: SearchCancellationToken = SearchCancellationToken()
    ) throws -> FolderComparisonResult {
        let leftMap = try indexFolder(root: leftRoot, cancellation: cancellation)
        let rightMap = try indexFolder(root: rightRoot, cancellation: cancellation)
        if cancellation.isCancelled { throw CompareError.cancelled }

        let allRelativePaths = Set(leftMap.keys).union(rightMap.keys).sorted {
            $0.localizedStandardCompare($1) == .orderedAscending
        }

        var items: [FolderDiffItem] = []
        items.reserveCapacity(allRelativePaths.count)

        for rel in allRelativePaths {
            if cancellation.isCancelled { throw CompareError.cancelled }
            let leftInfo = leftMap[rel]
            let rightInfo = rightMap[rel]

            switch (leftInfo, rightInfo) {
            case let (.some(l), nil):
                items.append(FolderDiffItem(
                    relativePath: rel,
                    status: .onlyInLeft,
                    isDirectory: l.isDirectory,
                    leftURL: l.url,
                    rightURL: nil,
                    leftSize: l.size,
                    rightSize: nil,
                    leftModified: l.modifiedDate,
                    rightModified: nil
                ))
            case let (nil, .some(r)):
                items.append(FolderDiffItem(
                    relativePath: rel,
                    status: .onlyInRight,
                    isDirectory: r.isDirectory,
                    leftURL: nil,
                    rightURL: r.url,
                    leftSize: nil,
                    rightSize: r.size,
                    leftModified: nil,
                    rightModified: r.modifiedDate
                ))
            case let (.some(l), .some(r)):
                let status: FolderDiffStatus
                if l.isDirectory != r.isDirectory {
                    status = .different
                } else if l.isDirectory {
                    status = .identical
                } else if l.size != r.size {
                    status = .different
                } else {
                    let lHash = (try? ChecksumService.compute(for: l.url, algorithms: [.sha256], cancellation: cancellation))?.digests[.sha256]
                    let rHash = (try? ChecksumService.compute(for: r.url, algorithms: [.sha256], cancellation: cancellation))?.digests[.sha256]
                    status = (lHash != nil && lHash == rHash) ? .identical : .different
                }
                items.append(FolderDiffItem(
                    relativePath: rel,
                    status: status,
                    isDirectory: l.isDirectory && r.isDirectory,
                    leftURL: l.url,
                    rightURL: r.url,
                    leftSize: l.size,
                    rightSize: r.size,
                    leftModified: l.modifiedDate,
                    rightModified: r.modifiedDate
                ))
            case (nil, nil):
                break
            }
        }

        return FolderComparisonResult(leftRoot: leftRoot, rightRoot: rightRoot, items: items)
    }

    private struct IndexedItem {
        let url: URL
        let isDirectory: Bool
        let size: Int64?
        let modifiedDate: Date?
    }

    private static func indexFolder(
        root: URL,
        cancellation: SearchCancellationToken
    ) throws -> [String: IndexedItem] {
        let fm = FileManager.default
        let resolvedRoot = FileEntry.standardize(root.resolvingSymlinksInPath())
        let resolvedPrefix = resolvedRoot.path.hasSuffix("/") ? resolvedRoot.path : (resolvedRoot.path + "/")

        guard let enumerator = fm.enumerator(
            at: resolvedRoot,
            includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey],
            options: [.skipsPackageDescendants],
            errorHandler: { _, _ in true }
        ) else {
            return [:]
        }

        var map: [String: IndexedItem] = [:]
        var count = 0
        for case let itemURL as URL in enumerator {
            count += 1
            if (count & 31) == 0 && cancellation.isCancelled {
                throw CompareError.cancelled
            }
            let stdPath = FileEntry.standardize(itemURL).path
            guard stdPath.hasPrefix(resolvedPrefix) else { continue }
            let rel = String(stdPath.dropFirst(resolvedPrefix.count))
            if rel.isEmpty { continue }
            let vals = try? itemURL.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey])
            let isDir = vals?.isDirectory ?? false
            let logicalURL = root.appendingPathComponent(rel)
            map[rel] = IndexedItem(
                url: logicalURL,
                isDirectory: isDir,
                size: isDir ? nil : vals?.fileSize.map(Int64.init),
                modifiedDate: vals?.contentModificationDate
            )
        }
        return map
    }

    private static func splitLines(_ text: String) -> [String] {
        if text.isEmpty { return [] }
        return text.replacingOccurrences(of: "\r\n", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map(String.init)
    }

    /// Standard LCS diff with common-prefix/suffix trimming so typical files diff in O(changed^2).
    public static func computeLineDiff(left: [String], right: [String]) -> [TextDiffLine] {
        var prefixLen = 0
        while prefixLen < left.count && prefixLen < right.count && left[prefixLen] == right[prefixLen] {
            prefixLen += 1
        }
        var suffixLen = 0
        while suffixLen < (left.count - prefixLen)
                && suffixLen < (right.count - prefixLen)
                && left[left.count - 1 - suffixLen] == right[right.count - 1 - suffixLen] {
            suffixLen += 1
        }

        var result: [TextDiffLine] = []
        var nextID = 0

        for idx in 0..<prefixLen {
            result.append(TextDiffLine(
                id: nextID,
                kind: .unchanged,
                leftLineNumber: idx + 1,
                rightLineNumber: idx + 1,
                text: left[idx]
            ))
            nextID += 1
        }

        let midLeft = Array(left[prefixLen..<(left.count - suffixLen)])
        let midRight = Array(right[prefixLen..<(right.count - suffixLen)])
        let m = midLeft.count
        let n = midRight.count

        if m > 0 || n > 0 {
            if m * n <= 1_000_000 {
                var dp = Array(repeating: Array(repeating: 0, count: n + 1), count: m + 1)
                if m > 0 && n > 0 {
                    for i in stride(from: m - 1, through: 0, by: -1) {
                        for j in stride(from: n - 1, through: 0, by: -1) {
                            if midLeft[i] == midRight[j] {
                                dp[i][j] = dp[i + 1][j + 1] + 1
                            } else {
                                dp[i][j] = max(dp[i + 1][j], dp[i][j + 1])
                            }
                        }
                    }
                }

                var i = 0
                var j = 0
                while i < m || j < n {
                    if i < m && j < n && midLeft[i] == midRight[j] {
                        result.append(TextDiffLine(
                            id: nextID,
                            kind: .unchanged,
                            leftLineNumber: prefixLen + i + 1,
                            rightLineNumber: prefixLen + j + 1,
                            text: midLeft[i]
                        ))
                        nextID += 1
                        i += 1
                        j += 1
                    } else if i < m && (j == n || dp[i + 1][j] >= dp[i][j + 1]) {
                        result.append(TextDiffLine(
                            id: nextID,
                            kind: .removed,
                            leftLineNumber: prefixLen + i + 1,
                            rightLineNumber: nil,
                            text: midLeft[i]
                        ))
                        nextID += 1
                        i += 1
                    } else {
                        result.append(TextDiffLine(
                            id: nextID,
                            kind: .added,
                            leftLineNumber: nil,
                            rightLineNumber: prefixLen + j + 1,
                            text: midRight[j]
                        ))
                        nextID += 1
                        j += 1
                    }
                }
            } else {
                // Fallback for very large changed regions: show removals followed by additions
                for i in 0..<m {
                    result.append(TextDiffLine(
                        id: nextID,
                        kind: .removed,
                        leftLineNumber: prefixLen + i + 1,
                        rightLineNumber: nil,
                        text: midLeft[i]
                    ))
                    nextID += 1
                }
                for j in 0..<n {
                    result.append(TextDiffLine(
                        id: nextID,
                        kind: .added,
                        leftLineNumber: nil,
                        rightLineNumber: prefixLen + j + 1,
                        text: midRight[j]
                    ))
                    nextID += 1
                }
            }
        }

        for offset in 0..<suffixLen {
            let lIdx = left.count - suffixLen + offset
            let rIdx = right.count - suffixLen + offset
            result.append(TextDiffLine(
                id: nextID,
                kind: .unchanged,
                leftLineNumber: lIdx + 1,
                rightLineNumber: rIdx + 1,
                text: left[lIdx]
            ))
            nextID += 1
        }

        return result
    }
}
