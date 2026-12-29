import NotesCore
import SwiftUI

public struct NotesHistoryView: View {
    private enum SectionTab: String, CaseIterable, Identifiable {
        case versions
        case deleted

        var id: String { rawValue }
    }

    @Bindable var store: NotesWorkspaceStore
    @Environment(\.dotfilesTheme) private var theme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @NotesViewState private var activeTab: SectionTab = .versions
    @NotesViewState private var selectedSnapshotID: UUID?
    @NotesViewState private var selectedDeletedID: UUID?
    @NotesViewState private var pendingRestoreSnapshot: NotesPageSnapshot?
    @NotesViewState private var pendingPermanentDeleteRecord: NotesDeletedPageRecord?
    @NotesViewState private var didInitializeTab: Bool = false

    public init(store: NotesWorkspaceStore) {
        self.store = store
    }

    private var snapshots: [NotesPageSnapshot] {
        store.currentPageSnapshots
    }

    private var deletedRecords: [NotesDeletedPageRecord] {
        store.deletedPages
    }

    private var activeSnapshot: NotesPageSnapshot? {
        if let id = selectedSnapshotID,
           let match = snapshots.first(where: { $0.id == id }) {
            return match
        }
        return snapshots.first
    }

    private var activeDeletedRecord: NotesDeletedPageRecord? {
        if let id = selectedDeletedID,
           let match = deletedRecords.first(where: { $0.id == id }) {
            return match
        }
        return deletedRecords.first
    }

    private var currentLiveMarkdown: String? {
        guard let selected = store.selectedEntry, !selected.isStandaloneDiagram else { return nil }
        if let doc = store.activeDocument {
            return MarkdownBlockCodec.serialize(doc)
        }
        return try? String(contentsOf: selected.url, encoding: .utf8)
    }

    public var body: some View {
        VStack(spacing: 0) {
            headerBar

            DotfilesDivider(theme: theme, subtle: true)

            switch activeTab {
            case .versions:
                versionsBody
            case .deleted:
                deletedBody
            }
        }
        .frame(minWidth: 680, idealWidth: 760, minHeight: 460, idealHeight: 530)
        .background(theme.bgColor)
        .preferredColorScheme(theme.colorScheme)
        .tint(theme.accentColor)
        .foregroundStyle(theme.fgOnBgColor)
        .onAppear {
            initializeSelectionIfNeeded()
        }
        .onChange(of: snapshots.map(\.id)) { _, ids in
            if let current = selectedSnapshotID, ids.contains(current) { return }
            selectedSnapshotID = ids.first
        }
        .onChange(of: deletedRecords.map(\.id)) { _, ids in
            if let current = selectedDeletedID, ids.contains(current) { return }
            selectedDeletedID = ids.first
        }
        .confirmationDialog(
            restoreDialogTitle,
            isPresented: Binding(
                get: { pendingRestoreSnapshot != nil },
                set: { if !$0 { pendingRestoreSnapshot = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Restore Version") {
                guard let snap = pendingRestoreSnapshot else { return }
                pendingRestoreSnapshot = nil
                if store.restoreSnapshot(snap) {
                    closeSheet()
                }
            }
            Button("Cancel", role: .cancel) {
                pendingRestoreSnapshot = nil
            }
        } message: {
            Text("Your current page will be saved as a snapshot first so you can undo or switch back at any time.")
        }
        .confirmationDialog(
            permanentDeleteDialogTitle,
            isPresented: Binding(
                get: { pendingPermanentDeleteRecord != nil },
                set: { if !$0 { pendingPermanentDeleteRecord = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Delete Permanently", role: .destructive) {
                guard let record = pendingPermanentDeleteRecord else { return }
                pendingPermanentDeleteRecord = nil
                store.permanentlyDeleteRecord(record)
                selectedDeletedID = store.deletedPages.first?.id
            }
            Button("Cancel", role: .cancel) {
                pendingPermanentDeleteRecord = nil
            }
        } message: {
            Text("This removes the deleted backup permanently and cannot be undone.")
        }
    }

    // MARK: - Header

    private var headerBar: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("History & Recovery")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(theme.fgOnBgDimColor)
                Text(headerSubtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(theme.fgMutedColor)
                    .lineLimit(1)
            }

            Spacer()

            tabSwitcher

            Spacer()

            Button {
                closeSheet()
            } label: {
                Text("Done")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(theme.fgOnBg1Color)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                            .fill(theme.bg1Color)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                            .strokeBorder(theme.cardBorderColor, lineWidth: 1)
                    )
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel("Close History")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 11)
        .background(theme.bgDimColor)
    }

    private var headerSubtitle: String {
        switch activeTab {
        case .versions:
            if let entry = store.selectedEntry, !entry.isStandaloneDiagram {
                if let crumb = store.activeBreadcrumb, let ch = crumb.chapterName {
                    return "\(crumb.bookName) / \(ch) / \(entry.title)"
                }
                return entry.title
            }
            return "Select a Markdown page to browse saved versions"
        case .deleted:
            let count = deletedRecords.count
            return count == 0 ? "No recently deleted pages" : "\(count) recoverable item\(count == 1 ? "" : "s")"
        }
    }

    private var tabSwitcher: some View {
        HStack(spacing: 4) {
            tabPill(
                tab: .versions,
                title: "Page Versions",
                systemImage: "clock.arrow.circlepath",
                badge: snapshots.isEmpty ? nil : snapshots.count
            )
            tabPill(
                tab: .deleted,
                title: "Recently Deleted",
                systemImage: "trash",
                badge: deletedRecords.isEmpty ? nil : deletedRecords.count
            )
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: DotfilesDesignTokens.paneRadius, style: .continuous)
                .fill(theme.bg1Color)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DotfilesDesignTokens.paneRadius, style: .continuous)
                .strokeBorder(theme.cardBorderColor, lineWidth: 1)
        )
    }

