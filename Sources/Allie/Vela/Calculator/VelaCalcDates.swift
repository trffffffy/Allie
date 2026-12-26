import DroppyKit
//
//  ThunderstormCalcDates.swift
//  Droppy
//
//  Date arithmetic: "days till 9 apr", "weeks since 1 jan", "today + 3
//  weeks", "31.1 + 1 month" (calendar correct: 28 or 29 February),
//  "10 workdays from today" (weekends skipped), Unix timestamps both ways
//  (seconds and milliseconds), ISO 8601, and phrases like "next friday" or
//  "in 3 hours". Dot dates are day first; slash dates follow the Mac's
//  order. Times follow the Mac's 12 or 24 hour setting.
//

import Foundation
import os

enum ThunderstormCalcDates {
    struct Moment {
        let date: Date
        /// Whether a time of day was named (it shows in the answer).
        let hasTime: Bool
    }

    static func answer(
        for query: String,
        now: Date = Date(),
        calendar: Calendar = .autoupdatingCurrent,
        locale: Locale = .autoupdatingCurrent
    ) -> ThunderstormCalcAnswer? {
        let text = normalized(query)
        guard !text.isEmpty, mightAnswer(text) else { return nil }
        let parser = Parser(now: now, calendar: calendar, locale: locale)
        return parser.unixAnswer(text)
            ?? parser.isoAnswer(text)
            ?? parser.countAnswer(text)
            ?? parser.spanAnswer(text)
            ?? parser.arithmeticAnswer(text)
            ?? parser.phraseAnswer(text)
    }

    /// Whether a normalized query could be about a date at all. Every form
    /// above needs a digit, a date or duration word, or a dash between two
    /// days ("friday - monday"); most launcher queries are app and file
    /// names with none of them, and skip every pattern.
    static func mightAnswer(_ text: String) -> Bool {
        if text.contains(where: \.isNumber) || text.contains(" - ") || text.contains(" minus ") { return true }
        return text
            .split(whereSeparator: { !$0.isLetter })
            .contains { dateWords.contains(String($0)) }
    }

    /// The English weekdays are listed, but a weekday in the Mac's own
    /// language is not, so the qualifiers stand for it: "next vrijdag",
    /// "last Montag".
    private static let dateWords: Set<String> = [
        "unix", "timestamp", "epoch", "iso", "till", "until", "since", "between",
        "next", "last", "this", "coming", "previous",
        "ago", "earlier", "later", "hence", "now", "today", "tomorrow", "yesterday",
        "noon", "midday", "midnight", "christmas", "xmas", "halloween", "valentine", "valentines",
        "year", "years", "yr", "yrs", "month", "months", "mo", "mos", "week", "weeks", "wk", "wks",
        "day", "days", "hour", "hours", "hr", "hrs", "minute", "minutes", "min", "mins",
        "second", "seconds", "sec", "secs", "workday", "workdays", "weekday", "weekdays", "business", "work",
        "monday", "tuesday", "wednesday", "thursday", "friday", "saturday", "sunday",
        "mon", "tue", "tues", "wed", "weds", "thu", "thur", "thurs", "fri", "sat", "sun",
    ]

