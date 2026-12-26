import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Full-screen Lock Screen Now Playing panel

private struct LockLyricLine: Identifiable {
    let id: Int
    let time: Double?
    let text: String
}

/// Large clock and date shown on the lock screen.
struct LockScreenClockView: View {
    let width: CGFloat
    let height: CGFloat

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let date = context.date
            VStack(spacing: 2) {
                Text(date, format: .dateTime.hour().minute())
                    .font(.system(size: min(92, height * 1.1), weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .monospacedDigit()
                    .shadow(color: .black.opacity(0.25), radius: 12, y: 4)
                Text(date, format: .dateTime.weekday(.wide).month(.wide).day())
                    .font(.system(size: 17, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.75))
            }
            .frame(width: width, height: height)
        }
    }
}

/// Synced lyrics for the lock screen panel. Uses the same free LRCLIB catalog as the notch's
/// Lyrics page, with exponential-backoff retries.
struct LockScreenLyricsView: View {
    let media: MediaController

    @State private var lines: [LockLyricLine] = []
    @State private var isLoading = false
    @State private var status: String?
    @State private var loadedKey = ""

    private static let timestampPattern = try? NSRegularExpression(
        pattern: #"^\[(\d{1,2}):(\d{2})(?:\.(\d{1,3}))?\]\s*"#
    )
    private static let retryDelays: [TimeInterval] = [1.5, 4, 8]

    var body: some View {
        Group {
            if isLoading && lines.isEmpty {
                VStack(spacing: 12) {
                    ProgressView().controlSize(.regular).tint(.white.opacity(0.8))
                    Text("Loading lyrics…")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.white.opacity(0.65))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let status, lines.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "text.quote")
                        .font(.system(size: 26, weight: .medium))
                    Text(status)
                        .font(.system(size: 14, weight: .medium))
                }
                .foregroundStyle(.white.opacity(0.6))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                synced
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: media.trackKey) {
            guard media.hasMedia, media.trackKey != loadedKey else { return }
            loadedKey = media.trackKey
            await load()
        }
    }

    @ViewBuilder private var synced: some View {
        if media.isPlaying && lines.contains(where: { $0.time != nil }) {
            TimelineView(.periodic(from: .now, by: 0.25)) { timeline in
                linesView(active: activeLine(at: media.elapsed(at: timeline.date)))
            }
        } else {
            linesView(active: activeLine(at: media.elapsed(at: .now)))
        }
    }

    private func linesView(active: Int) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 18) {
                    ForEach(Array(lines.enumerated()), id: \.element.id) { index, line in
                        Text(line.text)
                            .font(.system(size: index == active ? 27 : 23,
                                          weight: index == active ? .bold : .semibold,
                                          design: .rounded))
                            .foregroundStyle(.white.opacity(opacity(for: index, active: active)))
                            .blur(radius: min(1.6, CGFloat(abs(index - active)) * 0.32))
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .id(line.id)
                    }
                }
                .padding(.vertical, 120)
                .padding(.horizontal, 8)
            }
            .scrollIndicators(.hidden)
            .mask(LinearGradient(stops: [
                .init(color: .clear, location: 0),
                .init(color: .white.opacity(0.5), location: 0.14),
                .init(color: .white, location: 0.34),
                .init(color: .white, location: 0.72),
                .init(color: .white.opacity(0.45), location: 0.9),
                .init(color: .clear, location: 1),
            ], startPoint: .top, endPoint: .bottom))
            .onAppear {
                if lines.indices.contains(active) { proxy.scrollTo(lines[active].id, anchor: .center) }
            }
            .onChange(of: active) { _, next in
                guard lines.indices.contains(next), lines[next].time != nil else { return }
                withAnimation(.easeInOut(duration: 0.42)) {
                    proxy.scrollTo(lines[next].id, anchor: .center)
                }
            }
        }
    }

    private func opacity(for index: Int, active: Int) -> Double {
        let distance = abs(index - active)
        return distance == 0 ? 1 : max(0.22, 0.66 - Double(distance) * 0.14)
    }

    private func activeLine(at seconds: Double) -> Int {
        // Small lookahead so the highlighted line changes as the words start.
        let t = seconds + 0.18
        return lines.lastIndex(where: { ($0.time ?? .infinity) <= t }) ?? 0
    }

    @MainActor
    private func load() async {
        isLoading = true
        status = nil
        lines = []
        var attempt = 0
        while !Task.isCancelled {
            if let found = await Self.fetchLines(for: media) {
                guard !Task.isCancelled else { return }
                lines = found
                isLoading = false
                status = nil
                return
            }
            guard attempt < Self.retryDelays.count else { break }
            status = attempt == 0 ? "Lyrics unavailable" : "Retrying…"
            let delay = Self.retryDelays[attempt]
            attempt += 1
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
        }
        guard !Task.isCancelled else { return }
        isLoading = false
        if lines.isEmpty { status = "Lyrics unavailable" }
    }

    private static func fetchLines(for media: MediaController) async -> [LockLyricLine]? {
        var components = URLComponents(string: "https://lrclib.net/api/get")!
        components.queryItems = [
            URLQueryItem(name: "track_name", value: media.title),
            URLQueryItem(name: "artist_name", value: media.artist),
            URLQueryItem(name: "album_name", value: media.album),
            URLQueryItem(name: "duration", value: String(media.duration)),
        ]
        if let url = components.url, let request = await get(url) {
            if let text = request.syncedLyrics ?? request.plainLyrics {
                let parsed = parse(text)
                if !parsed.isEmpty { return parsed }
            }
        }
        guard let queryURL = URL(string: "https://lrclib.net/api/search?q=\(("\(media.title) \(media.artist)").addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")"),
              let results = await getSearch(queryURL) else { return nil }
        for item in results {
            if let text = item.syncedLyrics ?? item.plainLyrics {
                let parsed = parse(text)
                if !parsed.isEmpty { return parsed }
            }
        }
        return nil
    }

    private struct Record: Decodable {
        let trackName: String?
        let artistName: String?
        let plainLyrics: String?
        let syncedLyrics: String?
    }

    private static func get(_ url: URL) async -> Record? {
        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return nil }
        return try? JSONDecoder().decode(Record.self, from: data)
    }

    private static func getSearch(_ url: URL) async -> [Record]? {
        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return nil }
        return try? JSONDecoder().decode([Record].self, from: data)
    }

    private static func parse(_ source: String) -> [LockLyricLine] {
        source.components(separatedBy: .newlines).enumerated().compactMap { index, raw in
            let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty else { return nil }
            guard let regex = timestampPattern,
                  let match = regex.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)),
                  let minuteRange = Range(match.range(at: 1), in: value),
                  let secondRange = Range(match.range(at: 2), in: value),
                  let minutes = Double(value[minuteRange]), let seconds = Double(value[secondRange]),
                  let textRange = Range(match.range, in: value) else {
                return LockLyricLine(id: index, time: nil, text: value)
            }
            var fraction = 0.0
            if match.range(at: 3).location != NSNotFound,
               let range = Range(match.range(at: 3), in: value),
               let digits = Double("0.\(value[range])") {
                fraction = digits
            }
            let text = String(value[textRange.upperBound...]).trimmingCharacters(in: .whitespaces)
            return text.isEmpty ? nil : LockLyricLine(id: index, time: minutes * 60 + seconds + fraction, text: text)
        }
    }
}

