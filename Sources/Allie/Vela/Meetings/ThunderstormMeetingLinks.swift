import DroppyKit
//
//  ThunderstormMeetingLinks.swift
//  Droppy
//
//  Joining a meeting: which service a call link belongs to, and how it
//  opens.
//
//  - The service's own app when it is installed and the setting allows it:
//    Zoom and Teams by their app links (zoommtg:, msteams:), Amazon Chime
//    by chime:, FaceTime links in FaceTime. Every other service's web page
//    hands over to its app itself, so it opens in the browser.
//  - Otherwise the browser chosen in Settings, or the Mac's default.
//  - Google Meet carries the event's Google account (`authuser`), so it
//    opens signed in as the right person rather than the browser's first
//    account.
//  - An event with no call link opens in Calendar instead.
//
//  The links themselves are found by Droppy's `MeetingLinkExtractor` (the
//  To Do droplet's), which ranks a known service above a plain link and
//  passes over download and help pages.
//

import AppKit
import Foundation

enum ThunderstormMeetingService: String, Sendable {
    case zoom
    case googleMeet
    case teams
    case webex
    case jitsi
    case whereby
    case chime
    case goTo
    case blueJeans
    case skype
    case faceTime
    case slack
    case other

    /// The service a call link belongs to, from its scheme and host.
    static func identify(_ url: URL) -> ThunderstormMeetingService {
        let scheme = url.scheme?.lowercased() ?? ""
        switch scheme {
        case "zoommtg", "zoomus": return .zoom
        case "msteams": return .teams
        case "webexteams": return .webex
        case "chime": return .chime
        case "facetime", "facetime-audio": return .faceTime
        case "slack": return .slack
        case "skype": return .skype
        default: break
        }
        let host = url.host?.lowercased() ?? ""
        func on(_ domain: String) -> Bool { host == domain || host.hasSuffix("." + domain) }
        if on("zoom.us") || on("zoomgov.com") || on("zoom.com") || host.hasSuffix(".zoom.com.cn") { return .zoom }
        if host == "meet.google.com" || ((host == "g.co" || host == "goo.gl") && url.path.lowercased().hasPrefix("/meet")) { return .googleMeet }
        if on("teams.microsoft.com") || on("teams.live.com") || on("teams.office.com") || on("teams.microsoft.us") { return .teams }
        if on("webex.com") || host.hasSuffix(".webex.com.cn") || host.hasSuffix(".webex.co.uk") { return .webex }
        if on("meet.jit.si") || on("jitsi.org") || host.hasPrefix("jitsi.") || host.hasPrefix("meet.jitsi") { return .jitsi }
        if on("whereby.com") { return .whereby }
        if on("chime.aws") { return .chime }
        if on("gotomeeting.com") || on("gotomeet.me") || on("meet.goto.com") || on("app.goto.com") { return .goTo }
        if on("bluejeans.com") { return .blueJeans }
        if on("join.skype.com") || on("skype.com") { return .skype }
        if host == "facetime.apple.com" { return .faceTime }
        if on("slack.com") && url.path.lowercased().contains("huddle") { return .slack }
        return .other
    }

    /// The product's own name, never translated.
    var name: String? {
        switch self {
        case .zoom: "Zoom"
        case .googleMeet: "Google Meet"
        case .teams: "Microsoft Teams"
        case .webex: "Webex"
        case .jitsi: "Jitsi Meet"
        case .whereby: "Whereby"
        case .chime: "Amazon Chime"
        case .goTo: "GoTo Meeting"
        case .blueJeans: "BlueJeans"
        case .skype: "Skype"
        case .faceTime: "FaceTime"
        case .slack: "Slack"
        case .other: nil
        }
    }

    /// The link that opens the service's app straight into the call, when
    /// the service has one and `url` is a call link it understands.
    func appURL(for url: URL) -> URL? {
        let scheme = url.scheme?.lowercased() ?? ""
        guard scheme == "https" || scheme == "http" else {
            // Already an app link (zoommtg:, msteams:, chime:…).
            return url
        }
        switch self {
        case .zoom:
            // https://<host>/j/<id>?pwd=… -> zoommtg://<host>/join?action=join&confno=<id>&pwd=…
            let parts = url.pathComponents.filter { $0 != "/" }
            guard parts.count >= 2, ["j", "w", "s"].contains(parts[0].lowercased()),
                  let host = url.host else { return nil }
            let number = parts[1]
            guard !number.isEmpty, number.allSatisfy(\.isNumber) else { return nil }
            var components = URLComponents()
            components.scheme = "zoommtg"
            components.host = host
            components.path = "/join"
            var items = [
                URLQueryItem(name: "action", value: "join"),
                URLQueryItem(name: "confno", value: number),
            ]
            let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            if let password = query.first(where: { $0.name.lowercased() == "pwd" })?.value, !password.isEmpty {
                items.append(URLQueryItem(name: "pwd", value: password))
            }
            if parts[0].lowercased() == "w", let token = query.first(where: { $0.name.lowercased() == "tk" })?.value {
                items.append(URLQueryItem(name: "tk", value: token))
            }
            components.queryItems = items
            return components.url
        case .teams:
            // https://teams.microsoft.com/l/meetup-join/… -> msteams:/l/meetup-join/…
            guard let host = url.host?.lowercased(), host.hasSuffix("teams.microsoft.com"),
                  url.path.lowercased().hasPrefix("/l/"),
                  let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
            // The path and query exactly as they arrived: decoding them would
            // turn the `context` payload into a link Teams cannot read.
            var rest = components.percentEncodedPath
            if let query = components.percentEncodedQuery, !query.isEmpty {
                rest += "?" + query
            }
            return URL(string: "msteams:" + rest)
        case .chime:
            // https://chime.aws/<meeting id> -> chime://meeting?pin=<meeting id>
            let parts = url.pathComponents.filter { $0 != "/" }
            guard let pin = parts.first, !pin.isEmpty, pin.allSatisfy(\.isNumber) else { return nil }
            var components = URLComponents()
            components.scheme = "chime"
            components.host = "meeting"
            components.queryItems = [URLQueryItem(name: "pin", value: pin)]
            return components.url
        default:
            return nil
        }
    }
}

