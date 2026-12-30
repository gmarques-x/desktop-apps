import AppKit
import CoreThemes
import DotfilesUI
import SwiftUI
import UniformTypeIdentifiers

/// Native macOS Themes manager window embedded inside Core.app, built on the unified 40pt toolbar + sidebar shell.
public struct ThemesView: View {
    @Bindable var model: ThemesViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    public init(model: ThemesViewModel) {
        self.model = model
    }

    public var body: some View {
        let theme = model.theme
        let _ = WallpaperThumbnailCache.shared.revision

        HStack(spacing: 0) {
            sidebarPane
                .frame(width: 224)
                .background(theme.bgDimColor)

            DotfilesDivider(theme: theme, axis: .vertical)

            VStack(spacing: 0) {
                DotfilesTopBar(theme: theme, leadingTrafficLightInset: 0, surface: .canvas) {
                    Text("Appearance")
                        .font(DotfilesTypography.pageTitle)
                        .tracking(-0.2)
                        .foregroundStyle(theme.fgOnBgColor)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.leading, 14)
                } trailing: {
                    HStack(spacing: 6) {
                        Picker("Filter themes", selection: $model.filter) {
                            ForEach(ThemeModeFilter.allCases) { filter in
                                Text(filter.label).tag(filter)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                        .controlSize(.small)
                        .frame(width: 136)
                        .accessibilityLabel("Filter themes by appearance")

                        DotfilesIconButton(
                            systemName: "arrow.clockwise",
                            tooltip: "Reload Themes",
                            accessibilityLabel: "Reload Themes",
                            size: .toolbar,
                            surface: .bg,
                            theme: theme
                        ) {
                            model.reloadCatalog()
                        }
                        .disabled(model.isApplying)

                        Button {
                            promptCreateThemeFromWallpaper()
                        } label: {
                            Label("New", systemImage: "plus")
                                .lineLimit(1)
                        }
                        .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
                        .fixedSize()
                        .disabled(model.isExtractingDraft)
                        .accessibilityLabel("New Theme")
                        .help("New Theme — create a custom theme from a wallpaper image")
                    }
                }

                detailContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(theme.bgColor)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .ignoresSafeArea(.container, edges: .top)
        .environment(\.dotfilesTheme, theme)
        .preferredColorScheme(theme.colorScheme)
        .tint(theme.accentColor)
        .foregroundStyle(theme.fgOnBgColor)
        .frame(minWidth: 640, minHeight: 460)
        .sheet(isPresented: Binding(
            get: { model.createDraft != nil },
            set: { if !$0 { model.dismissCreateDraft() } }
        )) {
            if let draft = model.createDraft {
                CreateThemeSheet(model: model, draft: draft)
                    .interactiveDismissDisabled(model.isSavingDraft)
            }
        }
        .confirmationDialog(
            "Delete Custom Theme?",
            isPresented: Binding(
                get: { model.pendingDeleteTheme != nil },
                set: { if !$0 { model.pendingDeleteTheme = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let target = model.pendingDeleteTheme {
                Button("Delete “\(target.name)”", role: .destructive) {
                    model.deleteCustomTheme(target)
                }
            }
            Button("Cancel", role: .cancel) {
                model.pendingDeleteTheme = nil
            }
        } message: {
            Text("This removes the custom theme and any unreferenced wallpapers copied for it. If it is currently active, Core will switch back to Everforest Dark.")
        }
        .confirmationDialog(
            "Delete Wallpaper?",
            isPresented: Binding(
                get: { model.pendingDeleteWallpaper != nil },
                set: { if !$0 { model.pendingDeleteWallpaper = nil } }
            ),
            titleVisibility: .visible
        ) {
            if let pending = model.pendingDeleteWallpaper {
                Button("Delete “\(pending.item.displayName)”", role: .destructive) {
                    model.removeWallpaper(pending.item, fromThemeID: pending.themeID)
                }
            }
            Button("Cancel", role: .cancel) {
                model.pendingDeleteWallpaper = nil
            }
        } message: {
            Text("This permanently removes “\(model.pendingDeleteWallpaper?.item.displayName ?? "wallpaper")” from this theme's wallpaper shelf.")
        }
    }

    // MARK: - Sidebar

    private var sidebarPane: some View {
        let theme = model.theme
        return VStack(spacing: 0) {
            DotfilesWindowDragArea()
                .frame(height: DotfilesDesignTokens.toolbarHeight)

            DotfilesSidebarBrandHeader(
                title: "Themes",
                systemImage: "paintpalette",
                theme: theme
            )
            .padding(.horizontal, 14)
            .padding(.top, 4)
            .padding(.bottom, 10)

            if model.filteredAllThemes.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "paintpalette")
                        .font(.title3)
                        .foregroundStyle(theme.fgMutedColor)
                        .accessibilityHidden(true)
                    Text("No \(model.filter.label) Themes")
                        .font(DotfilesTypography.bodyMedium)
                        .foregroundStyle(theme.fgOnBgDimColor)
                    Text("Switch filters or drop a wallpaper below to create one.")
                        .font(DotfilesTypography.secondary)
                        .foregroundStyle(theme.fgMutedColor)
                        .multilineTextAlignment(.center)
                    if model.filter != .all {
                        Button("Show All") {
                            model.filter = .all
                        }
                        .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
                    }
                }
                .padding(.horizontal, 14)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        if !model.filteredBuiltInThemes.isEmpty {
                            DotfilesSectionHeader("Built-in", style: .sidebar, theme: theme)
                                .padding(.horizontal, 10)
                                .padding(.top, 4)
                                .padding(.bottom, 3)

                            ForEach(model.filteredBuiltInThemes) { entry in
                                sidebarRow(for: entry)
                            }
                        }

                        if !model.filteredCustomThemes.isEmpty {
                            DotfilesSectionHeader("Custom", style: .sidebar, theme: theme)
                                .padding(.horizontal, 10)
                                .padding(.top, model.filteredBuiltInThemes.isEmpty ? 4 : 12)
                                .padding(.bottom, 3)

                            ForEach(model.filteredCustomThemes) { entry in
                                sidebarRow(for: entry)
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.bottom, 10)
                }
            }

            createThemeDropZone
        }
    }

    private func sidebarRow(for entry: ThemeEntry) -> some View {
        let theme = model.theme
        let isSelected = entry.id == model.selectedThemeID
        let isActive = entry.id == model.snapshot.activeThemeID
        let isDropTarget = model.targetedSidebarThemeID == entry.id
        let wallpaperCount = model.snapshot.wallpapers(for: entry.id).count
        let wallpaperText = wallpaperCount == 1 ? "1 wallpaper" : "\(wallpaperCount) wallpapers"

        return Button {
            model.selectedThemeID = entry.id
        } label: {
            HStack(spacing: 9) {
                HStack(spacing: 0) {
                    ThemesViewModel.color(fromHex: entry.bg)
                    ThemesViewModel.color(fromHex: entry.accentHex)
                    ThemesViewModel.color(fromHex: entry.fg)
                }
                .frame(width: 20, height: 18)
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .strokeBorder(theme.cardBorderColor, lineWidth: 0.75)
                )
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 1) {
                    Text(entry.name)
                        .font(isSelected || isActive ? DotfilesTypography.sidebarItemSelected : DotfilesTypography.sidebarItem)
                        .foregroundStyle(isSelected ? theme.sidebarSelectionFgColor : theme.fgOnBgDimColor)
                        .lineLimit(1)
                    if wallpaperCount > 1 {
                        Text("\(entry.mode.label) · \(wallpaperCount) wallpapers")
                            .font(.system(size: 10.5))
                            .foregroundStyle(theme.fgMutedColor)
                            .lineLimit(1)
                    } else if model.filter == .all {
                        Text(entry.mode.label)
                            .font(.system(size: 10.5))
                            .foregroundStyle(theme.fgMutedColor)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 4)

                if isActive {
                    Circle()
                        .fill(theme.statusForegroundColor(for: .green))
                        .frame(width: DotfilesDesignTokens.statusDotSize, height: DotfilesDesignTokens.statusDotSize)
                        .help("Active theme")
                        .accessibilityHidden(true)
                }
            }
            .padding(.vertical, 5)
            .padding(.horizontal, 9)
            .frame(minHeight: DotfilesDesignTokens.sidebarRowMinHeight)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.tileRadius, style: .continuous)
                    .fill(
                        isDropTarget
                            ? theme.accentColor.opacity(0.22)
                            : (isSelected ? theme.sidebarSelectionBgColor : Color.clear)
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.tileRadius, style: .continuous)
                    .strokeBorder(
                        isDropTarget ? theme.accentColor : Color.clear,
                        lineWidth: 1.5
                    )
            )
            .contentShape(RoundedRectangle(cornerRadius: DotfilesDesignTokens.tileRadius, style: .continuous))
        }
        .buttonStyle(
            DotfilesPlainFocusButtonStyle(
                theme: theme,
                cornerRadius: DotfilesDesignTokens.tileRadius,
                hoverTint: isSelected ? nil : theme.sidebarHoverColor
            )
        )
        .accessibilityLabel("\(entry.name), \(entry.mode.label), \(wallpaperText)\(isActive ? ", active" : "")")
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
        .onDrop(of: [.fileURL], isTargeted: Binding(
            get: { model.targetedSidebarThemeID == entry.id },
            set: { targeted in
                if targeted {
                    model.targetedSidebarThemeID = entry.id
                } else if model.targetedSidebarThemeID == entry.id {
                    model.targetedSidebarThemeID = nil
                }
            }
        )) { providers in
            ThemesViewModel.extractDroppedFileURLs(from: providers) { urls in
                model.importWallpapers(urls, intoThemeID: entry.id)
            }
            return true
        }
    }

