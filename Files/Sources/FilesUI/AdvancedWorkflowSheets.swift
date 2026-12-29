import AppKit
import FilesCore
import SwiftUI

// MARK: - 1. File Checksums Sheet

@MainActor
@Observable
public final class ChecksumSheetModel {
    public let fileURL: URL
    public var report: FileChecksumReport?
    public var progress: Double = 0
    public var isComputing: Bool = true
    public var errorMessage: String?
    public var verifyDraft: String = ""
    public var copiedAlgorithm: ChecksumAlgorithm?

    @ObservationIgnored private let cancellation = SearchCancellationToken()
    @ObservationIgnored private var computeTask: Task<Void, Never>?

    public init(fileURL: URL) {
        self.fileURL = fileURL
        start()
    }

    public func start() {
        isComputing = true
        errorMessage = nil
        let url = fileURL
        let token = cancellation
        let reportProgress: @Sendable (Double) -> Void = { [weak self] p in
            Task { @MainActor [weak self] in
                self?.progress = p
            }
        }
        computeTask = Task { @MainActor [weak self] in
            let result = await Task.detached(priority: .userInitiated) {
                Result {
                    try ChecksumService.compute(for: url, cancellation: token, onProgress: reportProgress)
                }
            }.value
            guard !Task.isCancelled, let self else { return }
            self.isComputing = false
            switch result {
            case let .success(report):
                self.report = report
            case let .failure(error):
                self.errorMessage = error.localizedDescription
            }
        }
    }

    public func cancel() {
        cancellation.cancel()
        computeTask?.cancel()
    }

    public func copyHash(for algo: ChecksumAlgorithm) {
        guard let digest = report?.digests[algo] else { return }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(digest, forType: .string)
        copiedAlgorithm = algo
    }
}

public struct ChecksumSheetView: View {
    @Bindable var model: ChecksumSheetModel
    let theme: DotfilesThemePalette
    let onClose: () -> Void

    public init(model: ChecksumSheetModel, theme: DotfilesThemePalette, onClose: @escaping () -> Void) {
        self.model = model
        self.theme = theme
        self.onClose = onClose
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Checksums — \(model.fileURL.lastPathComponent)")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(theme.fgOnBgColor)
                    Text(model.fileURL.path)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(theme.fgMutedColor)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer()
            }

            if model.isComputing {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: model.progress)
                        .tint(theme.accentColor)
                    Text("Computing cryptographic digests…")
                        .font(.system(size: 11.5))
                        .foregroundStyle(theme.fgMutedColor)
                }
                .padding(.vertical, 12)
            } else if let error = model.errorMessage {
                Text(error)
                    .font(.system(size: 12))
                    .foregroundStyle(theme.statusForegroundColor(for: .red))
            } else if let report = model.report {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(ChecksumAlgorithm.allCases) { algo in
                        if let digest = report.digests[algo] {
                            HStack(spacing: 8) {
                                Text(algo.label)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(theme.fgMutedColor)
                                    .frame(width: 62, alignment: .leading)
                                Text(digest)
                                    .font(.system(size: 10.5, design: .monospaced))
                                    .foregroundStyle(theme.fgOnBg1Color)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Button(model.copiedAlgorithm == algo ? "Copied" : "Copy") {
                                    model.copyHash(for: algo)
                                }
                                .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 5)
                            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(theme.bg1Color))
                        }
                    }
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("Verify Expected Hash")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(theme.fgMutedColor)
                    HStack(spacing: 8) {
                        TextField("Paste expected SHA-256, SHA-512, SHA-1, or MD5…", text: $model.verifyDraft)
                            .textFieldStyle(.roundedBorder)
                            .font(.system(size: 11.5, design: .monospaced))
                        if !model.verifyDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            if let matched = report.matchingAlgorithm(for: model.verifyDraft) {
                                DotfilesStatusPill("Matches \(matched.label)", semantic: .green, systemImage: "checkmark.circle.fill", theme: theme)
                            } else {
                                DotfilesStatusPill("Mismatch", semantic: .red, systemImage: "xmark.circle.fill", theme: theme)
                            }
                        }
                    }
                }
            }

            HStack {
                Spacer()
                Button("Close") {
                    model.cancel()
                    onClose()
                }
                .buttonStyle(SuiteButtonStyle(.primary, theme: theme))
                .keyboardShortcut(.cancelAction)
            }
        }
        .padding(20)
        .frame(width: 580)
        .background(theme.bgColor)
        .preferredColorScheme(theme.colorScheme)
        .tint(theme.accentColor)
    }
}

