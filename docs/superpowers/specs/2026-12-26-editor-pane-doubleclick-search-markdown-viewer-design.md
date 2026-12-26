# Editor Sidebar Double-Click, Centered Search Bar & Markdown Viewer Design

**Date:** 2026-12-26
**Status:** Approved

## Intent & Why

Three focused usability gaps in **Editor** (`EditorCore` + `EditorUI`):

1. **Pane-mode sidebar double-click is broken:** In Multi-Pane mode (`openFilesInPanes == true`), clicking a file in [EditorSidebarView.swift](../../../Editor/Sources/EditorUI/EditorSidebarView.swift) replaces the active pane on single click, and double-clicking does nothing because file rows have no double-click handler (`openFileInNewPane` exists only in the context menu). Users expect Finder/`Files`-style sidebar behavior in Pane mode: single-click selects the row, and double-click (or `Return`) opens the file in a new pane alongside already-open files.
2. **Inconsistent search chrome across the suite:** `Files` and `CommandCenter` both place a centered `DotfilesSearchContainer` in `DotfilesTopBar`. `Editor` still leaves the center slot empty with a trailing magnifying-glass button that toggles a separate bar. Moving Editor's search field into `DotfilesTopBar`'s center slot unifies the suite's header bar while keeping match navigation and Replace accessible.
3. **No built-in Markdown preview:** Editing `.md`/`.markdown`/`.mdx` files requires switching to another app to verify formatting. Adding a live, native side-by-side Markdown Viewer directly in Editor—with non-destructive layout preservation in Pane mode and tabbed-left preservation in Tab mode—keeps writing and reading in one window.

## Goals, Non-Goals & Anti-Goals

### Goals
- **Sidebar Pane-mode selection & double-click:**
  - In **Pane mode** (`openFilesInPanes == true`):
    - Single-clicking a file row selects it in the sidebar (`selectedRowID`, `selectedFilePath`, `selectedFolderPath`) without replacing the active pane.
    - Double-clicking a file row opens it in a new pane via `openFileInNewPane(at:focusNewPane:true)` (filling the sole empty Untitled pane if applicable, or focusing the pane where that file is already open).
    - Pressing `Return`/`Enter` on a selected file row in sidebar keyboard navigation matches double-click (`openFileInNewPane`).
    - Single-clicking a folder row or its disclosure chevron still expands/collapses it.
  - In **Tab mode** (`openFilesInPanes == false`):
    - Single-clicking a file row continues opening/focusing it as a tab in the active pane (`openFile`). Double-clicking safely focuses the same tab without duplicating it.
  - Context menus (`Open`, `Open in Split Pane`, `Reveal in Finder`, `Copy Path`) continue working on all rows.
- **Centered header search bar:**
  - Place `DotfilesSearchContainer(text: $store.searchQuery, placeholder: "Find in file", ...)` in `DotfilesTopBar`'s `center:` slot (`frame(minWidth: 150, idealWidth: 220, maxWidth: 260)`), removing the trailing magnifying-glass toggle button.
  - Highlight matches in `CodeTextView` whenever the pane is active and `!store.searchQuery.isEmpty` (not gated on a manual bar-visibility flag).
  - Automatically reveal the slim `EditorFindBarView` sub-bar below the top bar whenever `!store.searchQuery.isEmpty || store.isReplaceVisible`, containing match counter (`1/5` or `0/0 · No matches`), Previous (`⇧⌘G`) / Next (`⌘G`) buttons, Replace toggle (`⌥⌘F`), Replace input + `Replace` + `All` buttons (when expanded), and Close (`xmark`) button (which clears `searchQuery` and hides Replace).
  - `⌘F` focuses the centered search bar; `⌥⌘F` reveals Replace and focuses Replace (or search if query is empty); `Return` in the search field advances to the next match; changing `searchQuery` resets `activeSearchMatchIndex = 0`; pressing `Esc` in the search field clears the query (and closes Replace if empty).
