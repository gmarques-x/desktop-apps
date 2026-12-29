import Foundation

public struct POSIXPermissionBits: Equatable, Sendable {
    public var ownerRead: Bool
    public var ownerWrite: Bool
    public var ownerExecute: Bool
    public var groupRead: Bool
    public var groupWrite: Bool
    public var groupExecute: Bool
    public var otherRead: Bool
    public var otherWrite: Bool
    public var otherExecute: Bool

    public init(mode: Int) {
        let bits = mode & 0o777
        self.ownerRead = (bits & 0o400) != 0
        self.ownerWrite = (bits & 0o200) != 0
        self.ownerExecute = (bits & 0o100) != 0
        self.groupRead = (bits & 0o040) != 0
        self.groupWrite = (bits & 0o020) != 0
        self.groupExecute = (bits & 0o010) != 0
        self.otherRead = (bits & 0o004) != 0
        self.otherWrite = (bits & 0o002) != 0
        self.otherExecute = (bits & 0o001) != 0
    }

    public init?(octalString: String) {
        let trimmed = octalString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= 4,
              let parsed = Int(trimmed, radix: 8),
              parsed >= 0 && parsed <= 0o777 else {
            return nil
        }
        self.init(mode: parsed)
    }

    public var modeValue: Int {
        var bits = 0
        if ownerRead { bits |= 0o400 }
        if ownerWrite { bits |= 0o200 }
        if ownerExecute { bits |= 0o100 }
        if groupRead { bits |= 0o040 }
        if groupWrite { bits |= 0o020 }
        if groupExecute { bits |= 0o010 }
        if otherRead { bits |= 0o004 }
        if otherWrite { bits |= 0o002 }
        if otherExecute { bits |= 0o001 }
        return bits
    }

    public var octalString: String {
        String(format: "%03o", modeValue)
    }

    public var symbolicString: String {
        FileEntry.formatSymbolicPermissions(modeValue)
    }
}

public struct PermissionReviewItem: Identifiable, Equatable, Sendable {
    public var id: String { url.path }
    public let url: URL
    public let name: String
    public let isDirectory: Bool
    public let currentBits: POSIXPermissionBits?
    public let proposedBits: POSIXPermissionBits
    public let recursiveDescendantCount: Int

    public init(
        url: URL,
        name: String,
        isDirectory: Bool,
        currentBits: POSIXPermissionBits?,
        proposedBits: POSIXPermissionBits,
        recursiveDescendantCount: Int
    ) {
        self.url = FileEntry.standardize(url)
        self.name = name
        self.isDirectory = isDirectory
        self.currentBits = currentBits
        self.proposedBits = proposedBits
        self.recursiveDescendantCount = recursiveDescendantCount
    }

    public var totalAffectedCount: Int {
        1 + recursiveDescendantCount
    }
}

public struct PermissionReviewPlan: Equatable, Sendable {
    public let items: [PermissionReviewItem]
    public let proposedBits: POSIXPermissionBits
    public let recursive: Bool

    public init(items: [PermissionReviewItem], proposedBits: POSIXPermissionBits, recursive: Bool) {
        self.items = items
        self.proposedBits = proposedBits
        self.recursive = recursive
    }

    public var totalAffectedItems: Int {
        items.reduce(0) { $0 + $1.totalAffectedCount }
    }
}

public struct PermissionApplyOutcome: Equatable, Sendable {
    public let succeededCount: Int
    public let failedItems: [(url: URL, reason: String)]
    public let affectedDirectories: Set<String>

    public static func == (lhs: PermissionApplyOutcome, rhs: PermissionApplyOutcome) -> Bool {
        lhs.succeededCount == rhs.succeededCount
            && lhs.affectedDirectories == rhs.affectedDirectories
            && lhs.failedItems.map(\.url) == rhs.failedItems.map(\.url)
            && lhs.failedItems.map(\.reason) == rhs.failedItems.map(\.reason)
    }
}

public enum PermissionsService {
    public static func inspect(url: URL, fileManager fm: FileManager = .default) -> POSIXPermissionBits? {
        guard let attrs = try? fm.attributesOfItem(atPath: url.path),
              let mode = (attrs[.posixPermissions] as? NSNumber)?.intValue else {
            return nil
        }
        return POSIXPermissionBits(mode: mode)
    }

    public static func buildReviewPlan(
        urls: [URL],
        proposedBits: POSIXPermissionBits,
        recursive: Bool,
        fileManager fm: FileManager = .default
    ) -> PermissionReviewPlan {
        let pruned = recursive ? FileTreeService.pruneDescendantURLs(urls) : urls.map(FileEntry.standardize)
        var items: [PermissionReviewItem] = []
        items.reserveCapacity(pruned.count)

        for url in pruned {
            var isDir: ObjCBool = false
            let exists = fm.fileExists(atPath: url.path, isDirectory: &isDir)
            let current = exists ? inspect(url: url, fileManager: fm) : nil
            var descCount = 0
            if recursive && exists && isDir.boolValue {
                if let enumerator = fm.enumerator(
                    at: url,
                    includingPropertiesForKeys: nil,
                    options: [],
                    errorHandler: { _, _ in true }
                ) {
                    for _ in enumerator {
                        descCount += 1
                    }
                }
            }
            items.append(PermissionReviewItem(
                url: url,
                name: url.lastPathComponent,
                isDirectory: isDir.boolValue,
                currentBits: current,
                proposedBits: proposedBits,
                recursiveDescendantCount: descCount
            ))
        }

        return PermissionReviewPlan(items: items, proposedBits: proposedBits, recursive: recursive)
    }

    public static func apply(
        plan: PermissionReviewPlan,
        cancellation: SearchCancellationToken = SearchCancellationToken(),
        fileManager fm: FileManager = .default
    ) -> PermissionApplyOutcome {
        var succeeded = 0
        var failures: [(url: URL, reason: String)] = []
        var affectedDirs = Set<String>()
        let modeNumber = NSNumber(value: plan.proposedBits.modeValue)

        func applyOne(_ url: URL) {
            affectedDirs.insert(url.deletingLastPathComponent().path)
            do {
                try fm.setAttributes([.posixPermissions: modeNumber], ofItemAtPath: url.path)
                succeeded += 1
            } catch {
                failures.append((url, error.localizedDescription))
            }
        }

        for item in plan.items {
            if cancellation.isCancelled { break }
            // Never follow top-level symlinks (chmod follows symlinks and could modify external targets)
            if (try? item.url.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true {
                continue
            }
            applyOne(item.url)
            if plan.recursive && item.isDirectory {
                if let enumerator = fm.enumerator(
                    at: item.url,
                    includingPropertiesForKeys: [.isSymbolicLinkKey],
                    options: [],
                    errorHandler: { _, _ in true }
                ) {
                    for case let child as URL in enumerator {
                        if cancellation.isCancelled { break }
                        // Never chmod symlink targets outside the folder
                        if (try? child.resourceValues(forKeys: [.isSymbolicLinkKey]))?.isSymbolicLink == true {
                            continue
                        }
                        applyOne(FileEntry.standardize(child))
                    }
                }
            }
        }

        return PermissionApplyOutcome(
            succeededCount: succeeded,
            failedItems: failures,
            affectedDirectories: affectedDirs
        )
    }
}
