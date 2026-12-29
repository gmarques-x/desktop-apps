import Foundation

/// Compact per-sample process snapshot captured inside rolling telemetry history.
/// Optional bandwidth fields explicitly distinguish unavailable nettop readings from zero.
public struct ProcessSampleRecord: Identifiable, Equatable, Sendable {
    public var id: Int32 { pid }
    public let pid: Int32
    public let ppid: Int32
    public let name: String
    public let user: String
    public let category: ProcessCategory
    public let cpuPercent: Double
    public let memMB: Double
    public let downMbps: Double?
    public let upMbps: Double?
    public let interfaceName: String
    public let threads: Int
    public let state: String
    public let binaryPath: String
    public let bundleIdentifier: String?
    public let isProtected: Bool

    public init(
        pid: Int32,
        ppid: Int32,
        name: String,
        user: String,
        category: ProcessCategory,
        cpuPercent: Double,
        memMB: Double,
        downMbps: Double? = nil,
        upMbps: Double? = nil,
        interfaceName: String = "—",
        threads: Int,
        state: String,
        binaryPath: String = "",
        bundleIdentifier: String? = nil,
        isProtected: Bool = false
    ) {
        self.pid = pid
        self.ppid = ppid
        self.name = name
        self.user = user
        self.category = category
        self.cpuPercent = cpuPercent
        self.memMB = memMB
        self.downMbps = downMbps
        self.upMbps = upMbps
        self.interfaceName = interfaceName
        self.threads = threads
        self.state = state
        self.binaryPath = binaryPath
        self.bundleIdentifier = bundleIdentifier
        self.isProtected = isProtected
    }

    public init(from entry: ProcessEntry, bandwidthAvailable: Bool) {
        self.init(
            pid: entry.pid,
            ppid: entry.ppid,
            name: entry.name,
            user: entry.user,
            category: entry.category,
            cpuPercent: entry.cpuPercent,
            memMB: entry.memMB,
            downMbps: bandwidthAvailable ? entry.downMbps : nil,
            upMbps: bandwidthAvailable ? entry.upMbps : nil,
            interfaceName: entry.interfaceName,
            threads: entry.threads,
            state: entry.state,
            binaryPath: entry.binaryPath,
            bundleIdentifier: entry.bundleIdentifier,
            isProtected: entry.isProtected
        )
    }

    public var totalMbps: Double? {
        guard let down = downMbps, let up = upMbps else { return nil }
        return down + up
    }
}

/// Peak point in a telemetry time window with honest process attribution when known.
public struct TelemetryPeakAnnotation: Equatable, Sendable {
    public let sampleID: UInt64
    public let timestamp: Date
    public let metric: OverviewResourceMetric
    public let value: Double
    public let topProcessName: String?
    public let topProcessPID: Int32?

    public init(
        sampleID: UInt64,
        timestamp: Date,
        metric: OverviewResourceMetric,
        value: Double,
        topProcessName: String? = nil,
        topProcessPID: Int32? = nil
    ) {
        self.sampleID = sampleID
        self.timestamp = timestamp
        self.metric = metric
        self.value = value
        self.topProcessName = topProcessName
        self.topProcessPID = topProcessPID
    }
}

/// Single timestamped entry in the bounded 15-minute rolling history buffer.
public struct TelemetryHistorySample: Identifiable, Equatable, Sendable {
    public let id: UInt64
    public let timestamp: Date
    public let telemetry: SystemTelemetrySnapshot
    public let topProcesses: [ProcessSampleRecord]
    public let topCPUProcess: ProcessSampleRecord?
    public let topMemoryProcess: ProcessSampleRecord?
    public let topNetworkProcess: ProcessSampleRecord?

