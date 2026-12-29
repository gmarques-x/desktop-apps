import CommandCenterCore
import Darwin
import SwiftUI

public struct OverviewView: View {
    @Bindable var store: CommandCenterStore
    let theme: DotfilesThemePalette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    public init(store: CommandCenterStore, theme: DotfilesThemePalette) {
        self.store = store
        self.theme = theme
    }

    public var body: some View {
        GeometryReader { geo in
            let isWideTiles = geo.size.width >= 760
            let isNarrowForDrawer = geo.size.width < 980
            let showHistoricalInspector = store.selectedHistoricalProcess != nil && store.isReviewingHistory

            ZStack(alignment: .trailing) {
                HStack(spacing: 0) {
                    mainOverviewScroll(isWideTiles: isWideTiles)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(theme.bgColor)

                    if showHistoricalInspector && !isNarrowForDrawer,
                       let record = store.selectedHistoricalProcess,
                       let sample = store.selectedHistoricalSampleForInspector {
                        HistoricalProcessInspectorView(
                            record: record,
                            sample: sample,
                            sparklineValues: store.overviewProcessSparkline(forPID: record.pid),
                            relatedLogCount: store.relatedLogs(around: sample.timestamp, processName: record.name).count,
                            theme: theme,
                            onSelectSnapshotRecord: { other in
                                store.inspectHistoricalProcess(other, from: sample)
                            },
                            onViewLogsAround: {
                                store.viewLogsAround(timestamp: sample.timestamp, processName: record.name)
                            },
                            onReturnToLive: { store.returnToLive() },
                            onClose: { store.closeHistoricalProcessInspector() }
                        )
                    }
                }

                if showHistoricalInspector && isNarrowForDrawer,
                   let record = store.selectedHistoricalProcess,
                   let sample = store.selectedHistoricalSampleForInspector {
                    theme.adaptiveScrimColor(
                        darkOpacity: reduceTransparency ? 0.45 : 0.28,
                        lightOpacity: reduceTransparency ? 0.28 : 0.14
                    )
                    .ignoresSafeArea()
                    .onTapGesture {
                        store.closeHistoricalProcessInspector()
                    }

                    HistoricalProcessInspectorView(
                        record: record,
                        sample: sample,
                        sparklineValues: store.overviewProcessSparkline(forPID: record.pid),
                        relatedLogCount: store.relatedLogs(around: sample.timestamp, processName: record.name).count,
                        theme: theme,
                        onSelectSnapshotRecord: { other in
                            store.inspectHistoricalProcess(other, from: sample)
                        },
                        onViewLogsAround: {
                            store.viewLogsAround(timestamp: sample.timestamp, processName: record.name)
                        },
                        onReturnToLive: { store.returnToLive() },
                        onClose: { store.closeHistoricalProcessInspector() }
                    )
                    .shadow(color: theme.adaptiveShadowColor(darkOpacity: 0.30, lightOpacity: 0.14), radius: 14, x: -4)
                    .transition(reduceMotion ? .opacity : .move(edge: .trailing))
                }
            }
            .animation(
                DotfilesMotion.animation(.easeOut(duration: 0.16), reduceMotion: reduceMotion),
                value: showHistoricalInspector
            )
        }
    }

    // MARK: - Main Vertical Flow

