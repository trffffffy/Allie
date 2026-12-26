import DroppyKit
import Foundation

struct ThunderstormUsageRecord: Codable, Equatable {
    var launches: Int
    var lastOpenedAt: Date
    /// Launches per four hours of the day, from midnight: what the empty
    /// launcher suggests at this time of day (`suggestionScores`). Nil in
    /// records written before it was kept.
    var hourBuckets: [Int]? = nil
}

@MainActor
final class ThunderstormUsageStore {
    static let shared = ThunderstormUsageStore()
    private static let maximumRecordCount = 1200
    private static let staleRecordCutoff: TimeInterval = 60 * 60 * 24 * 180

    /// How long it takes the launch component of a boost to lose half its
    /// weight. See `boost(for:now:isMissing:)` for why it decays at all.
    nonisolated static let launchBoostHalfLife: TimeInterval = 60 * 60 * 24 * 14
    nonisolated private static let launchBoostWeight: Double = 16

    /// Ceiling on the decayed launch component, worth 30 launches at full
    /// weight. Combined with the largest recency tier (120) this bounds any
    /// single boost at `maximumBoost` = 600.
    ///
    /// `launches` is uncapped and records live for 180 days, so a destination
    /// opened daily for months accumulated a four-figure launch component. That
    /// was harmless only for as long as the boost never reached file scoring —
    /// it didn't, because every file-side lookup used the wrong key. Now that it
    /// does reach it, an unbounded boost would let a weak "title contains"
    /// match outrank a strong "title prefix" one, which is relevance being
    /// swamped by habit rather than biased by it. See `maximumBoost`.
    ///
    /// Ordering above 30 effective launches is deliberately surrendered: past
    /// that point "which of these do I open more" is noise, and the recency tier
    /// is the better tiebreaker anyway.
    nonisolated static let launchBoostCeiling: Double = 480

    /// The largest boost any record can contribute.
    ///
    /// This has to stay below the smallest gap between two adjacent relevance
    /// tiers in either scorer, so a boost can reorder results *within* a tier
    /// but never lift one across a tier boundary. The tightest gap is in
    /// `ThunderstormSearchService.matchScore`, between a title-contains match
    /// (520) and a word-prefix match (1380): 860. `ThunderstormPathIndex` is
    /// scaled roughly twice as coarse (900 vs 2500), so it is not the binding
    /// constraint. 600 < 860 holds with room to spare, and is mutation-proven in
    /// `scripts/tests/ThunderstormUsageKeyAgreementTests.swift`.
    nonisolated static let maximumBoost: Double = 600

    /// Floor on how often the store re-checks whether its boosted paths still
    /// exist. The sweep is cheap but it is filesystem work, and the launcher
    /// warms on every open.
    private static let missingPathSweepInterval: TimeInterval = 60

    private let defaults = UserDefaults.standard
    private var records: [String: ThunderstormUsageRecord] = [:] {
        didSet { cachedFileBoosts = nil }
    }

    /// What was opened after typing what: normalized query -> result id ->
    /// how often and when. See `queryPickBoosts(for:)`.
    private var queryPicks: [String: [String: ThunderstormQueryPick]] = [:]
    private static let maximumQueryPickQueries = 400
    private static let maximumPicksPerQuery = 6
    private static let maximumQueryPickLength = 64
    /// One pick is worth this much for the query it was made on; two reach
    /// the ceiling. Deliberately above `maximumBoost`: the usage boost may
    /// only reorder within a relevance tier because it is general habit, but
    /// a pick is the user saying which answer THIS query means, which is the
    /// one case a launcher should cross tiers for (Spotlight's top hit and
    /// Raycast both learn it). It still never manufactures a match: it is
    /// only added to results their source already returned for the query.
    nonisolated static let queryPickWeight: Double = 900
    nonisolated static let queryPickCeiling: Double = 1800
    /// Half the weight after a month without the pick being made again.
    nonisolated static let queryPickHalfLife: TimeInterval = 60 * 60 * 24 * 30

