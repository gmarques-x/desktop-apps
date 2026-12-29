import AppKit
import Foundation
import Testing
@testable import NotesCore
@testable import NotesUI

@MainActor
@Suite("BlockReordering")
struct BlockReorderingTests {
    // MARK: - Pure Reorder Array Mutation

    @Test("reorderedBlocks moves up, down, first, and last while preserving exact UUIDs and content")
    func testReorderedBlocksPreservesIdentityAndOrder() {
        let b0 = MarkdownBlock(kind: .heading(level: 1, [InlineSpan(text: "Title")]))
        let b1 = MarkdownBlock(kind: .paragraph([InlineSpan(text: "Alpha")]))
        let b2 = MarkdownBlock(kind: .checklistItem(indent: 0, checked: true, [InlineSpan(text: "Done")]))
        let b3 = MarkdownBlock(kind: .codeBlock(language: "swift", code: "let x = 1"))
        let blocks = [b0, b1, b2, b3]

        // Move first to last
        let firstToLast = BlockReorderMath.reorderedBlocks(blocks, movingID: b0.id, to: 3)
        #expect(firstToLast?.map(\.id) == [b1.id, b2.id, b3.id, b0.id])
        #expect(firstToLast?.last == b0)

        // Move last to first
        let lastToFirst = BlockReorderMath.reorderedBlocks(blocks, movingID: b3.id, to: 0)
        #expect(lastToFirst?.map(\.id) == [b3.id, b0.id, b1.id, b2.id])
        #expect(lastToFirst?.first == b3)

        // Move middle upward
        let up = BlockReorderMath.reorderedBlocks(blocks, movingID: b2.id, to: 1)
        #expect(up?.map(\.id) == [b0.id, b2.id, b1.id, b3.id])

        // Move middle downward
        let down = BlockReorderMath.reorderedBlocks(blocks, movingID: b1.id, to: 2)
        #expect(down?.map(\.id) == [b0.id, b2.id, b1.id, b3.id])

        // No-op & invalid inputs return nil
        #expect(BlockReorderMath.reorderedBlocks(blocks, movingID: b1.id, to: 1) == nil)
        #expect(BlockReorderMath.reorderedBlocks(blocks, movingID: UUID(), to: 0) == nil)
        #expect(BlockReorderMath.reorderedBlocks(blocks, movingID: b0.id, to: -1) == nil)
        #expect(BlockReorderMath.reorderedBlocks(blocks, movingID: b0.id, to: 4) == nil)
        #expect(BlockReorderMath.reorderedBlocks([b0], movingID: b0.id, to: 0) == nil)
    }

    // MARK: - Variable-Height Midpoint Targeting & Hysteresis

