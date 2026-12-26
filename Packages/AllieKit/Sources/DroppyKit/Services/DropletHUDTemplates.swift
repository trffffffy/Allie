//
//  DropletHUDTemplates.swift
//  DroppyKit
//
//  HUDs whose layout the host owns (1.23.0).
//
//  A free-form HUD hands the host one view per shape and leaves the rest to
//  the droplet: splitting a strip around the camera cutout, centring it on an
//  island, the card's type, padding and buttons. Every droplet got some of it
//  wrong, and no two droplet cards looked like Droppy's own. These two shapes
//  take content and data instead, and Droppy lays them out with the same
//  code and metrics its own battery, Caps Lock and No Internet HUDs use, on
//  every shell: the notch, the floating island, the camera island and a notch
//  drawn on an external display.
//

import SwiftUI

// MARK: - Strip

/// The two halves of a HUD strip, which Droppy lays out around the camera
/// cutout (1.23.0).
///
/// On a notch, and on the camera island, the leading half sits at the outer
/// edge of the left wing and the trailing half at the outer edge of the right
/// one, with the cutout empty between them. On the floating island both sit
/// in one row inside the capsule, leading at the start and trailing at the
/// end. Each half is clipped to its own space, so nothing a droplet draws can
/// reach under the camera. You never measure the cutout.
///
/// Give each half one small thing: a symbol, a short label, a number. Use
/// ``DroppyLiveActivityMetrics`` for their sizes, exactly as a live activity
/// does.
///
/// Available from DroppyKit 1.23.0.
public struct DropletHUDStrip: Sendable {
    /// Builds the leading half. Rebuilt on every render pass.
    public let makeLeading: @MainActor @Sendable () -> AnyView
    /// Builds the trailing half. Rebuilt on every render pass.
    public let makeTrailing: @MainActor @Sendable () -> AnyView

    /// Creates a strip from its two halves.
    public init(
        @ViewBuilder leading: @escaping @MainActor @Sendable () -> some View,
        @ViewBuilder trailing: @escaping @MainActor @Sendable () -> some View
    ) {
        self.makeLeading = { AnyView(leading()) }
        self.makeTrailing = { AnyView(trailing()) }
    }
}

// MARK: - Card

/// One button on a ``DropletHUDCard``, drawn by Droppy as the pill buttons of
/// its own No Internet card (1.23.0).
///
/// Available from DroppyKit 1.23.0.
public struct DropletHUDAction: Identifiable, Sendable {
    /// Stable id, unique within the card.
    public let id: String
    /// The button's title, sentence case, a word or two.
    public let title: String
    /// Whether this is the action the card is for. Droppy draws it in the
    /// blue of Apple's pop-up buttons and the other one in their grey, as on
    /// its own No Internet card. At most one per card.
    public let isPrimary: Bool
    /// Runs when the user clicks the button. Droppy counts the click as a
    /// user action addressed to your droplet, so a HUD or a shelf open you
    /// make from here is honoured at once.
    public let perform: @MainActor @Sendable () -> Void
    /// Optional title for the Liquid Menu presented when this action opens a
    /// menu instead of firing directly (DroppyKit 1.35.0).
    public let menuTitle: String?
    /// Lazily builds the native Liquid Menu items when the user clicks this
    /// button (DroppyKit 1.35.0). When non-nil, Droppy presents its Liquid
    /// Menu anchored to this button and holds the HUD open while the menu is
    /// visible.
    public let menuItems: (@MainActor @Sendable () -> [DropletLiquidMenuItem])?

    /// Creates an action. `id` defaults to the title.
    public init(
        id: String? = nil,
        title: String,
        isPrimary: Bool = false,
        perform: @escaping @MainActor @Sendable () -> Void
    ) {
        self.id = id ?? title
        self.title = title
        self.isPrimary = isPrimary
        self.perform = perform
        self.menuTitle = nil
        self.menuItems = nil
    }

