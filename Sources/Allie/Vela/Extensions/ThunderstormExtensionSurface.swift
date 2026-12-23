import DroppyKit
//
//  ThunderstormExtensionSurface.swift
//  Droppy
//
//  An extension command drawn inside the launcher, in the launcher's own
//  language: a list reads like the launcher's results, a grid like its
//  emoji grid, a detail as a Markdown page, a form as labelled fields. The
//  launcher's search field is the command's search bar, its footer carries
//  the primary action and ⌘K the command's actions.
//

import AppKit
import SwiftUI

struct ThunderstormExtensionSurface: View {
    @ObservedObject var session: ThunderstormExtensionSession
    let onOpenActions: () -> Void

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            if let toast = session.toast {
                ThunderstormExtensionToastView(toast: toast) { action in
                    session.performToastAction(action)
                }
                .padding(.leading, ThunderstormStyle.Metric.footerCircle + ThunderstormStyle.Gap.standard * 2)
                .frame(height: ThunderstormStyle.Metric.footerHeight)
                .transition(.opacity)
            }
        }
        .animation(DroppyAnimation.hoverQuick, value: session.toast)
    }

    @ViewBuilder
    private var content: some View {
        if let failure = session.failure {
            ThunderstormExtensionFailureView(title: session.title, message: failure)
        } else if let screen = session.screen {
            switch screen.type {
            case "list":
                ThunderstormExtensionListView(session: session, screen: screen, onOpenActions: onOpenActions)
            case "grid":
                ThunderstormExtensionGridView(session: session, screen: screen, onOpenActions: onOpenActions)
            case "detail":
                ThunderstormExtensionDetailView(
                    node: screen,
                    assets: session.installedExtension.assetsDirectory,
                    scroll: session.detailScroll
                )
            case "form":
                ThunderstormExtensionFormView(session: session, screen: screen)
            default:
                ThunderstormEmptyResults(text: String(localized: "This command has nothing to show."), symbolName: "puzzlepiece.extension")
            }
        } else if session.isNoView {
            ThunderstormEmptyResults(text: String(localized: "Running \(session.title)…"), isSearching: true)
        } else {
            ThunderstormEmptyResults(text: String(localized: "Opening \(session.title)…"), isSearching: true)
        }
    }
}

// MARK: - List

private struct ThunderstormExtensionListView: View {
    @ObservedObject var session: ThunderstormExtensionSession
    let screen: ThunderstormExtensionNode
    let onOpenActions: () -> Void

    private var assets: URL { session.installedExtension.assetsDirectory }

    var body: some View {
        VStack(spacing: 0) {
            if screen.bool("isShowingDetail") == true {
                HStack(spacing: 0) {
                    rows
                        .frame(width: ThunderstormStyle.Metric.windowWidth * 0.4)
                    Divider().opacity(0.5)
                    ThunderstormExtensionDetailView(node: session.selectedItem?.slot("detail"), assets: assets)
                }
            } else {
                rows
            }
        }
        .overlay(alignment: .top) {
            if screen.bool("isLoading") == true {
                ThunderstormExtensionLoadingBar()
            }
        }
    }

    @ViewBuilder
    private var rows: some View {
        let sections = session.sections
        if sections.isEmpty {
            emptyView
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(sections.enumerated()), id: \.offset) { index, section in
                            if let title = section.title, !title.isEmpty {
                                ThunderstormSectionHeader(title: title, isFirst: index == 0)
                            }
                            ForEach(section.items) { item in
                                let key = session.itemKey(item)
                                ThunderstormExtensionItemRow(
                                    item: item,
                                    assets: assets,
                                    isSelected: key == session.selectedItemID,
                                    compact: screen.bool("isShowingDetail") == true
                                )
                                .frame(height: ThunderstormLayout.resultsRowHeight)
                                .id(key)
                                .onTapGesture {
                                    session.select(key)
                                    if let primary = session.primaryAction { session.perform(primary) }
                                }
                                .thunderstormRightClick {
                                    session.select(key)
                                    onOpenActions()
                                }
                            }
                        }
                    }
                    .padding(.horizontal, ThunderstormStyle.Gap.standard)
                    .padding(.top, ThunderstormStyle.Gap.tight)
                    .padding(.bottom, ThunderstormStyle.Metric.footerHeight)
                }
                .scrollIndicators(.hidden)
                .onChange(of: session.navigationTick) { _, _ in
                    guard let id = session.selectedItemID else { return }
                    proxy.scrollTo(id)
                }
            }
        }
    }

    @ViewBuilder
    private var emptyView: some View {
        if let empty = screen.content.first(where: { $0.type == "list-empty-view" }) {
            ThunderstormExtensionEmptyView(node: empty, assets: assets)
        } else if screen.bool("isLoading") == true {
            ThunderstormEmptyResults(text: String(localized: "Loading…"), isSearching: true)
        } else {
            ThunderstormEmptyResults(text: String(localized: "No results"))
        }
    }
}

private struct ThunderstormExtensionItemRow: View {
    let item: ThunderstormExtensionNode
    let assets: URL
    let isSelected: Bool
    var compact = false

    @State private var hovered = false
    /// The launcher's resolved appearance picks an extension's light or dark
    /// icon and colour variants (they defaulted to dark in every appearance).
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let icon = ThunderstormExtensionTooltip.split(item["icon"])
        HStack(spacing: ThunderstormStyle.Gap.relaxed) {
            ThunderstormExtensionImageView(
                image: ThunderstormExtensionImage.resolve(icon.value, assets: assets, appearanceIsDark: colorScheme == .dark),
                size: ThunderstormStyle.Metric.listIcon
            )
            .frame(width: ThunderstormStyle.Metric.listIcon, height: ThunderstormStyle.Metric.listIcon)
            .help(Text(verbatim: icon.tooltip ?? ""))

            Text(verbatim: item.string("title") ?? "")
                .font(ThunderstormStyle.Fonts.listTitle)
                .foregroundStyle(ThunderstormStyle.Ink.primary)
                .lineLimit(1)
                .help(Text(verbatim: ThunderstormExtensionTooltip.split(item["title"]).tooltip ?? ""))

            if !compact, let subtitle = item.string("subtitle"), !subtitle.isEmpty {
                Text(verbatim: subtitle)
                    .font(ThunderstormStyle.Fonts.listTitle)
                    .foregroundStyle(ThunderstormStyle.Ink.tertiary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .layoutPriority(-1)
                    .help(Text(verbatim: ThunderstormExtensionTooltip.split(item["subtitle"]).tooltip ?? ""))
            }

            Spacer(minLength: ThunderstormStyle.Gap.standard)

            if !compact {
                ThunderstormExtensionAccessories(accessories: item["accessories"]?.array ?? [], assets: assets)
            }
        }
        .padding(.horizontal, ThunderstormStyle.Gap.standard)
        .padding(.vertical, ThunderstormStyle.Gap.snug)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: ThunderstormStyle.Corner.listRow, style: .continuous)
                .fill(isSelected ? ThunderstormStyle.Ink.selectedRow : (hovered ? ThunderstormStyle.Ink.hoveredRow : .clear))
        )
        .contentShape(Rectangle())
        .thunderstormArmedHover($hovered)
    }
}

