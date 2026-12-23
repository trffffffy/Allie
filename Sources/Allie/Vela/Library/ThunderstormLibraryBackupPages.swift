import DroppyKit
//
//  ThunderstormLibraryBackupPages.swift
//  Droppy
//
//  Backing up and bringing in, where the user does it: Thunderstorm's
//  Backup page in Settings (what a backup holds, Export, Import, Import from
//  Raycast, the readable copy), the Import page a chosen file opens on (what
//  the file holds, ticked, then a summary of what each part did), and the
//  launcher's "Export Thunderstorm Backup", "Import Thunderstorm Backup" and
//  "Import Raycast Settings" commands. Native Form sections throughout
//  (`ThunderstormSettingsPages`); every question is the glass dialog.
//

import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

// MARK: - The flows

/// Export, and choosing what to import, from Settings or from the launcher.
@MainActor
final class ThunderstormBackupFlows: ObservableObject {
    static let shared = ThunderstormBackupFlows()

    /// What the last export or choice did, for the Backup page.
    @Published private(set) var message: String?
    @Published private(set) var isWorking = false

    private init() {}

    /// Writes the categories ticked on the Backup page to a file the user
    /// picks.
    func export(fromLauncher: Bool) async {
        guard !isWorking else { return }
        isWorking = true
        defer { isWorking = false }
        let ids = ThunderstormLibraryBackup.chosenForExport
        guard !ids.isEmpty else {
            report(String(localized: "Tick at least one part to back up."), fromLauncher: fromLauncher, failed: true)
            return
        }
        let panel = NSSavePanel()
        panel.title = String(localized: "Export Vela Backup")
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.nameFieldStringValue = Self.suggestedFileName()
        guard let url = await ThunderstormBackupPanels.choose(panel) else { return }
        guard let data = ThunderstormLibraryBackup.makeFile(categories: ids) else {
            report(String(localized: "The backup could not be written."), fromLauncher: fromLauncher, failed: true)
            return
        }
        do {
            try data.write(to: url, options: .atomic)
            report(String(localized: "Saved to \(url.lastPathComponent)."), fromLauncher: fromLauncher, failed: false)
        } catch {
            report(error.localizedDescription, fromLauncher: fromLauncher, failed: true)
        }
    }

    /// Asks for a backup (or a plain quicklinks or snippets file) and opens
    /// the Import page on it.
    func chooseBackup(fromLauncher: Bool) async {
        guard !isWorking else { return }
        let panel = NSOpenPanel()
        panel.title = String(localized: "Import Vela Backup")
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard let url = await ThunderstormBackupPanels.choose(panel) else { return }
        isWorking = true
        let data = await Task.detached(priority: .userInitiated) { try? Data(contentsOf: url) }.value
        isWorking = false
        guard let data, let document = ThunderstormLibraryBackup.document(from: data, sourceName: url.lastPathComponent) else {
            report(
                String(localized: "This file is not a library backup or an export Vela can read."),
                fromLauncher: fromLauncher,
                failed: true
            )
            return
        }
        message = nil
        ThunderstormBackupImportSession.shared.review(document)
        openImportPage(fromLauncher: fromLauncher)
    }

    /// Asks for a Raycast export and opens the Import page, where its
    /// passphrase is typed.
    func chooseRaycastExport(fromLauncher: Bool) async {
        guard !isWorking else { return }
        let panel = NSOpenPanel()
        panel.title = String(localized: "Import from Raycast")
        panel.allowedContentTypes = [UTType(filenameExtension: ThunderstormRaycastConfigImport.fileExtension) ?? .data]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        guard let url = await ThunderstormBackupPanels.choose(panel) else { return }
        message = nil
        ThunderstormBackupImportSession.shared.askForPassphrase(file: url)
        openImportPage(fromLauncher: fromLauncher)
    }

    private func openImportPage(fromLauncher: Bool) {
        let title = String(localized: "Import")
        if fromLauncher {
            AppDelegate.openVelaSettingsPage(pageID: ThunderstormBackupImportPage.pageID, title: title)
        } else {
            BuiltInDropletSettingsPages.open(.thunderstorm, page: ThunderstormBackupImportPage.pageID, title: title)
        }
    }

    private func report(_ text: String, fromLauncher: Bool, failed: Bool) {
        message = text
        guard fromLauncher else { return }
        if failed {
            ThunderstormStatus.failure(text)
        } else {
            ThunderstormStatus.success(text)
        }
    }

