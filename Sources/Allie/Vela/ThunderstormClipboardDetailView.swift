import DroppyKit
import AppKit
import SwiftUI

struct ThunderstormClipboardDetailView: View {
    let item: ClipboardItem
    let showsPrimaryActionsInFooter: Bool
    let onPaste: () -> Void
    let onDelete: () -> Void
    let onOpenLinkedURL: (URL) -> Void
    let onStyleAttachedSheet: () -> Void
    /// Optional external bindings used when the host (the standalone
    /// clipboard window) owns the text-editing state. The outer
    /// `ClipboardSelectionActionBar`'s Edit button must drive the same
    /// `topBarTextEditingItemID` that the inner `ClipboardPreviewView`
    /// reads — without these passthroughs the inner view falls back to
    /// its own private `@State` and never sees the outer toggle, so the
    /// `TextEditor` never appears even though `isEditingText` flips
    /// green on the outer bar.
    let externalTopBarTextEditingItemID: Binding<UUID?>?
    let externalTopBarTextEditingContent: Binding<String>?

    @State private var localTopBarTextEditingItemID: UUID?
    @State private var localTopBarTextEditingContent = ""
    @State private var isRemovingBackground = false

    private let clipboardService = ThunderstormClipboardService()

    init(
        item: ClipboardItem,
        showsPrimaryActionsInFooter: Bool = true,
        onPaste: @escaping () -> Void,
        onDelete: @escaping () -> Void,
        onOpenLinkedURL: @escaping (URL) -> Void,
        onStyleAttachedSheet: @escaping () -> Void,
        externalTopBarTextEditingItemID: Binding<UUID?>? = nil,
        externalTopBarTextEditingContent: Binding<String>? = nil
    ) {
        self.item = item
        self.showsPrimaryActionsInFooter = showsPrimaryActionsInFooter
        self.onPaste = onPaste
        self.onDelete = onDelete
        self.onOpenLinkedURL = onOpenLinkedURL
        self.onStyleAttachedSheet = onStyleAttachedSheet
        self.externalTopBarTextEditingItemID = externalTopBarTextEditingItemID
        self.externalTopBarTextEditingContent = externalTopBarTextEditingContent
    }

    private var effectiveTextEditingItemIDBinding: Binding<UUID?> {
        externalTopBarTextEditingItemID ?? $localTopBarTextEditingItemID
    }

    private var effectiveTextEditingContentBinding: Binding<String> {
        externalTopBarTextEditingContent ?? $localTopBarTextEditingContent
    }

    var body: some View {
        ClipboardPreviewView(
            item: item,
            scrollProxy: nil,
            showsPrimaryActionsInFooter: showsPrimaryActionsInFooter,
            showsMetadataFooter: true,
            usesCompactInlineLayout: true,
            // Re-read on every host re-render (the Thunderstorm model refreshes
            // on each history publish), so tag edits still reach the preview.
            tags: ClipboardManager.shared.tags,
            onOpenLinkedURL: onOpenLinkedURL,
            onStyleAttachedSheet: onStyleAttachedSheet,
            topBarTextEditingItemID: effectiveTextEditingItemIDBinding,
            topBarTextEditingContent: effectiveTextEditingContentBinding,
            onRemoveBackground: removeBackgroundFromClipboardItem,
            isRemovingBackground: isRemovingBackground,
            onPaste: onPaste,
            onDelete: onDelete
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func removeBackgroundFromClipboardItem() {
        guard item.type == .image else { return }
        guard !ExtensionType.aiBackgroundRemoval.isRemoved else { return }
        guard AIInstallManager.shared.isInstalled else { return }
        guard !isRemovingBackground else { return }

        isRemovingBackground = true

        Task {
            await Task.yield()
            do {
                try await clipboardService.removeBackground(from: item)
                isRemovingBackground = false
            } catch {
                isRemovingBackground = false
                HapticFeedback.error()
                await DroppyNativeAlert.showError(
                    title: String(localized: "Background Removal Failed"),
                    message: error.localizedDescription
                )
            }
        }
    }
}
