import AppKit
import AllieKit
import SwiftUI
import UniformTypeIdentifiers

/// What the notch is showing. Closed, it shows the most important thing going on (lock, music,
/// shelf) in wings beside the notch; open, it shows one section (Now Playing or Shelf).
enum NotchContent: Equatable {
    case idle, music, shelf, lock, drop, open, hud, touchID, notification, notificationReply, status, battery, deviceBanner, voiceMemo,
         device, drive, event, timer, agent, agentAlert, lockMusic, extensionActivity, liveActivity

    /// Closed, the most time-sensitive thing wins: a battery alert, a timer that just finished, an
    /// event about to start, a running timer, then music, then the shelf.
    @MainActor static func resolve(model: IslandModel, media: MediaController, shelf: ShelfStore, timer: NotchTimer) -> NotchContent {
        if model.lockPhase != .unlocked {
            // Top lock indicator is always a pure black Dynamic Island padlock — never the wide music bar.
            return .lock
        }
        if model.isDropping { return .drop }
        if model.touchID != nil { return .touchID }
        if let notification = model.notification {
            // A chat grows its reply box under the pointer, and keeps it while you reply.
            let showsBox = model.replyPhase != .none || (notification.canReply && model.pointer != nil)
            return showsBox ? .notificationReply : .notification
        }
        if AppSettings.shared.agentActivity, AgentMonitor.shared.alert != nil { return .agentAlert }
        if model.statusAlert != nil { return .status }
        if model.batteryAlert != nil { return .battery }
        if let device = model.deviceAlert { return device.isBanner ? .deviceBanner : .device }
        if model.driveAlert != nil { return .drive }
        if model.hudPresentation != nil { return .hud }
        if model.isExpanded { return .open }
        if VoiceMemoStore.shared.isRecording { return .voiceMemo }
        if timer.state == .finished { return .timer }
        if model.upcomingEvent != nil { return .event }
        return closed(model: model, media: media, shelf: shelf, timer: timer)
    }

    @MainActor static func closed(model: IslandModel, media: MediaController, shelf: ShelfStore, timer: NotchTimer) -> NotchContent {
        if let main = model.liveActivitySlots.main {
            switch main.id {
            case BuiltInActivityID.voiceMemo: return .voiceMemo
            case BuiltInActivityID.timer: return .timer
            case BuiltInActivityID.agent: return .agent
            case BuiltInActivityID.music: return .music
            case BuiltInActivityID.ext:
                if model.extensionLiveActivity != nil { return .extensionActivity }
                return .liveActivity
            default:
                return .liveActivity
            }
        }
        let settings = AppSettings.shared
        if VoiceMemoStore.shared.isRecording { return .voiceMemo }
        if timer.isActive { return .timer }
        if settings.agentActivity && !AgentMonitor.shared.working.isEmpty { return .agent }
        if settings.showMusicWhenClosed && media.hasMedia && media.isPlaying { return .music }
        if model.extensionLiveActivity != nil { return .extensionActivity }
        return settings.shelfEnabled && !shelf.isEmpty ? .shelf : .idle
    }

    func spec(in geometry: NotchGeometry, section: NotchSection? = nil,
              featureContentHeight: CGFloat = Metrics.featureSectionHeight) -> NotchSpec {
        switch self {
        case .idle: geometry.idle
        case .music, .timer, .shelf, .lock, .device, .extensionActivity, .liveActivity: geometry.compact
        case .battery, .status, .agent, .agentAlert, .hud: geometry.alert
        case .deviceBanner, .drive: geometry.banner
        case .voiceMemo: geometry.banner
        case .notification: geometry.notificationBanner
        case .notificationReply: geometry.notificationReplyBanner
        case .event: geometry.event
        case .touchID: geometry.touchIDSquare
        case .lockMusic: geometry.lockMusicBanner
        case .drop: geometry.drop
        case .open:
            geometry.expanded(contentHeight: section == .features ? featureContentHeight : Metrics.sectionHeight)
        }
    }

    @MainActor func spec(in geometry: NotchGeometry, model: IslandModel) -> NotchSpec {
        if let notification = model.notification {
            let showsReply = model.replyPhase != .none || (notification.canReply && model.pointer != nil)
            let layout = NotificationBannerLayout(notification: notification, geometry: geometry,
                                                  showsReply: showsReply)
            return geometry.notificationBanner(width: layout.width, contentHeight: layout.contentHeight)
        }
        // Core system HUDs are transient and must stay in the display's alert shape even when
        // they interrupt an expanded page. Let extension-owned HUD content keep its own surface.
        if let hud = model.hudPresentation {
            if hud.event != nil { return geometry.alert }
            if hud.showsExpandedContent {
                let size = hud.expandedSize(in: geometry)
                return geometry.expanded(contentHeight: size.height, contentWidth: size.width)
            }
            return geometry.alert
        }
        if model.isExpanded, let mount = model.expandedSurfaceMount {
            return geometry.expandedSurface(contentSize: mount.size, panelSize: model.panelSize)
        }
        if model.isExpanded {
            return geometry.expanded(contentHeight: model.openContentHeight,
                                     contentWidth: model.openContentWidth)
        }
        return spec(in: geometry, section: model.section, featureContentHeight: model.featureContentHeight)
    }
}

/// The black notch. Content never travels between states: the shape springs to its new size while
/// the old content vanishes almost at once, and the new content sharpens in place once the shape
/// is most of the way there (timings in `Motion`).
struct IslandRootView: View {
    let model: IslandModel
    let media: MediaController
    let outputs: AudioOutputController
    let shelf: ShelfStore
    let calendar: CalendarMonitor
    let timer: NotchTimer

    @State private var rightBubbleExtraWidth: CGFloat = 0
    @State private var rightBubbleShiftX: CGFloat = 0
    @State private var leftBubbleExtraWidth: CGFloat = 0
    @State private var leftBubbleShiftX: CGFloat = 0

    private static func spec(for content: NotchContent, model: IslandModel, lift: CGFloat) -> NotchSpec {
        var spec = content.spec(in: model.geometry, model: model)
            .shortened(by: lift, to: model.geometry.closedHeight)
        spec.panelSize = model.panelSize
        return spec
    }

    var body: some View {
        let reduced = ReduceMotionObserver.shared.isReduced
        let content = NotchContent.resolve(model: model, media: media, shelf: shelf, timer: timer)
        let lift = content == .notification || content == .notificationReply ? model.notificationLift : 0
        let spec = Self.spec(for: content, model: model, lift: lift)
        let shape = NotchShape(ear: spec.ear, bottom: spec.bottom, top: spec.top)

        ZStack(alignment: .top) {
            switch content {
            case .open:
                OpenNotch(model: model, media: media, outputs: outputs, shelf: shelf, calendar: calendar, timer: timer)
                    .frame(width: spec.body.width, height: spec.body.height)
                    .transition(.notchContent(in: Motion.contentIn))
            case .hud:
                if let presentation = model.hudPresentation {
                    IslandHUDView(presentation: presentation)
                        .frame(width: spec.body.width, height: spec.body.height)
                        // System feedback is only on screen for a moment. Keep its pixels visible
                        // as soon as the event arrives; the island shape still springs to alert
                        // size through the surrounding showHUD animation.
                }
            case .voiceMemo:
                VoiceMemoActivityView()
                    .frame(width: spec.body.width, height: spec.body.height)
                    .transition(.notchContent(in: Motion.compactIn))
            case .drop:
                DropTargets(model: model)
                    .frame(width: spec.body.width, height: spec.body.height)
                    .transition(.notchContent(in: Motion.contentIn))
            case .music:
                MusicCompact(media: media)
                    .frame(width: spec.body.width, height: spec.body.height)
                    .transition(.notchContent(in: Motion.compactIn))
            case .shelf:
                ShelfCompact(count: shelf.items.count)
                    .frame(width: spec.body.width, height: spec.body.height)
                    .transition(.notchContent(in: Motion.compactIn))
            case .extensionActivity:
                if let activity = model.extensionLiveActivity {
                    ExtensionLiveActivityCompact(activity: activity)
                        .frame(width: spec.body.width, height: spec.body.height)
                        .transition(.notchContent(in: Motion.compactIn))
                }
            case .liveActivity:
                if let activity = model.primaryLiveActivity {
                    LiveActivityCompact(activity: activity)
                        .frame(width: spec.body.width, height: spec.body.height)
                        .transition(.notchContent(in: Motion.compactIn))
                }
            case .agent:
                AgentWorking(sessions: AgentMonitor.shared.working)
                    .frame(width: spec.body.width, height: spec.body.height)
                    .transition(.notchContent(in: Motion.compactIn))
            case .agentAlert:
                if let session = AgentMonitor.shared.alert {
                    AgentAlert(session: session)
                        .id(session.id + "\(session.state)")
                        .frame(width: spec.body.width, height: spec.body.height)
                        .transition(.notchContent(in: Motion.compactIn))
                }
            case .touchID:
                if let phase = model.touchID {
                    TouchIDSquare(phase: phase, misses: model.touchIDMisses)
                        .frame(width: spec.body.width, height: spec.body.height)
                        .transition(.notchContent(in: Motion.contentIn))
                }
            case .status:
                if let alert = model.statusAlert {
                    StatusCompact(alert: alert)
                        .frame(width: spec.body.width, height: spec.body.height)
                        .transition(.notchContent(in: Motion.compactIn))
                }
            case .drive:
                if let drive = model.driveAlert {
                    DriveBanner(model: model, drive: drive)
                        .frame(width: spec.body.width, height: spec.body.height)
                        .transition(.notchContent(in: Motion.compactIn))
                }
            case .battery:
                if let alert = model.batteryAlert {
                    BatteryCompact(alert: alert)
                        .frame(width: spec.body.width, height: spec.body.height)
                        .transition(.notchContent(in: Motion.compactIn))
                }
            case .notification, .notificationReply:
                if let notification = model.notification {
                    // Pushed up by a swipe, the message rises with the fingers and fades.
                    NotificationBanner(model: model, notification: notification)
                        .id(notification.id)
                    .frame(width: spec.body.width, height: content.spec(in: model.geometry, model: model).body.height)
                        .offset(y: -lift * 0.5)
                        .opacity(1 - min(1, lift / 70))
                        .frame(width: spec.body.width, height: spec.body.height, alignment: .top)
                        .transition(.notchContent(in: Motion.compactIn))
                }
            case .deviceBanner:
                if let alert = model.deviceAlert {
                    DeviceBanner(alert: alert)
                        .frame(width: spec.body.width, height: spec.body.height)
                        .transition(.notchContent(in: Motion.compactIn))
                }
            case .device:
                if let alert = model.deviceAlert {
                    DeviceCompact(alert: alert)
                        .frame(width: spec.body.width, height: spec.body.height)
                        .transition(.notchContent(in: Motion.compactIn))
                }
            case .timer:
                TimerCompact(timer: timer)
                    .frame(width: spec.body.width, height: spec.body.height)
                    .transition(.notchContent(in: Motion.compactIn))
            case .event:
                if let event = model.upcomingEvent {
                    EventCompact(event: event)
                        .frame(width: spec.body.width, height: spec.body.height)
                        .transition(.notchContent(in: Motion.compactIn))
                }
            case .lockMusic:
                LockMusicBanner(model: model, media: media)
                    .frame(width: spec.body.width, height: spec.body.height)
                    .transition(.notchContent(in: Motion.compactIn))
            case .lock:
                LockCompact(open: model.lockPhase.showsOpenShackle, finger: model.lockFinger,
                            misses: model.lockMisses, entries: model.extensionLockStatus)
                    .frame(width: spec.body.width, height: spec.body.height)
                    .transition(.notchContent(in: Motion.compactIn))
            case .idle:
                EmptyView()
            }
        }
        .frame(width: spec.body.width, height: spec.body.height, alignment: .top)
        .layoutDebugProbe("island", color: .red)
        .padding(.horizontal, spec.ear.width)
        .background {
            DynamicGlassBackground(
                shape: shape,
                config: AppSettings.shared.glassAppearance.dynamicGlass,
                isExpanded: model.isExpanded,
                notchRowFraction: spec.body.height > 0 ? min(0.35, max(0.08, model.geometry.contentTop / spec.body.height)) : 0.16
            )
        }
        .clipShape(shape)
        .background(alignment: .trailing) {
            let slots = model.liveActivitySlots
            let showBubbles = !model.isExpanded && model.lockPhase == .unlocked
            if showBubbles, let rightActivity = slots.right {
                let circleSize = min(spec.body.height, 34)
                let spacing: CGFloat = 8
                LiveActivityMinimalBubbleView(
                    activity: rightActivity,
                    baseSize: circleSize,
                    side: .trailing,
                    onFocus: {
                        withAnimation(reduced ? nil : Motion.compact) {
                            model.focusLiveActivity(rightActivity.id)
                        }
                    },
                    onMotionChanged: { extraW, shiftX, _ in
                        rightBubbleExtraWidth = extraW
                        rightBubbleShiftX = shiftX
                        model.bubbleDragOffset = shiftX
                        let gap = spacing + shiftX - extraW * 0.5
                        model.bubbleMergeProgress = Double(max(0, min(1, (10 - gap) / 10)))
                    }
                )
                .id(rightActivity.id)
                .offset(x: circleSize + spacing)
                .transition(.scale(scale: 0.4).combined(with: .opacity).animation(reduced ? nil : Motion.compact))
            }
        }
        .background(alignment: .leading) {
            let slots = model.liveActivitySlots
            let showBubbles = !model.isExpanded && model.lockPhase == .unlocked
            if showBubbles, let leftActivity = slots.left {
                let circleSize = min(spec.body.height, 34)
                let spacing: CGFloat = 8
                LiveActivityMinimalBubbleView(
                    activity: leftActivity,
                    baseSize: circleSize,
                    side: .leading,
                    onFocus: {
                        withAnimation(reduced ? nil : Motion.compact) {
                            model.focusLiveActivity(leftActivity.id)
                        }
                    },
                    onMotionChanged: { extraW, shiftX, _ in
                        leftBubbleExtraWidth = extraW
                        leftBubbleShiftX = shiftX
                    }
                )
                .id(leftActivity.id)
                .offset(x: -(circleSize + spacing))
                .transition(.scale(scale: 0.4).combined(with: .opacity).animation(reduced ? nil : Motion.compact))
            }
        }
        .background(alignment: .topLeading) {
            let slots = model.liveActivitySlots
            let showBubbles = !model.isExpanded && model.lockPhase == .unlocked
            let mainSize = CGSize(width: spec.body.width + 2 * spec.ear.width, height: spec.body.height)
            let circleSize = min(spec.body.height, 34)
            ZStack(alignment: .topLeading) {
                if showBubbles, slots.right != nil {
                    LiveActivityMetaballBridge(
                        mainSize: mainSize,
                        mainShape: shape,
                        circleSize: circleSize,
                        extraWidth: rightBubbleExtraWidth,
                        shiftX: rightBubbleShiftX,
                        spacing: 8,
                        side: .trailing
                    )
                }
                if showBubbles, slots.left != nil {
                    LiveActivityMetaballBridge(
                        mainSize: mainSize,
                        mainShape: shape,
                        circleSize: circleSize,
                        extraWidth: leftBubbleExtraWidth,
                        shiftX: leftBubbleShiftX,
                        spacing: 8,
                        side: .leading
                    )
                }
            }
        }
        .onChange(of: model.liveActivitySlots) { _, next in
            model.commitBubbleSlots(next)
        }
        .shadow(color: .black.opacity(model.isExpanded && GlassEnvironmentObserver.shared.effectiveStyle(for: AppSettings.shared.glassAppearance.dynamicGlass.materialStyle) != .black ? 0.15 : 0.38),
                radius: model.isExpanded ? 14 : 6, y: model.isExpanded ? 5 : 2)
        // Hidden with nothing to show, if asked (a camera housing is there regardless); pointing at
        // where it would be still opens it.
        .opacity(hiddenWhenIdle(content) ? 0 : 1)
        .scaleEffect(reduced || !hiddenWhenIdle(content) ? 1 : 0.85, anchor: .top)
        .animation(reduced ? nil : Motion.close, value: hiddenWhenIdle(content))
        // Changes that happen on their own while closed (music starting, the shelf filling) spring
        // too; opening and closing bring their own animation.
        .animation(reduced ? nil : Motion.compact, value: NotchContent.closed(model: model, media: media, shelf: shelf, timer: timer))
        .animation(reduced ? nil : Motion.compact, value: shelf.items.count)
        // Resizing it in Settings springs to the new size, like switching between notch and island.
        .animation(reduced ? nil : Motion.morph, value: AppSettings.shared.notchWidth)
        .animation(reduced ? nil : Motion.morph, value: AppSettings.shared.notchHeightMode)
        .animation(reduced ? nil : Motion.morph, value: AppSettings.shared.customNotchHeight)
        .animation(reduced ? nil : Motion.morph, value: model.featureContentHeight)
        .animation(reduced ? nil : Motion.morph, value: model.openContentWidth)
        .animation(reduced ? nil : Motion.morph, value: model.openContentHeight)
        .transaction { transaction in
            if reduced {
                transaction.animation = nil
                transaction.disablesAnimations = true
            }
        }
        .padding(.top, spec.topInset)
        .environment(\.notchGeometry, model.geometry)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .layoutDebugProbe("panel", color: .purple)
        .overlay(alignment: .top) {
            let surface = model.expandedSurfaceMount
            if model.isExpanded && surface?.descriptor.suppresses.contains(.floatingNavLane) != true {
                let pages = NotchSection.dockPages(calendarAccess: calendar.hasAccess)
                let settings = AppSettings.shared
                let dockRect = Metrics.dockRect(spec: spec, pageCount: pages.count,
                                                scale: settings.dockScale,
                                                offsetX: settings.dockOffsetX,
                                                offsetY: settings.dockOffsetY)
                FloatingDock(pages: pages,
                             selected: model.pagePreview ?? model.section) { page in
                    withIslandAnimation(Motion.open) {
                        model.section = page
                        model.featureSelection = nil
                        model.pagePreview = nil
                        model.pageDrag = 0
                    }
                }
                .scaleEffect(CGFloat(settings.dockScale), anchor: .top)
                .offset(x: dockRect.minX - (spec.panelSize.width - dockRect.width) / 2,
                        y: dockRect.minY - Metrics.dockBaseTop(spec: spec))
                .padding(.top, Metrics.dockBaseTop(spec: spec))
                .transition(.modifier(active: DockAppearance(progress: 0), identity: DockAppearance(progress: 1)))
            }
        }
        .onChange(of: model.openContentWidth) { _, _ in model.onOpenLayoutChange?() }
        .onChange(of: model.openContentHeight) { _, _ in model.onOpenLayoutChange?() }
        .onChange(of: model.isExpanded) { _, _ in model.onOpenLayoutChange?() }
        .onChange(of: model.section) { _, _ in model.onOpenLayoutChange?() }
        .onChange(of: model.featureContentHeight) { _, _ in model.onOpenLayoutChange?() }
    }
}