// MARK: - 2. Compare Two Files or Folders Sheet

@MainActor
@Observable
public final class CompareSheetModel {
    public let leftURL: URL
    public let rightURL: URL
    public var outcome: ComparisonOutcome?
    public var isLoading: Bool = true
    public var errorMessage: String?
    public var showIdenticalFolderItems: Bool = false

    @ObservationIgnored private let cancellation = SearchCancellationToken()
    @ObservationIgnored private var task: Task<Void, Never>?

    public init(leftURL: URL, rightURL: URL) {
        self.leftURL = leftURL
        self.rightURL = rightURL
        start()
    }

    public func start() {
        isLoading = true
        errorMessage = nil
        let l = leftURL
        let r = rightURL
        let token = cancellation
        task = Task { @MainActor [weak self] in
            let res = await Task.detached(priority: .userInitiated) {
                Result { try CompareService.compare(lhs: l, rhs: r, cancellation: token) }
            }.value
            guard !Task.isCancelled, let self else { return }
            self.isLoading = false
            switch res {
            case let .success(out):
                self.outcome = out
            case let .failure(err):
                self.errorMessage = err.localizedDescription
            }
        }
    }

    public func cancel() {
        cancellation.cancel()
        task?.cancel()
    }
}

public struct CompareSheetView: View {
    @Bindable var model: CompareSheetModel
    let theme: DotfilesThemePalette
    let onClose: () -> Void

    public init(model: CompareSheetModel, theme: DotfilesThemePalette, onClose: @escaping () -> Void) {
        self.model = model
        self.theme = theme
        self.onClose = onClose
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Compare “\(model.leftURL.lastPathComponent)” ↔ “\(model.rightURL.lastPathComponent)”")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(theme.fgOnBgColor)
                        .lineLimit(1)
                    Text("\(model.leftURL.path)  vs  \(model.rightURL.path)")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(theme.fgMutedColor)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer()
                Button("Close") {
                    model.cancel()
                    onClose()
                }
                .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
                .keyboardShortcut(.cancelAction)
            }

