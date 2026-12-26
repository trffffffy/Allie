import DroppyKit
//
//  ThunderstormWindowSettingsPage.swift
//  Droppy
//
//  Settings, Thunderstorm, Window management: every window command with
//  the region it puts the window in, what a repeat does, the gap between
//  windows, the Spaces commands (off until switched on), and the window
//  layouts and workspaces. A category page of Thunderstorm's droplet page
//  (`ThunderstormSettingsPages`), so a native Form: a `Group` of sections.
//  Hotkeys are set on the Shortcuts page, like every other.
//

import AppKit
import SwiftUI

struct ThunderstormWindowSettingsPage: View {
    static let layoutsAnchor = "droplet-thunderstorm-window-layouts"
    static let workspacesAnchor = "droplet-thunderstorm-workspaces"

    @AppStorage(ThunderstormWindowSettings.repeatKey)
    private var repeatRaw = ThunderstormWindowSettings.RepeatBehaviour.cycleSizes.rawValue
    @AppStorage(ThunderstormWindowSettings.gapKey)
    private var gap = 0.0
    @AppStorage(ThunderstormWindowSettings.spacesKey)
    private var spacesEnabled = false

    @ObservedObject private var layouts = ThunderstormWindowLayoutStore.shared
    @ObservedObject private var workspaceStore = ThunderstormWorkspaceStore.shared
    @ObservedObject private var workspaces = ThunderstormWorkspaces.shared

    /// Whether Mission Control's Space shortcuts are on, read off the main
    /// thread (it synchronizes another app's preferences) as the page shows,
    /// as the Spaces switch turns on, and as Droppy comes back to the front
    /// (from System Settings, where the user may have just turned them on).
    /// Assumed on until read, so the warning never flashes.
    @State private var missionControlShortcutsOn = true

    var body: some View {
        Group {
            commandsSection
            behaviourSection
            spacesSection
            layoutsSection
            workspacesSection
        }
    }

    // MARK: - Commands

