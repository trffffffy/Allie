import AppKit
import ApplicationServices
import AVFoundation
import EventKit
import SwiftUI

// MARK: - Design

/// Warm off-white, ink-and-blue look for the first-run tour. Kept separate from the dark island
/// tokens on purpose: onboarding is a calm paper-like window, not part of the notch surface.
private enum OnboardingDesign {
    static let canvas = Color(red: 0.980, green: 0.976, blue: 0.965)
    static let surface = Color(red: 0.996, green: 0.992, blue: 0.984)
    static let hairline = Color(red: 0.902, green: 0.890, blue: 0.871)
    static let cardBorder = Color(red: 0.878, green: 0.863, blue: 0.839)
    static let ink = Color(red: 0.098, green: 0.094, blue: 0.090)
    static let bodyText = Color(red: 0.412, green: 0.400, blue: 0.376)
    static let muted = Color(red: 0.560, green: 0.545, blue: 0.518)
    static let blue = Color(red: 0.180, green: 0.412, blue: 0.996)
    static let green = Color(red: 0.106, green: 0.600, blue: 0.333)
    static let closeRed = Color(red: 0.996, green: 0.373, blue: 0.329)
    static let dotIdle = Color(red: 0.843, green: 0.831, blue: 0.812)
    static let primaryButton = Color(red: 0.090, green: 0.086, blue: 0.082)

    static let windowSize = CGSize(width: 980, height: 680)
    static let cornerRadius: CGFloat = 26
    static let cardWidth: CGFloat = 440
    static let cardHeight: CGFloat = 468
    static let mockWidth: CGFloat = 390
    static let mediaCardWidth: CGFloat = 484
    static let mediaCardHeight: CGFloat = 318
    static let mediaWidth: CGFloat = 460
    static let mediaHeight: CGFloat = 287.5

    static let displayTitle = Font.system(size: 37, weight: .semibold)
    static let detailTitle = Font.system(size: 25, weight: .semibold)
    static let lead = Font.system(size: 16.5, weight: .regular)
    static let cardTitle = Font.system(size: 17.5, weight: .semibold)
    static let cardDetail = Font.system(size: 14, weight: .regular)
    static let paragraph = Font.system(size: 15, weight: .regular)
    static let bullet = Font.system(size: 14.5, weight: .medium)
    static let button = Font.system(size: 15.5, weight: .medium)
    static let hint = Font.system(size: 12.5, weight: .regular)
}

/// Colors for the dark island mockups shown inside the light tour cards.
private enum Mock {
    static let island = Color(red: 0.043, green: 0.043, blue: 0.047)
    static let islandBorder = Color.white.opacity(0.09)
    static let tile = Color(red: 0.105, green: 0.105, blue: 0.116)
    static let tileBorder = Color.white.opacity(0.07)
    static let text = Color.white.opacity(0.94)
    static let secondary = Color.white.opacity(0.56)
    static let tertiary = Color.white.opacity(0.36)
    static let orange = Color(red: 1.0, green: 0.58, blue: 0.16)
    static let blue = Color(red: 0.16, green: 0.42, blue: 0.96)
    static let green = Color(red: 0.24, green: 0.82, blue: 0.55)
}

// MARK: - Pages

private struct OverviewCardModel {
    let glyph: OnboardingGlyphKind
    let title: String
    let detail: String
}

private enum DetailMedia {
    case gif(String)
    case appsWallpaper
}

private struct TourPage {
    enum Layout {
        case overview(title: String, underline: CGFloat, subtitle: String, cards: [OverviewCardModel])
        case detail(glyph: OnboardingGlyphKind, title: String, subtitle: String, description: String,
                    bullets: [String], media: DetailMedia)
        case permissions
    }
    let layout: Layout
}

private let tourPages: [TourPage] = [
    TourPage(layout: .overview(
        title: "Meet Allie",
        underline: 132,
        subtitle: "Your Mac’s notch, alive with the things you actually use.",
        cards: [
            OverviewCardModel(glyph: .home, title: "Home widgets",
                              detail: "Music, weather, timer and more — resizable to fit."),
            OverviewCardModel(glyph: .shelf, title: "Smart Shelf",
                              detail: "Drag files to the notch and keep them close."),
            OverviewCardModel(glyph: .apps, title: "Apps & tools",
                              detail: "Apps, extensions, clipboard and quick notes."),
        ])),
    TourPage(layout: .detail(
        glyph: .home,
        title: "Home, made yours",
        subtitle: "Live widgets that fit your flow",
        description: "Keep the things you check most right in the notch. Resize widgets, rearrange them, and add folders or app shortcuts that stay in sync with the island.",
        bullets: [
            "Up to 7 columns, resizable in edit mode",
            "Music, Weather, Timer, Calendar & System",
            "Folder and App widgets",
            "A calm grid that hugs its content",
        ],
        media: .gif("widget-shelf"))),
    TourPage(layout: .detail(
        glyph: .shelf,
        title: "Grab it. Keep it.",
        subtitle: "Shelf & Smart Clipboard",
        description: "Drag files onto the notch to tuck them away for later, or copy something and let Allie keep it within reach. Everything stays one swipe from home.",
        bullets: [
            "Drop files on the notch to store them",
            "ZIP, AirDrop or delete in a click",
            "Clipboard history, saved automatically",
            "Pinned snippets for quick pasting",
        ],
        media: .gif("shelf"))),
    TourPage(layout: .detail(
        glyph: .apps,
        title: "One swipe away",
        subtitle: "Apps, extensions & gestures",
        description: "Your pages live in the floating dock. Hover or click the notch to open, then swipe with two fingers — or click a tab — to move between them.",
        bullets: [
            "Two-finger swipe switches pages",
            "Apps and extensions in a tidy 2-row grid",
            "Folder contents open inside the island",
            "Mouse wheel scrolls grids sideways",
        ],
        media: .appsWallpaper)),
    TourPage(layout: .permissions),
    TourPage(layout: .overview(
        title: "You’re all set",
        underline: 168,
        subtitle: "Allie is waiting at the top of your screen. A few quick tips to get going.",
        cards: [
            OverviewCardModel(glyph: .pointer, title: "Hover or click",
                              detail: "Glide over the notch to open Allie, then pick a tab."),
            OverviewCardModel(glyph: .drag, title: "Drag & drop",
                              detail: "Drop files onto the notch to stash them on the Shelf."),
            OverviewCardModel(glyph: .settings, title: "Make it yours",
                              detail: "Right-click the parasol in your menu bar to open Settings."),
        ])),
]

