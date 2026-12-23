import DroppyKit
import Foundation

/// Shorthand for the canonical usage-store key vocabulary. Boost lookups and
/// `ThunderstormSearchResult.id` are built from the same functions so they
/// cannot drift apart the way they had.
private typealias UsageKey = ThunderstormSearchResult.UsageIdentifier

enum ThunderstormNoSpaceScriptQuery {
    static func hasSearchComplexity(_ query: String, minimumCharacterCount: Int = 4) -> Bool {
        guard query.contains(where: \Character.isWhitespace) == false else { return false }

        var searchableCharacterCount = 0
        var containsNoSpaceScriptCharacter = false
        for character in query where character.isLetter || character.isNumber {
            searchableCharacterCount += 1
            if character.unicodeScalars.contains(where: isNoSpaceScriptScalar(_:)) {
                containsNoSpaceScriptCharacter = true
            }
        }

        return containsNoSpaceScriptCharacter
            && searchableCharacterCount >= minimumCharacterCount
    }

    private static func isNoSpaceScriptScalar(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x1100...0x11FF,   // Hangul Jamo
             0x3040...0x30FF,   // Hiragana and Katakana
             0x3100...0x312F,   // Bopomofo
             0x3130...0x318F,   // Hangul Compatibility Jamo
             0x31A0...0x31BF,   // Bopomofo Extended
             0x31F0...0x31FF,   // Katakana Phonetic Extensions
             0x3400...0x4DBF,   // CJK Unified Ideographs Extension A
             0x4E00...0x9FFF,   // CJK Unified Ideographs
             0xA960...0xA97F,   // Hangul Jamo Extended-A
             0xAC00...0xD7AF,   // Hangul Syllables
             0xD7B0...0xD7FF,   // Hangul Jamo Extended-B
             0xF900...0xFAFF,   // CJK Compatibility Ideographs
             0xFF65...0xFF9F,   // Halfwidth Katakana
             0x20000...0x323AF: // CJK Unified Ideograph extensions
            return true
        default:
            return false
        }
    }
}

@MainActor
final class ThunderstormWebIntentEngine {
    static let shared = ThunderstormWebIntentEngine()

    struct SearchOutput {
        let priorityResults: [ThunderstormSearchResult]
        let trailingResults: [ThunderstormSearchResult]
    }

    private enum ProviderID: String {
        case web
        case google
        case youtube
        case github
        case wikipedia
        case maps
    }

    private struct SearchProvider {
        let id: ProviderID
        let title: String
        let symbolName: String
        let prefixes: [String]
        let commandPatterns: [ThunderstormLocalizedIntentParsing.CommandPattern]
        let homeURL: URL
        let searchURLBuilder: (String) -> URL?
    }

    private let providers: [SearchProvider]
    private lazy var directOpenPrefixes = Self.localizedAliases([
        "open", "visit", "go to", "browse", "website"
    ])
    private lazy var directOpenPatterns = [
        ThunderstormLocalizedIntentParsing.CommandPattern(
            localizedTemplate: String(
                localized: "Open \(ThunderstormLocalizedIntentParsing.objectMarker)",
                comment: "Thunderstorm command pattern. The placeholder is the website or URL to open."
            )
        )
    ]
    private lazy var questionLikePrefixes = Self.localizedAliases([
        "who", "what", "when", "where", "why", "how", "weather", "news",
        "define", "meaning of", "translate", "price of", "stock"
    ])