struct LockScreenNowPlayingPanelView: View {
    let media: MediaController
    let screen: NSScreen

    @State private var artworkExpanded: Bool
    @State private var showLyrics: Bool
    @State private var appeared = false
    @State private var dragFraction: Double?
    @State private var heldFraction: Double?
    @State private var holdTask: Task<Void, Never>?

    init(media: MediaController, screen: NSScreen) {
        self.media = media
        self.screen = screen
        let settings = AppSettings.shared.lockScreenSettings
        _artworkExpanded = State(initialValue: settings.isArtworkExpanded)
        _showLyrics = State(initialValue: settings.isLockScreenLyricsShown)
    }

    private var settings: LockScreenSettings { AppSettings.shared.lockScreenSettings }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let expanded = artworkExpanded

            ZStack {
                background(size: size)

                // Clock along the top, clear of the notch itself.
                LockScreenClockView(width: min(720, size.width - 80), height: 120)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .padding(.top, max(66, (size.height - 850) / 2 + 54))
                    .opacity(expanded ? 0 : 1)
                    .scaleEffect(expanded ? 0.9 : 1, anchor: .top)
                    .animation(.easeInOut(duration: 0.35), value: expanded)

                if expanded {
                    LockScreenClockView(width: min(720, size.width - 80), height: 104)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                        .padding(.top, 58)
                        .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .top)))
                }

                // Artwork (+ lyrics side by side when expanded)
                HStack(alignment: .center, spacing: 72) {
                    artworkTile(expanded: expanded)
                        .onTapGesture { toggleExpanded() }
                        .help(expanded ? "Shrink artwork" : "Expand artwork")

                    if expanded && showLyrics {
                        LockScreenLyricsView(media: media)
                            .frame(width: min(440, size.width * 0.34), height: 360)
                            .transition(.opacity.combined(with: .move(edge: .trailing)))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.top, expanded ? 40 : 0)
                .animation(.spring(response: 0.5, dampingFraction: 0.84), value: expanded)
                .animation(.spring(response: 0.5, dampingFraction: 0.84), value: showLyrics)
                .opacity(appeared ? 1 : 0)
                .scaleEffect(appeared ? 1 : 0.94)

                // Controls at the top-leading
                VStack(alignment: .leading, spacing: 14) {
                    panelButton(expanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                                help: expanded ? "Shrink artwork" : "Expand artwork") {
                        toggleExpanded()
                    }
                    if expanded || settings.lyricsEnabled {
                        panelButton(showLyrics ? "text.page.slash.fill" : "quote.bubble.fill",
                                    help: showLyrics ? "Hide lyrics" : "Show lyrics") {
                            showLyrics.toggle()
                            AppSettings.shared.lockScreenSettings.isLockScreenLyricsShown = showLyrics
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .padding(.leading, 28)
                .padding(.top, 88)

                // Player panel along the bottom
                lockPlayerPanel
                    .frame(width: 392)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, bottomPanelPadding(expanded: expanded))
                    .offset(y: appeared ? 0 : 18)
                    .opacity(appeared ? 1 : 0)
            }
            .frame(width: size.width, height: size.height)
            .clipped()
        }
        .environment(\.controlActiveState, .active)
        .environment(\.colorScheme, .dark)
        .onAppear {
            // Pick up any settings changed while the panel was hidden.
            if let lock = LockScreenManager.shared as LockScreenManager? { _ = lock }
            withAnimation(.spring(response: 0.55, dampingFraction: 0.86)) { appeared = true }
        }
        .onDisappear {
            holdTask?.cancel()
            holdTask = nil
        }
        .onChange(of: media.trackKey) { _, _ in
            dragFraction = nil
            heldFraction = nil
        }
    }

    // MARK: Background

    @ViewBuilder
    private func background(size: CGSize) -> some View {
        switch settings.mediaPanelBackgroundStyle {
        case .black:
            Color.black
        case .staticArtwork:
            ZStack {
                Color.black
                if let image = media.artwork {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: size.width, height: size.height)
                        .blur(radius: 70)
                        .scaleEffect(1.2)
                        .opacity(0.55)
                }
                LinearGradient(colors: [.black.opacity(0.35), .black.opacity(0.6)],
                               startPoint: .top, endPoint: .bottom)
            }
        case .animatedArtwork:
            TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: !media.isPlaying)) { timeline in
                let t = timeline.date.timeIntervalSinceReferenceDate
                ZStack {
                    Color.black
                    if let image = media.artwork {
                        Image(nsImage: image)
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                            .frame(width: size.width * 1.15, height: size.height * 1.15)
                            .rotationEffect(.degrees(media.isPlaying ? sin(t / 8) * 4 : 0))
                            .scaleEffect(1.12 + (media.isPlaying ? sin(t / 6) * 0.025 : 0))
                            .blur(radius: 64)
                            .opacity(0.55)
                    }
                    LinearGradient(colors: [.black.opacity(0.32), .black.opacity(0.62)],
                                   startPoint: .top, endPoint: .bottom)
                }
                .frame(width: size.width, height: size.height)
            }
        }
    }

    private func artworkTile(expanded: Bool) -> some View {
        let side: CGFloat = expanded ? 340 : 236
        return ZStack {
            if let image = media.artwork {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: side, height: side)
            } else {
                RoundedRectangle(cornerRadius: 30, style: .continuous)
                    .fill(.white.opacity(0.12))
                    .frame(width: side, height: side)
                    .overlay {
                        Image(systemName: "music.note")
                            .font(.system(size: 58, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.5))
                    }
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 30, style: .continuous)
                .strokeBorder(.white.opacity(0.12), lineWidth: 1)
        }
        .shadow(color: .black.opacity(0.5), radius: 34, y: 18)
        .scaleEffect(expanded ? 1 : (media.isPlaying ? 1 : 0.92))
        .animation(.spring(response: 0.5, dampingFraction: 0.78), value: media.isPlaying)
        .animation(.spring(response: 0.5, dampingFraction: 0.82), value: expanded)
        .contentShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
    }

    private func panelButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 38, height: 38)
                .background(.white.opacity(0.12), in: Circle())
                .overlay(Circle().strokeBorder(.white.opacity(0.14), lineWidth: 0.8))
        }
        .buttonStyle(.plain)
        .help(help)
    }

    // MARK: Player panel

    private var lockPlayerPanel: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                if let image = media.artwork {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                        .frame(width: 42, height: 42)
                        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                } else {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(.white.opacity(0.12))
                        .frame(width: 42, height: 42)
                        .overlay {
                            Image(systemName: "music.note").foregroundStyle(.white.opacity(0.6))
                        }
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text(media.hasMedia ? media.title : "Not Playing")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                    Text(media.hasMedia ? media.artist : "Play something to see it here")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.58))
                }
                .lineLimit(1)
                Spacer(minLength: 6)
                Button { media.openSourceApp() } label: {
                    Image(systemName: "arrow.up.right.square")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.65))
                        .frame(width: 30, height: 30)
                }
                .buttonStyle(.plain)
                .disabled(media.bundleID.isEmpty)
                .help("Open in player")
            }

            progressRow

            HStack(spacing: 34) {
                Button { media.previous() } label: {
                    Image(systemName: "backward.fill").font(.system(size: 22, weight: .semibold))
                }
                .buttonStyle(.plain)
                Button { media.togglePlayPause() } label: {
                    Image(systemName: media.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 30, weight: .semibold))
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.plain)
                Button { media.next() } label: {
                    Image(systemName: "forward.fill").font(.system(size: 22, weight: .semibold))
                }
                .buttonStyle(.plain)
            }
            .foregroundStyle(.white)
            .disabled(!media.hasMedia)
            .opacity(media.hasMedia ? 1 : 0.4)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
        .background(lockPanelBackground)
        .overlay(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .strokeBorder(.white.opacity(0.12), lineWidth: 0.8)
        )
        .shadow(color: .black.opacity(0.32), radius: 20, y: 10)
    }

    @ViewBuilder private var lockPanelBackground: some View {
        let shape = RoundedRectangle(cornerRadius: 28, style: .continuous)
        switch settings.widgetAppearanceStyle {
        case .ultraThinMaterial:
            shape.fill(.ultraThinMaterial)
        case .ultraThickMaterial:
            shape.fill(.ultraThickMaterial)
        case .liquidGlass:
            if #available(macOS 26.0, *) {
                shape.fill(.white.opacity(0.08)).background(.ultraThinMaterial, in: shape)
            } else {
                shape.fill(.ultraThinMaterial)
                    .overlay(shape.fill(.white.opacity(0.08)))
            }
        }
    }

    private var progressRow: some View {
        TimelineView(.periodic(from: .now, by: media.isPlaying ? 0.5 : 10)) { timeline in
            let duration = max(media.duration, 0)
            let elapsed: Double = {
                if let dragFraction { return dragFraction * duration }
                if let heldFraction { return heldFraction * duration }
                return media.elapsed(at: timeline.date)
            }()
            let fraction = duration > 0 ? min(max(elapsed / duration, 0), 1) : 0
            VStack(spacing: 5) {
                LocalLockScrubBar(fraction: fraction, onScrub: { dragFraction = $0 }, onCommit: commitSeek)
                HStack {
                    Text(Self.format(elapsed))
                    Spacer()
                    Text("-" + Self.format(max(duration - elapsed, 0)))
                }
                .font(.system(size: 11, weight: .medium).monospacedDigit())
                .foregroundStyle(.white.opacity(0.55))
            }
        }
        .disabled(!media.hasMedia)
        .opacity(media.hasMedia ? 1 : 0.35)
    }

    private func commitSeek(_ fraction: Double) {
        dragFraction = nil
        let duration = max(media.duration, 0)
        media.seek(to: fraction * duration)
        // Hold the committed position briefly while the source app reports its new time.
        heldFraction = fraction
        holdTask?.cancel()
        holdTask = Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard !Task.isCancelled else { return }
            await MainActor.run { heldFraction = nil }
        }
    }

    private static func format(_ seconds: Double) -> String {
        let total = Int(max(seconds, 0).rounded(.down))
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    private func bottomPanelPadding(expanded: Bool) -> CGFloat {
        let offset = CGFloat(settings.clampedVerticalOffset)
        return (expanded ? 46 : 140) + offset
    }

    private func toggleExpanded() {
        artworkExpanded.toggle()
        AppSettings.shared.lockScreenSettings.isArtworkExpanded = artworkExpanded
        if artworkExpanded {
            showLyrics = AppSettings.shared.lockScreenSettings.isLockScreenLyricsShown
        }
    }
}

/// Scrub bar that tracks the pointer instantly, with a thicker thumb while active.
private struct LocalLockScrubBar: View {
    let fraction: Double
    let onScrub: (Double) -> Void
    let onCommit: (Double) -> Void
    @State private var dragging = false

    var body: some View {
        GeometryReader { geometry in
            let width = max(geometry.size.width, 1)
            let shown = min(max(fraction, 0), 1)
            let height: CGFloat = dragging ? 7 : 4
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.2))
                Capsule().fill(.white.opacity(0.95))
                    .frame(width: max(height, width * shown))
            }
            .frame(height: height)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        dragging = true
                        onScrub(min(max(value.location.x / width, 0), 1))
                    }
                    .onEnded { value in
                        dragging = false
                        onCommit(min(max(value.location.x / width, 0), 1))
                    }
            )
            .animation(.snappy(duration: 0.2), value: dragging)
        }
    }
}