- **Markdown Viewer mode:**
  - Add a `DotfilesIconButton` in `EditorTopBarView`'s trailing utility group directly **between Word Wrap (`text.word.spacing`) and Tab/Pane Open Mode (`rectangle.split.3x1` / `rectangle.stack`)**, plus a `View → Toggle Markdown Preview` (`⇧⌘M`) menu item.
  - **Button enablement:** Enabled only when the active tab is Markdown (`effectiveLanguage == .markdown`, covering `.md`, `.markdown`, `.mdx`, and explicit Markdown language override) **or** while the Markdown Viewer is currently open (so clicking it again toggles the viewer closed). Disabled (`0.42` opacity) otherwise.
  - **Pane mode layout (`openFilesInPanes == true`):** Opening the viewer activates a non-destructive `MarkdownPreviewSession` (preserving `rootNode`, `panes`, split ratios, and `zoomedPaneID` untouched). Regardless of the prior layout (1-pane, horizontal/vertical splits, 3-pane, Quad, or zoomed), the active pane holding the Markdown file moves to the **left pane** and the **Markdown Viewer** opens as the **right pane** with a draggable divider (double-click resets to 50/50). All other panes stay mounted (hidden, hit-testing disabled) and restore cleanly to their exact prior layout and zoom state when the viewer closes.
  - **Tab mode layout (`openFilesInPanes == false`):** Opening the viewer keeps the active tabbed pane intact on the **left** (tab bar and all tabs preserved) and opens the **Markdown Viewer** pane on the **right** with the same draggable divider. Closing the viewer restores the prior layout.
  - **Live native Markdown rendering:** Zero-dependency `MarkdownDocumentParser` in `EditorCore` + `MarkdownPreviewView` in `EditorUI` rendering headings (H1–H6, ATX & Setext), paragraphs, fenced/indented code blocks (syntax-highlighted via existing `SyntaxHighlighter`), GFM pipe tables with column alignment, nested blockquotes, ordered/unordered/task lists, horizontal rules, inline styles (`**bold**`, `*italic*`, `` `code` ``, `~~strike~~`, clickable links via `AttributedString(markdown:)`), and local relative images resolved against the file's directory. Scales with `store.fontSize` and themes cleanly across all 14 `DotfilesThemePalette` palettes.

### Non-Goals
- Bidirectional line-to-block scroll synchronization between source editor and preview.
- Executing raw HTML/JavaScript, Mermaid diagrams, or LaTeX math inside Markdown preview.
- Adding third-party SPM dependencies or linking `WebKit`.
- Modifying `Files` or `CommandCenter` top bars (they already have centered search bars).
- Modifying `EmbeddedEditorView` inside `Files.app` (must remain API-compatible and unaffected).

### Anti-Goals
- Destroying or mutating the user's multi-pane split tree, ratios, or unsaved buffers when toggling Markdown Preview.
- Introducing SwiftUI `@State` macros (breaks macOS 27 CommandLineTools build compatibility used in this repo).
- Adding single-click delay or visual flicker when distinguishing single- vs. double-click in the sidebar.
- Regressing WCAG >= 4.5:1 contrast on any of the 14 palettes in `fixtures/palettes.json`.

## Constraints

- **Platform & Toolchain:** Swift 6 (`swift-tools-version: 6.0`), macOS 15+, Apple system frameworks only, zero external SPM dependencies.
- **Zero SwiftUI `@State` macros:** All view/interaction state must live in `@Observable` models (`EditorWorkspaceStore`, `EditorSidebarModel`, etc.) or `@StateObject` (`DotfilesHoverModel`).
- **Cross-package compatibility:** `FilesUI` imports `EditorCore` and `EditorUI` for `EmbeddedEditorView`. All public signatures used by `Files` must remain compatible and `Files` must continue passing `swift test`.
- **Accessibility & Motion:** Respect `accessibilityReduceMotion`, `accessibilityReduceTransparency`, Full Keyboard Access responder rules, and WCAG >= 4.5:1 contrast across all 14 palettes.

## Approaches Considered

### Markdown Viewer Rendering
1. **Selected — Native SwiftUI + `EditorCore` Markdown Block Renderer:**
   - Pure Swift 6 `MarkdownDocumentParser` in `EditorCore` parsing CommonMark/GFM block structures, paired with Foundation's `AttributedString(markdown:)` (inline-only) and existing `SyntaxHighlighter` for fenced code blocks.
   - Rendered in a native SwiftUI `MarkdownPreviewView` styled directly from `DotfilesThemePalette` with `.textSelection(.enabled)`.
   - *Why selected:* Zero external dependencies, zero WebKit subprocess memory/startup latency, instant live updates on edits, automatic sync across all 14 themes, and unit-testable parsing/contrast in `EditorCoreTests`. Raw HTML tags render safely as text rather than executing HTML/CSS.
