import AppKit
import NotesCore
import SwiftUI

public struct NotesTableView: View {
    public let table: NotesTable
    public let blockID: UUID
    public let theme: NotesThemePalette
    public let bodyFontSize: Double
    public let onOpenWikiLink: ((String) -> Void)?
    public let onUpdate: (NotesTable, String?) -> Void

    @NotesViewState private var filterQuery: String = ""
    @NotesViewState private var filterColumn: Int? = nil
    @NotesViewState private var availableWidth: CGFloat = 560
    @NotesViewState private var sortIndicator: TableSortIndicator? = nil

    @StateObject private var focusModel = NotesTableFocusModel()

    private static let minColumnWidth: CGFloat = 132
    private static let rowActionColumnWidth: CGFloat = 28

    public init(
        table: NotesTable,
        blockID: UUID,
        theme: NotesThemePalette,
        bodyFontSize: Double,
        onOpenWikiLink: ((String) -> Void)? = nil,
        onUpdate: @escaping (NotesTable, String?) -> Void
    ) {
        self.table = table
        self.blockID = blockID
        self.theme = theme
        self.bodyFontSize = bodyFontSize
        self.onOpenWikiLink = onOpenWikiLink
        self.onUpdate = onUpdate
    }

    private var columnCount: Int {
        max(1, table.headers.count)
    }

    private var effectiveFilterColumn: Int? {
        guard let filterColumn, table.headers.indices.contains(filterColumn) else {
            return nil
        }
        return filterColumn
    }