    private init() {
        let wikipediaHomeURL = Self.localizedWikipediaBaseURL
        let wikipediaSearchURL = wikipediaHomeURL.appending(path: "w/index.php")
        let mapsTitle = String(localized: "Maps")
        providers = [
            SearchProvider(
                id: .web,
                title: "Google",
                symbolName: "globe",
                prefixes: Self.localizedAliases([
                    "search", "search for", "search google for", "search web for",
                    "search the web for", "web", "look up"
                ]),
                commandPatterns: Self.searchCommandPatterns(providerTitle: "Google"),
                homeURL: URL(string: "https://www.google.com")!,
                searchURLBuilder: { query in
                    Self.makeURL(
                        baseURL: URL(string: "https://www.google.com/search")!,
                        queryItems: [URLQueryItem(name: "q", value: query)]
                    )
                }
            ),
            SearchProvider(
                id: .google,
                title: "Google",
                symbolName: "globe.badge.chevron.backward",
                prefixes: Self.localizedAliases(["google", "search google for"]),
                commandPatterns: Self.searchCommandPatterns(providerTitle: "Google"),
                homeURL: URL(string: "https://www.google.com")!,
                searchURLBuilder: { query in
                    Self.makeURL(
                        baseURL: URL(string: "https://www.google.com/search")!,
                        queryItems: [URLQueryItem(name: "q", value: query)]
                    )
                }
            ),
            SearchProvider(
                id: .youtube,
                title: "YouTube",
                symbolName: "play.tv.fill",
                prefixes: Self.localizedAliases(["youtube", "yt", "search youtube for"]),
                commandPatterns: Self.searchCommandPatterns(providerTitle: "YouTube"),
                homeURL: URL(string: "https://www.youtube.com")!,
                searchURLBuilder: { query in
                    Self.makeURL(
                        baseURL: URL(string: "https://www.youtube.com/results")!,
                        queryItems: [URLQueryItem(name: "search_query", value: query)]
                    )
                }
            ),
            SearchProvider(
                id: .github,
                title: "GitHub",
                symbolName: "chevron.left.forwardslash.chevron.right",
                prefixes: Self.localizedAliases(["github", "gh", "search github for"]),
                commandPatterns: Self.searchCommandPatterns(providerTitle: "GitHub"),
                homeURL: URL(string: "https://github.com")!,
                searchURLBuilder: { query in
                    Self.makeURL(
                        baseURL: URL(string: "https://github.com/search")!,
                        queryItems: [URLQueryItem(name: "q", value: query)]
                    )
                }
            ),
            SearchProvider(
                id: .wikipedia,
                title: "Wikipedia",
                symbolName: "book.closed.fill",
                prefixes: Self.localizedAliases(["wikipedia", "wiki", "search wikipedia for"]),
                commandPatterns: Self.searchCommandPatterns(providerTitle: "Wikipedia"),
                homeURL: wikipediaHomeURL,
                searchURLBuilder: { query in
                    Self.makeURL(
                        baseURL: wikipediaSearchURL,
                        queryItems: [URLQueryItem(name: "search", value: query)]
                    )
                }
            ),
            SearchProvider(
                id: .maps,
                title: mapsTitle,
                symbolName: "map.fill",
                prefixes: Self.localizedAliases([
                    "maps", "map", "search maps for", "directions to", "navigate to"
                ]),
                commandPatterns: Self.searchCommandPatterns(providerTitle: mapsTitle),
                homeURL: URL(string: "https://www.google.com/maps")!,
                searchURLBuilder: { query in
                    Self.makeURL(
                        baseURL: URL(string: "https://www.google.com/maps/search/")!,
                        queryItems: [
                            URLQueryItem(name: "api", value: "1"),
                            URLQueryItem(name: "query", value: query)
                        ]
                    )
                }
            )
        ]
    }

