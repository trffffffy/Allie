import DroppyKit
import SwiftUI

/// One droplet in the launcher's droplet list, drawn in the launcher row's
/// own language: the droplet's icon at row size, its name, its one-line
/// description, and whether it is installed at the trailing edge. Selection
/// wins over hover when a row is both; hover lives on the row and is armed
/// by pointer movement, the way every launcher row's is.
struct ThunderstormDropletLibraryRow: View {
    let item: ThunderstormDropletLibraryItem
    let subtitle: String
    let isSelected: Bool
    let isProcessing: Bool

    @State private var hovered = false

    var body: some View {
        HStack(spacing: ThunderstormStyle.Gap.relaxed) {
            item.extensionType.iconView(size: ThunderstormStyle.Metric.listIcon, cornerRadius: ThunderstormStyle.Corner.thumbnail)
                .frame(width: ThunderstormStyle.Metric.listIcon, height: ThunderstormStyle.Metric.listIcon)

            Text(verbatim: item.title)
                .font(ThunderstormStyle.Fonts.listTitle)
                .foregroundStyle(ThunderstormStyle.Ink.primary)
                .lineLimit(1)

            Text(verbatim: subtitle)
                .font(ThunderstormStyle.Fonts.listAccessory)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .layoutPriority(-1)

            Spacer(minLength: ThunderstormStyle.Gap.standard)

            if isProcessing {
                ProgressView()
                    .controlSize(.small)
                    .tint(.secondary)
            } else {
                Text(verbatim: trailingLabel)
                    .font(ThunderstormStyle.Fonts.listAccessory)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, ThunderstormStyle.Gap.standard)
        .padding(.vertical, ThunderstormStyle.Gap.snug)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: ThunderstormStyle.Corner.listRow, style: .continuous)
                .fill(fill)
        )
        .contentShape(Rectangle())
        .thunderstormArmedHover($hovered)
    }

    private var trailingLabel: String {
        item.isInstalled ? String(localized: "Installed") : String(localized: "Not installed")
    }

    /// Selection wins over hover when a row is both; otherwise hover shows its fainter layer.
    private var fill: Color {
        if isSelected { return ThunderstormStyle.Ink.selectedRow }
        if hovered { return ThunderstormStyle.Ink.hoveredRow }
        return .clear
    }
}
