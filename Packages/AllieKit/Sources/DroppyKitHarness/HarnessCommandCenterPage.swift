//
//  HarnessCommandCenterPage.swift
//  DroppyKitHarness
//
//  Live simulator for DroppyKit 1.35.0 Command Center tiles
//  (`CommandCenterTileProviding` and `host.commandCenter`): 4-column tile grid,
//  all six tile footprints (`small` through `hero`), `.islandCompact` side
//  widget, Edit Mode resizing, Liquid Glass detail popovers, and live menu bar
//  status readouts.
//

import SwiftUI
import DroppyKit

struct HarnessCommandCenterPage: View {
    @EnvironmentObject private var session: HarnessSession
    @EnvironmentObject private var recorder: HarnessRecorder

    @State private var isEditing = false
    @State private var isLive = true
    @State private var isPreviewMode = false
    @State private var sizeOverrides: [DropletCommandCenterTileID: DropletCommandCenterTileSize] = [:]
    @State private var optionsByTile: [DropletCommandCenterTileID: [String: String]] = [:]
    @State private var activeDetailTileID: DropletCommandCenterTileID?

    private var provider: (any CommandCenterTileProviding)? {
        session.droplet as? any CommandCenterTileProviding
    }

    private var descriptors: [DropletCommandCenterTileDescriptor] {
        provider?.commandCenterTiles ?? []
    }

    private var service: HarnessCommandCenterService {
        session.workspace.commandCenter
    }

    var body: some View {
        VStack(spacing: DroppySpacing.lg) {
            DropletSettingsHeroHeader(
                title: "Command Center",
                subtitle: "Live 4-column tile grid, Edit Mode sizing, detail popovers, island compact slots, and menu bar status.",
                badge: "DroppyKit 1.35"
            ) { size, radius in
                HarnessCategoryIcon(
                    symbol: "square.grid.2x2.fill",
                    tint: HarnessClearSkyPalette.ultramarine,
                    size: size,
                    cornerRadius: radius
                )
            }

            if let provider {
                controlsCard
                liveStatusCard

                if descriptors.isEmpty {
                    DropletSettingsCard {
                        DropletStackedRow(
                            title: "No tiles declared",
                            infoTip: "Return one or more DropletCommandCenterTileDescriptor values from commandCenterTiles."
                        ) { EmptyView() }
                    }
                } else {
                    interactivePanelStage(provider: provider)
                    islandCompactStage(provider: provider)
                    sizeGalleryStage(provider: provider)
                    descriptorsCard
                }

                hostServiceCard
            } else {
                HarnessMissingSurface(
                    surface: "Command Center tiles",
                    protocolName: "CommandCenterTileProviding",
                    manifestValue: "command-center (capability)"
                )
                hostServiceCard
            }
        }
        .onChange(of: recorder.commandCenterDetailRequestTileID) { _, requestedID in
            if let requestedID {
                activeDetailTileID = requestedID
            }
        }
    }

    // MARK: - Controls & Live Status

