import CommandCenterCore
import Foundation
import Testing

@Test func nettopParserParsesCSVRows() {
    let sample = """
    ,bytes_in,bytes_out,
    kernel_task.0,30562,25116,
    mDNSResponder.485,20978740,5723856,
    Google Chrome Helper.5510,1048576,262144,
    """
    let rows = NettopParser.parse(csvOutput: sample)
    #expect(rows.count == 3)
    #expect(rows[0] == NettopRow(pid: 0, processName: "kernel_task", bytesIn: 30562, bytesOut: 25116))
    #expect(rows[1].pid == 485)
    #expect(rows[1].bytesIn == 20_978_740)
    #expect(rows[2].processName == "Google Chrome Helper")
    #expect(rows[2].pid == 5510)
}

@Test func lsofParserSortsListenFirstAndDeduplicates() {
    let sample = """
    COMMAND     PID     USER   FD   TYPE             DEVICE SIZE/OFF NODE NAME
    node       7304 gmarques   12u  IPv4 0x1      0t0  TCP 127.0.0.1:5173 (LISTEN)
    node       7304 gmarques   12u  IPv4 0x1      0t0  TCP 127.0.0.1:5173 (LISTEN)
    Chrome     5510 gmarques   22u  IPv4 0x2      0t0  TCP 10.0.0.2:51234->142.250.1.1:443 (ESTABLISHED)
    mDNS       485  _mdns      10u  IPv4 0x3      0t0  UDP *:5353
    """
    let sockets = LsofParser.parse(output: sample)
    #expect(sockets.count == 3)
    #expect(sockets[0].state == "LISTEN")
    #expect(sockets[0].processName == "node")
    #expect(sockets[1].state == "ESTABLISHED")
    #expect(sockets[2].proto == "UDP")
}

@Test func logStreamParserParsesNDJSONEvent() {
    let line = #"{"messageType":"Error","eventType":"logEvent","subsystem":"com.dotfiles.core","category":"themes","threadID":42,"activityIdentifier":7,"processID":912,"timestamp":"2026-12-19 12:27:58.687642+0000","processImagePath":"/Applications/Core.app/Contents/MacOS/Core","eventMessage":"Failed to reload palette"}"#
    let entry = LogStreamParser.parseNDJSONLine(line, id: 77)
    #expect(entry != nil)
    #expect(entry?.id == 77)
    #expect(entry?.level == .error)
    #expect(entry?.processName == "Core")
    #expect(entry?.pid == 912)
    #expect(entry?.subsystem == "com.dotfiles.core")
    #expect(entry?.timestamp == "12:27:58.687")
    #expect(entry?.message == "Failed to reload palette")
}

@Test func networkQualityParserConvertsBitsPerSecondToMbps() {
    let json = #"{"dl_throughput":524000000,"ul_throughput":212000000,"base_rtt":11.5,"responsiveness":1420.4,"dl_responsiveness":1500,"ul_responsiveness":1310,"interface_name":"en0","test_endpoint":"edge.apple.com"}"#
    let res = NetworkQualityParser.parse(jsonData: Data(json.utf8))
    #expect(res != nil)
    #expect(res?.downloadMbps == 524.0)
    #expect(res?.uploadMbps == 212.0)
    #expect(res?.baseRTTMs == 11.5)
    #expect(res?.responsivenessRPM == 1420)
    #expect(res?.interfaceName == "en0")
    #expect(res?.endpointName == "edge.apple.com")
}

@Test func launchctlParserFlagsCrashLoopServices() {
    let sample = """
    PID\tStatus\tLabel
    912\t0\tcom.dotfiles.core
    -\t255\tcom.openssh.ssh-agent
    -\t0\tcom.apple.quicklook
    """
    let agents = LaunchctlParser.parse(output: sample, domain: "gui/501")
    #expect(agents.count == 3)
    #expect(agents[0].label == "com.openssh.ssh-agent")
    #expect(agents[0].isCrashLoop == true)
    #expect(agents[1].label == "com.dotfiles.core")
    #expect(agents[1].status == "Running")
    #expect(agents[2].status == "Stopped")
}

