//
//  MediaPlayerIntegrating.swift
//  DroppyKit
//
//  Music player integration for Droppy's built-in Music widget, Floating
//  Liquid Player, Lock Screen Expanded Stage, Lyrics, and Companion app
//  (DroppyKit 1.31.0).
//
//  A droplet that adopts `MediaPlayerIntegrating` hooks a third-party music
//  player directly into every built-in media surface Droppy already draws:
//  favorite, shuffle, repeat, Playing Next queue, custom transport, lyrics,
//  and optional now-playing state updates. The host owns all UI, capability
//  enforcement, and built-in player arbitration.
//

import Combine
import Foundation

// MARK: - Capabilities

/// Features a media-integrating droplet declares for its claimed player apps.
///
/// Declare only the features your droplet actually handles. Droppy hides or
/// disables controls that are not in this set, and strips mutating flags
/// automatically when the droplet manifest does not declare `media-transport`.
public struct DropletMediaCapabilities: OptionSet, Sendable, Hashable, Codable {
    public let rawValue: UInt64

    /// Creates a capability set from a raw bitmask.
    public init(rawValue: UInt64) {
        self.rawValue = rawValue
    }

    /// The droplet can read and toggle favorite (like/love) state for the
    /// current track. Requires the `media-transport` manifest capability for
    /// writes.
    public static let favorite = DropletMediaCapabilities(rawValue: 1 << 0)

    /// The droplet can read and toggle shuffle state. Requires
    /// `media-transport` for writes.
    public static let shuffle = DropletMediaCapabilities(rawValue: 1 << 1)

    /// The droplet can read and cycle repeat mode (`off` / `all`). Requires
    /// `media-transport` for writes.
    public static let repeatMode = DropletMediaCapabilities(rawValue: 1 << 2)

    /// The droplet also supports `.one` (repeat current track) in addition to
    /// `.repeatMode`. Requires `media-transport` for writes.
    public static let repeatOne = DropletMediaCapabilities(rawValue: 1 << 3)

    /// The droplet supplies a Playing Next queue snapshot.
    public static let queue = DropletMediaCapabilities(rawValue: 1 << 4)

    /// The droplet can jump playback directly to a queued item via
    /// ``MediaPlayerIntegrating/playQueueItem(id:)``. Requires
    /// `media-transport`.
    public static let queuePlayItem = DropletMediaCapabilities(rawValue: 1 << 5)

    /// The droplet can promote a queued item to play next via
    /// ``MediaPlayerIntegrating/promoteQueueItemToNext(id:)``. Requires
    /// `media-transport`.
    public static let queuePromoteNext = DropletMediaCapabilities(rawValue: 1 << 6)

    /// The droplet handles transport commands (play/pause, next, previous,
    /// seek) via ``MediaPlayerIntegrating/performMediaTransport(_:)`` before
    /// Droppy falls back to MediaRemote. Requires `media-transport`.
    public static let customTransport = DropletMediaCapabilities(rawValue: 1 << 7)

    /// The droplet can supply synced or plain lyrics for the active track via
    /// ``MediaPlayerIntegrating/fetchLyrics(for:)``.
    public static let lyrics = DropletMediaCapabilities(rawValue: 1 << 8)

    /// The droplet pushes now-playing metadata through
    /// ``DropletMediaPlayerState/nowPlaying`` for players that do not publish
    /// complete MediaRemote sessions.
    public static let nowPlayingFeed = DropletMediaCapabilities(rawValue: 1 << 9)
}

// MARK: - Favorite Style & Repeat Mode

/// Visual symbol style for the favorite button across Droppy's media surfaces.
public enum DropletMediaFavoriteStyle: String, Sendable, Equatable, Hashable, Codable {
    /// Heart glyph (`heart` / `heart.fill`), matching Spotify and generic
    /// players.
    case heart

    /// Star glyph (`star` / `star.fill`), matching Apple Music favorites.
    case star

