import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: Shelf section

/// The shelf page: files in a grid that hugs its visible columns and rows (up to five columns ×
/// two rows, scrolling vertically beyond that) with a footer row for the count and Clear.
struct ShelfSection: View {
    let model: IslandModel
    let shelf: ShelfStore

    @State private var isBusy = false
    @State private var isSelecting = false
    @FocusState private var hasKeyboardFocus: Bool

    private var width: CGFloat { model.openContentWidth - 2 * Metrics.padding }
    private var visibleColumns: Int { min(5, max(1, shelf.items.count)) }
    private var columns: [GridItem] {
        Array(repeating: GridItem(.fixed(Metrics.shelfTileWidth), spacing: Metrics.shelfSpacing),
              count: visibleColumns)
    }
    private var selectedItems: [ShelfItem] {
        shelf.items.filter { shelf.selectedIDs.contains($0.id) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if shelf.isEmpty {
                emptyShelfView
            } else {
                topToolbar
                shelfGridView
            }
        }
        .frame(width: width, height: model.openContentHeight, alignment: .topLeading)
        .focusable()
        .focused($hasKeyboardFocus)
        .onKeyPress(phases: .down, action: handleKeyPress)
    }

    private var topToolbar: some View {
        let accent = AppSettings.shared.glassAppearance.dynamicGlass.accentColor
        let selectionActive = isSelecting || !selectedItems.isEmpty
        return HStack(spacing: 8) {
            // Top-left Zip action appears when items are selected
            if !selectedItems.isEmpty {
                Button {
                    guard !isBusy else { return }
                    isBusy = true
                    let chosen = selectedItems
                    shelf.zipItems(chosen, deleteSources: AppSettings.shared.deleteAfterZip) { _ in
                        isBusy = false
                        withAnimation(Motion.compact) {
                            isSelecting = false
                            shelf.clearSelection()
                        }
                    }
                } label: {
                    Image(systemName: "archivebox.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 28, height: 28)
                        .background(accent, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(FlatWashButtonStyle())
                .disabled(isBusy)
                .help("Zip \(selectedItems.count) selected item\(selectedItems.count == 1 ? "" : "s")")

                if selectedItems.count == 1, let single = selectedItems.first {
                    let targets = FileConverter.availableTargets(for: [single.url])
                    if !targets.isEmpty {
                        Menu {
                            ForEach(targets) { target in
                                Button {
                                    FileConverter.shared.start(items: [single], target: target, shelf: shelf)
                                    withAnimation(Motion.compact) {
                                        isSelecting = false
                                        shelf.clearSelection()
                                    }
                                } label: {
                                    Label("Convert to \(target.title)", systemImage: target.systemImage)
                                }
                            }
                        } label: {
                            Group {
                                if FileConverter.shared.isConverting {
                                    ProgressView().controlSize(.mini).tint(.white)
                                } else {
                                    Image(systemName: "arrow.triangle.2.circlepath")
                                        .font(.system(size: 12.5, weight: .semibold))
                                        .foregroundStyle(.white)
                                }
                            }
                            .frame(width: 28, height: 28)
                            .background(DesignTokens.Palette.controlWash, in: Circle())
                            .contentShape(Circle())
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .disabled(FileConverter.shared.isConverting)
                        .help("Convert \(single.name)")
                    }
                }
            }

            // Select mode / clear selection pill
            Button {
                withAnimation(Motion.compact) {
                    if selectionActive {
                        isSelecting = false
                        shelf.clearSelection()
                    } else {
                        isSelecting = true
                    }
                }
            } label: {
                Image(systemName: selectionActive ? "checkmark.circle.fill" : "checkmark")
                    .font(.system(size: selectionActive ? 14 : 12, weight: .bold))
                    .foregroundStyle(.white.opacity(selectionActive ? 1 : 0.85))
                    .frame(width: 28, height: 28)
                    .background(selectionActive ? DesignTokens.Palette.accent : DesignTokens.Palette.controlWash, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(FlatWashButtonStyle())
            .help(selectionActive ? "Done selecting" : "Select items (or ⌘-click)")

            Spacer(minLength: 0)

            // Share / Copy basket
            Button {
                let targets = (selectedItems.isEmpty ? shelf.items : selectedItems).map(\.url)
                FileActions.airDrop(targets)
            } label: {
                Image(systemName: "basket.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.88))
                    .frame(width: 28, height: 28)
                    .background(DesignTokens.Palette.controlWash, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(FlatWashButtonStyle())
            .help("AirDrop items")

            // Trash / Clear shelf
            Button {
                withAnimation(Motion.compact) {
                    isSelecting = false
                    if !selectedItems.isEmpty {
                        for item in selectedItems { shelf.remove(item) }
                    } else {
                        shelf.clear()
                    }
                }
            } label: {
                Image(systemName: "trash.fill")
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.88))
                    .frame(width: 28, height: 28)
                    .background(DesignTokens.Palette.controlWash, in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(FlatWashButtonStyle())
            .help(selectedItems.isEmpty ? "Clear Shelf" : "Remove selected from Shelf")
        }
        .frame(height: 28)
    }

    private var emptyShelfView: some View {
        ZStack(alignment: .bottomTrailing) {
            VStack(spacing: 8) {
                Image(systemName: "tray.and.arrow.down")
                    .font(.system(size: 24, weight: .light))
                Text("Drag files to the notch to keep them here")
                    .font(.system(size: 12, weight: .medium))
            }
            .foregroundStyle(.white.opacity(0.45))
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: width, height: model.openContentHeight)
    }

    private var shelfGridView: some View {
        let gridHeight = max(Metrics.shelfTileHeight, model.openContentHeight - 36)
        return ScrollView(.vertical, showsIndicators: false) {
            LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
                ForEach(shelf.items) { item in
                    ShelfTile(
                        item: item,
                        thumbnail: shelf.thumbnails[item.id],
                        subtitle: shelf.metadata[item.id] ?? "",
                        shelf: shelf,
                        isSelected: shelf.selectedIDs.contains(item.id),
                        selectionMode: isSelecting,
                        onToggleSelect: {
                            withAnimation(Motion.compact) {
                                shelf.toggleSelection(item)
                            }
                        },
                        onFocus: { hasKeyboardFocus = true },
                        onDoubleClick: {
                            if item.url.pathExtension.lowercased() == "zip" {
                                guard !isBusy else { return }
                                isBusy = true
                                shelf.unzipItem(item, deleteZip: AppSettings.shared.deleteAfterUnzip) { _ in
                                    isBusy = false
                                }
                            } else {
                                NSWorkspace.shared.open(item.url)
                            }
                        }
                    )
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
                }
            }
            .frame(width: width, alignment: .leading)
        }
        .frame(width: width, height: gridHeight, alignment: .topLeading)
    }

    private func handleKeyPress(_ press: KeyPress) -> KeyPress.Result {
        guard press.modifiers.contains(.command) else { return .ignored }

        switch press.key {
        case KeyEquivalent("a"):
            withAnimation(Motion.compact) {
                isSelecting = true
                shelf.selectedIDs = Set(shelf.items.map(\.id))
            }
            return .handled
        case KeyEquivalent("c"):
            guard !selectedItems.isEmpty else { return .ignored }
            FileActions.copy(selectedItems.map(\.url))
            return .handled
        case KeyEquivalent("x"):
            guard !selectedItems.isEmpty else { return .ignored }
            let cutItems = selectedItems
            FileActions.copy(cutItems.map(\.url))
            withAnimation(Motion.compact) {
                cutItems.forEach(shelf.remove)
                shelf.clearSelection()
                isSelecting = false
            }
            return .handled
        case KeyEquivalent("v"):
            guard let files = NSPasteboard.general.readObjects(
                forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]
            ) as? [URL] else { return .ignored }
            let existingFiles = files.filter { $0.isFileURL && FileManager.default.fileExists(atPath: $0.path) }
            guard !existingFiles.isEmpty else { return .ignored }
            shelf.add(existingFiles)
            return .handled
        default:
            return .ignored
        }
    }
}

/// A file on the shelf matching `Shelf-I-Want-Exactly`: thumbnail, filename, and metadata subtitle.
/// Drag it out anywhere, double-click to open (or unzip `.zip`), Command-click (or toggle Select) to pick for zipping.
private struct ShelfTile: View {
    let item: ShelfItem
    let thumbnail: NSImage?
    let subtitle: String
    let shelf: ShelfStore
    let isSelected: Bool
    let selectionMode: Bool
    let onToggleSelect: () -> Void
    let onFocus: () -> Void
    let onDoubleClick: () -> Void

    private var isZip: Bool {
        item.url.pathExtension.lowercased() == "zip"
    }

    var body: some View {
        VStack(spacing: 4) {
            ZStack {
                Group {
                    if let thumbnail {
                        Image(nsImage: thumbnail)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                    } else {
                        Image(systemName: isZip ? "doc.zipper" : "doc.fill")
                            .font(.system(size: 26))
                            .foregroundStyle(.white.opacity(0.6))
                    }
                }
                .frame(width: Metrics.shelfThumb + 12, height: Metrics.shelfThumb - 4)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))

                if isSelected {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 16, weight: .bold))
                        .symbolRenderingMode(.palette)
                        .foregroundStyle(.white, DesignTokens.Palette.positive)
                        .background(Circle().fill(.black.opacity(0.5)))
                }
            }

            Text(item.name)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.white.opacity(0.92))
                .lineLimit(1)
                .truncationMode(.middle)

            if !subtitle.isEmpty {
                Text(subtitle)
                    .font(.system(size: 9.5, weight: .regular))
                    .foregroundStyle(.white.opacity(0.52))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
        }
        .padding(.vertical, 5)
        .padding(.horizontal, 6)
        .frame(width: Metrics.shelfTileWidth, height: Metrics.shelfTileHeight, alignment: .top)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(isSelected ? DesignTokens.Palette.accent.opacity(0.52) : Color.clear)
        )
        .contentShape(Rectangle())
        .onTapGesture(count: 2) { onDoubleClick() }
        .simultaneousGesture(
            TapGesture(count: 1).onEnded {
                onFocus()
                if selectionMode || NSEvent.modifierFlags.contains(.command) {
                    onToggleSelect()
                }
            }
        )
        .onDrag { NSItemProvider(contentsOf: item.url) ?? NSItemProvider() }
        .help(isZip ? "\(item.url.path)\nDouble-click to unzip • ⌘-click to select" : "\(item.url.path)\n⌘-click to select")
        .contextMenu {
            Button("Open") { NSWorkspace.shared.open(item.url) }
            if isZip {
                Button("Unzip") {
                    shelf.unzipItem(item, deleteZip: AppSettings.shared.deleteAfterUnzip)
                }
            }
            Button(isSelected ? "Deselect" : "Select for Zip") { onToggleSelect() }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.url]) }
            Button("Copy") { FileActions.copy([item.url]) }
            Button("AirDrop…") { FileActions.airDrop([item.url]) }
            Divider()
            Button("Remove from Shelf") { withAnimation(Motion.compact) { shelf.remove(item) } }
        }
    }
}