    func searchResults(for query: String, usageStore: ThunderstormUsageStore) -> SearchOutput {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedQuery.isEmpty == false else {
            return SearchOutput(priorityResults: [], trailingResults: [])
        }

        let normalizedQuery = normalize(query: trimmedQuery)

        if let directURLResult = directURLResult(originalQuery: trimmedQuery) {
            return SearchOutput(priorityResults: [directURLResult], trailingResults: [])
        }

        if let explicitProviderResult = explicitProviderResult(
            originalQuery: trimmedQuery,
            usageStore: usageStore
        ) {
            return SearchOutput(priorityResults: [explicitProviderResult], trailingResults: [])
        }

        let shouldPromoteGenericSearch = shouldPromoteGenericGoogleSearch(normalizedQuery: normalizedQuery)

        guard let genericWebResult = providerSearchResult(
            for: providers[0],
            query: trimmedQuery,
            usageStore: usageStore,
            score: shouldPromoteGenericSearch ? 1_420 : 120
        ) else {
            return SearchOutput(priorityResults: [], trailingResults: [])
        }

        if shouldPromoteGenericSearch {
            return SearchOutput(priorityResults: [genericWebResult], trailingResults: [])
        }

        return SearchOutput(priorityResults: [], trailingResults: [genericWebResult])
    }

    func isGoogleSearchResult(_ result: ThunderstormSearchResult) -> Bool {
        guard let url = result.url,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let host = components.host?.lowercased() else {
            return false
        }

        return host.contains("google.") && components.path == "/search"
    }

    func googleSearchQuery(for result: ThunderstormSearchResult) -> String? {
        guard isGoogleSearchResult(result),
              let url = result.url,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return nil
        }

        return components.queryItems?
            .first(where: { $0.name == "q" })?
            .value?
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func matchesGoogleSearchResult(_ result: ThunderstormSearchResult, normalizedQuery: String) -> Bool {
        guard let resultQuery = googleSearchQuery(for: result) else { return false }
        return normalize(query: resultQuery) == normalizedQuery
    }

    /// Text that is an address ("github.com/user/repo", "localhost:3000",
    /// "https://…", or "open apple.com") earns the Open in Browser row, at
    /// the top of the list. It is never an entry, so never a favourite, and
    /// it carries no usage boost because opening it teaches nothing
    /// (`ThunderstormFallbacks.open`).
    private func directURLResult(originalQuery: String) -> ThunderstormSearchResult? {
        let explicitCandidate = queryAfterFirstMatchingPrefix(
            in: originalQuery,
            patterns: directOpenPatterns,
            prefixes: directOpenPrefixes
        )
        let candidate = explicitCandidate ?? originalQuery

        guard let resolvedURL = Self.browserURL(for: candidate, isExplicit: explicitCandidate != nil) else {
            return nil
        }
        return Self.openInBrowserRow(for: resolvedURL)
    }

    // MARK: - Open in Browser

    /// The symbol only the Open in Browser row wears, which is how the
    /// launcher tells it from a web search row (`isOpenInBrowserRow`).
    nonisolated static let openInBrowserSymbol = "safari"

    /// Above every relevance tier and every learned boost; only an exact
    /// alias (and the argument rows it makes) sits higher.
    nonisolated static let openInBrowserScore: Double = 900_000

    nonisolated static func isOpenInBrowserRow(_ result: ThunderstormSearchResult) -> Bool {
        result.kind == .web
            && result.commandID == nil
            && result.symbolName == openInBrowserSymbol
    }

    nonisolated static func openInBrowserRow(for url: URL) -> ThunderstormSearchResult {
        ThunderstormSearchResult(
            kind: .web,
            title: String(localized: "Open in Browser"),
            subtitle: displayAddress(of: url),
            detail: url.absoluteString,
            url: url,
            score: openInBrowserScore,
            isRunning: false,
            symbolName: openInBrowserSymbol
        )
    }

    /// The address as a person types it: no scheme, no trailing slash.
    nonisolated static func displayAddress(of url: URL) -> String {
        var text = url.absoluteString
        for scheme in ["https://", "http://"] where text.lowercased().hasPrefix(scheme) {
            text = String(text.dropFirst(scheme.count))
            break
        }
        if text.hasSuffix("/") { text.removeLast() }
        return text
    }