    /// Thumbs-up glyph (`hand.thumbsup` / `hand.thumbsup.fill`), matching
    /// YouTube Music / Kaset likes.
    case thumbsUp
}

/// Repeat mode reported by a media-integrating droplet.
public enum DropletMediaRepeatMode: String, Sendable, Equatable, Hashable, Codable {
    /// Repeat is disabled.
    case off

    /// Repeat the entire queue or playlist.
    case all

    /// Repeat the current track (advertised when
    /// ``DropletMediaCapabilities/repeatOne`` is declared).
    case one
}

// MARK: - Accent Color

/// sRGB color used to tint active controls and highlights for the player.
///
/// Components are expected in the `0.0...1.0` range.
public struct DropletMediaAccentColor: Sendable, Equatable, Hashable, Codable {
    /// Red channel (`0.0...1.0`).
    public let red: Double

    /// Green channel (`0.0...1.0`).
    public let green: Double

    /// Blue channel (`0.0...1.0`).
    public let blue: Double

    /// Alpha channel (`0.0...1.0`).
    public let alpha: Double

    /// Creates an sRGB accent color.
    public init(red: Double, green: Double, blue: Double, alpha: Double = 1.0) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }
}

// MARK: - Descriptor

/// Static description of the external music player a droplet integrates.
public struct DropletMediaPlayerDescriptor: Sendable, Equatable, Hashable {
    /// User-facing player name (for example, `"Sonora"`).
    public let displayName: String

    /// macOS bundle identifiers of the player app(s) this droplet owns
    /// (matched case-insensitively).
    ///
    /// Droppy caps registration at 16 normalized bundle identifiers per
    /// droplet and unconditionally ignores bundle identifiers reserved for
    /// Droppy's built-in providers (Apple Music, Spotify, Kaset, Apple TV,
    /// and Droppy itself).
    public let bundleIdentifiers: [String]

    /// Feature set this droplet supports for the claimed player.
    public let capabilities: DropletMediaCapabilities

    /// Optional brand accent color used for active media controls.
    public let accentColor: DropletMediaAccentColor?

    /// Symbol style used for the favorite control. Defaults to `.heart`.
    public let favoriteStyle: DropletMediaFavoriteStyle

    /// Optional SF Symbol name representing this player.
    public let symbolName: String?

    /// Creates a media player descriptor.
    public init(
        displayName: String,
        bundleIdentifiers: [String],
        capabilities: DropletMediaCapabilities,
        accentColor: DropletMediaAccentColor? = nil,
        favoriteStyle: DropletMediaFavoriteStyle = .heart,
        symbolName: String? = nil
    ) {
        self.displayName = displayName
        self.bundleIdentifiers = bundleIdentifiers
        self.capabilities = capabilities
        self.accentColor = accentColor
        self.favoriteStyle = favoriteStyle
        self.symbolName = symbolName
    }
}

// MARK: - Track, Queue & Now Playing

/// Track metadata forwarded by Droppy when the active track changes or when
/// requesting lyrics.
public struct DropletMediaTrack: Sendable, Equatable, Hashable {
    /// Track title.
    public let title: String

    /// Primary artist or channel name.
    public let artist: String

    /// Album or collection title (empty when unknown).
    public let album: String

    /// Track duration in seconds (`0` when unknown).
    public let duration: TimeInterval

    /// Bundle identifier of the active source app, when known.
    public let bundleIdentifier: String?

    /// Creates a track metadata snapshot.
    public init(
        title: String,
        artist: String = "",
        album: String = "",
        duration: TimeInterval = 0,
        bundleIdentifier: String? = nil
    ) {
        self.title = title
        self.artist = artist
        self.album = album
        self.duration = duration
        self.bundleIdentifier = bundleIdentifier
    }
}

