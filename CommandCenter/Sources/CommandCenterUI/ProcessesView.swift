import CommandCenterCore
import Darwin
import SwiftUI

public struct ProcessesView: View {
    @Bindable var store: CommandCenterStore
    let theme: DotfilesThemePalette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    public init(store: CommandCenterStore, theme: DotfilesThemePalette) {
        self.store = store
        self.theme = theme
    }

    public var body: some View {
        let list = store.filteredProcesses
        let maxMemMB = max(1024.0, store.processes.map(\.memMB).max() ?? 1024.0)

        GeometryReader { geo in
            let isNarrow = geo.size.width < 980
            let tableWidth = isNarrow || !store.inspectorVisible ? geo.size.width : (geo.size.width - 316)
            let showThreadsColumn = tableWidth >= 660
            let showUserColumn = tableWidth >= 620

            VStack(spacing: 0) {
                // Unified 32pt Category & Family Filter Sub-Bar
                CCToolbarBar(theme: theme) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(ProcessCategory.allCases) { cat in
                                CCFilterChip(
                                    title: cat.rawValue,
                                    active: store.processCategory == cat,
                                    tint: cat == .issues ? theme.orangeColor : theme.accentColor,
                                    activeForeground: cat == .issues ? theme.statusForegroundColor(for: .orange) : theme.ghostButtonForegroundColor(isActive: true),
                                    theme: theme
                                ) {
                                    store.processCategory = cat
                                }
                            }

                            if let familyPID = store.processFamilyFilterRootPID {
                                let rootName = store.process(forPID: familyPID)?.name ?? "PID \(familyPID)"
                                let activeFg = theme.cpuCopperForegroundColor
                                HStack(spacing: 4) {
                                    Image(systemName: "arrow.triangle.branch")
                                        .font(.system(size: 9.5, weight: .semibold))
                                        .foregroundStyle(activeFg)
                                        .accessibilityHidden(true)
                                    Text("Family: \(rootName)")
                                        .font(.system(size: 11, weight: .semibold))
                                        .foregroundStyle(activeFg)
                                    Button {
                                        store.clearProcessFamilyFilter()
                                    } label: {
                                        Image(systemName: "xmark")
                                            .font(.system(size: 9.5, weight: .bold))
                                            .foregroundStyle(activeFg)
                                            .frame(
                                                minWidth: DotfilesDesignTokens.inlineIconHitSize.width,
                                                minHeight: DotfilesDesignTokens.inlineIconHitSize.height
                                            )
                                            .contentShape(Rectangle())
                                    }
                                    .buttonStyle(DotfilesPlainFocusButtonStyle(theme: theme, cornerRadius: 4))
                                    .accessibilityLabel("Clear process family filter for \(rootName)")
                                    .help("Show all processes")
                                }
                                .padding(.leading, 9)
                                .padding(.trailing, 3)
                                .frame(height: 24)
                                .background(Capsule().fill(theme.cpuCopperStrokeColor.opacity(0.14)))
                                .overlay(Capsule().strokeBorder(theme.cpuCopperStrokeColor.opacity(0.55), lineWidth: 1))
                            }
                        }
                    }

                    Spacer(minLength: 8)

                    Text("\(list.count) of \(store.processes.count) processes")
                        .font(DotfilesTypography.statusBar.monospacedDigit())
                        .foregroundStyle(theme.fgMutedColor)
                        .lineLimit(1)
                        .fixedSize()
                }

