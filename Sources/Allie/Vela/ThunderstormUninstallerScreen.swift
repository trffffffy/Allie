import DroppyKit
//
//  ThunderstormUninstallerScreen.swift
//  Droppy
//
//  The uninstaller's two screens in the launcher (`ThunderstormUninstaller`):
//
//  - The review: the app and every leftover file the shared uninstaller
//    (`AppUninstallScanner`) found, each with a checkbox, its size and its
//    folder, the total of what is checked counting up as sizes
//    come in, and a filter field. ↑ ↓ move, Space checks or unchecks, Return
//    asks once and moves the checked items to the Trash.
//  - The chooser: the apps in the Applications folders, for "Uninstall
//    App…" and a hotkey or link to the uninstaller (registered as the
//    "uninstaller" screen). Return opens the review for the highlighted app.
//

import AppKit
import Combine
import SwiftUI

// MARK: - The review

@MainActor
final class ThunderstormUninstallReviewScreen: ThunderstormScreen {
    static let screenID = "uninstaller.review"

    let review: ThunderstormUninstallReview
    private var reviewObserver: AnyCancellable?

    init(appURL: URL) {
        review = ThunderstormUninstallReview(appURL: appURL)
        let name = appURL.deletingPathExtension().lastPathComponent
        super.init(
            id: Self.screenID,
            title: String(localized: "Uninstall \(name)"),
            symbolName: "trash",
            searchPlaceholder: String(localized: "Filter files…")
        )
        // The header, the footer and the ⌘K menu follow the review.
        reviewObserver = review.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
    }

    override func makeBody() -> AnyView {
        AnyView(ThunderstormUninstallReviewView(review: review))
    }

    override func queryDidChange(_ query: String) {
        review.filter = query
    }

    override func didAppear() {
        review.start()
    }

    override func willDisappear() {
        review.cancel()
    }

    override func handleKey(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if ThunderstormKeyChord.nextRow.matches(event) || (event.keyCode == 125 && modifiers.isEmpty) {
            review.moveHighlight(by: 1)
            return true
        }
        if ThunderstormKeyChord.previousRow.matches(event) || (event.keyCode == 126 && modifiers.isEmpty) {
            review.moveHighlight(by: -1)
            return true
        }
        // Space checks the highlighted row while nothing is typed; with a
        // filter, Space types.
        if event.keyCode == 49, modifiers.isEmpty, query.isEmpty, let id = review.highlightedID {
            review.toggle(id)
            return true
        }
        return false
    }

    override var primaryAction: ThunderstormMenuItem? {
        ThunderstormMenuItem(
            id: "uninstall",
            title: String(localized: "Move to Trash"),
            symbolName: "trash",
            isDestructive: true,
            isEnabled: !review.isScanning && !review.isRemoving && !review.selectedItems.isEmpty
        ) { [weak self] in
            self?.confirmAndRemove()
        }
    }

    override var actionsTitle: String? {
        review.highlightedItem?.displayName ?? review.appName
    }

    override var actions: [ThunderstormMenuItem] {
        var items: [ThunderstormMenuItem] = []
        if let item = review.highlightedItem {
            let isChecked = review.selected.contains(item.id)
            items.append(ThunderstormMenuItem(
                id: "toggleItem",
                title: isChecked ? String(localized: "Leave Out") : String(localized: "Include"),
                symbolName: isChecked ? "circle" : "checkmark.circle",
                shortcut: [String(localized: "Space")],
                isEnabled: item.isSelectable && !review.isRemoving
            ) { [weak self] in
                self?.review.toggle(item.id)
            })
            let url = item.url
            items.append(ThunderstormMenuItem(
                id: "reveal",
                title: String(localized: "Show in Finder"),
                symbolName: "folder"
            ) {
                NSWorkspace.shared.activateFileViewerSelecting([url])
            })
        }
        items.append(ThunderstormMenuItem(
            id: "selectAll",
            title: String(localized: "Select All"),
            symbolName: "checklist.checked",
            startsSection: !items.isEmpty,
            isEnabled: !review.isRemoving
        ) { [weak self] in
            self?.review.selectAll(true)
        })
        items.append(ThunderstormMenuItem(
            id: "deselectAll",
            title: String(localized: "Deselect All"),
            symbolName: "checklist.unchecked",
            isEnabled: !review.isRemoving
        ) { [weak self] in
            self?.review.selectAll(false)
        })
        if let primary = primaryAction {
            items.append(ThunderstormMenuItem(
                id: primary.id,
                title: primary.title,
                symbolName: primary.symbolName,
                startsSection: true,
                chord: ThunderstormKeyChord(.returnKey),
                isDestructive: true,
                isEnabled: primary.isEnabled,
                action: primary.action
            ))
        }
        return items
    }

