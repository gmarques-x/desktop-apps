import CommandCenterCore
import Darwin
import SwiftUI

public struct NetworkView: View {
    @Bindable var store: CommandCenterStore
    let theme: DotfilesThemePalette

    public init(store: CommandCenterStore, theme: DotfilesThemePalette) {
        self.store = store
        self.theme = theme
    }

    public var body: some View {
        GeometryReader { geo in
            let isCompactTable = geo.size.width < 680

            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 0) {
                    // 1. Live Throughput Summary & History (Primary)
                    liveThroughputSection
                        .padding(.horizontal, CCDesign.pagePadding)
                        .padding(.vertical, 14)

                    DotfilesDivider(theme: theme)

                    // Keep the speed test reachable above long socket lists.
                    secondarySpeedTestSection
                        .padding(.horizontal, CCDesign.pagePadding)
                        .padding(.vertical, 14)

                    DotfilesDivider(theme: theme)

                    // 2. Top Bandwidth Processes (Primary)
                    topBandwidthSection(isCompact: isCompactTable)
                        .padding(.top, 12)

                    DotfilesDivider(theme: theme)

                    // 3. Listening Ports & Active Sockets (Primary)
                    listeningPortsSection(isCompact: isCompactTable)
                        .padding(.top, 12)

                    DotfilesDivider(theme: theme)

                }
            }
            .background(theme.bgColor)
        }
    }

    // MARK: - Section 1: Live Throughput & History

    private var liveThroughputSection: some View {
        let net = store.telemetry.network
        return VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    networkSummaryMetrics(net: net)
                    Spacer(minLength: 8)
                    throughputSeriesChips
                }
                VStack(alignment: .leading, spacing: 8) {
                    networkSummaryMetrics(net: net)
                    throughputSeriesChips
                }
            }

            NetworkThroughputChartView(
                downMbpsValues: store.netDownMbpsHistory.values,
                upMbpsValues: store.netUpMbpsHistory.values,
                timestamps: store.netDownMbpsHistory.timestamps,
                showDown: store.showDownSeries,
                showUp: store.showUpSeries,
                isPaused: !store.isLiveSampling,
                theme: theme
            )
            .frame(height: 172)
        }
    }

    private func networkSummaryMetrics(net: NetworkSample) -> some View {
        HStack(spacing: 16) {
            HStack(spacing: 6) {
                Circle()
                    .fill(theme.chartStrokeColor(for: .aqua))
                    .frame(width: 6.5, height: 6.5)
                    .accessibilityHidden(true)
                Text("Down")
                    .font(.system(size: 11))
                    .foregroundStyle(theme.fgMutedColor)
                Text(ByteFormatters.mbps(net.downMbps))
                    .font(.system(size: 13.5, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(theme.fgOnBgColor)
            }

            HStack(spacing: 6) {
                Circle()
                    .fill(theme.chartStrokeColor(for: .purple))
                    .frame(width: 6.5, height: 6.5)
                    .accessibilityHidden(true)
                Text("Up")
                    .font(.system(size: 11))
                    .foregroundStyle(theme.fgMutedColor)
                Text(ByteFormatters.mbps(net.upMbps))
                    .font(.system(size: 13.5, weight: .semibold, design: .monospaced))
                    .monospacedDigit()
                    .foregroundStyle(theme.fgOnBgColor)
            }

            Text("\(net.displayInterfaceBadge) · \(store.sockets.count) sockets")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(theme.fgSubtleColor)
                .lineLimit(1)
        }
    }

    private var throughputSeriesChips: some View {
        HStack(spacing: 6) {
            CCFilterChip(
                title: "Down",
                active: store.showDownSeries,
                tint: theme.aquaColor,
                activeForeground: theme.statusForegroundColor(for: .aqua),
                dotColor: theme.chartStrokeColor(for: .aqua),
                theme: theme
            ) {
                store.showDownSeries.toggle()
            }
            CCFilterChip(
                title: "Up",
                active: store.showUpSeries,
                tint: theme.purpleColor,
                activeForeground: theme.statusForegroundColor(for: .purple),
                dotColor: theme.chartStrokeColor(for: .purple),
                theme: theme
            ) {
                store.showUpSeries.toggle()
            }
        }
    }

    // MARK: - Section 2: Top Bandwidth Processes (Primary)

    private func topBandwidthSection(isCompact: Bool) -> some View {
        let list = store.topBandwidthProcesses
        let aggDown = list.reduce(0.0) { $0 + $1.downMbps }
        let aggUp = list.reduce(0.0) { $0 + $1.upMbps }
        let maxDown = max(1.0, list.map(\.downMbps).max() ?? 1.0)
        let maxUp = max(0.5, list.map(\.upMbps).max() ?? 0.5)

        return VStack(spacing: 0) {
            ViewThatFits(in: .horizontal) {
                HStack {
                    bandwidthHeaderTitle(aggDown: aggDown, aggUp: aggUp)
                    Spacer()
                    bandwidthSortChips
                }
                VStack(alignment: .leading, spacing: 8) {
                    bandwidthHeaderTitle(aggDown: aggDown, aggUp: aggUp)
                    bandwidthSortChips
                }
            }
            .padding(.horizontal, CCDesign.pagePadding)
            .padding(.bottom, 8)

            if list.isEmpty {
                CCEmptyState(
                    systemImage: "arrow.up.arrow.down.circle",
                    title: store.searchQuery.isEmpty ? "Sampling per-process bandwidth…" : "No matching bandwidth processes",
                    subtitle: store.searchQuery.isEmpty ? "Active processes appear here once nettop reports traffic deltas." : "Clear search to view all active processes.",
                    theme: theme,
                    actionTitle: store.searchQuery.isEmpty ? nil : "Clear search",
                    action: store.searchQuery.isEmpty ? nil : { store.searchQuery = "" }
                )
            } else {
                CCTableHeaderRow(theme: theme) {
                    Text("Process").frame(minWidth: 100, maxWidth: .infinity, alignment: .leading)
                    if !isCompact {
                        Text("PID").frame(width: 52, alignment: .trailing)
                        Text("Interface").frame(width: 58, alignment: .leading)
                    }
                    Text("Download ↓").frame(width: isCompact ? 76 : 98, alignment: .trailing)
                    Text("Upload ↑").frame(width: isCompact ? 76 : 98, alignment: .trailing)
                    Text("Total").frame(width: isCompact ? 68 : 76, alignment: .trailing)
                    Text("").frame(width: 68, alignment: .trailing)
                }

                LazyVStack(spacing: 0) {
                    ForEach(list.prefix(20)) { proc in
                        BandwidthRowView(
                            proc: proc,
                            maxDown: maxDown,
                            maxUp: maxUp,
                            isCompact: isCompact,
                            theme: theme,
                            onInspect: { store.inspectProcess(pid: proc.pid) },
                            onViewLogs: { store.viewLogs(for: proc.name) },
                            onRequestKill: {
                                store.requestSignal(pid: proc.pid, signal: SIGKILL, label: "SIGKILL", name: proc.name)
                            }
                        )
                    }
                }
            }
        }
    }

    private func bandwidthHeaderTitle(aggDown: Double, aggUp: Double) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Top Bandwidth Processes")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(theme.fgOnBgColor)
            Text(String(format: "Aggregate: ↓ %.1f · ↑ %.1f Mbps (via nettop)", aggDown, aggUp))
                .font(.system(size: 11, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(theme.fgMutedColor)
        }
    }

    private var bandwidthSortChips: some View {
        HStack(spacing: 6) {
            ForEach(NetworkBandwidthSort.allCases) { mode in
                let semantic: DotfilesSemanticColor = mode == .down ? .aqua : (mode == .up ? .purple : .green)
                CCFilterChip(
                    title: mode.rawValue,
                    active: store.networkBandwidthSort == mode,
                    tint: mode == .down ? theme.aquaColor : (mode == .up ? theme.purpleColor : theme.accentColor),
                    activeForeground: mode == .total ? theme.ghostButtonForegroundColor(isActive: true) : theme.statusForegroundColor(for: semantic),
                    theme: theme
                ) {
                    store.networkBandwidthSort = mode
                }
            }
        }
    }

    // MARK: - Section 3: Listening Ports & Active Sockets (Primary)

    private func listeningPortsSection(isCompact: Bool) -> some View {
        let list = store.filteredSockets
        return VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Listening Ports & Active Sockets")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.fgOnBgColor)
                    Text("Local servers, databases, and active TCP/UDP endpoints")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.fgMutedColor)
                }
                Spacer()
                Text("\(list.count) sockets")
                    .font(.system(size: 11.5).monospacedDigit())
                    .foregroundStyle(theme.fgMutedColor)
            }
            .padding(.horizontal, CCDesign.pagePadding)
            .padding(.bottom, 8)

            if list.isEmpty {
                CCEmptyState(
                    systemImage: "point.3.connected.trianglepath.dotted",
                    title: "No matching sockets found",
                    subtitle: store.searchQuery.isEmpty ? "Listening TCP/UDP sockets appear here." : "Try clearing the search query.",
                    theme: theme,
                    actionTitle: store.searchQuery.isEmpty ? nil : "Clear search",
                    action: store.searchQuery.isEmpty ? nil : { store.searchQuery = "" }
                )
            } else {
                CCTableHeaderRow(theme: theme) {
                    Text("Endpoint").frame(minWidth: 110, maxWidth: .infinity, alignment: .leading)
                    if !isCompact {
                        Text("Proto").frame(width: 48, alignment: .leading)
                    }
                    Text("State").frame(width: isCompact ? 88 : 96, alignment: .leading)
                    Text("Process").frame(minWidth: 80, maxWidth: isCompact ? 115 : 140, alignment: .leading)
                    if !isCompact {
                        Text("PID").frame(width: 52, alignment: .trailing)
                    }
                    Text("").frame(width: 68, alignment: .trailing)
                }

                LazyVStack(spacing: 0) {
                    ForEach(list) { sock in
                        let isProtected = store.isProtectedProcess(pid: sock.pid, fallbackName: sock.processName)
                        SocketRowView(
                            sock: sock,
                            isProtected: isProtected,
                            isCompact: isCompact,
                            theme: theme,
                            onInspect: { store.inspectProcess(pid: sock.pid) },
                            onViewLogs: { store.viewLogs(for: sock.processName) },
                            onRequestKill: {
                                store.requestSignal(pid: sock.pid, signal: SIGKILL, label: "SIGKILL", name: sock.processName)
                            }
                        )
                    }
                }
            }
        }
    }

    // MARK: - Section 4: Speed Test (Secondary Diagnostic Utility)

    private var secondarySpeedTestSection: some View {
        let st = store.speedTest
        let isExpanded = store.speedTestExpanded
        let phaseSemantic: DotfilesSemanticColor = {
            if st.isRunning { return .blue }
            switch st.phase {
            case .complete: return .green
            case .stopped: return .yellow
            case .failed: return .red
            default: return .neutral
            }
        }()

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Button {
                    store.speedTestExpanded.toggle()
                } label: {
                    HStack(spacing: 7) {
                        Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(theme.fgMutedColor)
                            .frame(width: 12)
                            .accessibilityHidden(true)
                        Text("Speed Test (networkQuality)")
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(theme.fgOnBgColor)
                        CCQuietStatusLabel(st.phase.rawValue, semantic: phaseSemantic, theme: theme)
                        if let ts = st.lastRunTimestamp {
                            Text("· \(ts)")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(theme.fgSubtleColor)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(DotfilesPlainFocusButtonStyle(theme: theme, cornerRadius: 4))

                Spacer(minLength: 8)

                CCActionButton(
                    title: st.isRunning ? "Stop Test" : "Run Speed Test",
                    style: st.isRunning ? .destructive : .secondary,
                    size: .compact,
                    theme: theme
                ) {
                    store.speedTestExpanded = true
                    store.toggleSpeedTest()
                }
            }

            if isExpanded {
                // Thin progress track
                Canvas { ctx, size in
                    let track = Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: size.height * 0.5, style: .continuous)
                    ctx.fill(track, with: .color(theme.bg2Color))
                    let frac = CGFloat(min(1.0, max(0.0, st.progress)))
                    let fillW = size.width * frac
                    if fillW > 0 {
                        let fillColor = st.isRunning
                            ? theme.accentChartStrokeColor
                            : (st.phase == .complete ? theme.chartStrokeColor(for: .green) : theme.accentChartStrokeColor.opacity(0.45))
                        let bar = Path(roundedRect: CGRect(x: 0, y: 0, width: fillW, height: size.height), cornerRadius: size.height * 0.5, style: .continuous)
                        ctx.fill(bar, with: .color(fillColor))
                    }
                }
                .frame(height: 4)

                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 155, maximum: 280), spacing: 12, alignment: .top)],
                    spacing: 8
                ) {
                    speedStat(
                        title: "Download",
                        value: st.downloadMbps.map { ByteFormatters.mbps($0) } ?? "—",
                        sub: st.downloadPeakMbps > 0 ? String(format: "Peak %.1f Mbps", st.downloadPeakMbps) : "Not run yet"
                    )
                    speedStat(
                        title: "Upload",
                        value: st.uploadMbps.map { ByteFormatters.mbps($0) } ?? "—",
                        sub: st.uploadPeakMbps > 0 ? String(format: "Peak %.1f Mbps", st.uploadPeakMbps) : "Not run yet"
                    )
                    speedStat(
                        title: "Base Latency",
                        value: st.baseRTTMs.map { String(format: "%.1f ms", $0) } ?? "—",
                        sub: st.loadedRTTMs.map { String(format: "Loaded %.1f ms", $0) } ?? "Loaded —"
                    )
                    speedStat(
                        title: "Responsiveness",
                        value: st.responsivenessRPM.map { "\($0) RPM" } ?? "—",
                        sub: (st.downloadRPM != nil || st.uploadRPM != nil)
                            ? "DL \(st.downloadRPM.map(String.init) ?? "—") · UL \(st.uploadRPM.map(String.init) ?? "—")"
                            : "Idle"
                    )
                }

                if let err = st.errorMessage {
                    Text(err)
                        .font(.system(size: 11))
                        .foregroundStyle(theme.statusForegroundColor(for: .red))
                }

                let ifaceLabel = st.interfaceName ?? store.telemetry.network.displayInterfaceBadge
                let endpointLabel = st.endpointName ?? "Apple networkQuality"
                Text("Interface: \(ifaceLabel) · Endpoint: \(endpointLabel)")
                    .font(.system(size: 10.5, design: .monospaced))
                    .foregroundStyle(theme.fgSubtleColor)
            }
        }
    }

    private func speedStat(title: String, value: String, sub: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(size: 10.5))
                .foregroundStyle(theme.fgMutedColor)
            Text(value)
                .font(.system(size: 14, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(theme.fgOnBgColor)
            Text(sub)
                .font(.system(size: 10.5, design: .monospaced))
                .foregroundStyle(theme.fgSubtleColor)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Local-Hover Row Views

private struct BandwidthRowView: View {
    let proc: ProcessEntry
    let maxDown: Double
    let maxUp: Double
    let isCompact: Bool
    let theme: DotfilesThemePalette
    let onInspect: () -> Void
    let onViewLogs: () -> Void
    let onRequestKill: () -> Void

    @StateObject private var hoverModel = DotfilesHoverModel()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 7) {
                ProcessAppIconView(
                    bundleIdentifier: proc.bundleIdentifier,
                    binaryPath: proc.binaryPath,
                    category: proc.category,
                    size: 15,
                    theme: theme
                )
                Text(proc.name)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(theme.fgOnBgColor)
                    .lineLimit(1)
            }
            .frame(minWidth: 100, maxWidth: .infinity, alignment: .leading)

            if !isCompact {
                Text("\(proc.pid)")
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(theme.fgMutedColor)
                    .frame(width: 52, alignment: .trailing)

                Text(proc.interfaceName)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(theme.fgMutedColor)
                    .frame(width: 58, alignment: .leading)
            }

            bandwidthBarCell(value: proc.downMbps, maxValue: maxDown, color: theme.aquaColor)
                .frame(width: isCompact ? 76 : 98, height: 20)

            bandwidthBarCell(value: proc.upMbps, maxValue: maxUp, color: theme.purpleColor)
                .frame(width: isCompact ? 76 : 98, height: 20)

            Text(ByteFormatters.mbps(proc.totalMbps))
                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(theme.fgOnBgColor)
                .frame(width: isCompact ? 68 : 76, alignment: .trailing)

            Button("Inspect", action: onInspect)
                .buttonStyle(SuiteButtonStyle(.ghost, size: .compact, theme: theme, isActive: hoverModel.isHovered))
                .frame(width: 68, alignment: .trailing)
                .accessibilityLabel("Inspect \(proc.name), PID \(proc.pid)")
        }
        .padding(.horizontal, CCDesign.rowHorizontalPadding)
        .frame(height: 32)
        .background(hoverModel.isHovered ? theme.rowHoverColor : Color.clear)
        .overlay(alignment: .bottom) {
            DotfilesDivider(theme: theme, subtle: true)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onInspect)
        .contextMenu {
            Button("Inspect Process", action: onInspect)
            Button("View Logs", action: onViewLogs)
            if !proc.isProtected {
                Divider()
                Button("Force Kill (SIGKILL)", role: .destructive, action: onRequestKill)
            }
        }
        .animation(
            DotfilesMotion.animation(.easeOut(duration: DotfilesMotion.quickDuration), reduceMotion: reduceMotion),
            value: hoverModel.isHovered
        )
        .onHover { hoverModel.isHovered = $0 }
    }

    private func bandwidthBarCell(value: Double, maxValue: Double, color: Color) -> some View {
        let frac = min(1.0, max(0.0, maxValue > 0 ? value / maxValue : 0))
        return ZStack(alignment: .trailing) {
            Canvas { ctx, size in
                let w = size.width * CGFloat(frac)
                guard w > 0 else { return }
                let rect = CGRect(x: size.width - w, y: 0, width: w, height: size.height)
                ctx.fill(Path(roundedRect: rect, cornerRadius: 3, style: .continuous), with: .color(color.opacity(0.20)))
            }
            Text(ByteFormatters.mbps(value))
                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                .monospacedDigit()
                .foregroundStyle(theme.fgOnBgColor)
                .padding(.horizontal, 5)
        }
    }
}

