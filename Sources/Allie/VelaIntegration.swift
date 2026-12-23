import AppKit
import DroppyKit
import SwiftUI

/// Host integration for Vela, Allie's built-in keyboard launcher (the
/// Thunderstorm feature ported into Allie).
@MainActor
enum VelaIntegration {
    private static var didBootstrap = false

    /// Makes Vela available out of the box and registers its launcher features.
    static func bootstrap() {
        guard !didBootstrap else { return }
        didBootstrap = true
        ThunderstormBootstrap.run()
        ThunderstormWindowController.shared.startBackgroundServices()
        ThunderstormWindowController.shared.prewarmIfNeeded()
    }

    static func toggle() {
        bootstrap()
        ThunderstormWindowController.shared.toggle()
    }

    static func open(query: String? = nil) {
        bootstrap()
        if let query, !query.isEmpty {
            ThunderstormWindowController.shared.show(query: query)
        } else {
            ThunderstormWindowController.shared.show()
        }
    }

    static func shutdown() {
        ThunderstormWindowController.shared.stopEverything()
    }
}

/// Vela's launcher service for droplets: lets extensions open, dismiss and
/// post status to Vela.
@MainActor
final class AllieThunderstormService: DropletThunderstormService {
    let isSupportedByHost = true

    var isOpen: Bool {
        ThunderstormWindowController.shared.isVisible
    }

    @discardableResult
    func open(query: String?, scope: String?) -> Bool {
        VelaIntegration.bootstrap()
        let controller = ThunderstormWindowController.shared
        let scopePrefix = scope.map { $0.hasPrefix("/") ? $0 : "/\($0)" }
        let text: String?
        if let query, !query.isEmpty {
            if let scopePrefix { text = "\(scopePrefix) \(query)" } else { text = query }
        } else {
            text = scopePrefix
        }
        if let text {
            controller.show(query: text)
        } else {
            controller.show()
        }
        return true
    }

    func dismiss() {
        ThunderstormWindowController.shared.close()
    }

    func invalidateResults() {
        NotificationCenter.default.post(name: .extensionStateChanged, object: nil)
        let controller = ThunderstormWindowController.shared
        if controller.isVisible, let model = controller.rootSearchModel {
            model.query = model.query
        }
    }

    func presentStatus(_ message: String) {
        ThunderstormStatus.neutral(message)
    }
}

// MARK: - Settings pane

/// The Vela pane in Allie's Settings window: its categories on the left and
/// the selected category's page on the right. Sub-pages (a quicklink, a
/// snippet, an AI provider, an extension command…) push onto the Settings
/// navigation stack so the window's Back button returns to the category.
struct VelaSettingsPane: View {
    @Environment(SettingsNavigation.self) private var navigation
    @State private var selectedCategory: String = ThunderstormSettingsPages.general

    var body: some View {
        Group {
            if let pageID = navigation.velaPageID {
                subpage(pageID: pageID)
            } else {
                root
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }

    private var categories: [VelaSettingsCategory] {
        ThunderstormSettingsPages.categories
    }

    private var root: some View {
        HStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(categories) { category in
                        Button {
                            selectedCategory = category.id
                        } label: {
                            HStack(spacing: 8) {
                                VelaCategoryIcon(name: category.icon)
                                Text(category.title)
                                    .font(.system(size: 13))
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 8)
                            .frame(height: 32)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(selectedCategory == category.id ? Color.white.opacity(0.13) : .clear,
                                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .help(category.subtitle)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 12)
            }
            .scrollIndicators(.hidden)
            .frame(width: 206)

            Rectangle().fill(Color.primary.opacity(0.10)).frame(width: 1)

            categoryPage(id: selectedCategory)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    @ViewBuilder
    private func categoryPage(id: String) -> some View {
        if let page = ThunderstormSettingsPages.page(id: id) {
            VelaSettingsPageScroll {
                AnyView(page)
            }
        } else {
            ContentUnavailableView("Page unavailable", systemImage: "rectangle.dashed")
        }
    }

    private func subpage(pageID: String) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Button {
                    navigation.popVelaPage()
                } label: {
                    Label("Back", systemImage: "chevron.left")
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Color.primary.opacity(0.065), in: Capsule())
                Spacer()
                Text(navigation.velaPageTitle ?? "")
                    .font(.system(size: 14, weight: .semibold))
                Spacer()
                Color.clear.frame(width: 58)
            }
            .padding(.horizontal, 16)
            .frame(height: 44)
            Rectangle().fill(Color.primary.opacity(0.10)).frame(height: 1)
            if let page = ThunderstormSettingsPages.page(id: pageID) {
                VelaSettingsPageScroll {
                    AnyView(page)
                }
            } else {
                ContentUnavailableView("Page unavailable", systemImage: "rectangle.dashed")
            }
        }
    }
}

private struct VelaCategoryIcon: View {
    let name: String

    var body: some View {
        Group {
            if let image = VelaSettingsIconCache.image(named: name) {
                Image(nsImage: image)
                    .resizable()
                    .renderingMode(.original)
                    .scaledToFit()
            } else {
                Image(systemName: VelaSettingsIconCache.symbol(for: name))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 18, height: 18)
    }
}

private enum VelaSettingsIconCache {
    @MainActor private static var cache: [String: NSImage] = [:]

    @MainActor static func image(named name: String) -> NSImage? {
        if let cached = cache[name] { return cached }
        if let url = Bundle.main.url(forResource: name, withExtension: "png", subdirectory: "ExtensionMedia"),
           let image = NSImage(contentsOf: url) {
            cache[name] = image
            return image
        }
        return nil
    }

    static func symbol(for name: String) -> String {
        switch name {
        case "SettingsTabIconThunderstormExtensions": "puzzlepiece.extension"
        case "SettingsTabIconThunderstormResults": "magnifyingglass"
        case "SettingsTabIconThunderstormSystemPages": "slider.horizontal.3"
        case "SettingsTabIconThunderstormAliases": "character.book.closed"
        case "SettingsTabIconThunderstormQuicklinks": "link"
        case "SettingsTabIconThunderstormSnippets": "doc.on.clipboard"
        case "SettingsTabIconThunderstormScripts": "terminal"
        case "SettingsTabIconThunderstormWindows": "macwindow.on.rectangle"
        case "SettingsTabIconClipboard": "clipboard"
        case "SettingsTabIconThunderstormAI": "sparkles"
        case "SettingsTabIconThunderstormQuickActions": "wand.and.stars"
        case "SettingsTabIconPermCalendars": "calendar"
        case "SettingsTabIconThunderstormBackup": "externaldrive"
        case "SettingsTabIconGeneral": "gearshape"
        default: "square.grid.2x2"
        }
    }
}

/// Wraps one of Vela's settings pages in the native grouped Form look used
/// by the rest of Allie Settings.
private struct VelaSettingsPageScroll<Content: View>: View {
    let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        Form {
            content
        }
        .formStyle(.grouped)
        .scrollContentBackground(.hidden)
    }
}