/// The compact tab pill below the expanded island; its selected tab follows taps and swipe preview.
/// Built from design tokens: ~44pt targets, a soft filled rounded highlight on the selected icon,
/// and the shared animation engine (flat under Reduce Motion).
struct FloatingDock: View {
    let pages: [NotchSection]
    let selected: NotchSection
    let select: (NotchSection) -> Void

    private var size: CGSize { Metrics.dockSize(pageCount: pages.count) }
    private var glassAppearance: GlassAppearanceConfiguration { AppSettings.shared.glassAppearance }

    var body: some View {
        let reduced = ReduceMotionObserver.shared.isReduced
        let pillSpring: Animation? = reduced ? nil : .spring(response: 0.34, dampingFraction: 0.72)
        HStack(spacing: Metrics.dockItemSpacing) {
            ForEach(pages) { page in
                let isSelected = selected == page
                Button {
                    select(page)
                } label: {
                    ZStack {
                        if isSelected {
                            dockSelectionPill
                                .frame(width: Metrics.dockItemWidth - 6, height: DesignTokens.Size.dockItem - 10)
                                .matchedGeometryEffect(id: "allie-dock-selection", in: namespace)
                                .zIndex(0)
                        }
                        Image(systemName: page.dockSymbol)
                            .font(.system(size: DesignTokens.Size.dockIcon, weight: .semibold))
                            .symbolRenderingMode(.hierarchical)
                            .foregroundStyle(.white.opacity(isSelected ? 1 : 0.72))
                            .contentTransition(.symbolEffect(.replace))
                            .zIndex(2)
                    }
                    .frame(width: Metrics.dockItemWidth, height: DesignTokens.Size.dockItem)
                    .contentShape(Capsule())
                }
                .buttonStyle(CushionButtonStyle())
                .accessibilityLabel(page.title)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(.horizontal, Metrics.dockHorizontalPadding)
        .padding(.vertical, Metrics.dockVerticalPadding)
        .frame(width: size.width, height: size.height)
        .background(
            PillDockGlassBackground(
                config: glassAppearance.dynamicGlass,
                followGlobalStyle: glassAppearance.pillDock.followGlobalStyle
            )
        )
        .shadow(color: .black.opacity(glassAppearance.pillDock.followGlobalStyle && GlassEnvironmentObserver.shared.effectiveStyle(for: glassAppearance.dynamicGlass.materialStyle) != .black ? 0.15 : 0.35), radius: 6, y: 2)
        .environment(\.colorScheme, .dark)
        .animation(pillSpring, value: selected)
    }

    @ViewBuilder
    private var dockSelectionPill: some View {
        let shape = Capsule()
        if #available(macOS 26.0, *), !GlassEnvironmentObserver.shared.reduceTransparency {
            // Keep selected capsule translucent dark/white wash without colored blue blur obscuring the icon
            shape.fill(Color.white.opacity(0.16))
                .overlay(shape.strokeBorder(.white.opacity(0.22), lineWidth: 0.7))
        } else {
            shape.fill(Color.white.opacity(0.22))
        }
    }

    @Namespace private var namespace
}

/// A short native-feeling blur and scale settle as the dock appears below the expanded notch.
private struct DockAppearance: ViewModifier, Animatable {
    var progress: CGFloat
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        content
            .blur(radius: 8 * (1 - progress))
            .opacity(progress)
            .scaleEffect(0.9 + 0.1 * progress, anchor: .top)
            .offset(y: -4 * (1 - progress))
    }
}

extension IslandRootView {
    func hiddenWhenIdle(_ content: NotchContent) -> Bool {
        content == .idle && AppSettings.shared.hideWhenIdle && !model.geometry.hasHardwareNotch
    }
}

/// Flush with the top edge, concave flares into it, rounded bottom corners. `ear` and `bottom` are
/// each curve's horizontal and vertical extent; both are smooth cubics rather than circular arcs.
struct NotchShape: Shape {
    var ear: CGSize
    var bottom: CGSize
    /// Radius of convex top corners (the island); zero for the notch, which flares into the top edge.
    var top: CGFloat = 0

    var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<AnimatablePair<CGFloat, CGFloat>, CGFloat>> {
        get { AnimatablePair(AnimatablePair(ear.width, ear.height), AnimatablePair(AnimatablePair(bottom.width, bottom.height), top)) }
        set {
            ear = CGSize(width: newValue.first.first, height: newValue.first.second)
            bottom = CGSize(width: newValue.second.first.first, height: newValue.second.first.second)
            top = newValue.second.second
        }
    }

    func path(in rect: CGRect) -> Path {
        let ew = ear.width
        let eh = min(ear.height, rect.height / 2)
        let tr = min(top, rect.height / 2, (rect.width - 2 * ew) / 2)
        let bw = min(bottom.width, (rect.width - 2 * ew) / 2)
        let bh = min(bottom.height, rect.height - eh - tr)
        let left = rect.minX + ew        // body edges
        let right = rect.maxX - ew
        let top = rect.minY
        let base = rect.maxY

        // Each top corner is one curve that's a concave flare into the top edge with ears (the notch),
        // a rounded corner with a top radius (the island), and a blend of the two in between, so one
        // can turn into the other.
        var path = Path()
        path.move(to: CGPoint(x: right + ew - tr, y: top))
        path.addCurve(to: CGPoint(x: right, y: top + eh + tr),
                      control1: CGPoint(x: right + 0.45 * ew - 0.45 * tr, y: top),
                      control2: CGPoint(x: right, y: top + 0.45 * eh + 0.45 * tr))
        path.addLine(to: CGPoint(x: right, y: base - bh))
        path.addCurve(to: CGPoint(x: right - bw, y: base),
                      control1: CGPoint(x: right, y: base - 0.45 * bh),
                      control2: CGPoint(x: right - 0.45 * bw, y: base))
        path.addLine(to: CGPoint(x: left + bw, y: base))
        path.addCurve(to: CGPoint(x: left, y: base - bh),
                      control1: CGPoint(x: left + 0.45 * bw, y: base),
                      control2: CGPoint(x: left, y: base - 0.45 * bh))
        path.addLine(to: CGPoint(x: left, y: top + eh + tr))
        path.addCurve(to: CGPoint(x: left - ew + tr, y: top),
                      control1: CGPoint(x: left, y: top + 0.45 * eh + 0.45 * tr),
                      control2: CGPoint(x: left - 0.45 * ew + 0.45 * tr, y: top))
        path.closeSubpath()
        return path
    }
}

/// Content arrives blurred and transparent, a few points high, and settles into place.
private struct NotchContentModifier: ViewModifier {
    let shown: Bool

    func body(content: Content) -> some View {
        content
            .blur(radius: shown ? 0 : 10)
            .opacity(shown ? 1 : 0)
            .offset(y: shown ? 0 : -3)
    }
}

private extension AnyTransition {
    @MainActor static func notchContent(in entrance: Animation) -> AnyTransition {
        let change = AnyTransition.modifier(active: NotchContentModifier(shown: false),
                                            identity: NotchContentModifier(shown: true))
        let reduced = ReduceMotionObserver.shared.isReduced
        return .asymmetric(insertion: change.animation(reduced ? nil : entrance),
                           removal: change.animation(reduced ? nil : Motion.contentOut))
    }
}

// MARK: Closed

/// Artwork leading, waveform trailing, each inset by the same margin as from the top.
private struct MusicCompact: View {
    @Environment(\.notchGeometry) var geometry
    let media: MediaController

    var body: some View {
        HStack(spacing: 0) {
            ArtworkView(image: media.artwork, key: media.artworkKey,
                        size: geometry.compactArt, radius: Metrics.compactArtRadius,
                        palette: media.artworkPalette,
                        isPlaying: media.hasMedia ? media.isPlaying : nil)
            Spacer(minLength: 0)
            LightweightNowPlayingEqualizerView(isPlaying: media.isPlaying, colors: media.equalizerColors,
                                               barHeight: Metrics.compactBars.height,
                                               barWidth: Metrics.compactBars.width)
                .frame(width: 6 * Metrics.compactBars.width + 5 * 1.8,
                       height: Metrics.compactBars.height)
                .opacity(media.hasMedia ? 1 : 0)
        }
        .padding(.horizontal, geometry.compactInset)
    }
}

/// The shelf has files and nothing else is going on: a tray leading, the count trailing.
private struct ShelfCompact: View {
    @Environment(\.notchGeometry) var geometry
    let count: Int

    var body: some View {
        HStack(spacing: 0) {
            Image(systemName: "tray.full.fill")
                .font(.system(size: Metrics.compactSymbol, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9))
            Spacer(minLength: 0)
            Text("\(count)")
                .font(.system(size: Metrics.compactSymbol, weight: .semibold).monospacedDigit())
                .foregroundStyle(.white)
                .contentTransition(.numericText())
        }
        .padding(.horizontal, geometry.compactInset + 2)
    }
}

/// Plugged in, or low battery: the word on the leading side, the level and a battery on the trailing.
private struct BatteryCompact: View {
    @Environment(\.notchGeometry) var geometry
    let alert: BatteryAlert

    private var title: String {
        switch alert.kind {
        case .charging: alert.isCharging || alert.level < 100 ? "Charging" : "Fully Charged"
        case .low: "Low Battery"
        }
    }

    private var tint: Color { alert.kind == .low ? .red : .green }

    var body: some View {
        HStack(spacing: 0) {
            Text(title)
                .font(.system(size: Metrics.compactSymbol, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(maxWidth: geometry.leadingWingWidth, alignment: .leading)
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                Text("\(alert.level)%")
                    .font(.system(size: Metrics.compactSymbol, weight: .semibold).monospacedDigit())
                    .foregroundStyle(alert.kind == .low ? tint : .white)
                BatteryGlyph(level: alert.level, tint: tint)
            }
        }
        .padding(.horizontal, geometry.compactInset + 4)
    }
}

/// A notification that just arrived, laid out like the system's banner: the app's icon, the title
/// with "now", then the subtitle and message. Clicking it opens it. A chat, under the pointer, grows
/// a reply box beneath the message; clicking the box starts the reply.
private struct NotificationBanner: View {
    @Environment(\.notchGeometry) var geometry
    let model: IslandModel
    let notification: NotchNotification

    private var replying: Bool { model.replyPhase != .none }
    private var showsBox: Bool { replying || (notification.canReply && model.pointer != nil) }
    private var layout: NotificationBannerLayout {
        NotificationBannerLayout(notification: notification, geometry: geometry, showsReply: showsBox)
    }

    var body: some View {
        VStack(spacing: 0) {
            message
                .frame(height: layout.messageHeight)
            if layout.showsActions {
                actionRow
                    .frame(height: 26)
                    .padding(.top, 6)
            }
            if showsBox {
                ReplyRow(model: model, notification: notification)
                    .frame(height: Metrics.replyRowHeight)
                    .padding(.top, 12)
                    .transition(.opacity.combined(with: .offset(y: -6)))
            }
        }
        .padding(.horizontal, 16)
        .frame(maxHeight: .infinity, alignment: .top)
        .padding(.top, geometry.bannerContentTop)
        .contentShape(Rectangle())
        .onTapGesture { if !replying { model.onNotificationAction?(.open) } }
    }

