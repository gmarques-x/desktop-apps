# Editor Sidebar Double-Click, Centered Search Bar & Markdown Viewer Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Fix Pane-mode sidebar double-click to open files in a new pane, move Editor's Find field into the centered `DotfilesTopBar` slot matching `Files` and `CommandCenter`, and add a native SwiftUI live Markdown Viewer mode with non-destructive layout preservation.

**Architecture:** Use a sidebar-level AppKit `clickCount` mouse bridge (`EditorSidebarMouseBridge`) to cleanly separate Pane-mode single-click selection from double-click pane opening; move `DotfilesSearchContainer` into `EditorTopBarView`'s `center:` slot with an automatic match-nav/Replace sub-bar below; and build a zero-dependency CommonMark/GFM block parser (`MarkdownDocumentParser` in `EditorCore`) paired with a native SwiftUI preview pane (`EditorMarkdownPreviewPaneView`) mounted via a non-destructive `MarkdownPreviewSession` split overlay in `EditorPaneWorkspaceView` (mirroring `Files`'s `EmbeddedEditorSession`).

**Tech Stack:** Swift 6 (`swift-tools-version: 6.0`), macOS 15+, SwiftUI, AppKit, Foundation (`AttributedString`), `DotfilesUI`, Swift Testing. Zero external SPM dependencies.

**Spec:** `docs/superpowers/specs/2026-12-26-editor-pane-doubleclick-search-markdown-viewer-design.md`

## Global Constraints

- Swift 6 (`swift-tools-version: 6.0`), macOS 15+, Apple system frameworks only; zero external SPM dependencies and do not link `WebKit`.
- **Zero SwiftUI `@State` macros** anywhere in new or modified views (macOS 27 CommandLineTools build compatibility); use `@Observable` model properties or `@StateObject` (`DotfilesHoverModel`).
- Keep `FilesUI` compatibility intact (`EmbeddedEditorView` / `EmbeddedEditorModel` public API unchanged; `Files` must pass `swift test`).
- All 14 palettes in `fixtures/palettes.json` must pass WCAG >= 4.5:1 text contrast for all new Markdown Preview colors (body, headings, inline code, links, syntax-highlighted code blocks, blockquotes, tables).
- Respect `accessibilityReduceMotion`, `accessibilityReduceTransparency`, and macOS Full Keyboard Access responder rules.
- Never modify `Files` or `CommandCenter` top bars; never rename `com.dotfiles.*` bundle IDs or `"Dotfiles Local"` cert; never run `git push`.

## Review Focus

- **Unclosed fenced code blocks, CRLF (`\r\n`) input, and ragged/escaped-pipe GFM tables:** Live typing `` ```swift `` before closing the fence must parse cleanly without loops or losing text; `\r\n` files and tables with `\|` or unequal cell counts must parse accurately. (Pinned in Task 3)
- **Language override change away from Markdown while preview is open:** Changing `tab.languageOverride` from `.markdown` to `.plainText` (or replacing a clean previewed tab with a non-Markdown file) must close the preview or switch to an active Markdown tab rather than leaving stale preview UI. (Pinned in Task 4)
- **Sidebar double-clicking an already-open file while another pane is zoomed (or while Markdown Preview is open in Pane mode):** Focusing the target pane must clear `zoomedPaneID` (and close preview first in Pane mode) so the double-clicked file becomes visible immediately. (Pinned in Task 1 and Task 4)
- **Broken, directory, percent-encoded, or `#fragment` relative links inside Markdown Preview:** Clicking a nonexistent target or directory must not crash, open a directory as a read-only buffer, or dismiss an active preview; valid percent-encoded or `#fragment` local paths must resolve cleanly. (Pinned in Task 4)
- **Search query changes with high `activeSearchMatchIndex` and `closeFindBar()` cleanup:** Updating `searchQuery` resets `activeSearchMatchIndex` to `0`, and `closeFindBar()` clears both `searchQuery` and `isReplaceVisible` so highlights and the sub-bar disappear immediately. (Pinned in Task 2)

---

### Task 1: Sidebar Pane-Mode Single/Double-Click & `openFileInNewPane` Deduplication

**Files:**
- Modify: `Editor/Sources/EditorUI/EditorAppKitBridges.swift`
- Modify: `Editor/Sources/EditorUI/EditorSidebarView.swift`
- Modify: `Editor/Sources/EditorUI/EditorWorkspaceModels.swift`
- Test: `Editor/Tests/EditorCoreTests/EditorCoreTests.swift`

**Interfaces:**
- Consumes: `EditorWorkspaceStore.openFilesInPanes`, `EditorWorkspaceStore.openFileInNewPane(at:focusNewPane:)`, `EditorWorkspaceStore.openFileInActivePane(at:)`, `EditorWorkspaceStore.openFile(at:newTab:)`, `EditorSidebarModel`.
- Produces:
  - `EditorSidebarRowRegistry` (`register(id:view:depth:isExpandable:)`, `unregister(id:view:)`, `hitTest(windowPoint:) -> HitResult?`)
  - `EditorSidebarRowFrameAnchor`
  - `EditorSidebarMouseBridge` (single-click vs. double-click `NSEvent` local monitor skipping disclosure chevrons & AppKit controls)
  - `EditorSidebarModel.selectRow(_ row: EditorVisibleTreeRow)` (selects row without opening in Pane mode)
  - `EditorSidebarModel.handleSingleClick(on row: EditorVisibleTreeRow)` (expands folders; selects-only for files in Pane mode; opens tab in Tab mode)
  - `EditorSidebarModel.handleDoubleClick(on row: EditorVisibleTreeRow)` (opens file in new pane in Pane mode; focuses tab in Tab mode)
  - Updated `EditorWorkspaceStore.openFileInNewPane(at url: URL, focusNewPane: Bool = true, allowDuplicateActivePane: Bool = false)` (deduplicates any already-open pane when `allowDuplicateActivePane == false`, clears `zoomedPaneID` when focusing another pane)

