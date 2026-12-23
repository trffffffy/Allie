import AppKit
import EventKit
import Observation
import SwiftUI

/// The next calendar event, as shown in the closed notch.
struct UpcomingEvent: Equatable {
    let id: String
    let title: String
    let start: Date
    let color: Color
}

/// An event on the Calendar page.
struct CalendarEntry: Equatable, Identifiable {
    let id: String
    let title: String
    let start: Date
    let end: Date
    let isAllDay: Bool
    let color: Color
}

/// Plain values copied off EventKit objects before crossing back to the main actor.
private struct CalendarEventSnapshot: Sendable {
    let id: String
    let title: String
    let start: Date
    let end: Date
    let isAllDay: Bool
    let red: Double
    let green: Double
    let blue: Double
    let alpha: Double

    var color: Color { Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha) }
}

/// Owns one EventKit store and confines all of its synchronous work to a serial background queue.
/// Apple documents `events(matching:)` as synchronous and recommends running it off the main thread.
private final class CalendarEventReader: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.allie.calendar-events", qos: .userInitiated)
    private var store: EKEventStore?

    func requestAccess(completion: @escaping @Sendable (Bool) -> Void) {
        queue.async { [self] in
            eventStore.requestFullAccessToEvents { granted, _ in completion(granted) }
        }
    }

    func fetch(from start: Date, through end: Date,
               completion: @escaping @Sendable ([CalendarEventSnapshot]) -> Void) {
        queue.async { [self] in
            let eventStore = self.eventStore
            let predicate = eventStore.predicateForEvents(withStart: start, end: end, calendars: nil)
            let events = eventStore.events(matching: predicate)
                .compactMap(Self.snapshot)
                .sorted { $0.start < $1.start }
            completion(events)
        }
    }

    private var eventStore: EKEventStore {
        if let store { return store }
        let store = EKEventStore()
        self.store = store
        return store
    }

    private static func snapshot(_ event: EKEvent) -> CalendarEventSnapshot? {
        guard event.status != .canceled,
              !declined(event),
              let start = event.startDate,
              let end = event.endDate else { return nil }

        let eventColor = (event.calendar?.color ?? .systemBlue).usingColorSpace(.sRGB) ?? .systemBlue
        return CalendarEventSnapshot(
            id: event.eventIdentifier ?? UUID().uuidString,
            title: event.title ?? "Event",
            start: start,
            end: end,
            isAllDay: event.isAllDay,
            red: eventColor.redComponent,
            green: eventColor.greenComponent,
            blue: eventColor.blueComponent,
            alpha: eventColor.alphaComponent
        )
    }

    private static func declined(_ event: EKEvent) -> Bool {
        event.attendees?.first(where: \.isCurrentUser)?.participantStatus == .declined
    }
}

/// Calendar data for the notch: the event about to start (for Up Next in the closed notch) and the
/// rest of today (for the Calendar page). Wakes only at the moments that matter (an event coming
/// within notice, an event ending, midnight) and whenever the calendar database changes. Does
/// nothing until Calendar access has been granted and one of the features is turned on.
@Observable
final class CalendarMonitor {
    /// Up Next starts this long before an event (from Settings) and lasts this long after it starts.
    static let lingerAfterStart: TimeInterval = 5 * 60

    private(set) var access = EKEventStore.authorizationStatus(for: .event)
    /// Today's events that haven't ended yet, all-day ones first.
    private(set) var today: [CalendarEntry] = []
    /// Tomorrow's first timed event, when nothing timed is left today.
    private(set) var tomorrow: CalendarEntry?
    var onChange: ((UpcomingEvent?) -> Void)?

    @ObservationIgnored private let reader = CalendarEventReader()
    @ObservationIgnored private var wakeUp: Timer?
    @ObservationIgnored private var storeObserver: NSObjectProtocol?
    @ObservationIgnored private var current: UpcomingEvent?
    @ObservationIgnored private var calculationID = 0

