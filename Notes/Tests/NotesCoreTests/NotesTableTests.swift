import Foundation
import Testing
@testable import NotesCore

@MainActor
@Suite("NotesTable")
struct NotesTableTests {
    @Test("Starter table has 3 columns and 3 blank rows and round-trips as one block in MarkdownBlockCodec")
    func testStarterTableRoundTripInCodec() {
        let starter = NotesTable.starter()
        #expect(starter.headers.count == 3)
        #expect(starter.rows.count == 3)
        #expect(starter.rows.allSatisfy { $0 == ["", "", ""] })

        let md = starter.markdown()
        let doc = MarkdownBlockCodec.parse(md, pageTitle: "Tables")
        #expect(doc.blocks.count == 1)
        guard case let .rawMarkdown(raw) = doc.blocks[0].kind else {
            Issue.record("Expected starter table to parse as a single .rawMarkdown block")
            return
        }

        let reparsed = NotesTable.parse(raw)
        #expect(reparsed == starter)

        let serialized = MarkdownBlockCodec.serialize(doc)
        let reloaded = MarkdownBlockCodec.parse(serialized, pageTitle: "Tables")
        #expect(reloaded.blocks.count == 1)
        #expect(reloaded.blocks[0].kind == .rawMarkdown(raw))
    }

    @Test("Parses alignments, escaped pipes and backslashes, empty cells, and Unicode losslessly")
    func testParsingEscapesAlignmentsAndUnicode() {
        let md = """
        | Item | Formula | Notes | Price |
        | :--- | :---: | --- | ---: |
        | Café \\| Tea | a \\\\ b |  | $12.50 |
        | 東京 🚀 | c \\\\\\| d | naïve | €9.00 |
        """

        guard let table = NotesTable.parse(md) else {
            Issue.record("Expected valid GFM table to parse")
            return
        }

        #expect(table.headers == ["Item", "Formula", "Notes", "Price"])
        #expect(table.alignments == [.left, .center, .none, .right])
        #expect(table.rows.count == 2)
        #expect(table.rows[0] == ["Café | Tea", "a \\ b", "", "$12.50"])
        #expect(table.rows[1] == ["東京 🚀", "c \\| d", "naïve", "€9.00"])

        let out = table.markdown()
        #expect(out.contains("| :--- | :---: | --- | ---: |"))
        #expect(NotesTable.parse(out) == table)

        // Trailing backslash before unescaped pipe delimiter
        let trailingSlash = "| A | B |\n| --- | --- |\n| end \\\\| next |"
        let parsedSlash = NotesTable.parse(trailingSlash)
        #expect(parsedSlash?.rows == [["end \\", "next"]])
        if let parsedSlash {
            #expect(NotesTable.parse(parsedSlash.markdown()) == parsedSlash)
        }
    }

    @Test("Rejects non-rectangular, non-table, and unrelated raw markdown")
    func testRejectsMalformedAndUnrelatedMarkup() {
        // Ragged body row
        let ragged = """
        | A | B |
        | --- | --- |
        | 1 | 2 | 3 |
        """
        #expect(NotesTable.parse(ragged) == nil)

        // Mismatched separator column count
        let badSepCount = """
        | A | B |
        | --- |
        | 1 | 2 |
        """
        #expect(NotesTable.parse(badSepCount) == nil)

        // Invalid separator cell
        let badSepCell = """
        | A | B |
        | --- | : |
        | 1 | 2 |
        """
        #expect(NotesTable.parse(badSepCell) == nil)

        // Internal blank line
        let splitBlocks = """
        | A | B |
        | --- | --- |

        | 1 | 2 |
        """
        #expect(NotesTable.parse(splitBlocks) == nil)

        // Unrelated raw HTML, footnote, setext heading
        #expect(NotesTable.parse("<div>raw</div>") == nil)
        #expect(NotesTable.parse("[^1]: footnote") == nil)
        #expect(NotesTable.parse("Title\n---") == nil)

        // Codec does not misclassify invalid separator line as a table
        let nonTableDoc = MarkdownBlockCodec.parse("foo | bar\n| --- | : |", pageTitle: "Note")
        #expect(nonTableDoc.blocks.count == 1)
        if case .rawMarkdown = nonTableDoc.blocks[0].kind {
            Issue.record("Invalid separator line should not be consumed as a rawMarkdown table")
        }
    }