private struct SocketRowView: View {
    let sock: SocketEntry
    let isProtected: Bool
    let isCompact: Bool
    let theme: DotfilesThemePalette
    let onInspect: () -> Void
    let onViewLogs: () -> Void
    let onRequestKill: () -> Void

    @StateObject private var hoverModel = DotfilesHoverModel()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let stateSemantic: DotfilesSemanticColor = sock.state == "LISTEN" ? .green : (sock.state == "ACTIVE" ? .aqua : .blue)

        HStack(spacing: 8) {
            Text(sock.endpoint)
                .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                .foregroundStyle(theme.fgOnBgColor)
                .lineLimit(1)
                .frame(minWidth: 110, maxWidth: .infinity, alignment: .leading)

            if !isCompact {
                Text(sock.proto)
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(theme.fgMutedColor)
                    .frame(width: 48, alignment: .leading)
            }

            CCQuietStatusLabel(sock.state, semantic: stateSemantic, monospaced: true, theme: theme)
                .frame(width: isCompact ? 88 : 96, alignment: .leading)

            Text(sock.processName)
                .font(.system(size: 12))
                .foregroundStyle(theme.fgOnBgColor)
                .lineLimit(1)
                .frame(minWidth: 80, maxWidth: isCompact ? 115 : 140, alignment: .leading)

            if !isCompact {
                Text("\(sock.pid)")
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(theme.fgMutedColor)
                    .frame(width: 52, alignment: .trailing)
            }

            Button("Inspect", action: onInspect)
                .buttonStyle(SuiteButtonStyle(.ghost, size: .compact, theme: theme, isActive: hoverModel.isHovered))
                .frame(width: 68, alignment: .trailing)
                .accessibilityLabel("Inspect \(sock.processName), PID \(sock.pid)")
        }
        .padding(.horizontal, CCDesign.rowHorizontalPadding)
        .frame(height: 32)
        .background(hoverModel.isHovered ? theme.rowHoverColor : Color.clear)
        .overlay(alignment: .bottom) {
            DotfilesDivider(theme: theme, subtle: true)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onInspect)
        .contextMenu {
            Button("Inspect Process", action: onInspect)
            Button("View Logs", action: onViewLogs)
            if !isProtected {
                Divider()
                Button("Force Kill Owner (SIGKILL)", role: .destructive, action: onRequestKill)
            }
        }
        .animation(
            DotfilesMotion.animation(.easeOut(duration: DotfilesMotion.quickDuration), reduceMotion: reduceMotion),
            value: hoverModel.isHovered
        )
        .onHover { hoverModel.isHovered = $0 }
    }
}