                // Table + Right Inspector (docked when wide, overlay drawer when < 980pt)
                ZStack(alignment: .trailing) {
                    HStack(spacing: 0) {
                        processTable(
                            list: list,
                            maxMemMB: maxMemMB,
                            showUserColumn: showUserColumn,
                            showThreadsColumn: showThreadsColumn
                        )
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(theme.bgColor)

                        if store.inspectorVisible && !isNarrow {
                            inspectorPane(showCloseButton: false)
                        }
                    }

                    if store.inspectorVisible && isNarrow {
                        theme.adaptiveScrimColor(
                            darkOpacity: reduceTransparency ? 0.45 : 0.28,
                            lightOpacity: reduceTransparency ? 0.28 : 0.14
                        )
                        .ignoresSafeArea()
                        .onTapGesture {
                            DotfilesMotion.withReducedMotion(reduceMotion, animation: .easeOut(duration: 0.16)) {
                                store.inspectorVisible = false
                            }
                        }

                        inspectorPane(showCloseButton: true)
                            .shadow(color: theme.adaptiveShadowColor(darkOpacity: 0.32, lightOpacity: 0.14), radius: 16, x: -4)
                            .transition(reduceMotion ? .opacity : .move(edge: .trailing))
                    }
                }
                .animation(
                    DotfilesMotion.animation(.easeOut(duration: 0.16), reduceMotion: reduceMotion),
                    value: store.inspectorVisible
                )
            }
        }
    }

    private func processTable(
        list: [ProcessEntry],
        maxMemMB: Double,
        showUserColumn: Bool,
        showThreadsColumn: Bool
    ) -> some View {
        VStack(spacing: 0) {
            CCTableHeaderRow(theme: theme) {
                sortHeader("Name", key: .name, alignment: .leading)
                    .frame(minWidth: 120, maxWidth: .infinity, alignment: .leading)
                sortHeader("PID", key: .pid, alignment: .trailing)
                    .frame(width: 50, alignment: .trailing)
                if showUserColumn {
                    sortHeader("User", key: .user, alignment: .leading)
                        .frame(minWidth: 54, maxWidth: 92, alignment: .leading)
                }
                sortHeader("CPU %", key: .cpu, alignment: .trailing)
                    .frame(width: 82, alignment: .trailing)
                sortHeader("Memory", key: .memMB, alignment: .trailing)
                    .frame(width: 88, alignment: .trailing)
                if showThreadsColumn {
                    sortHeader("Threads", key: .threads, alignment: .trailing)
                        .frame(width: 56, alignment: .trailing)
                }
                sortHeader("State", key: .state, alignment: .leading)
                    .frame(width: 82, alignment: .leading)
            }

            if list.isEmpty {
                Spacer()
                let hasFamilyFilter = store.processFamilyFilterRootPID != nil
                CCEmptyState(
                    systemImage: "magnifyingglass",
                    title: "No processes match the current filter",
                    subtitle: "Try clearing search, family filter, or switching category.",
                    theme: theme,
                    actionTitle: !store.searchQuery.isEmpty ? "Clear search" : (hasFamilyFilter ? "Clear family filter" : nil),
                    action: !store.searchQuery.isEmpty
                        ? { store.searchQuery = "" }
                        : (hasFamilyFilter ? { store.clearProcessFamilyFilter() } : nil)
                )
                Spacer()
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: true) {
                        LazyVStack(spacing: 0) {
                            Color.clear.frame(height: 0.5).id("proc-top-anchor")
                            ForEach(Array(list.enumerated()), id: \.element.id) { idx, proc in
                                ProcessRowView(
                                    proc: proc,
                                    childCount: store.processChildCounts[proc.pid] ?? 0,
                                    index: idx,
                                    maxMemMB: maxMemMB,
                                    showUserColumn: showUserColumn,
                                    showThreadsColumn: showThreadsColumn,
                                    isSelected: store.selectedProcess?.pid == proc.pid,
                                    sortKey: store.processSortKey,
                                    sortAscending: store.processSortAscending,
                                    theme: theme,
                                    onSelect: { store.selectProcess(pid: proc.pid) },
                                    onShowFamily: { store.filterToProcessFamily(rootPID: proc.pid) },
                                    onRequestQuit: {
                                        store.requestSignal(pid: proc.pid, signal: SIGTERM, label: "SIGTERM", name: proc.name)
                                    },
                                    onRequestKill: {
                                        store.requestSignal(pid: proc.pid, signal: SIGKILL, label: "SIGKILL", name: proc.name)
                                    },
                                    onToggleSuspend: {
                                        let isSuspended = proc.state == "Suspended"
                                        store.executeSignal(
                                            pid: proc.pid,
                                            signal: isSuspended ? SIGCONT : SIGSTOP,
                                            label: isSuspended ? "SIGCONT" : "SIGSTOP",
                                            name: proc.name
                                        )
                                    },
                                    onViewLogs: { store.viewLogs(for: proc.name) }
                                )
                                .id(proc.pid)
                            }
                        }
                    }
                    .onChange(of: store.processScrollTopToken) { _, _ in
                        DotfilesMotion.withReducedMotion(reduceMotion, animation: .easeOut(duration: 0.15)) {
                            proxy.scrollTo("proc-top-anchor", anchor: .top)
                        }
                    }
                    .onChange(of: store.selectedProcessPID) { _, newPID in
                        guard let newPID else { return }
                        DotfilesMotion.withReducedMotion(reduceMotion, animation: .easeOut(duration: 0.12)) {
                            proxy.scrollTo(newPID)
                        }
                    }
                }
            }
        }
    }

    private func sortHeader(_ title: String, key: ProcessSortKey, alignment: Alignment) -> some View {
        let active = store.processSortKey == key
        let arrow = active ? (store.processSortAscending ? " ↑" : " ↓") : ""
        return Button {
            store.toggleProcessSort(key: key)
        } label: {
            Text(title + arrow)
                .font(DotfilesTypography.tableHeader.weight(active ? .semibold : .medium))
                .foregroundStyle(active ? theme.cpuCopperForegroundColor : theme.fgMutedColor)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: alignment)
                .contentShape(Rectangle())
        }
        .buttonStyle(DotfilesPlainFocusButtonStyle(theme: theme, cornerRadius: 4))
        .frame(maxHeight: .infinity)
        .accessibilityLabel("Sort by \(title)")
        .accessibilityValue(active ? (store.processSortAscending ? "Ascending" : "Descending") : "Inactive")
    }

    // MARK: - Right Inspector Drawer

    private func inspectorPane(showCloseButton: Bool) -> some View {
        VStack(spacing: 0) {
            if let proc = store.selectedProcess {
                let family = store.familySummary(for: proc.pid)

                HStack(alignment: .center, spacing: 8) {
                    ProcessAppIconView(
                        bundleIdentifier: proc.bundleIdentifier,
                        binaryPath: proc.binaryPath,
                        category: proc.category,
                        size: 20,
                        theme: theme
                    )
                    VStack(alignment: .leading, spacing: 2) {
                        Text(proc.name)
                            .font(DotfilesTypography.windowTitle)
                            .foregroundStyle(theme.fgOnBgDimColor)
                            .lineLimit(1)
                        Text("PID \(proc.pid) · PPID \(proc.ppid) · \(proc.arch)")
                            .font(DotfilesTypography.mono)
                            .foregroundStyle(theme.fgMutedColor)
                    }
                    Spacer(minLength: 4)
                    if showCloseButton {
                        DotfilesIconButton(
                            systemName: "xmark",
                            tooltip: "Close Inspector",
                            accessibilityLabel: "Close process inspector",
                            size: .inline,
                            surface: .bgDim,
                            theme: theme
                        ) {
                            DotfilesMotion.withReducedMotion(reduceMotion, animation: .easeOut(duration: 0.15)) {
                                store.inspectorVisible = false
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .overlay(alignment: .bottom) {
                    DotfilesDivider(theme: theme)
                }

                ScrollView(.vertical, showsIndicators: true) {
                    VStack(alignment: .leading, spacing: 14) {
                        // Live CPU Sparkline
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("Live CPU")
                                    .font(.system(size: 11, weight: .medium))
                                    .foregroundStyle(theme.fgMutedColor)
                                Spacer()
                                Text("\(String(format: "%.1f%%", proc.cpuPercent)) · \(ByteFormatters.memoryMB(proc.memMB))")
                                    .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                    .monospacedDigit()
                                    .foregroundStyle(theme.fgOnBgDimColor)
                            }
                            ProcessSparklineView(
                                values: store.processCPUHistory[proc.pid] ?? [proc.cpuPercent],
                                color: proc.cpuPercent >= 40 ? theme.chartStrokeColor(for: .red) : theme.cpuCopperStrokeColor,
                                theme: theme
                            )
                            .frame(height: 72)
                        }

                        // Action Buttons (kept in Inspector, not repeated on every row)
                        VStack(spacing: 7) {
                            HStack(spacing: 7) {
                                CCActionButton(
                                    title: "Quit (SIGTERM)",
                                    style: .secondary,
                                    size: .regular,
                                    isDisabled: proc.isProtected,
                                    fullWidth: true,
                                    theme: theme
                                ) {
                                    store.requestSignal(pid: proc.pid, signal: SIGTERM, label: "SIGTERM", name: proc.name)
                                }

                                CCActionButton(
                                    title: "Force Kill",
                                    style: .destructive,
                                    size: .regular,
                                    isDisabled: proc.isProtected,
                                    fullWidth: true,
                                    theme: theme
                                ) {
                                    store.requestSignal(pid: proc.pid, signal: SIGKILL, label: "SIGKILL", name: proc.name)
                                }
                            }

                            HStack(spacing: 7) {
                                let isSuspended = proc.state == "Suspended"
                                CCActionButton(
                                    title: isSuspended ? "Resume" : "Suspend",
                                    style: .secondary,
                                    size: .regular,
                                    isDisabled: proc.isProtected,
                                    fullWidth: true,
                                    theme: theme
                                ) {
                                    let sig: Int32 = isSuspended ? SIGCONT : SIGSTOP
                                    let label = isSuspended ? "SIGCONT" : "SIGSTOP"
                                    store.executeSignal(pid: proc.pid, signal: sig, label: label, name: proc.name)
                                }

                                CCActionButton(
                                    title: "View Logs →",
                                    style: .primary,
                                    size: .regular,
                                    fullWidth: true,
                                    theme: theme
                                ) {
                                    store.viewLogs(for: proc.name)
                                }
                            }
                        }

                        DotfilesDivider(theme: theme, subtle: true)

                        // Process Family (Parent, Children & Family Totals)
                        VStack(alignment: .leading, spacing: 7) {
                            HStack {
                                CCSectionLabel("Process family", theme: theme)
                                Spacer()
                                if family.descendantCount > 0 {
                                    let isFilteringThisFamily = store.processFamilyFilterRootPID == proc.pid
                                    Button(isFilteringThisFamily ? "Show All" : "Filter Table") {
                                        if isFilteringThisFamily {
                                            store.clearProcessFamilyFilter()
                                        } else {
                                            store.filterToProcessFamily(rootPID: proc.pid)
                                        }
                                    }
                                    .buttonStyle(SuiteButtonStyle(.ghost, size: .compact, theme: theme, isActive: isFilteringThisFamily))
                                }
                            }

                            if let parent = family.parent {
                                Button {
                                    store.selectProcess(pid: parent.pid)
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: "arrow.turn.left.up")
                                            .font(.system(size: 10))
                                            .foregroundStyle(theme.fgSubtleColor)
                                            .accessibilityHidden(true)
                                        Text("Parent: \(parent.name)")
                                            .font(.system(size: 11, weight: .medium))
                                            .foregroundStyle(theme.fgOnBgDimColor)
                                            .lineLimit(1)
                                        Spacer()
                                        Text("PID \(parent.pid)")
                                            .font(.system(size: 10.5, design: .monospaced))
                                            .foregroundStyle(theme.fgSubtleColor)
                                    }
                                    .padding(.vertical, 3)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(DotfilesPlainFocusButtonStyle(theme: theme, cornerRadius: 4, hoverTint: theme.sidebarHoverColor))
                            }

                            if family.descendantCount > 0 {
                                HStack {
                                    Text("Family Total (\(family.descendantCount + 1))")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(theme.fgMutedColor)
                                    Spacer()
                                    Text(String(format: "%.1f%% · %@", family.totalCPUPercent, ByteFormatters.memoryMB(family.totalMemMB)))
                                        .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                                        .monospacedDigit()
                                        .foregroundStyle(theme.fgOnBgDimColor)
                                }

                                VStack(alignment: .leading, spacing: 2) {
                                    ForEach(family.directChildren.prefix(8)) { child in
                                        Button {
                                            store.selectProcess(pid: child.pid)
                                        } label: {
                                            HStack(spacing: 6) {
                                                ProcessAppIconView(
                                                    bundleIdentifier: child.bundleIdentifier,
                                                    binaryPath: child.binaryPath,
                                                    category: child.category,
                                                    size: 13,
                                                    theme: theme
                                                )
                                                Text(child.name)
                                                    .font(.system(size: 11))
                                                    .foregroundStyle(theme.fgOnBgDimColor)
                                                    .lineLimit(1)
                                                Text("\(child.pid)")
                                                    .font(.system(size: 10, design: .monospaced))
                                                    .foregroundStyle(theme.fgSubtleColor)
                                                Spacer()
                                                Text(String(format: "%.1f%%", child.cpuPercent))
                                                    .font(.system(size: 10.5, design: .monospaced))
                                                    .monospacedDigit()
                                                    .foregroundStyle(theme.fgMutedColor)
                                                Text(ByteFormatters.memoryMB(child.memMB))
                                                    .font(.system(size: 10.5, design: .monospaced))
                                                    .monospacedDigit()
                                                    .foregroundStyle(theme.fgSubtleColor)
                                            }
                                            .padding(.vertical, 3)
                                            .contentShape(Rectangle())
                                        }
                                        .buttonStyle(DotfilesPlainFocusButtonStyle(theme: theme, cornerRadius: 4, hoverTint: theme.sidebarHoverColor))
                                    }
                                    if family.directChildren.count > 8 {
                                        Text("+\(family.directChildren.count - 8) more direct children")
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(theme.fgSubtleColor)
                                            .padding(.top, 2)
                                    }
                                }
                            } else {
                                Text("No child processes")
                                    .font(.system(size: 11))
                                    .foregroundStyle(theme.fgSubtleColor)
                            }
                        }

                        DotfilesDivider(theme: theme, subtle: true)

                        // Metadata
                        VStack(alignment: .leading, spacing: 6) {
                            CCSectionLabel("Metadata", theme: theme)
                            metaLine("User", proc.user)
                            metaLine("Uptime", proc.uptime)
                            metaLine("Threads", "\(proc.threads)")
                            metaLine(
                                "Bandwidth",
                                store.hasSampledBandwidth
                                    ? String(format: "↓ %.1f · ↑ %.1f Mbps", proc.downMbps, proc.upMbps)
                                    : "Sampling…"
                            )
                            metaLine("State", proc.state)

                            if !proc.binaryPath.isEmpty {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("Binary Path")
                                        .font(.system(size: 10.5, weight: .medium))
                                        .foregroundStyle(theme.fgMutedColor)
                                    Text(proc.binaryPath)
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundStyle(theme.fgOnBgDimColor)
                                        .textSelection(.enabled)
                                }
                                .padding(.top, 4)
                            }

                            if !store.selectedProcessArgs.isEmpty {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("Arguments")
                                        .font(.system(size: 10.5, weight: .medium))
                                        .foregroundStyle(theme.fgMutedColor)
                                    Text(store.selectedProcessArgs)
                                        .font(.system(size: 10.5, design: .monospaced))
                                        .foregroundStyle(theme.fgOnBgDimColor)
                                        .textSelection(.enabled)
                                }
                                .padding(.top, 4)
                            }
                        }

                        DotfilesDivider(theme: theme, subtle: true)

                        // Open Files & Sockets
                        VStack(alignment: .leading, spacing: 6) {
                            CCSectionLabel("Open files & sockets", theme: theme)

                            if store.selectedProcessOpenFiles.isEmpty {
                                Text("No accessible descriptors or loading…")
                                    .font(.system(size: 11))
                                    .foregroundStyle(theme.fgSubtleColor)
                            } else {
                                VStack(alignment: .leading, spacing: 3) {
                                    ForEach(Array(store.selectedProcessOpenFiles.prefix(16).enumerated()), id: \.offset) { _, line in
                                        Text(line)
                                            .font(.system(size: 10.5, design: .monospaced))
                                            .foregroundStyle(
                                                line.contains(":") && !line.hasPrefix("/")
                                                    ? theme.statusForegroundColor(for: .aqua)
                                                    : theme.fgMutedColor
                                            )
                                            .lineLimit(1)
                                            .truncationMode(.middle)
                                    }
                                }
                            }
                        }
                    }
                    .padding(14)
                }
            } else {
                CCEmptyState(systemImage: "cursorarrow.click", title: "Select a process to inspect", theme: theme)
                    .frame(maxHeight: .infinity)
            }
        }
        .frame(width: 316)
        .background(theme.bgDimColor)
        .overlay(alignment: .leading) {
            DotfilesDivider(theme: theme, axis: .vertical)
        }
    }

    private func metaLine(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
                .font(.system(size: 11))
                .foregroundStyle(theme.fgMutedColor)
            Spacer()
            Text(value)
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(theme.fgOnBgDimColor)
                .lineLimit(1)
        }
    }
}