    public init(
        id: UInt64,
        timestamp: Date,
        telemetry: SystemTelemetrySnapshot,
        topProcesses: [ProcessSampleRecord],
        topCPUProcess: ProcessSampleRecord? = nil,
        topMemoryProcess: ProcessSampleRecord? = nil,
        topNetworkProcess: ProcessSampleRecord? = nil
    ) {
        self.id = id
        self.timestamp = timestamp
        self.telemetry = telemetry
        self.topProcesses = topProcesses
        self.topCPUProcess = topCPUProcess
        self.topMemoryProcess = topMemoryProcess
        self.topNetworkProcess = topNetworkProcess
    }

    public func value(for metric: OverviewResourceMetric) -> Double? {
        switch metric {
        case .cpu:
            return telemetry.cpu.totalPercent
        case .memory:
            return telemetry.memory.usedPercent
        case .gpu:
            return telemetry.thermal.gpuPercent
        case .network:
            return telemetry.network.downMbps + telemetry.network.upMbps
        case .disk:
            return telemetry.disk.readMBps + telemetry.disk.writeMBps
        }
    }

    /// Returns the actual attributed top process for metrics that have real per-process telemetry.
    /// Returns `nil` for GPU and Disk to avoid fabricating attribution.
    public func attributedProcess(for metric: OverviewResourceMetric) -> ProcessSampleRecord? {
        switch metric {
        case .cpu:
            return topCPUProcess
        case .memory:
            return topMemoryProcess
        case .network:
            return topNetworkProcess
        case .gpu, .disk:
            return nil
        }
    }

    public func rankedProcesses(for metric: OverviewResourceMetric) -> [ProcessSampleRecord] {
        switch metric {
        case .memory:
            return topProcesses.sorted { a, b in
                if a.memMB != b.memMB { return a.memMB > b.memMB }
                return a.pid < b.pid
            }
        case .network:
            return topProcesses.sorted { a, b in
                let ta = a.totalMbps ?? -1
                let tb = b.totalMbps ?? -1
                if ta != tb { return ta > tb }
                if a.cpuPercent != b.cpuPercent { return a.cpuPercent > b.cpuPercent }
                return a.pid < b.pid
            }
        case .cpu, .gpu, .disk:
            return topProcesses.sorted { a, b in
                if a.cpuPercent != b.cpuPercent { return a.cpuPercent > b.cpuPercent }
                if a.memMB != b.memMB { return a.memMB > b.memMB }
                return a.pid < b.pid
            }
        }
    }
}

/// Bounded in-memory rolling 15-minute telemetry + compact top-process history store.
public struct TelemetryHistoryStore: Equatable, Sendable {
    public let maxRetentionSeconds: TimeInterval
    public let maxSamples: Int
    public let maxProcessesPerSample: Int

    public private(set) var samples: [TelemetryHistorySample] = []
    public private(set) var selectedSampleID: UInt64?
    private var nextID: UInt64 = 1

    public init(
        maxRetentionSeconds: TimeInterval = 900,
        maxSamples: Int = 900,
        maxProcessesPerSample: Int = 24
    ) {
        self.maxRetentionSeconds = max(10, maxRetentionSeconds)
        self.maxSamples = max(2, maxSamples)
        self.maxProcessesPerSample = max(4, maxProcessesPerSample)
    }

    public var isReviewingHistory: Bool {
        selectedSampleID != nil
    }

    public var latestSample: TelemetryHistorySample? {
        samples.last
    }

    public var selectedSample: TelemetryHistorySample? {
        guard let selectedSampleID else { return nil }
        return samples.first(where: { $0.id == selectedSampleID })
    }

    public var activeSample: TelemetryHistorySample? {
        selectedSample ?? latestSample
    }

    public var timeSpanSeconds: TimeInterval {
        guard let first = samples.first, let last = samples.last, samples.count >= 2 else {
            return 0
        }
        return max(0, last.timestamp.timeIntervalSince(first.timestamp))
    }

