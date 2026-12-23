import AppKit
import DroppyKit
import SwiftUI
import UniformTypeIdentifiers

/// The Home dock page is a single-row 7-column grid of container-free widgets (88pt columns + 10pt
/// gaps = 676pt content / 720pt body). Non-editing shows live widgets directly on the island with
/// a pinned top-trailing circular wash Edit button; Edit mode shows top "Live Widgets / Icons & Folders"
/// pills, dashed outlines with minus badges & resize handles, stacked 1-column App/Folder slots, and
/// a full-width bottom shelf with trailing edge fade and fixed Cancel/Confirm buttons.
struct HomeShelfSection: View {
    let model: IslandModel
    let media: MediaController
    let outputs: AudioOutputController
    let timer: NotchTimer
    let calendar: CalendarMonitor

    @State private var store = WidgetShelfStore.shared
    @State private var pickerTab: PickerTab = .widgets
    @State private var selectedWidget: HomeWidget?
    @State private var renameText = ""
    @State private var resizeWidgetID: String?
    @State private var resizeOriginSpan: Int = 1
    @State private var liveResizeWidth: [String: CGFloat] = [:]
    @State private var draggingWidgetID: String?
    @FocusState private var renameFocused: Bool

    enum PickerTab { case widgets, icons }

    private enum ShelfEntry: Hashable {
        case newFolder
        case widget(HomeWidget)
    }

    private var shelfEntries: [ShelfEntry] {
        if pickerTab == .widgets {
            return WidgetShelfStore.builtInKeys.map { .widget(.builtin($0)) }
                + store.availableExtensions.map { .widget($0) }
        }
        return [.newFolder] + LaunchpadCatalog.allAppKeys().map { .widget(.app(key: $0)) }
    }

    private var contentWidth: CGFloat { model.openContentWidth - 2 * Metrics.padding }
    private var editing: Bool { store.isCustomizing }
    private let colW = DesignTokens.Size.widgetColumnWidth
    private let colGap = DesignTokens.Size.widgetColumnGap
    private let rowH = DesignTokens.Size.widgetRowHeight

    var body: some View {
        Group {
            if let folderID = model.openHomeFolderID, !editing, let folder = store.folders[folderID] {
                folderContents(folder)
            } else if let focused = model.focusedWidgetID, !editing,
                      let target = store.items.compactMap({ item -> (String, String)? in
                          if case .extensionWidget(let dropletID, let widgetID) = item, widgetID == focused {
                              return (dropletID, widgetID)
                          }
                          return nil
                      }).first {
                focusedExtensionCard(dropletID: target.0, widgetID: target.1)
            } else {
                homeContent
            }
        }
        .frame(width: contentWidth, alignment: .topLeading)
        .onAppear {
            syncEditing()
            WeatherMonitor.shared.refreshIfStale(force: true)
            calendar.recalculate(includeHomeWidget: true)
        }
        .onChange(of: store.isCustomizing) { _, _ in syncEditing() }
        .onChange(of: selectedWidget) { _, widget in
            if case .folder(let id) = widget, let folder = store.folders[id] {
                renameText = folder.name
            }
        }
        .onDisappear {
            if store.isCustomizing { store.cancelEditing() }
            NotificationCenter.default.post(name: Notification.Name("Allie.SetPanelTyping"), object: false)
            if model.isEditingWidgets { model.isEditingWidgets = false }
            model.onOpenLayoutChange?()
        }
        .animation(ReduceMotionObserver.shared.isReduced ? nil : Motion.open, value: editing)
        .animation(ReduceMotionObserver.shared.isReduced ? nil : Motion.open, value: model.homePlayerPanel)
    }

    private func syncEditing() {
        if model.isEditingWidgets != store.isCustomizing {
            model.isEditingWidgets = store.isCustomizing
        }
        DispatchQueue.main.async { [model] in
            model.onOpenLayoutChange?()
        }
    }

    // MARK: Home & Edit Mode