private struct ProcessRowView: View {
    let proc: ProcessEntry
    let childCount: Int
    let index: Int
    let maxMemMB: Double
    let showUserColumn: Bool
    let showThreadsColumn: Bool
    let isSelected: Bool
    let sortKey: ProcessSortKey
    let sortAscending: Bool
    let theme: DotfilesThemePalette
    let onSelect: () -> Void
    let onShowFamily: () -> Void
    let onRequestQuit: () -> Void
    let onRequestKill: () -> Void
    let onToggleSuspend: () -> Void
    let onViewLogs: () -> Void

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let cpuFrac = min(1.0, max(0.0, proc.cpuPercent / 100.0))
        let cpuColor = proc.cpuPercent >= 40 ? theme.redColor : theme.cpuCopperStrokeColor
        let memFrac = min(1.0, max(0.0, proc.memMB / maxMemMB))
        let memColor = memFrac >= 0.80 ? theme.orangeColor : theme.blueColor
        let stateSemantic: DotfilesSemanticColor = proc.state == "Running" ? .green : (proc.state == "Suspended" ? .yellow : .neutral)

        Button(action: onSelect) {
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
                        .font(.system(size: 12, weight: isSelected ? .semibold : .regular))
                        .foregroundStyle(isSelected ? theme.fgOnSelectionColor : theme.fgOnBgColor)
                        .lineLimit(1)
                    if childCount > 0 {
                        Text("+\(childCount)")
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundStyle(isSelected ? theme.fgOnSelectionColor.opacity(0.85) : theme.fgSubtleColor)
                            .help("\(childCount) child process\(childCount == 1 ? "" : "es")")
                    }
                }
                .frame(minWidth: 120, maxWidth: .infinity, alignment: .leading)

