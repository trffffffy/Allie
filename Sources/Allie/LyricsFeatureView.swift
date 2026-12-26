import SwiftUI

private struct LyricsRecord: Decodable, Identifiable {
    let trackName: String
    let artistName: String
    let albumName: String?
    let duration: Double?
    let plainLyrics: String?
    let syncedLyrics: String?

    var id: String { "\(trackName)|\(artistName)|\(duration ?? 0)" }
    var text: String? { syncedLyrics ?? plainLyrics }
}

private struct LyricLine: Identifiable {
    let id: Int
    let time: Double?
    let text: String
}

enum LyricsPreferences {
    static let followPlaybackKey = "Allie.Lyrics.followPlayback"
    static let fontSizeKey = "Allie.Lyrics.fontSize"
}

/// Free, keyless LRCLIB lookup with synchronized lines when the catalog has them.
struct LyricsFeatureView: View {
    let media: MediaController
    @AppStorage(LyricsPreferences.followPlaybackKey) private var followPlayback = true
    @AppStorage(LyricsPreferences.fontSizeKey) private var fontSize = 19.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var record: LyricsRecord?
    @State private var query = ""
    @State private var isLoading = false
    @State private var status: String?
    @State private var requestToken = UUID()

    @Environment(\.islandPageActive) private var isPageActive
    @State private var lyricLines: [LyricLine] = []

    private func setRecord(_ value: LyricsRecord?) {
        record = value
        lyricLines = Self.parseLyrics(value?.text ?? "")
    }

