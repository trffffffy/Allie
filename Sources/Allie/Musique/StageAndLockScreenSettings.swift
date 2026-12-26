import AppKit
import SwiftUI

/// Allie Settings pane for Stage (powered 100% by the embedded Musique engine).
/// Uses the `Stage.webp` Settings icon and matches Allie's warm amber/brown design.
struct StagePane: View {
    @Bindable var settings: AppSettings
    @ObservedObject private var store = SettingsStore.shared

    var body: some View {
        SettingsPage {
            SettingsSection {
                Toggle("Enable Echo", isOn: Binding(
                    get: { settings.musiqueEnabled },
                    set: { newValue in
                        settings.musiqueEnabled = newValue
                        MusiqueFeatureController.shared.syncEnabled(newValue)
                    }
                ))
                HStack {
                    Text("Status")
                    Spacer()
                    Text(settings.musiqueEnabled ? "Active" : "Off")
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(settings.musiqueEnabled ? Color.green : Color.secondary)
                }
            } header: {
                Text("Echo")
            } footer: {
                Text("Allie Echo engine: Apple Music, Spotify & Web Scrobbler sync, word-by-word lyrics, menu bar Dynamic Island pill, desktop player (card & Liquid Glass bar), fullscreen artwork, Last.fm scrobbling, history, and webhooks.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            if settings.musiqueEnabled {
                SettingsSection {
                    Toggle("Apple Music", isOn: boolBinding(["sources", "apple_music_enabled"]))
                    Toggle("Spotify", isOn: boolBinding(["sources", "spotify_enabled"]))
                    Toggle("Web Scrobbler (browsers)", isOn: boolBinding(["sources", "web_scrobbler_enabled"]))
                    Picker("Priority", selection: stringBinding(["sources", "priority"], defaultValue: "apple_music")) {
                        Text("Apple Music").tag("apple_music")
                        Text("Spotify").tag("spotify")
                        Text("Web Scrobbler").tag("web_scrobbler")
                    }
                } header: {
                    Text("Sources")
                }

                SettingsSection {
                    Picker("Menu bar style", selection: stringBinding(["menubar", "style"], defaultValue: "dynamic_island")) {
                        Text("Dynamic Island pill").tag("dynamic_island")
                        Text("Text").tag("text")
                    }
                    .pickerStyle(.segmented)
                    Toggle("Show icon / artwork", isOn: boolBinding(["menubar", "show_icon"]))
                    Toggle("Show track title", isOn: boolBinding(["menubar", "show_track"]))
                    Toggle("Show artist name", isOn: boolBinding(["menubar", "show_artist"]))
                    Toggle("Show play/pause state", isOn: boolBinding(["menubar", "show_state"]))
                } header: {
                    Text("Menu Bar Player")
                }

                SettingsSection {
                    Toggle("Floating desktop player", isOn: boolBinding(["miniplayer", "desktop_enabled"]))
                    Picker("Desktop style", selection: stringBinding(["miniplayer", "desktop_style"], defaultValue: "card")) {
                        Text("Artwork Card").tag("card")
                        Text("Glass Bar").tag("glass_bar")
                    }
                    .pickerStyle(.segmented)
                    Picker("Window level", selection: stringBinding(["miniplayer", "desktop_level"], defaultValue: "floating")) {
                        Text("Floating").tag("floating")
                        Text("Normal").tag("normal")
                        Text("Desktop").tag("desktop")
                    }
                    Toggle("Show lyrics in mini player", isOn: boolBinding(["miniplayer", "lyrics"]))
                    Toggle("Show lyrics in desktop player", isOn: boolBinding(["miniplayer", "desktop_lyrics"]))
                    Toggle("Animated artwork in fullscreen", isOn: boolBinding(["miniplayer", "animation_fullscreen"]))
                    HStack {
                        Text("Fullscreen artwork")
                        Spacer()
                        Button("Toggle Fullscreen") {
                            MusiqueFeatureController.shared.menuBarController?.toggleDesktopFullscreen()
                        }
                    }
                } header: {
                    Text("Mini & Desktop Player")
                }

                SettingsSection {
                    Toggle("Enable Last.fm scrobbling", isOn: boolBinding(["lastfm", "enabled"]))
                    Toggle("Scrobble Apple Music", isOn: boolBinding(["scrobble", "scrobble_apple_music"]))
                    Toggle("Scrobble Spotify", isOn: boolBinding(["scrobble", "scrobble_spotify"]))
                    Toggle("Scrobble Web Scrobbler", isOn: boolBinding(["scrobble", "scrobble_web_scrobbler"]))
                    Toggle("Track & scrobble notifications", isOn: boolBinding(["notifications", "enabled"]))
                    Toggle("Webhooks", isOn: boolBinding(["webhook", "enabled"]))
                } header: {
                    Text("Scrobbling, Notifications & Webhooks")
                }

                SettingsSection {
                    Toggle("Debug dashboard server", isOn: Binding(
                        get: { store.bool(["debug", "server_enabled"]) },
                        set: { enabled in
                            store.merge(["debug": ["server_enabled": enabled]])
                            if enabled {
                                let port = UInt16(store.int(["debug", "server_port"]))
                                DebugServer.shared.start(port: port == 0 ? 8765 : port)
                            } else {
                                DebugServer.shared.stop()
                            }
                        }
                    ))
                    HStack {
                        Text("Advanced Echo preferences")
                        Spacer()
                        Button("Open Full Controls…") {
                            MusiqueFeatureController.shared.settingsWindow.show()
                        }
                    }
                } header: {
                    Text("Advanced")
                } footer: {
                    Text("Open Full Controls to configure Last.fm API keys, edit rules, webhook URLs, listening history, and custom artwork.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private func boolBinding(_ keyPath: [String]) -> Binding<Bool> {
        Binding(
            get: { store.bool(keyPath) },
            set: { newValue in
                guard keyPath.count == 2 else { return }
                store.merge([keyPath[0]: [keyPath[1]: newValue]])
            }
        )
    }

    private func stringBinding(_ keyPath: [String], defaultValue: String) -> Binding<String> {
        Binding(
            get: {
                let current = store.string(keyPath)
                return current.isEmpty ? defaultValue : current
            },
            set: { newValue in
                guard keyPath.count == 2 else { return }
                store.merge([keyPath[0]: [keyPath[1]: newValue]])
            }
        )
    }
}

/// Allie Settings pane for Lock Screen (unifies Allie's LockScreen engine and Musique's Lock Screen overlay).
/// Uses the `Lockscreen.webp` Settings icon.
struct LockScreenPane: View {
    @Bindable var settings: AppSettings
    @ObservedObject private var store = SettingsStore.shared

    var body: some View {
        SettingsPage {
            SettingsSection {
                Toggle("Show on the lock screen", isOn: $settings.showOnLockScreen)
                Toggle("Show music on the lock screen", isOn: $settings.lockScreenMusic)
                    .disabled(!settings.showOnLockScreen)
                Toggle("Lock screen Live Activity", isOn: $settings.lockScreenSettings.isLiveActivityEnabled)
                Toggle("Full-screen media panel", isOn: $settings.lockScreenSettings.isMediaPanelEnabled)
                Toggle("Lock & unlock sounds", isOn: $settings.lockScreenSettings.isSoundEnabled)
                Picker("Widget style", selection: $settings.lockScreenSettings.widgetAppearanceStyle) {
                    ForEach(LockScreenWidgetAppearanceStyle.allCases) { Text($0.title).tag($0) }
                }
                Picker("Background style", selection: $settings.lockScreenSettings.mediaPanelBackgroundStyle) {
                    ForEach(LockScreenMediaPanelBackgroundStyle.allCases) { Text($0.title).tag($0) }
                }
                Toggle("Show synced lyrics on Lock Screen", isOn: $settings.lockScreenSettings.lyricsEnabled)
                HStack {
                    Text("Panel vertical offset")
                    Spacer()
                    Slider(value: $settings.lockScreenSettings.mediaPanelVerticalOffset,
                           in: LockScreenSettings.mediaPanelVerticalOffsetRange, step: 5)
                        .frame(width: 150)
                    Text("\(Int(settings.lockScreenSettings.clampedVerticalOffset)) pt")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 44, alignment: .trailing)
                }
            } header: {
                Text("Dynamic Island Lock Screen")
            } footer: {
                Text("Controls lock/unlock sounds, Live Activity status, and the full-screen Now Playing panel on the macOS lock screen.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            SettingsSection {
                Toggle("Enable Echo Lock Screen overlay", isOn: boolBinding(["lockscreen", "enabled"]))
                    .disabled(!settings.musiqueEnabled)
                Toggle("Show album name", isOn: boolBinding(["lockscreen", "show_album"]))
                    .disabled(!settings.musiqueEnabled)
                Toggle("Show playback progress", isOn: boolBinding(["lockscreen", "show_progress"]))
                    .disabled(!settings.musiqueEnabled)
                Toggle("Animated artwork", isOn: boolBinding(["lockscreen", "animated_artwork"]))
                    .disabled(!settings.musiqueEnabled)
                Toggle("Show Liquid Glass clock", isOn: boolBinding(["lockscreen", "clock"]))
                    .disabled(!settings.musiqueEnabled)
                Picker("Clock format", selection: stringBinding(["lockscreen", "clock_format"], defaultValue: "system")) {
                    Text("System").tag("system")
                    Text("24-hour").tag("24h")
                    Text("12-hour").tag("12h")
                }
                .disabled(!settings.musiqueEnabled)
                Picker("Date style", selection: stringBinding(["lockscreen", "clock_date_style"], defaultValue: "full")) {
                    Text("Full").tag("full")
                    Text("Short").tag("short")
                    Text("Off").tag("off")
                }
                .disabled(!settings.musiqueEnabled)
                HStack {
                    Text("Background blur")
                    Spacer()
                    Slider(value: intSliderBinding(["lockscreen", "background_blur"]), in: 0...100, step: 5)
                        .frame(width: 150)
                    Text("\(store.int(["lockscreen", "background_blur"]))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 36, alignment: .trailing)
                }
                .disabled(!settings.musiqueEnabled)
                Picker("Screens", selection: stringBinding(["lockscreen", "screens"], defaultValue: "main")) {
                    Text("Main display").tag("main")
                    Text("All displays").tag("all")
                }
                .disabled(!settings.musiqueEnabled)
            } header: {
                Text("Echo Lock Screen")
            } footer: {
                Text(settings.musiqueEnabled
                     ? "Draws Echo's artwork card and fullscreen Liquid Glass clock above the login window."
                     : "Turn on Echo in Settings → Stage to enable the Echo Lock Screen overlay.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func boolBinding(_ keyPath: [String]) -> Binding<Bool> {
        Binding(
            get: { store.bool(keyPath) },
            set: { newValue in
                guard keyPath.count == 2 else { return }
                store.merge([keyPath[0]: [keyPath[1]: newValue]])
            }
        )
    }

    private func stringBinding(_ keyPath: [String], defaultValue: String) -> Binding<String> {
        Binding(
            get: {
                let current = store.string(keyPath)
                return current.isEmpty ? defaultValue : current
            },
            set: { newValue in
                guard keyPath.count == 2 else { return }
                store.merge([keyPath[0]: [keyPath[1]: newValue]])
            }
        )
    }

    private func intSliderBinding(_ keyPath: [String]) -> Binding<Double> {
        Binding(
            get: { Double(store.int(keyPath)) },
            set: { newValue in
                guard keyPath.count == 2 else { return }
                store.merge([keyPath[0]: [keyPath[1]: Int(newValue.rounded())]])
            }
        )
    }
}
