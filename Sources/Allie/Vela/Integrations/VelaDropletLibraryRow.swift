import AllieKit
import SwiftUI

/// One droplet in the launcher's droplet list, drawn in the launcher row's
/// own language: the droplet's icon at row size, its name, its one-line
/// description, and whether it is installed at the trailing edge. Selection
/// wins over hover when a row is both; hover lives on the row and is armed
/// by pointer movement, the way every launcher row's is.
struct VelaDropletLibraryRow: View {
    let item: VelaDropletLibraryItem
    let subtitle: String
    let isSelected: Bool
    let isProcessing: Bool

    @State private var hovered = false

    var body: some View {
        HStack(spacing: VelaStyle.Gap.relaxed) {
            item.extensionType.iconView(size: VelaStyle.Metric.listIcon, cornerRadius: VelaStyle.Corner.thumbnail)
                .frame(width: VelaStyle.Metric.listIcon, height: VelaStyle.Metric.listIcon)

            Text(verbatim: item.title)
                .font(VelaStyle.Fonts.listTitle)
                .foregroundStyle(VelaStyle.Ink.primary)
                .lineLimit(1)

            Text(verbatim: subtitle)
                .font(VelaStyle.Fonts.listAccessory)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .layoutPriority(-1)

            Spacer(minLength: VelaStyle.Gap.standard)

            if isProcessing {
                ProgressView()
                    .controlSize(.small)
                    .tint(.secondary)
            } else {
                Text(verbatim: trailingLabel)
                    .font(VelaStyle.Fonts.listAccessory)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, VelaStyle.Gap.standard)
        .padding(.vertical, VelaStyle.Gap.snug)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: VelaStyle.Corner.listRow, style: .continuous)
                .fill(fill)
        )
        .contentShape(Rectangle())
        .velaArmedHover($hovered)
    }

    private var trailingLabel: String {
        item.isInstalled ? String(localized: "Installed") : String(localized: "Not installed")
    }

    /// Selection wins over hover when a row is both; otherwise hover shows its fainter layer.
    private var fill: Color {
        if isSelected { return VelaStyle.Ink.selectedRow }
        if hovered { return VelaStyle.Ink.hoveredRow }
        return .clear
    }
}
