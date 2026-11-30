//
//  AppUpdateTests.swift
//  fmhyTests
//
//  The update row is the only thing telling a sideloaded copy that a new build
//  exists, so the comparison against the feed is pinned here.
//

import XCTest
@testable import fmhy

final class AppUpdateTests: XCTestCase {

    private func feed(_ apps: [[String: String]]) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["apps": apps])
    }

    func testVersionsCompareNumberByNumber() throws {
        XCTAssertGreaterThan(try XCTUnwrap(AppVersion("2.0.1")), try XCTUnwrap(AppVersion("2.0")))
        XCTAssertGreaterThan(try XCTUnwrap(AppVersion("2.10")), try XCTUnwrap(AppVersion("2.9")))
        XCTAssertEqual(try XCTUnwrap(AppVersion("2.0.0")), try XCTUnwrap(AppVersion("2")))
        XCTAssertNil(AppVersion("2.0 beta"))
    }

    func testPatchReleaseIsNewerThanTheRunningCopy() throws {
        let data = try feed([
            [
                "version": "2.0.1",
                "buildVersion": "10",
                "localizedDescription": "Import picker",
                "downloadURL": "https://example.com/FMHY.ipa",
            ],
        ])
        let latest = try XCTUnwrap(AppReleaseFeed.latest(in: data))

        XCTAssertEqual(latest.versionLine, "2.0.1 (10)")
        XCTAssertTrue(AppReleaseFeed.isNewer(latest, than: "2.0"))
    }

    func testPublishedReleaseIsNotOfferedAgain() throws {
        let data = try feed([["version": "2.0", "buildVersion": "9"]])
        let latest = try XCTUnwrap(AppReleaseFeed.latest(in: data))

        XCTAssertFalse(AppReleaseFeed.isNewer(latest, than: "2.0"))
        XCTAssertFalse(AppReleaseFeed.isNewer(latest, than: "2.0.1"))
    }

    /// A copy built from the repository says 2.1.0 (15) while the feed says
    /// 2.1.0 (20100). The build numbers belong to different schemes, so the
    /// higher one must not be read as a newer release.
    func testTagDerivedBuildNumberIsNotAnUpdateForALocalBuild() throws {
        let data = try feed([["version": "2.1.0", "buildVersion": "20100"]])
        let latest = try XCTUnwrap(AppReleaseFeed.latest(in: data))

        XCTAssertFalse(AppReleaseFeed.isNewer(latest, than: "2.1.0"))
    }

    func testNewestRowWinsWhateverTheFeedOrder() throws {
        let data = try feed([
            ["version": "2.0", "buildVersion": "9"],
            ["version": "2.0.1", "buildVersion": "10"],
            ["version": "1.7", "buildVersion": "8"],
        ])
        let latest = try XCTUnwrap(AppReleaseFeed.latest(in: data))

        XCTAssertEqual(latest.versionLine, "2.0.1 (10)")
    }

    func testLocalBuildAheadOfTheFeedIsNotDowngraded() throws {
        let data = try feed([["version": "2.0.1", "buildVersion": "10"]])
        let latest = try XCTUnwrap(AppReleaseFeed.latest(in: data))

        XCTAssertFalse(AppReleaseFeed.isNewer(latest, than: "2.1"))
        XCTAssertFalse(AppReleaseFeed.isNewer(latest, than: "3.0.0"))
    }
}