- [ ] **Step 1: Write the failing tests in `Editor/Tests/EditorCoreTests/EditorCoreTests.swift`**

Add a `@Suite("EditorSidebarOpenMode")` test suite covering:
1. `paneModeSingleClickSelectsAndDoubleClickOpensNewPane()`:
   - Create temp dir with `a.swift`, `b.swift`, `c.swift` and `EditorPersistedState(openFilesInPanes: true)`.
   - Init `EditorWorkspaceStore(initialFileURLs: [aURL], stateStore: stateStore)`.
   - Populate `store.sidebar.rootEntries` / rows (or construct `EditorVisibleTreeRow` for `b.swift` and `a.swift`).
   - Call `store.sidebar.handleSingleClick(on: rowB)`:
     - `#expect(store.panes.count == 1)`
     - `#expect(store.activePane.activeTab.fileURL == EditorFileNode.standardize(aURL))`
     - `#expect(store.sidebar.selectedRowID == rowB.id)`
     - `#expect(store.sidebar.selectedFilePath == rowB.id)`
   - Call `store.sidebar.handleDoubleClick(on: rowB)`:
     - `#expect(store.panes.count == 2)`
     - `#expect(store.activePane.activeTab.fileURL == EditorFileNode.standardize(bURL))`
     - `#expect(store.panes.contains { $0.activeTab.fileURL == EditorFileNode.standardize(aURL) })`
   - Double-click `rowA` while `rowB` is zoomed (`store.toggleZoomActivePane(); #expect(store.isZoomed)`):
     - Call `store.sidebar.handleDoubleClick(on: rowA)`:
     - `#expect(store.panes.count == 2)` (focused existing pane, no duplicate)
     - `#expect(store.activePane.activeTab.fileURL == EditorFileNode.standardize(aURL))`
     - `#expect(store.isZoomed == false)` (Review Focus #3: unzoomed so target pane is visible)
   - Double-click `rowA` again while `a.swift` is already the active pane:
     - `#expect(store.panes.count == 2)` (no accidental duplicate)
   - Keyboard `activateSelectedRow()` on `rowC` in Pane mode:
     - Set `store.sidebar.selectedRowID = rowC.id`, call `store.sidebar.activateSelectedRow()`:
     - `#expect(store.panes.count == 3)`
     - `#expect(store.activePane.activeTab.fileURL == EditorFileNode.standardize(cURL))`
2. `tabModeSingleClickOpensTabAndDoubleClickDoesNotDuplicate()`:
   - Same setup with `EditorPersistedState(openFilesInPanes: false)`.
   - `handleSingleClick(on: rowB)` opens `b.swift` as a second tab in the single pane (`panes.count == 1`, `activePane.tabs.count == 2`, active tab is `b.swift`).
   - `handleDoubleClick(on: rowB)` keeps `activePane.tabs.count == 2` and `panes.count == 1`.

- [ ] **Step 2: Run tests to verify they fail**

Run: `(cd Editor && swift test --filter EditorSidebarOpenMode)`
Expected: FAIL with compile errors (`has no member 'handleSingleClick'` / `'handleDoubleClick'`).

- [ ] **Step 3: Implement sidebar row methods & `openFileInNewPane` deduplication in `Editor/Sources/EditorUI/EditorWorkspaceModels.swift`**

- On `EditorSidebarModel`:
  - Add `public let rowRegistry = EditorSidebarRowRegistry()` (`@ObservationIgnored`).
  - Add `public func selectRow(_ row: EditorVisibleTreeRow)` updating `selectedRowID`, and either `selectedFolderPath` (for expandable nodes) or `selectedFilePath` + enclosing `selectedFolderPath` (for files).
  - Add `public func handleSingleClick(on row: EditorVisibleTreeRow)`: calls `selectRow(row)`. If `row.node.isExpandable`, calls `toggleExpand(path: row.node.id)`. Else if `store?.openFilesInPanes == false`, calls `store?.openFile(at: row.node.url)`. (In Pane mode, does NOT open the file.)
  - Add `public func handleDoubleClick(on row: EditorVisibleTreeRow)`: calls `selectRow(row)`. If `row.node.isExpandable`, no-op (single click already toggled). Else if `store?.openFilesInPanes == true`, calls `store?.openFileInNewPane(at: row.node.url, focusNewPane: true)`, else calls `store?.openFile(at: row.node.url)`.
  - Update `activateSelectedRow()` so when `store?.openFilesInPanes == true` on a non-expandable node, it calls `store?.openFileInNewPane(at: row.node.url, focusNewPane: true)`.
- On `EditorWorkspaceStore`:
  - Update signature to `public func openFileInNewPane(at url: URL, focusNewPane: Bool = true, allowDuplicateActivePane: Bool = false)`.
  - When `!allowDuplicateActivePane`, check `panes.first(where: { $0.activeTab.fileURL == std })` (checking ALL panes, including `activePane`). When found and `focusNewPane` is true: clear `zoomedPaneID = nil` (if switching to a different pane while zoomed), set `activePaneID = existingPane.id`, bump `editorFocusTrigger`, and call `sidebar.revealFile(at: std)`.
  - When `allowDuplicateActivePane == true`, preserve previous behavior checking `panes.first(where: { $0.id != activePaneID && $0.activeTab.fileURL == std })` and unzooming when focusing an existing non-active pane.

- [ ] **Step 4: Add `EditorSidebarRowRegistry`, `EditorSidebarRowFrameAnchor`, and `EditorSidebarMouseBridge` in `Editor/Sources/EditorUI/EditorAppKitBridges.swift`**

Mirror `Files/Sources/FilesUI/AppKitBridges.swift` (`TreeRowFrameRegistry`, `TreeRowFrameAnchor`, `TreeBrowserMouseBridge`) streamlined for Editor's sidebar:
- `EditorSidebarRowRegistry.HitResult` holds `rowID: String` and `isOnDisclosureChevron: Bool` (chevron x-bounds: `6.0 + CGFloat(depth) * 12.0` to `+ 16.0`).
- `EditorSidebarMouseBridge` monitors `.leftMouseDown` within its own bounds (ignoring `NSScroller`, `NSTextView`, `NSTextField`, `NSButton`, and `attachedSheet`), ignores hits on the disclosure chevron so the chevron `Button` handles itself, invokes `onRowDoubleClick(hit.rowID)` on `event.clickCount >= 2` (returning `nil` to consume), and invokes `onRowSingleClick(hit.rowID)` on `event.clickCount == 1` (returning `event` so normal focus/drag/context-menu behavior stays intact).

- [ ] **Step 5: Wire `EditorSidebarMouseBridge` and `EditorSidebarRowFrameAnchor` into `Editor/Sources/EditorUI/EditorSidebarView.swift`**

- Attach `.background(EditorSidebarMouseBridge(...))` to the sidebar tree `ScrollViewReader` container, dispatching `sidebar.handleSingleClick(on: row)` and `sidebar.handleDoubleClick(on: row)`.
- Keep the disclosure chevron as its `Button`. Replace the inner row-label `Button` with a non-button `HStack` surface carrying `.contentShape(Rectangle())`, `.background(EditorSidebarRowFrameAnchor(...))`, `.accessibilityElement(children: .combine)`, `.accessibilityLabel(...)`, `.accessibilityAddTraits(...)`, and `.accessibilityAction(named: "Open")` calling `sidebar.handleDoubleClick(on: row)` (or `handleSingleClick` for folders/tab mode).
- In the row `.contextMenu`:
  - `"Open"` calls `openFileInActivePane` in Pane mode / `openFile` in Tab mode (for files) or toggles expand (for folders).
  - `"Open in Split Pane"` calls `store.openFileInNewPane(at: node.url, focusNewPane: true, allowDuplicateActivePane: true)`.

- [ ] **Step 6: Run tests and verify they pass**

Run: `(cd Editor && swift test --filter EditorSidebarOpenMode) && (cd Editor && swift test)`
Expected: PASS (all new and existing Editor tests green).

- [ ] **Step 7: Commit**

```bash
git add docs/superpowers/specs/2026-12-26-editor-pane-doubleclick-search-markdown-viewer-design.md \
        docs/superpowers/plans/2026-12-26-editor-pane-doubleclick-search-markdown-viewer.md \
        Editor/Sources/EditorUI/EditorAppKitBridges.swift \
        Editor/Sources/EditorUI/EditorSidebarView.swift \
        Editor/Sources/EditorUI/EditorWorkspaceModels.swift \
        Editor/Tests/EditorCoreTests/EditorCoreTests.swift
git commit -m "fix(editor): open sidebar files in new pane on double-click in pane mode"
```

---

### Task 2: Centered Header Search Bar & Dynamic Find/Replace Sub-Bar

**Files:**
- Modify: `Editor/Sources/EditorUI/EditorWorkspaceModels.swift`
- Modify: `Editor/Sources/EditorUI/EditorTopBarView.swift`
- Modify: `Editor/Sources/EditorUI/EditorRootView.swift`
- Modify: `Editor/Sources/EditorUI/EditorPaneContainerView.swift`
- Test: `Editor/Tests/EditorCoreTests/EditorCoreTests.swift`

**Interfaces:**
- Consumes: `DotfilesTopBar`, `DotfilesSearchContainer`, `EditorSearchService`.
- Produces:
  - `EditorWorkspaceStore.shouldShowFindSubBar: Bool` (`!searchQuery.isEmpty || isReplaceVisible`)
  - `EditorWorkspaceStore.searchQuery` with `didSet` resetting `activePane.activeTab.activeSearchMatchIndex = 0`
  - Updated `focusSearch()`, `focusReplace()`, `toggleReplace()`, `closeFindBar()` (clears `searchQuery` and `isReplaceVisible`)

- [ ] **Step 1: Write the failing tests in `Editor/Tests/EditorCoreTests/EditorCoreTests.swift`**

Add `@Suite("EditorHeaderSearch")` with tests:
1. `searchBarVisibilityAndMatchIndexReset()`:
   - Init `EditorWorkspaceStore` with temp `stateStore`.
   - `#expect(store.shouldShowFindSubBar == false)`
   - Set `store.activePane.activeTab.activeSearchMatchIndex = 7`.
   - Set `store.searchQuery = "hello"`:
     - `#expect(store.shouldShowFindSubBar == true)`
     - `#expect(store.activePane.activeTab.activeSearchMatchIndex == 0)` (Review Focus #5)
   - Call `store.closeFindBar()`:
     - `#expect(store.searchQuery.isEmpty)`
     - `#expect(store.isReplaceVisible == false)`
     - `#expect(store.shouldShowFindSubBar == false)`
2. `focusSearchAndReplaceTriggers()`:
   - Call `store.focusSearch()`: bumps `searchFocusTrigger`, does not open Replace (`isReplaceVisible == false`).
   - Call `store.focusReplace()` while `searchQuery` is empty: sets `isReplaceVisible == true`, `shouldShowFindSubBar == true`, bumps `searchFocusTrigger`.
   - Set `store.searchQuery = "foo"`, call `store.focusReplace()`: bumps `replaceFocusTrigger`.
   - Call `store.toggleReplace()` when `isReplaceVisible == true`: sets `isReplaceVisible == false`, keeps `shouldShowFindSubBar == true` while `searchQuery == "foo"`; clearing `store.searchQuery = ""` makes `shouldShowFindSubBar == false`.

- [ ] **Step 2: Run tests to verify they fail**

Run: `(cd Editor && swift test --filter EditorHeaderSearch)`
Expected: FAIL (`has no member 'shouldShowFindSubBar'`).

- [ ] **Step 3: Update search state methods in `Editor/Sources/EditorUI/EditorWorkspaceModels.swift`**

- Add `didSet` on `public var searchQuery: String = ""` to reset `activePane.activeTab.activeSearchMatchIndex = 0` whenever `searchQuery != oldValue`.
- Add `public var shouldShowFindSubBar: Bool { !searchQuery.isEmpty || isReplaceVisible }`.
- Update `focusSearch()` to increment `searchFocusTrigger &+= 1` (the search field is always mounted in the top bar).
- Update `toggleFindBar()` (keep method for API compatibility): if `shouldShowFindSubBar`, call `closeFindBar()`, else call `focusSearch()`.
- Update `closeFindBar()` to set `searchQuery = ""`, `isReplaceVisible = false`, and `isFindBarVisible = false` inside `DotfilesMotion.withReducedMotion(..., animation: DotfilesMotion.springQuick)`.
- Update `toggleReplace()` and `focusReplace()` to toggle/set `isReplaceVisible` cleanly without requiring `isFindBarVisible`.

- [ ] **Step 4: Move search into `EditorTopBarView` center slot, streamline `EditorFindBarView`, and update `EditorRootView` & `EditorPaneContainerView`**

- In `Editor/Sources/EditorUI/EditorTopBarView.swift`:
  - Replace `center: { EmptyView() }` with:
    ```swift
    DotfilesSearchContainer(
        text: $store.searchQuery,
        placeholder: "Find in file",
        theme: theme,
        focusTrigger: store.searchFocusTrigger,
        onSubmit: { store.findNext() }
    )
    .frame(minWidth: 150, idealWidth: 220, maxWidth: 260)
    ```
  - Remove the trailing `magnifyingglass` `DotfilesIconButton`.
  - In `EditorFindBarView`: remove the duplicate `searchQuery` `DotfilesSearchContainer` (it now lives in the header bar). Keep the match counter (`1/5`, `0/0 · No matches`, or `"Find & Replace"` when `searchQuery.isEmpty`), Previous/Next chevron buttons, `Replace` toggle button, conditional `replaceQuery` `DotfilesSearchContainer` + `Replace` + `All` buttons, `Spacer`, and Close (`xmark`) button calling `store.closeFindBar()`.
- In `Editor/Sources/EditorUI/EditorRootView.swift`:
  - Change `if store.isFindBarVisible` to `if store.shouldShowFindSubBar`.
- In `Editor/Sources/EditorUI/EditorPaneContainerView.swift`:
  - Change `searchQuery: (isActive && store.isFindBarVisible) ? store.searchQuery : ""` to `searchQuery: isActive ? store.searchQuery : ""`.

- [ ] **Step 5: Run tests and verify they pass**

Run: `(cd Editor && swift test --filter EditorHeaderSearch) && (cd Editor && swift test)`
Expected: PASS.

- [ ] **Step 6: Commit**

```bash
git add Editor/Sources/EditorUI/EditorWorkspaceModels.swift \
        Editor/Sources/EditorUI/EditorTopBarView.swift \
        Editor/Sources/EditorUI/EditorRootView.swift \
        Editor/Sources/EditorUI/EditorPaneContainerView.swift \
        Editor/Tests/EditorCoreTests/EditorCoreTests.swift
git commit -m "feat(editor): move search bar into centered header slot"
```

---

### Task 3: Zero-Dependency Markdown Parser (`EditorCore`)

**Files:**
- Create: `Editor/Sources/EditorCore/MarkdownParser.swift`
- Test: `Editor/Tests/EditorCoreTests/EditorCoreTests.swift`

**Interfaces:**
- Consumes: `EditorLanguage` from `Editor/Sources/EditorCore/SyntaxHighlighter.swift`.
- Produces:
  - `public enum MarkdownTableAlignment: Equatable, Sendable { case leading, center, trailing }`
  - `public enum MarkdownListMarker: Equatable, Sendable { case bullet, ordered(Int), task(checked: Bool) }`
  - `public struct MarkdownListItem: Equatable, Sendable` (`marker`, `text`, `children: [MarkdownBlock]`)
  - `public indirect enum MarkdownBlock: Equatable, Sendable`:
    - `.heading(level: Int, text: String)`
    - `.paragraph(text: String)`
    - `.codeBlock(language: String?, code: String)`
    - `.blockquote(blocks: [MarkdownBlock])`
    - `.list(items: [MarkdownListItem])`
    - `.table(headers: [String], alignments: [MarkdownTableAlignment], rows: [[String]])`
    - `.thematicBreak`
    - `.image(alt: String, source: String)`
  - `public enum MarkdownDocumentParser`:
    - `public static func parse(_ markdown: String) -> [MarkdownBlock]`
    - `public static func wordCount(in markdown: String) -> Int`
    - `public static func language(forFenceTag tag: String?) -> EditorLanguage`

- [ ] **Step 1: Write the failing tests in `Editor/Tests/EditorCoreTests/EditorCoreTests.swift`**

Add `@Suite("MarkdownParser")` covering:
1. `headingsParagraphsAndThematicBreaks()`: ATX `#`..`######` (including trailing `#` stripping), Setext `===` (H1) and `---` (H2), multi-line paragraphs, and `---`/`***`/`___` thematic breaks.
2. `fencedAndIndentedCodeBlocksAndFenceLanguages()`: backtick `` ```swift `` and tilde `~~~python` fences, 4-space indented code block, YAML frontmatter at line 1 parsed as `.codeBlock(language: "yaml", ...)`, plus `MarkdownDocumentParser.language(forFenceTag:)` mapping (`swift`, `py`, `ts`, `tsx`, `js`, `sh`, `bash`, `zsh`, `json`, `yaml`, `yml`, `rs`, `go`, `md`, `nil`/unknown -> `.plainText`).
3. `gfmTablesBlockquotesListsAndImages()`:
   - Pipe table with `:---`, `:---:`, `---:` alignments, escaped pipe `a \| b`, and a ragged row with fewer cells than headers padded to header count (Review Focus #1).
   - Nested blockquotes (`> outer\n> > inner`).
   - Bullet (`-`, `*`, `+`), ordered (`1.`, `2.`), task (`- [ ]`, `- [x]`, `- [X]`), and nested indented sub-lists.
   - Standalone image line `![Diagram](./arch.png)` -> `.image(alt: "Diagram", source: "./arch.png")`.
4. `unclosedFenceCRLFAndEmptyInput()`: (Review Focus #1)
   - Empty / whitespace-only input returns `[]` and `wordCount == 0`.
   - Unclosed fence ````"Intro\n\n```swift\nlet x = 1\nlet y = 2"```` produces `[.paragraph(text: "Intro"), .codeBlock(language: "swift", code: "let x = 1\nlet y = 2")]` without hanging.
   - CRLF (`"## Title\r\n\r\nHello\r\nworld"`) produces `[.heading(level: 2, text: "Title"), .paragraph(text: "Hello\nworld")]`.
   - `wordCount(in:)` counts words accurately.

- [ ] **Step 2: Run tests to verify they fail**

Run: `(cd Editor && swift test --filter MarkdownParser)`
Expected: FAIL (`cannot find 'MarkdownDocumentParser' in scope`).

- [ ] **Step 3: Implement `Editor/Sources/EditorCore/MarkdownParser.swift`**

Write a clean, deterministic single-pass line parser:
- Normalize `\r\n` and `\r` to `\n` upfront.
- Detect optional YAML frontmatter (`---` on line 0 closed by a subsequent `---` or `...` line) -> `.codeBlock(language: "yaml", code: ...)`.
- Block loop priority at index `i`:
  1. Skip blank lines.
  2. Fenced code block (`` ``` `` or `~~~`, up to 3 leading spaces, capture fence char + length + info string; consume until closing fence of same char and `>=` length or EOF).
  3. ATX heading (`#` x 1...6 followed by space/tab or EOL; strip optional closing `#`s).
  4. Thematic break (`---`, `***`, `___` with optional spaces, 3+ chars, when not Setext underline of a paragraph).
  5. Blockquote (`>` prefix; collect contiguous `>` lines, strip one leading `>` + optional single space per line, recursively call `parse`).
  6. GFM table (line contains `|` and next line is a valid separator row of `|`, `-`, `:`, whitespace matching column count; split cells honoring `\|` escapes and normalizing each row to `headers.count`).
  7. Lists (unordered `-`/`*`/`+`, task `- [ ]`/`- [x]`/`- [X]`, ordered `N.`/`N)` — collect sibling items at the base indent and recursively parse deeper indented lines into item `children`).
  8. Indented code block (4 spaces or 1 tab when not continuing a list/paragraph).
  9. Standalone image paragraph (`![alt](source)` with optional title stripped).
  10. Paragraph (collect lines until blank line or block starter; check next line for Setext `===` / `---` underline to promote to H1/H2).
- Implement `wordCount(in:)` splitting on whitespace/newlines and ignoring pure punctuation/fence delimiters, and `language(forFenceTag:)` mapping common fence aliases to `EditorLanguage`.

- [ ] **Step 4: Run tests and verify they pass**

Run: `(cd Editor && swift test --filter MarkdownParser) && (cd Editor && swift test)`
Expected: PASS.

- [ ] **Step 5: Commit**

```bash
git add Editor/Sources/EditorCore/MarkdownParser.swift \
        Editor/Tests/EditorCoreTests/EditorCoreTests.swift
git commit -m "feat(editor): add zero-dependency Markdown block parser in EditorCore"
```

---

### Task 4: Native Markdown Viewer Mode, Non-Destructive Layout & Top Bar Integration

**Files:**
- Create: `Editor/Sources/EditorUI/MarkdownPreviewView.swift`
- Modify: `Editor/Sources/EditorUI/EditorWorkspaceModels.swift`
- Modify: `Editor/Sources/EditorUI/EditorTopBarView.swift`
- Modify: `Editor/Sources/EditorUI/EditorPaneWorkspaceView.swift`
- Modify: `Editor/Sources/EditorUI/EditorPaneContainerView.swift`
- Modify: `Editor/Sources/EditorUI/EditorAppDelegate.swift`
- Test: `Editor/Tests/EditorCoreTests/EditorCoreTests.swift`

**Interfaces:**
- Consumes: `MarkdownDocumentParser`, `MarkdownBlock`, `SyntaxHighlighter`, `CodeTextView.Coordinator.syntaxColor`, `DotfilesThemePalette`, `DotfilesIconButton`, `DotfilesDivider`.
- Produces:
  - `EditorTabModel.isMarkdown: Bool`
  - `MarkdownPreviewSession: Equatable, Sendable` (`sourcePaneID`, `previewTabID`, `previousZoomedPaneID`)
  - `EditorWorkspaceStore` preview API: `markdownPreviewSession`, `markdownPreviewSplitRatio`, `isMarkdownPreviewOpen`, `canToggleMarkdownPreview`, `previewedMarkdownTab`, `toggleMarkdownPreview()`, `openMarkdownPreview()`, `closeMarkdownPreview()`, `syncMarkdownPreviewIfNeeded()`, `resolveLocalMarkdownLink(_:relativeTo:) -> URL?`, `@discardableResult openMarkdownPreviewLink(_ url: URL, relativeTo baseFileURL: URL?) -> Bool`
  - `MarkdownPreviewStyleResolver` (pure helper exposing resolved `NSColor` / `SRGBColor` tokens for body, headings, inline code fg/bg, links, blockquote bar, and table header fg/bg so WCAG tests verify all 14 palettes)
  - `EditorMarkdownPreviewPaneView` (zero `@State` macros) and `EditorMarkdownDividerHandle`

- [ ] **Step 1: Write the failing tests in `Editor/Tests/EditorCoreTests/EditorCoreTests.swift`**

Add `@Suite("EditorMarkdownPreview")` covering:
1. `buttonEnablementOnlyForMarkdownFilesAndLanguageOverride()`:
   - Swift file (`main.swift`): `tab.isMarkdown == false`, `store.canToggleMarkdownPreview == false`, `store.toggleMarkdownPreview()` leaves `store.isMarkdownPreviewOpen == false`.
   - Setting `tab.languageOverride = .markdown`: `tab.isMarkdown == true`, `store.canToggleMarkdownPreview == true`.
   - Markdown files (`README.md`, `notes.markdown`, `doc.mdx`): `tab.isMarkdown == true`, `store.canToggleMarkdownPreview == true`.
2. `paneModeOpensLeftRightAndRestoresExactLayoutAndZoom()`:
   - Pane mode (`openFilesInPanes: true`) with 4 panes (`activateQuadPane()`), pane 2 holding `README.md`, custom split ratio on rootNode, and zoomed on pane 2 (`store.toggleZoomActivePane()`).
   - Snapshot `savedTree = store.rootNode`, `savedPaneIDs = store.panes.map(\.id)`, `savedZoom = store.zoomedPaneID`.
   - Call `store.toggleMarkdownPreview()`:
     - `#expect(store.isMarkdownPreviewOpen == true)`
     - `#expect(store.markdownPreviewSession?.sourcePaneID == pane2.id)`
     - `#expect(store.markdownPreviewSession?.previewTabID == pane2.activeTab.id)`
     - `#expect(store.rootNode == savedTree)` (underlying tree untouched)
     - `#expect(store.panes.map(\.id) == savedPaneIDs)`
   - Call `store.closeMarkdownPreview()`:
     - `#expect(store.isMarkdownPreviewOpen == false)`
     - `#expect(store.rootNode == savedTree)`
     - `#expect(store.zoomedPaneID == savedZoom)` (zoom restored!)
3. `tabModeKeepsTabsIntactAndPinsPreviewAcrossTabSwitches()`:
   - Tab mode (`openFilesInPanes: false`) with 3 tabs in one pane: `README.md`, `main.swift`, `guide.md`.
   - Select `README.md`, call `store.toggleMarkdownPreview()`:
     - `#expect(store.isMarkdownPreviewOpen == true)`
     - `#expect(store.panes.count == 1)` and `store.activePane.tabs.count == 3` (tabs preserved on left)
     - `#expect(store.previewedMarkdownTab?.fileURL == EditorFileNode.standardize(readmeURL))`
   - Select `main.swift`:
     - `#expect(store.isMarkdownPreviewOpen == true)`
     - `#expect(store.previewedMarkdownTab?.fileURL == EditorFileNode.standardize(readmeURL))` (pinned)
     - `#expect(store.canToggleMarkdownPreview == true)` (can still toggle off)
   - Select `guide.md`:
     - `#expect(store.previewedMarkdownTab?.fileURL == EditorFileNode.standardize(guideURL))` (live-switches to active MD tab)
4. `cmdWPreviewFirstDismissalAndLifecycleGuards()`:
   - With preview open in Pane mode (2 panes): `store.closeActiveTabOrPane()` closes preview ONLY (`isMarkdownPreviewOpen == false`, `panes.count == 2`, active tab untouched). Calling `closeActiveTabOrPane()` a second time closes the pane (`panes.count == 1`).
   - Language override changed away from `.markdown` on the previewed tab + `store.syncMarkdownPreviewIfNeeded()` closes preview automatically (Review Focus #2).
   - Closing the previewed tab directly (`store.closeTab(id:in:)`) when no other MD tab is active closes preview automatically.
   - `store.toggleOpenFilesInPanes()` while preview is open closes preview cleanly first before switching mode.
   - `store.openFileInNewPane(at: otherURL)` in Pane mode while preview is open closes preview cleanly first so the new pane splits into the restored layout (Review Focus #3).
5. `markdownPreviewLinkResolutionInTabAndPaneModes()`: (Review Focus #4)
   - Temp dir with `README.md`, `docs/guide.md`, `docs/my notes.md`, `sub/` (directory), and `App.swift`.
   - Relative link `docs/guide.md#section-2` resolves to `docs/guide.md` and `docs/my%20notes.md` resolves to `docs/my notes.md`.
   - Nonexistent link `missing.md` and directory link `sub/` return `nil` from resolver and leave preview open + pane count unchanged.
   - Valid relative link in Tab mode adds tab to `sourcePane` and updates preview live; valid relative link in Pane mode closes preview and opens linked file in a new pane.
6. `markdownPreviewContrastPassesWCAGAcrossAll14Palettes()`:
   - Load all 14 palettes from `fixtures/palettes.json` and assert `>= 4.5` contrast ratio for `MarkdownPreviewStyleResolver` body on `bg`, headings on `bg`, inline code fg on inline code bg, links on `bg`, table header fg on table header bg, and blockquote text on blockquote surface.
7. `menuValidationDisablesLayoutItemsWhilePreviewOpenAndEnablesMarkdownShortcut()`:
   - Verify `EditorAppDelegate.buildMainMenu()` contains `"Toggle Markdown Preview"` with `⇧⌘M` (`keyEquivalent == "m"`, `[.command, .shift]`).

- [ ] **Step 2: Run tests to verify they fail**

Run: `(cd Editor && swift test --filter EditorMarkdownPreview)`
Expected: FAIL (`has no member 'isMarkdown'`, `'toggleMarkdownPreview'`, `'MarkdownPreviewStyleResolver'`).

- [ ] **Step 3: Implement `MarkdownPreviewSession` and store lifecycle in `Editor/Sources/EditorUI/EditorWorkspaceModels.swift`**

- Add `public var isMarkdown: Bool { effectiveLanguage == .markdown }` on `EditorTabModel`.
- Add `public struct MarkdownPreviewSession: Equatable, Sendable`.
- Add preview properties and methods on `EditorWorkspaceStore`:
  - `markdownPreviewSession`, `markdownPreviewSplitRatio = 0.5`, `hoveredMarkdownDivider`, `isDraggingMarkdownDivider`, `activeMarkdownDividerDragStartRatio = 0.5`.
  - `isMarkdownPreviewOpen`, `canToggleMarkdownPreview`, `previewedMarkdownTab`.
  - `toggleMarkdownPreview()`, `openMarkdownPreview()`, `closeMarkdownPreview()`, `syncMarkdownPreviewIfNeeded()`.
  - Static helper `resolveLocalMarkdownLink(_ rawURL: URL, relativeTo baseFileURL: URL?) -> URL?` (strips fragment/query, handles percent-decoding, resolves relative paths against `baseFileURL.deletingLastPathComponent()`, verifies file exists and is NOT a directory).
  - `openMarkdownPreviewLink(_ url: URL, relativeTo baseFileURL: URL?) -> Bool`: external (`http`/`https`/`mailto`) opens via `NSWorkspace.shared.open`; local existing file calls `openFile(at:)` (Tab mode adds tab in `sourcePane` & syncs preview; Pane mode closes preview and splits a new pane).
  - Update `closeActiveTabOrPane()` to call `closeMarkdownPreview()` and return immediately when `isMarkdownPreviewOpen`.
  - Update `EditorPaneModel.selectTab(id:)`, `EditorWorkspaceStore.openFile(at:newTab:)`, `openFileInActivePane(at:)`, `openFileInNewPane(at:focusNewPane:allowDuplicateActivePane:)`, `closeTab(id:in:force:)`, `closeOtherTabs(keeping:in:force:)`, `closePane(id:force:)`, `toggleOpenFilesInPanes()` to honor the preview lifecycle and auto-sync/auto-close rules.

- [ ] **Step 4: Implement native SwiftUI Markdown renderer in `Editor/Sources/EditorUI/MarkdownPreviewView.swift`**

- Zero SwiftUI `@State` macros! Use an `@Observable` `MarkdownPreviewRenderModel` (cached parsed `[MarkdownBlock]` + word count + copied code-block index feedback timer) and `@StateObject` (`DotfilesHoverModel`) where needed.
- Implement `MarkdownPreviewStyleResolver` with explicit WCAG-safe colors derived from `DotfilesThemePalette` (`fgOnBgSRGB`, `fgOnBg2SRGB` over `bg2SRGB` for inline code, `statusForegroundColor(for: .blue)` for links, `fgOnBg1SRGB` over `bg1SRGB` for table headers, `bg1Color` card with `SyntaxHighlighter` + `CodeTextView.Coordinator.syntaxColor` for code blocks).
- Render all `MarkdownBlock` variants cleanly in `EditorMarkdownPreviewPaneView`:
  - Matching 30pt header bar (`book.pages` icon, `"Preview · \(tab.title)"`, dirty orange dot if `tab.isDirty`, destructive `xmark` `DotfilesIconButton` calling `store.closeMarkdownPreview()`).
  - Vertically scrolling reading column (`maxWidth: 820`, `.textSelection(.enabled)`), empty state when blank, live updates on `tab.text`, scaling with `store.fontSize`.
  - Inline Markdown rendered with `AttributedString(markdown:options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))` + run styling for code/bold/italic/strikethrough/links, intercepting link taps via `Environment(\.openURL)` to route through `store.openMarkdownPreviewLink(_:relativeTo:)`.
  - Syntax-highlighted code block cards with language badge + Copy button (1200ms checkmark feedback).
  - Horizontal-scroll-safe GFM tables with alignment, header fill, subtle alternating rows, and divider lines.
  - Recursive blockquotes, nested bullet/ordered/task lists, horizontal rules, and local images (`NSImage(contentsOf:)` resolved relative to `tab.fileURL?.deletingLastPathComponent()`).
  - Matching 24pt bottom status bar showing `"Markdown Preview"` and word count (`"\(words) words"`).

- [ ] **Step 5: Wire top bar button, workspace split overlay, language-menu sync, and `⇧⌘M` menu item**

- In `Editor/Sources/EditorUI/EditorTopBarView.swift`:
  - Insert Markdown Preview `DotfilesIconButton` (`systemName: "book.pages"`, `isActive: store.isMarkdownPreviewOpen`) strictly **between** Word Wrap (`text.word.spacing`) and Open Mode (`rectangle.split.3x1` / `rectangle.stack`), with `.disabled(!store.canToggleMarkdownPreview)`.
  - Disable Split H, Split V, Quad, and Zoom controls while `store.isMarkdownPreviewOpen` (matching `Files/Sources/FilesUI/TopBarView.swift`).
- In `Editor/Sources/EditorUI/EditorPaneWorkspaceView.swift`:
  - Mirror `Files/Sources/FilesUI/PaneWorkspaceView.swift`'s `embeddedSession` rendering for `store.markdownPreviewSession`: left = `sourcePaneID`, right = `EditorMarkdownPreviewPaneView`, center = draggable `EditorMarkdownDividerHandle` (double-click resets to `0.5`, drag clamps `0.15...0.85`), other panes hidden with `opacity(0)` / `allowsHitTesting(false)` / `scaleEffect(0.97)`, pane drag & underlying dividers disabled while preview is open.
- In `Editor/Sources/EditorUI/EditorPaneContainerView.swift`:
  - In the status bar language `Menu`, after mutating `tab.languageOverride`, call `store.syncMarkdownPreviewIfNeeded()`.
- In `Editor/Sources/EditorUI/EditorAppDelegate.swift`:
  - Add `makeItem("Toggle Markdown Preview", #selector(menuToggleMarkdownPreview), key: "m", mods: [.command, .shift])` to the `View` menu.
  - Add `@objc private func menuToggleMarkdownPreview() { activeStore?.toggleMarkdownPreview() }`.
  - In `validateMenuItem`: validate `menuToggleMarkdownPreview` against `store.canToggleMarkdownPreview`, and disable `menuSplitH`, `menuSplitV`, `menuQuad`, `menuToggleZoom`, and `menuFocusLeft/Right/Up/Down` while `store.isMarkdownPreviewOpen`.

- [ ] **Step 6: Run Editor tests, full suite checks, and release build verification**

Run:
```bash
(cd Editor && swift test) && bash tests/run-all.sh --swift-tests && ./build-app.sh Editor --release
```
Expected:
- All `EditorCoreTests` (including `EditorSidebarOpenMode`, `EditorHeaderSearch`, `MarkdownParser`, `EditorMarkdownPreview`) PASS.
- `bash tests/run-all.sh --swift-tests` exits `0` across all 6 Swift packages (`DotfilesUI`, `Core`, `VPN`, `Files`, `Editor`, `CommandCenter`).
- `./build-app.sh Editor --release` succeeds and produces `Editor/build/Editor.app`.

- [ ] **Step 7: Commit**

```bash
git add Editor/Sources/EditorUI/MarkdownPreviewView.swift \
        Editor/Sources/EditorUI/EditorWorkspaceModels.swift \
        Editor/Sources/EditorUI/EditorTopBarView.swift \
        Editor/Sources/EditorUI/EditorPaneWorkspaceView.swift \
        Editor/Sources/EditorUI/EditorPaneContainerView.swift \
        Editor/Sources/EditorUI/EditorAppDelegate.swift \
        Editor/Tests/EditorCoreTests/EditorCoreTests.swift
git commit -m "feat(editor): add native SwiftUI Markdown Viewer mode"
```