    static func normalized(_ query: String) -> String {
        collapsingWhitespace(query.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current))
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "?")))
    }

    /// Every run of whitespace as one space, and none at either end.
    static func collapsingWhitespace(_ text: String) -> String {
        text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// Each pattern compiled once. The patterns are literals (and
    /// literals put together), so the cache only ever grows to that small
    /// set; the cap keeps a mistake from growing it without end.
    private static let compiledPatterns = OSAllocatedUnfairLock(initialState: [String: NSRegularExpression]())

    private static func wholeMatchRegex(_ pattern: String) -> NSRegularExpression? {
        if let cached = compiledPatterns.withLock({ $0[pattern] }) { return cached }
        guard let compiled = try? NSRegularExpression(pattern: "^(?:" + pattern + ")$", options: [.caseInsensitive]) else {
            return nil
        }
        compiledPatterns.withLock { cache in
            if cache.count >= 256 { cache.removeAll(keepingCapacity: true) }
            cache[pattern] = compiled
        }
        return compiled
    }

    /// The captures of `pattern` matched against the whole of `text`.
    static func captures(_ pattern: String, in text: String) -> [String?]? {
        guard let regex = wholeMatchRegex(pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        return (1..<max(1, match.numberOfRanges)).map { index in
            let range = match.range(at: index)
            guard range.location != NSNotFound, let swiftRange = Range(range, in: text) else { return nil }
            return String(text[swiftRange])
        }
    }

    // MARK: - Parser

    struct Parser {
        let now: Date
        let calendar: Calendar
        let locale: Locale

        private var today: Date { calendar.startOfDay(for: now) }

        // MARK: Unix time

        func unixAnswer(_ text: String) -> ThunderstormCalcAnswer? {
            let keyword = "(?:unix(?: time| timestamp)?|timestamp|epoch(?: time)?)"
            if ThunderstormCalcDates.captures("(?:current |the )?(?:unix time|unix timestamp|epoch time)(?: now)?", in: text) != nil {
                let seconds = Int64(now.timeIntervalSince1970.rounded(.down))
                return ThunderstormCalcAnswer(
                    title: String(seconds),
                    subtitle: now.formatted(date: .abbreviated, time: .standard),
                    copyText: String(seconds),
                    label: .unixTime
                )
            }
            if let groups = ThunderstormCalcDates.captures("(?:\(keyword) (-?\\d{9,13})|(-?\\d{9,13}) \(keyword)|(\\d{10}|\\d{13}))", in: text),
               let digits = groups.compactMap({ $0 }).first, let number = Double(digits) {
                // Thirteen digits are milliseconds.
                let seconds = digits.trimmingCharacters(in: CharacterSet(charactersIn: "-")).count >= 13 ? number / 1000 : number
                let date = Date(timeIntervalSince1970: seconds)
                // A bare number reads as a timestamp only between 2001 and 2100.
                if groups.count >= 3, groups[2] != nil {
                    guard date.timeIntervalSinceReferenceDate > 0,
                          date.timeIntervalSince1970 < 4_102_444_800 else { return nil }
                }
                let title = date.formatted(date: .complete, time: .standard)
                return ThunderstormCalcAnswer(
                    title: title,
                    subtitle: relative(date, hasTime: true),
                    copyText: title,
                    label: .unixTime
                )
            }
            if let groups = ThunderstormCalcDates.captures("(?:(.+) (?:to|in|as) \(keyword)|\(keyword) (now|.+))", in: text),
               let phrase = groups.compactMap({ $0 }).first,
               let moment = parseMoment(phrase) {
                let seconds = Int64(moment.date.timeIntervalSince1970.rounded(.down))
                return ThunderstormCalcAnswer(
                    title: String(seconds),
                    subtitle: moment.date.formatted(date: .abbreviated, time: .standard),
                    copyText: String(seconds),
                    label: .unixTime
                )
            }
            return nil
        }

        // MARK: ISO 8601

        func isoAnswer(_ text: String) -> ThunderstormCalcAnswer? {
            if let groups = ThunderstormCalcDates.captures("(.+) (?:to|in|as) iso(?: ?8601)?", in: text),
               let phrase = groups.first ?? nil, let moment = parseMoment(phrase) {
                let formatter = ISO8601DateFormatter()
                formatter.timeZone = calendar.timeZone
                formatter.formatOptions = moment.hasTime ? [.withInternetDateTime] : [.withFullDate]
                let iso = formatter.string(from: moment.date)
                return ThunderstormCalcAnswer(
                    title: iso,
                    subtitle: moment.date.formatted(date: .complete, time: moment.hasTime ? .shortened : .omitted),
                    copyText: iso,
                    label: .date
                )
            }
            guard let moment = parseISO(text) else { return nil }
            return dateAnswer(moment)
        }

        // MARK: Counting days, weeks, months…

        private static let countUnits = "days|day|weeks|week|months|month|years|year|hours|hour|minutes|minute|seconds|second|workdays|workday|business days|weekdays"

        func countAnswer(_ text: String) -> ThunderstormCalcAnswer? {
            let units = Self.countUnits
            if let groups = ThunderstormCalcDates.captures("(?:how many )?(\(units)) (?:left )?(?:till|until|to|before) (.+)", in: text),
               let unit = groups[0], let phrase = groups[1], let moment = parseMoment(phrase, preferFuture: true) {
                return count(unit, from: now, to: moment, label: .timeLeft)
            }
            if let groups = ThunderstormCalcDates.captures("(?:how many )?(\(units)) (?:since|from|after) (.+)", in: text),
               let unit = groups[0], let phrase = groups[1], let moment = parseMoment(phrase, preferFuture: false) {
                return count(unit, from: moment.date, to: Moment(date: now, hasTime: moment.hasTime), label: .elapsed)
            }
            if let groups = ThunderstormCalcDates.captures("(?:how long|time|how much time)? ?(?:left )?(?:till|until) (.+)", in: text),
               let phrase = groups[0], let moment = parseMoment(phrase, preferFuture: true) {
                return span(from: now, to: moment.date, label: .timeLeft, hasTime: moment.hasTime)
            }
            if let groups = ThunderstormCalcDates.captures("(?:how long|time) since (.+)", in: text),
               let phrase = groups[0], let moment = parseMoment(phrase, preferFuture: false) {
                return span(from: moment.date, to: now, label: .elapsed, hasTime: moment.hasTime)
            }
            return nil
        }

        private func count(
            _ rawUnit: String,
            from start: Date,
            to end: Moment,
            label: ThunderstormCalcLabel
        ) -> ThunderstormCalcAnswer? {
            let unit = rawUnit.lowercased()
            // The date the count is about: the one ahead, or the one past.
            let shownDate = label == .elapsed ? start : end.date
            if unit.hasPrefix("workday") || unit.hasPrefix("business") || unit.hasPrefix("weekday") {
                let days = workdays(between: calendar.startOfDay(for: start), and: calendar.startOfDay(for: end.date))
                let formatted = days.formatted(.number.locale(locale))
                return ThunderstormCalcAnswer(
                    title: formatted,
                    subtitle: shownDate.formatted(date: .complete, time: .omitted),
                    copyText: String(days),
                    label: .workdays
                )
            }
            let components: Set<Calendar.Component>
            var style = DateComponentsFormatter.UnitsStyle.full
            var from = start
            var to = end.date
            switch unit {
            case "day", "days":
                components = [.day]
                from = calendar.startOfDay(for: start)
                to = calendar.startOfDay(for: end.date)
            case "week", "weeks":
                components = [.weekOfMonth, .day]
                from = calendar.startOfDay(for: start)
                to = calendar.startOfDay(for: end.date)
            case "month", "months":
                components = [.month, .day]
                from = calendar.startOfDay(for: start)
                to = calendar.startOfDay(for: end.date)
            case "year", "years":
                components = [.year, .month, .day]
                from = calendar.startOfDay(for: start)
                to = calendar.startOfDay(for: end.date)
            case "hour", "hours":
                components = [.hour, .minute]
            case "minute", "minutes":
                components = [.minute]
            default:
                components = [.second]
                style = .full
            }
            let formatter = DateComponentsFormatter()
            formatter.calendar = calendar
            formatter.unitsStyle = style
            formatter.allowedUnits = Self.calendarUnits(components)
            formatter.maximumUnitCount = components.count
            formatter.zeroFormattingBehavior = .dropAll
            guard let title = formatter.string(from: from, to: to), !title.isEmpty else { return nil }
            let display = title.hasPrefix("-") ? String(title.dropFirst()) : title
            return ThunderstormCalcAnswer(
                title: display,
                subtitle: shownDate.formatted(date: .complete, time: end.hasTime ? .shortened : .omitted),
                copyText: display,
                label: label
            )
        }

        private static func calendarUnits(_ components: Set<Calendar.Component>) -> NSCalendar.Unit {
            var units: NSCalendar.Unit = []
            for component in components {
                switch component {
                case .year: units.insert(.year)
                case .month: units.insert(.month)
                case .weekOfMonth: units.insert(.weekOfMonth)
                case .day: units.insert(.day)
                case .hour: units.insert(.hour)
                case .minute: units.insert(.minute)
                case .second: units.insert(.second)
                default: break
                }
            }
            return units
        }

        /// Two numbers of one or two digits around a dot or a slash, and
        /// nothing else: "12.5", "3/4".
        static func isBareDayAndMonth(_ text: String) -> Bool {
            ThunderstormCalcDates.captures("\\d{1,2}[./]\\d{1,2}", in: text) != nil
        }

        /// Every way to cut `text` around one of `operators`, leftmost
        /// first, so "2026-10-04 - 3 days" finds the spaced minus.
        static func splits(_ text: String, operators: [String]) -> [(lhs: String, op: String, rhs: String)] {
            var result: [(lhs: String, op: String, rhs: String)] = []
            for op in operators {
                var searchStart = text.startIndex
                while let range = text.range(of: op, range: searchStart..<text.endIndex) {
                    let lhs = text[..<range.lowerBound].trimmingCharacters(in: .whitespaces)
                    let rhs = text[range.upperBound...].trimmingCharacters(in: .whitespaces)
                    if !lhs.isEmpty, !rhs.isEmpty {
                        result.append((lhs, op.trimmingCharacters(in: .whitespaces), rhs))
                    }
                    searchStart = range.upperBound
                }
            }
            return result
        }

        /// The time from one moment to another in days, hours and minutes.
        private func span(from start: Date, to end: Date, label: ThunderstormCalcLabel, hasTime: Bool) -> ThunderstormCalcAnswer? {
            let formatter = DateComponentsFormatter()
            formatter.calendar = calendar
            formatter.unitsStyle = .abbreviated
            formatter.allowedUnits = [.year, .month, .day, .hour, .minute]
            formatter.maximumUnitCount = 3
            formatter.zeroFormattingBehavior = .dropAll
            let ordered = start <= end ? (start, end) : (end, start)
            guard let title = formatter.string(from: ordered.0, to: ordered.1), !title.isEmpty else { return nil }
            let target = label == .timeLeft ? end : start
            return ThunderstormCalcAnswer(
                title: title,
                subtitle: target.formatted(date: .complete, time: hasTime ? .shortened : .omitted),
                copyText: title,
                label: label
            )
        }

        /// Monday to Friday between two days, the first not counted.
        /// Counted a week at a time, then the few days left, so a span of
        /// any length costs the same handful of calendar calls. (Walking
        /// day by day ran 40,000 steps on the main thread for the year 202
        /// on the way to typing 2026, and cut longer spans short.)
        func workdays(between start: Date, and end: Date) -> Int {
            let forward = start <= end
            let from = forward ? start : end
            let to = forward ? end : start
            guard let span = calendar.dateComponents([.day], from: from, to: to).day, span > 0 else { return 0 }
            let fullWeeks = span / 7
            var count = fullWeeks * workdaysPerWeek(after: from)
            var cursor = fullWeeks == 0 ? from : (calendar.date(byAdding: .day, value: fullWeeks * 7, to: from) ?? from)
            for _ in 0..<(span % 7) {
                guard let next = calendar.date(byAdding: .day, value: 1, to: cursor) else { break }
                cursor = next
                if !calendar.isDateInWeekend(cursor) { count += 1 }
            }
            return forward ? count : -count
        }

        /// How many of any seven days in a row are workdays, by the
        /// calendar's own weekend (Saturday and Sunday, or Friday and
        /// Saturday, and so on).
        private func workdaysPerWeek(after day: Date) -> Int {
            var count = 0
            var cursor = day
            for _ in 0..<7 {
                guard let next = calendar.date(byAdding: .day, value: 1, to: cursor) else { break }
                cursor = next
                if !calendar.isDateInWeekend(cursor) { count += 1 }
            }
            return count
        }

        // MARK: Differences between two dates

        func spanAnswer(_ text: String) -> ThunderstormCalcAnswer? {
            var pairs: [(String, String)] = []
            if let groups = ThunderstormCalcDates.captures("(?:days |time )?between (.+) and (.+)", in: text),
               let a = groups[0], let b = groups[1] {
                pairs.append((a, b))
            }
            for split in Self.splits(text, operators: [" - ", " minus "]) where parseDuration(split.rhs) == nil {
                // "12.5 - 3.2" and "1/2 - 1/4" are a decimal and a fraction
                // sum, not two days: a bare d.m or m/d on both sides reads
                // either way, so the arithmetic wins. A year, a month name,
                // "today" or "between … and …" still says dates.
                if Self.isBareDayAndMonth(split.lhs), Self.isBareDayAndMonth(split.rhs) { continue }
                pairs.append((split.rhs, split.lhs))
            }
            // Two days, not two times of day.
            guard let (start, end) = pairs.lazy.compactMap({ pair -> (Moment, Moment)? in
                guard self.parseDay(pair.0, preferFuture: false) != nil || self.parseISO(pair.0) != nil,
                      self.parseDay(pair.1, preferFuture: false) != nil || self.parseISO(pair.1) != nil,
                      let start = self.parseMoment(pair.0, preferFuture: false),
                      let end = self.parseMoment(pair.1, preferFuture: false) else { return nil }
                return (start, end)
            }).first else { return nil }
            let from = calendar.startOfDay(for: start.date)
            let to = calendar.startOfDay(for: end.date)
            guard let days = calendar.dateComponents([.day], from: from, to: to).day else { return nil }
            let formatter = DateComponentsFormatter()
            formatter.calendar = calendar
            formatter.unitsStyle = .full
            formatter.allowedUnits = [.day]
            formatter.zeroFormattingBehavior = .dropAll
            let title = formatter.string(from: DateComponents(day: abs(days))) ?? String(abs(days))
            return ThunderstormCalcAnswer(
                title: title,
                subtitle: "\(start.date.formatted(date: .abbreviated, time: .omitted)) → \(end.date.formatted(date: .abbreviated, time: .omitted))",
                copyText: String(abs(days)),
                label: .elapsed
            )
        }

        // MARK: Date ± duration

        func arithmeticAnswer(_ text: String) -> ThunderstormCalcAnswer? {
            // "10 workdays from today", "3 weeks after 1 june", "2 days before christmas".
            if let groups = ThunderstormCalcDates.captures("(.+?) (from|after|before) (.+)", in: text),
               let durationText = groups[0], let direction = groups[1], let phrase = groups[2],
               let duration = parseDuration(durationText), let base = parseMoment(phrase, preferFuture: true) {
                return apply(duration, sign: direction == "before" ? -1 : 1, to: base)
            }
            // "today + 3 weeks", "31.1 + 1 month", "now - 90 min".
            for split in Self.splits(text, operators: ["+", " - ", " plus ", " minus "]) {
                guard let duration = parseDuration(split.rhs),
                      let base = parseMoment(split.lhs, preferFuture: false) else { continue }
                return apply(duration, sign: split.op == "-" || split.op == "minus" ? -1 : 1, to: base)
            }
            return nil
        }

        private func apply(_ duration: DurationParts, sign: Int, to base: Moment) -> ThunderstormCalcAnswer? {
            var date = base.date
            if duration.workdays != 0 {
                date = addingWorkdays(sign * duration.workdays, to: calendar.startOfDay(for: date))
            }
            var components = DateComponents()
            components.year = sign * duration.years
            components.month = sign * duration.months
            components.day = sign * (duration.weeks * 7 + duration.days)
            components.hour = sign * duration.hours
            components.minute = sign * duration.minutes
            components.second = sign * duration.seconds
            guard let result = calendar.date(byAdding: components, to: date) else { return nil }
            let showsTime = base.hasTime || duration.hasTime
            return dateAnswer(Moment(date: result, hasTime: showsTime), label: duration.workdays != 0 ? .workdays : .date)
        }

        /// Whole weeks at once, then a day at a time for the rest. At least
        /// one workday is left to step to, so the answer lands on a workday
        /// exactly as walking every day would.
        func addingWorkdays(_ count: Int, to date: Date) -> Date {
            guard count != 0 else { return date }
            let step = count < 0 ? -1 : 1
            var remaining = abs(count)
            let perWeek = workdaysPerWeek(after: date)
            guard perWeek > 0 else { return date }
            let weeks = (remaining - 1) / perWeek
            var cursor = date
            if weeks > 0 {
                cursor = calendar.date(byAdding: .day, value: step * weeks * 7, to: date) ?? date
                remaining -= weeks * perWeek
            }
            // At most `perWeek` workdays are left, all within the next week.
            var steps = 0
            while remaining > 0, steps < 14 {
                guard let next = calendar.date(byAdding: .day, value: step, to: cursor) else { break }
                cursor = next
                if !calendar.isDateInWeekend(cursor) { remaining -= 1 }
                steps += 1
            }
            return cursor
        }

        // MARK: Phrases

        func phraseAnswer(_ text: String) -> ThunderstormCalcAnswer? {
            // "in 3 hours", "in 2 weeks".
            if let groups = ThunderstormCalcDates.captures("in (.+)", in: text),
               let durationText = groups[0], let duration = parseDuration(durationText) {
                return apply(duration, sign: 1, to: Moment(date: now, hasTime: duration.hasTime))
            }
            // "3 days ago", "2 hours from now".
            if let groups = ThunderstormCalcDates.captures("(.+?) (ago|earlier|from now|later|hence)", in: text),
               let durationText = groups[0], let direction = groups[1], let duration = parseDuration(durationText) {
                let sign = direction == "ago" || direction == "earlier" ? -1 : 1
                return apply(duration, sign: sign, to: Moment(date: now, hasTime: duration.hasTime))
            }
            // "next friday", "last monday", "tomorrow at 5pm": a date said
            // relatively, or with a time.
            let relativeWords = ["next ", "last ", "this ", "day after", "day before", " at ", "tomorrow ", "today ", "yesterday "]
            guard relativeWords.contains(where: { text.contains($0) }) || text.contains(":") || text.hasSuffix("am") || text.hasSuffix("pm"),
                  // A time on its own is not a date ("5pm").
                  parseTime(text) == nil,
                  let moment = parseMoment(text, preferFuture: true) else { return nil }
            return dateAnswer(moment)
        }

        // MARK: Answers

        func dateAnswer(_ moment: Moment, label: ThunderstormCalcLabel = .date) -> ThunderstormCalcAnswer {
            let title = moment.date.formatted(date: .complete, time: moment.hasTime ? .shortened : .omitted)
            return ThunderstormCalcAnswer(
                title: title,
                subtitle: relative(moment.date, hasTime: moment.hasTime),
                copyText: title,
                label: label
            )
        }

        /// "in 5 days", "tomorrow", "3 hours ago".
        func relative(_ date: Date, hasTime: Bool) -> String {
            let formatter = RelativeDateTimeFormatter()
            formatter.locale = locale
            formatter.unitsStyle = .full
            formatter.dateTimeStyle = .named
            if hasTime {
                return formatter.localizedString(for: date, relativeTo: now)
            }
            let days = calendar.dateComponents([.day], from: today, to: calendar.startOfDay(for: date)).day ?? 0
            return formatter.localizedString(from: DateComponents(day: days))
        }

        // MARK: Moments

        /// A date, a time, or both: "today", "next friday", "9 apr 2027",
        /// "31.1", "1/31", "2026-10-04", "5pm", "tomorrow at 17:30".
        func parseMoment(_ rawText: String, preferFuture: Bool = true) -> Moment? {
            let text = rawText.trimmingCharacters(in: .whitespaces)
            guard !text.isEmpty else { return nil }
            if text == "now" { return Moment(date: now, hasTime: true) }
            if let iso = parseISO(text) { return iso }

            // "<date> at <time>", "<date> <time>".
            if let groups = ThunderstormCalcDates.captures("(.+?)(?: at | )(\\d{1,2}(?::\\d{2})? ?(?:am|pm|a\\.m\\.|p\\.m\\.)?|\\d{1,2}:\\d{2}|noon|midnight)", in: text),
               let dayText = groups[0], let timeText = groups[1],
               let day = parseDay(dayText, preferFuture: preferFuture),
               let time = parseTime(timeText) {
                return combine(day, time)
            }
            if let day = parseDay(text, preferFuture: preferFuture) {
                return Moment(date: day, hasTime: false)
            }
            if let time = parseTime(text) {
                var moment = combine(today, time)
                // "until 5pm" after five means tomorrow's.
                if preferFuture, moment.date < now, let next = calendar.date(byAdding: .day, value: 1, to: moment.date) {
                    moment = Moment(date: next, hasTime: true)
                }
                return moment
            }
            return nil
        }

        private func combine(_ day: Date, _ time: (hour: Int, minute: Int)) -> Moment {
            let date = calendar.date(bySettingHour: time.hour, minute: time.minute, second: 0, of: day) ?? day
            return Moment(date: date, hasTime: true)
        }

        func parseISO(_ text: String) -> Moment? {
            guard ThunderstormCalcDates.captures("\\d{4}-\\d{2}-\\d{2}(?:[t ]\\d{2}:\\d{2}(?::\\d{2}(?:\\.\\d+)?)?(?:z|[+-]\\d{2}:?\\d{2})?)?", in: text) != nil else {
                return nil
            }
            let upper = text.uppercased().replacingOccurrences(of: " ", with: "T")
            let formatter = ISO8601DateFormatter()
            let attempts: [ISO8601DateFormatter.Options] = [
                [.withInternetDateTime, .withFractionalSeconds],
                [.withInternetDateTime],
                [.withFullDate, .withTime, .withColonSeparatorInTime],
                [.withFullDate, .withTime, .withColonSeparatorInTime, .withTimeZone],
            ]
            for options in attempts {
                formatter.formatOptions = options
                formatter.timeZone = calendar.timeZone
                if let date = formatter.date(from: upper) { return Moment(date: date, hasTime: true) }
            }
            // "2026-10-04T09:30" with no seconds.
            if let groups = ThunderstormCalcDates.captures("(\\d{4})-(\\d{2})-(\\d{2})(?:t(\\d{2}):(\\d{2}))?", in: text),
               let year = groups[0].flatMap(Int.init), let month = groups[1].flatMap(Int.init), let day = groups[2].flatMap(Int.init) {
                var components = DateComponents(year: year, month: month, day: day)
                let hasTime = groups[3] != nil
                components.hour = groups[3].flatMap(Int.init)
                components.minute = groups[4].flatMap(Int.init)
                guard (1...12).contains(month), (1...31).contains(day), let date = calendar.date(from: components) else { return nil }
                return Moment(date: date, hasTime: hasTime)
            }
            return nil
        }

        /// A day: today, tomorrow, weekdays, holidays, dot, slash and
        /// written dates.
        func parseDay(_ rawText: String, preferFuture: Bool) -> Date? {
            let text = rawText.trimmingCharacters(in: .whitespaces)
            switch text {
            case "today": return today
            case "tomorrow": return calendar.date(byAdding: .day, value: 1, to: today)
            case "yesterday": return calendar.date(byAdding: .day, value: -1, to: today)
            case "day after tomorrow", "the day after tomorrow": return calendar.date(byAdding: .day, value: 2, to: today)
            case "day before yesterday", "the day before yesterday": return calendar.date(byAdding: .day, value: -2, to: today)
            case "christmas", "christmas day", "xmas": return nextOccurrence(month: 12, day: 25, preferFuture: preferFuture)
            case "christmas eve": return nextOccurrence(month: 12, day: 24, preferFuture: preferFuture)
            case "new year", "new years", "new year's", "new year's day", "new years day": return nextOccurrence(month: 1, day: 1, preferFuture: true)
            case "new year's eve", "new years eve": return nextOccurrence(month: 12, day: 31, preferFuture: preferFuture)
            case "halloween": return nextOccurrence(month: 10, day: 31, preferFuture: preferFuture)
            case "valentine's day", "valentines day", "valentine's", "valentines": return nextOccurrence(month: 2, day: 14, preferFuture: preferFuture)
            default: break
            }

            // "next friday", "last monday", "this sunday", "friday".
            if let groups = ThunderstormCalcDates.captures("(?:(next|last|this|coming|previous) )?([a-z\\u00C0-\\u024F]+)", in: text),
               let name = groups[1], let weekday = weekdayNumber(name) {
                return weekdayDate(weekday, qualifier: groups[0], preferFuture: preferFuture)
            }
            // "next week", "last month", "next year".
            if let groups = ThunderstormCalcDates.captures("(next|last|this) (week|month|year)", in: text),
               let qualifier = groups[0], let unit = groups[1] {
                let value = qualifier == "next" ? 1 : (qualifier == "last" ? -1 : 0)
                let component: Calendar.Component = unit == "week" ? .weekOfYear : (unit == "month" ? .month : .year)
                return calendar.date(byAdding: component, value: value, to: today)
            }
            // "31.1", "31.1.", "31.1.2027", "31.01.27": day first. A year
            // follows a dot of its own, so a decimal ("10.125", "12.500")
            // is never read as day, month and a two digit year.
            if let groups = ThunderstormCalcDates.captures("(\\d{1,2})\\.(\\d{1,2})(?:\\.(\\d{2,4}))?\\.?", in: text),
               let day = groups[0].flatMap(Int.init), let month = groups[1].flatMap(Int.init) {
                return makeDate(day: day, month: month, year: groups[2].flatMap(Int.init), preferFuture: preferFuture)
            }
            // "1/31", "31/1/2027": the Mac's order, unless the first part
            // can only be a day.
            if let groups = ThunderstormCalcDates.captures("(\\d{1,2})/(\\d{1,2})(?:/(\\d{2,4}))?", in: text),
               let first = groups[0].flatMap(Int.init), let second = groups[1].flatMap(Int.init) {
                var monthFirst = isMonthFirst
                if first > 12 { monthFirst = false }
                if second > 12 { monthFirst = true }
                let (day, month) = monthFirst ? (second, first) : (first, second)
                return makeDate(day: day, month: month, year: groups[2].flatMap(Int.init), preferFuture: preferFuture)
            }
            // "9 apr", "9th april 2027", "april 9", "apr 9, 2027".
            if let groups = ThunderstormCalcDates.captures("(\\d{1,2})(?:st|nd|rd|th)?(?: of)? ([a-z\\u00C0-\\u024F.]+),?(?: (\\d{4}))?", in: text),
               let day = groups[0].flatMap(Int.init), let monthName = groups[1], let month = monthNumber(monthName) {
                return makeDate(day: day, month: month, year: groups[2].flatMap(Int.init), preferFuture: preferFuture)
            }
            if let groups = ThunderstormCalcDates.captures("([a-z\\u00C0-\\u024F.]+) (\\d{1,2})(?:st|nd|rd|th)?,?(?: (\\d{4}))?", in: text),
               let monthName = groups[0], let month = monthNumber(monthName), let day = groups[1].flatMap(Int.init) {
                return makeDate(day: day, month: month, year: groups[2].flatMap(Int.init), preferFuture: preferFuture)
            }
            return nil
        }

        private var isMonthFirst: Bool {
            let format = DateFormatter.dateFormat(fromTemplate: "Md", options: 0, locale: locale) ?? "M/d"
            guard let month = format.firstIndex(of: "M"), let day = format.firstIndex(of: "d") else { return true }
            return month < day
        }

        private func makeDate(day: Int, month: Int, year: Int?, preferFuture: Bool) -> Date? {
            guard (1...12).contains(month), (1...31).contains(day) else { return nil }
            var resolvedYear = year
            if let year, year < 100 { resolvedYear = 2000 + year }
            if let resolvedYear {
                let components = DateComponents(year: resolvedYear, month: month, day: day)
                guard let date = calendar.date(from: components),
                      calendar.component(.day, from: date) == day else { return nil }
                return date
            }
            return nextOccurrence(month: month, day: day, preferFuture: preferFuture)
        }

        /// This year's date, or next year's once it has passed (for "till").
        private func nextOccurrence(month: Int, day: Int, preferFuture: Bool) -> Date? {
            let year = calendar.component(.year, from: today)
            guard let thisYear = calendar.date(from: DateComponents(year: year, month: month, day: day)),
                  calendar.component(.day, from: thisYear) == day else { return nil }
            if preferFuture, thisYear < today {
                return calendar.date(from: DateComponents(year: year + 1, month: month, day: day))
            }
            return thisYear
        }

        private func weekdayDate(_ weekday: Int, qualifier: String?, preferFuture: Bool) -> Date? {
            let current = calendar.component(.weekday, from: today)
            var forward = (weekday - current + 7) % 7
            switch qualifier {
            case "next", "coming":
                if forward == 0 { forward = 7 }
                return calendar.date(byAdding: .day, value: forward, to: today)
            case "last", "previous":
                var back = (current - weekday + 7) % 7
                if back == 0 { back = 7 }
                return calendar.date(byAdding: .day, value: -back, to: today)
            case "this":
                return calendar.date(byAdding: .day, value: forward, to: today)
            default:
                if !preferFuture, forward != 0 {
                    let back = (current - weekday + 7) % 7
                    return calendar.date(byAdding: .day, value: -back, to: today)
                }
                return calendar.date(byAdding: .day, value: forward, to: today)
            }
        }

        private func weekdayNumber(_ name: String) -> Int? {
            let symbols = names(locale: locale) { ($0.weekdaySymbols ?? []) + ($0.shortWeekdaySymbols ?? []) }
            let english = names(locale: Locale(identifier: "en_US_POSIX")) { ($0.weekdaySymbols ?? []) + ($0.shortWeekdaySymbols ?? []) }
            let key = name.trimmingCharacters(in: CharacterSet(charactersIn: "."))
            for list in [english, symbols] {
                if let index = list.firstIndex(of: key) { return index % 7 + 1 }
            }
            let extra = ["tues": 3, "weds": 4, "thur": 5, "thurs": 5]
            return extra[key]
        }

        private func monthNumber(_ name: String) -> Int? {
            let key = name.trimmingCharacters(in: CharacterSet(charactersIn: "."))
            let english = names(locale: Locale(identifier: "en_US_POSIX")) { ($0.monthSymbols ?? []) + ($0.shortMonthSymbols ?? []) }
            let local = names(locale: locale) { ($0.monthSymbols ?? []) + ($0.shortMonthSymbols ?? []) + ($0.standaloneMonthSymbols ?? []) }
            for list in [english, local] {
                if let index = list.firstIndex(of: key) { return index % 12 + 1 }
            }
            if key == "sept" { return 9 }
            return nil
        }

        private func names(locale: Locale, _ pick: (DateFormatter) -> [String]?) -> [String] {
            let formatter = DateFormatter()
            formatter.locale = locale
            return (pick(formatter) ?? []).map {
                $0.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: locale)
                    .trimmingCharacters(in: CharacterSet(charactersIn: "."))
            }
        }

        /// "5pm", "5:30 pm", "17:00", "17h30", "noon", "midnight".
        func parseTime(_ rawText: String) -> (hour: Int, minute: Int)? {
            let text = rawText.replacingOccurrences(of: ".", with: "").trimmingCharacters(in: .whitespaces)
            if text == "noon" || text == "midday" { return (12, 0) }
            if text == "midnight" { return (0, 0) }
            guard let groups = ThunderstormCalcDates.captures("(\\d{1,2})(?:([:h])(\\d{2})?)? ?(am|pm)?", in: text),
                  var hour = groups[0].flatMap(Int.init) else { return nil }
            let separator = groups[1]
            let minute = groups[2].flatMap(Int.init) ?? 0
            let meridiem = groups[3]
            // A bare number is not a time, and "5:" is not one yet.
            guard separator != nil || meridiem != nil else { return nil }
            if separator == ":", groups[2] == nil { return nil }
            guard minute < 60 else { return nil }
            if let meridiem {
                guard (1...12).contains(hour) else { return nil }
                if meridiem == "pm", hour != 12 { hour += 12 }
                if meridiem == "am", hour == 12 { hour = 0 }
            }
            guard (0...23).contains(hour) else { return nil }
            return (hour, minute)
        }

        // MARK: Durations

        struct DurationParts {
            var years = 0, months = 0, weeks = 0, days = 0, hours = 0, minutes = 0, seconds = 0, workdays = 0
            var hasTime: Bool { hours != 0 || minutes != 0 || seconds != 0 }
        }

        /// "3 weeks", "1 month 2 days", "90 min", "1h 30m", "10 workdays".
        func parseDuration(_ rawText: String) -> DurationParts? {
            let text = rawText.replacingOccurrences(of: ",", with: " ").replacingOccurrences(of: " and ", with: " ")
            guard let regex = Self.durationRegex else { return nil }
            let range = NSRange(text.startIndex..., in: text)
            let matches = regex.matches(in: text, range: range)
            guard !matches.isEmpty else { return nil }
            // Every word belongs to an amount.
            var covered = text
            for match in matches.reversed() {
                if let swiftRange = Range(match.range, in: covered) { covered.replaceSubrange(swiftRange, with: "") }
            }
            guard covered.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }

            let words = ["a": 1, "an": 1, "one": 1, "two": 2, "three": 3, "four": 4, "five": 5,
                         "six": 6, "seven": 7, "eight": 8, "nine": 9, "ten": 10]
            var duration = DurationParts()
            for match in matches {
                guard let amountRange = Range(match.range(at: 1), in: text),
                      let unitRange = Range(match.range(at: 2), in: text) else { return nil }
                let amountText = String(text[amountRange]).lowercased()
                let unit = DurationUnit(String(text[unitRange]).lowercased().replacingOccurrences(of: " ", with: ""))
                // The amount is range checked before it becomes an Int:
                // "in 99999999999999999999 days" trapped converting it and
                // took the whole app down.
                guard let amount = Double(amountText) ?? words[amountText].map(Double.init),
                      amount.isFinite, amount >= 0, amount <= unit.limit else { return nil }
                let whole = Int(amount)
                let fraction = amount - Double(whole)
                switch unit {
                case .workdays: duration.workdays += whole
                case .years: duration.years += whole; duration.months += Int((fraction * 12).rounded())
                case .months: duration.months += whole; duration.days += Int((fraction * 30).rounded())
                case .weeks: duration.weeks += whole; duration.days += Int((fraction * 7).rounded())
                case .days: duration.days += whole; duration.hours += Int((fraction * 24).rounded())
                case .hours: duration.hours += whole; duration.minutes += Int((fraction * 60).rounded())
                case .minutes: duration.minutes += whole; duration.seconds += Int((fraction * 60).rounded())
                case .seconds: duration.seconds += Int(amount.rounded())
                }
            }
            // Several amounts add up ("9000 years 9000 years"): the sum keeps
            // to the same limits, so the date arithmetic never sees more.
            guard duration.isWithinLimits else { return nil }
            return duration
        }

        private static let durationRegex = try? NSRegularExpression(
            pattern: "(\\d+(?:\\.\\d+)?|an?|one|two|three|four|five|six|seven|eight|nine|ten) ?(business days?|work ?days?|weekdays?|years?|yrs?|y|months?|mos?|weeks?|wks?|w|days?|d|hours?|hrs?|h|minutes?|mins?|m|seconds?|secs?|s)\\b",
            options: [.caseInsensitive]
        )
    }

    /// What one amount in a duration counts, and the most of it a duration
    /// may name: about ten thousand years of each, far past any date worth
    /// asking for. Under these limits no conversion to Int traps and no sum
    /// in the date arithmetic overflows (a query is 256 characters at most).
    enum DurationUnit {
        case workdays, years, months, weeks, days, hours, minutes, seconds

        init(_ unit: String) {
            switch unit {
            case _ where unit.hasPrefix("business") || unit.hasPrefix("work") || unit.hasPrefix("weekday"):
                self = .workdays
            case "y", "yr", "yrs", "year", "years": self = .years
            case "mo", "mos", "month", "months": self = .months
            case "w", "wk", "wks", "week", "weeks": self = .weeks
            case "d", "day", "days": self = .days
            case "h", "hr", "hrs", "hour", "hours": self = .hours
            case "m", "min", "mins", "minute", "minutes": self = .minutes
            default: self = .seconds
            }
        }

        var limit: Double {
            switch self {
            case .years: return 10_000
            case .months: return 120_000
            case .weeks: return 521_800
            case .days, .workdays: return 3_652_500
            case .hours: return 8.8e7
            case .minutes: return 5.3e9
            case .seconds: return 3.2e11
            }
        }
    }
}

extension ThunderstormCalcDates.Parser.DurationParts {
    var isWithinLimits: Bool {
        typealias Unit = ThunderstormCalcDates.DurationUnit
        let parts: [(Int, Unit)] = [
            (years, .years), (months, .months), (weeks, .weeks), (days, .days),
            (hours, .hours), (minutes, .minutes), (seconds, .seconds), (workdays, .workdays),
        ]
        return parts.allSatisfy { part in Double(part.0) <= part.1.limit }
    }
}
