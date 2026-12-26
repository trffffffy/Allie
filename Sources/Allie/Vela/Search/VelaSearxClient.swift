import DroppyKit
import Foundation
import os

enum ThunderstormSearxClient {
    private static let userAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_6_1) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36"
    /// Public SearXNG instances disable `format=json` by default, so the common
    /// case is a fast non-200 and the timeout only pays out on dead hosts.
    private static let timeout: TimeInterval = 2.0

    private static let instances: [String] = [
        "https://search.inetol.net",
        "https://baresearch.org",
        "https://searx.tiekoetter.com",
        "https://priv.au",
        "https://opnxng.com",
        "https://search.bus-hit.me"
    ]

    /// Instances that failed to answer at all this session (transport error,
    /// non-200, or non-JSON body). Skipped for the rest of the launch so a dead
    /// host is probed once instead of on every lookup. An instance that answers
    /// correctly but has nothing for a given query is NOT recorded here.
    private static let failedInstances = OSAllocatedUnfairLock(initialState: Set<String>())

    private enum FetchOutcome {
        case preview(ThunderstormGoogleSearchPreviewService.Preview)
        /// The instance answered, it simply had no usable result for this query.
        case noAnswer
        case cancelled
        /// The instance could not be reached or refused to speak JSON.
        case unavailable
    }

    static func preview(
        for query: String,
        originalQuery: String
    ) async -> ThunderstormGoogleSearchPreviewService.Preview? {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedQuery.isEmpty == false else { return nil }

        let skipped = failedInstances.withLock { $0 }

        // Deliberately serial: racing all six would broadcast the user's typed
        // query to six unaffiliated servers on every lookup instead of usually
        // one. Do not convert this to a TaskGroup.
        for instance in instances {
            guard !Task.isCancelled else { return nil }
            guard !skipped.contains(instance) else { continue }

            let outcome = await fetch(from: instance, query: trimmedQuery, originalQuery: originalQuery)
            // Typing a newer query cancels the old lookup. That says nothing
            // about the server's health and must not poison the session cache.
            guard !Task.isCancelled else { return nil }
            switch outcome {
            case .cancelled:
                return nil
            case .preview(let preview):
                return preview
            case .noAnswer:
                continue
            case .unavailable:
                failedInstances.withLock { instances in
                    _ = instances.insert(instance)
                }
                continue
            }
        }
        return nil
    }

    private static func fetch(
        from instance: String,
        query: String,
        originalQuery: String
    ) async -> FetchOutcome {
        var components = URLComponents(string: instance + "/search")
        components?.queryItems = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "format", value: "json"),
            URLQueryItem(name: "language", value: "en"),
            URLQueryItem(name: "safesearch", value: "0")
        ]
        guard let url = components?.url else { return .unavailable }

        var request = URLRequest(url: url)
        request.timeoutInterval = timeout
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            try Task.checkCancellation()
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { return .unavailable }
            guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { return .unavailable }
            guard let preview = parsePreview(from: json, query: query, originalQuery: originalQuery) else {
                return .noAnswer
            }
            return .preview(preview)
        } catch {
            if Task.isCancelled || (error as? URLError)?.code == .cancelled {
                return .cancelled
            }
            return .unavailable
        }
    }

    private static func parsePreview(
        from json: [String: Any],
        query: String,
        originalQuery: String
    ) -> ThunderstormGoogleSearchPreviewService.Preview? {
        if let answer = firstNonEmpty(in: json["answers"]) {
            return makePreview(
                headline: cleanedText(answer),
                snippet: cleanedText(answer),
                source: "Direct answer",
                sourceURLString: String?.none,
                imageURLString: String?.none,
                originalQuery: originalQuery
            )
        }

        if let infobox = (json["infoboxes"] as? [[String: Any]])?.first {
            let title = cleanedText(infobox["infobox"] as? String ?? infobox["title"] as? String ?? "")
            let body = cleanedText(infobox["content"] as? String)
            let imageURLString = infobox["img_src"] as? String
            let urls = infobox["urls"] as? [[String: Any]]
            let firstURL = (urls?.first?["url"] as? String) ?? (infobox["url"] as? String)

            if title.isEmpty == false || body.isEmpty == false {
                return makePreview(
                    headline: title.isEmpty ? originalQuery : title,
                    snippet: body,
                    source: hostFromURL(firstURL) ?? "Knowledge panel",
                    sourceURLString: firstURL,
                    imageURLString: imageURLString,
                    originalQuery: originalQuery
                )
            }
        }

        if let results = json["results"] as? [[String: Any]], let top = results.first {
            let title = cleanedText(top["title"] as? String)
            let content = cleanedText(top["content"] as? String)
            let urlString = top["url"] as? String
            let imageURLString = (top["img_src"] as? String) ?? (top["thumbnail"] as? String)

            guard title.isEmpty == false || content.isEmpty == false else { return nil }

            return makePreview(
                headline: title.isEmpty ? originalQuery : title,
                snippet: content,
                source: hostFromURL(urlString) ?? "Web result",
                sourceURLString: urlString,
                imageURLString: imageURLString,
                originalQuery: originalQuery
            )
        }

        return nil
    }

    private static func makePreview(
        headline: String,
        snippet: String,
        source: String,
        sourceURLString: String?,
        imageURLString: String?,
        originalQuery: String
    ) -> ThunderstormGoogleSearchPreviewService.Preview? {
        let trimmedHeadline = headline.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedSnippet = snippet.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmedHeadline.isEmpty == false || trimmedSnippet.isEmpty == false else { return nil }

        let sourceURL = sourceURLString.flatMap(URL.init(string:))
        let imageURL = imageURLString.flatMap(URL.init(string:))
        let sourceDisplay = hostFromURL(sourceURLString) ?? source

        return ThunderstormGoogleSearchPreviewService.Preview(
            query: originalQuery,
            answerType: .googleAnswer,
            headline: trimmedHeadline.isEmpty ? originalQuery : trimmedHeadline,
            snippet: trimmedSnippet,
            sourceTitle: source,
            sourceURL: sourceURL,
            sourceDisplay: sourceDisplay,
            imageURL: imageURL,
            fetchedAt: Date()
        )
    }

    private static func firstNonEmpty(in raw: Any?) -> String? {
        if let array = raw as? [String], let first = array.first(where: { $0.isEmpty == false }) {
            return first
        }
        if let array = raw as? [[String: Any]] {
            for entry in array {
                if let answer = entry["answer"] as? String, answer.isEmpty == false { return answer }
                if let answer = entry["text"] as? String, answer.isEmpty == false { return answer }
            }
        }
        return nil
    }

    private static func cleanedText(_ value: String?) -> String {
        guard let value, value.isEmpty == false else { return "" }
        let withoutTags = value.replacingOccurrences(
            of: "<[^>]+>", with: " ", options: .regularExpression
        )
        return withoutTags
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func hostFromURL(_ urlString: String?) -> String? {
        guard let urlString, let url = URL(string: urlString), let host = url.host else { return nil }
        return host.replacingOccurrences(of: "www.", with: "")
    }
}