    private static let timestampPattern = try? NSRegularExpression(pattern: #"^\[(\d{1,2}):(\d{2})(?:\.(\d{1,3}))?\]\s*"#)

    private static func parseLyrics(_ source: String) -> [LyricLine] {
        return source.components(separatedBy: .newlines).enumerated().compactMap { index, raw in
            let value = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty else { return nil }
            guard let regex = timestampPattern,
                  let match = regex.firstMatch(in: value, range: NSRange(value.startIndex..., in: value)),
                  let minuteRange = Range(match.range(at: 1), in: value),
                  let secondRange = Range(match.range(at: 2), in: value),
                  let minutes = Double(value[minuteRange]), let seconds = Double(value[secondRange]),
                  let textRange = Range(match.range, in: value) else {
                return LyricLine(id: index, time: nil, text: value)
            }
            let fraction: Double
            if match.range(at: 3).location != NSNotFound,
               let range = Range(match.range(at: 3), in: value), let digits = Double("0.\(value[range])") {
                fraction = digits
            } else {
                fraction = 0
            }
            let text = String(value[textRange.upperBound...]).trimmingCharacters(in: .whitespaces)
            return text.isEmpty ? nil : LyricLine(id: index, time: minutes * 60 + seconds + fraction, text: text)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Group {
                    if let artwork = media.artwork {
                        Image(nsImage: artwork).resizable().aspectRatio(contentMode: .fill)
                    } else {
                        Image(systemName: "quote.bubble.fill")
                            .font(.system(size: 19, weight: .medium))
                            .foregroundStyle(.white.opacity(0.85))
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .background(.white.opacity(0.09))
                    }
                }
                .frame(width: 42, height: 42)
                .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text(record?.trackName ?? (media.hasMedia ? media.title : "Lyrics"))
                        .font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
                        .lineLimit(1)
                    Text(record?.artistName ?? (media.hasMedia ? media.artist : "Search a song"))
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(.white.opacity(0.56))
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                if isLoading { ProgressView().controlSize(.small).tint(.white.opacity(0.75)) }
            }

            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white.opacity(0.48))
                TextField("Search songs or artists", text: $query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12))
                    .foregroundStyle(.white)
                    .onSubmit { Task { await search(query) } }
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.white.opacity(0.45))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear lyrics search")
                }
            }
            .padding(.horizontal, 11).frame(height: 34)
            .background(.white.opacity(0.075), in: Capsule())

            if let status {
                ContentUnavailableView(status, systemImage: isLoading ? "music.note" : "text.quote")
                    .foregroundStyle(.white.opacity(0.72))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if lyricLines.isEmpty {
                ContentUnavailableView("Lyrics unavailable", systemImage: "text.quote",
                                       description: Text("Try searching by song or artist."))
                    .foregroundStyle(.white.opacity(0.72))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                syncedLyrics
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 12)
        .task(id: isPageActive ? media.trackKey : "") {
            guard isPageActive, media.hasMedia else { return }
            query = ""
            await loadCurrentTrack()
        }
    }

    @ViewBuilder private var syncedLyrics: some View {
        if isPageActive && media.isPlaying && lyricLines.contains(where: { $0.time != nil }) {
            TimelineView(.periodic(from: .now, by: 0.25)) { timeline in
                lyricsContent(active: activeLine(at: media.elapsed(at: timeline.date)))
            }
        } else {
            lyricsContent(active: activeLine(at: media.elapsed(at: .now)))
        }
    }

    private func lyricsContent(active: Int) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 18) {
                    ForEach(Array(lyricLines.enumerated()), id: \.element.id) { index, line in
                        let distance = abs(index - active)
                        Text(line.text)
                            .font(.system(size: lineSize(for: index, active: active),
                                          weight: index == active ? .bold : .semibold,
                                          design: .rounded))
                            .foregroundStyle(.white.opacity(opacity(for: index, active: active)))
                            .blur(radius: min(1.8, CGFloat(distance) * 0.32))
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .id(line.id)
                    }
                }
                .padding(.vertical, 90)
                .padding(.horizontal, 2)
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
                if followPlayback && lyricLines.indices.contains(active) {
                    proxy.scrollTo(lyricLines[active].id, anchor: .center)
                }
            }
            .onChange(of: active) { _, next in
                guard followPlayback, lyricLines.indices.contains(next), lyricLines[next].time != nil else { return }
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.42)) {
                    proxy.scrollTo(lyricLines[next].id, anchor: .center)
                }
            }
        }
    }

    private func lineSize(for index: Int, active: Int) -> CGFloat {
        let base = CGFloat(min(32, max(16, fontSize)))
        return base + (index == active ? 5 : 0)
    }

    private func activeLine(at seconds: Double) -> Int {
        // Slight lookahead so the highlight moves as the line starts being sung.
        let t = seconds + 0.18
        return lyricLines.lastIndex(where: { line in
            guard let time = line.time else { return false }
            return time <= t
        }) ?? 0
    }

    private func opacity(for index: Int, active: Int) -> Double {
        let distance = abs(index - active)
        return distance == 0 ? 1 : max(0.24, 0.72 - Double(distance) * 0.16)
    }

    /// Network retries with exponential backoff (1.5s, 4s, 8s); user searches stay single-shot.
    private static let retryDelays: [TimeInterval] = [1.5, 4, 8]

    @MainActor
    private func loadCurrentTrack() async {
        let token = UUID()
        requestToken = token
        isLoading = true
        var attempt = 0
        defer { if requestToken == token { isLoading = false } }

        while !Task.isCancelled, requestToken == token {
            do {
                status = attempt == 0 ? "Looking up lyrics…" : "Retrying…"
                try await lookupCurrentTrack(token: token)
                return
            } catch {
                guard !Task.isCancelled, requestToken == token else { return }
                guard attempt < Self.retryDelays.count else {
                    setRecord(nil)
                    status = "Could not connect to the lyrics catalog."
                    return
                }
                status = "Retrying…"
                let delay = Self.retryDelays[attempt]
                attempt += 1
                try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            }
        }
    }

    @MainActor
    private func lookupCurrentTrack(token: UUID) async throws {
        var components = URLComponents(string: "https://lrclib.net/api/get")!
        components.queryItems = [
            URLQueryItem(name: "track_name", value: media.title),
            URLQueryItem(name: "artist_name", value: media.artist),
            URLQueryItem(name: "album_name", value: media.album),
            URLQueryItem(name: "duration", value: String(media.duration)),
        ]
        if let url = components.url, let exact = try await fetchRecord(url: url), exact.text != nil {
            guard !Task.isCancelled, requestToken == token else { return }
            setRecord(exact)
            status = nil
            return
        }
        let found = try await searchRecords("\(media.title) \(media.artist)")
        guard !Task.isCancelled, requestToken == token else { return }
        setRecord(found.first(where: { $0.text != nil }))
        status = record == nil ? "No lyrics found for this song." : nil
    }

    @MainActor
    private func search(_ value: String) async {
        let term = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !term.isEmpty else { return }
        let token = UUID()
        requestToken = token
        isLoading = true
        status = "Searching lyrics…"
        defer { if requestToken == token { isLoading = false } }
        do {
            let found = try await searchRecords(term)
            guard !Task.isCancelled, requestToken == token else { return }
            setRecord(found.first(where: { $0.text != nil }))
            status = record == nil ? "No lyrics found for that search." : nil
        } catch {
            guard !Task.isCancelled, requestToken == token else { return }
            setRecord(nil)
            status = "Could not connect to the lyrics catalog."
        }
    }

    private func searchRecords(_ term: String) async throws -> [LyricsRecord] {
        var components = URLComponents(string: "https://lrclib.net/api/search")!
        components.queryItems = [URLQueryItem(name: "q", value: term)]
        guard let url = components.url else { return [] }
        let request = makeRequest(url)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        if http.statusCode == 404 { return [] }
        guard (200..<300).contains(http.statusCode) else { throw URLError(.badServerResponse) }
        return (try? JSONDecoder().decode([LyricsRecord].self, from: data)) ?? []
    }

    private func fetchRecord(url: URL) async throws -> LyricsRecord? {
        let (data, response) = try await URLSession.shared.data(for: makeRequest(url))
        guard let http = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        if http.statusCode == 404 { return nil }
        guard (200..<300).contains(http.statusCode) else { throw URLError(.badServerResponse) }
        return try JSONDecoder().decode(LyricsRecord.self, from: data)
    }

    private func makeRequest(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        request.setValue("Allie/1.0 (macOS lyrics view)", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 8
        return request
    }
}
