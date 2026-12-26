import Foundation
import MusicKit

/// Lightweight native replacement for MusanovaKit's TTML request and parser types
/// so Allie builds cleanly offline with zero extra SwiftPM network dependencies.
struct MusicPrivilegedDataRequest {
    let url: URL
    let developerToken: String

    func response() async throws -> MusicDataResponse {
        var urlRequest = URLRequest(url: url)
        urlRequest.setValue("Bearer \(developerToken)", forHTTPHeaderField: "Authorization")
        urlRequest.setValue("https://music.apple.com", forHTTPHeaderField: "Origin")
        urlRequest.setValue("https://music.apple.com/", forHTTPHeaderField: "Referer")
        let musicRequest = MusicDataRequest(urlRequest: urlRequest)
        return try await musicRequest.response()
    }
}

struct MusicLyricsResponse: Decodable {
    struct Datum: Decodable {
        struct Attributes: Decodable {
            let ttml: String?
            let ttmlLocalizations: String?
        }
        let attributes: Attributes?
    }

    let data: [Datum]?

    var rawTTML: String? {
        guard let attrs = data?.first?.attributes else { return nil }
        if let localized = attrs.ttmlLocalizations, localized.contains("<tt") { return localized }
        if let plain = attrs.ttml, plain.contains("<tt") { return plain }
        return nil
    }
}

struct ParsedTTMLSegment {
    let text: String
    let startTime: Double
    let endTime: Double
}

struct ParsedTTMLLine {
    let text: String
    let segments: [ParsedTTMLSegment]
}

struct ParsedTTMLSection {
    let lines: [ParsedTTMLLine]
}

/// Minimal TTML XML parser supporting line-timed (`<p begin end>`) and
/// word-timed (`<span begin end>`) Apple Music lyrics.
final class LyricsParser: NSObject, XMLParserDelegate {
    private var lines: [ParsedTTMLLine] = []
    private var inParagraph = false
    private var paragraphStart: Double = 0
    private var paragraphEnd: Double = 0
    private var paragraphText = ""
    private var currentSegments: [ParsedTTMLSegment] = []

    private var inSpan = false
    private var spanStart: Double = 0
    private var spanEnd: Double = 0
    private var spanText = ""
    private var spanDepth = 0

    func parse(_ ttml: String) -> [ParsedTTMLSection] {
        lines = []
        inParagraph = false
        inSpan = false
        spanDepth = 0
        guard let data = ttml.data(using: .utf8) else { return [] }
        let parser = XMLParser(data: data)
        parser.delegate = self
        parser.shouldProcessNamespaces = false
        parser.parse()
        return lines.isEmpty ? [] : [ParsedTTMLSection(lines: lines)]
    }

    func parser(_ parser: XMLParser,
                didStartElement elementName: String,
                namespaceURI: String?,
                qualifiedName qName: String?,
                attributes attributeDict: [String: String] = [:]) {
        let name = elementName.lowercased()
        if name == "p" {
            inParagraph = true
            paragraphStart = Self.parseTime(attributeDict["begin"]) ?? 0
            paragraphEnd = Self.parseTime(attributeDict["end"]) ?? paragraphStart
            paragraphText = ""
            currentSegments = []
        } else if name == "span", inParagraph {
            spanDepth += 1
            if spanDepth == 1,
               let begin = Self.parseTime(attributeDict["begin"]),
               let end = Self.parseTime(attributeDict["end"]) {
                inSpan = true
                spanStart = begin
                spanEnd = end
                spanText = ""
            }
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inSpan {
            spanText += string
        }
        if inParagraph {
            paragraphText += string
        }
    }

    func parser(_ parser: XMLParser,
                didEndElement elementName: String,
                namespaceURI: String?,
                qualifiedName qName: String?) {
        let name = elementName.lowercased()
        if name == "span", inParagraph {
            if spanDepth == 1, inSpan {
                let trimmed = spanText.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    currentSegments.append(ParsedTTMLSegment(text: trimmed,
                                                             startTime: spanStart,
                                                             endTime: spanEnd))
                }
                inSpan = false
                spanText = ""
            }
            spanDepth = max(0, spanDepth - 1)
        } else if name == "p", inParagraph {
            let fullText = paragraphText
                .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !fullText.isEmpty {
                let segments: [ParsedTTMLSegment]
                if !currentSegments.isEmpty {
                    segments = currentSegments
                } else {
                    segments = [ParsedTTMLSegment(text: fullText,
                                                  startTime: paragraphStart,
                                                  endTime: max(paragraphEnd, paragraphStart))]
                }
                lines.append(ParsedTTMLLine(text: fullText, segments: segments))
            }
            inParagraph = false
            paragraphText = ""
            currentSegments = []
        }
    }

    private static func parseTime(_ raw: String?) -> Double? {
        guard let raw = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        if raw.hasSuffix("s") {
            return Double(raw.dropLast())
        }
        let parts = raw.split(separator: ":").compactMap { Double($0) }
        switch parts.count {
        case 1: return parts[0]
        case 2: return parts[0] * 60 + parts[1]
        case 3: return parts[0] * 3600 + parts[1] * 60 + parts[2]
        default: return nil
        }
    }
}