// MARK: - Flow

struct OnboardingFlow: View {
    let onClose: () -> Void
    @State private var step: Int
    @State private var direction = 1
    @State private var hoveringClose = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let pageCount = tourPages.count

    init(initialStep: Int = 0, onClose: @escaping () -> Void) {
        self.onClose = onClose
        _step = State(initialValue: min(max(initialStep, 0), tourPages.count - 1))
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: OnboardingDesign.cornerRadius, style: .continuous)
                .fill(OnboardingDesign.canvas)

            VStack(spacing: 0) {
                ZStack {
                    pageContent
                        .id(step)
                        .transition(.asymmetric(
                            insertion: .opacity.combined(with: .offset(x: reduceMotion ? 0 : CGFloat(direction) * 14)),
                            removal: .opacity))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.top, 40)
                .padding(.horizontal, 56)
                .padding(.bottom, 2)
                .clipped()

                bottomBar
            }
            .clipShape(RoundedRectangle(cornerRadius: OnboardingDesign.cornerRadius, style: .continuous))
        }
        .frame(width: OnboardingDesign.windowSize.width, height: OnboardingDesign.windowSize.height)
        .overlay {
            RoundedRectangle(cornerRadius: OnboardingDesign.cornerRadius, style: .continuous)
                .strokeBorder(OnboardingDesign.hairline, lineWidth: 1)
        }
        .overlay(alignment: .topLeading) { closeButton }
        .background(keyboardShortcuts)
        .environment(\.colorScheme, .light)
    }

    @ViewBuilder private var pageContent: some View {
        switch tourPages[step].layout {
        case let .overview(title, underline, subtitle, cards):
            OverviewPage(title: title, underlineWidth: underline, subtitle: subtitle, cards: cards)
        case let .detail(glyph, title, subtitle, description, bullets, media):
            DetailPage(glyph: glyph, title: title, subtitle: subtitle, description: description,
                       bullets: bullets, media: media)
        case .permissions:
            PermissionsPage(onSkip: advance)
        }
    }

    private var closeButton: some View {
        Button(action: onClose) {
            ZStack {
                Circle().fill(OnboardingDesign.closeRed)
                Image(systemName: "xmark")
                    .font(.system(size: 7.5, weight: .bold))
                    .foregroundStyle(Color.black.opacity(0.42))
                    .opacity(hoveringClose ? 1 : 0)
            }
            .frame(width: 16, height: 16)
            .frame(width: 32, height: 32)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hoveringClose = $0 }
        .padding(.leading, 16)
        .padding(.top, 16)
        .accessibilityLabel("Close tour")
    }

    private var bottomBar: some View {
        VStack(spacing: 13) {
            ZStack {
                HStack {
                    if step > 0 {
                        BackButton(action: goBack)
                    }
                    Spacer()
                    ContinueButton(title: step == pageCount - 1 ? "Finish" : "Continue",
                                   icon: step == pageCount - 1 ? "checkmark" : "arrow.right",
                                   action: advance)
                }
                ProgressDots(count: pageCount, current: step)
            }
            HStack(spacing: 18) {
                Text(step == pageCount - 1 ? "Press Enter ↵ to finish" : "Press Enter ↵ or use ← → arrow keys")
                    .foregroundStyle(OnboardingDesign.muted)
                if step < pageCount - 1 {
                    SkipButton(action: skip)
                }
            }
            .font(OnboardingDesign.hint)
        }
        .padding(.horizontal, 46)
        .padding(.bottom, 22)
    }

    /// Invisible key equivalents so Return advances, arrows move, and Esc skips/dismisses.
    private var keyboardShortcuts: some View {
        Group {
            Button("") { goBack() }
                .keyboardShortcut(.leftArrow, modifiers: [])
            Button("") { advance() }
                .keyboardShortcut(.rightArrow, modifiers: [])
            Button("") { skip() }
                .keyboardShortcut(.escape, modifiers: [])
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }

    private func advance() {
        if step == pageCount - 1 {
            finish()
        } else {
            direction = 1
            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.24)) { step += 1 }
        }
    }

    private func goBack() {
        guard step > 0 else { return }
        direction = -1
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.24)) { step -= 1 }
    }

    private func skip() { finish() }
    private func finish() { onClose() }
}

// MARK: - Overview layout

private struct OverviewPage: View {
    let title: String
    let underlineWidth: CGFloat
    let subtitle: String
    let cards: [OverviewCardModel]

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            Text(title)
                .font(OnboardingDesign.displayTitle)
                .foregroundStyle(OnboardingDesign.ink)
                .multilineTextAlignment(.center)
            HandDrawnUnderline()
                .stroke(OnboardingDesign.blue, style: StrokeStyle(lineWidth: 4.5, lineCap: .round, lineJoin: .round))
                .frame(width: underlineWidth, height: 10)
                .padding(.top, 7)
            Text(subtitle)
                .font(OnboardingDesign.lead)
                .foregroundStyle(OnboardingDesign.bodyText)
                .multilineTextAlignment(.center)
                .lineSpacing(4)
                .frame(maxWidth: 520)
                .padding(.top, 17)
            HStack(alignment: .top, spacing: 22) {
                ForEach(cards, id: \.title) { card in
                    OverviewCard(model: card)
                }
            }
            .padding(.top, 40)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.bottom, 6)
    }
}

