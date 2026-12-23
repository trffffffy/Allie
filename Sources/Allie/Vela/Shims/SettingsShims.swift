import AppKit
import DroppyKit
import SwiftUI

// MARK: - Settings environment mirrors

private struct VelaSettingsNativeFormKey: EnvironmentKey {
    static let defaultValue = false
}

private struct VelaSettingsSectionOwnsCardKey: EnvironmentKey {
    static let defaultValue = false
}

private struct VelaSettingsPickerRowLabelKey: EnvironmentKey {
    nonisolated(unsafe) static let defaultValue: AnyView? = nil
}

extension EnvironmentValues {
    var settingsNativeForm: Bool {
        get { self[VelaSettingsNativeFormKey.self] }
        set { self[VelaSettingsNativeFormKey.self] = newValue }
    }

    var settingsSectionOwnsCard: Bool {
        get { self[VelaSettingsSectionOwnsCardKey.self] }
        set { self[VelaSettingsSectionOwnsCardKey.self] = newValue }
    }

    var settingsPickerRowLabel: AnyView? {
        get { self[VelaSettingsPickerRowLabelKey.self] }
        set { self[VelaSettingsPickerRowLabelKey.self] = newValue }
    }
}

protocol SettingsPickerRowLabelConsuming {}

// MARK: - Metric helpers

enum SettingsContentColumn {
    static let horizontalPadding: CGFloat = 20
    static let readableMaxWidth: CGFloat = 760
}

@MainActor
func settingsSectionHeader(_ title: String) -> some View {
    Text(title)
        .font(.system(size: 13, weight: .semibold))
        .foregroundStyle(.primary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10)
}

// MARK: - Settings card, section and rows

struct DropletSettingsCard<Content: View>: View {
    @ViewBuilder let content: () -> Content

    init(@ViewBuilder content: @escaping () -> Content) {
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: DroppySettingsLayoutMetrics.cardCornerRadius, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.72))
        )
        .overlay(
            RoundedRectangle(cornerRadius: DroppySettingsLayoutMetrics.cardCornerRadius, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.5)
        )
        .clipShape(RoundedRectangle(cornerRadius: DroppySettingsLayoutMetrics.cardCornerRadius, style: .continuous))
    }
}

struct DropletSettingsSection<Header: View, Content: View>: View {
    @ViewBuilder let header: () -> Header
    @ViewBuilder let content: () -> Content

    init(@ViewBuilder header: @escaping () -> Header, @ViewBuilder content: @escaping () -> Content) {
        self.header = header
        self.content = content
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DroppySettingsLayoutMetrics.sectionHeaderSpacing) {
            header()
                .frame(maxWidth: .infinity, alignment: .leading)
            content()
        }
    }
}

/// The title block shared by rows.
private struct VelaSettingsRowLabel: View {
    let title: String
    let subtitle: String?
    let infoTip: String?
    let leadingImage: NSImage?
    let icon: String?
    let iconColor: Color?