    // MARK: Removing

    private func confirmAndRemove() {
        guard !review.isScanning, !review.isRemoving, let shared = review.review else { return }
        let chosen = review.selectedItems
        guard !chosen.isEmpty else {
            ThunderstormStatus.neutral(String(localized: "Nothing is selected"))
            return
        }
        let includesApplication = chosen.contains { $0.kind == .application }
        let leftovers = chosen.filter { $0.kind == .leftover }
        let name = review.appName
        // The engine quits a running app before it moves the app or its
        // files (`AppUninstaller.quitsApp`); the question says so.
        let quits = AppUninstaller.quitsApp(shared.app.url, leftovers: leftovers, includesApplication: includesApplication)
        let title: String
        switch (includesApplication, quits) {
        case (true, true): title = String(localized: "Quit \(name) and move it to the Trash?")
        case (true, false): title = String(localized: "Uninstall \(name)?")
        case (false, true): title = String(localized: "Quit \(name) and move its files to the Trash?")
        case (false, false): title = String(localized: "Move the files of \(name) to the Trash?")
        }
        ThunderstormConfirmation.ask(ThunderstormConfirmationQuestion(
            title: title,
            message: String(localized: "The selected items go to the Trash, so you can put them back."),
            actionTitle: String(localized: "Move to Trash"),
            isDestructive: true,
            symbolName: "trash"
        )) { [weak self] in
            self?.remove(shared, leftovers: leftovers, includesApplication: includesApplication)
        }
    }

    private func remove(_ shared: AppUninstallReview, leftovers: [AppUninstallItem], includesApplication: Bool) {
        guard review.beginRemoving() else { return }
        let name = review.appName
        Task { @MainActor [weak self] in
            do {
                let record = try await AppUninstaller.remove(
                    review: shared,
                    leftovers: leftovers,
                    includesApplication: includesApplication
                )
                self?.finish(record, appName: name)
            } catch AppUninstaller.RemovalError.didNotQuit {
                self?.review.endRemoving()
                ThunderstormStatus.failure(String(localized: "\(name) did not quit. Quit it, then try again."))
            } catch AppUninstaller.RemovalError.cancelled {
                self?.review.endRemoving()
            } catch {
                self?.review.endRemoving()
                ThunderstormStatus.failure(String(localized: "Nothing could be moved to the Trash."))
            }
        }
    }

    /// Back to the screen below, and the pill with Put Back.
    private func finish(_ record: AppUninstallRecord, appName: String) {
        review.endRemoving()
        let palette = ThunderstormWindowController.shared.palette
        if palette.topScreen === self {
            palette.pop()
            (palette.topScreen as? ThunderstormUninstallPickerScreen)?.reload()
        }
        guard !record.trash.moved.isEmpty else {
            ThunderstormStatus.failure(String(localized: "Nothing could be moved to the Trash."))
            return
        }
        HapticFeedback.delete()
        let title: String
        if !record.trash.failures.isEmpty {
            title = String(localized: "Some items could not be moved.")
        } else if record.removedApplication {
            title = String(localized: "\(appName) moved to the Trash")
        } else {
            title = String(localized: "Files of \(appName) moved to the Trash")
        }
        ThunderstormStatus.show(ThunderstormStatusMessage(
            kind: record.trash.failures.isEmpty ? .success : .failure,
            title: title,
            actionTitle: String(localized: "Put Back"),
            action: {
                ThunderstormUninstaller.putBack(record)
            }
        ))
    }
}

// MARK: - The chooser

@MainActor
final class ThunderstormUninstallPickerScreen: ThunderstormScreen {
    @Published private(set) var apps: [URL] = []
    @Published private(set) var isLoading = true
    @Published var highlightedPath: String?
    /// Each app's icon, asked of the workspace once per path rather than on
    /// every redraw of its row (a hover, a lazy row coming back on scroll).
    /// Not published: filling it never redraws anything.
    private var icons: [String: NSImage] = [:]

    init() {
        super.init(
            id: ThunderstormSystemCommands.uninstallerScreenID,
            title: String(localized: "Uninstall App"),
            symbolName: "trash.square",
            searchPlaceholder: String(localized: "Search apps…")
        )
    }

    override func makeBody() -> AnyView {
        AnyView(ThunderstormUninstallPickerView(screen: self))
    }