@Test func telemetryRingBufferAndMbpsScaling() {
    var ring = TelemetryRingBuffer(capacity: 4, initialValue: 0)
    ring.push(10)
    ring.push(20)
    ring.push(30)
    ring.push(40)
    ring.push(50)
    #expect(ring.values == [20, 30, 40, 50])
    #expect(ring.latest == 50)
    #expect(ring.peak == 50)
    #expect(TelemetryRingBuffer.niceMbpsUpperBound(for: 3) == 10)
    #expect(TelemetryRingBuffer.niceMbpsUpperBound(for: 42) == 50)
    #expect(TelemetryRingBuffer.niceMbpsUpperBound(for: 780) == 1000)
}

@Test func processFilterEngineSortsByCPUAndMemory() {
    let list = [
        ProcessEntry(pid: 10, ppid: 1, name: "Alpha", user: "me", category: .app, cpuPercent: 12.0, memMB: 5200, threads: 10, state: "Running"),
        ProcessEntry(pid: 20, ppid: 1, name: "Beta", user: "me", category: .dev, cpuPercent: 64.0, memMB: 800, threads: 8, state: "Running"),
        ProcessEntry(pid: 30, ppid: 1, name: "Gamma", user: "root", category: .system, cpuPercent: 2.0, memMB: 120, threads: 4, state: "Sleeping")
    ]
    let byCPU = ProcessFilterEngine.filterAndSort(processes: list, category: .all, searchQuery: "", sortKey: .cpu, ascending: false)
    #expect(byCPU.map(\.name) == ["Beta", "Alpha", "Gamma"])

    let byMem = ProcessFilterEngine.filterAndSort(processes: list, category: .all, searchQuery: "", sortKey: .memMB, ascending: false)
    #expect(byMem.map(\.name) == ["Alpha", "Beta", "Gamma"])

    let issues = ProcessFilterEngine.filterAndSort(processes: list, category: .issues, searchQuery: "", sortKey: .cpu, ascending: false)
    #expect(issues.map(\.name) == ["Beta"])
}

@Test func telemetryHistoryStoreRollingEvictionSelectionAndNoFutureLeak() {
    var history = TelemetryHistoryStore(maxRetentionSeconds: 900, maxSamples: 5, maxProcessesPerSample: 4)
    let t0 = Date(timeIntervalSince1970: 1_700_000_000)

    for i in 0..<4 {
        let ts = t0.addingTimeInterval(TimeInterval(i * 60))
        let snap = SystemTelemetrySnapshot(
            timestamp: ts,
            cpu: CPUSample(totalPercent: Double(10 + i * 15)),
            memory: MemorySample(usedBytes: UInt64(4 + i) * 1_000_000_000, totalBytes: 16_000_000_000),
            thermal: ThermalPowerSample(gpuPercent: nil),
            disk: DiskSample(readMBps: Double(i * 10), writeMBps: 5),
            network: NetworkSample(downMbps: Double(i * 20), upMbps: 2)
        )
        let procs = [
            ProcessEntry(pid: 100, ppid: 1, name: "Worker", user: "me", category: .dev, cpuPercent: Double(5 + i * 10), memMB: 500, downMbps: Double(i * 5), upMbps: 1, threads: 4, state: "Running"),
            ProcessEntry(pid: 200, ppid: 1, name: "BigMem", user: "me", category: .app, cpuPercent: 1.0, memMB: 4000, threads: 6, state: "Sleeping")
        ]
        let evicted = history.append(telemetry: snap, processes: procs, bandwidthAvailable: true)
        #expect(evicted == false)
    }

    #expect(history.samples.count == 4)
    let secondID = history.samples[1].id
    #expect(history.selectSample(id: secondID) == true)
    #expect(history.selectSample(id: 999_999) == false)
    #expect(history.selectedSample?.id == secondID)

    // Sparkline up to second sample must NOT include samples 2 or 3 (no future leak)
    let cpuSparkAtSecond = history.sparklineValues(for: .cpu, upTo: secondID)
    #expect(cpuSparkAtSecond == [10.0, 25.0])
    let workerSparkAtSecond = history.processCPUHistory(forPID: 100, upTo: secondID)
    #expect(workerSparkAtSecond == [5.0, 15.0])

    // Appending a sample > 15 minutes later evicts old samples including the pinned selection
    let lateSnap = SystemTelemetrySnapshot(
        timestamp: t0.addingTimeInterval(1_100),
        cpu: CPUSample(totalPercent: 33.0)
    )
    let evictedPinned = history.append(telemetry: lateSnap, processes: [], bandwidthAvailable: false)
    #expect(evictedPinned == true)
    #expect(history.isReviewingHistory == false)
    #expect(history.selectedSample == nil)
    #expect(history.samples.count == 1)
}