    private var trimmedFilterQuery: String {
        filterQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isFiltering: Bool {
        !trimmedFilterQuery.isEmpty
    }

    private var activeEditingRowIndex: Int? {
        if case let .cell(row, _) = focusModel.focusedCell, table.rows.indices.contains(row) {
            return row
        }
        return nil
    }

    private var visibleRowIndices: [Int] {
        if isFiltering {
            var indices = table
                .matchingRowIndices(query: trimmedFilterQuery, column: effectiveFilterColumn)
                .filter { table.rows.indices.contains($0) }
            if let activeRow = activeEditingRowIndex, !indices.contains(activeRow) {
                let insertPos = indices.firstIndex { $0 > activeRow } ?? indices.endIndex
                indices.insert(activeRow, at: insertPos)
            }
            return indices
        }
        return Array(table.rows.indices)
    }

    private var cellFontSize: CGFloat {
        max(11.5, min(16, CGFloat(bodyFontSize) - 1.5))
    }

    private var headerFontSize: CGFloat {
        max(11, cellFontSize - 0.5)
    }

    private var totalDividerWidth: CGFloat {
        CGFloat(columnCount)
    }

    private var minTableWidth: CGFloat {
        CGFloat(columnCount) * Self.minColumnWidth + Self.rowActionColumnWidth + totalDividerWidth
    }

    private var resolvedTableWidth: CGFloat {
        max(availableWidth, minTableWidth)
    }

    private var resolvedColumnWidth: CGFloat {
        max(
            Self.minColumnWidth,
            (resolvedTableWidth - Self.rowActionColumnWidth - totalDividerWidth) / CGFloat(columnCount)
        )
    }

    private var needsHorizontalScroll: Bool {
        minTableWidth > availableWidth + 0.5
    }

    public var body: some View {
        let visibleRows = visibleRowIndices
        let colWidth = resolvedColumnWidth
        let totalWidth = resolvedTableWidth

        VStack(alignment: .leading, spacing: 0) {
            toolbarView(visibleCount: visibleRows.count)

            DotfilesDivider(theme: theme, subtle: false)

            ScrollView(.horizontal, showsIndicators: needsHorizontalScroll) {
                VStack(alignment: .leading, spacing: 0) {
                    headerRow(columnWidth: colWidth, visibleRows: visibleRows)

                    DotfilesDivider(theme: theme, subtle: false)

                    if table.rows.isEmpty {
                        emptyTableState
                    } else if isFiltering && visibleRows.isEmpty {
                        emptyFilterState
                    } else {
                        ForEach(Array(visibleRows.enumerated()), id: \.element) { displayIdx, realRowIndex in
                            if displayIdx > 0 {
                                DotfilesDivider(theme: theme, subtle: true)
                            }
                            dataRow(
                                realRowIndex: realRowIndex,
                                displayIndex: displayIdx,
                                columnWidth: colWidth,
                                visibleRows: visibleRows
                            )
                        }
                    }
                }
                .frame(width: totalWidth, alignment: .leading)
            }
        }
        .background(
            GeometryReader { proxy in
                Color.clear
                    .onAppear {
                        updateAvailableWidth(proxy.size.width)
                    }
                    .onChange(of: proxy.size.width) { _, newWidth in
                        updateAvailableWidth(newWidth)
                    }
            }
        )
        .background(
            RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                .fill(theme.surfaceRaisedColor)
        )
        .clipShape(RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                .strokeBorder(theme.cardBorderColor, lineWidth: 1)
                .allowsHitTesting(false)
        )
        .onChange(of: table.headers.count) { _, newCount in
            if let fc = filterColumn, fc >= newCount {
                filterColumn = nil
            }
            if let indicator = sortIndicator, indicator.column >= newCount {
                sortIndicator = nil
            }
        }
    }

    // MARK: - Toolbar

    private func toolbarView(visibleCount: Int) -> some View {
        let activeFilterCol = effectiveFilterColumn
        let filterPlaceholder: String = {
            if let col = activeFilterCol {
                return "Filter \(columnDisplayName(at: col))…"
            }
            return "Filter rows…"
        }()

        return HStack(spacing: 8) {
            DotfilesSearchContainer(
                text: Binding(
                    get: { filterQuery },
                    set: { filterQuery = $0 }
                ),
                placeholder: filterPlaceholder,
                theme: theme,
                onCancel: {
                    filterQuery = ""
                }
            )
            .frame(minWidth: 110, idealWidth: 170, maxWidth: 220)

            Menu {
                Button {
                    filterColumn = nil
                } label: {
                    if activeFilterCol == nil {
                        Label("All Columns", systemImage: "checkmark")
                    } else {
                        Text("All Columns")
                    }
                }

                if !table.headers.isEmpty {
                    Divider()
                    ForEach(Array(table.headers.indices), id: \.self) { colIndex in
                        Button {
                            filterColumn = colIndex
                        } label: {
                            if activeFilterCol == colIndex {
                                Label(columnDisplayName(at: colIndex), systemImage: "checkmark")
                            } else {
                                Text(columnDisplayName(at: colIndex))
                            }
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(activeFilterCol.map { columnDisplayName(at: $0) } ?? "All columns")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(activeFilterCol != nil ? theme.accentForegroundColor : theme.fgMutedColor)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: 96, alignment: .leading)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8.5, weight: .semibold))
                        .foregroundStyle(theme.fgSubtleColor)
                }
                .padding(.horizontal, 7)
                .frame(height: 24)
                .background(
                    RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                        .fill(activeFilterCol != nil ? theme.accentColor.opacity(0.14) : theme.bg2Color.opacity(0.45))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                        .strokeBorder(
                            activeFilterCol != nil ? theme.accentColor.opacity(0.40) : theme.cardBorderColor,
                            lineWidth: 1
                        )
                )
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize(horizontal: true, vertical: false)
            .help("Choose which column to filter")
            .accessibilityLabel("Filter column scope")

            if isFiltering || activeFilterCol != nil {
                Button("Clear") {
                    clearFilter()
                }
                .buttonStyle(SuiteButtonStyle(.ghost, size: .compact, theme: theme))
                .fixedSize(horizontal: true, vertical: false)
                .accessibilityLabel("Clear table filter")
            }

            if isFiltering {
                Text("\(visibleCount) of \(table.rows.count)")
                    .font(.system(size: 11, weight: .medium).monospacedDigit())
                    .foregroundStyle(visibleCount == 0 ? theme.statusForegroundColor(for: .orange) : theme.fgMutedColor)
                    .fixedSize(horizontal: true, vertical: false)
            } else {
                Text("\(table.rows.count) \(table.rows.count == 1 ? "row" : "rows")")
                    .font(.system(size: 11, weight: .regular).monospacedDigit())
                    .foregroundStyle(theme.fgSubtleColor)
                    .fixedSize(horizontal: true, vertical: false)
            }

            Spacer(minLength: 8)

            HStack(spacing: 4) {
                Button {
                    addRow()
                } label: {
                    Label("Row", systemImage: "plus")
                }
                .buttonStyle(SuiteButtonStyle(.ghost, size: .compact, theme: theme))
                .fixedSize(horizontal: true, vertical: false)
                .help("Add row")
                .accessibilityLabel("Add row")

                Button {
                    addColumn()
                } label: {
                    Label("Column", systemImage: "plus")
                }
                .buttonStyle(SuiteButtonStyle(.ghost, size: .compact, theme: theme))
                .fixedSize(horizontal: true, vertical: false)
                .help("Add column")
                .accessibilityLabel("Add column")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(theme.bgDimColor.opacity(theme.isDark ? 0.36 : 0.48))
    }

    // MARK: - Header Row

    private func headerRow(columnWidth: CGFloat, visibleRows: [Int]) -> some View {
        HStack(spacing: 0) {
            ForEach(Array(table.headers.indices), id: \.self) { colIndex in
                if colIndex > 0 {
                    DotfilesDivider(theme: theme, axis: .vertical, subtle: true)
                }
                headerCell(
                    colIndex: colIndex,
                    columnWidth: columnWidth,
                    visibleRows: visibleRows
                )
            }

            DotfilesDivider(theme: theme, axis: .vertical, subtle: true)

            Color.clear
                .frame(width: Self.rowActionColumnWidth, height: DotfilesDesignTokens.tableHeaderHeight + 4)
        }
        .background(theme.cardTableHeaderBgColor)
    }

    private func headerCell(colIndex: Int, columnWidth: CGFloat, visibleRows: [Int]) -> some View {
        let coord = TableCellCoord.header(column: colIndex)
        let isCellFocused = focusModel.focusedCell == coord
        let headerText = table.headers.indices.contains(colIndex) ? table.headers[colIndex] : ""
        let activeSort = (sortIndicator?.column == colIndex) ? sortIndicator : nil

        return HStack(spacing: 4) {
            NotesTableCellField(
                text: headerText,
                placeholder: "Column \(colIndex + 1)",
                font: NSFont.systemFont(ofSize: headerFontSize, weight: .semibold),
                textColor: theme.nsFgOnBg2Color,
                placeholderColor: theme.nsFgSubtleColor,
                accessibilityLabel: "Column \(colIndex + 1) header",
                isFocusedTarget: isCellFocused,
                focusRequestToken: focusModel.focusRequestToken,
                onTextChange: { newValue in
                    updateHeader(at: colIndex, value: newValue)
                },
                onFocusChange: { focused in
                    if focused {
                        focusModel.focusedCell = coord
                    } else if focusModel.focusedCell == coord {
                        focusModel.focusedCell = nil
                    }
                },
                onTab: { reverse in
                    moveFocusByTab(from: coord, reverse: reverse, visibleRows: visibleRows)
                },
                onReturn: {
                    moveFocusByReturn(from: coord, visibleRows: visibleRows)
                }
            )
            .frame(maxWidth: .infinity, minHeight: 18)

            Menu {
                Button {
                    sortColumn(at: colIndex, ascending: true)
                } label: {
                    Label("Sort Ascending", systemImage: "arrow.up")
                }

                Button {
                    sortColumn(at: colIndex, ascending: false)
                } label: {
                    Label("Sort Descending", systemImage: "arrow.down")
                }

                Divider()

                if effectiveFilterColumn == colIndex {
                    Button {
                        filterColumn = nil
                    } label: {
                        Label("Filter All Columns", systemImage: "line.3.horizontal.decrease.circle")
                    }
                } else {
                    Button {
                        filterColumn = colIndex
                    } label: {
                        Label("Filter This Column", systemImage: "line.3.horizontal.decrease.circle")
                    }
                }

                Divider()

                Button(role: .destructive) {
                    removeColumn(at: colIndex)
                } label: {
                    Label("Delete Column", systemImage: "trash")
                }
                .disabled(table.headers.count <= 1)
            } label: {
                Image(systemName: activeSort.map { $0.ascending ? "arrow.up" : "arrow.down" } ?? "chevron.down")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(activeSort != nil ? theme.accentForegroundColor : theme.fgSubtleColor)
                    .frame(width: 18, height: 18)
                    .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 18)
            .help("Column options for \(columnDisplayName(at: colIndex))")
            .accessibilityLabel("Column \(colIndex + 1) menu")
        }
        .padding(.leading, 9)
        .padding(.trailing, 5)
        .padding(.vertical, 5)
        .frame(minHeight: DotfilesDesignTokens.tableHeaderHeight + 4)
        .frame(width: columnWidth, alignment: .leading)
        .overlay(
            Rectangle()
                .strokeBorder(isCellFocused ? theme.accentColor : Color.clear, lineWidth: 1.5)
                .allowsHitTesting(false)
        )
    }

    // MARK: - Data Row

    private func dataRow(
        realRowIndex: Int,
        displayIndex: Int,
        columnWidth: CGFloat,
        visibleRows: [Int]
    ) -> some View {
        NotesTableDataRowView(
            table: table,
            realRowIndex: realRowIndex,
            displayIndex: displayIndex,
            columnWidth: columnWidth,
            actionColumnWidth: Self.rowActionColumnWidth,
            cellFontSize: cellFontSize,
            theme: theme,
            focusModel: focusModel,
            onOpenWikiLink: onOpenWikiLink,
            onCellChange: { colIndex, newValue in
                updateCell(realRow: realRowIndex, column: colIndex, value: newValue)
            },
            onTab: { colIndex, reverse in
                moveFocusByTab(
                    from: .cell(row: realRowIndex, column: colIndex),
                    reverse: reverse,
                    visibleRows: visibleRows
                )
            },
            onReturn: { colIndex in
                moveFocusByReturn(
                    from: .cell(row: realRowIndex, column: colIndex),
                    visibleRows: visibleRows
                )
            },
            onDeleteRow: {
                removeRow(at: realRowIndex)
            }
        )
    }

    // MARK: - Empty States

    private var emptyTableState: some View {
        HStack(spacing: 10) {
            Text("No rows yet")
                .font(.system(size: cellFontSize - 0.5))
                .foregroundStyle(theme.fgMutedColor)

            Button {
                addRow()
            } label: {
                Label("Add Row", systemImage: "plus")
            }
            .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))

            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 12)
    }

    private var emptyFilterState: some View {
        let message: String = {
            if let col = effectiveFilterColumn {
                return "No rows match “\(trimmedFilterQuery)” in \(columnDisplayName(at: col))"
            }
            return "No rows match “\(trimmedFilterQuery)”"
        }()

        return HStack(spacing: 10) {
            Image(systemName: "line.3.horizontal.decrease.circle")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(theme.fgSubtleColor)
                .accessibilityHidden(true)

            Text(message)
                .font(.system(size: cellFontSize - 0.5))
                .foregroundStyle(theme.fgMutedColor)
                .lineLimit(1)
                .truncationMode(.tail)

            Button("Clear Filter") {
                clearFilter()
            }
            .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
            .fixedSize(horizontal: true, vertical: false)

            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 12)
    }

    // MARK: - Mutations (Instant Propagation, Guarded Indices)

    private func updateHeader(at colIndex: Int, value: String) {
        guard table.headers.indices.contains(colIndex) else { return }
        guard table.headers[colIndex] != value else { return }
        var updated = table
        updated.headers[colIndex] = value
        onUpdate(updated, "table-\(blockID.uuidString)-h-\(colIndex)")
    }

    private func updateCell(realRow: Int, column: Int, value: String) {
        guard table.rows.indices.contains(realRow),
              table.rows[realRow].indices.contains(column) else { return }
        let coord = TableCellCoord.cell(row: realRow, column: column)
        if focusModel.focusedCell != coord {
            focusModel.focusedCell = coord
        }
        guard table.rows[realRow][column] != value else { return }
        var updated = table
        updated.rows[realRow][column] = value
        onUpdate(updated, "table-\(blockID.uuidString)-r-\(realRow)-c-\(column)")
    }

    private func addRow() {
        if !filterQuery.isEmpty || filterColumn != nil {
            clearFilter()
        }
        var updated = table
        updated.addRow()
        let newRowIndex = updated.rows.count - 1
        onUpdate(updated, nil)
        if newRowIndex >= 0, !updated.headers.isEmpty {
            focusModel.requestFocus(.cell(row: newRowIndex, column: 0))
        }
    }

    private func removeRow(at realRowIndex: Int) {
        guard table.rows.indices.contains(realRowIndex) else { return }
        resignActiveCellFocus()
        var updated = table
        updated.removeRow(at: realRowIndex)
        onUpdate(updated, nil)
    }

    private func addColumn() {
        var updated = table
        updated.addColumn()
        let newColIndex = updated.headers.count - 1
        onUpdate(updated, nil)
        if newColIndex >= 0 {
            focusModel.requestFocus(.header(column: newColIndex))
        }
    }

    private func removeColumn(at colIndex: Int) {
        guard table.headers.count > 1, table.headers.indices.contains(colIndex) else { return }
        resignActiveCellFocus()

        if let fc = filterColumn {
            if fc == colIndex {
                filterColumn = nil
            } else if fc > colIndex {
                filterColumn = fc - 1
            }
        }
        if let indicator = sortIndicator {
            if indicator.column == colIndex {
                sortIndicator = nil
            } else if indicator.column > colIndex {
                sortIndicator = TableSortIndicator(
                    column: indicator.column - 1,
                    ascending: indicator.ascending
                )
            }
        }

        var updated = table
        updated.removeColumn(at: colIndex)
        onUpdate(updated, nil)
    }

    private func sortColumn(at colIndex: Int, ascending: Bool) {
        guard table.headers.indices.contains(colIndex) else { return }
        resignActiveCellFocus()
        var updated = table
        updated.sort(by: colIndex, ascending: ascending)
        sortIndicator = TableSortIndicator(column: colIndex, ascending: ascending)
        onUpdate(updated, nil)
    }

    private func clearFilter() {
        filterQuery = ""
        filterColumn = nil
    }

    // MARK: - Focus & Keyboard Navigation

    private func moveFocusByTab(
        from coord: TableCellCoord,
        reverse: Bool,
        visibleRows: [Int]
    ) -> Bool {
        let cols = table.headers.count
        guard cols > 0 else { return false }

        var sequence: [TableCellCoord] = []
        sequence.reserveCapacity(cols * (visibleRows.count + 1))
        for col in 0..<cols {
            sequence.append(.header(column: col))
        }
        for realRow in visibleRows {
            for col in 0..<cols {
                sequence.append(.cell(row: realRow, column: col))
            }
        }

        guard let currentIndex = sequence.firstIndex(of: coord) else { return false }
        let targetIndex = reverse ? (currentIndex - 1) : (currentIndex + 1)
        guard sequence.indices.contains(targetIndex) else {
            return false
        }
        focusModel.requestFocus(sequence[targetIndex])
        return true
    }

    private func moveFocusByReturn(from coord: TableCellCoord, visibleRows: [Int]) {
        switch coord {
        case let .header(col):
            if let firstRow = visibleRows.first {
                focusModel.requestFocus(.cell(row: firstRow, column: col))
            } else {
                resignActiveCellFocus()
            }
        case let .cell(row, col):
            if let pos = visibleRows.firstIndex(of: row), pos + 1 < visibleRows.count {
                focusModel.requestFocus(.cell(row: visibleRows[pos + 1], column: col))
            } else {
                resignActiveCellFocus()
            }
        }
    }

    private func resignActiveCellFocus() {
        focusModel.focusedCell = nil
        if let window = NSApp.keyWindow {
            let responder = window.firstResponder
            let fieldEditorDelegate: AnyObject? = (responder as? NSTextView)?.delegate
            let isTableCell = (responder is NotesTableCellNSTextField)
                || (fieldEditorDelegate is NotesTableCellNSTextField)
            if isTableCell {
                window.makeFirstResponder(nil)
            }
        }
    }

    private func updateAvailableWidth(_ width: CGFloat) {
        let clamped = max(240, width)
        if abs(clamped - availableWidth) > 0.5 {
            availableWidth = clamped
        }
    }

    private func columnDisplayName(at index: Int) -> String {
        guard table.headers.indices.contains(index) else {
            return "Column \(index + 1)"
        }
        let trimmed = table.headers[index].trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "Column \(index + 1)" : trimmed
    }
}

// MARK: - Supporting State Types

private struct TableSortIndicator: Equatable {
    let column: Int
    let ascending: Bool
}

private enum TableCellCoord: Equatable, Hashable {
    case header(column: Int)
    case cell(row: Int, column: Int)
}

@MainActor
private final class NotesTableFocusModel: ObservableObject {
    @Published var focusedCell: TableCellCoord? = nil
    @Published var focusRequestToken: UInt64 = 0

