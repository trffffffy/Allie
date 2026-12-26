//
//  DroppyShortcutRecorder.swift
//  DroppyKit
//
//  Droppy's own shortcut recorder, drawn by the host (DroppyKit 1.14.0).
//

import SwiftUI

/// Droppy's own shortcut recorder, for a droplet that keeps shortcuts of its
/// own (DroppyKit 1.14.0).
///
/// The control every shortcut in Droppy's Settings records through: one
/// native button showing the chord or "Record shortcut", and the recording
/// bubble it opens, where the keycaps press as the keys are held, a chord
/// that cannot be taken turns red and one that can turns green and is saved
/// as the keys are let go, with Clear and Reset to default under the caps.
/// The host draws it, so it is Droppy's control and not a copy.
///
/// ```swift
/// DroppyShortcutRecorder(
///     shortcut: $model.shortcut,
///     isTaken: { model.isAlreadyBound($0) }
/// )
/// ```
///
/// The bubble refuses what Droppy refuses (a bare key that types, a chord a
/// Droppy shortcut holds) and whatever `isTaken` says is yours already. A
/// value the droplet keeps that a `DropletKeyboardShortcut` cannot say (a
/// double tap, say) shows as `displayTitle`. While the bubble records,
/// `onRecordingChanged` is `true`: pause the droplet's own hotkeys then, or
/// the chord being recorded fires them instead.
///
/// For shortcuts Droppy registers for you, use ``DropletShortcutsService``:
/// those record on Droppy's Shortcuts page. Outside Droppy (the harness) the
/// recorder is a disabled button with the same title.
public struct DroppyShortcutRecorder: View {
    /// What a host draws a recorder from. Built by ``DroppyShortcutRecorder``.
    public struct Configuration {
        /// The recorded chord, or `nil` for none.
        public let shortcut: Binding<DropletKeyboardShortcut?>
        /// Shown in place of the chord when `shortcut` is `nil` but the
        /// droplet keeps a value it cannot say as one. Clear clears it too.
        public let displayTitle: String?
        /// Whether the bubble offers Clear.
        public let allowsClear: Bool
        /// Restores the droplet's default; the bubble offers Reset to default
        /// when set.
        public let onReset: (@MainActor () -> Void)?
        /// `true` for a chord the droplet already uses elsewhere, which the
        /// bubble then refuses like one of Droppy's own.
        public let isTaken: (@MainActor (DropletKeyboardShortcut) -> Bool)?
        /// `true` while the bubble records, `false` when it closes.
        public let onRecordingChanged: (@MainActor (Bool) -> Void)?
        /// The button's width. Droppy's own recorders are 168 points.
        public let width: CGFloat
    }

    private let configuration: Configuration

    /// Creates a recorder.
    public init(
        shortcut: Binding<DropletKeyboardShortcut?>,
        displayTitle: String? = nil,
        allowsClear: Bool = true,
        width: CGFloat = 168,
        onReset: (@MainActor () -> Void)? = nil,
        isTaken: (@MainActor (DropletKeyboardShortcut) -> Bool)? = nil,
        onRecordingChanged: (@MainActor (Bool) -> Void)? = nil
    ) {
        configuration = Configuration(
            shortcut: shortcut,
            displayTitle: displayTitle,
            allowsClear: allowsClear,
            onReset: onReset,
            isTaken: isTaken,
            onRecordingChanged: onRecordingChanged,
            width: width
        )
    }

    public var body: some View {
        if let provider = DroppyKitSurfaceBridge.shortcutRecorderProvider {
            provider(configuration)
        } else {
            Button {} label: {
                Text(configuration.displayTitle ?? "Record shortcut")
                    .font(.system(size: 12, weight: .medium))
                    .frame(maxWidth: .infinity)
            }
            .dropletSettingsButton()
            .frame(width: configuration.width)
            .disabled(true)
        }
    }
}

public extension DroppyKitSurfaceBridge {
    /// The host's recorder for a configuration. `nil` outside Droppy.
    @MainActor private(set) static var shortcutRecorderProvider: ((DroppyShortcutRecorder.Configuration) -> AnyView)?

    /// Installs the host's recorder. **Host processes only**, once, at
    /// launch, before any droplet is loaded (DroppyKit 1.14.0).
    ///
    /// - Returns: `true` when this call installed it, `false` when one was
    ///   already installed and nothing changed.
    @MainActor
    @discardableResult
    static func installShortcutRecorderProvider(
        _ provider: @escaping (DroppyShortcutRecorder.Configuration) -> AnyView
    ) -> Bool {
        guard shortcutRecorderProvider == nil else { return false }
        shortcutRecorderProvider = provider
        return true
    }
}