    private var homeContent: some View {
        VStack(alignment: .leading, spacing: DesignTokens.Spacing.section) {
            if editing {
                editTopPills
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }

            if store.items.isEmpty {
                emptyState
            } else {
                widgetGrid
            }

            if !editing, let panel = model.homePlayerPanel {
                HomePlayerControlPanel(panel: panel, model: model, media: media, outputs: outputs)
                    .frame(height: panel == .devices ? 154 : 122)
                    .transition(.asymmetric(insertion: .move(edge: .top).combined(with: .opacity),
                                             removal: .opacity))
            }

            if editing {
                editShelf
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
        .frame(width: contentWidth, height: model.openContentHeight, alignment: .topLeading)
        .overlay {
            if DesignTokens.layoutDebug {
                debugFrameOverlay(label: editing ? "EditHome" : "Home", color: .cyan)
            }
        }
    }

    private var editTopPills: some View {
        HStack(spacing: 12) {
            topModePill(title: "Live Widgets", symbol: "rectangle.3.group.fill", active: pickerTab == .widgets) {
                pickerTab = .widgets
                selectedWidget = nil
            }
            Spacer(minLength: 8)
            if selectedWidget != nil {
                Button {
                    selectedWidget = nil
                    renameFocused = false
                    NotificationCenter.default.post(name: Notification.Name("Allie.SetPanelTyping"), object: false)
                } label: {
                    Text("Done Editing Tile")
                        .font(DesignTokens.Fonts.widgetCaption)
                        .foregroundStyle(DesignTokens.Palette.textPrimary)
                        .padding(.horizontal, 10)
                        .frame(height: 26)
                        .background(DesignTokens.Palette.controlWash, in: Capsule())
                }
                .buttonStyle(FlatWashButtonStyle())
            } else {
                Text("\(store.usedColumns)/\(WidgetShelfStore.maxColumns)")
                    .font(DesignTokens.Fonts.widgetCaption.monospacedDigit())
                    .foregroundStyle(DesignTokens.Palette.textSecondary.opacity(
                        store.usedColumns >= WidgetShelfStore.maxColumns - 1 ? 0.9 : 0.45
                    ))
            }
            Spacer(minLength: 8)
            topModePill(title: "Icons & Folders", symbol: "square.grid.2x2.fill", active: pickerTab == .icons) {
                pickerTab = .icons
                selectedWidget = nil
            }
        }
        .frame(height: DesignTokens.Size.widgetEditPillsHeight)
    }

    private func topModePill(title: String, symbol: String, active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: symbol)
                    .font(.system(size: 12.5, weight: .semibold))
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
            }
            .foregroundStyle(.white.opacity(active ? 1 : 0.78))
            .padding(.horizontal, 16)
            .frame(height: DesignTokens.Size.widgetEditPillsHeight)
            .background(active ? DesignTokens.Palette.accent : DesignTokens.Palette.control, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(CushionButtonStyle())
    }

    private var emptyState: some View {
        Button {
            withIslandAnimation(Motion.open) {
                store.beginEditing()
                syncEditing()
            }
        } label: {
            VStack(spacing: 8) {
                Image(systemName: "square.grid.2x2")
                    .font(.system(size: 24, weight: .light))
                    .foregroundStyle(DesignTokens.Palette.textTertiary)
                Text("No widgets yet")
                    .font(DesignTokens.Fonts.emptyTitle)
                    .foregroundStyle(DesignTokens.Palette.textPrimary)
                Text(editing ? "Pick widgets or folders from the shelf below." : "Open Features → Widgets to add widgets.")
                    .font(DesignTokens.Fonts.emptyBody)
                    .foregroundStyle(DesignTokens.Palette.textSecondary)
            }
            .frame(maxWidth: .infinity)
            .frame(height: rowH)
            .overlay {
                if editing {
                    RoundedRectangle(cornerRadius: DesignTokens.Radius.card, style: .continuous)
                        .strokeBorder(DesignTokens.Palette.textSecondary.opacity(0.65),
                                      style: StrokeStyle(lineWidth: 1.2, dash: [6, 5]))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: Widget Row Grid

    private var widgetGrid: some View {
        let layout = store.rowLayout()
        let rowWidgetsCount = layout.rows.first?.placements.count ?? 1
        let isAlone = rowWidgetsCount == 1
        return VStack(alignment: .leading, spacing: colGap) {
            ForEach(Array(layout.rows.enumerated()), id: \.offset) { _, row in
                HStack(alignment: .top, spacing: colGap) {
                    ForEach(row.placements) { placement in
                        if let bottom = placement.bottomWidget {
                            stackedColumnSlot(top: placement.widget, bottom: bottom)
                        } else {
                            let targetWidth = liveResizeWidth[placement.widget.id] ?? spanWidth(placement.span)
                            widgetSlot(placement.widget, span: placement.span, width: targetWidth,
                                       height: rowH, isAlone: isAlone, isHalfHeight: false)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .frame(height: rowH)
                .overlay {
                    if DesignTokens.layoutDebug {
                        debugFrameOverlay(label: "Row(\(row.columns)col)", color: .yellow)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func spanWidth(_ span: Int) -> CGFloat {
        CGFloat(span) * colW + CGFloat(max(0, span - 1)) * colGap
    }

    private func stackedColumnSlot(top: HomeWidget, bottom: HomeWidget) -> some View {
        let halfH = floor((rowH - colGap) / 2)
        return VStack(spacing: colGap) {
            widgetSlot(top, span: 1, width: colW, height: halfH, isAlone: false, isHalfHeight: true)
            widgetSlot(bottom, span: 1, width: colW, height: halfH, isAlone: false, isHalfHeight: true)
        }
        .frame(width: colW, height: rowH, alignment: .top)
    }

    private func widgetSlot(_ widget: HomeWidget, span: Int, width slotWidth: CGFloat, height slotHeight: CGFloat,
                            isAlone: Bool, isHalfHeight: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: DesignTokens.Radius.card, style: .continuous)
        let selected = editing && selectedWidget == widget
        return ZStack(alignment: .topTrailing) {
            cardView(widget, span: span, cardWidth: slotWidth, cardHeight: slotHeight,
                     isAlone: isAlone, isHalfHeight: isHalfHeight)
                .frame(width: slotWidth, height: slotHeight)
                .clipShape(shape)
                .overlay {
                    if editing {
                        shape.strokeBorder(
                            selected ? DesignTokens.Palette.actionBlue.opacity(0.95)
                                     : DesignTokens.Palette.textSecondary.opacity(0.8),
                            style: StrokeStyle(lineWidth: selected ? 1.6 : 1.2, dash: selected ? [] : [5, 4])
                        )
                    }
                }
                .overlay {
                    if DesignTokens.layoutDebug {
                        debugFrameOverlay(label: "\(widget.id)[\(span)col]", color: .pink)
                    }
                }
                .contentShape(shape)
                .onTapGesture {
                    if editing {
                        handleEditTap(widget)
                    } else {
                        activate(widget)
                    }
                }
                .onLongPressGesture(minimumDuration: 0.45) {
                    guard !editing else { return }
                    withIslandAnimation(Motion.open) {
                        store.beginEditing()
                        syncEditing()
                    }
                }

            if editing {
                removeBadge(widget)
                    .offset(x: 4, y: -4)
                if !isHalfHeight {
                    resizeHandle(widget, span: span)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                        .offset(x: 3, y: 3)
                }
            }
        }
        .frame(width: slotWidth, height: slotHeight)
        .animation(ReduceMotionObserver.shared.isReduced ? nil : .interactiveSpring(response: 0.22, dampingFraction: 0.82), value: slotWidth)
        .modifier(EditOnlyWidgetDragModifier(
            enabled: editing,
            widgetID: widget.id,
            draggingWidgetID: $draggingWidgetID,
            onDropWidget: { draggedID in
                withIslandAnimation(Motion.open) {
                    store.move(draggedID, before: widget.id)
                }
                draggingWidgetID = nil
                syncEditing()
            }
        ))
        .contextMenu {
            if editing {
                ForEach(store.allowedSpans(for: widget).sorted(), id: \.self) { candidate in
                    Button {
                        withIslandAnimation(Motion.open) { store.setSpan(candidate, for: widget) }
                        syncEditing()
                    } label: {
                        if store.span(for: widget) == candidate {
                            Label(store.sizeLabel(for: candidate, widget: widget), systemImage: "checkmark")
                        } else {
                            Text(store.sizeLabel(for: candidate, widget: widget))
                        }
                    }
                    .disabled(!store.canSetSpan(candidate, for: widget))
                }
            } else {
                Button("Edit Widgets") {
                    withIslandAnimation(Motion.open) {
                        store.beginEditing()
                        syncEditing()
                    }
                }
            }
        }
    }

    private func debugFrameOverlay(label: String, color: Color) -> some View {
        GeometryReader { geo in
            Rectangle()
                .strokeBorder(color.opacity(0.9), lineWidth: 1)
                .overlay(alignment: .topLeading) {
                    Text("\(label) \(Int(geo.size.width))×\(Int(geo.size.height))")
                        .font(.system(size: 8.5, weight: .bold, design: .monospaced))
                        .foregroundStyle(color)
                        .padding(2)
                        .background(.black.opacity(0.75))
                }
                .onAppear {
                    Log.drag.notice("[LayoutDebug] \(label, privacy: .public): size=\(Int(geo.size.width))x\(Int(geo.size.height))")
                }
                .onChange(of: geo.size) { _, next in
                    Log.drag.notice("[LayoutDebug] \(label, privacy: .public): size=\(Int(next.width))x\(Int(next.height))")
                }
        }
        .allowsHitTesting(false)
    }

    private func removeBadge(_ widget: HomeWidget) -> some View {
        Button {
            withIslandAnimation(Motion.open) {
                store.remove(widget)
                if selectedWidget == widget { selectedWidget = nil }
            }
            syncEditing()
        } label: {
            Image(systemName: "minus.circle.fill")
                .font(.system(size: DesignTokens.Size.removeBadge, weight: .semibold))
                .symbolRenderingMode(.palette)
                .foregroundStyle(.white, DesignTokens.Palette.danger)
                .background(.black.opacity(0.65), in: Circle())
        }
        .buttonStyle(FlatWashButtonStyle())
        .accessibilityLabel("Remove \(store.title(for: widget)) widget")
    }

    private func resizeHandle(_ widget: HomeWidget, span: Int) -> some View {
        let allowed = store.allowedSpans(for: widget).sorted()
        let multi = allowed.count > 1
        let minAllowed = allowed.first ?? span
        let maxAllowed = allowed.filter { store.canSetSpan($0, for: widget) || $0 == span }.max() ?? span
        return Group {
            if multi {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(DesignTokens.Palette.textPrimary.opacity(0.85))
                    .frame(width: 22, height: 22)
                    .background(DesignTokens.Palette.controlWash, in: Circle())
                    .contentShape(Circle().inset(by: -8))
                    .gesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .global)
                            .onChanged { value in
                                if resizeWidgetID != widget.id {
                                    resizeWidgetID = widget.id
                                    resizeOriginSpan = store.span(for: widget)
                                }
                                let originW = spanWidth(resizeOriginSpan)
                                let minW = spanWidth(minAllowed)
                                let maxW = spanWidth(maxAllowed)
                                let rawW = min(max(originW + value.translation.width, minW), maxW)
                                liveResizeWidth[widget.id] = rawW

                                // Update underlying span continuously as cursor crosses column step midpoints
                                let step = colW + colGap
                                let target = resizeOriginSpan + Int((value.translation.width / step).rounded())
                                if target != store.span(for: widget), store.canSetSpan(target, for: widget) {
                                    withIslandAnimation(Motion.morph) {
                                        store.setSpan(target, for: widget)
                                    }
                                    syncEditing()
                                }
                            }
                            .onEnded { value in
                                let step = colW + colGap
                                let target = min(max(resizeOriginSpan + Int((value.translation.width / step).rounded()), minAllowed), maxAllowed)
                                withIslandAnimation(Motion.morph) {
                                    liveResizeWidth[widget.id] = nil
                                    if store.canSetSpan(target, for: widget) {
                                        store.setSpan(target, for: widget)
                                    }
                                }
                                resizeWidgetID = nil
                                syncEditing()
                            }
                    )
                    .help("Drag to resize widget")
            }
        }
    }

    private func handleEditTap(_ widget: HomeWidget) {
        switch widget {
        case .folder, .app:
            selectedWidget = widget
        default:
            selectedWidget = nil
        }
    }

    private func activate(_ widget: HomeWidget) {
        switch widget {
        case .folder(let id):
            guard store.folders[id] != nil else { return }
            withIslandAnimation(Motion.folder) { model.openHomeFolderID = id }
            model.onOpenLayoutChange?()
        case .app(let key):
            withIslandAnimation(Motion.open) { model.openAppKey(key) }
            model.onOpenLayoutChange?()
        default:
            break
        }
    }

    @ViewBuilder
    private func cardView(_ widget: HomeWidget, span: Int, cardWidth: CGFloat, cardHeight: CGFloat,
                          isAlone: Bool, isHalfHeight: Bool) -> some View {
        switch widget {
        case .builtin(let key):
            switch key {
            case "music": MusicWidget(model: model, media: media, outputs: outputs, compact: span <= 3, isAlone: isAlone)
            case "weather": WeatherWidget(compact: span <= 2)
            case "calendar": CalendarWidget(calendar: calendar, compact: span <= 3)
            case "timer": TimerWidget(timer: timer, span: span, cardWidth: cardWidth - 2 * DesignTokens.Spacing.cardInner)
            case "system": SystemWidget(compact: span <= 2)
            case "clipboard": ClipboardWidget(compact: span <= 2)
            default: EmptyView()
            }
        case .extensionWidget(let dropletID, let widgetID):
            extensionCard(dropletID: dropletID, widgetID: widgetID,
                          size: CGSize(width: cardWidth - 2 * DesignTokens.Spacing.cardInner,
                                       height: cardHeight - 2 * DesignTokens.Spacing.cardInner))
        case .folder(let id):
            FolderWidgetView(folder: store.folders[id], isCompactSlot: isHalfHeight)
        case .app(let key):
            AppWidgetView(key: key, isCompactSlot: isHalfHeight)
        }
    }

    private func focusedExtensionCard(dropletID: String, widgetID: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Button {
                    model.focusedWidgetID = nil
                    model.isHeldOpenForExtension = false
                    model.onOpenLayoutChange?()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.8))
                }
                .buttonStyle(.plain)
                Text(store.title(for: .extensionWidget(dropletID: dropletID, widgetID: widgetID)))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer()
            }
            extensionCard(dropletID: dropletID, widgetID: widgetID,
                          size: CGSize(width: contentWidth,
                                       height: max(120, model.openContentHeight - 40)))
        }
        .frame(width: contentWidth, height: model.openContentHeight, alignment: .topLeading)
        .onAppear { model.onOpenLayoutChange?() }
    }

    @ViewBuilder
    private func extensionCard(dropletID: String, widgetID: String, size: CGSize) -> some View {
        if let loaded = ExtensionManager.shared.loadedExtensions[dropletID],
           let provider = loaded.droplet as? any ShelfWidgetProviding,
           let descriptor = provider.widgetDescriptors.first(where: { $0.id.rawValue == widgetID }) {
            let context = ShelfWidgetContext(
                availableSize: size,
                isPaired: false,
                placement: .solo,
                isCompact: false,
                isShelfTransitioning: false,
                isPreview: false,
                surface: .builtInNotch,
                usesIslandCurvature: false,
                usesAdaptiveForegrounds: false
            )
            provider.makeWidgetView(descriptor.id, context: context)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.card, style: .continuous))
        } else {
            Text("Widget unavailable")
                .font(DesignTokens.Fonts.widgetCaption)
                .foregroundStyle(DesignTokens.Palette.textSecondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    // MARK: Edit Shelf (Bottom Row)

    private var editShelf: some View {
        HStack(spacing: 12) {
            if let selected = selectedWidget {
                widgetEditor(selected)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                WheelStepScrollView(ids: shelfEntries, regionID: "home-widget-shelf",
                                    spacing: DesignTokens.Size.widgetShelfSpacing,
                                    edgeInsets: EdgeInsets(top: 2, leading: 2, bottom: 2, trailing: 18)) { entry in
                    switch entry {
                    case .newFolder:
                        newFolderButton
                    case .widget(let widget):
                        shelfPickerButton(widget)
                    }
                }
                .mask(
                    LinearGradient(
                        stops: [
                            .init(color: .black, location: 0),
                            .init(color: .black, location: 0.90),
                            .init(color: .clear, location: 1.0)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack(spacing: 10) {
                Button {
                    withIslandAnimation(Motion.open) {
                        selectedWidget = nil
                        store.cancelEditing()
                        syncEditing()
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(DesignTokens.Palette.textPrimary)
                        .frame(width: DesignTokens.Size.editActionButton, height: DesignTokens.Size.editActionButton)
                        .background(DesignTokens.Palette.controlWash, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(FlatWashButtonStyle())
                .accessibilityLabel("Cancel editing")

                Button {
                    withIslandAnimation(Motion.open) {
                        selectedWidget = nil
                        store.confirmEditing()
                        syncEditing()
                    }
                } label: {
                    Image(systemName: "checkmark")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: DesignTokens.Size.editActionButton, height: DesignTokens.Size.editActionButton)
                        .background(DesignTokens.Palette.actionBlue, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(FlatWashButtonStyle())
                .accessibilityLabel("Confirm widgets")
            }
            .fixedSize()
        }
        .frame(height: DesignTokens.Size.widgetShelfHeight, alignment: .center)
    }

    private var newFolderButton: some View {
        Button {
            guard let id = store.addFolder() else { return }
            syncEditing()
            selectedWidget = .folder(id: id)
        } label: {
            VStack(spacing: 4) {
                Image(systemName: "folder.badge.plus")
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(DesignTokens.Palette.orange)
                    .frame(width: DesignTokens.Size.widgetShelfIcon, height: DesignTokens.Size.widgetShelfIcon)
                    .background(DesignTokens.Palette.card, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.tile, style: .continuous))
                Text("New Folder")
                    .font(DesignTokens.Fonts.shelfLabel)
                    .foregroundStyle(DesignTokens.Palette.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(width: DesignTokens.Size.widgetShelfItemWidth)
            }
            .frame(width: DesignTokens.Size.widgetShelfItemWidth, height: 78, alignment: .top)
            .contentShape(Rectangle())
        }
        .buttonStyle(CushionButtonStyle())
        .disabled(store.remainingColumns < 1 && store.isBlocked(.app(key: LaunchpadKeys.extensionsStore)))
        .opacity(!store.canAdd(.folder(id: UUID())) ? 0.45 : 1)
        .accessibilityLabel("New Folder widget")
    }

    private func shelfPickerButton(_ widget: HomeWidget) -> some View {
        let selected = store.items.contains(widget)
        let blocked = !selected && !store.canAdd(widget)
        return Button {
            withIslandAnimation(Motion.open) {
                if selected { store.remove(widget) } else { store.add(widget) }
            }
            syncEditing()
        } label: {
            VStack(spacing: 4) {
                ZStack(alignment: .bottomTrailing) {
                    shelfIcon(widget)
                        .frame(width: DesignTokens.Size.widgetShelfIcon, height: DesignTokens.Size.widgetShelfIcon)
                        .background(DesignTokens.Palette.card, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.tile, style: .continuous))
                        .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.tile, style: .continuous))
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 15, weight: .bold))
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, DesignTokens.Palette.actionBlue)
                            .background(.black, in: Circle())
                            .offset(x: 4, y: 4)
                    }
                }
                Text(store.title(for: widget))
                    .font(DesignTokens.Fonts.shelfLabel)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(width: DesignTokens.Size.widgetShelfItemWidth)
            }
            .foregroundStyle(DesignTokens.Palette.textPrimary.opacity(blocked ? 0.34 : selected ? 1 : 0.78))
            .frame(width: DesignTokens.Size.widgetShelfItemWidth, height: 78, alignment: .top)
            .contentShape(Rectangle())
        }
        .buttonStyle(CushionButtonStyle())
        .disabled(blocked)
        .help(blocked ? "Home is full (7 columns). Remove or shrink a widget first." : store.title(for: widget))
    }

    @ViewBuilder
    private func shelfIcon(_ widget: HomeWidget) -> some View {
        switch widget {
        case .builtin(let key):
            let appKey = switch key {
            case "music": NotchSection.player.rawValue
            case "weather": NotchSection.weather.rawValue
            case "calendar": NotchSection.calendar.rawValue
            case "timer": NotchSection.timer.rawValue
            case "system": NotchSection.system.rawValue
            case "clipboard": NotchSection.clipboard.rawValue
            default: key
            }
            AppIconView(key: appKey, side: 46)
        case .extensionWidget(let dropletID, _):
            if let item = ExtensionManager.shared.installedItems.first(where: { $0.id == dropletID }),
               let image = ExtensionManager.shared.iconImage(for: item) {
                Image(nsImage: image).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                    .frame(width: 44, height: 44)
            } else {
                Image(systemName: "puzzlepiece.extension.fill").font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(DesignTokens.Palette.textPrimary)
            }
        case .app(let key):
            AppIconView(key: key, side: 46)
        case .folder:
            Image(systemName: "folder.fill")
                .font(.system(size: 26, weight: .semibold))
                .foregroundStyle(DesignTokens.Palette.orange)
        }
    }

    // MARK: Inline folder/app editor (edit mode)

    @ViewBuilder
    private func widgetEditor(_ widget: HomeWidget) -> some View {
        switch widget {
        case .folder(let id):
            HStack(spacing: 10) {
                TextField("Folder name", text: $renameText)
                    .textFieldStyle(.plain)
                    .font(DesignTokens.Fonts.secondaryMedium)
                    .foregroundStyle(DesignTokens.Palette.textPrimary)
                    .padding(.horizontal, 10)
                    .frame(width: 132, height: 30)
                    .background(DesignTokens.Palette.control, in: Capsule())
                    .focused($renameFocused)
                    .onChange(of: renameText) { _, new in
                        store.renameFolder(id: id, to: new)
                        syncEditing()
                    }
                    .onAppear {
                        NotificationCenter.default.post(name: Notification.Name("Allie.SetPanelTyping"), object: true)
                    }
                    .onDisappear {
                        NotificationCenter.default.post(name: Notification.Name("Allie.SetPanelTyping"), object: false)
                    }
                WheelStepScrollView(ids: LaunchpadCatalog.allAppKeys(), regionID: "home-folder-editor",
                                    spacing: 8,
                                    edgeInsets: EdgeInsets(top: 4, leading: 2, bottom: 4, trailing: 2)) { key in
                    let included = store.folderItems(id).contains(key)
                    Button {
                        store.toggleFolderItem(id: id, key: key)
                        syncEditing()
                    } label: {
                        ZStack(alignment: .bottomTrailing) {
                            AppIconView(key: key, side: 36)
                                .frame(width: 44, height: 44)
                                .background(DesignTokens.Palette.card, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.tile, style: .continuous))
                            if included {
                                Image(systemName: "checkmark.circle.fill")
                                    .font(.system(size: 13, weight: .bold))
                                    .symbolRenderingMode(.palette)
                                    .foregroundStyle(.white, DesignTokens.Palette.actionBlue)
                                    .background(.black, in: Circle())
                                    .offset(x: 3, y: 3)
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(CushionButtonStyle())
                    .accessibilityLabel("\(LaunchpadCatalog.title(for: key))\(included ? ", in folder" : "")")
                }
            }
        case .app:
            WheelStepScrollView(ids: LaunchpadCatalog.allAppKeys(), regionID: "home-app-editor",
                                spacing: 8,
                                edgeInsets: EdgeInsets(top: 4, leading: 2, bottom: 4, trailing: 2)) { key in
                let isCurrent = widget == .app(key: key)
                Button {
                    store.setAppKey(from: widget, to: key)
                    selectedWidget = .app(key: key)
                    syncEditing()
                } label: {
                    ZStack(alignment: .bottomTrailing) {
                        AppIconView(key: key, side: 36)
                            .frame(width: 44, height: 44)
                            .background(DesignTokens.Palette.card, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.tile, style: .continuous))
                        if isCurrent {
                            Image(systemName: "checkmark.circle.fill")
                                .font(.system(size: 13, weight: .bold))
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.white, DesignTokens.Palette.actionBlue)
                                .background(.black, in: Circle())
                                .offset(x: 3, y: 3)
                        }
                    }
                }
                .buttonStyle(CushionButtonStyle())
                .accessibilityLabel("\(LaunchpadCatalog.title(for: key))\(isCurrent ? ", selected" : "")")
            }
        default:
            EmptyView()
        }
    }

    // MARK: Folder contents page (in-island)

    private func folderContents(_ folder: WidgetFolder) -> some View {
        let ids = folder.items
        let rows = DesignTokens.Size.appRows
        let columns = min(DesignTokens.Size.appMaxVisibleColumns, max(1, (ids.count + 1) / 2))
        let gridWidth = CGFloat(columns) * DesignTokens.Size.appCellWidth
            + CGFloat(max(0, columns - 1)) * DesignTokens.Size.appColumnGap
        return VStack(alignment: .leading, spacing: DesignTokens.Spacing.section) {
            HStack(spacing: 8) {
                Button {
                    withIslandAnimation(Motion.folder) { model.openHomeFolderID = nil }
                    model.onOpenLayoutChange?()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(DesignTokens.Palette.textPrimary)
                        .frame(width: 28, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Back to Home")
                Image(systemName: "folder.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(DesignTokens.Palette.orange)
                Text(folder.name)
                    .font(DesignTokens.Fonts.pageTitle)
                    .foregroundStyle(DesignTokens.Palette.textPrimary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .frame(height: DesignTokens.Size.widgetHeaderHeight)

            if ids.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "square.grid.2x2")
                        .font(.system(size: 24, weight: .light))
                        .foregroundStyle(DesignTokens.Palette.textTertiary)
                    Text("This folder is empty")
                        .font(DesignTokens.Fonts.emptyBody)
                        .foregroundStyle(DesignTokens.Palette.textSecondary)
                }
                .frame(maxWidth: .infinity,
                       minHeight: CGFloat(rows) * DesignTokens.Size.appRowHeight + DesignTokens.Size.appRowGap,
                       alignment: .center)
            } else {
                AppGridView(ids: ids, regionID: "home-folder-grid") { key in
                    Button {
                        model.openAppKey(key)
                    } label: {
                        AppGridCell(key: key)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(LaunchpadCatalog.title(for: key))
                }
                .frame(width: min(contentWidth, gridWidth), alignment: .leading)
            }
            Spacer(minLength: 0)
        }
        .frame(width: contentWidth, height: model.openContentHeight, alignment: .topLeading)
    }
}

// MARK: - Folder + App widget tiles (no outer widget box; crisp inner icon tiles only)

private struct FolderWidgetView: View {
    let folder: WidgetFolder?
    var isCompactSlot: Bool = false

    var body: some View {
        let boxSide: CGFloat = isCompactSlot ? 62 : 70
        let miniSide: CGFloat = isCompactSlot ? 20 : 24
        VStack(spacing: isCompactSlot ? 4 : 8) {
            ZStack {
                RoundedRectangle(cornerRadius: DesignTokens.Radius.tile, style: .continuous)
                    .fill(DesignTokens.Palette.card)
                if let items = folder?.items, !items.isEmpty {
                    LazyVGrid(columns: [GridItem(.fixed(miniSide), spacing: 4),
                                        GridItem(.fixed(miniSide), spacing: 4)],
                              spacing: 4) {
                        ForEach(items.prefix(4), id: \.self) { key in
                            AppIconView(key: key, side: miniSide)
                                .frame(width: miniSide, height: miniSide)
                        }
                    }
                } else {
                    Image(systemName: "folder.fill")
                        .font(.system(size: isCompactSlot ? 24 : 28, weight: .semibold))
                        .foregroundStyle(DesignTokens.Palette.orange.opacity(0.9))
                }
            }
            .frame(width: boxSide, height: boxSide)
            .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.tile, style: .continuous))

            if !isCompactSlot {
                Text(folder?.name ?? "Folder")
                    .font(DesignTokens.Fonts.widgetSecondary)
                    .foregroundStyle(DesignTokens.Palette.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .padding(isCompactSlot ? 4 : DesignTokens.Spacing.cardInner)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
    }
}

private struct AppWidgetView: View {
    let key: String
    var isCompactSlot: Bool = false

    var body: some View {
        let side: CGFloat = isCompactSlot ? 62 : 66
        VStack(spacing: isCompactSlot ? 4 : 8) {
            AppIconView(key: key, side: side)
                .frame(width: side, height: side)
                .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.tile, style: .continuous))
            if !isCompactSlot {
                Text(LaunchpadCatalog.title(for: key))
                    .font(DesignTokens.Fonts.widgetSecondary)
                    .foregroundStyle(DesignTokens.Palette.textPrimary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .padding(isCompactSlot ? 4 : DesignTokens.Spacing.cardInner)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
    }
}

// MARK: - Built-in widgets (container-free directly on island)

/// 12pt semibold header + 4pt step down to content.
private struct WidgetLabel: View {
    let symbol: String
    let title: String
    var trailing: String? = nil

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(DesignTokens.Palette.textSecondary)
            Text(title)
                .font(DesignTokens.Fonts.widgetHeader)
                .foregroundStyle(DesignTokens.Palette.textSecondary)
                .lineLimit(1)
            Spacer(minLength: 0)
            if let trailing {
                Text(trailing)
                    .font(DesignTokens.Fonts.widgetCaption)
                    .foregroundStyle(DesignTokens.Palette.textTertiary)
                    .lineLimit(1)
            }
        }
    }
}

private struct EditOnlyWidgetDragModifier: ViewModifier {
    let enabled: Bool
    let widgetID: String
    @Binding var draggingWidgetID: String?
    let onDropWidget: (String) -> Void

    func body(content: Content) -> some View {
        if enabled {
            content
                .onDrag {
                    draggingWidgetID = widgetID
                    return NSItemProvider(object: widgetID as NSString)
                }
                .onDrop(of: [.plainText], isTargeted: nil) { _ in
                    guard let dragged = draggingWidgetID, dragged != widgetID else { return false }
                    onDropWidget(dragged)
                    return true
                }
        } else {
            content
        }
    }
}

private struct MusicWidget: View {
    let model: IslandModel
    let media: MediaController
    let outputs: AudioOutputController
    var compact: Bool = false
    var isAlone: Bool = true

    private var artSide: CGFloat {
        compact ? DesignTokens.Size.musicArtMedium : DesignTokens.Size.musicArtLarge
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Row 1: Artwork + Title/Artist + trailing Waveform bars (matches Music-Look-I-WantExactly)
            HStack(alignment: .center, spacing: 12) {
                ArtworkView(image: media.artwork, key: media.artworkKey,
                            size: artSide, radius: DesignTokens.Radius.small + 2)
                    .opacity(media.hasMedia ? 1 : 0.72)
                    .onTapGesture { if media.hasMedia { media.openSourceApp() } }

                VStack(alignment: .leading, spacing: 2) {
                    Text(media.hasMedia ? media.title : "Not Playing")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(DesignTokens.Palette.textPrimary.opacity(media.hasMedia ? 1 : 0.78))
                        .lineLimit(1)
                    Text(media.hasMedia ? media.artist : "Play something to see it here")
                        .font(.system(size: 12.5, weight: .regular))
                        .foregroundStyle(DesignTokens.Palette.textSecondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)

                Waveform(isPlaying: media.isPlaying, colors: media.waveformColors, spec: Metrics.compactBars)
                    .opacity(media.hasMedia ? 1 : 0.35)
            }
            .frame(height: artSide, alignment: .center)

            // Row 2: elapsed - thick 8pt rounded capsule bar - remaining
            Group {
                if media.hasMedia && media.isPlaying {
                    TimelineView(.periodic(from: .now, by: 0.5)) { context in
                        progressRow(at: context.date)
                    }
                } else {
                    progressRow(at: .now)
                }
            }
            .frame(height: 16)

            Spacer(minLength: 0)

            // Row 3: 5 clean glyphs evenly spaced: queue | rewind | play/pause | forward | device
            HStack(spacing: 0) {
                plainGlyph("list.bullet", iconSize: 13, enabled: media.hasMedia) {
                    model.homePlayerPanel = model.homePlayerPanel == .queue ? nil : .queue
                    model.onOpenLayoutChange?()
                }
                Spacer(minLength: 0)
                plainGlyph("backward.fill", iconSize: 16, enabled: media.hasMedia) {
                    media.previous()
                }
                Spacer(minLength: 0)
                plainGlyph(media.isPlaying ? "pause.fill" : "play.fill", iconSize: 20, enabled: media.hasMedia) {
                    media.togglePlayPause()
                }
                Spacer(minLength: 0)
                plainGlyph("forward.fill", iconSize: 16, enabled: media.hasMedia) {
                    media.next()
                }
                Spacer(minLength: 0)
                plainGlyph(outputs.current?.symbol ?? "laptopcomputer", iconSize: 14, enabled: true) {
                    model.homePlayerPanel = model.homePlayerPanel == .devices ? nil : .devices
                    model.onOpenLayoutChange?()
                }
            }
            .frame(height: 28)
        }
        .padding(DesignTokens.Spacing.cardInner)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func plainGlyph(_ symbol: String, iconSize: CGFloat, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundStyle(.white.opacity(enabled ? 0.90 : 0.30))
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(FlatWashButtonStyle())
        .disabled(!enabled)
    }

    private func progressRow(at date: Date) -> some View {
        let elapsed = media.hasMedia ? media.elapsed(at: date) : 0
        let duration = max(media.duration, 0.001)
        let fraction = media.hasMedia ? min(max(elapsed / duration, 0), 1) : 0
        return HStack(spacing: 8) {
            Text(media.hasMedia ? Self.time(elapsed) : "0:00")
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(.white.opacity(0.55))
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.14))
                    if media.hasMedia {
                        Capsule().fill(.white.opacity(0.55))
                            .frame(width: max(8, geo.size.width * fraction))
                    }
                }
            }
            .frame(height: 8)
            Text(media.hasMedia && media.duration > 0 ? "-\(Self.time(max(0, media.duration - elapsed)))" : "-0:00")
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(.white.opacity(0.55))
        }
        .opacity(media.hasMedia ? 1 : 0.45)
    }

    static func time(_ seconds: Double) -> String {
        let total = max(0, Int(seconds.rounded()))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

private struct HomePlayerControlPanel: View {
    let panel: HomePlayerPanel
    let model: IslandModel
    let media: MediaController
    let outputs: AudioOutputController

    @State private var volume: Double = 0.5
    @State private var supportsVolume = false

    private var devices: [AudioOutputDevice] { AudioOutputController.outputDevices() }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(panel == .devices ? "Audio Output" : "Playing Next")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.9))
                Spacer()
                Button {
                    model.homePlayerPanel = nil
                    model.onOpenLayoutChange?()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.6))
                        .frame(width: 22, height: 22)
                        .background(.white.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Close player panel")
            }

            if panel == .devices { deviceList } else { queueStatus }
        }
        .padding(10)
        .background(.white.opacity(0.055), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onAppear(perform: refreshVolume)
        .onChange(of: outputs.current) { _, _ in refreshVolume() }
    }

    private var deviceList: some View {
        VStack(spacing: 7) {
            HStack(spacing: 8) {
                Image(systemName: outputs.current?.symbol ?? "speaker.wave.2.fill")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.7))
                    .frame(width: 18)
                Text(outputs.current?.name ?? "No output device")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.9))
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text(supportsVolume ? "\(Int(volume * 100))%" : "")
                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.55))
            }

            HStack(spacing: 8) {
                Image(systemName: "speaker.fill").font(.system(size: 10)).foregroundStyle(.white.opacity(0.55))
                Slider(value: $volume, in: 0...1)
                    .tint(.white)
                    .disabled(!supportsVolume)
                    .onChange(of: volume) { _, next in
                        guard supportsVolume, let device = outputs.current else { return }
                        supportsVolume = AudioOutputController.setOutputVolume(Float(next), for: device.id)
                    }
                Image(systemName: "speaker.wave.2.fill").font(.system(size: 10)).foregroundStyle(.white.opacity(0.55))
            }

            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(devices, id: \.id) { device in
                        Button {
                            AudioOutputController.setDefaultOutput(device.id)
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: device.symbol).font(.system(size: 10))
                                Text(device.shortName).font(.system(size: 10, weight: .medium)).lineLimit(1)
                                if device.id == outputs.current?.id {
                                    Image(systemName: "checkmark.circle.fill").font(.system(size: 9))
                                }
                            }
                            .foregroundStyle(device.id == outputs.current?.id ? .white : .white.opacity(0.68))
                            .padding(.horizontal, 8).frame(height: 24)
                            .background(device.id == outputs.current?.id ? .white.opacity(0.16) : .white.opacity(0.06), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .scrollIndicators(.hidden)
        }
    }

    private var queueStatus: some View {
        HStack(spacing: 10) {
            Image(systemName: "music.note.list")
                .font(.system(size: 18, weight: .medium))
                .foregroundStyle(.white.opacity(0.72))
                .frame(width: 34, height: 34)
                .background(.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 9))
            VStack(alignment: .leading, spacing: 3) {
                Text(media.hasMedia ? media.title : "No active player")
                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(.white.opacity(0.9)).lineLimit(1)
                Text("This player does not expose its Up Next queue to Allie.")
                    .font(.system(size: 10)).foregroundStyle(.white.opacity(0.56)).lineLimit(2)
            }
            Spacer(minLength: 0)
            if media.hasMedia {
                Button { media.openSourceApp() } label: {
                    Image(systemName: "arrow.up.forward.app")
                        .font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.82))
                        .frame(width: 28, height: 28).background(.white.opacity(0.08), in: Circle())
                }
                .buttonStyle(.plain)
                .help("Open the player to manage its queue")
            }
        }
        .frame(maxHeight: .infinity, alignment: .center)
    }

    private func refreshVolume() {
        guard let current = outputs.current, let currentVolume = AudioOutputController.outputVolume(for: current.id) else {
            supportsVolume = false
            return
        }
        volume = Double(currentVolume)
        supportsVolume = true
    }
}

