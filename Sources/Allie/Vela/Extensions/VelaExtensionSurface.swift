import AllieKit
//
//  VelaExtensionSurface.swift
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

struct VelaExtensionSurface: View {
    @ObservedObject var session: VelaExtensionSession
    let onOpenActions: () -> Void

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            if let toast = session.toast {
                VelaExtensionToastView(toast: toast) { action in
                    session.performToastAction(action)
                }
                .padding(.leading, VelaStyle.Metric.footerCircle + VelaStyle.Gap.standard * 2)
                .frame(height: VelaStyle.Metric.footerHeight)
                .transition(.opacity)
            }
        }
        .animation(DroppyAnimation.hoverQuick, value: session.toast)
    }

    @ViewBuilder
    private var content: some View {
        if let failure = session.failure {
            VelaExtensionFailureView(title: session.title, message: failure)
        } else if let screen = session.screen {
            switch screen.type {
            case "list":
                VelaExtensionListView(session: session, screen: screen, onOpenActions: onOpenActions)
            case "grid":
                VelaExtensionGridView(session: session, screen: screen, onOpenActions: onOpenActions)
            case "detail":
                VelaExtensionDetailView(
                    node: screen,
                    assets: session.installedExtension.assetsDirectory,
                    scroll: session.detailScroll
                )
            case "form":
                VelaExtensionFormView(session: session, screen: screen)
            default:
                VelaEmptyResults(text: String(localized: "This command has nothing to show."), symbolName: "puzzlepiece.extension")
            }
        } else if session.isNoView {
            VelaEmptyResults(text: String(localized: "Running \(session.title)…"), isSearching: true)
        } else {
            VelaEmptyResults(text: String(localized: "Opening \(session.title)…"), isSearching: true)
        }
    }
}

// MARK: - List

private struct VelaExtensionListView: View {
    @ObservedObject var session: VelaExtensionSession
    let screen: VelaExtensionNode
    let onOpenActions: () -> Void

    private var assets: URL { session.installedExtension.assetsDirectory }

    var body: some View {
        VStack(spacing: 0) {
            if screen.bool("isShowingDetail") == true {
                HStack(spacing: 0) {
                    rows
                        .frame(width: VelaStyle.Metric.windowWidth * 0.4)
                    Divider().opacity(0.5)
                    VelaExtensionDetailView(node: session.selectedItem?.slot("detail"), assets: assets)
                }
            } else {
                rows
            }
        }
        .overlay(alignment: .top) {
            if screen.bool("isLoading") == true {
                VelaExtensionLoadingBar()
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
                                VelaSectionHeader(title: title, isFirst: index == 0)
                            }
                            ForEach(section.items) { item in
                                let key = session.itemKey(item)
                                VelaExtensionItemRow(
                                    item: item,
                                    assets: assets,
                                    isSelected: key == session.selectedItemID,
                                    compact: screen.bool("isShowingDetail") == true
                                )
                                .frame(height: VelaLayout.resultsRowHeight)
                                .id(key)
                                .onTapGesture {
                                    session.select(key)
                                    if let primary = session.primaryAction { session.perform(primary) }
                                }
                                .velaRightClick {
                                    session.select(key)
                                    onOpenActions()
                                }
                            }
                        }
                    }
                    .padding(.horizontal, VelaStyle.Gap.standard)
                    .padding(.top, VelaStyle.Gap.tight)
                    .padding(.bottom, VelaStyle.Metric.footerHeight)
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
            VelaExtensionEmptyView(node: empty, assets: assets)
        } else if screen.bool("isLoading") == true {
            VelaEmptyResults(text: String(localized: "Loading…"), isSearching: true)
        } else {
            VelaEmptyResults(text: String(localized: "No results"))
        }
    }
}

private struct VelaExtensionItemRow: View {
    let item: VelaExtensionNode
    let assets: URL
    let isSelected: Bool
    var compact = false