    private var controlsCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HarnessSectionHeader("Simulation controls")
            DropletSettingsCard {
                DropletToggleRow(
                    title: "Edit mode",
                    subtitle: "Disables tile taps and shows size-stepping controls across each tile's supportedSizes.",
                    isOn: $isEditing
                )
                DropletSettingsDivider()
                DropletToggleRow(
                    title: "Live updates",
                    subtitle: "Sets context.isLive to mirror an open, visible Command Center panel.",
                    isOn: $isLive
                )
                DropletSettingsDivider()
                DropletToggleRow(
                    title: "Gallery preview mode",
                    subtitle: "Sets context.isPreview to verify how tiles render statically inside Settings.",
                    isOn: $isPreviewMode
                )
            }
        }
    }

    private var liveStatusCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HarnessSectionHeader("Menu bar live status", trailing: session.commandCenterLiveStatus == nil ? nil : "publishing")
            DropletSettingsCard {
                if let status = session.commandCenterLiveStatus {
                    DropletControlRow(
                        title: "Readout beside menu bar icon",
                        infoTip: status.accessibilityLabel ?? "Published at <= 1 Hz via commandCenterLiveStatus."
                    ) {
                        HStack(spacing: 6) {
                            if let symbol = status.systemImage, !symbol.isEmpty {
                                Image(systemName: symbol)
                                    .font(.system(size: 12, weight: .semibold))
                                    .symbolVariant(.fill)
                                    .foregroundStyle(
                                        HarnessClearSkyPalette.color(hex: status.tintHex)
                                            ?? AdaptiveColors.primaryTextAuto
                                    )
                            }
                            Text(verbatim: status.text)
                                .font(.system(size: 12.5, weight: .semibold, design: .rounded).monospacedDigit())
                                .foregroundStyle(AdaptiveColors.primaryTextAuto)
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Capsule(style: .continuous).fill(HarnessClearSkyPalette.wellFill))
                    }
                } else {
                    DropletStackedRow(
                        title: "No live status published",
                        infoTip: "Emit a DropletCommandCenterLiveStatus from commandCenterLiveStatus to preview a compact readout beside Droppy's menu bar icon."
                    ) { EmptyView() }
                }
            }
        }
    }

    // MARK: - Interactive Command Center Panel Stage

    private func interactivePanelStage(provider: any CommandCenterTileProviding) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HarnessSectionHeader(
                "Command Center panel",
                trailing: service.isPanelOpen ? "open" : "dismissed"
            )

            HarnessStageFrame(caption: "352pt panel · 4-column grid · 78pt cells · 8pt spacing") {
                VStack(spacing: DroppySpacing.md) {
                    panelSurface(provider: provider)

                    if let activeID = activeDetailTileID,
                       let descriptor = descriptors.first(where: { $0.id == activeID }) {
                        detailPopoverStage(provider: provider, descriptor: descriptor)
                    }
                }
            }
        }
    }

    private func panelSurface(provider: any CommandCenterTileProviding) -> some View {
        let gridRows = layoutRows(for: descriptors)

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(verbatim: session.manifest?.name ?? "Command Center")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(AdaptiveColors.primaryTextAuto)
                Spacer(minLength: 0)
                if isEditing {
                    HarnessPill(text: "Editing", tone: .warning)
                }
                Button(isEditing ? "Done" : "Edit") {
                    withAnimation(DroppyAnimation.hoverQuick) {
                        isEditing.toggle()
                    }
                }
                .buttonStyle(DroppyQuietButtonStyle(size: .small))
            }

            VStack(alignment: .leading, spacing: 8) {
                ForEach(Array(gridRows.enumerated()), id: \.offset) { _, row in
                    HStack(alignment: .top, spacing: 8) {
                        ForEach(row, id: \.id) { descriptor in
                            tileContainer(provider: provider, descriptor: descriptor)
                        }
                        Spacer(minLength: 0)
                    }
                }
            }
        }
        .padding(12)
        .frame(width: 360, alignment: .topLeading)
        .background(
            DroppyPanelSurface(cornerRadius: 24)
        )
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .shadow(color: Color.black.opacity(0.24), radius: 18, x: 0, y: 8)
    }

    private func tileContainer(
        provider: any CommandCenterTileProviding,
        descriptor: DropletCommandCenterTileDescriptor
    ) -> some View {
        let size = activeSize(for: descriptor)
        let frame = size.frameSize
        let context = makeTileContext(for: descriptor, target: .tile(size))

        return ZStack(alignment: .topTrailing) {
            provider.makeCommandCenterTileView(descriptor.id, context: context)
                .frame(width: frame.width, height: frame.height)

            if isEditing && descriptor.supportedSizes.count > 1 {
                Button {
                    cycleSize(for: descriptor)
                } label: {
                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                        .font(.system(size: 9.5, weight: .bold))
                }
                .buttonStyle(DroppyCircleButtonStyle(size: 22))
                .padding(5)
                .help("Step tile size (\(size.displayName))")
            } else if !isEditing && descriptor.supportsDetailPopover {
                Button {
                    activeDetailTileID = descriptor.id
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9.5, weight: .bold))
                }
                .buttonStyle(DroppyCircleButtonStyle(size: 20))
                .padding(6)
                .help("Open detail popover")
            }
        }
        .frame(width: frame.width, height: frame.height)
    }

    @ViewBuilder
    private func detailPopoverStage(
        provider: any CommandCenterTileProviding,
        descriptor: DropletCommandCenterTileDescriptor
    ) -> some View {
        let detailContext = DropletCommandCenterDetailContext(
            tileID: descriptor.id,
            options: resolvedOptions(for: descriptor),
            width: 336,
            dismissDetail: {
                activeDetailTileID = nil
            },
            dismissPanel: {
                activeDetailTileID = nil
                service.setPanelOpen(false)
            },
            updateOption: { key, value in
                updateOption(for: descriptor.id, key: key, value: value)
            }
        )

        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Button {
                    activeDetailTileID = nil
                } label: {
                    Image(systemName: "chevron.left")
                }
                .buttonStyle(DroppyCircleButtonStyle(size: 24))

                Text(verbatim: "\(descriptor.title) detail")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(AdaptiveColors.primaryTextAuto)

                Spacer(minLength: 0)

                HarnessPill(text: "Detail popover", tone: .good)
            }

            if let detailView = provider.makeCommandCenterDetailPopover(descriptor.id, context: detailContext) {
                detailView
                    .frame(width: 336, alignment: .topLeading)
            } else {
                Text(verbatim: "makeCommandCenterDetailPopover returned nil for \"\(descriptor.id.rawValue)\".")
                    .font(.system(size: 12))
                    .foregroundStyle(AdaptiveColors.secondaryTextAuto)
                    .padding(.vertical, 8)
            }
        }
        .padding(14)
        .frame(width: 360, alignment: .topLeading)
        .background(DroppyPanelSurface(cornerRadius: 22))
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .shadow(color: Color.black.opacity(0.22), radius: 16, x: 0, y: 8)
    }

    // MARK: - Island Compact & Size Gallery

    @ViewBuilder
    private func islandCompactStage(provider: any CommandCenterTileProviding) -> some View {
        let compactDescriptors = descriptors.filter(\.supportsIslandCompact)
        if !compactDescriptors.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                HarnessSectionHeader("Island compact side widgets")
                HarnessStageFrame(caption: "Rendered with target: .islandCompact on dark island chrome") {
                    HStack(spacing: 12) {
                        ForEach(compactDescriptors) { descriptor in
                            let context = makeTileContext(for: descriptor, target: .islandCompact)
                            HStack(spacing: 6) {
                                provider.makeCommandCenterTileView(descriptor.id, context: context)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Capsule(style: .continuous).fill(Color.black))
                            .environment(\.colorScheme, .dark)
                        }
                    }
                }
            }
        }
    }

    private func sizeGalleryStage(provider: any CommandCenterTileProviding) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HarnessSectionHeader("All declared sizes")
            DropletSettingsCard {
                ForEach(Array(descriptors.enumerated()), id: \.element.id) { index, descriptor in
                    if index > 0 { DropletSettingsDivider() }
                    DropletStackedRow(
                        title: descriptor.title,
                        infoTip: descriptor.subtitle ?? "Tile id: \(descriptor.id.rawValue)"
                    ) {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(alignment: .top, spacing: 12) {
                                ForEach(descriptor.supportedSizes, id: \.self) { size in
                                    VStack(alignment: .leading, spacing: 6) {
                                        provider.makeCommandCenterTileView(
                                            descriptor.id,
                                            context: makeTileContext(for: descriptor, target: .tile(size))
                                        )
                                        .frame(width: size.frameSize.width, height: size.frameSize.height)

                                        Text(verbatim: size.displayName)
                                            .font(.system(size: 11, weight: .medium))
                                            .foregroundStyle(AdaptiveColors.secondaryTextAuto)
                                    }
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
            }
        }
    }

    // MARK: - Descriptors & Host Service Inspector

    private var descriptorsCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HarnessSectionHeader("Tile options inspector")
            DropletSettingsCard {
                ForEach(Array(descriptors.enumerated()), id: \.element.id) { index, descriptor in
                    if index > 0 { DropletSettingsDivider() }
                    let currentOptions = resolvedOptions(for: descriptor)
                    DropletControlRow(
                        title: descriptor.title,
                        infoTip: "ID: \(descriptor.id.rawValue) · Supported: \(descriptor.supportedSizes.map(\.rawValue).joined(separator: ", "))"
                    ) {
                        HStack(spacing: 8) {
                            if descriptor.supportsDetailPopover {
                                Button("Open detail") {
                                    activeDetailTileID = descriptor.id
                                }
                                .buttonStyle(DroppyQuietButtonStyle(size: .small))
                            }
                            DropletValuePill(
                                text: currentOptions.isEmpty
                                    ? "No options"
                                    : "\(currentOptions.count) option(s)"
                            )
                        }
                    }
                }
            }
        }
    }

    private var hostServiceCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HarnessSectionHeader("Host service (host.commandCenter)")
            DropletSettingsCard {
                DropletControlRow(title: "Panel state") {
                    HarnessPill(
                        text: service.isPanelOpen ? "Open" : "Dismissed",
                        tone: service.isPanelOpen ? .good : .neutral
                    )
                }
                DropletSettingsDivider()
                DropletControlRow(title: "Tile reloads requested") {
                    DropletValuePill(text: "\(service.reloadCount)")
                }
                DropletSettingsDivider()
                DropletControlRow(title: "Live status invalidations") {
                    DropletValuePill(text: "\(service.liveStatusInvalidationCount)")
                }
                DropletSettingsDivider()
                DropletStackedRow(title: "Mock actions") {
                    HStack(spacing: 8) {
                        Button(service.isPanelOpen ? "Simulate dismiss" : "Simulate open") {
                            service.setPanelOpen(!service.isPanelOpen)
                        }
                        .buttonStyle(DroppyQuietButtonStyle(size: .small))

                        Button("Request reload") {
                            session.host.commandCenter.reloadTiles()
                        }
                        .buttonStyle(DroppyQuietButtonStyle(size: .small))

                        Button("Invalidate status") {
                            session.host.commandCenter.invalidateLiveStatus()
                        }
                        .buttonStyle(DroppyQuietButtonStyle(size: .small))
                    }
                }
            }
        }
    }

    // MARK: - Helpers

    private func activeSize(for descriptor: DropletCommandCenterTileDescriptor) -> DropletCommandCenterTileSize {
        sizeOverrides[descriptor.id] ?? descriptor.defaultSize
    }

    private func cycleSize(for descriptor: DropletCommandCenterTileDescriptor) {
        let sizes = descriptor.supportedSizes
        guard sizes.count > 1 else { return }
        let current = activeSize(for: descriptor)
        let index = sizes.firstIndex(of: current) ?? 0
        sizeOverrides[descriptor.id] = sizes[(index + 1) % sizes.count]
    }

    private func resolvedOptions(for descriptor: DropletCommandCenterTileDescriptor) -> [String: String] {
        optionsByTile[descriptor.id] ?? descriptor.defaultOptions
    }

    private func updateOption(for tileID: DropletCommandCenterTileID, key: String, value: String?) {
        var current = optionsByTile[tileID]
            ?? descriptors.first(where: { $0.id == tileID })?.defaultOptions
            ?? [:]
        if let value {
            current[key] = value
        } else {
            current.removeValue(forKey: key)
        }
        optionsByTile[tileID] = current
    }

    private func makeTileContext(
        for descriptor: DropletCommandCenterTileDescriptor,
        target: DropletCommandCenterTileRenderTarget
    ) -> DropletCommandCenterTileContext {
        DropletCommandCenterTileContext(
            tileID: descriptor.id,
            target: target,
            isEditing: isEditing,
            isLive: isLive,
            isPreview: isPreviewMode,
            options: resolvedOptions(for: descriptor),
            openDetail: {
                activeDetailTileID = descriptor.id
            },
            dismissPanel: {
                activeDetailTileID = nil
                service.setPanelOpen(false)
            },
            updateOption: { key, value in
                updateOption(for: descriptor.id, key: key, value: value)
            }
        )
    }

    private func layoutRows(for items: [DropletCommandCenterTileDescriptor]) -> [[DropletCommandCenterTileDescriptor]] {
        var rows: [[DropletCommandCenterTileDescriptor]] = []
        var currentRow: [DropletCommandCenterTileDescriptor] = []
        var usedColumns = 0

        for item in items {
            let columns = activeSize(for: item).columns
            if usedColumns + columns > 4, !currentRow.isEmpty {
                rows.append(currentRow)
                currentRow = []
                usedColumns = 0
            }
            currentRow.append(item)
            usedColumns += columns
        }
        if !currentRow.isEmpty {
            rows.append(currentRow)
        }
        return rows
    }
}