private struct OverviewCard: View {
    let model: OverviewCardModel

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            OnboardingGlyph(kind: model.glyph, side: 46)
            Text(model.title)
                .font(OnboardingDesign.cardTitle)
                .foregroundStyle(OnboardingDesign.ink)
                .padding(.top, 20)
            Text(model.detail)
                .font(OnboardingDesign.cardDetail)
                .foregroundStyle(OnboardingDesign.bodyText)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 20)
                .padding(.top, 9)
            Spacer(minLength: 0)
        }
        .frame(width: 248, height: 214)
        .background(OnboardingDesign.surface, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(OnboardingDesign.cardBorder, lineWidth: 1.5)
        }
    }
}

// MARK: - Detail layout

private struct DetailPage: View {
    let glyph: OnboardingGlyphKind
    let title: String
    let subtitle: String
    let description: String
    let bullets: [String]
    let media: DetailMedia
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(alignment: .center, spacing: 36) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 14) {
                    OnboardingGlyph(kind: glyph, side: 44)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(title)
                            .font(OnboardingDesign.detailTitle)
                            .foregroundStyle(OnboardingDesign.ink)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(subtitle)
                            .font(.system(size: 13.5, weight: .regular))
                            .foregroundStyle(OnboardingDesign.bodyText)
                    }
                }
                Text(description)
                    .font(OnboardingDesign.paragraph)
                    .foregroundStyle(OnboardingDesign.bodyText)
                    .lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 22)
                VStack(alignment: .leading, spacing: 13) {
                    ForEach(bullets, id: \.self) { bullet in
                        HStack(alignment: .firstTextBaseline, spacing: 11) {
                            Image(systemName: "checkmark")
                                .font(.system(size: 12.5, weight: .bold))
                                .foregroundStyle(OnboardingDesign.blue)
                                .frame(width: 15, alignment: .center)
                            Text(bullet)
                                .font(OnboardingDesign.bullet)
                                .foregroundStyle(OnboardingDesign.ink)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(.top, 26)
            }
            .frame(maxWidth: 330, alignment: .leading)

            mediaCard
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private var mediaCard: some View {
        switch media {
        case let .gif(name):
            ZStack {
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .fill(OnboardingDesign.surface)
                if let url = OnboardingAssets.url(name: name, ext: "mp4") {
                    ZStack {
                        if let poster = OnboardingAssets.image(name: name + "-poster", ext: "jpg") {
                            Image(nsImage: poster)
                                .resizable()
                                .interpolation(.high)
                                .aspectRatio(contentMode: .fit)
                                .frame(width: OnboardingDesign.mediaWidth, height: OnboardingDesign.mediaHeight)
                        }
                        OnboardingVideoView(url: url, animates: !reduceMotion)
                            .frame(width: OnboardingDesign.mediaWidth, height: OnboardingDesign.mediaHeight)
                    }
                    .frame(width: OnboardingDesign.mediaWidth, height: OnboardingDesign.mediaHeight)
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(OnboardingDesign.hairline.opacity(0.65), lineWidth: 1)
                    }
                }
            }
            .frame(width: OnboardingDesign.mediaCardWidth, height: OnboardingDesign.mediaCardHeight)
            .overlay {
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .strokeBorder(OnboardingDesign.cardBorder, lineWidth: 1.5)
            }
            .shadow(color: Color.black.opacity(0.05), radius: 16, y: 8)

        case .appsWallpaper:
            ZStack {
                if let wallpaper = OnboardingAssets.image(name: "voyage-wallpaper", ext: "jpg") {
                    Image(nsImage: wallpaper)
                        .resizable()
                        .interpolation(.high)
                        .scaledToFill()
                        .frame(width: OnboardingDesign.mediaCardWidth, height: OnboardingDesign.mediaCardHeight)
                        .clipped()
                } else {
                    OnboardingDesign.surface
                }
                AppsMock()
            }
            .frame(width: OnboardingDesign.mediaCardWidth, height: OnboardingDesign.mediaCardHeight)
            .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .strokeBorder(OnboardingDesign.cardBorder, lineWidth: 1.5)
            }
            .shadow(color: Color.black.opacity(0.05), radius: 16, y: 8)
        }
    }
}

// MARK: - Onboarding media

private enum OnboardingAssets {
    @MainActor private static var images: [String: NSImage] = [:]

    static func url(name: String, ext: String) -> URL? {
        if let bundled = Bundle.main.url(forResource: name, withExtension: ext, subdirectory: "Onboarding") {
            return bundled
        }
        // SwiftPM development builds run outside the packaged application bundle.
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/Onboarding")
            .appendingPathComponent(name).appendingPathExtension(ext)
        return FileManager.default.fileExists(atPath: source.path) ? source : nil
    }

    @MainActor static func image(name: String, ext: String) -> NSImage? {
        let key = "\(name).\(ext)"
        if let cached = images[key] { return cached }
        guard let url = url(name: name, ext: ext), let image = NSImage(contentsOf: url) else { return nil }
        images[key] = image
        return image
    }
}

/// Plays one of the onboarding clips on a loop with `AVPlayerLooper`: hardware-decoded, muted,
/// and paused on the poster frame when Reduce Motion is on.
private final class OnboardingPlayerView: NSView {
    var player: AVQueuePlayer?
    var playerLayer: AVPlayerLayer?

    override func layout() {
        super.layout()
        playerLayer?.frame = bounds
    }
}

private struct OnboardingVideoView: NSViewRepresentable {
    let url: URL
    let animates: Bool

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> OnboardingPlayerView {
        let view = OnboardingPlayerView()
        view.wantsLayer = true
        view.layer?.backgroundColor = NSColor.clear.cgColor
        let queue = AVQueuePlayer()
        queue.isMuted = true
        queue.actionAtItemEnd = .advance
        let item = AVPlayerItem(url: url)
        let looper = AVPlayerLooper(player: queue, templateItem: item)
        let layer = AVPlayerLayer(player: queue)
        layer.videoGravity = .resizeAspect
        layer.frame = view.bounds
        layer.autoresizingMask = [.layerWidthSizable, .layerHeightSizable]
        view.layer?.addSublayer(layer)
        view.player = queue
        view.playerLayer = layer
        context.coordinator.looper = looper
        context.coordinator.queue = queue
        layer.isHidden = !animates
        return view
    }