/// A title, subtitle or icon that comes as `{ value, tooltip }`.
enum ThunderstormExtensionTooltip {
    static func split(_ json: ThunderstormJSON?) -> (value: ThunderstormJSON?, tooltip: String?) {
        guard let json, let object = json.object, object["tooltip"] != nil,
              let value = object["value"] else { return (json, nil) }
        return (value, object["tooltip"]?.string)
    }
}

private struct ThunderstormExtensionAccessories: View {
    let accessories: [ThunderstormJSON]
    let assets: URL
    /// The launcher's resolved appearance picks an extension's light or dark
    /// icon and colour variants (they defaulted to dark in every appearance).
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: ThunderstormStyle.Gap.standard) {
            ForEach(Array(accessories.prefix(4).enumerated()), id: \.offset) { _, accessory in
                accessoryView(accessory)
                    .help(accessory["tooltip"]?.string ?? "")
            }
        }
        .lineLimit(1)
    }

    private var isDark: Bool { colorScheme == .dark }

    @ViewBuilder
    private func accessoryView(_ accessory: ThunderstormJSON) -> some View {
        HStack(spacing: ThunderstormStyle.Gap.tight) {
            if let icon = accessory["icon"], !icon.isNull {
                ThunderstormExtensionImageView(image: ThunderstormExtensionImage.resolve(icon, assets: assets, appearanceIsDark: isDark), size: 14)
                    .frame(width: 14, height: 14)
            }
            if let tag = accessory["tag"], !tag.isNull {
                let value = tag["value"] ?? tag
                let color = ThunderstormExtensionColor.resolve(tag["color"], appearanceIsDark: isDark) ?? .secondary
                Text(verbatim: Self.text(value))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(color)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(color.opacity(0.15)))
            } else if let date = accessory["date"], !date.isNull {
                let value = date["value"] ?? date
                Text(verbatim: value.date.map(Self.relative) ?? "")
                    .font(ThunderstormStyle.Fonts.listAccessory)
                    .foregroundStyle(ThunderstormExtensionColor.resolve(date["color"], appearanceIsDark: isDark) ?? ThunderstormStyle.Ink.secondary)
            } else if let text = accessory["text"], !text.isNull {
                let value = text["value"] ?? text
                Text(verbatim: Self.text(value))
                    .font(ThunderstormStyle.Fonts.listAccessory)
                    .foregroundStyle(ThunderstormExtensionColor.resolve(text["color"], appearanceIsDark: isDark) ?? ThunderstormStyle.Ink.secondary)
            }
        }
    }

    static func text(_ value: ThunderstormJSON) -> String {
        if let date = value.date, value["$date"] != nil { return relative(date) }
        return value.string ?? ""
    }

    static func relative(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: Date())
    }
}

