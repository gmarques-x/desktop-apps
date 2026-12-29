import FilesCore
import SwiftUI

@MainActor
@Observable
public final class BatchRenameSheetModel {
    public enum Tab: String, CaseIterable, Identifiable {
        case findReplace = "Replace Text"
        case addText = "Add Text"
        case numbering = "Format"
        case caseTransform = "Case"
        public var id: String { rawValue }
    }

    public let urls: [URL]
    @ObservationIgnored private var cachedSiblingsByParent: [String: Set<String>] = [:]
    public var selectedTab: Tab = .findReplace
    public var findText: String = ""
    public var replaceText: String = ""
    public var useRegex: Bool = false
    public var caseSensitive: Bool = false
    public var stemOnly: Bool = true

    public var addText: String = ""
    public var addPosition: BatchRenameAddPosition = .prefix

    public var baseName: String = ""
    public var startIndex: Int = 1
    public var zeroPadding: Int = 2
    public var separator: String = "-"
    public var numberPosition: BatchRenameNumberPosition = .afterBaseName

    public var caseKind: BatchRenameCaseKind = .lowercase
    private var siblingsSnapshotToken: Int = 0

    public init(urls: [URL]) {
        self.urls = urls
        let targetURLs = urls
        Task.detached(priority: .userInitiated) {
            let snapshot = BatchRenameService.snapshotExistingSiblings(for: targetURLs)
            await MainActor.run { [weak self] in
                guard let self else { return }
                self.cachedSiblingsByParent = snapshot
                self.siblingsSnapshotToken &+= 1
            }
        }
    }

    public var currentMode: BatchRenameMode {
        switch selectedTab {
        case .findReplace:
            return .findReplace(
                find: findText,
                replace: replaceText,
                isRegex: useRegex,
                caseSensitive: caseSensitive,
                stemOnly: stemOnly
            )
        case .addText:
            return .addText(text: addText, position: addPosition)
        case .numbering:
            return .formatNumbering(
                baseName: baseName,
                startIndex: startIndex,
                zeroPadding: zeroPadding,
                separator: separator,
                position: numberPosition
            )
        case .caseTransform:
            return .caseTransform(kind: caseKind, stemOnly: stemOnly)
        }
    }

    public var plan: BatchRenamePlan {
        _ = siblingsSnapshotToken
        return BatchRenameService.preview(
            urls: urls,
            mode: currentMode,
            existingSiblingsByParent: cachedSiblingsByParent.isEmpty ? nil : cachedSiblingsByParent
        )
    }
}

public struct BatchRenameSheetView: View {
    @Bindable var model: BatchRenameSheetModel
    let theme: DotfilesThemePalette
    let onApply: (BatchRenamePlan) -> Void
    let onCancel: () -> Void

    public init(
        model: BatchRenameSheetModel,
        theme: DotfilesThemePalette,
        onApply: @escaping (BatchRenamePlan) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.model = model
        self.theme = theme
        self.onApply = onApply
        self.onCancel = onCancel
    }

