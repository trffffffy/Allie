import DroppyKit
//
//  ThunderstormSearchSourcesSettingsSection.swift
//  Droppy
//
//  Thunderstorm droplet settings: pick and mix what a search returns.
//

import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Thunderstorm's Search results page: the kinds of result, the Mac's
/// commands one by one, the droplets that feed the launcher, what the empty
/// launcher lists, the application folders and the learned ranking
/// (`ThunderstormSearchSourcesEntrySections.swift`). The System Settings
/// pages are a page of their own, `ThunderstormSystemSettingsPagesSection`,
/// sixty rows long; what file results leave out sits with the searched
/// folders on the File search page (`ThunderstormFileSearchSettingsPage`).
/// Each row wears the icon its subject wears elsewhere on the Mac: the
/// Applications folder, the Calculator app, a droplet's own icon.
///
/// Only ever a category page (`ThunderstormSettingsPages`), which is always a
/// native Form: the body is a `Group` of Form sections, the page's title
/// names it, and each list sits open under its explanation.
struct ThunderstormSearchSourcesSettingsSection: View {
    @ObservedObject private var sources = ThunderstormSearchSources.shared
    @State private var dropletKeys: [String] = []
    /// Droplet icons that ship as a file rather than an asset, loaded off the
    /// first frame (see `loadDropletIcons`).
    @State private var loadedDropletIcons: [String: NSImage] = [:]
    /// The Settings window's scheme: catalog icons take their tile from it.
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Group {
            resultsSection
            ThunderstormSystemCommandsSection()
            if !dropletKeys.isEmpty {
                dropletsSection
            }
            ThunderstormIdleListSection()
            ThunderstormAppFoldersSection()
            ThunderstormLearnedRankingSection()
        }
    }

    // MARK: - Kinds of result

    /// The lifecycle hooks ride this section's header: it is the one view
    /// here that always exists and is one view, so each hook runs once (a
    /// hook on the group would reach every section).
    private var resultsSection: some View {
        DropletSettingsSection {
            settingsSectionNote("Choose what shows up when you type.")
                .onAppear {
                    reloadDroplets()
                }
                .onReceive(NotificationCenter.default.publisher(for: .extensionStateChanged)) { _ in
                    reloadDroplets()
                }
                .onReceive(NotificationCenter.default.publisher(for: .dropletWidgetCatalogChanged)) { _ in
                    reloadDroplets()
                }
        } content: {
            DropletSettingsCard {
                ForEach(ThunderstormSearchCategory.allCases) { category in
                    DropletToggleRow(
                        title: category.title,
                        leadingImage: Self.icon(for: category, scheme: colorScheme),
                        subtitle: category.detail,
                        localizesTitle: false,
                        localizesInfoTip: false,
                        isOn: Binding(
                            get: { sources.isEnabled(category) },
                            set: { sources.setEnabled($0, for: category) }
                        )
                    )
                }
            }
        }
    }

    // MARK: - Droplets

    private var dropletsSection: some View {
        DropletSettingsSection {
            VStack(alignment: .leading, spacing: 2) {
                settingsSectionHeader("Droplets")
                settingsSectionNote("Choose which droplets show their pages, widgets and content.")
            }
            .task(id: dropletKeys) {
                await loadDropletIcons()
            }
        } content: {
            DropletSettingsCard {
                ForEach(dropletKeys, id: \.self) { key in
                    DropletToggleRow(
                        title: Self.dropletTitle(for: key),
                        leadingImage: Self.dropletIcon(for: key, scheme: colorScheme)
                            ?? loadedDropletIcons[key] ?? Self.blankIcon,
                        localizesTitle: false,
                        isOn: Binding(
                            get: { sources.isDropletEnabled(key) },
                            set: { sources.setDropletEnabled($0, for: key) }
                        )
                    )
                }
            }
        }
    }

    /// Droppy's own droplets and anybody else's that feed the launcher, by
    /// name. Thunderstorm itself is left out: switching the launcher off
    /// from inside the launcher's settings would only hide its own page.
    private func reloadDroplets() {
        let keys = ThunderstormIntegrationCatalog.shared.searchableDropletKeys()
            .filter { $0 != ExtensionType.thunderstorm.rawValue }
            .sorted { Self.dropletTitle(for: $0).localizedStandardCompare(Self.dropletTitle(for: $1)) == .orderedAscending }
        if keys != dropletKeys {
            dropletKeys = keys
        }
    }

    // MARK: - Icons

    /// The settings row's icon column.
    static let iconPoints: CGFloat = 20

    /// Holds a page row's icon column open until its icon is drawn, so the
    /// titles do not shift sideways when it lands.
    @MainActor static let blankIcon = NSImage(size: NSSize(width: iconPoints, height: iconPoints))

    @MainActor private static var categoryIcons: [ThunderstormSearchCategory: NSImage] = [:]

    /// `scheme` is the scheme of the surface the row sits on, the Settings
    /// window's (`nil`: the floating role's, the system appearance).
    @MainActor
    static func icon(for category: ThunderstormSearchCategory, scheme: ColorScheme? = nil) -> NSImage {
        // Droppy's Clipboard and File Tray wear their catalog icons, in the
        // user's icon style; asked every pass (memory hits), never memoized,
        // so a style or appearance switch reaches them.
        if let key = catalogIconKey(for: category),
           let themed = DropletIconStore.shared.nsImage(
               for: .builtIn(key),
               pointSize: iconPoints,
               scheme: scheme ?? DroppySurfaceAppearance.shared.colorScheme(for: .floating)
           ) {
            return themed
        }
        if let cached = categoryIcons[category] { return cached }
        let image = MacSystemSettingsPaneIcons.rowImage(makeIcon(for: category), points: iconPoints)
        categoryIcons[category] = image
        return image
    }

    /// Droplet icons at row size, by droplet key. Filled as each one is first
    /// resolved; a key only lands here once its real icon has.
    @MainActor private static var dropletRowIcons: [String: NSImage] = [:]
    @MainActor private static var externalIconSources: [String: WeakIconSource] = [:]

    private final class WeakIconSource {
        weak var image: NSImage?
        init(_ image: NSImage) { self.image = image }
    }

    /// The catalog icon of a category that is one of Droppy's own features.
    private static func catalogIconKey(for category: ThunderstormSearchCategory) -> String? {
        switch category {
        case .clipboard: return DropletIconKey.clipboard
        case .shelf: return DropletIconKey.fileTray
        default: return nil
        }
    }

    @MainActor
    private static func makeIcon(for category: ThunderstormSearchCategory) -> NSImage {
        let workspace = NSWorkspace.shared
        switch category {
        case .applications:
            return workspace.icon(forFile: "/Applications")
        case .files:
            return workspace.icon(for: .folder)
        case .systemSettings:
            return applicationIcon(bundleIdentifier: "com.apple.systempreferences", fallbackSymbol: "gearshape.fill")
        case .droppySettings:
            return NSApp.applicationIconImage
        case .commands:
            return MacSystemSettingsPaneIcons.symbolEnclosure("command", points: iconPoints)
        case .library:
            return MacSystemSettingsPaneIcons.symbolEnclosure("books.vertical.fill", points: iconPoints)
        case .extensions:
            return MacSystemSettingsPaneIcons.symbolEnclosure("puzzlepiece.extension.fill", points: iconPoints)
        case .calculator:
            return applicationIcon(bundleIdentifier: "com.apple.calculator", fallbackSymbol: "plus.forwardslash.minus")
        case .web:
            // The browser a web result opens in.
            if let probe = URL(string: "https://www.apple.com"),
               let browser = workspace.urlForApplication(toOpen: probe) {
                return workspace.icon(forFile: browser.path)
            }
            return MacSystemSettingsPaneIcons.symbolEnclosure("globe", points: iconPoints)
        case .clipboard:
            return MacSystemSettingsPaneIcons.symbolEnclosure("list.clipboard.fill", points: iconPoints)
        case .shelf:
            return MacSystemSettingsPaneIcons.symbolEnclosure("tray.full.fill", points: iconPoints)
        case .windows:
            return MacSystemSettingsPaneIcons.symbolEnclosure("macwindow.on.rectangle", points: iconPoints)
        }
    }

    @MainActor
    private static func applicationIcon(bundleIdentifier: String, fallbackSymbol: String) -> NSImage {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) else {
            return MacSystemSettingsPaneIcons.symbolEnclosure(fallbackSymbol, points: iconPoints)
        }
        return NSWorkspace.shared.icon(forFile: url.path)
    }

    /// `ExtensionType.rawValue` for Droppy's own droplets, `droplet:<id>`
    /// for anybody else's (`ThunderstormSearchSources.dropletKey`).
    @MainActor
    private static func dropletTitle(for key: String) -> String {
        if let extensionType = ExtensionType(rawValue: key) {
            return extensionType.title
        }
        let dropletID = communityDropletID(in: key)
        return DropletCatalogBridge.displayName(forDropletID: dropletID) ?? dropletID
    }

    /// The icon that is ready right now, or nil while a file icon loads.
    ///
    /// Droppy's own droplets carry their icon one of two ways: an asset in
    /// the catalog, or a file in the bundle's ExtensionMedia (Kaset,
    /// LiquidMouse, Element Capture…) that `iconView` draws through
    /// `ExtensionIconCache`. Only the asset reads synchronously, and reading
    /// just that is why every file-icon droplet here wore the generic drop.
    @MainActor
    private static func dropletIcon(for key: String, scheme: ColorScheme) -> NSImage? {
        // The droplet's catalog icon, or an installed droplet's compiled
        // bundle icon, in the user's icon style with the Settings window's
        // tile: the picture its Settings page and Store row show. Asked every
        // pass (memory hits), never memoized, so a style or appearance switch
        // reaches it.
        if let source = themedIconSource(for: key),
           let themed = DropletIconStore.shared.nsImage(for: source, pointSize: iconPoints, scheme: scheme) {
            return themed
        }
        if ExtensionType(rawValue: key) == nil {
            // Always read the observable artwork cache before consulting our
            // row thumbnail. A loading placeholder must never be memoized.
            let dropletID = communityDropletID(in: key)
            guard let source = DropletCatalogBridge.icon(forDropletID: dropletID) else {
                // Blank while loading; the generic mark once the bundle proved to have none.
                return DropletCatalogBridge.hasNoIcon(forDropletID: dropletID)
                    ? MacSystemSettingsPaneIcons.symbolEnclosure("puzzlepiece.extension.fill", points: iconPoints)
                    : nil
            }
            let resized = MacSystemSettingsPaneIcons.rowImage(source, points: iconPoints)
            dropletRowIcons[key] = resized
            return resized
        }
        if let cached = dropletRowIcons[key] { return cached }
        guard let source = dropletSourceIcon(for: key) else { return nil }
        let image = MacSystemSettingsPaneIcons.rowImage(source, points: iconPoints)
        dropletRowIcons[key] = image
        return image
    }

    /// The themed source behind a droplet key, when it has one.
    @MainActor
    private static func themedIconSource(for key: String) -> DropletIconSource? {
        if let extensionType = ExtensionType(rawValue: key) {
            return extensionType.hasThemedIcon ? extensionType.themedIconSource : nil
        }
        let dropletID = communityDropletID(in: key)
        guard let source = DropletIconSource.installedBundle(id: dropletID) else { return nil }
        return DropletIconStore.shared.canDraw(source) ? source : nil
    }

    /// A built-in droplet the catalog does not carry: its legacy artwork.
    @MainActor
    private static func dropletSourceIcon(for key: String) -> NSImage? {
        if let extensionType = ExtensionType(rawValue: key) {
            guard let url = iconFileURL(for: extensionType) else {
                return MacSystemSettingsPaneIcons.symbolEnclosure("drop.fill", points: iconPoints)
            }
            return ExtensionIconCache.shared.memoryImage(for: url)
        }
        return nil
    }

    @MainActor
    private static func iconFileURL(for extensionType: ExtensionType) -> URL? {
        BundledExtensionMedia.urlForImageLoading(from: extensionType.iconPrewarmURL)
    }

    /// Every file icon not already in memory, loaded together and assigned
    /// once, so the list re-renders one time rather than once per icon.
    private func loadDropletIcons() async {
        var pending: [(key: String, url: URL)] = []
        for key in dropletKeys where Self.dropletIcon(for: key, scheme: colorScheme) == nil && loadedDropletIcons[key] == nil {
            if let type = ExtensionType(rawValue: key), let url = Self.iconFileURL(for: type) {
                pending.append((key, url))
            }
        }
        guard !pending.isEmpty else { return }
        var loaded = loadedDropletIcons
        for entry in pending {
            if let image = await ExtensionIconCache.shared.loadImage(for: entry.url) {
                loaded[entry.key] = MacSystemSettingsPaneIcons.rowImage(image, points: Self.iconPoints)
            }
        }
        guard !Task.isCancelled, loaded != loadedDropletIcons else { return }
        loadedDropletIcons = loaded
    }

    private static func communityDropletID(in key: String) -> String {
        let prefix = "droplet:"
        return key.hasPrefix(prefix) ? String(key.dropFirst(prefix.count)) : key
    }
}