    /// Appends a real sample, evicting samples older than `maxRetentionSeconds` or exceeding `maxSamples`.
    /// Returns `true` if a previously selected historical sample was evicted and selection reset to Live.
    @discardableResult
    public mutating func append(
        telemetry: SystemTelemetrySnapshot,
        processes: [ProcessEntry],
        bandwidthAvailable: Bool = true
    ) -> Bool {
        let compact = Self.compactTopProcesses(
            from: processes,
            bandwidthAvailable: bandwidthAvailable,
            maxCount: maxProcessesPerSample
        )

        let topCPU = compact
            .filter { $0.cpuPercent > 0.05 }
            .max(by: { $0.cpuPercent < $1.cpuPercent })
        let topMem = compact
            .filter { $0.memMB > 0 }
            .max(by: { $0.memMB < $1.memMB })
        let topNet = bandwidthAvailable
            ? compact
                .filter { ($0.totalMbps ?? 0) > 0.005 }
                .max(by: { ($0.totalMbps ?? 0) < ($1.totalMbps ?? 0) })
            : nil

        let sample = TelemetryHistorySample(
            id: nextID,
            timestamp: telemetry.timestamp,
            telemetry: telemetry,
            topProcesses: compact,
            topCPUProcess: topCPU,
            topMemoryProcess: topMem,
            topNetworkProcess: topNet
        )
        nextID &+= 1
        samples.append(sample)

        // Evict samples outside rolling age window relative to newest sample
        let cutoff = telemetry.timestamp.addingTimeInterval(-maxRetentionSeconds)
        if let firstValidIdx = samples.firstIndex(where: { $0.timestamp >= cutoff }) {
            if firstValidIdx > 0 {
                samples.removeFirst(firstValidIdx)
            }
        }
        if samples.count > maxSamples {
            samples.removeFirst(samples.count - maxSamples)
        }

        // Reconcile pinned selection if it was evicted
        if let pinnedID = selectedSampleID, !samples.contains(where: { $0.id == pinnedID }) {
            selectedSampleID = nil
            return true
        }
        return false
    }

    /// Selects a specific historical sample by ID, or returns to Live when `nil`.
    /// Unknown IDs are ignored so selection never points to a missing sample.
    @discardableResult
    public mutating func selectSample(id: UInt64?) -> Bool {
        guard let id else {
            selectedSampleID = nil
            return true
        }
        guard samples.contains(where: { $0.id == id }) else {
            return false
        }
        selectedSampleID = id
        return true
    }

    /// Selects the sample closest to `timestamp` within the visible window (or full history).
    @discardableResult
    public mutating func selectNearest(to timestamp: Date, in window: TelemetryTimeWindow? = nil) -> TelemetryHistorySample? {
        let candidates = window.map { windowSamples(for: $0) } ?? samples
        guard let nearest = candidates.min(by: {
            abs($0.timestamp.timeIntervalSince(timestamp)) < abs($1.timestamp.timeIntervalSince(timestamp))
        }) else {
            return nil
        }
        selectedSampleID = nearest.id
        return nearest
    }

    public mutating func returnToLive() {
        selectedSampleID = nil
    }

    /// Returns all real samples within the requested trailing time window.
    public func windowSamples(for window: TelemetryTimeWindow) -> [TelemetryHistorySample] {
        guard let latest = samples.last else { return [] }
        let cutoff = latest.timestamp.addingTimeInterval(-window.seconds)
        return samples.filter { $0.timestamp >= cutoff }
    }

    /// Returns recent non-nil metric values up to the specified sample ID (or latest when `nil`).
    /// Never leaks samples from after the selected historical moment.
    public func sparklineValues(
        for metric: OverviewResourceMetric,
        upTo sampleID: UInt64?,
        maxPoints: Int = 30
    ) -> [Double] {
        guard !samples.isEmpty, maxPoints > 0 else { return [] }
        let endIndex: Int
        if let sampleID, let idx = samples.firstIndex(where: { $0.id == sampleID }) {
            endIndex = idx
        } else {
            endIndex = samples.count - 1
        }
        let startIndex = max(0, endIndex - maxPoints + 1)
        var values: [Double] = []
        values.reserveCapacity(endIndex - startIndex + 1)
        for idx in startIndex...endIndex {
            if let v = samples[idx].value(for: metric) {
                values.append(v)
            }
        }
        return values
    }