    private func mainOverviewScroll(isWideTiles: Bool) -> some View {
        ScrollView(.vertical, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 0) {
                if let historicalSample = store.selectedHistorySample {
                    historicalReviewBanner(sample: historicalSample)
                        .padding(.horizontal, CCDesign.pagePadding)
                        .padding(.top, 12)
                }

                // 1. Five Selectable Resource Tiles
                resourceTilesStrip(isWide: isWideTiles)
                    .padding(.horizontal, CCDesign.pagePadding)
                    .padding(.top, store.isReviewingHistory ? 10 : 14)
                    .padding(.bottom, 14)

                DotfilesDivider(theme: theme)

                // 2. Wide Clean Area History Chart
                timelineChartSection
                    .padding(.horizontal, CCDesign.pagePadding)
                    .padding(.vertical, 14)

                DotfilesDivider(theme: theme)

                // 3. Compact Ranked Top Processes Table
                topProcessesSection
                    .padding(.top, 12)

                DotfilesDivider(theme: theme, subtle: true)

                // 4. Quiet Footer Strip (Related Logs / Recent Issues)
                quietLogsFooterStrip
                    .padding(.horizontal, CCDesign.pagePadding)
                    .padding(.vertical, 11)
            }
        }
    }

    // MARK: - Historical Review Banner

    private func historicalReviewBanner(sample: TelemetryHistorySample) -> some View {
        let clock = Self.clockString(sample.timestamp)
        let ageStr = Self.relativeAgeString(from: sample.timestamp, to: store.historyStore.latestSample?.timestamp ?? Date())
        let logCount = store.relatedLogs(around: sample.timestamp).count

        return HStack(spacing: 10) {
            Circle()
                .fill(theme.cpuCopperStrokeColor)
                .frame(width: 7, height: 7)
                .accessibilityHidden(true)

            Text("Reviewing \(clock)")
                .font(.system(size: 12, weight: .semibold, design: .monospaced))
                .foregroundStyle(theme.fgOnBg1Color)

            if !ageStr.isEmpty {
                Text("(\(ageStr) ago · read-only snapshot)")
                    .font(.system(size: 11))
                    .foregroundStyle(theme.fgMutedColor)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Button {
                store.viewLogsAround(timestamp: sample.timestamp)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "text.magnifyingglass")
                        .font(.system(size: 10.5, weight: .medium))
                    Text("Captured logs (±15s): \(logCount)")
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                }
                .foregroundStyle(theme.fgOnBg1Color)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: CCDesign.controlRadius, style: .continuous)
                        .fill(theme.bg1Color)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: CCDesign.controlRadius, style: .continuous)
                        .strokeBorder(theme.cardBorderColor, lineWidth: 1)
                )
            }
            .buttonStyle(DotfilesPlainFocusButtonStyle(theme: theme, cornerRadius: CCDesign.controlRadius))
            .help("Open captured logs within ±15 seconds of \(clock)")

            Button {
                store.returnToLive()
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "clock.arrow.circlepath")
                        .font(.system(size: 10.5, weight: .semibold))
                    Text("Return to Live")
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(theme.cpuCopperForegroundColor)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: CCDesign.controlRadius, style: .continuous)
                        .fill(theme.cpuCopperStrokeColor.opacity(0.14))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: CCDesign.controlRadius, style: .continuous)
                        .strokeBorder(theme.cpuCopperStrokeColor.opacity(0.50), lineWidth: 1)
                )
            }
            .buttonStyle(DotfilesPlainFocusButtonStyle(theme: theme, cornerRadius: CCDesign.controlRadius))
            .help("Return to live telemetry (Esc)")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: CCDesign.tileRadius, style: .continuous)
                .fill(theme.bg1Color.opacity(theme.isDark ? 0.72 : 0.85))
        )
        .overlay(
            RoundedRectangle(cornerRadius: CCDesign.tileRadius, style: .continuous)
                .strokeBorder(theme.cpuCopperStrokeColor.opacity(0.35), lineWidth: 1)
        )
    }

    // MARK: - 5 Selectable Resource Tiles

    @ViewBuilder
    private func resourceTilesStrip(isWide: Bool) -> some View {
        let snap = store.displayedTelemetry

        if isWide {
            HStack(spacing: 8) {
                ForEach(OverviewResourceMetric.allCases) { metric in
                    resourceTile(for: metric, snap: snap)
                }
            }
        } else {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 150, maximum: 260), spacing: 8)],
                spacing: 8
            ) {
                ForEach(OverviewResourceMetric.allCases) { metric in
                    resourceTile(for: metric, snap: snap)
                }
            }
        }
    }

    private func resourceTile(for metric: OverviewResourceMetric, snap: SystemTelemetrySnapshot) -> some View {
        let strokeColor = theme.resourceStrokeColor(for: metric)
        let fgAccent = theme.resourceForegroundColor(for: metric)
        let sparkValues = store.overviewMetricSparkline(for: metric)
        let isSelected = store.selectedOverviewMetric == metric

        let valueText: String
        let unitText: String
        let subtitle: String
        let fixedMax: Double?

        switch metric {
        case .cpu:
            valueText = String(format: "%.1f", snap.cpu.totalPercent)
            unitText = "%"
            subtitle = String(format: "Usr %.0f%% · Sys %.0f%%", snap.cpu.userPercent, snap.cpu.systemPercent)
            fixedMax = 100
        case .memory:
            valueText = String(format: "%.1f", snap.memory.usedGB)
            unitText = String(format: "/ %.0f GB", snap.memory.totalGB)
            subtitle = String(format: "%.0f%% · %@", snap.memory.usedPercent, snap.memory.pressureLevel.rawValue)
            fixedMax = 100
        case .gpu:
            if let gpu = snap.thermal.gpuPercent {
                valueText = String(format: "%.0f", gpu)
                unitText = "%"
            } else {
                valueText = "Unavailable"
                unitText = ""
            }
            if let watts = snap.thermal.watts {
                subtitle = String(format: "%@ · %.1f W", snap.thermal.thermalState, watts)
            } else {
                subtitle = "Thermal: \(snap.thermal.thermalState)"
            }
            fixedMax = 100
        case .network:
            let total = snap.network.downMbps + snap.network.upMbps
            valueText = total >= 100 ? String(format: "%.0f", total) : String(format: "%.1f", total)
            unitText = "Mbps"
            subtitle = String(format: "↓ %.1f · ↑ %.1f · %@", snap.network.downMbps, snap.network.upMbps, snap.network.displayInterfaceBadge)
            fixedMax = nil
        case .disk:
            let totalIO = snap.disk.readMBps + snap.disk.writeMBps
            valueText = totalIO >= 100 ? String(format: "%.0f", totalIO) : String(format: "%.1f", totalIO)
            unitText = "MB/s"
            subtitle = snap.disk.freeBytes > 0
                ? String(format: "R %.0f · W %.0f · %@", snap.disk.readMBps, snap.disk.writeMBps, snap.disk.freeString)
                : String(format: "R %.0f · W %.0f MB/s", snap.disk.readMBps, snap.disk.writeMBps)
            fixedMax = nil
        }

        return OverviewResourceTileView(
            metric: metric,
            valueText: valueText,
            unitText: unitText,
            subtitle: subtitle,
            sparklineValues: sparkValues,
            sparklineMax: fixedMax,
            strokeColor: strokeColor,
            fgAccentColor: fgAccent,
            isSelected: isSelected,
            theme: theme
        ) {
            store.selectedOverviewMetric = metric
        }
    }

    // MARK: - Wide Clean Area History Chart Section

    private var timelineChartSection: some View {
        let metric = store.selectedOverviewMetric
        let snap = store.displayedTelemetry
        let windowSamples = store.activeWindowSamples
        let strokeColor = theme.resourceStrokeColor(for: metric)
        let fgAccent = theme.resourceForegroundColor(for: metric)

        return VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    chartHeaderTitle(metric: metric, snap: snap, fgAccent: fgAccent)
                    Spacer(minLength: 8)
                    chartWindowPicker(strokeColor: strokeColor, fgAccent: fgAccent)
                }
                VStack(alignment: .leading, spacing: 8) {
                    chartHeaderTitle(metric: metric, snap: snap, fgAccent: fgAccent)
                    chartWindowPicker(strokeColor: strokeColor, fgAccent: fgAccent)
                }
            }

            // Secondary real telemetry detail line for the selected resource
            resourceDetailStrip(metric: metric, snap: snap)

            // Wide interactive area history chart
            OverviewTimelineChartView(
                metric: metric,
                samples: windowSamples,
                window: store.selectedTimeWindow,
                selectedSampleID: store.historyStore.selectedSampleID,
                peakAnnotation: store.activePeakAnnotation,
                isPaused: !store.isLiveSampling,
                theme: theme
            ) { sampleID in
                store.selectHistorySample(id: sampleID)
            }
            .frame(height: 214)

            // Subtle interactive timeline footer
            HStack(spacing: 10) {
                if let hist = store.selectedHistorySample {
                    Text("Inspecting \(Self.clockString(hist.timestamp)) · click Return to Live or press Esc")
                        .font(.system(size: 10.5))
                        .foregroundStyle(theme.fgMutedColor)
                } else {
                    Text("Click or drag timeline to review any moment in the last 15 minutes")
                        .font(.system(size: 10.5))
                        .foregroundStyle(theme.fgSubtleColor)
                }

                Spacer(minLength: 8)

                let spanText = formatHistorySpan(samples: windowSamples)
                Text(spanText)
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(theme.fgSubtleColor)
            }
        }
    }

    private func chartHeaderTitle(
        metric: OverviewResourceMetric,
        snap: SystemTelemetrySnapshot,
        fgAccent: Color
    ) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: metric.systemImage)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(fgAccent)
                    .accessibilityHidden(true)
                Text("\(metric.rawValue) History")
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(theme.fgOnBgColor)
            }

            Text(activeMetricHeadlineValue(metric: metric, snap: snap))
                .font(.system(size: 13.5, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(fgAccent)

            if let hist = store.selectedHistorySample {
                Text("at \(Self.clockString(hist.timestamp))")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(theme.fgMutedColor)
            }
        }
    }

    private func chartWindowPicker(strokeColor: Color, fgAccent: Color) -> some View {
        HStack(spacing: 8) {
            if store.isReviewingHistory {
                Button("Live") {
                    store.returnToLive()
                }
                .buttonStyle(SuiteButtonStyle(.ghost, size: .compact, theme: theme, isActive: true))
                .help("Return to live telemetry")
            }

            HStack(spacing: 2) {
                ForEach(TelemetryTimeWindow.allCases) { window in
                    let active = store.selectedTimeWindow == window
                    Button {
                        store.selectedTimeWindow = window
                    } label: {
                        Text(window.label)
                            .font(.system(size: 11, weight: active ? .semibold : .regular, design: .monospaced))
                            .foregroundStyle(active ? fgAccent : theme.fgMutedColor)
                            .padding(.horizontal, 9)
                            .frame(height: 22)
                            .background(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(active ? strokeColor.opacity(0.14) : Color.clear)
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(DotfilesPlainFocusButtonStyle(theme: theme, cornerRadius: 5))
                    .accessibilityLabel("\(window.label) history window")
                    .accessibilityValue(active ? "Selected" : "Not selected")
                }
            }
            .padding(2)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(theme.bg1Color.opacity(0.7))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(theme.subtleDividerColor, lineWidth: 1)
            )
        }
    }

    @ViewBuilder
    private func resourceDetailStrip(metric: OverviewResourceMetric, snap: SystemTelemetrySnapshot) -> some View {
        HStack(spacing: 14) {
            switch metric {
            case .cpu:
                detailStat("User", String(format: "%.1f%%", snap.cpu.userPercent))
                detailStat("System", String(format: "%.1f%%", snap.cpu.systemPercent))
                detailStat("Idle", String(format: "%.1f%%", snap.cpu.idlePercent))
                detailStat("Cores", "\(store.hardware.perfCores)P + \(store.hardware.effCores)E")
            case .memory:
                detailStat("App", String(format: "%.1f GB", snap.memory.appGB))
                detailStat("Wired", String(format: "%.1f GB", snap.memory.wiredGB))
                detailStat("Compressed", String(format: "%.1f GB", snap.memory.compressedGB))
                detailStat("Cached", String(format: "%.1f GB", snap.memory.cachedGB))
                detailStat("Swap", String(format: "%.0f MB", snap.memory.swapUsedMB))
                detailStat("Pressure", snap.memory.pressureLevel.rawValue)
            case .gpu:
                detailStat("Thermal", snap.thermal.thermalState)
                detailStat("Power", snap.thermal.watts.map { String(format: "%.1f W", $0) } ?? "Unavailable")
                detailStat("Temp", snap.thermal.temperatureC.map { String(format: "%.1f °C", $0) } ?? "Unavailable")
                if let pct = snap.thermal.batteryPercent {
                    let src = snap.thermal.isCharging ? "Charging" : (snap.thermal.isPluggedIn ? "AC" : "Battery")
                    detailStat("Battery", "\(pct)% (\(src))")
                } else {
                    detailStat("Power Source", "AC")
                }
            case .network:
                detailStat("Download", ByteFormatters.mbps(snap.network.downMbps))
                detailStat("Upload", ByteFormatters.mbps(snap.network.upMbps))
                detailStat("Interface", snap.network.displayInterfaceBadge)
                if !store.isReviewingHistory {
                    detailStat("Sockets", "\(store.sockets.count)")
                }
            case .disk:
                detailStat("Read", String(format: "%.1f MB/s", snap.disk.readMBps))
                detailStat("Write", String(format: "%.1f MB/s", snap.disk.writeMBps))
                detailStat("Available", snap.disk.freeBytes > 0 ? snap.disk.freeString : "Unavailable")
            }
            Spacer(minLength: 0)
        }
        .lineLimit(1)
    }

    private func detailStat(_ label: String, _ value: String) -> some View {
        HStack(spacing: 4) {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(theme.fgSubtleColor)
            Text(value)
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(theme.fgMutedColor)
        }
    }

    // MARK: - Compact Ranked Top Processes Table

    private var topProcessesSection: some View {
        let rows = store.overviewRankedProcesses
        let historicalSample = store.selectedHistorySample
        let rankLabel: String = {
            switch store.selectedOverviewMetric {
            case .memory: return "ranked by Memory"
            case .network: return "ranked by Bandwidth"
            case .cpu, .gpu, .disk: return "ranked by CPU"
            }
        }()

        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text("Top Processes")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(theme.fgOnBgColor)

                Text(rankLabel)
                    .font(.system(size: 11))
                    .foregroundStyle(theme.fgMutedColor)

                if let hist = historicalSample {
                    Text("· \(Self.clockString(hist.timestamp)) snapshot")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(theme.cpuCopperForegroundColor)
                }

                Spacer(minLength: 8)

                Button(historicalSample == nil ? "View all →" : "View live processes →") {
                    let sortKey: ProcessSortKey = store.selectedOverviewMetric == .memory ? .memMB : .cpu
                    store.drillDownToProcesses(sortBy: sortKey)
                }
                .buttonStyle(SuiteButtonStyle(.ghost, size: .compact, theme: theme, isActive: true))
            }
            .padding(.horizontal, CCDesign.pagePadding)
            .padding(.bottom, 8)

            CCTableHeaderRow(theme: theme) {
                Text("Process").frame(minWidth: 140, maxWidth: .infinity, alignment: .leading)
                Text("Recent").frame(width: 72, alignment: .center)
                Text("CPU").frame(width: 64, alignment: .trailing)
                Text("Memory").frame(width: 78, alignment: .trailing)
                Text("Bandwidth").frame(width: 84, alignment: .trailing)
                Text("").frame(width: 68, alignment: .trailing)
            }

            if rows.isEmpty {
                CCEmptyState(
                    systemImage: "waveform.path.ecg",
                    title: historicalSample != nil ? "No process records captured at this timestamp" : "No matching processes",
                    subtitle: store.searchQuery.isEmpty ? nil : "Clear search to show top processes.",
                    theme: theme,
                    actionTitle: store.searchQuery.isEmpty ? nil : "Clear search",
                    action: store.searchQuery.isEmpty ? nil : { store.searchQuery = "" }
                )
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(rows) { proc in
                        let isHistorical = historicalSample != nil
                        let childCount = isHistorical ? 0 : (store.processChildCounts[proc.pid] ?? 0)
                        let spark = store.overviewProcessSparkline(forPID: proc.pid)
                        let isSelectedHistorical = isHistorical && store.selectedHistoricalProcess?.pid == proc.pid

                        OverviewRankedProcessRow(
                            proc: proc,
                            childCount: childCount,
                            sparklineValues: spark,
                            isHistorical: isHistorical,
                            isSelected: isSelectedHistorical,
                            theme: theme,
                            onInspect: {
                                if let hist = historicalSample {
                                    store.inspectHistoricalProcess(proc, from: hist)
                                } else {
                                    store.inspectProcess(pid: proc.pid)
                                }
                            },
                            onShowFamily: {
                                store.filterToProcessFamily(rootPID: proc.pid)
                            },
                            onViewLogs: {
                                if let hist = historicalSample {
                                    store.viewLogsAround(timestamp: hist.timestamp, processName: proc.name)
                                } else {
                                    store.viewLogs(for: proc.name)
                                }
                            },
                            onRequestQuit: {
                                store.requestSignal(
                                    pid: proc.pid,
                                    signal: SIGTERM,
                                    label: "SIGTERM",
                                    name: proc.name,
                                    fromHistoricalContext: isHistorical
                                )
                            },
                            onRequestKill: {
                                store.requestSignal(
                                    pid: proc.pid,
                                    signal: SIGKILL,
                                    label: "SIGKILL",
                                    name: proc.name,
                                    fromHistoricalContext: isHistorical
                                )
                            }
                        )
                    }
                }
            }
        }
    }

    // MARK: - Quiet Logs Footer Strip

    private var quietLogsFooterStrip: some View {
        HStack(spacing: 10) {
            if let hist = store.selectedHistorySample {
                let nearLogs = store.relatedLogs(around: hist.timestamp)
                Image(systemName: "clock")
                    .font(.system(size: 11))
                    .foregroundStyle(theme.fgMutedColor)
                    .accessibilityHidden(true)
                Text(
                    nearLogs.isEmpty
                        ? "No captured logs within ±15s of \(Self.clockString(hist.timestamp))"
                        : "\(nearLogs.count) captured log\(nearLogs.count == 1 ? "" : "s") within ±15s of \(Self.clockString(hist.timestamp))"
                )
                .font(.system(size: 11))
                .foregroundStyle(theme.fgMutedColor)
                .lineLimit(1)
                Spacer(minLength: 8)
                Button("Open filtered logs →") {
                    store.viewLogsAround(timestamp: hist.timestamp)
                }
                .buttonStyle(SuiteButtonStyle(.ghost, size: .compact, theme: theme, isActive: true))
            } else {
                let issues = store.recentIssuesLogs
                if let latest = issues.first {
                    Circle()
                        .fill(theme.chartStrokeColor(for: latest.level == .fault ? .red : .orange))
                        .frame(width: 6, height: 6)
                        .accessibilityHidden(true)
                    Text("\(latest.processName): \(latest.message)")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(theme.fgMutedColor)
                        .lineLimit(1)
                        .truncationMode(.tail)
                } else {
                    Circle()
                        .fill(theme.chartStrokeColor(for: .green))
                        .frame(width: 6, height: 6)
                        .accessibilityHidden(true)
                    Text("No recent faults or warnings in captured logs")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.fgSubtleColor)
                }
                Spacer(minLength: 8)
                Button("Live Logs →") {
                    store.activeSection = .logs
                }
                .buttonStyle(SuiteButtonStyle(.ghost, size: .compact, theme: theme, isActive: true))
            }
        }
    }

    // MARK: - Helpers

    private func activeMetricHeadlineValue(metric: OverviewResourceMetric, snap: SystemTelemetrySnapshot) -> String {
        switch metric {
        case .cpu:
            return String(format: "%.1f%%", snap.cpu.totalPercent)
        case .memory:
            return String(format: "%.1f / %.0f GB (%.0f%%)", snap.memory.usedGB, snap.memory.totalGB, snap.memory.usedPercent)
        case .gpu:
            return snap.thermal.gpuPercent.map { String(format: "%.0f%%", $0) } ?? "Unavailable"
        case .network:
            return ByteFormatters.mbps(snap.network.downMbps + snap.network.upMbps)
        case .disk:
            let total = snap.disk.readMBps + snap.disk.writeMBps
            return total >= 100 ? String(format: "%.0f MB/s", total) : String(format: "%.1f MB/s", total)
        }
    }

    private func formatHistorySpan(samples: [TelemetryHistorySample]) -> String {
        guard let first = samples.first, let last = samples.last, samples.count >= 2 else {
            return "\(samples.count) sample\(samples.count == 1 ? "" : "s")"
        }
        let secs = Int(max(0, last.timestamp.timeIntervalSince(first.timestamp)).rounded())
        if secs >= 60 {
            return "\(samples.count) samples · \(secs / 60)m \(secs % 60)s"
        }
        return "\(samples.count) samples · \(secs)s"
    }

    private static let clockFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    private static func clockString(_ date: Date) -> String {
        clockFormatter.string(from: date)
    }

    private static func relativeAgeString(from date: Date, to latest: Date) -> String {
        let secs = Int(max(0, latest.timeIntervalSince(date)).rounded())
        if secs < 1 { return "" }
        if secs >= 60 {
            return "\(secs / 60)m \(secs % 60)s"
        }
        return "\(secs)s"
    }
}