    private var message: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(nsImage: Waveform.drawsStill ? AppIcons.icon(forApp: notification.app).flattened : AppIcons.icon(forApp: notification.app))
                .resizable()
                .interpolation(.high)
                .frame(width: Metrics.notificationIcon, height: Metrics.notificationIcon)
            VStack(alignment: .leading, spacing: 1) {
                HStack(alignment: .center, spacing: 8) {
                    Text(notification.title.isEmpty ? notification.app : notification.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Text("now")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.45))
                }
                if !notification.subtitle.isEmpty {
                    Text(notification.subtitle)
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.85))
                        .lineLimit(1)
                }
                if !notification.body.isEmpty {
                    Text(notification.body)
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.7))
                        .lineLimit(notification.subtitle.isEmpty && !showsBox ? 2 : 1)
                }
            }
        }
    }

    private var actionRow: some View {
        HStack(spacing: 6) {
            ForEach(Array(notification.actions.prefix(2).enumerated()), id: \.offset) { _, action in
                Button {
                    model.onNotificationAction?(.action(action.id))
                } label: {
                    Text(action.title)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .padding(.horizontal, 10)
                        .frame(maxWidth: .infinity)
                        .frame(height: 26)
                        .background(Capsule().fill(.white.opacity(0.16)))
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// A droplet's live activity in the compact wings beside the notch.
private struct ExtensionLiveActivityCompact: View {
    @Environment(\.notchGeometry) var geometry
    let activity: ExtensionLiveActivityPresentation

    var body: some View {
        HStack(spacing: 0) {
            activity.leading
                .frame(width: 70, height: geometry.closedHeight, alignment: .leading)
                .clipped()
            Spacer(minLength: 0)
            activity.trailing
                .frame(width: 70, height: geometry.closedHeight, alignment: .trailing)
                .clipped()
        }
        .padding(.horizontal, 2)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(activity.title)
    }
}

/// The reply box: before you click it, a prompt; then what you're typing (the keys go to the system's
/// reply box; this shows it) with a caret, and a send button. Once sent, a check.
private struct ReplyRow: View {
    let model: IslandModel
    let notification: NotchNotification

    private var empty: Bool { model.replyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 1) {
                if model.replyPhase == .sent {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    Text("Sent").foregroundStyle(.white.opacity(0.8)).padding(.leading, 4)
                } else if model.replyText.isEmpty {
                    if model.replyPhase == .typing { Caret() }
                    Text("Reply to \(notification.title.isEmpty ? notification.app : notification.title)…")
                        .foregroundStyle(.white.opacity(0.35))
                        .lineLimit(1)
                        .padding(.leading, model.replyPhase == .typing ? 2 : 0)
                } else {
                    Text(model.replyText)
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .truncationMode(.head)
                    Caret()
                }
                Spacer(minLength: 0)
            }
            .font(.system(size: 13))
            .padding(.horizontal, 12)
            .frame(height: Metrics.replyRowHeight)
            .background(Capsule().fill(.white.opacity(model.replyPhase == .none ? 0.1 : 0.14)))
            .contentShape(Capsule())
            .onTapGesture { if model.replyPhase == .none { model.onNotificationAction?(.reply) } }

            if model.replyPhase != .sent {
                Button { model.onNotificationAction?(.send) } label: {
                    Image(systemName: "arrow.up.circle.fill")
                        .font(.system(size: 26))
                        .foregroundStyle(.white, empty ? Color.white.opacity(0.2) : Color.blue)
                        .contentShape(Circle())
                }
                .buttonStyle(PressScaleStyle())
                .disabled(empty)
                .animation(.easeOut(duration: 0.15), value: empty)
            }
        }
    }
}

/// A text caret, blinking at the system's pace while the reply box is open.
private struct Caret: View {
    var body: some View {
        TimelineView(.periodic(from: .now, by: 0.53)) { context in
            let on = Int(context.date.timeIntervalSinceReferenceDate / 0.53) % 2 == 0
            RoundedRectangle(cornerRadius: 1)
                .fill(Color.blue)
                .frame(width: 2, height: 16)
                .opacity(on ? 1 : 0)
        }
        .frame(width: 2)
    }
}

/// Headphones that just connected, announced: the product turning, "Connected" over the name,
/// and the battery as a ring with the level inside, filling as soon as the level is known.
private struct DeviceBanner: View {
    @Environment(\.notchGeometry) var geometry
    let alert: DeviceAlert

    var body: some View {
        HStack(spacing: 10) {
            DeviceArt(alert: alert, size: 46)
            VStack(alignment: .leading, spacing: 1) {
                Text("Connected")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.55))
                Text(alert.name)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if alert.battery != nil || alert.awaitingBattery {
                BatteryRing(level: alert.battery, diameter: 30, lineWidth: 3.5, showsLevel: true)
                    .transition(.opacity)
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 16)
        .frame(height: geometry.bannerContentHeight)
        .frame(maxHeight: .infinity, alignment: .top)
        .padding(.top, geometry.bannerContentTop)
    }
}

/// Headphones that just connected, settled into the wings: the product leading, the ring trailing.
private struct DeviceCompact: View {
    @Environment(\.notchGeometry) var geometry
    let alert: DeviceAlert

    var body: some View {
        HStack(spacing: 0) {
            DeviceArt(alert: alert, size: geometry.closedHeight - 4)
                .padding(.leading, -3)
            Spacer(minLength: 0)
            if alert.battery != nil || alert.awaitingBattery {
                BatteryRing(level: alert.battery, diameter: 15, lineWidth: 2.5, showsLevel: false)
            }
        }
        .padding(.horizontal, geometry.compactInset + 2)
    }
}

/// A battery level as a ring, the way iPhone shows AirPods: green, red when low. Until the level is
/// known it's an empty track; then it fills.
private struct BatteryRing: View {
    let level: Int?
    let diameter: CGFloat
    let lineWidth: CGFloat
    let showsLevel: Bool

    var body: some View {
        let tint: Color = (level ?? 100) <= 20 ? .red : .green
        ZStack {
            Circle().stroke(tint.opacity(0.22), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: CGFloat(level.map { max($0, 2) } ?? 0) / 100)
                .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
            if showsLevel, let level {
                Text("\(level)")
                    .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(tint)
                    .transition(.opacity)
            }
        }
        .frame(width: diameter, height: diameter)
        .animation(.smooth(duration: 0.7), value: level)
    }
}

/// A quick status: the symbol and name on one side, the state on the other, tinted when on.
private struct StatusCompact: View {
    @Environment(\.notchGeometry) var geometry
    let alert: StatusAlert

    var body: some View {
        HStack(spacing: 0) {
            // The name where it fits (beside a camera housing it may not); the symbol always.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    symbol
                    Text(alert.title).foregroundStyle(.white).lineLimit(1).fixedSize()
                }
                symbol
            }
            .frame(maxWidth: geometry.leadingWingWidth, alignment: .leading)
            Spacer(minLength: 0)
            Text(alert.state)
                .foregroundStyle(alert.isOn ? alert.tint : .white.opacity(0.5))
                .contentTransition(.numericText())
        }
        .font(.system(size: Metrics.compactSymbol, weight: .semibold))
        .padding(.horizontal, geometry.compactInset + 4)
    }

    private var symbol: some View {
        Image(systemName: alert.symbol)
            .foregroundStyle(alert.isOn ? alert.tint : .white.opacity(0.6))
            .contentTransition(.symbolEffect(.replace))
    }
}

/// A drive that just connected: its symbol, "Connected" over its name, and Eject; then what came
/// of ejecting it.
private struct DriveBanner: View {
    @Environment(\.notchGeometry) var geometry
    let model: IslandModel
    let drive: DriveAlert

    private var headline: String {
        switch drive.phase {
        case .connected: "Connected"
        case .ejecting: "Ejecting…"
        case .ejected: "Safe to disconnect"
        case .inUse: "Can't eject, it's in use"
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: drive.symbol)
                .font(.system(size: 22, weight: .regular))
                .foregroundStyle(.white)
                .frame(width: 32)
            VStack(alignment: .leading, spacing: 1) {
                Text(headline)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(drive.phase == .inUse ? Color.orange : .white.opacity(0.55))
                    .contentTransition(.opacity)
                Text(drive.name)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            trailing
        }
        .padding(.leading, 14)
        .padding(.trailing, 14)
        .frame(height: geometry.bannerContentHeight)
        .frame(maxHeight: .infinity, alignment: .top)
        .padding(.top, geometry.bannerContentTop)
        .animation(.snappy(duration: 0.3), value: drive.phase)
    }

    @ViewBuilder private var trailing: some View {
        switch drive.phase {
        case .connected, .inUse:
            Button { model.onEjectDrive?() } label: {
                Image(systemName: "eject.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 30, height: 30)
                    .background(Circle().fill(.white.opacity(0.16)))
                    .contentShape(Circle())
            }
            .buttonStyle(PressScaleStyle())
            .help("Eject")
        case .ejecting:
            ProgressView().controlSize(.small).tint(.white).frame(width: 30, height: 30)
        case .ejected:
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 24))
                .foregroundStyle(.green)
                .frame(width: 30, height: 30)
                .transition(.scale.combined(with: .opacity))
        }
    }
}

/// An event about to start: its calendar's color and its title leading, the time until it starts
/// trailing. With a hardware notch the title stays within the left wing, clear of the camera;
/// without one it may run across the middle.
private struct EventCompact: View {
    @Environment(\.notchGeometry) var geometry
    let event: UpcomingEvent

    private var titleWidth: CGFloat {
        let inset = geometry.compactInset + 4
        if geometry.hasHardwareNotch { return Metrics.eventWing - inset }
        return geometry.event.body.width - 2 * inset - 84   // leave room for the countdown
    }

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 7) {
                Capsule()
                    .fill(event.color)
                    .frame(width: 3, height: Metrics.compactSymbol + 1)
                Text(event.title)
                    .font(.system(size: Metrics.compactSymbol, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
            }
            .frame(maxWidth: titleWidth, alignment: .leading)
            Spacer(minLength: 0)
            TimelineView(.everyMinute) { _ in
                // The timeline's date is the minute boundary; count from the actual time.
                let minutes = Int((event.start.timeIntervalSinceNow / 60).rounded(.up))
                Text(minutes > 0 ? "in \(minutes) min" : "Now")
                    .font(.system(size: Metrics.compactSymbol, weight: .semibold).monospacedDigit())
                    .foregroundStyle(minutes > 0 ? .white.opacity(0.7) : event.color)
                    .contentTransition(.numericText(countsDown: true))
            }
        }
        .padding(.horizontal, geometry.compactInset + 4)
    }
}

/// The system's battery shape: an outlined body filled to the level, with a small terminal.
private struct BatteryGlyph: View {
    let level: Int
    let tint: Color

    var body: some View {
        HStack(spacing: 1) {
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                    .strokeBorder(.white.opacity(0.4), lineWidth: 1)
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(tint)
                    .frame(width: max(2, 21 * CGFloat(min(max(level, 0), 100)) / 100))
                    .padding(2)
            }
            .frame(width: 25, height: 12)
            RoundedRectangle(cornerRadius: 1, style: .continuous)
                .fill(.white.opacity(0.4))
                .frame(width: 1.5, height: 4)
        }
    }
}

/// Coding agents at work: a small spinning arc and the project on the leading side, how long it's
/// been going on the trailing side (or how many are working, with more than one).
private struct AgentWorking: View {
    @Environment(\.notchGeometry) var geometry
    let sessions: [AgentSession]

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 7) {
                HStack(spacing: 2) {
                    ForEach(uniqueAgents, id: \.self) { agent in
                        AgentLogo(agent: agent)
                    }
                }
                Text(sessions.count == 1 ? sessions[0].project : "\(sessions.count) agents")
                    .foregroundStyle(.white)
                    .lineLimit(1)
            }
            .frame(maxWidth: geometry.leadingWingWidth, alignment: .leading)
            Spacer(minLength: 0)
            if let first = sessions.min(by: { $0.since < $1.since }) {
                TimelineView(.periodic(from: first.since, by: 1)) { context in
                    Text(Duration.seconds(max(0, context.date.timeIntervalSince(first.since)))
                        .formatted(.time(pattern: .minuteSecond)))
                        .foregroundStyle(.white.opacity(0.55))
                        .monospacedDigit()
                }
            }
        }
        .font(.system(size: Metrics.compactSymbol, weight: .semibold))
        .padding(.horizontal, geometry.compactInset + 4)
    }

    /// One logo per distinct agent working, in first-seen order.
    private var uniqueAgents: [String] {
        var seen = Set<String>()
        var agents: [String] = []
        for session in sessions {
            let agent = session.agent.lowercased()
            if seen.insert(agent).inserted { agents.append(agent) }
        }
        return agents
    }
}

/// A coding agent that needs you (orange, until you answer) or just finished (a green check, for a
/// few seconds). Clicking brings up the app it runs in.
private struct AgentAlert: View {
    @Environment(\.notchGeometry) var geometry
    let session: AgentSession

    private var needsYou: Bool { session.state == .needsYou }

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 7) {
                AgentLogo(agent: session.agent)
                Text(session.project)
                    .foregroundStyle(.white)
                    .lineLimit(1)
            }
            .frame(maxWidth: geometry.leadingWingWidth, alignment: .leading)
            Spacer(minLength: 0)
            Text(needsYou ? "Needs you" : "Done")
                .foregroundStyle(needsYou ? Color.orange : .white.opacity(0.6))
        }
        .font(.system(size: Metrics.compactSymbol, weight: .semibold))
        .padding(.horizontal, geometry.compactInset + 4)
        .contentShape(Rectangle())
        .onTapGesture { AgentMonitor.shared.open(session) }
    }
}

/// Touch ID: a fingerprint that a band of light sweeps up while it waits, that shakes at a finger it
/// can't read, and that gives way to a checkmark drawn in one stroke once a finger is accepted.
private struct TouchIDSquare: View {
    @Environment(\.notchGeometry) var geometry
    let phase: TouchIDPhase
    let misses: Int

    private static let pink = LinearGradient(colors: [Color(red: 1, green: 0.42, blue: 0.47), Color(red: 1, green: 0.22, blue: 0.36)],
                                             startPoint: .top, endPoint: .bottom)

    var body: some View {
        let accepted = phase == .accepted
        ZStack {
            fingerprint
                .opacity(accepted ? 0 : 1)
                .scaleEffect(accepted ? 0.7 : 1)
                .blur(radius: accepted ? 4 : 0)
                .animation(.easeOut(duration: 0.2), value: accepted)
            Checkmark(progress: accepted ? 1 : 0)
                .stroke(.green, style: StrokeStyle(lineWidth: 5, lineCap: .round, lineJoin: .round))
                .frame(width: Metrics.touchIDGlyph * 0.62, height: Metrics.touchIDGlyph * 0.5)
                .animation(.easeOut(duration: 0.3).delay(0.12), value: accepted)
        }
        .frame(width: Metrics.touchIDGlyph, height: Metrics.touchIDGlyph)
        .modifier(Shake(trigger: misses))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.top, geometry.touchIDContentTop)
    }

    /// The glyph dim, with a bright copy showing through a band that rises up it every second and a half.
    private var fingerprint: some View {
        let glyph = Image(systemName: "touchid").font(.system(size: Metrics.touchIDGlyph * 0.92, weight: .regular))
        return ZStack {
            glyph.foregroundStyle(Self.pink).opacity(0.4)
            TimelineView(.animation(paused: phase != .waiting)) { context in
                let cycle = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.5) / 1.5
                let rise = 1 - pow(1 - cycle, 2)   // eases out as it nears the top
                glyph.foregroundStyle(Self.pink)
                    .mask {
                        LinearGradient(colors: [.clear, .white, .white, .clear], startPoint: .top, endPoint: .bottom)
                            .frame(height: Metrics.touchIDGlyph * 0.7)
                            .offset(y: Metrics.touchIDGlyph * (0.85 - 1.7 * rise))
                    }
            }
        }
    }
}

/// A quick side-to-side shake, like a passcode that's wrong, each time `trigger` changes.
struct Shake: ViewModifier {
    let trigger: Int

    func body(content: Content) -> some View {
        content.keyframeAnimator(initialValue: CGFloat.zero, trigger: trigger) { view, x in
            view.offset(x: x)
        } keyframes: { _ in
            CubicKeyframe(-7, duration: 0.07)
            CubicKeyframe(6, duration: 0.09)
            CubicKeyframe(-4, duration: 0.08)
            CubicKeyframe(2, duration: 0.07)
            CubicKeyframe(0, duration: 0.07)
        }
    }
}

