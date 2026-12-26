//
//  DroppyMarkdownEditor.swift
//  DroppyKit
//
//  Wrapped component: the markdown editor's real implementation stays inside
//  Droppy. The host installs its factory at launch; outside Droppy a plain
//  fallback editor renders.
//
//  Why wrapped and not published: the host editor is an explicit TextKit
//  stack whose root object must be strongly retained for the view's lifetime
//  (AppKit's up-chain references are weak by design; an unretained root means
//  a dead editor on some machines). Keeping the implementation host-side
//  makes that invariant structurally unbreakable from SDK code.
//

import SwiftUI

/// Marker-pen palette for `==highlight==` spans (DroppyKit 0.2.2).
///
/// One global pen: picking a swatch recolors every highlight in every
/// document, like swapping the physical marker. The raw values are PERSISTED
/// by the host, so they are frozen: a droplet that reads or writes a pen
/// moves one of these exact strings.
public enum DroppyMarkdownHighlightColor: String, CaseIterable, Identifiable, Sendable {
    case yellow, green, blue, pink, purple, orange

    public var id: String { rawValue }

    /// SwiftUI color for the swatch.
    public var color: Color {
        switch self {
        case .yellow: return Color(nsColor: .systemYellow)
        case .green:  return Color(nsColor: .systemGreen)
        case .blue:   return Color(nsColor: .systemBlue)
        case .pink:   return Color(nsColor: .systemPink)
        case .purple: return Color(nsColor: .systemPurple)
        case .orange: return Color(nsColor: .systemOrange)
        }
    }

    /// Capitalized name for menus and accessibility labels.
    public var displayName: String { rawValue.capitalized }
}

/// A formatting command a droplet's toolbar can send to the host editor
/// (DroppyKit 0.2.2).
///
/// The droplet renders its own formatting bar, which is presentation and
/// belongs to the droplet, and sends intent. The host owns every mutation of
/// the text storage, so the TextKit root-retention invariant stays host-side
/// no matter what a droplet does.
///
/// Deliberately a closed enum, unlike ``DropletPermission``, which became an
/// open struct in 0.3.0 for the mirror-image reason. The direction of travel
/// decides it: droplets only ever *construct* these values and hand them to
/// the host, which owns the one exhaustive switch. Adding a case is therefore
/// additive for every droplet (it simply never sends the new one) and breaks
/// only the host, which ships the case and the switch in the same build. A
/// capability string travels the other way, from an untrusted manifest into
/// droplet and host code that both switch on it, which is why that one had to
/// open up.
public enum DroppyMarkdownToolbarAction: Hashable, Sendable {
    /// Heading levels 1 through 4. The host ignores out-of-range levels.
    case heading(Int)
    case bold
    case italic
    case underline
    case highlight
    case bullet
    case numbered
    case checklist
    case table
    case indent
    case unindent
}

/// A handle onto the host editor's command bus (DroppyKit 0.2.2).
///
/// A droplet creates one, hands it to ``DroppyMarkdownEditor`` through
/// ``DroppyMarkdownEditorContext``, and calls ``apply(_:)`` from its toolbar
/// buttons. Before the editor mounts, and in any host that supplies no
/// editor, every call is a no-op rather than an error: a formatting button
/// that cannot act yet is a cosmetic problem, not one worth throwing over.
@MainActor
public final class DroppyMarkdownEditorCommands {
    /// Bound by the host when the editor mounts, cleared on dismantle.
    /// Droplets never assign this.
    public var hostSink: ((DroppyMarkdownToolbarAction) -> Void)?

    /// Bound by the host when the editor mounts, cleared on dismantle.
    /// Droplets never assign this.
    public var hostResign: (() -> Void)?

    /// Bound by the host when the editor mounts, cleared on dismantle.
    /// Droplets never assign this.
    public var hostRefreshFormatting: (() -> Void)?

    /// Creates an unbound command bus.
    public init() {}

    /// Applies a formatting command to the bound editor.
    public func apply(_ action: DroppyMarkdownToolbarAction) {
        hostSink?(action)
    }

    /// Resigns first responder. Used when a title field takes focus.
    public func resign() {
        hostResign?()
    }