    func requestFocus(_ coord: TableCellCoord) {
        focusedCell = coord
        focusRequestToken &+= 1
    }
}

// MARK: - Data Row Subview (Isolated Hover State)

private struct NotesTableDataRowView: View {
    let table: NotesTable
    let realRowIndex: Int
    let displayIndex: Int
    let columnWidth: CGFloat
    let actionColumnWidth: CGFloat
    let cellFontSize: CGFloat
    let theme: NotesThemePalette
    @ObservedObject var focusModel: NotesTableFocusModel
    let onOpenWikiLink: ((String) -> Void)?
    let onCellChange: (Int, String) -> Void
    let onTab: (Int, Bool) -> Bool
    let onReturn: (Int) -> Void
    let onDeleteRow: () -> Void

    @StateObject private var hoverModel = DotfilesHoverModel()

    private var isRowFocused: Bool {
        if case let .cell(row, _) = focusModel.focusedCell {
            return row == realRowIndex
        }
        return false
    }

    private var rowBackground: Color {
        if hoverModel.isHovered {
            return theme.cardRowHoverColor.opacity(0.65)
        }
        if displayIndex.isMultiple(of: 2) {
            return Color.clear
        }
        return theme.bg2Color.opacity(theme.isDark ? 0.22 : 0.20)
    }

