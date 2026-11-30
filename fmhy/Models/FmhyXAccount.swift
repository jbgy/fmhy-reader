//
//  FmhyXAccount.swift
//  fmhy
//
//  The slice of FMHY X this app speaks: favorites and the "Not for me" list.
//  Collections, activity, votes and the private feed stay on the web app.
//

import Foundation

/// One saved link in the wire shape the server uses (`u`, `t`, `p`, …).
struct FmhyXItem: Codable, Hashable, Sendable {
    var u: String
    var t: String?
    var p: String?
    var d: String?
    var h: String?
    /// Unix milliseconds. When the same URL appears twice, the newest wins.
    var at: Int
}

/// A named list of links, as the account stores it. The whole collection moves
/// as one document: the server keeps the newest `updated`, so two devices
/// editing different collections never fight over the same one.
struct FmhyXCollection: Codable, Hashable, Sendable {
    var id: String
    var name: String
    var items: [FmhyXItem]
    var share: String?
    /// Unix milliseconds.
    var updated: Int
    var deleted: Bool?
}

struct FmhyXAccount: Decodable, Sendable {
    var favorites: [FmhyXItem]
    var dislikes: [FmhyXItem]
    var collections: [FmhyXCollection]

    private enum CodingKeys: String, CodingKey {
        case favorites, dislikes, collections
    }

    init(
        favorites: [FmhyXItem] = [],
        dislikes: [FmhyXItem] = [],
        collections: [FmhyXCollection] = []
    ) {
        self.favorites = favorites
        self.dislikes = dislikes
        self.collections = collections
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // The account carries far more than this app uses; the lists are all it
        // needs, and a missing one is simply empty.
        favorites = (try? container.decode([FmhyXItem].self, forKey: .favorites)) ?? []
        dislikes = (try? container.decode([FmhyXItem].self, forKey: .dislikes)) ?? []
        // An older server (or the mirror) may not send these at all.
        collections = (try? container.decode([FmhyXCollection].self, forKey: .collections)) ?? []
    }
}

/// Only the two lists go up; every other field the server keeps is untouched.
struct FmhyXPatch: Encodable, Sendable {
    var favorites: [FmhyXItem]?
    var dislikes: [FmhyXItem]?
    var collections: [FmhyXCollection]?

    var isEmpty: Bool {
        (favorites?.isEmpty ?? true)
            && (dislikes?.isEmpty ?? true)
            && (collections?.isEmpty ?? true)
    }
}

/// What this device already settled with the server, so the next sync only
/// moves what actually changed and removed links stay removed.
struct FmhyXState: Codable, Sendable {
    var favorited: [String: Int] = [:]
    var disliked: [String: Int] = [:]
    /// Collection id → the `updated` this device last agreed on.
    var collections: [String: Int]?
    var lastSync: Date?
    /// When the next automatic attempt is allowed after a failure. Kept in the
    /// stored state so relaunching the app does not skip the wait.
    var nextAttempt: Date?
    /// Consecutive failures, which set that wait.
    var failures: Int?

    static let defaultsKey = "fmhyx.syncState"

    static func load(from defaults: UserDefaults = .standard) -> FmhyXState {
        guard let data = defaults.data(forKey: defaultsKey),
              let state = try? JSONDecoder().decode(FmhyXState.self, from: data)
        else { return FmhyXState() }
        return state
    }

    func save(to defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: Self.defaultsKey)
    }

    static func clear(from defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: defaultsKey)
    }
}

/// How long to wait after a failure. Automatic syncing must not turn a rejected
/// token or an unreachable host into a request on every launch and every
/// return to the app.
enum FmhyXRetry {
    /// Being rate limited is the server asking for quiet, so it always waits.
    static let rateLimitedFloor: TimeInterval = 15 * 60

    static func delay(afterFailures failures: Int, rateLimited: Bool) -> TimeInterval {
        let steps: [TimeInterval] = [2 * 60, 5 * 60, 15 * 60, 60 * 60]
        let index = min(max(failures, 1), steps.count) - 1
        let delay = steps[index]
        return rateLimited ? max(delay, rateLimitedFloor) : delay
    }
}