    private static func suggestedFileName() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd"
        return "Vela Backup \(formatter.string(from: Date())).json"
    }
}

/// Save and open panels without a nested modal loop: a SwiftUI button's
/// action finishes while the panel is up.
@MainActor
enum ThunderstormBackupPanels {
    static func choose(_ panel: NSSavePanel) async -> URL? {
        NSApp.activate(ignoringOtherApps: true)
        let response: NSApplication.ModalResponse = await withOneShotContinuation { completion in
            panel.begin { response in
                completion.resume(returning: response)
            }
            // Settings belongs to an accessory app: keep the panel in front.
            panel.orderFrontRegardless()
            panel.makeKey()
        }
        return response == .OK ? panel.url : nil
    }
}

// MARK: - An import

/// The import the Import page shows: the file chosen, what it holds, what
/// is ticked, and once it ran, what each part did.
@MainActor
final class ThunderstormBackupImportSession: ObservableObject {
    static let shared = ThunderstormBackupImportSession()

    enum Phase: Equatable {
        case empty
        /// A Raycast export, waiting for its passphrase.
        case locked
        case unlocking
        case review
        case importing
        case done
    }

    /// One category the file holds.
    struct Row: Identifiable, Equatable {
        let id: String
        let title: String
        let count: Int
        let runsCode: Bool
        let replaces: Bool
    }

    @Published private(set) var phase: Phase = .empty
    @Published private(set) var sourceName = ""
    @Published private(set) var sourceDetail = ""
    @Published private(set) var rows: [Row] = []
    @Published var selected: Set<String> = []
    @Published private(set) var notes: [String] = []
    /// Parts a newer Droppy wrote that this one does not know.
    @Published private(set) var unknownCount = 0
    @Published private(set) var error: String?
    @Published private(set) var summary: [ThunderstormBackupSummaryLine] = []

    private var document: ThunderstormBackupDocument?
    private var lockedFile: URL?
    private var work: Task<Void, Never>?
    private var operationID = UUID()

    private init() {}

    func review(_ document: ThunderstormBackupDocument) {
        cancelWork()
        self.document = document
        lockedFile = nil
        sourceName = document.sourceName
        sourceDetail = Self.detail(of: document)
        notes = document.notes
        unknownCount = ThunderstormLibraryBackup.unknownCategories(in: document).count
        rows = ThunderstormLibraryBackup.allCategories.compactMap { category in
            guard let payload = document.payloads[category.id] else { return nil }
            let count = category.count(payload)
            guard count > 0 else { return nil }
            return Row(
                id: category.id,
                title: category.title(),
                count: count,
                runsCode: category.runsCode,
                replaces: category.replacesOnImport
            )
        }
        // Everything ticked, except a part that replaces what this Mac
        // already has (learned ranking): that one waits to be asked for.
        selected = Set(rows.filter { row in
            guard row.replaces, let category = ThunderstormLibraryBackup.category(row.id) else { return true }
            return ThunderstormLibraryBackup.localCount(of: category) == 0
        }.map { $0.id })
        error = nil
        summary = []
        phase = .review
    }

    func askForPassphrase(file: URL) {
        cancelWork()
        document = nil
        lockedFile = file
        sourceName = file.lastPathComponent
        sourceDetail = String(localized: "Raycast export")
        rows = []
        selected = []
        notes = []
        unknownCount = 0
        error = nil
        summary = []
        phase = .locked
    }

    /// Unlocks the Raycast export with `passphrase`, used for this attempt
    /// only and kept nowhere.
    func unlock(passphrase: String) {
        guard phase == .locked, let file = lockedFile, !passphrase.isEmpty else { return }
        phase = .unlocking
        error = nil
        let name = sourceName
        let operation = UUID()
        operationID = operation
        work = Task { @MainActor [weak self] in
            let result: Result<ThunderstormRaycastScan, Error> = await Task.detached(priority: .userInitiated) {
                Result { try ThunderstormRaycastConfigImport.scan(file: file, passphrase: passphrase) }
            }.value
            guard let self, !Task.isCancelled, self.operationID == operation,
                  self.phase == .unlocking, self.lockedFile == file else { return }
            switch result {
            case .success(let scan):
                if let document = ThunderstormRaycastConfigImport.document(from: scan, fileName: name) {
                    self.review(document)
                } else {
                    self.error = String(localized: "This export holds nothing Vela can bring in.")
                    self.phase = .locked
                }
            case .failure(let failure):
                // A wrong passphrase says so (`ClipboardImportReader.ImportError`).
                self.error = failure.localizedDescription
                self.phase = .locked
            }
        }
    }