/// A checkmark drawn from its short stroke to the tip of its long one as `progress` goes to 1.
private struct Checkmark: Shape {
    var progress: CGFloat
    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.midY + rect.height * 0.05))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.36, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        return path.trimmedPath(from: 0, to: progress)
    }
}

/// The padlock, trailing; flipping `open` animates the shackle. On Macs with Touch ID, a fingerprint
/// leads: dim at rest, lit while it reads a finger, shaking at one it can't read, and a green check
/// once it matches.
private struct LockCompact: View {
    @Environment(\.notchGeometry) var geometry
    let open: Bool
    let finger: LockFinger?
    let misses: Int
    var entries: [LockScreenStatusEntry] = []

    var body: some View {
        HStack(spacing: 0) {
            if let entry = entries.first {
                HStack(spacing: 4) {
                    Image(systemName: entry.systemImage)
                        .font(.system(size: 11, weight: .semibold))
                    Text(entry.text)
                        .font(.system(size: 11, weight: .semibold).monospacedDigit())
                    if let detail = entry.detail, !detail.isEmpty {
                        Text(detail)
                            .font(.system(size: 10))
                            .foregroundStyle(.white.opacity(0.6))
                    }
                }
                .foregroundStyle(.white)
                .lineLimit(1)
                .padding(.leading, geometry.compactInset + 3)
                Spacer(minLength: 0)
                lockGlyph
                    .padding(.trailing, geometry.compactInset + 4)
            } else if let finger {
                LockFingerprint(finger: finger)
                    .modifier(Shake(trigger: misses))
                    .padding(.leading, geometry.compactInset + 3)
                    .transition(.opacity)
                Spacer(minLength: 0)
                lockGlyph
                    .padding(.trailing, geometry.compactInset + 4)
            } else if geometry.hasHardwareNotch {
                // On notched Macs keep the padlock beside the camera cutout, never behind it.
                Spacer(minLength: 0)
                lockGlyph
                    .padding(.trailing, geometry.compactInset + 4)
            } else {
                // On non-notched Macs render a clean centered black pill with the padlock.
                Spacer(minLength: 0)
                lockGlyph
                Spacer(minLength: 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var lockGlyph: some View {
        Image(systemName: open ? "lock.open.fill" : "lock.fill")
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.white)
            .contentTransition(.symbolEffect(.replace.magic(fallback: .replace)))
            .frame(width: Metrics.lockIconBox, alignment: .center)
    }
}

/// The lock screen's small fingerprint.
private struct LockFingerprint: View {
    let finger: LockFinger
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let pink = LinearGradient(colors: [Color(red: 1, green: 0.42, blue: 0.47), Color(red: 1, green: 0.22, blue: 0.36)],
                                             startPoint: .top, endPoint: .bottom)

    var body: some View {
        let matched = finger == .matched
        ZStack {
            let glyph = Image(systemName: "touchid").font(.system(size: 15, weight: .regular))
            glyph.foregroundStyle(Self.pink).opacity(finger == .resting ? 0.45 : 0.35)
            if finger == .reading && !reduceMotion {
                // A band of light rising through it while it reads.
                TimelineView(.animation) { context in
                    let cycle = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 0.9) / 0.9
                    glyph.foregroundStyle(Self.pink)
                        .mask {
                            LinearGradient(colors: [.clear, .white, .white, .clear], startPoint: .top, endPoint: .bottom)
                                .frame(height: 12)
                                .offset(y: 14 - 28 * (1 - pow(1 - cycle, 2)))
                        }
                }
            }
        }
        .opacity(matched ? 0 : 1)
        .scaleEffect(matched ? 0.6 : 1)
        .overlay {
            Checkmark(progress: matched ? 1 : 0)
                .stroke(.green, style: StrokeStyle(lineWidth: 2.4, lineCap: .round, lineJoin: .round))
                .frame(width: 11, height: 9)
        }
        .animation(.easeOut(duration: 0.22), value: finger)
        .frame(width: 16, height: 16)
    }
}

/// Music on the lock screen: the artwork, what's playing, and its controls, in a banner short enough
/// to stay above the clock.
private struct LockMusicBanner: View {
    @Environment(\.notchGeometry) var geometry
    let model: IslandModel
    let media: MediaController

    var body: some View {
        HStack(spacing: 12) {
            ArtworkView(image: media.artwork, key: media.artworkKey, size: 38, radius: 8,
                        palette: media.artworkPalette,
                        isPlaying: media.hasMedia ? media.isPlaying : nil)
            VStack(alignment: .leading, spacing: 1) {
                Text(media.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                Text(media.artist)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.55))
            }
            .lineLimit(1)
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 16) {
                control("backward.fill", size: 14) { media.previous() }
                control(media.isPlaying ? "pause.fill" : "play.fill", size: 19) {
                    model.lockMusicKept = true
                    media.togglePlayPause()
                }
                .contentTransition(.symbolEffect(.replace))
                control("forward.fill", size: 14) { media.next() }
            }
        }
        .padding(.horizontal, 14)
        .frame(maxHeight: .infinity)
        .padding(.top, geometry.bannerContentTop)
    }

    private func control(_ symbol: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 26, height: 30)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: Open

/// Interpolate the viewport position so page visibility follows the presentation
/// position during long jumps and interrupted springs.
private struct IslandPageViewport<Content: View>: View, Animatable {
    let pages: [NotchSection]
    var position: CGFloat
    let activePage: NotchSection
    let width: CGFloat
    let height: CGFloat
    let contentTop: CGFloat
    @ViewBuilder let content: (NotchSection) -> Content

    var animatableData: CGFloat {
        get { position }
        set { position = newValue }
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(pages.enumerated()), id: \.element) { index, page in
                let offset = (CGFloat(index) - position) * width
                let distance = min(abs(CGFloat(index) - position), 1)
                if distance < 1 || page == activePage {
                    content(page)
                        .frame(width: width - 2 * Metrics.padding, height: height, alignment: .topLeading)
                        .padding(.horizontal, Metrics.padding)
                        .padding(.top, contentTop)
                        .padding(.bottom, Metrics.openBottomPadding)
                        .scaleEffect(1 - 0.08 * distance)
                        .blur(radius: 6 * distance)
                        .opacity(1 - distance)
                        .offset(x: offset)
                        .allowsHitTesting(page == activePage)
                        .accessibilityHidden(page != activePage)
                        .environment(\.islandPageActive, page == activePage)
                }
            }
        }
    }
}

struct OpenNotch: View {
    let model: IslandModel
    let media: MediaController
    let outputs: AudioOutputController
    let shelf: ShelfStore
    let calendar: CalendarMonitor
    let timer: NotchTimer

    var body: some View {
        let pages = NotchSection.dockPages(calendarAccess: calendar.hasAccess)
        let index = pages.firstIndex(of: model.section) ?? 0
        let width = model.expandedSurfaceMount.map { $0.size.width + 2 * Metrics.padding } ?? model.openContentWidth
        let sectionHeight = model.section == .features ? model.featureContentHeight : model.openContentHeight
        ZStack(alignment: .topLeading) {
            if let mount = model.expandedSurfaceMount {
                expandedSurface(mount)
                    .frame(width: mount.size.width, height: mount.size.height,
                           alignment: .topLeading)
                    .padding(.horizontal, Metrics.padding)
                    .padding(.top, model.geometry.contentTop)
            } else {
                IslandPageViewport(
                    pages: pages,
                    position: CGFloat(index) - model.pageDrag / max(width, 1),
                    activePage: pages[index],
                    width: width,
                    height: sectionHeight,
                    contentTop: model.geometry.contentTop
                ) { page in
                    pageView(page)
                }
            }
            if model.expandedSurfaceMount == nil && pages.count > 1 {
                // Out of the way at rest: they show while swiping, and briefly as the notch opens.
                PageDots(pages: pages, current: pages[index]) { page in
                    withIslandAnimation(Motion.open) {
                        model.section = page
                        model.featureSelection = nil
                        model.featureExtensionID = nil
                        model.isExtensionCatalogOpen = false
                        model.pagePreview = nil
                    }
                }
                .opacity(model.pageDotsVisible ? 1 : 0)
                .allowsHitTesting(model.pageDotsVisible)
                .position(x: width / 2, y: model.geometry.openHeight(contentHeight: sectionHeight) - 9)
            }
        }
        .frame(width: width, height: model.geometry.openHeight(contentHeight: sectionHeight), alignment: .topLeading)
        .coordinateSpace(name: IslandCoordinateSpace.name)
        .layoutDebugProbe("island-content", color: .blue)
    }

    @ViewBuilder private func expandedSurface(_ mount: AllieExpandedSurfaceMount) -> some View {
        if let hosting = ExtensionManager.shared.loadedExtensions[mount.dropletID]?.droplet
            as? any ExpandedSurfaceHosting,
           let provider = hosting.expandedSurfaceProvider {
            let context = ExpandedSurfaceContext(
                availableSize: mount.size,
                surface: mount.surfaceKind,
                displayID: mount.presentation.displayID,
                isHostShelfTransitioning: model.isHostShelfTransitioning,
                isPreview: false,
                presentation: mount.presentation
            )
            ExpandedSurfaceBox(context: context) {
                provider.makeExpandedSurfaceView(mount.descriptor.id, context: context)
            }
        } else {
            Color.clear
        }
    }

    @ViewBuilder private func pageView(_ page: NotchSection) -> some View {
        switch page {
        case .player: HomeShelfSection(model: model, media: media, outputs: outputs, timer: timer, calendar: calendar)
        case .calendar: CalendarSection(calendar: calendar)
        case .reminders: RemindersSection(model: model, reminders: RemindersMonitor.shared)
        case .weather: WeatherSection(weather: WeatherMonitor.shared)
        case .timer: TimerSection(model: model, timer: timer)
        case .system: SystemSection()
        case .clipboard: ClipboardFeatureView()
        case .scratchpad: ScratchpadFeatureView(model: model)
        case .shelf: ShelfSection(model: model, shelf: shelf)
        case .voiceMemos: VoiceMemoFeatureView(model: model)
        case .lyrics: LyricsFeatureView(media: media)
        case .features:
            FeaturesPage(model: model, media: media, outputs: outputs, shelf: shelf,
                         calendar: calendar, timer: timer)
        }
    }
}

/// The fixed Features tab shows every island feature as its own familiar app tile. Choosing one
/// opens that real page in place; tapping Features in the dock returns to the grid.
private struct FeaturesPage: View {
    let model: IslandModel
    let media: MediaController
    let outputs: AudioOutputController
    let shelf: ShelfStore
    let calendar: CalendarMonitor
    let timer: NotchTimer

    private let rows = Array(repeating: GridItem(.flexible(), spacing: 5), count: 2)
    private let widgetColumns = Array(repeating: GridItem(.flexible(), spacing: 12), count: 3)

    @Namespace private var folderNamespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var openFolderID: UUID?
    @State private var renamingFolderID: UUID?
    @State private var renameText = ""
    @FocusState private var isRenameFocused: Bool
    // Live drag state in "launchpad" coordinate space
    @State private var draggedFeature: String?
    @State private var draggedFolderID: UUID?
    @State private var draggedFromFolderID: UUID?
    @State private var dragLocation: CGPoint = .zero
    @State private var itemFrames: [String: CGRect] = [:]
    @State private var folderContainerFrame: CGRect = .zero
    @State private var hoveredTargetID: String?
    @State private var folderDropArmedTargetID: String?
    @State private var folderHoverWork: DispatchWorkItem?
    @State private var edgeScrollWork: DispatchWorkItem?
    @State private var edgeScrollDirection = 0
    @State private var gridViewportFrame: CGRect = .zero
    @State private var isEditingMode = false
    @State private var editingBeforeOpeningFolder = false
    @State private var isDraggingOutsideFolder = false
    @State private var suppressNextFeatureTap = false
    @State private var dragPreviewEntries: [LaunchpadEntry]?
    @State private var widgetStore = WidgetShelfStore.shared
    @State private var showsWidgetGallery = false

    private var renderedEntries: [LaunchpadEntry] { dragPreviewEntries ?? entries }

    /// Child icons in an open folder share the preference map with grid tiles. Grid hit testing
    /// must only consider the top-level entries that are actually rearranged in the grid.
    private var gridFrames: [String: CGRect] {
        let entryIDs = Set(renderedEntries.map(\.id))
        return itemFrames.filter { entryIDs.contains($0.key) }
    }

    private var entries: [LaunchpadEntry] {
        let saved = AppSettings.shared.launchpadEntries
        let builtIns = NotchSection.featurePages.map(\.rawValue)
        let installed = ExtensionManager.shared.installedItems.map { Self.extensionFeatureKey($0.id) }
        let shownExtensionKeys = AppSettings.shared.showExtensionsInFeaturePage ? Set(installed) : []
        let available = Set(builtIns).union(installed)
        var seen = Set<String>()
        var result: [LaunchpadEntry] = []

        for entry in saved {
            switch entry {
            case .feature(let key):
                guard available.contains(key),
                      !key.hasPrefix("extension:" ) || shownExtensionKeys.contains(key),
                      seen.insert(key).inserted else { continue }
                result.append(.feature(key))
            case .folder(let id, let name, let items):
                let visibleItems = items.filter { key in
                    available.contains(key) &&
                    (!key.hasPrefix("extension:") || shownExtensionKeys.contains(key)) &&
                    seen.insert(key).inserted
                }
                if !visibleItems.isEmpty || items.isEmpty {
                    result.append(.folder(id: id, name: name, items: visibleItems))
                }
            }
        }

        for key in builtIns where seen.insert(key).inserted { result.append(.feature(key)) }
        for key in installed where shownExtensionKeys.contains(key) && seen.insert(key).inserted {
            result.append(.feature(key))
        }
        return result
    }

    private static func extensionFeatureKey(_ id: String) -> String { "extension:\(id)" }

    private func persistEntries(_ proposed: [LaunchpadEntry]) {
        let existing = AppSettings.shared.launchpadEntries
        let visibleKeys = Set(proposed.flatMap(Self.featureKeys(in:)))
        var hiddenTopLevel: [String] = []
        var hiddenFolderItems: [UUID: (String, [String])] = [:]

        for entry in existing {
            switch entry {
            case .feature(let key) where key.hasPrefix("extension:") && !visibleKeys.contains(key):
                hiddenTopLevel.append(key)
            case .folder(let id, let name, let items):
                let hidden = items.filter { $0.hasPrefix("extension:") && !visibleKeys.contains($0) }
                if !hidden.isEmpty { hiddenFolderItems[id] = (name, hidden) }
            default:
                break
            }
        }

        var merged = proposed.map { entry -> LaunchpadEntry in
            guard case .folder(let id, let name, let items) = entry,
                  let (_, hidden) = hiddenFolderItems.removeValue(forKey: id) else { return entry }
            return .folder(id: id, name: name, items: items + hidden.filter { !items.contains($0) })
        }
        for (id, (name, items)) in hiddenFolderItems {
            merged.append(.folder(id: id, name: name, items: items))
        }
        let mergedKeys = Set(merged.flatMap(Self.featureKeys(in:)))
        merged.append(contentsOf: hiddenTopLevel.filter { !mergedKeys.contains($0) }.map(LaunchpadEntry.feature))
        AppSettings.shared.launchpadEntries = merged
    }

    private static func featureKeys(in entry: LaunchpadEntry) -> [String] {
        switch entry {
        case .feature(let key): [key]
        case .folder(_, _, let items): items
        }
    }

    private static func featureKeys(in entries: [LaunchpadEntry]) -> [String] {
        entries.flatMap(featureKeys(in:))
    }

