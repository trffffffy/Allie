import DroppyKit
//
//  ThunderstormExtensionsSettings.swift
//  Droppy
//
//  Settings, Thunderstorm, Extensions: the switch extensions run behind,
//  the runtime they run on, the installed extensions (each with a page of
//  its own, and a page per command), updates, the store to browse by
//  category and page (searched from the toolbar, each listing with a detail
//  page), and developer mode.
//
//  Pages under "extension:" (`ThunderstormSettingsPages.extensionPage`):
//  "<extension id>" is an installed extension, "<extension id>#<command>"
//  one of its commands, and "@listing:<listing id>" a store listing.
//

import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

/// The pages under "extension:".
@MainActor
enum ThunderstormExtensionPages {
    static func commandPage(_ extensionID: String, _ commandName: String) -> String {
        ThunderstormSettingsPages.extensionPage(extensionID + "#" + commandName)
    }

    static func listingPage(_ listingID: String) -> String {
        ThunderstormSettingsPages.extensionPage("@listing:" + listingID)
    }
}

// MARK: - Store browsing

@MainActor
final class ThunderstormExtensionStoreBrowser: ObservableObject {
    static let shared = ThunderstormExtensionStoreBrowser()

    /// The store's categories, as it names them.
    static let categories = [
        "Applications", "Communication", "Data", "Design Tools", "Developer Tools", "Documentation",
        "Finance", "Fun", "Media", "News", "Productivity", "Security", "System", "Web", "Other",
    ]

    @Published var query = "" {
        didSet {
            guard query != oldValue else { return }
            scheduleSearch()
        }
    }
    /// Only listings in this category; nil shows them all.
    @Published var category: String? {
        didSet {
            guard category != oldValue else { return }
            fillCategory()
        }
    }
    @Published private(set) var listings: [ThunderstormStoreListing] = []
    @Published private(set) var isLoading = false
    @Published private(set) var failure: String?
    @Published private(set) var hasMore = false

    /// Every listing seen, by id, for the detail pages.
    private var seen: [String: ThunderstormStoreListing] = [:]
    private var page = 1
    /// The debounced search for what was typed.
    private var searchTask: Task<Void, Never>?
    /// "Load more".
    private var moreTask: Task<Void, Never>?
    /// A category reading further pages to fill its first screen.
    private var fillTask: Task<Void, Never>?
    /// Which load may still change the list: a newer one supersedes it.
    private var loadToken = 0
    /// A new query's first page is on its way; it fills the category
    /// itself once it lands.
    private var isSearching = false
    /// Set once a load worked, so a failed first one is tried again.
    private var loadedOnce = false

    /// The listings on screen: all of them, or the chosen category's.
    var shown: [ThunderstormStoreListing] {
        guard let category else { return listings }
        return listings.filter { $0.categories?.contains(category) == true }
    }

    func listing(id: String) -> ThunderstormStoreListing? {
        seen[id]
    }

    func loadIfNeeded() {
        guard !loadedOnce, !isLoading else { return }
        scheduleSearch(immediately: true)
    }

    /// "Try again" after a load failed.
    func retry() {
        scheduleSearch(immediately: true)
    }

    /// The next page of what is shown.
    func loadMore() {
        guard hasMore, !isLoading, !isSearching else { return }
        fillTask?.cancel()
        moreTask?.cancel()
        let text = query
        let next = page + 1
        moreTask = Task { @MainActor [weak self] in
            await self?.load(text, page: next, appending: true)
        }
    }

    /// A new query: what was loading for the old one stops, and the list
    /// starts again from its first page.
    private func scheduleSearch(immediately: Bool = false) {
        searchTask?.cancel()
        moreTask?.cancel()
        fillTask?.cancel()
        fillTask = nil
        let text = query
        isSearching = true
        searchTask = Task { @MainActor [weak self] in
            if !immediately {
                try? await Task.sleep(nanoseconds: 300_000_000)
            }
            guard !Task.isCancelled, let self else { return }
            await self.load(text, page: 1, appending: false)
            guard !Task.isCancelled else { return }
            self.isSearching = false
            self.fillCategory()
        }
    }

    private func load(_ text: String, page: Int, appending: Bool) async {
        loadToken &+= 1
        let token = loadToken
        isLoading = true
        defer { if loadToken == token { isLoading = false } }
        do {
            let found = try await ThunderstormExtensionStore.shared.listings(matching: text, page: page)
            // A newer load (another query, another page) owns the list now.
            guard !Task.isCancelled, loadToken == token else { return }
            for listing in found { seen[listing.id] = listing }
            listings = appending ? listings + found.filter { new in !listings.contains { $0.id == new.id } } : found
            self.page = page
            // A short page is the last one (the Mac-only filter can shorten
            // one, so it counts as full when anything came back at all).
            hasMore = !found.isEmpty && page < 50
            failure = nil
            loadedOnce = true
        } catch {
            guard !Task.isCancelled, loadToken == token else { return }
            failure = error.localizedDescription
        }
    }

    /// A category fills its first screen by reading further pages, one at
    /// a time; a new query or category stops it. Another category picked
    /// while one fills starts over for it: the newer load supersedes the
    /// one in flight (`loadToken`).
    private func fillCategory() {
        fillTask?.cancel()
        fillTask = nil
        guard category != nil, !isSearching else { return }
        moreTask?.cancel()
        fillTask = Task { @MainActor [weak self] in
            var pagesRead = 0
            // A page that fails ends it; "Load more" tries again.
            while let self, !Task.isCancelled, self.shown.count < 20, self.hasMore, self.failure == nil, pagesRead < 8 {
                pagesRead += 1
                await self.load(self.query, page: self.page + 1, appending: true)
            }
        }
    }
}