    func runImport() {
        guard phase == .review, let document else { return }
        let chosen = selected.intersection(Set(rows.map { $0.id }))
        guard !chosen.isEmpty else { return }
        let code = rows.filter { chosen.contains($0.id) && $0.runsCode }
        let operation = UUID()
        operationID = operation
        phase = .importing
        work = Task { @MainActor [weak self] in
            guard let self, !Task.isCancelled, self.operationID == operation else { return }
            var ids = chosen
            if !code.isEmpty {
                let confirmed = await ThunderstormBackupImportSession.confirmCommands(code)
                guard !Task.isCancelled, self.operationID == operation else { return }
                if !confirmed { ids.subtract(code.map { $0.id }) }
            }
            guard !ids.isEmpty else {
                self.phase = .review
                return
            }
            let summary = await ThunderstormLibraryBackup.restore(document, categories: ids)
            guard !Task.isCancelled, self.operationID == operation else { return }
            self.summary = summary
            self.document = nil
            self.phase = .done
        }
    }

    private func cancelWork() {
        work?.cancel()
        work = nil
        operationID = UUID()
    }

    func reset() {
        cancelWork()
        document = nil
        lockedFile = nil
        rows = []
        selected = []
        notes = []
        summary = []
        error = nil
        phase = .empty
    }

    /// The warning before commands that run in the user's shell come in.
    /// Return and Escape both leave them out.
    private static func confirmCommands(_ rows: [Row]) async -> Bool {
        let count = rows.reduce(0) { $0 + $1.count }
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Import commands that run in your shell?")
        alert.informativeText = String(localized: "This file holds \(count) shell commands and scripts. They run with your account's access, so bring them in only from a backup you trust.")
        alert.droppySymbol = "terminal"
        alert.addButton(withTitle: String(localized: "Import them"))
        alert.addButton(withTitle: String(localized: "Leave them out"))
        return await DroppyNativeAlert.askWithSafeDefault(alert) == .alertFirstButtonReturn
    }

    private static func detail(of document: ThunderstormBackupDocument) -> String {
        if document.source == .raycast { return String(localized: "Raycast export") }
        guard let created = document.created else { return "" }
        let date = created.formatted(date: .abbreviated, time: .shortened)
        if let version = document.droppyVersion {
            return String(localized: "Made \(date) with Allie \(version)")
        }
        return String(localized: "Made \(date)")
    }
}

// MARK: - The Backup page

struct ThunderstormBackupPage: View {
    static let backupAnchor = "droplet-thunderstorm-backup"
    static let raycastAnchor = "droplet-thunderstorm-raycast-import"
    static let mirrorAnchor = "droplet-thunderstorm-backup-mirror"

    @ObservedObject private var flows = ThunderstormBackupFlows.shared
    @ObservedObject private var mirror = ThunderstormBackupMirror.shared
    @State private var rows: [Row] = []
    @State private var chosen: Set<String> = []

    private struct Row: Identifiable {
        let id: String
        let title: String
        let count: Int
    }

