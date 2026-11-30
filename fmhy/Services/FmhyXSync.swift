//
//  FmhyXSync.swift
//  fmhy
//
//  Keeps the bookmark list and an FMHY X account in step. The token is a
//  password for the account, so it lives in the keychain, and the merge rules
//  themselves sit in `FmhyXMerge` where tests can reach them.
//

import Foundation
import Observation
import Security
import SwiftData

enum FmhyXTokenStore {
    private static let service = "fmhy-reader.fmhyx"
    private static let account = "token"

    private static var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    static func load() -> String? {
        var request = query
        request[kSecReturnData as String] = true
        request[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: CFTypeRef?
        guard SecItemCopyMatching(request as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              let token = String(data: data, encoding: .utf8),
              !token.isEmpty
        else { return nil }
        return token
    }

    static func save(_ token: String) {
        let data = Data(token.utf8)
        let status = SecItemUpdate(
            query as CFDictionary,
            [kSecValueData as String: data] as CFDictionary
        )
        guard status == errSecItemNotFound else { return }

        var insert = query
        insert[kSecValueData as String] = data
        insert[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(insert as CFDictionary, nil)
    }

    static func clear() {
        SecItemDelete(query as CFDictionary)
    }
}

@MainActor
@Observable
final class FmhyXSync {
    static let shared = FmhyXSync()

    private(set) var token: String?
    private(set) var lastSync: Date?
    private(set) var isSyncing = false
    /// What the last sync did, in a line small enough for a settings row.
    private(set) var message: String?
    private(set) var failure: String?

    private var state: FmhyXState
    /// Coming back to the app should not hit the network every time.
    private static let minimumInterval: TimeInterval = 10 * 60
    /// An app left open re-checks the gate this often. Checking is free; only
    /// the gate decides whether a request goes out.
    static let foregroundTick: TimeInterval = 5 * 60

    init() {
        state = FmhyXState.load()
        lastSync = state.lastSync
        token = FmhyXTokenStore.load()
    }

    var isConnected: Bool { token != nil }

    var lastSyncLine: String? {
        guard let lastSync else { return nil }
        return lastSync.formatted(date: .abbreviated, time: .shortened)
    }

    /// Checks the token before trusting it, then pulls the account in.
    @discardableResult
    func connect(_ rawToken: String, context: ModelContext, pageTitle: (String) -> String) async -> Bool {
        let trimmed = rawToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isSyncing else { return false }

        isSyncing = true
        failure = nil
        message = nil
        defer { isSyncing = false }

        do {
            _ = try await FmhyXClient(token: trimmed).pull()
        } catch {
            failure = error.localizedDescription
            return false
        }

        FmhyXTokenStore.save(trimmed)
        token = trimmed
        // A fresh token may be a different account: forget what the last one
        // agreed on so the merge starts from this device's list.
        FmhyXState.clear()
        state = FmhyXState()
        lastSync = nil

        await sync(context: context, pageTitle: pageTitle)
        return true
    }

    /// Drops the token and the merge state; the bookmarks themselves stay.
    func disconnect() {
        FmhyXTokenStore.clear()
        FmhyXState.clear()
        state = FmhyXState()
        token = nil
        lastSync = nil
        message = nil
        failure = nil
    }

    func syncIfStale(context: ModelContext, pageTitle: (String) -> String) async {
        guard isConnected, !isSyncing else { return }
        if let lastSync, Date().timeIntervalSince(lastSync) < Self.minimumInterval { return }
        // A failure waits before the next automatic attempt, so a rejected
        // token is not retried on every launch and every return to the app.
        if let nextAttempt = state.nextAttempt, nextAttempt > .now { return }
        await sync(context: context, pageTitle: pageTitle)
    }

    func sync(context: ModelContext, pageTitle: (String) -> String) async {
        guard let token, !isSyncing else { return }

        isSyncing = true
        failure = nil
        message = nil
        defer { isSyncing = false }

        let bookmarks = (try? context.fetch(FetchDescriptor<Bookmark>())) ?? []
        let local = bookmarks.map {
            FmhyXMerge.Local(
                url: $0.urlString,
                title: $0.title,
                summary: $0.summary,
                pageSlug: $0.pageSlug,
                createdAt: Int($0.createdAt.timeIntervalSince1970 * 1000)
            )
        }

        let collections = (try? context.fetch(FetchDescriptor<WikiCollection>())) ?? []
        let collectionLocals = collections.map(\.mergeForm)
        var patch = FmhyXMerge.push(local: local, state: state, now: .now)
        let changedCollections = FmhyXCollectionsMerge.push(local: collectionLocals, state: state)
        patch.collections = changedCollections.isEmpty ? nil : changedCollections
        let client = FmhyXClient(token: token)

        do {
            let account = patch.isEmpty ? try await client.pull() : try await client.push(patch)

            var next = state
            let change = FmhyXMerge.apply(
                account: account,
                localURLs: Set(local.map(\.url)),
                state: &next
            )

            for item in change.add where !item.u.isEmpty {
                let host = URL(string: item.u)?.host ?? item.u
                let title = item.t?.isEmpty == false ? item.t! : host
                context.insert(
                    Bookmark(
                        urlString: item.u,
                        title: title,
                        summary: item.d ?? "",
                        pageSlug: item.p ?? "",
                        pageTitle: pageTitle(item.p ?? ""),
                        categoryTitle: "",
                        groupTitle: "",
                        createdAt: Date(timeIntervalSince1970: Double(item.at) / 1000)
                    )
                )
            }

            for url in change.remove {
                guard let bookmark = bookmarks.first(where: { $0.urlString == url }) else { continue }
                context.delete(bookmark)
            }

            let adopted = FmhyXCollectionsMerge.apply(
                remote: account.collections,
                local: collectionLocals,
                state: &next
            )
            for remote in adopted {
                if let existing = collections.first(where: { $0.id == remote.id }) {
                    if remote.deleted == true {
                        context.delete(existing)
                    } else {
                        existing.name = remote.name
                        existing.items = remote.items.map(CollectionItem.init)
                        existing.share = remote.share
                        existing.updated = remote.updated
                    }
                } else if remote.deleted != true {
                    context.insert(
                        WikiCollection(
                            id: remote.id,
                            name: remote.name,
                            items: remote.items.map(CollectionItem.init),
                            updated: remote.updated,
                            share: remote.share
                        )
                    )
                }
            }

            if !change.add.isEmpty || !change.remove.isEmpty || !adopted.isEmpty {
                try? context.save()
                BookmarkBackup.snapshot(in: context)
            }

            // A clean round clears whatever wait an earlier failure set.
            next.failures = nil
            next.nextAttempt = nil
            state = next
            state.save()
            lastSync = next.lastSync
            message = Self.report(
                added: change.add.count,
                removed: change.remove.count,
                sent: patch.favorites?.count ?? 0,
                collections: changedCollections.count
            )
        } catch {
            failure = error.localizedDescription
            noteFailure(rateLimited: (error as? FmhyXError) == .rateLimited)
        }
    }

    /// Remembers the failure and how long automatic syncing should stay quiet.
    private func noteFailure(rateLimited: Bool) {
        let failures = (state.failures ?? 0) + 1
        state.failures = failures
        state.nextAttempt = Date().addingTimeInterval(
            FmhyXRetry.delay(afterFailures: failures, rateLimited: rateLimited)
        )
        state.save()
    }

    private static func report(added: Int, removed: Int, sent: Int, collections: Int) -> String {
        var parts: [String] = []
        if added > 0 { parts.append("\(added) added") }
        if removed > 0 { parts.append("\(removed) removed") }
        if collections > 0 { parts.append("\(collections) collection\(collections == 1 ? "" : "s") sent") }
        if parts.isEmpty { return sent > 0 ? "Sent \(sent)" : "Up to date" }
        return "Synced · " + parts.joined(separator: ", ")
    }
}
