//
//  HarnessHUDPage.swift
//  DroppyKitHarness
//
//  What a droplet's HUD looks like on the notch, in both of its shapes.
//
//  A HUD is the one surface a droplet PUSHES rather than provides: nothing is
//  rendered until the droplet calls `host.hud.present(_:)`, which is usually in
//  response to something happening. So this page shows what is on screen right
//  now, and says so plainly when nothing is, the alternative, a permanent
//  mock, would let a droplet look right here while never presenting at all.
//

import DroppyKit
import SwiftUI

struct HarnessHUDPage: View {
    @EnvironmentObject private var session: HarnessSession

    private var hud: HarnessHUD? { session.recorder.currentHUD }

    var body: some View {
        VStack(spacing: DroppySpacing.lg) {
            SettingsHeroHeader(
                title: "HUD",
                subtitle: "A transient message on the notch, as a strip or as a card."
            ) { size, radius in
                HarnessHeroIcon(symbol: "bell.badge.fill", tint: .red, size: size, cornerRadius: radius)
            }

            if let hud {
                strip(hud)
                if hud.card != nil {
                    card(hud)
                }
                details(hud)
            } else {
                idle
            }

            templatePreviewControls
        }
    }

    // MARK: 1.35.0 HUD Template Studio

    private var templatePreviewControls: some View {
        VStack(alignment: .leading, spacing: 0) {
            HarnessSectionHeader("DroppyKit 1.35 HUD templates")
            DropletSettingsCard {
                DropletStackedRow(
                    title: "Quick-test rich HUD templates",
                    infoTip: "Pushes DropletHUDProgressTemplate (ring or linear) or DropletHUDActionCardTemplate through host.hud."
                ) {
                    HStack(spacing: 8) {
                        Button("Ring progress") {
                            let template = DropletHUDProgressTemplate(
                                id: "harness-template-ring",
                                title: "Syncing workspace",
                                subtitle: "3 of 5 files uploaded",
                                systemImage: "arrow.up.circle.fill",
                                progress: 0.62,
                                style: .ring,
                                tint: HarnessClearSkyPalette.ultramarine
                            )
                            _ = session.host.hud.present(template.makeRequest(isExpanded: true))
                        }
                        .buttonStyle(DroppyQuietButtonStyle(size: .small))

                        Button("Linear progress") {
                            let template = DropletHUDProgressTemplate(
                                id: "harness-template-linear",
                                title: "Optimizing assets",
                                subtitle: "12 items remaining",
                                systemImage: "bolt.circle.fill",
                                progress: 0.45,
                                style: .linear,
                                tint: HarnessClearSkyPalette.ultramarine
                            )
                            _ = session.host.hud.present(template.makeRequest(isExpanded: true))
                        }
                        .buttonStyle(DroppyQuietButtonStyle(size: .small))

                        Button("Action card") {
                            let template = DropletHUDActionCardTemplate(
                                id: "harness-template-action",
                                title: "Build complete",
                                message: "Saved droplet bundle to .build.",
                                systemImage: "checkmark.circle.fill",
                                tint: .green,
                                trailingText: "Now",
                                actions: [
                                    DropletHUDAction(title: "Close") {
                                        session.host.hud.dismiss(id: "harness-template-action")
                                    },
                                    DropletHUDAction(title: "Reveal", isPrimary: true) {
                                        session.host.hud.dismiss(id: "harness-template-action")
                                    }
                                ]
                            )
                            _ = session.host.hud.present(template.makeRequest(isExpanded: true))
                        }
                        .buttonStyle(DroppyQuietButtonStyle(size: .small))

                        if let hud {
                            Button("Dismiss") {
                                session.host.hud.dismiss(id: hud.id)
                            }
                            .buttonStyle(DroppyQuietButtonStyle(size: .small))
                        }
                    }
                }
            }
        }
    }

    // MARK: Stages

    /// The at-rest strip, in both display modes.
    ///
    /// Drawn whether or not it is the live shape. Both shapes are always on
    /// this page for the same reason both display modes are: a droplet that
    /// only ever looked right in the one that happened to be showing is the
    /// exact failure the harness exists to catch.
    private func strip(_ hud: HarnessHUD) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HarnessSectionHeader("Strip", trailing: hud.isExpanded ? nil : "on screen")
            HarnessNotchStage(
                geometry: session.environment.notchGeometry,
                isInteractive: false,
                spansStrip: true
            ) {
                hud.strip
            } trailing: {
                EmptyView()
            }
        }
    }

    /// The card the strip grows into.
    private func card(_ hud: HarnessHUD) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HarnessSectionHeader("Card", trailing: hud.isExpanded ? "on screen" : nil)
            HarnessNotchStage(
                geometry: session.environment.notchGeometry,
                isInteractive: true,
                spansStrip: true,
                spanHeight: hud.cardHeight ?? DroppyLiveActivityMetrics.cardContentHeight
            ) {
                hud.card ?? AnyView(EmptyView())
            } trailing: {
                EmptyView()
            }
        }
    }

    // MARK: Details

    private func details(_ hud: HarnessHUD) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HarnessSectionHeader("Presented")
            DropletSettingsCard {
                DropletControlRow(title: "Identifier") {
                    DropletValuePill(text: hud.id)
                }
                DropletSettingsDivider()
                DropletControlRow(title: "Priority") {
                    HarnessPill(text: priorityName(hud.priority), tone: .neutral)
                }
                DropletSettingsDivider()
                DropletControlRow(
                    title: "Shape",
                    infoTip: hud.isExpanded
                        ? "The card. Droppy draws it at the interactive width and lets clicks reach it."
                        : "The strip. Droppy draws it at the at-rest width and clicks fall through to what is underneath."
                ) {
                    HarnessPill(text: hud.isExpanded ? "Card" : "Strip", tone: .neutral)
                }
                DropletSettingsDivider()
                DropletControlRow(
                    title: "Has a card",
                    infoTip: hud.canExpand
                        ? "Re-present with the same id and isExpanded: true to grow into it. Same id means the host morphs the strip into the card on its own spring rather than dismissing one HUD and presenting another."
                        : "This request ships one shape. Use the initializer that takes an expanded builder to add a card."
                ) {
                    HarnessPill(text: hud.canExpand ? "Yes" : "No", tone: hud.canExpand ? .good : .neutral)
                }
                DropletSettingsDivider()
                DropletStackedRow(title: "VoiceOver", infoTip: hud.accessibilityLabel) {
                    Text(verbatim: hud.accessibilityLabel)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: Idle

    private var idle: some View {
        VStack(alignment: .leading, spacing: 0) {
            HarnessSectionHeader("Nothing presented")
            DropletSettingsCard {
                DropletStackedRow(title: "No HUD on the notch", icon: "bell.slash") {
                    Text(verbatim: "A HUD appears here the moment your droplet calls host.hud.present(_:). Nothing is drawn until it does, deliberately: a permanent mock would let a droplet look right on this page while never presenting at all.")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private func priorityName(_ priority: DropletHUDPriority) -> String {
        switch priority {
        case .low: return "Low"
        case .normal: return "Normal"
        case .high: return "High"
        @unknown default: return "Unknown"
        }
    }
}