    init(
        title: String,
        subtitle: String? = nil,
        infoTip: String? = nil,
        leadingImage: NSImage? = nil,
        icon: String? = nil,
        iconColor: Color? = nil
    ) {
        self.title = title
        self.subtitle = subtitle
        self.infoTip = infoTip
        self.leadingImage = leadingImage
        self.icon = icon
        self.iconColor = iconColor
    }

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            if let leadingImage {
                Image(nsImage: leadingImage)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 20, height: 20)
            } else if let icon {
                Image(systemName: icon)
                    .font(.system(size: 14))
                    .foregroundStyle(iconColor ?? .secondary)
                    .frame(width: 20, height: 20)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 13))
                    .foregroundStyle(.primary)
                if let text = subtitle, !text.isEmpty {
                    Text(text)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let infoTip, !infoTip.isEmpty {
                Image(systemName: "info.circle")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .help(infoTip)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct DropletControlRow<Accessory: View>: View {
    private let title: String
    private let subtitle: String?
    private let infoTip: String?
    private let icon: String?
    private let iconColor: Color?
    private let leadingImage: NSImage?
    private let accessory: Accessory

    init(
        title: String,
        icon: String? = nil,
        iconColor: Color? = nil,
        leadingImage: NSImage? = nil,
        infoTip: String? = nil,
        subtitle: String? = nil,
        localizesTitle: Bool = true,
        localizesInfoTip: Bool = true,
        @ViewBuilder accessory: () -> Accessory
    ) {
        self.title = title
        self.subtitle = subtitle
        self.infoTip = infoTip
        self.icon = icon
        self.iconColor = iconColor
        self.leadingImage = leadingImage
        self.accessory = accessory()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VelaSettingsRowLabel(
                title: title,
                subtitle: subtitle,
                infoTip: infoTip,
                leadingImage: leadingImage,
                icon: icon,
                iconColor: iconColor
            )
            accessory
                .fixedSize(horizontal: true, vertical: false)
        }
        .padding(.horizontal, DroppySettingsLayoutMetrics.rowPadding)
        .padding(.vertical, DroppySettingsLayoutMetrics.rowVerticalPadding)
        .frame(minHeight: 36.5)
    }
}

struct DropletToggleRow: View {
    private let title: String
    private let leadingImage: NSImage?
    private let icon: String?
    private let iconColor: Color?
    private let subtitle: String?
    @Binding private var isOn: Bool

    init(
        title: String,
        leadingImage: NSImage? = nil,
        icon: String? = nil,
        iconColor: Color? = nil,
        subtitle: String? = nil,
        infoTip: String? = nil,
        localizesTitle: Bool = true,
        localizesInfoTip: Bool = true,
        isOn: Binding<Bool>
    ) {
        self.title = title
        self.leadingImage = leadingImage
        self.icon = icon
        self.iconColor = iconColor
        self.subtitle = subtitle
        self._isOn = isOn
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VelaSettingsRowLabel(
                title: title,
                subtitle: subtitle,
                infoTip: nil,
                leadingImage: leadingImage,
                icon: icon,
                iconColor: iconColor
            )
            Toggle("", isOn: $isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .accessibilityLabel(Text(title))
        }
        .padding(.horizontal, DroppySettingsLayoutMetrics.rowPadding)
        .padding(.vertical, DroppySettingsLayoutMetrics.rowVerticalPadding)
        .frame(minHeight: 36.5)
    }
}

struct DropletStackedRow<Content: View>: View {
    private let title: String
    private let subtitle: String?
    private let infoTip: String?
    private let icon: String?
    private let content: Content

    init(
        title: String,
        subtitle: String? = nil,
        infoTip: String? = nil,
        icon: String? = nil,
        localizesTitle: Bool = true,
        localizesInfoTip: Bool = true,
        alwaysStacks: Bool = false,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.subtitle = subtitle
        self.infoTip = infoTip
        self.icon = icon
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DroppySettingsLayoutMetrics.stackedRowSpacing) {
            VelaSettingsRowLabel(title: title, subtitle: subtitle, infoTip: infoTip, icon: icon)
            content
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, DroppySettingsLayoutMetrics.rowPadding)
        .padding(.vertical, DroppySettingsLayoutMetrics.rowVerticalPadding)
    }
}

struct DropletGroupedPickerRow<Content: View>: View {
    private let title: String
    private let subtitle: String?
    private let content: Content

    init(
        title: String,
        subtitle: String? = nil,
        localizesTitle: Bool = true,
        localizesInfoTip: Bool = true,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.subtitle = subtitle
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DroppySettingsLayoutMetrics.stackedRowSpacing) {
            VelaSettingsRowLabel(title: title, subtitle: subtitle)
            content
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, DroppySettingsLayoutMetrics.rowPadding)
        .padding(.vertical, DroppySettingsLayoutMetrics.rowVerticalPadding)
    }
}

struct DropletSliderRow: View {
    let title: String
    let value: String
    let valueLabel: ((Double) -> String)?
    @Binding var binding: Double
    let range: ClosedRange<Double>
    let step: Double
    let stacksSlider: Bool
    let minimumLabel: String?
    let maximumLabel: String?
    let showsValue: Bool
    let onEditingChanged: ((Bool) -> Void)?

    init(
        title: String,
        localizesTitle: Bool = true,
        value: String,
        valueLabel: ((Double) -> String)? = nil,
        binding: Binding<Double>,
        range: ClosedRange<Double>,
        step: Double = 1,
        stacksSlider: Bool = false,
        minimumLabel: String? = nil,
        maximumLabel: String? = nil,
        showsValue: Bool = true,
        onEditingChanged: ((Bool) -> Void)? = nil
    ) {
        self.title = title
        self.value = value
        self.valueLabel = valueLabel
        self._binding = binding
        self.range = range
        self.step = step
        self.stacksSlider = stacksSlider
        self.minimumLabel = minimumLabel
        self.maximumLabel = maximumLabel
        self.showsValue = showsValue
        self.onEditingChanged = onEditingChanged
    }