// MARK: Drop targets

/// Shown while files are dragged to the notch: keep them on the shelf, or AirDrop them.
struct DropTargets: View {
    let model: IslandModel

    var body: some View {
        HStack(spacing: Metrics.dropTileSpacing) {
            DropTile(title: "Keep on Shelf", active: model.dropTarget == .shelf) {
                Image(systemName: "tray.and.arrow.down.fill").font(.system(size: 24, weight: .medium))
            }
            .onDrop(of: [.fileURL], isTargeted: targeting(.shelf)) { receive($0, on: .shelf) }

            if AppSettings.shared.airDropTarget {
                DropTile(title: "AirDrop", active: model.dropTarget == .airDrop) {
                    Image(nsImage: FileActions.airDropIcon).resizable().frame(width: 30, height: 30)
                }
                .onDrop(of: [.fileURL], isTargeted: targeting(.airDrop)) { receive($0, on: .airDrop) }
            }
        }
        .padding(.horizontal, Metrics.padding)
        .padding(.top, model.geometry.contentTop)
        .padding(.bottom, Metrics.padding)
    }

    private func targeting(_ target: DropTarget) -> Binding<Bool> {
        Binding(
            get: { model.dropTarget == target },
            set: { isOver in
                Log.drag.notice("drag over \(String(describing: target), privacy: .public): \(isOver)")
                if isOver {
                    model.dropTarget = target
                } else if model.dropTarget == target {
                    model.dropTarget = nil
                }
            })
    }

