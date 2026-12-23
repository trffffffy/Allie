import DroppyKit
import AppKit
import Quartz

/// Quick Look for the file under the selection, on ⌘Y like Spotlight. The
/// preview panel opens without taking the keyboard, so the arrows keep
/// moving through the results and the preview follows them.
@MainActor
final class ThunderstormQuickLook: NSObject, QLPreviewPanelDataSource {
    static let shared = ThunderstormQuickLook()

    private(set) var url: URL?

    var isVisible: Bool {
        QLPreviewPanel.sharedPreviewPanelExists() && QLPreviewPanel.shared()?.isVisible == true
    }

    func toggle(_ url: URL) {
        guard let panel = QLPreviewPanel.shared() else { return }
        if isVisible {
            dismiss()
            return
        }
        self.url = url
        panel.updateController()
        panel.reloadData()
        panel.orderFront(nil)
    }

    /// The selection moved while the preview is up.
    func follow(_ url: URL?) {
        guard isVisible, let url, url.isFileURL, url != self.url else { return }
        self.url = url
        QLPreviewPanel.shared()?.reloadData()
    }

    func dismiss() {
        guard isVisible else { return }
        QLPreviewPanel.shared()?.orderOut(nil)
        url = nil
    }

    // MARK: QLPreviewPanelDataSource

    // Quick Look asks on the main thread from a raw AppKit callout: the
    // thread-bound bridge, never `MainActor.assumeIsolated`, whose executor
    // check reads a slot that is not set up there on macOS 27.
    nonisolated func numberOfPreviewItems(in panel: QLPreviewPanel!) -> Int {
        withMainThreadIsolation { url == nil ? 0 : 1 }
    }

    nonisolated func previewPanel(_ panel: QLPreviewPanel!, previewItemAt index: Int) -> (any QLPreviewItem)! {
        withMainThreadIsolation { url as NSURL? }
    }
}