    @State private var hovered = false
    /// The launcher's resolved appearance picks an extension's light or dark
    /// icon and colour variants (they defaulted to dark in every appearance).
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let icon = VelaExtensionTooltip.split(item["icon"])
        HStack(spacing: VelaStyle.Gap.relaxed) {
            VelaExtensionImageView(
                image: VelaExtensionImage.resolve(icon.value, assets: assets, appearanceIsDark: colorScheme == .dark),
                size: VelaStyle.Metric.listIcon
            )
            .frame(width: VelaStyle.Metric.listIcon, height: VelaStyle.Metric.listIcon)
            .help(Text(verbatim: icon.tooltip ?? ""))

            Text(verbatim: item.string("title") ?? "")
                .font(VelaStyle.Fonts.listTitle)
                .foregroundStyle(VelaStyle.Ink.primary)
                .lineLimit(1)
                .help(Text(verbatim: VelaExtensionTooltip.split(item["title"]).tooltip ?? ""))

            if !compact, let subtitle = item.string("subtitle"), !subtitle.isEmpty {
                Text(verbatim: subtitle)
                    .font(VelaStyle.Fonts.listTitle)
                    .foregroundStyle(VelaStyle.Ink.tertiary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .layoutPriority(-1)
                    .help(Text(verbatim: VelaExtensionTooltip.split(item["subtitle"]).tooltip ?? ""))
            }

            Spacer(minLength: VelaStyle.Gap.standard)

            if !compact {
                VelaExtensionAccessories(accessories: item["accessories"]?.array ?? [], assets: assets)
            }
        }
        .padding(.horizontal, VelaStyle.Gap.standard)
        .padding(.vertical, VelaStyle.Gap.snug)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: VelaStyle.Corner.listRow, style: .continuous)
                .fill(isSelected ? VelaStyle.Ink.selectedRow : (hovered ? VelaStyle.Ink.hoveredRow : .clear))
        )
        .contentShape(Rectangle())
        .velaArmedHover($hovered)
    }
}

/// A title, subtitle or icon that comes as `{ value, tooltip }`.
enum VelaExtensionTooltip {
    static func split(_ json: VelaJSON?) -> (value: VelaJSON?, tooltip: String?) {
        guard let json, let object = json.object, object["tooltip"] != nil,
              let value = object["value"] else { return (json, nil) }
        return (value, object["tooltip"]?.string)
    }
}

private struct VelaExtensionAccessories: View {
    let accessories: [VelaJSON]
    let assets: URL
    /// The launcher's resolved appearance picks an extension's light or dark
    /// icon and colour variants (they defaulted to dark in every appearance).
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        HStack(spacing: VelaStyle.Gap.standard) {
            ForEach(Array(accessories.prefix(4).enumerated()), id: \.offset) { _, accessory in
                accessoryView(accessory)
                    .help(accessory["tooltip"]?.string ?? "")
            }
        }
        .lineLimit(1)
    }

    private var isDark: Bool { colorScheme == .dark }

    @ViewBuilder
    private func accessoryView(_ accessory: VelaJSON) -> some View {
        HStack(spacing: VelaStyle.Gap.tight) {
            if let icon = accessory["icon"], !icon.isNull {
                VelaExtensionImageView(image: VelaExtensionImage.resolve(icon, assets: assets, appearanceIsDark: isDark), size: 14)
                    .frame(width: 14, height: 14)
            }
            if let tag = accessory["tag"], !tag.isNull {
                let value = tag["value"] ?? tag
                let color = VelaExtensionColor.resolve(tag["color"], appearanceIsDark: isDark) ?? .secondary
                Text(verbatim: Self.text(value))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(color)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Capsule().fill(color.opacity(0.15)))
            } else if let date = accessory["date"], !date.isNull {
                let value = date["value"] ?? date
                Text(verbatim: value.date.map(Self.relative) ?? "")
                    .font(VelaStyle.Fonts.listAccessory)
                    .foregroundStyle(VelaExtensionColor.resolve(date["color"], appearanceIsDark: isDark) ?? VelaStyle.Ink.secondary)
            } else if let text = accessory["text"], !text.isNull {
                let value = text["value"] ?? text
                Text(verbatim: Self.text(value))
                    .font(VelaStyle.Fonts.listAccessory)
                    .foregroundStyle(VelaExtensionColor.resolve(text["color"], appearanceIsDark: isDark) ?? VelaStyle.Ink.secondary)
            }
        }
    }

    static func text(_ value: VelaJSON) -> String {
        if let date = value.date, value["$date"] != nil { return relative(date) }
        return value.string ?? ""
    }

    static func relative(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .short
        return formatter.localizedString(for: date, relativeTo: Date())
    }
}

