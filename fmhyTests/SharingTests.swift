//
//  SharingTests.swift
//  fmhyTests
//
//  Markdown copy, the FMHY report link and the link-health rules are small and
//  easy to get subtly wrong, so the output is pinned here.
//

import XCTest
@testable import fmhy

final class SharingTests: XCTestCase {

    private func entry(_ title: String, _ url: String, summary: String = "") -> WikiEntry {
        WikiEntry(title: title, url: URL(string: url)!, summary: summary)
    }

    // MARK: - Markdown

    func testEntryBecomesAWikiStyleBullet() {
        let line = MarkdownExport.entry(
            entry("uBlock Origin", "https://ublockorigin.com/", summary: "Ad blocker")
        )
        XCTAssertEqual(line, "- [uBlock Origin](https://ublockorigin.com/) - Ad blocker")
    }

    func testBracketsInATitleCannotEndTheLinkText() {
        let line = MarkdownExport.entry(entry("Foo [beta]", "https://foo.example/"))
        XCTAssertEqual(line, "- [Foo \\[beta\\]](https://foo.example/)")
    }

    func testSectionKeepsItsHeadingsAndBullets() {
        let group = WikiGroup(
            id: "g",
            title: "Browsers",
            level: 3,
            notes: ["Pick one."],
            entries: [
                entry("Firefox", "https://firefox.com", summary: "Open source"),
                entry("DuckDuckGo", "https://duckduckgo.com"),
            ]
        )
        let category = WikiCategory(
            id: "c",
            title: "Browsers",
            remote: nil,
            notes: [],
            groups: [group]
        )
        let page = WikiPage(slug: "internet-tools", title: "Internet Tools", categories: [category])

        let markdown = MarkdownExport.page(page)

        XCTAssertTrue(markdown.hasPrefix("# Internet Tools"))
        XCTAssertTrue(markdown.contains("## Browsers"))
        XCTAssertTrue(markdown.contains("### Browsers"))
        XCTAssertTrue(markdown.contains("- [Firefox](https://firefox.com) - Open source"))
        XCTAssertTrue(markdown.contains("- [DuckDuckGo](https://duckduckgo.com)"))
    }

    // MARK: - Report

    func testReportPrefillsTheWikiIssueForm() throws {
        let report = try XCTUnwrap(
            FmhyReport.url(
                title: "Dead Tool",
                url: URL(string: "https://dead.example/")!,
                pageTitle: "Developer Tools",
                groupTitle: "API Tools"
            )
        )
        let components = try XCTUnwrap(URLComponents(url: report, resolvingAgainstBaseURL: false))
        let items = Dictionary(
            uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value ?? "") }
        )

        XCTAssertEqual(components.host, "github.com")
        XCTAssertEqual(components.path, "/fmhy/edit/issues/new")
        XCTAssertEqual(items["template"], "wiki.yml")
        XCTAssertEqual(items["title"], "[Bad site] Dead Tool")
        let context = try XCTUnwrap(items["context"])
        XCTAssertTrue(context.contains("https://dead.example/"))
        XCTAssertTrue(context.contains("Developer Tools › API Tools"))
    }

    // MARK: - Link health

    private let original = URL(string: "https://old.example/page")!

    func testAnAnsweringSiteIsFine() {
        XCTAssertEqual(LinkHealthRules.classify(statusCode: 200, redirect: nil, original: original), .ok)
        // A site refusing a robot says nothing about whether a person can open it.
        XCTAssertEqual(LinkHealthRules.classify(statusCode: 403, redirect: nil, original: original), .ok)
    }

    func testMissingAndFailingSitesAreDead() {
        XCTAssertEqual(LinkHealthRules.classify(statusCode: 404, redirect: nil, original: original), .dead)
        XCTAssertEqual(LinkHealthRules.classify(statusCode: 410, redirect: nil, original: original), .dead)
        XCTAssertEqual(LinkHealthRules.classify(statusCode: 503, redirect: nil, original: original), .dead)
        XCTAssertEqual(LinkHealthRules.classify(statusCode: nil, redirect: nil, original: original), .dead)
    }

    func testARedirectToAnotherHostCountsAsMoved() {
        let target = URL(string: "https://new.example/page")!
        XCTAssertEqual(
            LinkHealthRules.classify(statusCode: 301, redirect: target, original: original),
            .moved
        )
    }

    func testARedirectOnTheSameHostIsJustAHop() {
        let target = URL(string: "https://old.example/home")!
        XCTAssertEqual(
            LinkHealthRules.classify(statusCode: 301, redirect: target, original: original),
            .ok
        )
        XCTAssertEqual(LinkHealthRules.classify(statusCode: 302, redirect: nil, original: original), .dead)
    }
}
