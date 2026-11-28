//
//  FmhyXSyncTests.swift
//  fmhyTests
//
//  Sync bugs are quiet: a wrong rule eats bookmarks or resurrects deleted ones
//  on the next device. The merge is pinned here against the shapes the account
//  API returns.
//

import XCTest
@testable import fmhy

final class FmhyXSyncTests: XCTestCase {

    private func item(_ url: String, at milliseconds: Int) -> FmhyXItem {
        FmhyXItem(u: url, t: "Title", p: "video", d: "Summary", h: nil, at: milliseconds)
    }

    func testUnsentBookmarksGoUpAsFavorites() {
        let local = [
            FmhyXMerge.Local(
                url: "https://a.example/",
                title: "A",
                summary: "Summary",
                pageSlug: "video",
                createdAt: 1_732_270_001_000
            ),
        ]

        let patch = FmhyXMerge.push(local: local, state: FmhyXState(), now: .now)

        XCTAssertEqual(patch.favorites?.map(\.u), ["https://a.example/"])
        XCTAssertEqual(patch.favorites?.first?.at, 1_732_270_001_000)
        XCTAssertNil(patch.dislikes)
    }

    func testAlreadySyncedBookmarksAreNotResent() {
        var state = FmhyXState()
        state.favorited = ["https://a.example/": 1_732_270_001_000]
        let local = [
            FmhyXMerge.Local(
                url: "https://a.example/",
                title: "A",
                summary: "",
                pageSlug: "video",
                createdAt: 1_732_270_001_000
            ),
        ]

        let patch = FmhyXMerge.push(local: local, state: state, now: .now)

        XCTAssertTrue(patch.isEmpty)
    }

    func testRemovingABookmarkHereSendsItToNotForMe() {
        var state = FmhyXState()
        state.favorited = ["https://a.example/": 1_000]

        let patch = FmhyXMerge.push(local: [], state: state, now: Date(timeIntervalSince1970: 10))

        XCTAssertNil(patch.favorites)
        XCTAssertEqual(patch.dislikes?.map(\.u), ["https://a.example/"])
        XCTAssertEqual(patch.dislikes?.first?.at, 10_000)
        XCTAssertGreaterThan(
            try! XCTUnwrap(patch.dislikes?.first?.at),
            try! XCTUnwrap(state.favorited["https://a.example/"])
        )
    }

    func testFavoritesFromAnotherDeviceAreAdded() {
        var state = FmhyXState()
        let account = FmhyXAccount(favorites: [item("https://b.example/", at: 5)])

        let change = FmhyXMerge.apply(account: account, localURLs: [], state: &state)

        XCTAssertEqual(change.add.map(\.u), ["https://b.example/"])
        XCTAssertTrue(change.remove.isEmpty)
        XCTAssertEqual(state.favorited["https://b.example/"], 5)
        XCTAssertNotNil(state.lastSync)
    }

    func testALinkRemovedElsewhereLeavesTheList() {
        var state = FmhyXState()
        state.favorited = ["https://a.example/": 100]

        let account = FmhyXAccount(
            dislikes: [item("https://a.example/", at: 200)]
        )
        let change = FmhyXMerge.apply(
            account: account,
            localURLs: ["https://a.example/"],
            state: &state
        )

        XCTAssertEqual(change.remove, ["https://a.example/"])
        XCTAssertTrue(change.add.isEmpty)
        XCTAssertEqual(state.disliked["https://a.example/"], 200)
    }

    func testAnOlderDislikeDoesNotRemoveANewerFavorite() {
        var state = FmhyXState()
        state.favorited = ["https://a.example/": 300]

        let account = FmhyXAccount(dislikes: [item("https://a.example/", at: 200)])
        let change = FmhyXMerge.apply(
            account: account,
            localURLs: ["https://a.example/"],
            state: &state
        )

        XCTAssertTrue(change.remove.isEmpty)
    }

    func testFailuresWaitLongerInsteadOfRetryingEveryLaunch() {
        XCTAssertEqual(FmhyXRetry.delay(afterFailures: 1, rateLimited: false), 2 * 60)
        XCTAssertEqual(FmhyXRetry.delay(afterFailures: 2, rateLimited: false), 5 * 60)
        XCTAssertEqual(FmhyXRetry.delay(afterFailures: 3, rateLimited: false), 15 * 60)
        XCTAssertEqual(FmhyXRetry.delay(afterFailures: 50, rateLimited: false), 60 * 60)
    }

    func testARateLimitedAccountWaitsAtLeastFifteenMinutes() {
        XCTAssertEqual(FmhyXRetry.delay(afterFailures: 1, rateLimited: true), 15 * 60)
        XCTAssertEqual(FmhyXRetry.delay(afterFailures: 9, rateLimited: true), 60 * 60)
    }

    func testAStoredStateFromBeforeTheBackoffStillLoads() throws {
        let json = #"{"favorited":{"https://a.example/":100},"disliked":{}}"#

        let state = try JSONDecoder().decode(FmhyXState.self, from: Data(json.utf8))

        XCTAssertEqual(state.favorited["https://a.example/"], 100)
        XCTAssertNil(state.lastSync)
        XCTAssertNil(state.nextAttempt)
        XCTAssertNil(state.failures)
    }

    func testAnAccountWithMoreThanTheAppUsesStillDecodes() throws {
        let json = """
        {
          "created_at": 1732270000,
          "feed_url": "https://x.fmhy.bid/rss/token.xml",
          "favorites": [
            { "u": "https://ublockorigin.com/", "t": "uBlock Origin", "p": "privacy",
              "d": "Adblocker", "h": "adblocking", "at": 1732270001000 }
          ],
          "dislikes": [],
          "collections": [
            { "id": "550e8400", "name": "Privacy setup", "items": [], "share": "abc", "updated": 1732270005000 }
          ],
          "activity": { "signals": {}, "searches": [], "pages": {}, "history": [] }
        }
        """

        let account = try JSONDecoder().decode(FmhyXAccount.self, from: Data(json.utf8))

        XCTAssertEqual(account.favorites.map(\.u), ["https://ublockorigin.com/"])
        XCTAssertEqual(account.favorites.first?.p, "privacy")
        XCTAssertTrue(account.dislikes.isEmpty)
    }
}