private struct VelaExtensionEmptyView: View {
    let node: VelaExtensionNode
    let assets: URL
    /// The launcher's resolved appearance picks an extension's light or dark
    /// icon and colour variants (they defaulted to dark in every appearance).
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(spacing: VelaStyle.Gap.relaxed) {
            let image = VelaExtensionImage.resolve(node["icon"], assets: assets, appearanceIsDark: colorScheme == .dark)
            if image != .none {
                VelaExtensionImageView(image: image, size: 40)
                    .frame(width: 40, height: 40)
            }
            if let title = node.string("title"), !title.isEmpty {
                Text(verbatim: title)
                    .font(.headline)
                    .foregroundStyle(VelaStyle.Ink.primary)
            }
            if let description = node.string("description"), !description.isEmpty {
                Text(verbatim: description)
                    .font(VelaStyle.Fonts.listAccessory)
                    .foregroundStyle(VelaStyle.Ink.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .padding(VelaStyle.Gap.wide)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A hairline under the search bar with a highlight sweeping along it
/// while the command loads: the whole width, no track, nothing to read.
private struct VelaExtensionLoadingBar: View {
    @EnvironmentObject private var surfaceArrival: VelaSurfaceArrival
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var startedAt = Date.now

    var body: some View {
        TimelineView(.animation(paused: reduceMotion || !surfaceArrival.isShown)) { context in
            GeometryReader { proxy in
                let width = proxy.size.width
                let span = width * 0.3
                let phase = context.date.timeIntervalSince(startedAt).truncatingRemainder(dividingBy: 1.1) / 1.1
                LinearGradient(
                    colors: [.clear, VelaStyle.Ink.secondary, .clear],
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
struct VelaExtensionHeaderDropdown: View {
    @ObservedObject var session: VelaExtensionSession
    let isOpen: Bool
    let action: () -> Void

    @State private var hovered = false

    var body: some View {
        if session.searchBarDropdown != nil, let title = session.dropdownTitle {
            Button(action: action) {
                HStack(spacing: VelaStyle.Gap.snug) {
                    Text(verbatim: title)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(VelaStyle.Ink.primary)
                        .lineLimit(1)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(VelaStyle.Ink.secondary)
                }
                .padding(.horizontal, VelaStyle.Gap.relaxed)
                .padding(.vertical, VelaStyle.Gap.snug)
                .background(
                    RoundedRectangle(cornerRadius: VelaStyle.Corner.footerButton, style: .continuous)
                        .fill(isOpen || hovered ? VelaStyle.Ink.hoveredRow : VelaStyle.Ink.controlFill)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .velaArmedHover($hovered)
            .help(Text(verbatim: (session.searchBarDropdown?.string("tooltip")).map { $0 + " (⌘P)" } ?? "⌘P"))
            .padding(.leading, VelaStyle.Gap.standard)
            .fixedSize()
        }
    }
}

// MARK: - Grid

private struct VelaExtensionGridView: View {
    @ObservedObject var session: VelaExtensionSession
    let screen: VelaExtensionNode
    let onOpenActions: () -> Void

    private var assets: URL { session.installedExtension.assetsDirectory }

    var body: some View {
        let sections = session.sections
        let columns = Array(repeating: GridItem(.flexible(), spacing: VelaStyle.Gap.standard), count: max(session.gridColumns, 1))
        // The dropdown is the launcher's search bar's (`VelaExtensionHeaderDropdown`).
        VStack(spacing: 0) {
            if sections.isEmpty {
                if let empty = screen.content.first(where: { $0.type == "grid-empty-view" }) {
                    VelaExtensionEmptyView(node: empty, assets: assets)
                } else {
                    VelaEmptyResults(text: screen.bool("isLoading") == true ? String(localized: "Loading…") : String(localized: "No results"), isSearching: screen.bool("isLoading") == true)
                }
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: VelaStyle.Gap.standard) {
                            ForEach(Array(sections.enumerated()), id: \.offset) { index, section in
                                if let title = section.title, !title.isEmpty {
                                    VelaSectionHeader(title: title, isFirst: index == 0)
                                }
                                LazyVGrid(columns: columns, spacing: VelaStyle.Gap.standard) {
                                    ForEach(section.items) { item in
                                        let key = session.itemKey(item)
                                        VelaExtensionGridCell(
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
                                        .velaRightClick {
                                            session.select(key)
                                            onOpenActions()
                                        }
                                    }
                                }
                            }
                        }
                        .padding(.horizontal, VelaStyle.Gap.loose)
                        .padding(.top, VelaStyle.Gap.tight)
                        .padding(.bottom, VelaStyle.Metric.footerHeight)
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
                VelaExtensionLoadingBar()
            }
        }
    }

    /// The longest side a cell's image can be drawn at: a column's width,
    /// or its height for a tall cell. Images decode at this size.
    private var imageSide: CGFloat {
        let columns = CGFloat(max(session.gridColumns, 1))
        let width = (VelaStyle.Metric.windowWidth - VelaStyle.Gap.loose * 2) / columns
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

private struct VelaExtensionGridCell: View {
    let item: VelaExtensionNode
    let assets: URL
    let isSelected: Bool
    let aspectRatio: CGFloat
    let imageSide: CGFloat

    @State private var hovered = false
    /// The launcher's resolved appearance picks an extension's light or dark
    /// icon and colour variants (they defaulted to dark in every appearance).
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: VelaStyle.Gap.tight) {
            ZStack {
                RoundedRectangle(cornerRadius: VelaStyle.Corner.listRow, style: .continuous)
                    .fill(VelaStyle.Ink.controlFill)
                contentImage
                    .padding(VelaStyle.Gap.standard)
            }
            .aspectRatio(aspectRatio, contentMode: .fit)
            .overlay(
                RoundedRectangle(cornerRadius: VelaStyle.Corner.listRow, style: .continuous)
                    .strokeBorder(Color.accentColor, lineWidth: isSelected ? 3 : 0)
            )
            .background(
                RoundedRectangle(cornerRadius: VelaStyle.Corner.listRow, style: .continuous)
                    .fill(hovered && !isSelected ? VelaStyle.Ink.hoveredRow : .clear)
            )
            if let title = item.string("title"), !title.isEmpty {
                Text(verbatim: title)
                    .font(.caption.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(VelaStyle.Ink.primary)
                    .lineLimit(1)
            }
            if let subtitle = item.string("subtitle"), !subtitle.isEmpty {
                Text(verbatim: subtitle)
                    .font(.caption2)
                    .foregroundStyle(VelaStyle.Ink.secondary)
                    .lineLimit(1)
            }
        }
        .contentShape(Rectangle())
        .velaArmedHover($hovered)
    }

    @ViewBuilder
    private var contentImage: some View {
        let content = item["content"]
        if let color = content?["color"], let resolved = VelaExtensionColor.resolve(color, appearanceIsDark: colorScheme == .dark) {
            RoundedRectangle(cornerRadius: VelaStyle.Corner.thumbnail, style: .continuous).fill(resolved)
        } else {
            let value = content?["value"] ?? content
            VelaExtensionImageView(
                image: VelaExtensionImage.resolve(value, assets: assets, appearanceIsDark: colorScheme == .dark),
                size: nil,
                maxSide: imageSide
            )
        }
    }
}

// MARK: - Detail

struct VelaExtensionDetailView: View {
    let node: VelaExtensionNode?
    let assets: URL
    /// ↑ and ↓ on a detail page (`VelaExtensionSession.scrollDetail`).
    var scroll = VelaExtensionSession.DetailScroll(tick: 0, delta: 0)

    var body: some View {
        if let node {
            HStack(alignment: .top, spacing: 0) {
                ScrollView {
                    VelaExtensionMarkdown(markdown: node.string("markdown") ?? "", assets: assets)
                        .padding(.horizontal, VelaStyle.Gap.wide)
                        .padding(.top, VelaStyle.Gap.standard)
                        .padding(.bottom, VelaStyle.Metric.footerHeight)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(VelaExtensionScrollProbe(scroll: scroll))
                }
                .scrollIndicators(.hidden)
                if let metadata = node.slot("metadata") {
                    Divider().opacity(0.5)
                    VelaExtensionMetadataView(node: metadata, assets: assets)
                        .frame(width: 240)
                }
            }
            .overlay(alignment: .top) {
                if node.bool("isLoading") == true { VelaExtensionLoadingBar() }
            }
        } else {
            Color.clear
        }
    }
}

/// Scrolls the scroll view it sits in when the keys ask, by the points they
/// ask for, with the clip view's own animation.
private struct VelaExtensionScrollProbe: NSViewRepresentable {
    let scroll: VelaExtensionSession.DetailScroll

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

private struct VelaExtensionMetadataView: View {
    let node: VelaExtensionNode
    let assets: URL
    /// The launcher's resolved appearance picks an extension's light or dark
    /// icon and colour variants (they defaulted to dark in every appearance).
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: VelaStyle.Gap.relaxed) {
                ForEach(node.content) { entry in
                    row(entry)
                }
            }
            .padding(VelaStyle.Gap.loose)
            .padding(.bottom, VelaStyle.Metric.footerHeight)
        }
        .scrollIndicators(.hidden)
    }

    @ViewBuilder
    private func row(_ entry: VelaExtensionNode) -> some View {
        switch entry.type {
        case "metadata-separator":
            Divider().opacity(0.5)
        case "metadata-label":
            VStack(alignment: .leading, spacing: 2) {
                caption(entry.string("title"))
                HStack(spacing: VelaStyle.Gap.tight) {
                    let icon = VelaExtensionImage.resolve(entry["icon"], assets: assets, appearanceIsDark: colorScheme == .dark)
                    if icon != .none {
                        VelaExtensionImageView(image: icon, size: 14).frame(width: 14, height: 14)
                    }
                    Text(verbatim: entry.string("text") ?? "")
                        .font(.callout)
                        .foregroundStyle(VelaExtensionColor.resolve(entry["text"]?["color"], appearanceIsDark: colorScheme == .dark) ?? VelaStyle.Ink.primary)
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
                VelaExtensionFlow(spacing: 4) {
                    ForEach(entry.content) { tag in
                        let color = VelaExtensionColor.resolve(tag["color"], appearanceIsDark: colorScheme == .dark) ?? .secondary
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
            .foregroundStyle(VelaStyle.Ink.secondary)
    }
}

/// Lays tags out in rows that wrap.
private struct VelaExtensionFlow: Layout {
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
struct VelaExtensionMarkdown: View {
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
        VStack(alignment: .leading, spacing: VelaStyle.Gap.standard) {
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
                Text(verbatim: ordered ?? "•").foregroundStyle(VelaStyle.Ink.secondary)
                inline(text).fixedSize(horizontal: false, vertical: true)
            }
        case .quote(let text):
            HStack(spacing: VelaStyle.Gap.standard) {
                RoundedRectangle(cornerRadius: 1).fill(VelaStyle.Ink.outline).frame(width: 3)
                inline(text).foregroundStyle(VelaStyle.Ink.secondary)
            }
        case .code(let code):
            ScrollView(.horizontal, showsIndicators: false) {
                Text(verbatim: code)
                    .font(.system(.callout, design: .monospaced))
                    .padding(VelaStyle.Gap.relaxed)
            }
            .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(VelaStyle.Ink.controlFill))
        case .image(let source, _):
            // As large as the page allows, unless the command asked for a
            // size; never wider than the page.
            let size = Self.requestedSize(source)
            VelaExtensionImageView(
                image: VelaExtensionImage.resolve(.string(Self.strippingSizeQuery(source)), assets: assets),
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
            Grid(alignment: .leading, horizontalSpacing: VelaStyle.Gap.loose, verticalSpacing: VelaStyle.Gap.snug) {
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
            .padding(VelaStyle.Gap.relaxed)
        }
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(VelaStyle.Ink.controlFill))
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

private struct VelaExtensionFormView: View {
    @ObservedObject var session: VelaExtensionSession
    let screen: VelaExtensionNode

    /// Mirrors `session.focusedFormFieldID` both ways: the keys move it
    /// there, a click moves it here.
    @FocusState private var focusedField: String?

    private static let labelWidth: CGFloat = 160
    private static let fieldWidth: CGFloat = 420

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: VelaStyle.Gap.relaxed) {
                ForEach(screen.content) { field in
                    fieldRow(field)
                }
            }
            // One centred column: labels right-aligned against the fields,
            // the fields no wider than a form's field reads.
            .frame(maxWidth: Self.labelWidth + VelaStyle.Gap.loose + Self.fieldWidth)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, VelaStyle.Gap.wide)
            .padding(.top, VelaStyle.Gap.loose)
            .padding(.bottom, VelaStyle.Metric.footerHeight + VelaStyle.Gap.standard)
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
            if screen.bool("isLoading") == true { VelaExtensionLoadingBar() }
        }
    }

    @ViewBuilder
    private func fieldRow(_ field: VelaExtensionNode) -> some View {
        switch field.type {
        case "form-separator":
            Divider().opacity(0.5)
        case "form-description":
            labelled(field.string("title")) {
                Text(verbatim: field.string("text") ?? "")
                    .foregroundStyle(VelaStyle.Ink.secondary)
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
                        Text(verbatim: info).font(.caption).foregroundStyle(VelaStyle.Ink.tertiary)
                    }
                }
            }
        }
    }

    private func labelled<Content: View>(_ title: String?, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: VelaStyle.Gap.loose) {
            Text(verbatim: title ?? "")
                .font(.system(size: 13))
                .foregroundStyle(VelaStyle.Ink.secondary)
                .lineLimit(2)
                .multilineTextAlignment(.trailing)
                .frame(width: Self.labelWidth, alignment: .trailing)
            content()
                .frame(maxWidth: Self.fieldWidth, alignment: .leading)
            Spacer(minLength: 0)
        }
    }

    private func stringBinding(_ field: VelaExtensionNode) -> Binding<String> {
        Binding(
            get: { session.formValues[field.string("id") ?? ""]?.string ?? "" },
            set: { session.setFormValue(.string($0), for: field) }
        )
    }

    @ViewBuilder
    private func control(_ field: VelaExtensionNode) -> some View {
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
            VelaExtensionTagPicker(session: session, field: field)
        case "form-filepicker":
            VelaExtensionFilePicker(session: session, field: field)
        default:
            EmptyView()
        }
    }

    private func submit() {
        if let primary = session.primaryAction { session.perform(primary) }
    }
}

private struct VelaExtensionTagPicker: View {
    @ObservedObject var session: VelaExtensionSession
    let field: VelaExtensionNode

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

private struct VelaExtensionFilePicker: View {
    @ObservedObject var session: VelaExtensionSession
    let field: VelaExtensionNode

    var body: some View {
        let paths = session.formValues[field.string("id") ?? ""]?.array?.compactMap(\.string) ?? []
        HStack(spacing: VelaStyle.Gap.standard) {
            Button(String(localized: "Choose…")) { choose() }
            if !paths.isEmpty {
                Text(verbatim: paths.map { ($0 as NSString).lastPathComponent }.joined(separator: ", "))
                    .foregroundStyle(VelaStyle.Ink.secondary)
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
        let response = VelaWindowController.shared.withLauncherBelowModalLevel {
            panel.runModal()
        }
        guard response == .OK else { return }
        session.setFormValue(.array(panel.urls.map { .string($0.path) }), for: field)
    }
}

// MARK: - Feedback

private struct VelaExtensionToastView: View {
    let toast: VelaExtensionSession.Toast
    let onAction: (VelaExtensionSession.Toast.Action) -> Void

    var body: some View {
        HStack(spacing: VelaStyle.Gap.snug) {
            switch toast.style {
            case "ANIMATED":
                ProgressView().controlSize(.small)
            case "FAILURE":
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
            default:
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            }
            Text(verbatim: toast.title)
                .font(VelaStyle.Fonts.footer)
                .foregroundStyle(VelaStyle.Ink.primary)
                .lineLimit(1)
            if let message = toast.message, !message.isEmpty {
                Text(verbatim: message)
                    .font(VelaStyle.Fonts.footer)
                    .foregroundStyle(VelaStyle.Ink.secondary)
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
                .font(VelaStyle.Fonts.footer)
                .foregroundStyle(Color.accentColor)
                .help(Text(verbatim: VelaExtensionAction.describe(shortcut: action.shortcut) ?? ""))
            }
        }
        .frame(maxWidth: 380, alignment: .leading)
    }
}

private struct VelaExtensionFailureView: View {
    let title: String
    let message: String

    var body: some View {
        VStack(alignment: .leading, spacing: VelaStyle.Gap.relaxed) {
            Label {
                Text(String(localized: "\(title) could not run"))
                    .font(.headline)
            } icon: {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
            ScrollView {
                Text(verbatim: message)
                    .font(.system(.callout, design: .monospaced))
                    .foregroundStyle(VelaStyle.Ink.secondary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(VelaStyle.Gap.wide)
        .padding(.bottom, VelaStyle.Metric.footerHeight)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// MARK: - Images

// `VelaExtensionImageView` and its cache: VelaExtensionImages.swift.

// MARK: - Menu and shortcuts

enum VelaExtensionMenu {
    /// Posted when a submenu opens or closes from the ⌘K menu: the launcher
    /// opens the menu again on the new level (`VelaView`).
    static let reopenRequest = Notification.Name("VelaExtensionMenu.reopenRequest")

    /// The ⌘K menu for what the command highlights: the open submenu's level
    /// (with Back first), else the panel's first level with its submenus as
    /// rows of their own, then the toast's actions while one is up.
    @MainActor
    static func items(for session: VelaExtensionSession) -> [VelaMenuItem] {
        let isForm = session.screen?.type == "form"
        if let submenu = session.openedSubmenu {
            var items = [
                VelaMenuItem(
                    id: "extension-submenu-back",
                    title: String(localized: "Back"),
                    symbolName: "chevron.left"
                ) { [weak session] in
                    session?.closeSubmenu()
                    NotificationCenter.default.post(name: reopenRequest, object: nil)
                },
            ]
            items += rows(VelaExtensionAction.entries(submenu), session: session, isForm: isForm, isFirstLevel: false, startsWithSection: true)
            return items
        }
        var items = rows(VelaExtensionAction.entries(session.actionPanel), session: session, isForm: isForm, isFirstLevel: true, startsWithSection: false)
        if let toast = session.toast {
            for (index, action) in [toast.primary, toast.secondary].compactMap({ $0 }).enumerated() {
                items.append(VelaMenuItem(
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
    static func chordItems(for session: VelaExtensionSession) -> [VelaMenuItem] {
        var chords = Self.items(for: session)
        let listed = Set(chords.map(\.id))
        let isForm = session.screen?.type == "form"
        for action in VelaExtensionAction.allActions(session.actionPanel)
        where !listed.contains(action.id) && action.node["shortcut"] != nil {
            chords.append(Self.item(for: action, isPrimary: false, isSecondary: false, startsSection: false, isForm: isForm) { [weak session] in
                session?.perform(action)
            })
        }
        return chords
    }

    @MainActor
    private static func rows(
        _ entries: [VelaExtensionAction.Entry],
        session: VelaExtensionSession,
        isForm: Bool,
        isFirstLevel: Bool,
        startsWithSection: Bool
    ) -> [VelaMenuItem] {
        var actionCount = 0
        var rows: [VelaMenuItem] = []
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
                rows.append(VelaMenuItem(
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
        for action: VelaExtensionAction,
        isPrimary: Bool,
        isSecondary: Bool,
        startsSection: Bool,
        isForm: Bool = false,
        perform: @escaping @MainActor () -> Void
    ) -> VelaMenuItem {
        // A form keeps ↵ for its fields and submits on ⌘↵.
        let shortcutCaps: [String]?
        if isPrimary {
            shortcutCaps = isForm ? ["⌘", "↵"] : ["↵"]
        } else if isSecondary, !isForm {
            shortcutCaps = ["⌘", "↵"]
        } else {
            shortcutCaps = caps(for: action.node["shortcut"])
        }
        return VelaMenuItem(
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
    static func caps(for shortcut: VelaJSON?) -> [String]? {
        guard let described = VelaExtensionAction.describe(shortcut: shortcut), !described.isEmpty else { return nil }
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

    private static func submenuSymbol(_ node: VelaExtensionNode) -> String {
        if case .symbol(let name, _) = VelaExtensionImage.resolve(node["icon"], assets: URL(fileURLWithPath: "/")) {
            return name
        }
        return "chevron.right"
    }

    private static func symbol(for action: VelaExtensionAction) -> String {
        if case .symbol(let name, _) = VelaExtensionImage.resolve(action.node["icon"], assets: URL(fileURLWithPath: "/")) {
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
struct VelaExtensionShortcutButtons: View {
    @ObservedObject var session: VelaExtensionSession
    let beforePerforming: () -> Void

    var body: some View {
        let actions = VelaExtensionAction.allActions(session.actionPanel)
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

    static func keyboardShortcut(for action: VelaExtensionAction) -> KeyboardShortcut? {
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