/// One row in a droplet-supplied Playing Next queue.
public struct DropletMediaQueueItem: Sendable, Equatable, Hashable, Identifiable {
    /// Stable identifier passed back to ``MediaPlayerIntegrating/playQueueItem(id:)``
    /// and ``MediaPlayerIntegrating/promoteQueueItemToNext(id:)``.
    public let id: String

    /// Track title.
    public let title: String

    /// Track artist or subtitle.
    public let artist: String

    /// Optional album name.
    public let album: String?

    /// Optional track duration in seconds.
    public let duration: TimeInterval?

    /// Optional remote (`https`), local (`file`), or loopback (`http` on
    /// `127.0.0.1`, `localhost`, `::1`) artwork URL.
    public let artworkURL: URL?

    /// Optional inline encoded image bytes (PNG/JPEG/WebP, capped at 2 MB by
    /// the host and downsampled off the main thread).
    public let artworkData: Data?

    /// True when this row represents the currently playing track.
    public let isCurrent: Bool

    /// True when this row is queued after the currently playing track.
    public let isUpcoming: Bool

    /// Creates a queue row.
    public init(
        id: String,
        title: String,
        artist: String,
        album: String? = nil,
        duration: TimeInterval? = nil,
        artworkURL: URL? = nil,
        artworkData: Data? = nil,
        isCurrent: Bool = false,
        isUpcoming: Bool = true
    ) {
        self.id = id
        self.title = title
        self.artist = artist
        self.album = album
        self.duration = duration
        self.artworkURL = artworkURL
        self.artworkData = artworkData
        self.isCurrent = isCurrent
        self.isUpcoming = isUpcoming
    }
}

/// Now-playing state snapshot pushed by droplets that declare
/// ``DropletMediaCapabilities/nowPlayingFeed``.
public struct DropletMediaNowPlaying: Sendable, Equatable, Hashable {
    /// Track title.
    public let title: String

    /// Track artist.
    public let artist: String

    /// Album title.
    public let album: String

    /// Whether playback is currently running.
    public let isPlaying: Bool

    /// Total track duration in seconds.
    public let duration: TimeInterval

    /// Elapsed playback position in seconds at ``timestamp``.
    public let elapsedTime: TimeInterval

    /// Current playback rate (normally `1.0` when playing, `0.0` when paused).
    public let playbackRate: Double

    /// Wall-clock time at which ``elapsedTime`` was measured.
    public let timestamp: Date

    /// Optional artwork URL (`https`, `file`, or loopback `http`).
    public let artworkURL: URL?

    /// Optional inline encoded artwork data (capped at 2 MB by the host).
    public let artworkData: Data?

    /// Optional bundle identifier of the player app owning this playback.
    /// When `nil`, Droppy defaults to the droplet's first claimed bundle ID.
    public let bundleIdentifier: String?

    /// Creates a now-playing snapshot.
    public init(
        title: String,
        artist: String = "",
        album: String = "",
        isPlaying: Bool = false,
        duration: TimeInterval = 0,
        elapsedTime: TimeInterval = 0,
        playbackRate: Double = 1.0,
        timestamp: Date = Date(),
        artworkURL: URL? = nil,
        artworkData: Data? = nil,
        bundleIdentifier: String? = nil
    ) {
        self.title = title
        self.artist = artist
        self.album = album
        self.isPlaying = isPlaying
        self.duration = duration
        self.elapsedTime = elapsedTime
        self.playbackRate = playbackRate
        self.timestamp = timestamp
        self.artworkURL = artworkURL
        self.artworkData = artworkData
        self.bundleIdentifier = bundleIdentifier
    }
}

/// Live state published by a ``MediaPlayerIntegrating`` droplet.
public struct DropletMediaPlayerState: Sendable, Equatable {
    /// Empty initial state with no favorites, shuffle off, repeat off, and an
    /// empty queue.
    public static let empty = DropletMediaPlayerState()

    /// Whether the current track is marked as favorite/liked.
    public let isFavorite: Bool