    var body: some View {
        Group {
            Section {
                LabeledContent {
                    HStack(spacing: 8) {
                        Button(String(localized: "Import…")) {
                            Task { await ThunderstormBackupFlows.shared.chooseBackup(fromLauncher: false) }
                        }
                        Button(String(localized: "Export…")) {
                            Task { await ThunderstormBackupFlows.shared.export(fromLauncher: false) }
                        }
                        .disabled(chosen.isEmpty)
                    }
                    .disabled(flows.isWorking)
                } label: {
                    Text("Back up and restore")
                    Text(verbatim: flows.message ?? String(localized: "One file for this Mac or another one."))
                }
                .settingsSearchAnchor(Self.backupAnchor)
                LabeledContent {
                    Button(String(localized: "Choose export…")) {
                        Task { await ThunderstormBackupFlows.shared.chooseRaycastExport(fromLauncher: false) }
                    }
                    .disabled(flows.isWorking)
                } label: {
                    Text("Import from Raycast")
                    Text("Quicklinks, snippets, aliases, hotkeys, favorites and clipboard history.")
                }
                .settingsSearchAnchor(Self.raycastAnchor)
            } header: {
                settingsSectionNote("Never passwords, keys, extensions or a switch only you turn on.")
            }
            .onAppear(perform: reload)

            Section {
                ForEach(rows) { row in
                    Toggle(isOn: binding(for: row.id)) {
                        Text(verbatim: row.title)
                        Text(verbatim: String(localized: "\(row.count) on this Mac"))
                    }
                }
            } header: {
                VStack(alignment: .leading, spacing: 2) {
                    settingsSectionHeader("In a backup")
                    settingsSectionNote("An import adds to what you have and removes nothing.")
                }
            }

            Section {
                DropletToggleRow(
                    title: String(localized: "Keep a readable copy"),
                    subtitle: String(localized: "A JSON file of your library and settings, rewritten when they change."),
                    localizesTitle: false,
                    localizesInfoTip: false,
                    isOn: Binding(
                        get: { mirror.isOn },
                        set: { isOn in
                            if isOn {
                                Task { await ThunderstormBackupMirror.shared.chooseFolder() }
                            } else {
                                ThunderstormBackupMirror.shared.setFolder(nil)
                            }
                        }
                    )
                )
                .settingsSearchAnchor(Self.mirrorAnchor)
                if let folder = mirror.folder {
                    LabeledContent {
                        Button(String(localized: "Choose…")) {
                            Task { await ThunderstormBackupMirror.shared.chooseFolder() }
                        }
                    } label: {
                        Text("Folder")
                        Text(verbatim: mirror.lastError ?? (folder.path as NSString).abbreviatingWithTildeInPath)
                    }
                }
            }
        }
    }

    private func binding(for id: String) -> Binding<Bool> {
        Binding(
            get: { chosen.contains(id) },
            set: { isOn in
                if isOn { chosen.insert(id) } else { chosen.remove(id) }
                ThunderstormLibraryBackup.setChosenForExport(isOn, categoryID: id)
            }
        )
    }

    private func reload() {
        rows = ThunderstormLibraryBackup.allCategories.map { category in
            Row(id: category.id, title: category.title(), count: ThunderstormLibraryBackup.localCount(of: category))
        }
        chosen = ThunderstormLibraryBackup.chosenForExport
    }
}

// MARK: - The Import page

struct ThunderstormBackupImportPage: View {
    static let pageID = "backup:import"

    @ObservedObject private var session = ThunderstormBackupImportSession.shared
    @State private var passphrase = ""