// MARK: - Extensions page

struct ThunderstormExtensionsSettingsPage: View {
    @ObservedObject private var runtime = ThunderstormExtensionRuntime.shared
    @ObservedObject private var store = ThunderstormExtensionStore.shared
    @ObservedObject private var browser = ThunderstormExtensionStoreBrowser.shared
    @ObservedObject private var configuration = ThunderstormExtensionConfiguration.shared
    @ObservedObject private var updates = ThunderstormExtensionUpdates.shared

    var body: some View {
        Group {
            alphaNote
            switchSection
            runtimeSection
            raycastSection
            updatesSection
            installedSection
            optionsSection
            developerSection
            storeSection
        }
    }

    // MARK: Alpha

    /// Says what stage this is before anything else on the page.
    private var alphaNote: some View {
        Section {
            EmptyView()
        } header: {
            VStack(alignment: .leading, spacing: 2) {
                settingsSectionHeader("Extensions are in alpha")
                settingsSectionNote("They are early and still being tested: many commands work, some cannot run yet, and some look rough.")
            }
        } footer: {
            // Load-bearing: without it the Form draws the next header as
            // this section's footer.
            Color.clear.frame(height: 0)
        }
    }

    // MARK: The switch

    /// Extensions are other people's code: on only when asked for, after a
    /// glass dialog says so the first time.
    private var switchSection: some View {
        DropletSettingsCard {
            DropletToggleRow(
                title: String(localized: "Run extensions"),
                subtitle: String(localized: "Extensions are other people's code; turn on only what you trust."),
                localizesTitle: false,
                localizesInfoTip: false,
                isOn: Binding(
                    get: { configuration.isEnabled },
                    set: { wantsOn in
                        if wantsOn {
                            Task { await configuration.enable() }
                        } else {
                            configuration.disable()
                        }
                    }
                )
            )
            .settingsSearchAnchor("droplet-thunderstorm-extensions-enabled")
        }
        // Raycast's folder can change while Droppy runs: read it again,
        // off the main thread, each time the page opens.
        .onAppear { store.refreshImportableRaycastExtensions() }
    }

    // MARK: Raycast

    /// Every extension installed in Raycast, brought across in one go.
    @ViewBuilder
    private var raycastSection: some View {
        let importable = store.importableRaycast
        if !importable.isEmpty || store.isImportingFromRaycast {
            DropletSettingsSection {
                VStack(alignment: .leading, spacing: 2) {
                    settingsSectionHeader("Import from Raycast")
                    settingsSectionNote("Sign-ins and preferences stay in Raycast; enter them again here.")
                }
            } content: {
                DropletSettingsCard {
                    DropletControlRow(
                        title: importable.count == 1
                            ? String(localized: "1 extension in Raycast")
                            : String(localized: "\(importable.count) extensions in Raycast"),
                        subtitle: importable.map(\.title).joined(separator: ", "),
                        localizesTitle: false
                    ) {
                        if store.isImportingFromRaycast {
                            ProgressView().controlSize(.small)
                        } else {
                            Button(String(localized: "Import All")) {
                                Task {
                                    guard await ThunderstormExtensionConfiguration.shared.enable() else { return }
                                    await store.importAllFromRaycast()
                                }
                            }
                            .buttonStyle(.borderedProminent)
                        }
                    }
                }
            }
        }
    }

    // MARK: Runtime

    private var runtimeSection: some View {
        DropletSettingsSection {
            VStack(alignment: .leading, spacing: 2) {
                settingsSectionHeader("Runtime")
                settingsSectionNote("Extensions run on Node.js, installed only when you ask for it.")
            }
        } content: {
            DropletSettingsCard {
                DropletControlRow(
                    title: String(localized: "Extension runtime"),
                    infoTip: String(localized: "Allie uses a Node.js 18 or newer that is already on your Mac, or downloads the current one from nodejs.org."),
                    subtitle: runtimeSubtitle,
                    localizesTitle: false,
                    localizesInfoTip: false
                ) {
                    runtimeControl
                }
            }
        }
    }

    private var runtimeSubtitle: String {
        switch runtime.state {
        case .ready: return runtime.nodeDescription ?? String(localized: "Installed")
        case .installing(let step): return step
        case .failed(let message): return message
        case .notInstalled: return String(localized: "Not installed")
        }
    }

    @ViewBuilder
    private var runtimeControl: some View {
        switch runtime.state {
        case .installing:
            ProgressView().controlSize(.small)
        case .ready:
            Button(String(localized: "Remove")) {
                runtime.remove()
            }
        case .notInstalled, .failed:
            Button(runtime.state == .notInstalled ? String(localized: "Install") : String(localized: "Try again")) {
                Task { await runtime.install() }
            }
        }
    }

    // MARK: Updates

    @ViewBuilder
    private var updatesSection: some View {
        let pending = store.installed.filter { updates.available[$0.id] != nil }
        if !pending.isEmpty {
            Section {
                ForEach(pending) { installedExtension in
                    ThunderstormExtensionUpdateRow(installedExtension: installedExtension)
                }
            } header: {
                settingsSectionHeader("Updates")
            } footer: {
                settingsFooterButtonBar {
                    Button(String(localized: "Update all")) {
                        Task { await updates.updateAll() }
                    }
                    .disabled(!updates.updating.isEmpty)
                }
            }
        }
    }

    // MARK: Installed