    /// Last `fileBoosts()` projection, with the instant it was taken.
    ///
    /// The projection walks all 1200 records, parses a filesystem path out of
    /// each identifier and builds a fresh dictionary. That ran on the main
    /// actor on EVERY keystroke of a search and on every folder navigation, for
    /// a result that only moves when a record changes or enough time passes for
    /// the recency curve to matter. `records` and `missingIdentifiers` drop it
    /// on write; the window below covers the decay, and it is far shorter than
    /// any interval over which that curve can reorder two rows.
    private var cachedFileBoosts: ThunderstormPathBoosts?
    private var cachedFileBoostsAt: Date = .distantPast
    private static let fileBoostsCacheWindow: TimeInterval = 2

    /// Identifiers whose backing file or folder was gone the last time the
    /// off-main sweep looked. Cached precisely so scoring never stats: `boost`
    /// runs for every candidate of every wave of every keystroke.
    private var missingIdentifiers: Set<String> = [] {
        didSet { cachedFileBoosts = nil }
    }
    private var lastMissingPathSweepAt: Date = .distantPast
    private var isSweepingMissingPaths = false

    private init() {
        load()
    }

    /// Runs in the frame the user presses Return, right in front of the dismiss
    /// animation, so it does not prune here: `load()` already prunes at first
    /// access, which is the only point staleness can have accumulated, and a
    /// single selection cannot cross the 1200 cap between launches.
    func recordSelection(for identifier: String, query: String? = nil) {
        let current = records[identifier] ?? ThunderstormUsageRecord(launches: 0, lastOpenedAt: .distantPast)
        let now = Date()
        var buckets = current.hourBuckets ?? Array(repeating: 0, count: Self.hourBucketCount)
        if buckets.count != Self.hourBucketCount { buckets = Array(repeating: 0, count: Self.hourBucketCount) }
        buckets[Self.hourBucket(for: now)] += 1
        records[identifier] = ThunderstormUsageRecord(
            launches: current.launches + 1,
            lastOpenedAt: now,
            hourBuckets: buckets
        )
        persist()
        if let query {
            recordQueryPick(identifier: identifier, query: query)
        }
    }

    /// Remembers that `query` was answered with `identifier`.
    private func recordQueryPick(identifier: String, query: String) {
        let normalizedQuery = String(ThunderstormStringUtilities.normalized(query).prefix(Self.maximumQueryPickLength))
        guard !normalizedQuery.isEmpty else { return }
        let now = Date()
        var picks = queryPicks[normalizedQuery] ?? [:]
        let current = picks[identifier]
        picks[identifier] = ThunderstormQueryPick(count: (current?.count ?? 0) + 1, lastPickedAt: now)
        if picks.count > Self.maximumPicksPerQuery {
            let kept = picks.sorted { $0.value.lastPickedAt > $1.value.lastPickedAt }.prefix(Self.maximumPicksPerQuery)
            picks = Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
        }
        queryPicks[normalizedQuery] = picks
        if queryPicks.count > Self.maximumQueryPickQueries {
            let kept = queryPicks
                .sorted { lhs, rhs in
                    (lhs.value.values.map(\.lastPickedAt).max() ?? .distantPast)
                        > (rhs.value.values.map(\.lastPickedAt).max() ?? .distantPast)
                }
                .prefix(Self.maximumQueryPickQueries)
            queryPicks = Dictionary(uniqueKeysWithValues: kept.map { ($0.key, $0.value) })
        }
        persistQueryPicks()
    }

    /// Learned boosts for the results opened after this query, or after a
    /// longer query it leads to ("e" on the way to "ed", where Edge was
    /// opened), keyed by result id. The exact query counts in full, a longer
    /// one at three quarters, and a pick loses half its weight per month.
    func queryPickBoosts(for normalizedQuery: String, now: Date = Date()) -> [String: Double] {
        guard !normalizedQuery.isEmpty, !queryPicks.isEmpty else { return [:] }
        var boosts: [String: Double] = [:]
        for (learnedQuery, picks) in queryPicks where learnedQuery.hasPrefix(normalizedQuery) {
            let weight = learnedQuery == normalizedQuery ? 1.0 : 0.75
            for (identifier, pick) in picks {
                let age = max(0, now.timeIntervalSince(pick.lastPickedAt))
                let decay = pow(0.5, age / Self.queryPickHalfLife)
                let value = min(Self.queryPickCeiling, Double(pick.count) * Self.queryPickWeight) * decay * weight
                boosts[identifier] = max(boosts[identifier] ?? 0, value)
            }
        }
        return boosts
    }

