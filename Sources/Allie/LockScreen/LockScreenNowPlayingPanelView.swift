import AppKit
import CoreAudio
import SwiftUI

// MARK: - Shared Lock Screen Design Tokens

enum LockScreenDesign {
    static let compactWidth: CGFloat = 356
    static let compactCornerRadius: CGFloat = 26
    static let expandedCornerRadius: CGFloat = 26
    static let artworkCornerRadius: CGFloat = 22
    static let compactArtworkSide: CGFloat = 44
    static let compactArtworkRadius: CGFloat = 10
    static let expandedArtworkMaxSide: CGFloat = 310
    static let controlHitSize: CGFloat = 36
    static let primaryControlHitSize: CGFloat = 42
    static let lyricsSpacing: CGFloat = 14
    static let lyricsLookahead: Double = 0.18

    static let titleFont = Font.system(size: 14, weight: .semibold)
    static let artistFont = Font.system(size: 12, weight: .medium)
    static let timeFont = Font.system(size: 10.5, weight: .medium).monospacedDigit()
    static let lyricActiveFont = Font.system(size: 22, weight: .bold, design: .rounded)
    static let lyricInactiveFont = Font.system(size: 18, weight: .semibold, design: .rounded)

    static let springTransition = Animation.spring(response: 0.38, dampingFraction: 0.86)
    static let pressSpring = Animation.spring(response: 0.22, dampingFraction: 0.72)
    static let lyricScroll = Animation.easeInOut(duration: 0.36)
}

// MARK: - Lyrics Model, Cache & Pure Logic (Testable)

struct LockLyricLine: Identifiable, Equatable {
    let id: Int
    let time: Double?
    let text: String
}

enum LockScreenLyricsLogic {
    private static let timestampPattern = try? NSRegularExpression(
        pattern: #"^\[(\d{1,2}):(\d{2})(?:\.(\d{1,3}))?\]\s*"#
    )

    static func parse(_ source: String) -> [LockLyricLine] {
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

    static func activeLineIndex(in lines: [LockLyricLine], at seconds: Double,
                                lookahead: Double = LockScreenDesign.lyricsLookahead) -> Int {
        guard !lines.isEmpty else { return 0 }
        let t = seconds + lookahead
        return lines.lastIndex(where: { ($0.time ?? .infinity) <= t }) ?? 0
    }
}

@MainActor
final class LockScreenLyricsCache {
    static let shared = LockScreenLyricsCache()
    private var entries: [String: [LockLyricLine]] = [:]
    private let maxEntries: Int

    init(maxEntries: Int = 40) {
        self.maxEntries = maxEntries
    }

    func lines(for key: String) -> [LockLyricLine]? { entries[key] }

    func store(_ lines: [LockLyricLine], for key: String) {
        if entries.count >= maxEntries && entries[key] == nil {
            entries.removeAll()
        }
        entries[key] = lines
    }

