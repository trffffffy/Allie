//
//  HarnessDesktopBackdropPage.swift
//  DroppyKitHarness
//
//  Live simulator for DroppyKit 1.33.0 Desktop Backdrops
//  (`host.desktopBackdrop` / `HarnessDesktopBackdropService`): live monitor
//  preview canvas, wallpaper ownership toggle, multi-display topology switch,
//  frame-rate cap picker, power/occlusion pause toggles, and provider reload.
//

import AppKit
import SwiftUI
import DroppyKit

struct HarnessDesktopBackdropPage: View {
    @EnvironmentObject private var session: HarnessSession
    @State private var selectedDisplayID: UInt32 = HarnessDesktopBackdropService.defaultMainDisplay.id

    private static let secondaryDisplay = DropletDesktopDisplay(
        id: 2,
        name: "Studio Display",
        frame: CGRect(x: 1512, y: 0, width: 2560, height: 1440),
        visibleFrame: CGRect(x: 1512, y: 74, width: 2560, height: 1338),
        backingScaleFactor: 2.0,
        isMain: false
    )

    private var service: HarnessDesktopBackdropService {
        session.workspace.desktopBackdrop
    }

    private var state: DropletDesktopBackdropState {
        service.state
    }

    private var selectedDisplay: DropletDesktopDisplay {
        state.displays.first(where: { $0.id == selectedDisplayID })
            ?? state.displays.first
            ?? HarnessDesktopBackdropService.defaultMainDisplay
    }

    private var isMultiDisplay: Bool {
        state.displays.count > 1
    }

    var body: some View {
        VStack(spacing: DroppySpacing.lg) {
            DropletSettingsHeroHeader(
                title: "Desktop backdrop",
                subtitle: "Live monitor preview behind desktop icons with ownership, multi-display, FPS cap, and pause simulation.",
                badge: "DroppyKit 1.33"
            ) { size, radius in
                HarnessCategoryIcon(
                    symbol: "photo.fill.on.rectangle.fill",
                    tint: .teal,
                    size: size,
                    cornerRadius: radius
                )
            }

            monitorPreviewStage
            ownershipAndTopologyCard
            pauseSimulationGrid
            statusSummaryCard
        }
    }

    // MARK: - Live Monitor Canvas

    private var monitorPreviewStage: some View {
        let display = selectedDisplay
        let activeContent = service.activeContentByDisplay[display.id]
        let context = service.context(forDisplay: display.id)
            ?? DropletDesktopBackdropContext(display: display, isPaused: state.isPaused, pauseReasons: state.globalPauseReasons, frameRateCap: state.frameRateCap)

        return VStack(alignment: .leading, spacing: 0) {
            HarnessSectionHeader(
                "Simulated display · \(display.name)",
                trailing: context.isPaused ? "paused" : "live · \(context.frameRateCap) fps"
            )

            HarnessStageFrame(
                caption: "\(Int(display.frame.width)) x \(Int(display.frame.height)) · \(Int(display.backingScaleFactor))x · \(state.isOwner ? "Owner" : "Not owner")"
            ) {
                VStack(spacing: DroppySpacing.md) {
                    if state.displays.count > 1 {
                        Picker("Display", selection: $selectedDisplayID) {
                            ForEach(state.displays) { item in
                                Text(verbatim: item.name).tag(item.id)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(maxWidth: 360)
                    }

                    ZStack {
                        // Underlying macOS wallpaper placeholder (visible if backdrop is transparent or empty)
                        LinearGradient(
                            colors: [
                                HarnessClearSkyPalette.ultramarine.opacity(0.75),
                                Color(red: 0.08, green: 0.11, blue: 0.34)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )

                        if let activeContent {
                            backdropContentPreview(activeContent, context: context)
                        } else {
                            VStack(spacing: 8) {
                                Image(systemName: "photo.on.rectangle.angled")
                                    .font(.system(size: 28, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.8))
                                Text(verbatim: state.isOwner
                                     ? "No desktop backdrop mounted on this display yet."
                                     : "Wallpaper ownership is off for this droplet.")
                                    .font(.system(size: 13, weight: .semibold))
                                    .foregroundStyle(.white)
                                Text(verbatim: "Call host.desktopBackdrop.set(_:on:) or registerProvider(_:) with the desktop-backdrop capability.")
                                    .font(.system(size: 11.5))
                                    .foregroundStyle(.white.opacity(0.75))
                                    .multilineTextAlignment(.center)
                                    .frame(maxWidth: 360)
                            }
                            .padding(20)
                        }

                        // Subtle simulated macOS menu bar & Dock indicators so depth reads naturally
                        VStack {
                            HStack(spacing: 8) {
                                Circle().fill(.white.opacity(0.75)).frame(width: 6, height: 6)
                                Text(verbatim: display.name)
                                    .font(.system(size: 10, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.85))
                                Spacer(minLength: 0)
                                Text(verbatim: context.isPaused ? "Paused" : "\(context.frameRateCap) fps")
                                    .font(.system(size: 10, weight: .medium).monospacedDigit())
                                    .foregroundStyle(.white.opacity(0.85))
                            }
                            .padding(.horizontal, 12)
                            .frame(height: 22)
                            .background(Color.black.opacity(0.32))

                            Spacer(minLength: 0)

                            Capsule(style: .continuous)
                                .fill(.white.opacity(0.22))
                                .frame(width: 140, height: 14)
                                .padding(.bottom, 8)
                        }
                        .allowsHitTesting(false)
                    }
                    .frame(maxWidth: .infinity)
                    .aspectRatio(16 / 10, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
            }
        }
    }

    @ViewBuilder
    private func backdropContentPreview(
        _ content: DropletDesktopBackdropContent,
        context: DropletDesktopBackdropContext
    ) -> some View {
        switch content {
        case .view(let id, let isTransparent, _, let makeContent):
            ZStack {
                if !isTransparent {
                    Color.black
                }
                makeContent(context)
                    .environment(\.droppyDesktopBackdropContext, context)
                    .environment(\.droppyDesktopBackdropIsPaused, context.isPaused)
                    .environment(\.droppyDesktopBackdropDisplay, context.display)
                    .environment(\.droppyDesktopBackdropPauseReasons, context.pauseReasons)
                    .environment(\.droppyDesktopBackdropFrameRateCap, context.frameRateCap)
            }
            .id(id)

        case .video(let video):
            ZStack {
                if let posterURL = video.posterURL,
                   let posterImage = NSImage(contentsOf: posterURL) {
                    Image(nsImage: posterImage)
                        .resizable()
                        .aspectRatio(contentMode: video.scaling == .fit ? .fit : .fill)
                } else {
                    Color.black.opacity(0.55)
                }

                VStack(spacing: 6) {
                    Image(systemName: context.isPaused ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 30, weight: .semibold))
                        .foregroundStyle(.white)
                    Text(verbatim: video.url.lastPathComponent)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                    Text(verbatim: "Video · \(video.scaling.rawValue) · \(String(format: "%.1fx", video.playbackRate))")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.8))
                }
                .padding(14)
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.black.opacity(0.45))
                )
            }

        @unknown default:
            EmptyView()
        }
    }

