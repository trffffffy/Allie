import DroppyKit
//
//  ThunderstormMeetingsSettings.swift
//  Droppy
//
//  Calendar, meetings and camera: what is stored and what it starts as.
//
//  Meetings is off until the person turns it on (in Settings, or from the
//  first "Join Next Meeting"), because it reads their calendars. Auto-join,
//  the camera check and the calendar choice are theirs to give as well: a
//  backup import must never switch any of `consentGatedKeys` on.
//

import Foundation

enum ThunderstormMeetingsSettings {
    // MARK: - Keys

    static let enabledKey = "thunderstormMeetingsEnabled"
    static let leadMinutesKey = "thunderstormMeetingsLeadMinutes"
    static let upcomingCountKey = "thunderstormMeetingsUpcomingCount"
    static let rangeKey = "thunderstormMeetingsRange"
    static let onlyWithLinksKey = "thunderstormMeetingsOnlyWithLinks"
    /// The calendars switched OFF, by calendar id, so a calendar added later
    /// shows up on.
    static let excludedCalendarsKey = "thunderstormMeetingsExcludedCalendars"
    static let nativeAppsKey = "thunderstormMeetingsNativeApps"
    /// A browser's bundle identifier; empty for the Mac's default browser.
    static let browserKey = "thunderstormMeetingsBrowser"
    static let autoJoinKey = "thunderstormMeetingsAutoJoin"
    static let autoJoinAsksKey = "thunderstormMeetingsAutoJoinAsks"
    static let cameraCheckKey = "thunderstormMeetingsCameraCheck"
    static let notchKey = "thunderstormMeetingsNotch"
    static let cameraMirrorKey = "thunderstormCameraMirror"
    static let cameraDeviceKey = "thunderstormCameraDevice"
    /// Occurrence key -> when it was joined or offered, so auto-join opens
    /// each meeting once. Bookkeeping, never backed up.
    static let joinedLedgerKey = "thunderstormMeetingsJoined"

    /// Switches only the person may turn on: reading calendars at all, which
    /// calendars, joining on its own, joining without asking, the camera.
    /// A backup import never writes these (package R).
    static let consentGatedKeys: [String] = [
        enabledKey,
        excludedCalendarsKey,
        autoJoinKey,
        autoJoinAsksKey,
        cameraCheckKey,
    ]

    // MARK: - Choices

    static let leadMinuteChoices = [1, 2, 5, 10, 15]
    static let defaultLeadMinutes = 5
    static let upcomingCountChoices = [0, 1, 2, 3, 5]
    static let defaultUpcomingCount = 3

    enum Span: String, CaseIterable, Identifiable, Sendable {
        case today
        case todayAndTomorrow
        case week

        var id: String { rawValue }

        var title: String {
            switch self {
            case .today: String(localized: "Today")
            case .todayAndTomorrow: String(localized: "Today and tomorrow")
            case .week: String(localized: "Next 7 days")
            }
        }

        /// Where the window ends, from `now`.
        func end(from now: Date, calendar: Calendar = .current) -> Date {
            let today = calendar.startOfDay(for: now)
            let days: Int
            switch self {
            case .today: days = 1
            case .todayAndTomorrow: days = 2
            case .week: days = 7
            }
            return calendar.date(byAdding: .day, value: days, to: today) ?? now.addingTimeInterval(Double(days) * 86_400)
        }
    }

    /// The next meeting in the notch: not at all, as a glyph, or with its
    /// title.
    enum NotchStyle: String, CaseIterable, Identifiable, Sendable {
        case off
        case icon
        case title

        var id: String { rawValue }

        var title: String {
            switch self {
            case .off: String(localized: "Off")
            case .icon: String(localized: "Icon")
            case .title: String(localized: "Title")
            }
        }
    }

    // MARK: - Values

    private static var defaults: UserDefaults { .standard }

    static var isEnabled: Bool {
        get { defaults.bool(forKey: enabledKey) }
        set { defaults.set(newValue, forKey: enabledKey) }
    }

