//
//  URLHandling.swift
//  DroppyKit
//
//  A URL addressed to a droplet: `droppy://droplet/<id>/<path>?<query>`.
//

import Foundation

/// A URL Droppy received on a droplet's behalf.
///
/// Droppy owns the `droppy://` scheme. Any app, script or web page can open
/// `droppy://droplet/<id>/<path>?<query>`, and Droppy hands it to the
/// running droplet with that id, as one of these. The id is matched
/// case-insensitively and the droplet has to be installed and switched on;
/// anything else is dropped without a trace, because the scheme is
/// reachable by everything on the Mac.
///
/// This is how a droplet that drives another app gets an answer back: it
/// asks with the other app's own scheme and names one of these URLs as the
/// callback (`thaw://get?key=all&callback=droppy://droplet/thaw/settings`),
/// and the reply arrives here. Treat the payload as untrusted input: check a
/// request id you generated, bound the size, and never run anything a URL
/// tells you to.
public struct DropletURLRequest: Sendable, Equatable {
    /// The URL exactly as it was opened.
    public let url: URL

    /// The droplet id the URL named, as written.
    public let dropletID: String

    /// The path after the id, without a leading slash: `settings` for
    /// `droppy://droplet/thaw/settings`, empty when there is none.
    public let path: String

    /// The query, decoded, first value per name. Names are case-sensitive.
    public let query: [String: String]

    /// Creates a request. Hosts and the harness build these; a droplet only
    /// reads them.
    public init(url: URL, dropletID: String, path: String, query: [String: String]) {
        self.url = url
        self.dropletID = dropletID
        self.path = path
        self.query = query
    }

    /// Parses a `droppy://droplet/<id>/<path>?<query>` URL (or the
    /// Playground's `droppy-playground://` equivalent), or returns `nil`
    /// when the URL is not addressed to a droplet at all.
    ///
    /// Percent-encoding in the path and the query is decoded; a query item
    /// repeated keeps its first value. Nothing here validates the id against
    /// an installed droplet; that is the host's decision.
    public init?(parsing url: URL) {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              ["droppy", "droppy-playground"].contains(components.scheme?.lowercased() ?? ""),
              components.host?.lowercased() == "droplet" else { return nil }
        let parts = components.path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard let first = parts.first, DropletID.isValid(first) else { return nil }
        var query: [String: String] = [:]
        for item in components.queryItems ?? [] where query[item.name] == nil {
            query[item.name] = item.value ?? ""
        }
        self.init(
            url: url,
            dropletID: first,
            path: parts.dropFirst().joined(separator: "/"),
            query: query
        )
    }
}

/// Adopt to receive URLs opened at `droppy://droplet/<your-id>/…`.
///
/// Called on the main actor, once per URL, only while the droplet is
/// active. A droplet that does not conform never hears about them.
///
/// - Note: Maturity: Supported. The host consumer arrived in Droppy 15.3
///   with DroppyKit 1.11.0; declare `minAPI` 1.11.0 when you adopt it.
@MainActor public protocol DropletURLHandling: Droplet {
    /// Handles one URL addressed to this droplet.
    func handle(_ request: DropletURLRequest)
}