    func updateNSView(_ view: OnboardingPlayerView, context: Context) {
        view.playerLayer?.isHidden = !animates
        if animates {
            view.player?.play()
        } else {
            view.player?.pause()
        }
    }

    final class Coordinator {
        var looper: AVPlayerLooper?
        var queue: AVQueuePlayer?
    }
}

// MARK: - Permissions

private enum PermissionKind: String, CaseIterable, Identifiable {
    case accessibility, calendar, reminders, microphone

    var id: String { rawValue }

    var title: String {
        switch self {
        case .accessibility: "Accessibility"
        case .calendar: "Calendar"
        case .reminders: "Reminders"
        case .microphone: "Microphone"
        }
    }

    var purpose: String {
        switch self {
        case .accessibility: "Notifications & advanced extensions"
        case .calendar: "See today’s events right in the notch"
        case .reminders: "See what’s left to do today"
        case .microphone: "Record voice memos inside Allie"
        }
    }

    var heading: String {
        switch self {
        case .accessibility: "Bring notifications to the notch"
        case .calendar: "Keep today at a glance"
        case .reminders: "Never miss what’s left"
        case .microphone: "Capture a quick voice memo"
        }
    }

    var description: String {
        switch self {
        case .accessibility:
            "Allie uses Accessibility only to notice new notifications and move their banners out of the way. Everything is processed on your Mac."
        case .calendar:
            "Allie reads your calendar to surface the next event in the closed notch and fill the Calendar page."
        case .reminders:
            "Allie reads incomplete reminders for today and the default list. It never edits or deletes them."
        case .microphone:
            "Voice Memos records audio while you hold the page open, then keeps the file in your chosen folder."
        }
    }

    var symbol: String {
        switch self {
        case .accessibility: "bell.badge"
        case .calendar: "calendar"
        case .reminders: "checklist"
        case .microphone: "mic"
        }
    }

    var allowTitle: String {
        switch self {
        case .accessibility: "Allow accessibility"
        case .calendar: "Allow calendar"
        case .reminders: "Allow reminders"
        case .microphone: "Allow microphone"
        }
    }

    var settingsURL: URL? {
        let pane: String
        switch self {
        case .accessibility: pane = "Privacy_Accessibility"
        case .calendar: pane = "Privacy_Calendars"
        case .reminders: pane = "Privacy_Reminders"
        case .microphone: pane = "Privacy_Microphone"
        }
        return URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)")
    }

    func currentState() -> PermissionState {
        switch self {
        case .accessibility:
            return AXIsProcessTrusted() ? .allowed : .optional
        case .calendar:
            switch EKEventStore.authorizationStatus(for: .event) {
            case .fullAccess, .authorized: return .allowed
            case .denied, .restricted: return .denied
            default: return .optional
            }
        case .reminders:
            switch EKEventStore.authorizationStatus(for: .reminder) {
            case .fullAccess, .authorized: return .allowed
            case .denied, .restricted: return .denied
            default: return .optional
            }
        case .microphone:
            switch AVCaptureDevice.authorizationStatus(for: .audio) {
            case .authorized: return .allowed
            case .denied, .restricted: return .denied
            default: return .optional
            }
        }
    }

    func request() {
        switch self {
        case .accessibility:
            let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
            _ = AXIsProcessTrustedWithOptions(options)
        case .calendar:
            EKEventStore().requestFullAccessToEvents { _, _ in }
        case .reminders:
            EKEventStore().requestFullAccessToReminders { _, _ in }
        case .microphone:
            AVCaptureDevice.requestAccess(for: .audio) { _ in }
        }
    }
}

private enum PermissionState {
    case optional, allowed, denied

    var status: String {
        switch self {
        case .optional: "Optional"
        case .allowed: "Allowed"
        case .denied: "Off in System Settings"
        }
    }
}

private struct PermissionsPage: View {
    let onSkip: () -> Void

    @State private var selected: PermissionKind = .accessibility
    @State private var states: [PermissionKind: PermissionState] = [:]

    var body: some View {
        HStack(alignment: .center, spacing: 44) {
            VStack(alignment: .leading, spacing: 0) {
                Text("Only what you need")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(OnboardingDesign.ink)
                HandDrawnUnderline()
                    .stroke(OnboardingDesign.blue, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                    .frame(width: 152, height: 9)
                    .padding(.top, 6)
                Text("Allie works out of the box. These permissions are optional — grant only the ones for features you want.")
                    .font(OnboardingDesign.paragraph)
                    .foregroundStyle(OnboardingDesign.bodyText)
                    .lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 16)
                VStack(spacing: 9) {
                    ForEach(PermissionKind.allCases) { kind in
                        PermissionRow(kind: kind,
                                      state: states[kind] ?? .optional,
                                      isSelected: selected == kind) {
                            selected = kind
                        }
                    }
                }
                .padding(.top, 24)
            }
            .frame(maxWidth: 372, alignment: .leading)

            permissionCard
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onAppear(perform: refresh)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            refresh()
        }
    }