    // MARK: - Forgetting

    /// Whether anything was learned for these identifiers: launches, or a
    /// query they were picked for.
    func hasLearned(for identifiers: [String]) -> Bool {
        let wanted = Set(identifiers)
        if identifiers.contains(where: { records[$0] != nil }) { return true }
        for picks in queryPicks.values where picks.keys.contains(where: { Self.matches($0, wanted) }) {
            return true
        }
        return false
    }

    var hasLearnedAnything: Bool {
        !records.isEmpty || !queryPicks.isEmpty
    }

    /// Forgets what was learned for these identifiers (⌘K "Reset Ranking"),
    /// including the rows a query made of them ("command:quicklink:…|text").
    func forget(identifiers: [String]) {
        let wanted = Set(identifiers)
        guard !wanted.isEmpty else { return }
        let before = records.count
        records = records.filter { !Self.matches($0.key, wanted) }
        var picksChanged = false
        for (query, picks) in queryPicks {
            let kept = picks.filter { !Self.matches($0.key, wanted) }
            guard kept.count != picks.count else { continue }
            queryPicks[query] = kept.isEmpty ? nil : kept
            picksChanged = true
        }
        if records.count != before { persist() }
        if picksChanged { persistQueryPicks() }
    }

    /// Forgets everything the launcher learned (Settings, "Reset learned
    /// ranking").
    func forgetAll() {
        records = [:]
        queryPicks = [:]
        persist()
        persistQueryPicks()
    }

    // MARK: - Backup

    /// Everything the launcher learned, as stored, for a backup
    /// (`ThunderstormLibraryBackup`).
    func learnedRankingForBackup() -> (records: [String: ThunderstormUsageRecord], picks: [String: [String: ThunderstormQueryPick]]) {
        (records, queryPicks)
    }

    /// A backup's learned ranking in place of this Mac's: it is replaced on
    /// import, never merged. Pruned as a load is.
    func replaceLearnedRanking(
        records newRecords: [String: ThunderstormUsageRecord],
        picks newPicks: [String: [String: ThunderstormQueryPick]]
    ) {
        records = newRecords
        queryPicks = newPicks
        pruneIfNeeded()
        lastMissingPathSweepAt = .distantPast
        persist()
        persistQueryPicks()
    }

    nonisolated private static func matches(_ identifier: String, _ wanted: Set<String>) -> Bool {
        if wanted.contains(identifier) { return true }
        guard let bar = identifier.firstIndex(of: "|") else { return false }
        return wanted.contains(String(identifier[..<bar]))
    }

    // MARK: - Suggestions

    nonisolated static let hourBucketCount = 6

    nonisolated static func hourBucket(for date: Date) -> Int {
        let hour = Calendar.current.component(.hour, from: date)
        return min(max(hour / (24 / hourBucketCount), 0), hourBucketCount - 1)
    }

    /// Every learned identifier worth suggesting now, best first: what is
    /// opened often and lately, weighted towards what is opened at this time
    /// of day. Destinations whose file is gone score nothing.
    func suggestionScores(now: Date = Date()) -> [(identifier: String, score: Double)] {
        let bucket = Self.hourBucket(for: now)
        var scored: [(identifier: String, score: Double)] = []
        for (identifier, record) in records {
            let base = Self.boost(for: record, now: now, isMissing: missingIdentifiers.contains(identifier))
            guard base > 0 else { continue }
            var affinity = 1.0 / Double(Self.hourBucketCount)
            if let buckets = record.hourBuckets, buckets.count == Self.hourBucketCount {
                let total = buckets.reduce(0, +)
                if total > 0 {
                    let here = Double(buckets[bucket])
                    let neighbours = Double(buckets[(bucket + Self.hourBucketCount - 1) % Self.hourBucketCount]
                        + buckets[(bucket + 1) % Self.hourBucketCount])
                    affinity = (here + 0.5 * neighbours) / Double(total)
                }
            }
            scored.append((identifier, base * (0.4 + affinity)))
        }
        return scored.sorted { $0.score > $1.score }
    }

    private func persistQueryPicks() {
        guard let data = try? JSONEncoder().encode(queryPicks) else { return }
        defaults.set(data, forKey: AppPreferenceKey.thunderstormQueryPicks)
    }

