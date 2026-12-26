import AllieKit
//
//  VelaMeetingScreens.swift
//  Droppy
//
//  The launcher's meeting screens.
//
//  - Meetings ("Show Today's Meetings"): every meeting from now to the end
//    of the chosen span, by day, searchable. ↑ ↓ move, Return joins (or
//    opens the event in Calendar), ⌘Return copies the call link, ⌘I shows
//    the details, ⌘O opens the event in Calendar.
//  - A meeting's details (⌘K "Show Details"): title, time, calendar,
//    where, the call, who is invited and how they answered, notes and
//    every link in them.
//

import AppKit
import Combine
import SwiftUI

// MARK: - Meetings

@MainActor
final class VelaMeetingsScreen: VelaScreen {
    static let screenID = "vela.meetings"

    @Published var selectedKey: String?
    private var meetingsObserver: AnyCancellable?

    init() {
        super.init(
            id: Self.screenID,
            title: String(localized: "vela.meetings", defaultValue: "Meetings"),
            symbolName: "calendar",
            searchPlaceholder: String(localized: "Search meetings…")
        )
        meetingsObserver = VelaMeetings.shared.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.objectWillChange.send() }
    }

    /// The meetings the search field lets through, by start.
    var items: [VelaMeeting] {
        let all = VelaMeetings.shared.current()
        let needle = VelaStringUtilities.normalized(query)
        guard !needle.isEmpty else { return all }
        var matches: [VelaMeeting] = []
        for meeting in all {
            let haystacks = [meeting.title, meeting.calendarTitle, meeting.location ?? "", meeting.service?.name ?? ""]
            for haystack in haystacks where VelaStringUtilities.normalized(haystack).contains(needle) {
                matches.append(meeting)
                break
            }
        }
        return matches
    }

    var current: VelaMeeting? {
        let items = self.items
        if let selectedKey {
            for meeting in items where meeting.key == selectedKey {
                return meeting
            }
        }
        return items.first
    }

    override func queryDidChange(_ query: String) {
        selectedKey = items.first?.key
    }

    override func makeBody() -> AnyView {
        AnyView(VelaMeetingsScreenView(screen: self, meetings: .shared))
    }

    override func handleKey(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        var step = 0
        if VelaKeyChord.nextRow.matches(event) || (event.keyCode == 125 && modifiers.isEmpty) { step = 1 }
        if VelaKeyChord.previousRow.matches(event) || (event.keyCode == 126 && modifiers.isEmpty) { step = -1 }
        guard step != 0 else { return false }
        let items = self.items
        guard !items.isEmpty else { return true }
        var index = 0
        if let key = current?.key {
            for (position, meeting) in items.enumerated() where meeting.key == key {
                index = position
            }
        }
        selectedKey = items[min(max(index + step, 0), items.count - 1)].key
        return true
    }

    override var actionsTitle: String? { current?.title }

    override var primaryAction: VelaMenuItem? {
        guard let meeting = current else { return nil }
        return VelaMeetingActions.primary(for: meeting)
    }

    override var actions: [VelaMenuItem] {
        guard let meeting = current else { return [] }
        return VelaMeetingActions.all(for: meeting, showsDetails: true)
    }
}

/// The same actions on every meeting screen, with the same chords as on a
/// meeting's row.
@MainActor
enum VelaMeetingActions {
    static func primary(for meeting: VelaMeeting) -> VelaMenuItem {
        VelaMenuItem(
            id: "open",
            title: meeting.hasLink ? String(localized: "Join Meeting") : String(localized: "Open in Calendar"),
            symbolName: meeting.hasLink ? "video.fill" : "calendar",
            shortcut: ["↵"]
        ) {
            VelaWindowController.shared.dismissForExternalAction {
                VelaMeetingLinks.join(meeting)
            }
        }
    }

    static func all(for meeting: VelaMeeting, showsDetails: Bool) -> [VelaMenuItem] {
        var items = [primary(for: meeting)]
        if meeting.hasLink {
            items.append(VelaMenuItem(
                id: "meetings.copyLink",
                title: String(localized: "Copy Meeting Link"),
                symbolName: "link",
                chord: VelaKeyChord(.returnKey, [.command])
            ) {
                VelaMeetingLinks.copyLink(meeting)
            })
        }
        if showsDetails {
            items.append(VelaMenuItem(
                id: "meetings.details",
                title: String(localized: "Show Details"),
                symbolName: "info.circle",
                chord: VelaKeyChord("i", [.command])
            ) {
                VelaWindowController.shared.push(VelaMeetingDetailScreen(meeting: meeting))
            })
        }
        if meeting.hasLink {
            items.append(VelaMenuItem(
                id: "meetings.openInCalendar",
                title: String(localized: "Open in Calendar"),
                symbolName: "calendar",
                chord: VelaKeyChord("o", [.command])
            ) {
                VelaWindowController.shared.dismissForExternalAction {
                    VelaMeetingLinks.openInCalendar(meeting)
                }
            })
        }
        return items
    }