    var count: Int { entries.count }
    func clear() { entries.removeAll() }
}

// MARK: - Synchronized Lyrics View

/// Synchronized lyrics view for the expanded Lock Screen Music Widget.
/// Clicking any timed line seeks directly to that line.
struct LockScreenLyricsView: View {
    let media: MediaController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var lines: [LockLyricLine] = []
    @State private var isLoading = false
    @State private var status: String?
    @State private var loadedKey = ""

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
                linesView(active: LockScreenLyricsLogic.activeLineIndex(in: lines, at: media.elapsed(at: timeline.date)))
            }
        } else if hasTimestamps {
            linesView(active: LockScreenLyricsLogic.activeLineIndex(in: lines, at: media.elapsed(at: .now)))
        } else {
            plainLinesView
        }
    }

    private var plainLinesView: some View {
        ScrollView(.vertical) {
            LazyVStack(alignment: .leading, spacing: 12) {
                ForEach(lines) { line in
                    Text(line.text)
                        .font(LockScreenDesign.lyricInactiveFont)
                        .foregroundStyle(.white.opacity(0.88))
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(.vertical, 36)
            .padding(.horizontal, 4)
        }
        .scrollIndicators(.hidden)
        .mask(verticalFadeMask)
    }

    private func linesView(active: Int) -> some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: LockScreenDesign.lyricsSpacing) {
                    ForEach(Array(lines.enumerated()), id: \.element.id) { index, line in
                        let isActive = (index == active)
                        let distance = abs(index - active)
                        Text(line.text)
                            .font(isActive ? LockScreenDesign.lyricActiveFont : LockScreenDesign.lyricInactiveFont)
                            .foregroundStyle(.white.opacity(isActive ? 1.0 : max(0.24, 0.62 - Double(distance) * 0.14)))
                            .blur(radius: isActive ? 0 : min(1.3, CGFloat(distance) * 0.30))
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                if let time = line.time {
                                    media.seek(to: time)
                                }
                            }
                            .id(line.id)
                    }
                }
                .padding(.vertical, 96)
                .padding(.horizontal, 4)
            }
            .scrollIndicators(.hidden)
            .mask(verticalFadeMask)
            .onAppear {
                if lines.indices.contains(active) { proxy.scrollTo(lines[active].id, anchor: .center) }
            }
            .onChange(of: active) { _, next in
                guard lines.indices.contains(next), lines[next].time != nil else { return }
                if reduceMotion {
                    proxy.scrollTo(lines[next].id, anchor: .center)
                } else {
                    withAnimation(LockScreenDesign.lyricScroll) {
                        proxy.scrollTo(lines[next].id, anchor: .center)
                    }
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
        if lines.isEmpty { status = "Lyrics unavailable" }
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
            if let url = components.url, let record = await get(url),
               let text = record.syncedLyrics ?? record.plainLyrics {
                let parsed = LockScreenLyricsLogic.parse(text)
                if !parsed.isEmpty { return parsed }
            }
        }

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
            if let synced = results.first(where: { !($0.syncedLyrics ?? "").isEmpty })?.syncedLyrics {
                let parsed = LockScreenLyricsLogic.parse(synced)
                if !parsed.isEmpty { return parsed }
            }
            if let plain = results.first(where: { !($0.plainLyrics ?? "").isEmpty })?.plainLyrics {
                let parsed = LockScreenLyricsLogic.parse(plain)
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
}

// MARK: - Lock Screen Music Widget View (Compact & Expanded)

struct LockScreenNowPlayingPanelView: View {
    let media: MediaController
    let presentation: LockScreenMusicPresentation
    let onTogglePresentation: () -> Void
    let onCollapse: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    @State private var dragFraction: Double?
    @State private var heldFraction: Double?
    @State private var holdTask: Task<Void, Never>?
    @State private var volume: Double = 0.7
    @State private var supportsVolume = true
    @State private var isFavorite = false
    @State private var outputDevices: [AudioOutputDevice] = []
    @State private var currentOutputID: AudioDeviceID = 0

    private var isExpanded: Bool { presentation == .expanded }

    var body: some View {
        Group {
            if isExpanded {
                expandedLayout
            } else {
                compactCard
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(\.controlActiveState, .active)
        .environment(\.colorScheme, .dark)
        .onAppear {
            syncVolume()
            refreshOutputs()
            syncFavorite()
        }
        .onDisappear {
            holdTask?.cancel()
            holdTask = nil
        }
        .onChange(of: media.trackKey) { _, _ in
            dragFraction = nil
            heldFraction = nil
            syncFavorite()
        }
    }

    // MARK: - Compact Mode (Near-black card, no visible gray border)

    private var compactCard: some View {
        VStack(spacing: 8) {
            HStack(spacing: 11) {
                artworkTile(side: LockScreenDesign.compactArtworkSide,
                            radius: LockScreenDesign.compactArtworkRadius)

                VStack(alignment: .leading, spacing: 1) {
                    Text(media.hasMedia ? media.title : "Not Playing")
                        .font(LockScreenDesign.titleFont)
                        .foregroundStyle(.white)
                    Text(media.hasMedia ? media.artist : "Play something to see it here")
                        .font(LockScreenDesign.artistFont)
                        .foregroundStyle(.white.opacity(0.60))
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
            .contentShape(Rectangle())
            .onTapGesture { onTogglePresentation() }

            progressRow

            // Symmetrical bottom row: Expand | Prev | Play/Pause | Next | Output
            HStack(spacing: 0) {
                LockScreenControlButton(
                    systemName: "arrow.up.left.and.arrow.down.right",
                    iconSize: 13,
                    weight: .semibold,
                    hitSize: LockScreenDesign.controlHitSize,
                    tint: .white.opacity(0.75),
                    help: "Expand player",
                    action: onTogglePresentation
                )

                Spacer(minLength: 4)

                transportControls(primarySize: 21, secondarySize: 16)

                Spacer(minLength: 4)

                outputDeviceMenu(iconSize: 14)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .background(compactCardBackground)
        .clipShape(RoundedRectangle(cornerRadius: LockScreenDesign.compactCornerRadius, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: LockScreenDesign.compactCornerRadius, style: .continuous))
        .accessibilityLabel("Lock Screen Music Widget")
    }

    // MARK: - Expanded Mode (Large artwork left, bold lyrics right, centered pill below)

    private var expandedLayout: some View {
        GeometryReader { proxy in
            let availableHeight = max(220, proxy.size.height - 178)
            let artSide = min(LockScreenDesign.expandedArtworkMaxSide, availableHeight)

            VStack(spacing: 22) {
                HStack(alignment: .center, spacing: 40) {
                    artworkTile(side: artSide, radius: LockScreenDesign.artworkCornerRadius)
                        .contentShape(RoundedRectangle(cornerRadius: LockScreenDesign.artworkCornerRadius, style: .continuous))
                        .onTapGesture { onCollapse() }
                        .help("Return to Compact Mode")

                    LockScreenLyricsView(media: media)
                        .frame(maxWidth: .infinity)
                        .frame(height: artSide)
                }
                .padding(.horizontal, 12)

                expandedControlsCard
                    .frame(width: 372)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        }
    }

    private var expandedControlsCard: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(media.hasMedia ? media.title : "Not Playing")
                        .font(LockScreenDesign.titleFont)
                        .foregroundStyle(.white)
                    Text(media.hasMedia ? media.artist : "")
                        .font(LockScreenDesign.artistFont)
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

                LockScreenControlButton(
                    systemName: "arrow.down.right.and.arrow.up.left",
                    iconSize: 12,
                    weight: .semibold,
                    hitSize: 30,
                    tint: .white.opacity(0.72),
                    help: "Return to Compact Mode",
                    action: onCollapse
                )
            }

            progressRow

            // Symmetrical row: Favorite | Prev | Play/Pause | Next | Output
            HStack(spacing: 0) {
                LockScreenControlButton(
                    systemName: isFavorite ? "star.fill" : "star",
                    iconSize: 14,
                    weight: .medium,
                    hitSize: LockScreenDesign.controlHitSize,
                    tint: isFavorite ? Color(red: 0.96, green: 0.65, blue: 0.14) : .white.opacity(0.75),
                    help: isFavorite ? "Remove from Favorites" : "Add to Favorites",
                    action: toggleFavorite
                )

                Spacer(minLength: 4)

                transportControls(primarySize: 22, secondarySize: 16)

                Spacer(minLength: 4)

                outputDeviceMenu(iconSize: 14)
            }

            if supportsVolume {
                volumeRow
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 10)
        .background(compactCardBackground)
        .clipShape(RoundedRectangle(cornerRadius: LockScreenDesign.expandedCornerRadius, style: .continuous))
    }

    // MARK: - Shared Controls

    private func transportControls(primarySize: CGFloat, secondarySize: CGFloat) -> some View {
        HStack(spacing: 14) {
            LockScreenControlButton(
                systemName: "backward.fill",
                iconSize: secondarySize,
                weight: .semibold,
                hitSize: LockScreenDesign.controlHitSize,
                tint: .white,
                help: "Previous"
            ) { media.previous() }

            LockScreenControlButton(
                systemName: media.isPlaying ? "pause.fill" : "play.fill",
                iconSize: primarySize,
                weight: .semibold,
                hitSize: LockScreenDesign.primaryControlHitSize,
                tint: .white,
                help: media.isPlaying ? "Pause" : "Play"
            ) { media.togglePlayPause() }
            .contentTransition(.symbolEffect(.replace))

            LockScreenControlButton(
                systemName: "forward.fill",
                iconSize: secondarySize,
                weight: .semibold,
                hitSize: LockScreenDesign.controlHitSize,
                tint: .white,
                help: "Next"
            ) { media.next() }
        }
        .disabled(!media.hasMedia)
        .opacity(media.hasMedia ? 1 : 0.4)
    }

    private func outputDeviceMenu(iconSize: CGFloat) -> some View {
        Menu {
            if outputDevices.isEmpty {
                Text("No output devices")
            } else {
                ForEach(outputDevices, id: \.id) { device in
                    Button {
                        AudioOutputController.setDefaultOutput(device.id)
                        currentOutputID = device.id
                        syncVolume()
                    } label: {
                        HStack {
                            Text(device.name)
                            if device.id == currentOutputID {
                                Image(systemName: "checkmark")
                            }
                        }
                    }
                }
            }
            Divider()
            Button("Refresh Devices") { refreshOutputs() }
        } label: {
            Image(systemName: isExpanded ? "headphones" : "desktopcomputer")
                .font(.system(size: iconSize, weight: .medium))
                .foregroundStyle(.white.opacity(0.75))
                .frame(width: LockScreenDesign.controlHitSize, height: LockScreenDesign.controlHitSize)
                .contentShape(Circle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Audio Output")
    }

    private func artworkTile(side: CGFloat, radius: CGFloat) -> some View {
        Group {
            if let image = media.artwork {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
            } else {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(Color.white.opacity(0.10))
                    .overlay {
                        Image(systemName: "music.note")
                            .font(.system(size: side * 0.34, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.55))
                    }
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }

    /// Near-black card fading slightly translucent at the bottom, with NO visible gray border.
    private var compactCardBackground: some View {
        let baseColor = Color(nsColor: media.artworkPalette.baseColor)
        return ZStack {
            if reduceTransparency {
                Color(white: 0.07)
            } else {
                LinearGradient(
                    stops: [
                        .init(color: Color.black.opacity(0.92), location: 0.0),
                        .init(color: Color.black.opacity(0.84), location: 0.52),
                        .init(color: baseColor.opacity(0.62), location: 1.0),
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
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
            HStack(spacing: 8) {
                Text(Self.format(elapsed))
                    .font(LockScreenDesign.timeFont)
                    .foregroundStyle(.white.opacity(0.56))
                    .frame(width: 34, alignment: .leading)

                LockScreenScrubBar(
                    fraction: fraction,
                    showsKnob: true,
                    onScrub: { dragFraction = $0 },
                    onCommit: commitSeek
                )
                .frame(height: 14)

                Text("-" + Self.format(max(duration - elapsed, 0)))
                    .font(LockScreenDesign.timeFont)
                    .foregroundStyle(.white.opacity(0.56))
                    .frame(width: 38, alignment: .trailing)
            }
        }
        .disabled(!media.hasMedia)
        .opacity(media.hasMedia ? 1 : 0.38)
    }

    private var volumeRow: some View {
        HStack(spacing: 8) {
            Image(systemName: volume <= 0.01 ? "speaker.slash.fill" : "speaker.fill")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.60))
            LockScreenScrubBar(
                fraction: volume,
                showsKnob: false,
                onScrub: { setSystemVolume($0) },
                onCommit: { setSystemVolume($0) }
            )
            .frame(height: 14)
            Image(systemName: "speaker.wave.3.fill")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.white.opacity(0.60))
        }
    }

    // MARK: - Actions

    private static let favoritesDefaultsKey = "Allie.LockScreen.Favorites"

    private func syncFavorite() {
        let saved = Set(UserDefaults.standard.stringArray(forKey: Self.favoritesDefaultsKey) ?? [])
        isFavorite = media.hasMedia && saved.contains(media.trackKey)
    }

    private func toggleFavorite() {
        guard media.hasMedia else { return }
        var saved = Set(UserDefaults.standard.stringArray(forKey: Self.favoritesDefaultsKey) ?? [])
        if saved.contains(media.trackKey) {
            saved.remove(media.trackKey)
            isFavorite = false
        } else {
            saved.insert(media.trackKey)
            isFavorite = true
        }
        UserDefaults.standard.set(Array(saved), forKey: Self.favoritesDefaultsKey)
    }

    private func refreshOutputs() {
        outputDevices = AudioOutputController.outputDevices()
        currentOutputID = AudioOutputController.defaultOutputID()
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

// MARK: - Unified Interactive Button & Scrub Bar

private struct LockScreenControlButton: View {
    let systemName: String
    let iconSize: CGFloat
    let weight: Font.Weight
    let hitSize: CGFloat
    let tint: Color
    let help: String
    let action: () -> Void

    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: iconSize, weight: weight))
                .foregroundStyle(tint)
                .frame(width: hitSize, height: hitSize)
                .background(Circle().fill(Color.white.opacity(isHovered ? 0.14 : 0)))
                .contentShape(Circle())
        }
        .buttonStyle(LockScreenPressButtonStyle(reduceMotion: reduceMotion))
        .onHover { isHovered = $0 }
        .help(help)
    }
}

private struct LockScreenPressButtonStyle: ButtonStyle {
    let reduceMotion: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? (reduceMotion ? 1 : 0.90) : 1)
            .animation(reduceMotion ? nil : LockScreenDesign.pressSpring, value: configuration.isPressed)
    }
}

private struct LockScreenScrubBar: View {
    let fraction: Double
    let showsKnob: Bool
    let onScrub: (Double) -> Void
    let onCommit: (Double) -> Void

    @State private var isDragging = false
    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            let width = max(geometry.size.width, 1)
            let shown = min(max(fraction, 0), 1)
            let active = isDragging || isHovered
            let trackHeight: CGFloat = active ? 5.5 : 3.5
            let knobSize: CGFloat = active ? 10 : 7
            let filledWidth = max(trackHeight, width * shown)

            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.22))
                    .frame(height: trackHeight)
                Capsule().fill(Color.white.opacity(0.95))
                    .frame(width: filledWidth, height: trackHeight)
                if showsKnob {
                    Circle()
                        .fill(Color.white)
                        .frame(width: knobSize, height: knobSize)
                        .offset(x: min(max(0, width * shown - knobSize / 2), width - knobSize))
                }
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .onHover { isHovered = $0 }
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        isDragging = true
                        onScrub(min(max(value.location.x / width, 0), 1))
                    }
                    .onEnded { value in
                        isDragging = false
                        onCommit(min(max(value.location.x / width, 0), 1))
                    }
            )
            .animation(reduceMotion ? nil : .snappy(duration: 0.18), value: active)
        }
    }
}
