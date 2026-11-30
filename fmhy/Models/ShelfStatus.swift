//
//  ShelfStatus.swift
//  fmhy
//
//  A bookmark used to be binary: saved or not. What people actually track is
//  whether they got around to trying the thing, so a saved link can carry one
//  of these instead.
//

import SwiftUI

enum ShelfStatus: String, CaseIterable, Identifiable, Sendable {
    case want
    case using
    case passed

    var id: String { rawValue }

    var title: String {
        switch self {
        case .want: "Want to try"
        case .using: "Using"
        case .passed: "Passed"
        }
    }

    var symbol: String {
        switch self {
        case .want: "bookmark"
        case .using: "checkmark.circle.fill"
        case .passed: "xmark.circle"
        }
    }

    var tint: Color {
        switch self {
        case .want: .accentColor
        case .using: .green
        case .passed: .secondary
        }
    }

    /// Stored as a string so an older bookmark store keeps decoding and an
    /// unknown value from a newer build reads as "no status" rather than
    /// breaking the list.
    static func parse(_ raw: String?) -> ShelfStatus? {
        guard let raw else { return nil }
        return ShelfStatus(rawValue: raw)
    }
}