    /// A day's heading: Today, Tomorrow, or the date.
    static func dayTitle(for date: Date, now: Date = Date()) -> String {
        let calendar = Calendar.current
        if calendar.isDate(date, inSameDayAs: now) { return String(localized: "Today") }
        if calendar.isDateInTomorrow(date) { return String(localized: "Tomorrow") }
        return date.formatted(.dateTime.weekday(.wide).day().month(.wide))
    }
}

private struct VelaMeetingsScreenView: View {
    @ObservedObject var screen: VelaMeetingsScreen
    @ObservedObject var meetings: VelaMeetings

    private typealias Style = VelaStyle

    private struct Day: Identifiable {
        let id: Date
        let title: String
        var meetings: [VelaMeeting]
    }

    var body: some View {
        let items = screen.items
        let selectedKey = screen.current?.key
        if items.isEmpty {
            VelaEmptyResults(
                text: emptyText,
                symbolName: "calendar"
            )
            .padding(.bottom, Style.Metric.footerHeight)
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(days(of: items).enumerated()), id: \.element.id) { index, day in
                            VelaSectionHeader(title: day.title, isFirst: index == 0)
                            ForEach(day.meetings) { meeting in
                                VelaLauncherRow(
                                    result: VelaMeetingRow.result(for: meeting),
                                    isSelected: meeting.key == selectedKey
                                )
                                .id(meeting.key)
                                .onTapGesture(count: 2) {
                                    VelaMeetingActions.primary(for: meeting).action()
                                }
                                .simultaneousGesture(TapGesture().onEnded { screen.selectedKey = meeting.key })
                            }
                        }
                    }
                    .padding(.horizontal, Style.Gap.standard)
                    .padding(.top, Style.Gap.tight)
                    .padding(.bottom, Style.Metric.footerHeight + Style.Gap.standard)
                }
                .scrollIndicators(.hidden)
                .onChange(of: screen.selectedKey) { _, key in
                    guard let key else { return }
                    proxy.scrollTo(key)
                }
            }
        }
    }

    private var emptyText: String {
        if !screen.query.isEmpty { return String(localized: "No meetings match.") }
        switch meetings.access {
        case .denied where !VelaMeetingsAccess.canRead:
            return String(localized: "Vela can't read your calendars")
        default:
            return String(localized: "No meetings coming up")
        }
    }

    private func days(of items: [VelaMeeting]) -> [Day] {
        let calendar = Calendar.current
        let now = Date()
        var days: [Day] = []
        for meeting in items {
            // A meeting under way belongs to today, whenever it began.
            let day = calendar.startOfDay(for: max(meeting.start, now))
            if let last = days.indices.last, days[last].id == day {
                days[last].meetings.append(meeting)
            } else {
                days.append(Day(id: day, title: VelaMeetingActions.dayTitle(for: day, now: now), meetings: [meeting]))
            }
        }
        return days
    }
}

// MARK: - Details

@MainActor
final class VelaMeetingDetailScreen: VelaScreen {
    static let screenID = "vela.meetingDetails"

    private let key: String?
    /// What the screen opened on, in case the meeting leaves the list (it
    /// ended) while it is showing.
    private let opened: VelaMeeting?
    private var meetingsObserver: AnyCancellable?

    init(meeting: VelaMeeting?) {
        key = meeting?.key
        opened = meeting
        super.init(
            id: Self.screenID,
            title: meeting?.title ?? String(localized: "vela.meetings", defaultValue: "Meetings"),
            symbolName: meeting?.hasLink == true ? "video.fill" : "calendar"
        )
        meetingsObserver = VelaMeetings.shared.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.objectWillChange.send() }
    }

    var meeting: VelaMeeting? {
        if let key, let live = VelaMeetings.shared.meeting(forKey: key) { return live }
        return opened
    }

    override var usesSearchField: Bool { false }

    override func makeBody() -> AnyView {
        AnyView(VelaMeetingDetailView(screen: self))
    }

    override var actionsTitle: String? { meeting?.title }

    override var primaryAction: VelaMenuItem? {
        guard let meeting else { return nil }
        return VelaMeetingActions.primary(for: meeting)
    }

    override var actions: [VelaMenuItem] {
        guard let meeting else { return [] }
        return VelaMeetingActions.all(for: meeting, showsDetails: false)
    }
}

private struct VelaMeetingDetailView: View {
    @ObservedObject var screen: VelaMeetingDetailScreen

    private typealias Style = VelaStyle
    private static let attendeeLimit = 40

