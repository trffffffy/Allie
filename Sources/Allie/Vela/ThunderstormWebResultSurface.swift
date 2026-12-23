import DroppyKit
import AppKit
import SwiftUI
import WebKit

@MainActor
struct ThunderstormWebResultSurface: View {
    let presentation: ThunderstormWebPresentation

    @State private var googlePreview: ThunderstormGoogleSearchPreviewService.Preview?
    @State private var websiteMetadata: RichLinkMetadata?
    @State private var websiteImage: NSImage?
    @State private var didFinishGoogleExtractionAttempt: Bool
    @State private var isLoading: Bool

    init(presentation: ThunderstormWebPresentation) {
        self.presentation = presentation

        if let query = Self.normalizedQuery(from: presentation.query) {
            let cachedPreview = ThunderstormGoogleSearchPreviewService.shared.cachedPreview(for: query)
            _googlePreview = State(initialValue: cachedPreview)
            _didFinishGoogleExtractionAttempt = State(initialValue: cachedPreview != nil)
            _isLoading = State(initialValue: cachedPreview == nil)
        } else {
            _didFinishGoogleExtractionAttempt = State(initialValue: true)
            _isLoading = State(initialValue: true)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            contentCard
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task(id: presentation.id) {
            await loadInlineContent()
        }
        .background {
            // Google's own page, loaded out of sight, only while the user
            // allows it (`ThunderstormWebSettings.readsGoogleResultsPage`).
            if let query = normalizedQuery, googlePreview == nil, didFinishGoogleExtractionAttempt == false,
               ThunderstormWebSettings.readsGoogleResultsPage {
                ThunderstormInlineGoogleExtractor(
                    requestURL: presentation.initialURL,
                    query: query
                ) { preview in
                    if let preview {
                        googlePreview = preview
                        ThunderstormGoogleSearchPreviewService.shared.store(preview)
                    }
                    didFinishGoogleExtractionAttempt = true
                    isLoading = false
                }
                .frame(width: 1, height: 1)
                .opacity(0.01)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: headerSymbolName)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(AdaptiveColors.primaryTextAuto.opacity(0.9))
                .frame(width: 36, height: 36)
                .background(
                    Circle()
                        .fill(AdaptiveColors.overlayAuto(0.08))
                )

            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: headerTitle)
                    .font(.system(size: 18, weight: .bold))
                    .foregroundStyle(AdaptiveColors.primaryTextAuto)
                    .lineLimit(2)

                Text(verbatim: headerSubtitle)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(AdaptiveColors.secondaryTextAuto)
                    .lineLimit(2)
            }

            Spacer(minLength: 12)

            if isLoading {
                ProgressView()
                    .controlSize(.small)
                    .tint(.secondary)
            }
        }
        .padding(.horizontal, ThunderstormLayout.integrationHeaderHorizontalPadding)
        .padding(.top, ThunderstormLayout.integrationHeaderTopPadding)
    }

    private var contentCard: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 18) {
                if let query = normalizedQuery {
                    googleAnswerLayout(for: query)
                } else {
                    websiteSummaryLayout
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .scrollIndicators(.never)
        .textSelection(.enabled)
        .background(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(AdaptiveColors.overlayAuto(0.07))
        )
        .overlay {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(AdaptiveColors.contrastTintAuto.opacity(0.12), lineWidth: 1)
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func googleAnswerLayout(for query: String) -> some View {
        if let googlePreview {
            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 8) {
                    capsuleTag(googlePreview.answerType.displayName)

                    if sourceDisplay(for: googlePreview).isEmpty == false {
                        capsuleTag(sourceDisplay(for: googlePreview))
                    }
                }

                HStack(alignment: .top, spacing: 18) {
                    VStack(alignment: .leading, spacing: 14) {
                        Text(verbatim: resolvedHeadline(for: googlePreview, query: query))
                            .font(.system(size: 28, weight: .bold))
                            .foregroundStyle(AdaptiveColors.primaryTextAuto)
                            .lineSpacing(2)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)

                        if resolvedSnippet(for: googlePreview).isEmpty == false {
                            Text(verbatim: resolvedSnippet(for: googlePreview))
                                .font(.system(size: 15, weight: .medium))
                                .foregroundStyle(AdaptiveColors.secondaryTextAuto)
                                .lineSpacing(5)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .topLeading)

                    if let imageURL = googlePreview.imageURL {
                        remoteImageCard(url: imageURL)
                    }
                }

                if resolvedSourceText(for: googlePreview).isEmpty == false {
                    sourceBlock(
                        title: googlePreview.sourceTitle.trimmingCharacters(in: .whitespacesAndNewlines),
                        subtitle: resolvedSourceText(for: googlePreview),
                        url: googlePreview.sourceURL
                    )
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
        } else {
            VStack(alignment: .leading, spacing: 18) {
                capsuleTag(String(localized: "Google Search"))

                Text(verbatim: query)
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(AdaptiveColors.primaryTextAuto)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if isLoading {
                    loadingTextBlock
                } else if didFinishGoogleExtractionAttempt {
                    Text("No inline answer was available for this search.")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(AdaptiveColors.secondaryTextAuto)
                        .lineSpacing(4)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    fallbackActionGrid(for: query)
                } else {
                    Text("Looking up an inline answer…")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(AdaptiveColors.secondaryTextAuto)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
    }

    private func fallbackActionGrid(for query: String) -> some View {
        let actions: [(label: String, host: String, url: URL?)] = [
            (String(localized: "Open in Google"), "google.com", URL(string: "https://www.google.com/search?q=\(encoded(query))")),
            (
                String(localized: "Search Wikipedia"),
                ThunderstormWebIntentEngine.localizedWikipediaHost,
                ThunderstormWebIntentEngine.wikipediaSearchURL(for: query)
            ),
            (String(localized: "Search DuckDuckGo"), "duckduckgo.com", URL(string: "https://duckduckgo.com/?q=\(encoded(query))"))
        ]

        return VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(actions.enumerated()), id: \.offset) { _, action in
                Button {
                    if let url = action.url {
                        NSWorkspace.shared.open(url)
                    }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "arrow.up.right.square")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(AdaptiveColors.primaryTextAuto.opacity(0.85))

                        VStack(alignment: .leading, spacing: 2) {
                            Text(verbatim: action.label)
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(AdaptiveColors.primaryTextAuto)
                            Text(verbatim: action.host)
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(AdaptiveColors.secondaryTextAuto)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(AdaptiveColors.secondaryTextAuto)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(AdaptiveColors.overlayAuto(0.07))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(AdaptiveColors.contrastTintAuto.opacity(0.08), lineWidth: 1)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.top, 4)
    }

    private func encoded(_ query: String) -> String {
        query.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? query
    }

    private var websiteSummaryLayout: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                capsuleTag(String(localized: "Website"))

                if websiteHost.isEmpty == false {
                    capsuleTag(websiteHost)
                }
            }

            if let websiteImage {
                Image(nsImage: websiteImage)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(maxWidth: .infinity)
                    .frame(height: 220)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            }

            Text(verbatim: websiteTitle)
                .font(.system(size: 29, weight: .bold))
                .foregroundStyle(AdaptiveColors.primaryTextAuto)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)

            if websiteDescription.isEmpty == false {
                Text(verbatim: websiteDescription)
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(AdaptiveColors.secondaryTextAuto)
                    .lineSpacing(5)
                    .fixedSize(horizontal: false, vertical: true)
            }

            sourceBlock(
                title: websiteMetadata?.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
                subtitle: presentation.initialURL.absoluteString,
                url: presentation.initialURL
            )
        }
    }

    private var loadingTextBlock: some View {
        VStack(alignment: .leading, spacing: 10) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(AdaptiveColors.overlayAuto(0.08))
                .frame(height: 18)

            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(AdaptiveColors.overlayAuto(0.06))
                .frame(height: 18)

            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(AdaptiveColors.overlayAuto(0.04))
                .frame(width: 240, height: 18)
        }
    }

    private func remoteImageCard(url: URL) -> some View {
        CachedAsyncImage(url: url) { image in
            image
                .resizable()
                .aspectRatio(contentMode: .fill)
        } placeholder: {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .fill(AdaptiveColors.overlayAuto(0.08))
                .overlay {
                    ProgressView()
                        .controlSize(.small)
                }
        }
        .frame(width: 178, height: 178)
        .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(AdaptiveColors.contrastTintAuto.opacity(0.1), lineWidth: 1)
        }
    }

    private func sourceBlock(title: String, subtitle: String, url: URL?) -> some View {
        Button {
            if let url {
                NSWorkspace.shared.open(url)
            }
        } label: {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: "link")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(AdaptiveColors.primaryTextAuto.opacity(0.85))
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(AdaptiveColors.overlayAuto(0.1)))

                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: title.isEmpty ? String(localized: "Source") : title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(AdaptiveColors.primaryTextAuto)
                        .lineLimit(1)

                    Text(verbatim: subtitle)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(AdaptiveColors.secondaryTextAuto)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Image(systemName: "arrow.up.right")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(AdaptiveColors.secondaryTextAuto)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(AdaptiveColors.overlayAuto(0.06))
            )
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(url == nil)
    }

    private func capsuleTag(_ text: String) -> some View {
        Text(verbatim: text)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(AdaptiveColors.primaryTextAuto.opacity(0.92))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                Capsule(style: .continuous)
                    .fill(AdaptiveColors.overlayAuto(0.08))
            )
    }

    private var normalizedQuery: String? {
        Self.normalizedQuery(from: presentation.query)
    }

    private var headerSymbolName: String {
        normalizedQuery == nil ? "globe" : "magnifyingglass"
    }

    private var headerTitle: String {
        if let normalizedQuery {
            return normalizedQuery
        }

        return websiteHost.isEmpty ? websiteTitle : websiteHost
    }

    private var headerSubtitle: String {
        if let googlePreview {
            let sourceText = sourceDisplay(for: googlePreview)
            return sourceText.isEmpty
                ? googlePreview.answerType.displayName
                : String(localized: "\(googlePreview.answerType.displayName) • \(sourceText)")
        }

        if normalizedQuery != nil {
            return "Google"
        }

        return String(localized: "Inline website preview")
    }

    private var websiteHost: String {
        let host = presentation.initialURL.host?.replacingOccurrences(of: "www.", with: "") ?? ""
        return host
    }

    private var websiteTitle: String {
        let metadataTitle = websiteMetadata?.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if metadataTitle.isEmpty == false {
            return metadataTitle
        }

        let initialTitle = presentation.initialTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if initialTitle.isEmpty == false {
            return initialTitle
        }

        return websiteHost.isEmpty ? presentation.initialURL.absoluteString : websiteHost
    }

    private var websiteDescription: String {
        let metadataDescription = websiteMetadata?.description?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if metadataDescription.isEmpty == false {
            return metadataDescription
        }

        return presentation.initialURL.absoluteString
    }

    private func resolvedHeadline(
        for preview: ThunderstormGoogleSearchPreviewService.Preview,
        query: String
    ) -> String {
        let headline = preview.headline.trimmingCharacters(in: .whitespacesAndNewlines)
        return headline.isEmpty ? query : headline
    }

    private func resolvedSnippet(
        for preview: ThunderstormGoogleSearchPreviewService.Preview
    ) -> String {
        let headline = preview.headline.trimmingCharacters(in: .whitespacesAndNewlines)
        let snippet = preview.snippet.trimmingCharacters(in: .whitespacesAndNewlines)
        guard snippet.isEmpty == false else { return "" }
        if snippet.lowercased() == headline.lowercased() { return "" }
        return snippet
    }

    private func resolvedSourceText(
        for preview: ThunderstormGoogleSearchPreviewService.Preview
    ) -> String {
        if let sourceURL = preview.sourceURL {
            return sourceURL.absoluteString
        }
        return sourceDisplay(for: preview)
    }

    private func sourceDisplay(
        for preview: ThunderstormGoogleSearchPreviewService.Preview
    ) -> String {
        let explicitDisplay = preview.sourceDisplay.trimmingCharacters(in: .whitespacesAndNewlines)
        if explicitDisplay.isEmpty == false {
            return explicitDisplay
        }

        let host = preview.sourceURL?.host?.replacingOccurrences(of: "www.", with: "") ?? ""
        return host
    }

    private func loadInlineContent() async {
        isLoading = true

        if let normalizedQuery {
            if let cachedPreview = ThunderstormGoogleSearchPreviewService.shared.cachedPreview(for: normalizedQuery) {
                googlePreview = cachedPreview
                didFinishGoogleExtractionAttempt = true
                isLoading = false
                return
            }

            if let preview = await ThunderstormGoogleSearchPreviewService.shared.preview(for: normalizedQuery) {
                guard Task.isCancelled == false else { return }
                googlePreview = preview
                didFinishGoogleExtractionAttempt = true
                isLoading = false
                return
            }

            guard Task.isCancelled == false else { return }
            didFinishGoogleExtractionAttempt = true
            googlePreview = nil
            isLoading = false
            return
        }

        let targetURLString = presentation.initialURL.absoluteString
        let metadata = await LinkPreviewService.shared.fetchMetadata(for: targetURLString)
        guard Task.isCancelled == false else { return }

        websiteMetadata = metadata
        websiteImage = Self.image(from: metadata?.image)

        if websiteImage == nil, LinkPreviewService.shared.isDirectImageURL(targetURLString) {
            websiteImage = await LinkPreviewService.shared.fetchImagePreview(for: targetURLString)
        }

        guard Task.isCancelled == false else { return }
        isLoading = false
    }

    private static func normalizedQuery(from query: String?) -> String? {
        let trimmedQuery = query?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmedQuery.isEmpty ? nil : trimmedQuery
    }

    private static func image(from data: Data?) -> NSImage? {
        guard let data else { return nil }
        return NSImage(data: data)
    }
}