    private func tabPill(tab: SectionTab, title: String, systemImage: String, badge: Int?) -> some View {
        let isSelected = activeTab == tab
        return Button {
            DotfilesMotion.withReducedMotion(reduceMotion, animation: .easeOut(duration: DotfilesMotion.quickDuration)) {
                activeTab = tab
            }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.system(size: 11, weight: .semibold))
                Text(title)
                    .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                if let badge {
                    Text("\(badge)")
                        .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(
                            Capsule()
                                .fill(isSelected ? theme.accentColor.opacity(0.22) : theme.bg2Color)
                        )
                        .foregroundStyle(isSelected ? theme.accentForegroundColor : theme.fgMutedColor)
                }
            }
            .foregroundStyle(isSelected ? theme.accentForegroundColor : theme.fgMutedColor)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                    .fill(isSelected ? theme.accentColor.opacity(0.16) : .clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Versions Tab

    @ViewBuilder
    private var versionsBody: some View {
        if let entry = store.selectedEntry, !entry.isStandaloneDiagram {
            if snapshots.isEmpty {
                emptyPaneState(
                    icon: "clock.arrow.circlepath",
                    title: "No Saved Snapshots Yet",
                    detail: "Snapshots for “\(entry.title)” are recorded automatically in private app state as you save changes."
                )
            } else {
                HStack(spacing: 0) {
                    versionsSidebar
                    DotfilesDivider(theme: theme, axis: .vertical)
                    if let snapshot = activeSnapshot {
                        snapshotPreviewPane(snapshot: snapshot)
                    } else {
                        emptyPaneState(
                            icon: "doc.text.magnifyingglass",
                            title: "Select a Version",
                            detail: "Choose a snapshot on the left to inspect its contents."
                        )
                    }
                }
            }
        } else {
            emptyPaneState(
                icon: "doc.text",
                title: "No Active Markdown Page",
                detail: "Open any Markdown note in the workspace to view and restore its saved version history, or switch to Recently Deleted above."
            )
        }
    }

    private var versionsSidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                DotfilesSectionHeader("SAVED VERSIONS", theme: theme)
                Spacer()
            }
            .padding(.horizontal, 12)
            .frame(height: DotfilesDesignTokens.paneTabBarHeight)
            .overlay(alignment: .bottom) {
                DotfilesDivider(theme: theme, subtle: true)
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 3) {
                    ForEach(snapshots) { snapshot in
                        let isSelected = activeSnapshot?.id == snapshot.id
                        let matchesLive = currentLiveMarkdown == snapshot.content
                        Button {
                            selectedSnapshotID = snapshot.id
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Text(Self.formatTimestamp(snapshot.createdAt))
                                        .font(.system(size: 12, weight: isSelected ? .semibold : .medium))
                                        .foregroundStyle(isSelected ? theme.sidebarSelectionFgColor : theme.fgOnBgDimColor)
                                        .lineLimit(1)
                                    Spacer(minLength: 4)
                                    if matchesLive {
                                        Text("Current")
                                            .font(.system(size: 10, weight: .semibold))
                                            .foregroundStyle(theme.statusForegroundColor(for: .green))
                                            .padding(.horizontal, 5)
                                            .padding(.vertical, 1)
                                            .background(
                                                Capsule()
                                                    .fill(theme.statusForegroundColor(for: .green).opacity(0.14))
                                            )
                                    }
                                }

                                HStack(spacing: 6) {
                                    if let reason = snapshot.reason, !reason.isEmpty {
                                        Text(reason)
                                            .font(.system(size: 10.5, weight: .medium))
                                            .foregroundStyle(theme.fgMutedColor)
                                            .lineLimit(1)
                                        Text("·")
                                            .font(.system(size: 10.5))
                                            .foregroundStyle(theme.fgSubtleColor)
                                    }
                                    Text(Self.contentMetricsSummary(snapshot.content))
                                        .font(.system(size: 10.5).monospacedDigit())
                                        .foregroundStyle(theme.fgSubtleColor)
                                        .lineLimit(1)
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                                    .fill(isSelected ? theme.sidebarSelectionBgColor : .clear)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(8)
            }
        }
        .frame(width: 244)
        .background(theme.bgDimColor)
    }

