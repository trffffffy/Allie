import AppKit
import DroppyKit
import SwiftUI

/// What a notch needs to know about the display it's on: whether there's a camera housing to cover,
/// and how tall the menu bar is. Each display's notch has its own, so a MacBook's notch and an
/// external display's can differ; every size that depends on the display is worked out from it.
struct NotchGeometry: Equatable {
    /// The display has a camera housing. Nothing can be drawn there, so content keeps clear of it.
    var hasHardwareNotch: Bool
    /// The camera housing's size, from the display's areas beside it.
    var cameraHousing: CGSize?
    /// The camera housing's height where there is one, otherwise the menu bar's, so the closed notch
    /// ends where windows begin.
    var automaticClosedHeight: CGFloat
    /// Notch or island, as chosen for this display.
    var style: NotchStyle
    /// Visible display bounds, used to keep transient surfaces within a sensible size.
    var displaySize: CGSize = CGSize(width: Metrics.openWidth, height: Metrics.window.height)

    init(screen: NSScreen?) {
        guard let screen else {
            hasHardwareNotch = false
            automaticClosedHeight = 24
            style = AppSettings.shared.notchStyle
            return
        }
        displaySize = screen.visibleFrame.size
        style = AppSettings.shared.preference(for: screen.displayKey).style
        hasHardwareNotch = screen.safeAreaInsets.top > 0
        if hasHardwareNotch, let left = screen.auxiliaryTopLeftArea, let right = screen.auxiliaryTopRightArea {
            cameraHousing = CGSize(width: screen.frame.width - left.width - right.width, height: screen.safeAreaInsets.top)
        }
        if Self.simulatesCameraHousing {
            // For checking layouts on a Mac without one: a 14-inch MacBook Pro's.
            hasHardwareNotch = true
            cameraHousing = Self.simulatedHousing
            automaticClosedHeight = Self.simulatedHousing.height
            return
        }
        let menuBar = screen.frame.maxY - screen.visibleFrame.maxY
        automaticClosedHeight = hasHardwareNotch ? screen.safeAreaInsets.top : (menuBar > 0 ? menuBar : 24)   // auto-hidden menu bar
    }

    /// The main display's.
    static var main: NotchGeometry { NotchGeometry(screen: NSScreen.screens.first) }

    /// ALLIE_SIMULATE_NOTCH lays every display out as if it had a camera housing.
    static let simulatesCameraHousing = ProcessInfo.processInfo.environment["ALLIE_SIMULATE_NOTCH"] != nil
    static let simulatedHousing = CGSize(width: 200, height: 32)

    /// The closed height in use: automatic (the notch or menu bar; for the island, its own), or the
    /// custom height from Settings. Views reading it re-render when the setting changes.
    var closedHeight: CGFloat {
        let settings = AppSettings.shared
        if settings.notchHeightMode == .custom { return CGFloat(settings.customNotchHeight) }
        return isIsland ? Metrics.islandHeight : automaticClosedHeight
    }

    // MARK: Style

    /// Floating below the top edge with every corner rounded, like iPhone's Dynamic Island, rather
    /// than hanging from it. Displays with a camera housing always use the notch.
    var isIsland: Bool { style == .island && !hasHardwareNotch }
    var topInset: CGFloat { isIsland ? Metrics.islandGap : 0 }

    /// The notch as specified, or as an island: no flares into the top edge, the top corners rounded
    /// like the bottom ones, and closed states a full pill.
    private func shaped(body: CGSize, ear: CGSize, bottom: CGSize,
                        panelSize: CGSize = Metrics.window) -> NotchSpec {
        guard isIsland else { return NotchSpec(body: body, ear: ear, bottom: bottom, panelSize: panelSize) }
        let radius = body.height <= closedHeight + 0.5 ? body.height / 2 : bottom.width
        return NotchSpec(body: body, ear: .zero, bottom: CGSize(width: radius, height: radius),
                         panelSize: panelSize, top: radius, topInset: topInset)
    }

    // MARK: Closed

    /// The idle notch's width: the camera housing's, where there is one; an island is iPhone's width.
    var notchWidth: CGFloat {
        if let housing = cameraHousing { return max(housing.width, 150) }
        return (isIsland ? 126 : 184) * AppSettings.shared.notchWidth.scale
    }
    /// Brief alerts put a word beside the notch; beside a camera housing, the wing must hold it all.
    var alertWing: CGFloat { hasHardwareNotch ? 100 : Metrics.alertWing }
    /// Maximum width for a transient banner or HUD, leaving room on either side of the display.
    var maxTransientWidth: CGFloat { min(500, max(280, displaySize.width - 80)) }
    /// Largest HUD content height that fits the island panel and this display.
    var maxHUDContentHeight: CGFloat {
        min(360, max(120, min(Metrics.window.height - contentTop - Metrics.openBottomPadding,
                              displaySize.height - contentTop - Metrics.openBottomPadding - 40)))
    }
    /// Small concave flares into the top edge, like the hardware notch's.
    private static let closedEar = CGSize(width: 6, height: 6)