            if model.isLoading {
                VStack(spacing: 8) {
                    ProgressView().scaleEffect(0.8)
                    Text("Comparing items…")
                        .font(.system(size: 12))
                        .foregroundStyle(theme.fgMutedColor)
                }
                .frame(maxWidth: .infinity, minHeight: 280)
            } else if let error = model.errorMessage {
                Text(error)
                    .font(.system(size: 12))
                    .foregroundStyle(theme.statusForegroundColor(for: .red))
                    .frame(maxWidth: .infinity, minHeight: 160, alignment: .center)
            } else if let outcome = model.outcome {
                switch outcome {
                case let .files(fileResult):
                    fileComparisonView(fileResult)
                case let .folders(folderResult):
                    folderComparisonView(folderResult)
                }
            }
        }
        .padding(18)
        .frame(width: 720, height: 520)
        .background(theme.bgColor)
        .preferredColorScheme(theme.colorScheme)
        .tint(theme.accentColor)
    }

    private func fileComparisonView(_ res: FileComparisonResult) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                DotfilesStatusPill(
                    res.areIdentical ? "Identical Content" : "Files Differ",
                    semantic: res.areIdentical ? .green : .orange,
                    systemImage: res.areIdentical ? "checkmark.circle.fill" : "arrow.left.arrow.right",
                    theme: theme
                )
                if !res.isBinary && !res.areIdentical {
                    Text("+\(res.addedLineCount) / -\(res.removedLineCount) lines")
                        .font(.system(size: 11, weight: .medium).monospacedDigit())
                        .foregroundStyle(theme.fgMutedColor)
                }
                Spacer()
                Text("Left: \(FilesFormatters.formatSize(res.leftSize)) · Right: \(FilesFormatters.formatSize(res.rightSize))")
                    .font(.system(size: 11).monospacedDigit())
                    .foregroundStyle(theme.fgMutedColor)
            }

            if res.isBinary {
                VStack(spacing: 6) {
                    Text("Binary files compared via SHA-256 digest.")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(theme.fgOnBgColor)
                    Text("Left:  \(res.leftSHA256)")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(theme.fgMutedColor)
                    Text("Right: \(res.rightSHA256)")
                        .font(.system(size: 10.5, design: .monospaced))
                        .foregroundStyle(theme.fgMutedColor)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(RoundedRectangle(cornerRadius: DotfilesDesignTokens.tileRadius).fill(theme.bgDimColor))
            } else if res.truncatedForDiff && res.diffLines.isEmpty {
                Text("Files exceed inline diff size limit (1.5 MB). Compared via SHA-256.")
                    .font(.system(size: 12))
                    .foregroundStyle(theme.fgMutedColor)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView([.vertical, .horizontal]) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(res.diffLines) { line in
                            HStack(spacing: 6) {
                                Text(line.leftLineNumber.map(String.init) ?? "")
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(theme.fgSubtleColor)
                                    .frame(width: 34, alignment: .trailing)
                                Text(line.rightLineNumber.map(String.init) ?? "")
                                    .font(.system(size: 10, design: .monospaced))
                                    .foregroundStyle(theme.fgSubtleColor)
                                    .frame(width: 34, alignment: .trailing)
                                Text(line.kind == .added ? "+" : (line.kind == .removed ? "-" : " "))
                                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                                    .foregroundStyle(
                                        line.kind == .added
                                            ? theme.statusForegroundColor(for: .green)
                                            : (line.kind == .removed ? theme.statusForegroundColor(for: .red) : theme.fgSubtleColor)
                                    )
                                    .frame(width: 12)
                                Text(line.text)
                                    .font(.system(size: 11, design: .monospaced))
                                    .foregroundStyle(theme.fgOnBgColor)
                                    .textSelection(.enabled)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background(
                                line.kind == .added
                                    ? theme.greenColor.opacity(0.14)
                                    : (line.kind == .removed ? theme.redColor.opacity(0.14) : Color.clear)
                            )
                        }
                    }
                }
                .background(RoundedRectangle(cornerRadius: DotfilesDesignTokens.tileRadius).fill(theme.bgDimColor))
                .overlay(RoundedRectangle(cornerRadius: DotfilesDesignTokens.tileRadius).strokeBorder(theme.cardBorderColor, lineWidth: 1))
            }
        }
    }

    private func folderComparisonView(_ res: FolderComparisonResult) -> some View {
        let visibleItems = res.items.filter { model.showIdenticalFolderItems || $0.status != .identical }

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                DotfilesStatusPill("\(res.onlyInLeftCount) Left Only", semantic: .blue, theme: theme)
                DotfilesStatusPill("\(res.onlyInRightCount) Right Only", semantic: .purple, theme: theme)
                DotfilesStatusPill("\(res.differentCount) Different", semantic: .orange, theme: theme)
                DotfilesStatusPill("\(res.identicalCount) Identical", semantic: .green, theme: theme)
                Spacer()
                Toggle("Show Identical", isOn: $model.showIdenticalFolderItems)
                    .font(.system(size: 11.5))
            }

            if visibleItems.isEmpty {
                Text("Folders have identical contents.")
                    .font(.system(size: 12))
                    .foregroundStyle(theme.statusForegroundColor(for: .green))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(.vertical) {
                    LazyVStack(spacing: 2) {
                        ForEach(visibleItems) { item in
                            HStack(spacing: 8) {
                                Image(systemName: item.isDirectory ? "folder" : "doc")
                                    .font(.system(size: 11))
                                    .foregroundStyle(theme.fgMutedColor)
                                Text(item.relativePath)
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .foregroundStyle(theme.fgOnBgColor)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Spacer()
                                DotfilesStatusPill(
                                    item.status.label,
                                    semantic: semantic(for: item.status),
                                    theme: theme
                                )
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(RoundedRectangle(cornerRadius: 4).fill(theme.bg1Color))
                        }
                    }
                    .padding(6)
                }
                .background(RoundedRectangle(cornerRadius: DotfilesDesignTokens.tileRadius).fill(theme.bgDimColor))
                .overlay(RoundedRectangle(cornerRadius: DotfilesDesignTokens.tileRadius).strokeBorder(theme.cardBorderColor, lineWidth: 1))
            }
        }
    }

    private func semantic(for status: FolderDiffStatus) -> DotfilesSemanticColor {
        switch status {
        case .onlyInLeft: return .blue
        case .onlyInRight: return .purple
        case .different: return .orange
        case .identical: return .green
        }
    }
}

// MARK: - 3. Bulk Permissions Sheet with Explicit Review Step