    static var leadMinutes: Int {
        let stored = defaults.object(forKey: leadMinutesKey) as? Int ?? defaultLeadMinutes
        return leadMinuteChoices.contains(stored) ? stored : defaultLeadMinutes
    }

    static var leadTime: TimeInterval { TimeInterval(leadMinutes * 60) }

    static var upcomingCount: Int {
        let stored = defaults.object(forKey: upcomingCountKey) as? Int ?? defaultUpcomingCount
        return upcomingCountChoices.contains(stored) ? stored : defaultUpcomingCount
    }

    static var span: Span {
        Span(rawValue: defaults.string(forKey: rangeKey) ?? "") ?? .today
    }

    static var onlyWithLinks: Bool { defaults.bool(forKey: onlyWithLinksKey) }

    static var excludedCalendarIDs: Set<String> {
        Set(defaults.stringArray(forKey: excludedCalendarsKey) ?? [])
    }

    static func setCalendar(_ id: String, included: Bool) {
        var excluded = excludedCalendarIDs
        if included { excluded.remove(id) } else { excluded.insert(id) }
        defaults.set(excluded.sorted(), forKey: excludedCalendarsKey)
    }

    static var opensNativeApps: Bool {
        defaults.object(forKey: nativeAppsKey) as? Bool ?? true
    }

    static var browserBundleID: String {
        defaults.string(forKey: browserKey) ?? ""
    }

    static var autoJoins: Bool { defaults.bool(forKey: autoJoinKey) }

    static var autoJoinAsks: Bool {
        defaults.object(forKey: autoJoinAsksKey) as? Bool ?? true
    }

    static var checksCamera: Bool { defaults.bool(forKey: cameraCheckKey) }

    static var notchStyle: NotchStyle {
        NotchStyle(rawValue: defaults.string(forKey: notchKey) ?? "") ?? .off
    }

    static var cameraMirrors: Bool {
        get { defaults.object(forKey: cameraMirrorKey) as? Bool ?? true }
        set { defaults.set(newValue, forKey: cameraMirrorKey) }
    }

    static var cameraDeviceID: String? {
        get {
            let stored = defaults.string(forKey: cameraDeviceKey) ?? ""
            return stored.isEmpty ? nil : stored
        }
        set { defaults.set(newValue ?? "", forKey: cameraDeviceKey) }
    }

    /// The keys `Snapshot` reads besides `enabledKey`: what Meetings follows
    /// while it is on. A value added to `Snapshot` adds its key here.
    static let snapshotKeys: [String] = [
        leadMinutesKey,
        rangeKey,
        onlyWithLinksKey,
        excludedCalendarsKey,
        autoJoinKey,
        notchKey,
    ]

    /// Every value the meetings list and its schedule depend on, so a write
    /// to one of their keys only reloads when one of these moved.
    struct Snapshot: Equatable {
        var isEnabled: Bool
        var leadMinutes: Int
        var span: Span
        var onlyWithLinks: Bool
        var excludedCalendarIDs: Set<String>
        var autoJoins: Bool
        var notchStyle: NotchStyle

        static var current: Snapshot {
            Snapshot(
                isEnabled: ThunderstormMeetingsSettings.isEnabled,
                leadMinutes: ThunderstormMeetingsSettings.leadMinutes,
                span: ThunderstormMeetingsSettings.span,
                onlyWithLinks: ThunderstormMeetingsSettings.onlyWithLinks,
                excludedCalendarIDs: ThunderstormMeetingsSettings.excludedCalendarIDs,
                autoJoins: ThunderstormMeetingsSettings.autoJoins,
                notchStyle: ThunderstormMeetingsSettings.notchStyle
            )
        }

        /// Whether going from `self` to `other` changes which meetings are
        /// read, rather than only when things happen to them.
        func needsFetch(comparedTo other: Snapshot) -> Bool {
            isEnabled != other.isEnabled
                || span != other.span
                || onlyWithLinks != other.onlyWithLinks
                || excludedCalendarIDs != other.excludedCalendarIDs
        }
    }
}