    @Test("Column and row edits preserve alignments and rectangularity")
    func testColumnAndRowMutationsPreserveAlignment() {
        var table = NotesTable(
            headers: ["Name", "Count", "Status"],
            rows: [["Alpha", "1", "Open"], ["Beta", "2", "Done"]],
            alignments: [.left, .right, .center]
        )

        table.addColumn()
        #expect(table.headers == ["Name", "Count", "Status", "Column 4"])
        #expect(table.alignments == [.left, .right, .center, .none])
        #expect(table.rows == [["Alpha", "1", "Open", ""], ["Beta", "2", "Done", ""]])

        table.removeColumn(at: 1)
        #expect(table.headers == ["Name", "Status", "Column 4"])
        #expect(table.alignments == [.left, .center, .none])
        #expect(table.rows == [["Alpha", "Open", ""], ["Beta", "Done", ""]])

        table.addRow()
        #expect(table.rows.count == 3)
        #expect(table.rows[2] == ["", "", ""])

        table.removeRow(at: 0)
        #expect(table.rows == [["Beta", "Done", ""], ["", "", ""]])

        // Removing down to 1 column refuses to delete the last column
        table.removeColumn(at: 0)
        table.removeColumn(at: 0)
        #expect(table.headers.count == 1)
        table.removeColumn(at: 0)
        #expect(table.headers.count == 1)

        #expect(NotesTable.parse(table.markdown()) == table)
    }

