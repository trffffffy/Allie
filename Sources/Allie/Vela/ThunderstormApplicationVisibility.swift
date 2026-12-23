import DroppyKit
import Foundation

/// The one copy of Thunderstorm's "this entry is hidden, may we still index it?"
/// rule.
///
/// macOS ships `/Applications/Safari.app` as a symlink into
/// `/System/Cryptexes/App/System/Applications/Safari.app` and stamps that link
/// `UF_HIDDEN`, so any index that drops hidden entries wholesale loses Safari.
/// `ThunderstormSearchIndex` and `ThunderstormSearchService` carved the case out
/// in v13.1 with a copy each; `ThunderstormAppIndex` never got one and kept
/// Safari out of the launcher entirely. Three copies is how that drift happened,
/// so there is now one.
enum ThunderstormApplicationVisibility {
    /// A symlink or alias pointing at an application bundle. This is the exact
    /// carve-out the Spotlight-backed index applies to hidden entries.
    static func isVisibleApplicationLink(url: URL, values: URLResourceValues) -> Bool {
        hasApplicationBundleName(url)
            && (values.isSymbolicLink == true || values.isAliasFile == true)
    }

    /// The same rule widened by the one case the application index also needs:
    /// an entry that is itself an application bundle directory. That index only
    /// ever collects `.app` entries, so admitting a hidden bundle there cannot
    /// pull in non-application noise.
    static func isVisibleApplication(url: URL, values: URLResourceValues) -> Bool {
        guard hasApplicationBundleName(url) else { return false }
        return values.isDirectory == true
            || values.isSymbolicLink == true
            || values.isAliasFile == true
    }

    /// Dot-prefixed bundles stay out on every path. Dev tooling parks copies
    /// such as `/Applications/.Droppy-prod-backup-20260714-151859.app` beside
    /// the real install, and those must never read as launchable applications.
    private static func hasApplicationBundleName(_ url: URL) -> Bool {
        url.pathExtension.caseInsensitiveCompare("app") == .orderedSame
            && url.lastPathComponent.hasPrefix(".") == false
    }
}
