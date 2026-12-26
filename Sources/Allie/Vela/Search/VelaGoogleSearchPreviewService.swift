import DroppyKit
import Foundation
import WebKit

@MainActor
final class ThunderstormGoogleSearchPreviewService: NSObject {
    static let shared = ThunderstormGoogleSearchPreviewService()

    struct Preview: Sendable, Hashable {
        enum AnswerType: String, Sendable, Hashable {
            case googleAnswer
            case webResult
            case search

            /// Stable machine value exchanged with the extraction script.
            var protocolID: String { rawValue }

            /// Localized chrome shown around remote search content.
            var displayName: String {
                switch self {
                case .googleAnswer:
                    return String(localized: "Google Answer")
                case .webResult:
                    return String(localized: "Web Result")
                case .search:
                    return String(localized: "Google Search")
                }
            }
        }

        let query: String
        let answerType: AnswerType
        let headline: String
        let snippet: String
        let sourceTitle: String
        let sourceURL: URL?
        let sourceDisplay: String
        let imageURL: URL?
        let fetchedAt: Date

        var isFresh: Bool {
            Date().timeIntervalSince(fetchedAt) < 3_600
        }
    }

    private struct PreviewPayload: Decodable {
        let answerType: String
        let headline: String
        let snippet: String
        let sourceTitle: String
        let sourceURLString: String
        let sourceDisplay: String
        let imageURLString: String
    }