    private var permissionCard: some View {
        let state = states[selected] ?? .optional
        return ZStack {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(OnboardingDesign.surface)
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .strokeBorder(OnboardingDesign.cardBorder, lineWidth: 1.5)

            VStack(spacing: 0) {
                Spacer(minLength: 0)
                Spacer().frame(height: 18)
                ZStack {
                    Circle()
                        .stroke(OnboardingDesign.cardBorder,
                                style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [7, 7]))
                        .frame(width: 108, height: 108)
                    Circle()
                        .fill(OnboardingDesign.surface)
                        .frame(width: 78, height: 78)
                    Image(systemName: selected.symbol)
                        .font(.system(size: 38, weight: .regular))
                        .foregroundStyle(OnboardingDesign.ink)
                    Circle()
                        .fill(OnboardingDesign.blue)
                        .frame(width: 13, height: 13)
                        .offset(x: 38, y: 36)
                }
                Text(selected.heading)
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundStyle(OnboardingDesign.ink)
                    .multilineTextAlignment(.center)
                    .padding(.top, 22)
                Text(selected.description)
                    .font(.system(size: 14))
                    .foregroundStyle(OnboardingDesign.bodyText)
                    .multilineTextAlignment(.center)
                    .lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 34)
                    .padding(.top, 10)
                Spacer(minLength: 0)
                Button(action: { perform(selected) }) {
                    HStack(spacing: 8) {
                        if state == .allowed {
                            Image(systemName: "checkmark")
                                .font(.system(size: 11.5, weight: .bold))
                        }
                        Text(state == .allowed ? "Allowed" : state == .denied ? "Open System Settings" : selected.allowTitle)
                            .font(.system(size: 14.5, weight: .medium))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 24)
                    .frame(height: 44)
                    .background(state == .allowed ? OnboardingDesign.green : OnboardingDesign.primaryButton, in: Capsule())
                }
                .buttonStyle(OnboardingPressStyle())
                .disabled(state == .allowed)
                .padding(.bottom, 11)

                Button(action: onSkip) {
                    Text("Skip for now")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(OnboardingDesign.ink)
                        .padding(.horizontal, 24)
                        .frame(height: 42)
                        .overlay(Capsule().strokeBorder(OnboardingDesign.cardBorder, lineWidth: 1.5))
                        .contentShape(Capsule())
                }
                .buttonStyle(OnboardingPressStyle())
                .padding(.bottom, 30)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: OnboardingDesign.cardWidth, height: OnboardingDesign.cardHeight)
        .shadow(color: Color.black.opacity(0.05), radius: 16, y: 8)
    }

    private func refresh() {
        var next: [PermissionKind: PermissionState] = [:]
        for kind in PermissionKind.allCases {
            next[kind] = kind.currentState()
        }
        states = next
    }

    private func perform(_ kind: PermissionKind) {
        if kind.currentState() == .denied {
            if let url = kind.settingsURL {
                NSWorkspace.shared.open(url)
            }
        } else {
            kind.request()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { refresh() }
    }
}

private struct PermissionRow: View {
    let kind: PermissionKind
    let state: PermissionState
    let isSelected: Bool
    let select: () -> Void

    @State private var hovering = false

    var body: some View {
        Button(action: select) {
            HStack(spacing: 12) {
                Group {
                    switch state {
                    case .allowed:
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 19))
                            .foregroundStyle(OnboardingDesign.blue)
                    case .denied:
                        Image(systemName: "exclamationmark.circle")
                            .font(.system(size: 18))
                            .foregroundStyle(OnboardingDesign.muted)
                    case .optional:
                        ZStack {
                            Circle()
                                .strokeBorder(isSelected ? OnboardingDesign.blue : OnboardingDesign.cardBorder,
                                              lineWidth: isSelected ? 2 : 1.5)
                                .frame(width: 18, height: 18)
                            if isSelected {
                                Circle()
                                    .fill(OnboardingDesign.blue)
                                    .frame(width: 8, height: 8)
                            }
                        }
                    }
                }
                .frame(width: 22, height: 22)

                VStack(alignment: .leading, spacing: 2) {
                    Text(kind.title)
                        .font(.system(size: 14.5, weight: .semibold))
                        .foregroundStyle(OnboardingDesign.ink)
                    Text(kind.purpose)
                        .font(.system(size: 12))
                        .foregroundStyle(OnboardingDesign.muted)
                        .lineLimit(1)
                        .minimumScaleFactor(0.9)
                }
                Spacer(minLength: 8)
                Text(state.status)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(state == .denied ? OnboardingDesign.muted : OnboardingDesign.bodyText)
                    .padding(.horizontal, 9)
                    .frame(height: 23)
                    .background(OnboardingDesign.canvas.opacity(0.8), in: Capsule())
                    .overlay(Capsule().strokeBorder(OnboardingDesign.hairline, lineWidth: 1))
            }
            .padding(.horizontal, 14)
            .frame(height: 56)
            .background(isSelected || hovering ? OnboardingDesign.surface : Color.clear,
                        in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .strokeBorder(isSelected ? OnboardingDesign.blue.opacity(0.55) : OnboardingDesign.cardBorder.opacity(hovering ? 1 : 0.7),
                                  lineWidth: isSelected ? 1.5 : 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

// MARK: - Controls

private struct ProgressDots: View {
    let count: Int
    let current: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 9) {
            ForEach(0..<count, id: \.self) { index in
                Capsule()
                    .fill(index == current ? OnboardingDesign.ink : OnboardingDesign.dotIdle)
                    .frame(width: index == current ? 22 : 6.5, height: 6.5)
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.22), value: current)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(current + 1) of \(count)")
    }
}

private struct ContinueButton: View {
    let title: String
    let icon: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Text(title)
                    .font(OnboardingDesign.button)
                Image(systemName: icon)
                    .font(.system(size: 12.5, weight: .semibold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 27)
            .frame(height: 46)
            .background(OnboardingDesign.primaryButton, in: Capsule())
        }
        .buttonStyle(OnboardingPressStyle())
        .keyboardShortcut(.defaultAction)
    }
}

private struct BackButton: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: "arrow.left")
                    .font(.system(size: 12.5, weight: .medium))
                Text("Back")
                    .font(.system(size: 15, weight: .medium))
            }
            .foregroundStyle(hovering ? OnboardingDesign.ink : OnboardingDesign.muted)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel("Back")
    }
}

private struct SkipButton: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text("Skip the tour")
                .foregroundStyle(hovering ? OnboardingDesign.ink : OnboardingDesign.muted)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel("Skip the tour")
    }
}