    override func didAppear() {
        reload()
    }

    /// Reads the Applications folders again (after an uninstall too).
    func reload() {
        Task { @MainActor [weak self] in
            let apps = await Task.detached(priority: .userInitiated) {
                ThunderstormUninstaller.installedApps()
            }.value
            guard let self else { return }
            self.apps = apps
            self.isLoading = false
            self.keepHighlightVisible()
        }
    }

    var visibleApps: [URL] {
        let typed = query.trimmingCharacters(in: .whitespaces)
        guard !typed.isEmpty else { return apps }
        return apps.filter { $0.deletingPathExtension().lastPathComponent.localizedCaseInsensitiveContains(typed) }
    }

    override func queryDidChange(_ query: String) {
        keepHighlightVisible()
    }

    private func keepHighlightVisible() {
        let visible = visibleApps
        if let highlightedPath, visible.contains(where: { $0.path == highlightedPath }) { return }
        highlightedPath = visible.first?.path
    }

    private var highlightedApp: URL? {
        guard let highlightedPath else { return nil }
        return apps.first { $0.path == highlightedPath }
    }

    func moveHighlight(by step: Int) {
        let visible = visibleApps
        guard !visible.isEmpty else { return }
        let current = visible.firstIndex { $0.path == highlightedPath } ?? (step > 0 ? -1 : visible.count)
        highlightedPath = visible[min(max(current + step, 0), visible.count - 1)].path
    }

    func open(_ url: URL) {
        ThunderstormWindowController.shared.push(ThunderstormUninstallReviewScreen(appURL: url))
    }

    func icon(for url: URL) -> NSImage {
        let path = url.path
        if let cached = icons[path] { return cached }
        let image = NSWorkspace.shared.icon(forFile: path)
        icons[path] = image
        return image
    }

    override func handleKey(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if ThunderstormKeyChord.nextRow.matches(event) || (event.keyCode == 125 && modifiers.isEmpty) {
            moveHighlight(by: 1)
            return true
        }
        if ThunderstormKeyChord.previousRow.matches(event) || (event.keyCode == 126 && modifiers.isEmpty) {
            moveHighlight(by: -1)
            return true
        }
        return false
    }

    override var primaryAction: ThunderstormMenuItem? {
        guard let app = highlightedApp else { return nil }
        return ThunderstormMenuItem(
            id: "open",
            title: String(localized: "Uninstall…"),
            symbolName: "trash"
        ) { [weak self] in
            self?.open(app)
        }
    }

    override var actionsTitle: String? {
        highlightedApp?.deletingPathExtension().lastPathComponent
    }

    override var actions: [ThunderstormMenuItem] {
        guard let app = highlightedApp else { return [] }
        var items: [ThunderstormMenuItem] = []
        if let primary = primaryAction { items.append(primary) }
        items.append(ThunderstormMenuItem(
            id: "reveal",
            title: String(localized: "Show in Finder"),
            symbolName: "folder"
        ) {
            NSWorkspace.shared.activateFileViewerSelecting([app])
        })
        return items
    }
}

// MARK: - Views

private typealias Tokens = ThunderstormStyle

private enum UninstallerMetrics {
    static var rowHeight: CGFloat { ThunderstormStyle.scaled(46) }
}

