//
//  DropletManifest.swift
//  DroppyKit
//
//  `droplet.json` - the one file that describes a droplet to everything that
//  is not the droplet itself.
//
//  The same document is read by four different things, which is why it is a
//  Codable type here rather than four hand-written parsers:
//
//  - `Scripts/build-droplet.sh` turns it into the bundle's Info.plist.
//  - `Scripts/validate-droplet.sh` refuses a droplet that does not satisfy it.
//  - Droppy's Store reads it to draw the droplet's row.
//  - getdroppy.app/droplets reads it to draw the droplet's card.
//
//  Keep it the source of truth. A field that only exists in one of those four
//  places is a field that will drift.
//

import Foundation

// MARK: - Creator

/// Who made a droplet.
///
/// Every droplet carries one, and every surface that lists droplets shows it:
/// the Store's rows, the droplet's detail page, and the cards on
/// getdroppy.app/droplets. A user should never have to guess whether something
/// came from Droppy or from the community.
public struct DropletCreator: Codable, Hashable, Sendable {
    /// Which shelf of the Store this droplet sits on.
    public enum Kind: String, Codable, Sendable, CaseIterable {
        /// Published by Droppy itself.
        case droppy
        /// Published by a third-party developer.
        case community
    }

    /// Display name of the person or company, as it should appear in the
    /// Store. Sentence case, no marketing suffixes.
    public let name: String

    /// Whether this is a first-party or community droplet. Community
    /// submissions are always published as `.community`; the review tool
    /// refuses a submission that claims `.droppy`.
    public let kind: Kind

    /// A page the user can visit to learn who you are. Optional, but shown as
    /// a link on the detail page when present.
    public let url: URL?

    /// Filename of the creator's avatar, relative to the droplet's `Assets/`
    /// directory. **Required.**
    ///
    /// A square PNG, at least 256×256, with no built-in rounding: every
    /// surface clips it to a circle itself, so a pre-rounded image ends up
    /// rounded twice and the corners go muddy. Transparency is allowed.
    ///
    /// This is the small round mark beside the droplet's name in the Store, so
    /// it has to read at 20 points. A wordmark will not; a monogram, a face, or
    /// a symbol will.
    public let avatar: String

    /// The maker's GitLab username, without the `@`. (DroppyKit 1.11.0)
    ///
    /// Required by the Droplet Store repository
    /// (gitlab.com/droppyformac1/droplets): it generates `CODEOWNERS` from
    /// this field, which is what gets the maker asked before someone else's
    /// change to their droplet merges. Optional in the manifest itself, so a
    /// droplet built elsewhere still decodes.
    public let gitlab: String?

    public init(name: String, kind: Kind, url: URL? = nil, avatar: String) {
        self.name = name
        self.kind = kind
        self.url = url
        self.avatar = avatar
        self.gitlab = nil
    }

    /// Creates a creator with a GitLab username. (DroppyKit 1.11.0)
    public init(name: String, kind: Kind, url: URL? = nil, avatar: String, gitlab: String?) {
        self.name = name
        self.kind = kind
        self.url = url
        self.avatar = avatar
        self.gitlab = gitlab
    }

    private enum CodingKeys: String, CodingKey {
        case name, kind, url, avatar, gitlab
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        name = try container.decode(String.self, forKey: .name)
        kind = try container.decode(Kind.self, forKey: .kind)
        url = try container.decodeIfPresent(URL.self, forKey: .url)
        avatar = try container.decode(String.self, forKey: .avatar)
        gitlab = try container.decodeIfPresent(String.self, forKey: .gitlab)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(name, forKey: .name)
        try container.encode(kind, forKey: .kind)
        try container.encodeIfPresent(url, forKey: .url)
        try container.encode(avatar, forKey: .avatar)
        try container.encodeIfPresent(gitlab, forKey: .gitlab)
    }
}

// MARK: - Source

