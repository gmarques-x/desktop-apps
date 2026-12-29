import AppKit
import FilesCore
import SwiftUI

/// Transfer Manager popover showing live progress, throughput, ETA, cancellation,
/// per-item outcomes, and one-click retry for failed/cancelled items.
public struct TransferManagerPopoverView: View {
    @Bindable var operations: FileOperationsCoordinator
    let theme: DotfilesThemePalette

    public init(operations: FileOperationsCoordinator, theme: DotfilesThemePalette) {
        self.operations = operations
        self.theme = theme
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "arrow.left.arrow.right.circle")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(theme.accentForegroundColor)
                Text("Transfers")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(theme.fgOnBgColor)
                Spacer()
                if operations.jobs.contains(where: { !$0.state.isActive }) {
                    Button("Clear Finished") {
                        operations.clearCompletedJobs()
                    }
                    .buttonStyle(SuiteButtonStyle(.ghost, size: .compact, theme: theme))
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(theme.bgDimColor)
            .overlay(alignment: .bottom) {
                DotfilesDivider(theme: theme)
            }

            if operations.jobs.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "checkmark.circle")
                        .font(.system(size: 22))
                        .foregroundStyle(theme.fgSubtleColor)
                    Text("No recent file transfers")
                        .font(.system(size: 12))
                        .foregroundStyle(theme.fgMutedColor)
                }
                .frame(maxWidth: .infinity, minHeight: 120)
                .background(theme.bgColor)
            } else {
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(operations.jobs) { job in
                            transferJobCard(job)
                        }
                    }
                    .padding(10)
                }
                .frame(maxHeight: 360)
                .background(theme.bgColor)
            }
        }
        .frame(width: 370)
        .background(theme.bgColor)
        .preferredColorScheme(theme.colorScheme)
    }

    private func transferJobCard(_ job: TransferJob) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(job.title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(theme.fgOnBg1Color)
                    .lineLimit(1)
                    .truncationMode(.middle)

                Spacer()

                statusPill(for: job.state)

                if job.state.isActive {
                    DotfilesIconButton(
                        systemName: "xmark",
                        tooltip: "Cancel Transfer",
                        accessibilityLabel: "Cancel \(job.title)",
                        isDestructive: true,
                        size: .inline,
                        iconSize: 9.5,
                        surface: .bg1,
                        theme: theme
                    ) {
                        operations.cancelJob(id: job.id)
                    }
                }
            }

            if job.state.isActive {
                ProgressView(value: job.progress.fractionCompleted)
                    .progressViewStyle(.linear)
                    .tint(theme.accentColor)

                HStack(spacing: 8) {
                    Text("\(job.progress.completedItems)/\(max(1, job.progress.totalItems)) items")
                        .font(.system(size: 10.5).monospacedDigit())
                        .foregroundStyle(theme.fgMutedColor)

                    if job.progress.bytesPerSecond > 0 {
                        Text("• \(FilesFormatters.formatSize(Int64(job.progress.bytesPerSecond)))/s")
                            .font(.system(size: 10.5).monospacedDigit())
                            .foregroundStyle(theme.fgMutedColor)
                    }

                    Spacer()

                    if let eta = job.progress.estimatedSecondsRemaining, eta.isFinite {
                        Text(formatETA(eta))
                            .font(.system(size: 10.5).monospacedDigit())
                            .foregroundStyle(theme.fgMutedColor)
                    }
                }
            } else {
                let succeeded = job.outcomes.filter { $0.status == .succeeded }.count
                let skipped = job.outcomes.filter { $0.status == .skipped }.count
                let failed = job.outcomes.filter { $0.status.isFailure }.count
                if !job.outcomes.isEmpty {
                    Text("\(succeeded) succeeded · \(skipped) skipped · \(failed) failed")
                        .font(.system(size: 10.5).monospacedDigit())
                        .foregroundStyle(theme.fgMutedColor)
                }

                // Show up to 3 failed item reasons inline
                let failures = job.outcomes.filter { $0.status.isFailure }.prefix(3)
                ForEach(Array(failures)) { outcome in
                    if case let .failed(reason) = outcome.status {
                        HStack(alignment: .top, spacing: 5) {
                            Image(systemName: "exclamationmark.circle.fill")
                                .font(.system(size: 10))
                                .foregroundStyle(theme.statusForegroundColor(for: .red))
                                .padding(.top, 1)
                            Text("\(outcome.sourceURL.lastPathComponent): \(reason)")
                                .font(.system(size: 10.5))
                                .foregroundStyle(theme.statusForegroundColor(for: .red))
                                .lineLimit(2)
                        }
                    }
                }

                if !job.retryableSourceURLs.isEmpty {
                    HStack {
                        Spacer()
                        Button("Retry \(job.retryableSourceURLs.count) Item\(job.retryableSourceURLs.count == 1 ? "" : "s")") {
                            operations.retryFailedItems(forJobID: job.id)
                        }
                        .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
                    }
                }
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: DotfilesDesignTokens.tileRadius, style: .continuous)
                .fill(theme.bg1Color)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DotfilesDesignTokens.tileRadius, style: .continuous)
                .strokeBorder(theme.cardBorderColor, lineWidth: 1)
        )
    }

    @ViewBuilder
    private func statusPill(for state: TransferJobState) -> some View {
        switch state {
        case .running:
            DotfilesStatusPill("Running", semantic: .blue, theme: theme)
        case .waitingForConflict:
            DotfilesStatusPill("Conflict", semantic: .orange, theme: theme)
        case .completed:
            DotfilesStatusPill("Done", semantic: .green, theme: theme)
        case .completedWithIssues:
            DotfilesStatusPill("Partial", semantic: .orange, theme: theme)
        case .cancelled:
            DotfilesStatusPill("Cancelled", semantic: .neutral, theme: theme)
        case .failed:
            DotfilesStatusPill("Failed", semantic: .red, theme: theme)
        }
    }

    private func formatETA(_ seconds: Double) -> String {
        let secs = max(1, Int(seconds.rounded()))
        if secs < 60 { return "\(secs)s left" }
        let mins = secs / 60
        let rem = secs % 60
        return "\(mins)m \(rem)s left"
    }
}