struct ThunderstormUninstallReviewView: View {
    @ObservedObject var review: ThunderstormUninstallReview

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            summary
                .padding(.horizontal, Tokens.Gap.loose)
                .padding(.top, Tokens.Gap.tight)
                .padding(.bottom, Tokens.Gap.snug)
            if review.isScanning {
                ThunderstormEmptyResults(
                    text: String(localized: "Looking for files…"),
                    isSearching: true,
                    symbolName: "magnifyingglass"
                )
            } else if let refusal = review.refusal {
                ThunderstormEmptyResults(text: refusal.title(appName: review.appName), symbolName: "hand.raised")
            } else if review.visibleItems.isEmpty {
                ThunderstormEmptyResults(text: String(localized: "No files match"), symbolName: "doc")
            } else {
                list
            }
        }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: Tokens.Gap.hair) {
            if !review.isScanning, review.refusal == nil {
                Text(verbatim: summaryText)
                    .font(Tokens.Fonts.footer)
                    .foregroundStyle(Tokens.Ink.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
            }
            ForEach(notes, id: \.self) { note in
                Text(verbatim: note)
                    .font(Tokens.Fonts.listAccessory)
                    .foregroundStyle(Tokens.Ink.tertiary)
                    .lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var summaryText: String {
        let chosen = review.selectedItems.count
        let total = review.items.filter(\.isSelectable).count
        let counted = String(localized: "\(chosen) of \(total) selected")
        let size = review.selectedSize
        guard chosen > 0 else { return counted }
        let bytes = ByteCountFormatter.string(fromByteCount: size.bytes, countStyle: .file)
        let sizeText = size.isComplete ? bytes : String(localized: "\(bytes) so far")
        return counted + " · " + sizeText
    }

    private var notes: [String] {
        var notes: [String] = []
        if review.items.contains(where: { $0.blocker == .needsFullDiskAccess }) {
            notes.append(String(localized: "Some app data needs Full Disk Access, so it stays where it is."))
        }
        if review.hasOtherCopies {
            notes.append(String(localized: "Another copy of \(review.appName) is installed, so its files start unchecked."))
        }
        return notes
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                rowsStack
                    .padding(.horizontal, Tokens.Gap.standard)
                    .padding(.bottom, Tokens.Gap.standard)
                    .thunderstormSuppressesSystemScrollers()
            }
            .thunderstormEdgeDissolve()
            .thunderstormSlimScrollbar()
            .onChange(of: review.highlightedID) { _, id in
                guard let id else { return }
                proxy.scrollTo(id)
            }
        }
    }

    private var rowsStack: some View {
        LazyVStack(spacing: 0) {
            ForEach(review.visibleItems) { item in
                rowView(for: item)
            }
        }
    }

    private func rowView(for item: AppUninstallItem) -> some View {
        ThunderstormUninstallItemRow(
            item: item,
            icon: review.icon(for: item),
            size: review.sizes[item.id],
            isChecked: review.selected.contains(item.id),
            isHighlighted: item.id == review.highlightedID
        )
        .frame(height: UninstallerMetrics.rowHeight)
        .id(item.id)
        .onTapGesture {
            review.highlightedID = item.id
            review.toggle(item.id)
        }
    }
}

private struct ThunderstormUninstallItemRow: View {
    let item: AppUninstallItem
    let icon: NSImage
    let size: Int64?
    let isChecked: Bool
    let isHighlighted: Bool

    @State private var hovered = false

    var body: some View {
        HStack(spacing: Tokens.Gap.relaxed) {
            Image(systemName: checkSymbol)
                .font(.system(size: Tokens.scaled(15), weight: .medium))
                .foregroundStyle(item.isSelectable && isChecked ? Color.accentColor : Tokens.Ink.tertiary)
                .frame(width: Tokens.scaled(18))

            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: Tokens.Metric.listIcon, height: Tokens.Metric.listIcon)
                .opacity(item.isSelectable ? 1 : 0.5)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: Tokens.Gap.snug) {
                    Text(verbatim: item.displayName)
                        .font(Tokens.Fonts.listTitle)
                        .foregroundStyle(item.isSelectable ? Tokens.Ink.primary : Tokens.Ink.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let tag {
                        tagView(tag)
                    }
                }
                Text(verbatim: item.folderPath)
                    .font(Tokens.Fonts.listAccessory)
                    .foregroundStyle(Tokens.Ink.tertiary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .layoutPriority(1)

            Spacer(minLength: Tokens.Gap.standard)

            trailing
        }
        .padding(.horizontal, Tokens.Gap.standard)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: Tokens.Corner.listRow, style: .continuous)
                .fill(isHighlighted ? Tokens.Ink.selectedRow : (hovered ? Tokens.Ink.hoveredRow : .clear))
        )
        .contentShape(Rectangle())
        .thunderstormArmedHover($hovered)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(Text(verbatim: isChecked ? String(localized: "Included") : String(localized: "Left out")))
    }

    private var checkSymbol: String {
        guard item.isSelectable else { return "minus.circle" }
        return isChecked ? "checkmark.circle.fill" : "circle"
    }

    /// How sure the match is, when it is not the app's own identifier, and
    /// whether moving it asks for a password.
    private var tag: (text: String, isWarning: Bool)? {
        switch item.match {
        case .name: return (String(localized: "Matched by name"), true)
        case .helper: return (String(localized: "Helper"), false)
        case .launchAgent: return (String(localized: "Runs from the app"), false)
        case .application, .identifier, .related, .group:
            return item.asksForPassword ? (String(localized: "Asks for your password"), false) : nil
        }
    }

    private func tagView(_ tag: (text: String, isWarning: Bool)) -> some View {
        HStack(spacing: Tokens.Gap.hair) {
            if tag.isWarning {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: Tokens.scaled(9), weight: .semibold))
            }
            Text(verbatim: tag.text)
                .font(Tokens.Fonts.chip)
                .lineLimit(1)
        }
        .foregroundStyle(tag.isWarning ? Color.orange : Tokens.Ink.secondary)
        .padding(.horizontal, Tokens.Gap.snug)
        .padding(.vertical, Tokens.Gap.hair)
        .background(
            RoundedRectangle(cornerRadius: Tokens.Corner.keycap, style: .continuous)
                .fill(tag.isWarning ? Color.orange.opacity(0.14) : Tokens.Ink.controlFill)
        )
        .fixedSize()
    }

    @ViewBuilder
    private var trailing: some View {
        if let blocker = item.blocker {
            Text(verbatim: reason(blocker))
                .font(Tokens.Fonts.listAccessory)
                .foregroundStyle(Tokens.Ink.tertiary)
                .lineLimit(1)
        } else if let size {
            Text(verbatim: ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
                .font(Tokens.Fonts.listAccessory)
                .foregroundStyle(Tokens.Ink.secondary)
                .monospacedDigit()
                .lineLimit(1)
        } else {
            ProgressView()
                .controlSize(.mini)
        }
    }

    private func reason(_ blocker: AppUninstallItem.Blocker) -> String {
        switch blocker {
        case .needsFullDiskAccess: return String(localized: "Needs Full Disk Access")
        case .permissionDenied: return String(localized: "Permission Denied")
        case .locked: return String(localized: "Locked")
        }
    }
}