/// Where a droplet's source lives.
///
/// Community droplets must be open source: the review that gets a droplet into
/// the Store is a review of readable code, and a droplet runs in-process with
/// all of Droppy's permissions. A submission without a public repository is
/// refused at intake, not at review.
public struct DropletSource: Codable, Hashable, Sendable {
    /// Public repository URL. Must be reachable without credentials.
    public let repository: URL

    /// Legacy. Leave it out.
    ///
    /// A manifest cannot name the commit that contains it: writing the SHA in
    /// changes the tree, which changes the SHA. Whatever a droplet put here
    /// was therefore a value that accepted any string, was never read by
    /// anything that mattered, and could not be right by construction. The
    /// commit comes from the submission, and review, build and publish pin
    /// that one.
    ///
    /// Kept as a property, and empty when the manifest omits it, so a droplet
    /// that reads it still compiles.
    public let commit: String

    /// SPDX identifier of the droplet's own licence, for example `"MIT"`.
    /// This covers your code, not the SDK.
    public let license: String

    /// Creates a source. The commit is not part of it; see ``commit``.
    public init(repository: URL, license: String) {
        self.repository = repository
        self.commit = ""
        self.license = license
    }

    /// The 1.0 initializer, kept for droplets already built against it.
    public init(repository: URL, commit: String, license: String) {
        self.repository = repository
        self.commit = commit
        self.license = license
    }

    private enum CodingKeys: String, CodingKey {
        case repository
        case commit
        case license
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        repository = try container.decode(URL.self, forKey: .repository)
        license = try container.decode(String.self, forKey: .license)
        // Absent is the expected shape now, and an old manifest that still
        // carries one decodes without complaint.
        commit = try container.decodeIfPresent(String.self, forKey: .commit) ?? ""
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(repository, forKey: .repository)
        try container.encode(license, forKey: .license)
        if !commit.isEmpty {
            try container.encode(commit, forKey: .commit)
        }
    }
}

// MARK: - Surfaces

/// A surface a droplet says it provides.
///
/// Declared so the Store can describe a droplet before installing it, and so
/// `Scripts/validate-droplet.sh` can check that the runtime object actually
/// conforms to the matching capability protocol. A droplet that claims
/// `.shelfWidget` without conforming to ``ShelfWidgetProviding`` fails
/// validation rather than shipping a surface that never appears.
public enum DropletSurface: String, Codable, Sendable, CaseIterable {
    /// A widget on the expanded shelf, in solo and paired layouts.
    /// Requires ``ShelfWidgetProviding``.
    case shelfWidget = "shelf-widget"

    /// A live activity, including its compact mini-HUD presentation.
    /// Requires ``LiveActivityProviding``.
    case liveActivity = "live-activity"

    /// An expanded takeover surface on the notch.
    /// Requires ``ExpandedSurfaceProviding``.
    case expandedSurface = "expanded-surface"

    /// A settings pane inside the droplet's Store detail page.
    /// Requires ``SettingsPaneProviding``.
    case settingsPane = "settings-pane"

    /// A transient HUD. Requires ``HUDPresenting``.
    case hud

    /// A row on Droppy's lock screen. Requires ``LockScreenStatusProviding``.
    case lockScreenStatus = "lock-screen-status"

    /// A menu bar extra, shown as a tile in Droppy's Command Center.
    /// Requires ``MenuBarExtraProviding``.
    case menuBarExtra = "menu-bar-extra"
}

// MARK: - Category

