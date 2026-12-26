import DroppyKit
import Foundation

/// Exchange rates for the calculator, every rate as units per euro.
///
/// The European Central Bank's daily reference rates come first, for the
/// thirty or so currencies it publishes. Everything else (about 130 more
/// currencies and the common cryptocurrencies) comes from a free daily
/// source, fetched only when a query names one of them. Both are cached on
/// disk, so answers work offline with the last rates, and both are fetched
/// anonymously: no cookies, no identifiers, nothing but the request.
actor ThunderstormCurrencyRateStore {
    static let shared = ThunderstormCurrencyRateStore()

    struct Snapshot: Codable, Sendable {
        let baseCurrencyCode: String
        let publishedAt: Date
        let fetchedAt: Date
        let rates: [String: Double]

        func conversionRate(from sourceCurrencyCode: String, to targetCurrencyCode: String) -> Double? {
            let sourceCode = sourceCurrencyCode.uppercased()
            let targetCode = targetCurrencyCode.uppercased()

            guard let sourceRate = rates[sourceCode],
                  let targetRate = rates[targetCode],
                  sourceRate > 0 else {
                return nil
            }

            let valueInEuro = 1 / sourceRate
            return valueInEuro * targetRate
        }

        func convert(_ amount: Double, from sourceCurrencyCode: String, to targetCurrencyCode: String) -> Double? {
            guard let rate = conversionRate(from: sourceCurrencyCode, to: targetCurrencyCode) else {
                return nil
            }
            return amount * rate
        }

        var isFresh: Bool {
            Date().timeIntervalSince(fetchedAt) < 43_200
        }
    }

    /// The rates a query can use: the central bank's where it has one, the
    /// daily source's for the rest.
    struct Rates: Sendable {
        let rates: [String: Double]
        let central: Snapshot?
        let extended: Snapshot?

        /// Whether both currencies come from the central bank.
        func isCentralBankPair(_ source: String, _ target: String) -> Bool {
            guard let central else { return false }
            return central.rates[source] != nil && central.rates[target] != nil
        }

        /// When the rates for this pair were published.
        func publishedAt(_ source: String, _ target: String) -> Date? {
            isCentralBankPair(source, target) ? central?.publishedAt : (extended?.publishedAt ?? central?.publishedAt)
        }
    }

    private static let dailyRatesURL = URL(string: "https://www.ecb.europa.eu/stats/eurofxref/eurofxref-daily.xml")!

    /// The free daily source for everything the central bank leaves out,
    /// with its mirror.
    private static let extendedRatesURLs = [
        URL(string: "https://cdn.jsdelivr.net/npm/@fawazahmed0/currency-api@latest/v1/currencies/eur.min.json")!,
        URL(string: "https://latest.currency-api.pages.dev/v1/currencies/eur.min.json")!,
    ]

    /// After a failed fetch, the next try waits this long, doubling each
    /// time (30 s, 1 min, 2 min… up to 6 h).
    private static let firstBackoff: TimeInterval = 30
    private static let longestBackoff: TimeInterval = 6 * 3600

    private let session: URLSession
    private let storageURL: URL
    private let extendedStorageURL: URL
    private var snapshot: Snapshot?
    private var refreshTask: Task<Snapshot?, Never>?
    private var extendedSnapshot: Snapshot?
    private var extendedTask: Task<Snapshot?, Never>?
    private var extendedFailures = 0
    private var extendedRetryAt: Date?
    private var retryScheduled = false
    private var centralFailures = 0
    private var centralRetryAt: Date?

    private init() {
        let applicationSupportURL = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        )[0]
        let legacyDirectory = applicationSupportURL.appendingPathComponent("Droppy", isDirectory: true)
        storageURL = ThunderstormLibrary.storageFileURL(
            named: "currency-rates.json",
            legacyURL: legacyDirectory.appendingPathComponent("thunderstorm_currency_rates.json")
        )
        extendedStorageURL = ThunderstormLibrary.storageFileURL(
            named: "currency-rates-extended.json",
            legacyURL: legacyDirectory.appendingPathComponent("thunderstorm_currency_rates_extended.json")
        )
        snapshot = Self.loadSnapshot(from: storageURL)
        extendedSnapshot = Self.loadSnapshot(from: extendedStorageURL)

        // Anonymous: no cookies, no cache shared with anything else, no
        // credentials, and a user agent that names no one.
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.httpAdditionalHeaders = ["User-Agent": "Allie"]
        configuration.timeoutIntervalForRequest = 6
        session = URLSession(configuration: configuration)
    }

    /// Fetches the central bank's rates when they are older than twelve
    /// hours, and waits for them (the launcher's warm-up calls this).
    func refreshIfNeeded() async {
        if let snapshot, snapshot.isFresh { return }
        _ = await refreshCentral()
    }

    /// The rates for `codes`: the central bank's, plus the daily source's
    /// when a code is one the central bank does not publish.
    func rates(covering codes: Set<String>) async -> Rates {
        let central = await currentSnapshot()
        var needsExtended = codes.contains { central?.rates[$0] == nil }
        if central == nil { needsExtended = true }
        let extended = needsExtended ? await currentExtendedSnapshot() : extendedSnapshot

        var merged = extended?.rates ?? [:]
        for (code, rate) in central?.rates ?? [:] {
            merged[code] = rate
        }
        merged["EUR"] = 1
        return Rates(rates: merged, central: central, extended: extended)
    }

    /// Stale while revalidate: rates kept from before answer at once,
    /// however old, while one fetch in the background replaces them. Only
    /// a Mac with no rates at all waits for the network. (Every currency
    /// question used to wait up to six seconds on a slow or captive
    /// network, again on every keystroke, holding the final results.)
    func currentSnapshot() async -> Snapshot? {
        guard let snapshot else { return await refreshCentral() }
        if !snapshot.isFresh, refreshTask == nil, !isCentralBackingOff {
            Task(priority: .utility) { [weak self] in
                await self?.refreshIfNeeded()
            }
        }
        return snapshot
    }

    private var isCentralBackingOff: Bool {
        centralRetryAt.map { Date() < $0 } ?? false
    }

    /// The one fetch of the central bank's rates, joined by every caller
    /// while it runs. A failure backs off like the daily source's does.
    private func refreshCentral() async -> Snapshot? {
        if let refreshTask {
            return await refreshTask.value ?? snapshot
        }
        if isCentralBackingOff { return snapshot }

        let task = Task<Snapshot?, Never> { [session, storageURL] in
            do {
                let request = URLRequest(
                    url: Self.dailyRatesURL,
                    cachePolicy: .reloadRevalidatingCacheData,
                    timeoutInterval: 6
                )
                let (data, response) = try await session.data(for: request)
                guard let httpResponse = response as? HTTPURLResponse,
                      (200..<300).contains(httpResponse.statusCode),
                      let parsedSnapshot = try Self.parseSnapshot(from: data) else {
                    return nil
                }

                Self.persist(parsedSnapshot, to: storageURL)
                return parsedSnapshot
            } catch {
                return nil
            }
        }

        refreshTask = task
        let refreshedSnapshot = await task.value
        refreshTask = nil

        if let refreshedSnapshot {
            snapshot = refreshedSnapshot
            centralFailures = 0
            centralRetryAt = nil
            return refreshedSnapshot
        }

        centralFailures += 1
        let delay = min(Self.longestBackoff, Self.firstBackoff * pow(2, Double(centralFailures - 1)))
        centralRetryAt = Date().addingTimeInterval(delay)
        return snapshot
    }

    /// The daily source's rates, stale while revalidate like the central
    /// bank's: the last ones kept answer at once while a background fetch
    /// (the mirror if the first fails) replaces them, and only a Mac with
    /// none waits. Failures back off, and one retry is scheduled so the
    /// rates arrive without the user typing again.
    private func currentExtendedSnapshot() async -> Snapshot? {
        guard let extendedSnapshot else { return await refreshExtended() }
        if !extendedSnapshot.isFresh, extendedTask == nil, !isExtendedBackingOff {
            Task(priority: .utility) { [weak self] in
                _ = await self?.refreshExtended()
            }
        }
        return extendedSnapshot
    }

    private var isExtendedBackingOff: Bool {
        extendedRetryAt.map { Date() < $0 } ?? false
    }

    private func refreshExtended() async -> Snapshot? {
        if let extendedSnapshot, extendedSnapshot.isFresh {
            return extendedSnapshot
        }
        if isExtendedBackingOff {
            return extendedSnapshot
        }
        if let extendedTask {
            return await extendedTask.value ?? extendedSnapshot
        }

        let task = Task<Snapshot?, Never> { [session, extendedStorageURL] in
            for url in Self.extendedRatesURLs {
                let request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 6)
                guard let (data, response) = try? await session.data(for: request),
                      let httpResponse = response as? HTTPURLResponse,
                      (200..<300).contains(httpResponse.statusCode),
                      let parsed = Self.parseExtendedSnapshot(from: data) else { continue }
                Self.persist(parsed, to: extendedStorageURL)
                return parsed
            }
            return nil
        }
        extendedTask = task
        let refreshed = await task.value
        extendedTask = nil

        if let refreshed {
            extendedSnapshot = refreshed
            extendedFailures = 0
            extendedRetryAt = nil
            return refreshed
        }

        extendedFailures += 1
        let delay = min(Self.longestBackoff, Self.firstBackoff * pow(2, Double(extendedFailures - 1)))
        extendedRetryAt = Date().addingTimeInterval(delay)
        scheduleRetry(after: delay)
        return extendedSnapshot
    }

    /// One quiet retry in the background, a few times at most.
    private func scheduleRetry(after delay: TimeInterval) {
        guard !retryScheduled, extendedFailures <= 4 else { return }
        retryScheduled = true
        Task(priority: .utility) { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            await self?.retryExtended()
        }
    }

    private func retryExtended() async {
        retryScheduled = false
        extendedRetryAt = nil
        _ = await refreshExtended()
    }

    private static func loadSnapshot(from url: URL) -> Snapshot? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Snapshot.self, from: data)
    }

    private static func persist(_ snapshot: Snapshot, to url: URL) {
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        try? data.write(to: url, options: [.atomic])
    }

    private static func parseSnapshot(from data: Data) throws -> Snapshot? {
        let parserDelegate = ECBExchangeRateXMLParser()
        let parser = XMLParser(data: data)
        parser.delegate = parserDelegate

        guard parser.parse(),
              let publishedAt = parserDelegate.publishedAt,
              parserDelegate.rates.isEmpty == false else {
            return nil
        }

        var rates = parserDelegate.rates
        rates["EUR"] = 1

        return Snapshot(
            baseCurrencyCode: "EUR",
            publishedAt: publishedAt,
            fetchedAt: Date(),
            rates: rates
        )
    }

    /// `{"date": "2026-10-04", "eur": {"usd": 1.17, "btc": 0.0000098, …}}`.
    private static func parseExtendedSnapshot(from data: Data) -> Snapshot? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let table = object["eur"] as? [String: Any] else { return nil }
        var rates: [String: Double] = [:]
        for (code, value) in table {
            let rate = (value as? Double) ?? (value as? NSNumber)?.doubleValue
            guard let rate, rate > 0, rate.isFinite else { continue }
            rates[code.uppercased()] = rate
        }
        guard rates.count > 30 else { return nil }
        rates["EUR"] = 1
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .iso8601)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        let published = (object["date"] as? String).flatMap { formatter.date(from: $0) } ?? Date()
        return Snapshot(baseCurrencyCode: "EUR", publishedAt: published, fetchedAt: Date(), rates: rates)
    }
}

private final class ECBExchangeRateXMLParser: NSObject, XMLParserDelegate {
    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .iso8601)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }()

    var publishedAt: Date?
    var rates: [String: Double] = [:]

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String : String] = [:]
    ) {
        guard elementName == "Cube" else { return }

        if let dateString = attributeDict["time"] {
            publishedAt = Self.dateFormatter.date(from: dateString)
        }

        if let currencyCode = attributeDict["currency"]?.uppercased(),
           let rateString = attributeDict["rate"],
           let rate = Double(rateString) {
            rates[currencyCode] = rate
        }
    }
}