    private func snapshotPreviewPane(snapshot: NotesPageSnapshot) -> some View {
        let matchesLive = currentLiveMarkdown == snapshot.content
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 8) {
                        Text(Self.formatDetailedTimestamp(snapshot.createdAt))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(theme.fgOnBgColor)
                        if let reason = snapshot.reason, !reason.isEmpty {
                            Text(reason)
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(theme.fgMutedColor)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(
                                    Capsule()
                                        .fill(theme.bg1Color)
                                )
                        }
                    }
                    Text(Self.contentMetricsSummary(snapshot.content))
                        .font(.system(size: 11).monospacedDigit())
                        .foregroundStyle(theme.fgSubtleColor)
                }

                Spacer()

                Button {
                    pendingRestoreSnapshot = snapshot
                } label: {
                    Label(matchesLive ? "Matches Current Page" : "Restore This Version…", systemImage: "arrow.uturn.backward")
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                                .fill(matchesLive ? theme.bg1Color : theme.accentColor)
                        )
                        .foregroundStyle(matchesLive ? theme.fgSubtleColor : theme.onAccentColor)
                }
                .buttonStyle(.plain)
                .disabled(matchesLive)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(theme.bgColor)
            .overlay(alignment: .bottom) {
                DotfilesDivider(theme: theme, subtle: true)
            }

            markdownPreviewScroll(content: snapshot.content, emptyPlaceholder: "This version is empty.")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Recently Deleted Tab

    @ViewBuilder
    private var deletedBody: some View {
        if deletedRecords.isEmpty {
            emptyPaneState(
                icon: "trash.slash",
                title: "No Recently Deleted Pages",
                detail: "Deleted notes and diagrams are kept privately outside your Markdown folder so you can recover them if needed."
            )
        } else {
            HStack(spacing: 0) {
                deletedSidebar
                DotfilesDivider(theme: theme, axis: .vertical)
                if let record = activeDeletedRecord {
                    deletedPreviewPane(record: record)
                } else {
                    emptyPaneState(
                        icon: "doc.text.magnifyingglass",
                        title: "Select a Deleted Page",
                        detail: "Choose an item on the left to preview and recover it."
                    )
                }
            }
        }
    }

    private var deletedSidebar: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                DotfilesSectionHeader("RECENTLY DELETED", theme: theme)
                Spacer()
            }
            .padding(.horizontal, 12)
            .frame(height: DotfilesDesignTokens.paneTabBarHeight)
            .overlay(alignment: .bottom) {
                DotfilesDivider(theme: theme, subtle: true)
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 3) {
                    ForEach(deletedRecords) { record in
                        let isSelected = activeDeletedRecord?.id == record.id
                        Button {
                            selectedDeletedID = record.id
                        } label: {
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: record.isStandaloneDiagram ? "point.3.connected.trianglepath.dotted" : "doc.text")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(
                                        record.isStandaloneDiagram
                                            ? theme.statusForegroundColor(for: .aqua)
                                            : (isSelected ? theme.accentForegroundColor : theme.fgMutedColor)
                                    )
                                    .padding(.top, 2)

                                VStack(alignment: .leading, spacing: 3) {
                                    Text(record.title)
                                        .font(.system(size: 12.5, weight: isSelected ? .semibold : .medium))
                                        .foregroundStyle(isSelected ? theme.sidebarSelectionFgColor : theme.fgOnBgDimColor)
                                        .lineLimit(1)

                                    Text("\(record.bookName) / \(record.chapterName)")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(theme.fgMutedColor)
                                        .lineLimit(1)

                                    Text("Deleted \(Self.formatTimestamp(record.deletedAt))")
                                        .font(.system(size: 10.5))
                                        .foregroundStyle(theme.fgSubtleColor)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 2)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(
                                RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                                    .fill(isSelected ? theme.sidebarSelectionBgColor : .clear)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(8)
            }
        }
        .frame(width: 244)
        .background(theme.bgDimColor)
    }

    private func deletedPreviewPane(record: NotesDeletedPageRecord) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(record.title)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(theme.fgOnBgColor)
                        .lineLimit(1)
                    HStack(spacing: 6) {
                        Text("\(record.bookName) / \(record.chapterName)")
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(theme.fgMutedColor)
                        Text("·")
                            .foregroundStyle(theme.fgSubtleColor)
                        Text("Deleted \(Self.formatDetailedTimestamp(record.deletedAt))")
                            .font(.system(size: 11))
                            .foregroundStyle(theme.fgSubtleColor)
                        if !record.assets.isEmpty {
                            Text("· \(record.assets.count) asset\(record.assets.count == 1 ? "" : "s")")
                                .font(.system(size: 11, weight: .medium))
                                .foregroundStyle(theme.statusForegroundColor(for: .aqua))
                        }
                    }
                    .lineLimit(1)
                }

                Spacer()

                Button {
                    pendingPermanentDeleteRecord = record
                } label: {
                    Text("Delete Permanently…")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(theme.dangerSubtleForegroundColor)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                                .fill(theme.dangerSubtleFillColor(state: .idle))
                        )
                }
                .buttonStyle(.plain)

                Button {
                    if store.restoreDeletedPage(record) {
                        closeSheet()
                    }
                } label: {
                    Label("Recover Page", systemImage: "arrow.uturn.backward.circle")
                        .font(.system(size: 12, weight: .semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                                .fill(theme.accentColor)
                        )
                        .foregroundStyle(theme.onAccentColor)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(theme.bgColor)
            .overlay(alignment: .bottom) {
                DotfilesDivider(theme: theme, subtle: true)
            }

            markdownPreviewScroll(
                content: record.content,
                emptyPlaceholder: record.isStandaloneDiagram ? "Standalone diagram JSON payload is empty." : "This deleted page was empty."
            )
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Shared Preview & Empty Views

    private func markdownPreviewScroll(content: String, emptyPlaceholder: String) -> some View {
        ScrollView {
            if content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(emptyPlaceholder)
                    .font(.system(size: 12.5).italic())
                    .foregroundStyle(theme.fgSubtleColor)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(20)
            } else {
                Text(content)
                    .font(.system(size: 13, design: .default))
                    .lineSpacing(4)
                    .foregroundStyle(theme.fgOnBgColor)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(20)
                    .background(
                        RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                            .fill(theme.bg1Color.opacity(0.55))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                            .strokeBorder(theme.subtleDividerColor, lineWidth: 1)
                    )
                    .padding(16)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(theme.bgColor)
    }

    private func emptyPaneState(icon: String, title: String, detail: String) -> some View {
        VStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(theme.bg1Color)
                    .frame(width: 52, height: 52)
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(theme.cardBorderColor, lineWidth: 1)
                    )
                Image(systemName: icon)
                    .font(.system(size: 21))
                    .foregroundStyle(theme.accentForegroundColor)
            }
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(theme.fgOnBgColor)
            Text(detail)
                .font(.system(size: 12.5))
                .foregroundStyle(theme.fgMutedColor)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 380)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
        .background(theme.bgColor)
    }

    // MARK: - Helpers

    private var restoreDialogTitle: String {
        guard let snap = pendingRestoreSnapshot else { return "Restore Version?" }
        return "Restore version from \(Self.formatTimestamp(snap.createdAt))?"
    }

    private var permanentDeleteDialogTitle: String {
        guard let record = pendingPermanentDeleteRecord else { return "Delete Permanently?" }
        return "Permanently delete “\(record.title)”?"
    }

    private func initializeSelectionIfNeeded() {
        guard !didInitializeTab else { return }
        didInitializeTab = true

        let hasMarkdownPage = (store.selectedEntry != nil && store.selectedEntry?.isStandaloneDiagram == false)
        if !hasMarkdownPage && !deletedRecords.isEmpty {
            activeTab = .deleted
        } else if snapshots.isEmpty && !deletedRecords.isEmpty {
            activeTab = .deleted
        } else {
            activeTab = .versions
        }
        selectedSnapshotID = snapshots.first?.id
        selectedDeletedID = deletedRecords.first?.id
    }

    private func closeSheet() {
        store.historyVisible = false
        dismiss()
    }

    private static func formatTimestamp(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .shortened)
    }

    private static func formatDetailedTimestamp(_ date: Date) -> String {
        date.formatted(date: .abbreviated, time: .standard)
    }

    private static func contentMetricsSummary(_ text: String) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "Empty" }
        let words = trimmed.split { $0.isWhitespace || $0.isNewline }.count
        let lines = text.components(separatedBy: .newlines).count
        return "\(words) word\(words == 1 ? "" : "s") · \(lines) line\(lines == 1 ? "" : "s")"
    }
}