@Test func telemetryHistoryStorePeakAnnotationUsesHonestAttributionOnly() {
    var history = TelemetryHistoryStore(maxRetentionSeconds: 900, maxSamples: 60, maxProcessesPerSample: 8)
    let t0 = Date(timeIntervalSince1970: 1_700_001_000)

    let s1 = SystemTelemetrySnapshot(
        timestamp: t0,
        cpu: CPUSample(totalPercent: 22),
        memory: MemorySample(usedBytes: 8_000_000_000, totalBytes: 16_000_000_000),
        thermal: ThermalPowerSample(gpuPercent: nil),
        disk: DiskSample(readMBps: 12, writeMBps: 8),
        network: NetworkSample(downMbps: 10, upMbps: 2)
    )
    let p1 = [
        ProcessEntry(pid: 10, ppid: 1, name: "IdleApp", user: "me", category: .app, cpuPercent: 18, memMB: 1200, downMbps: 8, upMbps: 1, threads: 4, state: "Running")
    ]
    history.append(telemetry: s1, processes: p1, bandwidthAvailable: true)

    let s2 = SystemTelemetrySnapshot(
        timestamp: t0.addingTimeInterval(20),
        cpu: CPUSample(totalPercent: 84),
        memory: MemorySample(usedBytes: 12_000_000_000, totalBytes: 16_000_000_000),
        thermal: ThermalPowerSample(gpuPercent: nil),
        disk: DiskSample(readMBps: 240, writeMBps: 160),
        network: NetworkSample(downMbps: 150, upMbps: 20)
    )
    let p2 = [
        ProcessEntry(pid: 20, ppid: 1, name: "swift-frontend", user: "me", category: .dev, cpuPercent: 78, memMB: 2100, downMbps: 0, upMbps: 0, threads: 8, state: "Running"),
        ProcessEntry(pid: 21, ppid: 1, name: "Safari", user: "me", category: .app, cpuPercent: 4, memMB: 6500, downMbps: 140, upMbps: 15, threads: 12, state: "Running")
    ]
    history.append(telemetry: s2, processes: p2, bandwidthAvailable: true)

    let cpuPeak = history.peakAnnotation(for: .cpu, in: .oneMinute)
    #expect(cpuPeak?.value == 84)
    #expect(cpuPeak?.topProcessName == "swift-frontend")
    #expect(cpuPeak?.topProcessPID == 20)

    let memPeak = history.peakAnnotation(for: .memory, in: .oneMinute)
    #expect(memPeak?.topProcessName == "Safari")

    let netPeak = history.peakAnnotation(for: .network, in: .oneMinute)
    #expect(netPeak?.topProcessName == "Safari")

    // Disk and GPU must NOT fabricate process attribution
    let diskPeak = history.peakAnnotation(for: .disk, in: .oneMinute)
    #expect(diskPeak?.value == 400)
    #expect(diskPeak?.topProcessName == nil)
    #expect(diskPeak?.topProcessPID == nil)

    // Unavailable GPU telemetry produces nil peak
    let gpuPeak = history.peakAnnotation(for: .gpu, in: .oneMinute)
    #expect(gpuPeak == nil)
}

