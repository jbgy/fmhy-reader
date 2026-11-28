//
//  FmhyXClient.swift
//  fmhy
//
//  Talks to the FMHY X account API. Only two calls are needed: read the whole
//  account, and send the two lists this app owns.
//

import Foundation

enum FmhyXError: LocalizedError, Equatable {
    case unauthorized
    case rateLimited
    case http(Int)
    case transport

    var errorDescription: String? {
        switch self {
        case .unauthorized:
            "The token was rejected. Copy a fresh one from Account on the FMHY X site."
        case .rateLimited:
            "FMHY X is limiting requests from this network. Try again in a minute."
        case .http(let code):
            "FMHY X answered with HTTP \(code)."
        case .transport:
            "Could not reach FMHY X. Check the connection and try again."
        }
    }
}

struct FmhyXClient: Sendable {
    static let host = URL(string: "https://x.fmhy.bid")!
    /// Used when the main host does not answer.
    static let mirror = URL(string: "https://d.fmhy.bid")!

    var token: String
    var base: URL = FmhyXClient.host

    /// The whole account, without changing anything.
    func pull() async throws -> FmhyXAccount {
        try await send(path: "/api/v1/sync", method: "GET", body: nil, to: base)
    }

    /// Sends a patch and gets the merged account back.
    func push(_ patch: FmhyXPatch) async throws -> FmhyXAccount {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let data = (try? encoder.encode(patch)) ?? Data("{}".utf8)

        do {
            return try await send(path: "/api/v1/sync", method: "POST", body: data, to: base)
        } catch FmhyXError.transport {
            // A blocked host is the usual reason a request never arrives.
            return try await send(path: "/api/v1/sync", method: "POST", body: data, to: Self.mirror)
        }
    }

    private func send(path: String, method: String, body: Data?, to base: URL) async throws -> FmhyXAccount {
        var request = URLRequest(url: base.appendingPathComponent(path))
        request.httpMethod = method
        request.timeoutInterval = 20
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("FMHY-wiki-app", forHTTPHeaderField: "User-Agent")
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }

        guard let (data, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse
        else { throw FmhyXError.transport }

        switch http.statusCode {
        case 200..<300:
            guard let account = try? JSONDecoder().decode(FmhyXAccount.self, from: data) else {
                throw FmhyXError.http(http.statusCode)
            }
            return account
        case 401:
            throw FmhyXError.unauthorized
        case 429:
            throw FmhyXError.rateLimited
        default:
            throw FmhyXError.http(http.statusCode)
        }
    }
}
