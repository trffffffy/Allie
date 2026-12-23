import DroppyKit
//
//  ThunderstormMeetingsSettingsPage.swift
//  Droppy
//
//  Settings, Thunderstorm, Meetings and camera: turning Meetings on (Droppy
//  asks before macOS does), what the launcher shows, which calendars, how
//  calls open, auto-join and the camera check, the notch card, and the
//  camera's mirror. Every hotkey is on the Shortcuts page. A category page
//  of Thunderstorm's droplet page (`ThunderstormSettingsPages`), so a
//  native Form: a `Group` of sections.
//

import AppKit
import SwiftUI

struct ThunderstormMeetingsSettingsPage: View {
    private typealias Prefs = ThunderstormMeetingsSettings

    @AppStorage(ThunderstormMeetingsSettings.enabledKey) private var isEnabled = false
    @AppStorage(ThunderstormMeetingsSettings.leadMinutesKey) private var leadMinutes = ThunderstormMeetingsSettings.defaultLeadMinutes
    @AppStorage(ThunderstormMeetingsSettings.upcomingCountKey) private var upcomingCount = ThunderstormMeetingsSettings.defaultUpcomingCount
    @AppStorage(ThunderstormMeetingsSettings.rangeKey) private var spanRaw = ThunderstormMeetingsSettings.Span.today.rawValue
    @AppStorage(ThunderstormMeetingsSettings.onlyWithLinksKey) private var onlyWithLinks = false
    @AppStorage(ThunderstormMeetingsSettings.nativeAppsKey) private var opensNativeApps = true
    @AppStorage(ThunderstormMeetingsSettings.browserKey) private var browserID = ""
    @AppStorage(ThunderstormMeetingsSettings.autoJoinKey) private var autoJoins = false
    @AppStorage(ThunderstormMeetingsSettings.autoJoinAsksKey) private var autoJoinAsks = true
    @AppStorage(ThunderstormMeetingsSettings.cameraCheckKey) private var checksCamera = false
    @AppStorage(ThunderstormMeetingsSettings.notchKey) private var notchRaw = ThunderstormMeetingsSettings.NotchStyle.off.rawValue
    @AppStorage(ThunderstormMeetingsSettings.cameraMirrorKey) private var cameraMirrors = true

    @ObservedObject private var meetings = ThunderstormMeetings.shared
    @State private var browsers: [ThunderstormMeetingLinks.Browser] = []
    @State private var excludedCalendars = ThunderstormMeetingsSettings.excludedCalendarIDs
    @State private var isAsking = false

    var body: some View {
        Group {
            // Lifecycle on a section that is always there, never on the
            // Group (it would run once per child).
            meetingsSection
                .onAppear {
                    // The list read last time, at once; `task` reads it again.
                    if browsers.isEmpty { browsers = ThunderstormMeetingLinks.knownBrowsers }
                    excludedCalendars = Prefs.excludedCalendarIDs
                    if isEnabled { meetings.reload() }
                }
                // The browser picker shows only while Meetings is on: its
                // list is read then, off the main thread, and kept.
                .task(id: isEnabled) {
                    guard isEnabled else { return }
                    let found = await ThunderstormMeetingLinks.refreshBrowsers()
                    if found != browsers { browsers = found }
                }
            if isEnabled {
                launcherSection
                calendarsSection
                joiningSection
                notchSection
            }
            cameraSection
        }
    }

    // MARK: - Meetings

    private var meetingsSection: some View {
        DropletSettingsCard {
            DropletToggleRow(
                title: String(localized: "Meetings in Vela"),
                subtitle: String(localized: "Your next meetings, with a join card before each starts."),
                localizesTitle: false,
                localizesInfoTip: false,
                isOn: Binding(
                    get: { isEnabled },
                    set: { turnOn in
                        if turnOn {
                            guard !isAsking else { return }
                            isAsking = true
                            Task { @MainActor in
                                await ThunderstormMeetingsAccess.turnOn()
                                isAsking = false
                            }
                        } else {
                            isEnabled = false
                        }
                    }
                )
            )
            .settingsSearchAnchor("droplet-thunderstorm-meetings")

            if isEnabled, !ThunderstormMeetingsAccess.canRead {
                DropletControlRow(
                    title: String(localized: "Calendar access"),
                    subtitle: String(localized: "Vela can't read your calendars"),
                    localizesTitle: false,
                    localizesInfoTip: false
                ) {
                    Button(String(localized: "Open Settings")) {
                        ThunderstormMeetingsAccess.openCalendarSettings()
                    }
                }
            }

            ShortcutsSettingsLinkRow(
                sectionID: ThunderstormHotkeyCatalog.sectionID,
                entryID: ThunderstormHotkeyCatalog.anchorID(
                    forEntryID: ThunderstormEntryID.command(ThunderstormMeetingsFeature.joinNextCommandID)
                ),
                subtitle: String(localized: "Give Join Next Meeting and Open Camera a hotkey.")
            )
        }
    }