/// The shelf of the Store a droplet sits on.
///
/// A closed set, and it is closed because it is not a label: it is the Store
/// section the droplet appears under. `category` was a free `String`
/// documented as "for example Productivity or Media", so a droplet could
/// declare anything, pass validation, and then be filed under Productivity by
/// a host that recognises three values - the author's choice disappearing
/// without an error anywhere along the way.
///
/// **Adding a case means adding a Store section in Droppy.** A value the Store
/// cannot show is a value that silently becomes Productivity again, which is
/// the bug this type exists to close.
public enum DropletCategory: String, Codable, Sendable, CaseIterable {
    /// Getting work done: calendars, notes, timers, launchers, meetings.
    case productivity
    /// Music, video and playback.
    case media
    /// On-device models, transcription, generation, recognition.
    case ai
    /// The screen and the camera: capture, recognition of what is on it.
    /// Since 1.12.0.
    case capture
    /// Documents and transfers: converting, compressing, sharing files.
    /// Since 1.12.0.
    case files
    /// The Mac itself: windows, the menu bar, input, notifications, stats.
    /// Since 1.12.0.
    case system

    /// The value the Store catalog's `category` field carries for this
    /// category. That field is what every Droppy before 15.3 reads, and it
    /// knows only the first three; the catalog's `section` carries the
    /// category itself. Since 1.12.0.
    public var catalogCategory: DropletCategory {
        switch self {
        case .productivity, .files, .system: return .productivity
        case .media, .capture: return .media
        case .ai: return .ai
        }
    }

    /// The category a manifest's raw string means, or `nil` when it names
    /// none of them.
    ///
    /// Case-insensitive, because a manifest writes it the way it reads in the
    /// Store ("Productivity") and the Store matches it lowercased.
    public static func resolve(_ rawCategory: String) -> DropletCategory? {
        DropletCategory(rawValue: rawCategory.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }

    /// The values a manifest may carry, for an error message that tells the
    /// author what to write instead.
    public static var allowedValues: String {
        allCases.map(\.rawValue).joined(separator: ", ")
    }
}

// MARK: - Kit requirement

/// Which DroppyKit a droplet was built against.
public struct DropletKitRequirement: Codable, Hashable, Sendable {
    /// Binary interface generation. Written by `build-droplet.sh` from
    /// ``DroppyKit/DroppyKitBuild/abi``; never set it by hand.
    public let abi: Int

    /// Oldest DroppyKit API version this droplet needs. A host older than this
    /// refuses the bundle before executing any of its code.
    public let minAPI: SemanticVersion

    public init(abi: Int, minAPI: SemanticVersion) {
        self.abi = abi
        self.minAPI = minAPI
    }
}

// MARK: - Manifest

/// The contents of a droplet's `droplet.json`.
///
/// ```json
/// {
///   "id": "worldclock",
///   "name": "World Clock",
///   "version": "1.0.0",
///   "summary": "Every timezone you care about, on the shelf",
///   "category": "Productivity",
///   "kit": { "abi": 1, "minAPI": "1.0.0" },
///   "minAppVersion": "15.3.0",
///   "capabilities": ["shelf-read"],
///   "surfaces": ["shelf-widget", "settings-pane"],
///   "icon": "WorldClock.icon",
///   "creator": {
///     "name": "Jane Doe",
///     "kind": "community",
///     "url": "https://jane.example",
///     "avatar": "Creator.png"
///   },
///   "source": {
///     "repository": "https://github.com/jane/worldclock-droplet",
///     "commit": "9f1c2ab5c0e4d3f6a7b8c9d0e1f2a3b4c5d6e7f8",
///     "license": "MIT"
///   }
/// }
/// ```
public struct DropletManifest: Codable, Hashable, Sendable {
    /// Stable identifier. Must match ``Droplet/id`` and the bundle's
    /// `DroppyDropletID`. Lowercase for public submissions.
    public let id: DropletID

    /// Display name, sentence case.
    public let name: String

    /// Droplet version, `major.minor.patch`. Numeric-dotted only: a
    /// pre-release tag cannot be published, because the fleet's catalog decode
    /// is strict and would refuse the whole catalog.
    public let version: SemanticVersion

    /// One line, shown under the name in the Store. Aim for under 60
    /// characters so it does not truncate at the Store's row width.
    public let summary: String

    /// The long description on the detail page. Markdown is not rendered; keep
    /// it plain paragraphs separated by blank lines.
    public let description: String?