    @ViewBuilder
    private var installedSection: some View {
        DropletSettingsSection {
            settingsSectionHeader("Installed")
        } content: {
            DropletSettingsCard {
                if store.installed.isEmpty {
                    Text(String(localized: "No extensions yet. Install one from the store below."))
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(store.installed) { installedExtension in
                        ThunderstormInstalledExtensionLink(installedExtension: installedExtension)
                    }
                }
            }
        }
        .task {
            // The store is asked about updates each time the page opens.
            await updates.check()
        }
    }

    // MARK: Options

    private var optionsSection: some View {
        DropletSettingsCard {
            DropletToggleRow(
                title: String(localized: "Update extensions automatically"),
                subtitle: String(localized: "Installs new versions from the store as they come out."),
                localizesTitle: false,
                localizesInfoTip: false,
                isOn: $configuration.updatesAutomatically
            )
            .settingsSearchAnchor("droplet-thunderstorm-extension-updates")
        }
    }

    // MARK: Developer

    @ViewBuilder
    private var developerSection: some View {
        DropletSettingsSection {
            VStack(alignment: .leading, spacing: 2) {
                settingsSectionHeader("Developer")
                settingsSectionNote("Run extensions from folders on your Mac, or build them from source.")
            }
        } content: {
            DropletSettingsCard {
                DropletToggleRow(
                    title: String(localized: "Developer mode"),
                    subtitle: String(localized: "Adds extension folders and source registries."),
                    localizesTitle: false,
                    localizesInfoTip: false,
                    isOn: $configuration.isDeveloperMode
                )
                .settingsSearchAnchor("droplet-thunderstorm-extension-developer")
            }
        }
        if configuration.isDeveloperMode {
            ThunderstormExtensionDeveloperSections()
        }
    }

    // MARK: Store

    private var storeSection: some View {
        Section {
            DropletControlRow(
                title: String(localized: "Category"),
                localizesTitle: false
            ) {
                SettingsPopoverPicker(
                    selection: $browser.category,
                    options: [String?.none] + ThunderstormExtensionStoreBrowser.categories.map { String?.some($0) },
                    title: { $0 ?? String(localized: "All") },
                    accessibilityTitle: String(localized: "Category")
                )
            }
            if let lastError = store.lastError {
                Label {
                    Text(verbatim: lastError)
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
            }
            let shown = browser.shown
            if browser.isLoading && shown.isEmpty {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(String(localized: "Loading the store…")).foregroundStyle(.secondary)
                }
            } else if let failure = browser.failure, shown.isEmpty {
                Text(verbatim: failure).foregroundStyle(.secondary)
            } else if shown.isEmpty {
                Text(String(localized: "No extensions match.")).foregroundStyle(.secondary)
            } else {
                ForEach(shown) { listing in
                    ThunderstormStoreListingRow(listing: listing)
                }
            }
        } header: {
            VStack(alignment: .leading, spacing: 2) {
                settingsSectionHeader(browser.query.isEmpty ? "Popular" : "Results")
                settingsSectionNote("Search the store with the field at the top right.")
            }
            .onAppear { browser.loadIfNeeded() }
        } footer: {
            if browser.failure != nil, browser.shown.isEmpty, !browser.isLoading {
                settingsFooterButtonBar {
                    Button(String(localized: "Try again")) { browser.retry() }
                }
            } else if browser.hasMore {
                settingsFooterButtonBar {
                    if browser.isLoading { ProgressView().controlSize(.small) }
                    Button(String(localized: "Load more")) { browser.loadMore() }
                        .disabled(browser.isLoading)
                }
            }
        }
    }
}

private struct ThunderstormStoreListingRow: View {
    let listing: ThunderstormStoreListing
    @ObservedObject private var store = ThunderstormExtensionStore.shared