private struct OnboardingPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(reduceMotion ? 1 : (configuration.isPressed ? 0.97 : 1))
            .opacity(configuration.isPressed ? 0.9 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

// MARK: - Hand-drawn underline

private struct HandDrawnUnderline: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX, y: rect.height * 0.64))
        path.addCurve(to: CGPoint(x: rect.midX, y: rect.height * 0.42),
                      control1: CGPoint(x: rect.minX + rect.width * 0.17, y: rect.height * 0.20),
                      control2: CGPoint(x: rect.minX + rect.width * 0.33, y: rect.height * 0.72))
        path.addCurve(to: CGPoint(x: rect.maxX, y: rect.height * 0.32),
                      control1: CGPoint(x: rect.minX + rect.width * 0.68, y: rect.height * 0.16),
                      control2: CGPoint(x: rect.minX + rect.width * 0.86, y: rect.height * 0.48))
        return path
    }
}

// MARK: - Line glyphs (ink + blue accents)

private enum OnboardingGlyphKind {
    case home, shelf, apps, pointer, drag, settings
}

private struct OnboardingGlyph: View {
    let kind: OnboardingGlyphKind
    var side: CGFloat = 44

    var body: some View {
        Group {
            switch kind {
            case .home:
                ZStack {
                    Image(systemName: "house")
                        .font(.system(size: side * 0.92, weight: .regular))
                        .foregroundStyle(OnboardingDesign.ink)
                    Image(systemName: "square.grid.2x2.fill")
                        .font(.system(size: side * 0.34, weight: .semibold))
                        .foregroundStyle(OnboardingDesign.blue)
                        .offset(x: side * 0.46, y: side * 0.36)
                }
            case .shelf, .drag:
                VStack(spacing: -side * 0.17) {
                    Image(systemName: "arrow.down")
                        .font(.system(size: side * 0.42, weight: .bold))
                        .foregroundStyle(OnboardingDesign.blue)
                    Image(systemName: "tray")
                        .font(.system(size: side * 0.84, weight: .regular))
                        .foregroundStyle(OnboardingDesign.ink)
                }
            case .apps:
                ZStack {
                    Image(systemName: "square.grid.2x2")
                        .font(.system(size: side * 0.84, weight: .regular))
                        .foregroundStyle(OnboardingDesign.ink)
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: side * 0.34, weight: .semibold))
                        .foregroundStyle(OnboardingDesign.blue)
                        .offset(x: side * 0.44, y: side * 0.36)
                }
            case .pointer:
                ZStack {
                    RoundedRectangle(cornerRadius: side * 0.22, style: .continuous)
                        .strokeBorder(OnboardingDesign.blue,
                                      style: StrokeStyle(lineWidth: 2.6, lineCap: .round, dash: [side * 0.15, side * 0.11]))
                        .frame(width: side * 1.12, height: side * 0.88)
                    Image(systemName: "cursorarrow")
                        .font(.system(size: side * 0.6, weight: .semibold))
                        .foregroundStyle(OnboardingDesign.ink)
                        .offset(x: side * 0.05, y: side * 0.05)
                }
            case .settings:
                ZStack {
                    Image(systemName: "gearshape")
                        .font(.system(size: side * 0.9, weight: .regular))
                        .foregroundStyle(OnboardingDesign.ink)
                    Circle()
                        .fill(OnboardingDesign.blue)
                        .frame(width: side * 0.24, height: side * 0.24)
                }
            }
        }
        .frame(width: side + 22, height: side + 14)
    }
}

// MARK: - Dark island mockups

private extension View {
    func mockCard(radius: CGFloat = 16) -> some View {
        self
            .background(Mock.tile, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(Mock.tileBorder, lineWidth: 0.8)
            }
    }

    func mockIsland(width: CGFloat) -> some View {
        self
            .padding(16)
            .frame(width: width)
            .background(Mock.island, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 26, style: .continuous)
                    .strokeBorder(Mock.islandBorder, lineWidth: 1)
            }
            .shadow(color: Color.black.opacity(0.22), radius: 20, y: 11)
    }
}

// MARK: Home widgets mock

private struct HomeWidgetsMock: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Home")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Mock.text)
                Spacer()
                HStack(spacing: 4) {
                    Image(systemName: "plus").font(.system(size: 8, weight: .bold))
                    Text("Edit").font(.system(size: 9.5, weight: .semibold))
                }
                .foregroundStyle(Mock.text)
                .padding(.horizontal, 9)
                .frame(height: 22)
                .background(Color.white.opacity(0.09), in: Capsule())
            }
            HStack(spacing: 8) {
                MusicMock().frame(width: 214, height: 108)
                WeatherMock().frame(width: 136, height: 108)
            }
            HStack(spacing: 8) {
                TimerMock().frame(width: 214, height: 108)
                FolderMock().frame(width: 64, height: 108)
                AppMock().frame(width: 64, height: 108)
            }
        }
        .mockIsland(width: OnboardingDesign.mockWidth)
    }
}

private struct MusicMock: View {
    private let bars: [CGFloat] = [4, 8, 5, 11, 7, 13, 6, 10, 5, 9, 4, 7]

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 9) {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(LinearGradient(colors: [Color(red: 1.0, green: 0.48, blue: 0.36),
                                                  Color(red: 0.72, green: 0.30, blue: 0.95),
                                                  Color(red: 0.28, green: 0.40, blue: 0.98)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 44, height: 44)
                    .overlay {
                        Image(systemName: "music.note")
                            .font(.system(size: 19, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.92))
                    }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Midnight City")
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(Mock.text)
                        .lineLimit(1)
                    Text("M83 · Hurry Up")
                        .font(.system(size: 9))
                        .foregroundStyle(Mock.secondary)
                        .lineLimit(1)
                    HStack(alignment: .center, spacing: 2.5) {
                        ForEach(Array(bars.enumerated()), id: \.offset) { index, height in
                            Capsule()
                                .fill(index < 7 ? Mock.orange : Color.white.opacity(0.28))
                                .frame(width: 2.4, height: height)
                        }
                    }
                    .frame(height: 14, alignment: .center)
                }
            }
            HStack(spacing: 6) {
                Capsule()
                    .fill(Color.white.opacity(0.18))
                    .frame(width: 92, height: 3)
                    .overlay(alignment: .leading) {
                        Capsule().fill(Mock.orange).frame(width: 48, height: 3)
                    }
                Spacer(minLength: 0)
                Text("1:24")
                    .font(.system(size: 8, weight: .medium, design: .rounded))
                    .foregroundStyle(Mock.secondary)
            }
            HStack(spacing: 0) {
                Spacer()
                Image(systemName: "backward.fill").font(.system(size: 11))
                Spacer()
                Image(systemName: "pause.fill").font(.system(size: 13))
                Spacer()
                Image(systemName: "forward.fill").font(.system(size: 11))
                Spacer()
            }
            .foregroundStyle(Mock.text.opacity(0.9))
            .frame(height: 15)
        }
        .padding(11)
        .mockCard()
    }
}