    private var displayValue: String {
        valueLabel?(binding) ?? value
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(title)
                    .font(.system(size: 13))
                Spacer()
                if showsValue {
                    Text(displayValue)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }
            Slider(value: $binding, in: range, step: step) { editing in
                onEditingChanged?(editing)
            }
            if let minimumLabel, let maximumLabel {
                HStack {
                    Text(minimumLabel)
                    Spacer()
                    Text(maximumLabel)
                }
                .font(.system(size: 10))
                .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, DroppySettingsLayoutMetrics.rowPadding)
        .padding(.vertical, DroppySettingsLayoutMetrics.rowVerticalPadding)
    }
}

struct DropletPageRow: View {
    let title: String
    let subtitle: String?
    let value: String?
    let page: String
    let pageTitle: String

    init(
        title: String,
        subtitle: String? = nil,
        value: String? = nil,
        page: String,
        pageTitle: String
    ) {
        self.title = title
        self.subtitle = subtitle
        self.value = value
        self.page = page
        self.pageTitle = pageTitle
    }

    var body: some View {
        Button {
            AppDelegate.openVelaSettingsPage(pageID: page, title: pageTitle)
        } label: {
            HStack(spacing: 12) {
                VelaSettingsRowLabel(title: title, subtitle: subtitle)
                if let value, !value.isEmpty {
                    Text(value)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, DroppySettingsLayoutMetrics.rowPadding)
        .padding(.vertical, DroppySettingsLayoutMetrics.rowVerticalPadding)
        .frame(minHeight: 36.5)
    }
}

struct ShortcutsSettingsLinkRow: View {
    let sectionID: String
    let entryID: String?
    let subtitle: String?

    init(sectionID: String, entryID: String? = nil, subtitle: String? = nil) {
        self.sectionID = sectionID
        self.entryID = entryID
        self.subtitle = subtitle
    }

    var body: some View {
        DropletControlRow(
            title: String(localized: "Shortcuts"),
            subtitle: subtitle ?? String(localized: "Record a hotkey for Vela commands.")
        ) {
            Image(systemName: "keyboard")
                .foregroundStyle(.secondary)
        }
    }
}

// MARK: - Pickers and inline editing

struct SettingsPickerLabel: View {
    let title: String
    let localizesTitle: Bool

    init(title: String, localizesTitle: Bool = true) {
        self.title = title
        self.localizesTitle = localizesTitle
    }

    var body: some View {
        Text(title)
            .lineLimit(1)
    }
}

enum SettingsGroupPosition {
    case top
    case middle
    case bottom
    case only
}

private struct VelaUnifiedPickerRow<Option: Hashable, Content: View>: View {
    let title: String
    let subtitle: String?
    let options: [Option]
    let isSelected: (Option) -> Bool
    let action: (Option) -> Void
    let content: (Option) -> Content
    let groupPosition: SettingsGroupPosition

    private var activeOption: Option? {
        options.first(where: isSelected)
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            VelaSettingsRowLabel(title: title, subtitle: subtitle)
            if options.count <= 4 {
                Picker("", selection: Binding(
                    get: { activeOption ?? options.first! },
                    set: { action($0) }
                )) {
                    ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                        content(option).tag(option)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .fixedSize(horizontal: true, vertical: false)
            } else {
                Menu {
                    ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                        Button {
                            action(option)
                        } label: {
                            if isSelected(option) {
                                Label {
                                    content(option)
                                } icon: {
                                    Image(systemName: "checkmark")
                                }
                            } else {
                                content(option)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 4) {
                        if let activeOption {
                            content(activeOption)
                        }
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 9))
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
            }
        }
        .padding(.horizontal, DroppySettingsLayoutMetrics.rowPadding)
        .padding(.vertical, DroppySettingsLayoutMetrics.rowVerticalPadding)
        .frame(minHeight: 36.5)
    }
}

@ViewBuilder
func settingsUnifiedPickerRow<Option: Hashable, Content: View>(
    title: String,
    subtitle: String? = nil,
    options: [Option],
    localizesTitle: Bool = true,
    localizesInfoTip: Bool = true,
    localizesAccessibilityText: Bool = true,
    groupPosition: SettingsGroupPosition = .only,
    isSelected: @escaping (Option) -> Bool,
    action: @escaping (Option) -> Void,
    content: @escaping (Option, Bool, Bool) -> Content
) -> some View {
    VelaUnifiedPickerRow(
        title: title,
        subtitle: subtitle,
        options: options,
        isSelected: isSelected,
        action: action,
        content: { option in content(option, false, false) },
        groupPosition: groupPosition
    )
}

struct SettingsPopoverPicker<Selection: Hashable>: View {
    @Binding var selection: Selection
    let options: [Selection]
    let title: (Selection) -> String
    let accessibilityTitle: String

    init(
        selection: Binding<Selection>,
        options: [Selection],
        title: @escaping (Selection) -> String,
        accessibilityTitle: String
    ) {
        self._selection = selection
        self.options = options
        self.title = title
        self.accessibilityTitle = accessibilityTitle
    }

    var body: some View {
        Picker("", selection: $selection) {
            ForEach(Array(options.enumerated()), id: \.offset) { _, option in
                Text(title(option)).tag(option)
            }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .fixedSize()
        .accessibilityLabel(Text(accessibilityTitle))
    }
}

struct SettingsInlineEditField: View {
    let value: String
    let prompt: String
    let width: CGFloat
    let accessibilityTitle: String
    let startsEditing: Bool
    let onCommit: (String) -> Void

    @State private var draft: String = ""
    @FocusState private var focused: Bool

    init(
        value: String,
        prompt: String,
        width: CGFloat = 160,
        accessibilityTitle: String,
        startsEditing: Bool = false,
        onCommit: @escaping (String) -> Void
    ) {
        self.value = value
        self.prompt = prompt
        self.width = width
        self.accessibilityTitle = accessibilityTitle
        self.startsEditing = startsEditing
        self.onCommit = onCommit
    }

    var body: some View {
        TextField(prompt, text: $draft)
            .textFieldStyle(.roundedBorder)
            .frame(width: width)
            .focused($focused)
            .accessibilityLabel(Text(accessibilityTitle))
            .onSubmit { onCommit(draft) }
            .onAppear { draft = value }
            .onChange(of: value) { _, newValue in
                if !focused { draft = newValue }
            }
            .onChange(of: startsEditing) { _, editing in
                if editing { focused = true }
            }
    }
}

// MARK: - Vela presentation helpers

enum ExtensionDetailPresentationMode {
    case settingsInline
    case panel
    case window
}

enum BuiltInDropletPageHost {
    case thunderstorm
}

enum BuiltInDropletSettingsPages {
    static func open(_ host: BuiltInDropletPageHost, page: String, title: String) {
        MainActor.assumeIsolated {
            _ = AppDelegate.openVelaSettingsPage(pageID: page, title: title)
        }
    }

    static func goBack(from host: BuiltInDropletPageHost) {
        MainActor.assumeIsolated {
            AppDelegate.popVelaSettingsPage()
        }
    }
}

func extensionDetailSettingsAnchorID(for id: String) -> String {
    "droplet-detail-\(id)"
}

// MARK: - View modifiers used by Vela's settings pages

extension View {
    func settingsSearchAnchor(_ id: String) -> some View {
        self.id(id)
    }

    @ViewBuilder
    func settingsSearchAnchorIfPresent(_ id: String?) -> some View {
        if let id {
            self.settingsSearchAnchor(id)
        } else {
            self
        }
    }

    func settingsSectionOwnsCard() -> some View {
        self.environment(\.settingsSectionOwnsCard, true)
    }

    func settingsLabelsHidden(_ hidden: Bool = true) -> some View {
        self.labelsHidden().opacity(hidden ? 0 : 1)
    }

    func settingsRowSwitchSize() -> some View {
        self.controlSize(.small)
    }

    func settingsContentColumn(maxWidth: CGFloat = SettingsContentColumn.readableMaxWidth) -> some View {
        self.frame(maxWidth: maxWidth, alignment: .leading)
    }

    func extensionDetailPresentationMode(_ mode: ExtensionDetailPresentationMode) -> some View {
        self
    }

    func extensionDetailInlineMaxWidth(_ width: CGFloat) -> some View {
        self.frame(maxWidth: width, alignment: .topLeading)
    }

    func droppyExtensionDetailContainer(defaultWidth: CGFloat, cornerRadius: CGFloat) -> some View {
        self.frame(maxWidth: defaultWidth, alignment: .topLeading)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }

    @ViewBuilder
    func builtInDropletPagesOpenInSettingsWindow(
        for extensionType: ExtensionType?,
        _ action: @escaping () -> Void
    ) -> some View {
        self
    }

    func settingsCompactVisualPickerRow<Content: View>(
        title: String,
        infoTip: String? = nil,
        localizesTitle: Bool = true,
        localizesInfoTip: Bool = true,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            VelaSettingsRowLabel(title: title, subtitle: nil, infoTip: infoTip)
            content()
        }
        .padding(.horizontal, DroppySettingsLayoutMetrics.rowPadding)
        .padding(.vertical, DroppySettingsLayoutMetrics.rowVerticalPadding)
    }
}

enum SettingsHUDPreviewBackdrop {
    case preview
    case window
}

struct SettingsHUDPreviewCard<Content: View>: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void
    let content: (CGFloat) -> Content

    init(
        title: String,
        localizesTitle: Bool = true,
        isSelected: Bool,
        usesCompactThumb: Bool = true,
        visualBackdrop: SettingsHUDPreviewBackdrop = .preview,
        allowsOfflineSnapshot: Bool = true,
        action: @escaping () -> Void,
        @ViewBuilder content: @escaping (CGFloat) -> Content
    ) {
        self.title = title
        self.isSelected = isSelected
        self.action = action
        self.content = content
    }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                content(110)
                    .frame(height: 52)
                    .frame(maxWidth: .infinity)
                    .padding(6)
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(isSelected ? Color.accentColor : Color.clear, lineWidth: 2)
                    )
                Text(title)
                    .font(.system(size: 11, weight: isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? .primary : .secondary)
            }
        }
        .buttonStyle(.plain)
    }
}