    private func extensionID(for key: String) -> String? {
        key.hasPrefix("extension:") ? String(key.dropFirst("extension:".count)) : nil
    }

    private func extensionItem(for key: String) -> StoreExtensionItem? {
        guard let id = extensionID(for: key) else { return nil }
        return ExtensionManager.shared.installedItems.first { $0.id == id }
    }

    private func featureTitle(for key: String) -> String {
        if let page = NotchSection(rawValue: key) { return page.title }
        return extensionItem(for: key)?.name ?? key
    }

    private var featureTileSide: CGFloat {
        Metrics.featureTileSide * AppSettings.shared.featureIconScale
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let page = model.featureSelection {
                detail(page)
            } else if model.isExtensionCatalogOpen {
                extensionCatalogView
            } else if let extID = model.featureExtensionID,
                      let item = ExtensionManager.shared.catalog.first(where: { $0.id == extID }) {
                if let loaded = ExtensionManager.shared.loadedExtensions[extID] {
                    extensionDetailView(loaded)
                } else {
                    extensionInstallView(item)
                }
            } else {
                VStack(spacing: 10) {
                    appTopBar
                    if showsWidgetGallery {
                        appWidgetGallery
                    } else {
                        appGrid
                            .onChange(of: dragLocation) { _, location in
                                updateEdgeAutoScroll(at: location)
                            }
                            .onDisappear { stopEdgeAutoScroll() }
                    }
                }
                .frame(width: model.openContentWidth - 2 * Metrics.padding,
                       height: model.featureContentHeight, alignment: .top)
                .blur(radius: openFolderID != nil ? (isDraggingOutsideFolder ? 2 : 10) : 0)
                .opacity(openFolderID != nil ? (isDraggingOutsideFolder ? 0.85 : 0.45) : 1)
                .animation(reduceMotion ? nil : Motion.folder, value: openFolderID)
                .animation(reduceMotion ? nil : Motion.open, value: isDraggingOutsideFolder)

                if let folderID = openFolderID,
                   case .folder(_, let name, let items) = entries.first(where: { $0.id == "folder-\(folderID.uuidString)" }) {
                    folderOverlay(id: folderID, name: name, items: items)
                        .transition(.opacity.combined(with: .scale(scale: 0.92)))
                }

                if let dragged = draggedFeature {
                    liveDragPreview(for: dragged)
                        .position(x: dragLocation.x + 40, y: dragLocation.y + 40)
                        .allowsHitTesting(false)
                } else if let draggedFolderID,
                          case .folder(_, let name, let items) = entries.first(where: { $0.id == "folder-\(draggedFolderID.uuidString)" }) {
                    liveFolderPreview(name: name, items: items)
                        .position(x: dragLocation.x + 42, y: dragLocation.y + 42)
                        .allowsHitTesting(false)
                }
            }
        }
        .coordinateSpace(name: "launchpad")
        .onPreferenceChange(LaunchpadFrameKey.self) { itemFrames = $0 }
        .background {
            Color.clear.contentShape(Rectangle()).onTapGesture {
                guard openFolderID == nil else { return }
                withAnimation(reduceMotion ? nil : Motion.folder) { isEditingMode = false }
            }
        }
        .onExitCommand {
            cancelCurrentDrag()
            withAnimation(reduceMotion ? nil : Motion.folder) {
                isEditingMode = false
                openFolderID = nil
                editingBeforeOpeningFolder = false
            }
        }
        .frame(width: model.openContentWidth - 2 * Metrics.padding,
               height: model.featureContentHeight, alignment: .topLeading)
        .environment(\.colorScheme, .dark)
    }

    /// Shared two-row horizontal grid for Apps (entries + Extensions tile).
    private var appGrid: some View {
        // Snapshot the computed collection before constructing the lazy cell closure. Reading
        // `renderedEntries` inside that closure rebuilds the entries (including extension
        // discovery) once for every visible icon whenever SwiftUI updates the grid.
        let entries = renderedEntries
        let showExtensions = AppSettings.shared.showExtensionsInFeaturePage
        let ids = entries.map { "grid-\($0.id)" } + (showExtensions ? ["grid-extensions-store"] : [])
        let entriesByGridID = Dictionary(
            entries.map { ("grid-\($0.id)", $0) },
            uniquingKeysWith: { first, _ in first }
        )
        let folderTargets = entries.compactMap { entry -> (UUID, String)? in
            guard case .folder(let id, let name, _) = entry else { return nil }
            return (id, name)
        }
        let featureTargets = entries.compactMap { entry -> (String, String)? in
            guard case .feature(let key) = entry else { return nil }
            return (key, featureTitle(for: key))
        }
        let rows = DesignTokens.Size.appRows
        let gridHeight = CGFloat(rows) * DesignTokens.Size.appRowHeight
            + CGFloat(max(0, rows - 1)) * DesignTokens.Size.appRowGap
        return AppGridView(ids: ids, regionID: "apps-grid", regionActive: openFolderID == nil) { id in
            if id == "grid-extensions-store" {
                extensionsStoreTile
                    .background(
                        GeometryReader { geo in
                            Color.clear.preference(
                                key: LaunchpadFrameKey.self,
                                value: ["extensions-store": geo.frame(in: .named("launchpad"))]
                            )
                        }
                    )
            } else if let entry = entriesByGridID[id] {
                entryView(entry, featureTargets: featureTargets, folderTargets: folderTargets)
                    .background(
                        GeometryReader { geo in
                            Color.clear.preference(
                                key: LaunchpadFrameKey.self,
                                value: [entry.id: geo.frame(in: .named("launchpad"))]
                            )
                        }
                    )
            } else {
                Color.clear
            }
        }
        .frame(width: model.openContentWidth - 2 * Metrics.padding,
               height: gridHeight,
               alignment: .leading)
        .background {
            GeometryReader { geo in
                Color.clear
                    .onAppear { gridViewportFrame = geo.frame(in: .named("launchpad")) }
                    .onChange(of: geo.frame(in: .named("launchpad"))) { _, frame in
                        gridViewportFrame = frame
                    }
            }
        }
    }

    // MARK: Apps header and widget gallery

    /// Top-left: two circular view toggles (grid / widgets). Top-right: edit switch.
    private var appTopBar: some View {
        HStack(spacing: 8) {
            circleToggle("square.grid.2x2.fill", active: !showsWidgetGallery, label: "Apps grid") {
                withIslandAnimation(Motion.open) { showsWidgetGallery = false }
            }
            circleToggle("square.grid.2x2", active: false, label: "Edit Home Widgets") {
                withIslandAnimation(Motion.open) {
                    model.section = .player
                    model.featureSelection = nil
                    model.featureExtensionID = nil
                    model.isExtensionCatalogOpen = false
                    showsWidgetGallery = false
                    WidgetShelfStore.shared.beginEditing()
                    model.isEditingWidgets = true
                }
                model.onOpenLayoutChange?()
            }
            Spacer(minLength: 0)
            circleToggle(isEditingMode ? "checkmark" : "arrow.triangle.2.circlepath",
                         active: isEditingMode, label: isEditingMode ? "Done editing" : "Edit apps") {
                withIslandAnimation(Motion.folder) { isEditingMode.toggle() }
            }
        }
        .frame(height: 34)
    }

    private func circleToggle(_ symbol: String, active: Bool, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(DesignTokens.Palette.textPrimary.opacity(active ? 1 : 0.7))
                .frame(width: DesignTokens.Size.circleButton, height: DesignTokens.Size.circleButton)
                .background(active ? DesignTokens.Palette.pill : DesignTokens.Palette.control, in: Circle())
                .overlay(Circle().strokeBorder(.white.opacity(active ? 0.14 : 0.05), lineWidth: 0.6))
                .contentShape(Circle())
        }
        .buttonStyle(CushionButtonStyle())
        .accessibilityLabel(label)
    }

    /// Widgets view: the available Home widgets with their live selection state.
    private var appWidgetGallery: some View {
        ScrollView(.vertical, showsIndicators: false) {
            LazyVGrid(columns: widgetColumns, spacing: 12) {
                ForEach(WidgetShelfStore.builtInKeys, id: \.self) { key in
                    let widget = HomeWidget.builtin(key)
                    let selected = widgetStore.items.contains(widget)
                    let blocked = widgetStore.isBlocked(widget)
                    Button {
                        withIslandAnimation(Motion.open) { widgetStore.toggle(widget) }
                    } label: {
                        VStack(spacing: 8) {
                            ZStack(alignment: .bottomTrailing) {
                                Image(systemName: widgetGallerySymbol(key))
                                    .font(.system(size: 24, weight: .semibold))
                                    .foregroundStyle(DesignTokens.Palette.textPrimary.opacity(blocked ? 0.35 : 0.92))
                                    .frame(width: 54, height: 54)
                                    .background(DesignTokens.Palette.card, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.tile, style: .continuous))
                                if selected {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.system(size: 16, weight: .bold))
                                        .symbolRenderingMode(.palette)
                                        .foregroundStyle(.white, DesignTokens.Palette.actionBlue)
                                        .background(.black, in: Circle())
                                        .offset(x: 4, y: 4)
                                }
                            }
                            Text(widgetStore.title(for: widget))
                                .font(DesignTokens.Fonts.appLabel)
                                .foregroundStyle(DesignTokens.Palette.textPrimary.opacity(blocked ? 0.4 : 1))
                                .lineLimit(1)
                        }
                        .padding(.vertical, 12)
                        .frame(maxWidth: .infinity)
                        .background(DesignTokens.Palette.card, in: RoundedRectangle(cornerRadius: DesignTokens.Radius.card, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: DesignTokens.Radius.card, style: .continuous)
                            .strokeBorder(selected ? DesignTokens.Palette.actionBlue.opacity(0.7) : DesignTokens.Palette.cardBorder, lineWidth: 1))
                        .contentShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.card, style: .continuous))
                    }
                    .buttonStyle(CushionButtonStyle())
                    .disabled(blocked)
                }
            }
        }
        .frame(width: model.openContentWidth - 2 * Metrics.padding,
               height: max(120, model.featureContentHeight - 44))
    }

    private func widgetGallerySymbol(_ key: String) -> String {
        switch key {
        case "music": "music.note"
        case "weather": "cloud.sun.fill"
        case "calendar": "calendar"
        case "timer": "timer"
        case "system": "gauge.with.dots.needle.67percent"
        case "clipboard": "clipboard"
        default: "square.grid.2x2"
        }
    }

    private var extensionCatalogView: some View {
        VStack(spacing: 6) {
            HStack(spacing: 7) {
                Button {
                    withAnimation(Motion.close) {
                        model.isExtensionCatalogOpen = false
                        model.featureExtensionFromCatalog = false
                    }
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.78))
                }
                .buttonStyle(.plain)
                ExtensionsFeatureIcon(side: 25)
                Text("Extensions")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer(minLength: 0)
                if ExtensionManager.shared.isFetchingCatalog {
                    ProgressView().controlSize(.small).tint(.white.opacity(0.85))
                }
            }
            .padding(.horizontal, 2)

            if ExtensionManager.shared.catalog.isEmpty && !ExtensionManager.shared.isFetchingCatalog {
                VStack(spacing: 5) {
                    Text(ExtensionManager.shared.lastError ?? "No extensions are available right now.")
                        .font(.system(size: 10))
                        .foregroundStyle(.white.opacity(0.72))
                        .multilineTextAlignment(.center)
                    Button("Try Again") { Task { await ExtensionManager.shared.refreshCatalog() } }
                        .font(.system(size: 10, weight: .medium))
                        .buttonStyle(.plain)
                        .foregroundStyle(.white)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                let catalog = ExtensionManager.shared.catalog
                let count = max(1, catalog.count)
                let columns = min(DesignTokens.Size.appMaxVisibleColumns, max(1, (count + 1) / 2))
                let gridWidth = CGFloat(columns) * DesignTokens.Size.appCellWidth
                    + CGFloat(max(0, columns - 1)) * DesignTokens.Size.appColumnGap
                AppGridView(ids: catalog.map(\.id), regionID: "extensions-window-grid") { id in
                    if let item = catalog.first(where: { $0.id == id }) {
                        extensionStoreTile(item)
                    }
                }
                .frame(width: min(model.openContentWidth - 2 * Metrics.padding, gridWidth), alignment: .leading)
            }
        }
            .frame(width: model.openContentWidth - 2 * Metrics.padding,
                   height: model.featureContentHeight, alignment: .topLeading)
        .padding(.top, 2)
    }

    private var extensionsStoreTile: some View {
        Button {
            withAnimation(Motion.open) { model.isExtensionCatalogOpen = true }
        } label: {
            VStack(spacing: 6) {
                ExtensionsFeatureIcon(side: featureTileSide)
                if AppSettings.shared.showFeatureLabels {
                    Text("Extensions")
                        .font(DesignTokens.Fonts.appLabel)
                        .foregroundStyle(DesignTokens.Palette.textPrimary)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                        .truncationMode(.tail)
                        .frame(width: DesignTokens.Size.appCellWidth - 6, height: DesignTokens.Size.appLabelHeight, alignment: .top)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Extensions Marketplace")
    }

    private func extensionTile(_ item: StoreExtensionItem) -> some View {
        Button {
            model.featureSelection = nil
            model.isExtensionCatalogOpen = false
            model.featureExtensionFromCatalog = false
            model.featureExtensionContentHeight = item.hasSettingsPane
                ? Metrics.featureSectionHeight
                : Metrics.sectionHeight
            withAnimation(Motion.open) { model.featureExtensionID = item.id }
        } label: {
            VStack(spacing: 6) {
                if let image = ExtensionManager.shared.iconImage(for: item) {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .frame(width: featureTileSide, height: featureTileSide)
                        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
                } else {
                    Image(systemName: "puzzlepiece.extension.fill")
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: featureTileSide, height: featureTileSide)
                }
                if AppSettings.shared.showFeatureLabels {
                    Text(item.name)
                        .font(DesignTokens.Fonts.appLabel)
                        .foregroundStyle(DesignTokens.Palette.textPrimary)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                        .truncationMode(.tail)
                        .frame(width: DesignTokens.Size.appCellWidth - 6, height: DesignTokens.Size.appLabelHeight, alignment: .top)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(item.name)
    }

    private func extensionStoreTile(_ item: StoreExtensionItem) -> some View {
        let manager = ExtensionManager.shared
        let isInstalled = manager.installedIDs.contains(item.id)
        let isInstalling = manager.installingIDs.contains(item.id)
        let progress = manager.downloadProgress[item.id]
        return Button {
            model.featureSelection = nil
            model.isExtensionCatalogOpen = false
            model.featureExtensionFromCatalog = true
            model.featureExtensionContentHeight = item.hasSettingsPane
                ? Metrics.featureSectionHeight
                : Metrics.sectionHeight
            withAnimation(Motion.open) { model.featureExtensionID = item.id }
            if !isInstalled && !isInstalling { Task { await manager.install(item) } }
        } label: {
            VStack(spacing: 6) {
                ZStack(alignment: .bottom) {
                    if let image = manager.iconImage(for: item) {
                        Image(nsImage: image)
                            .resizable()
                            .interpolation(.high)
                            .aspectRatio(contentMode: .fit)
                            .frame(width: featureTileSide, height: featureTileSide)
                            .clipShape(RoundedRectangle(cornerRadius: DesignTokens.Radius.tile, style: .continuous))
                    } else {
                        Image(systemName: "puzzlepiece.extension.fill")
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(width: featureTileSide, height: featureTileSide)
                    }
                    if isInstalling, let progress {
                        ProgressView(value: progress)
                            .progressViewStyle(.linear)
                            .tint(.white)
                            .frame(width: featureTileSide - 8)
                            .padding(.bottom, 3)
                    } else if isInstalled {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.green)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                            .padding(3)
                    }
                }
                if AppSettings.shared.showFeatureLabels {
                    Text(item.name)
                        .font(DesignTokens.Fonts.appLabel)
                        .foregroundStyle(DesignTokens.Palette.textPrimary)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                        .truncationMode(.tail)
                        .frame(width: DesignTokens.Size.appCellWidth - 6, height: DesignTokens.Size.appLabelHeight, alignment: .top)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(item.name)\(isInstalled ? ", Installed" : isInstalling ? ", Downloading" : ", Download")")
    }

    @ViewBuilder
    private func entryView(
        _ entry: LaunchpadEntry,
        featureTargets: [(String, String)],
        folderTargets: [(UUID, String)]
    ) -> some View {
        let isHovered = hoveredTargetID == entry.id
        switch entry {
        case .feature(let raw):
            let isBeingDragged = draggedFeature == raw && draggedFromFolderID == nil
            let showFolderPreview = isHovered && folderDropArmedTargetID == entry.id && draggedFeature != nil
            Button {
                guard !suppressNextFeatureTap else { suppressNextFeatureTap = false; return }
                guard draggedFeature == nil, draggedFolderID == nil else { return }
                openFeature(raw)
            } label: {
                VStack(spacing: 6) {
                    ZStack {
                        if showFolderPreview, let incoming = draggedFeature {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(.white.opacity(0.22))
                                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(Color(red: 0.96, green: 0.65, blue: 0.14).opacity(0.9), lineWidth: 1.5))
                                .frame(width: featureTileSide, height: featureTileSide)
                            HStack(spacing: 2) {
                                featureIcon(raw, side: 23).frame(width: 23, height: 23)
                                featureIcon(incoming, side: 23).frame(width: 23, height: 23)
                            }
                            .transition(.scale(scale: 0.85).combined(with: .opacity))
                        } else {
                            featureIcon(raw, side: featureTileSide)
                                .scaleEffect(isBeingDragged ? 0.88 : 1)
                                .opacity(isBeingDragged ? 0.2 : 1)
                        }
                    }
                    .frame(width: featureTileSide, height: featureTileSide)
                    .scaleEffect(showFolderPreview ? 1.08 : 1)
                    if AppSettings.shared.showFeatureLabels {
                        Text(showFolderPreview ? "New Folder" : featureTitle(for: raw))
                            .font(DesignTokens.Fonts.appLabel)
                            .foregroundStyle(DesignTokens.Palette.textPrimary.opacity(isBeingDragged ? 0.3 : 0.94))
                            .lineLimit(2)
                            .multilineTextAlignment(.center)
                            .truncationMode(.tail)
                            .frame(width: DesignTokens.Size.appCellWidth - 6, height: DesignTokens.Size.appLabelHeight, alignment: .top)
                    }
                }
                .contentShape(Rectangle())
                .modifier(LaunchpadJiggle(isActive: isEditingMode))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(featureTitle(for: raw))
            .gesture(featureDragGesture(key: raw, fromFolder: nil))
            .contextMenu {
                if !isEditingMode {
                    Button("Open") { openFeature(raw) }
                    Button("Create Empty Folder") { createEmptyFolder() }

                    let otherFeatures = featureTargets.filter { $0.0 != raw }
                    if !otherFeatures.isEmpty {
                        Menu("Create Folder With") {
                            ForEach(otherFeatures, id: \.0) { key, title in
                                Button(title) { createFolder(with: raw, and: key) }
                            }
                        }
                    }

                    if !folderTargets.isEmpty {
                        Menu("Add to Folder") {
                            ForEach(folderTargets, id: \.0) { id, name in
                                Button(name) { addFeatureToFolder(raw, folderID: id) }
                            }
                        }
                    }
                }
            }
            .animation(reduceMotion ? nil : Motion.folder, value: showFolderPreview)
            .animation(reduceMotion ? nil : Motion.folder, value: isBeingDragged)
        case .folder(let id, let name, let items):
            Button {
                guard !suppressNextFeatureTap else {
                    suppressNextFeatureTap = false
                    return
                }
                guard draggedFeature == nil, draggedFolderID == nil else { return }
                openFolder(id)
            } label: {
                VStack(spacing: 3) {
                    ZStack {
                        let folderShape = RoundedRectangle(cornerRadius: 14, style: .continuous)
                        ZStack {
                            folderShape.fill(.white.opacity(isHovered ? 0.18 : 0.08))
                            if #available(macOS 26.0, *) {
                                folderShape.fill(.clear).glassEffect(.regular, in: folderShape)
                            } else {
                                folderShape.fill(.ultraThinMaterial)
                            }
                            folderShape.strokeBorder(isHovered ? Color(red: 0.96, green: 0.65, blue: 0.14).opacity(0.9) : .white.opacity(0.18),
                                                    lineWidth: isHovered ? 1.4 : 0.6)
                        }
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: isHovered ? 3 : 2),
                                            GridItem(.flexible(), spacing: isHovered ? 3 : 2)],
                                  spacing: isHovered ? 3 : 2) {
                            if items.isEmpty {
                                Image(systemName: "plus")
                                    .font(.system(size: 15, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.72))
                                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                            } else {
                                ForEach(items.prefix(4), id: \.self) { raw in
                                    featureIcon(raw, side: 22).frame(width: 22, height: 22)
                                }
                            }
                        }
                        .padding(4)
                    }
                    .frame(width: featureTileSide, height: featureTileSide)
                    .matchedGeometryEffect(id: "folder-bg-\(id.uuidString)", in: folderNamespace, isSource: openFolderID != id)
                    .scaleEffect(isHovered ? 1.12 : 1.0)

                    Text(name)
                        .font(DesignTokens.Fonts.appLabel)
                        .foregroundStyle(DesignTokens.Palette.textPrimary)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                        .truncationMode(.tail)
                        .frame(width: DesignTokens.Size.appCellWidth - 6, height: DesignTokens.Size.appLabelHeight, alignment: .top)
                }
                .contentShape(Rectangle())
                .modifier(LaunchpadJiggle(isActive: isEditingMode && openFolderID == nil))
            }
            .buttonStyle(.plain)
            .contextMenu {
                Button("Open") { openFolder(id) }
                Button("Rename") {
                    startRename(id: id, currentName: name)
                }
            }
            .gesture(folderDragGesture(id: id))
            .opacity(draggedFolderID == id ? 0.2 : 1)
            .animation(reduceMotion ? nil : Motion.folder, value: isHovered)
        }
    }

    @ViewBuilder
    private func featureIcon(_ key: String, side: CGFloat) -> some View {
        if let page = NotchSection(rawValue: key) {
            FeatureIcon(page: page, side: side)
        } else if let item = extensionItem(for: key),
                  let image = ExtensionManager.shared.iconImage(for: item) {
            Image(nsImage: image)
                .resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                .frame(width: side, height: side)
                .clipShape(RoundedRectangle(cornerRadius: max(5, side * 0.16), style: .continuous))
        } else {
            Image(systemName: "puzzlepiece.extension.fill")
                .resizable().aspectRatio(contentMode: .fit)
                .frame(width: side, height: side)
                .foregroundStyle(.white)
        }
    }

    private func openFeature(_ key: String) {
        withAnimation(reduceMotion ? nil : Motion.open) {
            if let page = NotchSection(rawValue: key) {
                model.featureExtensionID = nil
                model.featureSelection = page
            } else if let id = extensionID(for: key), extensionItem(for: key) != nil {
                model.featureSelection = nil
                model.isExtensionCatalogOpen = false
                model.featureExtensionFromCatalog = false
                if let item = extensionItem(for: key) {
                    model.featureExtensionContentHeight = item.hasSettingsPane ? Metrics.featureSectionHeight : Metrics.sectionHeight
                }
                model.featureExtensionID = id
            }
        }
    }

    private func liveFolderPreview(name: String, items: [String]) -> some View {
        VStack(spacing: 4) {
            LazyVGrid(columns: [GridItem(.fixed(24), spacing: 2), GridItem(.fixed(24), spacing: 2)], spacing: 2) {
                ForEach(items.prefix(4), id: \.self) { key in featureIcon(key, side: 24) }
            }
            .padding(8)
            Text(name).font(.system(size: 10, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
        }
        .frame(width: 82, height: 82)
        .background {
            let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
            ZStack {
                shape.fill(.black.opacity(0.24))
                if #available(macOS 26.0, *) { shape.fill(.clear).glassEffect(.regular, in: shape) }
                else { shape.fill(.ultraThinMaterial) }
                shape.strokeBorder(.white.opacity(0.28), lineWidth: 0.8)
            }
        }
        .scaleEffect(1.08)
        .shadow(color: .black.opacity(0.4), radius: 14, y: 8)
    }

    @ViewBuilder
    private func folderOverlay(id: UUID, name: String, items: [String]) -> some View {
        ZStack {
            Color.black.opacity(isDraggingOutsideFolder ? 0.16 : 0.36)
                .contentShape(Rectangle())
                .onTapGesture {
                    closeFolder()
                }

            VStack(spacing: 10) {
                if renamingFolderID == id {
                    TextField("Folder Name", text: $renameText)
                        .textFieldStyle(.plain)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 4)
                        .background(Capsule().fill(.white.opacity(0.16)))
                        .frame(width: 170)
                        .focused($isRenameFocused)
                        .onSubmit { commitRename(id: id) }
                        .onExitCommand { cancelRename() }
                } else {
                    Text(name)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.96))
                        .onTapGesture(count: 2) {
                            startRename(id: id, currentName: name)
                        }
                        .contextMenu {
                            Button("Rename") {
                                startRename(id: id, currentName: name)
                            }
                        }
                }

                // Melting liquid glass folder surface with the shared two-row app grid.
                let folderShape = RoundedRectangle(cornerRadius: 30, style: .continuous)
                let cols = max(1, (items.count + 1) / 2)
                let rowsCount = DesignTokens.Size.appRows
                let gridWidth = CGFloat(cols) * DesignTokens.Size.appCellWidth
                    + CGFloat(max(0, cols - 1)) * DesignTokens.Size.appColumnGap
                let gridHeight = CGFloat(rowsCount) * DesignTokens.Size.appRowHeight
                    + CGFloat(max(0, rowsCount - 1)) * DesignTokens.Size.appRowGap
                let surfaceWidth = items.isEmpty ? 190
                    : min(gridWidth + 20, model.openContentWidth - 2 * Metrics.padding - 16)
                Group {
                    if items.isEmpty {
                        VStack(spacing: 3) {
                            Image(systemName: "square.grid.2x2")
                                .font(.system(size: 18, weight: .medium))
                            Text("Add features from the menu below")
                                .font(.system(size: 10))
                        }
                        .foregroundStyle(.white.opacity(0.72))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    } else {
                        AppGridView(ids: items, regionID: "apps-folder-grid") { raw in
                            let isBeingDragged = draggedFeature == raw && draggedFromFolderID == id
                            Button {
                                guard !suppressNextFeatureTap else { suppressNextFeatureTap = false; return }
                                guard draggedFeature == nil else { return }
                                closeFolder()
                                openFeature(raw)
                            } label: {
                                VStack(spacing: 6) {
                                    featureIcon(raw, side: featureTileSide)
                                        .opacity(isBeingDragged ? 0.25 : 1.0)
                                    Text(featureTitle(for: raw))
                                        .font(DesignTokens.Fonts.appLabel)
                                        .foregroundStyle(DesignTokens.Palette.textPrimary.opacity(isBeingDragged ? 0.3 : 0.94))
                                        .lineLimit(2)
                                        .multilineTextAlignment(.center)
                                        .truncationMode(.tail)
                                        .frame(width: DesignTokens.Size.appCellWidth - 6, height: DesignTokens.Size.appLabelHeight, alignment: .top)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .gesture(featureDragGesture(key: raw, fromFolder: id))
                            .background {
                                GeometryReader { geo in
                                    Color.clear.preference(
                                        key: LaunchpadFrameKey.self,
                                        value: [folderFeatureFrameID(folderID: id, key: raw): geo.frame(in: .named("launchpad"))]
                                    )
                                }
                            }
                            .modifier(LaunchpadJiggle(isActive: isEditingMode && openFolderID == id))
                            .contextMenu {
                                Button("Open") { openFeature(raw) }
                                Button("Remove from Folder") { extractFeatureToGrid(raw, fromFolder: id) }
                            }
                        }
                    }
                }
                .frame(width: surfaceWidth, height: items.isEmpty ? 96 : min(gridHeight + 12, 210))
                .background {
                    ZStack {
                        folderShape.fill(
                            LinearGradient(
                                colors: [.black.opacity(0.24), .black.opacity(0.12)],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        )
                        if #available(macOS 26.0, *) {
                            folderShape.fill(.clear)
                                .glassEffect(.regular, in: folderShape)
                        } else {
                            folderShape.fill(.ultraThinMaterial)
                        }
                        folderShape.strokeBorder(.white.opacity(0.18), lineWidth: 0.7)
                    }
                    .matchedGeometryEffect(id: "folder-bg-\(id.uuidString)", in: folderNamespace, isSource: openFolderID == id)
                }
                .clipShape(folderShape)
                .shadow(color: .black.opacity(0.45), radius: 18, y: 8)
                .scaleEffect(isDraggingOutsideFolder ? 0.94 : 1.0)
                .opacity(isDraggingOutsideFolder ? 0.72 : 1.0)
                .background(
                    GeometryReader { geo in
                        Color.clear
                            .onAppear { folderContainerFrame = geo.frame(in: .named("launchpad")) }
                            .onChange(of: geo.frame(in: .named("launchpad"))) { _, f in folderContainerFrame = f }
                    }
                )

                Menu("Add Features") {
                    let available = entries.flatMap(Self.featureKeys(in:)).filter { !items.contains($0) }
                    if available.isEmpty {
                        Button("All features are in this folder") {}.disabled(true)
                    } else {
                        ForEach(available, id: \.self) { key in
                            Button(featureTitle(for: key)) { addFeatureToFolder(key, folderID: id) }
                        }
                    }
                }
                .font(.system(size: 10, weight: .medium))
                .buttonStyle(.plain)
                .foregroundStyle(.white.opacity(0.85))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func liveDragPreview(for key: String) -> some View {
        VStack(spacing: 4) {
            featureIcon(key, side: featureTileSide)
                .scaleEffect(1.1)
                .shadow(color: .black.opacity(0.45), radius: 10, y: 6)
            Text(featureTitle(for: key))
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white)
                .lineLimit(1)
        }
        .frame(width: 80, height: 82)
        .background {
            let previewShape = RoundedRectangle(cornerRadius: 18, style: .continuous)
            ZStack {
                previewShape.fill(.black.opacity(0.24))
                if #available(macOS 26.0, *) {
                    previewShape.fill(.clear).glassEffect(.regular, in: previewShape)
                } else {
                    previewShape.fill(.ultraThinMaterial)
                }
                previewShape.strokeBorder(.white.opacity(0.28), lineWidth: 0.8)
            }
        }
        .shadow(color: .black.opacity(0.32), radius: 14, y: 8)
        .allowsHitTesting(false)
    }

    private func featureDragGesture(key: String, fromFolder folderID: UUID?) -> some Gesture {
        LongPressGesture(minimumDuration: 0.18, maximumDistance: 8)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named("launchpad")))
            .onChanged { value in
                switch value {
                case .first(true):
                    isEditingMode = true
                case .second(true, let drag?):
                    updateFeatureDrag(key: key, fromFolder: folderID, at: drag.location)
                default:
                    break
                }
            }
            .onEnded { value in
                guard case .second(true, let drag?) = value, draggedFeature == key else { return }
                finishFeatureDrag(key: key, fromFolder: folderID, at: drag.location)
            }
    }

    private func updateFeatureDrag(key: String, fromFolder folderID: UUID?, at location: CGPoint) {
        if draggedFeature == nil {
            draggedFeature = key
            draggedFromFolderID = folderID
            isEditingMode = true
        }
        dragLocation = location
        if let folderID {
            isDraggingOutsideFolder = !folderContainerFrame.insetBy(dx: -10, dy: -10).contains(location)
            hoveredTargetID = isDraggingOutsideFolder
                ? hitTarget(at: location, excluding: "folder-\(folderID.uuidString)")
                : nil
        } else {
            hoveredTargetID = hitTarget(at: location, excluding: "feature-\(key)")
            let targetIsFeature = hoveredTargetID.flatMap { id in
                entries.first(where: { $0.id == id }).map(isFeatureEntry)
            } ?? false
            if targetIsFeature && folderDropArmedTargetID == nil {
                dragPreviewEntries = nil
            } else if !targetIsFeature {
                var preview = entries
                if let source = preview.firstIndex(where: { $0.id == "feature-\(key)" }) {
                    let item = preview.remove(at: source)
                    let destination = min(max(insertionIndex(at: location, excluding: "feature-\(key)"), 0), preview.count)
                    preview.insert(item, at: destination)
                    dragPreviewEntries = preview
                }
            }
        }
        updateFolderHoverArm(targetID: hoveredTargetID)
    }

    private func finishFeatureDrag(key: String, fromFolder folderID: UUID?, at location: CGPoint) {
        defer {
            folderHoverWork?.cancel()
            folderHoverWork = nil
            stopEdgeAutoScroll()
            withAnimation(reduceMotion ? nil : Motion.folder) {
                draggedFeature = nil
                draggedFromFolderID = nil
                hoveredTargetID = nil
                folderDropArmedTargetID = nil
                isDraggingOutsideFolder = false
                dragPreviewEntries = nil
            }
            suppressNextFeatureTap = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                suppressNextFeatureTap = false
            }
        }
        if let folderID {
            if !folderContainerFrame.insetBy(dx: -10, dy: -10).contains(location) {
                moveFeature(key, fromFolder: folderID, dropAt: location,
                            armedTargetID: folderDropArmedTargetID)
            } else {
                reorderInFolder(key, folderID: folderID, dropAt: location)
            }
        } else {
            moveFeature(key, fromFolder: nil, dropAt: location,
                        armedTargetID: folderDropArmedTargetID)
        }
    }

    private func folderDragGesture(id: UUID) -> some Gesture {
        LongPressGesture(minimumDuration: 0.18, maximumDistance: 8)
            .sequenced(before: DragGesture(minimumDistance: 0, coordinateSpace: .named("launchpad")))
            .onChanged { value in
                guard case .second(true, let drag?) = value else { return }
                if draggedFolderID == nil {
                    draggedFolderID = id
                    isEditingMode = true
                }
                dragLocation = drag.location
                hoveredTargetID = hitTarget(at: drag.location, excluding: "folder-\(id.uuidString)")
                if hoveredTargetID == nil {
                    var preview = entries
                    if let source = preview.firstIndex(where: { $0.id == "folder-\(id.uuidString)" }) {
                        let folder = preview.remove(at: source)
                        let destination = min(max(insertionIndex(at: drag.location, excluding: folder.id), 0), preview.count)
                        preview.insert(folder, at: destination)
                        dragPreviewEntries = preview
                    }
                } else {
                    dragPreviewEntries = nil
                }
            }
            .onEnded { value in
                guard case .second(true, let drag?) = value, draggedFolderID == id else { return }
                defer {
                    stopEdgeAutoScroll()
                    withAnimation(reduceMotion ? nil : Motion.folder) {
                        draggedFolderID = nil
                        hoveredTargetID = nil
                        dragPreviewEntries = nil
                    }
                    suppressNextFeatureTap = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { suppressNextFeatureTap = false }
                }
                guard let target = hitTarget(at: drag.location, excluding: "folder-\(id.uuidString)") else {
                    moveEntry(id: "folder-\(id.uuidString)",
                              to: insertionIndex(at: drag.location, excluding: "folder-\(id.uuidString)"))
                    return
                }
                mergeOrReorderFolder(id, onto: target, at: drag.location)
            }
    }

    private func updateFolderHoverArm(targetID: String?) {
        guard targetID != folderDropArmedTargetID else { return }
        folderHoverWork?.cancel()
        folderHoverWork = nil
        folderDropArmedTargetID = nil
        guard let targetID,
              entries.contains(where: { $0.id == targetID && isFeatureEntry($0) }) else { return }
        let work = DispatchWorkItem {
            guard hoveredTargetID == targetID, draggedFeature != nil else { return }
            withAnimation(reduceMotion ? nil : Motion.folder) { folderDropArmedTargetID = targetID }
        }
        folderHoverWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55, execute: work)
    }

    private func isFeatureEntry(_ entry: LaunchpadEntry) -> Bool {
        if case .feature = entry { return true }
        return false
    }

    private func hitTarget(at point: CGPoint, excluding sourceID: String) -> String? {
        for (id, frame) in gridFrames where id != sourceID {
            if frame.insetBy(dx: -4, dy: -4).contains(point) {
                return id
            }
        }
        return nil
    }

    private func folderFeatureFrameID(folderID: UUID, key: String) -> String {
        "folder-feature-\(folderID.uuidString)-\(key)"
    }

    private func updateEdgeAutoScroll(at point: CGPoint) {
        guard draggedFeature != nil || draggedFolderID != nil else {
            stopEdgeAutoScroll()
            return
        }
        let edgeInset: CGFloat = 28
        let direction = point.x < gridViewportFrame.minX + edgeInset ? -1
            : point.x > gridViewportFrame.maxX - edgeInset ? 1 : 0
        guard direction != edgeScrollDirection || (direction != 0 && edgeScrollWork == nil) else { return }
        stopEdgeAutoScroll()
        guard direction != 0 else { return }
        edgeScrollDirection = direction
        scheduleEdgeScroll(direction: direction, after: 0.36)
    }

    private func scheduleEdgeScroll(direction: Int, after delay: TimeInterval) {
        let work = DispatchWorkItem {
            guard edgeScrollDirection == direction,
                  draggedFeature != nil || draggedFolderID != nil else {
                stopEdgeAutoScroll()
                return
            }
            // Mouse-wheel bridge advances the shared apps grid one column per tick.
            // Right edge = next column; left edge = previous column.
            WheelScrollStore.shared.addWheel(regionID: "apps-grid", deltaY: 40,
                                             inverted: direction > 0, threshold: 1)
            scheduleEdgeScroll(direction: direction, after: 0.28)
        }
        edgeScrollWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func stopEdgeAutoScroll() {
        edgeScrollWork?.cancel()
        edgeScrollWork = nil
        edgeScrollDirection = 0
    }

    private func cancelCurrentDrag() {
        folderHoverWork?.cancel()
        folderHoverWork = nil
        stopEdgeAutoScroll()
        withAnimation(reduceMotion ? nil : Motion.folder) {
            draggedFeature = nil
            draggedFolderID = nil
            draggedFromFolderID = nil
            hoveredTargetID = nil
            folderDropArmedTargetID = nil
            isDraggingOutsideFolder = false
            dragPreviewEntries = nil
        }
    }

    private func openFolder(_ id: UUID) {
        guard openFolderID != id else { return }
        editingBeforeOpeningFolder = isEditingMode
        isEditingMode = false
        withAnimation(reduceMotion ? nil : Motion.folder) { openFolderID = id }
    }

    private func closeFolder() {
        guard openFolderID != nil else { return }
        withAnimation(reduceMotion ? nil : Motion.folder) {
            openFolderID = nil
            isEditingMode = editingBeforeOpeningFolder
            editingBeforeOpeningFolder = false
        }
    }

    private func startRename(id: UUID, currentName: String) {
        renameText = currentName
        renamingFolderID = id
        NotificationCenter.default.post(name: Notification.Name("Allie.SetPanelTyping"), object: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
            isRenameFocused = true
        }
    }

    private func commitRename(id: UUID) {
        let trimmed = renameText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            var list = entries
            if let idx = list.firstIndex(where: { $0.id == "folder-\(id.uuidString)" }),
               case .folder(_, _, let items) = list[idx] {
                list[idx] = .folder(id: id, name: trimmed, items: items)
                persistEntries(list)
            }
        }
        cancelRename()
    }

    private func cancelRename() {
        renamingFolderID = nil
        isRenameFocused = false
        NotificationCenter.default.post(name: Notification.Name("Allie.SetPanelTyping"), object: false)
    }

    private func reorderInFolder(_ key: String, folderID: UUID, dropAt point: CGPoint) {
        var list = entries
        guard let fIdx = list.firstIndex(where: { $0.id == "folder-\(folderID.uuidString)" }),
              case .folder(let id, let name, var items) = list[fIdx],
              let srcIdx = items.firstIndex(of: key), items.count > 1 else { return }
        let moved = items.remove(at: srcIdx)
        let visible = items.enumerated().compactMap { index, candidate -> (Int, CGRect)? in
            guard let frame = itemFrames[folderFeatureFrameID(folderID: folderID, key: candidate)] else { return nil }
            return (index, frame)
        }.sorted { $0.1.minX < $1.1.minX }
        let targetIdx: Int
        if let before = visible.first(where: { point.x < $0.1.midX }) {
            targetIdx = before.0
        } else if let last = visible.last {
            targetIdx = min(last.0 + 1, items.count)
        } else {
            targetIdx = min(srcIdx, items.count)
        }
        guard srcIdx != targetIdx else { return }
        items.insert(moved, at: targetIdx)
        list[fIdx] = .folder(id: id, name: name, items: items)
        persistEntries(list)
    }

    private func removeFeature(_ key: String, fromFolder folderID: UUID, in list: inout [LaunchpadEntry]) {
        guard let index = list.firstIndex(where: { $0.id == "folder-\(folderID.uuidString)" }),
              case .folder(let id, let name, var items) = list[index] else { return }
        items.removeAll { $0 == key }
        switch items.count {
        case 0:
            list.remove(at: index)
            closeFolder()
        case 1:
            list[index] = .feature(items[0])
            closeFolder()
        default:
            list[index] = .folder(id: id, name: name, items: items)
        }
    }

    private func extractFeatureToGrid(_ key: String, fromFolder folderID: UUID) {
        var list = entries
        removeFeature(key, fromFolder: folderID, in: &list)
        if !Self.featureKeys(in: list).contains(key) { list.append(.feature(key)) }
        persistEntries(list)
    }

    private func moveFeature(_ key: String, fromFolder folderID: UUID?, dropAt point: CGPoint,
                             armedTargetID: String?) {
        var list = entries
        let sourceID = folderID.map { "folder-\($0.uuidString)" } ?? "feature-\(key)"
        if let folderID {
            removeFeature(key, fromFolder: folderID, in: &list)
        } else if let sourceIndex = list.firstIndex(where: { $0.id == sourceID }) {
            list.remove(at: sourceIndex)
        }

        let targetID = hitTarget(at: point, excluding: sourceID)
        if let targetID, let targetIndex = list.firstIndex(where: { $0.id == targetID }) {
            switch list[targetIndex] {
            case .folder(let id, let name, var items):
                if !items.contains(key) { items.append(key) }
                list[targetIndex] = .folder(id: id, name: name, items: items)
            case .feature(let targetKey) where armedTargetID == targetID && targetKey != key:
                list[targetIndex] = .folder(id: UUID(), name: "Folder", items: [targetKey, key])
            case .feature:
                insertOrMoveFeature(key, in: &list, relativeTo: targetID, at: point, sourceID: sourceID)
            }
        } else {
            insertOrMoveFeature(key, in: &list, at: point, sourceID: sourceID)
        }
        closeFolder()
        persistEntries(list)
    }

    private func insertOrMoveFeature(_ key: String, in list: inout [LaunchpadEntry],
                                     relativeTo targetID: String? = nil, at point: CGPoint,
                                     sourceID: String) {
        guard !Self.featureKeys(in: list).contains(key) else { return }
        if let targetID, let targetIndex = list.firstIndex(where: { $0.id == targetID }) {
            let targetFrame = itemFrames[targetID] ?? .zero
            let before = point.y < targetFrame.midY || (abs(point.y - targetFrame.midY) < targetFrame.height * 0.25 && point.x < targetFrame.midX)
            list.insert(.feature(key), at: targetIndex + (before ? 0 : 1))
        } else {
            list.insert(.feature(key), at: min(max(insertionIndex(at: point, excluding: sourceID), 0), list.count))
        }
    }

    private func insertionIndex(at point: CGPoint, excluding sourceID: String? = nil) -> Int {
        let ordered = gridFrames
            .filter { $0.key != sourceID }
            .sorted { lhs, rhs in
                if abs(lhs.value.midY - rhs.value.midY) > max(lhs.value.height, rhs.value.height) * 0.45 {
                    return lhs.value.midY < rhs.value.midY
                }
                return lhs.value.midX < rhs.value.midX
            }
        return ordered.firstIndex { pair in
            point.y < pair.value.midY ||
            (abs(point.y - pair.value.midY) < pair.value.height * 0.4 && point.x < pair.value.midX)
        } ?? ordered.count
    }

    private func moveEntry(id: String, to destination: Int) {
        var list = entries
        guard let source = list.firstIndex(where: { $0.id == id }) else { return }
        let item = list.remove(at: source)
        let adjusted = destination > source ? destination - 1 : destination
        list.insert(item, at: min(max(adjusted, 0), list.count))
        persistEntries(list)
    }

    private func mergeOrReorderFolder(_ folderID: UUID, onto targetID: String, at point: CGPoint) {
        var list = entries
        let sourceID = "folder-\(folderID.uuidString)"
        guard let sourceIndex = list.firstIndex(where: { $0.id == sourceID }),
              let targetIndex = list.firstIndex(where: { $0.id == targetID }), sourceIndex != targetIndex else { return }
        guard case .folder(_, _, let sourceItems) = list[sourceIndex] else { return }
        if case .folder(let destinationID, let name, let destinationItems) = list[targetIndex] {
            var merged = destinationItems
            merged.append(contentsOf: sourceItems.filter { !merged.contains($0) })
            let low = min(sourceIndex, targetIndex)
            let high = max(sourceIndex, targetIndex)
            list.remove(at: high)
            list.remove(at: low)
            list.insert(.folder(id: destinationID, name: name, items: merged), at: low)
        } else {
            let item = list.remove(at: sourceIndex)
            guard let newTarget = list.firstIndex(where: { $0.id == targetID }) else { return }
            let targetFrame = itemFrames[targetID] ?? .zero
            let before = point.y < targetFrame.midY || (abs(point.y - targetFrame.midY) < targetFrame.height * 0.25 && point.x < targetFrame.midX)
            list.insert(item, at: newTarget + (before ? 0 : 1))
        }
        persistEntries(list)
    }

    private func addFeatureToFolder(_ key: String, folderID: UUID) {
        var list = entries
        guard let folderIndex = list.firstIndex(where: { $0.id == "folder-\(folderID.uuidString)" }),
              case .folder(let id, let name, var items) = list[folderIndex],
              !items.contains(key) else { return }
        if let sourceIndex = list.firstIndex(where: { $0.id == "feature-\(key)" }) { list.remove(at: sourceIndex) }
        items.append(key)
        guard let updatedIndex = list.firstIndex(where: { $0.id == "folder-\(folderID.uuidString)" }) else { return }
        list[updatedIndex] = .folder(id: id, name: name, items: items)
        persistEntries(list)
    }

    private func createFolder(with first: String, and second: String) {
        guard first != second else { return }
        var list = entries
        guard let firstIndex = list.firstIndex(where: { $0.id == "feature-\(first)" }),
              let secondIndex = list.firstIndex(where: { $0.id == "feature-\(second)" }) else { return }
        let folder = LaunchpadEntry.folder(id: UUID(), name: "Folder", items: [first, second])
        let destination = min(firstIndex, secondIndex)
        list.remove(at: max(firstIndex, secondIndex))
        list.remove(at: destination)
        list.insert(folder, at: destination)
        persistEntries(list)
    }

    private func createEmptyFolder() {
        var list = entries
        let id = UUID()
        list.append(.folder(id: id, name: "Folder", items: []))
        persistEntries(list)
        openFolder(id)
    }

    @ViewBuilder
    private func extensionDetailView(_ ext: LoadedExtension) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button {
                    returnFromExtension()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.8))
                }
                .buttonStyle(.plain)
                if let image = ExtensionManager.shared.iconImage(for: ext.manifest) {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 26, height: 26)
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                Text(ext.manifest.name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer()
            }
            if let widget = ext.droplet as? any ShelfWidgetProviding,
               let firstID = widget.widgetDescriptors.first?.id {
                let ctx = ShelfWidgetContext(
                    availableSize: CGSize(width: Metrics.openWidth - 2 * Metrics.padding, height: Metrics.sectionHeight - 30)
                )
                widget.makeWidgetView(firstID, context: ctx)
            } else if let pane = ext.droplet as? any SettingsPaneProviding {
                ScrollView {
                    pane.makeSettingsPane(context: SettingsPaneContext(presentation: .embedded))
                }
            } else {
                Text("\(ext.manifest.name) is active.")
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.7))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func extensionInstallView(_ item: StoreExtensionItem) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 9) {
                Button {
                    returnFromExtension()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.8))
                }
                .buttonStyle(.plain)
                if let image = ExtensionManager.shared.iconImage(for: item) {
                    Image(nsImage: image)
                        .resizable()
                        .interpolation(.high)
                        .frame(width: 26, height: 26)
                        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                Text(item.name)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                Spacer()
            }
            Spacer(minLength: 0)
            if ExtensionManager.shared.installingIDs.contains(item.id) {
                let progress = ExtensionManager.shared.downloadProgress[item.id]
                VStack(spacing: 8) {
                    if let progress {
                        ProgressView(value: progress).tint(.white)
                        Text("Installing from GitHub… \(Int(progress * 100))%")
                    } else {
                        ProgressView().controlSize(.regular).tint(.white)
                        Text("Preparing extension…")
                    }
                }
                .font(.footnote)
                .foregroundStyle(.white.opacity(0.75))
            } else {
                Text(item.summary)
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.76))
                    .multilineTextAlignment(.center)
                Button("Install Extension") {
                    Task { await ExtensionManager.shared.install(item) }
                }
                .buttonStyle(.borderedProminent)
                if let error = ExtensionManager.shared.lastError,
                   error.hasPrefix("Could not install \(item.name):") {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red.opacity(0.95))
                        .multilineTextAlignment(.center)
                        .lineLimit(3)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 8)
        .padding(.top, 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func returnFromExtension() {
        let returnToCatalog = model.featureExtensionFromCatalog
        withAnimation(Motion.close) {
            model.featureExtensionID = nil
            model.featureExtensionFromCatalog = false
            model.isExtensionCatalogOpen = returnToCatalog
        }
    }

    @ViewBuilder private func detail(_ page: NotchSection) -> some View {
        switch page {
        case .player: HomeShelfSection(model: model, media: media, outputs: outputs, timer: timer, calendar: calendar)
        case .calendar: CalendarSection(calendar: calendar)
        case .reminders: RemindersSection(model: model, reminders: RemindersMonitor.shared)
        case .weather: WeatherSection(weather: WeatherMonitor.shared)
        case .timer: TimerSection(model: model, timer: timer)
        case .system: SystemSection()
        case .clipboard: ClipboardFeatureView()
        case .scratchpad: ScratchpadFeatureView(model: model)
        case .shelf: ShelfSection(model: model, shelf: shelf)
        case .voiceMemos: VoiceMemoFeatureView(model: model)
        case .lyrics: LyricsFeatureView(media: media)
        case .features: EmptyView()
        }
    }
}