    /// Every non-zero boost that belongs to a file, folder or app bundle,
    /// projected onto its standardized filesystem path.
    ///
    /// The bulk scorers (app index, path index, folder-browse rows) only ever
    /// hold a path, so this is the one place that maps the store's identifier
    /// keys back onto paths. It deliberately does not vend the raw
    /// identifier-keyed dictionary: handing `[String: Double]` to a scorer that
    /// indexes it by `entry.path` is exactly how the boost came to miss on every
    /// file result, and `ThunderstormPathBoosts` makes that a compile error.
    ///
    /// Non-file records (commands, settings rows, integrations, utilities, web
    /// destinations) are absent by construction — they have no path to score
    /// against and are looked up individually through `boost(for:)`.
    func fileBoosts() -> ThunderstormPathBoosts {
        let now = Date()
        if let cachedFileBoosts,
           now.timeIntervalSince(cachedFileBoostsAt) < Self.fileBoostsCacheWindow {
            return cachedFileBoosts
        }
        let boosts = Self.fileBoosts(
            from: records,
            now: now,
            missingIdentifiers: missingIdentifiers
        )
        cachedFileBoosts = boosts
        cachedFileBoostsAt = now
        return boosts
    }

    /// The projection itself, pure so an oracle can drive it end to end into the
    /// real ranker rather than reconstructing it and drifting.
    nonisolated static func fileBoosts(
        from records: [String: ThunderstormUsageRecord],
        now: Date,
        missingIdentifiers: Set<String>
    ) -> ThunderstormPathBoosts {
        var result: [String: Double] = [:]
        result.reserveCapacity(records.count)
        for (identifier, record) in records {
            guard let path = filesystemPath(forIdentifier: identifier) else { continue }
            let value = boost(
                for: record,
                now: now,
                isMissing: missingIdentifiers.contains(identifier)
            )
            if value > 0 {
                result[path] = value
            }
        }
        return ThunderstormPathBoosts(pathValues: result)
    }

    func boost(for identifier: String) -> Double {
        guard let record = records[identifier] else { return 0 }

        return Self.boost(
            for: record,
            now: Date(),
            isMissing: missingIdentifiers.contains(identifier)
        )
    }

    /// The launch component used to be a flat, permanent `launches * 16`. It
    /// never decayed and nothing ever checked the destination still made sense,
    /// so nine opens of a folder in June kept that folder pinned above
    /// everything in August, long after the files worth opening it for were
    /// deleted. The recency component was the only part that aged out.
    ///
    /// The launch component now halves every `launchBoostHalfLife` (14 days).
    /// Anything opened within the last week keeps more than 70% of its earned
    /// weight, so genuinely frequent destinations are untouched, while a boost
    /// earned a month ago is quartered. The line that matters: nine opens a
    /// month ago used to score 144 and beat a single open from five minutes ago
    /// at 136; decayed, the same record scores 36 and loses to it, which is the
    /// ordering a launcher should have.
    ///
    /// A destination whose path is gone contributes nothing at all, and the
    /// launch component is bounded by `launchBoostCeiling` so the total can
    /// never exceed `maximumBoost`.
    ///
    /// Emptiness is deliberately not part of this. An empty folder is still a
    /// perfectly good place to open or drop something into, and demoting
    /// folders for being empty would bury real destinations for no reason.
    nonisolated static func boost(
        for record: ThunderstormUsageRecord,
        now: Date,
        isMissing: Bool
    ) -> Double {
        guard !isMissing else { return 0 }

        let age = now.timeIntervalSince(record.lastOpenedAt)
        let recencyBoost: Double
        switch age {
        case ..<3600:
            recencyBoost = 120
        case ..<86_400:
            recencyBoost = 72
        case ..<604_800:
            recencyBoost = 36
        default:
            recencyBoost = 0
        }

        let launchBoost = min(
            launchBoostCeiling,
            Double(record.launches) * launchBoostWeight * launchDecay(age: age)
        )
        return launchBoost + recencyBoost
    }

    /// Exponential decay on the launch component. Clamped at 1 for a
    /// non-positive age so a clock that moved backwards cannot inflate a boost.
    nonisolated static func launchDecay(age: TimeInterval) -> Double {
        guard age > 0 else { return 1 }
        return pow(0.5, age / launchBoostHalfLife)
    }

    // MARK: - Missing destinations