    /// Creates an action that opens a native Droppy Liquid Menu anchored to
    /// this HUD button (DroppyKit 1.35.0).
    public init(
        id: String? = nil,
        title: String,
        isPrimary: Bool = false,
        menuTitle: String? = nil,
        menuItems: @escaping @MainActor @Sendable () -> [DropletLiquidMenuItem]
    ) {
        self.id = id ?? title
        self.title = title
        self.isPrimary = isPrimary
        self.perform = {}
        self.menuTitle = menuTitle
        self.menuItems = menuItems
    }
}

/// A HUD card as data: Droppy draws it in the layout of its own battery and
/// No Internet cards, with their type, padding and height (1.23.0).
///
/// Without actions the card is the battery card: the symbol, or a progress
/// ring around it, leading where the battery sits, and the title over a
/// message beside it. From the Droppy that embeds DroppyKit 1.24.0 that is
/// Droppy's one island alert card on every Mac: 310 points wide on the
/// camera island and every other island, its text running under the camera
/// pill and the message up to four lines, and on a notched Mac the same card
/// hung under the notch (it was the title over two lines, the symbol at the
/// trailing edge). With actions it is the No Internet card: the symbol and
/// the text on top, up to two pill buttons under them. The host sizes the
/// card from which of the two it is; there is no height to state.
///
/// Available from DroppyKit 1.23.0.
///
/// From the Droppy that draws its alerts as the island pill (the build after
/// the one that embeds DroppyKit 1.25.0 first; a host before it keeps the
/// 1.24.0 card and ignores ``art`` and ``trailingText``) a card without
/// actions is Droppy's island notification pill, the one every alert of Droppy's own
/// is: the art leading in its round slot, the title as a short bold tagline
/// and the message as ONE grey line under it, an optional value at the
/// trailing end (``trailingText``), the camera pill hidden in the shell with
/// the title beside it on the camera island, and on a notched Mac the same
/// pill under the notch, as wide as the island's: the art beside the notch,
/// the title and the message one line each just below it. Droppy draws the shell, the layout, the type, the
/// outline and the glass from its own single source; a droplet supplies the
/// content only, so every later change to Droppy's island reaches its cards
/// too.
public struct DropletHUDCard: Sendable {
    /// The card's title, sentence case, one line: a short tagline.
    public let title: String
    /// The line under the title, or `nil`. One grey line on the island pill
    /// (1.25.0 hosts; up to four lines on the 1.24.0 island card).
    public let message: String?
    /// An SF Symbol for the card, or `nil` for none.
    public let systemImage: String?
    /// The symbol's and the progress ring's colour. `nil` is the system
    /// accent colour. The buttons keep Apple's pop-up colours whatever the
    /// tint.
    public let tint: Color?
    /// A fraction from 0 to 1 to draw as a ring around the symbol, or `nil`.
    /// Values outside the range are clamped.
    public let progress: Double?
    /// Up to two buttons. Droppy draws the first two and ignores the rest.
    public let actions: [DropletHUDAction]
    /// The leading art when an SF Symbol is not enough: a photo, an avatar,
    /// an app's own icon (1.25.0). It takes the slot ``systemImage`` and
    /// ``progress`` would take; set one or the other. `nil` for none.
    ///
    /// Available from DroppyKit 1.25.0 (optional API; see ``DropletHUDArt``).
    public let art: DropletHUDArt?
    /// A short value at the trailing end of the title's line, one line:
    /// "now", "92%", "€ 284 today" (1.25.0). `nil` for none.
    ///
    /// Available from DroppyKit 1.25.0 (optional API; see ``DropletHUDArt``).
    public let trailingText: String?