/// BentoKit feature glyphs use the app-tile treatment from the supplied icon kit.
private struct ExtensionsFeatureIcon: View {
    let side: CGFloat

    private static let icon: NSImage? = {
        guard let url = Bundle.main.url(forResource: "Extensions", withExtension: "webp", subdirectory: "FeatureIcons") else {
            return nil
        }
        return NSImage(contentsOf: url)
    }()

    var body: some View {
        Group {
            if let icon = Self.icon {
                Image(nsImage: icon)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fit)
            } else {
                Image(systemName: "puzzlepiece.extension.fill")
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .foregroundStyle(.white)
            }
        }
        .frame(width: side, height: side)
        .accessibilityHidden(true)
    }
}

struct FeatureIcon: View {
    let page: NotchSection
    var side: CGFloat = Metrics.featureTileSide

    private var fallbackSymbol: String {
        switch page {
        case .player: "house.fill"
        case .calendar: "calendar"
        case .reminders: "checkmark.circle.fill"
        case .weather: "cloud.sun.fill"
        case .timer: "timer"
        case .system: "slider.horizontal.3"
        case .clipboard: "clipboard"
        case .scratchpad: "note.text"
        case .shelf: "tray.full.fill"
        case .voiceMemos: "waveform"
        case .lyrics: "quote.bubble"
        case .features: "square.grid.2x2.fill"
        }
    }

