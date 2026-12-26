import DroppyKit
//
//  ThunderstormExtensionOAuth.swift
//  Droppy
//
//  Signing in for an extension (`OAuth.PKCEClient`): the command builds the
//  authorization address with its PKCE challenge; Droppy names the provider
//  and the extension in a glass dialog, then opens the provider's sign-in in
//  the system's web authentication window and hands the authorization code
//  back. The tokens the command keeps (`setTokens`) live in the Keychain per
//  extension and provider, listed on the extension's page with Sign Out, and
//  removed when the extension is uninstalled.
//
//  Redirects. The public API defines three: a web page, the `raycast://`
//  scheme and the `com.raycast:/` scheme. The system's web authentication
//  window catches a custom-scheme redirect itself, inside that window,
//  without Droppy registering the scheme, so Raycast's own links keep
//  opening Raycast and the two app styles work here. The web style goes
//  through a redirect page on Raycast's site that only Raycast can answer;
//  a sign-in that needs it fails with a clear error, and the extension's
//  page says so from then on.
//
//  Cancel, a closed window and the five-minute limit all come back to the
//  command as an error it can show. The window's answer is bridged with a
//  one-shot continuation: whichever of the answer and the deadline comes
//  first wins, and the other is dropped.
//

import AppKit
import AuthenticationServices
import Foundation
import Security

struct ThunderstormExtensionOAuthError: Error {
    let message: String
}

/// A provider an extension is signed in to.
struct ThunderstormExtensionSignIn: Identifiable, Hashable {
    let providerID: String
    let providerName: String
    var id: String { providerID }
}

@MainActor
enum ThunderstormExtensionOAuth {
    private static let keychainService = "app.getdroppy.Droppy.ThunderstormExtensions.OAuth"
    private static let timeout: UInt64 = 300

    /// The session on screen and what keeps its window anchored.
    private static var activeSession: ASWebAuthenticationSession?
    private static var activeAnchor: ThunderstormOAuthAnchor?

    // MARK: - Signing in