    /// Creates a card.
    public init(
        title: String,
        message: String? = nil,
        systemImage: String? = nil,
        tint: Color? = nil,
        progress: Double? = nil,
        actions: [DropletHUDAction] = []
    ) {
        self.title = title
        self.message = message
        self.systemImage = systemImage
        self.tint = tint
        self.progress = progress.flatMap { $0.isFinite ? min(1, max(0, $0)) : nil }
        self.actions = Array(actions.prefix(2))
        self.art = nil
        self.trailingText = nil
    }

    /// Creates a card with its own leading art and a trailing value
    /// (1.25.0). Pass `nil` for the one of `art` and `trailingText` you do
    /// not use; both have no default so a call stays unambiguous next to the
    /// 1.23.0 initializer.
    ///
    /// ```swift
    /// DropletHUDCard(
    ///     title: "+€ 7,74",
    ///     message: "Stripe",
    ///     art: DropletHUDArt { ProviderTile(.stripe) },
    ///     trailingText: "€ 284 today"
    /// )
    /// ```
    ///
    /// Available from DroppyKit 1.25.0: optional API, guard it with
    /// `#_hasSymbol(DropletHUDArt.self)` to keep an older `kit.minAPI`.
    public init(
        title: String,
        message: String? = nil,
        art: DropletHUDArt?,
        systemImage: String? = nil,
        tint: Color? = nil,
        progress: Double? = nil,
        trailingText: String?,
        actions: [DropletHUDAction] = []
    ) {
        self.title = title
        self.message = message
        self.systemImage = systemImage
        self.tint = tint
        self.progress = progress.flatMap { $0.isFinite ? min(1, max(0, $0)) : nil }
        self.actions = Array(actions.prefix(2))
        self.art = art
        self.trailingText = trailingText
    }
}

// MARK: - Art

/// A HUD card's leading art when an SF Symbol is not enough: a photo, an
/// avatar, an app's own icon, with an optional badge (1.25.0).
///
/// Droppy lays it out in the art slot of its own island pill: it proposes
/// the slot's square, clips the view to the slot's concentric shape and puts
/// the badge on the slot's lower trailing corner at the badge size, so the
/// droplet draws the picture and nothing else. Fill the size you are
/// offered; never pad, frame, round or shadow it yourself.
///
/// Available from DroppyKit 1.25.0. It is optional API: a droplet that keeps
/// an older `kit.minAPI` imports DroppyKit with `@_weakLinked` and checks
/// `#_hasSymbol(DropletHUDArt.self)` before using it or the card initializer
/// that takes it, with its 1.23.0 card or its own HUD as the fallback.
public struct DropletHUDArt: Sendable {
    /// Builds the picture. Rebuilt on every render pass.
    public let makeContent: @MainActor @Sendable () -> AnyView
    /// Builds the badge, or `nil` for none.
    public let makeBadge: (@MainActor @Sendable () -> AnyView)?

    /// Art without a badge.
    public init(@ViewBuilder content: @escaping @MainActor @Sendable () -> some View) {
        self.makeContent = { AnyView(content()) }
        self.makeBadge = nil
    }

    /// Art with a badge, an app's icon or a small symbol.
    public init(
        @ViewBuilder content: @escaping @MainActor @Sendable () -> some View,
        @ViewBuilder badge: @escaping @MainActor @Sendable () -> some View
    ) {
        self.makeContent = { AnyView(content()) }
        self.makeBadge = { AnyView(badge()) }
    }
}

// MARK: - Requests

public extension DropletHUDRequest {
    /// A strip whose two halves Droppy lays out around the camera cutout
    /// (1.23.0).
    ///
    /// ```swift
    /// host.hud.present(DropletHUDRequest(
    ///     id: "copied",
    ///     accessibilityLabel: "Link copied"
    /// ) {
    ///     Image(systemName: "link")
    /// } trailing: {
    ///     Text("Copied")
    /// })
    /// ```
    ///
    /// Available from DroppyKit 1.23.0: declare `minAPI` 1.23.0.
    init(
        id: String,
        duration: TimeInterval? = 2.0,
        priority: DropletHUDPriority = .normal,
        accessibilityLabel: String,
        @ViewBuilder leading: @escaping @MainActor @Sendable () -> some View,
        @ViewBuilder trailing: @escaping @MainActor @Sendable () -> some View
    ) {
        self.init(
            id: id,
            duration: duration,
            priority: priority,
            accessibilityLabel: accessibilityLabel,
            strip: DropletHUDStrip(leading: leading, trailing: trailing),
            card: nil,
            isExpanded: false
        )
    }