@MainActor
@Observable
public final class BulkPermissionsSheetModel {
    public let urls: [URL]
    public var bits: POSIXPermissionBits
    public var octalDraft: String
    public var recursive: Bool = false
    public var isReviewStep: Bool = false
    public var reviewPlan: PermissionReviewPlan?
    public var isBuildingReview: Bool = false

    public init(urls: [URL]) {
        self.urls = urls
        let initial = urls.first.flatMap { PermissionsService.inspect(url: $0) } ?? POSIXPermissionBits(mode: 0o644)
        self.bits = initial
        self.octalDraft = initial.octalString
    }

    public func syncOctalFromBits() {
        octalDraft = bits.octalString
    }

    public func applyOctalDraft() {
        if let parsed = POSIXPermissionBits(octalString: octalDraft) {
            bits = parsed
        }
    }

    public func prepareReview() {
        isBuildingReview = true
        let targetURLs = urls
        let proposed = bits
        let rec = recursive
        Task { @MainActor [weak self] in
            let plan = await Task.detached(priority: .userInitiated) {
                PermissionsService.buildReviewPlan(urls: targetURLs, proposedBits: proposed, recursive: rec)
            }.value
            guard let self else { return }
            self.reviewPlan = plan
            self.isBuildingReview = false
            self.isReviewStep = true
        }
    }
}

public struct BulkPermissionsSheetView: View {
    @Bindable var model: BulkPermissionsSheetModel
    let theme: DotfilesThemePalette
    let onApply: (PermissionReviewPlan) -> Void
    let onCancel: () -> Void