@Test func processFamilyEngineComputesTotalsAndGuardsCycles() {
    let procs = [
        ProcessEntry(pid: 10, ppid: 1, name: "ParentApp", user: "me", category: .app, cpuPercent: 10, memMB: 300, downMbps: 2, upMbps: 1, threads: 5, state: "Running"),
        ProcessEntry(pid: 11, ppid: 10, name: "HelperA", user: "me", category: .app, cpuPercent: 25, memMB: 200, downMbps: 5, upMbps: 0, threads: 3, state: "Running"),
        ProcessEntry(pid: 12, ppid: 11, name: "Grandchild", user: "me", category: .dev, cpuPercent: 5, memMB: 100, downMbps: 0, upMbps: 0, threads: 2, state: "Sleeping"),
        // Cycle guard check
        ProcessEntry(pid: 99, ppid: 98, name: "CycleA", user: "me", category: .system, cpuPercent: 1, memMB: 10, threads: 1, state: "Sleeping"),
        ProcessEntry(pid: 98, ppid: 99, name: "CycleB", user: "me", category: .system, cpuPercent: 1, memMB: 10, threads: 1, state: "Sleeping")
    ]

    let childCounts = ProcessFamilyEngine.directChildCounts(in: procs)
    #expect(childCounts[10] == 1)
    #expect(childCounts[11] == 1)

    let summary = ProcessFamilyEngine.familySummary(for: 10, in: procs)
    #expect(summary.directChildren.map(\.pid) == [11])
    #expect(summary.descendantCount == 2)
    #expect(summary.totalCPUPercent == 40)
    #expect(summary.totalMemMB == 600)
    #expect(summary.totalBandwidthMbps == 8)

    let helperSummary = ProcessFamilyEngine.familySummary(for: 11, in: procs)
    #expect(helperSummary.parent?.pid == 10)
    #expect(helperSummary.directChildren.map(\.pid) == [12])

    let cycleSummary = ProcessFamilyEngine.familySummary(for: 99, in: procs)
    #expect(cycleSummary.descendantCount == 1)
}

@Test func logGroupingEngineCollapsesConsecutiveRepeatsOnly() {
    let entries = [
        LogEntry(id: 1, timestamp: "12:00:00.000", level: .warn, processName: "Core", pid: 42, subsystem: "sub", category: "cat", threadID: "0x1", activityID: "0x1", message: "retry", rawJSON: "{}"),
        LogEntry(id: 2, timestamp: "12:00:01.000", level: .warn, processName: "Core", pid: 42, subsystem: "sub", category: "cat", threadID: "0x1", activityID: "0x1", message: "retry", rawJSON: "{}"),
        LogEntry(id: 3, timestamp: "12:00:02.000", level: .info, processName: "Core", pid: 42, subsystem: "sub", category: "cat", threadID: "0x1", activityID: "0x1", message: "ok", rawJSON: "{}"),
        LogEntry(id: 4, timestamp: "12:00:03.000", level: .warn, processName: "Core", pid: 42, subsystem: "sub", category: "cat", threadID: "0x1", activityID: "0x1", message: "retry", rawJSON: "{}")
    ]
    let grouped = LogGroupingEngine.groupConsecutive(entries)
    #expect(grouped.count == 3)
    #expect(grouped[0].count == 2)
    #expect(grouped[0].firstTimestamp == "12:00:00.000")
    #expect(grouped[0].lastTimestamp == "12:00:01.000")
    #expect(grouped[0].entryIDs == [1, 2])
    #expect(grouped[1].count == 1)
    #expect(grouped[2].count == 1)
}