private struct ThunderstormInlineGoogleExtractor: NSViewRepresentable {
    let requestURL: URL
    let query: String
    let onResolved: @MainActor (ThunderstormGoogleSearchPreviewService.Preview?) -> Void

    private static let desktopUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_6_1) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/126.0.0.0 Safari/537.36"
    private static let extractionViewportSize = NSSize(width: 900, height: 760)

    func makeCoordinator() -> Coordinator {
        Coordinator(query: query, onResolved: onResolved)
    }

    // Answers SwiftUI's measurement directly so it never reaches
    // NSView.fittingSize (see DroppyPlatformViewSizing).
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: NSView, context: Context) -> CGSize? {
        DroppyPlatformViewSizing.fill(proposal)
    }

    func makeNSView(context: Context) -> NSView {
        let container = NSView(frame: .zero)
        container.wantsLayer = true
        container.layer?.masksToBounds = true

        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true

        let webView = WKWebView(
            frame: CGRect(origin: CGPoint(x: -10_000, y: -10_000), size: Self.extractionViewportSize),
            configuration: configuration
        )
        webView.navigationDelegate = context.coordinator
        webView.customUserAgent = Self.desktopUserAgent
        container.addSubview(webView)
        WebViewLifetime.track(webView, owner: .thunderstormInlineExtractor)

        context.coordinator.attach(webView)
        context.coordinator.loadIfNeeded(url: requestURL, query: query)
        return container
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        context.coordinator.loadIfNeeded(url: requestURL, query: query)
    }

    /// Unmounting the surface must actively dismantle the web view, not just
    /// drop the last reference to it. A still-loading web view outlives its
    /// container, and once its container leaves the window hierarchy any
    /// AutoFill completion list it spawned is orphaned - the exact state that
    /// makes the next `orderFront` anywhere in the process assert in
    /// -[NSRemoteView containingWindowWillOrderOnScreen:].
    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.teardown()
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        private weak var webView: WKWebView?
        private let onResolved: @MainActor (ThunderstormGoogleSearchPreviewService.Preview?) -> Void
        private var query: String
        private var loadTask: Task<Void, Never>?
        private var lastLoadedURLString: String?
        private var hasResolvedCurrentRequest = false

        init(
            query: String,
            onResolved: @escaping @MainActor (ThunderstormGoogleSearchPreviewService.Preview?) -> Void
        ) {
            self.query = query
            self.onResolved = onResolved
        }

        deinit {
            loadTask?.cancel()
        }

        func attach(_ webView: WKWebView) {
            self.webView = webView
        }

        @MainActor
        func teardown() {
            loadTask?.cancel()
            loadTask = nil
            guard let webView else { return }
            webView.navigationDelegate = nil
            WebViewLifetime.dismantle(webView, owner: .thunderstormInlineExtractor)
            self.webView = nil
        }

        func loadIfNeeded(url: URL, query: String) {
            let targetURLString = url.absoluteString
            self.query = query
            guard lastLoadedURLString != targetURLString else { return }
            guard let webView else { return }

            loadTask?.cancel()
            hasResolvedCurrentRequest = false
            lastLoadedURLString = targetURLString

            var request = URLRequest(url: url)
            request.timeoutInterval = 8
            request.cachePolicy = .returnCacheDataElseLoad
            webView.load(request)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            startPolling()
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            resolve(nil)
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            resolve(nil)
        }

        private func startPolling() {
            loadTask?.cancel()

            loadTask = Task { @MainActor [weak self] in
                guard let self, let webView = self.webView else { return }

                for attempt in 0..<18 {
                    guard !Task.isCancelled else { return }
                    let delay = attempt == 0 ? 350_000_000 : 250_000_000
                    try? await Task.sleep(nanoseconds: UInt64(delay))

                    let result = try? await webView.evaluateJavaScript(
                        ThunderstormGoogleSearchPreviewService.extractionScript
                    )

                    if let preview = ThunderstormGoogleSearchPreviewService.preview(
                        fromEvaluationResult: result,
                        query: self.query
                    ) {
                        self.resolve(preview)
                        return
                    }
                }

                self.resolve(nil)
            }
        }

        private func resolve(_ preview: ThunderstormGoogleSearchPreviewService.Preview?) {
            guard hasResolvedCurrentRequest == false else { return }
            hasResolvedCurrentRequest = true
            loadTask?.cancel()
            loadTask = nil

            Task { @MainActor in
                self.onResolved(preview)
            }
        }
    }
}