@MainActor
enum ThunderstormMeetingLinks {
    /// Opens `meeting`'s call (or the event in Calendar when it has none),
    /// and remembers it was joined so auto-join does not open it again.
    static func join(_ meeting: ThunderstormMeeting) {
        guard let link = meeting.joinURL else {
            openInCalendar(meeting)
            return
        }
        ThunderstormMeetings.shared.noteJoined(meeting.key)
        open(link, googleAccount: meeting.googleAccount)
    }

    /// Opens a call link the way Settings says: the service's app, else the
    /// chosen browser.
    static func open(_ link: URL, googleAccount: String?) {
        let service = ThunderstormMeetingService.identify(link)
        let url = service == .googleMeet ? withGoogleAccount(link, account: googleAccount) : link
        let workspace = NSWorkspace.shared

        if ThunderstormMeetingsSettings.opensNativeApps {
            if service == .faceTime,
               let faceTime = workspace.urlForApplication(withBundleIdentifier: "com.apple.FaceTime") {
                workspace.open([url], withApplicationAt: faceTime, configuration: activating, completionHandler: nil)
                return
            }
            if let appLink = service.appURL(for: url),
               workspace.urlForApplication(toOpen: appLink) != nil,
               workspace.open(appLink) {
                return
            }
        }

        let scheme = url.scheme?.lowercased() ?? ""
        let isWeb = scheme == "https" || scheme == "http"
        let browserID = ThunderstormMeetingsSettings.browserBundleID
        if isWeb, !browserID.isEmpty,
           let browser = workspace.urlForApplication(withBundleIdentifier: browserID) {
            workspace.open([url], withApplicationAt: browser, configuration: activating, completionHandler: nil)
            return
        }
        if !workspace.open(url) {
            ThunderstormStatus.failure(String(localized: "Couldn't open the meeting link"))
        }
    }

    /// Puts the call link on the clipboard.
    static func copyLink(_ meeting: ThunderstormMeeting) {
        guard let link = meeting.joinURL else {
            ThunderstormStatus.neutral(String(localized: "This meeting has no call link"))
            return
        }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(link.absoluteString, forType: .string)
        HapticFeedback.copy()
        ThunderstormStatus.success(String(localized: "Link copied"))
    }

    /// Calendar's own page for the event, or its page on Google Calendar;
    /// Calendar itself when the event cannot be found.
    static func openInCalendar(_ meeting: ThunderstormMeeting) {
        let workspace = NSWorkspace.shared
        if let calendarURL = meeting.calendarURL, workspace.open(calendarURL) { return }
        if let calendarApp = workspace.urlForApplication(withBundleIdentifier: "com.apple.iCal") {
            workspace.openApplication(at: calendarApp, configuration: activating, completionHandler: nil)
        }
    }

    // MARK: - Browsers

    struct Browser: Identifiable, Hashable, Sendable {
        let id: String
        let name: String
    }

    /// The browsers the last read found, for the picker to show at once.
    private(set) static var knownBrowsers: [Browser] = []
    private static var browserRead: Task<[Browser], Never>?

    /// Reads the browsers again off the main thread (Launch Services and
    /// every browser's Info.plist), once at a time, and keeps them for the
    /// next time the picker shows.
    static func refreshBrowsers() async -> [Browser] {
        if let browserRead { return await browserRead.value }
        let read = Task.detached(priority: .utility) {
            ThunderstormMeetingLinks.installedBrowsers()
        }
        browserRead = read
        let found = await read.value
        browserRead = nil
        knownBrowsers = found
        return found
    }

    /// Every app that opens web links, for the browser picker. Blocking:
    /// `refreshBrowsers` runs it off the main thread.
    nonisolated static func installedBrowsers() -> [Browser] {
        guard let probe = URL(string: "https://example.com") else { return [] }
        var seen = Set<String>()
        var browsers: [Browser] = []
        for appURL in NSWorkspace.shared.urlsForApplications(toOpen: probe) {
            guard let bundleID = Bundle(url: appURL)?.bundleIdentifier,
                  seen.insert(bundleID).inserted else { continue }
            let name = FileManager.default.displayName(atPath: appURL.path)
            let trimmed = name.hasSuffix(".app") ? String(name.dropLast(4)) : name
            browsers.append(Browser(id: bundleID, name: trimmed))
        }
        return browsers.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    // MARK: - Helpers

    private static var activating: NSWorkspace.OpenConfiguration {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        return configuration
    }

    /// A Google Meet link that opens as `account`, unless it already names
    /// one.
    static func withGoogleAccount(_ url: URL, account: String?) -> URL {
        guard let account, account.contains("@"),
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        var items = components.queryItems ?? []
        guard !items.contains(where: { $0.name.lowercased() == "authuser" }) else { return url }
        items.append(URLQueryItem(name: "authuser", value: account))
        components.queryItems = items
        return components.url ?? url
    }
}
