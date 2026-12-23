import DroppyKit
//
//  ThunderstormMeeting.swift
//  Droppy
//
//  One timed meeting as the launcher shows it, and its row.
//
//  A meeting row is a library command (`meetings:event|…`) so Return runs it
//  through the command catalog like any other row: it joins, or opens the
//  event in Calendar when it has no call link. The row carries what its
//  icon, time and countdown need in its command id, so drawing it never
//  reaches back into the meetings store: start, end, calendar colour,
//  whether it has a link, and the occurrence key it is found by.
//
//  A meeting row is not an entry (`ThunderstormEntryID`): it exists for one
//  occurrence, so it takes no alias, favourite or hotkey. "Join Next Meeting"
//  and "Show Today's Meetings" are the entries for that.
//

import Foundation

struct ThunderstormMeeting: Identifiable, Hashable, Sendable {
    enum Source: String, Hashable, Sendable {
        /// The Mac's calendars, through EventKit.
        case calendar
        /// Google Calendar connected in Droppy (the To Do droplet's sync).
        case google
    }

    struct Attendee: Hashable, Sendable {
        enum Status: Hashable, Sendable {
            case accepted
            case declined
            case tentative
            case pending
            case unknown
        }

        let name: String
        let status: Status
        let isOrganizer: Bool
        let isCurrentUser: Bool
    }

    /// The occurrence key (`CalendarOccurrenceIdentity`): one per occurrence,
    /// whichever calendars hold copies of it.
    let key: String
    let source: Source
    let title: String
    let start: Date
    let end: Date
    let calendarID: String
    let calendarTitle: String
    /// "#RRGGBB".
    let colorHex: String?
    let location: String?
    let notes: String?
    /// The call to join, from the conferencing data, then the event's URL,
    /// then its location, then its notes (`MeetingLinkExtractor`).
    let joinURL: URL?
    /// Every other web link the event carries, for its details.
    let links: [URL]
    let attendees: [Attendee]
    /// Where "Open in Calendar" goes: Calendar's own link to the event, or
    /// the event's page on Google Calendar.
    let calendarURL: URL?
    /// The Google account the event belongs to, when known, so Google Meet
    /// opens signed in as that account.
    let googleAccount: String?

    var id: String { key }
    var hasLink: Bool { joinURL != nil }

    func isUnderway(at now: Date) -> Bool {
        start <= now && now < end
    }

    /// From `lead` before it starts until it ends: when the join card shows.
    func isInJoinWindow(at now: Date, lead: TimeInterval) -> Bool {
        start.addingTimeInterval(-lead) <= now && now < end
    }

    var service: ThunderstormMeetingService? {
        joinURL.map(ThunderstormMeetingService.identify)
    }
}

// MARK: - The row

/// A meeting's launcher row: built from a meeting, read back from its
/// command id. Pure, so the row's label and icon cost no lookups.
enum ThunderstormMeetingRow {
    /// Every meeting row's command id starts with this.
    static let commandPrefix = "meetings:event|"

    struct Info: Sendable, Equatable {
        let start: Date
        let end: Date
        let colorHex: String?
        let hasLink: Bool
        let key: String
    }

    static func commandID(for meeting: ThunderstormMeeting) -> String {
        let color = meeting.colorHex ?? "-"
        let start = Int(meeting.start.timeIntervalSince1970)
        let end = Int(meeting.end.timeIntervalSince1970)
        return commandPrefix + "\(start)|\(end)|\(color)|\(meeting.hasLink ? "l" : "n")|\(meeting.key)"
    }

    static func isMeeting(_ commandID: String?) -> Bool {
        commandID?.hasPrefix(commandPrefix) == true
    }

    static func info(commandID: String?) -> Info? {
        guard let commandID, commandID.hasPrefix(commandPrefix) else { return nil }
        let payload = commandID.dropFirst(commandPrefix.count)
        let parts = payload.split(separator: "|", maxSplits: 4, omittingEmptySubsequences: false)
        guard parts.count == 5,
              let start = Double(parts[0]),
              let end = Double(parts[1]),
              !parts[4].isEmpty else { return nil }
        let color = String(parts[2])
        return Info(
            start: Date(timeIntervalSince1970: start),
            end: Date(timeIntervalSince1970: end),
            colorHex: color == "-" ? nil : color,
            hasLink: parts[3] == "l",
            key: String(parts[4])
        )
    }

    /// The row's countdown at its trailing edge: "in 5 min", "in 2 hr",
    /// "Now" once it has started.
    static func trailingLabel(commandID: String?, now: Date = Date()) -> String? {
        guard let info = info(commandID: commandID) else { return nil }
        return countdown(to: info.start, end: info.end, now: now)
    }

    static func countdown(to start: Date, end: Date, now: Date = Date()) -> String {
        if start <= now { return String(localized: "Now") }
        // Whole minutes, rounded up: a meeting 30 seconds away is "in 1 min".
        let minutes = max(1, Int((start.timeIntervalSince(now) / 60).rounded(.up)))
        return relativeFormatter.localizedString(fromTimeInterval: TimeInterval(minutes * 60))
    }

    /// What Return does on the row, for the footer.
    static func openVerb(commandID: String?) -> String? {
        guard let info = info(commandID: commandID) else { return nil }
        return info.hasLink
            ? String(localized: "Join Meeting")
            : String(localized: "Open in Calendar")
    }

    /// "10:00 – 10:30", with the day in front when it is not today.
    static func timeRange(start: Date, end: Date, now: Date = Date()) -> String {
        let calendar = Calendar.current
        let times = (start..<max(end, start)).formatted(.interval.hour().minute())
        if calendar.isDate(start, inSameDayAs: now) { return times }
        if calendar.isDateInTomorrow(start) {
            return String(localized: "Tomorrow") + " " + times
        }
        return start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)) + " " + times
    }

    /// The row, as every list shows it: title, time and calendar, the
    /// calendar's colour, a countdown.
    static func result(for meeting: ThunderstormMeeting, score: Double = 0, now: Date = Date()) -> ThunderstormSearchResult {
        let time = timeRange(start: meeting.start, end: meeting.end, now: now)
        let subtitle = meeting.calendarTitle.isEmpty ? time : time + " · " + meeting.calendarTitle
        return .libraryCommand(
            id: commandID(for: meeting),
            title: meeting.title,
            subtitle: subtitle,
            detail: meeting.calendarTitle,
            symbolName: meeting.hasLink ? "video.fill" : "calendar",
            score: score
        )
    }

    /// Formats a countdown in the Mac's language ("in 5 min").
    nonisolated(unsafe) private static let relativeFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        formatter.dateTimeStyle = .numeric
        return formatter
    }()
}