    var idle: NotchSpec {
        shaped(body: CGSize(width: notchWidth, height: closedHeight), ear: Self.closedEar, bottom: CGSize(width: 10, height: 10))
    }
    var compact: NotchSpec {
        shaped(body: CGSize(width: notchWidth + 2 * Metrics.wing, height: closedHeight),
               ear: Self.closedEar, bottom: CGSize(width: 12, height: 12))
    }
    var alert: NotchSpec {
        shaped(body: CGSize(width: notchWidth + 2 * alertWing, height: closedHeight),
               ear: Self.closedEar, bottom: CGSize(width: 12, height: 12))
    }
    var event: NotchSpec {
        shaped(body: CGSize(width: notchWidth + 2 * Metrics.eventWing, height: closedHeight),
               ear: Self.closedEar, bottom: CGSize(width: 12, height: 12))
    }

    /// A device that just connected announces itself in a banner as wide as an alert and taller,
    /// with its content below the camera housing where there is one.
    var banner: NotchSpec {
        shaped(body: CGSize(width: notchWidth + 2 * Metrics.alertWing, height: bannerContentTop + bannerContentHeight),
               ear: Self.closedEar, bottom: CGSize(width: 20, height: 20))
    }
    var bannerContentTop: CGFloat { hasHardwareNotch ? closedHeight : 0 }
    var bannerContentHeight: CGFloat { hasHardwareNotch ? 50 : max(closedHeight + 26, 54) }

    /// Music on the lock screen: a short banner with its controls, kept above the lock screen's clock.
    var lockMusicBanner: NotchSpec {
        shaped(body: CGSize(width: Metrics.openWidth, height: bannerContentTop + (hasHardwareNotch ? 50 : 58)),
               ear: CGSize(width: 10, height: 10), bottom: CGSize(width: 22, height: 22))
    }

    /// A notification opens below the notch, as wide as the open notch, with its content below the
    /// camera housing where there is one.
    var notificationBanner: NotchSpec {
        notificationBanner(width: maxTransientWidth, contentHeight: Metrics.notificationContentHeight)
    }
    /// Replying adds a row for the reply box under the message.
    var notificationReplyBanner: NotchSpec {
        notificationBanner(width: maxTransientWidth,
                           contentHeight: Metrics.notificationContentHeight + Metrics.replyRowHeight + 12)
    }

    func notificationBanner(width: CGFloat, contentHeight: CGFloat) -> NotchSpec {
        shaped(body: CGSize(width: min(maxTransientWidth, max(280, width)),
                            height: bannerContentTop + contentHeight),
               ear: CGSize(width: 10, height: 10), bottom: CGSize(width: 22, height: 22))
    }

    /// How wide a brief alert's leading content may be: its wing, beside a camera housing; otherwise
    /// it may run across the middle.
    var leadingWingWidth: CGFloat {
        hasHardwareNotch ? alertWing - compactInset - 4 : .infinity
    }

    /// Leading and trailing content in a wing sits this far in, matching the top and bottom margin.
    var compactInset: CGFloat { (closedHeight - compactArt) / 2 }
    var compactArt: CGFloat { min(18, closedHeight - 10) }

    /// A Touch ID prompt: the notch drops into a square around a fingerprint, like Face ID on
    /// iPhone. It always covers a camera housing, and the fingerprint sits below it.
    var touchIDSquare: NotchSpec {
        let width = max(Metrics.touchIDSide, cameraHousing?.width ?? 0)
        let height = isIsland ? Metrics.touchIDSide : touchIDContentTop + Metrics.touchIDSide - 8
        return shaped(body: CGSize(width: width, height: height), ear: CGSize(width: 10, height: 10),
                      bottom: CGSize(width: 32, height: 32))
    }
    /// Where the fingerprint's area starts: below a camera housing, or the menu bar a notch covers.
    var touchIDContentTop: CGFloat { isIsland ? 0 : (hasHardwareNotch ? contentTop - 4 : closedHeight / 2) }

    // MARK: Open