    private static let desktopUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_6_1) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36"

    static let extractionScript = """
    (() => {
      const clean = (value) => (value || '').replace(/\\s+/g, ' ').trim();
      const firstNode = (selectors, scope = document) => {
        for (const selector of selectors) {
          const node = scope.querySelector(selector);
          if (node) return node;
        }
        return null;
      };
      const firstText = (selectors, scope = document) => {
        for (const selector of selectors) {
          const node = scope.querySelector(selector);
          const text = clean(node?.innerText || node?.textContent || '');
          if (text) return text;
        }
        return '';
      };
      const absoluteURL = (value) => {
        const cleanedValue = clean(value);
        if (!cleanedValue) return '';
        try {
          return new URL(cleanedValue, location.href).toString();
        } catch {
          return '';
        }
      };
      const resolvedGoogleURL = (value) => {
        const absolute = absoluteURL(value);
        if (!absolute) return '';
        try {
          const url = new URL(absolute);
          if (url.hostname.includes('google.') && url.pathname === '/url') {
            return url.searchParams.get('q') || url.searchParams.get('url') || absolute;
          }
          return absolute;
        } catch {
          return absolute;
        }
      };
      const displayHost = (value) => {
        const absolute = resolvedGoogleURL(value);
        if (!absolute) return '';
        try {
          return new URL(absolute).hostname.replace(/^www\\./, '');
        } catch {
          return '';
        }
      };
      const imageURLFromNode = (node) => {
        if (!node) return '';

        const srcsetValue = clean(node.getAttribute('srcset') || '');
        const srcsetCandidate = srcsetValue
          .split(',')
          .map((part) => clean(part).split(' ')[0])
          .find(Boolean) || '';
        const candidates = [
          node.currentSrc || '',
          node.getAttribute('src') || '',
          node.getAttribute('data-src') || '',
          node.getAttribute('data-iurl') || '',
          srcsetCandidate
        ];

        for (const candidate of candidates) {
          const absolute = absoluteURL(candidate);
          if (absolute && absolute.startsWith('data:') === false) {
            return absolute;
          }
        }

        return '';
      };
      const linkInfo = (scope = document) => {
        const anchor = firstNode([
          'a[href^="https://"]',
          'a[href^="http://"]',
          'a[href^="/url?"]',
          'a[href]:not([href^="#"])'
        ], scope);

        if (!anchor) {
          return {
            sourceTitle: '',
            sourceURLString: '',
            sourceDisplay: ''
          };
        }

        const sourceURLString = resolvedGoogleURL(anchor.getAttribute('href') || '');
        const sourceTitle = clean(
          firstText([
            'h3',
            'span[role="heading"]',
            'div[role="heading"]'
          ], anchor) || anchor.getAttribute('aria-label') || anchor.textContent || ''
        );

        return {
          sourceTitle,
          sourceURLString,
          sourceDisplay: displayHost(sourceURLString)
        };
      };
      const payload = (fields) => JSON.stringify({
        answerType: clean(fields.answerType),
        headline: clean(fields.headline),
        snippet: clean(fields.snippet),
        sourceTitle: clean(fields.sourceTitle),
        sourceURLString: clean(fields.sourceURLString),
        sourceDisplay: clean(fields.sourceDisplay),
        imageURLString: clean(fields.imageURLString)
      });

      const directHeadline = firstText([
        'div[data-attrid="title"] span',
        'div.Z0LcW',
        'div.IZ6rdc',
        'span.hgKElc',
        'div[data-tts="answers"]'
      ]);
      const directSnippet = firstText([
        'div[data-attrid="wa:/description"]',
        'div.hgKElc',
        'div.kno-rdesc span',
        'div[data-attrid="subtitle"] span',
        'div[data-attrid="description"] span'
      ]);
      const directScope = (
        firstNode([
          'div[data-attrid="title"]',
          'div.Z0LcW',
          'div.IZ6rdc',
          'span.hgKElc',
          'div[data-tts="answers"]',
          'div.kno-rdesc'
        ])?.closest('div[data-attrid], div.kno-kp, div.knowledge-panel, g-card, div')
      ) || document;

      if (directHeadline || directSnippet) {
        const source = linkInfo(directScope);
        const imageURLString = imageURLFromNode(firstNode([
          'div[data-attrid="kc:/common/topic:thumb"] img',
          'div[data-attrid="image"] img',
          'g-img img',
          'img[data-noaft]',
          'img[alt]'
        ], directScope));

        return payload({
          answerType: 'googleAnswer',
          headline: directHeadline,
          snippet: directSnippet,
          sourceTitle: source.sourceTitle,
          sourceURLString: source.sourceURLString,
          sourceDisplay: source.sourceDisplay,
          imageURLString
        });
      }

      const organicBlocks = Array.from(document.querySelectorAll('div.g, div.Gx5Zad, div.MjjYud')).slice(0, 6);
      for (const block of organicBlocks) {
        const headline = firstText(['h3'], block);
        const snippet = firstText([
          'div.VwiC3b',
          'div[data-sncf="1"]',
          'div.kvH3mc',
          'span.aCOpRe',
          'div.BNeawe.s3v9rd'
        ], block);

        if (headline || snippet) {
          const source = linkInfo(block);
          const imageURLString = imageURLFromNode(firstNode([
            'g-img img',
            'img[data-noaft]',
            'img'
          ], block));

          return payload({
            answerType: 'webResult',
            headline,
            snippet,
            sourceTitle: source.sourceTitle || headline,
            sourceURLString: source.sourceURLString,
            sourceDisplay: source.sourceDisplay,
            imageURLString
          });
        }
      }

      return payload({
        answerType: 'search',
        headline: '',
        snippet: '',
        sourceTitle: '',
        sourceURLString: '',
        sourceDisplay: '',
        imageURLString: ''
      });
    })();
    """

    private let websiteDataStore = WKWebsiteDataStore.nonPersistent()
    /// Created per extraction burst and torn down as soon as the service goes
    /// idle. It used to be a `lazy var` that lived for the whole process: a
    /// web view that loads real google.com result pages (which carry an
    /// `<input name="q">`) and is never in a window is exactly the state that
    /// arms the `NSRemoteView containingWindowWillOrderOnScreen:` assertion,
    /// because any AutoFill completion list it spawns can only ever be
    /// orphaned. See `WebViewLifetime` for the full explanation.
    private var webView: WKWebView?
    private var idleTeardownTask: Task<Void, Never>?
    private var cachedPreviews: [String: Preview] = [:]
    private var pendingContinuations: [String: [CheckedContinuation<Preview?, Never>]] = [:]
    private var activeQueryKey: String?
    private var activeQuery: String?
    private var activeNavigation: WKNavigation?
    private var activeLoadGeneration: UInt64?
    private var nextLoadGeneration: UInt64 = 0
    private var timeoutTask: Task<Void, Never>?

    private override init() {
        super.init()
    }

    func preview(for query: String) async -> Preview? {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedQuery = normalized(trimmedQuery)
        guard normalizedQuery.isEmpty == false else { return nil }

        if let cachedPreview = cachedPreviews[normalizedQuery], cachedPreview.isFresh {
            return cachedPreview
        }

        if let apiPreview = await ThunderstormInlineAnswerAPI.preview(for: trimmedQuery) {
            store(apiPreview, key: normalizedQuery)
            return apiPreview
        }

        // Every network hop above fails fast on cancellation (each one swallows
        // its error and returns nil), so a cancelled task falls through the whole
        // API chain in milliseconds. Without this check it would then spawn a
        // WebKit process and send the user's typed text to google.com after they
        // already dismissed the launcher.
        guard !Task.isCancelled else { return nil }

        // The hidden page fetch is its own switch on the Fallbacks and web
        // page, off until the user turns it on: loading google.com out of
        // sight is a step past asking an answer service.
        guard ThunderstormWebSettings.readsGoogleResultsPage else { return nil }

        return await withCheckedContinuation { continuation in
            pendingContinuations[normalizedQuery, default: []].append(continuation)

            guard activeQueryKey != normalizedQuery else { return }
            beginLoadingPreview(for: trimmedQuery, key: normalizedQuery)
        }
    }

    /// Stops an in-flight google.com extraction, e.g. when the panel is hidden.
    /// Routes through `completeQuery` so every pending continuation is resumed —
    /// leaving one unresumed hangs its task forever.
    func cancelActiveLookup() {
        guard let activeQueryKey else {
            scheduleIdleTeardownIfNeeded()
            return
        }

        webView?.stopLoading()
        completeQuery(key: activeQueryKey, preview: nil)
    }

    func store(_ preview: Preview) {
        let normalizedQuery = normalized(preview.query)
        guard normalizedQuery.isEmpty == false else { return }
        store(preview, key: normalizedQuery)
    }

    private func store(_ preview: Preview, key: String) {
        cachedPreviews[key] = preview
        trimCacheIfNeeded()
    }

    func cachedPreview(for query: String) -> Preview? {
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedQuery = normalized(trimmedQuery)
        guard normalizedQuery.isEmpty == false,
              let cachedPreview = cachedPreviews[normalizedQuery],
              cachedPreview.isFresh else {
            return nil
        }

        return cachedPreview
    }

    private func beginLoadingPreview(for query: String, key: String) {
        let previousQueryKey = activeQueryKey
        activeQueryKey = nil
        activeQuery = nil
        activeNavigation = nil
        activeLoadGeneration = nil

        timeoutTask?.cancel()
        timeoutTask = nil
        idleTeardownTask?.cancel()
        idleTeardownTask = nil
        webView?.stopLoading()

        if let previousQueryKey, previousQueryKey != key {
            completeQuery(key: previousQueryKey, preview: nil)
        }

        activeQueryKey = key
        activeQuery = query
        nextLoadGeneration &+= 1
        let loadGeneration = nextLoadGeneration
        activeLoadGeneration = loadGeneration

        var request = URLRequest(url: Self.searchURL(for: query))
        request.timeoutInterval = 4.5
        request.cachePolicy = .returnCacheDataElseLoad
        activeNavigation = activeWebView().load(request)

        timeoutTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: 4_500_000_000)
            } catch {
                return
            }

            guard let self,
                  self.activeQueryKey == key,
                  self.activeLoadGeneration == loadGeneration else { return }
            self.completeQuery(key: key, preview: nil)
        }
    }

    private func completeQuery(key: String, preview: Preview?) {
        timeoutTask?.cancel()
        timeoutTask = nil

        if activeQueryKey == key {
            activeQueryKey = nil
            activeQuery = nil
            activeNavigation = nil
            activeLoadGeneration = nil
        }

        if let preview {
            cachedPreviews[key] = preview
            trimCacheIfNeeded()
        }

        let continuations = pendingContinuations.removeValue(forKey: key) ?? []
        continuations.forEach { $0.resume(returning: preview) }

        scheduleIdleTeardownIfNeeded()
    }

    /// Tears the extraction web view down once nothing is waiting on it.
    ///
    /// A short grace period keeps the web view around across the rapid-fire
    /// queries a user types into Thunderstorm, so back-to-back lookups do not
    /// pay for a fresh WebKit process each keystroke; after that the web view
    /// (and any AutoFill completion list it may have spawned) is gone.
    private func scheduleIdleTeardownIfNeeded() {
        guard activeQueryKey == nil, pendingContinuations.isEmpty else { return }

        idleTeardownTask?.cancel()
        idleTeardownTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            guard !Task.isCancelled, let self else { return }
            guard self.activeQueryKey == nil, self.pendingContinuations.isEmpty else { return }
            self.teardownWebView()
        }
    }

    private func teardownWebView() {
        idleTeardownTask?.cancel()
        idleTeardownTask = nil
        guard let webView else { return }
        WebViewLifetime.dismantle(webView, owner: .thunderstormGooglePreview)
        self.webView = nil
    }

    private func activeWebView() -> WKWebView {
        if let webView { return webView }
        let created = makeWebView()
        webView = created
        return created
    }

    private func trimCacheIfNeeded() {
        guard cachedPreviews.count > 24 else { return }

        let keysToRemove = cachedPreviews
            .sorted { $0.value.fetchedAt < $1.value.fetchedAt }
            .prefix(cachedPreviews.count - 24)
            .map(\.key)

        for key in keysToRemove {
            cachedPreviews.removeValue(forKey: key)
        }
    }

    private func makeWebView() -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = websiteDataStore
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true

        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = self
        webView.customUserAgent = Self.desktopUserAgent
        return WebViewLifetime.track(webView, owner: .thunderstormGooglePreview)
    }

    private func finishActiveNavigation(with result: Any?) {
        guard let activeQueryKey, let activeQuery else { return }
        completeQuery(
            key: activeQueryKey,
            preview: Self.preview(fromEvaluationResult: result, query: activeQuery)
        )
    }

    private func normalized(_ query: String) -> String {
        ThunderstormStringUtilities.normalized(query)
            .lowercased()
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
    }

    static func preview(fromEvaluationResult result: Any?, query: String) -> Preview? {
        guard let jsonString = result as? String,
              let jsonData = jsonString.data(using: .utf8),
              let payload = try? JSONDecoder().decode(PreviewPayload.self, from: jsonData) else {
            return nil
        }

        let headline = payload.headline.trimmingCharacters(in: .whitespacesAndNewlines)
        let snippet = payload.snippet.trimmingCharacters(in: .whitespacesAndNewlines)
        guard headline.isEmpty == false || snippet.isEmpty == false else { return nil }

        let answerType = Preview.AnswerType(rawValue: payload.answerType) ?? .search
        let sourceTitle = payload.sourceTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let sourceDisplay = payload.sourceDisplay.trimmingCharacters(in: .whitespacesAndNewlines)
        let sourceURL = url(from: payload.sourceURLString)
        let imageURL = url(from: payload.imageURLString)

        return Preview(
            query: query,
            answerType: answerType,
            headline: headline,
            snippet: snippet,
            sourceTitle: sourceTitle,
            sourceURL: sourceURL,
            sourceDisplay: sourceDisplay,
            imageURL: imageURL,
            fetchedAt: Date()
        )
    }

    private static func url(from string: String) -> URL? {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.isEmpty == false else { return nil }
        return URL(string: trimmed)
    }

    private static func searchURL(for query: String) -> URL {
        var components = URLComponents(string: "https://www.google.com/search")!
        components.queryItems = [
            URLQueryItem(name: "hl", value: googleSearchLanguage),
            URLQueryItem(name: "pws", value: "0"),
            URLQueryItem(name: "q", value: query)
        ]
        return components.url!
    }

    private static var googleSearchLanguage: String {
        let preferred = (Bundle.main.preferredLocalizations.first ?? "en")
            .replacingOccurrences(of: "_", with: "-")
            .lowercased()

        if preferred.hasPrefix("zh-hant") || preferred.hasPrefix("zh-tw") ||
            preferred.hasPrefix("zh-hk") || preferred.hasPrefix("zh-mo") {
            return "zh-TW"
        }
        if preferred.hasPrefix("zh") { return "zh-CN" }
        if preferred.hasPrefix("pt") { return "pt-BR" }

        let language = preferred.split(separator: "-").first.map(String.init) ?? "en"
        return ["de", "en", "es", "fr", "it", "ja", "ko", "nl", "pl", "uk"].contains(language)
            ? language
            : "en"
    }
}

extension ThunderstormGoogleSearchPreviewService: WKNavigationDelegate {
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard let navigation,
              let activeNavigation,
              navigation === activeNavigation,
              let loadGeneration = activeLoadGeneration else { return }

        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 180_000_000)
            guard let self, self.activeLoadGeneration == loadGeneration else { return }

            guard let liveWebView = self.webView else { return }
            let result = try? await liveWebView.evaluateJavaScript(Self.extractionScript)
            guard self.activeLoadGeneration == loadGeneration else { return }
            self.finishActiveNavigation(with: result)
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        guard let navigation,
              let activeNavigation,
              navigation === activeNavigation,
              let activeQueryKey else { return }
        completeQuery(key: activeQueryKey, preview: nil)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        guard let navigation,
              let activeNavigation,
              navigation === activeNavigation,
              let activeQueryKey else { return }
        completeQuery(key: activeQueryKey, preview: nil)
    }
}