    /// What `text` opens in a browser when it is an address, nil otherwise.
    ///
    /// - A full `http`/`https` URL.
    /// - `localhost`, an IPv4 address, a `.local` (and other private) name,
    ///   or any single name with a port ("nas:5000"): `http`, the way a
    ///   development server or a box on the network answers.
    /// - A domain with a known top-level domain, with or without a path
    ///   ("github.com/user/repo"): `https`. A top-level domain that is also
    ///   a common file extension ("readme.md", "build.sh", "Safari.app")
    ///   needs `www.`, a path or a port, so file names keep searching for
    ///   files. Typed after "open", any other top-level domain goes.
    nonisolated static func browserURL(for text: String, isExplicit: Bool = false) -> URL? {
        let candidate = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !candidate.isEmpty, !candidate.contains(where: { $0.isWhitespace }) else { return nil }

        if let url = URL(string: candidate),
           let scheme = url.scheme?.lowercased(),
           scheme == "http" || scheme == "https",
           let host = url.host, !host.isEmpty {
            return url
        }
        // Another scheme, or a file path: not an address for the browser.
        if candidate.contains("://") || candidate.hasPrefix("/") || candidate.hasPrefix("~") || candidate.hasPrefix(".") {
            return nil
        }

        let authorityEnd = candidate.firstIndex(where: { $0 == "/" || $0 == "?" || $0 == "#" }) ?? candidate.endIndex
        let authority = String(candidate[..<authorityEnd])
        let rest = String(candidate[authorityEnd...])
        // "name@host" reads as an email address.
        guard !authority.contains("@") else { return nil }

        var host = authority
        var port: String?
        if let colon = authority.lastIndex(of: ":") {
            host = String(authority[..<colon])
            let digits = String(authority[authority.index(after: colon)...])
            guard (2...5).contains(digits.count),
                  digits.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let number = Int(digits), number <= 65_535 else { return nil }
            port = digits
        }

        let lowerHost = host.lowercased()
        let labels = lowerHost.split(separator: ".", omittingEmptySubsequences: false)
        guard !labels.isEmpty, labels.allSatisfy(isHostLabel) else { return nil }

        let isLocal: Bool
        if lowerHost == "localhost" || lowerHost.hasSuffix(".localhost") || isIPv4(lowerHost) {
            isLocal = true
        } else if privateSuffixes.contains(where: { lowerHost.hasSuffix($0) }) {
            isLocal = true
        } else if labels.count == 1 {
            // One name with a port ("nas:5000"); one name alone is a word.
            guard port != nil, lowerHost.contains(where: { $0.isLetter }) else { return nil }
            isLocal = true
        } else {
            guard let tld = labels.last.map(String.init),
                  tld.count >= 2, tld.allSatisfy({ $0.isLetter }) else { return nil }
            if fileExtensionLikeTLDs.contains(tld) {
                guard lowerHost.hasPrefix("www.") || !rest.isEmpty || port != nil else { return nil }
            } else if !isExplicit, !commonTLDs.contains(tld) {
                guard rest.hasPrefix("/") else { return nil }
            }
            isLocal = false
        }

        return URL(string: (isLocal ? "http://" : "https://") + candidate)
    }

    private nonisolated static func isHostLabel(_ label: Substring) -> Bool {
        guard !label.isEmpty, label.count <= 63,
              label.first != "-", label.last != "-" else { return false }
        return label.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
    }