    var body: some View {
        let rowValues = table.rows.indices.contains(realRowIndex) ? table.rows[realRowIndex] : []

        HStack(spacing: 0) {
            ForEach(Array(table.headers.indices), id: \.self) { colIndex in
                if colIndex > 0 {
                    DotfilesDivider(theme: theme, axis: .vertical, subtle: true)
                }
                let coord = TableCellCoord.cell(row: realRowIndex, column: colIndex)
                let isCellFocused = focusModel.focusedCell == coord
                let cellText = rowValues.indices.contains(colIndex) ? rowValues[colIndex] : ""
                let badgeKind = !isCellFocused ? NotesTable.statusBadgeKind(for: cellText) : nil
                let showRichDisplay = !isCellFocused && badgeKind == nil && NotesTable.hasRichInlineContent(in: cellText)

                Group {
                    if let badgeKind {
                        statusBadgeCell(text: cellText.trimmingCharacters(in: .whitespacesAndNewlines), kind: badgeKind)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                focusModel.requestFocus(coord)
                            }
                    } else if showRichDisplay {
                        richDisplayCell(text: cellText)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                focusModel.requestFocus(coord)
                            }
                    } else {
                        NotesTableCellField(
                            text: cellText,
                            placeholder: "",
                            font: NSFont.systemFont(ofSize: cellFontSize, weight: .regular),
                            textColor: theme.nsFgOnBg1Color,
                            placeholderColor: theme.nsFgSubtleColor,
                            accessibilityLabel: "Row \(realRowIndex + 1), Column \(colIndex + 1)",
                            isFocusedTarget: isCellFocused,
                            focusRequestToken: focusModel.focusRequestToken,
                            onTextChange: { newValue in
                                onCellChange(colIndex, newValue)
                            },
                            onFocusChange: { focused in
                                if focused {
                                    focusModel.focusedCell = coord
                                } else if focusModel.focusedCell == coord {
                                    focusModel.focusedCell = nil
                                }
                            },
                            onTab: { reverse in
                                onTab(colIndex, reverse)
                            },
                            onReturn: {
                                onReturn(colIndex)
                            }
                        )
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .frame(minHeight: 28)
                .frame(width: columnWidth, alignment: .leading)
                .overlay(
                    Rectangle()
                        .strokeBorder(isCellFocused ? theme.accentColor : Color.clear, lineWidth: 1.5)
                        .allowsHitTesting(false)
                )
            }

            DotfilesDivider(theme: theme, axis: .vertical, subtle: true)

            DotfilesIconButton(
                systemName: "trash",
                tooltip: "Delete row",
                accessibilityLabel: "Delete row \(realRowIndex + 1)",
                isDestructive: true,
                size: .inline,
                iconSize: 10.5,
                surface: .bg1,
                theme: theme,
                action: onDeleteRow
            )
            .opacity((hoverModel.isHovered || isRowFocused) ? 1.0 : 0.0)
            .frame(minHeight: 28)
            .frame(width: actionColumnWidth)
        }
        .background(rowBackground)
        .onHover { hovering in
            hoverModel.isHovered = hovering
        }
    }