    /// Re-runs the markdown formatter without a text change, so existing
    /// `==spans==` recolor live after a pen change.
    public func refreshFormatting() {
        hostRefreshFormatting?()
    }
}

/// Everything the host editor needs beyond the text binding (DroppyKit 0.2.2).
///
/// A struct rather than a longer parameter list so future additions stay
/// additive: the factory signature never has to change again.
public struct DroppyMarkdownEditorContext {
    /// Stable identity of the document being edited. The host watches this to
    /// notice a document switch while the editor stays mounted, and reloads
    /// instead of routing the new document's edits into the old one.
    public var documentID: AnyHashable?

    /// Placeholder shown while the document is empty.
    public var placeholder: String

    /// Optional command bus wired to the droplet's formatting bar.
    public var commands: DroppyMarkdownEditorCommands?

    /// Called with `true` when editing starts and `false` when it ends, so
    /// the host can stand its own key handling down while a droplet types.
    public var onFocusChange: ((Bool) -> Void)?

    /// When true the editor takes first responder on mount and on every
    /// document switch, so typing works without an extra click.
    public var autoFocus: Bool

    /// Caret location (UTF-16 offset) to restore when the editor gains focus,
    /// so a document reopens where the user left off instead of at the top.
    public var restoreSelectionLocation: Int?

    /// Called as the caret moves, so the droplet can persist it per document.
    public var onSelectionChange: ((Int) -> Void)?

    /// Creates a context. Every field defaults, so `.init()` is the plain
    /// editor.
    public init(
        documentID: AnyHashable? = nil,
        placeholder: String = "Start typing…",
        commands: DroppyMarkdownEditorCommands? = nil,
        onFocusChange: ((Bool) -> Void)? = nil,
        autoFocus: Bool = false,
        restoreSelectionLocation: Int? = nil,
        onSelectionChange: ((Int) -> Void)? = nil
    ) {
        self.documentID = documentID
        self.placeholder = placeholder
        self.commands = commands
        self.onFocusChange = onFocusChange
        self.autoFocus = autoFocus
        self.restoreSelectionLocation = restoreSelectionLocation
        self.onSelectionChange = onSelectionChange
    }
}

/// Extension points a host process installs into DroppyKit at launch.
///
/// Every extension point is installed through one call,
/// ``installHostExtensionPoints(markdownEditorFactory:contextualMarkdownEditorFactory:markdownHighlightPen:)``,
/// and the first call wins. Nothing here has a public setter.
///
/// That matters because droplets run in-process with no sandbox. Until
/// DroppyKit 0.3.0 the editor factories were plain `public static var`s, so
/// any loaded droplet could assign one and become the editor Droppy's own
/// Notes surface mounts, for the rest of the session, reading every keystroke
/// the user typed into their notes. Review would probably have caught it;
/// a public SDK should not need review to catch it.
///
/// Not behind `@_spi`: ``markdownHighlightPen`` is a legitimate droplet-facing
/// setting (a droplet's own swatch picker writes it), so the type cannot be
/// host-only in its entirety. Closing the installation point is the part that
/// carries the risk.
public enum DroppyKitHostBridge {
    /// Factory for the real markdown editor surface (the 0.2.0 shape: text
    /// only). Kept so bundles and hosts built against 0.2.0/0.2.1 are
    /// unaffected; ``contextualMarkdownEditorFactory`` supersedes it and wins
    /// when both are installed.
    ///
    /// Read-only. Install it with
    /// ``installHostExtensionPoints(markdownEditorFactory:contextualMarkdownEditorFactory:markdownHighlightPen:)``.
    @MainActor public private(set) static var markdownEditorFactory: ((Binding<String>) -> AnyView)?

    /// Factory for the real markdown editor surface, carrying the full
    /// context (DroppyKit 0.2.2). Droppy installs this at launch.
    ///
    /// Read-only. Install it with
    /// ``installHostExtensionPoints(markdownEditorFactory:contextualMarkdownEditorFactory:markdownHighlightPen:)``.
    @MainActor public private(set) static var contextualMarkdownEditorFactory: (
        (Binding<String>, DroppyMarkdownEditorContext) -> AnyView
    )?