    private func receive(_ providers: [NSItemProvider], on target: DropTarget) -> Bool {
        Log.drag.notice("dropped on \(String(describing: target), privacy: .public): \(providers.count) item(s)")
        FileActions.fileURLs(from: providers) { urls in
            Log.drag.notice("drop carried \(urls.count) file(s)")
            guard !urls.isEmpty else { return }
            model.onDropFiles?(urls, target)
        }
        return true
    }
}

private struct DropTile<Icon: View>: View {
    let title: String
    let active: Bool
    @ViewBuilder let icon: Icon

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Metrics.innerRadius, style: .continuous)
        VStack(spacing: 8) {
            icon
                .foregroundStyle(.white.opacity(active ? 1 : 0.8))
                .scaleEffect(active ? 1.1 : 1)
            Text(title)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.white.opacity(active ? 1 : 0.7))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(shape.fill(.white.opacity(active ? 0.16 : 0.06)))
        .overlay(shape.strokeBorder(.white.opacity(active ? 0.22 : 0.08), lineWidth: 1))
        .scaleEffect(active ? 1.03 : 1)
        .animation(.snappy(duration: 0.25), value: active)
        .contentShape(shape)
    }
}

// MARK: File actions

enum FileActions {
    /// The system's own AirDrop glyph, as shown in share menus (there is no SF Symbol for it).
    static let airDropIcon: NSImage = NSSharingService(named: .sendViaAirDrop)?.image
        ?? NSImage(systemSymbolName: "dot.radiowaves.left.and.right", accessibilityDescription: "AirDrop")
        ?? NSImage()

    static func airDrop(_ urls: [URL]) {
        guard let service = NSSharingService(named: .sendViaAirDrop), service.canPerform(withItems: urls) else { return }
        NSApp.activate()   // the AirDrop sheet needs us frontmost to take focus
        service.perform(withItems: urls)
    }

    static func copy(_ urls: [URL]) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.writeObjects(urls as [NSURL])
    }

    /// File URLs carried by a drop; calls back on the main thread.
    static func fileURLs(from providers: [NSItemProvider], completion: @escaping ([URL]) -> Void) {
        let group = DispatchGroup()
        let lock = NSLock()
        var urls: [URL] = []
        for provider in providers where provider.canLoadObject(ofClass: URL.self) {
            group.enter()
            _ = provider.loadObject(ofClass: URL.self) { url, _ in
                if let url, url.isFileURL {
                    lock.lock()
                    urls.append(url)
                    lock.unlock()
                }
                group.leave()
            }
        }
        group.notify(queue: .main) { completion(urls) }
    }
}