    /// The authorization code for `params` (the request the host script
    /// sent), or why there is none.
    static func authorize(
        _ params: ThunderstormJSON,
        for installedExtension: ThunderstormInstalledExtension
    ) async -> Result<String, ThunderstormExtensionOAuthError> {
        guard activeSession == nil else {
            return .failure(ThunderstormExtensionOAuthError(message: String(localized: "Another sign-in is already open.")))
        }
        guard let address = params["url"]?.string, let url = URL(string: address),
              let urlScheme = url.scheme?.lowercased(), urlScheme == "https" || urlScheme == "http" else {
            return .failure(ThunderstormExtensionOAuthError(message: String(localized: "The sign-in address is not valid.")))
        }
        let named = params["providerName"]?.string?.trimmingCharacters(in: .whitespaces) ?? ""
        let providerName = named.isEmpty ? (url.host ?? installedExtension.title) : named
        let redirect = params["redirectURI"]?.string
            ?? redirectURI(in: url)
            ?? params["fallbackRedirectURI"]?.string
            ?? ""
        guard let callbackScheme = URL(string: redirect)?.scheme?.lowercased(), !callbackScheme.isEmpty else {
            return .failure(ThunderstormExtensionOAuthError(message: String(localized: "The sign-in address is not valid.")))
        }
        if callbackScheme == "https" || callbackScheme == "http" {
            ThunderstormExtensionConfiguration.shared.noteNeedsHostedRedirect(installedExtension.id)
            return .failure(ThunderstormExtensionOAuthError(
                message: String(localized: "\(installedExtension.title) signs in to \(providerName) through a web page only Raycast can answer, so it cannot sign in from Allie.")
            ))
        }

        let description = (params["description"]?.string).flatMap { $0.isEmpty ? nil : $0 }
        let accepted = await DroppyNativeAlert.confirm(
            title: String(localized: "Sign in to \(providerName)?"),
            message: (description.map { $0 + "\n\n" } ?? "")
                + String(localized: "\(installedExtension.title) wants to use your \(providerName) account. Your browser opens to sign in, and Allie keeps what it gets in the Keychain."),
            actionButtonTitle: String(localized: "Continue"),
            style: .informational,
            symbol: "person.badge.key"
        )
        guard accepted else {
            return .failure(ThunderstormExtensionOAuthError(message: String(localized: "The sign-in was canceled.")))
        }

        let callback: URL
        do {
            callback = try await runWebAuthentication(url: url, callbackScheme: callbackScheme)
        } catch let error as ThunderstormExtensionOAuthError {
            return .failure(error)
        } catch {
            if let authError = error as? ASWebAuthenticationSessionError, authError.code == .canceledLogin {
                return .failure(ThunderstormExtensionOAuthError(message: String(localized: "The sign-in was canceled.")))
            }
            return .failure(ThunderstormExtensionOAuthError(message: error.localizedDescription))
        }

        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ name: String) -> String? { items.first { $0.name == name }?.value }
        if let refusal = value("error") {
            let reason = value("error_description") ?? refusal
            return .failure(ThunderstormExtensionOAuthError(message: String(localized: "\(providerName) did not allow the sign-in: \(reason)")))
        }
        if let expected = params["state"]?.string, !expected.isEmpty, value("state") != expected {
            return .failure(ThunderstormExtensionOAuthError(message: String(localized: "The sign-in answer did not match the request.")))
        }
        guard let code = value("code"), !code.isEmpty else {
            return .failure(ThunderstormExtensionOAuthError(message: String(localized: "\(providerName) sent no authorization code.")))
        }
        return .success(code)
    }

    /// `redirect_uri` from an authorization address the command built itself.
    private static func redirectURI(in url: URL) -> String? {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?
            .first { $0.name == "redirect_uri" }?.value
    }

    private static func runWebAuthentication(url: URL, callbackScheme: String) async throws -> URL {
        let anchor = ThunderstormOAuthAnchor()
        activeAnchor = anchor
        anchor.window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        defer {
            anchor.window.orderOut(nil)
            activeAnchor = nil
            activeSession = nil
        }
        return try await withOneShotThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: callbackScheme) { callbackURL, error in
                if let callbackURL {
                    continuation.resume(returning: callbackURL)
                } else {
                    continuation.resume(throwing: error ?? ThunderstormExtensionOAuthError(
                        message: String(localized: "The sign-in was canceled.")
                    ))
                }
            }
            session.presentationContextProvider = anchor
            session.prefersEphemeralWebBrowserSession = false
            activeSession = session
            guard session.start() else {
                continuation.resume(throwing: ThunderstormExtensionOAuthError(
                    message: String(localized: "The sign-in window could not open.")
                ))
                return
            }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: timeout * 1_000_000_000)
                guard !continuation.isResumed else { return }
                ThunderstormExtensionOAuth.activeSession?.cancel()
                continuation.resume(throwing: ThunderstormExtensionOAuthError(
                    message: String(localized: "The sign-in took too long and was stopped.")
                ))
            }
        }
    }

    // MARK: - Tokens

    private static func account(_ installedExtension: ThunderstormInstalledExtension, _ providerID: String) -> String {
        installedExtension.id + "|" + providerID
    }

    static func setTokens(
        _ tokens: ThunderstormJSON,
        providerID: String,
        providerName: String?,
        for installedExtension: ThunderstormInstalledExtension
    ) {
        let account = account(installedExtension, providerID)
        delete(account: account)
        guard !tokens.isNull,
              let data = try? JSONSerialization.data(withJSONObject: tokens.foundationValue) else { return }
        var query = baseQuery(account: account)
        query[kSecValueData as String] = data
        query[kSecAttrLabel as String] = (providerName?.isEmpty == false ? providerName : nil) ?? providerID
        query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(query as CFDictionary, nil)
    }

    static func tokens(providerID: String, for installedExtension: ThunderstormInstalledExtension) -> ThunderstormJSON? {
        var query = baseQuery(account: account(installedExtension, providerID))
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data,
              let object = try? JSONSerialization.jsonObject(with: data) else { return nil }
        return ThunderstormJSON(any: object)
    }

    static func removeTokens(providerID: String, for installedExtension: ThunderstormInstalledExtension) {
        delete(account: account(installedExtension, providerID))
    }

    /// The providers an extension is signed in to, for its page.
    static func signIns(for installedExtension: ThunderstormInstalledExtension) -> [ThunderstormExtensionSignIn] {
        let prefix = installedExtension.id + "|"
        return allAccounts()
            .filter { $0.account.hasPrefix(prefix) }
            .map { ThunderstormExtensionSignIn(providerID: String($0.account.dropFirst(prefix.count)), providerName: $0.label) }
            .sorted { $0.providerName.localizedStandardCompare($1.providerName) == .orderedAscending }
    }

    /// Uninstalling an extension signs it out of everything.
    static func removeAll(for installedExtension: ThunderstormInstalledExtension) {
        let prefix = installedExtension.id + "|"
        for entry in allAccounts() where entry.account.hasPrefix(prefix) {
            delete(account: entry.account)
        }
    }

    private static func allAccounts() -> [(account: String, label: String)] {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecReturnAttributes as String: true,
            kSecMatchLimit as String: kSecMatchLimitAll,
        ]
        var items: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &items) == errSecSuccess,
              let list = items as? [[String: Any]] else { return [] }
        return list.compactMap { attributes in
            guard let account = attributes[kSecAttrAccount as String] as? String else { return nil }
            let label = attributes[kSecAttrLabel as String] as? String ?? account
            return (account, label)
        }
    }

    private static func baseQuery(account: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: account,
        ]
    }

    private static func delete(account: String) {
        SecItemDelete(baseQuery(account: account) as CFDictionary)
    }
}

/// The window the system's sign-in window is placed against: transparent,
/// centred on the screen the pointer is on, gone when the sign-in ends.
private final class ThunderstormOAuthAnchor: NSObject, ASWebAuthenticationPresentationContextProviding {
    let window: NSWindow

    @MainActor
    override init() {
        let screen = NSScreen.screens.first { NSMouseInRect(NSEvent.mouseLocation, $0.frame, false) } ?? NSScreen.main
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1280, height: 800)
        let size = NSSize(width: 640, height: 480)
        let frame = NSRect(x: visible.midX - size.width / 2, y: visible.midY - size.height / 2, width: size.width, height: size.height)
        let window = ThunderstormOAuthAnchorWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.isReleasedWhenClosed = false
        window.level = .floating
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        self.window = window
        super.init()
    }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        window
    }
}

private final class ThunderstormOAuthAnchorWindow: NSWindow {
    nonisolated override var canBecomeKey: Bool { true }
}