    @ViewBuilder
    private func statusBadgeCell(text: String, kind: NotesTableStatusBadgeKind) -> some View {
        let semantic: DotfilesSemanticColor = switch kind {
        case .done: .green
        case .inProgress: .aqua
        case .planned: .purple
        case .blocked: .red
        case .warning: .orange
        case .neutral: .neutral
        }
        let accent = semantic == .neutral ? theme.fgMutedColor : theme.statusForegroundColor(for: semantic)
        HStack(spacing: 5) {
            Circle()
                .fill(accent)
                .frame(width: 5.5, height: 5.5)
            Text(text)
                .font(.system(size: max(10.5, cellFontSize - 1), weight: .semibold))
                .foregroundStyle(accent)
                .lineLimit(1)
                .truncationMode(.tail)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 2.5)
        .background(
            Capsule(style: .continuous)
                .fill(accent.opacity(theme.isDark ? 0.16 : 0.12))
        )
        .overlay(
            Capsule(style: .continuous)
                .strokeBorder(accent.opacity(0.32), lineWidth: 0.75)
        )
    }

    @ViewBuilder
    private func richDisplayCell(text: String) -> some View {
        let spans = MarkdownBlockCodec.parseInline(text)
        let attr = PageEditorPrefixHelper.attributedString(
            from: spans,
            fontSize: cellFontSize,
            weight: .regular,
            theme: theme
        )
        Text(attr)
            .lineLimit(2)
            .truncationMode(.tail)
            .environment(\.openURL, OpenURLAction { url in
                if let wikiTitle = NotesWikiLinkHelper.wikiTitle(from: url) {
                    onOpenWikiLink?(wikiTitle)
                    return .handled
                }
                NSWorkspace.shared.open(url)
                return .handled
            })
    }
}

// MARK: - Native AppKit Single-Line Cell Field

private final class NotesTableCellNSTextField: NSTextField {
    var onFocusChange: ((Bool) -> Void)?

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted {
            onFocusChange?(true)
        }
        return accepted
    }
}