private struct CalendarWidget: View {
    let calendar: CalendarMonitor
    var compact: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TimelineView(.everyMinute) { context in
                let weekOfYear = Calendar.current.component(.weekOfYear, from: context.date)
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(context.date.formatted(.dateTime.weekday(.abbreviated)).uppercased())
                        .font(DesignTokens.Fonts.widgetHeader)
                        .foregroundStyle(Color.red.opacity(0.92))
                    Text(context.date.formatted(.dateTime.day()))
                        .font(DesignTokens.Fonts.widgetHeader)
                        .foregroundStyle(DesignTokens.Palette.textPrimary)
                    Text("W\(weekOfYear)")
                        .font(DesignTokens.Fonts.widgetHeader)
                        .foregroundStyle(DesignTokens.Palette.textTertiary)
                    Spacer(minLength: 0)
                }
            }

            if calendar.today.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(calendar.hasAccess ? "Nothing coming up" : "Calendar access needed")
                        .font(DesignTokens.Fonts.widgetBody)
                        .foregroundStyle(DesignTokens.Palette.textSecondary)
                    if let tomorrow = calendar.tomorrow {
                        Text("Tomorrow · \(tomorrow.title)")
                            .font(DesignTokens.Fonts.widgetSecondary)
                            .foregroundStyle(DesignTokens.Palette.textTertiary)
                            .lineLimit(compact ? 1 : 2)
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(calendar.today.prefix(3)) { event in
                        HStack(spacing: 8) {
                            RoundedRectangle(cornerRadius: 2, style: .continuous)
                                .fill(event.color)
                                .frame(width: 3, height: 22)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(event.title)
                                    .font(DesignTokens.Fonts.widgetSecondary)
                                    .fontWeight(.semibold)
                                    .foregroundStyle(DesignTokens.Palette.textPrimary)
                                    .lineLimit(1)
                                Text(Self.range(event))
                                    .font(DesignTokens.Fonts.widgetCaption)
                                    .foregroundStyle(DesignTokens.Palette.textSecondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: DesignTokens.Radius.small, style: .continuous)
                                .fill(event.color.opacity(0.16))
                        )
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxHeight: .infinity, alignment: .top)
            }
        }
        .padding(DesignTokens.Spacing.cardInner)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    static func range(_ event: CalendarEntry) -> String {
        if event.isAllDay { return "All day" }
        let start = event.start.formatted(date: .omitted, time: .shortened)
        let end = event.end.formatted(date: .omitted, time: .shortened)
        return "\(start) – \(end)"
    }
}