// MARK: - Selectable Resource Tile

private struct OverviewResourceTileView: View {
    let metric: OverviewResourceMetric
    let valueText: String
    let unitText: String
    let subtitle: String
    let sparklineValues: [Double]
    let sparklineMax: Double?
    let strokeColor: Color
    let fgAccentColor: Color
    let isSelected: Bool
    let theme: DotfilesThemePalette
    let action: () -> Void

    @StateObject private var hoverModel = DotfilesHoverModel()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Image(systemName: metric.systemImage)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(isSelected ? fgAccentColor : strokeColor)
                        .accessibilityHidden(true)
                    Text(metric.rawValue)
                        .font(.system(size: 11.5, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? theme.fgOnBg1Color : theme.fgMutedColor)
                    Spacer(minLength: 4)
                    if isSelected {
                        Circle()
                            .fill(strokeColor)
                            .frame(width: 5.5, height: 5.5)
                            .accessibilityHidden(true)
                    }
                }

                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(valueText)
                        .font(.system(size: valueText == "Unavailable" ? 13 : 18, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(valueText == "Unavailable" ? theme.fgSubtleColor : theme.fgOnBg1Color)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)

                    if !unitText.isEmpty {
                        Text(unitText)
                            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(theme.fgMutedColor)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                }

                MiniSparklineView(
                    values: sparklineValues,
                    fixedMax: sparklineMax,
                    color: strokeColor,
                    showAreaFill: true,
                    theme: theme
                )
                .frame(height: 22)

                Text(subtitle)
                    .font(.system(size: 10.5).monospacedDigit())
                    .foregroundStyle(theme.fgSubtleColor)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: CCDesign.tileRadius, style: .continuous)
                    .fill(
                        isSelected
                            ? theme.bg1Color
                            : (hoverModel.isHovered ? theme.bg1Color.opacity(0.65) : theme.bg1Color.opacity(0.32))
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: CCDesign.tileRadius, style: .continuous)
                    .strokeBorder(
                        isSelected
                            ? strokeColor.opacity(0.72)
                            : (hoverModel.isHovered ? theme.cardBorderColor : theme.subtleDividerColor),
                        lineWidth: isSelected ? 1.25 : 1
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: CCDesign.tileRadius, style: .continuous))
        }
        .buttonStyle(DotfilesPlainFocusButtonStyle(theme: theme, cornerRadius: CCDesign.tileRadius))
        .accessibilityLabel("\(metric.rawValue), \(valueText) \(unitText), \(subtitle)")
        .accessibilityValue(isSelected ? "Selected" : "Not selected")
        .animation(
            DotfilesMotion.animation(.easeOut(duration: DotfilesMotion.quickDuration), reduceMotion: reduceMotion),
            value: hoverModel.isHovered
        )
        .onHover { hoverModel.isHovered = $0 }
    }
}

