import DroppyKit
//
//  ThunderstormMeetingsFeature.swift
//  Droppy
//
//  Calendar, meetings and camera in the launcher, registered once from
//  `ThunderstormBootstrap`:
//
//  - Commands (`ThunderstormMeetingsProvider`): "Join Next Meeting",
//    "Show Today's Meetings" and "Open Camera", each an entry with a stable
//    id, so each can have a hotkey, an alias and a link. They get their own
//    group on the Shortcuts page.
//  - The empty launcher: a join card above everything from the lead time
//    before a meeting until it ends, then the next few meetings.
//  - "Meetings" typed in full lists every meeting, in time order.
//  - A meeting's row: Return joins (or opens the event in Calendar when it
//    has no call link), ⌘Return copies the link, ⌘I shows its details, ⌘O
//    opens it in Calendar.
//  - Screens: the meetings list, a meeting's details, the camera.
//
//  Meetings reads nothing until the person turns it on
//  (`ThunderstormMeetingsAccess`). The commands are there either way and
//  ask first.
//

import AppKit
import Foundation

@MainActor
enum ThunderstormMeetingsFeature {
    static let commandPrefix = "meetings:"
    static let joinNextCommandID = "meetings:joinNext"
    static let todayCommandID = "meetings:today"
    static let cameraCommandID = "meetings:camera"

    /// The entry section a query names ("Meetings").
    static let sectionID = "meetings"

    static func register() {
        ThunderstormHotkeyCatalog.registerCommandGroup(
            prefix: commandPrefix,
            id: "meetingsAndCamera",
            title: String(localized: "Meetings and camera"),
            order: 26
        )

        ThunderstormScreens.register(id: ThunderstormMeetingsScreen.screenID) {
            ThunderstormMeetingsScreen()
        }
        // By id (a hotkey, a link): the next meeting's details.
        ThunderstormScreens.register(id: ThunderstormMeetingDetailScreen.screenID) {
            ThunderstormMeetingDetailScreen(meeting: ThunderstormMeetings.shared.nextToJoin())
        }
        ThunderstormScreens.register(id: ThunderstormCameraScreen.screenID) {
            ThunderstormCameraScreen()
        }

        ThunderstormEntrySections.register(ThunderstormEntrySection(
            id: sectionID,
            title: { String(localized: "thunderstorm.meetings", defaultValue: "Meetings") },
            englishNames: ["Meetings", "Agenda"],
            owner: .category(.library),
            isOfferedInIdleList: false,
            rows: { _ in ThunderstormMeetingsFeature.rows(for: ThunderstormMeetings.shared.current()) },
            keepsOrder: true
        ))

        ThunderstormEntrySections.registerIdleLeading { joinCard() }
        ThunderstormEntrySections.registerIdleLeading { upcomingCard() }

        ThunderstormRowActions.register(id: "meetings.row", placement: .primary) { result, _ in
            rowActions(for: result)
        }

        ThunderstormMeetings.shared.start()
    }

    // MARK: - The empty launcher

    /// Above everything: the meeting about to start or under way.
    private static func joinCard() -> (id: String, title: String, rows: [ThunderstormSearchResult])? {
        let due = ThunderstormMeetings.shared.joinCardMeetings()
        guard !due.isEmpty else { return nil }
        let now = Date()
        var isUnderway = false
        for meeting in due where meeting.isUnderway(at: now) {
            isUnderway = true
        }
        let title = isUnderway ? String(localized: "Now") : String(localized: "Starting soon")
        return (id: "meetingJoinCard", title: title, rows: rows(for: due))
    }

    /// Then the next few, as many as Settings says.
    private static func upcomingCard() -> (id: String, title: String, rows: [ThunderstormSearchResult])? {
        let count = ThunderstormMeetingsSettings.upcomingCount
        guard count > 0 else { return nil }
        let meetings = ThunderstormMeetings.shared
        var onCard = Set<String>()
        for meeting in meetings.joinCardMeetings() {
            onCard.insert(meeting.key)
        }
        var picked: [ThunderstormMeeting] = []
        for meeting in meetings.current() where !onCard.contains(meeting.key) {
            picked.append(meeting)
            if picked.count == count { break }
        }
        guard !picked.isEmpty else { return nil }
        return (id: "upcomingMeetings", title: String(localized: "thunderstorm.meetings", defaultValue: "Meetings"), rows: rows(for: picked))
    }