private struct NotesTableCellField: NSViewRepresentable {
    let text: String
    let placeholder: String
    let font: NSFont
    let textColor: NSColor
    let placeholderColor: NSColor
    let accessibilityLabel: String
    let isFocusedTarget: Bool
    let focusRequestToken: UInt64
    let onTextChange: (String) -> Void
    let onFocusChange: (Bool) -> Void
    let onTab: (_ reverse: Bool) -> Bool
    let onReturn: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(parent: self)
    }

    func makeNSView(context: Context) -> NotesTableCellNSTextField {
        let field = NotesTableCellNSTextField()
        field.isBordered = false
        field.isBezeled = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.usesSingleLineMode = true
        field.lineBreakMode = .byTruncatingTail
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        field.setContentHuggingPriority(.defaultHigh, for: .vertical)
        field.font = font
        field.textColor = textColor
        field.placeholderAttributedString = placeholderAttributedString()
        field.stringValue = text
        field.setAccessibilityLabel(accessibilityLabel)
        field.delegate = context.coordinator
        field.onFocusChange = { [weak coordinator = context.coordinator] focused in
            coordinator?.handleFocusChange(focused)
        }
        context.coordinator.lastReceivedModelText = text
        context.coordinator.lastPlaceholder = placeholder
        context.coordinator.lastFont = font
        context.coordinator.lastPlaceholderColor = placeholderColor
        return field
    }

    func updateNSView(_ nsView: NotesTableCellNSTextField, context: Context) {
        let coordinator = context.coordinator
        coordinator.parent = self

        if nsView.font != font {
            nsView.font = font
        }
        if nsView.textColor != textColor {
            nsView.textColor = textColor
        }
        if coordinator.lastPlaceholder != placeholder
            || coordinator.lastFont != font
            || coordinator.lastPlaceholderColor != placeholderColor
        {
            nsView.placeholderAttributedString = placeholderAttributedString()
            coordinator.lastPlaceholder = placeholder
            coordinator.lastFont = font
            coordinator.lastPlaceholderColor = placeholderColor
        }
        if nsView.accessibilityLabel() != accessibilityLabel {
            nsView.setAccessibilityLabel(accessibilityLabel)
        }

        let activeEditor = nsView.currentEditor() as? NSTextView
        let isActivelyEditing = coordinator.isEditing || activeEditor != nil
        let previousModelText = coordinator.lastReceivedModelText
        coordinator.lastReceivedModelText = text

        let currentDisplayText = activeEditor?.string ?? nsView.stringValue
        if currentDisplayText != text {
            let shouldPreserveActiveEditor: Bool
            if isActivelyEditing {
                if activeEditor?.hasMarkedText() == true {
                    shouldPreserveActiveEditor = true
                } else if coordinator.hasPendingLocalEcho {
                    shouldPreserveActiveEditor = true
                } else if text == previousModelText {
                    shouldPreserveActiveEditor = true
                } else if Self.isNormalizedEquivalent(live: currentDisplayText, incoming: text) {
                    shouldPreserveActiveEditor = true
                } else {
                    shouldPreserveActiveEditor = false
                }
            } else {
                shouldPreserveActiveEditor = false
            }

            if !shouldPreserveActiveEditor {
                coordinator.isUpdatingFromSwiftUI = true
                nsView.stringValue = text
                if let editor = activeEditor, editor.string != text {
                    editor.string = text
                }
                coordinator.isUpdatingFromSwiftUI = false
            }
        }
        coordinator.hasPendingLocalEcho = false

        if isFocusedTarget && coordinator.lastHandledFocusToken != focusRequestToken {
            coordinator.lastHandledFocusToken = focusRequestToken
            Task { @MainActor [weak nsView] in
                guard let nsView, let window = nsView.window else { return }
                if window.firstResponder !== nsView && window.firstResponder !== nsView.currentEditor() {
                    window.makeFirstResponder(nsView)
                }
                nsView.currentEditor()?.selectAll(nil)
            }
        }
    }

    private static func isNormalizedEquivalent(live: String, incoming: String) -> Bool {
        live.trimmingCharacters(in: .whitespacesAndNewlines)
            == incoming.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func placeholderAttributedString() -> NSAttributedString? {
        guard !placeholder.isEmpty else { return nil }
        return NSAttributedString(
            string: placeholder,
            attributes: [
                .foregroundColor: placeholderColor,
                .font: font
            ]
        )
    }

    @MainActor
    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: NotesTableCellField
        var isUpdatingFromSwiftUI: Bool = false
        var isEditing: Bool = false
        var hasPendingLocalEcho: Bool = false
        var lastReceivedModelText: String = ""
        var lastEmittedText: String? = nil
        var lastHandledFocusToken: UInt64 = 0
        var lastPlaceholder: String = ""
        var lastFont: NSFont? = nil
        var lastPlaceholderColor: NSColor? = nil

        init(parent: NotesTableCellField) {
            self.parent = parent
        }

        func handleFocusChange(_ focused: Bool) {
            if focused {
                isEditing = true
                lastHandledFocusToken = parent.focusRequestToken
            } else {
                isEditing = false
            }
            Task { @MainActor [weak self] in
                self?.parent.onFocusChange(focused)
            }
        }

        func controlTextDidBeginEditing(_ obj: Notification) {
            handleFocusChange(true)
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            isEditing = false
            hasPendingLocalEcho = false
            if let field = obj.object as? NSTextField {
                let currentValue = field.stringValue
                if currentValue != lastEmittedText && currentValue != parent.text {
                    lastEmittedText = currentValue
                    parent.onTextChange(currentValue)
                } else if currentValue != parent.text {
                    isUpdatingFromSwiftUI = true
                    field.stringValue = parent.text
                    isUpdatingFromSwiftUI = false
                }
            }
            lastEmittedText = nil
            handleFocusChange(false)
        }

        func controlTextDidChange(_ obj: Notification) {
            guard !isUpdatingFromSwiftUI, let field = obj.object as? NSTextField else { return }
            if let editor = field.currentEditor() as? NSTextView, editor.hasMarkedText() {
                return
            }
            let currentValue = field.stringValue
            lastEmittedText = currentValue
            hasPendingLocalEcho = true
            parent.onTextChange(currentValue)
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.insertTab(_:)) {
                return parent.onTab(false)
            }
            if commandSelector == #selector(NSResponder.insertBacktab(_:)) {
                return parent.onTab(true)
            }
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                parent.onReturn()
                return true
            }
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                control.window?.makeFirstResponder(nil)
                return true
            }
            return false
        }
    }
}
