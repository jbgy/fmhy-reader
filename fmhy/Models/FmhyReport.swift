//
//  FmhyReport.swift
//  fmhy
//
//  FMHY takes reports through the "Create Issue" form in github.com/fmhy/edit.
//  The form is a YAML issue form, and GitHub prefills its text fields from the
//  query string, so the report can arrive with the link and where it lives
//  already filled in. Its Type dropdown cannot be prefilled, so the reporter
//  still picks "Bad sites" — the alert says so.
//

import Foundation

enum FmhyReport {
    static let issuesURL = URL(string: "https://github.com/fmhy/edit/issues/new")!

    /// Opens the wiki's own issue form with the report in it.
    static func url(
        title: String,
        url: URL,
        pageTitle: String,
        groupTitle: String,
        reason: String? = nil
    ) -> URL? {
        var context = "**\(title)**\n\(url.absoluteString)\n"
        let location = [pageTitle, groupTitle]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: " › ")
        if !location.isEmpty {
            context += "\nSection: \(location)\n"
        }
        if let reason, !reason.isEmpty {
            context += "\n\(reason)\n"
        }
        context += "\nReported from FMHY Reader."

        var components = URLComponents(url: issuesURL, resolvingAgainstBaseURL: false)
        components?.queryItems = [
            URLQueryItem(name: "template", value: "wiki.yml"),
            URLQueryItem(name: "title", value: "[Bad site] \(title)"),
            URLQueryItem(name: "context", value: context),
        ]
        return components?.url
    }
}