    static func rows(for meetings: [ThunderstormMeeting]) -> [ThunderstormSearchResult] {
        let now = Date()
        var rows: [ThunderstormSearchResult] = []
        for meeting in meetings {
            rows.append(ThunderstormMeetingRow.result(for: meeting, now: now))
        }
        return rows
    }

    // MARK: - ⌘K on a meeting

    static func rowActions(for result: ThunderstormSearchResult) -> [ThunderstormMenuItem] {
        guard let info = ThunderstormMeetingRow.info(commandID: result.commandID) else { return [] }
        let key = info.key
        var items: [ThunderstormMenuItem] = []
        if info.hasLink {
            items.append(ThunderstormMenuItem(
                id: "meetings.copyLink",
                title: String(localized: "Copy Meeting Link"),
                symbolName: "link",
                chord: ThunderstormKeyChord(.returnKey, [.command])
            ) {
                guard let meeting = lookUp(key) else { return }
                ThunderstormMeetingLinks.copyLink(meeting)
            })
        }
        items.append(ThunderstormMenuItem(
            id: "meetings.details",
            title: String(localized: "Show Details"),
            symbolName: "info.circle",
            chord: ThunderstormKeyChord("i", [.command])
        ) {
            guard let meeting = lookUp(key) else { return }
            ThunderstormWindowController.shared.push(ThunderstormMeetingDetailScreen(meeting: meeting))
        })
        items.append(ThunderstormMenuItem(
            id: "meetings.openInCalendar",
            title: String(localized: "Open in Calendar"),
            symbolName: "calendar",
            chord: ThunderstormKeyChord("o", [.command])
        ) {
            guard let meeting = lookUp(key) else { return }
            ThunderstormWindowController.shared.dismissForExternalAction {
                ThunderstormMeetingLinks.openInCalendar(meeting)
            }
        })
        return items
    }

    /// The meeting a row names, or a pill saying it has gone.
    static func lookUp(_ key: String) -> ThunderstormMeeting? {
        if let meeting = ThunderstormMeetings.shared.meeting(forKey: key) { return meeting }
        ThunderstormStatus.failure(String(localized: "This meeting is no longer in your calendar"))
        return nil
    }
}

// MARK: - Commands

@MainActor
final class ThunderstormMeetingsProvider: ThunderstormLibraryProvider, ThunderstormPanelCommandProviding {
    static let shared = ThunderstormMeetingsProvider()
    let commandPrefix = "meetings"

    private init() {}

    var commandDescriptors: [ThunderstormCommandDescriptor] {
        [
            ThunderstormCommandDescriptor(
                id: ThunderstormMeetingsFeature.joinNextCommandID,
                title: String(localized: "Join Next Meeting"),
                subtitle: String(localized: "thunderstorm.meetings", defaultValue: "Meetings"),
                detail: String(localized: "Join the meeting that is starting, or the next one."),
                symbolName: "video.fill",
                keywords: ["join", "meeting", "call", "video call", "zoom", "google meet", "teams", "webex", "next meeting"],
                rankingBias: 32
            ),
            ThunderstormCommandDescriptor(
                id: ThunderstormMeetingsFeature.todayCommandID,
                title: String(localized: "Show Today's Meetings"),
                subtitle: String(localized: "thunderstorm.meetings", defaultValue: "Meetings"),
                detail: String(localized: "Your meetings, with their call links and details."),
                symbolName: "calendar",
                keywords: ["meetings", "agenda", "calendar", "schedule", "events", "today"],
                rankingBias: 30
            ),
            ThunderstormCommandDescriptor(
                id: ThunderstormMeetingsFeature.cameraCommandID,
                title: String(localized: "Open Camera"),
                subtitle: String(localized: "settings.permission.camera", defaultValue: "Camera"),
                detail: String(localized: "A live camera preview; Space takes a photo to the clipboard."),
                symbolName: "camera.fill",
                keywords: ["camera", "webcam", "photo", "selfie", "mirror", "check camera", "facetime camera"],
                rankingBias: 30
            ),
        ]
    }