/// Collections merge per document rather than per link: each one carries an
/// `updated` timestamp and the newest whole document wins, which is the rule
/// the site itself uses. A deleted collection stays as a tombstone so a device
/// that had not heard yet cannot put it back.
enum FmhyXCollectionsMerge {
    struct Local: Sendable {
        var id: String
        var name: String
        var items: [FmhyXItem]
        var share: String?
        var updated: Int
        var deleted: Bool
    }

    /// Collections that changed here since the last agreement.
    static func push(local: [Local], state: FmhyXState) -> [FmhyXCollection] {
        local
            .filter { $0.updated > (state.collections?[$0.id] ?? 0) }
            .map {
                FmhyXCollection(
                    id: $0.id,
                    name: $0.name,
                    items: $0.items,
                    share: $0.share,
                    updated: $0.updated,
                    deleted: $0.deleted ? true : nil
                )
            }
    }

    /// The remote documents this device should adopt, newest first.
    static func apply(
        remote: [FmhyXCollection],
        local: [Local],
        state: inout FmhyXState
    ) -> [FmhyXCollection] {
        var newest: [String: FmhyXCollection] = [:]
        for item in remote {
            if let known = newest[item.id], known.updated > item.updated { continue }
            newest[item.id] = item
        }

        let localUpdated = Dictionary(local.map { ($0.id, $0.updated) }, uniquingKeysWith: max)
        let adopted = newest.values
            .filter { $0.updated > (localUpdated[$0.id] ?? 0) }
            .sorted { $0.updated < $1.updated }

        var agreed = state.collections ?? [:]
        for item in newest.values {
            agreed[item.id] = max(agreed[item.id] ?? 0, item.updated)
        }
        state.collections = agreed
        return adopted
    }
}

/// The merge, with no SwiftData and no network, so it can be pinned by tests.
enum FmhyXMerge {
    /// A bookmark as the merge sees it.
    struct Local: Sendable {
        var url: String
        var title: String
        var summary: String
        var pageSlug: String
        /// Unix milliseconds.
        var createdAt: Int
    }

    /// What this device has that the account does not: bookmarks it has never
    /// sent, and links it has deleted since they were sent.
    static func push(local: [Local], state: FmhyXState, now: Date) -> FmhyXPatch {
        let nowMilliseconds = Int(now.timeIntervalSince1970 * 1000)
        let urls = Set(local.map(\.url))

        let favorites = local
            .filter { state.favorited[$0.url] == nil && state.disliked[$0.url] == nil }
            .map {
                FmhyXItem(
                    u: $0.url,
                    t: $0.title,
                    p: $0.pageSlug,
                    d: $0.summary,
                    h: nil,
                    at: $0.createdAt
                )
            }

        let dislikes = state.favorited.keys
            .filter { !urls.contains($0) }
            .map { url in
                // Removing here means adding it to "Not for me" there: the server
                // takes the newest timestamp per URL, so a fresh dislike crosses
                // devices the same way a favorite does.
                FmhyXItem(u: url, t: nil, p: nil, d: nil, h: nil, at: nowMilliseconds)
            }

        return FmhyXPatch(
            favorites: favorites.isEmpty ? nil : favorites,
            dislikes: dislikes.isEmpty ? nil : dislikes
        )
    }

    /// What the server's answer means for this device's list.
    static func apply(
        account: FmhyXAccount,
        localURLs: Set<String>,
        state: inout FmhyXState,
        now: Date = .now
    ) -> (add: [FmhyXItem], remove: [String]) {
        let add = account.favorites.filter { favorite in
            guard !localURLs.contains(favorite.u) else { return false }
            return favorite.at >= (state.disliked[favorite.u] ?? 0)
        }

        let remove = account.dislikes.compactMap { dislike -> String? in
            guard localURLs.contains(dislike.u) else { return nil }
            return dislike.at > (state.favorited[dislike.u] ?? 0) ? dislike.u : nil
        }

        state.favorited = Dictionary(account.favorites.map { ($0.u, $0.at) }, uniquingKeysWith: max)
        state.disliked = Dictionary(account.dislikes.map { ($0.u, $0.at) }, uniquingKeysWith: max)
        state.lastSync = now

        return (add, remove)
    }
}
