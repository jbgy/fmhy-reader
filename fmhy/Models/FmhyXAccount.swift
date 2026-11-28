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

struct FmhyXAccount: Decodable, Sendable {
    var favorites: [FmhyXItem]
    var dislikes: [FmhyXItem]

    private enum CodingKeys: String, CodingKey {
        case favorites, dislikes
    }

    init(favorites: [FmhyXItem] = [], dislikes: [FmhyXItem] = []) {
        self.favorites = favorites
        self.dislikes = dislikes
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // The account carries far more than this app uses; the lists are all it
        // needs, and a missing one is simply empty.
        favorites = (try? container.decode([FmhyXItem].self, forKey: .favorites)) ?? []
        dislikes = (try? container.decode([FmhyXItem].self, forKey: .dislikes)) ?? []
    }
}

/// Only the two lists go up; every other field the server keeps is untouched.
struct FmhyXPatch: Encodable, Sendable {
    var favorites: [FmhyXItem]?
    var dislikes: [FmhyXItem]?

    var isEmpty: Bool {
        (favorites?.isEmpty ?? true) && (dislikes?.isEmpty ?? true)
    }
}

/// What this device already settled with the server, so the next sync only
/// moves what actually changed and removed links stay removed.
struct FmhyXState: Codable, Sendable {
    var favorited: [String: Int] = [:]
    var disliked: [String: Int] = [:]
    var lastSync: Date?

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