    /// A strip that grows into a card Droppy draws from data (1.23.0).
    ///
    /// Re-present with the same id and `isExpanded: true` to grow the strip
    /// into the card on the host's own spring, exactly as with the free-form
    /// two-shape request.
    ///
    /// ```swift
    /// host.hud.present(DropletHUDRequest(
    ///     id: "export",
    ///     duration: 6,
    ///     accessibilityLabel: "Export finished",
    ///     card: DropletHUDCard(
    ///         title: "Export finished",
    ///         message: "Saved to Downloads.",
    ///         systemImage: "checkmark.circle.fill",
    ///         tint: .green,
    ///         actions: [DropletHUDAction(title: "Show", isPrimary: true) { reveal() }]
    ///     ),
    ///     isExpanded: true
    /// ) {
    ///     Image(systemName: "checkmark.circle.fill")
    /// } trailing: {
    ///     Text("Exported")
    /// })
    /// ```
    ///
    /// Available from DroppyKit 1.23.0: declare `minAPI` 1.23.0.
    init(
        id: String,
        duration: TimeInterval? = 4.0,
        priority: DropletHUDPriority = .normal,
        accessibilityLabel: String,
        card: DropletHUDCard,
        isExpanded: Bool,
        @ViewBuilder leading: @escaping @MainActor @Sendable () -> some View,
        @ViewBuilder trailing: @escaping @MainActor @Sendable () -> some View
    ) {
        self.init(
            id: id,
            duration: duration,
            priority: priority,
            accessibilityLabel: accessibilityLabel,
            strip: DropletHUDStrip(leading: leading, trailing: trailing),
            card: card,
            isExpanded: isExpanded
        )
    }
}

// MARK: - What a host without templates draws

/// The strip a host that does not lay templates out draws (the harness's HUD
/// page): the two halves at its ends. Droppy itself never mounts this.
struct DropletHUDStripFallback: View {
    let strip: DropletHUDStrip

    var body: some View {
        HStack(spacing: DroppyLiveActivityMetrics.contentSpacing) {
            strip.makeLeading()
            Spacer(minLength: 0)
            strip.makeTrailing()
        }
        .lineLimit(1)
    }
}

/// The card a host that does not lay templates out draws. Droppy draws its
/// own battery and No Internet layouts instead. Mirrors Droppy's pop-up SSOT
/// so fallback hosts and Playground previews match the real island layout.
struct DropletHUDCardFallback: View {
    let card: DropletHUDCard

