import DroppyKit
//
//  ThunderstormCalcTimeZones.swift
//  Droppy
//
//  Time zones, fully offline: "time in tokyo", "tokyo time", "3pm london in
//  nyc", "10:00 cet to pst", "9am jfk". Places are every city in the Mac's
//  own time zone database, a built-in table of cities, countries and major
//  airport codes, abbreviations, and UTC offsets, all matched without
//  regard to accents. An answer across a date line says "(tomorrow)" or
//  "(yesterday)". Times follow the Mac's 12 or 24 hour setting.
//

import Foundation

enum ThunderstormCalcTimeZones {
    struct Place {
        let zone: TimeZone
        let name: String
    }

    static func answer(
        for query: String,
        now: Date = Date(),
        locale: Locale = .autoupdatingCurrent
    ) -> ThunderstormCalcAnswer? {
        let text = ThunderstormCalcDates.normalized(query)
        guard !text.isEmpty, mightAnswer(text) else { return nil }
        let local = TimeZone.autoupdatingCurrent

        // "time in tokyo", "what time is it in tokyo", "now in tokyo", "tokyo time".
        if let groups = ThunderstormCalcDates.captures(
            "(?:what time is it|what's the time|whats the time|current time|local time|the time|time now|time|now)(?: in| at)? (.+)",
            in: text
        ), let placeText = groups[0], let there = place(named: placeText) {
            return answer(at: now, sourceZone: local, in: there, locale: locale)
        }
        // "tokyo time" is a guess, so it ranks below an app or a command
        // the words also name, and a few places that are everyday words
        // ("christmas time", "nice time") answer only as "time in …".
        if let groups = ThunderstormCalcDates.captures("(.+?) (?:time|time now)", in: text),
           let placeText = groups[0], !everydayWordPlaces.contains(placeText),
           let there = place(named: placeText) {
            return answer(at: now, sourceZone: local, in: there, locale: locale, baseScore: bareFormScore)
        }

        // "3pm london in nyc", "10:00 cet to pst", "3pm in tokyo".
        let timePattern = "(\\d{1,2}(?::\\d{2})? ?(?:am|pm|a\\.m\\.|p\\.m\\.)|\\d{1,2}[:h]\\d{2}|noon|midnight)"
        if let groups = ThunderstormCalcDates.captures("\(timePattern)(?: (.+?))? (?:in|to|as|into) (.+)", in: text),
           let timeText = groups[0], let targetText = groups[2], let target = place(named: targetText) {
            let source: Place
            if let sourceText = groups[1] {
                guard let named = place(named: sourceText) else { return nil }
                source = named
            } else {
                source = Place(zone: local, name: "")
            }
            guard let moment = instant(timeText, in: source.zone, now: now) else { return nil }
            return answer(at: moment, sourceZone: source.zone, in: target, locale: locale)
        }
        // "9am tokyo": that time there, here.
        if let groups = ThunderstormCalcDates.captures("\(timePattern) (.+)", in: text),
           let timeText = groups[0], let sourceText = groups[1], let source = place(named: sourceText),
           let moment = instant(timeText, in: source.zone, now: now) {
            let here = Place(zone: local, name: localName(of: local))
            return answer(at: moment, sourceZone: source.zone, in: here, locale: locale, sourceName: source.name)
        }
        return nil
    }

    /// Whether a normalized query could be about a clock at all: every form
    /// above has a digit or one of these words. Most launcher queries have
    /// neither, and skip every pattern.
    static func mightAnswer(_ text: String) -> Bool {
        if text.contains(where: \.isNumber) { return true }
        return text
            .split(whereSeparator: { !$0.isLetter })
            .contains { clockWords.contains(String($0)) }
    }

    private static let clockWords: Set<String> = ["time", "now", "noon", "midnight"]

    /// The score of a bare "tokyo time": below an app whose name starts
    /// with the words, and below a command's title.
    private static let bareFormScore: Double = 3_000

    /// Time zone cities, islands and abbreviations that are also everyday
    /// words. "christmas time" means the season, not Christmas Island.
    private static let everydayWordPlaces: Set<String> = [
        "casey", "cat", "christmas", "davis", "easter", "nice", "palmer", "troll", "wake",
    ]

    /// Builds the time zone database's city index ahead of the first
    /// question, off the main thread.
    static func warm() {
        _ = cityIndex
    }