    /// Whether shuffle is enabled in the player.
    public let isShuffleEnabled: Bool

    /// Current repeat mode in the player.
    public let repeatMode: DropletMediaRepeatMode

    /// Playing Next queue rows (the host retains up to 25 rows).
    public let queue: [DropletMediaQueueItem]

    /// Whether the droplet is currently fetching or refreshing the queue.
    public let isLoadingQueue: Bool

    /// Optional user-facing status or error message shown inside the queue
    /// panel when no rows are available.
    public let queueStatusMessage: String?

    /// Optional high-resolution artwork URL for the currently playing track
    /// (`https`, `file`, or loopback `http`).
    public let artworkURL: URL?

    /// Optional now-playing snapshot for droplets declaring
    /// ``DropletMediaCapabilities/nowPlayingFeed``.
    public let nowPlaying: DropletMediaNowPlaying?

    /// Creates a media player state snapshot.
    public init(
        isFavorite: Bool = false,
        isShuffleEnabled: Bool = false,
        repeatMode: DropletMediaRepeatMode = .off,
        queue: [DropletMediaQueueItem] = [],
        isLoadingQueue: Bool = false,
        queueStatusMessage: String? = nil,
        artworkURL: URL? = nil,
        nowPlaying: DropletMediaNowPlaying? = nil
    ) {
        self.isFavorite = isFavorite
        self.isShuffleEnabled = isShuffleEnabled
        self.repeatMode = repeatMode
        self.queue = queue
        self.isLoadingQueue = isLoadingQueue
        self.queueStatusMessage = queueStatusMessage
        self.artworkURL = artworkURL
        self.nowPlaying = nowPlaying
    }
}

// MARK: - Transport & Lyrics

/// Playback transport command routed to a droplet declaring
/// ``DropletMediaCapabilities/customTransport``.
public enum DropletMediaTransportCommand: Sendable, Equatable, Hashable {
    /// Toggle between playing and paused.
    case togglePlayPause

    /// Resume playback.
    case play

    /// Pause playback.
    case pause

    /// Advance to the next track.
    case nextTrack

    /// Return to the previous track or restart the current track.
    case previousTrack

    /// Seek to an absolute playback timestamp in seconds.
    case seek(TimeInterval)
}

/// One time-synced lyric line supplied by a droplet.
public struct DropletMediaLyricLine: Sendable, Equatable, Hashable {
    /// Start timestamp in seconds.
    public let timestamp: TimeInterval

    /// Lyric text for this line.
    public let text: String

    /// Optional end timestamp in seconds.
    public let endTime: TimeInterval?

    /// Creates a synced lyric line.
    public init(timestamp: TimeInterval, text: String, endTime: TimeInterval? = nil) {
        self.timestamp = timestamp
        self.text = text
        self.endTime = endTime
    }
}

/// Lyrics payload returned by ``MediaPlayerIntegrating/fetchLyrics(for:)``.
public enum DropletMediaLyrics: Sendable, Equatable, Hashable {
    /// Raw LRC text (capped at 256 KB by the host and parsed into synced lines).
    case lrc(String)

    /// Pre-parsed time-synced lines (capped at 1,000 lines by the host).
    case synced([DropletMediaLyricLine])

    /// Unsynced plain lyric lines (capped at 1,000 lines by the host).
    case plain([String])
}

// MARK: - Protocol