    @Test("Stable ascending and descending sort handles numbers, strings, ties, and keeps blanks last")
    func testStableSortNumbersStringsAndBlanksLast() {
        var table = NotesTable(
            headers: ["Name", "Score", "Tag"],
            rows: [
                ["First10", "10", "b"],
                ["Empty1", "", "a"],
                ["Neg", "-5", "c"],
                ["Big", "1,200.5", "d"],
                ["Currency", "$2", "e"],
                ["Second10", "10.0", "f"],
                ["TextVal", "TBD", "g"],
                ["Empty2", "   ", "h"]
            ]
        )

        // Ascending by Score: -5, $2, 10 (First10), 10.0 (Second10), 1,200.5, TBD, then blanks in original order
        table.sort(by: 1, ascending: true)
        #expect(table.rows.map { $0[0] } == [
            "Neg", "Currency", "First10", "Second10", "Big", "TextVal", "Empty1", "Empty2"
        ])

        // Descending by Score: TBD, 1,200.5, 10 (First10), 10.0 (Second10), $2, -5, then blanks still last in original order
        table.sort(by: 1, ascending: false)
        #expect(table.rows.map { $0[0] } == [
            "TextVal", "Big", "First10", "Second10", "Currency", "Neg", "Empty1", "Empty2"
        ])

        // Case- and diacritic-insensitive text sort
        var textTable = NotesTable(
            headers: ["Word"],
            rows: [["éclair"], ["Banana"], ["apple"], [""], ["Élan"]]
        )
        textTable.sort(by: 0, ascending: true)
        #expect(textTable.rows.map { $0[0] } == ["apple", "Banana", "éclair", "Élan", ""])
    }

    @Test("Filtering is non-destructive, case/diacritic-insensitive, and supports single-column or all-column queries")
    func testFilteringSingleAndAllColumns() {
        let table = NotesTable(
            headers: ["City", "Note"],
            rows: [
                ["São Paulo", "Café meeting"],
                ["Zürich", "Quarterly review"],
                ["Tokyo", "Naïve benchmark"],
                ["San Jose", "São Paulo follow-up"]
            ]
        )

        // Empty or whitespace query matches all rows
        #expect(table.matchingRowIndices(query: "", column: nil) == [0, 1, 2, 3])
        #expect(table.matchingRowIndices(query: "   ", column: 0) == [0, 1, 2, 3])

        // All-column diacritic + case-insensitive partial match
        #expect(table.matchingRowIndices(query: "sao", column: nil) == [0, 3])
        #expect(table.matchingRowIndices(query: "NAIVE", column: nil) == [2])
        #expect(table.matchingRowIndices(query: "cafe", column: nil) == [0])

        // Single-column match
        #expect(table.matchingRowIndices(query: "sao", column: 0) == [0])
        #expect(table.matchingRowIndices(query: "sao", column: 1) == [3])
        #expect(table.matchingRowIndices(query: "zurich", column: 0) == [1])
        #expect(table.matchingRowIndices(query: "zurich", column: 1) == [])

        // Out-of-bounds column returns empty
        #expect(table.matchingRowIndices(query: "a", column: 5) == [])
        // Original table rows are untouched
        #expect(table.rows.count == 4)
    }

    @Test("Table editing and sorting integrate cleanly with PageUndoStack as undoable saves")
    func testEditingSortingAndUndoWithPageUndoStack() {
        let blockID = UUID()
        let initialTable = NotesTable(
            headers: ["Task", "Priority"],
            rows: [
                ["Write docs", "2"],
                ["Fix crash", "1"],
                ["Polish UI", "3"]
            ]
        )
        let d0 = MarkdownDocument(
            title: "Sprint",
            blocks: [MarkdownBlock(id: blockID, kind: .rawMarkdown(initialTable.markdown()))]
        )
        let stack = PageUndoStack(initial: d0)

        // Edit a cell
        var editedTable = initialTable
        editedTable.rows[0][0] = "Write API docs"
        let d1 = MarkdownDocument(
            title: "Sprint",
            blocks: [MarkdownBlock(id: blockID, kind: .rawMarkdown(editedTable.markdown()))]
        )
        stack.record(d1, coalesceKey: "table-cell-\(blockID.uuidString)")

        // Sort entire table as one undoable save (nil coalesceKey)
        var sortedTable = editedTable
        sortedTable.sort(by: 1, ascending: true)
        let d2 = MarkdownDocument(
            title: "Sprint",
            blocks: [MarkdownBlock(id: blockID, kind: .rawMarkdown(sortedTable.markdown()))]
        )
        stack.record(d2, coalesceKey: nil)

        // Undo reverts the sort in one step
        guard let afterUndoSort = stack.undo(current: d2),
              case let .rawMarkdown(rawAfterUndoSort) = afterUndoSort.blocks[0].kind else {
            Issue.record("Expected undo to restore pre-sort document")
            return
        }
        #expect(NotesTable.parse(rawAfterUndoSort) == editedTable)

        // Second undo reverts the cell edit
        guard let afterUndoEdit = stack.undo(current: afterUndoSort),
              case let .rawMarkdown(rawAfterUndoEdit) = afterUndoEdit.blocks[0].kind else {
            Issue.record("Expected second undo to restore initial document")
            return
        }
        #expect(NotesTable.parse(rawAfterUndoEdit) == initialTable)

        // Redo restores edit, then sort
        guard let afterRedoEdit = stack.redo(current: afterUndoEdit),
              let afterRedoSort = stack.redo(current: afterRedoEdit),
              case let .rawMarkdown(rawAfterRedoSort) = afterRedoSort.blocks[0].kind else {
            Issue.record("Expected redo to restore sorted document")
            return
        }
        #expect(NotesTable.parse(rawAfterRedoSort) == sortedTable)
    }

    @Test("Status badge classification detects curated status tokens and ignores prose")
    func testStatusBadgeClassification() {
        #expect(NotesTable.statusBadgeKind(for: "Done") == .done)
        #expect(NotesTable.statusBadgeKind(for: "completed") == .done)
        #expect(NotesTable.statusBadgeKind(for: "Passed") == .done)
        #expect(NotesTable.statusBadgeKind(for: "In Progress") == .inProgress)
        #expect(NotesTable.statusBadgeKind(for: "Growing strongly") == .inProgress)
        #expect(NotesTable.statusBadgeKind(for: "Planned") == .planned)
        #expect(NotesTable.statusBadgeKind(for: "Optional") == .planned)
        #expect(NotesTable.statusBadgeKind(for: "Blocked") == .blocked)
        #expect(NotesTable.statusBadgeKind(for: "Declining fast") == .blocked)
        #expect(NotesTable.statusBadgeKind(for: "Under margin pressure") == .warning)
        #expect(NotesTable.statusBadgeKind(for: "Commoditizing") == .warning)
        #expect(NotesTable.statusBadgeKind(for: "Not Started") == .neutral)
        #expect(NotesTable.statusBadgeKind(for: "Fork Option A") == .neutral)
        #expect(NotesTable.statusBadgeKind(for: "Build reusable Terraform v3 modules") == nil)
        #expect(NotesTable.statusBadgeKind(for: "") == nil)
    }

    @Test("Rich inline cell detection recognizes markdown styles, links, and wiki-links")
    func testRichInlineCellDetection() {
        #expect(NotesTable.hasRichInlineContent(in: "**SAA-C03**") == true)
        #expect(NotesTable.hasRichInlineContent(in: "`terraform plan`") == true)
        #expect(NotesTable.hasRichInlineContent(in: "See [[Roadmap Command Center]]") == true)
        #expect(NotesTable.hasRichInlineContent(in: "[Docs](https://example.com)") == true)
        #expect(NotesTable.hasRichInlineContent(in: "Plain value 150") == false)
        #expect(NotesTable.hasRichInlineContent(in: "") == false)
    }
}