    /// The Store section this droplet appears under: one of
    /// ``DropletCategory``'s values, matched case-insensitively, so
    /// `"Productivity"` and `"productivity"` are the same shelf.
    ///
    /// Kept as a `String` rather than the enum so a manifest written against a
    /// later SDK still decodes here; ``validate(submission:)`` is what refuses
    /// a value no Store section can show.
    public let category: String

    /// Which DroppyKit this was built against.
    public let kit: DropletKitRequirement

    /// Oldest Droppy this droplet runs in, for example `"15.3.0"`.
    public let minAppVersion: String

    /// Oldest macOS this droplet runs on, for example `"26.0"`, when it needs
    /// more than Droppy does. The Store does not offer it to an older Mac and
    /// Droppy does not load it there. Omit it to run wherever Droppy runs.
    /// Since 1.12.0.
    public let minMacOS: String?

    /// Capabilities the droplet needs. The user sees these before installing,
    /// so ask for what you use and nothing else - a long list is the single
    /// biggest reason a submission is sent back.
    public let capabilities: [DropletPermission]

    /// Surfaces this droplet provides.
    public let surfaces: [DropletSurface]

    /// Filename of the Icon Composer document, relative to the droplet's root.
    /// **Required**, and it must be a real `.icon` document rather than a
    /// PNG - see ``DropletIcon``.
    public let icon: String

    /// Who made it.
    public let creator: DropletCreator

    /// Where the source lives. Required for community droplets; omitted for
    /// first-party ones, whose source is not public.
    public let source: DropletSource?

    /// Screenshot filenames, relative to `Assets/`. The first is the one the
    /// Store shows on the droplet's card.
    public let screenshots: [String]

    /// Search keywords beyond the name and summary.
    public let keywords: [String]

    /// Why the droplet needs a capability, in one short sentence of its own,
    /// keyed by the capability's raw string:
    ///
    /// ```json
    /// "capabilityReasons": {
    ///   "screen-capture": "Supplies the pixels under the lens; nothing is recorded or saved."
    /// }
    /// ```
    ///
    /// Droppy shows it as that capability's explanation on the droplet's page:
    /// in the "What it can do" row, which also carries the permission's live
    /// state and its Grant button, and in the row above your settings while
    /// that permission is missing. A capability without a reason gets
    /// Droppy's own explanation; a reason for a capability the manifest does
    /// not declare is ignored. This is where a droplet explains a permission:
    /// never in a permissions section of its own pane, which Droppy already
    /// draws.
    ///
    /// Optional, `nil` when the manifest has none. A manifest field, not a
    /// symbol: a Droppy that predates it ignores it, so it needs no `minAPI`.
    public let capabilityReasons: [String: String]?

    /// The droplet's own reason for `capability`, trimmed; `nil` when it
    /// gives none (``capabilityReasons``).
    public func reason(for capability: DropletPermission) -> String? {
        guard let text = capabilityReasons?[capability.rawValue]?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty else { return nil }
        return text
    }

    public init(
        id: DropletID,
        name: String,
        version: SemanticVersion,
        summary: String,
        description: String? = nil,
        category: String,
        kit: DropletKitRequirement,
        minAppVersion: String,
        capabilities: [DropletPermission] = [],
        surfaces: [DropletSurface],
        icon: String,
        creator: DropletCreator,
        source: DropletSource? = nil,
        screenshots: [String] = [],
        keywords: [String] = []
    ) {
        self.id = id
        self.name = name
        self.version = version
        self.summary = summary
        self.description = description
        self.category = category
        self.kit = kit
        self.minAppVersion = minAppVersion
        self.capabilities = capabilities
        self.surfaces = surfaces
        self.icon = icon
        self.creator = creator
        self.source = source
        self.screenshots = screenshots
        self.keywords = keywords
        self.minMacOS = nil
        self.capabilityReasons = nil
    }