    private static var iconCache: [NotchSection: NSImage] = [:]

    private var appIcon: NSImage {
        if let cached = Self.iconCache[page] {
            return cached
        }
        let mapping: [NotchSection: (String, String)] = [
            .player: ("Playing", "webp"),
            .lyrics: ("Lyrics", "webp"),
            .calendar: ("Calander", "webp"),
            .reminders: ("Reminder", "webp"),
            .weather: ("Weather", "webp"),
            .timer: ("Timer", "webp"),
            .system: ("SystemsStats", "webp"),
            .clipboard: ("Clipboard", "webp"),
            .scratchpad: ("Scratchpad", "webp"),
            .shelf: ("Shelf", "webp"),
            .voiceMemos: ("VoiceMemos", "icns"),
        ]
        if let (name, ext) = mapping[page],
           let url = Bundle.main.url(forResource: name, withExtension: ext, subdirectory: "FeatureIcons"),
           let icon = NSImage(contentsOf: url) {
            Self.iconCache[page] = icon
            return icon
        }

        let bundleID: String
        switch page {
        case .player: bundleID = "com.apple.Music"
        case .calendar: bundleID = "com.apple.iCal"
        case .reminders: bundleID = "com.apple.reminders"
        case .weather: bundleID = "com.apple.weather"
        case .timer: bundleID = "com.apple.clock"
        case .system: bundleID = "com.apple.systempreferences"
        case .clipboard, .scratchpad: bundleID = "com.apple.finder"
        case .shelf: bundleID = "com.apple.finder"
        case .voiceMemos: bundleID = "com.apple.VoiceMemos"
        case .lyrics: bundleID = "com.apple.Music"
        case .features:
            let img = NSWorkspace.shared.icon(for: .application)
            Self.iconCache[page] = img
            return img
        }
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            let img = NSWorkspace.shared.icon(forFile: url.path)
            Self.iconCache[page] = img
            return img
        }
        let fallback = NSImage(systemSymbolName: fallbackSymbol, accessibilityDescription: page.title)
            ?? NSWorkspace.shared.icon(for: .application)
        Self.iconCache[page] = fallback
        return fallback
    }

    var body: some View {
        Image(nsImage: appIcon)
            .resizable()
            .interpolation(.high)
            .aspectRatio(contentMode: .fit)
            .frame(width: side, height: side)
    }
}