    public init(
        model: BulkPermissionsSheetModel,
        theme: DotfilesThemePalette,
        onApply: @escaping (PermissionReviewPlan) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.model = model
        self.theme = theme
        self.onApply = onApply
        self.onCancel = onCancel
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(model.isReviewStep ? "Review Permission Changes" : "Edit Permissions (\(model.urls.count) item\(model.urls.count == 1 ? "" : "s"))")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(theme.fgOnBgColor)

            if model.isReviewStep, let plan = model.reviewPlan {
                reviewStepView(plan: plan)
            } else {
                editorStepView
            }
        }
        .padding(20)
        .frame(width: 470)
        .background(theme.bgColor)
        .preferredColorScheme(theme.colorScheme)
        .tint(theme.accentColor)
    }

    private var editorStepView: some View {
        VStack(alignment: .leading, spacing: 12) {
            Grid(alignment: .leading, horizontalSpacing: 18, verticalSpacing: 8) {
                GridRow {
                    Text("").frame(width: 68)
                    Text("Read").font(.system(size: 11, weight: .semibold)).foregroundStyle(theme.fgMutedColor)
                    Text("Write").font(.system(size: 11, weight: .semibold)).foregroundStyle(theme.fgMutedColor)
                    Text("Execute").font(.system(size: 11, weight: .semibold)).foregroundStyle(theme.fgMutedColor)
                }
                GridRow {
                    Text("Owner").font(.system(size: 12, weight: .medium))
                    Toggle("", isOn: Binding(get: { model.bits.ownerRead }, set: { model.bits.ownerRead = $0; model.syncOctalFromBits() })).labelsHidden()
                    Toggle("", isOn: Binding(get: { model.bits.ownerWrite }, set: { model.bits.ownerWrite = $0; model.syncOctalFromBits() })).labelsHidden()
                    Toggle("", isOn: Binding(get: { model.bits.ownerExecute }, set: { model.bits.ownerExecute = $0; model.syncOctalFromBits() })).labelsHidden()
                }
                GridRow {
                    Text("Group").font(.system(size: 12, weight: .medium))
                    Toggle("", isOn: Binding(get: { model.bits.groupRead }, set: { model.bits.groupRead = $0; model.syncOctalFromBits() })).labelsHidden()
                    Toggle("", isOn: Binding(get: { model.bits.groupWrite }, set: { model.bits.groupWrite = $0; model.syncOctalFromBits() })).labelsHidden()
                    Toggle("", isOn: Binding(get: { model.bits.groupExecute }, set: { model.bits.groupExecute = $0; model.syncOctalFromBits() })).labelsHidden()
                }
                GridRow {
                    Text("Others").font(.system(size: 12, weight: .medium))
                    Toggle("", isOn: Binding(get: { model.bits.otherRead }, set: { model.bits.otherRead = $0; model.syncOctalFromBits() })).labelsHidden()
                    Toggle("", isOn: Binding(get: { model.bits.otherWrite }, set: { model.bits.otherWrite = $0; model.syncOctalFromBits() })).labelsHidden()
                    Toggle("", isOn: Binding(get: { model.bits.otherExecute }, set: { model.bits.otherExecute = $0; model.syncOctalFromBits() })).labelsHidden()
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: DotfilesDesignTokens.tileRadius).fill(theme.bg1Color))

            HStack(spacing: 12) {
                Text("Octal Mode:")
                    .font(.system(size: 12, weight: .medium))
                TextField("755", text: Binding(
                    get: { model.octalDraft },
                    set: { model.octalDraft = $0; model.applyOctalDraft() }
                ))
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 12, design: .monospaced))
                .frame(width: 72)

                DotfilesStatusPill(model.bits.symbolicString, semantic: .blue, monospaced: true, theme: theme)
                Spacer()
            }

            Toggle("Apply recursively to contents of selected folders", isOn: $model.recursive)
                .font(.system(size: 12))

            HStack(spacing: 8) {
                if model.isBuildingReview {
                    ProgressView().scaleEffect(0.6)
                }
                Spacer()
                Button("Cancel", role: .cancel, action: onCancel)
                    .buttonStyle(SuiteButtonStyle(.secondary, theme: theme))
                    .keyboardShortcut(.cancelAction)
                Button("Review Changes…") {
                    model.prepareReview()
                }
                .buttonStyle(SuiteButtonStyle(.primary, theme: theme))
                .keyboardShortcut(.defaultAction)
                .disabled(model.isBuildingReview)
            }
        }
    }

    private func reviewStepView(plan: PermissionReviewPlan) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.shield.fill")
                    .foregroundStyle(theme.statusForegroundColor(for: .orange))
                Text("Applying \(plan.proposedBits.symbolicString) (\(plan.proposedBits.octalString)) to \(plan.totalAffectedItems) total item\(plan.totalAffectedItems == 1 ? "" : "s")\(plan.recursive ? " (recursive)" : "").")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(theme.fgOnBgColor)
            }

            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(plan.items) { item in
                        HStack(spacing: 8) {
                            Text(item.name)
                                .font(.system(size: 11.5, weight: .medium))
                                .foregroundStyle(theme.fgOnBg1Color)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            Text("\(item.currentBits?.octalString ?? "???") → \(item.proposedBits.octalString)")
                                .font(.system(size: 11, design: .monospaced))
                                .foregroundStyle(theme.accentForegroundColor)
                            if item.recursiveDescendantCount > 0 {
                                Text("(+\(item.recursiveDescendantCount))")
                                    .font(.system(size: 10.5).monospacedDigit())
                                    .foregroundStyle(theme.fgMutedColor)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(RoundedRectangle(cornerRadius: 4).fill(theme.bg1Color))
                    }
                }
                .padding(6)
            }
            .frame(height: 170)
            .background(RoundedRectangle(cornerRadius: DotfilesDesignTokens.tileRadius).fill(theme.bgDimColor))

            HStack(spacing: 8) {
                Button("Back") {
                    model.isReviewStep = false
                }
                .buttonStyle(SuiteButtonStyle(.secondary, theme: theme))
                Spacer()
                Button("Cancel", role: .cancel, action: onCancel)
                    .buttonStyle(SuiteButtonStyle(.ghost, theme: theme))
                Button("Apply Permissions") {
                    onApply(plan)
                }
                .buttonStyle(SuiteButtonStyle(.dangerSubtle, theme: theme))
            }
        }
    }
}

// MARK: - 4. Advanced Search Filters Popover

public struct SearchFiltersPopoverView: View {
    @Bindable var store: WorkspaceStore
    let theme: DotfilesThemePalette

    public init(store: WorkspaceStore, theme: DotfilesThemePalette) {
        self.store = store
        self.theme = theme
    }