    private func promptCreateThemeFromWallpaper() {
        model.pickImageFiles(allowMultiple: false, title: "Choose Wallpaper to Generate Theme") { urls in
            if let first = urls.first {
                model.beginCreateTheme(fromImageURL: first)
            }
        }
    }

    private var createThemeDropZone: some View {
        let theme = model.theme
        return Button {
            promptCreateThemeFromWallpaper()
        } label: {
            HStack(spacing: 8) {
                if model.isExtractingDraft {
                    ProgressView()
                        .controlSize(.small)
                        .frame(width: 16, height: 16)
                } else {
                    Image(systemName: model.isCreateDropTargeted ? "sparkles.rectangle.stack.fill" : "plus.viewfinder")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(theme.accentForegroundColor)
                        .accessibilityHidden(true)
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text(model.isExtractingDraft ? "Extracting Palette…" : "Create Theme")
                        .font(DotfilesTypography.controlStrong)
                        .foregroundStyle(theme.fgOnSurfaceRaisedColor)
                    Text(model.isExtractingDraft ? "Analyzing wallpaper colors" : "Drop wallpaper or click")
                        .font(.system(size: 10.5))
                        .foregroundStyle(theme.fgMutedColor)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                    .fill(model.isCreateDropTargeted ? theme.accentColor.opacity(0.18) : theme.surfaceRaisedColor)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.controlRadius, style: .continuous)
                    .strokeBorder(
                        model.isCreateDropTargeted ? theme.accentColor : theme.cardBorderColor,
                        style: StrokeStyle(lineWidth: model.isCreateDropTargeted ? 1.5 : 1, dash: [4, 3])
                    )
            )
        }
        .buttonStyle(DotfilesPlainFocusButtonStyle(theme: theme, cornerRadius: DotfilesDesignTokens.controlRadius))
        .disabled(model.isExtractingDraft)
        .opacity(model.isExtractingDraft ? 0.72 : 1.0)
        .accessibilityLabel(model.isExtractingDraft ? "Extracting palette from wallpaper" : "Create custom theme from wallpaper")
        .padding(.horizontal, 10)
        .padding(.top, 6)
        .padding(.bottom, 12)
        .onDrop(of: [.fileURL], isTargeted: $model.isCreateDropTargeted) { providers in
            guard !model.isExtractingDraft else { return false }
            ThemesViewModel.extractDroppedFileURLs(from: providers) { urls in
                if let first = urls.first {
                    model.beginCreateTheme(fromImageURL: first)
                }
            }
            return true
        }
    }

