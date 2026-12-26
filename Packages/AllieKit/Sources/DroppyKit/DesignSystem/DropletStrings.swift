//
//  DropletStrings.swift
//  DroppyKit
//
//  The words a droplet hands DroppyKit as a `String`, in Droppy's language.
//

import Foundation
import SwiftUI

/// Looks a droplet's words up in Droppy's own string catalog.
///
/// DroppyKit's rows, pickers, info tips and page links take their titles as a
/// `String`, and SwiftUI draws a `String` verbatim: a droplet's page stayed
/// English on a Mac that reads Droppy in Dutch, even where Droppy's catalog
/// had the very word. Every string DroppyKit draws is looked up first, in the
/// app that runs the droplet (`Bundle.main`, Droppy's catalog inside Droppy),
/// and a string the catalog does not know is drawn as it came.
///
/// There is nothing to opt into and nothing to opt out of. A title that is
/// already translated, a file name or a number is not a key, so it comes back
/// unchanged; the harness has no catalog, so everything comes back unchanged
/// there.
enum DropletStrings {
    /// Longer than any label, so a paragraph of user content is never hashed
    /// on every render only to miss.
    private static let longestKey = 400

    static func localized<S: StringProtocol>(_ text: S) -> String {
        let key = String(text)
        guard !key.isEmpty, key.utf16.count <= longestKey else { return key }
        return Bundle.main.localizedString(forKey: key, value: key, table: nil)
    }
}

extension Text {
    /// Every `Text(someString)` in DroppyKit, through Droppy's catalog
    /// (`DropletStrings`). It has SwiftUI's own signature, so inside this
    /// module it shadows SwiftUI's verbatim initializer; a literal still takes
    /// the `LocalizedStringKey` one, and `Text(verbatim:)` stays verbatim.
    @_disfavoredOverload
    nonisolated init<S: StringProtocol>(_ content: S) {
        self.init(verbatim: DropletStrings.localized(content))
    }
}

// MARK: - A droplet's own String Catalog (1.23.0)

/// Looks a droplet's own words up in its own String Catalog, in Droppy's
/// language (DroppyKit 1.23.0).
///
/// `droppykit build` compiles every `.xcstrings` file in the droplet's
/// `Sources/<Product>/` folder into the bundle. A lookup tries, in order:
///
/// 1. the droplet's catalog, in the language Droppy is drawn in, when the
///    droplet has that language;
/// 2. Droppy's own catalog, which already knows most common words;
/// 3. the droplet's catalog in its development language;
/// 4. the key itself.
///
/// The droplet's bundle is found from the call site, so there is nothing to
/// pass.
enum DropletStringCatalog {
    /// What a lookup returns when a table has no entry for the key: never a
    /// string anyone writes.
    private static let missing = "\u{1F}droppykit.missing\u{1F}"
    private static let lock = NSLock()
    nonisolated(unsafe) private static var bundles: [UInt: Bundle?] = [:]
    nonisolated(unsafe) private static var languageBundles: [String: Bundle?] = [:]

    /// The `.droplet` bundle whose executable holds `dso`, or `nil` outside
    /// one (the harness, Droppy itself).
    static func bundle(containing dso: UnsafeRawPointer) -> Bundle? {
        let key = UInt(bitPattern: dso)
        lock.lock()
        defer { lock.unlock() }
        if let cached = bundles[key] { return cached }
        var info = Dl_info()
        var found: Bundle?
        if dladdr(dso, &info) != 0, let name = info.dli_fname {
            // …/Name.droplet/Contents/MacOS/Name
            var url = URL(fileURLWithPath: String(cString: name)).resolvingSymlinksInPath()
            for _ in 0..<3 { url.deleteLastPathComponent() }
            if url.pathExtension == "droplet" {
                found = Bundle(url: url)
            }
        }
        bundles[key] = found
        return found
    }

