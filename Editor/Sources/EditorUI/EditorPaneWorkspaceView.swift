import EditorCore
import SwiftUI

public struct EditorPaneWorkspaceView: View {
    @Bindable var store: EditorWorkspaceStore
    let theme: EditorThemePalette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(store: EditorWorkspaceStore, theme: EditorThemePalette) {
        self.store = store
        self.theme = theme
    }

    public var body: some View {
        GeometryReader { geo in
            let innerSize = CGSize(width: max(0, geo.size.width - 12), height: max(0, geo.size.height - 12))
            let activeTree = store.dragController.previewTree ?? store.rootNode
            let previewSession = store.markdownPreviewSession
            let isZoomed = store.isZoomed && previewSession == nil
            let layout = EditorLayoutGeometry.compute(
                node: activeTree,
                in: CGRect(origin: .zero, size: innerSize),
                gap: 6,
                zoomedPaneID: isZoomed ? store.zoomedPaneID : nil
            )
            let gap: CGFloat = 6
            let previewRatio = CGFloat(EditorSplitNode.clampRatio(store.markdownPreviewSplitRatio))
            let availablePreviewWidth = max(0, innerSize.width - gap)
            let leftPreviewWidth = (availablePreviewWidth * previewRatio).rounded(.toNearestOrAwayFromZero)
            let rightPreviewWidth = max(0, availablePreviewWidth - leftPreviewWidth)
            let leftPreviewRect = CGRect(x: 0, y: 0, width: leftPreviewWidth, height: innerSize.height)
            let rightPreviewRect = CGRect(x: leftPreviewWidth + gap, y: 0, width: rightPreviewWidth, height: innerSize.height)
            let previewDividerFrame = CGRect(x: leftPreviewWidth, y: 0, width: gap, height: innerSize.height)

            let draggingID = previewSession == nil ? store.dragController.draggingPaneID : nil
            let translation = store.dragController.dragTranslation

            ZStack(alignment: .topLeading) {
                if let draggingID, let slotRect = layout.paneRects[draggingID] {
                    RoundedRectangle(cornerRadius: DotfilesDesignTokens.paneRadius, style: .continuous)
                        .fill(theme.accentColor.opacity(0.12))
                        .overlay(
                            RoundedRectangle(cornerRadius: DotfilesDesignTokens.paneRadius, style: .continuous)
                                .strokeBorder(theme.accentColor.opacity(0.72), style: StrokeStyle(lineWidth: 2, dash: [7, 5]))
                        )
                        .frame(width: max(0, slotRect.width), height: max(0, slotRect.height))
                        .offset(x: slotRect.minX, y: slotRect.minY)
                        .animation(
                            DotfilesMotion.animation(DotfilesMotion.springStandard, reduceMotion: reduceMotion),
                            value: slotRect
                        )
                        .zIndex(1)
                }

                ForEach(store.panes, id: \.id) { pane in
                    let isBeingDragged = (pane.id == draggingID)
                    let isPreviewSource = previewSession?.sourcePaneID == pane.id
                    let isHiddenByPreview = previewSession != nil && !isPreviewSource
                    let isHiddenByZoom = isHiddenByPreview || (isZoomed && store.zoomedPaneID != pane.id)
                    let isZoomedTarget = isZoomed && store.zoomedPaneID == pane.id

                    let baseRect: CGRect = {
                        if isPreviewSource {
                            return leftPreviewRect
                        }
                        if isBeingDragged {
                            return store.dragController.baseRects[pane.id] ?? layout.paneRects[pane.id] ?? .zero
                        }
                        return layout.paneRects[pane.id] ?? .zero
                    }()
                    let originX = isBeingDragged ? (baseRect.minX + translation.width) : baseRect.minX
                    let originY = isBeingDragged ? (baseRect.minY + translation.height) : baseRect.minY

                    EditorPaneContainerView(
                        store: store,
                        pane: pane,
                        theme: theme,
                        isDraggingSelf: isBeingDragged,
                        isHiddenByZoom: isHiddenByZoom
                    )
                    .frame(width: max(0, baseRect.width), height: max(0, baseRect.height))
                    .scaleEffect(isBeingDragged ? 0.96 : (isHiddenByZoom ? 0.97 : 1.0))
                    .shadow(
                        color: isBeingDragged ? theme.adaptiveShadowColor(darkOpacity: 0.42, lightOpacity: 0.18) : .clear,
                        radius: isBeingDragged ? 24 : 0,
                        y: isBeingDragged ? 12 : 0
                    )
                    .opacity(isHiddenByZoom ? 0 : (isBeingDragged ? 0.96 : 1.0))
                    .allowsHitTesting(!isHiddenByZoom && (!store.dragController.isDragging || isBeingDragged))
                    .offset(x: originX, y: originY)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.94)))
                    .zIndex(isBeingDragged ? 100 : (pane.id == store.settlingPaneID ? 90 : (isPreviewSource || isZoomedTarget ? 50 : 10)))
                    .animation(
                        DotfilesMotion.animation(DotfilesMotion.springQuick, reduceMotion: reduceMotion),
                        value: isBeingDragged
                    )
                    .animation(
                        DotfilesMotion.animation(DotfilesMotion.springStandard, reduceMotion: reduceMotion),
                        value: isHiddenByZoom
                    )
                }