    /// Creates a manifest that names a minimum macOS. A second initializer
    /// rather than a defaulted parameter, so the 1.0 initializer keeps its
    /// symbol.
    public init(
        id: DropletID,
        name: String,
        version: SemanticVersion,
        summary: String,
        description: String? = nil,
        category: String,
        kit: DropletKitRequirement,
        minAppVersion: String,
        minMacOS: String?,
        capabilities: [DropletPermission] = [],
        surfaces: [DropletSurface],
        icon: String,
        creator: DropletCreator,
        source: DropletSource? = nil,
        screenshots: [String] = [],
        keywords: [String] = []
    ) {
        self.init(
            id: id, name: name, version: version, summary: summary, description: description,
            category: category, kit: kit, minAppVersion: minAppVersion, capabilities: capabilities,
            surfaces: surfaces, icon: icon, creator: creator, source: source,
            screenshots: screenshots, keywords: keywords, minMacOSValue: minMacOS)
    }

    private init(
        id: DropletID, name: String, version: SemanticVersion, summary: String,
        description: String?, category: String, kit: DropletKitRequirement, minAppVersion: String,
        capabilities: [DropletPermission], surfaces: [DropletSurface], icon: String,
        creator: DropletCreator, source: DropletSource?, screenshots: [String], keywords: [String],
        minMacOSValue: String?
    ) {
        self.id = id
        self.name = name
        self.version = version
        self.summary = summary
        self.description = description
        self.category = category
        self.kit = kit
        self.minAppVersion = minAppVersion
        self.capabilities = capabilities
        self.surfaces = surfaces
        self.icon = icon
        self.creator = creator
        self.source = source
        self.screenshots = screenshots
        self.keywords = keywords
        self.minMacOS = minMacOSValue
        self.capabilityReasons = nil
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, version, summary, description, category, kit
        case minAppVersion, minMacOS, capabilities, surfaces, icon, creator, source
        case screenshots, keywords
        case capabilityReasons
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(DropletID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        let rawVersion = try container.decode(String.self, forKey: .version)
        guard Self.isReleaseVersion(rawVersion),
              let parsedVersion = SemanticVersion(string: rawVersion) else {
            throw DecodingError.dataCorrupted(.init(
                codingPath: decoder.codingPath,
                debugDescription: "version must be major.minor.patch, numeric only."
            ))
        }
        version = parsedVersion
        summary = try container.decode(String.self, forKey: .summary)
        description = try container.decodeIfPresent(String.self, forKey: .description)
        category = try container.decode(String.self, forKey: .category)
        kit = try container.decode(DropletKitRequirement.self, forKey: .kit)
        minAppVersion = try container.decode(String.self, forKey: .minAppVersion)
        minMacOS = try container.decodeIfPresent(String.self, forKey: .minMacOS)
        capabilities = try container.decodeIfPresent([DropletPermission].self, forKey: .capabilities) ?? []
        surfaces = try container.decode([DropletSurface].self, forKey: .surfaces)
        icon = try container.decode(String.self, forKey: .icon)
        creator = try container.decode(DropletCreator.self, forKey: .creator)
        source = try container.decodeIfPresent(DropletSource.self, forKey: .source)
        screenshots = try container.decodeIfPresent([String].self, forKey: .screenshots) ?? []
        keywords = try container.decodeIfPresent([String].self, forKey: .keywords) ?? []
        capabilityReasons = try container.decodeIfPresent([String: String].self, forKey: .capabilityReasons)
    }
}

// MARK: - Validation

/// Why a `droplet.json` was refused.
public enum DropletManifestError: Error, Equatable, Sendable, LocalizedError {
    /// The id does not satisfy ``DropletID/isValid(_:)``.
    case invalidID(String)
    /// A public submission used uppercase in its id.
    case idMustBeLowercase(String)
    /// A required field was empty.
    case emptyField(String)
    /// `summary` is longer than the Store row can show.
    case summaryTooLong(count: Int, limit: Int)
    /// `icon` does not name an Icon Composer document.
    case iconNotIconComposer(String)
    /// `creator.avatar` is missing or is not a PNG.
    case invalidCreatorAvatar(String)
    /// A community droplet did not declare a public repository.
    case communityDropletNeedsSource
    /// A community droplet named a repository outside the supported public
    /// GitHub/GitLab update path.
    case invalidSourceRepository(String)
    /// A submission claimed first-party authorship.
    case communitySubmissionClaimedFirstParty
    /// A capability string is not one DroppyKit knows.
    case unknownCapability(String)
    /// `category` names no Store section. See ``DropletCategory``.
    case unknownCategory(String)
    /// `minAppVersion` is not a numeric dotted version.
    case invalidMinAppVersion(String)
    /// `minMacOS` is not a numeric dotted version.
    case invalidMinMacOS(String)
    /// `surfaces` was empty; a droplet that draws nothing cannot ship.
    case noSurfaces