                Text("\(proc.pid)")
                    .font(.system(size: 11.5, design: .monospaced))
                    .foregroundStyle(isSelected ? theme.fgOnSelectionColor : theme.fgMutedColor)
                    .frame(width: 50, alignment: .trailing)

                if showUserColumn {
                    Text(proc.user)
                        .font(.system(size: 11.5))
                        .foregroundStyle(isSelected ? theme.fgOnSelectionColor : theme.fgMutedColor)
                        .lineLimit(1)
                        .frame(minWidth: 54, maxWidth: 92, alignment: .leading)
                }

                ZStack(alignment: .trailing) {
                    Canvas { ctx, size in
                        let w = size.width * CGFloat(cpuFrac)
                        guard w > 0 else { return }
                        let rect = CGRect(x: size.width - w, y: 0, width: w, height: size.height)
                        let fill = isSelected ? theme.fgOnSelectionColor.opacity(0.14) : cpuColor.opacity(0.20)
                        ctx.fill(Path(roundedRect: rect, cornerRadius: 3, style: .continuous), with: .color(fill))
                    }
                    Text(String(format: "%.1f%%", proc.cpuPercent))
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(
                            isSelected
                                ? theme.fgOnSelectionColor
                                : (proc.cpuPercent >= 40 ? theme.statusForegroundColor(for: .red) : theme.fgOnBgColor)
                        )
                        .padding(.horizontal, 5)
                }
                .frame(width: 82, height: 20)