struct LauncherWindowTileArt: View {
    let isCompact: Bool

    var body: some View {
        VStack(spacing: 3) {
            Capsule()
                .fill(Color.primary.opacity(0.16))
                .frame(width: isCompact ? 60 : 92, height: isCompact ? 8 : 12)
            if !isCompact {
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color.primary.opacity(0.08))
                    .frame(width: 92, height: 26)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
    }
}

struct ExtensionDetailHeaderDivider: View {
    var body: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.10))
            .frame(height: 1)
    }
}

struct ExtensionDetailHeader<Icon: View>: View {
    let subtitle: String
    let installCount: Int?
    let analyticsDisabled: Bool
    let categoryLabel: String
    let categoryColor: Color
    let subtitleColor: Color
    let icon: () -> Icon

    init(
        subtitle: String,
        installCount: Int? = nil,
        analyticsDisabled: Bool = false,
        categoryLabel: String,
        categoryColor: Color,
        subtitleColor: Color,
        @ViewBuilder icon: @escaping () -> Icon
    ) {
        self.subtitle = subtitle
        self.installCount = installCount
        self.analyticsDisabled = analyticsDisabled
        self.categoryLabel = categoryLabel
        self.categoryColor = categoryColor
        self.subtitleColor = subtitleColor
        self.icon = icon
    }

    var body: some View {
        VStack(spacing: 10) {
            icon()
            Text("Vela")
                .font(.system(size: 22, weight: .bold))
            Text(subtitle)
                .font(.system(size: 13))
                .foregroundStyle(subtitleColor)
            HStack(spacing: 6) {
                Circle()
                    .fill(categoryColor)
                    .frame(width: 7, height: 7)
                Text(categoryLabel)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                if let installCount {
                    Text("· \(installCount)")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 20)
        .padding(.horizontal, 20)
    }
}

struct ExtensionDetailBodyContainer<Content: View>: View {
    let defaultMaxHeight: CGFloat
    let content: () -> Content

    init(defaultMaxHeight: CGFloat = 460, @ViewBuilder content: @escaping () -> Content) {
        self.defaultMaxHeight = defaultMaxHeight
        self.content = content
    }

    var body: some View {
        ScrollView {
            content()
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxHeight: defaultMaxHeight)
    }
}
