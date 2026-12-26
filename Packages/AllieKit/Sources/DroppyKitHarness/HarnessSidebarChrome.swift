//
//  HarnessSidebarChrome.swift
//  DroppyKitHarness
//
//  The two sidebar pieces the copied panel does not carry, because in Droppy
//  they live inside `SettingsView` itself and that file is bound to the app's
//  tabs, droplet catalogue and preference keys.
//
//  Both are transcriptions of that file, not new designs: the search capsule is
//  `SettingsView.sidebarSearchField` with its keyboard handling removed, and the
//  width is `SettingsView.computeSidebarWidth()` with the section-header term
//  dropped, because the harness sidebar has no section headers.
//

import AppKit
import SwiftUI
import DroppyKit

/// The search capsule at the top of the sidebar.
///
/// Copied from `SettingsView.sidebarSearchField`: a 30pt capsule filled at 7%,
/// 9pt inner inset, 6pt content spacing, a 12pt medium glyph at 85% secondary,
/// a 13pt field, and a clear button that appears only once there is something
/// to clear.
struct HarnessSidebarSearchField: View {
    @Binding var text: String

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(AdaptiveColors.secondaryTextAuto.opacity(0.85))

            TextField("Search", text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .frame(maxWidth: .infinity)

            if !text.isEmpty {
                Button {
                    text = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12))
                        .foregroundStyle(AdaptiveColors.secondaryTextAuto.opacity(0.75))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text("Clear search"))
            }
        }
        .padding(.horizontal, 9)
        .frame(height: 30)
        .background {
            Capsule(style: .continuous).fill(AdaptiveColors.overlayAuto(0.07))
        }
        .contentShape(Capsule(style: .continuous))
    }
}

/// How wide the sidebar has to be to fit its own longest row.
///
/// Copied from `SettingsView.computeSidebarWidth()`. Droppy measures rather
/// than hardcoding so a localized title can never be clipped, and the harness
/// inherits that for free: a droplet's surface names are the same length in
/// every language the developer works in.
enum HarnessSidebarWidth {
    /// Chrome around the widest label: icon slot, gaps, and the list inset.
    static let chromeWidth: CGFloat = 88
    /// The floor, matching the host's.
    static let minimumWidth: CGFloat = 156

    static func fitting(_ titles: [String]) -> CGFloat {
        let rowFont = NSFont.systemFont(ofSize: 13, weight: .regular)
        let searchFont = NSFont.systemFont(ofSize: 12, weight: .medium)

        let widestTitle = titles
            .map { ceil(($0 as NSString).size(withAttributes: [.font: rowFont]).width) }
            .max() ?? 0
        let searchWidth = ceil(("Search" as NSString).size(withAttributes: [.font: searchFont]).width)

        return ceil(max(minimumWidth, max(widestTitle, searchWidth) + chromeWidth))
    }
}

/// A sentence-case label above a settings card.
struct HarnessSectionHeader: View {
    private let title: String
    /// A live-state note on the right, for a page that draws several states of
    /// the same surface. `nil` on every section that has only one.
    private let trailing: String?

    init(_ title: String, trailing: String? = nil) {
        self.title = title
        self.trailing = trailing
    }

    var body: some View {
        HStack(spacing: DroppySpacing.sm) {
            Text(verbatim: title)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(AdaptiveColors.secondaryTextAuto)
            Spacer(minLength: 0)
            if let trailing {
                HStack(spacing: DroppySpacing.xs) {
                    Circle()
                        .fill(Color.green)
                        .frame(width: 6, height: 6)
                    Text(verbatim: trailing)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(AdaptiveColors.secondaryTextAuto)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, DroppySpacing.xs)
        .padding(.bottom, DroppySpacing.xsm)
    }
}
