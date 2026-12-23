import DroppyKit
import SwiftUI

struct ThunderstormIntegrationSurface: View {
    let descriptor: ThunderstormIntegrationDescriptor
    let relatedDescriptor: ThunderstormIntegrationDescriptor?
    let onOpenDescriptor: (String) -> Void
    let onMeasuredHeightChange: (CGFloat) -> Void
    /// Closes whatever window hosts the surface. Thunderstorm's own panel
    /// when nil; a droplet launcher passes its own.
    var onClose: DroppyPanelCloseAction? = nil

    var body: some View {
        Group {
            if descriptor.usesMeasuredThunderstormHeight {
                measuredWidgetLayout
            } else {
                fillingLayout
            }
        }
        .extensionDetailPresentationMode(.settingsInline)
        .droppyPanelCloseAction(onClose ?? {
            ThunderstormWindowController.shared.close()
        })
    }

    private var widgetContentInsets: EdgeInsets {
        EdgeInsets(
            top: 4,
            leading: ThunderstormLayout.integrationContentInset,
            bottom: 8,
            trailing: ThunderstormLayout.integrationContentInset
        )
    }

    /// The Settings pane's droplet page, verbatim: the detail view under the
    /// centered hero (`extensionDetailHeroType` is what selects it), in the
    /// pane's content column with its 16pt padding and 16pt top and bottom,
    /// scrolled the way every launcher list scrolls (under the floating bars,
    /// with the edge dissolve and the thin scrollbar). Nothing here is the
    /// launcher's own; a page has to read as the page the user knows.
    private var settingsPage: some View {
        let contentWidth = ThunderstormLayout.integrationSettingsContentWidth
        return ScrollView(.vertical, showsIndicators: false) {
            VStack(alignment: .leading, spacing: 14) {
                // Only the link to the droplet's live widget, when it has one;
                // an empty header row would push the hero down from where the
                // Settings pane keeps it.
                if relatedDescriptor != nil {
                    header
                }
                ThunderstormExtensionDetailFactory.contentView(for: descriptor)
                    .frame(width: contentWidth, alignment: .topLeading)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                    .extensionDetailInlineMaxWidth(contentWidth)
                    // A category link opens its page in the Settings window,
                    // where the page lives; the panel steps aside for it.
                    .builtInDropletPagesOpenInSettingsWindow(for: descriptor.extensionType) {
                        (onClose ?? { ThunderstormWindowController.shared.close() })()
                    }
            }
            .settingsContentColumn(maxWidth: contentWidth)
            .padding(.horizontal, SettingsContentColumn.horizontalPadding)
            .padding(.top, 16)
            .padding(.bottom, 16)
            .thunderstormSuppressesSystemScrollers()
        }
        .thunderstormEdgeDissolve()
        .thunderstormSlimScrollbar()
    }

    private var measuredWidgetLayout: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            widgetContent
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .fixedSize(horizontal: false, vertical: true)
        .background(
            GeometryReader { proxy in
                Color.clear.preference(
                    key: ThunderstormIntegrationHeightPreferenceKey.self,
                    value: proxy.size.height
                )
            }
        )
        .onPreferenceChange(ThunderstormIntegrationHeightPreferenceKey.self) { height in
            guard height > 0 else { return }
            onMeasuredHeightChange(height)
        }
    }

    @ViewBuilder
    private var fillingLayout: some View {
        if descriptor.kind == .settings, descriptor.builtInSettingsKind == nil {
            // The page carries its own header inside its scroll content, so
            // the scroll view meets both floating bars and underlaps them.
            settingsPage
        } else {
            VStack(alignment: .leading, spacing: 12) {
                header
                nonMeasuredContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }

    private var widgetContent: some View {
        ThunderstormExtensionDetailFactory.contentView(for: descriptor)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .padding(widgetContentInsets)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var nonMeasuredContent: some View {
        if descriptor.kind == .widget {
            ThunderstormExtensionDetailFactory.contentView(for: descriptor)
                .padding(widgetContentInsets)
        } else if descriptor.builtInSettingsKind == .droppyApp {
            ThunderstormExtensionDetailFactory.contentView(for: descriptor)
                .padding(.horizontal, ThunderstormLayout.integrationContentInset)
        } else {
            settingsPage
        }
    }

    @ViewBuilder
    private var header: some View {
        if descriptor.builtInSettingsKind == .droppyApp {
            EmptyView()
        } else if descriptor.kind == .settings {
            HStack {
                Spacer()

                if let relatedDescriptor {
                    Button {
                        onOpenDescriptor(relatedDescriptor.id)
                    } label: {
                        Text(
                            verbatim: relatedDescriptor.kind == .settings
                                ? String(localized: "Settings")
                                : String(localized: "Live")
                        )
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(AdaptiveColors.primaryTextAuto)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(AdaptiveColors.overlayAuto(0.06))
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.top, ThunderstormLayout.integrationHeaderTopPadding)
        } else {
            HStack(alignment: .top, spacing: 12) {
                if let iconSource = descriptor.iconSource {
                    // The widget's own icon, the one the shelf and Settings
                    // show, in the user's icon style and the launcher's scheme.
                    DropletThemedIcon(source: iconSource, size: 36)
                } else {
                    Image(systemName: descriptor.symbolName)
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(AdaptiveColors.primaryTextAuto.opacity(0.9))
                        .frame(width: 36, height: 36)
                        .background(
                            Circle()
                                .fill(AdaptiveColors.overlayAuto(0.08))
                        )
                }

                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: descriptor.title)
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(AdaptiveColors.primaryTextAuto)

                    Text(verbatim: descriptor.detail)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(AdaptiveColors.secondaryTextAuto)
                        .lineLimit(2)
                }

                Spacer(minLength: 12)

                if let relatedDescriptor {
                    Button {
                        onOpenDescriptor(relatedDescriptor.id)
                    } label: {
                        Text(
                            verbatim: relatedDescriptor.kind == .settings
                                ? String(localized: "Settings")
                                : String(localized: "Live")
                        )
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(AdaptiveColors.primaryTextAuto)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(AdaptiveColors.overlayAuto(0.06))
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, ThunderstormLayout.integrationContentInset)
            .padding(.top, ThunderstormLayout.integrationHeaderTopPadding)
        }
    }
}