// MARK: - Compact Ranked Process Row

private struct OverviewRankedProcessRow: View {
    let proc: ProcessSampleRecord
    let childCount: Int
    let sparklineValues: [Double]
    let isHistorical: Bool
    let isSelected: Bool
    let theme: DotfilesThemePalette
    let onInspect: () -> Void
    let onShowFamily: () -> Void
    let onViewLogs: () -> Void
    let onRequestQuit: () -> Void
    let onRequestKill: () -> Void

    @StateObject private var hoverModel = DotfilesHoverModel()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let sparkColor = proc.cpuPercent >= 40 ? theme.chartStrokeColor(for: .red) : theme.cpuCopperStrokeColor
        let bwText: String = {
            guard let total = proc.totalMbps else { return "—" }
            return total > 0.05 ? ByteFormatters.mbps(total) : "—"
        }()

        HStack(spacing: 8) {
            Button(action: onInspect) {
                HStack(spacing: 8) {
                    ProcessAppIconView(
                        bundleIdentifier: proc.bundleIdentifier,
                        binaryPath: proc.binaryPath,
                        category: proc.category,
                        size: 16,
                        theme: theme
                    )

                    HStack(spacing: 5) {
                        Text(proc.name)
                            .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                            .foregroundStyle(isSelected ? theme.fgOnSelectionColor : theme.fgOnBgColor)
                            .lineLimit(1)

                        Text("\(proc.pid)")
                            .font(.system(size: 10.5, design: .monospaced))
                            .foregroundStyle(isSelected ? theme.fgOnSelectionColor.opacity(0.8) : theme.fgSubtleColor)

                        if childCount > 0 {
                            Text("+\(childCount)")
                                .font(.system(size: 10, weight: .medium, design: .monospaced))
                                .foregroundStyle(isSelected ? theme.fgOnSelectionColor : theme.fgMutedColor)
                                .help("\(childCount) child process\(childCount == 1 ? "" : "es")")
                        }
                    }
                    .frame(minWidth: 116, maxWidth: .infinity, alignment: .leading)

                    MiniSparklineView(
                        values: sparklineValues,
                        fixedMax: nil,
                        color: isSelected ? theme.fgOnSelectionColor : sparkColor,
                        showAreaFill: false,
                        theme: theme
                    )
                    .frame(width: 72, height: 16)

                    Text(String(format: "%.1f%%", proc.cpuPercent))
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(
                            isSelected
                                ? theme.fgOnSelectionColor
                                : (proc.cpuPercent >= 40 ? theme.statusForegroundColor(for: .red) : theme.fgOnBgColor)
                        )
                        .frame(width: 64, alignment: .trailing)

                    Text(ByteFormatters.memoryMB(proc.memMB))
                        .font(.system(size: 11.5, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(isSelected ? theme.fgOnSelectionColor : theme.fgMutedColor)
                        .frame(width: 78, alignment: .trailing)

                    Text(bwText)
                        .font(.system(size: 11, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(
                            isSelected
                                ? theme.fgOnSelectionColor
                                : (bwText == "—" ? theme.fgSubtleColor : theme.fgMutedColor)
                        )
                        .frame(width: 84, alignment: .trailing)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(DotfilesPlainFocusButtonStyle(theme: theme, cornerRadius: 4))
            .accessibilityLabel("\(proc.name), PID \(proc.pid), CPU \(String(format: "%.1f%%", proc.cpuPercent)), memory \(ByteFormatters.memoryMB(proc.memMB)), bandwidth \(bwText)")

            Button("Inspect", action: onInspect)
                .buttonStyle(SuiteButtonStyle(.ghost, size: .compact, theme: theme, isActive: isSelected || hoverModel.isHovered))
                .frame(width: 68, alignment: .trailing)
                .accessibilityLabel(isHistorical ? "Inspect historical snapshot of \(proc.name)" : "Inspect \(proc.name)")
        }
        .padding(.horizontal, CCDesign.rowHorizontalPadding)
        .frame(height: 34)
        .background(
            isSelected
                ? theme.selectionBgColor.opacity(reduceTransparency ? 1.0 : 0.65)
                : (hoverModel.isHovered ? theme.rowHoverColor : Color.clear)
        )
        .overlay(alignment: .bottom) {
            DotfilesDivider(theme: theme, subtle: true)
        }
        .contextMenu {
            Button(isHistorical ? "Inspect Snapshot" : "Inspect Process", action: onInspect)
            if !isHistorical && childCount > 0 {
                Button("Show Process Family (\(childCount) children)", action: onShowFamily)
            }
            Button(isHistorical ? "View Logs Around Timestamp" : "View Logs", action: onViewLogs)
            if !isHistorical && !proc.isProtected {
                Divider()
                Button("Quit (SIGTERM)", action: onRequestQuit)
                Button("Force Kill (SIGKILL)", role: .destructive, action: onRequestKill)
            }
        }
        .animation(
            DotfilesMotion.animation(.easeOut(duration: DotfilesMotion.quickDuration), reduceMotion: reduceMotion),
            value: hoverModel.isHovered
        )
        .onHover { hoverModel.isHovered = $0 }
    }
}

// MARK: - Read-Only Historical Process Inspector Drawer

private struct HistoricalProcessInspectorView: View {
    let record: ProcessSampleRecord
    let sample: TelemetryHistorySample
    let sparklineValues: [Double]
    let relatedLogCount: Int
    let theme: DotfilesThemePalette
    let onSelectSnapshotRecord: (ProcessSampleRecord) -> Void
    let onViewLogsAround: () -> Void
    let onReturnToLive: () -> Void
    let onClose: () -> Void

    private static let clockFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    var body: some View {
        let clock = Self.clockFormatter.string(from: sample.timestamp)
        let family = ProcessFamilyEngine.historicalFamily(for: record.pid, in: sample.topProcesses)

        VStack(spacing: 0) {
            // Header
            HStack(alignment: .center, spacing: 8) {
                ProcessAppIconView(
                    bundleIdentifier: record.bundleIdentifier,
                    binaryPath: record.binaryPath,
                    category: record.category,
                    size: 20,
                    theme: theme
                )
                VStack(alignment: .leading, spacing: 2) {
                    Text(record.name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.fgOnBgDimColor)
                        .lineLimit(1)
                    Text("Snapshot \(clock) · PID \(record.pid)")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(theme.cpuCopperForegroundColor)
                }
                Spacer(minLength: 4)
                DotfilesIconButton(
                    systemName: "xmark",
                    tooltip: "Close Historical Inspector",
                    accessibilityLabel: "Close historical process inspector",
                    size: .inline,
                    surface: .bgDim,
                    theme: theme,
                    action: onClose
                )
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .overlay(alignment: .bottom) {
                DotfilesDivider(theme: theme)
            }

            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 14) {
                    // Read-only safety notice
                    HStack(alignment: .top, spacing: 7) {
                        Image(systemName: "clock.badge.checkmark")
                            .font(.system(size: 11.5))
                            .foregroundStyle(theme.cpuCopperForegroundColor)
                            .padding(.top, 1)
                            .accessibilityHidden(true)
                        Text("Read-only historical snapshot at \(clock). Live process signals, arguments, and open descriptors are disabled to avoid stale PID actions.")
                            .font(.system(size: 10.5))
                            .foregroundStyle(theme.fgMutedColor)
                    }
                    .padding(9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: CCDesign.tileRadius, style: .continuous)
                            .fill(theme.cpuCopperStrokeColor.opacity(0.08))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: CCDesign.tileRadius, style: .continuous)
                            .strokeBorder(theme.cpuCopperStrokeColor.opacity(0.30), lineWidth: 1)
                    )

                    // Historical CPU Sparkline up to this timestamp
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("CPU up to \(clock)")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(theme.fgMutedColor)
                            Spacer()
                            Text(String(format: "%.1f%% · %@", record.cpuPercent, ByteFormatters.memoryMB(record.memMB)))
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .monospacedDigit()
                                .foregroundStyle(theme.fgOnBg1Color)
                        }
                        if sparklineValues.count >= 2 {
                            ProcessSparklineView(
                                values: sparklineValues,
                                color: record.cpuPercent >= 40 ? theme.chartStrokeColor(for: .red) : theme.cpuCopperStrokeColor,
                                theme: theme
                            )
                            .frame(height: 70)
                        } else {
                            Text("Only 1 captured sample for this process up to \(clock).")
                                .font(.system(size: 10.5))
                                .foregroundStyle(theme.fgSubtleColor)
                                .padding(.vertical, 8)
                        }
                    }

                    DotfilesDivider(theme: theme, subtle: true)

                    // Safe historical actions
                    VStack(spacing: 7) {
                        CCActionButton(
                            title: "View Logs Around \(clock) (\(relatedLogCount))",
                            style: .primary,
                            size: .regular,
                            fullWidth: true,
                            theme: theme,
                            action: onViewLogsAround
                        )
                        CCActionButton(
                            title: "Return to Live",
                            style: .secondary,
                            size: .regular,
                            fullWidth: true,
                            theme: theme,
                            action: onReturnToLive
                        )
                    }

                    DotfilesDivider(theme: theme, subtle: true)

                    // Captured Metrics
                    VStack(alignment: .leading, spacing: 6) {
                        CCSectionLabel("CAPTURED AT \(clock)", theme: theme)
                        snapshotMetaRow("PID / PPID", "\(record.pid) / \(record.ppid)")
                        snapshotMetaRow("User", record.user)
                        snapshotMetaRow("State", record.state)
                        snapshotMetaRow("Threads", "\(record.threads)")
                        if let down = record.downMbps, let up = record.upMbps {
                            snapshotMetaRow("Bandwidth", String(format: "↓ %.1f · ↑ %.1f Mbps", down, up))
                        } else {
                            snapshotMetaRow("Bandwidth", "Unavailable")
                        }
                        snapshotMetaRow("Arguments", "Unavailable in snapshot")
                        snapshotMetaRow("Open Files", "Unavailable in snapshot")
                    }

                    if !record.binaryPath.isEmpty {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("Binary Path")
                                .font(.system(size: 10.5, weight: .medium))
                                .foregroundStyle(theme.fgMutedColor)
                            Text(record.binaryPath)
                                .font(.system(size: 10.5, design: .monospaced))
                                .foregroundStyle(theme.fgOnBgDimColor)
                                .textSelection(.enabled)
                        }
                    }

                    DotfilesDivider(theme: theme, subtle: true)

                    // Captured Family Members in this snapshot
                    VStack(alignment: .leading, spacing: 6) {
                        CCSectionLabel("FAMILY IN SNAPSHOT", theme: theme)
                        if let parent = family.parent {
                            Button {
                                onSelectSnapshotRecord(parent)
                            } label: {
                                HStack {
                                    Text("Parent: \(parent.name) (\(parent.pid))")
                                        .font(.system(size: 11, weight: .medium))
                                        .foregroundStyle(theme.fgOnBgDimColor)
                                        .lineLimit(1)
                                    Spacer()
                                    Text(String(format: "%.1f%%", parent.cpuPercent))
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundStyle(theme.fgMutedColor)
                                }
                                .padding(.vertical, 3)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(DotfilesPlainFocusButtonStyle(theme: theme, cornerRadius: 4, hoverTint: theme.sidebarHoverColor))
                        } else {
                            Text("Parent PID \(record.ppid) not in compact top snapshot")
                                .font(.system(size: 10.5))
                                .foregroundStyle(theme.fgSubtleColor)
                        }

                        if !family.children.isEmpty {
                            ForEach(family.children) { child in
                                Button {
                                    onSelectSnapshotRecord(child)
                                } label: {
                                    HStack {
                                        Text("↳ \(child.name) (\(child.pid))")
                                            .font(.system(size: 11))
                                            .foregroundStyle(theme.fgOnBgDimColor)
                                            .lineLimit(1)
                                        Spacer()
                                        Text(String(format: "%.1f%%", child.cpuPercent))
                                            .font(.system(size: 10.5, design: .monospaced))
                                            .foregroundStyle(theme.fgMutedColor)
                                    }
                                    .padding(.vertical, 2.5)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(DotfilesPlainFocusButtonStyle(theme: theme, cornerRadius: 4, hoverTint: theme.sidebarHoverColor))
                            }
                        } else {
                            Text("No child processes captured in top snapshot")
                                .font(.system(size: 10.5))
                                .foregroundStyle(theme.fgSubtleColor)
                        }
                    }
                }
                .padding(14)
            }
        }
        .frame(width: 316)
        .background(theme.bgDimColor)
        .overlay(alignment: .leading) {
            DotfilesDivider(theme: theme, axis: .vertical)
        }
    }

    private func snapshotMetaRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(theme.fgMutedColor)
            Spacer()
            Text(value)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(value.hasPrefix("Unavailable") ? theme.fgSubtleColor : theme.fgOnBgDimColor)
                .lineLimit(1)
        }
    }
}
