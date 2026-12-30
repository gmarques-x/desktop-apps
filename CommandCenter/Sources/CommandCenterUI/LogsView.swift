import CommandCenterCore
import SwiftUI

public struct LogsView: View {
    @Bindable var store: CommandCenterStore
    let theme: DotfilesThemePalette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let clockFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    public init(store: CommandCenterStore, theme: DotfilesThemePalette) {
        self.store = store
        self.theme = theme
    }

    public var body: some View {
        let rawEntries = store.filteredLogs
        let displayGroups: [GroupedLogEntry] = store.groupRepeatedLogs
            ? LogGroupingEngine.groupConsecutive(rawEntries)
            : rawEntries.map {
                GroupedLogEntry(
                    latestEntry: $0,
                    firstTimestamp: $0.timestamp,
                    lastTimestamp: $0.timestamp,
                    count: 1,
                    entryIDs: [$0.id]
                )
            }

        GeometryReader { geo in
            let showSubsystemColumn = geo.size.width >= 600

            VStack(spacing: 0) {
                // Unified 32pt Sub-Bar
                CCToolbarBar(theme: theme) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 5) {
                            CCFilterChip(
                                title: "All",
                                active: store.selectedLogLevel == nil,
                                tint: theme.accentColor,
                                activeForeground: theme.ghostButtonForegroundColor(isActive: true),
                                count: store.logCount(for: nil),
                                theme: theme
                            ) {
                                store.selectedLogLevel = nil
                            }
                            ForEach(LogLevel.allCases) { lvl in
                                let semantic = semanticForLevel(lvl)
                                let chipTitle = lvl == .debug ? "Debug Level" : lvl.displayName
                                CCFilterChip(
                                    title: chipTitle,
                                    active: store.selectedLogLevel == lvl,
                                    tint: theme.semanticColor(for: semantic),
                                    activeForeground: theme.statusForegroundColor(for: semantic),
                                    count: store.logCount(for: lvl),
                                    theme: theme,
                                    accessibilityHintText: "Filter log entries to \(lvl.displayName) level"
                                ) {
                                    store.selectedLogLevel = lvl
                                }
                            }

                            if let timeWindow = store.logTimeWindowFilter {
                                let clock = Self.clockFormatter.string(from: timeWindow.center)
                                let radius = Int(timeWindow.radiusSeconds.rounded())
                                removableChip(
                                    label: "Around \(clock) (±\(radius)s)",
                                    tint: theme.cpuCopperStrokeColor,
                                    foreground: theme.cpuCopperForegroundColor,
                                    accessibilityLabel: "Clear timestamp filter around \(clock)"
                                ) {
                                    store.clearLogTimeWindowFilter()
                                }
                            }

                            if let entity = store.logEntityFilter, !entity.isEmpty {
                                removableChip(
                                    label: entity,
                                    tint: theme.accentColor,
                                    foreground: theme.ghostButtonForegroundColor(isActive: true),
                                    accessibilityLabel: "Clear entity filter \(entity)"
                                ) {
                                    store.logEntityFilter = nil
                                }
                            }
                        }
                    }

                    Spacer(minLength: 8)

                    Text(
                        store.groupRepeatedLogs && displayGroups.count != rawEntries.count
                            ? "\(displayGroups.count) groups (\(rawEntries.count) logs)"
                            : "\(rawEntries.count) of \(store.logs.count) logs"
                    )
                    .font(DotfilesTypography.statusBar.monospacedDigit())
                    .foregroundStyle(theme.fgMutedColor)
                    .lineLimit(1)
                    .fixedSize()

                    HStack(spacing: 5) {
                        if !store.isLiveSampling {
                            CCQuietStatusLabel("Paused", semantic: .yellow, theme: theme)
                                .padding(.trailing, 4)
                        }

                        CCActionButton(
                            title: "Group",
                            style: .secondary,
                            size: .compact,
                            isActive: store.groupRepeatedLogs,
                            theme: theme
                        ) {
                            store.groupRepeatedLogs.toggle()
                        }
                        .help("Group consecutive repeated log messages")
                        .accessibilityLabel("Group repeated log messages")
                        .accessibilityValue(store.groupRepeatedLogs ? "Enabled" : "Disabled")

                        CCActionButton(
                            title: "Capture Debug",
                            style: .secondary,
                            size: .compact,
                            isActive: store.includeDebugLogs,
                            theme: theme
                        ) {
                            store.toggleDebugLogs()
                        }
                        .help("Include debug-level unified log events in stream")
                        .accessibilityLabel("Capture debug log level in stream")
                        .accessibilityValue(store.includeDebugLogs ? "Enabled" : "Disabled")

                        CCActionButton(
                            title: "Auto-scroll",
                            style: .secondary,
                            size: .compact,
                            isActive: store.logAutoScroll,
                            theme: theme
                        ) {
                            store.logAutoScroll.toggle()
                        }
                        .accessibilityLabel("Auto-scroll console to newest logs")
                        .accessibilityValue(store.logAutoScroll ? "Enabled" : "Disabled")

                        CCActionButton(
                            title: "Clear",
                            style: .secondary,
                            size: .compact,
                            theme: theme
                        ) {
                            store.clearLogs()
                        }
                        .help("Clear Logs (⌘K)")

                        CCActionButton(
                            title: "Export",
                            style: .secondary,
                            size: .compact,
                            theme: theme
                        ) {
                            store.exportLogsToClipboard()
                        }
                    }
                }