    var body: some View {
        if let meeting = screen.meeting {
            ScrollView {
                VStack(alignment: .leading, spacing: Style.Gap.loose) {
                    header(meeting)
                    if let location = meeting.location {
                        section(String(localized: "Location")) {
                            Text(verbatim: location)
                                .font(Style.Fonts.listTitle)
                                .foregroundStyle(Style.Ink.primary)
                                .textSelection(.enabled)
                        }
                    }
                    if let link = meeting.joinURL {
                        section(meeting.service?.name ?? String(localized: "Meeting")) {
                            linkRow(link)
                        }
                    }
                    if !meeting.attendees.isEmpty {
                        section(String(localized: "Invitees")) {
                            attendees(meeting.attendees)
                        }
                    }
                    if let notes = meeting.notes {
                        section(String(localized: "Notes")) {
                            Text(verbatim: notes)
                                .font(Style.Fonts.listTitle)
                                .foregroundStyle(Style.Ink.secondary)
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    if !meeting.links.isEmpty {
                        section(String(localized: "Links")) {
                            VStack(alignment: .leading, spacing: Style.Gap.tight) {
                                ForEach(meeting.links, id: \.self) { link in
                                    linkRow(link)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, Style.Gap.wide)
                .padding(.top, Style.Gap.standard)
                .padding(.bottom, Style.Metric.footerHeight + Style.Gap.loose)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .scrollIndicators(.hidden)
        } else {
            VelaEmptyResults(text: String(localized: "No meetings coming up"), symbolName: "calendar")
                .padding(.bottom, Style.Metric.footerHeight)
        }
    }

    private func header(_ meeting: VelaMeeting) -> some View {
        HStack(alignment: .top, spacing: Style.Gap.relaxed) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(color(of: meeting))
                .frame(width: 4)
            VStack(alignment: .leading, spacing: Style.Gap.hair) {
                Text(verbatim: meeting.title)
                    .font(.system(size: Style.scaled(17), weight: .semibold))
                    .foregroundStyle(Style.Ink.primary)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                Text(verbatim: VelaMeetingRow.timeRange(start: meeting.start, end: meeting.end)
                     + " · " + VelaMeetingRow.countdown(to: meeting.start, end: meeting.end))
                    .font(Style.Fonts.listTitle)
                    .foregroundStyle(Style.Ink.secondary)
                if !meeting.calendarTitle.isEmpty {
                    Text(verbatim: meeting.calendarTitle)
                        .font(Style.Fonts.listAccessory)
                        .foregroundStyle(Style.Ink.tertiary)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func section<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: Style.Gap.tight) {
            Text(verbatim: title)
                .font(Style.Fonts.sectionTitle)
                .foregroundStyle(Style.Ink.tertiary)
            content()
        }
    }

    private func linkRow(_ link: URL) -> some View {
        Button {
            VelaWindowController.shared.dismissForExternalAction {
                NSWorkspace.shared.open(link)
            }
        } label: {
            Text(verbatim: link.absoluteString)
                .font(Style.Fonts.listTitle)
                .foregroundStyle(Color.accentColor)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .buttonStyle(.plain)
        .help(link.absoluteString)
    }

    private func attendees(_ attendees: [VelaMeeting.Attendee]) -> some View {
        VStack(alignment: .leading, spacing: Style.Gap.tight) {
            ForEach(Array(attendees.prefix(Self.attendeeLimit).enumerated()), id: \.offset) { _, attendee in
                HStack(spacing: Style.Gap.snug) {
                    Image(systemName: symbol(for: attendee.status))
                        .font(.system(size: Style.scaled(11), weight: .semibold))
                        .foregroundStyle(tint(for: attendee.status))
                        .frame(width: Style.scaled(14))
                        .accessibilityLabel(Text(verbatim: statusLabel(for: attendee.status)))
                    Text(verbatim: attendee.name)
                        .font(Style.Fonts.listTitle)
                        .foregroundStyle(Style.Ink.primary)
                        .lineLimit(1)
                    if attendee.isOrganizer {
                        Text(verbatim: String(localized: "Organizer"))
                            .font(Style.Fonts.listAccessory)
                            .foregroundStyle(Style.Ink.tertiary)
                    }
                }
            }
            if attendees.count > Self.attendeeLimit {
                Text(verbatim: String(localized: "and \(attendees.count - Self.attendeeLimit) more"))
                    .font(Style.Fonts.listAccessory)
                    .foregroundStyle(Style.Ink.tertiary)
            }
        }
    }

    private func color(of meeting: VelaMeeting) -> Color {
        meeting.colorHex.flatMap { NSColor(hex: $0) }.map(Color.init(nsColor:)) ?? Color.accentColor
    }

    private func symbol(for status: VelaMeeting.Attendee.Status) -> String {
        switch status {
        case .accepted: "checkmark.circle.fill"
        case .declined: "xmark.circle.fill"
        case .tentative: "questionmark.circle.fill"
        case .pending, .unknown: "circle.dotted"
        }
    }

    private func tint(for status: VelaMeeting.Attendee.Status) -> Color {
        switch status {
        case .accepted: .green
        case .declined: .red
        case .tentative: .orange
        case .pending, .unknown: Style.Ink.tertiary
        }
    }

    private func statusLabel(for status: VelaMeeting.Attendee.Status) -> String {
        switch status {
        case .accepted: String(localized: "Going")
        case .declined: String(localized: "Not going")
        case .tentative: String(localized: "Maybe")
        case .pending, .unknown: String(localized: "No answer yet")
        }
    }
}