    private nonisolated static func isIPv4(_ host: String) -> Bool {
        let parts = host.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return false }
        return parts.allSatisfy { part in
            guard (1...3).contains(part.count), part.allSatisfy({ $0.isASCII && $0.isNumber }),
                  let value = Int(part) else { return false }
            return value <= 255
        }
    }

    private nonisolated static let privateSuffixes = [".local", ".lan", ".internal", ".home.arpa", ".test"]

    /// Top-level domains that are also file extensions people type.
    private nonisolated static let fileExtensionLikeTLDs: Set<String> = [
        "app", "ai", "md", "sh", "py", "rs", "pl", "ps", "so", "zip", "mov", "cc", "tf", "ml", "mk", "pm",
    ]

    /// The top-level domains people type without a path.
    private nonisolated static let commonTLDs: Set<String> = [
        "com", "org", "net", "edu", "gov", "mil", "int", "io", "dev", "co", "me", "gg", "tv", "xyz",
        "info", "biz", "pro", "tech", "online", "site", "store", "shop", "blog", "page", "cloud",
        "design", "news", "wiki", "live", "today", "world", "space", "art", "fun", "club", "top",
        "link", "email", "digital", "media", "network", "systems", "studio", "agency", "eu", "asia",
        "ac", "ad", "ae", "ag", "al", "am", "ar", "at", "au", "az", "ba", "be", "bg", "bh", "br", "by",
        "ca", "ch", "cl", "cn", "cr", "cy", "cz", "de", "dk", "do", "ec", "ee", "eg", "es", "fi", "fm",
        "fr", "ge", "gr", "gt", "hk", "hr", "hu", "id", "ie", "il", "in", "iq", "ir", "is", "it", "jo",
        "jp", "ke", "kr", "kw", "kz", "la", "lb", "li", "lk", "lt", "lu", "lv", "ly", "ma", "mc", "mn",
        "mo", "mt", "mu", "mx", "my", "ng", "nl", "no", "np", "nz", "om", "pa", "pe", "ph", "pk", "pr",
        "pt", "qa", "ro", "ru", "sa", "se", "sg", "si", "sk", "sn", "st", "su", "th", "tn", "to", "tr",
        "tw", "tz", "ua", "ug", "uk", "us", "uy", "uz", "ve", "vn", "ws", "za",
    ]

    // MARK: - Web search rows

    /// The id of the low "Search Google for …" row `searchResults(for:)`
    /// puts at the end for `text`, or nil when it would put no such row
    /// there (an address, an explicit provider, or a question that earns
    /// the promoted row at the top). The launcher drops that row: the Google
    /// fallback (`ThunderstormFallbacks`) stands in its place, in the order
    /// and with the switch the user gave it.
    func genericTrailingSearchRowID(for text: String) -> String? {
        let trimmedQuery = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedQuery.isEmpty == false,
              directURLResult(originalQuery: trimmedQuery) == nil else { return nil }
        for provider in providers where queryAfterFirstMatchingPrefix(
            in: trimmedQuery,
            patterns: provider.commandPatterns,
            prefixes: provider.prefixes
        ) != nil {
            return nil
        }
        guard !shouldPromoteGenericGoogleSearch(normalizedQuery: normalize(query: trimmedQuery)),
              let url = providers.first?.searchURLBuilder(trimmedQuery) else { return nil }
        return UsageKey.web(url)
    }

    /// A Google search for `text`, the same address the web search row uses.
    nonisolated static func googleSearchURL(for text: String) -> URL? {
        makeURL(
            baseURL: URL(string: "https://www.google.com/search")!,
            queryItems: [URLQueryItem(name: "q", value: text)]
        )
    }

    /// A DuckDuckGo search for `text`.
    nonisolated static func duckDuckGoSearchURL(for text: String) -> URL? {
        makeURL(
            baseURL: URL(string: "https://duckduckgo.com/")!,
            queryItems: [URLQueryItem(name: "q", value: text)]
        )
    }

    private func explicitProviderResult(
        originalQuery: String,
        usageStore: ThunderstormUsageStore
    ) -> ThunderstormSearchResult? {
        for provider in providers {
            guard let originalRemainder = queryAfterFirstMatchingPrefix(
                in: originalQuery,
                patterns: provider.commandPatterns,
                prefixes: provider.prefixes
            ) else {
                continue
            }

            let score: Double = originalRemainder.isEmpty ? 2_900 : 3_050
            return providerSearchResult(
                for: provider,
                query: originalRemainder,
                usageStore: usageStore,
                score: score
            )
        }

        return nil
    }

    private func providerSearchResult(
        for provider: SearchProvider,
        query: String,
        usageStore: ThunderstormUsageStore,
        score: Double
    ) -> ThunderstormSearchResult? {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let destinationURL = trimmedQuery.isEmpty
            ? provider.homeURL
            : provider.searchURLBuilder(trimmedQuery)

        guard let destinationURL else { return nil }

        let title = if trimmedQuery.isEmpty {
            String(localized: "Open \(provider.title)")
        } else {
            String(localized: "Search \(provider.title) for “\(trimmedQuery)”")
        }

        let subtitle = if trimmedQuery.isEmpty {
            String(localized: "Website")
        } else {
            provider.title
        }

        return ThunderstormSearchResult(
            kind: .web,
            title: title,
            subtitle: subtitle,
            detail: destinationURL.absoluteString,
            url: destinationURL,
            score: score + usageStore.boost(for: UsageKey.web(destinationURL)),
            isRunning: false,
            symbolName: provider.symbolName,
            utilityIdentifier: nil,
            utilityCopyText: nil
        )
    }

    private func queryAfterFirstMatchingPrefix(
        in query: String,
        patterns: [ThunderstormLocalizedIntentParsing.CommandPattern],
        prefixes: [String]
    ) -> String? {
        ThunderstormLocalizedIntentParsing.object(
            in: query,
            matching: patterns,
            orLeadingAny: prefixes
        )
    }

    private func shouldPromoteGenericGoogleSearch(normalizedQuery: String) -> Bool {
        guard normalizedQuery.isEmpty == false else { return false }
        guard normalizedQuery.contains("/") == false,
              normalizedQuery.contains(":") == false else {
            return false
        }

        if normalizedQuery.contains("?") {
            return true
        }

        if questionLikePrefixes.contains(where: { hasLeadingAlias($0, in: normalizedQuery) }) {
            return true
        }

        let localizedWordCount = localizedWords(in: normalizedQuery).count
        if localizedWordCount >= 3 {
            return true
        }

        // CJK writing systems intentionally form useful queries without spaces
        // and may be returned as one token even under localized segmentation.
        // Keep this fallback script-specific so ordinary Latin app/file queries
        // such as "test" do not become primary web-search results.
        return ThunderstormNoSpaceScriptQuery.hasSearchComplexity(normalizedQuery)
    }

    private func normalize(query: String) -> String {
        ThunderstormStringUtilities.normalized(query)
            .lowercased()
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
    }

    private func hasLeadingAlias(_ alias: String, in normalizedQuery: String) -> Bool {
        let normalizedAlias = normalize(query: alias)
        return ThunderstormLocalizedIntentParsing.hasLeadingAlias(
            normalizedAlias,
            in: normalizedQuery
        )
    }

    private func localizedWords(in value: String) -> [String] {
        var words: [String] = []
        value.enumerateSubstrings(
            in: value.startIndex..<value.endIndex,
            options: [.byWords, .localized]
        ) { substring, _, _, _ in
            if let substring, substring.isEmpty == false {
                words.append(substring)
            }
        }
        return words.isEmpty && value.isEmpty == false ? [value] : words
    }

    private static func localizedAliases(_ resources: [LocalizedStringResource]) -> [String] {
        var seen = Set<String>()
        return (resources.map { String(localized: $0) } + resources.map(\.key))
            .filter { alias in
                let normalizedAlias = ThunderstormStringUtilities.normalized(alias).lowercased()
                return normalizedAlias.isEmpty == false && seen.insert(normalizedAlias).inserted
            }
    }

    private static func searchCommandPatterns(
        providerTitle: String
    ) -> [ThunderstormLocalizedIntentParsing.CommandPattern] {
        [
            ThunderstormLocalizedIntentParsing.CommandPattern(
                localizedTemplate: String(
                    localized: "Search \(providerTitle) for \(ThunderstormLocalizedIntentParsing.objectMarker)",
                    comment: "Thunderstorm command pattern. The first placeholder is the exact provider name and the second is the search query."
                )
            )
        ]
    }

    static var localizedWikipediaHost: String {
        localizedWikipediaBaseURL.host ?? "wikipedia.org"
    }

    static func wikipediaSearchURL(for query: String) -> URL? {
        makeURL(
            baseURL: localizedWikipediaBaseURL.appending(path: "wiki/Special:Search"),
            queryItems: [URLQueryItem(name: "search", value: query)]
        )
    }

    private static var localizedWikipediaBaseURL: URL {
        let preferredLocalization = Bundle.main.preferredLocalizations.first ?? "en"
        let languageCode = preferredLocalization
            .split(whereSeparator: { $0 == "-" || $0 == "_" })
            .first
            .map(String.init)?
            .lowercased() ?? "en"
        let supportedLanguageCodes = Set(["ar", "de", "en", "es", "fr", "hi", "id", "it", "ja", "ko", "nl", "pl", "pt", "ru", "uk", "zh"])
        let resolvedLanguageCode = supportedLanguageCodes.contains(languageCode) ? languageCode : "en"
        return URL(string: "https://\(resolvedLanguageCode).wikipedia.org")!
    }

    private nonisolated static func makeURL(baseURL: URL, queryItems: [URLQueryItem]) -> URL? {
        guard var components = URLComponents(url: baseURL, resolvingAgainstBaseURL: false) else {
            return nil
        }

        components.queryItems = queryItems
        return components.url
    }
}