                // Unified 28pt Table Header
                CCTableHeaderRow(theme: theme) {
                    Text("Time").frame(width: 82, alignment: .leading)
                    Text("Level").frame(width: 72, alignment: .leading)
                    Text("Process [PID]").frame(minWidth: 96, maxWidth: 148, alignment: .leading)
                    if showSubsystemColumn {
                        Text("Subsystem").frame(minWidth: 80, maxWidth: 164, alignment: .leading)
                    }
                    Text("Message").frame(minWidth: 140, maxWidth: .infinity, alignment: .leading)
                }

                // Log stream list or empty state
                if displayGroups.isEmpty {
                    Spacer()
                    let hasSearch = !store.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    let hasTimeFilter = store.logTimeWindowFilter != nil
                    let hasFilters = store.selectedLogLevel != nil || (store.logEntityFilter?.isEmpty == false) || hasTimeFilter
                    CCEmptyState(
                        systemImage: "terminal",
                        title: store.logs.isEmpty
                            ? "Log buffer is empty"
                            : (hasTimeFilter ? "No captured logs in this timestamp window" : "No logs match the current filter"),
                        subtitle: store.logs.isEmpty
                            ? (store.isLiveSampling ? "Streaming live macOS unified log events…" : "Live log streaming is paused (⌘P to resume).")
                            : (hasTimeFilter ? "Only logs captured in memory during this session can be filtered by timestamp." : "Try clearing search or changing the level filter."),
                        theme: theme,
                        actionTitle: hasSearch ? "Clear search" : (hasFilters ? "Reset filters" : nil),
                        action: hasSearch
                            ? { store.searchQuery = "" }
                            : (hasFilters ? {
                                store.selectedLogLevel = nil
                                store.logEntityFilter = nil
                                store.clearLogTimeWindowFilter()
                            } : nil)
                    )
                    Spacer()
                } else {
                    ScrollViewReader { proxy in
                        ScrollView(.vertical, showsIndicators: true) {
                            LazyVStack(spacing: 0) {
                                ForEach(displayGroups) { group in
                                    let entry = group.latestEntry
                                    let isSelected = store.selectedLogID.map { group.contains(entryID: $0) } ?? false
                                    LogRowView(
                                        group: group,
                                        semantic: semanticForLevel(entry.level),
                                        showSubsystemColumn: showSubsystemColumn,
                                        isSelected: isSelected,
                                        theme: theme,
                                        onSelect: {
                                            store.selectedLogID = isSelected ? nil : entry.id
                                        },
                                        onFilterSubsystem: { store.logEntityFilter = entry.subsystem },
                                        onInspectProcess: { store.inspectProcess(pid: entry.pid) },
                                        onCopyJSON: { store.copyLogJSON(entry) }
                                    )
                                    .id(entry.id)
                                }
                                Color.clear.frame(height: 1).id("logs-bottom-anchor")
                            }
                        }
                        .background(theme.bgColor)
                        .onChange(of: displayGroups.last?.id) { _, _ in
                            if store.logAutoScroll {
                                proxy.scrollTo("logs-bottom-anchor", anchor: .bottom)
                            }
                        }
                        .onChange(of: store.selectedLogID) { _, newID in
                            guard let newID else { return }
                            let targetID = displayGroups.first(where: { $0.contains(entryID: newID) })?.id ?? newID
                            DotfilesMotion.withReducedMotion(reduceMotion, animation: .easeOut(duration: 0.12)) {
                                proxy.scrollTo(targetID)
                            }
                        }
                    }
                }