    var body: some View {
        LabeledContent {
            if store.installing.contains(listing.id) {
                ProgressView().controlSize(.small)
            } else if store.isInstalled(listing) {
                Text(String(localized: "Installed")).foregroundStyle(.secondary)
            } else {
                Button(String(localized: "Install")) {
                    Task { await ThunderstormExtensionInstallFlow.install(listing) }
                }
            }
        } label: {
            // The whole leading area opens the listing's page, with the
            // chevron every page link in Settings ends with.
            ThunderstormExtensionPageOpener(
                page: ThunderstormExtensionPages.listingPage(listing.id),
                title: listing.title,
                accessibilityValue: ThunderstormStoreListingRow.subtitle(listing)
            ) {
                HStack(spacing: 10) {
                    ThunderstormStoreListingIcon(url: listing.iconURL, side: 28)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(verbatim: listing.title)
                            .lineLimit(1)
                        Text(verbatim: ThunderstormStoreListingRow.subtitle(listing))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .layoutPriority(1)
                    Spacer(minLength: 12)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
        }
        .accessibilityElement(children: .contain)
        .help(listing.description ?? "")
    }

    static func subtitle(_ listing: ThunderstormStoreListing) -> String {
        let downloads = listing.download_count.map { $0.formatted(.number.notation(.compactName)) }
        return [listing.makerName, downloads.map { String(localized: "\($0) installs") }]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
            .joined(separator: " · ")
    }
}

/// Installing from the store: extensions turn on first (asking the first
/// time), then the runtime and the extension arrive.
@MainActor
enum ThunderstormExtensionInstallFlow {
    static func install(_ listing: ThunderstormStoreListing) async {
        guard await ThunderstormExtensionConfiguration.shared.enable() else { return }
        await ThunderstormExtensionStore.shared.install(listing)
    }
}

private struct ThunderstormExtensionUpdateRow: View {
    let installedExtension: ThunderstormInstalledExtension
    @ObservedObject private var updates = ThunderstormExtensionUpdates.shared
    @State private var showsChanges = false
    @State private var changes: String?

    var body: some View {
        LabeledContent {
            HStack(spacing: 8) {
                Button(String(localized: "What's new")) {
                    showsChanges = true
                }
                .popover(isPresented: $showsChanges, arrowEdge: .bottom) {
                    ThunderstormExtensionChangesPopover(text: changes)
                        .task {
                            guard changes == nil, let listing = updates.available[installedExtension.id] else { return }
                            changes = await updates.changelog(for: listing) ?? String(localized: "This extension keeps no changelog.")
                        }
                }
                if updates.updating.contains(installedExtension.id) {
                    ProgressView().controlSize(.small)
                } else {
                    Button(String(localized: "Update")) {
                        Task { await updates.update(installedExtension) }
                    }
                }
            }
        } label: {
            HStack(spacing: 10) {
                ThunderstormExtensionTile(installedExtension: installedExtension, side: 22)
                    .frame(width: 22, height: 22)
                Text(verbatim: installedExtension.title)
            }
        }
    }
}

private struct ThunderstormExtensionChangesPopover: View {
    let text: String?

    var body: some View {
        ScrollView {
            if let text {
                ThunderstormExtensionMarkdown(markdown: text, assets: URL(fileURLWithPath: "/"))
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ProgressView().padding(24)
            }
        }
        .frame(width: 420, height: 360)
    }
}

// MARK: - Developer mode

private struct ThunderstormExtensionDeveloperSections: View {
    @ObservedObject private var developer = ThunderstormExtensionDeveloper.shared
    @State private var registryAddress = ""

    var body: some View {
        Group {
            Section {
                if developer.folders.isEmpty {
                    Text(String(localized: "No folders yet.")).foregroundStyle(.secondary)
                }
                ForEach(developer.folders) { folder in
                    LabeledContent {
                        HStack(spacing: 8) {
                            switch developer.buildStates[folder.path] {
                            case .some(.building):
                                ProgressView().controlSize(.small)
                            case .some(.failed(let message)):
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(.orange)
                                    .help(Text(verbatim: message))
                                Button(String(localized: "Build again")) {
                                    Task { await developer.buildLinked(URL(fileURLWithPath: folder.path)) }
                                }
                            case .none:
                                EmptyView()
                            }
                            Button(String(localized: "Remove")) {
                                developer.unlink(path: folder.path)
                            }
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(verbatim: URL(fileURLWithPath: folder.path).lastPathComponent)
                            Text(verbatim: (folder.path as NSString).abbreviatingWithTildeInPath
                                 + (folder.isSource ? " · " + String(localized: "built from source") : ""))
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                }
            } header: {
                VStack(alignment: .leading, spacing: 2) {
                    settingsSectionHeader("Extension folders")
                    settingsSectionNote("A folder reloads when it changes; source folders build again.")
                }
            } footer: {
                settingsFooterButtonBar {
                    Button(String(localized: "Add extension folder…")) {
                        developer.addFolder()
                    }
                }
            }

            Section {
                ForEach(developer.registries) { registry in
                    ThunderstormExtensionRegistryRows(registry: registry)
                }
                LabeledContent {
                    HStack(spacing: 8) {
                        TextField("", text: $registryAddress, prompt: Text(verbatim: "https://github.com/owner/extensions"))
                            .labelsHidden()
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 260)
                        Button(String(localized: "Add")) {
                            let address = registryAddress
                            registryAddress = ""
                            Task { await developer.addRegistry(address) }
                        }
                        .disabled(registryAddress.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                } label: {
                    Text(String(localized: "Add a registry"))
                }
            } header: {
                VStack(alignment: .leading, spacing: 2) {
                    settingsSectionHeader("Source registries")
                    settingsSectionNote("Git repositories of extension sources, built here with install scripts skipped.")
                }
            }

            if !developer.leftovers.isEmpty {
                Section {
                    DropletControlRow(
                        title: developer.leftovers.count == 1
                            ? String(localized: "1 leftover build folder")
                            : String(localized: "\(developer.leftovers.count) leftover build folders"),
                        subtitle: String(localized: "Left by builds that did not finish."),
                        localizesTitle: false
                    ) {
                        Button(String(localized: "Clean up…")) {
                            Task { await developer.cleanUpLeftovers() }
                        }
                    }
                }
            }
        }
        .onAppear { developer.loadRegistryListings() }
    }
}

private struct ThunderstormExtensionRegistryRows: View {
    let registry: ThunderstormExtensionDeveloper.Registry
    @ObservedObject private var developer = ThunderstormExtensionDeveloper.shared
    @ObservedObject private var store = ThunderstormExtensionStore.shared

    var body: some View {
        LabeledContent {
            HStack(spacing: 8) {
                switch developer.registryStates[registry.id] {
                case .some(.building):
                    ProgressView().controlSize(.small)
                case .some(.failed(let message)):
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .help(Text(verbatim: message))
                case .none:
                    EmptyView()
                }
                Button(String(localized: "Pull")) {
                    Task { await developer.updateRegistry(registry.id) }
                }
                Button(String(localized: "Remove")) {
                    developer.removeRegistry(registry.id)
                }
            }
        } label: {
            Text(verbatim: registry.url)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        ForEach(developer.registryExtensions[registry.id] ?? []) { candidate in
            LabeledContent {
                switch developer.registryStates[candidate.id] {
                case .some(.building):
                    ProgressView().controlSize(.small)
                case .some(.failed(let message)):
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                            .help(Text(verbatim: message))
                        Button(String(localized: "Try again")) {
                            Task { await install(candidate) }
                        }
                    }
                case .none:
                    if store.installed.contains(where: { $0.sourceFolder?.path == candidate.folder.path }) {
                        Button(String(localized: "Build again")) {
                            Task { await install(candidate) }
                        }
                    } else {
                        Button(String(localized: "Build and install")) {
                            Task { await install(candidate) }
                        }
                    }
                }
            } label: {
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: candidate.title)
                    if let summary = candidate.summary, !summary.isEmpty {
                        Text(verbatim: summary)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .padding(.leading, 12)
            }
        }
    }

    private func install(_ candidate: ThunderstormExtensionDeveloper.RegistryExtension) async {
        guard await ThunderstormExtensionConfiguration.shared.enable() else { return }
        await developer.install(candidate)
    }
}

// MARK: - The pages under "extension:"

struct ThunderstormInstalledExtensionPage: View {
    let extensionID: String
    @ObservedObject private var store = ThunderstormExtensionStore.shared

    var body: some View {
        if extensionID.hasPrefix("@listing:") {
            ThunderstormStoreListingPage(listingID: String(extensionID.dropFirst("@listing:".count)))
        } else if let hash = extensionID.firstIndex(of: "#") {
            let owner = String(extensionID[..<hash])
            let commandName = String(extensionID[extensionID.index(after: hash)...])
            if let installedExtension = store.installedExtension(id: owner),
               let command = installedExtension.manifest.commands.first(where: { $0.name == commandName }) {
                ThunderstormExtensionCommandPage(installedExtension: installedExtension, command: command)
            } else {
                missing
            }
        } else if let installedExtension = store.installedExtension(id: extensionID) {
            ThunderstormInstalledExtensionContent(installedExtension: installedExtension)
        } else {
            missing
        }
    }

    private var missing: some View {
        DropletSettingsCard {
            Text(String(localized: "This extension is no longer installed."))
                .foregroundStyle(.secondary)
        }
    }
}

private struct ThunderstormInstalledExtensionContent: View {
    let installedExtension: ThunderstormInstalledExtension
    @ObservedObject private var runtime = ThunderstormExtensionRuntime.shared
    @ObservedObject private var configuration = ThunderstormExtensionConfiguration.shared
    @ObservedObject private var updates = ThunderstormExtensionUpdates.shared
    @State private var signIns: [ThunderstormExtensionSignIn] = []
    /// Whether it may use AI, once the user answered (`ThunderstormExtensionAI`).
    @State private var aiDecision: ThunderstormExtensionAI.Decision?
    @State private var showsIconPicker = false
    /// Picks the icon's light or dark variant for Settings' appearance.
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Group {
            DropletSettingsCard {
                DropletControlRow(
                    title: installedExtension.title,
                    // The puzzle piece holds the slot for the frame or two
                    // the icon takes to decode off the main thread.
                    icon: "puzzlepiece.extension",
                    // Drawn at 20 points by the native row.
                    leadingImage: ThunderstormExtensionCommandProvider.extensionImage(installedExtension, side: 20, dark: colorScheme == .dark),
                    subtitle: installedExtension.manifest.description ?? installedExtension.listing?.description,
                    localizesTitle: false
                ) {
                    Button(String(localized: "Change icon…")) {
                        showsIconPicker = true
                    }
                    .popover(isPresented: $showsIconPicker, arrowEdge: .bottom) {
                        ThunderstormExtensionIconPicker(extensionID: installedExtension.id)
                    }
                }
                if !runtime.isReady {
                    DropletControlRow(
                        title: String(localized: "Runtime needed"),
                        subtitle: String(localized: "Install the extension runtime on the Extensions page."),
                        localizesTitle: false
                    ) {
                        Button(String(localized: "Install")) {
                            Task { await runtime.install() }
                        }
                    }
                }
                if updates.available[installedExtension.id] != nil {
                    ThunderstormExtensionUpdateRow(installedExtension: installedExtension)
                }
                if installedExtension.isDevelopment, let source = installedExtension.sourceFolder {
                    DropletControlRow(
                        title: String(localized: "Developer folder"),
                        subtitle: (source.path as NSString).abbreviatingWithTildeInPath,
                        localizesTitle: false
                    ) {
                        Button(String(localized: "Show in Finder")) {
                            NSWorkspace.shared.activateFileViewerSelecting([source])
                        }
                    }
                }
                if configuration.needsHostedRedirect(installedExtension.id) {
                    DropletControlRow(
                        title: String(localized: "Sign-in not available"),
                        subtitle: String(localized: "This extension signs in through a page only Raycast can answer."),
                        localizesTitle: false
                    ) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    }
                }
            }

            if !signIns.isEmpty {
                DropletSettingsSection {
                    settingsSectionHeader("Signed in")
                } content: {
                    DropletSettingsCard {
                        ForEach(signIns) { signIn in
                            DropletControlRow(title: signIn.providerName, localizesTitle: false) {
                                Button(String(localized: "Sign out")) {
                                    ThunderstormExtensionOAuth.removeTokens(providerID: signIn.providerID, for: installedExtension)
                                    loadSignIns()
                                }
                            }
                        }
                    }
                }
            }

            if let aiDecision {
                DropletSettingsSection {
                    settingsSectionHeader("AI")
                } content: {
                    DropletSettingsCard {
                        DropletControlRow(
                            title: aiDecision == .allowed
                                ? String(localized: "Allowed to use AI")
                                : String(localized: "Not allowed to use AI"),
                            subtitle: aiDecision == .allowed
                                ? String(localized: "Its questions go to the models you set up in Vela AI.")
                                : String(localized: "Remove this answer to be asked again."),
                            localizesTitle: false
                        ) {
                            Button(String(localized: "Remove")) {
                                ThunderstormExtensionAI.forget(installedExtension.id)
                                loadAIDecision()
                            }
                        }
                    }
                }
            }

            let preferences = installedExtension.manifest.preferences ?? []
            if !preferences.isEmpty {
                DropletSettingsSection {
                    settingsSectionHeader("Preferences")
                } content: {
                    DropletSettingsCard {
                        ForEach(preferences, id: \.name) { preference in
                            ThunderstormExtensionPreferenceRow(installedExtension: installedExtension, preference: preference)
                        }
                    }
                }
            }

            Section {
                ForEach(installedExtension.launchableCommands, id: \.name) { command in
                    ThunderstormExtensionCommandLink(installedExtension: installedExtension, command: command)
                }
            } header: {
                Text(String(localized: "Commands"))
                    .onAppear {
                        loadSignIns()
                        loadAIDecision()
                    }
                    .onReceive(NotificationCenter.default.publisher(for: ThunderstormExtensionAI.didChange)) { _ in
                        loadAIDecision()
                    }
            } footer: {
                settingsFooterButtonBar {
                    Button(installedExtension.isDevelopment ? String(localized: "Remove…") : String(localized: "Uninstall…"), role: .destructive) {
                        confirmUninstall()
                    }
                }
            }
        }
    }

    private func loadSignIns() {
        signIns = ThunderstormExtensionOAuth.signIns(for: installedExtension)
    }

    private func loadAIDecision() {
        aiDecision = ThunderstormExtensionAI.decision(for: installedExtension.id)
    }

    private func confirmUninstall() {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Uninstall \(installedExtension.title)?")
        alert.informativeText = installedExtension.isDevelopment
            ? String(localized: "Its commands leave Vela. The folder itself stays where it is.")
            : String(localized: "Its commands leave Vela with their hotkeys and aliases, and its preferences, sign-ins and stored data are removed.")
        alert.addButton(withTitle: String(localized: "Uninstall"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        alert.buttons.first?.hasDestructiveAction = true
        DroppyNativeAlert.present(alert, for: NSApp.keyWindow) { response in
            guard response == .alertFirstButtonReturn else { return }
            ThunderstormExtensionStore.shared.uninstall(installedExtension)
            BuiltInDropletSettingsPages.goBack(from: .thunderstorm)
        }
    }
}

// MARK: - One command

private struct ThunderstormExtensionCommandPage: View {
    let installedExtension: ThunderstormInstalledExtension
    let command: ThunderstormExtensionManifest.Command
    @ObservedObject private var configuration = ThunderstormExtensionConfiguration.shared
    @ObservedObject private var entries = ThunderstormEntryStore.shared
    @ObservedObject private var background = ThunderstormExtensionBackground.shared

    private var entryID: String {
        ThunderstormEntryID.command(ThunderstormExtensionCommandProvider.commandID(installedExtension, command))
    }

    private var mode: String { command.mode ?? "view" }

    var body: some View {
        Group {
            DropletSettingsCard {
                DropletToggleRow(
                    title: String(localized: "Turned on"),
                    subtitle: command.description ?? "",
                    localizesTitle: false,
                    localizesInfoTip: false,
                    isOn: Binding(
                        get: { configuration.isCommandEnabled(installedExtension, command) },
                        set: { configuration.setCommandEnabled($0, installedExtension, command) }
                    )
                )
                DropletToggleRow(
                    title: String(localized: "Show in search"),
                    subtitle: String(localized: "Hidden, it still runs from its alias and hotkey."),
                    localizesTitle: false,
                    localizesInfoTip: false,
                    isOn: Binding(
                        get: { !entries.isHidden(entryID) },
                        set: { entries.setHidden(!$0, for: entryID, title: command.title) }
                    )
                )
                LabeledContent {
                    SettingsInlineEditField(
                        value: entries.alias(for: entryID) ?? "",
                        prompt: String(localized: "Alias"),
                        width: 160,
                        accessibilityTitle: String(localized: "Alias")
                    ) { text in
                        setAlias(text)
                    }
                } label: {
                    Text(String(localized: "Alias"))
                }
                LabeledContent {
                    HStack(spacing: 8) {
                        if let hotkey = entries.hotkey(for: entryID) {
                            Text(verbatim: hotkey.description).foregroundStyle(.secondary)
                        }
                        Button(entries.hotkey(for: entryID) == nil ? String(localized: "Set hotkey…") : String(localized: "Change hotkey…")) {
                            ThunderstormHotkeyNavigation.open(entryID: entryID, title: command.title)
                        }
                    }
                } label: {
                    Text(String(localized: "Hotkey"))
                }
            }

            if mode == "menu-bar" {
                DropletSettingsCard {
                    DropletToggleRow(
                        title: String(localized: "Show in Command Center"),
                        subtitle: refreshNote,
                        localizesTitle: false,
                        localizesInfoTip: false,
                        isOn: Binding(
                            get: { configuration.showsInMenuBar(installedExtension.id, command.name) },
                            set: { shows in
                                if shows {
                                    ThunderstormExtensionMenuBar.shared.activate(installedExtension, command, launchType: .background)
                                } else {
                                    ThunderstormExtensionMenuBar.shared.hide(installedExtension, command)
                                }
                            }
                        )
                    )
                }
            }

            if mode == "no-view", command.intervalSeconds != nil {
                DropletSettingsCard {
                    DropletToggleRow(
                        title: String(localized: "Run in the background"),
                        subtitle: backgroundNote,
                        localizesTitle: false,
                        localizesInfoTip: false,
                        isOn: Binding(
                            get: { configuration.runsInBackground(installedExtension.id, command.name) },
                            set: { configuration.setRunsInBackground($0, installedExtension.id, command.name) }
                        )
                    )
                }
            }

            let preferences = command.preferences ?? []
            if !preferences.isEmpty {
                DropletSettingsSection {
                    settingsSectionHeader("Preferences")
                } content: {
                    DropletSettingsCard {
                        ForEach(preferences, id: \.name) { preference in
                            ThunderstormExtensionPreferenceRow(installedExtension: installedExtension, preference: preference)
                        }
                    }
                }
            }
        }
    }

    private var intervalText: String? {
        guard let seconds = command.intervalSeconds else { return nil }
        let formatter = DateComponentsFormatter()
        formatter.unitsStyle = .full
        formatter.allowedUnits = [.day, .hour, .minute]
        formatter.maximumUnitCount = 2
        return formatter.string(from: seconds)
    }

    private var refreshNote: String {
        guard let interval = intervalText else { return String(localized: "A tile that refreshes when you press it.") }
        return String(localized: "A tile that refreshes every \(interval), and when you press it.")
    }

    private var backgroundNote: String {
        let state = background.states[ThunderstormExtensionBackground.key(installedExtension.id, command.name)]
        if let error = state?.lastError.flatMap({ Self.firstLine(of: $0) }) {
            return String(localized: "The last run failed: \(error)")
        }
        guard let interval = intervalText else { return "" }
        return String(localized: "Every \(interval), quietly, without a window.")
    }

    /// A failed run's error as one line for the info tip: its first line
    /// that says something, spaces collapsed, cut at a readable length (the
    /// rest is a stack trace).
    private static func firstLine(of error: String) -> String? {
        guard let line = error.split(whereSeparator: \.isNewline).lazy
            .map({ $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") })
            .first(where: { !$0.isEmpty }) else { return nil }
        return line.count > 120 ? String(line.prefix(119)) + "…" : line
    }

    private func setAlias(_ text: String) {
        let result = entries.setAlias(text, for: entryID, title: command.title)
        guard case .conflict(let owner) = result else { return }
        let ownerTitle = ThunderstormEntryResolver.title(for: owner)
        Task {
            let takeOver = await DroppyNativeAlert.confirm(
                title: String(localized: "\u{201C}\(text)\u{201D} is the alias of \(ownerTitle)"),
                message: String(localized: "Give it to \(command.title) instead?"),
                actionButtonTitle: String(localized: "Use for this"),
                style: .informational
            )
            if takeOver {
                entries.setAlias(text, for: entryID, title: command.title, takingOver: true)
            }
        }
    }
}

// MARK: - A store listing

private struct ThunderstormStoreListingPage: View {
    let listingID: String
    @ObservedObject private var browser = ThunderstormExtensionStoreBrowser.shared
    @ObservedObject private var store = ThunderstormExtensionStore.shared

    var body: some View {
        if let listing = browser.listing(id: listingID) {
            content(listing)
        } else {
            DropletSettingsCard {
                Text(String(localized: "This listing is no longer in the store."))
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private func content(_ listing: ThunderstormStoreListing) -> some View {
        DropletSettingsCard {
            LabeledContent {
                if store.installing.contains(listing.id) {
                    ProgressView().controlSize(.small)
                } else if store.isInstalled(listing) {
                    Text(String(localized: "Installed")).foregroundStyle(.secondary)
                } else {
                    Button(String(localized: "Install")) {
                        Task { await ThunderstormExtensionInstallFlow.install(listing) }
                    }
                    .buttonStyle(.borderedProminent)
                }
            } label: {
                HStack(spacing: 12) {
                    ThunderstormStoreListingIcon(url: listing.iconURL, side: 40)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: listing.title).font(.headline)
                        Text(verbatim: ThunderstormStoreListingRow.subtitle(listing))
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        if let categories = listing.categories, !categories.isEmpty {
                            Text(verbatim: categories.joined(separator: ", "))
                                .font(.caption)
                                .foregroundStyle(.tertiary)
                        }
                    }
                }
            }
            if let description = listing.description, !description.isEmpty {
                Text(verbatim: description)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let source = listing.source_url.flatMap(URL.init(string:)) {
                LabeledContent {
                    Link(String(localized: "View source"), destination: source)
                } label: {
                    Text(String(localized: "Source"))
                }
            }
        }

        let screenshots = listing.screenshotURLs
        if !screenshots.isEmpty {
            DropletSettingsSection {
                settingsSectionHeader("Screenshots")
            } content: {
                DropletSettingsCard {
                    ScrollView(.horizontal, showsIndicators: true) {
                        HStack(spacing: 10) {
                            ForEach(screenshots, id: \.self) { url in
                                // Cached in memory and on disk, decoded at
                                // the height it is shown.
                                CachedAsyncImage(url: url, drawnSize: .height(200)) { image in
                                    image.resizable().interpolation(.high).scaledToFit()
                                } placeholder: {
                                    RoundedRectangle(cornerRadius: 8).fill(.quaternary)
                                }
                                .frame(height: 200)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
        }

        let commands = listing.commands ?? []
        if !commands.isEmpty {
            DropletSettingsSection {
                settingsSectionHeader("Commands")
            } content: {
                DropletSettingsCard {
                    ForEach(commands, id: \.name) { command in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(verbatim: command.title)
                            if let description = command.description, !description.isEmpty {
                                Text(verbatim: description)
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
        }
    }
}

// MARK: - Custom icon

private struct ThunderstormExtensionIconPicker: View {
    let extensionID: String
    @ObservedObject private var configuration = ThunderstormExtensionConfiguration.shared
    @State private var symbol = "puzzlepiece.extension.fill"
    @State private var color = "blue"

    private static let symbols = [
        "puzzlepiece.extension.fill", "bolt.fill", "star.fill", "heart.fill", "bookmark.fill", "flag.fill",
        "bell.fill", "tag.fill", "folder.fill", "doc.text.fill", "paperplane.fill", "tray.full.fill",
        "calendar", "clock.fill", "timer", "checklist", "list.bullet", "magnifyingglass",
        "globe", "link", "cloud.fill", "terminal.fill", "chevron.left.forwardslash.chevron.right", "hammer.fill",
        "music.note", "play.fill", "camera.fill", "photo.fill", "paintbrush.fill", "sparkles",
        "cart.fill", "creditcard.fill", "chart.bar.fill", "lightbulb.fill", "gamecontroller.fill", "house.fill",
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(30), spacing: 6), count: 9), spacing: 6) {
                ForEach(Self.symbols, id: \.self) { name in
                    Button {
                        symbol = name
                        apply()
                    } label: {
                        Image(systemName: name)
                            .frame(width: 30, height: 30)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(name == symbol ? Color.accentColor.opacity(0.25) : Color.clear)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            HStack(spacing: 8) {
                ForEach(ThunderstormExtensionCustomIcon.colorNames, id: \.self) { name in
                    Button {
                        color = name
                        apply()
                    } label: {
                        Circle()
                            .fill(Color(nsColor: ThunderstormExtensionCustomIcon.color(named: name)))
                            .frame(width: 18, height: 18)
                            .overlay(Circle().strokeBorder(Color.primary.opacity(name == color ? 0.8 : 0), lineWidth: 2))
                    }
                    .buttonStyle(.plain)
                }
            }
            HStack {
                Image(nsImage: ThunderstormExtensionCustomIcon(symbol: symbol, color: color).image(side: 40))
                Spacer()
                Button(String(localized: "Use original")) {
                    configuration.setCustomIcon(nil, for: extensionID)
                }
                .disabled(configuration.customIcon(extensionID) == nil)
            }
        }
        .padding(14)
        .frame(width: 330)
        .onAppear {
            if let current = configuration.customIcon(extensionID) {
                symbol = current.symbol
                color = current.color
            }
        }
    }

    private func apply() {
        configuration.setCustomIcon(ThunderstormExtensionCustomIcon(symbol: symbol, color: color), for: extensionID)
    }
}

// MARK: - Preferences

private struct ThunderstormExtensionPreferenceRow: View {
    let installedExtension: ThunderstormInstalledExtension
    let preference: ThunderstormExtensionPreference

    @State private var text = ""
    @State private var isOn = false
    @State private var loaded = false

    var body: some View {
        Group {
            switch preference.type {
            case "checkbox":
                DropletToggleRow(
                    title: preference.label ?? preference.displayTitle,
                    subtitle: preference.description ?? "",
                    localizesTitle: false,
                    localizesInfoTip: false,
                    isOn: Binding(get: { isOn }, set: { isOn = $0; save(.bool($0)) })
                )
            case "dropdown":
                DropletControlRow(
                    title: preference.displayTitle,
                    infoTip: preference.description,
                    localizesTitle: false,
                    localizesInfoTip: false
                ) {
                    Picker("", selection: Binding(get: { text }, set: { text = $0; save(.string($0)) })) {
                        ForEach(preference.data ?? [], id: \.self) { option in
                            Text(verbatim: option.title ?? option.value ?? "").tag(option.value ?? "")
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
            case "file", "directory", "appPicker":
                DropletControlRow(
                    title: preference.displayTitle,
                    infoTip: preference.description,
                    localizesTitle: false,
                    localizesInfoTip: false
                ) {
                    HStack(spacing: 8) {
                        if !text.isEmpty {
                            Text(verbatim: (text as NSString).abbreviatingWithTildeInPath)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                        Button(String(localized: "Choose…")) { choosePath() }
                    }
                }
            default:
                DropletControlRow(
                    title: preference.displayTitle + (preference.required == true ? " *" : ""),
                    infoTip: preference.description,
                    localizesTitle: false,
                    localizesInfoTip: false
                ) {
                    Group {
                        if preference.type == "password" {
                            SecureField(preference.placeholder ?? "", text: textBinding)
                        } else {
                            TextField(preference.placeholder ?? "", text: textBinding)
                        }
                    }
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 220)
                }
            }
        }
        .onAppear(perform: load)
    }

    private var textBinding: Binding<String> {
        Binding(get: { text }, set: { text = $0; save(.string($0)) })
    }

    private func load() {
        guard !loaded else { return }
        loaded = true
        let value = ThunderstormExtensionPreferences.value(preference, in: installedExtension)
        text = value.string ?? ""
        isOn = value.bool ?? (value.string == "true")
    }

    private func save(_ value: ThunderstormJSON) {
        ThunderstormExtensionPreferences.setValue(value, for: preference, in: installedExtension)
    }

    private func choosePath() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = preference.type != "directory"
        panel.canChooseDirectories = preference.type == "directory"
        panel.allowsMultipleSelection = false
        if preference.type == "appPicker" {
            panel.directoryURL = URL(fileURLWithPath: "/Applications")
            panel.allowedContentTypes = [.application]
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        text = url.path
        save(.string(url.path))
    }
}