    var body: some View {
        Group {
            switch session.phase {
            case .empty:
                Section {
                    Text("Choose a backup or a Raycast export on the Backup page.")
                        .foregroundStyle(.secondary)
                }
            case .locked, .unlocking:
                unlockSection
            case .review:
                sourceSection
                choiceSection
                if !session.notes.isEmpty || session.unknownCount > 0 {
                    notesSection
                }
            case .importing:
                sourceSection
                Section {
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text("Importing…")
                    }
                }
            case .done:
                summarySection
            }
        }
    }

    private var sourceSection: some View {
        Section {
            LabeledContent {
                EmptyView()
            } label: {
                Text(verbatim: session.sourceName)
                if !session.sourceDetail.isEmpty {
                    Text(verbatim: session.sourceDetail)
                }
            }
        }
    }

    private var unlockSection: some View {
        Section {
            LabeledContent {
                EmptyView()
            } label: {
                Text(verbatim: session.sourceName)
                Text("Raycast export")
            }
            SecureField(String(localized: "Export passphrase"), text: $passphrase)
                .disabled(session.phase == .unlocking)
                .onSubmit(unlock)
        } header: {
            settingsSectionNote("Type the passphrase you chose when you exported from Raycast.")
        } footer: {
            settingsFooterButtonBar {
                if session.phase == .unlocking {
                    ProgressView()
                        .controlSize(.small)
                } else if let error = session.error {
                    Text(verbatim: error)
                        .font(.subheadline)
                        .foregroundStyle(.red)
                        .lineLimit(2)
                }
            } buttons: {
                Button(String(localized: "Cancel"), action: close)
                Button(String(localized: "Unlock"), action: unlock)
                    .disabled(passphrase.isEmpty || session.phase == .unlocking)
            }
        }
    }

    private var choiceSection: some View {
        Section {
            ForEach(session.rows) { row in
                Toggle(isOn: binding(for: row.id)) {
                    Text(verbatim: row.title)
                    Text(verbatim: row.replaces
                        ? String(localized: "Replaces what this Mac learned.")
                        : String(localized: "\(row.count) in this file"))
                }
            }
        } header: {
            VStack(alignment: .leading, spacing: 2) {
                settingsSectionHeader("Bring in")
                settingsSectionNote("Adds to your library; settings and learned ranking replace this Mac's.")
            }
        } footer: {
            settingsFooterButtonBar {
                Button(String(localized: "Cancel"), action: close)
                Button(String(localized: "Import")) {
                    ThunderstormBackupImportSession.shared.runImport()
                }
                .disabled(session.selected.isEmpty)
            }
        }
    }

    private var notesSection: some View {
        Section {
            ForEach(session.notes, id: \.self) { note in
                Text(verbatim: note)
                    .foregroundStyle(.secondary)
            }
            if session.unknownCount > 0 {
                Text("Parts made by a newer Allie stay out until you update.")
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var summarySection: some View {
        Section {
            ForEach(session.summary) { line in
                LabeledContent {
                    EmptyView()
                } label: {
                    Text(verbatim: line.title)
                    Text(verbatim: line.outcome.summary)
                }
            }
        } header: {
            settingsSectionNote("What each part brought in.")
        } footer: {
            settingsFooterButtonBar {
                Button(String(localized: "Done"), action: close)
            }
        }
    }

    private func binding(for id: String) -> Binding<Bool> {
        Binding(
            get: { session.selected.contains(id) },
            set: { isOn in
                if isOn {
                    ThunderstormBackupImportSession.shared.selected.insert(id)
                } else {
                    ThunderstormBackupImportSession.shared.selected.remove(id)
                }
            }
        )
    }

    private func unlock() {
        let typed = passphrase
        passphrase = ""
        ThunderstormBackupImportSession.shared.unlock(passphrase: typed)
    }

    private func close() {
        passphrase = ""
        ThunderstormBackupImportSession.shared.reset()
        BuiltInDropletSettingsPages.goBack(from: .thunderstorm)
    }
}

// MARK: - Launcher commands

/// "Export Thunderstorm Backup", "Import Thunderstorm Backup" and "Import
/// Raycast Settings": catalog commands, so each can have a hotkey, an alias
/// and a place in favourites like any other.
@MainActor
final class ThunderstormBackupCommandProvider: ThunderstormLibraryProvider {
    static let shared = ThunderstormBackupCommandProvider()
    let commandPrefix = "backup"

    static let exportCommandID = "backup:export"
    static let importCommandID = "backup:import"
    static let importRaycastCommandID = "backup:importRaycast"

    private init() {}

    var commandDescriptors: [ThunderstormCommandDescriptor] {
        [
            ThunderstormCommandDescriptor(
                id: Self.exportCommandID,
                title: String(localized: "Export Vela Backup"),
                subtitle: String(localized: "Backup"),
                detail: String(localized: "Save your library and settings to a file"),
                symbolName: "square.and.arrow.up",
                keywords: ["backup", "back up", "export", "save library", "settings"],
                rankingBias: 12
            ),
            ThunderstormCommandDescriptor(
                id: Self.importCommandID,
                title: String(localized: "Import Vela Backup"),
                subtitle: String(localized: "Backup"),
                detail: String(localized: "Bring in a backup from this Mac or another one"),
                symbolName: "square.and.arrow.down",
                keywords: ["backup", "import", "restore", "library"],
                rankingBias: 12
            ),
            ThunderstormCommandDescriptor(
                id: Self.importRaycastCommandID,
                title: String(localized: "Import Raycast Settings"),
                subtitle: String(localized: "Backup"),
                detail: String(localized: "Quicklinks, snippets, hotkeys and more from a Raycast export"),
                symbolName: "square.and.arrow.down.on.square",
                keywords: ["raycast", "rayconfig", "import", "migrate", "switch"],
                rankingBias: 10
            ),
        ]
    }

    /// Each runs once the launcher is out of the way: a panel asks where,
    /// and an import goes on in Settings.
    func action(for commandID: String) -> (@MainActor @Sendable () -> Void)? {
        switch commandID {
        case Self.exportCommandID:
            return { Task { await ThunderstormBackupFlows.shared.export(fromLauncher: true) } }
        case Self.importCommandID:
            return { Task { await ThunderstormBackupFlows.shared.chooseBackup(fromLauncher: true) } }
        case Self.importRaycastCommandID:
            return { Task { await ThunderstormBackupFlows.shared.chooseRaycastExport(fromLauncher: true) } }
        default:
            return nil
        }
    }
}