    private var tint: Color { card.tint ?? .accentColor }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 14) {
                if card.art != nil || card.progress != nil || card.systemImage != nil {
                    leadingAccessory
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: card.title)
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)
                    if let message = card.message, !message.isEmpty {
                        Text(verbatim: message)
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if card.actions.isEmpty, let trailing = card.trailingText, !trailing.isEmpty {
                    Text(verbatim: trailing)
                        .font(.system(size: 11, weight: .regular).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            if !card.actions.isEmpty {
                let ordered = card.actions.filter { !$0.isPrimary } + card.actions.filter { $0.isPrimary }
                HStack(spacing: 8) {
                    ForEach(ordered) { action in
                        if let makeMenuItems = action.menuItems {
                            Menu {
                                ForEach(makeMenuItems()) { item in
                                    Button(role: item.isDestructive ? .destructive : nil) {
                                        item.action()
                                    } label: {
                                        Text(verbatim: item.title)
                                    }
                                    .disabled(!item.isEnabled)
                                }
                            } label: {
                                Text(verbatim: action.title)
                                    .lineLimit(1)
                                    .frame(maxWidth: .infinity)
                            }
                            .menuStyle(.borderlessButton)
                            .menuIndicator(.hidden)
                            .buttonStyle(DropletHUDFallbackPopUpButtonStyle(isPrimary: action.isPrimary))
                        } else {
                            Button {
                                action.perform()
                            } label: {
                                Text(verbatim: action.title)
                                    .lineLimit(1)
                                    .frame(maxWidth: .infinity)
                            }
                            .buttonStyle(DropletHUDFallbackPopUpButtonStyle(isPrimary: action.isPrimary))
                        }
                    }
                }
            }
        }
    }

    @MainActor
    @ViewBuilder
    private var leadingAccessory: some View {
        if let art = card.art {
            let side: CGFloat = 40
            let badge: CGFloat = 18 * side / 42
            art.makeContent()
                .frame(width: side, height: side)
                .clipShape(RoundedRectangle(cornerRadius: 9.6, style: .continuous))
                .overlay(alignment: .bottomTrailing) {
                    if let makeBadge = art.makeBadge {
                        makeBadge()
                            .frame(width: badge, height: badge)
                            .clipShape(RoundedRectangle(cornerRadius: badge * 0.225, style: .continuous))
                            .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
                            .offset(x: 2, y: 2)
                    }
                }
                .frame(width: side, height: side)
                .accessibilityHidden(true)
        } else if let progress = card.progress {
            let side: CGFloat = 32
            ZStack {
                Circle()
                    .stroke(tint.opacity(0.22), lineWidth: 3)
                Circle()
                    .trim(from: 0, to: CGFloat(max(0.02, progress)))
                    .stroke(tint, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                if let systemImage = card.systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: side * 0.42, weight: .semibold))
                        .foregroundStyle(tint)
                }
            }
            .frame(width: side, height: side)
            .accessibilityHidden(true)
        } else if let systemImage = card.systemImage {
            Image(systemName: systemImage)
                .font(.system(size: 32))
                .foregroundStyle(tint.gradient)
                .frame(width: 40, height: 40)
                .accessibilityHidden(true)
        }
    }
}

private struct DropletHUDFallbackPopUpButtonStyle: ButtonStyle {
    let isPrimary: Bool

    private var fillColor: Color {
        if isPrimary {
            Color(.sRGB, red: 0 / 255, green: 43 / 255, blue: 88 / 255, opacity: 1)
        } else {
            Color(.sRGB, red: 77 / 255, green: 77 / 255, blue: 77 / 255, opacity: 1)
        }
    }

    private var labelColor: Color {
        if isPrimary {
            Color(.sRGB, red: 69 / 255, green: 168 / 255, blue: 241 / 255, opacity: 1)
        } else {
            Color(.sRGB, red: 252 / 255, green: 252 / 255, blue: 252 / 255, opacity: 1)
        }
    }

    func makeBody(configuration: Configuration) -> some View {
        CapsuleButton(
            configuration: configuration,
            fillColor: fillColor,
            labelColor: labelColor
        )
    }

    private struct CapsuleButton: View {
        @Environment(\.isEnabled) private var isEnabled
        let configuration: ButtonStyleConfiguration
        let fillColor: Color
        let labelColor: Color

        var body: some View {
            let shape = Capsule(style: .continuous)
            configuration.label
                .font(.system(size: 13, weight: .regular))
                .foregroundStyle(labelColor)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 16)
                .padding(.vertical, 4)
                .frame(minHeight: 35.5)
                .background(shape.fill(fillColor))
                .contentShape(shape)
                .brightness(configuration.isPressed ? 0.08 : 0)
                .opacity(isEnabled ? 1 : 0.5)
        }
    }
}
