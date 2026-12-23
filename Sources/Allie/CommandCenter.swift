import AppKit
import DroppyKit
import Observation
import SwiftUI

/// State for Allie's Command Center panel: extension-contributed tiles and
/// menu bar extras (shown as tiles, never as extra status items).
@MainActor @Observable
final class CommandCenterModel {
    struct Tile: Identifiable {
        let id: String
        let dropletID: String
        let descriptor: DropletCommandCenterTileDescriptor
        let provider: any CommandCenterTileProviding
        var options: [String: String]
        var size: DropletCommandCenterTileSize
    }

    struct Extra: Identifiable {
        let id: String
        let dropletID: String
        let descriptor: MenuBarExtraDescriptor
    }

    var tiles: [Tile] = []
    var extras: [Extra] = []
    var expandedExtraID: String?
    var detailTileID: String?
    var isPanelOpen = false
}

@MainActor
final class AllieCommandCenterManager: NSObject, NSWindowDelegate {
    static let shared = AllieCommandCenterManager()

    let model = CommandCenterModel()
    private var window: NSPanel?
    private var hosting: NSHostingController<CommandCenterView>?

    var isPanelOpen: Bool { window?.isVisible == true }

    /// Re-reads tile descriptors and menu bar extras from all loaded droplets.
    func refresh() {
        var tiles: [CommandCenterModel.Tile] = []
        var extras: [CommandCenterModel.Extra] = []
        for loaded in ExtensionManager.shared.loadedExtensions.values where loaded.isEnabled {
            if let provider = loaded.droplet as? any CommandCenterTileProviding {
                for descriptor in provider.commandCenterTiles {
                    let id = "\(loaded.id).\(descriptor.id.rawValue)"
                    let existing = model.tiles.first { $0.id == id }
                    tiles.append(CommandCenterModel.Tile(
                        id: id, dropletID: loaded.id, descriptor: descriptor, provider: provider,
                        options: existing?.options ?? descriptor.defaultOptions,
                        size: existing?.size ?? descriptor.defaultSize
                    ))
                }
            }
            if let provider = loaded.droplet as? any MenuBarExtraProviding,
               let descriptor = provider.makeMenuBarExtra() {
                extras.append(CommandCenterModel.Extra(
                    id: "extra.\(loaded.id)", dropletID: loaded.id, descriptor: descriptor
                ))
            }
        }
        model.tiles = tiles.sorted { $0.id < $1.id }
        model.extras = extras.sorted { $0.id < $1.id }
        if let expanded = model.expandedExtraID, !extras.contains(where: { $0.id == expanded }) {
            model.expandedExtraID = nil
        }
        if let detail = model.detailTileID, !tiles.contains(where: { $0.id == detail }) {
            model.detailTileID = nil
        }
    }

    func updateOption(tileID: String, key: String, value: String?) {
        guard let index = model.tiles.firstIndex(where: { $0.id == tileID }) else { return }
        if let value { model.tiles[index].options[key] = value }
        else { model.tiles[index].options.removeValue(forKey: key) }
    }

    func setSize(tileID: String, size: DropletCommandCenterTileSize) {
        guard let index = model.tiles.firstIndex(where: { $0.id == tileID }) else { return }
        model.tiles[index].size = size
    }

    func openPanel() {
        refresh()
        if window == nil {
            let controller = NSHostingController(rootView: CommandCenterView(model: model))
            let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 380, height: 480),
                                styleMask: [.titled, .closable, .resizable, .utilityWindow, .nonactivatingPanel],
                                backing: .buffered, defer: false)
            panel.title = "Command Center"
            panel.isFloatingPanel = true
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
            panel.center()
            panel.contentViewController = controller
            panel.delegate = self
            hosting = controller
            window = panel
        }
        model.isPanelOpen = true
        window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func dismissPanel() {
        window?.orderOut(nil)
        model.isPanelOpen = false
        model.detailTileID = nil
    }

    func openDetail(for tileID: String) {
        if !isPanelOpen { openPanel() }
        guard model.tiles.contains(where: { $0.id == tileID }) else { return }
        model.detailTileID = tileID
    }

    func toggleExtra(_ id: String) {
        model.expandedExtraID = model.expandedExtraID == id ? nil : id
    }

    func windowWillClose(_ notification: Notification) {
        model.isPanelOpen = false
        model.detailTileID = nil
    }
}