private struct WeatherMock: View {
    var body: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(LinearGradient(colors: [Color(red: 0.49, green: 0.70, blue: 0.98),
                                              Color(red: 0.26, green: 0.53, blue: 0.95)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("Cairo")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.92))
                    Spacer(minLength: 0)
                    Image(systemName: "cloud.sun.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(.white)
                }
                Spacer(minLength: 0)
                Text("24°")
                    .font(.system(size: 31, weight: .light))
                    .foregroundStyle(.white)
                Text("Mostly Sunny")
                    .font(.system(size: 8.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.85))
            }
            .padding(11)
        }
    }
}

private struct TimerMock: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                Image(systemName: "timer").font(.system(size: 9, weight: .semibold))
                Text("Timer").font(.system(size: 9.5, weight: .medium))
                Spacer()
            }
            .foregroundStyle(Mock.secondary)
            Spacer(minLength: 0)
            MiniRuler(activeIndex: 7, tickCount: 15)
                .frame(height: 32)
            Spacer(minLength: 0)
            HStack(alignment: .center) {
                ZStack {
                    Circle().fill(Mock.orange.opacity(0.18)).frame(width: 26, height: 26)
                    Image(systemName: "play.fill")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(Mock.orange)
                        .offset(x: 1)
                }
                Spacer()
                Text("1:00")
                    .font(.system(size: 22, weight: .semibold, design: .rounded))
                    .foregroundStyle(Mock.orange)
            }
        }
        .padding(11)
        .mockCard()
    }
}

private struct MiniRuler: View {
    let activeIndex: Int
    let tickCount: Int

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let slot = width / CGFloat(max(1, tickCount))
            ZStack(alignment: .topLeading) {
                HStack(spacing: 0) {
                    ForEach(0..<tickCount, id: \.self) { index in
                        Capsule()
                            .fill(index < activeIndex ? Mock.orange.opacity(0.9)
                                  : index == activeIndex ? Color.white
                                  : Color.white.opacity(0.22))
                            .frame(width: index == activeIndex ? 2.2 : 1.6,
                                   height: index % 5 == 0 ? 17 : 11)
                            .frame(width: slot, height: 20, alignment: .center)
                    }
                }
                .frame(maxHeight: .infinity, alignment: .top)
                Triangle()
                    .fill(Mock.orange)
                    .frame(width: 7, height: 5)
                    .position(x: slot * (CGFloat(activeIndex) + 0.5), y: 25)
            }
        }
    }
}

private struct Triangle: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}

private struct FolderMock: View {
    private let icons: [NotchSection] = [.calendar, .weather, .timer, .player]

    var body: some View {
        VStack(spacing: 7) {
            LazyVGrid(columns: [GridItem(.fixed(21), spacing: 5), GridItem(.fixed(21), spacing: 5)], spacing: 6) {
                ForEach(icons) { page in
                    FeatureIcon(page: page, side: 21)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .mockCard()
    }
}

private struct AppMock: View {
    var body: some View {
        ZStack {
            FeatureIcon(page: .system, side: 40)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .mockCard()
    }
}

// MARK: Shelf + clipboard mock

private struct ShelfClipboardMock: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text("Shelf")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Mock.text)
                Spacer()
                Text("3 items")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Mock.secondary)
            }
            HStack(spacing: 8) {
                ShelfFileTile(name: "Amsterdam.jpg", meta: "1.4 MB · 2400×1600",
                              colors: [Color(red: 0.24, green: 0.56, blue: 0.62), Color(red: 0.48, green: 0.78, blue: 0.72)],
                              symbol: "photo.fill", darkText: false)
                ShelfFileTile(name: "Keynote_Deck.pdf", meta: "3.6 MB",
                              colors: [Color(red: 0.12, green: 0.36, blue: 0.30), Color(red: 0.35, green: 0.69, blue: 0.55)],
                              symbol: "doc.richtext.fill", darkText: false)
                ShelfFileTile(name: "Notes.md", meta: "210 bytes",
                              colors: [Color(red: 0.94, green: 0.91, blue: 0.85), Color(red: 0.83, green: 0.78, blue: 0.69)],
                              symbol: "doc.text.fill", darkText: true)
            }
            Rectangle().fill(Color.white.opacity(0.08)).frame(height: 1).padding(.vertical, 1)
            HStack {
                Text("Smart Clipboard")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Mock.text)
                Spacer()
                Text("History")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Mock.secondary)
            }
            HStack(spacing: 8) {
                ClipboardColorCard()
                ClipboardTextCard()
            }
        }
        .mockIsland(width: OnboardingDesign.mockWidth)
    }
}

private struct ShelfFileTile: View {
    let name: String
    let meta: String
    let colors: [Color]
    let symbol: String
    let darkText: Bool

    var body: some View {
        VStack(spacing: 0) {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(height: 50)
                .overlay {
                    Image(systemName: symbol)
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(darkText ? Color.black.opacity(0.4) : Color.white.opacity(0.72))
                }
            Text(name)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(Mock.text)
                .lineLimit(1)
                .padding(.top, 7)
            Text(meta)
                .font(.system(size: 8.5))
                .foregroundStyle(Mock.secondary)
                .lineLimit(1)
                .padding(.top, 2)
            Spacer(minLength: 0)
        }
        .padding(8)
        .frame(width: 114, height: 102)
        .mockCard(radius: 15)
    }
}