    /// `timeText` today in `zone`.
    private static func instant(_ timeText: String, in zone: TimeZone, now: Date) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        let parser = ThunderstormCalcDates.Parser(now: now, calendar: calendar, locale: .autoupdatingCurrent)
        guard let time = parser.parseTime(timeText) else { return nil }
        return calendar.date(bySettingHour: time.hour, minute: time.minute, second: 0, of: calendar.startOfDay(for: now))
    }

    private static func answer(
        at instant: Date,
        sourceZone: TimeZone,
        in place: Place,
        locale: Locale,
        sourceName: String? = nil,
        baseScore: Double? = nil
    ) -> ThunderstormCalcAnswer {
        var time = Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, timeZone: place.zone).format(instant)
        if let shift = dayShift(of: instant, from: sourceZone, to: place.zone) {
            time += " " + shift
        }
        let day = Date.FormatStyle(locale: locale, timeZone: place.zone)
            .weekday(.abbreviated).day().month(.abbreviated)
            .format(instant)
        var parts = [place.name, day, offsetText(place.zone, at: instant)].filter { !$0.isEmpty }
        if let sourceName, !sourceName.isEmpty {
            // "9am tokyo": where the time came from, then here.
            let sourceTime = Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, timeZone: sourceZone).format(instant)
            let here = parts.isEmpty ? "" : parts.removeFirst()
            parts.insert("\(sourceTime) \(sourceName) → \(here)", at: 0)
        }
        return ThunderstormCalcAnswer(
            title: time,
            subtitle: parts.joined(separator: " · "),
            copyText: Date.FormatStyle(date: .omitted, time: .shortened, locale: locale, timeZone: place.zone).format(instant),
            label: .timeZone,
            baseScore: baseScore
        )
    }

    /// "(tomorrow)" or "(yesterday)" when the date there differs.
    private static func dayShift(of instant: Date, from source: TimeZone, to target: TimeZone) -> String? {
        var sourceCalendar = Calendar(identifier: .gregorian)
        sourceCalendar.timeZone = source
        var targetCalendar = Calendar(identifier: .gregorian)
        targetCalendar.timeZone = target
        let a = sourceCalendar.dateComponents([.year, .month, .day], from: instant)
        let b = targetCalendar.dateComponents([.year, .month, .day], from: instant)
        guard a != b,
              let sourceDay = Calendar(identifier: .gregorian).date(from: a),
              let targetDay = Calendar(identifier: .gregorian).date(from: b) else { return nil }
        return targetDay > sourceDay ? String(localized: "(tomorrow)") : String(localized: "(yesterday)")
    }

    /// "UTC+9", "UTC−3:30".
    static func offsetText(_ zone: TimeZone, at date: Date) -> String {
        let seconds = zone.secondsFromGMT(for: date)
        guard seconds != 0 else { return "UTC" }
        let sign = seconds < 0 ? "−" : "+"
        let hours = abs(seconds) / 3600
        let minutes = (abs(seconds) % 3600) / 60
        return minutes == 0 ? "UTC\(sign)\(hours)" : "UTC\(sign)\(hours):" + String(format: "%02d", minutes)
    }

    private static func localName(of zone: TimeZone) -> String {
        zone.identifier.split(separator: "/").last.map { $0.replacingOccurrences(of: "_", with: " ") } ?? ""
    }

    // MARK: - Places

    /// A place by name, abbreviation, airport code, country or offset.
    static func place(named rawName: String) -> Place? {
        let key = rawName
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: ".", with: "")
        guard !key.isEmpty else { return nil }

        if let offset = offsetZone(key) { return offset }
        if let entry = aliases[key], let zone = TimeZone(identifier: entry.identifier) {
            return Place(zone: zone, name: entry.name)
        }
        if let identifier = abbreviations[key], let zone = TimeZone(identifier: identifier) {
            return Place(zone: zone, name: key.uppercased())
        }
        if let identifier = cityIndex[key], let zone = TimeZone(identifier: identifier) {
            return Place(zone: zone, name: localName(of: zone))
        }
        if key.count == 3, let airport = airports[key], let zone = TimeZone(identifier: airport.identifier) {
            return Place(zone: zone, name: "\(airport.city) (\(key.uppercased()))")
        }
        return nil
    }

    /// "utc+2", "gmt-5", "utc+5:30".
    private static func offsetZone(_ key: String) -> Place? {
        if key == "utc" || key == "gmt" || key == "z" || key == "zulu" {
            return TimeZone(secondsFromGMT: 0).map { Place(zone: $0, name: key.uppercased()) }
        }
        guard let groups = ThunderstormCalcDates.captures("(?:utc|gmt) ?([+-])(\\d{1,2})(?::?(\\d{2}))?", in: key),
              let sign = groups[0], let hours = groups[1].flatMap(Int.init), hours <= 14 else { return nil }
        let minutes = groups[2].flatMap(Int.init) ?? 0
        let seconds = (hours * 3600 + minutes * 60) * (sign == "-" ? -1 : 1)
        return TimeZone(secondsFromGMT: seconds).map { Place(zone: $0, name: key.uppercased()) }
    }

    /// Every city in the time zone database, by its folded name.
    private static let cityIndex: [String: String] = {
        var index: [String: String] = [:]
        for identifier in TimeZone.knownTimeZoneIdentifiers {
            guard let city = identifier.split(separator: "/").last, identifier.contains("/") else { continue }
            let key = city.replacingOccurrences(of: "_", with: " ")
                .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            if index[key] == nil { index[key] = identifier }
        }
        return index
    }()

    /// Abbreviations, standard and daylight both meaning the region's clock
    /// today (what people mean by "3pm PST" in July).
    private static let abbreviations: [String: String] = [
        "acdt": "Australia/Adelaide", "acst": "Australia/Adelaide", "adt": "America/Halifax",
        "aedt": "Australia/Sydney", "aest": "Australia/Sydney", "aet": "Australia/Sydney",
        "akdt": "America/Anchorage", "akst": "America/Anchorage",
        "art": "America/Argentina/Buenos_Aires", "ast": "America/Halifax", "awst": "Australia/Perth",
        "brt": "America/Sao_Paulo", "bst": "Europe/London", "cat": "Africa/Maputo",
        "cdt": "America/Chicago", "cest": "Europe/Paris", "cet": "Europe/Paris",
        "cst": "America/Chicago", "ct": "America/Chicago", "eat": "Africa/Nairobi",
        "edt": "America/New_York", "eest": "Europe/Athens", "eet": "Europe/Athens",
        "est": "America/New_York", "et": "America/New_York", "gst": "Asia/Dubai",
        "hkt": "Asia/Hong_Kong", "hst": "Pacific/Honolulu", "ict": "Asia/Bangkok",
        "ist": "Asia/Kolkata", "jst": "Asia/Tokyo", "kst": "Asia/Seoul", "mdt": "America/Denver",
        "met": "Europe/Paris", "msk": "Europe/Moscow", "mst": "America/Denver", "mt": "America/Denver",
        "ndt": "America/St_Johns", "nst": "America/St_Johns", "nzdt": "Pacific/Auckland",
        "nzst": "Pacific/Auckland", "pdt": "America/Los_Angeles", "pht": "Asia/Manila",
        "pkt": "Asia/Karachi", "pst": "America/Los_Angeles", "pt": "America/Los_Angeles",
        "sast": "Africa/Johannesburg", "sgt": "Asia/Singapore", "wat": "Africa/Lagos",
        "west": "Europe/Lisbon", "wet": "Europe/Lisbon", "wib": "Asia/Jakarta",
    ]

    /// Cities, regions and countries the database names differently.
    private static let aliases: [String: (identifier: String, name: String)] = [
        "abu dhabi": ("Asia/Dubai", "Abu Dhabi"), "alaska": ("America/Anchorage", "Alaska"),
        "antwerp": ("Europe/Brussels", "Antwerp"), "atlanta": ("America/New_York", "Atlanta"),
        "austin": ("America/Chicago", "Austin"), "bali": ("Asia/Makassar", "Bali"),
        "bangalore": ("Asia/Kolkata", "Bengaluru"), "barcelona": ("Europe/Madrid", "Barcelona"),
        "basel": ("Europe/Zurich", "Basel"), "bay area": ("America/Los_Angeles", "San Francisco"),
        "beijing": ("Asia/Shanghai", "Beijing"), "bengaluru": ("Asia/Kolkata", "Bengaluru"),
        "birmingham": ("Europe/London", "Birmingham"), "bombay": ("Asia/Kolkata", "Mumbai"),
        "boston": ("America/New_York", "Boston"), "brasilia": ("America/Sao_Paulo", "Brasília"),
        "brooklyn": ("America/New_York", "New York"), "busan": ("Asia/Seoul", "Busan"),
        "calgary": ("America/Edmonton", "Calgary"), "canberra": ("Australia/Sydney", "Canberra"),
        "cape town": ("Africa/Johannesburg", "Cape Town"),
        "charlotte": ("America/New_York", "Charlotte"), "chengdu": ("Asia/Shanghai", "Chengdu"),
        "chennai": ("Asia/Kolkata", "Chennai"), "chicago": ("America/Chicago", "Chicago"),
        "christchurch": ("Pacific/Auckland", "Christchurch"), "cologne": ("Europe/Berlin", "Cologne"),
        "cupertino": ("America/Los_Angeles", "Cupertino"), "dallas": ("America/Chicago", "Dallas"),
        "dc": ("America/New_York", "Washington"), "delhi": ("Asia/Kolkata", "Delhi"),
        "durban": ("Africa/Johannesburg", "Durban"), "dusseldorf": ("Europe/Berlin", "Düsseldorf"),
        "edinburgh": ("Europe/London", "Edinburgh"), "eindhoven": ("Europe/Amsterdam", "Eindhoven"),
        "florence": ("Europe/Rome", "Florence"), "frankfurt": ("Europe/Berlin", "Frankfurt"),
        "geneva": ("Europe/Zurich", "Geneva"), "glasgow": ("Europe/London", "Glasgow"),
        "gold coast": ("Australia/Brisbane", "Gold Coast"), "guangzhou": ("Asia/Shanghai", "Guangzhou"),
        "hamburg": ("Europe/Berlin", "Hamburg"), "hangzhou": ("Asia/Shanghai", "Hangzhou"),
        "hanoi": ("Asia/Bangkok", "Hanoi"), "hawaii": ("Pacific/Honolulu", "Hawaii"),
        "ho chi minh city": ("Asia/Ho_Chi_Minh", "Ho Chi Minh City"),
        "houston": ("America/Chicago", "Houston"), "hyderabad": ("Asia/Kolkata", "Hyderabad"),
        "kiev": ("Europe/Kyiv", "Kyiv"), "krakow": ("Europe/Warsaw", "Kraków"),
        "kyoto": ("Asia/Tokyo", "Kyoto"), "la": ("America/Los_Angeles", "Los Angeles"),
        "las vegas": ("America/Los_Angeles", "Las Vegas"), "lyon": ("Europe/Paris", "Lyon"),
        "manchester": ("Europe/London", "Manchester"), "manhattan": ("America/New_York", "New York"),
        "marseille": ("Europe/Paris", "Marseille"), "medellin": ("America/Bogota", "Medellín"),
        "miami": ("America/New_York", "Miami"), "milan": ("Europe/Rome", "Milan"),
        "minneapolis": ("America/Chicago", "Minneapolis"), "montreal": ("America/Toronto", "Montreal"),
        "mumbai": ("Asia/Kolkata", "Mumbai"), "munich": ("Europe/Berlin", "Munich"),
        "naples": ("Europe/Rome", "Naples"), "nashville": ("America/Chicago", "Nashville"),
        "new delhi": ("Asia/Kolkata", "New Delhi"), "new orleans": ("America/Chicago", "New Orleans"),
        "new york city": ("America/New_York", "New York"), "nice": ("Europe/Paris", "Nice"),
        "ny": ("America/New_York", "New York"), "nyc": ("America/New_York", "New York"),
        "orlando": ("America/New_York", "Orlando"), "osaka": ("Asia/Tokyo", "Osaka"),
        "ottawa": ("America/Toronto", "Ottawa"), "philadelphia": ("America/New_York", "Philadelphia"),
        "phuket": ("Asia/Bangkok", "Phuket"), "pittsburgh": ("America/New_York", "Pittsburgh"),
        "portland": ("America/Los_Angeles", "Portland"), "porto": ("Europe/Lisbon", "Porto"),
        "pune": ("Asia/Kolkata", "Pune"), "quebec": ("America/Toronto", "Quebec"),
        "rio de janeiro": ("America/Sao_Paulo", "Rio de Janeiro"),
        "rio": ("America/Sao_Paulo", "Rio de Janeiro"), "rotterdam": ("Europe/Amsterdam", "Rotterdam"),
        "saigon": ("Asia/Ho_Chi_Minh", "Ho Chi Minh City"),
        "saint petersburg": ("Europe/Moscow", "Saint Petersburg"),
        "salt lake city": ("America/Denver", "Salt Lake City"),
        "san antonio": ("America/Chicago", "San Antonio"),
        "san diego": ("America/Los_Angeles", "San Diego"),
        "san francisco": ("America/Los_Angeles", "San Francisco"),
        "san jose": ("America/Los_Angeles", "San Jose"), "seattle": ("America/Los_Angeles", "Seattle"),
        "seville": ("Europe/Madrid", "Seville"), "sf": ("America/Los_Angeles", "San Francisco"),
        "shenzhen": ("Asia/Shanghai", "Shenzhen"),
        "silicon valley": ("America/Los_Angeles", "San Francisco"),
        "st petersburg": ("Europe/Moscow", "Saint Petersburg"),
        "stuttgart": ("Europe/Berlin", "Stuttgart"), "tel aviv": ("Asia/Jerusalem", "Tel Aviv"),
        "the hague": ("Europe/Amsterdam", "The Hague"), "utrecht": ("Europe/Amsterdam", "Utrecht"),
        "valencia": ("Europe/Madrid", "Valencia"), "vegas": ("America/Los_Angeles", "Las Vegas"),
        "venice": ("Europe/Rome", "Venice"), "washington dc": ("America/New_York", "Washington"),
        "washington": ("America/New_York", "Washington"),
        "wellington": ("Pacific/Auckland", "Wellington"), "yokohama": ("Asia/Tokyo", "Yokohama"),
        // Countries and regions, by their main clock.
        "argentina": ("America/Argentina/Buenos_Aires", "Argentina"),
        "australia": ("Australia/Sydney", "Australia"), "austria": ("Europe/Vienna", "Austria"),
        "bangladesh": ("Asia/Dhaka", "Bangladesh"), "belgium": ("Europe/Brussels", "Belgium"),
        "brazil": ("America/Sao_Paulo", "Brazil"), "britain": ("Europe/London", "Britain"),
        "canada": ("America/Toronto", "Canada"), "chile": ("America/Santiago", "Chile"),
        "china": ("Asia/Shanghai", "China"), "colombia": ("America/Bogota", "Colombia"),
        "czech republic": ("Europe/Prague", "Czechia"), "czechia": ("Europe/Prague", "Czechia"),
        "denmark": ("Europe/Copenhagen", "Denmark"), "east coast": ("America/New_York", "East Coast"),
        "egypt": ("Africa/Cairo", "Egypt"), "england": ("Europe/London", "England"),
        "finland": ("Europe/Helsinki", "Finland"), "france": ("Europe/Paris", "France"),
        "germany": ("Europe/Berlin", "Germany"), "greece": ("Europe/Athens", "Greece"),
        "holland": ("Europe/Amsterdam", "Netherlands"), "hungary": ("Europe/Budapest", "Hungary"),
        "iceland": ("Atlantic/Reykjavik", "Iceland"), "india": ("Asia/Kolkata", "India"),
        "indonesia": ("Asia/Jakarta", "Indonesia"), "iran": ("Asia/Tehran", "Iran"),
        "ireland": ("Europe/Dublin", "Ireland"), "israel": ("Asia/Jerusalem", "Israel"),
        "italy": ("Europe/Rome", "Italy"), "japan": ("Asia/Tokyo", "Japan"),
        "kenya": ("Africa/Nairobi", "Kenya"), "korea": ("Asia/Seoul", "South Korea"),
        "malaysia": ("Asia/Kuala_Lumpur", "Malaysia"), "mexico": ("America/Mexico_City", "Mexico"),
        "morocco": ("Africa/Casablanca", "Morocco"), "nepal": ("Asia/Kathmandu", "Nepal"),
        "netherlands": ("Europe/Amsterdam", "Netherlands"),
        "new zealand": ("Pacific/Auckland", "New Zealand"), "nigeria": ("Africa/Lagos", "Nigeria"),
        "norway": ("Europe/Oslo", "Norway"), "pakistan": ("Asia/Karachi", "Pakistan"),
        "peru": ("America/Lima", "Peru"), "philippines": ("Asia/Manila", "Philippines"),
        "poland": ("Europe/Warsaw", "Poland"), "portugal": ("Europe/Lisbon", "Portugal"),
        "romania": ("Europe/Bucharest", "Romania"), "russia": ("Europe/Moscow", "Russia"),
        "saudi arabia": ("Asia/Riyadh", "Saudi Arabia"), "scotland": ("Europe/London", "Scotland"),
        "south africa": ("Africa/Johannesburg", "South Africa"),
        "south korea": ("Asia/Seoul", "South Korea"), "spain": ("Europe/Madrid", "Spain"),
        "sri lanka": ("Asia/Colombo", "Sri Lanka"), "sweden": ("Europe/Stockholm", "Sweden"),
        "switzerland": ("Europe/Zurich", "Switzerland"), "taiwan": ("Asia/Taipei", "Taiwan"),
        "thailand": ("Asia/Bangkok", "Thailand"), "turkey": ("Europe/Istanbul", "Türkiye"),
        "turkiye": ("Europe/Istanbul", "Türkiye"), "uae": ("Asia/Dubai", "United Arab Emirates"),
        "uk": ("Europe/London", "United Kingdom"), "ukraine": ("Europe/Kyiv", "Ukraine"),
        "united kingdom": ("Europe/London", "United Kingdom"),
        "usa": ("America/New_York", "United States (East)"), "vietnam": ("Asia/Ho_Chi_Minh", "Vietnam"),
        "west coast": ("America/Los_Angeles", "West Coast"),
    ]

    /// Major airports by IATA code.
    private static let airports: [String: (identifier: String, city: String)] = [
        "adl": ("Australia/Adelaide", "Adelaide"), "akl": ("Pacific/Auckland", "Auckland"),
        "ams": ("Europe/Amsterdam", "Amsterdam"), "anc": ("America/Anchorage", "Anchorage"),
        "arn": ("Europe/Stockholm", "Stockholm"), "ath": ("Europe/Athens", "Athens"),
        "atl": ("America/New_York", "Atlanta"), "auh": ("Asia/Dubai", "Abu Dhabi"),
        "aus": ("America/Chicago", "Austin"), "bcn": ("Europe/Madrid", "Barcelona"),
        "ber": ("Europe/Berlin", "Berlin"), "bkk": ("Asia/Bangkok", "Bangkok"),
        "blr": ("Asia/Kolkata", "Bengaluru"), "bne": ("Australia/Brisbane", "Brisbane"),
        "bog": ("America/Bogota", "Bogotá"), "bom": ("Asia/Kolkata", "Mumbai"),
        "bos": ("America/New_York", "Boston"), "bru": ("Europe/Brussels", "Brussels"),
        "bud": ("Europe/Budapest", "Budapest"), "cai": ("Africa/Cairo", "Cairo"),
        "can": ("Asia/Shanghai", "Guangzhou"), "cdg": ("Europe/Paris", "Paris"),
        "cgk": ("Asia/Jakarta", "Jakarta"), "clt": ("America/New_York", "Charlotte"),
        "cmb": ("Asia/Colombo", "Colombo"), "cmn": ("Africa/Casablanca", "Casablanca"),
        "cph": ("Europe/Copenhagen", "Copenhagen"), "cpt": ("Africa/Johannesburg", "Cape Town"),
        "cun": ("America/Cancun", "Cancún"), "dac": ("Asia/Dhaka", "Dhaka"),
        "dca": ("America/New_York", "Washington"), "del": ("Asia/Kolkata", "Delhi"),
        "den": ("America/Denver", "Denver"), "dfw": ("America/Chicago", "Dallas"),
        "doh": ("Asia/Qatar", "Doha"), "dps": ("Asia/Makassar", "Bali"),
        "dtw": ("America/Detroit", "Detroit"), "dub": ("Europe/Dublin", "Dublin"),
        "dus": ("Europe/Berlin", "Düsseldorf"), "dxb": ("Asia/Dubai", "Dubai"),
        "edi": ("Europe/London", "Edinburgh"), "ein": ("Europe/Amsterdam", "Eindhoven"),
        "ewr": ("America/New_York", "Newark"),
        "eze": ("America/Argentina/Buenos_Aires", "Buenos Aires"), "fco": ("Europe/Rome", "Rome"),
        "fra": ("Europe/Berlin", "Frankfurt"), "gig": ("America/Sao_Paulo", "Rio de Janeiro"),
        "gmp": ("Asia/Seoul", "Seoul"), "gru": ("America/Sao_Paulo", "São Paulo"),
        "gva": ("Europe/Zurich", "Geneva"), "ham": ("Europe/Berlin", "Hamburg"),
        "han": ("Asia/Bangkok", "Hanoi"), "hel": ("Europe/Helsinki", "Helsinki"),
        "hkg": ("Asia/Hong_Kong", "Hong Kong"), "hnd": ("Asia/Tokyo", "Tokyo"),
        "hnl": ("Pacific/Honolulu", "Honolulu"), "iad": ("America/New_York", "Washington"),
        "iah": ("America/Chicago", "Houston"), "icn": ("Asia/Seoul", "Seoul"),
        "ist": ("Europe/Istanbul", "Istanbul"), "jfk": ("America/New_York", "New York"),
        "jnb": ("Africa/Johannesburg", "Johannesburg"), "kbp": ("Europe/Kyiv", "Kyiv"),
        "kef": ("Atlantic/Reykjavik", "Reykjavík"), "khi": ("Asia/Karachi", "Karachi"),
        "kix": ("Asia/Tokyo", "Osaka"), "ktm": ("Asia/Kathmandu", "Kathmandu"),
        "kul": ("Asia/Kuala_Lumpur", "Kuala Lumpur"), "las": ("America/Los_Angeles", "Las Vegas"),
        "lax": ("America/Los_Angeles", "Los Angeles"), "lga": ("America/New_York", "New York"),
        "lgw": ("Europe/London", "London"), "lhr": ("Europe/London", "London"),
        "lim": ("America/Lima", "Lima"), "lis": ("Europe/Lisbon", "Lisbon"),
        "los": ("Africa/Lagos", "Lagos"), "maa": ("Asia/Kolkata", "Chennai"),
        "mad": ("Europe/Madrid", "Madrid"), "man": ("Europe/London", "Manchester"),
        "mco": ("America/New_York", "Orlando"), "mdw": ("America/Chicago", "Chicago"),
        "mel": ("Australia/Melbourne", "Melbourne"), "mex": ("America/Mexico_City", "Mexico City"),
        "mia": ("America/New_York", "Miami"), "mnl": ("Asia/Manila", "Manila"),
        "msp": ("America/Chicago", "Minneapolis"), "muc": ("Europe/Berlin", "Munich"),
        "mxp": ("Europe/Rome", "Milan"), "nbo": ("Africa/Nairobi", "Nairobi"),
        "nce": ("Europe/Paris", "Nice"), "nrt": ("Asia/Tokyo", "Tokyo"),
        "ord": ("America/Chicago", "Chicago"), "ory": ("Europe/Paris", "Paris"),
        "osl": ("Europe/Oslo", "Oslo"), "pdx": ("America/Los_Angeles", "Portland"),
        "pek": ("Asia/Shanghai", "Beijing"), "per": ("Australia/Perth", "Perth"),
        "phl": ("America/New_York", "Philadelphia"), "phx": ("America/Phoenix", "Phoenix"),
        "pkx": ("Asia/Shanghai", "Beijing"), "prg": ("Europe/Prague", "Prague"),
        "pvg": ("Asia/Shanghai", "Shanghai"), "ruh": ("Asia/Riyadh", "Riyadh"),
        "san": ("America/Los_Angeles", "San Diego"), "scl": ("America/Santiago", "Santiago"),
        "sea": ("America/Los_Angeles", "Seattle"), "sfo": ("America/Los_Angeles", "San Francisco"),
        "sgn": ("Asia/Ho_Chi_Minh", "Ho Chi Minh City"), "sha": ("Asia/Shanghai", "Shanghai"),
        "sin": ("Asia/Singapore", "Singapore"), "sjc": ("America/Los_Angeles", "San Jose"),
        "slc": ("America/Denver", "Salt Lake City"), "stn": ("Europe/London", "London"),
        "svo": ("Europe/Moscow", "Moscow"), "syd": ("Australia/Sydney", "Sydney"),
        "szx": ("Asia/Shanghai", "Shenzhen"), "tlv": ("Asia/Jerusalem", "Tel Aviv"),
        "tpe": ("Asia/Taipei", "Taipei"), "vie": ("Europe/Vienna", "Vienna"),
        "waw": ("Europe/Warsaw", "Warsaw"), "wlg": ("Pacific/Auckland", "Wellington"),
        "yul": ("America/Toronto", "Montreal"), "yvr": ("America/Vancouver", "Vancouver"),
        "yyc": ("America/Edmonton", "Calgary"), "yyz": ("America/Toronto", "Toronto"),
        "zrh": ("Europe/Zurich", "Zürich"),
    ]
}
