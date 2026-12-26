import DroppyKit
//
//  ThunderstormMeetings.swift
//  Droppy
//
//  The meetings the launcher shows, and the one clock they run on.
//
//  Read from the Mac's calendars (EventKit, on a background task) and from
//  Google Calendar when it is connected in Droppy (what the To Do droplet
//  last synced; nothing is fetched from Google here). Skipped: cancelled
//  events, events the person declined, all-day and day-long events, and
//  events that have ended. The same meeting in two calendars is one row
//  (`CalendarOccurrenceIdentity`).
//
//  Nothing polls. The list is read again when a calendar changes, the day
//  or the clock changes, the Mac wakes, or a setting that decides what is
//  read changes. Between those, ONE sleeping task wakes at the next moment
//  something happens to a meeting: its join card appears (lead time before
//  it starts), it starts (auto-join), it ends (its card goes). Waking, it
//  does that one thing and sleeps until the next.
//
//  Nothing is logged: meeting titles, calendars, links and attendees are
//  the most private things this feature sees.
//

import AppKit
import Combine
import EventKit
import Foundation
import Observation
import os

/// A calendar the Meetings page can switch on and off.
struct ThunderstormMeetingCalendar: Identifiable, Hashable, Sendable {
    let id: String
    let title: String
    let colorHex: String?
    /// The account it belongs to ("iCloud", an address, "Google").
    let account: String
}

/// EventKit's store is safe to read from any thread; this box lets one
/// travel to the background read.
private final class ThunderstormEventStoreBox: @unchecked Sendable {
    let store = EKEventStore()
}

@MainActor
final class ThunderstormMeetings: ObservableObject {
    static let shared = ThunderstormMeetings()

    enum Access: Equatable {
        case granted
        case notAsked
        case denied
    }

    /// Timed meetings from now to the end of the chosen span, by start.
    @Published private(set) var meetings: [ThunderstormMeeting] = []
    /// Every calendar on this Mac, and Google's when connected.
    @Published private(set) var calendars: [ThunderstormMeetingCalendar] = []
    @Published private(set) var access: Access = .notAsked

    /// How long after a meeting starts auto-join still opens it (a Mac that
    /// woke a moment late).
    static let autoJoinGrace: TimeInterval = 120

    private var storeBox: ThunderstormEventStoreBox?
    private var isStarted = false
    private var observers: [NSObjectProtocol] = []
    private var workspaceObservers: [NSObjectProtocol] = []
    private var distributedObservers: [NSObjectProtocol] = []
    /// The Meetings switch, followed always: one key, and nothing else in
    /// Droppy's defaults reaches Meetings while it is off.
    private var enabledObserver: DroppyDefaultsKeyObserver?
    /// The rest of what Meetings reads (`ThunderstormMeetingsSettings
    /// .snapshotKeys`), followed only while Meetings is on.
    private var settingsObserver: DroppyDefaultsKeyObserver?
    private let settingsSignal = ThunderstormMeetingsSettingsSignal()
    private var storeChangeTask: Task<Void, Never>?
    private var wakeTask: Task<Void, Never>?
    private var attendanceTask: Task<Void, Never>?
    private var fetchGeneration = 0
    private var snapshot = ThunderstormMeetingsSettings.Snapshot.current
    private var wasActive = false
    /// Auto-join only opens meetings that start while it is watching, so a
    /// relaunch in the middle of a meeting never opens it again.
    private var watchingSince = Date()
    /// Meetings announced in the notch this session.
    private var announced: Set<String> = []
    private var isTrackingGoogle = false

    private init() {}

    /// Whether meetings are read at all: Thunderstorm on, which reads the
    /// license gate too (`ThunderstormWindowController.isOn`), and Meetings
    /// on. Unlicensed, no calendar is read, announced or auto-joined.
    var isActive: Bool {
        ThunderstormMeetingsSettings.isEnabled && ThunderstormWindowController.isOn
    }

    // MARK: - Lifecycle