                // Bottom detail inspector
                if let entry = store.selectedLog {
                    let matchingGroup = displayGroups.first(where: { $0.contains(entryID: entry.id) })
                    logDetailPane(entry, group: matchingGroup)
                }
            }
            .background(theme.bgColor)
        }
    }

    private func removableChip(
        label: String,
        tint: Color,
        foreground: Color,
        accessibilityLabel: String,
        onClear: @escaping () -> Void
    ) -> some View {
        HStack(spacing: 4) {
            Text(label)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(foreground)
            Button(action: onClear) {
                Image(systemName: "xmark")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(foreground)
                    .frame(
                        minWidth: DotfilesDesignTokens.inlineIconHitSize.width,
                        minHeight: DotfilesDesignTokens.inlineIconHitSize.height
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(DotfilesPlainFocusButtonStyle(theme: theme, cornerRadius: 4))
            .accessibilityLabel(accessibilityLabel)
            .help("Clear filter")
        }
        .padding(.leading, 9)
        .padding(.trailing, 3)
        .frame(height: 24)
        .background(Capsule().fill(tint.opacity(0.14)))
        .overlay(Capsule().strokeBorder(tint.opacity(0.55), lineWidth: 1))
    }

    private func logDetailPane(_ entry: LogEntry, group: GroupedLogEntry?) -> some View {
        let semantic = semanticForLevel(entry.level)
        return VStack(alignment: .leading, spacing: 9) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    logDetailHeaderTitle(entry: entry, group: group, semantic: semantic)
                    Spacer()
                    logDetailHeaderActions(entry: entry)
                }
                VStack(alignment: .leading, spacing: 6) {
                    logDetailHeaderTitle(entry: entry, group: group, semantic: semantic)
                    logDetailHeaderActions(entry: entry)
                }
            }

            ScrollView(.vertical, showsIndicators: true) {
                Text(entry.message)
                    .font(DotfilesTypography.mono)
                    .foregroundStyle(theme.fgOnSurfaceRaisedColor)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 82)
            .padding(10)
            .background(RoundedRectangle(cornerRadius: CCDesign.tileRadius, style: .continuous).fill(theme.surfaceRaisedColor))
            .overlay(
                RoundedRectangle(cornerRadius: CCDesign.tileRadius, style: .continuous)
                    .strokeBorder(theme.cardBorderColor, lineWidth: 1)
                    .allowsHitTesting(false)
            )

            HStack(spacing: 16) {
                detailMeta("Subsystem", entry.subsystem)
                detailMeta("Category", entry.category)
                detailMeta("Thread", entry.threadID)
                detailMeta("Activity", entry.activityID)
                Spacer(minLength: 0)
            }
            .lineLimit(1)
        }
        .padding(12)
        .background(theme.bgDimColor)
        .overlay(alignment: .top) {
            DotfilesDivider(theme: theme)
        }
    }

    private func logDetailHeaderTitle(
        entry: LogEntry,
        group: GroupedLogEntry?,
        semantic: DotfilesSemanticColor
    ) -> some View {
        HStack(spacing: 8) {
            CCQuietStatusLabel(entry.level.rawValue, semantic: semantic, monospaced: true, theme: theme)
            Text("\(entry.timestamp) · \(entry.processName) [\(entry.pid)] · \(entry.subsystem)")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(theme.fgMutedColor)
                .lineLimit(1)
            if let group, group.count > 1 {
                Text("×\(group.count) (\(group.firstTimestamp)–\(group.lastTimestamp))")
                    .font(.system(size: 10.5, weight: .semibold, design: .monospaced))
                    .foregroundStyle(theme.cpuCopperForegroundColor)
            }
        }
    }

    private func logDetailHeaderActions(entry: LogEntry) -> some View {
        let isLivePID = store.process(forPID: entry.pid) != nil
        return HStack(spacing: 6) {
            CCActionButton(
                title: "Filter subsystem",
                style: .secondary,
                size: .compact,
                theme: theme
            ) {
                store.logEntityFilter = entry.subsystem
            }
            CCActionButton(
                title: "Inspect process",
                style: .secondary,
                size: .compact,
                isDisabled: !isLivePID,
                theme: theme
            ) {
                store.inspectProcess(pid: entry.pid)
            }
            .help(isLivePID ? "Inspect live process \(entry.processName)" : "Process PID \(entry.pid) is no longer active")
            CCActionButton(
                title: "Copy JSON",
                style: .subtleAccent,
                size: .compact,
                theme: theme
            ) {
                store.copyLogJSON(entry)
            }
            DotfilesIconButton(
                systemName: "xmark",
                tooltip: "Close Detail",
                accessibilityLabel: "Close log detail",
                size: .inline,
                surface: .bgDim,
                theme: theme
            ) {
                store.selectedLogID = nil
            }
        }
    }

    private func detailMeta(_ key: String, _ val: String) -> some View {
        HStack(spacing: 4) {
            Text("\(key):")
                .foregroundStyle(theme.fgSubtleColor)
            Text(val)
                .foregroundStyle(theme.fgOnBgDimColor)
        }
        .font(.system(size: 10.5, design: .monospaced))
    }

    private func semanticForLevel(_ level: LogLevel) -> DotfilesSemanticColor {
        switch level {
        case .fault: return .red
        case .error: return .orange
        case .warn: return .yellow
        case .info: return .blue
        case .debug: return .neutral
        case .default: return .aqua
        }
    }
}

