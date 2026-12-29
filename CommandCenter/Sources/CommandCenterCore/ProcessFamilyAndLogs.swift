import Foundation

// MARK: - Process Family Inspection

public struct ProcessFamilySummary: Equatable, Sendable {
    public let rootPID: Int32
    public let parent: ProcessEntry?
    public let directChildren: [ProcessEntry]
    public let descendantCount: Int
    public let totalCPUPercent: Double
    public let totalMemMB: Double
    public let totalBandwidthMbps: Double

    public init(
        rootPID: Int32,
        parent: ProcessEntry?,
        directChildren: [ProcessEntry],
        descendantCount: Int,
        totalCPUPercent: Double,
        totalMemMB: Double,
        totalBandwidthMbps: Double
    ) {
        self.rootPID = rootPID
        self.parent = parent
        self.directChildren = directChildren
        self.descendantCount = descendantCount
        self.totalCPUPercent = totalCPUPercent
        self.totalMemMB = totalMemMB
        self.totalBandwidthMbps = totalBandwidthMbps
    }
}

public enum ProcessFamilyEngine {
    /// Computes direct child count for every parent PID present in `processes`.
    public static func directChildCounts(in processes: [ProcessEntry]) -> [Int32: Int] {
        var counts: [Int32: Int] = [:]
        counts.reserveCapacity(processes.count / 2)
        for proc in processes where proc.ppid > 0 && proc.ppid != proc.pid {
            counts[proc.ppid, default: 0] += 1
        }
        return counts
    }

    /// Returns the PID set of `rootPID` plus all its recursive descendants (cycle-safe).
    public static func familyPIDs(for rootPID: Int32, in processes: [ProcessEntry]) -> Set<Int32> {
        var childrenByPPID: [Int32: [Int32]] = [:]
        for proc in processes where proc.ppid != proc.pid {
            childrenByPPID[proc.ppid, default: []].append(proc.pid)
        }

        var visited: Set<Int32> = [rootPID]
        var queue: [Int32] = [rootPID]
        var cursor = 0
        while cursor < queue.count {
            let current = queue[cursor]
            cursor += 1
            for childPID in childrenByPPID[current] ?? [] where !visited.contains(childPID) {
                visited.insert(childPID)
                queue.append(childPID)
            }
        }
        return visited
    }

    /// Summarizes parent, direct children, and aggregate CPU/memory/bandwidth across a process family.
    public static func familySummary(for pid: Int32, in processes: [ProcessEntry]) -> ProcessFamilySummary {
        var byPID: [Int32: ProcessEntry] = [:]
        byPID.reserveCapacity(processes.count)
        var childrenByPPID: [Int32: [ProcessEntry]] = [:]
        for proc in processes {
            byPID[proc.pid] = proc
            if proc.ppid != proc.pid {
                childrenByPPID[proc.ppid, default: []].append(proc)
            }
        }

        let target = byPID[pid]
        let parent: ProcessEntry? = target.flatMap { t in
            t.ppid > 0 && t.ppid != t.pid ? byPID[t.ppid] : nil
        }

        let directChildren = (childrenByPPID[pid] ?? []).sorted { a, b in
            if a.cpuPercent != b.cpuPercent { return a.cpuPercent > b.cpuPercent }
            if a.memMB != b.memMB { return a.memMB > b.memMB }
            return a.pid < b.pid
        }

        // BFS over descendants (cycle-safe)
        var visited: Set<Int32> = [pid]
        var queue: [Int32] = [pid]
        var cursor = 0
        var totalCPU = target?.cpuPercent ?? 0
        var totalMem = target?.memMB ?? 0
        var totalBW = target?.totalMbps ?? 0
        var descendantCount = 0

        while cursor < queue.count {
            let current = queue[cursor]
            cursor += 1
            for child in childrenByPPID[current] ?? [] where !visited.contains(child.pid) {
                visited.insert(child.pid)
                queue.append(child.pid)
                descendantCount += 1
                totalCPU += child.cpuPercent
                totalMem += child.memMB
                totalBW += child.totalMbps
            }
        }

        return ProcessFamilySummary(
            rootPID: pid,
            parent: parent,
            directChildren: directChildren,
            descendantCount: descendantCount,
            totalCPUPercent: totalCPU,
            totalMemMB: totalMem,
            totalBandwidthMbps: totalBW
        )
    }

    /// Finds captured parent and direct children present within a historical snapshot's compact record set.
    public static func historicalFamily(
        for pid: Int32,
        in records: [ProcessSampleRecord]
    ) -> (parent: ProcessSampleRecord?, children: [ProcessSampleRecord]) {
        let target = records.first(where: { $0.pid == pid })
        let parent = target.flatMap { t in
            t.ppid > 0 && t.ppid != t.pid ? records.first(where: { $0.pid == t.ppid }) : nil
        }
        let children = records
            .filter { $0.ppid == pid && $0.pid != pid }
            .sorted { a, b in
                if a.cpuPercent != b.cpuPercent { return a.cpuPercent > b.cpuPercent }
                return a.pid < b.pid
            }
        return (parent, children)
    }
}

// MARK: - Consecutive Repeated Log Grouping

public struct GroupedLogEntry: Identifiable, Equatable, Sendable {
    public var id: UInt64 { latestEntry.id }
    public let latestEntry: LogEntry
    public let firstTimestamp: String
    public let lastTimestamp: String
    public let count: Int
    public let entryIDs: [UInt64]

    public init(
        latestEntry: LogEntry,
        firstTimestamp: String,
        lastTimestamp: String,
        count: Int,
        entryIDs: [UInt64]
    ) {
        self.latestEntry = latestEntry
        self.firstTimestamp = firstTimestamp
        self.lastTimestamp = lastTimestamp
        self.count = count
        self.entryIDs = entryIDs
    }

    public func contains(entryID: UInt64) -> Bool {
        entryIDs.contains(entryID)
    }
}

public enum LogGroupingEngine {
    /// Collapses consecutive identical log messages (same level, process, PID, subsystem, message)
    /// while preserving exact chronological order and tracking repeat counts and timestamp span.
    public static func groupConsecutive(_ entries: [LogEntry]) -> [GroupedLogEntry] {
        guard !entries.isEmpty else { return [] }
        var groups: [GroupedLogEntry] = []
        groups.reserveCapacity(entries.count)

        var currentLatest = entries[0]
        var currentFirstTS = entries[0].timestamp
        var currentIDs: [UInt64] = [entries[0].id]

        for entry in entries.dropFirst() {
            if isSameSignature(currentLatest, entry) {
                currentLatest = entry
                currentIDs.append(entry.id)
            } else {
                groups.append(
                    GroupedLogEntry(
                        latestEntry: currentLatest,
                        firstTimestamp: currentFirstTS,
                        lastTimestamp: currentLatest.timestamp,
                        count: currentIDs.count,
                        entryIDs: currentIDs
                    )
                )
                currentLatest = entry
                currentFirstTS = entry.timestamp
                currentIDs = [entry.id]
            }
        }

        groups.append(
            GroupedLogEntry(
                latestEntry: currentLatest,
                firstTimestamp: currentFirstTS,
                lastTimestamp: currentLatest.timestamp,
                count: currentIDs.count,
                entryIDs: currentIDs
            )
        )
        return groups
    }

    private static func isSameSignature(_ a: LogEntry, _ b: LogEntry) -> Bool {
        a.level == b.level
            && a.processName == b.processName
            && a.pid == b.pid
            && a.subsystem == b.subsystem
            && a.message == b.message
    }
}