private struct CommandCenterView: View {
    let model: CommandCenterModel

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Command Center").font(.system(size: 16, weight: .semibold))
                    Spacer()
                    Button { AllieCommandCenterManager.shared.refresh() } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(.plain)
                    .help("Reload tiles")
                }

                if model.extras.isEmpty && model.tiles.isEmpty {
                    Text("No extension tiles yet. Extensions that provide tiles or menu bar extras appear here.")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }

                if !model.extras.isEmpty {
                    sectionLabel("Menu Bar Extras")
                    ForEach(model.extras) { extra in
                        VStack(alignment: .leading, spacing: 8) {
                            Button { AllieCommandCenterManager.shared.toggleExtra(extra.id) } label: {
                                HStack(spacing: 8) {
                                    Image(systemName: extra.descriptor.systemImage)
                                    Text(extra.descriptor.title).font(.system(size: 13, weight: .medium))
                                    Spacer()
                                    Image(systemName: model.expandedExtraID == extra.id ? "chevron.up" : "chevron.down")
                                        .font(.system(size: 10, weight: .semibold))
                                        .foregroundStyle(.secondary)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            if model.expandedExtraID == extra.id {
                                Divider()
                                extra.descriptor.makeContent()
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.06)))
                    }
                }

                if !model.tiles.isEmpty {
                    sectionLabel("Tiles")
                    ForEach(model.tiles) { tile in
                        tileView(tile)
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minWidth: 360, minHeight: 420)
        .background(Color(nsColor: .windowBackgroundColor))
        .overlay {
            if let detailID = model.detailTileID,
               let tile = model.tiles.first(where: { $0.id == detailID }) {
                detailOverlay(tile)
            }
        }
    }

    private func sectionLabel(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.system(size: 10, weight: .semibold))
            .foregroundStyle(.secondary)
            .tracking(0.6)
    }

    @ViewBuilder
    private func tileView(_ tile: CommandCenterModel.Tile) -> some View {
        let context = DropletCommandCenterTileContext(
            tileID: tile.descriptor.id,
            target: .tile(tile.size),
            isEditing: false,
            isLive: model.isPanelOpen,
            isPreview: false,
            options: tile.options,
            openDetail: {
                if tile.descriptor.supportsDetailPopover {
                    model.detailTileID = tile.id
                }
            },
            dismissPanel: { AllieCommandCenterManager.shared.dismissPanel() },
            updateOption: { key, value in
                AllieCommandCenterManager.shared.updateOption(tileID: tile.id, key: key, value: value)
            }
        )
        let content = tile.provider.makeCommandCenterTileView(tile.descriptor.id, context: context)
        VStack(alignment: .leading, spacing: 6) {
            content
                .frame(width: tile.size.frameSize.width, height: tile.size.frameSize.height)
            HStack(spacing: 6) {
                Text(tile.descriptor.title)
                    .font(.system(size: 11, weight: .medium))
                Spacer()
                if tile.descriptor.supportedSizes.count > 1 {
                    Button {
                        let sizes = tile.descriptor.supportedSizes
                        guard let index = sizes.firstIndex(of: tile.size) else { return }
                        let next = sizes[(index + 1) % sizes.count]
                        AllieCommandCenterManager.shared.setSize(tileID: tile.id, size: next)
                    } label: {
                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                            .font(.system(size: 10))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help("Change tile size")
                }
            }
            .frame(width: max(tile.size.frameSize.width, 160))
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color.white.opacity(0.05)))
    }

    @ViewBuilder
    private func detailOverlay(_ tile: CommandCenterModel.Tile) -> some View {
        let context = DropletCommandCenterDetailContext(
            tileID: tile.descriptor.id,
            options: tile.options,
            width: 336,
            dismissDetail: { model.detailTileID = nil },
            dismissPanel: { AllieCommandCenterManager.shared.dismissPanel() },
            updateOption: { key, value in
                AllieCommandCenterManager.shared.updateOption(tileID: tile.id, key: key, value: value)
            }
        )
        if let detail = tile.provider.makeCommandCenterDetailPopover(tile.descriptor.id, context: context) {
            ZStack {
                Color.black.opacity(0.45)
                    .onTapGesture { model.detailTileID = nil }
                detail
                    .padding(14)
                    .background(RoundedRectangle(cornerRadius: 16).fill(Color(nsColor: .windowBackgroundColor)))
                    .shadow(color: .black.opacity(0.35), radius: 18, y: 8)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}
