import DroppyKit
import Foundation

enum ThunderstormInlineAnswerAPI {
    private static let userAgent = "Droppy/1.0 (https://droppyapp.com; thunderstorm@droppyapp.com)"
    private static let timeout: TimeInterval = 4.0

    static func preview(for query: String) async -> ThunderstormGoogleSearchPreviewService.Preview? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty == false else { return nil }
        let cleaned = sanitizedQuery(trimmed)
        let coreTopic = stripQuestionPhrasing(cleaned)
        let questionType = QuestionType.detect(in: cleaned)

        // 1. SearXNG meta-search across Google/Bing/DDG/Wikipedia — best general path.
        if let searx = await ThunderstormSearxClient.preview(
            for: coreTopic.isEmpty ? cleaned : coreTopic,
            originalQuery: trimmed
        ), isResultRelevant(preview: searx, query: coreTopic.isEmpty ? cleaned : coreTopic) {
            return searx
        }

        // 2. Wikipedia (with optional Wikidata officeholder enhancement for "who is the X" queries).
        var bestWikipedia: WikipediaResult?
        for candidate in queryCandidates(coreTopic, original: cleaned) {
            if let result = await fetchWikipedia(query: candidate, originalQuery: trimmed),
               isResultRelevant(preview: result.preview, query: coreTopic) {
                bestWikipedia = result
                break
            }
        }

        if questionType == .whoIs,
           let wikibaseID = bestWikipedia?.wikibaseID,
           let officeholder = await fetchCurrentOfficeholder(
               positionEntityID: wikibaseID,
               originalQuery: trimmed
           ) {
            return officeholder
        }

        if let bestWikipedia { return bestWikipedia.preview }