    /// Returns recent CPU% samples for a given PID up to `sampleID` (for historical sparklines).
    public func processCPUHistory(
        forPID pid: Int32,
        upTo sampleID: UInt64?,
        maxPoints: Int = 24
    ) -> [Double] {
        guard !samples.isEmpty, maxPoints > 0 else { return [] }
        let endIndex: Int
        if let sampleID, let idx = samples.firstIndex(where: { $0.id == sampleID }) {
            endIndex = idx
        } else {
            endIndex = samples.count - 1
        }
        let startIndex = max(0, endIndex - maxPoints + 1)
        var values: [Double] = []
        values.reserveCapacity(endIndex - startIndex + 1)
        for idx in startIndex...endIndex {
            if let proc = samples[idx].topProcesses.first(where: { $0.pid == pid }) {
                values.append(proc.cpuPercent)
            }
        }
        return values
    }

    /// Computes the peak sample in the requested time window with honest top-process attribution.
    public func peakAnnotation(
        for metric: OverviewResourceMetric,
        in window: TelemetryTimeWindow
    ) -> TelemetryPeakAnnotation? {
        let slice = windowSamples(for: window)
        var bestSample: TelemetryHistorySample?
        var bestValue: Double = -Double.greatestFiniteMagnitude

        for sample in slice {
            guard let v = sample.value(for: metric) else { continue }
            if bestSample == nil || v > bestValue {
                bestSample = sample
                bestValue = v
            }
        }
        guard let peak = bestSample else { return nil }
        let attributed = peak.attributedProcess(for: metric)
        return TelemetryPeakAnnotation(
            sampleID: peak.id,
            timestamp: peak.timestamp,
            metric: metric,
            value: bestValue,
            topProcessName: attributed?.name,
            topProcessPID: attributed?.pid
        )
    }

    /// Builds a bounded deduplicated union of top CPU, top Memory, and top Bandwidth processes.
    public static func compactTopProcesses(
        from processes: [ProcessEntry],
        bandwidthAvailable: Bool,
        maxCount: Int
    ) -> [ProcessSampleRecord] {
        guard !processes.isEmpty, maxCount > 0 else { return [] }
        let cpuQuota = max(4, Int((Double(maxCount) * 0.55).rounded()))
        let memQuota = max(3, Int((Double(maxCount) * 0.30).rounded()))
        let netQuota = max(2, maxCount - cpuQuota - memQuota)

        var selectedPIDs: Set<Int32> = []
        var records: [ProcessSampleRecord] = []
        records.reserveCapacity(min(maxCount, processes.count))

        func add(_ entry: ProcessEntry) {
            guard records.count < maxCount, !selectedPIDs.contains(entry.pid) else { return }
            selectedPIDs.insert(entry.pid)
            records.append(ProcessSampleRecord(from: entry, bandwidthAvailable: bandwidthAvailable))
        }

        let byCPU = processes.sorted {
            if $0.cpuPercent != $1.cpuPercent { return $0.cpuPercent > $1.cpuPercent }
            return $0.pid < $1.pid
        }
        for entry in byCPU.prefix(cpuQuota) {
            add(entry)
        }

        let byMem = processes.sorted {
            if $0.memMB != $1.memMB { return $0.memMB > $1.memMB }
            return $0.pid < $1.pid
        }
        for entry in byMem.prefix(memQuota) {
            add(entry)
        }

        if bandwidthAvailable {
            let byNet = processes
                .filter { $0.totalMbps > 0.005 }
                .sorted {
                    if $0.totalMbps != $1.totalMbps { return $0.totalMbps > $1.totalMbps }
                    return $0.pid < $1.pid
                }
            for entry in byNet.prefix(netQuota) {
                add(entry)
            }
        }

        // Fill remaining slots with next highest CPU processes if still under maxCount
        if records.count < maxCount {
            for entry in byCPU {
                if records.count >= maxCount { break }
                add(entry)
            }
        }

        return records
    }
}
