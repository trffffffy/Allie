//
//  DroppyNowPlayingPlayer.swift
//  DroppyKit
//
//  Droppy's own floating player, drawn by the host, for a droplet that
//  shows what is playing.
//

import SwiftUI

/// Droppy's floating player, the real one: the same view, glass, artwork,
/// controls and lyrics button the floating player and the lock screen draw,
/// showing whatever is playing on the Mac. A droplet that would otherwise
/// draw a now-playing card of its own puts this in its place, so the user
/// sees one player everywhere instead of a look-alike. Since 1.21.0.
///
/// Give it the size and corner radius of the cards around it and the host
/// lays the player out at that size, never scaled: its artwork grows with
/// the extra height and every row follows, so text and controls stay crisp.
/// ``minimumSize`` is the smallest it lays itself out at, a little narrower
/// than its own ``size``; a smaller slot gets the minimum, which you scale
/// yourself. Its output button swaps the card for Droppy's output list in
/// place, and back once one is picked.
///
/// ```swift
/// if let minimum = DroppyNowPlayingPlayer.minimumSize {
///     DroppyNowPlayingPlayer(size: cardSize, cornerRadius: cardRadius)
///         .frame(width: max(cardSize.width, minimum.width),
///                height: max(cardSize.height, minimum.height))
/// } else {
///     MyOwnNowPlayingCard()
/// }
/// ```
///
/// ``size`` and ``minimumSize`` are `nil` wherever the host draws no player:
/// the harness, a preview, a Droppy too old to have one. Fall back to your
/// own view then; the player itself draws nothing there.
///
/// A droplet that must keep loading on hosts before 1.21.0 can still use it:
/// import DroppyKit with `@_weakLinked`, keep `kit.minAPI` at its old value,
/// and check `#_hasSymbol(DroppyNowPlayingPlayer.self)` before touching it.
/// `droppykit validate` counts a weakly imported symbol as optional and
/// names it (`Scripts/api-optional.txt`). Check it at `minAPI` 1.21.0 too:
/// the Droppy betas 16.1.2-beta.1 through 16.1.2-beta.4 report 1.21.0 and
/// predate the player.
public struct DroppyNowPlayingPlayer: View {
    private let proposedSize: CGSize?
    private let cornerRadius: CGFloat?

    /// The player at its own size and corner radius.
    public init() {
        proposedSize = nil
        cornerRadius = nil
    }

    /// The player laid out at `size` (never smaller than ``minimumSize``)
    /// with `cornerRadius`, or its own radius when `nil`.
    public init(size: CGSize, cornerRadius: CGFloat? = nil) {
        proposedSize = size
        self.cornerRadius = cornerRadius
    }

    /// The player's own size in points, what ``init()`` draws, or `nil`
    /// where the host draws none.
    @MainActor public static var size: CGSize? {
        DroppyKitSurfaceBridge.nowPlayingPlayer?.size
    }

    /// The smallest size in points the player lays itself out at, or `nil`
    /// where the host draws none.
    @MainActor public static var minimumSize: CGSize? {
        DroppyKitSurfaceBridge.nowPlayingPlayer?.minimumSize
    }

    public var body: some View {
        if let player = DroppyKitSurfaceBridge.nowPlayingPlayer {
            player.makeView(DroppyNowPlayingPlayerLayout(size: proposedSize, cornerRadius: cornerRadius))
        }
    }
}

/// What a droplet asked ``DroppyNowPlayingPlayer`` for: hosts read it.
public struct DroppyNowPlayingPlayerLayout: Equatable, Sendable {
    /// The size to lay the player out at, or `nil` for its own.
    public let size: CGSize?
    /// The corner radius, or `nil` for its own.
    public let cornerRadius: CGFloat?

    public init(size: CGSize?, cornerRadius: CGFloat?) {
        self.size = size
        self.cornerRadius = cornerRadius
    }
}

/// What the host hands ``DroppyNowPlayingPlayer``.
public struct DroppyNowPlayingPlayerProvider {
    /// The player's own size in points.
    public let size: CGSize
    /// The smallest size in points it lays itself out at.
    public let minimumSize: CGSize
    /// A fresh player view, laid out as the droplet asked.
    public let makeView: @MainActor (DroppyNowPlayingPlayerLayout) -> AnyView

    public init(
        size: CGSize,
        minimumSize: CGSize,
        makeView: @escaping @MainActor (DroppyNowPlayingPlayerLayout) -> AnyView
    ) {
        self.size = size
        self.minimumSize = minimumSize
        self.makeView = makeView
    }
}

public extension DroppyKitSurfaceBridge {
    /// The host's floating player. `nil` outside Droppy.
    @MainActor private(set) static var nowPlayingPlayer: DroppyNowPlayingPlayerProvider?

    /// Installs the host's floating player. **Host processes only**, once,
    /// at launch, before any droplet is loaded (DroppyKit 1.21.0).
    ///
    /// - Returns: `true` when this call installed it, `false` when one was
    ///   already installed and nothing changed.
    @MainActor
    @discardableResult
    static func installNowPlayingPlayer(_ provider: DroppyNowPlayingPlayerProvider) -> Bool {
        guard nowPlayingPlayer == nil else { return false }
        nowPlayingPlayer = provider
        return true
    }
}