    public var body: some View {
        let plan = model.plan

        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Batch Rename \(model.urls.count) Items")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(theme.fgOnBgColor)
                    Text("Preview updates live before any file is renamed. Supports Undo (⌘Z).")
                        .font(.system(size: 11.5))
                        .foregroundStyle(theme.fgMutedColor)
                }
                Spacer()
            }

            Picker("Mode", selection: $model.selectedTab) {
                ForEach(BatchRenameSheetModel.Tab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            controlsSection

            // Live Preview Table
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    DotfilesSectionHeader("Live Preview (\(plan.changedCount) changing)", theme: theme)
                    Spacer()
                    if let firstErr = plan.firstErrorMessage {
                        DotfilesStatusPill(firstErr, semantic: .red, systemImage: "exclamationmark.triangle.fill", theme: theme)
                    }
                }

                ScrollView(.vertical) {
                    LazyVStack(spacing: 2) {
                        ForEach(plan.rows) { row in
                            HStack(spacing: 8) {
                                Text(row.originalName)
                                    .font(.system(size: 11.5, design: .monospaced))
                                    .foregroundStyle(theme.fgMutedColor)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                    .frame(maxWidth: .infinity, alignment: .leading)

                                Image(systemName: "arrow.right")
                                    .font(.system(size: 9.5, weight: .semibold))
                                    .foregroundStyle(row.error != nil ? theme.statusForegroundColor(for: .red) : theme.fgSubtleColor)

                                VStack(alignment: .leading, spacing: 1) {
                                    Text(row.proposedName.isEmpty ? "(empty)" : row.proposedName)
                                        .font(.system(size: 11.5, weight: row.isChanged ? .semibold : .regular, design: .monospaced))
                                        .foregroundStyle(
                                            row.error != nil
                                                ? theme.statusForegroundColor(for: .red)
                                                : (row.isChanged ? theme.accentForegroundColor : theme.fgMutedColor)
                                        )
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    if let err = row.error {
                                        Text(err.message)
                                            .font(.system(size: 10))
                                            .foregroundStyle(theme.statusForegroundColor(for: .red))
                                    }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(row.error != nil ? theme.redColor.opacity(0.10) : (row.isChanged ? theme.bg1Color : Color.clear))
                            )
                        }
                    }
                    .padding(6)
                }
                .frame(height: 210)
                .background(RoundedRectangle(cornerRadius: DotfilesDesignTokens.tileRadius, style: .continuous).fill(theme.bgDimColor))
                .overlay(RoundedRectangle(cornerRadius: DotfilesDesignTokens.tileRadius, style: .continuous).strokeBorder(theme.cardBorderColor, lineWidth: 1))
            }

            HStack(spacing: 8) {
                Spacer()
                Button("Cancel", role: .cancel, action: onCancel)
                    .buttonStyle(SuiteButtonStyle(.secondary, theme: theme))
                    .keyboardShortcut(.cancelAction)
                Button("Rename \(plan.changedCount) Item\(plan.changedCount == 1 ? "" : "s")") {
                    onApply(plan)
                }
                .buttonStyle(SuiteButtonStyle(.primary, theme: theme))
                .keyboardShortcut(.defaultAction)
                .disabled(!plan.canApply)
            }
        }
        .padding(20)
        .frame(width: 560)
        .background(theme.bgColor)
        .preferredColorScheme(theme.colorScheme)
        .tint(theme.accentColor)
    }

    @ViewBuilder
    private var controlsSection: some View {
        switch model.selectedTab {
        case .findReplace:
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Find").font(.system(size: 11, weight: .medium)).foregroundStyle(theme.fgMutedColor)
                        TextField("Text or regex pattern", text: $model.findText)
                            .textFieldStyle(.roundedBorder)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Replace With").font(.system(size: 11, weight: .medium)).foregroundStyle(theme.fgMutedColor)
                        TextField("Replacement", text: $model.replaceText)
                            .textFieldStyle(.roundedBorder)
                    }
                }
                HStack(spacing: 14) {
                    Toggle("Regular Expression", isOn: $model.useRegex).font(.system(size: 11.5))
                    Toggle("Case Sensitive", isOn: $model.caseSensitive).font(.system(size: 11.5))
                    Toggle("Preserve Extension", isOn: $model.stemOnly).font(.system(size: 11.5))
                }
            }

        case .addText:
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Text to Add").font(.system(size: 11, weight: .medium)).foregroundStyle(theme.fgMutedColor)
                    TextField("Prefix or suffix", text: $model.addText)
                        .textFieldStyle(.roundedBorder)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("Placement").font(.system(size: 11, weight: .medium)).foregroundStyle(theme.fgMutedColor)
                    Picker("Placement", selection: $model.addPosition) {
                        ForEach(BatchRenameAddPosition.allCases) { pos in
                            Text(pos.label).tag(pos)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 160)
                }
            }

        case .numbering:
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Base Name (optional)").font(.system(size: 11, weight: .medium)).foregroundStyle(theme.fgMutedColor)
                        TextField("Leave blank to keep original stem", text: $model.baseName)
                            .textFieldStyle(.roundedBorder)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Separator").font(.system(size: 11, weight: .medium)).foregroundStyle(theme.fgMutedColor)
                        TextField("-", text: $model.separator)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 60)
                    }
                }
                HStack(spacing: 14) {
                    Stepper("Start: \(model.startIndex)", value: $model.startIndex, in: 0...9999)
                        .font(.system(size: 11.5))
                    Stepper("Digits: \(model.zeroPadding)", value: $model.zeroPadding, in: 1...6)
                        .font(.system(size: 11.5))
                    Picker("Position", selection: $model.numberPosition) {
                        ForEach(BatchRenameNumberPosition.allCases) { pos in
                            Text(pos.label).tag(pos)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 130)
                }
            }

        case .caseTransform:
            HStack(spacing: 14) {
                Picker("Case", selection: $model.caseKind) {
                    ForEach(BatchRenameCaseKind.allCases) { kind in
                        Text(kind.label).tag(kind)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                Toggle("Preserve Extension", isOn: $model.stemOnly)
                    .font(.system(size: 11.5))
            }
        }
    }
}