                ZStack(alignment: .trailing) {
                    Canvas { ctx, size in
                        let w = size.width * CGFloat(memFrac)
                        guard w > 0 else { return }
                        let rect = CGRect(x: size.width - w, y: 0, width: w, height: size.height)
                        let fill = isSelected ? theme.fgOnSelectionColor.opacity(0.14) : memColor.opacity(0.18)
                        ctx.fill(Path(roundedRect: rect, cornerRadius: 3, style: .continuous), with: .color(fill))
                    }
                    Text(ByteFormatters.memoryMB(proc.memMB))
                        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(
                            isSelected
                                ? theme.fgOnSelectionColor
                                : (memFrac >= 0.85 && sortKey == .memMB ? theme.statusForegroundColor(for: .orange) : theme.fgOnBgColor)
                        )
                        .padding(.horizontal, 5)
                }
                .frame(width: 88, height: 20)

                if showThreadsColumn {
                    Text("\(proc.threads)")
                        .font(.system(size: 11.5, design: .monospaced))
                        .foregroundStyle(isSelected ? theme.fgOnSelectionColor : theme.fgMutedColor)
                        .frame(width: 56, alignment: .trailing)
                }

                CCQuietStatusLabel(proc.state, semantic: stateSemantic, onSelection: isSelected, theme: theme)
                    .frame(width: 82, alignment: .leading)
            }
            .padding(.horizontal, CCDesign.rowHorizontalPadding)
            .frame(height: 30)
            .background(isSelected ? theme.selectionBgColor.opacity(reduceTransparency ? 1.0 : 0.65) : Color.clear)
            .overlay(alignment: .bottom) {
                DotfilesDivider(theme: theme, subtle: true)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(
            DotfilesPlainFocusButtonStyle(
                theme: theme,
                cornerRadius: 4,
                hoverTint: isSelected ? nil : theme.rowHoverColor
            )
        )
        .accessibilityLabel("\(proc.name), PID \(proc.pid), user \(proc.user), CPU \(String(format: "%.1f%%", proc.cpuPercent)), memory \(ByteFormatters.memoryMB(proc.memMB)), \(proc.state)")
        .accessibilityValue(isSelected ? "Selected" : "")
        .contextMenu {
            Button("Inspect Process", action: onSelect)
            if childCount > 0 {
                Button("Filter to Family (\(childCount) children)", action: onShowFamily)
            }
            Button("View Logs", action: onViewLogs)
            if !proc.isProtected {
                Divider()
                Button(proc.state == "Suspended" ? "Resume (SIGCONT)" : "Suspend (SIGSTOP)", action: onToggleSuspend)
                Button("Quit (SIGTERM)", action: onRequestQuit)
                Button("Force Kill (SIGKILL)", role: .destructive, action: onRequestKill)
            }
        }
    }
}