    /// The droplet bundle's table for Droppy's language, or `nil` when the
    /// droplet does not have that language.
    private static func languageBundle(for bundle: Bundle) -> Bundle? {
        guard let droppyLanguage = Bundle.main.preferredLocalizations.first else { return nil }
        let cacheKey = bundle.bundlePath + "|" + droppyLanguage
        lock.lock()
        defer { lock.unlock() }
        if let cached = languageBundles[cacheKey] { return cached }
        var found: Bundle?
        if let match = Bundle.preferredLocalizations(from: bundle.localizations, forPreferences: [droppyLanguage]).first,
           languageCode(match) == languageCode(droppyLanguage),
           let path = bundle.path(forResource: match, ofType: "lproj") {
            found = Bundle(path: path)
        }
        languageBundles[cacheKey] = found
        return found
    }

    private static func languageCode(_ identifier: String) -> String {
        Locale(identifier: identifier).language.languageCode?.identifier ?? identifier
    }

    /// The droplet bundle's table in its DEVELOPMENT language
    /// (`CFBundleDevelopmentRegion`, which `droppykit build` writes as
    /// `en`), never one picked from the Mac's language list: a Mac read in
    /// French must not get a droplet's French words where Droppy is drawn in
    /// English.
    private static func developmentBundle(for bundle: Bundle) -> Bundle? {
        let language = bundle.developmentLocalization ?? "en"
        let cacheKey = bundle.bundlePath + "|development|" + language
        lock.lock()
        defer { lock.unlock() }
        if let cached = languageBundles[cacheKey] { return cached }
        var found: Bundle?
        if let path = bundle.path(forResource: language, ofType: "lproj")
            ?? bundle.path(forResource: "Base", ofType: "lproj") {
            found = Bundle(path: path)
        }
        languageBundles[cacheKey] = found
        return found
    }

    static func localized(_ key: String, in dropletBundle: Bundle?) -> String {
        guard !key.isEmpty, key.utf16.count <= 400 else { return key }
        if let dropletBundle, let table = languageBundle(for: dropletBundle) {
            let value = table.localizedString(forKey: key, value: missing, table: nil)
            if value != missing { return value }
        }
        let droppy = Bundle.main.localizedString(forKey: key, value: missing, table: nil)
        if droppy != missing { return droppy }
        if let dropletBundle, let table = developmentBundle(for: dropletBundle) {
            let value = table.localizedString(forKey: key, value: missing, table: nil)
            if value != missing { return value }
        }
        return key
    }
}

public extension String {
    /// A droplet's own word: from its String Catalog in Droppy's language,
    /// else Droppy's catalog, else the droplet's development language, else
    /// the key (DroppyKit 1.23.0).
    ///
    /// ```swift
    /// let title = String(dropletLocalized: "Time zones")
    /// ```
    ///
    /// - Parameters:
    ///   - key: The catalog key.
    ///   - bundle: The bundle to read; `nil` finds your droplet's own from
    ///     the call site.
    ///   - dso: Filled in by the compiler; never pass it.
    ///
    /// Available from DroppyKit 1.23.0.
    init(dropletLocalized key: String, bundle: Bundle? = nil, dso: UnsafeRawPointer = #dsohandle) {
        self = DropletStringCatalog.localized(key, in: bundle ?? DropletStringCatalog.bundle(containing: dso))
    }
}

/// A `Text` with a droplet's own word, looked up the way
/// `String(dropletLocalized:)` does (DroppyKit 1.23.0).
///
/// ```swift
/// DropletText("Time zones")
///     .droppyWidgetText(.title)
/// ```
///
/// Available from DroppyKit 1.23.0.
public struct DropletText: View {
    private let text: String

    /// Creates the text.
    /// - Parameters:
    ///   - key: The catalog key.
    ///   - bundle: The bundle to read; `nil` finds your droplet's own.
    ///   - dso: Filled in by the compiler; never pass it.
    public init(_ key: String, bundle: Bundle? = nil, dso: UnsafeRawPointer = #dsohandle) {
        self.text = String(dropletLocalized: key, bundle: bundle, dso: dso)
    }

    public var body: some View {
        Text(verbatim: text)
    }
}