/// Modal conflict resolution sheet offering Skip, Replace, Keep Both, Cancel, and Apply to All.
public struct FileConflictResolutionSheet: View {
    @Bindable var operations: FileOperationsCoordinator
    let prompt: ActiveConflictPrompt
    let theme: DotfilesThemePalette

    public init(
        operations: FileOperationsCoordinator,
        prompt: ActiveConflictPrompt,
        theme: DotfilesThemePalette
    ) {
        self.operations = operations
        self.prompt = prompt
        self.theme = theme
    }

    public var body: some View {
        let info = prompt.info
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(theme.statusForegroundColor(for: .orange))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Item Already Exists")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(theme.fgOnBgColor)
                    Text("An item named “\(info.destinationURL.lastPathComponent)” already exists in “\(info.destinationURL.deletingLastPathComponent().lastPathComponent)”.")
                        .font(.system(size: 12))
                        .foregroundStyle(theme.fgMutedColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            HStack(spacing: 10) {
                metadataCard(
                    heading: "Incoming",
                    url: info.sourceURL,
                    size: info.sourceSize,
                    modified: info.sourceModifiedDate
                )
                metadataCard(
                    heading: "Existing",
                    url: info.destinationURL,
                    size: info.destinationSize,
                    modified: info.destinationModifiedDate
                )
            }

            if info.remainingConflictsCount > 0 {
                Toggle(
                    "Apply to all remaining conflicts (\(info.remainingConflictsCount) more)",
                    isOn: $operations.conflictApplyToAllDraft
                )
                .font(.system(size: 12))
            } else {
                Toggle("Apply to all conflicts in this batch", isOn: $operations.conflictApplyToAllDraft)
                    .font(.system(size: 12))
            }

            HStack(spacing: 8) {
                Button("Cancel", role: .cancel) {
                    operations.resolveActiveConflict(.cancel)
                }
                .buttonStyle(SuiteButtonStyle(.ghost, theme: theme))
                .keyboardShortcut(.cancelAction)

                Spacer()

                Button("Skip") {
                    operations.resolveActiveConflict(.skip)
                }
                .buttonStyle(SuiteButtonStyle(.secondary, theme: theme))

                Button("Keep Both") {
                    operations.resolveActiveConflict(.keepBoth)
                }
                .buttonStyle(SuiteButtonStyle(.primary, theme: theme))
                .keyboardShortcut(.defaultAction)

                Button("Replace") {
                    operations.resolveActiveConflict(.replace)
                }
                .buttonStyle(SuiteButtonStyle(.dangerSubtle, theme: theme))
            }
        }
        .padding(20)
        .frame(width: 480)
        .background(theme.bgColor)
        .preferredColorScheme(theme.colorScheme)
        .tint(theme.accentColor)
    }

    private func metadataCard(heading: String, url: URL, size: Int64?, modified: Date?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            DotfilesSectionHeader(heading, theme: theme)
            HStack(spacing: 6) {
                Image(nsImage: FileIconCache.shared.icon(for: url, size: 22))
                    .resizable()
                    .frame(width: 22, height: 22)
                VStack(alignment: .leading, spacing: 1) {
                    Text(url.lastPathComponent)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(theme.fgOnBg1Color)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(url.deletingLastPathComponent().lastPathComponent)
                        .font(.system(size: 10.5))
                        .foregroundStyle(theme.fgMutedColor)
                        .lineLimit(1)
                }
            }
            HStack(spacing: 8) {
                Text(FilesFormatters.formatSize(size))
                    .font(.system(size: 10.5).monospacedDigit())
                    .foregroundStyle(theme.fgOnBg1Color)
                Text("•")
                    .foregroundStyle(theme.fgSubtleColor)
                Text(FilesFormatters.formatDate(modified))
                    .font(.system(size: 10.5).monospacedDigit())
                    .foregroundStyle(theme.fgMutedColor)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: DotfilesDesignTokens.tileRadius, style: .continuous).fill(theme.bg1Color))
        .overlay(RoundedRectangle(cornerRadius: DotfilesDesignTokens.tileRadius, style: .continuous).strokeBorder(theme.cardBorderColor, lineWidth: 1))
    }
}