    // MARK: - Ownership, Displays & FPS Cap

    private var ownershipAndTopologyCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HarnessSectionHeader("Ownership & display topology")
            DropletSettingsCard {
                DropletToggleRow(
                    title: "Selected wallpaper owner",
                    subtitle: "Mirrors Droppy Settings, Theming, Desktop wallpaper. Only the selected owner can mount backdrops.",
                    isOn: Binding(
                        get: { state.isOwner },
                        set: { service.setIsOwner($0) }
                    )
                )
                DropletSettingsDivider()
                DropletToggleRow(
                    title: "Simulate second display (Studio Display)",
                    subtitle: "Tests multi-display provider queries and per-display pause state.",
                    isOn: Binding(
                        get: { isMultiDisplay },
                        set: { enabled in
                            let displays = enabled
                                ? [HarnessDesktopBackdropService.defaultMainDisplay, Self.secondaryDisplay]
                                : [HarnessDesktopBackdropService.defaultMainDisplay]
                            service.setDisplays(displays)
                            if !displays.contains(where: { $0.id == selectedDisplayID }) {
                                selectedDisplayID = HarnessDesktopBackdropService.defaultMainDisplay.id
                            }
                        }
                    )
                )
                DropletSettingsDivider()
                DropletControlRow(
                    title: "Frame rate cap",
                    infoTip: "Delivered via context.frameRateCap and environment.droppyDesktopBackdropFrameRateCap."
                ) {
                    Picker("FPS", selection: Binding(
                        get: { state.frameRateCap },
                        set: { service.setFrameRateCap($0) }
                    )) {
                        Text("15 fps").tag(15)
                        Text("24 fps").tag(24)
                        Text("30 fps").tag(30)
                        Text("60 fps").tag(60)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 240)
                }
                DropletSettingsDivider()
                DropletControlRow(
                    title: "Provider reload",
                    infoTip: service.hasProvider
                        ? "Invokes the droplet's registered provider across all simulated displays."
                        : "Register a closure with host.desktopBackdrop.registerProvider(_:) to enable reload."
                ) {
                    Button("Reload provider") {
                        _ = session.host.desktopBackdrop.requestReload(on: .all)
                    }
                    .buttonStyle(DroppyQuietButtonStyle(size: .small))
                    .disabled(!service.hasProvider)
                }
            }
        }
    }

    // MARK: - Power & Pause Reason Toggles

    private var pauseSimulationGrid: some View {
        let items: [DropletSettingsToggleTileItem] = DropletDesktopBackdropPauseReason.allCases.map { reason in
            DropletSettingsToggleTileItem(
                id: reason.rawValue,
                title: Self.pauseTitle(for: reason),
                subtitle: Self.pauseSubtitle(for: reason),
                systemImage: Self.pauseSymbol(for: reason),
                isEnabled: isPauseReasonActive(reason)
            )
        }

        return DropletSettingsToggleTileGrid(
            title: "Pause simulation",
            items: items,
            columns: 3,
            showsEnabledCount: true
        ) { rawID in
            guard let reason = DropletDesktopBackdropPauseReason(rawValue: rawID) else { return }
            togglePauseReason(reason)
        }
    }

    private var statusSummaryCard: some View {
        VStack(alignment: .leading, spacing: 0) {
            HarnessSectionHeader("Backdrop telemetry")
            DropletSettingsCard {
                DropletControlRow(title: "Provider registered") {
                    HarnessPill(text: service.hasProvider ? "Yes" : "No", tone: service.hasProvider ? .good : .neutral)
                }
                DropletSettingsDivider()
                DropletControlRow(title: "Active displays") {
                    DropletValuePill(text: "\(state.activeDisplayIDs.count) of \(state.displays.count)")
                }
                DropletSettingsDivider()
                DropletControlRow(title: "Reload count") {
                    DropletValuePill(text: "\(service.reloadCount)")
                }
                DropletSettingsDivider()
                DropletControlRow(title: "Synced poster (selected display)") {
                    DropletValuePill(
                        text: service.syncedPosterURLByDisplay[selectedDisplay.id]?.lastPathComponent ?? "None"
                    )
                }
            }
        }
    }

    // MARK: - Helpers

    private func isPauseReasonActive(_ reason: DropletDesktopBackdropPauseReason) -> Bool {
        if reason == .occluded || reason == .fullScreenApp {
            return state.pauseReasonsByDisplay[selectedDisplay.id]?.contains(reason) ?? false
        }
        return state.globalPauseReasons.contains(reason)
    }

    private func togglePauseReason(_ reason: DropletDesktopBackdropPauseReason) {
        if reason == .occluded || reason == .fullScreenApp {
            var displayReasons = state.pauseReasonsByDisplay[selectedDisplay.id] ?? []
            displayReasons.subtract(state.globalPauseReasons)
            if displayReasons.contains(reason) {
                displayReasons.remove(reason)
            } else {
                displayReasons.insert(reason)
            }
            service.setPauseReasons(displayReasons, forDisplay: selectedDisplay.id)
        } else {
            var globalReasons = state.globalPauseReasons
            if globalReasons.contains(reason) {
                globalReasons.remove(reason)
            } else {
                globalReasons.insert(reason)
            }
            service.setGlobalPauseReasons(globalReasons)
        }
    }

    private static func pauseTitle(for reason: DropletDesktopBackdropPauseReason) -> String {
        switch reason {
        case .screenLocked: return "Screen locked"
        case .displayAsleep: return "Display asleep"
        case .systemAsleep: return "System asleep"
        case .onBattery: return "On battery"
        case .lowPowerMode: return "Low power"
        case .thermalPressure: return "Thermal"
        case .occluded: return "Occluded"
        case .fullScreenApp: return "Full-screen"
        case .userPaused: return "User paused"
        @unknown default: return reason.rawValue
        }
    }

    private static func pauseSubtitle(for reason: DropletDesktopBackdropPauseReason) -> String {
        switch reason {
        case .screenLocked: return "Global lock event"
        case .displayAsleep: return "Monitor off"
        case .systemAsleep: return "Mac sleeping"
        case .onBattery: return "Unplugged power"
        case .lowPowerMode: return "Energy saver"
        case .thermalPressure: return "Serious/critical"
        case .occluded: return "Selected display"
        case .fullScreenApp: return "Selected display"
        case .userPaused: return "Manual toggle"
        @unknown default: return "Pause signal"
        }
    }

    private static func pauseSymbol(for reason: DropletDesktopBackdropPauseReason) -> String {
        switch reason {
        case .screenLocked: return "lock.fill"
        case .displayAsleep: return "moon.zzz.fill"
        case .systemAsleep: return "powersleep"
        case .onBattery: return "battery.50percent"
        case .lowPowerMode: return "bolt.slash.fill"
        case .thermalPressure: return "thermometer.high"
        case .occluded: return "macwindow.on.rectangle"
        case .fullScreenApp: return "arrow.up.left.and.arrow.down.right"
        case .userPaused: return "pause.circle.fill"
        @unknown default: return "pause.fill"
        }
    }
}