        // 3. DuckDuckGo Instant Answer fallback.
        if let ddg = await fetchDuckDuckGo(query: coreTopic, originalQuery: trimmed),
           isResultRelevant(preview: ddg, query: coreTopic) {
            return ddg
        }
        return nil
    }

    private struct WikipediaResult {
        let preview: ThunderstormGoogleSearchPreviewService.Preview
        let wikibaseID: String?
    }

    private enum QuestionType {
        case whoIs
        case other

        static func detect(in query: String) -> QuestionType {
            let lower = query.lowercased()
            let whoPrefixes = ["who is ", "who's ", "who are ", "who was ", "who were "]
            for prefix in whoPrefixes where lower.hasPrefix(prefix) {
                return .whoIs
            }
            return .other
        }
    }

    private static func queryCandidates(_ coreTopic: String, original: String) -> [String] {
        var candidates: [String] = []

        if coreTopic.isEmpty == false {
            candidates.append(coreTopic)
            let withoutLeadingArticle = stripLeadingArticle(coreTopic)
            if withoutLeadingArticle != coreTopic, withoutLeadingArticle.isEmpty == false {
                candidates.append(withoutLeadingArticle)
            }
        }

        if original.lowercased() != coreTopic.lowercased(), original.isEmpty == false {
            candidates.append(original)
        }

        var seen = Set<String>()
        return candidates.filter { seen.insert($0.lowercased()).inserted }
    }

    private static let questionPrefixes: [String] = [
        "tell me about", "what does", "what do",
        "who are", "who is", "who was", "who were",
        "what are", "what is", "what was", "what were",
        "where are", "where is", "where was", "where were",
        "when is", "when was", "when did", "when does", "when are", "when were",
        "why is", "why are", "why does", "why did", "why do",
        "how do", "how does", "how did", "how can", "how is", "how are",
        "define", "describe"
    ]

    private static func stripQuestionPhrasing(_ query: String) -> String {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty == false else { return trimmed }
        let lower = trimmed.lowercased()
        for prefix in questionPrefixes {
            let token = prefix + " "
            if lower.hasPrefix(token) {
                let stripped = String(trimmed.dropFirst(token.count))
                return stripQuestionPhrasing(stripped)
            }
        }
        return trimmed
    }

    private static func stripLeadingArticle(_ query: String) -> String {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let articles = ["the ", "a ", "an "]
        let lower = trimmed.lowercased()
        for article in articles where lower.hasPrefix(article) {
            return String(trimmed.dropFirst(article.count))
        }
        return trimmed
    }

    private static func sanitizedQuery(_ query: String) -> String {
        let stripped = query.trimmingCharacters(in: CharacterSet(charactersIn: "?!.,;:"))
        let collapsed = stripped.replacingOccurrences(
            of: "\\s+", with: " ", options: .regularExpression
        )
        return collapsed.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func isResultRelevant(
        preview: ThunderstormGoogleSearchPreviewService.Preview,
        query: String
    ) -> Bool {
        let significantQueryWords = significantWords(in: query)
        guard significantQueryWords.isEmpty == false else { return true }

        let haystackTokens = significantWords(in: preview.headline)
            .union(significantWords(in: preview.snippet.prefix(160).description))
        guard haystackTokens.isEmpty == false else { return true }

        let overlap = significantQueryWords.intersection(haystackTokens).count
        let required = max(1, Int(Double(significantQueryWords.count) * 0.5))
        return overlap >= required
    }

    private static let stopWords: Set<String> = [
        "the", "a", "an", "of", "in", "on", "at", "to", "for", "and", "or",
        "is", "are", "was", "were", "be", "been", "being",
        "do", "does", "did", "doing",
        "have", "has", "had", "having",
        "this", "that", "those", "these",
        "as", "by", "with", "from", "into", "about",
        "who", "what", "where", "when", "why", "how", "which",
        "tell", "define", "describe",
        "us", "usa"
    ]

    private static func significantWords(in text: String) -> Set<String> {
        let lowered = text.lowercased()
        let separators = CharacterSet.alphanumerics.inverted
        return Set(
            lowered.components(separatedBy: separators)
                .filter { $0.count >= 3 && stopWords.contains($0) == false }
        )
    }

    private static func makeRequest(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    private static func fetchWikipedia(
        query: String,
        originalQuery: String
    ) async -> WikipediaResult? {
        let restTitles = await wikipediaRESTSearchTitles(for: query)
        for title in rankedTitles(restTitles, for: query) {
            if let result = await wikipediaSummary(for: title, originalQuery: originalQuery),
               isResultRelevant(preview: result.preview, query: query) {
                return result
            }
        }

        let openTitles = await wikipediaOpenSearchTitles(for: query)
        for title in rankedTitles(openTitles, for: query) {
            if let result = await wikipediaSummary(for: title, originalQuery: originalQuery),
               isResultRelevant(preview: result.preview, query: query) {
                return result
            }
        }
        return nil
    }

    private static func wikipediaOpenSearchTitles(for query: String) async -> [String] {
        var components = URLComponents(string: "https://en.wikipedia.org/w/api.php")
        components?.queryItems = [
            URLQueryItem(name: "action", value: "opensearch"),
            URLQueryItem(name: "search", value: query),
            URLQueryItem(name: "limit", value: "5"),
            URLQueryItem(name: "namespace", value: "0"),
            URLQueryItem(name: "format", value: "json")
        ]
        guard let url = components?.url else { return [] }

        do {
            let (data, response) = try await URLSession.shared.data(for: makeRequest(url))
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { return [] }
            guard let array = try JSONSerialization.jsonObject(with: data) as? [Any],
                  array.count >= 2,
                  let titles = array[1] as? [String] else { return [] }
            return titles.filter { $0.isEmpty == false }
        } catch {
            return []
        }
    }

    private static func wikipediaRESTSearchTitles(for query: String) async -> [String] {
        var components = URLComponents(string: "https://en.wikipedia.org/w/rest.php/v1/search/page")
        components?.queryItems = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "limit", value: "5")
        ]
        guard let url = components?.url else { return [] }

        do {
            let (data, response) = try await URLSession.shared.data(for: makeRequest(url))
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { return [] }
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let pages = json["pages"] as? [[String: Any]] else { return [] }
            return pages.compactMap { page in
                if let key = page["key"] as? String, key.isEmpty == false {
                    return key.replacingOccurrences(of: "_", with: " ")
                }
                return page["title"] as? String
            }
        } catch {
            return []
        }
    }

    private static func rankedTitles(_ titles: [String], for query: String) -> [String] {
        guard titles.isEmpty == false else { return [] }
        let queryWords = significantWordsOrdered(in: query)
        guard queryWords.isEmpty == false else { return titles }

        let scored = titles.enumerated().map { offset, title -> (title: String, score: Int, order: Int) in
            let titleWords = significantWordsOrdered(in: title)
            let titleSet = Set(titleWords)
            var score = 0
            if let firstQuery = queryWords.first,
               let firstTitle = titleWords.first,
               firstQuery == firstTitle {
                score += 10
            }
            for word in queryWords where titleSet.contains(word) {
                score += 3
            }
            let extraTitleWords = titleSet.subtracting(queryWords)
            score -= min(extraTitleWords.count, 6)
            return (title, score, offset)
        }

        return scored
            .sorted { lhs, rhs in
                if lhs.score != rhs.score { return lhs.score > rhs.score }
                return lhs.order < rhs.order
            }
            .map(\.title)
    }

    private static func significantWordsOrdered(in text: String) -> [String] {
        let lowered = text.lowercased()
        let separators = CharacterSet.alphanumerics.inverted
        return lowered.components(separatedBy: separators)
            .filter { $0.count >= 3 && stopWords.contains($0) == false }
    }

    private static func wikipediaSummary(
        for title: String,
        originalQuery: String
    ) async -> WikipediaResult? {
        var path = title.replacingOccurrences(of: " ", with: "_")
        guard let escaped = path.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
            return nil
        }
        path = escaped
        guard let url = URL(string: "https://en.wikipedia.org/api/rest_v1/page/summary/\(path)") else {
            return nil
        }

        do {
            let (data, response) = try await URLSession.shared.data(for: makeRequest(url))
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { return nil }
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return nil
            }

            let pageType = (json["type"] as? String) ?? "standard"
            if pageType == "disambiguation" || pageType == "no-extract" { return nil }

            let extract = (json["extract"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard extract.count >= 40 else { return nil }

            let displayTitle = strippedHTML(json["displaytitle"] as? String)
                .ifEmpty(title)
            let canonicalURLString = (json["content_urls"] as? [String: Any])?["desktop"] as? [String: Any]
            let pageURLString = canonicalURLString?["page"] as? String
            let pageURL = pageURLString.flatMap(URL.init(string:))
                ?? URL(string: "https://en.wikipedia.org/wiki/\(path)")

            let thumbnail = (json["thumbnail"] as? [String: Any])?["source"] as? String
            let thumbnailURL = thumbnail.flatMap(URL.init(string:))

            let preview = ThunderstormGoogleSearchPreviewService.Preview(
                query: originalQuery,
                answerType: .googleAnswer,
                headline: displayTitle,
                snippet: extract,
                sourceTitle: "Wikipedia",
                sourceURL: pageURL,
                sourceDisplay: "wikipedia.org",
                imageURL: thumbnailURL,
                fetchedAt: Date()
            )
            let wikibaseID = json["wikibase_item"] as? String
            return WikipediaResult(preview: preview, wikibaseID: wikibaseID)
        } catch {
            return nil
        }
    }

    private static func fetchCurrentOfficeholder(
        positionEntityID: String,
        originalQuery: String
    ) async -> ThunderstormGoogleSearchPreviewService.Preview? {
        guard let holderTitle = await wikidataCurrentOfficeholderTitle(for: positionEntityID) else {
            return nil
        }
        let result = await wikipediaSummary(for: holderTitle, originalQuery: originalQuery)
        return result?.preview
    }

    private static func wikidataCurrentOfficeholderTitle(for positionEntityID: String) async -> String? {
        let sparql = """
        SELECT ?holder ?holderLabel ?article WHERE {
          ?holder p:P39 ?statement .
          ?statement ps:P39 wd:\(positionEntityID) .
          OPTIONAL { ?statement pq:P582 ?endTime . }
          OPTIONAL { ?statement pq:P580 ?startTime . }
          FILTER (!BOUND(?endTime))
          OPTIONAL {
            ?article schema:about ?holder ;
                     schema:inLanguage "en" ;
                     schema:isPartOf <https://en.wikipedia.org/> .
          }
          SERVICE wikibase:label { bd:serviceParam wikibase:language "en". }
        }
        ORDER BY DESC(?startTime)
        LIMIT 1
        """

        var components = URLComponents(string: "https://query.wikidata.org/sparql")
        components?.queryItems = [
            URLQueryItem(name: "query", value: sparql),
            URLQueryItem(name: "format", value: "json")
        ]
        guard let url = components?.url else { return nil }

        var request = URLRequest(url: url)
        request.timeoutInterval = 6
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/sparql-results+json", forHTTPHeaderField: "Accept")

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { return nil }
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let results = json["results"] as? [String: Any],
                  let bindings = results["bindings"] as? [[String: Any]],
                  let first = bindings.first else { return nil }

            if let articleEntry = first["article"] as? [String: Any],
               let articleURL = articleEntry["value"] as? String,
               let lastSlash = articleURL.range(of: "/", options: .backwards) {
                let titleEncoded = String(articleURL[lastSlash.upperBound...])
                if let title = titleEncoded.removingPercentEncoding, title.isEmpty == false {
                    return title.replacingOccurrences(of: "_", with: " ")
                }
            }
            if let labelEntry = first["holderLabel"] as? [String: Any],
               let label = labelEntry["value"] as? String,
               label.isEmpty == false,
               label.hasPrefix("Q") == false {
                return label
            }
            return nil
        } catch {
            return nil
        }
    }

    private static func fetchDuckDuckGo(
        query: String,
        originalQuery: String
    ) async -> ThunderstormGoogleSearchPreviewService.Preview? {
        var components = URLComponents(string: "https://api.duckduckgo.com/")
        components?.queryItems = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "no_html", value: "1"),
            URLQueryItem(name: "skip_disambig", value: "1"),
            URLQueryItem(name: "no_redirect", value: "1"),
            URLQueryItem(name: "t", value: "droppy")
        ]
        guard let url = components?.url else { return nil }

        do {
            let (data, response) = try await URLSession.shared.data(for: makeRequest(url))
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { return nil }
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                return nil
            }

            let answer = strippedHTML(json["Answer"] as? String)
            let abstractText = strippedHTML(json["AbstractText"] as? String)
            let directSnippet = abstractText.isEmpty ? answer : abstractText
            let heading = strippedHTML(json["Heading"] as? String).ifEmpty(originalQuery)
            let abstractURLString = (json["AbstractURL"] as? String) ?? ""
            let abstractSource = strippedHTML(json["AbstractSource"] as? String)

            let snippet: String
            let sourceURLString: String
            if directSnippet.isEmpty == false {
                snippet = directSnippet
                sourceURLString = abstractURLString
            } else if let related = firstRelatedTopic(in: json) {
                snippet = related.text
                sourceURLString = related.url
            } else {
                return nil
            }

            let imageString = (json["Image"] as? String) ?? ""
            let imageURL = ddgImageURL(from: imageString)
            let sourceURL = URL(string: sourceURLString)
            let sourceDisplay = sourceURL?.host?.replacingOccurrences(of: "www.", with: "") ?? abstractSource

            return ThunderstormGoogleSearchPreviewService.Preview(
                query: originalQuery,
                answerType: .googleAnswer,
                headline: heading,
                snippet: snippet,
                sourceTitle: abstractSource.isEmpty ? "DuckDuckGo" : abstractSource,
                sourceURL: sourceURL,
                sourceDisplay: sourceDisplay,
                imageURL: imageURL,
                fetchedAt: Date()
            )
        } catch {
            return nil
        }
    }

    private static func firstRelatedTopic(in json: [String: Any]) -> (text: String, url: String)? {
        guard let topics = json["RelatedTopics"] as? [[String: Any]] else { return nil }
        for topic in topics {
            if let text = strippedHTML(topic["Text"] as? String).nonEmptyOrNil,
               let url = (topic["FirstURL"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
               url.isEmpty == false {
                return (text, url)
            }
            if let nested = topic["Topics"] as? [[String: Any]] {
                for child in nested {
                    if let text = strippedHTML(child["Text"] as? String).nonEmptyOrNil,
                       let url = (child["FirstURL"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
                       url.isEmpty == false {
                        return (text, url)
                    }
                }
            }
        }
        return nil
    }

    private static func ddgImageURL(from raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty == false else { return nil }
        if trimmed.hasPrefix("http") { return URL(string: trimmed) }
        let prefixed = trimmed.hasPrefix("/") ? trimmed : "/" + trimmed
        return URL(string: "https://duckduckgo.com" + prefixed)
    }

    private static func strippedHTML(_ value: String?) -> String {
        guard let value, value.isEmpty == false else { return "" }
        let withoutTags = value.replacingOccurrences(
            of: "<[^>]+>", with: "", options: .regularExpression
        )
        let decoded = decodeHTMLEntities(withoutTags)
        return decoded
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func decodeHTMLEntities(_ input: String) -> String {
        guard input.contains("&") else { return input }

        var result = ""
        result.reserveCapacity(input.count)

        var index = input.startIndex
        while index < input.endIndex {
            let character = input[index]
            if character == "&", let semicolon = input[index...].firstIndex(of: ";"),
               input.distance(from: index, to: semicolon) <= 8 {
                let entity = input[input.index(after: index)..<semicolon]
                if let decoded = decodeHTMLEntity(String(entity)) {
                    result.append(decoded)
                    index = input.index(after: semicolon)
                    continue
                }
            }
            result.append(character)
            index = input.index(after: index)
        }
        return result
    }

    private static func decodeHTMLEntity(_ entity: String) -> Character? {
        switch entity {
        case "amp": return "&"
        case "lt": return "<"
        case "gt": return ">"
        case "quot": return "\""
        case "apos": return "'"
        case "nbsp": return " "
        case "hellip": return "\u{2026}"
        case "mdash": return "\u{2014}"
        case "ndash": return "\u{2013}"
        case "ldquo": return "\u{201C}"
        case "rdquo": return "\u{201D}"
        case "lsquo": return "\u{2018}"
        case "rsquo": return "\u{2019}"
        case "laquo": return "\u{00AB}"
        case "raquo": return "\u{00BB}"
        case "copy": return "\u{00A9}"
        case "reg": return "\u{00AE}"
        case "trade": return "\u{2122}"
        default:
            if entity.hasPrefix("#x") || entity.hasPrefix("#X") {
                if let codepoint = Int(entity.dropFirst(2), radix: 16),
                   let scalar = Unicode.Scalar(codepoint) {
                    return Character(scalar)
                }
            } else if entity.hasPrefix("#") {
                if let codepoint = Int(entity.dropFirst()),
                   let scalar = Unicode.Scalar(codepoint) {
                    return Character(scalar)
                }
            }
            return nil
        }
    }
}

private extension String {
    func ifEmpty(_ fallback: String) -> String {
        isEmpty ? fallback : self
    }

    var nonEmptyOrNil: String? {
        isEmpty ? nil : self
    }
}