struct ThunderstormUninstallPickerView: View {
    @ObservedObject var screen: ThunderstormUninstallPickerScreen

    var body: some View {
        let visible = screen.visibleApps
        Group {
            if screen.isLoading {
                ThunderstormEmptyResults(text: String(localized: "Indexing applications…"), isSearching: true)
            } else if visible.isEmpty {
                ThunderstormEmptyResults(text: String(localized: "No apps found"), symbolName: "app.dashed")
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(visible, id: \.path) { url in
                                ThunderstormUninstallAppRow(
                                    url: url,
                                    icon: screen.icon(for: url),
                                    isHighlighted: url.path == screen.highlightedPath
                                )
                                .equatable()
                                .frame(height: ThunderstormLayout.resultsRowHeight)
                                .id(url.path)
                                .onTapGesture {
                                    screen.highlightedPath = url.path
                                    screen.open(url)
                                }
                            }
                        }
                        .padding(.horizontal, Tokens.Gap.standard)
                        .padding(.vertical, Tokens.Gap.tight)
                        .thunderstormSuppressesSystemScrollers()
                    }
                    .thunderstormEdgeDissolve()
                    .thunderstormSlimScrollbar()
                    .onChange(of: screen.highlightedPath) { _, path in
                        guard let path else { return }
                        proxy.scrollTo(path)
                    }
                }
            }
        }
    }
}

/// Equatable, so a highlight step redraws the two rows it moves between.
/// The icon comes from the chooser's cache (`icon(for:)`), one per path, so
/// it is left out of the comparison: the path decides it.
private struct ThunderstormUninstallAppRow: View, Equatable {
    let url: URL
    let icon: NSImage
    let isHighlighted: Bool

    @State private var hovered = false

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.url == rhs.url && lhs.isHighlighted == rhs.isHighlighted
    }

    var body: some View {
        HStack(spacing: Tokens.Gap.relaxed) {
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .aspectRatio(contentMode: .fit)
                .frame(width: Tokens.Metric.listIcon, height: Tokens.Metric.listIcon)
            Text(verbatim: url.deletingPathExtension().lastPathComponent)
                .font(Tokens.Fonts.listTitle)
                .foregroundStyle(Tokens.Ink.primary)
                .lineLimit(1)
            Spacer(minLength: Tokens.Gap.standard)
            Text(verbatim: (url.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath)
                .font(Tokens.Fonts.listAccessory)
                .foregroundStyle(Tokens.Ink.tertiary)
                .lineLimit(1)
        }
        .padding(.horizontal, Tokens.Gap.standard)
        .padding(.vertical, Tokens.Gap.snug)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: Tokens.Corner.listRow, style: .continuous)
                .fill(isHighlighted ? Tokens.Ink.selectedRow : (hovered ? Tokens.Ink.hoveredRow : .clear))
        )
        .contentShape(Rectangle())
        .thunderstormArmedHover($hovered)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}