/// Small dots for the pages; the current one stretches into a short capsule.
private struct PageDots: View {
    let pages: [NotchSection]
    let current: NotchSection
    let select: (NotchSection) -> Void

    var body: some View {
        HStack(spacing: 5) {
            ForEach(pages) { page in
                Capsule()
                    .fill(.white.opacity(page == current ? 0.9 : 0.3))
                    .frame(width: page == current ? 12 : 5, height: 5)
                    .contentShape(Rectangle().inset(by: -4))
                    .onTapGesture { select(page) }
            }
        }
        .animation(ReduceMotionObserver.shared.isReduced ? nil : Motion.open, value: current)
    }
}

/// Artwork, title and waveform; a scrubber with times; transport controls centered, with the output
/// picker at the trailing edge. Coordinates are within the content area (inside the padding).
struct PlayerSection: View {
    let model: IslandModel
    let media: MediaController
    let outputs: AudioOutputController

    private var width: CGFloat { model.openContentWidth - 2 * Metrics.padding }

    var body: some View {
        ZStack(alignment: .topLeading) {
            HStack(spacing: Metrics.artTextGap) {
                ArtworkView(image: media.artwork, key: media.artworkKey,
                            size: Metrics.art, radius: Metrics.innerRadius,
                            palette: media.artworkPalette,
                            isPlaying: media.hasMedia ? media.isPlaying : nil)
                    .onTapGesture { media.openSourceApp() }
                VStack(alignment: .leading, spacing: 1) {
                    Text(media.hasMedia ? media.title : "Not Playing")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                    Text(media.hasMedia ? media.artist : "Play something to see it here")
                        .font(.system(size: 14))
                        .foregroundStyle(.white.opacity(0.6))
                }
                .lineLimit(1)
                Spacer(minLength: 12)
            }
            .frame(width: width - Metrics.bars.totalWidth - 12, height: Metrics.art, alignment: .leading)

            LightweightNowPlayingEqualizerView(isPlaying: media.isPlaying, colors: media.equalizerColors,
                                               barHeight: Metrics.bars.height,
                                               barWidth: Metrics.bars.width)
                .frame(width: 6 * Metrics.bars.width + 5 * 1.8, height: Metrics.bars.height)
                .opacity(media.hasMedia ? 1 : 0)
                .position(x: width - (6 * Metrics.bars.width + 5 * 1.8) / 2, y: Metrics.art / 2)

            ProgressRow(model: model, media: media, isActive: isOverScrubber)
                .frame(width: width, height: 24)
                .position(x: width / 2, y: Metrics.scrubberCenterY)
                .disabled(!media.hasMedia)
                .opacity(media.hasMedia ? 1 : 0.35)
                .zIndex(2)

            controls
        }
        .frame(width: width, height: Metrics.sectionHeight, alignment: .topLeading)
    }

    private var isOverScrubber: Bool {
        guard media.hasMedia else { return false }
        if model.scrubFraction != nil { return true }
        guard let pointer = model.pointer else { return false }
        let y = pointer.y - model.geometry.contentTop
        return abs(y - Metrics.scrubberCenterY) <= 12
    }

    private var controls: some View {
        let y = Metrics.controlsCenterY
        let center = width / 2
        let transport = CGSize(width: 44, height: 36)
        return ZStack {
            NotchButton(model: model, symbol: "backward.fill", size: 22, color: .white,
                        center: CGPoint(x: center - Metrics.skipOffset, y: y), hit: transport,
                        enabled: media.hasMedia) {
                model.previousTaps += 1
                media.previous()
            }
            NotchButton(model: model, symbol: media.isPlaying ? "pause.fill" : "play.fill", size: 28, color: .white,
                        center: CGPoint(x: center, y: y), hit: transport, enabled: media.hasMedia) {
                media.togglePlayPause()
            }
            .contentTransition(.symbolEffect(.replace))
            NotchButton(model: model, symbol: "forward.fill", size: 22, color: .white,
                        center: CGPoint(x: center + Metrics.skipOffset, y: y), hit: transport,
                        enabled: media.hasMedia) {
                model.nextTaps += 1
                media.next()
            }
            NotchButton(model: model, symbol: outputs.current?.symbol ?? "airplayaudio",
                        center: CGPoint(x: width - Metrics.edgeButtonInset, y: y)) {
                model.isMenuOpen = true
                outputs.showMenu()
                model.isMenuOpen = false
            }
            .contentTransition(.symbolEffect(.replace))
            .help("Sound Output")
        }
        .frame(width: width, height: Metrics.sectionHeight)
    }
}

private struct ProgressRow: View {
    let model: IslandModel
    let media: MediaController
    let isActive: Bool
    @Environment(\.islandPageActive) private var isPageActive
    /// Keeps the committed position on screen for a moment while the source app reports its new
    /// elapsed time, so scrubbing never snaps back visually.
    @State private var heldFraction: Double?
    @State private var holdTask: Task<Void, Never>?

    var body: some View {
        Group {
            if isPageActive && media.isPlaying && model.scrubFraction == nil {
                TimelineView(.periodic(from: .now, by: 0.5)) { context in
                    progress(at: context.date)
                }
            } else {
                progress(at: .now)
            }
        }
        .onChange(of: media.trackKey) { _, _ in
            holdTask?.cancel()
            holdTask = nil
            heldFraction = nil
        }
        .onDisappear {
            holdTask?.cancel()
            holdTask = nil
        }
    }

    private func progress(at date: Date) -> some View {
        let duration = max(media.duration, 0)
        let elapsed = model.scrubFraction.map { $0 * duration }
            ?? heldFraction.map { $0 * duration }
            ?? media.elapsed(at: date)
        let fraction = duration > 0 ? elapsed / duration : 0

        return HStack(spacing: Metrics.timeGap) {
            Text(Self.format(elapsed))
                .frame(minWidth: 30, alignment: .leading)
            ScrubBar(fraction: fraction, scrubFraction: model.scrubFraction, isActive: isActive,
                     onScrub: { model.scrubFraction = $0 },
                     onCommit: { fraction in
                         model.scrubFraction = nil
                         media.seek(to: fraction * duration)
                         hold(fraction)
                     })
            Text("-" + Self.format(max(duration - elapsed, 0)))
                .frame(minWidth: 34, alignment: .trailing)
        }
        .font(.system(size: 11, weight: .medium).monospacedDigit())
        .foregroundStyle(.white.opacity(isActive ? 0.9 : 0.5))
        .animation(.smooth(duration: 0.2), value: isActive)
    }

    private func hold(_ fraction: Double) {
        heldFraction = fraction
        holdTask?.cancel()
        holdTask = Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run {
                if let held = heldFraction, abs(held - fraction) < 0.0001 { heldFraction = nil }
            }
        }
    }

    static func format(_ seconds: Double) -> String {
        let total = Int(seconds.rounded(.down))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

private struct LaunchpadFrameKey: PreferenceKey {
    static let defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { $1 })
    }
}

/// Edit mode is shown by the edit controls, not by shaking icons: calm motion only.
private struct LaunchpadJiggle: ViewModifier {
    let isActive: Bool
    @Environment(\.accessibilityReduceMotion) private var environmentReduceMotion

    func body(content: Content) -> some View {
        let reduced = environmentReduceMotion || ReduceMotionObserver.shared.isReduced
        content
            .scaleEffect(isActive && !reduced ? 0.98 : 1)
            .animation(reduced ? nil : Motion.cushion, value: isActive)
    }
}
