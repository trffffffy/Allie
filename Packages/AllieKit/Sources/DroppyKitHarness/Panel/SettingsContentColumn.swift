import SwiftUI
import DroppyKit

/// One source of truth for the Settings detail pane's content column.
///
/// Shail's report (2026-08, screenshot of General): pulled to full screen, the
/// settings window kept every card hard against the sidebar and pooled roughly a
/// third of the window as dead space on the right. The cards were already capped
/// at `readableMaxWidth`; what was missing is what happens to the slack once the
/// pane is wider than the cap. It was handed entirely to the trailing edge by an
/// outer `.frame(maxWidth: .infinity, alignment: .topLeading)`.
///
/// The column now splits that slack evenly instead. Centering is expressed as a
/// plain alignment change rather than as a width branch on purpose:
///
///   * Below the cap the inner frame is proposed less than `maxWidth`, so it
///     resolves to the full proposal and there is no slack to split. Centering a
///     box that already fills its parent is a no-op, so every window size at or
///     under the threshold lays out exactly as it shipped.
///   * Above the cap the inner frame resolves to `maxWidth` and the leftover is
///     halved into equal gutters.
///
/// That makes "only above the max width" a property of the geometry rather than
/// a number anyone has to keep in sync with the resolver.
enum SettingsContentColumn {
    /// Readable ceiling for the detail-pane content column. Cards grow with the
    /// pane up to this width and then stop, so a very wide window does not
    /// stretch a settings row into an unreadable line.
    static let readableMaxWidth: CGFloat = 900

    /// Narrowest the content column goes, whatever the pane: the width every
    /// page is proven at.
    static let minimumWidth: CGFloat = 380

    /// Horizontal padding the column carries on each side, applied OUTSIDE the
    /// width frames. `resolvedDetailContentMaxWidth(forPaneWidth:)` subtracts
    /// twice this from the pane before capping, so the two must agree. The
    /// same inset on every page, the Store and droplet pages included, so
    /// cards line up from page to page.
    static let horizontalPadding: CGFloat = 20

    /// Vertical padding above the first card and below the last one.
    static let verticalPadding: CGFloat = 20
}

// MARK: - Modifiers

extension View {
    /// Cap this content at `maxWidth` and center the leftover pane width around
    /// it. Replaces the `maxWidth: cap, .leading` + `maxWidth: .infinity,
    /// .topLeading` pair every settings pane used to spell out by hand.
    ///
    /// Callers apply their own horizontal padding OUTSIDE this, exactly as the
    /// hand-written pair required, so `maxWidth` stays the bare content width.
    func settingsContentColumn(maxWidth: CGFloat) -> some View {
        self
            .frame(maxWidth: maxWidth, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .top)
    }
}