    /// Backing store for ``markdownHighlightPen``, installed by the host.
    @MainActor private static var highlightPenStorage: (
        get: () -> DroppyMarkdownHighlightColor,
        set: (DroppyMarkdownHighlightColor) -> Void
    )?

    /// True once a host has installed its extension points.
    @MainActor public private(set) static var isInstalled = false

    /// Installs the host's extension points. **Host processes only.**
    ///
    /// The first call wins and later calls are ignored, so a droplet loaded
    /// after launch cannot replace the host's editor or repoint the pen's
    /// storage. Hosts must therefore call this once, at launch, before any
    /// droplet is loaded and given a chance to mount a wrapped component
    /// inside `activate(host:)`.
    ///
    /// - Returns: `true` when this call installed the extension points,
    ///   `false` when they were already installed and nothing changed.
    @MainActor
    @discardableResult
    public static func installHostExtensionPoints(
        markdownEditorFactory: ((Binding<String>) -> AnyView)? = nil,
        contextualMarkdownEditorFactory: (
            (Binding<String>, DroppyMarkdownEditorContext) -> AnyView
        )? = nil,
        markdownHighlightPen: (
            get: () -> DroppyMarkdownHighlightColor,
            set: (DroppyMarkdownHighlightColor) -> Void
        )? = nil
    ) -> Bool {
        guard !isInstalled else { return false }
        isInstalled = true
        self.markdownEditorFactory = markdownEditorFactory
        self.contextualMarkdownEditorFactory = contextualMarkdownEditorFactory
        self.highlightPenStorage = markdownHighlightPen
        return true
    }

    /// The host's global highlight pen (DroppyKit 0.2.2).
    ///
    /// One marker for every document in the app, the host's own editors
    /// included: picking a swatch in a droplet recolors Notes and vice versa.
    /// That is exactly why it lives here rather than in a droplet's defaults,
    /// and why writing it is a sanctioned droplet operation rather than a
    /// hijack: a swatch picker is the intended writer.
    ///
    /// The *storage* is host-owned and can only be installed once, so a
    /// droplet can change the pen but cannot become the pen. Reads fall back
    /// to ``DroppyMarkdownHighlightColor/yellow`` and writes are dropped when
    /// no host installed storage; check ``isMarkdownHighlightPenInstalled``
    /// when you need to tell that apart from a real yellow.
    @MainActor public static var markdownHighlightPen: DroppyMarkdownHighlightColor {
        get { highlightPenStorage?.get() ?? .yellow }
        set { highlightPenStorage?.set(newValue) }
    }

    /// Whether a host installed real pen storage. `false` means
    /// ``markdownHighlightPen`` reads a default and drops writes, which is the
    /// normal state outside Droppy (previews, the harness).
    @MainActor public static var isMarkdownHighlightPenInstalled: Bool {
        highlightPenStorage != nil
    }
}

/// Droppy's markdown editing surface.
///
/// Inside Droppy this mounts the same editor Notes and Obsidian use, with
/// the host managing the TextKit stack. Outside Droppy (for example in the
/// dev harness) it renders a plain `TextEditor` fallback: honest for layout
/// work, not a preview of host editing behavior.
public struct DroppyMarkdownEditor: View {
    @Binding private var text: String
    private let context: DroppyMarkdownEditorContext

    /// Creates a plain editor bound to markdown text.
    public init(text: Binding<String>) {
        self._text = text
        self.context = DroppyMarkdownEditorContext()
    }

    /// Creates an editor with the full host context (DroppyKit 0.2.2).
    public init(text: Binding<String>, context: DroppyMarkdownEditorContext) {
        self._text = text
        self.context = context
    }

    public var body: some View {
        if let contextual = DroppyKitHostBridge.contextualMarkdownEditorFactory {
            contextual($text, context)
        } else if let legacy = DroppyKitHostBridge.markdownEditorFactory {
            legacy($text)
        } else {
            TextEditor(text: $text)
                .font(.system(size: 13))
                .scrollContentBackground(.hidden)
                .padding(DroppySpacing.sm)
                .background(AdaptiveColors.overlayAuto(0.03))
                .clipShape(RoundedRectangle(cornerRadius: DroppyRadius.medium, style: .continuous))
        }
    }
}