2. **Rejected — `WKWebView` HTML/CSS Renderer:**
   - Converts Markdown to HTML with theme CSS inside a `WKWebView`.
   - *Why rejected:* Spins up a separate `WebContent` process (~50–100 MB + initial load flash), requires JS/DOM diffing to avoid scroll-jump during live typing, and pulls `WebKit` into `EditorUI` (which `Files` also links).

### Sidebar Double-Click Handling
1. **Selected — Sidebar-Level AppKit Mouse Bridge + Row Frame Registry (mirroring `Files`'s `TreeBrowserMouseBridge`):**
   - Lightweight passive frame anchors on visible rows (`hitTest -> nil`) paired with a single sidebar-level `NSEvent` local monitor reading `event.clickCount` directly at `leftMouseDown` (skipping the disclosure chevron hit region and interactive AppKit controls).
   - *Why selected:* SwiftUI `Button` fires immediately on click 1 and conflicts with `.onTapGesture(count: 2)` on macOS. An AppKit `clickCount` bridge guarantees crisp single-click selection and reliable double-click open with zero gesture conflicts, matching `Files`.
2. **Rejected — Stacked SwiftUI `Button` / `.onTapGesture(count: 2)`:**
   - Unreliable on macOS inside `ScrollView`/`LazyVStack`, conflicts with single-click button actions and context menus, and introduces double-click disambiguation lag.

### Markdown Viewer Layout Preservation
1. **Selected — Non-Destructive `MarkdownPreviewSession` Overlay in `EditorPaneWorkspaceView` (mirroring `Files`'s `EmbeddedEditorSession`):**
   - Keep `rootNode` and `panes` intact. When `markdownPreviewSession != nil`, `EditorPaneWorkspaceView` lays out `session.sourcePaneID` on the left, `MarkdownPreviewView` on the right, and a draggable `EditorMarkdownDividerHandle` between them, hiding all other panes with `opacity(0)` and `allowsHitTesting(false)`.
   - *Why selected:* Restores any multi-pane topology (2-split, 3-pane, Quad, custom ratios, zoom state) losslessly on close, preserves every pane's undo stack and scroll position, and works identically in Tab mode (keeping the tabbed pane on the left).

## Detailed Design

### 1. Sidebar Single-Click vs. Double-Click & `openFileInNewPane`
- **Mouse handling (`EditorSidebarView.swift` + `EditorAppKitBridges.swift`):**
  - Add `EditorSidebarRowRegistry`, `EditorSidebarRowFrameAnchor`, and `EditorSidebarMouseBridge` following the exact pattern in `Files/Sources/FilesUI/AppKitBridges.swift`.
  - Keep the folder disclosure chevron as an interactive `Button` (excluded from the row-body mouse bridge via chevron hit-region check).
  - Replace the file/folder row body `Button` with a plain styled row surface + `.accessibilityElement` / `.accessibilityAction(named: "Open")` so the sidebar mouse bridge owns single- and double-click cleanly:
    - **Folder row (single-click on body or chevron):** Selects folder row (`selectedRowID`, `selectedFolderPath`) and toggles expansion (`toggleExpand`).
    - **File row in Pane mode (`store.openFilesInPanes == true`):**
      - Single-click (`clickCount == 1`): Sets `selectedRowID = row.id`, `selectedFilePath = node.id`, `selectedFolderPath = parentDir`. Does **not** open or replace the active pane.
      - Double-click (`clickCount >= 2`): Selects the row and calls `store.openFileInNewPane(at: node.url, focusNewPane: true)`.
    - **File row in Tab mode (`store.openFilesInPanes == false`):**
      - Single-click (`clickCount == 1`): Selects the row and calls `store.openFile(at: node.url)`.
      - Double-click (`clickCount >= 2`): Focuses the already-opened tab (no duplicate).
  - Right-click context menu remains attached (selecting the row on right-click is fine; `Open`, `Open in Split Pane`, `Reveal in Finder`, `Copy Path`). Note: In Pane mode, context menu `Open` calls `openFileInActivePane(at:)` while `Open in Split Pane` calls `openFileInNewPane(at:focusNewPane:true)`.
- **Keyboard activation (`EditorSidebarModel.activateSelectedRow`):**
  - When `store.openFilesInPanes == true` on a file row, call `store.openFileInNewPane(at: row.node.url, focusNewPane: true)` (matching double-click).
- **`EditorWorkspaceStore.openFileInNewPane(at:focusNewPane:)` behavior:**
  - If Markdown Preview is open in Pane mode, close the preview session first so the new pane splits into the restored layout cleanly.
  - Check if `std` is already open in **any** pane (`panes.first(where: { $0.activeTab.fileURL == std })`):
    - When invoked from sidebar double-click / `activateSelectedRow` (default deduplicating behavior): focus that existing pane (no accidental duplicate of the active pane's file).
    - Keep an `allowDuplicateActivePane: Bool = false` parameter (passed as `true` for explicit context-menu `"Open in Split Pane"` if desired, or `false` everywhere — defaulting to `false` prevents accidental duplicates on double-click while `⌘D` Split Horizontally handles intentional same-file splits).
  - If there is only 1 pane with a single clean, empty, untitled tab, replace it in place (`openFileInActivePane`).
  - Otherwise create a new pane and split `activePane` horizontally (or balanced when appropriate; keeping existing `rootNode.splitting(paneID: activePane.id, axis: .horizontal, newPaneID: newPane.id)` matches existing behavior).

### 2. Centered Header Search Bar & Dynamic Find/Replace Sub-Bar
- **`EditorTopBarView.swift`:**
  - Remove the trailing `magnifyingglass` `DotfilesIconButton`.
  - Populate `DotfilesTopBar`'s `center:` closure with:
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
  - Trailing cluster becomes: `[Layout Controls Pill (Split H, Split V, Quad | Zoom)]` + `[Word Wrap, Markdown Preview, Tabs/Panes, Save]`.
- **`EditorRootView.swift` & `EditorFindBarView`:**
  - Show `EditorFindBarView` when `store.isFindBarVisible` — defined/maintained automatically:
    - Make `store.shouldShowFindSubBar` computed as `!store.searchQuery.isEmpty || store.isReplaceVisible`.
    - Inside `EditorFindBarView`, remove the duplicate `DotfilesSearchContainer` for `searchQuery` (since search lives in the header bar!). Instead show:
      - Match counter badge (`1/5` when matches exist; `0/0 · No matches` in orange when query is non-empty and 0 matches; `"Find & Replace"` muted label when query is empty and Replace is open).
      - Previous (`chevron.up`) and Next (`chevron.down`) match buttons.
      - `Replace` toggle button (`SuiteButtonStyle(.secondary, size: .compact, ..., isActive: store.isReplaceVisible)`).
      - When `store.isReplaceVisible`: `DotfilesSearchContainer` for `$store.replaceQuery`, `Replace` button, and `All` button.
      - `Spacer` + Close (`xmark`) button calling `store.closeFindBar()` (which clears `searchQuery = ""`, sets `isReplaceVisible = false`, and keeps `isFindBarVisible = false`).
- **`EditorWorkspaceStore` search state:**
  - Add `didSet` on `searchQuery` resetting `activePane.activeTab.activeSearchMatchIndex = 0` when `searchQuery != oldValue`.
  - `focusSearch()` increments `searchFocusTrigger &+= 1` (focusing the always-mounted top bar search field).
  - `focusReplace()` sets `isReplaceVisible = true` and triggers `replaceFocusTrigger` (or `searchFocusTrigger` if `searchQuery.isEmpty`).
  - `closeFindBar()` clears `searchQuery = ""` and sets `isReplaceVisible = false`.
  - `EditorPaneContainerView` passes `searchQuery: isActive ? store.searchQuery : ""` to `CodeTextView` so live highlighting activates immediately as you type in the header search bar.

### 3. Markdown Viewer Mode & Layout Architecture
- **Top bar button (`EditorTopBarView.swift`):**
  - Placed in trailing utility `HStack(spacing: 2)` strictly between **Word Wrap** (`text.word.spacing`) and **Open Mode** (`rectangle.split.3x1` / `rectangle.stack`).
  - Icon: `book.pages`, `size: .toolbar`, `iconSize: 12`, `surface: .bgDim`.
  - `isActive: store.isMarkdownPreviewOpen`.
  - `isEnabled`: `store.canToggleMarkdownPreview` (`store.isMarkdownPreviewOpen || store.activePane.activeTab.isMarkdown`).
  - Tooltip: `store.isMarkdownPreviewOpen ? "Close Markdown Preview (⇧⌘M)" : (activeTab.isMarkdown ? "Markdown Preview (⇧⌘M)" : "Markdown Preview (open a Markdown file to enable)")`.
  - While `store.isMarkdownPreviewOpen` is true, disable `Split H`, `Split V`, `Quad`, and `Zoom` buttons in the top bar (and corresponding menu items in `EditorAppDelegate.validateMenuItem`) to protect the saved layout, matching `Files`.
- **Tab Markdown detection (`EditorTabModel`):**
  - Add computed `public var isMarkdown: Bool { effectiveLanguage == .markdown }`.
- **Session state (`EditorWorkspaceStore`):**
  - Add `MarkdownPreviewSession`:
    ```swift
    public struct MarkdownPreviewSession: Equatable, Sendable {
        public let sourcePaneID: UUID
        public var previewTabID: UUID
        public let previousZoomedPaneID: UUID?
    }
    ```
  - Properties on `EditorWorkspaceStore`:
    - `public var markdownPreviewSession: MarkdownPreviewSession?`
    - `public var markdownPreviewSplitRatio: Double = 0.5`
    - `public var hoveredMarkdownDivider: Bool = false`
    - `public var isDraggingMarkdownDivider: Bool = false`
    - `public var activeMarkdownDividerDragStartRatio: Double = 0.5`
    - `public var isMarkdownPreviewOpen: Bool { markdownPreviewSession != nil }`
    - `public var canToggleMarkdownPreview: Bool { isMarkdownPreviewOpen || activePane.activeTab.isMarkdown }`
    - `public var previewedMarkdownTab: EditorTabModel?`: resolves `previewTabID` within `sourcePane` (auto-syncing to `sourcePane.activeTab` whenever `sourcePane.activeTab.isMarkdown`).
  - **Opening (`toggleMarkdownPreview()` / `openMarkdownPreview()`):**
    - Guard `activePane.activeTab.isMarkdown`.
    - Record `previousZoomedPaneID = zoomedPaneID` and set `markdownPreviewSession = MarkdownPreviewSession(sourcePaneID: activePane.id, previewTabID: activePane.activeTab.id, previousZoomedPaneID: previousZoomedPaneID)` inside `DotfilesMotion.withReducedMotion(..., animation: DotfilesMotion.springStandard)`.
    - Reset `markdownPreviewSplitRatio = 0.5` (or keep user's last split ratio during the window session—preserving `markdownPreviewSplitRatio` across open/close in the same window is nice; default `0.5`).
  - **Closing (`closeMarkdownPreview()`):**
    - Inside `DotfilesMotion.withReducedMotion(..., animation: DotfilesMotion.springStandard)`: restore `zoomedPaneID = session.previousZoomedPaneID`, set `markdownPreviewSession = nil`, ensure `activePaneID` stays on `session.sourcePaneID` (if still present).
  - **Synchronization & auto-close guards:**
    - When `sourcePane.selectTab(id:)` or `openFile(at:)` selects a tab in Tab mode: if the new active tab `isMarkdown`, update `markdownPreviewSession?.previewTabID = newTab.id`; if non-Markdown, keep `previewTabID` pinned so briefly checking another tab preserves the preview.
    - When a tab is closed (`closeTab`, `closeOtherTabs`) or replaced (e.g. `openFileInActivePane` replaces the previewed tab with a non-Markdown file, or last tab becomes Untitled):
      - If `sourcePane` still exists and `sourcePane.activeTab.isMarkdown`, switch `previewTabID` to `sourcePane.activeTab.id`.
      - Else if `previewTabID` is no longer in `sourcePane.tabs` (or its `isMarkdown` became `false` because the user manually switched language override away from Markdown), automatically call `closeMarkdownPreview()`.
    - When `toggleOpenFilesInPanes()` is called while preview is open: close the preview first (`closeMarkdownPreview()`), then toggle open mode cleanly.
    - When `closePane(id:)` closes `sourcePaneID`: close the preview first.
    - **`⌘W` (`File → Close Tab or Pane`) while preview is open (designer call, matching `Files`):** `EditorAppDelegate.menuClose()` / `closeActiveTabOrPane()` dismisses the Markdown Preview session first and restores the layout, leaving the underlying Markdown document/pane intact (pressing `⌘W` again, or clicking the left tab/pane's `xmark` button directly, closes the document/pane as usual).
    - **Clicking links inside Markdown Preview (designer call):**
      - External links (`http`, `https`, `mailto`) open via `NSWorkspace.shared.open`.
      - Relative local file links (any existing local file—`.md`, `.swift`, etc., resolved relative to `tab.fileURL?.deletingLastPathComponent()`) route through `store.openFile(at:)`: in **Tab mode**, this opens/focuses the linked file as a tab in `sourcePane` (updating preview live if it's Markdown, or keeping the current Markdown preview pinned if non-Markdown); in **Pane mode**, this closes Markdown Preview (restoring the layout) and opens the linked file in a new pane cleanly without clobbering `sourcePane`.
    - Escape key (`EditorAppDelegate.handleLocalKeyDown`): keep existing Escape-restores-zoom behavior; do not hijack Escape while editing inside the Markdown editor (`NSTextView`).
- **Workspace Layout (`EditorPaneWorkspaceView.swift`):**
  - Mirror `Files/Sources/FilesUI/PaneWorkspaceView.swift`'s `embeddedSession` geometry:
    - When `let previewSession = store.markdownPreviewSession`:
      - Compute `leftRect` (`width = round((innerSize.width - 6) * clampedRatio)`) and `rightRect` (`x = leftW + 6, width = remaining`).
      - For `ForEach(store.panes)`:
        - Pane with `pane.id == previewSession.sourcePaneID` renders at `leftRect` (with all its tabs intact in Tab mode, or its single Markdown document in Pane mode).
        - Every other pane in `store.panes` stays mounted at its underlying `layout.paneRects[pane.id]` with `isHiddenByZoom = true` (`opacity(0)`, `scaleEffect(0.97)`, `allowsHitTesting(false)`).
      - Render `EditorMarkdownPreviewPaneView(store: store, tab: previewTab, theme: theme)` at `rightRect` (`zIndex(55)`).
      - Render `EditorMarkdownDividerHandle` at `x = leftW` (`zIndex(60)`), supporting drag resize (clamped `0.15...0.85`) and double-click reset to `0.5`.
      - Hide underlying split dividers and disable pane drag-to-swap while `previewSession != nil`.
- **Native Markdown Parser (`Editor/Sources/EditorCore/MarkdownParser.swift`):**
  - Pure Swift 6 `Sendable` AST:
    - `MarkdownBlock`:
      - `.heading(level: Int, text: String)`
      - `.paragraph(text: String)`
      - `.codeBlock(language: String?, code: String)`
      - `.blockquote(blocks: [MarkdownBlock])`
      - `.list(items: [MarkdownListItem])` (each item has `marker: MarkdownListMarker` — `.bullet`, `.ordered(Int)`, `.task(checked: Bool)` — `text: String`, and nested `children: [MarkdownBlock]`)
      - `.table(headers: [String], alignments: [MarkdownTableAlignment], rows: [[String]])`
      - `.thematicBreak`
      - `.image(alt: String, source: String)` (standalone image paragraph `![alt](src)`)
    - `MarkdownDocumentParser.parse(_ markdown: String) -> [MarkdownBlock]`
    - Handles `\r\n` and `\n`, ATX headings (`#`–`######`, stripping optional trailing `#`s), Setext headings (`===`/`---`), fenced code blocks (`` ``` `` or `~~~`, matching fence length and unclosed EOF fence gracefully), 4-space indented code blocks, GFM pipe tables (with escaped pipes `\|` and `:---`/`:---:`/`---:` alignment), nested blockquotes, nested bullet/ordered/task lists, thematic breaks, and YAML frontmatter stripping or rendering as a subtle metadata code block (let's skip or render YAML frontmatter cleanly as a fenced `yaml` metadata block if closed with `---` at line 1).
- **Native Markdown Renderer (`Editor/Sources/EditorUI/MarkdownPreviewView.swift`):**
  - Pane container matching `EditorPaneContainerView` visual language (`paneRadius`, `cardBorderColor`, `bgColor`, 30pt header bar with `book.pages` icon, `"Preview · <tab.title>"`, dirty indicator if unsaved, and destructive `xmark` close button).
  - Body: vertical `ScrollView` with readable reading measure (`maxWidth: 820`, comfortable padding `20pt`) and `.textSelection(.enabled)`.
  - Debounced live parse (or direct lightweight parse cached by `(text, themeID, fontSize)` via an `@Observable` view model so large documents don't stall typing while small documents update immediately).
  - Inline text styling helper converting inline Markdown via `AttributedString(markdown:options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))` and walking runs to apply:
    - Inline code runs: monospaced editor font + `theme.bg2Color` background + `theme.fgOnBg2Color` (WCAG >= 4.5:1)
    - Link runs: `theme.statusForegroundColor(for: .blue)` + underline; tapping opens external `http`/`https`/`mailto` URLs via `NSWorkspace.shared.open`, or existing relative local files in Editor (see link behavior above).
    - Strong / emphasis / strikethrough preserving exact font size scaling from `store.fontSize`.
  - Code blocks: rounded card (`theme.bg1Color` + `theme.cardBorderColor`), optional language label + one-click Copy button, horizontal scroll for wide lines, syntax-colored using `SyntaxHighlighter.highlight(text:language:)` mapped through `CodeTextView.Coordinator.syntaxColor` (guaranteed WCAG >= 4.5:1 across all 14 palettes!).
  - Tables: horizontal-scroll wrapper, header row tinted `theme.bg1Color` with bold text, alternating row subtle tint, `theme.dividerColor` grid rules, proper leading/center/trailing column alignment.
  - Blockquotes: `3pt` `theme.accentColor.opacity(0.7)` leading bar, subtle `theme.bg1Color.opacity(0.45)` fill, recursive inner block rendering.
  - Lists: crisp bullets / monospaced numbers / SF Symbol checkboxes (`checkmark.square.fill` in green semantic color vs. `square` in muted color) with proper indentation for nested lists.
  - Images: resolves relative paths against `tab.fileURL?.deletingLastPathComponent()` (and `~/` expansion); displays `NSImage(contentsOf:)` scaled to fit width with rounded corners, or a clean subtle placeholder badge showing `alt` + source when missing/remote.
  - Status bar (24pt matching `EditorPaneContainerView`): word count + estimated read time (or `"Markdown Preview"` + block/word count) so left and right panes align cleanly bottom-to-bottom!

### What's Left to the Builder
- Exact spacing/typography scale ratios for H1–H6 relative to `store.fontSize` (keeping readable hierarchy and >= 4.5:1 contrast).
- Exact copy-button confirmation timing inside preview code blocks (e.g., 1200ms checkmark matching `copyActivePath`).
- Debounce threshold / caching details in `MarkdownPreviewView` (as long as typing in large files remains responsive and small files update live).
- Test fixture structure and edge-case unit test coverage in `EditorCoreTests`.

## Verification Plan
- Unit tests in `Editor/Tests/EditorCoreTests/EditorCoreTests.swift` covering:
  - Sidebar Pane-mode single-click selection vs. double-click / `activateSelectedRow` opening in a new pane, deduplication of already-open panes, and Tab-mode unchanged behavior.
  - Header search state (`searchQuery` updates resetting match index, `closeFindBar` clearing query & Replace, `shouldShowFindSubBar` logic).
  - `MarkdownDocumentParser` coverage (ATX/Setext headings, paragraphs, fenced & indented code blocks, GFM tables & alignments, nested blockquotes, bullet/ordered/task/nested lists, thematic breaks, standalone images, malformed/empty input).
  - `EditorWorkspaceStore` Markdown Preview lifecycle: button enablement (`isMarkdown`, `canToggleMarkdownPreview`), opening & restoring complex multi-pane layouts + zoom state in Pane mode, preserving tabs in Tab mode, live tab switching (Markdown vs. non-Markdown tab pinning), `⌘W` preview-first dismissal, relative link routing in Tab vs. Pane mode, auto-close when closing/replacing the previewed tab, and toggling Open Mode while preview is open.
  - WCAG >= 4.5:1 contrast verification across all 14 palettes for Markdown Preview text, inline code, links, headings, and code blocks.
- Run `bash tests/run-all.sh --swift-tests` (verifying all 6 packages including `Editor` and `Files`).
- Build release `Editor.app` via `./build-app.sh Editor --release` to verify full bundle compilation.