    // MARK: - Detail Pane

    @ViewBuilder
    private var detailContent: some View {
        let theme = model.theme
        if let entry = model.selectedTheme {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: DotfilesDesignTokens.detailSectionSpacing) {
                        detailHeader(for: entry)
                        heroPreview(for: entry)
                        paletteStrip(for: entry)
                        wallpaperShelf(for: entry)
                    }
                    .padding(DotfilesDesignTokens.detailPagePadding)
                }

                footerBar
            }
            .animation(
                DotfilesMotion.animation(.easeOut(duration: DotfilesMotion.quickDuration), reduceMotion: reduceMotion),
                value: model.statusNotice
            )
            .animation(
                DotfilesMotion.animation(.easeOut(duration: DotfilesMotion.quickDuration), reduceMotion: reduceMotion),
                value: model.isApplying
            )
        } else {
            VStack(spacing: 10) {
                Image(systemName: "paintpalette")
                    .font(.largeTitle)
                    .foregroundStyle(theme.fgMutedColor)
                    .accessibilityHidden(true)
                Text("No Themes Found")
                    .font(DotfilesTypography.pageTitle)
                    .foregroundStyle(theme.fgOnBgColor)
                Text("Could not locate themes/palettes.json in your dotfiles directory.")
                    .font(DotfilesTypography.body)
                    .foregroundStyle(theme.fgMutedColor)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private func detailHeader(for entry: ThemeEntry) -> some View {
        let theme = model.theme
        let stateDescription = model.isSelectedThemeActive ? "Current desktop theme" : "Preview only"

        return HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(entry.name)
                        .font(DotfilesTypography.heroTitle)
                        .tracking(-0.4)
                        .foregroundStyle(theme.fgOnBgColor)
                    if entry.isCustom {
                        Text("Custom")
                            .font(DotfilesTypography.secondary)
                            .foregroundStyle(theme.fgMutedColor)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .fill(theme.surfaceRaisedColor)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 5, style: .continuous)
                                    .strokeBorder(theme.cardBorderColor, lineWidth: 1)
                            )
                    }
                }
                Text("\(stateDescription) · \(entry.mode.label) · Accent: \(entry.accent.capitalized)")
                    .font(DotfilesTypography.secondary)
                    .foregroundStyle(theme.fgMutedColor)
            }

            Spacer(minLength: 12)

            if entry.isCustom {
                Button(role: .destructive) {
                    model.pendingDeleteTheme = entry
                } label: {
                    Label("Delete", systemImage: "trash")
                }
                .buttonStyle(SuiteButtonStyle(.dangerSubtle, size: .regular, theme: theme))
                .help("Delete custom theme")
                .accessibilityLabel("Delete custom theme \(entry.name)")
                .disabled(model.isApplying)
            }

            if model.isSelectedThemeActive && !model.isApplying {
                HStack(spacing: 10) {
                    HStack(spacing: 5) {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(theme.statusForegroundColor(for: .green))
                            .accessibilityHidden(true)
                        Text("Applied")
                            .font(DotfilesTypography.controlStrong)
                            .foregroundStyle(theme.fgOnBgColor)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Theme applied")

                    Button("Re-apply") {
                        model.applyTheme(id: entry.id)
                    }
                    .buttonStyle(SuiteButtonStyle(.secondary, size: .regular, theme: theme))
                    .accessibilityLabel("Re-apply \(entry.name)")
                }
            } else {
                Button {
                    model.applyTheme(id: entry.id)
                } label: {
                    if model.isApplying {
                        HStack(spacing: 6) {
                            ProgressView()
                                .controlSize(.small)
                            Text("Applying…")
                        }
                    } else {
                        Label("Apply Theme", systemImage: "checkmark")
                    }
                }
                .buttonStyle(SuiteButtonStyle(.primary, size: .regular, theme: theme))
                .disabled(model.isApplying)
            }
        }
    }

    private func heroPreview(for entry: ThemeEntry) -> some View {
        let theme = model.theme
        let activeWallpaper = model.selectedThemeActiveWallpaper
        let cachedImage = activeWallpaper.flatMap {
            WallpaperThumbnailCache.shared.cachedImage(for: $0.fileURL, maxPixelSize: 960)
        }

        return ZStack(alignment: .bottomLeading) {
            Color.clear
                .frame(maxWidth: .infinity)
                .frame(height: 214)
                .overlay {
                    if let nsImage = cachedImage {
                        Image(nsImage: nsImage)
                            .resizable()
                            .scaledToFill()
                            .allowsHitTesting(false)
                    } else {
                        LinearGradient(
                            colors: [
                                ThemesViewModel.color(fromHex: entry.bgDim),
                                ThemesViewModel.color(fromHex: entry.bg2)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                        .allowsHitTesting(false)
                    }
                }
                .clipped()
                .task(id: activeWallpaper?.fileURL) {
                    if let wp = activeWallpaper {
                        WallpaperThumbnailCache.shared.loadImage(for: wp.fileURL, maxPixelSize: 960)
                    }
                }

            if let wp = activeWallpaper {
                HStack(spacing: 6) {
                    Image(systemName: "photo")
                        .font(.caption2)
                        .accessibilityHidden(true)
                    Text(wp.displayName)
                        .font(DotfilesTypography.secondary.weight(.medium))
                    if wp.isBuiltIn {
                        Text("Built-in")
                            .font(.system(size: 10.5))
                            .opacity(0.85)
                    }
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(.black.opacity(0.62), in: Capsule())
                .padding(10)
                .allowsHitTesting(false)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                .strokeBorder(theme.cardBorderColor, lineWidth: 1)
                .allowsHitTesting(false)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Wallpaper preview for \(entry.name)\(activeWallpaper.map { ", \($0.displayName)" } ?? "")")
    }

    private func paletteStrip(for entry: ThemeEntry) -> some View {
        let theme = model.theme
        let swatches: [(String, String)] = [
            ("bg dim", entry.bgDim),
            ("bg", entry.bg),
            ("surface", entry.bg1),
            ("fg", entry.fg),
            ("red", entry.red),
            ("orange", entry.orange),
            ("yellow", entry.yellow),
            ("green", entry.green),
            ("aqua", entry.aqua),
            ("blue", entry.blue),
            ("purple", entry.purple)
        ]

        return VStack(alignment: .leading, spacing: 8) {
            DotfilesSectionHeader("Palette", style: .group, theme: theme)
                .padding(.horizontal, 1)

            HStack(spacing: 6) {
                ForEach(swatches, id: \.0) { label, hex in
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(ThemesViewModel.color(fromHex: hex))
                        .frame(maxWidth: .infinity)
                        .frame(height: 34)
                        .overlay(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .strokeBorder(theme.cardBorderColor, lineWidth: 0.75)
                        )
                        .help("\(label): \(hex)")
                        .accessibilityLabel("\(label) color \(hex)")
                }
            }
        }
    }

    private func wallpaperShelf(for entry: ThemeEntry) -> some View {
        let theme = model.theme
        let wallpapers = model.selectedThemeWallpapers
        let selectedID = model.selectedThemeActiveWallpaper?.id
        let columns = [GridItem(.adaptive(minimum: 144, maximum: 185), spacing: 12)]

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                DotfilesSectionHeader("Wallpapers", style: .group, theme: theme)
                Spacer()
                Text("Drop images here to add to \(entry.name)")
                    .font(DotfilesTypography.secondary)
                    .foregroundStyle(theme.fgMutedColor)
            }
            .padding(.horizontal, 1)

            DotfilesCardSurface(theme: theme, padding: 12) {
                LazyVGrid(columns: columns, spacing: 12) {
                    ForEach(wallpapers) { item in
                        wallpaperCard(item: item, isSelected: item.id == selectedID, themeID: entry.id)
                    }

                    addWallpaperCard(forThemeID: entry.id)
                }
            }
            .overlay(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                    .fill(model.isShelfDropTargeted ? theme.accentColor.opacity(0.12) : Color.clear)
                    .allowsHitTesting(false)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.cardRadius, style: .continuous)
                    .strokeBorder(
                        model.isShelfDropTargeted ? theme.accentColor : Color.clear,
                        lineWidth: 2
                    )
                    .allowsHitTesting(false)
            )
            .onDrop(of: [.fileURL], isTargeted: $model.isShelfDropTargeted) { providers in
                ThemesViewModel.extractDroppedFileURLs(from: providers) { urls in
                    model.importWallpapers(urls, intoThemeID: entry.id)
                }
                return true
            }
        }
    }

    private func wallpaperCard(item: WallpaperItem, isSelected: Bool, themeID: String) -> some View {
        let theme = model.theme
        let canDelete = !item.isBuiltIn && (
            !(model.selectedTheme?.isCustom ?? false) || model.selectedThemeWallpapers.count > 1
        )
        let cachedThumb = WallpaperThumbnailCache.shared.cachedImage(for: item.fileURL, maxPixelSize: 360)

        return ZStack(alignment: .topTrailing) {
            Button {
                model.selectWallpaper(item, forThemeID: themeID)
            } label: {
                VStack(alignment: .leading, spacing: 5) {
                    ZStack(alignment: .bottomLeading) {
                        Color.clear
                            .frame(height: 82)
                            .frame(maxWidth: .infinity)
                            .overlay {
                                if let thumb = cachedThumb {
                                    Image(nsImage: thumb)
                                        .resizable()
                                        .scaledToFill()
                                        .allowsHitTesting(false)
                                } else {
                                    Rectangle()
                                        .fill(theme.bg2Color)
                                        .allowsHitTesting(false)
                                }
                            }
                            .clipped()

                        if item.isBuiltIn {
                            Text("Default")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(.black.opacity(0.62), in: Capsule())
                                .padding(6)
                                .allowsHitTesting(false)
                        }
                    }
                    .clipShape(RoundedRectangle(cornerRadius: DotfilesDesignTokens.paneRadius, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: DotfilesDesignTokens.paneRadius, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: DotfilesDesignTokens.paneRadius, style: .continuous)
                            .strokeBorder(
                                isSelected ? theme.accentColor : theme.cardBorderColor,
                                lineWidth: isSelected ? 2 : 1
                            )
                            .allowsHitTesting(false)
                    )

                    HStack(spacing: 4) {
                        Text(item.displayName)
                            .font(DotfilesTypography.secondary.weight(isSelected ? .semibold : .regular))
                            .foregroundStyle(theme.fgOnSurfaceRaisedColor)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                        if isSelected {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.caption2)
                                .foregroundStyle(theme.accentForegroundColor)
                                .accessibilityHidden(true)
                        }
                    }
                }
            }
            .buttonStyle(DotfilesPlainFocusButtonStyle(theme: theme, cornerRadius: DotfilesDesignTokens.paneRadius))
            .accessibilityLabel("\(item.displayName)\(isSelected ? ", selected" : "")")
            .task(id: item.fileURL) {
                WallpaperThumbnailCache.shared.loadImage(for: item.fileURL, maxPixelSize: 360)
            }

            if canDelete {
                Button(role: .destructive) {
                    model.pendingDeleteWallpaper = PendingDeleteWallpaper(item: item, themeID: themeID)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white, .black.opacity(0.75))
                        .frame(
                            minWidth: DotfilesDesignTokens.inlineIconHitSize.width,
                            minHeight: DotfilesDesignTokens.inlineIconHitSize.height
                        )
                        .contentShape(Circle())
                }
                .buttonStyle(DotfilesPlainFocusButtonStyle(theme: theme, cornerRadius: 12))
                .padding(3)
                .help("Delete wallpaper…")
                .accessibilityLabel("Delete wallpaper \(item.displayName)")
            }
        }
        .contextMenu {
            Button("Select Wallpaper") {
                model.selectWallpaper(item, forThemeID: themeID)
            }
            if canDelete {
                Divider()
                Button("Delete Wallpaper…", role: .destructive) {
                    model.pendingDeleteWallpaper = PendingDeleteWallpaper(item: item, themeID: themeID)
                }
            }
        }
    }

    private func addWallpaperCard(forThemeID themeID: String) -> some View {
        let theme = model.theme
        return Button {
            model.pickImageFiles(allowMultiple: true, title: "Add Wallpaper to Theme") { urls in
                if !urls.isEmpty {
                    model.importWallpapers(urls, intoThemeID: themeID)
                }
            }
        } label: {
            VStack(spacing: 6) {
                Image(systemName: "photo.badge.plus")
                    .font(.system(size: 18, weight: .medium))
                    .foregroundStyle(theme.accentForegroundColor)
                    .accessibilityHidden(true)
                Text("Add Wallpaper")
                    .font(DotfilesTypography.control)
                    .foregroundStyle(theme.fgOnSurfaceRaisedColor)
                Text("Drop or browse")
                    .font(.system(size: 10.5))
                    .foregroundStyle(theme.fgMutedColor)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 104)
            .background(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.paneRadius, style: .continuous)
                    .fill(theme.bgColor.opacity(0.65))
            )
            .overlay(
                RoundedRectangle(cornerRadius: DotfilesDesignTokens.paneRadius, style: .continuous)
                    .strokeBorder(theme.cardBorderColor, style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
            )
        }
        .buttonStyle(DotfilesPlainFocusButtonStyle(theme: theme, cornerRadius: DotfilesDesignTokens.paneRadius))
        .accessibilityLabel("Add wallpaper to theme")
    }

    // MARK: - Footer Status Bar

    @ViewBuilder
    private var footerBar: some View {
        let theme = model.theme
        if model.isApplying || !model.targetStatuses.isEmpty || model.statusNotice != nil {
            VStack(spacing: 0) {
                DotfilesDivider(theme: theme)

                VStack(alignment: .leading, spacing: 6) {
                    if let notice = model.statusNotice {
                        HStack(spacing: 6) {
                            Image(systemName: noticeIcon(for: notice.tone))
                                .foregroundStyle(noticeColor(for: notice.tone))
                                .font(.caption)
                                .accessibilityHidden(true)
                            Text(notice.message)
                                .font(DotfilesTypography.secondary)
                                .foregroundStyle(theme.fgOnBgDimColor)
                                .lineLimit(2)
                            Spacer()
                            if let macosEv = model.targetStatuses["macos"],
                               macosEv.status == "warn",
                               macosEv.detail.localizedCaseInsensitiveContains("Full Disk Access"),
                               let url = CorePermission.fullDiskAccess.settingsURL {
                                Button("Open Full Disk Access") {
                                    NSWorkspace.shared.open(url)
                                }
                                .buttonStyle(SuiteButtonStyle(.secondary, size: .compact, theme: theme))
                            }
                            if !model.isApplying {
                                DotfilesIconButton(
                                    systemName: "xmark",
                                    tooltip: "Dismiss status",
                                    size: .inline,
                                    iconSize: 10.5,
                                    surface: .bgDim,
                                    theme: theme
                                ) {
                                    model.clearStatusFooter()
                                }
                            }
                        }
                    }

                    if !model.targetStatuses.isEmpty {
                        HStack(alignment: .top, spacing: 8) {
                            DotfilesFlowLayout(spacing: 6, lineSpacing: 6) {
                                ForEach(ThemesViewModel.orderedTargets, id: \.self) { target in
                                    if let ev = model.targetStatuses[target] {
                                        DotfilesStatusPill(
                                            target,
                                            semantic: targetSemantic(for: ev.status),
                                            systemImage: targetSymbol(for: ev.status),
                                            theme: theme
                                        )
                                        .help(ev.detail)
                                        .accessibilityLabel("\(target): \(ev.status)")
                                    }
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)

                            if model.statusNotice == nil && !model.isApplying {
                                DotfilesIconButton(
                                    systemName: "xmark",
                                    tooltip: "Dismiss status",
                                    size: .inline,
                                    iconSize: 10.5,
                                    surface: .bgDim,
                                    theme: theme
                                ) {
                                    model.clearStatusFooter()
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, DotfilesDesignTokens.detailPagePadding)
                .padding(.vertical, 9)
                .background(theme.bgDimColor)
            }
        }
    }

    private func noticeIcon(for tone: ThemesNotice.Tone) -> String {
        switch tone {
        case .info: return "info.circle.fill"
        case .success: return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .error: return "xmark.octagon.fill"
        }
    }

    private func noticeColor(for tone: ThemesNotice.Tone) -> Color {
        let theme = model.theme
        switch tone {
        case .info: return theme.statusForegroundColor(for: .blue)
        case .success: return theme.statusForegroundColor(for: .green)
        case .warning: return theme.statusForegroundColor(for: .yellow)
        case .error: return theme.statusForegroundColor(for: .red)
        }
    }

    private func targetSymbol(for status: String) -> String {
        switch status {
        case "done": return "checkmark"
        case "warn": return "exclamationmark"
        case "error": return "xmark"
        default: return "ellipsis"
        }
    }

    private func targetSemantic(for status: String) -> DotfilesSemanticColor {
        switch status {
        case "done": return .green
        case "warn": return .yellow
        case "error": return .red
        default: return .blue
        }
    }
}