    init() {
        // EventKit posts this notification for its active stores; querying after the notification
        // is still serialized through CalendarEventReader.
        storeObserver = NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: nil,
                                                               queue: .main) { [weak self] _ in
            self?.recalculate()
        }
        // Only the settings are read inside the tracking closure; recalculating happens outside it,
        // so the state it updates doesn't feed back into the tracking.
        trackChanges { [weak self] in
            let settings = AppSettings.shared
            _ = (settings.calendarActivity, settings.calendarPage, settings.calendarLeadMinutes)
            DispatchQueue.main.async { self?.recalculate() }
        }
    }

    var hasAccess: Bool { access == .fullAccess }

    /// Asks for Calendar access (macOS shows its prompt the first time) and starts if granted.
    func requestAccess(completion: @escaping @MainActor (Bool) -> Void) {
        reader.requestAccess { [weak self] granted in
            Task { @MainActor in
                self?.recalculate()
                completion(granted)
            }
        }
    }

    func refreshAccess() {
        let status = EKEventStore.authorizationStatus(for: .event)
        if status != access { access = status }
    }

    func recalculate(includeHomeWidget: Bool = false) {
        wakeUp?.invalidate()
        wakeUp = nil
        refreshAccess()
        let settings = AppSettings.shared
        calculationID &+= 1
        let requestID = calculationID

        guard hasAccess, settings.calendarActivity || settings.calendarPage || includeHomeWidget else {
            publish(nil)
            setPage(today: [], tomorrow: nil)
            return
        }

        let now = Date()
        let calendar = Calendar.current
        let startOfToday = calendar.startOfDay(for: now)
        let endOfToday = calendar.date(byAdding: .day, value: 1, to: startOfToday) ?? now.addingTimeInterval(86_400)
        let endOfTomorrow = calendar.date(byAdding: .day, value: 2, to: startOfToday) ?? now.addingTimeInterval(172_800)
        let showActivity = settings.calendarActivity
        let showCalendarPage = settings.calendarPage
        let lead = TimeInterval(settings.calendarLeadMinutes * 60)

        reader.fetch(from: startOfToday, through: endOfTomorrow) { [weak self] events in
            Task { @MainActor [weak self] in
                guard let self, self.calculationID == requestID else { return }
                self.apply(events, now: now, endOfToday: endOfToday,
                           showActivity: showActivity, showCalendarPage: showCalendarPage, lead: lead)
            }
        }
    }

    /// Fills in the page with fixed events, for snapshots.
    func loadSample(today: [CalendarEntry], tomorrow: CalendarEntry?) {
        calculationID &+= 1
        access = .fullAccess
        setPage(today: today, tomorrow: tomorrow)
    }

    private func apply(_ events: [CalendarEventSnapshot], now: Date, endOfToday: Date,
                       showActivity: Bool, showCalendarPage: Bool, lead: TimeInterval) {
        var wakeTimes: [Date] = []

        // Up Next, in the closed notch.
        if showActivity {
            let timed = events.filter { !$0.isAllDay }
            if let showing = timed.first(where: {
                $0.start.addingTimeInterval(-lead) <= now && now < $0.start.addingTimeInterval(Self.lingerAfterStart)
            }) {
                publish(UpcomingEvent(id: showing.id, title: showing.title, start: showing.start, color: showing.color))
                wakeTimes.append(showing.start.addingTimeInterval(Self.lingerAfterStart))
            } else {
                publish(nil)
                if let next = timed.first(where: { $0.start.addingTimeInterval(-lead) > now }) {
                    wakeTimes.append(next.start.addingTimeInterval(-lead))
                }
            }
        } else {
            publish(nil)
        }

        // The Calendar page.
        if showCalendarPage {
            let remaining = events.filter { $0.start < endOfToday && $0.end > now }
            let entries = remaining.filter(\.isAllDay) + remaining.filter { !$0.isAllDay }
            let laterToday = remaining.contains { !$0.isAllDay }
            let firstTomorrow = laterToday ? nil : events.first { !$0.isAllDay && $0.start >= endOfToday }
            setPage(today: entries.map(Self.entry), tomorrow: firstTomorrow.map(Self.entry))
            wakeTimes.append(endOfToday)
            if let soonestEnd = remaining.filter({ !$0.isAllDay }).map(\.end).min() { wakeTimes.append(soonestEnd) }
        } else {
            setPage(today: [], tomorrow: nil)
        }

        if let next = wakeTimes.filter({ $0 > now }).min() { schedule(at: next) }
    }

    private func setPage(today: [CalendarEntry], tomorrow: CalendarEntry?) {
        if today != self.today { self.today = today }
        if tomorrow != self.tomorrow { self.tomorrow = tomorrow }
    }

    private func schedule(at date: Date) {
        let timer = Timer(fire: date.addingTimeInterval(1), interval: 0, repeats: false) { [weak self] _ in
            self?.recalculate()
        }
        timer.tolerance = 5
        RunLoop.main.add(timer, forMode: .common)
        wakeUp = timer
    }

    private func publish(_ event: UpcomingEvent?) {
        guard event != current else { return }
        current = event
        onChange?(event)
    }

    private static func entry(_ event: CalendarEventSnapshot) -> CalendarEntry {
        CalendarEntry(id: event.id, title: event.title, start: event.start, end: event.end,
                      isAllDay: event.isAllDay, color: event.color)
    }
}
