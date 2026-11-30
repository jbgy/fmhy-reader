//
//  CollectionSyncTests.swift
//  fmhyTests
//
//  A collection merges as one document, so the danger is resurrection: an older
//  copy coming back from a device that had not heard about a rename or a
//  delete. These pin the timestamp rules.
//

import XCTest
@testable import fmhy

final class CollectionSyncTests: XCTestCase {

    private func wire(
        _ id: String = "c1",
        name: String = "Privacy setup",
        updated: Int,
        deleted: Bool = false,
        urls: [String] = []
    ) -> FmhyXCollection {
        FmhyXCollection(
            id: id,
            name: name,
            items: urls.map { FmhyXItem(u: $0, t: "T", p: nil, d: nil, h: nil, at: updated) },
            share: nil,
            updated: updated,
            deleted: deleted ? true : nil
        )
    }

    private func local(
        _ id: String = "c1",
        name: String = "Privacy setup",
        updated: Int,
        deleted: Bool = false
    ) -> FmhyXCollectionsMerge.Local {
        FmhyXCollectionsMerge.Local(
            id: id,
            name: name,
            items: [],
            share: nil,
            updated: updated,
            deleted: deleted
        )
    }

    func testOnlyChangedCollectionsGoUp() {
        var state = FmhyXState()
        state.collections = ["c1": 500, "c2": 900]

        let patch = FmhyXCollectionsMerge.push(
            local: [local("c1", updated: 500), local("c2", updated: 1000)],
            state: state
        )

        XCTAssertEqual(patch.map(\.id), ["c2"])
    }

    func testALocalDeleteIsSentAsATombstone() {
        let patch = FmhyXCollectionsMerge.push(
            local: [local(updated: 2000, deleted: true)],
            state: FmhyXState()
        )

        XCTAssertEqual(patch.first?.deleted, true)
        XCTAssertEqual(patch.first?.items.isEmpty, true)
    }

    func testANewerRemoteDocumentIsAdopted() {
        var state = FmhyXState()
        let adopted = FmhyXCollectionsMerge.apply(
            remote: [wire(updated: 2000, urls: ["https://a.example/"])],
            local: [local(updated: 1000)],
            state: &state
        )

        XCTAssertEqual(adopted.map(\.id), ["c1"])
        XCTAssertEqual(state.collections?["c1"], 2000)
    }

    func testAnOlderRemoteDocumentIsIgnored() {
        var state = FmhyXState()
        let adopted = FmhyXCollectionsMerge.apply(
            remote: [wire(name: "Old name", updated: 1000)],
            local: [local(name: "New name", updated: 2000)],
            state: &state
        )

        XCTAssertTrue(adopted.isEmpty)
        // The agreement still records the newest timestamp it has seen.
        XCTAssertEqual(state.collections?["c1"], 1000)
    }

    func testANewerRemoteTombstoneWins() {
        var state = FmhyXState()
        let adopted = FmhyXCollectionsMerge.apply(
            remote: [wire(updated: 3000, deleted: true)],
            local: [local(updated: 2000)],
            state: &state
        )

        XCTAssertEqual(adopted.first?.deleted, true)
    }

    func testAnAccountWithoutCollectionsStillDecodes() throws {
        let json = #"{"favorites":[],"dislikes":[]}"#
        let account = try JSONDecoder().decode(FmhyXAccount.self, from: Data(json.utf8))
        XCTAssertTrue(account.collections.isEmpty)
    }

    func testTheWireShapeRoundTripsACollection() throws {
        let original = wire(updated: 1_800_000_000_000, urls: ["https://a.example/"])
        let data = try JSONEncoder().encode(original)
        let decoded = try JSONDecoder().decode(FmhyXCollection.self, from: data)
        XCTAssertEqual(decoded, original)
        XCTAssertNil(decoded.deleted)
    }
}
