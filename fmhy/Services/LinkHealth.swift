//
//  LinkHealth.swift
//  fmhy
//
//  FMHY links rot: sites go down, move domain, or start answering 404. The
//  wiki's own list is checked upstream, but the links a reader saved are not,
//  so a weekly sweep says which ones stopped working instead of letting them
//  fail silently on the day they are needed.
//

import Foundation
import Observation

struct LinkHealthResult: Codable, Hashable, Sendable {
    enum State: String, Codable, Sendable {
        case ok
        case dead
        case moved
    }

    var state: State
    var code: Int?
    /// Where the link lands now, when it redirects to another host.
    var target: String?
    var checkedAt: Date
}

/// Pure rules, so the interesting cases are testable without the network.
enum LinkHealthRules {
    static func classify(statusCode: Int?, redirect: URL?, original: URL) -> LinkHealthResult.State {
        guard let statusCode else { return .dead }

        if (300..<400).contains(statusCode) {
            guard let redirect else { return .dead }
            // A redirect to the same host is usually http→https or /home.
            let before = original.host?.lowercased() ?? ""
            let after = redirect.host?.lowercased() ?? ""
            return before == after ? .ok : .moved
        }

        // 403 and 429 mean the site answered and refused the robot, which says
        // nothing about whether a person can open it.
        if statusCode == 404 || statusCode == 410 || statusCode == 451 || statusCode >= 500 {
            return .dead
        }
        return .ok
    }
}

enum LinkProbe {
    /// Checked first: a device without a connection would otherwise mark every
    /// saved link dead in one sweep.
    private static let canary = URL(string: "https://github.com/robots.txt")!

    static func isOnline() async -> Bool {
        var request = URLRequest(url: canary)
        request.httpMethod = "HEAD"
        request.timeoutInterval = 8
        request.setValue("FMHY-wiki-app", forHTTPHeaderField: "User-Agent")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 8
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        guard let (_, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse
        else { return false }
        return http.statusCode < 500
    }

    static func check(_ url: URL) async -> LinkHealthResult {
        let catcher = RedirectCatcher()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 12
        configuration.timeoutIntervalForResource = 20
        let session = URLSession(configuration: configuration, delegate: catcher, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        var request = URLRequest(url: url)
        // HEAD keeps the check cheap; a site that refuses it still answers with
        // a status code, which is all the rules need.
        request.httpMethod = "HEAD"
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("Mozilla/5.0 (FMHY Reader)", forHTTPHeaderField: "User-Agent")

        var code: Int?
        if let (_, response) = try? await session.data(for: request) {
            code = (response as? HTTPURLResponse)?.statusCode
        }

        return LinkHealthResult(
            state: LinkHealthRules.classify(statusCode: code, redirect: catcher.target, original: url),
            code: code,
            target: catcher.target?.absoluteString,
            checkedAt: .now
        )
    }

    /// Stops the redirect so the destination is visible instead of followed.
    private final class RedirectCatcher: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        var target: URL?

        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping (URLRequest?) -> Void
        ) {
            target = request.url
            completionHandler(nil)
        }
    }
}

@MainActor
@Observable
final class LinkHealthStore {
    static let shared = LinkHealthStore()

    static let enabledKey = "linkHealth.enabled"
    private static let resultsKey = "linkHealth.results"
    private static let lastSweepKey = "linkHealth.lastSweep"
    /// A week is long enough for a sweep to be cheap and short enough that a
    /// site that died is noticed before the reader needs it.
    private static let sweepInterval: TimeInterval = 7 * 24 * 60 * 60
    /// One sweep never hammers more than this, so a 500-bookmark shelf still
    /// finishes and the rest waits for the next week.
    private static let sweepLimit = 300
    private static let concurrency = 8

    private(set) var results: [String: LinkHealthResult] = [:]
    private(set) var lastSweep: Date?
    private(set) var isChecking = false
    private(set) var checkedCount = 0

    init() {
        load()
    }

    var isEnabled: Bool {
        UserDefaults.standard.bool(forKey: Self.enabledKey)
    }

    func setEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: Self.enabledKey)
        if !enabled {
            results = [:]
            lastSweep = nil
            save()
        }
    }

    func result(for url: String) -> LinkHealthResult? {
        results[url]
    }

    /// A replaced link is a new URL, so the old verdict must not follow it.
    func forget(_ url: String) {
        guard results.removeValue(forKey: url) != nil else { return }
        save()
    }

    var deadCount: Int {
        results.values.filter { $0.state == .dead }.count
    }

    var summaryLine: String {
        if isChecking { return "Checking \(checkedCount) links…" }
        guard let lastSweep else { return "Not checked yet" }
        let when = lastSweep.formatted(.relative(presentation: .named))
        let dead = deadCount
        return dead == 0 ? "Checked \(when)" : "Checked \(when) · \(dead) not responding"
    }

    func checkIfDue(urls: [String]) async {
        guard isEnabled, !urls.isEmpty, !isChecking else { return }
        if let lastSweep, Date().timeIntervalSince(lastSweep) < Self.sweepInterval { return }
        await check(urls: urls)
    }

    func check(urls: [String]) async {
        guard !isChecking else { return }
        let wanted = Array(Set(urls).filter { !$0.isEmpty }).sorted().prefix(Self.sweepLimit)
        guard !wanted.isEmpty else { return }

        isChecking = true
        checkedCount = 0
        defer {
            isChecking = false
            lastSweep = .now
            save()
        }

        guard await LinkProbe.isOnline() else { return }

        let ordered = Array(wanted)
        for start in stride(from: 0, to: ordered.count, by: Self.concurrency) {
            let slice = ordered[start..<min(start + Self.concurrency, ordered.count)]
            await withTaskGroup(of: (String, LinkHealthResult).self) { group in
                for raw in slice {
                    guard let url = URL(string: raw) else { continue }
                    group.addTask { (raw, await LinkProbe.check(url)) }
                }
                for await (raw, result) in group {
                    results[raw] = result
                    checkedCount += 1
                }
            }
        }
    }

    private func load() {
        let defaults = UserDefaults.standard
        lastSweep = defaults.object(forKey: Self.lastSweepKey) as? Date
        guard let data = defaults.data(forKey: Self.resultsKey),
              let stored = try? JSONDecoder().decode([String: LinkHealthResult].self, from: data)
        else { return }
        results = stored
    }

    private func save() {
        let defaults = UserDefaults.standard
        defaults.set(lastSweep, forKey: Self.lastSweepKey)
        guard let data = try? JSONEncoder().encode(results) else { return }
        defaults.set(data, forKey: Self.resultsKey)
    }
}
