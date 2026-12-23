import DroppyKit
//
//  ThunderstormAIHTTP.swift
//  Droppy
//
//  The wire under every cloud provider: one ephemeral URLSession (no cache,
//  no cookies), server-sent events read line by line from the response's
//  bytes as they arrive, and a provider's error turned into a sentence.
//  Cancelling the task that reads a stream cancels the request.
//
//  Keys travel in headers only and are never logged.
//

import Foundation

enum ThunderstormAIHTTP {
    /// No cache, no cookies, nothing kept between requests. A stream may
    /// think quietly for a while before its first byte, so the gap allowed
    /// between bytes is generous; the whole answer may take an hour.
    static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 300
        configuration.timeoutIntervalForResource = 3600
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration)
    }()

    static func url(_ base: String, _ path: String) throws -> URL {
        guard let url = URL(string: base + path), let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else {
            throw ThunderstormAIError(kind: .provider, message: String(localized: "The server address is not valid."))
        }
        return url
    }

    static func request(
        _ url: URL,
        method: String = "POST",
        headers: [String: String] = [:],
        json body: ThunderstormJSON? = nil
    ) -> URLRequest {
        var request = URLRequest(url: url)
        request.httpMethod = method
        for (name, value) in headers {
            request.setValue(value, forHTTPHeaderField: name)
        }
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = body.thunderstormAIData()
        }
        return request
    }

    // MARK: Streams

    /// Each `data:` payload of a server-sent event stream, parsed as JSON,
    /// in order. Ends at the end of the response or at `[DONE]`.
    static func events(_ request: URLRequest, providerName: String) -> AsyncThrowingStream<ThunderstormJSON, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    let (bytes, response) = try await session.bytes(for: request)
                    try await check(response, bytes: bytes, providerName: providerName)
                    for try await line in bytes.lines {
                        try Task.checkCancellation()
                        guard line.hasPrefix("data:") else { continue }
                        var payload = line.dropFirst(5)
                        if payload.first == " " { payload = payload.dropFirst() }
                        if payload == "[DONE]" { break }
                        guard let data = payload.data(using: .utf8),
                              let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else { continue }
                        continuation.yield(ThunderstormJSON(any: object))
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: translate(error))
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    /// A plain JSON answer.
    static func json(_ request: URLRequest, providerName: String) async throws -> ThunderstormJSON {
        do {
            let (data, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                throw failure(status: http.statusCode, body: data, providerName: providerName)
            }
            guard let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
                throw ThunderstormAIError(kind: .provider, message: String(localized: "\(providerName) sent an answer Allie could not read."))
            }
            return ThunderstormJSON(any: object)
        } catch {
            throw translate(error)
        }
    }

    // MARK: Errors

    private static func check(_ response: URLResponse, bytes: URLSession.AsyncBytes, providerName: String) async throws {
        guard let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) else { return }
        var body = Data()
        for try await byte in bytes {
            body.append(byte)
            if body.count >= 65_536 { break }
        }
        throw failure(status: http.statusCode, body: body, providerName: providerName)
    }

    static func failure(status: Int, body: Data, providerName: String) -> ThunderstormAIError {
        let detail = message(in: body)
        let reason: String
        switch status {
        case 401, 403:
            reason = String(localized: "\(providerName) refused the API key.")
        case 404:
            reason = String(localized: "\(providerName) does not know this model.")
        case 429:
            reason = String(localized: "\(providerName) is limiting requests. Try again in a moment.")
        case 500...599:
            reason = String(localized: "\(providerName) had a problem answering.")
        default:
            reason = String(localized: "\(providerName) could not answer.")
        }
        let text = detail.map { reason + " " + $0 } ?? reason
        return ThunderstormAIError(kind: .http(status), message: text)
    }

    /// The provider's own explanation, from the shapes OpenAI, Anthropic,
    /// Google and most compatible servers use.
    private static func message(in body: Data) -> String? {
        if let object = try? JSONSerialization.jsonObject(with: body) {
            let json = ThunderstormJSON(any: object)
            if let message = json["error"]?["message"]?.string ?? json["error"]?.string ?? json["message"]?.string ?? json["detail"]?.string {
                return String(message.prefix(300))
            }
        }
        let text = String(data: body, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !text.isEmpty, !text.hasPrefix("<") else { return nil }
        return String(text.prefix(300))
    }

    static func translate(_ error: Error) -> Error {
        if error is CancellationError || error is ThunderstormAIError { return error }
        if let urlError = error as? URLError {
            if urlError.code == .cancelled { return CancellationError() }
            switch urlError.code {
            case .cannotConnectToHost, .cannotFindHost:
                return ThunderstormAIError(kind: .network, message: String(localized: "The server could not be reached. Is it running?"))
            case .notConnectedToInternet, .networkConnectionLost:
                return ThunderstormAIError(kind: .network, message: String(localized: "You are offline."))
            case .timedOut:
                return ThunderstormAIError(kind: .network, message: String(localized: "The server took too long to answer."))
            default:
                return ThunderstormAIError(kind: .network, message: urlError.localizedDescription)
            }
        }
        return ThunderstormAIError(kind: .provider, message: error.localizedDescription)
    }
}

// MARK: - JSON helpers

extension ThunderstormJSON {
    /// Serialized, for a request body.
    func thunderstormAIData() -> Data? {
        let value = foundationValue
        guard JSONSerialization.isValidJSONObject(value) || !(value is [Any] || value is [String: Any]) else { return nil }
        return try? JSONSerialization.data(withJSONObject: value, options: [.fragmentsAllowed])
    }

    /// Serialized, as text.
    func thunderstormAIString() -> String {
        thunderstormAIData().flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }

    /// Parses JSON text; an object for text that is not JSON.
    static func thunderstormAIParse(_ text: String) -> ThunderstormJSON {
        guard let data = text.data(using: .utf8),
              let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
            return .object([:])
        }
        return ThunderstormJSON(any: object)
    }

    var thunderstormAIInt: Int? { number.flatMap { Int(exactly: $0) } }
}
