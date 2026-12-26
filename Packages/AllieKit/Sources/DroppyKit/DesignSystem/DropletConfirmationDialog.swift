import Foundation

/// A confirmation drawn by Droppy using its own glass dialog (DroppyKit 1.19.0).
/// Call from a user action and perform the change only when this returns `true`.
@MainActor
public enum DropletConfirmationDialog {
    /// Presents a named action and Cancel. Returns `false` when cancelled,
    /// dismissed, or no host presenter is installed.
    ///
    /// Modal: the rest of Droppy waits while it is up. Prefer
    /// ``confirm(title:message:confirmTitle:symbol:isDestructive:cancelTitle:)``
    /// (1.30.0), which asks without a modal session.
    public static func present(title: String, message: String, confirmTitle: String, symbol: String) -> Bool {
        DroppyKitSurfaceBridge.confirmationDialogProvider?(title, message, confirmTitle, symbol) ?? false
    }

    /// Asks in Droppy's glass dialog and returns once it is answered
    /// (DroppyKit 1.30.0): the action, and Cancel on Escape. The rest of
    /// Droppy stays usable while it is up, so a control that asks should not
    /// ask again until the answer is in; the same question asked again while
    /// it is up answers `false`.
    ///
    /// ```swift
    /// Button("Remove clock", systemImage: "trash.fill") {
    ///     Task {
    ///         if await DropletConfirmationDialog.confirm(
    ///             title: "Remove this clock?",
    ///             message: "Its city and name are removed from the widget.",
    ///             confirmTitle: "Remove",
    ///             symbol: "trash.fill",
    ///             isDestructive: true
    ///         ) {
    ///             remove(clock)
    ///         }
    ///     }
    /// }
    /// ```
    ///
    /// - Parameters:
    ///   - title: The question, sentence case.
    ///   - message: One or two sentences on what happens.
    ///   - confirmTitle: The action's verb ("Remove").
    ///   - symbol: The dialog's SF Symbol.
    ///   - isDestructive: The action deletes something: it draws in Droppy's
    ///     one destructive red.
    ///   - cancelTitle: The other answer when it is not a cancel ("Later");
    ///     `nil` says Cancel.
    /// - Returns: `true` only for the action; `false` when cancelled,
    ///   dismissed, or on a host without the dialog.
    public static func confirm(
        title: String,
        message: String,
        confirmTitle: String,
        symbol: String,
        isDestructive: Bool = false,
        cancelTitle: String? = nil
    ) async -> Bool {
        guard let provider = DroppyKitSurfaceBridge.asyncConfirmationDialogProvider else { return false }
        return await provider(DropletConfirmationRequest(
            title: title,
            message: message,
            confirmTitle: confirmTitle,
            symbol: symbol,
            isDestructive: isDestructive,
            cancelTitle: cancelTitle
        ))
    }
}

/// What ``DropletConfirmationDialog/confirm(title:message:confirmTitle:symbol:isDestructive:cancelTitle:)``
/// asks the host (DroppyKit 1.30.0). Hosts read it.
public struct DropletConfirmationRequest: Sendable {
    public let title: String
    public let message: String
    public let confirmTitle: String
    public let symbol: String
    public let isDestructive: Bool
    public let cancelTitle: String?

    public init(
        title: String,
        message: String,
        confirmTitle: String,
        symbol: String,
        isDestructive: Bool,
        cancelTitle: String?
    ) {
        self.title = title
        self.message = message
        self.confirmTitle = confirmTitle
        self.symbol = symbol
        self.isDestructive = isDestructive
        self.cancelTitle = cancelTitle
    }
}

public extension DroppyKitSurfaceBridge {
    @MainActor fileprivate static var confirmationDialogProvider: ((String, String, String, String) -> Bool)?

    /// Installs the host's confirmation presenter before loading droplets. First installation wins.
    /// The presenter must return `true` only for the explicit confirm action.
    @MainActor
    @discardableResult
    static func installConfirmationDialogProvider(
        _ provider: @escaping (String, String, String, String) -> Bool
    ) -> Bool {
        guard confirmationDialogProvider == nil else { return false }
        confirmationDialogProvider = provider
        return true
    }

    @MainActor fileprivate static var asyncConfirmationDialogProvider:
        (@MainActor (DropletConfirmationRequest) async -> Bool)?

    /// Installs the host's modal-free confirmation (DroppyKit 1.30.0).
    /// **Host processes only**, once, before loading droplets. The presenter
    /// must return `true` only for the explicit confirm action.
    @MainActor
    @discardableResult
    static func installAsyncConfirmationDialogProvider(
        _ provider: @escaping @MainActor (DropletConfirmationRequest) async -> Bool
    ) -> Bool {
        guard asyncConfirmationDialogProvider == nil else { return false }
        asyncConfirmationDialogProvider = provider
        return true
    }
}