    /// Re-checks off the main thread whether the boosted paths still exist and
    /// caches the answer for `boost(for:)`.
    ///
    /// Called from the launcher's warm-up, never from scoring: a `stat` per
    /// candidate per keystroke is exactly what this cache exists to avoid.
    func refreshMissingPathsIfNeeded() {
        guard !isSweepingMissingPaths else { return }

        let now = Date()
        guard now.timeIntervalSince(lastMissingPathSweepAt) >= Self.missingPathSweepInterval else {
            return
        }
        lastMissingPathSweepAt = now

        let fileBackedIdentifiers = records.keys.filter { identifier in
            Self.filesystemPath(forIdentifier: identifier) != nil
        }
        guard !fileBackedIdentifiers.isEmpty else {
            missingIdentifiers = []
            return
        }

        isSweepingMissingPaths = true
        Task.detached(priority: .utility) {
            let missing = Self.missingFileIdentifiers(among: fileBackedIdentifiers)
            await MainActor.run {
                Self.shared.adoptMissingIdentifiers(missing)
            }
        }
    }

    private func adoptMissingIdentifiers(_ missing: Set<String>) {
        isSweepingMissingPaths = false
        missingIdentifiers = missing
    }

    nonisolated static func missingFileIdentifiers(among identifiers: [String]) -> Set<String> {
        let fileManager = FileManager.default
        var missing: Set<String> = []

        for identifier in identifiers {
            guard let path = filesystemPath(forIdentifier: identifier) else { continue }
            if !fileManager.fileExists(atPath: path) {
                missing.insert(identifier)
            }
        }

        return missing
    }

    /// Only file-backed identifiers can go missing. Commands, settings rows,
    /// extensions and utilities all carry their own `scheme:` prefix, and a
    /// `url:` identifier holds a web address just as often as a path, so the
    /// leading slash is what separates the two.
    nonisolated static func filesystemPath(forIdentifier identifier: String) -> String? {
        let prefix = "url:"
        guard identifier.hasPrefix(prefix) else { return nil }

        let path = String(identifier.dropFirst(prefix.count))
        guard path.hasPrefix("/") else { return nil }
        return path
    }

    private func load() {
        if let data = defaults.data(forKey: AppPreferenceKey.thunderstormQueryPicks),
           let decoded = try? JSONDecoder().decode([String: [String: ThunderstormQueryPick]].self, from: data) {
            queryPicks = decoded
        }
        guard let data = defaults.data(forKey: AppPreferenceKey.thunderstormUsageRecords),
              let decoded = try? JSONDecoder().decode([String: ThunderstormUsageRecord].self, from: data) else {
            records = [:]
            return
        }
        records = decoded
        let originalRecords = decoded
        pruneIfNeeded()
        if records != originalRecords {
            persist()
        }
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(records) else { return }
        defaults.set(data, forKey: AppPreferenceKey.thunderstormUsageRecords)
    }

    /// Records whose path no longer exists are deliberately not deleted here.
    /// A path can be missing because an external volume is unmounted, a network
    /// share is offline, or a cloud provider has not put a placeholder back yet,
    /// and throwing the history away would lose real usage the moment the
    /// destination returns. Their boost is already zero, they can never be
    /// re-selected while they are gone, so they age out on the same 180-day
    /// cutoff as everything else, under the same 1200-record cap. Ghosts are
    /// bounded, and this stays reversible.
    private func pruneIfNeeded() {
        let cutoffDate = Date().addingTimeInterval(-Self.staleRecordCutoff)

        records = records.filter { _, record in
            record.lastOpenedAt >= cutoffDate
        }

        guard records.count > Self.maximumRecordCount else { return }

        let keptRecords = records
            .sorted { lhs, rhs in
                if lhs.value.lastOpenedAt != rhs.value.lastOpenedAt {
                    return lhs.value.lastOpenedAt > rhs.value.lastOpenedAt
                }
                return lhs.value.launches > rhs.value.launches
            }
            .map { ($0.key, $0.value) }
            .prefix(Self.maximumRecordCount)

        records = Dictionary(uniqueKeysWithValues: keptRecords)
    }
}

/// One query's answer: how often it was opened after that query, and when last.
struct ThunderstormQueryPick: Codable, Equatable {
    let count: Int
    let lastPickedAt: Date
}
