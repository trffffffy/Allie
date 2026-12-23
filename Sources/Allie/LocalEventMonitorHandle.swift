import AppKit

/// Owns a local AppKit event monitor and removes it with the view that installed it.
@MainActor
final class LocalEventMonitorHandle {
    private var token: Any?

    var isInstalled: Bool { token != nil }

    func install(
        matching mask: NSEvent.EventTypeMask,
        handler: @escaping (NSEvent) -> NSEvent?
    ) {
        guard token == nil else { return }
        token = NSEvent.addLocalMonitorForEvents(matching: mask, handler: handler)
    }

    func remove() {
        guard let token else { return }
        self.token = nil
        NSEvent.removeMonitor(token)
    }

    deinit {
        if let token { NSEvent.removeMonitor(token) }
    }
}