    @Test("Variable-height midpoint targeting handles short-over-tall, tall-over-short, first/last, and hysteresis")
    func testVariableHeightMidpointTargetingAndHysteresis() {
        // Row 0: short paragraph (32pt, 0..<32, mid 16)
        // Row 1: tall image (320pt, 32..<352, mid 192)
        // Row 2: medium code block (140pt, 352..<492, mid 422)
        // Row 3: short heading (48pt, 492..<540, mid 516)
        let frames = [
            BlockRowFrame(id: UUID(), minY: 0, height: 32),
            BlockRowFrame(id: UUID(), minY: 32, height: 320),
            BlockRowFrame(id: UUID(), minY: 352, height: 140),
            BlockRowFrame(id: UUID(), minY: 492, height: 48)
        ]

        // Dragging short row 0 downward: otherFrames = [row1 (mid 192), row2 (mid 422), row3 (mid 516)]
        #expect(BlockReorderMath.targetDestinationIndex(pointerY: -40, frames: frames, sourceIndex: 0) == 0)
        #expect(BlockReorderMath.targetDestinationIndex(pointerY: 191, frames: frames, sourceIndex: 0) == 0)
        #expect(BlockReorderMath.targetDestinationIndex(pointerY: 192, frames: frames, sourceIndex: 0) == 1)
        #expect(BlockReorderMath.targetDestinationIndex(pointerY: 421, frames: frames, sourceIndex: 0) == 1)
        #expect(BlockReorderMath.targetDestinationIndex(pointerY: 422, frames: frames, sourceIndex: 0) == 2)
        #expect(BlockReorderMath.targetDestinationIndex(pointerY: 516, frames: frames, sourceIndex: 0) == 3)
        #expect(BlockReorderMath.targetDestinationIndex(pointerY: 900, frames: frames, sourceIndex: 0) == 3)

        // Hysteresis prevents jitter around row 1's midpoint (192 +/- 4)
        #expect(
            BlockReorderMath.targetDestinationIndex(
                pointerY: 194,
                frames: frames,
                sourceIndex: 0,
                currentTargetIndex: 0,
                hysteresis: 4
            ) == 0
        )
        #expect(
            BlockReorderMath.targetDestinationIndex(
                pointerY: 196,
                frames: frames,
                sourceIndex: 0,
                currentTargetIndex: 0,
                hysteresis: 4
            ) == 1
        )
        #expect(
            BlockReorderMath.targetDestinationIndex(
                pointerY: 190,
                frames: frames,
                sourceIndex: 0,
                currentTargetIndex: 1,
                hysteresis: 4
            ) == 1
        )
        #expect(
            BlockReorderMath.targetDestinationIndex(
                pointerY: 187,
                frames: frames,
                sourceIndex: 0,
                currentTargetIndex: 1,
                hysteresis: 4
            ) == 0
        )

        // Dragging tall row 1 upward/downward: otherFrames = [row0 (mid 16), row2 (mid 422), row3 (mid 516)]
        #expect(BlockReorderMath.targetDestinationIndex(pointerY: 10, frames: frames, sourceIndex: 1) == 0)
        #expect(BlockReorderMath.targetDestinationIndex(pointerY: 100, frames: frames, sourceIndex: 1) == 1)
        #expect(BlockReorderMath.targetDestinationIndex(pointerY: 430, frames: frames, sourceIndex: 1) == 2)
        #expect(BlockReorderMath.targetDestinationIndex(pointerY: 525, frames: frames, sourceIndex: 1) == 3)
    }

    @Test("Neighbor displacement and drop slot open an exact non-overlapping gap for variable heights")
    func testNeighborDisplacementAndDropSlotGeometry() {
        // Row 0: 0..<40 (h 40), Row 1: 40..<160 (h 120), Row 2: 160..<200 (h 40)
        let frames = [
            BlockRowFrame(id: UUID(), minY: 0, height: 40),
            BlockRowFrame(id: UUID(), minY: 40, height: 120),
            BlockRowFrame(id: UUID(), minY: 160, height: 40)
        ]

        // Drag row 0 (h 40) down to index 1 -> row 1 shifts -40 (0..<120), row 2 stays (160..<200), slot is 120..<160
        #expect(BlockReorderMath.neighborDisplacement(forIndex: 0, sourceIndex: 0, targetIndex: 1, draggedHeight: 40) == 0)
        #expect(BlockReorderMath.neighborDisplacement(forIndex: 1, sourceIndex: 0, targetIndex: 1, draggedHeight: 40) == -40)
        #expect(BlockReorderMath.neighborDisplacement(forIndex: 2, sourceIndex: 0, targetIndex: 1, draggedHeight: 40) == 0)
        #expect(BlockReorderMath.dropSlotMinY(frames: frames, sourceIndex: 0, targetIndex: 1, draggedHeight: 40) == 120)

        // Drag tall row 1 (h 120) up to index 0 -> row 0 shifts +120 (120..<160), row 2 stays (160..<200), slot is 0..<120
        #expect(BlockReorderMath.neighborDisplacement(forIndex: 0, sourceIndex: 1, targetIndex: 0, draggedHeight: 120) == 120)
        #expect(BlockReorderMath.neighborDisplacement(forIndex: 2, sourceIndex: 1, targetIndex: 0, draggedHeight: 120) == 0)
        #expect(BlockReorderMath.dropSlotMinY(frames: frames, sourceIndex: 1, targetIndex: 0, draggedHeight: 120) == 0)

        // Drag tall row 1 (h 120) down to index 2 -> row 2 shifts -120 (40..<80), row 0 stays (0..<40), slot is 80..<200
        #expect(BlockReorderMath.neighborDisplacement(forIndex: 0, sourceIndex: 1, targetIndex: 2, draggedHeight: 120) == 0)
        #expect(BlockReorderMath.neighborDisplacement(forIndex: 2, sourceIndex: 1, targetIndex: 2, draggedHeight: 120) == -120)
        #expect(BlockReorderMath.dropSlotMinY(frames: frames, sourceIndex: 1, targetIndex: 2, draggedHeight: 120) == 80)

        // Drag row 2 (h 40) up to index 0 -> rows 0 and 1 shift +40, slot is 0..<40
        #expect(BlockReorderMath.neighborDisplacement(forIndex: 0, sourceIndex: 2, targetIndex: 0, draggedHeight: 40) == 40)
        #expect(BlockReorderMath.neighborDisplacement(forIndex: 1, sourceIndex: 2, targetIndex: 0, draggedHeight: 40) == 40)
        #expect(BlockReorderMath.dropSlotMinY(frames: frames, sourceIndex: 2, targetIndex: 0, draggedHeight: 40) == 0)
    }

    @Test("Edge auto-scroll produces smooth directional deltas at top/bottom edges and zero in the middle")
    func testAutoScrollDelta() {
        let viewportHeight: CGFloat = 600
        #expect(BlockReorderMath.autoScrollDelta(pointerYInViewport: 300, viewportHeight: viewportHeight) == 0)
        #expect(BlockReorderMath.autoScrollDelta(pointerYInViewport: 60, viewportHeight: viewportHeight) == 0)
        #expect(BlockReorderMath.autoScrollDelta(pointerYInViewport: 540, viewportHeight: viewportHeight) == 0)

        let topGentle = BlockReorderMath.autoScrollDelta(pointerYInViewport: 30, viewportHeight: viewportHeight)
        let topStrong = BlockReorderMath.autoScrollDelta(pointerYInViewport: 0, viewportHeight: viewportHeight)
        #expect(topGentle < 0)
        #expect(topStrong < topGentle)

        let bottomGentle = BlockReorderMath.autoScrollDelta(pointerYInViewport: 570, viewportHeight: viewportHeight)
        let bottomStrong = BlockReorderMath.autoScrollDelta(pointerYInViewport: 600, viewportHeight: viewportHeight)
        #expect(bottomGentle > 0)
        #expect(bottomStrong > bottomGentle)
    }

    // MARK: - Controller Integration, Single-Step Undo, Focus & Cancel Guards

    @Test("Valid drag commits once for single-step undo/redo and preserves UUIDs, text, and focus")
    func testControllerCommitSingleStepUndoAndFocusPreservation() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("NotesReorderUndo-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }

        let lib = NotesLibraryStore(rootURL: dir.appendingPathComponent("Notes"))
        let state = NotesStateStore(stateURL: dir.appendingPathComponent("state.json"))
        let ws = NotesWorkspaceStore(library: lib, stateStore: state, enableWatcher: false)

        let book = try lib.createBook(named: "Book")
        let ch = try lib.createChapter(named: "Chapter", in: book.url)
        let page = try lib.createPage(named: "Page", in: ch.url, initialContent: "")
        ws.reloadLibrary()
        ws.selectEntry(page)

        let b0 = MarkdownBlock(kind: .heading(level: 1, [InlineSpan(text: "Heading")]))
        let b1 = MarkdownBlock(kind: .paragraph([InlineSpan(text: "Body text")]))
        let b2 = MarkdownBlock(kind: .checklistItem(indent: 0, checked: false, [InlineSpan(text: "Task")]))
        let b3 = MarkdownBlock(kind: .codeBlock(language: "swift", code: "print(42)"))
        let initialDoc = MarkdownDocument(title: "Page", blocks: [b0, b1, b2, b3])
        ws.updateActiveDocument(initialDoc, coalesceKey: nil)
        ws.saveActivePageImmediately()
        ws.activePageUndoStack?.reset(to: initialDoc)

        let vm = PageEditorViewModel()
        vm.syncPage(url: page.url, title: "Page")
        vm.requestFocus(blockID: b1.id, caret: .offset(4))

        let controller = BlockReorderController()
        controller.onDraggingBlockIDChange = { vm.draggingBlockID = $0 }

        // Screen coordinates: container top at screenY = 800, viewport top at screenY = 800
        let frames = [
            BlockRowFrame(id: b0.id, minY: 0, height: 50),
            BlockRowFrame(id: b1.id, minY: 50, height: 40),
            BlockRowFrame(id: b2.id, minY: 90, height: 120),
            BlockRowFrame(id: b3.id, minY: 210, height: 90)
        ]
        let viewportRect = NSRect(x: 0, y: 200, width: 700, height: 600)
        let row0Rect = NSRect(x: 40, y: 750, width: 620, height: 50)

        let started = controller.beginDrag(
            blockID: b0.id,
            pageURL: page.url,
            blocks: initialDoc.blocks,
            numberedIndex: 1,
            downScreenPoint: NSPoint(x: 50, y: 780),
            overrideFrames: frames,
            overrideViewportRect: viewportRect,
            overrideRowRect: row0Rect,
            installEventMonitors: false
        )
        #expect(started == true)
        #expect(vm.draggingBlockID == b0.id)

        // Drag downward past b1 (mid 70) and b2 (mid 150) -> pointerY = 170 => screenY = 800 - 170 = 630
        controller.updateDrag(
            screenPoint: NSPoint(x: 50, y: 630),
            blocks: initialDoc.blocks,
            overrideFrames: frames,
            overrideContainerTopScreenY: 800,
            overrideViewportTopScreenY: 800
        )
        #expect(controller.activeSession?.targetIndex == 2)
        #expect(controller.displacement(forIndex: 1) == -50)
        #expect(controller.displacement(forIndex: 2) == -50)
        #expect(controller.displacement(forIndex: 3) == 0)

        var commitCount = 0
        let didCommit = controller.finishDrag(
            screenPoint: NSPoint(x: 50, y: 630),
            currentPageURL: ws.selectedEntry?.url,
            blocks: initialDoc.blocks,
            overrideFrames: frames,
            overrideContainerTopScreenY: 800,
            overrideViewportTopScreenY: 800
        ) { reordered in
            commitCount += 1
            var updated = ws.activeDocument!
            updated.blocks = reordered
            ws.updateActiveDocument(updated, coalesceKey: nil)
        }

        #expect(didCommit == true)
        #expect(commitCount == 1)
        #expect(controller.activeSession == nil)
        #expect(vm.draggingBlockID == nil)
        #expect(ws.activeDocument?.blocks.map(\.id) == [b1.id, b2.id, b0.id, b3.id])
        #expect(ws.activeDocument?.blocks[2].kind == b0.kind)
        #expect(vm.focusedBlockID == b1.id)

        // Single undo restores original order completely
        ws.undoActivePage()
        #expect(ws.activeDocument?.blocks.map(\.id) == [b0.id, b1.id, b2.id, b3.id])

        // Single redo re-applies the move cleanly
        ws.redoActivePage()
        #expect(ws.activeDocument?.blocks.map(\.id) == [b1.id, b2.id, b0.id, b3.id])
    }

    @Test("Cancel, no-op drop, stale page URL, single-block drag, and mid-drag deletion never corrupt document")
    func testCancellationAndInvalidDragGuards() {
        let pageA = URL(fileURLWithPath: "/tmp/PageA.md")
        let pageB = URL(fileURLWithPath: "/tmp/PageB.md")
        let b0 = MarkdownBlock(kind: .paragraph([InlineSpan(text: "One")]))
        let b1 = MarkdownBlock(kind: .paragraph([InlineSpan(text: "Two")]))
        let blocks = [b0, b1]
        let frames = [
            BlockRowFrame(id: b0.id, minY: 0, height: 40),
            BlockRowFrame(id: b1.id, minY: 40, height: 40)
        ]

        let vm = PageEditorViewModel()
        let controller = BlockReorderController()
        controller.onDraggingBlockIDChange = { vm.draggingBlockID = $0 }

        // 1. Single-block page cannot start drag
        #expect(
            controller.beginDrag(
                blockID: b0.id,
                pageURL: pageA,
                blocks: [b0],
                numberedIndex: 1,
                downScreenPoint: NSPoint(x: 10, y: 780),
                overrideFrames: [frames[0]],
                installEventMonitors: false
            ) == false
        )
        #expect(vm.draggingBlockID == nil)

        // 2. Explicit cancel (e.g. Escape / page change) clears drag state and ignores subsequent finishDrag
        #expect(
            controller.beginDrag(
                blockID: b0.id,
                pageURL: pageA,
                blocks: blocks,
                numberedIndex: 1,
                downScreenPoint: NSPoint(x: 10, y: 780),
                overrideFrames: frames,
                installEventMonitors: false
            ) == true
        )
        controller.updateDrag(
            screenPoint: NSPoint(x: 10, y: 720),
            blocks: blocks,
            overrideFrames: frames,
            overrideContainerTopScreenY: 800,
            overrideViewportTopScreenY: 800
        )
        #expect(controller.activeSession?.targetIndex == 1)

        controller.cancelDrag()
        #expect(controller.activeSession == nil)
        #expect(vm.draggingBlockID == nil)

        var commitCalls = 0
        let postCancelCommit = controller.finishDrag(
            screenPoint: NSPoint(x: 10, y: 720),
            currentPageURL: pageA,
            blocks: blocks,
            overrideFrames: frames,
            overrideContainerTopScreenY: 800,
            overrideViewportTopScreenY: 800
        ) { _ in commitCalls += 1 }
        #expect(postCancelCommit == false)
        #expect(commitCalls == 0)

        // 3. Dropping at original index is a no-op
        #expect(
            controller.beginDrag(
                blockID: b0.id,
                pageURL: pageA,
                blocks: blocks,
                numberedIndex: 1,
                downScreenPoint: NSPoint(x: 10, y: 780),
                overrideFrames: frames,
                installEventMonitors: false
            ) == true
        )
        let sameSlotCommit = controller.finishDrag(
            screenPoint: NSPoint(x: 10, y: 790),
            currentPageURL: pageA,
            blocks: blocks,
            overrideFrames: frames,
            overrideContainerTopScreenY: 800,
            overrideViewportTopScreenY: 800
        ) { _ in commitCalls += 1 }
        #expect(sameSlotCommit == false)
        #expect(commitCalls == 0)

        // 4. Stale page URL mismatch prevents cross-page overwrite
        #expect(
            controller.beginDrag(
                blockID: b0.id,
                pageURL: pageA,
                blocks: blocks,
                numberedIndex: 1,
                downScreenPoint: NSPoint(x: 10, y: 780),
                overrideFrames: frames,
                installEventMonitors: false
            ) == true
        )
        let stalePageCommit = controller.finishDrag(
            screenPoint: NSPoint(x: 10, y: 720),
            currentPageURL: pageB,
            blocks: blocks,
            overrideFrames: frames,
            overrideContainerTopScreenY: 800,
            overrideViewportTopScreenY: 800
        ) { _ in commitCalls += 1 }
        #expect(stalePageCommit == false)
        #expect(commitCalls == 0)

        // 5. Mid-drag deletion of dragged block cancels cleanly
        #expect(
            controller.beginDrag(
                blockID: b0.id,
                pageURL: pageA,
                blocks: blocks,
                numberedIndex: 1,
                downScreenPoint: NSPoint(x: 10, y: 780),
                overrideFrames: frames,
                installEventMonitors: false
            ) == true
        )
        controller.updateDrag(
            screenPoint: NSPoint(x: 10, y: 720),
            blocks: [b1],
            overrideFrames: [frames[1]],
            overrideContainerTopScreenY: 800,
            overrideViewportTopScreenY: 800
        )
        #expect(controller.activeSession == nil)
        #expect(vm.draggingBlockID == nil)
    }

    // MARK: - Native AppKit Handle Gesture & Menu Tests

    @Test("BlockDragHandleNSView distinguishes click-to-menu from drag-threshold reorder and preserves all menu options")
    func testHandleClickVsDragAndMenuOptions() throws {
        _ = NSApplication.shared

        let window = NSWindow(
            contentRect: NSRect(x: 100, y: 100, width: 200, height: 200),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        let handle = BlockDragHandleNSView(frame: NSRect(x: 20, y: 20, width: 16, height: 22))
        window.contentView?.addSubview(handle)

        var presentedMenus: [NSMenu] = []
        var turnedInto: [String] = []
        var duplicated = 0
        var movedUp = 0
        var movedDown = 0
        var deleted = 0
        var dragStarts: [NSPoint] = []
        var dragMoves: [NSPoint] = []
        var dragEnds: [NSPoint] = []

        handle.canMoveUp = false
        handle.canMoveDown = true
        handle.onPresentMenuOverride = { presentedMenus.append($0) }
        handle.onTurnInto = { turnedInto.append($0) }
        handle.onDuplicate = { duplicated += 1 }
        handle.onMoveUp = { movedUp += 1 }
        handle.onMoveDown = { movedDown += 1 }
        handle.onDelete = { deleted += 1 }
        handle.onDragStart = { pt in
            dragStarts.append(pt)
            return true
        }
        handle.onDragMove = { dragMoves.append($0) }
        handle.onDragEnd = { dragEnds.append($0) }

        #expect(handle.isAccessibilityElement() == true)
        #expect(handle.accessibilityRole() == .button)
        #expect(handle.accessibilityLabel() == "Block options")
        #expect(handle.mouseDownCanMoveWindow == false)

        // 1. Click with tiny 1pt jitter (< dragThreshold) opens NSMenu on mouseUp and never starts drag
        let downEvent = try #require(NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: NSPoint(x: 28, y: 31),
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 1,
            clickCount: 1,
            pressure: 1.0
        ))
        let jitterEvent = try #require(NSEvent.mouseEvent(
            with: .leftMouseDragged,
            location: NSPoint(x: 29, y: 31),
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 2,
            clickCount: 1,
            pressure: 1.0
        ))
        let upEvent = try #require(NSEvent.mouseEvent(
            with: .leftMouseUp,
            location: NSPoint(x: 29, y: 31),
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 3,
            clickCount: 1,
            pressure: 0.0
        ))

        handle.mouseDown(with: downEvent)
        handle.mouseDragged(with: jitterEvent)
        handle.mouseUp(with: upEvent)

        #expect(dragStarts.isEmpty)
        #expect(dragEnds.isEmpty)
        #expect(presentedMenus.count == 1)

        let menu = try #require(presentedMenus.first)
        let titles = menu.items.filter { !$0.isSeparatorItem }.map(\.title)
        #expect(titles == ["Turn Into", "Duplicate", "Move Up", "Move Down", "Delete"])

        let turnIntoSubmenu = try #require(menu.item(withTitle: "Turn Into")?.submenu)
        #expect(turnIntoSubmenu.items.map(\.title) == BlockDragHandleNSView.turnIntoOptions.map(\.title))
        #expect(turnIntoSubmenu.items.count == 12)

        #expect(menu.item(withTitle: "Move Up")?.isEnabled == false)
        #expect(menu.item(withTitle: "Move Down")?.isEnabled == true)

        // Trigger menu item actions to confirm live wiring
        let h2Item = try #require(turnIntoSubmenu.item(withTitle: "Heading 2"))
        #expect(NSApp.sendAction(try #require(h2Item.action), to: h2Item.target, from: h2Item) == true)
        #expect(turnedInto == ["h2"])

        let dupItem = try #require(menu.item(withTitle: "Duplicate"))
        #expect(NSApp.sendAction(try #require(dupItem.action), to: dupItem.target, from: dupItem) == true)
        #expect(duplicated == 1)

        let downItem = try #require(menu.item(withTitle: "Move Down"))
        #expect(NSApp.sendAction(try #require(downItem.action), to: downItem.target, from: downItem) == true)
        #expect(movedDown == 1)

        let delItem = try #require(menu.item(withTitle: "Delete"))
        #expect(NSApp.sendAction(try #require(delItem.action), to: delItem.target, from: delItem) == true)
        #expect(deleted == 1)
        #expect(movedUp == 0)

        // 2. Drag past threshold starts custom drag, tracks move, finishes on mouseUp, and never opens menu
        let dragDown = try #require(NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: NSPoint(x: 28, y: 31),
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 4,
            clickCount: 1,
            pressure: 1.0
        ))
        let dragMove1 = try #require(NSEvent.mouseEvent(
            with: .leftMouseDragged,
            location: NSPoint(x: 28, y: 15),
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 5,
            clickCount: 1,
            pressure: 1.0
        ))
        let dragMove2 = try #require(NSEvent.mouseEvent(
            with: .leftMouseDragged,
            location: NSPoint(x: 28, y: 5),
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 6,
            clickCount: 1,
            pressure: 1.0
        ))
        let dragUp = try #require(NSEvent.mouseEvent(
            with: .leftMouseUp,
            location: NSPoint(x: 28, y: 5),
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 7,
            clickCount: 1,
            pressure: 0.0
        ))

        handle.mouseDown(with: dragDown)
        handle.mouseDragged(with: dragMove1)
        handle.mouseDragged(with: dragMove2)
        handle.mouseUp(with: dragUp)

        #expect(dragStarts.count == 1)
        #expect(dragMoves.count == 2)
        #expect(dragEnds.count == 1)
        #expect(presentedMenus.count == 1) // Menu did NOT open on drag release
    }
}
