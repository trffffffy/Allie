import AppKit
import CoreAudio
import SwiftUI

// MARK: - Standalone Lock Screen Music Widget (Compact & Expanded)

private struct LockLyricLine: Identifiable {
    let id: Int
    let time: Double?
    let text: String
}

/// Simple in-memory cache so toggling compact <-> expanded never re-fetches lyrics.
@MainActor
private final class LockScreenLyricsCache {
    static let shared = LockScreenLyricsCache()
    private var entries: [String: [LockLyricLine]] = [:]

    func lines(for key: String) -> [LockLyricLine]? { entries[key] }
    func store(_ lines: [LockLyricLine], for key: String) {
        if entries.count > 40 { entries.removeAll() }
        entries[key] = lines
    }
}

/// Large clock and date kept available for any other Lock Screen views that reference it.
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

/// Synchronized lyrics view for the expanded Lock Screen Music Widget.
/// Fetches from LRCLIB with proper User-Agent, integer duration, URLComponents encoding,
/// cleaned-title fallback search, in-memory caching, and exponential backoff retries.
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
                VStack(spacing: 10) {
                    ProgressView().controlSize(.regular).tint(.white.opacity(0.85))
                    Text("Loading lyrics…")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white.opacity(0.65))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let status, lines.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "text.quote")
                        .font(.system(size: 22, weight: .medium))
                    Text(status)
                        .font(.system(size: 13, weight: .medium))
                        .multilineTextAlignment(.center)
                }
                .foregroundStyle(.white.opacity(0.6))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if lines.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "text.quote")
                        .font(.system(size: 22, weight: .medium))
                    Text("Lyrics unavailable")
                        .font(.system(size: 13, weight: .medium))
                }
                .foregroundStyle(.white.opacity(0.6))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                synced
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: media.trackKey) {
            guard media.hasMedia else {
                lines = []
                status = "Not playing"
                loadedKey = ""
                return
            }
            if let cached = LockScreenLyricsCache.shared.lines(for: media.trackKey), !cached.isEmpty {
                lines = cached
                loadedKey = media.trackKey
                status = nil
                isLoading = false
                return
            }
            if media.trackKey == loadedKey && !lines.isEmpty { return }
            await load(trackKey: media.trackKey)
        }
    }

    private var hasTimestamps: Bool {
        lines.contains { $0.time != nil }
    }

    @ViewBuilder private var synced: some View {
        if media.isPlaying && hasTimestamps {
            TimelineView(.periodic(from: .now, by: 0.25)) { timeline in
                linesView(active: activeLine(at: media.elapsed(at: timeline.date)))
            }
        } else if hasTimestamps {
            linesView(active: activeLine(at: media.elapsed(at: .now)))
        } else {
            plainLinesView
        }
    }

    private var plainLinesView: some View {
        ScrollView(.vertical) {
            LazyVStack(alignment: .leading, spacing: 12) {
                ForEach(lines) { line in
                    Text(line.text)
                        .font(.system(size: 17, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.88))
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.vertical, 24)
            .padding(.horizontal, 6)
        }
        .scrollIndicators(.hidden)
        .mask(verticalFadeMask)
    }

    private func linesView(active: Int) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(Array(lines.enumerated()), id: \.element.id) { index, line in
                        let isActive = (index == active)
                        Text(line.text)
                            .font(.system(size: isActive ? 21 : 17,
                                          weight: isActive ? .bold : .semibold,
                                          design: .rounded))
                            .foregroundStyle(.white.opacity(opacity(for: index, active: active)))
                            .blur(radius: isActive ? 0 : min(1.2, CGFloat(abs(index - active)) * 0.28))
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .id(line.id)
                    }
                }
                .padding(.vertical, 92)
                .padding(.horizontal, 6)
            }
            .scrollIndicators(.hidden)
            .mask(verticalFadeMask)
            .onAppear {
                if lines.indices.contains(active) { proxy.scrollTo(lines[active].id, anchor: .center) }
            }
            .onChange(of: active) { _, next in
                guard lines.indices.contains(next), lines[next].time != nil else { return }
                withAnimation(.easeInOut(duration: 0.36)) {
                    proxy.scrollTo(lines[next].id, anchor: .center)
                }
            }
        }
    }

    private var verticalFadeMask: some View {
        LinearGradient(stops: [
            .init(color: .clear, location: 0),
            .init(color: .white.opacity(0.55), location: 0.14),
            .init(color: .white, location: 0.32),
            .init(color: .white, location: 0.72),
            .init(color: .white.opacity(0.45), location: 0.90),
            .init(color: .clear, location: 1),
        ], startPoint: .top, endPoint: .bottom)
    }

    private func opacity(for index: Int, active: Int) -> Double {
        let distance = abs(index - active)
        return distance == 0 ? 1.0 : max(0.24, 0.62 - Double(distance) * 0.14)
    }

    private func activeLine(at seconds: Double) -> Int {
        let t = seconds + 0.18
        return lines.lastIndex(where: { ($0.time ?? .infinity) <= t }) ?? 0
    }

    @MainActor
    private func load(trackKey: String) async {
        isLoading = true
        status = nil
        lines = []
        let snapshotTitle = media.title
        let snapshotArtist = media.artist
        let snapshotAlbum = media.album
        let snapshotDuration = media.duration
        var attempt = 0

        while !Task.isCancelled {
            if let found = await Self.fetchLines(title: snapshotTitle,
                                                 artist: snapshotArtist,
                                                 album: snapshotAlbum,
                                                 duration: snapshotDuration),
               !found.isEmpty {
                guard !Task.isCancelled else { return }
                lines = found
                loadedKey = trackKey
                LockScreenLyricsCache.shared.store(found, for: trackKey)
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
        if lines.isEmpty {
            status = "Lyrics unavailable"
        }
    }

    private static func cleanedTitle(_ title: String) -> String {
        var result = title
        let patterns = [
            #"\s*\([^)]*(feat\.|ft\.|remaster|deluxe|edit|version|live|bonus)[^)]*\)"#,
            #"\s*\[[^\]]*(feat\.|ft\.|remaster|deluxe|edit|version|live|bonus)[^\]]*\]"#,
            #"\s*-\s*(remaster|single|live|acoustic|radio edit).*$"#,
        ]
        for pattern in patterns {
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
                let range = NSRange(result.startIndex..., in: result)
                result = regex.stringByReplacingMatches(in: result, range: range, withTemplate: "")
            }
        }
        return result.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func fetchLines(title: String, artist: String, album: String, duration: Double) async -> [LockLyricLine]? {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedArtist = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else { return nil }

        // 1. Exact lookup with integer duration (LRCLIB expects whole seconds).
        if var components = URLComponents(string: "https://lrclib.net/api/get") {
            var items = [
                URLQueryItem(name: "track_name", value: trimmedTitle),
                URLQueryItem(name: "artist_name", value: trimmedArtist),
            ]
            let trimmedAlbum = album.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedAlbum.isEmpty {
                items.append(URLQueryItem(name: "album_name", value: trimmedAlbum))
            }
            if duration > 1 {
                items.append(URLQueryItem(name: "duration", value: String(Int(duration.rounded()))))
            }
            components.queryItems = items
            if let url = components.url, let record = await get(url) {
                if let text = record.syncedLyrics ?? record.plainLyrics {
                    let parsed = parse(text)
                    if !parsed.isEmpty { return parsed }
                }
            }
        }

        // 2. Search fallback with raw query, then cleaned title.
        let clean = cleanedTitle(trimmedTitle)
        let queries = [
            "\(trimmedTitle) \(trimmedArtist)",
            clean != trimmedTitle ? "\(clean) \(trimmedArtist)" : nil,
            clean.isEmpty ? nil : clean,
        ].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }

        for q in queries {
            guard var components = URLComponents(string: "https://lrclib.net/api/search") else { continue }
            components.queryItems = [URLQueryItem(name: "q", value: q)]
            guard let url = components.url, let results = await getSearch(url) else { continue }
            // Prefer synced lyrics over plain lyrics.
            if let synced = results.first(where: { !($0.syncedLyrics ?? "").isEmpty })?.syncedLyrics {
                let parsed = parse(synced)
                if !parsed.isEmpty { return parsed }
            }
            if let plain = results.first(where: { !($0.plainLyrics ?? "").isEmpty })?.plainLyrics {
                let parsed = parse(plain)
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

    private static func makeRequest(_ url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        request.setValue("Allie/1.11 (macOS Lock Screen lyrics)", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 10
        return request
    }

    private static func get(_ url: URL) async -> Record? {
        guard let (data, response) = try? await URLSession.shared.data(for: makeRequest(url)),
              let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return nil }
        return try? JSONDecoder().decode(Record.self, from: data)
    }

    private static func getSearch(_ url: URL) async -> [Record]? {
        guard let (data, response) = try? await URLSession.shared.data(for: makeRequest(url)),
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

/// Compact or expanded standalone Lock Screen Music Widget card.
/// Never occupies the full screen or covers the wallpaper / native password field.
struct LockScreenNowPlayingPanelView: View {
    let media: MediaController
    let presentation: LockScreenMusicPresentation
    let onTogglePresentation: () -> Void
    let onCollapse: () -> Void

    @State private var dragFraction: Double?
    @State private var heldFraction: Double?
    @State private var holdTask: Task<Void, Never>?
    @State private var volume: Double = 0.7
    @State private var supportsVolume = true

    private var settings: LockScreenSettings { AppSettings.shared.lockScreenSettings }
    private var isExpanded: Bool { presentation == .expanded }

    var body: some View {
        Group {
            if isExpanded {
                expandedCard
            } else {
                compactCard
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background {
            if !isExpanded {
                cardBackground
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: isExpanded ? 0 : 24, style: .continuous))
        .overlay {
            if !isExpanded {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(.white.opacity(0.14), lineWidth: 0.9)
            }
        }
        .environment(\.controlActiveState, .active)
        .environment(\.colorScheme, .dark)
        .onAppear { syncVolume() }
        .onDisappear {
            holdTask?.cancel()
            holdTask = nil
        }
        .onChange(of: media.trackKey) { _, _ in
            dragFraction = nil
            heldFraction = nil
        }
    }

    // MARK: - Compact Mode (Default, Dynamic Island-sized)

    private var compactCard: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                artworkView(side: 40, cornerRadius: 9)

                VStack(alignment: .leading, spacing: 1) {
                    Text(media.hasMedia ? media.title : "Not Playing")
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(.white)
                    Text(media.hasMedia ? media.artist : "Play something to see it here")
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.62))
                }
                .lineLimit(1)

                Spacer(minLength: 6)

                LightweightNowPlayingEqualizerView(
                    isPlaying: media.isPlaying,
                    colors: media.equalizerColors,
                    barHeight: 14,
                    barWidth: 2
                )
                .frame(width: 22, height: 14)
            }
            .contentShape(Rectangle())
            .onTapGesture { onTogglePresentation() }

            progressRow(compact: true)

            HStack(spacing: 0) {
                Color.clear.frame(width: 28)
                Spacer(minLength: 10)
                HStack(spacing: 28) {
                    Button { media.previous() } label: {
                        Image(systemName: "backward.fill").font(.system(size: 16, weight: .semibold))
                    }
                    .buttonStyle(.plain)

                    Button { media.togglePlayPause() } label: {
                        Image(systemName: media.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 20, weight: .semibold))
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .buttonStyle(.plain)

                    Button { media.next() } label: {
                        Image(systemName: "forward.fill").font(.system(size: 16, weight: .semibold))
                    }
                    .buttonStyle(.plain)
                }
                .foregroundStyle(.white)
                .disabled(!media.hasMedia)
                .opacity(media.hasMedia ? 1 : 0.4)
                Spacer(minLength: 10)
                Button { media.openSourceApp() } label: {
                    Image(systemName: "desktopcomputer")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(.white.opacity(0.68))
                        .frame(width: 28, height: 24)
                }
                .buttonStyle(.plain)
                .disabled(media.bundleID.isEmpty)
                .help("Open in player")
            }
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 12)
        .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .onTapGesture { onTogglePresentation() }
        .accessibilityLabel("Lock Screen Music Widget")
        .accessibilityHint("Click to expand artwork, lyrics, and volume controls")
    }

    // MARK: - Expanded Mode (Matches Reference: Floating Artwork + Synced Lyrics above Compact Player Pill)

    private var expandedCard: some View {
        VStack(spacing: 26) {
            // Top area: Large rounded artwork on left + synchronized lyrics on right
            HStack(alignment: .center, spacing: 44) {
                artworkView(side: 304, cornerRadius: 24)
                    .shadow(color: .black.opacity(0.55), radius: 34, y: 16)
                    .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                    .onTapGesture { onCollapse() }
                    .help("Return to Compact Mode")

                LockScreenLyricsView(media: media)
                    .frame(maxWidth: .infinity)
                    .frame(height: 304)
            }
            .padding(.horizontal, 18)

            // Bottom floating compact player pill (matches Blinding Lights reference pill)
            expandedPlayerPill
                .frame(width: 340)
        }
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
    }

    private var expandedPlayerPill: some View {
        VStack(spacing: 9) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(media.hasMedia ? media.title : "Not Playing")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.white)
                    Text(media.hasMedia ? media.artist : "")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.white.opacity(0.62))
                }
                .lineLimit(1)

                Spacer(minLength: 8)

                LightweightNowPlayingEqualizerView(
                    isPlaying: media.isPlaying,
                    colors: media.equalizerColors,
                    barHeight: 14,
                    barWidth: 2
                )
                .frame(width: 22, height: 14)
            }

            progressRow(compact: true)

            HStack(spacing: 0) {
                Button(action: onCollapse) {
                    Image(systemName: "arrow.down.right.and.arrow.up.left")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.72))
                        .frame(width: 28, height: 24)
                }
                .buttonStyle(.plain)
                .help("Return to Compact Mode")
                .accessibilityLabel("Collapse to Compact Mode")

                Spacer(minLength: 8)

                HStack(spacing: 26) {
                    Button { media.previous() } label: {
                        Image(systemName: "backward.fill").font(.system(size: 17, weight: .semibold))
                    }
                    .buttonStyle(.plain)

                    Button { media.togglePlayPause() } label: {
                        Image(systemName: media.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 22, weight: .semibold))
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .buttonStyle(.plain)

                    Button { media.next() } label: {
                        Image(systemName: "forward.fill").font(.system(size: 17, weight: .semibold))
                    }
                    .buttonStyle(.plain)
                }
                .foregroundStyle(.white)
                .disabled(!media.hasMedia)
                .opacity(media.hasMedia ? 1 : 0.4)

                Spacer(minLength: 8)

                Button { media.openSourceApp() } label: {
                    Image(systemName: "headphones")
                        .font(.system(size: 14, weight: .medium))
                        .foregroundStyle(.white.opacity(0.72))
                        .frame(width: 28, height: 24)
                }
                .buttonStyle(.plain)
                .disabled(media.bundleID.isEmpty)
                .help("Open in player")
            }

            if supportsVolume {
                volumeRow
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .background(cardBackground)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(.white.opacity(0.14), lineWidth: 0.9)
        )
        .shadow(color: .black.opacity(0.42), radius: 22, y: 10)
    }

    // MARK: - Subviews

    private func artworkView(side: CGFloat, cornerRadius: CGFloat) -> some View {
        Group {
            if let image = media.artwork {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(.white.opacity(0.12))
                    .overlay {
                        Image(systemName: "music.note")
                            .font(.system(size: side * 0.34, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.55))
                    }
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(.white.opacity(0.12), lineWidth: 0.7)
        )
    }

    private var cardBackground: some View {
        let shape = RoundedRectangle(cornerRadius: isExpanded ? 28 : 24, style: .continuous)
        return ZStack {
            switch settings.widgetAppearanceStyle {
            case .ultraThinMaterial:
                shape.fill(.ultraThinMaterial)
            case .ultraThickMaterial:
                shape.fill(.ultraThickMaterial)
            case .liquidGlass:
                if #available(macOS 26.0, *) {
                    shape.fill(.ultraThinMaterial)
                        .overlay(shape.fill(.white.opacity(0.06)))
                } else {
                    shape.fill(.ultraThinMaterial)
                        .overlay(shape.fill(.white.opacity(0.06)))
                }
            }

            // Subtle artwork-matched ambient tint strictly inside the widget card.
            if let image = media.artwork {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .blur(radius: 44)
                    .scaleEffect(1.25)
                    .opacity(isExpanded ? 0.38 : 0.28)
            }
            LinearGradient(
                colors: [.black.opacity(0.28), .black.opacity(0.52)],
                startPoint: .top, endPoint: .bottom
            )
        }
    }

    private func progressRow(compact: Bool) -> some View {
        TimelineView(.periodic(from: .now, by: media.isPlaying ? 0.5 : 10)) { timeline in
            let duration = max(media.duration, 0)
            let elapsed: Double = {
                if let dragFraction { return dragFraction * duration }
                if let heldFraction { return heldFraction * duration }
                return media.elapsed(at: timeline.date)
            }()
            let fraction = duration > 0 ? min(max(elapsed / duration, 0), 1) : 0
            HStack(spacing: 8) {
                Text(Self.format(elapsed))
                    .font(.system(size: compact ? 10 : 10.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.58))
                    .frame(width: 32, alignment: .leading)

                LocalLockScrubBar(fraction: fraction, onScrub: { dragFraction = $0 }, onCommit: commitSeek)
                    .frame(height: 12)

                Text("-" + Self.format(max(duration - elapsed, 0)))
                    .font(.system(size: compact ? 10 : 10.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(.white.opacity(0.58))
                    .frame(width: 36, alignment: .trailing)
            }
        }
        .disabled(!media.hasMedia)
        .opacity(media.hasMedia ? 1 : 0.38)
    }

    private var volumeRow: some View {
        HStack(spacing: 8) {
            Image(systemName: volume <= 0.01 ? "speaker.slash.fill" : "speaker.fill")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.65))
            LocalLockScrubBar(
                fraction: volume,
                onScrub: { setSystemVolume($0) },
                onCommit: { setSystemVolume($0) }
            )
            .frame(height: 12)
            Image(systemName: "speaker.wave.3.fill")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.65))
        }
        .padding(.top, 2)
    }

    private func syncVolume() {
        let device = AudioOutputController.defaultOutputID()
        guard device != 0, let current = AudioOutputController.outputVolume(for: device) else {
            supportsVolume = false
            return
        }
        supportsVolume = true
        volume = Double(current)
    }

    private func setSystemVolume(_ next: Double) {
        let clamped = min(max(next, 0), 1)
        volume = clamped
        let device = AudioOutputController.defaultOutputID()
        guard device != 0 else { return }
        supportsVolume = AudioOutputController.setOutputVolume(Float(clamped), for: device)
    }

    private func commitSeek(_ fraction: Double) {
        dragFraction = nil
        let duration = max(media.duration, 0)
        media.seek(to: fraction * duration)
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
}

/// Scrub bar that tracks the pointer instantly, with a thicker bar while dragging.
private struct LocalLockScrubBar: View {
    let fraction: Double
    let onScrub: (Double) -> Void
    let onCommit: (Double) -> Void
    @State private var dragging = false

    var body: some View {
        GeometryReader { geometry in
            let width = max(geometry.size.width, 1)
            let shown = min(max(fraction, 0), 1)
            let height: CGFloat = dragging ? 6 : 3.5
            ZStack(alignment: .leading) {
                Capsule().fill(.white.opacity(0.22))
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
            .animation(.snappy(duration: 0.18), value: dragging)
        }
    }
}