private struct WeatherWidget: View {
    var compact: Bool = false

    var body: some View {
        ZStack {
            // Weather sky fills its full-bleed rounded tile edge-to-edge (exception in spec B).
            LinearGradient(
                colors: [
                    Color(red: 0.37, green: 0.59, blue: 0.89),
                    Color(red: 0.25, green: 0.47, blue: 0.80)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            VStack(alignment: .leading, spacing: 4) {
                if let forecast = WeatherMonitor.shared.forecast {
                    HStack(alignment: .center) {
                        Text(forecast.place)
                            .font(DesignTokens.Fonts.widgetHeader)
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Image(systemName: WeatherMonitor.symbol(for: forecast.code, isDay: forecast.isDay))
                            .symbolRenderingMode(.multicolor)
                            .font(.system(size: 16))
                    }

                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text("\(forecast.temperature)°")
                            .font(.system(size: compact ? DesignTokens.Size.weatherTempSmall : DesignTokens.Size.weatherTemp,
                                          weight: .light, design: .rounded))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        VStack(alignment: .trailing, spacing: 2) {
                            Text(WeatherMonitor.condition(for: forecast.code))
                                .font(DesignTokens.Fonts.widgetSecondary)
                                .foregroundStyle(.white)
                                .lineLimit(1)
                            Text("H:\(forecast.high)° L:\(forecast.low)°")
                                .font(DesignTokens.Fonts.widgetCaption)
                                .foregroundStyle(.white.opacity(0.82))
                        }
                    }

                    Spacer(minLength: 4)

                    HStack(spacing: 0) {
                        ForEach(forecast.days.prefix(compact ? 3 : 4)) { day in
                            VStack(spacing: 3) {
                                Text(day.date.formatted(.dateTime.weekday(.abbreviated)))
                                    .font(DesignTokens.Fonts.widgetCaption)
                                    .foregroundStyle(.white.opacity(0.8))
                                Image(systemName: WeatherMonitor.symbol(for: day.code, isDay: true))
                                    .symbolRenderingMode(.multicolor)
                                    .font(.system(size: 12))
                                Text("\(day.high)°")
                                    .font(DesignTokens.Fonts.widgetCaption.monospacedDigit())
                                    .fontWeight(.semibold)
                                    .foregroundStyle(.white)
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                } else {
                    WidgetLabel(symbol: "cloud.sun.fill", title: "Weather")
                    Text(WeatherMonitor.shared.problem ?? "Loading forecast…")
                        .font(DesignTokens.Fonts.widgetSecondary)
                        .foregroundStyle(.white.opacity(0.9))
                        .lineLimit(3)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
            .padding(DesignTokens.Spacing.cardInner)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { WeatherMonitor.shared.refreshIfStale() }
    }
}

private struct TimerWidget: View {
    let timer: NotchTimer
    let span: Int
    let cardWidth: CGFloat

    var body: some View {
        TimerFace(timer: timer, width: max(140, cardWidth), rulerHeight: 40,
                  rulerRegionID: "home-timer-widget-ruler", showModeHeader: false)
            .padding(DesignTokens.Spacing.cardInner)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct SystemWidget: View {
    var compact: Bool = false
    @Environment(\.islandPageActive) private var isPageActive

    private let cpuTint = Color(red: 0.46, green: 0.51, blue: 0.96)
    private let ramTint = Color(red: 0.24, green: 0.85, blue: 0.58)

    var body: some View {
        Group {
            if isPageActive {
                TimelineView(.periodic(from: .now, by: 2)) { context in
                    content(reading: SystemSampler.shared.reading(at: context.date))
                }
            } else {
                content(reading: SystemSampler.shared.reading(at: .now))
            }
        }
    }

    private func content(reading: SystemSampler.Reading) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: compact ? 8 : 14) {
                gauge(title: "CPU", symbol: "cpu", value: reading.cpu, tint: cpuTint)
                gauge(title: "RAM", symbol: "memorychip", value: reading.memory, tint: ramTint)
            }

            Spacer(minLength: 0)

            HStack(spacing: 10) {
                sparkline(samples: reading.cpuHistory, tint: cpuTint)
                sparkline(samples: reading.memoryHistory, tint: ramTint)
            }
            .frame(height: 46)
        }
        .padding(DesignTokens.Spacing.cardInner)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func gauge(title: String, symbol: String, value: Double, tint: Color) -> some View {
        let clamped = min(max(value, 0), 1)
        let ringSize: CGFloat = compact ? 32 : 38
        return HStack(spacing: compact ? 6 : 8) {
            ZStack {
                Circle()
                    .stroke(tint.opacity(0.18), lineWidth: 4.5)
                Circle()
                    .trim(from: 0, to: max(0.03, clamped))
                    .stroke(tint, style: StrokeStyle(lineWidth: 4.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                Image(systemName: symbol)
                    .font(.system(size: compact ? 10 : 12, weight: .semibold))
                    .foregroundStyle(tint)
            }
            .frame(width: ringSize, height: ringSize)

            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(tint)
                HStack(alignment: .firstTextBaseline, spacing: 1) {
                    Text("\(Int((clamped * 100).rounded()))")
                        .font(.system(size: compact ? 17 : 20, weight: .bold, design: .rounded).monospacedDigit())
                        .foregroundStyle(DesignTokens.Palette.textPrimary)
                    Text("%")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(DesignTokens.Palette.textSecondary)
                }
                .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
    }

    private func sparkline(samples: [Double], tint: Color) -> some View {
        let pts = samples.count >= 2 ? samples : Array(repeating: 0.05, count: 12)
        return GeometryReader { geo in
            let w = max(geo.size.width, 1)
            let h = max(geo.size.height, 1)
            let stepX = w / CGFloat(max(pts.count - 1, 1))
            let linePath = Path { path in
                for (i, sample) in pts.enumerated() {
                    let x = CGFloat(i) * stepX
                    let y = h - CGFloat(min(max(sample, 0.04), 1)) * (h - 6) - 3
                    if i == 0 {
                        path.move(to: CGPoint(x: x, y: y))
                    } else {
                        path.addLine(to: CGPoint(x: x, y: y))
                    }
                }
            }
            let fillPath = Path { path in
                path.addPath(linePath)
                path.addLine(to: CGPoint(x: w, y: h))
                path.addLine(to: CGPoint(x: 0, y: h))
                path.closeSubpath()
            }
            ZStack {
                fillPath.fill(
                    LinearGradient(
                        colors: [tint.opacity(0.28), tint.opacity(0.02)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                linePath.stroke(tint, style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
            }
        }
    }
}

private struct ClipboardWidget: View {
    var compact: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            WidgetLabel(symbol: "clipboard", title: "Clipboard")
            if let latest = ClipboardStore.shared.latest {
                Text(latest.kind.label.uppercased())
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(DesignTokens.Palette.textTertiary)
                Text(latest.preview)
                    .font(DesignTokens.Fonts.widgetBody)
                    .foregroundStyle(DesignTokens.Palette.textPrimary)
                    .lineLimit(compact ? 4 : 5)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            } else {
                VStack(spacing: 6) {
                    Image(systemName: "clipboard")
                        .font(.system(size: 20, weight: .light))
                        .foregroundStyle(DesignTokens.Palette.textTertiary)
                    Text("Copied items appear here")
                        .font(DesignTokens.Fonts.widgetSecondary)
                        .foregroundStyle(DesignTokens.Palette.textSecondary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Spacer(minLength: 0)
        }
        .padding(DesignTokens.Spacing.cardInner)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