    public var errorDescription: String? {
        switch self {
        case .invalidID(let value):
            return "\"\(value)\" is not a valid droplet id: 3 to 40 characters, letters, digits and hyphens, starting with a letter."
        case .idMustBeLowercase(let value):
            return "Droplet id \"\(value)\" must be lowercase for a public submission."
        case .emptyField(let field):
            return "\(field) must not be empty."
        case .summaryTooLong(let count, let limit):
            return "summary is \(count) characters; the Store row shows \(limit)."
        case .iconNotIconComposer(let value):
            return "icon must be an Icon Composer document ending in .icon, not \"\(value)\"."
        case .invalidCreatorAvatar(let value):
            return "creator.avatar must be a square PNG in Assets/, not \"\(value)\"."
        case .communityDropletNeedsSource:
            return "A community droplet must declare source.repository and source.license."
        case .invalidSourceRepository(let value):
            return "source.repository \"\(value)\" must be a public GitHub or GitLab HTTPS repository URL."
        case .communitySubmissionClaimedFirstParty:
            return "creator.kind must be \"community\" for a submitted droplet."
        case .unknownCapability(let value):
            return "\"\(value)\" is not a DroppyKit capability."
        case .unknownCategory(let value):
            return "\"\(value)\" is not a Store category. Use one of: \(DropletCategory.allowedValues)."
        case .invalidMinAppVersion(let value):
            return "minAppVersion \"\(value)\" must be numeric and dotted, like 15.3.0."
        case .invalidMinMacOS(let value):
            return "minMacOS \"\(value)\" must be numeric and dotted, like 26.0."
        case .noSurfaces:
            return "surfaces must list at least one surface the droplet provides."
        }
    }
}

public extension DropletManifest {
    /// The longest summary the Store's row renders without truncating.
    static let summaryCharacterLimit = 60

    /// Whether a version string is components of digits separated by dots, and
    /// nothing else.
    ///
    /// The rule everywhere: `DropletHostDescriptor.numericVersionCompare`
    /// reads each component as an integer and an unparseable one as zero, so
    /// anything that is not this compares as something other than what it
    /// reads as.
    static func isNumericDotted(_ version: String) -> Bool {
        let components = version.split(separator: ".", omittingEmptySubsequences: false)
        guard !components.isEmpty else { return false }
        return components.allSatisfy { component in
            component.count <= 9
                && !component.isEmpty
                && component.allSatisfy(\.isNumber)
                && component.allSatisfy(\.isASCII)
        }
    }

    /// Whether a release artifact has the exact three-component version the
    /// Store and repository updater publish.
    static func isReleaseVersion(_ version: String) -> Bool {
        version.split(separator: ".", omittingEmptySubsequences: false).count == 3
            && isNumericDotted(version)
    }