    private var tab: TabModel { store.activePane.activeTab }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Search Filters")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(theme.fgOnBgColor)
                Spacer()
                if tab.searchCriteria.isActive {
                    Button("Save Search…") {
                        store.searchCoordinator.saveSearchNameDraft = tab.filterQuery.isEmpty ? "Filtered Search" : tab.filterQuery
                        store.searchCoordinator.isFilterPopoverOpen = false
                        store.searchCoordinator.saveSearchSheetOpen = true
                    }
                    .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
                }
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Scope").font(.system(size: 11, weight: .medium)).foregroundStyle(theme.fgMutedColor)
                Picker("Scope", selection: Binding(
                    get: { tab.searchCriteria.scope },
                    set: { tab.searchCriteria.scope = $0 }
                )) {
                    ForEach(FileSearchScope.allCases) { scope in
                        Text(scope.label).tag(scope)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Extensions (comma-separated, e.g. swift, md, png)")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(theme.fgMutedColor)
                TextField("swift, md", text: Binding(
                    get: { store.searchCoordinator.extensionsDraft },
                    set: { draft in
                        store.searchCoordinator.extensionsDraft = draft
                        tab.searchCriteria.extensions = FileSearchCriteria.normalizeExtensions([draft])
                    }
                ))
                .textFieldStyle(.roundedBorder)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Content Contains (UTF-8 text files)")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(theme.fgMutedColor)
                TextField("Search inside file text…", text: Binding(
                    get: { tab.searchCriteria.contentQuery },
                    set: { tab.searchCriteria.contentQuery = $0 }
                ))
                .textFieldStyle(.roundedBorder)
            }

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("Min Size (KB)").font(.system(size: 11, weight: .medium)).foregroundStyle(theme.fgMutedColor)
                    TextField("Any", text: Binding(
                        get: { tab.searchCriteria.minSizeBytes.map { String($0 / 1024) } ?? "" },
                        set: { raw in
                            let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                            tab.searchCriteria.minSizeBytes = Int64(cleaned).map { max(0, $0) * 1024 }
                        }
                    ))
                    .textFieldStyle(.roundedBorder)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("Max Size (KB)").font(.system(size: 11, weight: .medium)).foregroundStyle(theme.fgMutedColor)
                    TextField("Any", text: Binding(
                        get: { tab.searchCriteria.maxSizeBytes.map { String($0 / 1024) } ?? "" },
                        set: { raw in
                            let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                            tab.searchCriteria.maxSizeBytes = Int64(cleaned).map { max(0, $0) * 1024 }
                        }
                    ))
                    .textFieldStyle(.roundedBorder)
                }
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Modified Date").font(.system(size: 11, weight: .medium)).foregroundStyle(theme.fgMutedColor)
                Picker("Modified Date", selection: Binding(
                    get: { tab.searchCriteria.datePreset },
                    set: { next in
                        tab.searchCriteria.datePreset = next
                        if next == .custom && tab.searchCriteria.modifiedAfter == nil {
                            tab.searchCriteria.modifiedAfter = Calendar.current.date(byAdding: .day, value: -7, to: Date())
                        }
                    }
                )) {
                    ForEach(FileDateFilterPreset.allCases) { preset in
                        Text(preset.label).tag(preset)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()

                if tab.searchCriteria.datePreset == .custom {
                    HStack(spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("After").font(.system(size: 10)).foregroundStyle(theme.fgMutedColor)
                            DatePicker(
                                "",
                                selection: Binding(
                                    get: { tab.searchCriteria.modifiedAfter ?? Date() },
                                    set: { tab.searchCriteria.modifiedAfter = $0 }
                                ),
                                displayedComponents: [.date]
                            )
                            .labelsHidden()
                            .datePickerStyle(.compact)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Before").font(.system(size: 10)).foregroundStyle(theme.fgMutedColor)
                            DatePicker(
                                "",
                                selection: Binding(
                                    get: { tab.searchCriteria.modifiedBefore ?? Date() },
                                    set: { tab.searchCriteria.modifiedBefore = $0 }
                                ),
                                displayedComponents: [.date]
                            )
                            .labelsHidden()
                            .datePickerStyle(.compact)
                        }
                    }
                }
            }

            HStack {
                Button("Reset Filters") {
                    store.searchCoordinator.extensionsDraft = ""
                    tab.clearSearch()
                }
                .buttonStyle(SuiteButtonStyle(.ghost, size: .compact, theme: theme))
                Spacer()
                Button("Done") {
                    store.searchCoordinator.isFilterPopoverOpen = false
                }
                .buttonStyle(SuiteButtonStyle(.primary, size: .compact, theme: theme))
            }
        }
        .padding(14)
        .frame(width: 360)
        .background(theme.bgColor)
        .preferredColorScheme(theme.colorScheme)
        .onAppear {
            store.searchCoordinator.extensionsDraft = tab.searchCriteria.extensions.joined(separator: ", ")
        }
    }
}