    private static let openEar = CGSize(width: 12, height: 12)
    private static let openBottom = CGSize(width: DesignTokens.Radius.outer, height: DesignTokens.Radius.outer)

    /// Where the open notch's content starts: below the camera housing where there is one.
    var contentTop: CGFloat {
        guard hasHardwareNotch else { return Metrics.padding }
        return max(closedHeight, cameraHousing?.height ?? 0) + 8
    }
    func openHeight(contentHeight: CGFloat = Metrics.sectionHeight) -> CGFloat {
        contentTop + contentHeight + Metrics.openBottomPadding
    }

    func expanded(contentHeight: CGFloat = Metrics.sectionHeight,
                   contentWidth: CGFloat = Metrics.openWidth) -> NotchSpec {
        shaped(body: CGSize(width: contentWidth, height: openHeight(contentHeight: contentHeight)),
               ear: Self.openEar, bottom: Self.openBottom)
    }

    /// An extension surface occupies the open content area at its negotiated size while retaining
    /// Allie's ordinary notch shell, dock spacing and dismissal interactions.
    func expandedSurface(contentSize: CGSize, panelSize: CGSize) -> NotchSpec {
        shaped(body: CGSize(width: contentSize.width + 2 * Metrics.padding,
                            height: contentTop + contentSize.height + Metrics.openBottomPadding),
               ear: Self.openEar, bottom: Self.openBottom, panelSize: panelSize)
    }
    /// While files are dragged over it: two compact drop targets sized like the Shelf.
    var drop: NotchSpec {
        let dropWidth = (AppSettings.shared.airDropTarget ? 380 : 210) + 2 * Metrics.padding
        return shaped(body: CGSize(width: dropWidth, height: contentTop + Metrics.dropTileHeight + Metrics.padding),
                      ear: Self.openEar, bottom: Self.openBottom)
    }
}

/// The notification banner and its shape share this estimate so the shell hugs the message and
/// buttons while retaining enough room for wrapping and reply controls.
struct NotificationBannerLayout {
    let width: CGFloat
    let messageHeight: CGFloat
    let showsActions: Bool
    let showsReply: Bool

    var contentHeight: CGFloat {
        messageHeight + (showsActions ? 32 : 0) + (showsReply ? Metrics.replyRowHeight + 12 : 0)
    }

    init(notification: NotchNotification, geometry: NotchGeometry, showsReply: Bool) {
        self.showsReply = showsReply
        showsActions = !notification.actions.isEmpty && !showsReply

        let title = notification.title.isEmpty ? notification.app : notification.title
        let titleWidth = Self.width(title, size: 13, weight: .semibold)
            + Self.width("now", size: 11, weight: .medium) + 8
        let subtitleWidth = Self.width(notification.subtitle, size: 12, weight: .semibold)
        let bodyWidth = min(340, Self.width(notification.body, size: 12, weight: .regular))
        let actionsWidth = notification.actions.prefix(2).reduce(CGFloat.zero) {
            $0 + Self.width($1.title, size: 11, weight: .semibold) + 20
        } + (notification.actions.count > 1 ? 6 : 0)
        let textWidth = max(156, max(titleWidth, max(subtitleWidth, bodyWidth)))
        let contentWidth = max(textWidth, showsActions ? actionsWidth : 0)
        let idealWidth = Metrics.notificationIcon + 12 + contentWidth + 32
        width = min(geometry.maxTransientWidth, max(280, idealWidth))

        let titleAndSpacing: CGFloat = 20
        let subtitleHeight: CGFloat = notification.subtitle.isEmpty ? 0 : 15
        let bodyLines = notification.subtitle.isEmpty && !showsReply ? 2 : 1
        let bodyHeight: CGFloat = notification.body.isEmpty ? 0 : CGFloat(bodyLines) * 15
        messageHeight = max(48, titleAndSpacing + subtitleHeight + bodyHeight + 8)
    }

    private static func width(_ text: String, size: CGFloat, weight: NSFont.Weight) -> CGFloat {
        guard !text.isEmpty else { return 0 }
        let font = NSFont.systemFont(ofSize: size, weight: weight)
        return ceil((text as NSString).size(withAttributes: [.font: font]).width)
    }
}

private struct NotchGeometryKey: EnvironmentKey {
    static let defaultValue = NotchGeometry.main
}

extension EnvironmentValues {
    /// The display's geometry, for the notch's views.
    var notchGeometry: NotchGeometry {
        get { self[NotchGeometryKey.self] }
        set { self[NotchGeometryKey.self] = newValue }
    }
}