// MARK: - Web settings

/// How Thunderstorm treats the web, set on the Fallbacks and web page
/// (`ThunderstormFallbacksSettingsPage`). Read from any thread: plain
/// defaults, no state of its own.
enum ThunderstormWebSettings {
    static let returnActionKey = "thunderstormWebReturnAction"
    static let answersWhileTypingKey = "thunderstormWebAnswersWhileTyping"
    static let googleResultsPageKey = "thunderstormWebReadsGoogleResultsPage"

    /// What Return does on a web search row. ⌘Return does the other.
    enum ReturnAction: String, CaseIterable, Identifiable {
        case previewInPanel = "preview"
        case openInBrowser = "browser"

        var id: String { rawValue }

        var title: String {
            switch self {
            case .previewInPanel: return String(localized: "Preview in panel")
            case .openInBrowser: return String(localized: "Open in browser")
            }
        }
    }

    static var returnAction: ReturnAction {
        UserDefaults.standard.string(forKey: returnActionKey).flatMap(ReturnAction.init(rawValue:)) ?? .previewInPanel
    }

    /// The highlighted web search looks up its answer while the user is
    /// still typing. Off until turned on: without it nothing typed leaves
    /// the Mac until a web row is opened (Return or →), which is what
    /// Settings, Privacy promises.
    static var looksUpAnswersWhileTyping: Bool {
        UserDefaults.standard.object(forKey: answersWhileTypingKey) as? Bool ?? false
    }

    /// When the answer services have nothing, Google's own results page is
    /// loaded out of sight and read for an answer. Off until turned on.
    static var readsGoogleResultsPage: Bool {
        UserDefaults.standard.object(forKey: googleResultsPageKey) as? Bool ?? false
    }
}

/// The footer's verb and the ⌘K menu's first row for a web row, when it
/// is not the launcher's usual "Search the Web": the Open in Browser row,
/// and every web row while Return is set to open the browser.
enum ThunderstormWebRowVerb {
    static func verb(for result: ThunderstormSearchResult) -> String? {
        guard result.kind == .web, result.url != nil else { return nil }
        if ThunderstormWebIntentEngine.isOpenInBrowserRow(result)
            || ThunderstormWebSettings.returnAction == .openInBrowser {
            return String(localized: "Open in Browser")
        }
        return nil
    }
}