    private var commandsSection: some View {
        DropletSettingsSection {
            VStack(alignment: .leading, spacing: 2) {
                settingsSectionHeader("Window commands")
                settingsSectionNote("Each moves the window in front; Allie asks for Accessibility once.")
            }
        } content: {
            DropletSettingsCard {
                DropletStackedRow(
                    title: String(localized: "Where each command puts the window"),
                    localizesTitle: false,
                    alwaysStacks: true
                ) {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 10, alignment: .top)], spacing: 12) {
                        ForEach(listedCommands, id: \.self) { command in
                            ThunderstormWindowCommandTile(command: command)
                        }
                    }
                    .padding(.top, 4)
                }
                .settingsSearchAnchor("droplet-thunderstorm-window-commands")
                ShortcutsSettingsLinkRow(sectionID: ThunderstormHotkeyCatalog.sectionID)
            }
        }
    }

    private var listedCommands: [ThunderstormWindowCommand] {
        let displayCount = NSScreen.screens.count
        return ThunderstormWindowCommand.allCases.filter {
            $0.isAvailable(displayCount: displayCount, spacesEnabled: spacesEnabled)
        }
    }

    // MARK: - Repeat and gap

    private var behaviourSection: some View {
        DropletSettingsCard {
            settingsUnifiedPickerRow(
                title: String(localized: "On repeat"),
                subtitle: String(localized: "What running the same command again on the same window does."),
                options: ThunderstormWindowSettings.RepeatBehaviour.allCases,
                localizesTitle: false,
                localizesInfoTip: false,
                localizesAccessibilityText: false,
                groupPosition: .top,
                isSelected: { $0.rawValue == repeatRaw },
                action: { repeatRaw = $0.rawValue },
                content: { option, _, _ in
                    SettingsPickerLabel(title: option.title, localizesTitle: false)
                }
            )
            .settingsSearchAnchor("droplet-thunderstorm-window-repeat")

            ThunderstormWindowGapRow(
                title: String(localized: "Window spacing"),
                storage: $gap
            )
            .settingsSearchAnchor("droplet-thunderstorm-window-gap")
        }
    }

    // MARK: - Spaces

    private var spacesSection: some View {
        DropletSettingsSection {
            VStack(alignment: .leading, spacing: 2) {
                settingsSectionHeader("Spaces")
                settingsSectionNote("Presses your Mission Control shortcuts, since macOS offers no other way.")
            }
        } content: {
            DropletSettingsCard {
                DropletToggleRow(
                    title: String(localized: "Previous and next Space commands"),
                    localizesTitle: false,
                    localizesInfoTip: false,
                    isOn: $spacesEnabled
                )
                .settingsSearchAnchor("droplet-thunderstorm-window-spaces")
                .onAppear { readMissionControlShortcuts() }
                .onChange(of: spacesEnabled) { _, _ in
                    ThunderstormLibrary.notifyChanged()
                    readMissionControlShortcuts()
                }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
                    readMissionControlShortcuts()
                }
                if spacesEnabled, !missionControlShortcutsOn {
                    DropletControlRow(
                        title: String(localized: "Mission Control shortcuts are off"),
                        subtitle: String(localized: "Turn on Move left a space and Move right a space."),
                        localizesTitle: false,
                        localizesInfoTip: false
                    ) {
                        Button(String(localized: "Open Keyboard Shortcuts")) {
                            ThunderstormSpaces.openMissionControlShortcuts()
                        }
                    }
                }
            }
        }
    }

    private func readMissionControlShortcuts() {
        guard spacesEnabled else { return }
        Task { @MainActor in
            let isOn = await Task.detached(priority: .utility) {
                ThunderstormSpaces.areShortcutsEnabled
            }.value
            if isOn != missionControlShortcutsOn { missionControlShortcutsOn = isOn }
        }
    }

    // MARK: - Layouts

    private var layoutsSection: some View {
        Section {
            DropletSettingsCard {
                if layouts.layouts.isEmpty {
                    DropletControlRow(
                        title: String(localized: "No window layouts yet."),
                        localizesTitle: false
                    ) {
                        EmptyView()
                    }
                    .settingsSearchAnchor("droplet-thunderstorm-window-layouts")
                } else {
                    ForEach(Array(layouts.layouts.enumerated()), id: \.element.id) { index, layout in
                        layoutRow(layout)
                            .settingsSearchAnchorIfPresent(index == 0 ? Self.layoutsAnchor : nil)
                    }
                }
            }
            .settingsSectionOwnsCard()
        } header: {
            VStack(alignment: .leading, spacing: 2) {
                settingsSectionHeader("Window layouts")
                settingsSectionNote("Put a set of windows back in place with one command.")
            }
        } footer: {
            settingsFooterButtonBar {
                Button(String(localized: "Save window layout…")) {
                    ThunderstormWindowLayoutEditing.captureAndEdit()
                }
            }
        }
    }

    private func layoutRow(_ layout: ThunderstormWindowLayout) -> some View {
        let id = layout.id
        let name = layout.name
        return DropletControlRow(
            title: name,
            subtitle: String(localized: "\(layout.windowCount) windows"),
            localizesTitle: false,
            localizesInfoTip: false
        ) {
            Menu {
                Button(String(localized: "Put in Place")) {
                    ThunderstormWindowLayoutRunner.run(id)
                }
                Button(String(localized: "Edit…")) {
                    ThunderstormWindowLayoutEditing.edit(id)
                }
                Button(String(localized: "Duplicate")) {
                    ThunderstormWindowLayoutStore.shared.duplicate(id)
                }
                Divider()
                Button(String(localized: "Delete…"), role: .destructive) {
                    confirmDeleteLayout(id: id, name: name)
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel(Text(verbatim: name))
        }
    }

    private func confirmDeleteLayout(id: UUID, name: String) {
        Task { @MainActor in
            let deletes = await DroppyNativeAlert.confirm(
                title: String(localized: "Delete “\(name)”?"),
                message: String(localized: "Your windows stay where they are."),
                actionButtonTitle: String(localized: "Delete"),
                destructive: true
            )
            guard deletes else { return }
            ThunderstormWindowLayoutStore.shared.delete(id)
        }
    }

    // MARK: - Workspaces

    private var workspacesSection: some View {
        Section {
            DropletSettingsCard {
                if workspaceStore.workspaces.isEmpty {
                    DropletControlRow(
                        title: String(localized: "No workspaces yet."),
                        localizesTitle: false
                    ) {
                        EmptyView()
                    }
                    .settingsSearchAnchor("droplet-thunderstorm-workspaces")
                } else {
                    ForEach(Array(workspaceStore.workspaces.enumerated()), id: \.element.id) { index, workspace in
                        workspaceRow(workspace)
                            .settingsSearchAnchorIfPresent(index == 0 ? Self.workspacesAnchor : nil)
                    }
                }
            }
            .settingsSectionOwnsCard()
        } header: {
            VStack(alignment: .leading, spacing: 2) {
                settingsSectionHeader("Workspaces")
                settingsSectionNote("A project's windows and apps, in front with the rest hidden.")
            }
        } footer: {
            settingsFooterButtonBar {
                if workspaces.activeSession != nil {
                    Button(String(localized: "Leave workspace")) {
                        ThunderstormWorkspaces.shared.leave()
                    }
                }
                Button(String(localized: "Create workspace…")) {
                    ThunderstormWorkspaceScreens.presentCreate()
                }
            }
        }
    }

    private func workspaceRow(_ workspace: ThunderstormWorkspace) -> some View {
        let id = workspace.id
        let name = workspace.name
        let isActive = workspaces.activeWorkspaceID == id
        return DropletControlRow(
            title: name,
            subtitle: isActive
                ? String(localized: "You are here")
                : String(localized: "\(workspace.members.count) windows and apps"),
            localizesTitle: false,
            localizesInfoTip: false
        ) {
            Menu {
                // Named as the footer's button names it, one way on the page.
                Button(isActive ? String(localized: "Leave workspace") : String(localized: "Enter workspace")) {
                    if isActive {
                        ThunderstormWorkspaces.shared.leave()
                    } else {
                        ThunderstormWorkspaces.shared.enter(id)
                    }
                }
                Divider()
                Button(String(localized: "Remove…"), role: .destructive) {
                    confirmRemoveWorkspace(id: id, name: name)
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel(Text(verbatim: name))
        }
    }

    private func confirmRemoveWorkspace(id: UUID, name: String) {
        Task { @MainActor in
            let removes = await DroppyNativeAlert.confirm(
                title: String(localized: "Remove “\(name)”?"),
                message: String(localized: "Its windows stay where they are."),
                actionButtonTitle: String(localized: "Remove"),
                destructive: true
            )
            guard removes else { return }
            ThunderstormWorkspaceStore.shared.delete(id)
        }
    }
}

/// One command: the region it puts the window in, and its name.
private struct ThunderstormWindowCommandTile: View {
    let command: ThunderstormWindowCommand

    var body: some View {
        VStack(spacing: 4) {
            Image(nsImage: ThunderstormWindowIcons.image(for: command))
                .renderingMode(.template)
                .resizable()
                .aspectRatio(contentMode: .fit)
                .frame(width: 30, height: 30)
                .foregroundStyle(.secondary)
            Text(verbatim: command.title)
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}

/// The gap slider: its drag stays local and reaches the stored value once,
/// on release, so a drag never writes defaults sixty times a second.
private struct ThunderstormWindowGapRow: View {
    let title: String
    @Binding var storage: Double

    @State private var draft: Double?

    var body: some View {
        let liveValue = Self.normalized(draft ?? storage)
        let liveBinding = Binding<Double>(
            get: { Self.normalized(draft ?? storage) },
            set: { newValue in
                let newValue = Self.normalized(newValue)
                if draft != nil {
                    draft = newValue
                } else {
                    storage = newValue
                }
            }
        )
        DropletSliderRow(
            title: title,
            localizesTitle: false,
            value: Self.label(liveValue),
            valueLabel: Self.label,
            binding: liveBinding,
            range: 0...64,
            step: 2,
            onEditingChanged: { editing in
                if editing {
                    draft = Self.normalized(storage)
                } else if let released = draft {
                    draft = nil
                    if released != storage {
                        storage = released
                    }
                }
            }
        )
    }

    private static func label(_ value: Double) -> String {
        let value = normalized(value)
        return value < 1 ? String(localized: "None") : String(localized: "\(Int(value)) pt")
    }

    private static func normalized(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(max(value, 0), 64)
    }
}