/// Adopt to integrate a third-party music player with Droppy's built-in Music
/// widget, Floating Liquid Player, Lock Screen Expanded Stage, Lyrics, and
/// iPhone/Android Companion app (DroppyKit 1.31.0).
///
/// Declare your player's bundle identifier(s) and supported features in
/// ``mediaPlayerDescriptor``, and emit state updates through
/// ``mediaPlayerState``. Droppy automatically wires favorite, shuffle, repeat,
/// queue panels, custom transport, lyrics, and Companion sync across every
/// surface without requiring a separate shelf widget.
///
/// Manifest requirements:
/// - Include `"media-read"` in `capabilities` for passive observation, queue
///   display, lyrics, and now-playing feeds.
/// - Include `"media-transport"` in `capabilities` to accept favorite,
///   shuffle, repeat, queue jump/promote, or custom transport commands.
///
/// Built-in players (Apple Music, Spotify, Kaset, Apple TV, and Droppy itself)
/// are reserved and cannot be claimed by droplets. See
/// <doc:MediaPlayerIntegration>.
///
/// - Note: Maturity: Supported. Host support: DroppyKit 1.31.0 and later.
///   A host older than 1.31.0 does not inspect this protocol, so declare
///   `minAPI` `1.31.0`.
@MainActor public protocol MediaPlayerIntegrating: Droplet {
    /// Static description of the player app(s) and capabilities this droplet
    /// provides.
    var mediaPlayerDescriptor: DropletMediaPlayerDescriptor { get }

    /// Stream of state snapshots for the claimed player.
    var mediaPlayerState: AnyPublisher<DropletMediaPlayerState, Never> { get }

    /// Called when one of this droplet's claimed bundle identifiers becomes
    /// Droppy's active now-playing source.
    func mediaSessionDidActivate(bundleIdentifier: String)

    /// Called when Droppy switches away from this droplet's player or playback
    /// clears.
    func mediaSessionDidDeactivate()

    /// Called when the active track metadata changes while this droplet owns
    /// the active media session.
    func trackDidChange(_ track: DropletMediaTrack)

    /// Toggle favorite state for the active track.
    func toggleFavorite()

    /// Set favorite state explicitly (for example, from Companion sync).
    func setFavorite(_ isFavorite: Bool)

    /// Toggle shuffle state in the player.
    func toggleShuffle()

    /// Set shuffle state explicitly.
    func setShuffle(_ isEnabled: Bool)

    /// Cycle repeat mode (`off` -> `all` -> `one` -> `off`, skipping `one`
    /// unless `.repeatOne` is declared).
    func cycleRepeatMode()

    /// Set repeat mode explicitly.
    func setRepeatMode(_ mode: DropletMediaRepeatMode)

    /// Refresh the Playing Next queue snapshot and publish the result via
    /// ``mediaPlayerState``.
    func refreshQueue()

    /// Jump playback to the queued item matching `id`.
    func playQueueItem(id: String)

    /// Move the queued item matching `id` to play next.
    func promoteQueueItemToNext(id: String)

    /// Handle a transport command when `.customTransport` is declared.
    ///
    /// Return `true` if the droplet handled the command, or `false` to let
    /// Droppy fall back to MediaRemote.
    func performMediaTransport(_ command: DropletMediaTransportCommand) -> Bool

    /// Fetch lyrics for `track` when `.lyrics` is declared.
    ///
    /// Droppy enforces a 5-second timeout and falls back to LRCLIB when this
    /// returns `nil` or times out.
    func fetchLyrics(for track: DropletMediaTrack) async -> DropletMediaLyrics?
}

public extension MediaPlayerIntegrating {
    func mediaSessionDidActivate(bundleIdentifier: String) {}
    func mediaSessionDidDeactivate() {}
    func trackDidChange(_ track: DropletMediaTrack) {}
    func toggleFavorite() {}
    func setFavorite(_ isFavorite: Bool) {}
    func toggleShuffle() {}
    func setShuffle(_ isEnabled: Bool) {}
    func cycleRepeatMode() {}
    func setRepeatMode(_ mode: DropletMediaRepeatMode) {}
    func refreshQueue() {}
    func playQueueItem(id: String) {}
    func promoteQueueItemToNext(id: String) {}
    func performMediaTransport(_ command: DropletMediaTransportCommand) -> Bool { false }
    func fetchLyrics(for track: DropletMediaTrack) async -> DropletMediaLyrics? { nil }
}
