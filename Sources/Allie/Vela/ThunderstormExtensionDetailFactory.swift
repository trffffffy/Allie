import DroppyKit
import AppKit
import SwiftUI

@MainActor
enum ThunderstormExtensionDetailFactory {
    @ViewBuilder
    static func contentView(for descriptor: ThunderstormIntegrationDescriptor) -> some View {
        if let shelfWidgetType = descriptor.shelfWidgetType, descriptor.kind == .widget {
            switch shelfWidgetType {
            case .weather:
                ShelfWeatherCardView(
                    compactLayout: false,
                    cornerRadius: DroppyRadius.xxl,
                    isHostShelfTransitioning: false
                )
                .frame(height: 170)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            case .media:
                MediaPlayerView(
                    musicManager: MusicManager.shared,
                    contentPaddingOverride: EdgeInsets(),
                    useAdaptiveForegroundsForTransparentNotch: true,
                    allowAmbientGestures: false,
                    hostDisplayID: nil,
                    allowsLyricsWidgetPresentation: true,
                    animateContentEntry: false,
                    showAlbumArt: true,
                    showVisualizer: true,
                    showTitle: true,
                    prefersTightEmbeddedHeight: true
                )
                .frame(maxWidth: .infinity, alignment: .topLeading)
            case .camera:
                SnapCameraNotchView(
                    manager: CameraManager.shared,
                    contentPaddingOverride: EdgeInsets(),
                    widgetPreviewMode: true,
                    prefersIntrinsicHeight: true,
                    useAdaptiveForegroundsForTransparentNotch: true
                )
                .frame(maxWidth: .infinity, alignment: .topLeading)
            case .voiceTranscribe:
                VoiceTranscribeShelfView(
                    compact: false,
                    useAdaptiveForegroundsForTransparentNotch: true
                )
                .frame(maxWidth: .infinity, alignment: .topLeading)
            case .systemStats:
                SystemStatsShelfWidgetView(
                    compact: false,
                    contentPaddingOverride: EdgeInsets(),
                    useAdaptiveForegroundsForTransparentNotch: true,
                    mountsLiveSampling: true,
                    isHostShelfTransitioning: false,
                    // A droplet detail sheet, not a shelf surface: never dress
                    // the numbers in the Liquid Glass accent palette here.
                    rendersOnGlassOverride: false
                )
                .frame(height: 170)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            default:
                ShelfWidgetContentCard(
                    type: shelfWidgetType,
                    compact: false,
                    useAdaptiveForegroundsForTransparentNotch: true,
                    showTasksCalendarSurfaceButtons: true
                )
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        } else if descriptor.builtInSettingsKind == .droppyApp {
            ThunderstormDroppySettingsView()
        } else if let extensionType = descriptor.extensionType {
            settingsView(for: extensionType)
        } else {
            EmptyView()
        }
    }

    /// Second host for the very same droplet settings pages the shop renders,
    /// declared the way the shop declares them: `extensionDetailHeroType`
    /// selects the centered hero and carries the accent, so the page inside
    /// the launcher is the page in Settings, not a left-aligned cousin of it.
    static func settingsView(for extensionType: ExtensionType) -> some View {
        settingsViewBody(for: extensionType)
            .environment(\.extensionDetailHeroType, extensionType)
            .droppySectionAccent(extensionType.categoryColor)
    }

    @ViewBuilder
    private static func settingsViewBody(for extensionType: ExtensionType) -> some View {
        switch extensionType {
        case .aiBackgroundRemoval:
            AIInstallView()
        case .windowSnap:
            WindowSnapInfoView(installCount: nil)
        case .elementCapture:
            ElementCaptureInfoView(installCount: nil)
        case .emojiPicker:
            EmojiPickerInfoView(installCount: nil)
        case .macDuo:
            MacDuoInfoView(installCount: nil)
        case .cleaner:
            CleanerInfoView(installCount: nil)
        case .windowSwitcher:
            WindowSwitcherInfoView(installCount: nil)
        case .mcp:
            MCPInfoView(installCount: nil)
        case .ring:
            RingInfoView(installCount: nil)
        case .voiceTranscribe:
            VoiceTranscribeInfoView(installCount: nil)
        case .ffmpegVideoCompression, .ghostscriptPDFCompression, .fileConverter:
            // Built into Transform, not droplets: never listed here.
            EmptyView()
        case .camera:
            CameraInfoView(installCount: nil)
        case .betterMice:
            BetterMiceInfoView(installCount: nil)
        case .thaw:
            ThawInfoView(installCount: nil)
        case .notificationHUD:
            NotificationHUDInfoView()
        case .caffeine:
            CaffeineInfoView(installCount: nil)
        case .pomodoro:
            PomodoroInfoView(installCount: nil)
        case .terminalNotch:
            TerminalNotchInfoView(installCount: nil)
        case .todo:
            ToDoInfoView()
        case .meetingControls:
            MeetingControlsInfoView()
        case .quickshare:
            QuickshareInfoView(installCount: nil)
        case .thunderstorm:
            ThunderstormInfoView(installCount: nil)
        case .notes:
            NotesInfoView(installCount: nil)
        case .obsidian:
            ObsidianInfoView(installCount: nil)
        case .localsend:
            LocalSendInfoView(installCount: nil)
        case .weather:
            ExtensionInfoView(
                extensionType: .weather,
                settingsSections: AnyView(WeatherDropletSettingsSection())
            )
        case .systemStats:
            ExtensionInfoView(
                extensionType: .systemStats,
                settingsSections: AnyView(SystemStatsDropletSettingsSection())
            )
        case .audioControl:
            ExtensionInfoView(
                extensionType: .audioControl,
                settingsSections: AnyView(AudioControlDropletSettingsSection())
            )
        case .ocr:
            ExtensionInfoView(
                extensionType: .ocr,
                settingsSections: AnyView(OCRDropletSettingsSection())
            )
        case .aiCodingHUD:
            AICodingHUDInfoView(installCount: nil)
        case .mechey:
            MecheyInfoView(installCount: nil)
        case .finder, .finderServices:
            // Same page body the Store and Settings show. Finder is the one
            // droplet with no settings sections of its own to fall back on, so
            // the section IS its page — see
            // `FinderServicesDropletSettingsSection`.
            ExtensionInfoView(
                extensionType: extensionType,
                settingsSections: AnyView(FinderServicesDropletSettingsSection())
            )
        case .alfred:
            // Same page body the Store and Settings show. Alfred is the
            // workflow droplet: its enable is a real on/off (unlike Finder),
            // but it carries no settings sections of its own to fall back on,
            // so the section IS its page — see `AlfredDropletSettingsSection`.
            ExtensionInfoView(
                extensionType: extensionType,
                settingsSections: AnyView(AlfredDropletSettingsSection())
            )
        // The same sections the Store and Settings pass (`ExtensionsShopView`).
        // Without them these pages were the hero and nothing else: the inline
        // hero shows neither the narrative nor an action button.
        case .lyrics:
            ExtensionInfoView(
                extensionType: .lyrics,
                settingsSections: AnyView(LyricsDropletSettingsSection())
            )
        case .spotify:
            ExtensionInfoView(
                extensionType: .spotify,
                settingsSections: AnyView(SpotifyDropletSettingsSection())
            )
        case .appleMusic:
            ExtensionInfoView(
                extensionType: .appleMusic,
                settingsSections: AnyView(AppleMusicDropletSettingsSection())
            )
        case .kaset:
            ExtensionInfoView(
                extensionType: .kaset,
                settingsSections: AnyView(KasetDropletSettingsSection())
            )
        }
    }

    /// A droplet's one-tap action from the launcher's search results and the
    /// droplet bridge (`ThunderstormSearchModel`, `DropletLauncherBridge`).
    static func performPrimaryAction(for extensionType: ExtensionType) {
        switch extensionType {
        case .alfred:
            AlfredExtension.installWorkflow()
        case .finder, .finderServices:
            openFinderServicesSettings()
        case .spotify:
            SpotifyExtension.performPrimaryAction()
        case .appleMusic:
            AppleMusicController.shared.refreshState()
        case .kaset:
            KasetExtension.performPrimaryAction()
        case .lyrics:
            extensionType.setRemoved(false)
            NotificationCenter.default.post(name: .extensionStateChanged, object: extensionType)
        case .aiBackgroundRemoval, .elementCapture, .windowSnap, .voiceTranscribe, .ffmpegVideoCompression, .ghostscriptPDFCompression, .fileConverter, .terminalNotch, .camera, .quickshare, .notificationHUD, .caffeine, .thaw, .pomodoro, .todo, .betterMice, .meetingControls, .thunderstorm, .notes, .obsidian, .aiCodingHUD, .mechey, .localsend, .weather, .systemStats, .ocr, .audioControl, .ring, .emojiPicker, .macDuo, .cleaner, .windowSwitcher, .mcp:
            break
        }
    }
}
