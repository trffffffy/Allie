import DroppyKit
//
//  ThunderstormFileSpotlight.swift
//  Droppy
//
//  The system index, as file search asks it: names, contents, tags, kinds
//  and the dates the Mac keeps of what was opened and changed, inside the
//  searched folders only. Every query runs synchronously on a queue of its
//  own, never on the cooperative pool and never on the main thread
//  (`withOffPoolBlockingOperation`), with a deadline, so a slow or wedged
//  index answers nothing rather than holding the launcher.
//

import CoreServices
import Foundation

enum ThunderstormFileSpotlight {
    /// One file the index returned, with what it already knew about it.
    struct Item: Sendable {
        let path: String
        let name: String
        let contentTypeID: String?
        let lastUsed: Date?
        let modified: Date?
        let size: Int64?
    }

    enum Outcome: Sendable {
        case items([Item])
        /// The index would not run the query: Spotlight is off for these
        /// folders, or not answering at all.
        case failed
    }

    /// File search's own queue: a query from the screen never waits behind
    /// root search's, and one wedged query costs only file search.
    private static let searchQueue = DispatchQueue(label: "app.getdroppy.thunderstorm.file-search", qos: .userInitiated)
    /// The recognized-text index's candidate walk, which never competes
    /// with typing.
    private static let backgroundQueue = DispatchQueue(label: "app.getdroppy.thunderstorm.file-search-background", qos: .utility)

    private static let attributeNames = [
        "kMDItemPath",
        "kMDItemFSName",
        "kMDItemContentType",
        "kMDItemLastUsedDate",
        "kMDItemFSContentChangeDate",
        "kMDItemFSSize",
    ]

    /// Runs `query` in `scopes`. Nil when it timed out or was cancelled:
    /// that is "no answer", never "no files".
    static func items(
        matching query: String,
        in scopes: [String],
        limit: Int,
        deadline: TimeInterval = 6,
        inBackground: Bool = false
    ) async -> Outcome? {
        await withOffPoolBlockingOperation(on: inBackground ? backgroundQueue : searchQueue, deadline: deadline) {
            run(query: query, scopes: scopes, limit: limit)
        }
    }

    /// The blocking query. Call only from `items(matching:in:limit:)`.
    private static func run(query queryString: String, scopes: [String], limit: Int) -> Outcome {
        guard !scopes.isEmpty, limit > 0 else { return .items([]) }
        guard let query = MDQueryCreate(kCFAllocatorDefault, queryString as CFString, nil, nil) else {
            return .failed
        }
        MDQuerySetSearchScope(query, scopes as CFArray, 0)
        MDQuerySetMaxCount(query, limit as CFIndex)
        guard MDQueryExecute(query, CFOptionFlags(kMDQuerySynchronous.rawValue)) else {
            return .failed
        }
        defer { MDQueryStop(query) }

        let count = MDQueryGetResultCount(query)
        guard count > 0 else { return .items([]) }
        let names = attributeNames as CFArray
        var seen = Set<String>()
        var items: [Item] = []
        items.reserveCapacity(min(Int(count), limit))
        for index in 0..<count {
            autoreleasepool {
                guard let raw = MDQueryGetResultAtIndex(query, index) else { return }
                let item = unsafeBitCast(raw, to: MDItem.self)
                guard let rawValues = MDItemCopyAttributes(item, names) else { return }
                let values = rawValues as NSDictionary
                guard let path = values["kMDItemPath"] as? String,
                      seen.insert(path).inserted else { return }
                items.append(Item(
                    path: path,
                    name: (values["kMDItemFSName"] as? String) ?? (path as NSString).lastPathComponent,
                    contentTypeID: values["kMDItemContentType"] as? String,
                    lastUsed: values["kMDItemLastUsedDate"] as? Date,
                    modified: values["kMDItemFSContentChangeDate"] as? Date,
                    size: (values["kMDItemFSSize"] as? NSNumber)?.int64Value
                ))
            }
        }
        return .items(items)
    }

    // MARK: - Query text

    /// One word: in the name, or with `contents` in the text the index read
    /// from the file.
    static func wordClause(_ word: String, contents: Bool) -> String {
        let term = escaped(word)
        var clauses = [
            "kMDItemFSName == \"*\(term)*\"cdw",
            "kMDItemDisplayName == \"*\(term)*\"cdw",
        ]
        if contents {
            clauses.append("kMDItemTextContent == \"\(term)*\"cdw")
        }
        return "(" + clauses.joined(separator: " || ") + ")"
    }

    /// Files ending in `.ext`.
    static func extensionClause(_ ext: String) -> String {
        "(kMDItemFSName == \"*.\(escaped(ext))\"c)"
    }

    /// Files carrying any of these tags.
    static func tagClause(_ names: [String]) -> String? {
        let terms = names.map(escaped).filter { !$0.isEmpty }
        guard !terms.isEmpty else { return nil }
        return "(" + terms.map { "kMDItemUserTags == \"\($0)\"cd" }.joined(separator: " || ") + ")"
    }

    /// Files whose kind conforms to any of `typeIdentifiers`.
    static func typeTreeClause(_ typeIdentifiers: [String]) -> String {
        "(" + typeIdentifiers.map { "kMDItemContentTypeTree == \"\($0)\"" }.joined(separator: " || ") + ")"
    }

    /// Apps are the launcher's own rows, never file results.
    static let notAnApplication = "(kMDItemContentType != \"com.apple.application-bundle\")"

    /// Opened in the last 30 days.
    static let openedRecentlyClause = "(kMDItemLastUsedDate >= $time.today(-30))"

    /// Changed in the last 3 days; files only, since a folder's date moves
    /// with every file put in it.
    static let changedRecentlyClause = "(kMDItemFSContentChangeDate >= $time.today(-3) && kMDItemContentType != \"public.folder\")"

    static func escaped(_ term: String) -> String {
        term
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "*", with: "")
    }

    static func all(_ clauses: [String]) -> String {
        clauses.joined(separator: " && ")
    }
}