    /// Whether a repository URL can be reviewed and updated without asking a
    /// developer's machine for credentials. The intake service and the
    /// repository updater support public GitHub and GitLab repositories only.
    private static func isSupportedSourceRepository(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              url.user == nil,
              url.password == nil,
              url.port == nil,
              url.query == nil,
              url.fragment == nil,
              let rawHost = url.host else { return false }
        let host = rawHost.lowercased()
        guard host == "github.com" || host == "gitlab.com" else { return false }

        var path = url.path
        while path.hasSuffix("/") { path.removeLast() }
        if path.lowercased().hasSuffix(".git") {
            path.removeLast(4)
        }
        let parts = path.split(separator: "/", omittingEmptySubsequences: true)
        guard !path.contains("//"), parts.count >= 2, (host == "gitlab.com" || parts.count == 2) else { return false }
        return parts.allSatisfy { part in
            !part.isEmpty && part.allSatisfy { character in
                character.isASCII && (character.isLetter || character.isNumber || character == "." || character == "-" || character == "_")
            }
        }
    }

    /// Checks everything that can be checked from the manifest alone.
    ///
    /// Pass `submission: true` for a community submission, which adds the
    /// rules that only apply to third-party droplets: a lowercase id, a
    /// declared public repository, and `creator.kind == .community`.
    ///
    /// This is the same check `Scripts/validate-droplet.sh` runs, so a droplet
    /// that validates locally validates at intake.
    func validate(submission: Bool = false) throws {
        guard id.isValid else { throw DropletManifestError.invalidID(id.rawValue) }
        if submission, id.rawValue != id.rawValue.lowercased() {
            throw DropletManifestError.idMustBeLowercase(id.rawValue)
        }

        for (label, value) in [("name", name), ("summary", summary), ("category", category), ("minAppVersion", minAppVersion), ("creator.name", creator.name)]
        where value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            throw DropletManifestError.emptyField(label)
        }

        guard summary.count <= Self.summaryCharacterLimit else {
            throw DropletManifestError.summaryTooLong(count: summary.count, limit: Self.summaryCharacterLimit)
        }

        // The category has to name a Store section. Left open, a droplet
        // declaring anything at all passed here and was then filed under
        // Productivity by the host, so the author's choice vanished with no
        // error on any surface. See ``DropletCategory``.
        guard DropletCategory.resolve(category) != nil else {
            throw DropletManifestError.unknownCategory(category)
        }

        // Numeric and dotted, because every version comparison in the system
        // is component-wise integers. A tagged minAppVersion compares as its
        // numeric prefix, so "15.3.0-beta" would claim to run on 15.3.0.
        guard Self.isNumericDotted(minAppVersion) else {
            throw DropletManifestError.invalidMinAppVersion(minAppVersion)
        }
        if let minMacOS, !Self.isNumericDotted(minMacOS) {
            throw DropletManifestError.invalidMinMacOS(minMacOS)
        }

        guard icon.hasSuffix(".icon") else {
            throw DropletManifestError.iconNotIconComposer(icon)
        }

        guard creator.avatar.lowercased().hasSuffix(".png"),
              !creator.avatar.contains("/"),
              !creator.avatar.contains("\\"),
              !creator.avatar.contains("..") else {
            throw DropletManifestError.invalidCreatorAvatar(creator.avatar)
        }

        guard !surfaces.isEmpty else { throw DropletManifestError.noSurfaces }

        for capability in capabilities where !capability.isKnown {
            throw DropletManifestError.unknownCapability(capability.rawValue)
        }

        if let source {
            guard Self.isSupportedSourceRepository(source.repository) else {
                throw DropletManifestError.invalidSourceRepository(source.repository.absoluteString)
            }
            guard !source.license.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                throw DropletManifestError.communityDropletNeedsSource
            }
        } else if submission {
            throw DropletManifestError.communityDropletNeedsSource
        }

        if submission {
            guard creator.kind == .community else {
                throw DropletManifestError.communitySubmissionClaimedFirstParty
            }
        }
    }
}