    /// Meetings found by title, calendar or service, the soonest first.
    func queryResults(for query: String) -> [ThunderstormSearchResult] {
        let meetings = ThunderstormMeetings.shared
        guard meetings.isActive,
              ThunderstormStringUtilities.normalized(query).count >= 2 else { return [] }
        let now = Date()
        var rows: [ThunderstormSearchResult] = []
        for (index, meeting) in meetings.current(now: now).enumerated() {
            var keywords = [meeting.calendarTitle]
            if let service = meeting.service?.name { keywords.append(service) }
            let score = ThunderstormLibraryScoring.score(title: meeting.title, keywords: keywords, query: query)
            guard score > 0 else { continue }
            // Sooner meetings first among equally good matches.
            rows.append(ThunderstormMeetingRow.result(for: meeting, score: score + 20 - Double(min(index, 20)), now: now))
            if rows.count == 5 { break }
        }
        return rows
    }

    func action(for commandID: String) -> (@MainActor @Sendable () -> Void)? {
        switch commandID {
        case ThunderstormMeetingsFeature.joinNextCommandID:
            return {
                Task { await ThunderstormMeetingJoiner.joinNext() }
            }
        case ThunderstormMeetingsFeature.todayCommandID:
            return {
                Task {
                    guard await ThunderstormMeetingsAccess.ensureOn() else { return }
                    ThunderstormWindowController.shared.toggleStandaloneScreen(id: ThunderstormMeetingsScreen.screenID)
                }
            }
        case ThunderstormMeetingsFeature.cameraCommandID:
            return {
                ThunderstormWindowController.shared.toggleStandaloneScreen(id: ThunderstormCameraScreen.screenID)
            }
        default:
            guard let info = ThunderstormMeetingRow.info(commandID: commandID) else { return nil }
            let key = info.key
            return {
                guard let meeting = ThunderstormMeetingsFeature.lookUp(key) else { return }
                ThunderstormMeetingLinks.join(meeting)
            }
        }
    }

    /// With the launcher up, the list slides in, and the camera takes the
    /// panel on its own so Escape or a click outside closes it.
    func panelAction(for commandID: String) -> (@MainActor () -> Void)? {
        switch commandID {
        case ThunderstormMeetingsFeature.todayCommandID:
            return {
                Task {
                    guard await ThunderstormMeetingsAccess.ensureOn() else { return }
                    ThunderstormWindowController.shared.push(ThunderstormMeetingsScreen())
                }
            }
        case ThunderstormMeetingsFeature.cameraCommandID:
            return {
                ThunderstormWindowController.shared.toggleStandaloneScreen(id: ThunderstormCameraScreen.screenID)
            }
        default:
            return nil
        }
    }
}

// MARK: - Icons

/// A meeting wears its calendar's colour, with a camera when it has a call
/// to join. Drawn once per colour and kept.
@MainActor
enum ThunderstormMeetingIcons {
    private static var cache: [String: NSImage] = [:]

    static func icon(forCommandID commandID: String?) -> NSImage? {
        guard let info = ThunderstormMeetingRow.info(commandID: commandID) else { return nil }
        let key = "\(info.colorHex ?? "-")|\(info.hasLink)"
        if let cached = cache[key] { return cached }
        guard let image = draw(colorHex: info.colorHex, symbol: info.hasLink ? "video.fill" : "calendar") else { return nil }
        if cache.count > 64 { cache.removeAll() }
        cache[key] = image
        return image
    }

    private static func draw(colorHex: String?, symbol: String) -> NSImage? {
        let points: CGFloat = 36
        let scale: CGFloat = 2
        let side = Int(points * scale)
        guard let sRGB = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                  data: nil,
                  width: side,
                  height: side,
                  bitsPerComponent: 8,
                  bytesPerRow: 0,
                  space: sRGB,
                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return nil }
        context.scaleBy(x: scale, y: scale)
        let color = colorHex.flatMap { NSColor(hex: $0) } ?? NSColor.systemBlue
        let bounds = NSRect(x: 0, y: 0, width: points, height: points)

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        color.setFill()
        NSBezierPath(roundedRect: bounds.insetBy(dx: 3, dy: 3), xRadius: 9, yRadius: 9).fill()
        let configuration = NSImage.SymbolConfiguration(pointSize: 15, weight: .semibold)
            .applying(NSImage.SymbolConfiguration(paletteColors: [.white]))
        if let glyph = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(configuration) {
            let size = glyph.size
            glyph.draw(in: NSRect(
                x: bounds.midX - size.width / 2,
                y: bounds.midY - size.height / 2,
                width: size.width,
                height: size.height
            ))
        }
        NSGraphicsContext.restoreGraphicsState()

        guard let rendered = context.makeImage() else { return nil }
        return NSImage(cgImage: rendered, size: NSSize(width: points, height: points))
    }
}