/// Every System Settings page Thunderstorm can open, each with a switch and
/// the icon System Settings draws beside it. Thunderstorm's "System Settings
/// pages" page, always a native Form, so the list sits open under its
/// explanation and the page's title names it.
struct ThunderstormSystemSettingsPagesSection: View {
    @ObservedObject private var sources = ThunderstormSearchSources.shared
    @State private var paneIcons: [String: NSImage] = [:]

    var body: some View {
        Group {
            // The switch every row below answers to, on the page whose rows
            // it dims. It lives on Search results too (the same binding), but
            // from here a page of greyed-out switches gave no reason and no
            // way back on. System Settings' own shape: the master switch in
            // its card, the dependent rows after it.
            DropletSettingsCard {
                DropletToggleRow(
                    title: ThunderstormSearchCategory.systemSettings.title,
                    leadingImage: ThunderstormSearchSourcesSettingsSection.icon(for: .systemSettings),
                    subtitle: ThunderstormSearchCategory.systemSettings.detail,
                    localizesTitle: false,
                    localizesInfoTip: false,
                    isOn: Binding(
                        get: { sources.isEnabled(.systemSettings) },
                        set: { sources.setEnabled($0, for: .systemSettings) }
                    )
                )
            }

            pagesSection
        }
    }

    private var pagesSection: some View {
        let pagesEnabled = sources.isEnabled(.systemSettings)
        let entries = MacSystemSettingsCatalog.allEntries
        return DropletSettingsSection {
            settingsSectionNote("Choose which pages of System Settings show up.")
                // On the header: it always exists and is one view, so the
                // drawing is asked for once per appearance.
                .task {
                    await loadPaneIcons()
                }
        } content: {
            DropletSettingsCard {
                // Every row of this card carries an icon, so this one does
                // too: System Settings' own, for all of its pages.
                DropletControlRow(
                    title: String(localized: "All pages"),
                    leadingImage: ThunderstormSearchSourcesSettingsSection.icon(for: .systemSettings),
                    localizesTitle: false
                ) {
                    HStack(spacing: 8) {
                        Button(String(localized: "Turn all on")) {
                            sources.setAllSystemSettingsPagesEnabled(true)
                        }
                        .disabled(sources.disabledSystemSettingsPages.isEmpty)
                        Button(String(localized: "Turn all off")) {
                            sources.setAllSystemSettingsPagesEnabled(false)
                        }
                        .disabled(sources.disabledSystemSettingsPages.count == entries.count)
                    }
                }
                .disabled(!pagesEnabled)

                ForEach(entries) { entry in
                    DropletToggleRow(
                        title: entry.title,
                        leadingImage: paneIcons[entry.id] ?? ThunderstormSearchSourcesSettingsSection.blankIcon,
                        localizesTitle: false,
                        isOn: Binding(
                            get: { sources.isSystemSettingsPageEnabled(entry.id) },
                            set: { sources.setSystemSettingsPageEnabled($0, for: entry.id) }
                        )
                    )
                    .disabled(!pagesEnabled)
                }
            }
        }
    }

    /// One pass for every page, assigned once: sixty separate writes would
    /// re-render the whole list sixty times.
    private func loadPaneIcons() async {
        let icons = await MacSystemSettingsPaneIcons.shared.icons(
            for: MacSystemSettingsCatalog.allEntries,
            points: ThunderstormSearchSourcesSettingsSection.iconPoints
        )
        guard !Task.isCancelled, icons != paneIcons else { return }
        paneIcons = icons
    }
}