                if previewSession != nil, let previewTab = store.previewedMarkdownTab {
                    EditorMarkdownPreviewPaneView(
                        store: store,
                        tab: previewTab,
                        theme: theme
                    )
                    .frame(width: max(0, rightPreviewRect.width), height: max(0, rightPreviewRect.height))
                    .offset(x: rightPreviewRect.minX, y: rightPreviewRect.minY)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.98, anchor: .trailing)))
                    .zIndex(55)

                    EditorMarkdownDividerHandle(
                        frame: previewDividerFrame,
                        totalWidth: innerSize.width,
                        store: store,
                        theme: theme
                    )
                    .zIndex(60)
                }

                if !store.dragController.isDragging && !isZoomed && previewSession == nil {
                    ForEach(layout.dividers) { divider in
                        EditorSplitDividerHandle(divider: divider, store: store, theme: theme)
                            .zIndex(30)
                    }
                }
            }
            .frame(width: innerSize.width, height: innerSize.height, alignment: .topLeading)
            .background(
                EditorWorkspaceFrameReporter { provider in
                    store.workspaceWindowFrameProvider = provider
                }
            )
            .coordinateSpace(name: "editorWorkspace")
            .padding(6)
            .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
            .background(theme.bgDimColor)
            .onAppear {
                if store.workspaceSize != innerSize { store.workspaceSize = innerSize }
            }
            .onChange(of: geo.size) { _, newSize in
                let inner = CGSize(width: max(0, newSize.width - 12), height: max(0, newSize.height - 12))
                if store.workspaceSize != inner { store.workspaceSize = inner }
            }
        }
    }
}

private struct EditorMarkdownDividerHandle: View {
    let frame: CGRect
    let totalWidth: CGFloat
    @Bindable var store: EditorWorkspaceStore
    let theme: EditorThemePalette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isHovered = store.hoveredMarkdownDivider
        let isDragging = store.isDraggingMarkdownDivider
        let hitW = max(frame.width, 10)

        ZStack {
            Color.clear
                .contentShape(Rectangle())
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(isDragging || isHovered ? theme.accentColor.opacity(0.85) : Color.clear)
                .frame(width: 2.5, height: max(24, frame.height * 0.25))
        }
        .frame(width: max(0, hitW), height: max(0, frame.height))
        .background(EditorCursorArea(.resizeLeftRight))
        .offset(x: frame.midX - max(0, hitW) / 2, y: frame.minY)
        .onHover { hovering in
            store.hoveredMarkdownDivider = hovering
        }
        .onTapGesture(count: 2) {
            DotfilesMotion.withReducedMotion(
                reduceMotion,
                animation: DotfilesMotion.springStandard
            ) {
                store.markdownPreviewSplitRatio = 0.5
            }
        }
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .named("editorWorkspace"))
                .onChanged { value in
                    if !store.isDraggingMarkdownDivider {
                        store.isDraggingMarkdownDivider = true
                        store.activeMarkdownDividerDragStartRatio = store.markdownPreviewSplitRatio
                    }
                    let avail = max(1, totalWidth - 6)
                    let deltaRatio = Double(value.translation.width / avail)
                    store.markdownPreviewSplitRatio = EditorSplitNode.clampRatio(
                        store.activeMarkdownDividerDragStartRatio + deltaRatio
                    )
                }
                .onEnded { _ in
                    store.isDraggingMarkdownDivider = false
                }
        )
    }
}

private struct EditorSplitDividerHandle: View {
    let divider: EditorDividerGeometry
    @Bindable var store: EditorWorkspaceStore
    let theme: EditorThemePalette
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let isHovered = store.hoveredDividerID == divider.id
        let isDragging = store.activeDividerDragSplitID == divider.id
        let hitW: CGFloat = divider.axis == .horizontal ? max(divider.frame.width, 10) : divider.frame.width
        let hitH: CGFloat = divider.axis == .vertical ? max(divider.frame.height, 10) : divider.frame.height

        ZStack {
            Color.clear.contentShape(Rectangle())
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(isDragging || isHovered ? theme.accentColor.opacity(0.85) : Color.clear)
                .frame(
                    width: divider.axis == .horizontal ? 2.5 : max(24, divider.frame.width * 0.25),
                    height: divider.axis == .vertical ? 2.5 : max(24, divider.frame.height * 0.25)
                )
        }
        .frame(width: max(0, hitW), height: max(0, hitH))
        .background(EditorCursorArea(divider.axis == .horizontal ? .resizeLeftRight : .resizeUpDown))
        .offset(x: divider.frame.midX - max(0, hitW) / 2, y: divider.frame.midY - max(0, hitH) / 2)
        .onHover { h in
            if h { store.hoveredDividerID = divider.id } else if store.hoveredDividerID == divider.id { store.hoveredDividerID = nil }
        }
        .onTapGesture(count: 2) {
            DotfilesMotion.withReducedMotion(
                reduceMotion,
                animation: DotfilesMotion.springStandard
            ) {
                store.rootNode = store.rootNode.updatingRatio(splitID: divider.id, ratio: 0.5)
            }
        }
        .gesture(
            DragGesture(minimumDistance: 1, coordinateSpace: .named("editorWorkspace"))
                .onChanged { value in
                    if store.activeDividerDragSplitID != divider.id {
                        store.activeDividerDragSplitID = divider.id
                        store.activeDividerDragStartRatio = divider.ratio
                    }
                    let delta: Double = (divider.axis == .horizontal)
                        ? Double(value.translation.width / max(1, divider.containerBounds.width - 6))
                        : Double(value.translation.height / max(1, divider.containerBounds.height - 6))
                    store.rootNode = store.rootNode.updatingRatio(splitID: divider.id, ratio: store.activeDividerDragStartRatio + delta)
                }
                .onEnded { _ in store.activeDividerDragSplitID = nil }
        )
    }
}