    // MARK: - In the launcher

    private var launcherSection: some View {
        DropletSettingsSection {
            settingsSectionHeader("In the launcher")
        } content: {
            DropletSettingsCard {
                settingsUnifiedPickerRow(
                    title: String(localized: "Join card"),
                    subtitle: String(localized: "How long before a meeting its join card shows."),
                    options: Prefs.leadMinuteChoices,
                    localizesTitle: false,
                    localizesInfoTip: false,
                    localizesAccessibilityText: false,
                    groupPosition: .top,
                    isSelected: { $0 == leadMinutes },
                    action: { leadMinutes = $0 },
                    content: { minutes, _, _ in
                        SettingsPickerLabel(title: String(localized: "\(minutes) min"), localizesTitle: false)
                    }
                )
                .settingsSearchAnchor("droplet-thunderstorm-meetings-join-card")

                settingsUnifiedPickerRow(
                    title: String(localized: "Upcoming meetings"),
                    subtitle: String(localized: "How many show in the empty launcher."),
                    options: Prefs.upcomingCountChoices,
                    localizesTitle: false,
                    localizesInfoTip: false,
                    localizesAccessibilityText: false,
                    groupPosition: .middle,
                    isSelected: { $0 == upcomingCount },
                    action: { upcomingCount = $0 },
                    content: { count, _, _ in
                        SettingsPickerLabel(
                            title: count == 0 ? String(localized: "Off") : "\(count)",
                            localizesTitle: false
                        )
                    }
                )

                settingsUnifiedPickerRow(
                    title: String(localized: "Show meetings from"),
                    subtitle: String(localized: "How far ahead the list reaches."),
                    options: Prefs.Span.allCases,
                    localizesTitle: false,
                    localizesInfoTip: false,
                    localizesAccessibilityText: false,
                    groupPosition: .middle,
                    isSelected: { $0.rawValue == spanRaw },
                    action: { spanRaw = $0.rawValue },
                    content: { span, _, _ in
                        SettingsPickerLabel(title: span.title, localizesTitle: false)
                    }
                )

                DropletToggleRow(
                    title: String(localized: "Only meetings with a call link"),
                    subtitle: String(localized: "Leaves out events with nothing to join."),
                    localizesTitle: false,
                    localizesInfoTip: false,
                    isOn: $onlyWithLinks
                )
            }
        }
    }

    // MARK: - Calendars

    @ViewBuilder
    private var calendarsSection: some View {
        if !meetings.calendars.isEmpty {
            DropletSettingsSection {
                settingsSectionHeader("Calendars")
            } content: {
                DropletSettingsCard {
                    ForEach(meetings.calendars) { calendar in
                        // The search anchor sits on the first row, never on
                        // the card.
                        if calendar.id == meetings.calendars.first?.id {
                            calendarRow(calendar)
                                .settingsSearchAnchor("droplet-thunderstorm-meetings-calendars")
                        } else {
                            calendarRow(calendar)
                        }
                    }
                }
            }
        }
    }

    private func calendarRow(_ calendar: ThunderstormMeetingCalendar) -> some View {
        DropletToggleRow(
            title: calendar.title,
            icon: "circle.fill",
            iconColor: calendar.colorHex.flatMap { NSColor(hex: $0) }.map(Color.init(nsColor:)) ?? .accentColor,
            subtitle: calendar.account,
            localizesTitle: false,
            localizesInfoTip: false,
            isOn: Binding(
                get: { !excludedCalendars.contains(calendar.id) },
                set: { included in
                    Prefs.setCalendar(calendar.id, included: included)
                    excludedCalendars = Prefs.excludedCalendarIDs
                }
            )
        )
    }