private struct ThunderstormExtensionEmptyView: View {
    let node: ThunderstormExtensionNode
    let assets: URL
    /// The launcher's resolved appearance picks an extension's light or dark
    /// icon and colour variants (they defaulted to dark in every appearance).
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: ThunderstormStyle.Gap.relaxed) {
            let image = ThunderstormExtensionImage.resolve(node["icon"], assets: assets, appearanceIsDark: colorScheme == .dark)
            if image != .none {
                ThunderstormExtensionImageView(image: image, size: 40)
                    .frame(width: 40, height: 40)
            }
            if let title = node.string("title"), !title.isEmpty {
                Text(verbatim: title)
                    .font(.headline)
                    .foregroundStyle(ThunderstormStyle.Ink.primary)
            }
            if let description = node.string("description"), !description.isEmpty {
                Text(verbatim: description)
                    .font(ThunderstormStyle.Fonts.listAccessory)
                    .foregroundStyle(ThunderstormStyle.Ink.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(ThunderstormStyle.Gap.wide)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A hairline under the search bar with a highlight sweeping along it
/// while the command loads: the whole width, no track, nothing to read.
private struct ThunderstormExtensionLoadingBar: View {
    @EnvironmentObject private var surfaceArrival: ThunderstormSurfaceArrival
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var startedAt = Date.now

    var body: some View {
        TimelineView(.animation(paused: reduceMotion || !surfaceArrival.isShown)) { context in
            GeometryReader { proxy in
                let width = proxy.size.width
                let span = width * 0.3
                let phase = context.date.timeIntervalSince(startedAt).truncatingRemainder(dividingBy: 1.1) / 1.1
                LinearGradient(
                    colors: [.clear, ThunderstormStyle.Ink.secondary, .clear],
                    startPoint: .leading,
                    endPoint: .trailing
                )
                .frame(width: span, height: 1.5)
                .offset(x: reduceMotion ? (width - span) / 2 : -span + (width + span) * phase)
            }
        }
        .frame(height: 1.5)
        .clipped()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - Dropdown

/// A command's search bar dropdown (`List.Dropdown`), at the end of the
/// launcher's search bar: the chosen value in the header chip's shape. A
/// click or ⌘P opens its values in the launcher's own menu, which the keys
/// drive like ⌘K's.
struct ThunderstormExtensionHeaderDropdown: View {
    @ObservedObject var session: ThunderstormExtensionSession
    let isOpen: Bool
    let action: () -> Void

    @State private var hovered = false

    var body: some View {
        if session.searchBarDropdown != nil, let title = session.dropdownTitle {
            Button(action: action) {
                HStack(spacing: ThunderstormStyle.Gap.snug) {
                    Text(verbatim: title)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(ThunderstormStyle.Ink.primary)
                        .lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(ThunderstormStyle.Ink.secondary)
                }
                .padding(.horizontal, ThunderstormStyle.Gap.relaxed)
                .padding(.vertical, ThunderstormStyle.Gap.snug)
                .background(
                    RoundedRectangle(cornerRadius: ThunderstormStyle.Corner.footerButton, style: .continuous)
                        .fill(isOpen || hovered ? ThunderstormStyle.Ink.hoveredRow : ThunderstormStyle.Ink.controlFill)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .thunderstormArmedHover($hovered)
            .help(Text(verbatim: (session.searchBarDropdown?.string("tooltip")).map { $0 + " (⌘P)" } ?? "⌘P"))
            .padding(.leading, ThunderstormStyle.Gap.standard)
            .fixedSize()
        }
    }
}

// MARK: - Grid

private struct ThunderstormExtensionGridView: View {
    @ObservedObject var session: ThunderstormExtensionSession
    let screen: ThunderstormExtensionNode
    let onOpenActions: () -> Void

    private var assets: URL { session.installedExtension.assetsDirectory }

    var body: some View {
        let sections = session.sections
        let columns = Array(repeating: GridItem(.flexible(), spacing: ThunderstormStyle.Gap.standard), count: max(session.gridColumns, 1))
        // The dropdown is the launcher's search bar's (`ThunderstormExtensionHeaderDropdown`).
        VStack(spacing: 0) {
            if sections.isEmpty {
                if let empty = screen.content.first(where: { $0.type == "grid-empty-view" }) {
                    ThunderstormExtensionEmptyView(node: empty, assets: assets)
                } else {
                    ThunderstormEmptyResults(text: screen.bool("isLoading") == true ? String(localized: "Loading…") : String(localized: "No results"), isSearching: screen.bool("isLoading") == true)
                }
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: ThunderstormStyle.Gap.standard) {
                            ForEach(Array(sections.enumerated()), id: \.offset) { index, section in
                                if let title = section.title, !title.isEmpty {
                                    ThunderstormSectionHeader(title: title, isFirst: index == 0)
                                }
                                LazyVGrid(columns: columns, spacing: ThunderstormStyle.Gap.standard) {
                                    ForEach(section.items) { item in
                                        let key = session.itemKey(item)
                                        ThunderstormExtensionGridCell(
                                            item: item,
                                            assets: assets,
                                            isSelected: key == session.selectedItemID,
                                            aspectRatio: aspectRatio,
                                            imageSide: imageSide
                                        )
                                        .id(key)
                                        .onTapGesture {
                                            session.select(key)
                                            if let primary = session.primaryAction { session.perform(primary) }
                                        }
                                        .thunderstormRightClick {
                                            session.select(key)
                                            onOpenActions()
                                        }
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, ThunderstormStyle.Gap.loose)
                        .padding(.top, ThunderstormStyle.Gap.tight)
                        .padding(.bottom, ThunderstormStyle.Metric.footerHeight)
                    }
                    .scrollIndicators(.hidden)
                    .onChange(of: session.navigationTick) { _, _ in
                        guard let id = session.selectedItemID else { return }
                        proxy.scrollTo(id)
                    }
                }
            }
        }
        // Still loading while it already shows cells: the sweep says so.
        .overlay(alignment: .top) {
            if screen.bool("isLoading") == true, !sections.isEmpty {
                ThunderstormExtensionLoadingBar()
            }
        }
    }

    /// The longest side a cell's image can be drawn at: a column's width,
    /// or its height for a tall cell. Images decode at this size.
    private var imageSide: CGFloat {
        let columns = CGFloat(max(session.gridColumns, 1))
        let width = (ThunderstormStyle.Metric.windowWidth - ThunderstormStyle.Gap.loose * 2) / columns
        return width * max(1, 1 / aspectRatio)
    }

    private var aspectRatio: CGFloat {
        switch screen.string("aspectRatio") {
        case "3/2": return 3.0 / 2.0
        case "2/3": return 2.0 / 3.0
        case "4/3": return 4.0 / 3.0
        case "3/4": return 3.0 / 4.0
        case "16/9": return 16.0 / 9.0
        case "9/16": return 9.0 / 16.0
        case "2": return 2
        case "1/2": return 0.5
        default: return 1
        }
    }
}

private struct ThunderstormExtensionGridCell: View {
    let item: ThunderstormExtensionNode
    let assets: URL
    let isSelected: Bool
    let aspectRatio: CGFloat
    let imageSide: CGFloat

    @State private var hovered = false
    /// The launcher's resolved appearance picks an extension's light or dark
    /// icon and colour variants (they defaulted to dark in every appearance).
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: ThunderstormStyle.Gap.tight) {
            ZStack {
                RoundedRectangle(cornerRadius: ThunderstormStyle.Corner.listRow, style: .continuous)
                    .fill(ThunderstormStyle.Ink.controlFill)
                contentImage
                    .padding(ThunderstormStyle.Gap.standard)
            }
            .aspectRatio(aspectRatio, contentMode: .fit)
            .overlay(
                RoundedRectangle(cornerRadius: ThunderstormStyle.Corner.listRow, style: .continuous)
                    .strokeBorder(Color.accentColor, lineWidth: isSelected ? 3 : 0)
            )
            .background(
                RoundedRectangle(cornerRadius: ThunderstormStyle.Corner.listRow, style: .continuous)
                    .fill(hovered && !isSelected ? ThunderstormStyle.Ink.hoveredRow : .clear)
            )
            if let title = item.string("title"), !title.isEmpty {
                Text(verbatim: title)
                    .font(.caption.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(ThunderstormStyle.Ink.primary)
                    .lineLimit(1)
            }
            if let subtitle = item.string("subtitle"), !subtitle.isEmpty {
                Text(verbatim: subtitle)
                    .font(.caption2)
                    .foregroundStyle(ThunderstormStyle.Ink.secondary)
                    .lineLimit(1)
            }
        }
        .contentShape(Rectangle())
        .thunderstormArmedHover($hovered)
    }

    @ViewBuilder
    private var contentImage: some View {
        let content = item["content"]
        if let color = content?["color"], let resolved = ThunderstormExtensionColor.resolve(color, appearanceIsDark: colorScheme == .dark) {
            RoundedRectangle(cornerRadius: ThunderstormStyle.Corner.thumbnail, style: .continuous).fill(resolved)
        } else {
            let value = content?["value"] ?? content
            ThunderstormExtensionImageView(
                image: ThunderstormExtensionImage.resolve(value, assets: assets, appearanceIsDark: colorScheme == .dark),
                size: nil,
                maxSide: imageSide
            )
        }
    }
}

// MARK: - Detail

struct ThunderstormExtensionDetailView: View {
    let node: ThunderstormExtensionNode?
    let assets: URL
    /// ↑ and ↓ on a detail page (`ThunderstormExtensionSession.scrollDetail`).
    var scroll = ThunderstormExtensionSession.DetailScroll(tick: 0, delta: 0)

    var body: some View {
        if let node {
            HStack(alignment: .top, spacing: 0) {
                ScrollView {
                    ThunderstormExtensionMarkdown(markdown: node.string("markdown") ?? "", assets: assets)
                        .padding(.horizontal, ThunderstormStyle.Gap.wide)
                        .padding(.top, ThunderstormStyle.Gap.standard)
                        .padding(.bottom, ThunderstormStyle.Metric.footerHeight)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(ThunderstormExtensionScrollProbe(scroll: scroll))
                }
                .scrollIndicators(.hidden)
                if let metadata = node.slot("metadata") {
                    Divider().opacity(0.5)
                    ThunderstormExtensionMetadataView(node: metadata, assets: assets)
                        .frame(width: 240)
                }
            }
            .overlay(alignment: .top) {
                if node.bool("isLoading") == true { ThunderstormExtensionLoadingBar() }
            }
        } else {
            Color.clear
        }
    }
}

/// Scrolls the scroll view it sits in when the keys ask, by the points they
/// ask for, with the clip view's own animation.
private struct ThunderstormExtensionScrollProbe: NSViewRepresentable {
    let scroll: ThunderstormExtensionSession.DetailScroll

    func makeNSView(context: Context) -> ProbeView { ProbeView() }

    func updateNSView(_ view: ProbeView, context: Context) {
        guard scroll.tick != view.lastTick else { return }
        view.lastTick = scroll.tick
        guard scroll.tick > 0, let scrollView = view.enclosingScrollView,
              let document = scrollView.documentView else { return }
        let clip = scrollView.contentView
        let maxY = max(0, document.frame.height - clip.bounds.height)
        // A flipped document scrolls down as y grows; an unflipped one the other way.
        let delta = document.isFlipped ? scroll.delta : -scroll.delta
        let y = min(max(clip.bounds.origin.y + delta, 0), maxY)
        NSAnimationContext.runAnimationGroup { animation in
            animation.duration = 0.12
            clip.animator().setBoundsOrigin(NSPoint(x: clip.bounds.origin.x, y: y))
        }
        scrollView.reflectScrolledClipView(clip)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: ProbeView, context: Context) -> CGSize? {
        DroppyPlatformViewSizing.fill(proposal)
    }

    final class ProbeView: NSView {
        var lastTick = 0
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

private struct ThunderstormExtensionMetadataView: View {
    let node: ThunderstormExtensionNode
    let assets: URL
    /// The launcher's resolved appearance picks an extension's light or dark
    /// icon and colour variants (they defaulted to dark in every appearance).
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: ThunderstormStyle.Gap.relaxed) {
                ForEach(node.content) { entry in
                    row(entry)
                }
            }
            .padding(ThunderstormStyle.Gap.loose)
            .padding(.bottom, ThunderstormStyle.Metric.footerHeight)
        }
        .scrollIndicators(.hidden)
    }

    @ViewBuilder
    private func row(_ entry: ThunderstormExtensionNode) -> some View {
        switch entry.type {
        case "metadata-separator":
            Divider().opacity(0.5)
        case "metadata-label":
            VStack(alignment: .leading, spacing: 2) {
                caption(entry.string("title"))
                HStack(spacing: ThunderstormStyle.Gap.tight) {
                    let icon = ThunderstormExtensionImage.resolve(entry["icon"], assets: assets, appearanceIsDark: colorScheme == .dark)
                    if icon != .none {
                        ThunderstormExtensionImageView(image: icon, size: 14).frame(width: 14, height: 14)
                    }
                    Text(verbatim: entry.string("text") ?? "")
                        .font(.callout)
                        .foregroundStyle(ThunderstormExtensionColor.resolve(entry["text"]?["color"], appearanceIsDark: colorScheme == .dark) ?? ThunderstormStyle.Ink.primary)
                        .textSelection(.enabled)
                }
            }
        case "metadata-link":
            VStack(alignment: .leading, spacing: 2) {
                caption(entry.string("title"))
                if let target = entry.string("target").flatMap(URL.init(string:)) {
                    Link(entry.string("text") ?? target.absoluteString, destination: target)
                        .font(.callout)
                }
            }
        case "metadata-tag-list":
            VStack(alignment: .leading, spacing: 4) {
                caption(entry.string("title"))
                ThunderstormExtensionFlow(spacing: 4) {
                    ForEach(entry.content) { tag in
                        let color = ThunderstormExtensionColor.resolve(tag["color"], appearanceIsDark: colorScheme == .dark) ?? .secondary
                        Text(verbatim: tag.string("text") ?? "")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(color)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(color.opacity(0.15)))
                    }
                }
            }
        default:
            EmptyView()
        }
    }

    private func caption(_ text: String?) -> some View {
        Text(verbatim: text ?? "")
            .font(.caption)
            .foregroundStyle(ThunderstormStyle.Ink.secondary)
    }
}

/// Lays tags out in rows that wrap.
private struct ThunderstormExtensionFlow: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 200
        var x: CGFloat = 0
        var y: CGFloat = 0
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > width, x > 0 {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return CGSize(width: width, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x + size.width > bounds.maxX, x > bounds.minX {
                x = bounds.minX
                y += rowHeight + spacing
                rowHeight = 0
            }
            subview.place(at: CGPoint(x: x, y: y), proposal: .unspecified)
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

// MARK: - Markdown

/// Block-level Markdown for detail pages: headings, paragraphs, lists,
/// quotes, code, images, rules. Inline styling and links come from
/// Foundation's own Markdown parser.
struct ThunderstormExtensionMarkdown: View {
    let markdown: String
    let assets: URL

    private enum Block: Hashable {
        case heading(Int, String)
        case paragraph(String)
        case bullet(String, ordered: String?)
        case quote(String)
        case code(String)
        case image(String, alt: String)
        case table(header: [String], rows: [[String]])
        case rule
    }

    var body: some View {
        VStack(alignment: .leading, spacing: ThunderstormStyle.Gap.standard) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, block in
                view(for: block)
            }
        }
        .textSelection(.enabled)
    }

    @ViewBuilder
    private func view(for block: Block) -> some View {
        switch block {
        case .heading(let level, let text):
            inline(text)
                .font(level <= 1 ? .title2.weight(.bold) : (level == 2 ? .title3.weight(.semibold) : .headline))
                .padding(.top, level <= 2 ? 4 : 2)
        case .paragraph(let text):
            inline(text)
                .font(.body)
                .fixedSize(horizontal: false, vertical: true)
        case .bullet(let text, let ordered):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: ordered ?? "•").foregroundStyle(ThunderstormStyle.Ink.secondary)
                inline(text).fixedSize(horizontal: false, vertical: true)
            }
        case .quote(let text):
            HStack(spacing: ThunderstormStyle.Gap.standard) {
                RoundedRectangle(cornerRadius: 1).fill(ThunderstormStyle.Ink.outline).frame(width: 3)
                inline(text).foregroundStyle(ThunderstormStyle.Ink.secondary)
            }
        case .code(let code):
            ScrollView(.horizontal, showsIndicators: false) {
                Text(verbatim: code)
                    .font(.system(.callout, design: .monospaced))
                    .padding(ThunderstormStyle.Gap.relaxed)
            }
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(ThunderstormStyle.Ink.controlFill))
        case .image(let source, _):
            // As large as the page allows, unless the command asked for a
            // size; never wider than the page.
            let size = Self.requestedSize(source)
            ThunderstormExtensionImageView(
                image: ThunderstormExtensionImage.resolve(.string(Self.strippingSizeQuery(source)), assets: assets),
                size: nil
            )
            .frame(maxWidth: size.width ?? .infinity, maxHeight: size.height)
            .frame(maxWidth: .infinity, alignment: .leading)
        case .table(let header, let rows):
            table(header: header, rows: rows)
        case .rule:
            Divider().opacity(0.5)
        }
    }

    /// A Markdown table: the header row in semibold over a hairline, each
    /// row below it, cells aligned in columns.
    private func table(header: [String], rows: [[String]]) -> some View {
        let columns = max(header.count, rows.map(\.count).max() ?? 0)
        return ScrollView(.horizontal, showsIndicators: false) {
            Grid(alignment: .leading, horizontalSpacing: ThunderstormStyle.Gap.loose, verticalSpacing: ThunderstormStyle.Gap.snug) {
                GridRow {
                    ForEach(0..<columns, id: \.self) { column in
                        inline(header.indices.contains(column) ? header[column] : "")
                            .font(.callout.weight(.semibold))
                    }
                }
                Divider().opacity(0.5)
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    GridRow {
                        ForEach(0..<columns, id: \.self) { column in
                            inline(row.indices.contains(column) ? row[column] : "")
                                .font(.callout)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            .padding(ThunderstormStyle.Gap.relaxed)
        }
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(ThunderstormStyle.Ink.controlFill))
    }

    /// "| a | b |" → ["a", "b"].
    private static func tableCells(_ line: String) -> [String] {
        var trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("|") { trimmed.removeFirst() }
        if trimmed.hasSuffix("|") { trimmed.removeLast() }
        return trimmed.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    /// The line under a table's header: dashes, colons and pipes only.
    private static func isTableSeparator(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.contains("-"), trimmed.contains("|") || trimmed.hasPrefix("-") else { return false }
        return trimmed.allSatisfy { "|-: ".contains($0) }
    }

    /// `?raycast-width=` and `?raycast-height=`, the size a command gives
    /// an image in its Markdown.
    private static func requestedSize(_ source: String) -> (width: CGFloat?, height: CGFloat?) {
        guard let query = source.split(separator: "?", maxSplits: 1).dropFirst().first else { return (nil, nil) }
        var size: (width: CGFloat?, height: CGFloat?) = (nil, nil)
        for pair in query.split(separator: "&") {
            let parts = pair.split(separator: "=", maxSplits: 1)
            guard parts.count == 2, let value = Double(parts[1]) else { continue }
            if parts[0] == "raycast-width" { size.width = CGFloat(value) }
            if parts[0] == "raycast-height" { size.height = CGFloat(value) }
        }
        return size
    }

    private static func strippingSizeQuery(_ source: String) -> String {
        guard let mark = source.range(of: "?raycast-") ?? source.range(of: "&raycast-") else { return source }
        return String(source[..<mark.lowerBound])
    }

    private func inline(_ text: String) -> Text {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        if let attributed = try? AttributedString(markdown: text, options: options) {
            return Text(attributed)
        }
        return Text(verbatim: text)
    }

    private var blocks: [Block] {
        var blocks: [Block] = []
        var paragraph: [String] = []
        var code: [String]?

        func flushParagraph() {
            let text = paragraph.joined(separator: "\n").trimmingCharacters(in: .whitespaces)
            if !text.isEmpty { blocks.append(.paragraph(text)) }
            paragraph = []
        }

        let lines = markdown.components(separatedBy: "\n")
        var index = 0
        while index < lines.count {
            let rawLine = lines[index]
            index += 1
            let line = rawLine.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") {
                if let open = code {
                    blocks.append(.code(open.joined(separator: "\n")))
                    code = nil
                } else {
                    flushParagraph()
                    code = []
                }
                continue
            }
            if code != nil {
                code?.append(rawLine)
                continue
            }
            if line.isEmpty {
                flushParagraph()
                continue
            }
            // A table: a row of cells, a separator line, then its rows.
            if line.contains("|"), index < lines.count, Self.isTableSeparator(lines[index]) {
                flushParagraph()
                let header = Self.tableCells(line)
                index += 1
                var rows: [[String]] = []
                while index < lines.count {
                    let row = lines[index].trimmingCharacters(in: .whitespaces)
                    guard !row.isEmpty, row.contains("|") else { break }
                    rows.append(Self.tableCells(row))
                    index += 1
                }
                blocks.append(.table(header: header, rows: rows))
                continue
            }
            if line.hasPrefix("#") {
                flushParagraph()
                let level = line.prefix(while: { $0 == "#" }).count
                blocks.append(.heading(level, String(line.dropFirst(level)).trimmingCharacters(in: .whitespaces)))
                continue
            }
            if line == "---" || line == "***" || line == "___" {
                flushParagraph()
                blocks.append(.rule)
                continue
            }
            if line.hasPrefix(">") {
                flushParagraph()
                blocks.append(.quote(String(line.dropFirst()).trimmingCharacters(in: .whitespaces)))
                continue
            }
            if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("+ ") {
                flushParagraph()
                blocks.append(.bullet(String(line.dropFirst(2)), ordered: nil))
                continue
            }
            if let dot = line.firstIndex(of: "."), line[..<dot].allSatisfy(\.isNumber), !line[..<dot].isEmpty,
               line.index(after: dot) < line.endIndex, line[line.index(after: dot)] == " " {
                flushParagraph()
                blocks.append(.bullet(String(line[line.index(dot, offsetBy: 2)...]), ordered: String(line[...dot])))
                continue
            }
            if line.hasPrefix("!["), let close = line.firstIndex(of: "]"),
               let open = line[close...].firstIndex(of: "("), let end = line.lastIndex(of: ")") {
                flushParagraph()
                var source = String(line[line.index(after: open)..<end])
                if let space = source.firstIndex(of: " ") { source = String(source[..<space]) }
                blocks.append(.image(source, alt: String(line[line.index(line.startIndex, offsetBy: 2)..<close])))
                continue
            }
            paragraph.append(rawLine)
        }
        if let open = code { blocks.append(.code(open.joined(separator: "\n"))) }
        flushParagraph()
        return blocks
    }
}

// MARK: - Form

private struct ThunderstormExtensionFormView: View {
    @ObservedObject var session: ThunderstormExtensionSession
    let screen: ThunderstormExtensionNode

    /// Mirrors `session.focusedFormFieldID` both ways: the keys move it
    /// there, a click moves it here.
    @FocusState private var focusedField: String?

    private static let labelWidth: CGFloat = 160
    private static let fieldWidth: CGFloat = 420

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: ThunderstormStyle.Gap.relaxed) {
                ForEach(screen.content) { field in
                    fieldRow(field)
                }
            }
            // One centred column: labels right-aligned against the fields,
            // the fields no wider than a form's field reads.
            .frame(maxWidth: Self.labelWidth + ThunderstormStyle.Gap.loose + Self.fieldWidth)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, ThunderstormStyle.Gap.wide)
            .padding(.top, ThunderstormStyle.Gap.loose)
            .padding(.bottom, ThunderstormStyle.Metric.footerHeight + ThunderstormStyle.Gap.standard)
        }
        .scrollIndicators(.hidden)
        .onAppear {
            // After the field is in the window, or the focus has nowhere to go.
            DispatchQueue.main.async { focusedField = session.focusedFormFieldID }
        }
        .onChange(of: session.focusedFormFieldID) { _, id in
            if focusedField != id { focusedField = id }
        }
        .onChange(of: focusedField) { _, id in
            if let id, session.focusedFormFieldID != id { session.focusedFormFieldID = id }
        }
        .overlay(alignment: .top) {
            if screen.bool("isLoading") == true { ThunderstormExtensionLoadingBar() }
        }
    }

    @ViewBuilder
    private func fieldRow(_ field: ThunderstormExtensionNode) -> some View {
        switch field.type {
        case "form-separator":
            Divider().opacity(0.5)
        case "form-description":
            labelled(field.string("title")) {
                Text(verbatim: field.string("text") ?? "")
                    .foregroundStyle(ThunderstormStyle.Ink.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        case "form-link":
            if let target = field.string("target").flatMap(URL.init(string:)) {
                Link(field.string("text") ?? target.absoluteString, destination: target)
            }
        default:
            labelled(field.type == "form-checkbox" ? field.string("title") : (field.string("title") ?? "")) {
                VStack(alignment: .leading, spacing: 4) {
                    control(field)
                    if let error = field.string("error"), !error.isEmpty {
                        Text(verbatim: error).font(.caption).foregroundStyle(.red)
                    } else if let info = field.string("info"), !info.isEmpty {
                        Text(verbatim: info).font(.caption).foregroundStyle(ThunderstormStyle.Ink.tertiary)
                    }
                }
            }
        }
    }

    private func labelled<Content: View>(_ title: String?, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: ThunderstormStyle.Gap.loose) {
            Text(verbatim: title ?? "")
                .font(.system(size: 13))
                .foregroundStyle(ThunderstormStyle.Ink.secondary)
                .lineLimit(2)
                .multilineTextAlignment(.trailing)
                .frame(width: Self.labelWidth, alignment: .trailing)
            content()
                .frame(maxWidth: Self.fieldWidth, alignment: .leading)
            Spacer(minLength: 0)
        }
    }

    private func stringBinding(_ field: ThunderstormExtensionNode) -> Binding<String> {
        Binding(
            get: { session.formValues[field.string("id") ?? ""]?.string ?? "" },
            set: { session.setFormValue(.string($0), for: field) }
        )
    }

    @ViewBuilder
    private func control(_ field: ThunderstormExtensionNode) -> some View {
        let id = field.string("id") ?? ""
        switch field.type {
        case "form-textfield":
            TextField(field.string("placeholder") ?? "", text: stringBinding(field))
                .textFieldStyle(.roundedBorder)
                .focused($focusedField, equals: id)
                .onSubmit { submit() }
        case "form-password":
            SecureField(field.string("placeholder") ?? "", text: stringBinding(field))
                .textFieldStyle(.roundedBorder)
                .focused($focusedField, equals: id)
                .onSubmit { submit() }
        case "form-textarea":
            TextField(field.string("placeholder") ?? "", text: stringBinding(field), axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(3...10)
                .focused($focusedField, equals: id)
        case "form-checkbox":
            Toggle(field.string("label") ?? "", isOn: Binding(
                get: { session.formValues[id]?.bool ?? false },
                set: { session.setFormValue(.bool($0), for: field) }
            ))
            .toggleStyle(.checkbox)
        case "form-dropdown":
            Picker("", selection: stringBinding(field)) {
                ForEach(field.descendants(ofType: "dropdown-item")) { item in
                    Text(verbatim: item.string("title") ?? item.string("value") ?? "")
                        .tag(item.string("value") ?? "")
                }
            }
            .labelsHidden()
            .fixedSize()
        case "form-datepicker":
            DatePicker("", selection: Binding(
                get: { session.formValues[id]?.date ?? Date() },
                set: { session.setFormValue(.object(["$date": .string(ISO8601DateFormatter().string(from: $0))]), for: field) }
            ), displayedComponents: field.string("type") == "date" ? [.date] : [.date, .hourAndMinute])
            .labelsHidden()
            .fixedSize()
        case "form-tagpicker":
            ThunderstormExtensionTagPicker(session: session, field: field)
        case "form-filepicker":
            ThunderstormExtensionFilePicker(session: session, field: field)
        default:
            EmptyView()
        }
    }

    private func submit() {
        if let primary = session.primaryAction { session.perform(primary) }
    }
}

private struct ThunderstormExtensionTagPicker: View {
    @ObservedObject var session: ThunderstormExtensionSession
    let field: ThunderstormExtensionNode

    private var selected: [String] {
        session.formValues[field.string("id") ?? ""]?.array?.compactMap(\.string) ?? []
    }

    var body: some View {
        let items = field.descendants(ofType: "tagpicker-item")
        Menu {
            ForEach(items) { item in
                let value = item.string("value") ?? ""
                Toggle(item.string("title") ?? value, isOn: Binding(
                    get: { selected.contains(value) },
                    set: { isOn in
                        var next = selected.filter { $0 != value }
                        if isOn { next.append(value) }
                        session.setFormValue(.array(next.map { .string($0) }), for: field)
                    }
                ))
            }
        } label: {
            Text(verbatim: selected.isEmpty
                 ? (field.string("placeholder") ?? String(localized: "None"))
                 : items.filter { selected.contains($0.string("value") ?? "") }.compactMap { $0.string("title") }.joined(separator: ", "))
        }
        .fixedSize()
    }
}

private struct ThunderstormExtensionFilePicker: View {
    @ObservedObject var session: ThunderstormExtensionSession
    let field: ThunderstormExtensionNode

    var body: some View {
        let paths = session.formValues[field.string("id") ?? ""]?.array?.compactMap(\.string) ?? []
        HStack(spacing: ThunderstormStyle.Gap.standard) {
            Button(String(localized: "Choose…")) { choose() }
            if !paths.isEmpty {
                Text(verbatim: paths.map { ($0 as NSString).lastPathComponent }.joined(separator: ", "))
                    .foregroundStyle(ThunderstormStyle.Ink.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = field.bool("canChooseFiles") ?? true
        panel.canChooseDirectories = field.bool("canChooseDirectories") ?? false
        panel.allowsMultipleSelection = field.bool("allowMultipleSelection") ?? true
        // A level set on the panel does not hold: its modal session puts it
        // at the modal panel level, under the launcher. The launcher steps
        // below it instead while it is up.
        let response = ThunderstormWindowController.shared.withLauncherBelowModalLevel {
            panel.runModal()
        }
        guard response == .OK else { return }
        session.setFormValue(.array(panel.urls.map { .string($0.path) }), for: field)
    }
}

// MARK: - Feedback

private struct ThunderstormExtensionToastView: View {
    let toast: ThunderstormExtensionSession.Toast
    let onAction: (ThunderstormExtensionSession.Toast.Action) -> Void

    var body: some View {
        HStack(spacing: ThunderstormStyle.Gap.snug) {
            switch toast.style {
            case "ANIMATED":
                ProgressView().controlSize(.small)
            case "FAILURE":
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
            default:
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            }
            Text(verbatim: toast.title)
                .font(ThunderstormStyle.Fonts.footer)
                .foregroundStyle(ThunderstormStyle.Ink.primary)
                .lineLimit(1)
            if let message = toast.message, !message.isEmpty {
                Text(verbatim: message)
                    .font(ThunderstormStyle.Fonts.footer)
                    .foregroundStyle(ThunderstormStyle.Ink.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            // Its actions, which ⌘K lists too, with their shortcuts.
            ForEach([toast.primary, toast.secondary].compactMap { $0 }, id: \.title) { action in
                Button {
                    onAction(action)
                } label: {
                    Text(verbatim: action.title)
                }
                .buttonStyle(.plain)
                .font(ThunderstormStyle.Fonts.footer)
                .foregroundStyle(Color.accentColor)
                .help(Text(verbatim: ThunderstormExtensionAction.describe(shortcut: action.shortcut) ?? ""))
            }
        }
        .frame(maxWidth: 380, alignment: .leading)
    }
}

private struct ThunderstormExtensionFailureView: View {
    let title: String
    let message: String

    var body: some View {
        VStack(alignment: .leading, spacing: ThunderstormStyle.Gap.relaxed) {
            Label {
                Text(String(localized: "\(title) could not run"))
                    .font(.headline)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
            ScrollView {
                Text(verbatim: message)
                    .font(.system(.callout, design: .monospaced))
                    .foregroundStyle(ThunderstormStyle.Ink.secondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(ThunderstormStyle.Gap.wide)
        .padding(.bottom, ThunderstormStyle.Metric.footerHeight)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// MARK: - Images

// `ThunderstormExtensionImageView` and its cache: ThunderstormExtensionImages.swift.

// MARK: - Menu and shortcuts

enum ThunderstormExtensionMenu {
    /// Posted when a submenu opens or closes from the ⌘K menu: the launcher
    /// opens the menu again on the new level (`ThunderstormView`).
    static let reopenRequest = Notification.Name("ThunderstormExtensionMenu.reopenRequest")

    /// The ⌘K menu for what the command highlights: the open submenu's level
    /// (with Back first), else the panel's first level with its submenus as
    /// rows of their own, then the toast's actions while one is up.
    @MainActor
    static func items(for session: ThunderstormExtensionSession) -> [ThunderstormMenuItem] {
        let isForm = session.screen?.type == "form"
        if let submenu = session.openedSubmenu {
            var items = [
                ThunderstormMenuItem(
                    id: "extension-submenu-back",
                    title: String(localized: "Back"),
                    symbolName: "chevron.left"
                ) { [weak session] in
                    session?.closeSubmenu()
                    NotificationCenter.default.post(name: reopenRequest, object: nil)
                },
            ]
            items += rows(ThunderstormExtensionAction.entries(submenu), session: session, isForm: isForm, isFirstLevel: false, startsWithSection: true)
            return items
        }
        var items = rows(ThunderstormExtensionAction.entries(session.actionPanel), session: session, isForm: isForm, isFirstLevel: true, startsWithSection: false)
        if let toast = session.toast {
            for (index, action) in [toast.primary, toast.secondary].compactMap({ $0 }).enumerated() {
                items.append(ThunderstormMenuItem(
                    id: "extension-toast-\(index)",
                    title: action.title,
                    symbolName: "bell",
                    startsSection: index == 0 && !items.isEmpty,
                    shortcut: caps(for: action.shortcut)
                ) { [weak session] in
                    session?.performToastAction(action)
                })
            }
        }
        return items
    }

    /// What a held chord can run while the command is on screen: the menu's
    /// rows, then every action inside a submenu that declares a shortcut of
    /// its own, so "Copy as…" shortcuts work without opening the submenu.
    /// The ⌘K menu itself still shows one level (`items(for:)`).
    @MainActor
    static func chordItems(for session: ThunderstormExtensionSession) -> [ThunderstormMenuItem] {
        var chords = Self.items(for: session)
        let listed = Set(chords.map(\.id))
        let isForm = session.screen?.type == "form"
        for action in ThunderstormExtensionAction.allActions(session.actionPanel)
        where !listed.contains(action.id) && action.node["shortcut"] != nil {
            chords.append(Self.item(for: action, isPrimary: false, isSecondary: false, startsSection: false, isForm: isForm) { [weak session] in
                session?.perform(action)
            })
        }
        return chords
    }

    @MainActor
    private static func rows(
        _ entries: [ThunderstormExtensionAction.Entry],
        session: ThunderstormExtensionSession,
        isForm: Bool,
        isFirstLevel: Bool,
        startsWithSection: Bool
    ) -> [ThunderstormMenuItem] {
        var actionCount = 0
        var rows: [ThunderstormMenuItem] = []
        for (index, entry) in entries.enumerated() {
            let startsSection = index == 0 ? startsWithSection : entry.section != entries[index - 1].section
            switch entry {
            case .action(let action):
                rows.append(item(
                    for: action,
                    isPrimary: isFirstLevel && actionCount == 0,
                    isSecondary: isFirstLevel && actionCount == 1,
                    startsSection: startsSection,
                    isForm: isForm
                ) { [weak session] in
                    session?.perform(action)
                })
                actionCount += 1
            case .submenu(let node, _):
                rows.append(ThunderstormMenuItem(
                    id: node.id,
                    title: (node.string("title") ?? String(localized: "More")) + " …",
                    symbolName: submenuSymbol(node),
                    startsSection: startsSection,
                    shortcut: caps(for: node["shortcut"])
                ) { [weak session] in
                    session?.openSubmenu(node)
                    NotificationCenter.default.post(name: reopenRequest, object: nil)
                })
            }
        }
        return rows
    }

    @MainActor
    static func item(
        for action: ThunderstormExtensionAction,
        isPrimary: Bool,
        isSecondary: Bool,
        startsSection: Bool,
        isForm: Bool = false,
        perform: @escaping @MainActor () -> Void
    ) -> ThunderstormMenuItem {
        // A form keeps ↵ for its fields and submits on ⌘↵.
        let shortcutCaps: [String]?
        if isPrimary {
            shortcutCaps = isForm ? ["⌘", "↵"] : ["↵"]
        } else if isSecondary, !isForm {
            shortcutCaps = ["⌘", "↵"]
        } else {
            shortcutCaps = caps(for: action.node["shortcut"])
        }
        return ThunderstormMenuItem(
            id: action.id,
            title: action.title,
            symbolName: symbol(for: action),
            startsSection: startsSection,
            shortcut: shortcutCaps,
            isDestructive: action.isDestructive,
            action: perform
        )
    }

    /// Key caps for a declared shortcut, one cap per modifier and one for the
    /// key ("⌘", "⇧", "Space").
    static func caps(for shortcut: ThunderstormJSON?) -> [String]? {
        guard let described = ThunderstormExtensionAction.describe(shortcut: shortcut), !described.isEmpty else { return nil }
        let modifierGlyphs: Set<Character> = ["⌃", "⌥", "⇧", "⌘"]
        var caps: [String] = []
        var rest = Substring(described)
        while let first = rest.first, modifierGlyphs.contains(first) {
            caps.append(String(first))
            rest = rest.dropFirst()
        }
        if !rest.isEmpty { caps.append(String(rest)) }
        return caps
    }

    private static func submenuSymbol(_ node: ThunderstormExtensionNode) -> String {
        if case .symbol(let name, _) = ThunderstormExtensionImage.resolve(node["icon"], assets: URL(fileURLWithPath: "/")) {
            return name
        }
        return "chevron.right"
    }

    private static func symbol(for action: ThunderstormExtensionAction) -> String {
        if case .symbol(let name, _) = ThunderstormExtensionImage.resolve(action.node["icon"], assets: URL(fileURLWithPath: "/")) {
            return name
        }
        switch action.kind {
        case "copy": return "doc.on.doc"
        case "paste": return "doc.on.clipboard"
        case "open": return "arrow.up.forward.app"
        case "show-in-finder": return "folder"
        case "trash": return "trash"
        case "submit": return "checkmark.circle"
        case "quicklook": return "eye"
        case "pick-date": return "calendar"
        case "create-quicklink": return "link.badge.plus"
        case "create-snippet": return "text.badge.plus"
        default: return "circle"
        }
    }
}

/// The command's own key equivalents while it is on screen: every shortcut
/// an action declares, a submenu's actions included. ↵ and ⌘↵ are the
/// launcher's key monitor's.
struct ThunderstormExtensionShortcutButtons: View {
    @ObservedObject var session: ThunderstormExtensionSession
    let beforePerforming: () -> Void

    var body: some View {
        let actions = ThunderstormExtensionAction.allActions(session.actionPanel)
        Group {
            ForEach(actions.filter { Self.keyboardShortcut(for: $0) != nil }) { action in
                if let shortcut = Self.keyboardShortcut(for: action) {
                    Button("") {
                        beforePerforming()
                        session.perform(action)
                    }
                    .keyboardShortcut(shortcut)
                }
            }
        }
    }

    static func keyboardShortcut(for action: ThunderstormExtensionAction) -> KeyboardShortcut? {
        guard let json = action.node["shortcut"] else { return nil }
        let value = json["macOS"] ?? json
        guard let key = value["key"]?.string else { return nil }
        let names: [String: KeyEquivalent] = [
            "return": .return, "enter": .return, "delete": .delete, "backspace": .delete, "deleteForward": .deleteForward,
            "arrowUp": .upArrow, "arrowDown": .downArrow, "arrowLeft": .leftArrow, "arrowRight": .rightArrow,
            "tab": .tab, "escape": .escape, "space": .space, "pageUp": .pageUp, "pageDown": .pageDown,
            "home": .home, "end": .end,
        ]
        let equivalent: KeyEquivalent
        if let named = names[key] {
            equivalent = named
        } else if let character = key.lowercased().first, key.count == 1 {
            equivalent = KeyEquivalent(character)
        } else {
            return nil
        }
        var modifiers: EventModifiers = []
        for modifier in (value["modifiers"]?.array ?? []).compactMap(\.string) {
            switch modifier {
            case "cmd": modifiers.insert(.command)
            case "shift": modifiers.insert(.shift)
            case "opt": modifiers.insert(.option)
            case "ctrl": modifiers.insert(.control)
            default: break
            }
        }
        guard !modifiers.isEmpty else { return nil }
        return KeyboardShortcut(equivalent, modifiers: modifiers)
    }
}