private struct ClipboardColorCard: View {
    var body: some View {
        HStack(spacing: 10) {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(LinearGradient(colors: [Color(red: 1.0, green: 0.48, blue: 0.34),
                                              Color(red: 0.96, green: 0.27, blue: 0.29)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 3) {
                Text("#FF6B4A")
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Mock.text)
                Text("Color · copied")
                    .font(.system(size: 9))
                    .foregroundStyle(Mock.secondary)
            }
            Spacer(minLength: 0)
        }
        .padding(11)
        .frame(width: 175, height: 76)
        .mockCard()
    }
}

private struct ClipboardTextCard: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("“Ship something lovely today.”")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(Mock.text)
                .lineLimit(2)
            Spacer(minLength: 0)
            HStack {
                Spacer()
                HStack(spacing: 4) {
                    Image(systemName: "checkmark").font(.system(size: 8, weight: .bold))
                    Text("Copied").font(.system(size: 9, weight: .semibold))
                }
                .foregroundStyle(Mock.green)
                .padding(.horizontal, 8)
                .frame(height: 20)
                .background(Mock.green.opacity(0.16), in: Capsule())
            }
        }
        .padding(11)
        .frame(width: 175, height: 76)
        .mockCard()
    }
}

// MARK: Apps mock

private struct AppsMock: View {
    private let entries: [(NotchSection, String)] = [
        (.player, "Home"), (.calendar, "Calendar"), (.reminders, "Reminders"), (.weather, "Weather"), (.timer, "Timer"),
        (.system, "System"), (.clipboard, "Clipboard"), (.scratchpad, "Scratchpad"), (.shelf, "Shelf"), (.lyrics, "Lyrics"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text("Apps")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Mock.text)
                Spacer()
                Text("2 rows · scroll →")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Mock.secondary)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(65.2), spacing: 8), count: 5), spacing: 11) {
                ForEach(Array(entries.enumerated()), id: \.offset) { _, entry in
                    VStack(spacing: 5) {
                        FeatureIcon(page: entry.0, side: 42)
                        Text(entry.1)
                            .font(.system(size: 8.5, weight: .medium))
                            .foregroundStyle(Mock.text.opacity(0.84))
                            .lineLimit(1)
                    }
                    .frame(width: 65.2)
                }
            }
            HStack {
                Spacer()
                MockDockPill()
                Spacer()
            }
            .padding(.top, 3)
        }
        .mockIsland(width: OnboardingDesign.mockWidth)
    }
}

private struct MockDockPill: View {
    private let items: [(String, Bool)] = [
        ("house.fill", true), ("tray.fill", false), ("timer", false), ("square.grid.2x2.fill", false),
    ]

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(items.enumerated()), id: \.offset) { entry in
                let item = entry.element
                ZStack {
                    if item.1 {
                        Capsule().fill(Color.white.opacity(0.16))
                    }
                    Image(systemName: item.0)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(item.1 ? 1 : 0.62))
                }
                .frame(width: 30, height: 30)
            }
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 4)
        .background(Color.white.opacity(0.08), in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.12), lineWidth: 0.8))
    }
}

// MARK: - Window

private final class OnboardingWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// Presents the first-run tour in a borderless, paper-like window. Closing (red dot, Esc or
/// Finish) marks onboarding complete; "Replay" in Settings → About shows it again.
final class OnboardingWindowController: NSObject, NSWindowDelegate {
    private let settings: AppSettings
    private var window: NSWindow?

    init(settings: AppSettings) {
        self.settings = settings
    }

    func show() {
        if window == nil {
            let host = NSHostingController(rootView: OnboardingFlow(onClose: { [weak self] in
                self?.finish()
            }))
            host.safeAreaRegions = []
            let size = OnboardingDesign.windowSize
            let window = OnboardingWindow(contentRect: NSRect(origin: .zero, size: size),
                                          styleMask: [.borderless],
                                          backing: .buffered,
                                          defer: false)
            window.contentViewController = host
            window.setContentSize(size)
            window.isOpaque = false
            window.backgroundColor = .clear
            window.hasShadow = true
            window.isMovableByWindowBackground = true
            window.isReleasedWhenClosed = false
            window.appearance = NSAppearance(named: .aqua)
            window.level = .normal
            window.collectionBehavior = [.moveToActiveSpace]
            window.delegate = self
            self.window = window
        }
        position()
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    private func position() {
        guard let window else { return }
        let screen = NSScreen.main ?? NSScreen.screens.first
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let size = window.frame.size
        let origin = CGPoint(x: visible.midX - size.width / 2,
                             y: visible.midY - size.height / 2)
        window.setFrameOrigin(origin)
    }

    private func finish() {
        guard let closing = window else { return }
        window = nil
        closing.delegate = nil
        closing.orderOut(nil)
        settings.hasCompletedOnboarding = true
        // Keep the app a regular app only while another real window (Settings) is still open.
        let settingsVisible = NSApp.windows.contains { $0 !== closing && $0.isVisible && $0.styleMask.contains(.titled) }
        if !settingsVisible {
            NSApp.setActivationPolicy(.accessory)
        }
    }

    func windowWillClose(_ notification: Notification) {
        finish()
    }
}

// MARK: - Debug snapshots

@MainActor
enum OnboardingSnapshot {
    static func runIfRequested() -> Bool {
        guard let directory = ProcessInfo.processInfo.environment["ALLIE_ONBOARDING_SNAPSHOT"] else { return false }
        try? FileManager.default.createDirectory(atPath: directory, withIntermediateDirectories: true)
        for index in 0..<tourPages.count {
            let view = OnboardingFlow(initialStep: index, onClose: {})
            let renderer = ImageRenderer(content: view)
            renderer.scale = 2
            guard let image = renderer.cgImage,
                  let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else {
                NSLog("onboarding snapshot \(index): render failed")
                continue
            }
            let url = URL(fileURLWithPath: directory).appendingPathComponent("onboarding-\(index).png")
            try? png.write(to: url)
        }
        return true
    }
}