    // MARK: - Joining

    private var joiningSection: some View {
        DropletSettingsSection {
            settingsSectionHeader("Joining")
        } content: {
            DropletSettingsCard {
                DropletToggleRow(
                    title: String(localized: "Open calls in their apps"),
                    subtitle: String(localized: "Zoom, Teams, Chime and FaceTime calls open in their apps when installed."),
                    localizesTitle: false,
                    localizesInfoTip: false,
                    isOn: $opensNativeApps
                )
                .settingsSearchAnchor("droplet-thunderstorm-meetings-joining")

                settingsUnifiedPickerRow(
                    title: String(localized: "Browser"),
                    subtitle: String(localized: "Where every other call opens."),
                    options: browserOptions,
                    localizesTitle: false,
                    localizesInfoTip: false,
                    localizesAccessibilityText: false,
                    groupPosition: .middle,
                    isSelected: { $0 == browserID },
                    action: { browserID = $0 },
                    content: { id, _, _ in
                        SettingsPickerLabel(title: browserTitle(id), localizesTitle: false)
                    }
                )

                DropletToggleRow(
                    title: String(localized: "Join automatically"),
                    subtitle: String(localized: "Opens each meeting with a call link as it starts."),
                    localizesTitle: false,
                    localizesInfoTip: false,
                    isOn: $autoJoins
                )
                .settingsSearchAnchor("droplet-thunderstorm-meetings-auto-join")

                DropletToggleRow(
                    title: String(localized: "Ask before joining"),
                    subtitle: String(localized: "A question first, so a meeting never opens unannounced."),
                    localizesTitle: false,
                    localizesInfoTip: false,
                    isOn: $autoJoinAsks
                )
                .disabled(!autoJoins)

                DropletToggleRow(
                    title: String(localized: "Camera check"),
                    subtitle: String(localized: "Shows your camera before joining, in place of the question."),
                    localizesTitle: false,
                    localizesInfoTip: false,
                    isOn: Binding(
                        get: { checksCamera },
                        set: { turnOn in
                            guard turnOn else {
                                checksCamera = false
                                return
                            }
                            // The camera is asked for now, while the person
                            // is here, not as a meeting starts.
                            Task { @MainActor in
                                if await ThunderstormMeetingsAccess.requestCameraAccess() {
                                    checksCamera = true
                                } else {
                                    ThunderstormMeetingsAccess.openCameraSettings()
                                }
                            }
                        }
                    )
                )
                .disabled(!autoJoins)
            }
        }
    }

    private var browserOptions: [String] {
        var options = [""] + browsers.map(\.id)
        if !browserID.isEmpty, !options.contains(browserID) {
            options.append(browserID)
        }
        return options
    }

    private func browserTitle(_ id: String) -> String {
        if id.isEmpty { return String(localized: "Default browser") }
        for browser in browsers where browser.id == id {
            return browser.name
        }
        return id
    }

    // MARK: - Notch

    private var notchSection: some View {
        DropletSettingsSection {
            settingsSectionHeader("Notch")
        } content: {
            DropletSettingsCard {
                settingsUnifiedPickerRow(
                    title: String(localized: "Next meeting in the notch"),
                    subtitle: String(localized: "A short card as each meeting's join card appears."),
                    options: Prefs.NotchStyle.allCases,
                    localizesTitle: false,
                    localizesInfoTip: false,
                    localizesAccessibilityText: false,
                    groupPosition: .only,
                    isSelected: { $0.rawValue == notchRaw },
                    action: { notchRaw = $0.rawValue },
                    content: { style, _, _ in
                        SettingsPickerLabel(title: style.title, localizesTitle: false)
                    }
                )
                .settingsSearchAnchor("droplet-thunderstorm-meetings-notch")
            }
        }
    }

    // MARK: - Camera

    private var cameraSection: some View {
        DropletSettingsSection {
            settingsSectionHeader("settings.permission.camera")
        } content: {
            DropletSettingsCard {
                DropletToggleRow(
                    title: String(localized: "Mirror the camera"),
                    subtitle: String(localized: "Open Camera shows you as a mirror would."),
                    localizesTitle: false,
                    localizesInfoTip: false,
                    isOn: $cameraMirrors
                )
                .settingsSearchAnchor("droplet-thunderstorm-camera-mirror")
            }
        }
    }
}