private struct LogRowView: View {
    let group: GroupedLogEntry
    let semantic: DotfilesSemanticColor
    let showSubsystemColumn: Bool
    let isSelected: Bool
    let theme: DotfilesThemePalette
    let onSelect: () -> Void
    let onFilterSubsystem: () -> Void
    let onInspectProcess: () -> Void
    let onCopyJSON: () -> Void

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let entry = group.latestEntry
        Button(action: onSelect) {
            HStack(spacing: 8) {
                Text(entry.timestamp)
                    .foregroundStyle(isSelected ? theme.fgOnSelectionColor : theme.fgSubtleColor)
                    .frame(width: 82, alignment: .leading)

                CCQuietStatusLabel(
                    entry.level.rawValue,
                    semantic: semantic,
                    monospaced: true,
                    onSelection: isSelected,
                    theme: theme
                )
                .frame(width: 72, alignment: .leading)

                Text("\(entry.processName) [\(entry.pid)]")
                    .foregroundStyle(isSelected ? theme.fgOnSelectionColor : theme.fgOnBgColor)
                    .lineLimit(1)
                    .frame(minWidth: 96, maxWidth: 148, alignment: .leading)

                if showSubsystemColumn {
                    Text(entry.subsystem)
                        .foregroundStyle(isSelected ? theme.fgOnSelectionColor : theme.fgMutedColor)
                        .lineLimit(1)
                        .frame(minWidth: 80, maxWidth: 164, alignment: .leading)
                }

                HStack(spacing: 6) {
                    Text(entry.message)
                        .foregroundStyle(isSelected ? theme.fgOnSelectionColor : theme.fgOnBgColor)
                        .lineLimit(1)
                    if group.count > 1 {
                        Text("×\(group.count)")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(isSelected ? theme.fgOnSelectionColor : theme.cpuCopperForegroundColor)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(
                                Capsule().fill(
                                    isSelected
                                        ? theme.fgOnSelectionColor.opacity(0.16)
                                        : theme.cpuCopperStrokeColor.opacity(0.14)
                                )
                            )
                    }
                }
                .frame(minWidth: 140, maxWidth: .infinity, alignment: .leading)
            }
            .font(.system(size: 11, design: .monospaced))
            .padding(.horizontal, CCDesign.rowHorizontalPadding)
            .frame(height: 26)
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
        .accessibilityLabel("\(entry.level.rawValue) at \(entry.timestamp), \(entry.processName) PID \(entry.pid): \(entry.message)\(group.count > 1 ? ", repeated \(group.count) times" : "")")
        .accessibilityValue(isSelected ? "Selected" : "")
        .contextMenu {
            Button("Inspect Process", action: onInspectProcess)
            Button("Filter Subsystem", action: onFilterSubsystem)
            Button("Copy JSON", action: onCopyJSON)
        }
    }
}