    /// Starts listening. Reads nothing while Meetings is off. Idempotent.
    ///
    /// Every observer hops into a main-actor task rather than doing its work
    /// in the notification's own callout: what follows filters and sorts with
    /// closures, which need a real Swift task context
    /// (`MainActorCalloutSafety`).
    func start() {
        guard !isStarted else { return }
        isStarted = true
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: .EKEventStoreChanged, object: nil, queue: .main) { _ in
            Task { @MainActor in ThunderstormMeetings.shared.scheduleStoreChangeReload() }
        })
        for name in [
            NSNotification.Name.NSCalendarDayChanged,
            NSNotification.Name.NSSystemClockDidChange,
            NSNotification.Name.NSSystemTimeZoneDidChange,
            Notification.Name.extensionStateChanged,
            OnboardingPermissionDriver.capabilityDidChangeNotification,
            // A lapsed license stops meetings, a restored one reads them
            // again (`isActive`).
            Notification.Name.licensedFeatureGateDidChange,
        ] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { _ in
                Task { @MainActor in ThunderstormMeetings.shared.reload() }
            })
        }
        // Only the keys Meetings reads, never every defaults write in
        // Droppy; and while Meetings is off, only its switch. A burst of
        // writes (a backup brought in) is one check.
        let signal = settingsSignal
        enabledObserver = DroppyDefaultsKeyObserver(keys: [ThunderstormMeetingsSettings.enabledKey]) {
            signal.fire()
        }
        followSettingsWhileEnabled()
        workspaceObservers.append(NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { _ in
            Task { @MainActor in ThunderstormMeetings.shared.reload() }
        })
        // Auto-join waits while the Mac is locked or its displays sleep
        // (`ThunderstormMeetingJoiner.isUnattended`); the person coming back
        // inside auto-join's grace still gets the meeting.
        for name in [NSWorkspace.screensDidWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            workspaceObservers.append(NSWorkspace.shared.notificationCenter.addObserver(
                forName: name,
                object: nil,
                queue: .main
            ) { _ in
                Task { @MainActor in ThunderstormMeetings.shared.attendanceDidChange() }
            })
        }
        distributedObservers.append(DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.screenIsUnlocked"),
            object: nil,
            queue: .main
        ) { _ in
            Task { @MainActor in ThunderstormMeetings.shared.attendanceDidChange() }
        })
        Task { @MainActor in ThunderstormMeetings.shared.reload() }
    }

    /// Follows the keys behind `ThunderstormMeetingsSettings.Snapshot` while
    /// Meetings is on, and lets go of them while it is off.
    private func followSettingsWhileEnabled() {
        if ThunderstormMeetingsSettings.isEnabled {
            guard settingsObserver == nil else { return }
            let signal = settingsSignal
            settingsObserver = DroppyDefaultsKeyObserver(keys: ThunderstormMeetingsSettings.snapshotKeys) {
                signal.fire()
            }
        } else {
            settingsObserver = nil
        }
    }

    /// The Mac was unlocked, or its displays woke: a meeting that started
    /// meanwhile, still inside auto-join's grace, is offered now. A moment
    /// later, so the session reports itself unlocked first, and once for the
    /// wake and the unlock that arrive together.
    private func attendanceDidChange() {
        guard isActive else { return }
        attendanceTask?.cancel()
        attendanceTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            let shared = ThunderstormMeetings.shared
            shared.attendanceTask = nil
            shared.runDueWork(now: Date())
        }
    }

    // MARK: - Reading

    /// Reads the meetings again, off the main thread.
    func reload() {
        fetchGeneration += 1
        let generation = fetchGeneration
        refreshAccess()

        let active = isActive
        if active, !wasActive { watchingSince = Date() }
        wasActive = active
        guard active else {
            wakeTask?.cancel()
            wakeTask = nil
            if !meetings.isEmpty {
                meetings = []
                notifyLauncher()
            }
            return
        }

        trackGoogleCalendar()
        let now = Date()
        let rangeEnd = ThunderstormMeetingsSettings.span.end(from: now)
        let excluded = ThunderstormMeetingsSettings.excludedCalendarIDs
        let onlyWithLinks = ThunderstormMeetingsSettings.onlyWithLinks
        let google = googleMeetings(now: now, rangeEnd: rangeEnd, excluded: excluded)
        let googleCalendars = googleCalendarChoices()
        let box: ThunderstormEventStoreBox? = access == .granted ? eventStore() : nil

        Task.detached(priority: .utility) {
            let local = box.map { ThunderstormMeetings.readCalendars(box: $0, now: now, rangeEnd: rangeEnd, excluded: excluded) }
            await MainActor.run {
                let shared = ThunderstormMeetings.shared
                guard generation == shared.fetchGeneration else { return }
                shared.apply(
                    local: local?.meetings ?? [],
                    localCalendars: local?.calendars ?? [],
                    google: google,
                    googleCalendars: googleCalendars,
                    onlyWithLinks: onlyWithLinks
                )
            }
        }
    }

    private func apply(
        local: [ThunderstormMeeting],
        localCalendars: [ThunderstormMeetingCalendar],
        google: [ThunderstormMeeting],
        googleCalendars: [ThunderstormMeetingCalendar],
        onlyWithLinks: Bool
    ) {
        // The Mac's copy first: it names the attendees.
        var seen = Set<String>()
        var merged: [ThunderstormMeeting] = []
        for meeting in local + google where seen.insert(meeting.key).inserted {
            merged.append(meeting)
        }
        if onlyWithLinks {
            merged = merged.filter(\.hasLink)
        }
        merged.sort { lhs, rhs in
            if lhs.start != rhs.start { return lhs.start < rhs.start }
            if lhs.end != rhs.end { return lhs.end < rhs.end }
            return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
        }

        let choices = localCalendars + googleCalendars
        if choices != calendars { calendars = choices }
        if merged != meetings {
            meetings = merged
            notifyLauncher()
        }
        announced.formIntersection(Set(merged.map(\.key)))
        runDueWork(now: Date())
        scheduleNextWake()
    }

    private func refreshAccess() {
        let next: Access
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: next = .granted
        case .notDetermined: next = .notAsked
        default: next = .denied
        }
        guard next != access else { return }
        // A store made before the grant can stay blind to it.
        if next == .granted { storeBox = nil }
        access = next
    }

    private func eventStore() -> ThunderstormEventStoreBox {
        if let storeBox { return storeBox }
        let box = ThunderstormEventStoreBox()
        storeBox = box
        return box
    }

    /// EventKit says "changed" several times for one edit (a sync, an
    /// alarm); one read follows the burst.
    private func scheduleStoreChangeReload() {
        guard isActive else { return }
        storeChangeTask?.cancel()
        storeChangeTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            ThunderstormMeetings.shared.reload()
        }
    }

    fileprivate func settingsMayHaveChanged() {
        followSettingsWhileEnabled()
        let current = ThunderstormMeetingsSettings.Snapshot.current
        guard current != snapshot else { return }
        let previous = snapshot
        snapshot = current
        if previous.needsFetch(comparedTo: current) {
            reload()
        } else {
            // The lead time moved: the join card and the clock move with it.
            notifyLauncher()
            scheduleNextWake()
        }
    }

    // MARK: - What the launcher shows

    // Plain loops: the launcher asks these from its key handling.

    func meeting(forKey key: String) -> ThunderstormMeeting? {
        for meeting in meetings where meeting.key == key {
            return meeting
        }
        return nil
    }

    /// The meetings whose join card is up: from the lead time before each
    /// starts until it ends. At most two (back-to-back calls).
    func joinCardMeetings(now: Date = Date()) -> [ThunderstormMeeting] {
        guard isActive else { return [] }
        let lead = ThunderstormMeetingsSettings.leadTime
        var due: [ThunderstormMeeting] = []
        for meeting in meetings where meeting.isInJoinWindow(at: now, lead: lead) {
            due.append(meeting)
            if due.count == 2 { break }
        }
        return due
    }

    /// Meetings that have not ended, by start.
    func current(now: Date = Date()) -> [ThunderstormMeeting] {
        guard isActive else { return [] }
        var current: [ThunderstormMeeting] = []
        for meeting in meetings where meeting.end > now {
            current.append(meeting)
        }
        return current
    }

    /// The meeting "Join Next Meeting" opens: one whose card is up, else
    /// the next to start.
    func nextToJoin(now: Date = Date()) -> ThunderstormMeeting? {
        if let due = joinCardMeetings(now: now).first { return due }
        for meeting in current(now: now) where meeting.start > now {
            return meeting
        }
        return nil
    }

    private func notifyLauncher() {
        // The launcher rebuilds its empty list (and re-runs a typed query)
        // on this, exactly as for a section switch.
        NotificationCenter.default.post(name: ThunderstormIdleListPreferences.didChange, object: nil)
    }

    // MARK: - The clock

    /// Sleeps until the next moment something happens to a meeting.
    private func scheduleNextWake() {
        wakeTask?.cancel()
        wakeTask = nil
        guard isActive else { return }
        let now = Date()
        let lead = ThunderstormMeetingsSettings.leadTime
        var next: Date?
        for meeting in meetings {
            for moment in [meeting.start.addingTimeInterval(-lead), meeting.start, meeting.end] where moment > now {
                if let soonest = next, soonest <= moment { continue }
                next = moment
            }
        }
        guard let next else { return }
        // A beat late on purpose, so the moment has passed when it wakes.
        let delay = next.timeIntervalSince(now) + 0.5
        wakeTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            ThunderstormMeetings.shared.momentReached()
        }
    }

    private func momentReached() {
        wakeTask = nil
        let now = Date()
        let remaining = meetings.filter { $0.end > now }
        if remaining != meetings { meetings = remaining }
        // A card appeared or went, or a countdown turned into "Now".
        notifyLauncher()
        runDueWork(now: now)
        scheduleNextWake()
    }

    /// What a moment asks for: a notch heads-up as a join card appears, and
    /// auto-join as a meeting starts. Each happens once per meeting.
    private func runDueWork(now: Date) {
        guard isActive else { return }
        let lead = ThunderstormMeetingsSettings.leadTime

        if ThunderstormMeetingsSettings.notchStyle != .off {
            for meeting in meetings where !announced.contains(meeting.key) {
                let cardTime = meeting.start.addingTimeInterval(-lead)
                // Only as the card appears, never for one already up when
                // Meetings was turned on.
                guard cardTime <= now, now < meeting.start, now.timeIntervalSince(cardTime) < 90 else { continue }
                announced.insert(meeting.key)
                ThunderstormMeetingNotch.announce(meeting)
                break
            }
        }

        guard ThunderstormMeetingsSettings.autoJoins, ThunderstormWindowController.isOn else { return }
        // Nobody can answer a locked Mac or a dark display: no question, no
        // camera light, nothing opened. The meeting is not marked joined, so
        // unlocking inside the grace still offers it (`attendanceDidChange`).
        guard !ThunderstormMeetingJoiner.isUnattended else { return }
        let due = meetings.filter { meeting in
            meeting.hasLink
                && meeting.start <= now
                && now < min(meeting.start.addingTimeInterval(Self.autoJoinGrace), meeting.end)
                && meeting.start >= watchingSince.addingTimeInterval(-5)
                && !hasJoined(meeting.key)
        }
        guard let first = due.first else { return }
        // Each opened once: meetings starting together are offered as one.
        for meeting in due { noteJoined(meeting.key) }
        Task { @MainActor in
            await ThunderstormMeetingJoiner.autoJoin(first)
        }
    }

    // MARK: - Joined once

    /// Records that `key` was joined (or offered), so auto-join leaves it.
    func noteJoined(_ key: String) {
        let defaults = UserDefaults.standard
        let now = Date().timeIntervalSince1970
        var ledger = defaults.dictionary(forKey: ThunderstormMeetingsSettings.joinedLedgerKey) as? [String: Double] ?? [:]
        ledger = ledger.filter { now - $0.value < 3 * 86_400 }
        ledger[key] = now
        defaults.set(ledger, forKey: ThunderstormMeetingsSettings.joinedLedgerKey)
    }

    func hasJoined(_ key: String) -> Bool {
        let ledger = UserDefaults.standard.dictionary(forKey: ThunderstormMeetingsSettings.joinedLedgerKey) as? [String: Double]
        return ledger?[key] != nil
    }

    // MARK: - Google Calendar

    /// Follows Google Calendar while it is connected in Droppy: a sync that
    /// brings new events reads the list again.
    private func trackGoogleCalendar() {
        guard !isTrackingGoogle else { return }
        isTrackingGoogle = true
        withObservationTracking {
            if GoogleCalendarAuthManager.shared.isConnected {
                _ = GoogleCalendarManager.shared.events.count
                _ = GoogleCalendarManager.shared.calendars.count
            }
        } onChange: {
            Task { @MainActor in
                let shared = ThunderstormMeetings.shared
                shared.isTrackingGoogle = false
                shared.reload()
            }
        }
    }

    private func googleMeetings(now: Date, rangeEnd: Date, excluded: Set<String>) -> [ThunderstormMeeting] {
        let auth = GoogleCalendarAuthManager.shared
        guard auth.isConnected else { return [] }
        let account = auth.accountEmail
        var found: [ThunderstormMeeting] = []
        for record in GoogleCalendarManager.shared.events {
            guard !record.isAllDay,
                  record.end > now, record.end > record.start, record.start < rangeEnd,
                  !excluded.contains(record.calendar.listID) else { continue }
            let shape = CalendarEventEligibility.Shape(isAllDay: false, start: record.start, end: record.end)
            guard !CalendarEventEligibility.isDaySpanning(shape) else { continue }
            let summary = (record.event.summary ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let notes = record.event.description.map(Self.plainText(fromHTML:))
            let joinURL = record.meetingURL.flatMap(URL.init(string:))
            found.append(ThunderstormMeeting(
                key: record.identifier,
                source: .google,
                title: summary.isEmpty ? String(localized: "Untitled") : summary,
                start: record.start,
                end: record.end,
                calendarID: record.calendar.listID,
                calendarTitle: record.calendar.title,
                colorHex: record.calendar.backgroundColor,
                location: Self.nonEmpty(record.event.location),
                notes: Self.nonEmpty(notes),
                joinURL: joinURL,
                links: Self.links(in: [record.event.location, notes], excluding: joinURL),
                attendees: [],
                calendarURL: record.event.htmlLink.flatMap(URL.init(string:)),
                googleAccount: (account?.isEmpty == false) ? account : nil
            ))
        }
        return found
    }

    private func googleCalendarChoices() -> [ThunderstormMeetingCalendar] {
        guard GoogleCalendarAuthManager.shared.isConnected else { return [] }
        var choices: [ThunderstormMeetingCalendar] = []
        for calendar in GoogleCalendarManager.shared.calendars {
            choices.append(ThunderstormMeetingCalendar(
                id: calendar.listID,
                title: calendar.title,
                colorHex: calendar.backgroundColor,
                account: "Google"
            ))
        }
        return choices
    }

    // MARK: - EventKit (background)

    nonisolated private static func readCalendars(
        box: ThunderstormEventStoreBox,
        now: Date,
        rangeEnd: Date,
        excluded: Set<String>
    ) -> (meetings: [ThunderstormMeeting], calendars: [ThunderstormMeetingCalendar]) {
        let store = box.store
        let all = store.calendars(for: .event)
        var choices: [ThunderstormMeetingCalendar] = []
        var selected: [EKCalendar] = []
        for calendar in all {
            choices.append(ThunderstormMeetingCalendar(
                id: calendar.calendarIdentifier,
                title: calendar.title,
                colorHex: hexString(calendar.cgColor),
                account: calendar.source?.title ?? ""
            ))
            if !excluded.contains(calendar.calendarIdentifier) {
                selected.append(calendar)
            }
        }
        choices.sort { lhs, rhs in
            if lhs.account != rhs.account {
                return lhs.account.localizedStandardCompare(rhs.account) == .orderedAscending
            }
            return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
        }
        guard !selected.isEmpty, rangeEnd > now else { return ([], choices) }

        // Every event that overlaps now to the end of the span, so a meeting
        // already under way is in it too.
        let predicate = store.predicateForEvents(withStart: now, end: rangeEnd, calendars: selected)
        var found: [(meeting: ThunderstormMeeting, isWritable: Bool)] = []
        for event in store.events(matching: predicate) {
            guard let meeting = meeting(from: event, now: now) else { continue }
            found.append((meeting, event.calendar?.allowsContentModifications ?? false))
        }
        let collapsed = CalendarOccurrenceIdentity.collapsingDuplicateCopies(
            found,
            key: { $0.meeting.key },
            rank: { CalendarOccurrenceIdentity.CopyRank(isWritable: $0.isWritable, calendarIdentifier: $0.meeting.calendarID) }
        )
        return (collapsed.map(\.meeting), choices)
    }

    nonisolated private static func meeting(from event: EKEvent, now: Date) -> ThunderstormMeeting? {
        guard let calendar = event.calendar,
              let start = event.startDate,
              let end = event.endDate,
              end > now, end > start,
              event.status != .canceled else { return nil }
        let shape = CalendarEventEligibility.Shape(isAllDay: event.isAllDay, start: start, end: end)
        guard !CalendarEventEligibility.isDaySpanning(shape) else { return nil }
        let participants = event.attendees ?? []
        if participants.contains(where: { $0.isCurrentUser && $0.participantStatus == .declined }) {
            return nil
        }

        let rawTitle = (event.title ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let identity = CalendarOccurrenceIdentity.EventIdentity(
            externalUID: event.calendarItemExternalIdentifier,
            eventIdentifier: event.eventIdentifier,
            localIdentifier: event.calendarItemIdentifier,
            calendarIdentifier: calendar.calendarIdentifier,
            start: start
        )
        let joinURL = MeetingLinkEventKitBridge.meetingURLString(for: event).flatMap(URL.init(string:))
        let notes = nonEmpty(event.notes)
        let location = nonEmpty(event.location)

        let organizerURL = event.organizer?.url
        var attendees: [ThunderstormMeeting.Attendee] = participants.map { participant in
            ThunderstormMeeting.Attendee(
                name: displayName(of: participant),
                status: status(of: participant.participantStatus),
                isOrganizer: participant.url == organizerURL || participant.participantRole == .chair,
                isCurrentUser: participant.isCurrentUser
            )
        }
        if let organizer = event.organizer, !participants.contains(where: { $0.url == organizer.url }) {
            attendees.insert(ThunderstormMeeting.Attendee(
                name: displayName(of: organizer),
                status: .accepted,
                isOrganizer: true,
                isCurrentUser: organizer.isCurrentUser
            ), at: 0)
        }

        let source = calendar.source?.title ?? ""
        let googleAccount: String? = source.contains("@")
            ? source
            : (calendar.title.contains("@") ? calendar.title : nil)

        return ThunderstormMeeting(
            key: CalendarOccurrenceIdentity.occurrenceKey(for: identity),
            source: .calendar,
            title: rawTitle.isEmpty ? String(localized: "Untitled") : rawTitle,
            start: start,
            end: end,
            calendarID: calendar.calendarIdentifier,
            calendarTitle: calendar.title,
            colorHex: hexString(calendar.cgColor),
            location: location,
            notes: notes,
            joinURL: joinURL,
            links: links(in: [event.url?.absoluteString, location, notes], excluding: joinURL),
            attendees: attendees,
            calendarURL: calendarLink(baseIdentifier: CalendarOccurrenceIdentity.baseIdentifier(for: identity), start: start),
            googleAccount: googleAccount
        )
    }

    nonisolated private static func displayName(of participant: EKParticipant) -> String {
        let name = (participant.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { return name }
        let address = participant.url.absoluteString
        return address.lowercased().hasPrefix("mailto:") ? String(address.dropFirst("mailto:".count)) : address
    }

    nonisolated private static func status(of status: EKParticipantStatus) -> ThunderstormMeeting.Attendee.Status {
        switch status {
        case .accepted: return .accepted
        case .declined: return .declined
        case .tentative: return .tentative
        case .pending: return .pending
        default: return .unknown
        }
    }

    /// Calendar's own link to one occurrence: `ical://ekevent/<start>/<id>`.
    nonisolated private static func calendarLink(baseIdentifier: String, start: Date) -> URL? {
        guard !baseIdentifier.isEmpty else { return nil }
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/?")
        let path = baseIdentifier
            .split(separator: "/", omittingEmptySubsequences: false)
            .map { String($0).addingPercentEncoding(withAllowedCharacters: allowed) ?? String($0) }
            .joined(separator: "/")
        var components = URLComponents()
        components.scheme = "ical"
        components.host = "ekevent"
        components.percentEncodedPath = "/\(calendarLinkDateFormatter.string(from: start))/\(path)"
        components.queryItems = [
            URLQueryItem(name: "method", value: "show"),
            URLQueryItem(name: "options", value: "more"),
        ]
        return components.url
    }

    nonisolated(unsafe) private static let calendarLinkDateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMdd'T'HHmmss'Z'"
        return formatter
    }()

    // MARK: - Text helpers

    nonisolated static func nonEmpty(_ text: String?) -> String? {
        guard let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else { return nil }
        return trimmed
    }

    /// Every web link in `texts`, once each, the call link left out.
    nonisolated static func links(in texts: [String?], excluding joinURL: URL?) -> [URL] {
        guard let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) else { return [] }
        var seen = Set<String>()
        if let joinURL { seen.insert(joinURL.absoluteString.lowercased()) }
        var found: [URL] = []
        for text in texts.compactMap({ $0 }) where !text.isEmpty {
            let range = NSRange(text.startIndex..., in: text)
            for match in detector.matches(in: text, options: [], range: range) {
                guard let url = match.url,
                      let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http",
                      seen.insert(url.absoluteString.lowercased()).inserted else { continue }
                found.append(url)
                if found.count >= 12 { return found }
            }
        }
        return found
    }

    /// Google Calendar descriptions arrive as light HTML: line breaks and
    /// links kept as text, tags dropped.
    nonisolated static func plainText(fromHTML html: String) -> String {
        guard html.contains("<") else { return html }
        var text = html
        for lineBreak in ["<br>", "<br/>", "<br />", "</p>", "</div>", "</li>"] {
            text = text.replacingOccurrences(of: lineBreak, with: "\n", options: .caseInsensitive)
        }
        // A link's address, not just its words, so it can still be found.
        text = text.replacingOccurrences(
            of: #"<a[^>]*href\s*=\s*"([^"]*)"[^>]*>(.*?)</a>"#,
            with: "$2 ($1)",
            options: [.regularExpression, .caseInsensitive]
        )
        text = text.replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
        return MeetingLinkExtractor.decodeHTMLEntities(text)
    }

    nonisolated static func hexString(_ color: CGColor?) -> String? {
        guard let color,
              let sRGB = CGColorSpace(name: CGColorSpace.sRGB),
              let converted = color.converted(to: sRGB, intent: .defaultIntent, options: nil),
              let components = converted.components, components.count >= 3 else { return nil }
        func byte(_ value: CGFloat) -> Int { Int((min(max(value, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", byte(components[0]), byte(components[1]), byte(components[2]))
    }
}

/// Hands a burst of defaults writes to Meetings as one main-actor check.
/// Key-value observing reports on the thread that wrote, once per write; the
/// first write of a burst schedules the check and the rest find it pending.
private final class ThunderstormMeetingsSettingsSignal: Sendable {
    private let isPending = OSAllocatedUnfairLock(initialState: false)

    func fire() {
        let schedules = isPending.withLock { pending -> Bool in
            guard !pending else { return false }
            pending = true
            return true
        }
        guard schedules else { return }
        Task { @MainActor in
            // Cleared first: a write landing during the check schedules the
            // next one, and the check reads every value fresh.
            self.isPending.withLock { $0 = false }
            ThunderstormMeetings.shared.settingsMayHaveChanged()
        }
    }
}
