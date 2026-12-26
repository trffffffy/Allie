//
//  HarnessSimulatorsOverviewPage.swift
//  DroppyKitHarness
//
//  Multi-surface live simulator overview matching Droppy's macOS 27 Clear Sky
//  design: 2x2 live simulator cards (Shelf widget, Command Center tiles,
//  Thunderstorm provider, Backdrop & Host AI), inline Desktop backdrop pause
//  simulation bar, and compiled 6-style Icon Composer renditions.
//

import SwiftUI
import DroppyKit

struct HarnessSimulatorsOverviewPage: View {
    @EnvironmentObject private var session: HarnessSession
    let onNavigate: (HarnessPage) -> Void

    private var activeDisplay: HarnessSimulatedDisplay {
        HarnessSimulatedDisplay(session.environment.notchGeometry)
    }

    private var backdropState: DropletDesktopBackdropState {
        session.workspace.desktopBackdrop.state
    }

    private var aiState: DropletAIState {
        session.workspace.ai.state
    }

    var body: some View {
        VStack(spacing: DroppySpacing.lg) {
            DropletSettingsHeroHeader(
                title: session.manifest?.name ?? type(of: session.droplet).id.rawValue,
                subtitle: "Multi-surface live simulator across shelf, Command Center, Thunderstorm, and backdrop.",
                badge: session.manifest.map { "By \($0.creator.name)" }
            ) { size, radius in
                HarnessDropletIcon(image: session.iconImage, size: size, cornerRadius: radius)
            }

            // 2x2 Live Simulator Overview Grid
            LazyVGrid(
                columns: [
                    GridItem(.flexible(), spacing: 14),
                    GridItem(.flexible(), spacing: 14)
                ],
                spacing: 14
            ) {
                shelfOverviewCard
                commandCenterOverviewCard
                thunderstormOverviewCard
                backdropAndAIOverviewCard
            }

            // Inline Desktop Backdrop Pause Simulation strip
            inlinePauseSimulationBar

            // Compiled macOS 27 icon styles strip
            if !session.iconRenditions.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: "Compiled macOS 27 icon styles")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(AdaptiveColors.primaryTextAuto)
                            Text(verbatim: "Rendered via ictool from \(session.iconRenditionsSource ?? ".build") across all six renditions")
                                .font(.system(size: 11.5))
                                .foregroundStyle(AdaptiveColors.secondaryTextAuto)
                        }
                        Spacer(minLength: 0)
                    }
                    HarnessIconStylesStrip(renditions: session.iconRenditions)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(HarnessClearSkyPalette.cardFill)
                )
            }
        }
    }

    // MARK: - 1. Shelf Widget Card

    private var shelfOverviewCard: some View {
        overviewCard(
            title: "Shelf widget · \(activeDisplay.shortTitle)",
            trailing: session.widgetDescriptors.first.map {
                "\(Int($0.layoutTraits.preferredSoloWidth ?? 420))pt"
            } ?? "Not provided",
            targetPage: .shelfWidget
        ) {
            if let provider = session.droplet as? any ShelfWidgetProviding,
               let descriptor = session.widgetDescriptors.first {
                let previewSize = CGSize(width: 340, height: 116)
                ZStack {
                    LinearGradient(
                        colors: [
                            HarnessClearSkyPalette.ultramarine.opacity(0.65),
                            Color(red: 0.08, green: 0.11, blue: 0.34)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )

                    provider.makeWidgetView(
                        descriptor.id,
                        context: ShelfWidgetContext(
                            availableSize: previewSize,
                            isPaired: false,
                            placement: .solo,
                            isCompact: false,
                            isShelfTransitioning: false,
                            isPreview: true,
                            surface: activeDisplay == .notch ? .builtInNotch : .dynamicIsland,
                            usesIslandCurvature: activeDisplay != .notch,
                            usesAdaptiveForegrounds: false
                        )
                    )
                    .frame(width: previewSize.width, height: previewSize.height)
                    .padding(10)
                    .background(
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .fill(Color.black)
                    )
                    .environment(\.colorScheme, .dark)
                    .scaleEffect(0.86)
                }
                .frame(height: 152)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            } else {
                emptyCardPlaceholder(
                    symbol: "rectangle.split.2x1.fill",
                    message: "Adopt ShelfWidgetProviding to preview solo and paired shelf widgets."
                )
            }
        }
    }

    // MARK: - 2. Command Center Tiles Card

    private var commandCenterOverviewCard: some View {
        let provider = session.droplet as? any CommandCenterTileProviding
        let tiles = provider?.commandCenterTiles ?? []

        return overviewCard(
            title: "Command Center tiles",
            trailing: tiles.isEmpty ? "Not provided" : "\(tiles.count) tile(s)",
            targetPage: .commandCenter
        ) {
            if let provider, !tiles.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    if let first = tiles.first {
                        let size = first.supportedSizes.contains(.wide) ? DropletCommandCenterTileSize.wide : first.defaultSize
                        provider.makeCommandCenterTileView(
                            first.id,
                            context: DropletCommandCenterTileContext(
                                tileID: first.id,
                                target: .tile(size),
                                isEditing: false,
                                isLive: true,
                                isPreview: true
                            )
                        )
                        .frame(maxWidth: .infinity)
                        .frame(height: 76)
                    }

                    HStack(spacing: 8) {
                        if let status = session.commandCenterLiveStatus {
                            HStack(spacing: 5) {
                                if let symbol = status.systemImage {
                                    Image(systemName: symbol)
                                        .font(.system(size: 11, weight: .semibold))
                                }
                                Text(verbatim: status.text)
                                    .font(.system(size: 11.5, weight: .semibold).monospacedDigit())
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Capsule(style: .continuous).fill(Color.black))
                            .foregroundStyle(.white)
                        } else {
                            HarnessPill(text: "Grid + Detail Popover ready", tone: .good)
                        }
                        Spacer(minLength: 0)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, minHeight: 152, alignment: .topLeading)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(HarnessClearSkyPalette.wellFill)
                )
            } else {
                emptyCardPlaceholder(
                    symbol: "square.grid.2x2.fill",
                    message: "Adopt CommandCenterTileProviding for multi-size tiles and island compact widgets."
                )
            }
        }
    }

    // MARK: - 3. Thunderstorm Provider Card

    private var thunderstormOverviewCard: some View {
        let provider = session.droplet as? any ThunderstormProviding
        let commands = provider?.thunderstormCommands ?? []
        let slashes = provider?.thunderstormSlashCommands ?? []

        return overviewCard(
            title: "Thunderstorm provider",
            trailing: provider == nil ? "Not provided" : "Instant + Cmd+K",
            targetPage: .thunderstorm
        ) {
            if provider != nil {
                VStack(alignment: .leading, spacing: 8) {
                    if commands.isEmpty && slashes.isEmpty {
                        Text(verbatim: "Dynamic search provider active. Open Thunderstorm simulator to test live queries and Cmd+K actions.")
                            .font(.system(size: 12))
                            .foregroundStyle(AdaptiveColors.secondaryTextAuto)
                    } else {
                        ForEach(commands.prefix(2)) { command in
                            HStack(spacing: 8) {
                                HarnessCategoryIcon(
                                    symbol: command.systemImage,
                                    tint: HarnessClearSkyPalette.ultramarine,
                                    size: 24,
                                    cornerRadius: 6
                                )
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(verbatim: command.title)
                                        .font(.system(size: 12.5, weight: .semibold))
                                        .foregroundStyle(AdaptiveColors.primaryTextAuto)
                                        .lineLimit(1)
                                    if let subtitle = command.subtitle {
                                        Text(verbatim: subtitle)
                                            .font(.system(size: 11))
                                            .foregroundStyle(AdaptiveColors.secondaryTextAuto)
                                            .lineLimit(1)
                                    }
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 7)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .fill(HarnessClearSkyPalette.cardFill)
                            )
                        }

                        if !slashes.isEmpty {
                            HStack(spacing: 6) {
                                ForEach(slashes.prefix(3)) { slash in
                                    HarnessPill(text: "/\(slash.command)", tone: .good)
                                }
                            }
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(12)
                .frame(maxWidth: .infinity, minHeight: 152, alignment: .topLeading)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(HarnessClearSkyPalette.wellFill)
                )
            } else {
                emptyCardPlaceholder(
                    symbol: "bolt.circle.fill",
                    message: "Adopt ThunderstormProviding for live launcher results, previews, and /slash commands."
                )
            }
        }
    }

    // MARK: - 4. Backdrop & Host AI Card

    private var backdropAndAIOverviewCard: some View {
        overviewCard(
            title: "Backdrop & Host AI",
            trailing: "1.33 · 1.34 services",
            targetPage: .desktopBackdrop
        ) {
            HStack(spacing: 10) {
                // Backdrop mini tile
                Button {
                    onNavigate(.desktopBackdrop)
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text(verbatim: "Backdrop")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.white)
                            Spacer(minLength: 0)
                            Circle()
                                .fill(backdropState.isPaused ? Color.orange : Color.green)
                                .frame(width: 7, height: 7)
                        }
                        Spacer(minLength: 0)
                        Text(verbatim: "Display 1 · \(backdropState.isPaused ? "Paused" : "Active")")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(.white)
                        Text(verbatim: "\(backdropState.frameRateCap) fps cap · \(backdropState.isOwner ? "Owner" : "Standby")")
                            .font(.system(size: 10.5))
                            .foregroundStyle(.white.opacity(0.78))
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, minHeight: 132, alignment: .topLeading)
                    .background(
                        LinearGradient(
                            colors: [
                                HarnessClearSkyPalette.ultramarine,
                                Color(red: 0.08, green: 0.12, blue: 0.42)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)

                // Host AI mini tile
                Button {
                    onNavigate(.hostAI)
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            HarnessCategoryIcon(
                                symbol: "cpu.fill",
                                tint: HarnessClearSkyPalette.ultramarine,
                                size: 20,
                                cornerRadius: 5
                            )
                            Text(verbatim: aiState.models.first?.name ?? "Host AI")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(AdaptiveColors.primaryTextAuto)
                                .lineLimit(1)
                        }
                        Text(verbatim: aiState.isReady
                             ? "\(aiState.models.count) simulated model(s) ready for streaming."
                             : (aiState.statusMessage ?? "Grant \"ai\" capability to stream."))
                            .font(.system(size: 11))
                            .foregroundStyle(AdaptiveColors.secondaryTextAuto)
                            .lineLimit(3)
                        Spacer(minLength: 0)
                        Text(verbatim: "\(session.workspace.ai.recordedRequests.count) request(s) logged")
                            .font(.system(size: 10.5, weight: .medium).monospacedDigit())
                            .foregroundStyle(HarnessClearSkyPalette.ultramarineSoft)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, minHeight: 132, alignment: .topLeading)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(HarnessClearSkyPalette.wellFill)
                    )
                }
                .buttonStyle(.plain)
            }
            .frame(minHeight: 152)
        }
    }

    // MARK: - Inline Desktop Backdrop Pause Bar

    private var inlinePauseSimulationBar: some View {
        let reasons = backdropState.globalPauseReasons
        let isActive = reasons.isEmpty

        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: "Desktop backdrop pause simulation")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(AdaptiveColors.primaryTextAuto)
                Text(verbatim: "Verify how your wallpaper responds to battery, occlusion, or lock events")
                    .font(.system(size: 11.5))
                    .foregroundStyle(AdaptiveColors.secondaryTextAuto)
            }

            Spacer(minLength: 8)

            HStack(spacing: 6) {
                pauseChip("Active", isSelected: isActive) {
                    session.workspace.desktopBackdrop.setGlobalPauseReasons([])
                }
                pauseChip("Battery", isSelected: reasons.contains(.onBattery)) {
                    toggleGlobalPause(.onBattery)
                }
                pauseChip("Occluded", isSelected: reasons.contains(.occluded)) {
                    toggleGlobalPause(.occluded)
                }
                pauseChip("Locked", isSelected: reasons.contains(.screenLocked)) {
                    toggleGlobalPause(.screenLocked)
                }
            }
        }
        .padding(16)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(HarnessClearSkyPalette.cardFill)
        )
    }

    private func pauseChip(_ title: String, isSelected: Bool, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(
                isSelected
                    ? AnyButtonStyleBox(DroppyAccentButtonStyle(size: .small))
                    : AnyButtonStyleBox(DroppyQuietButtonStyle(size: .small))
            )
    }

    private func toggleGlobalPause(_ reason: DropletDesktopBackdropPauseReason) {
        var next = backdropState.globalPauseReasons
        if next.contains(reason) {
            next.remove(reason)
        } else {
            next.insert(reason)
        }
        session.workspace.desktopBackdrop.setGlobalPauseReasons(next)
    }

    // MARK: - Shared Card Chrome

    private func overviewCard<Content: View>(
        title: String,
        trailing: String,
        targetPage: HarnessPage,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text(verbatim: title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(AdaptiveColors.primaryTextAuto)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Button {
                    onNavigate(targetPage)
                } label: {
                    Text(verbatim: trailing)
                        .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(AdaptiveColors.secondaryTextAuto)
                }
                .buttonStyle(.plain)
            }

            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(HarnessClearSkyPalette.cardFill)
        )
    }

    private func emptyCardPlaceholder(symbol: String, message: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 22, weight: .medium))
                .foregroundStyle(AdaptiveColors.secondaryTextAuto.opacity(0.75))
            Text(verbatim: message)
                .font(.system(size: 11.5))
                .foregroundStyle(AdaptiveColors.secondaryTextAuto)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 260)
        }
        .frame(maxWidth: .infinity, minHeight: 152)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(HarnessClearSkyPalette.wellFill)
        )
    }
}
