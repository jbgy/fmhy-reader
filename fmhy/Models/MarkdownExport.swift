//
//  MarkdownExport.swift
//  fmhy
//
//  FMHY users paste lists into Discord and Reddit all day. Copying a section
//  as the markdown the wiki itself uses keeps the headings and the one-line
//  descriptions instead of handing over a column of bare URLs.
//

import Foundation

enum MarkdownExport {
    /// `- [Title](url) - summary`, the shape every FMHY page uses.
    static func entry(_ entry: WikiEntry) -> String {
        var line = "- [\(escape(entry.title))](\(entry.url.absoluteString))"
        let summary = entry.summary.trimmingCharacters(in: .whitespacesAndNewlines)
        if !summary.isEmpty {
            line += " - \(summary)"
        }
        return line
    }

    static func group(_ group: WikiGroup) -> String {
        var lines: [String] = []
        if !group.title.isEmpty {
            lines.append("\(String(repeating: "#", count: min(max(group.level, 2), 4))) \(group.title)")
            lines.append("")
        }
        lines.append(contentsOf: group.notes.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) })
        if !group.notes.isEmpty, !group.entries.isEmpty {
            lines.append("")
        }
        lines.append(contentsOf: group.entries.map(entry))
        return lines.joined(separator: "\n")
    }

    static func category(_ category: WikiCategory) -> String {
        var lines: [String] = ["## \(category.title)", ""]
        lines.append(contentsOf: category.notes.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) })
        if !category.notes.isEmpty {
            lines.append("")
        }
        for group in category.groups where group.hasContent {
            lines.append(MarkdownExport.group(group))
            lines.append("")
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func page(_ page: WikiPage, title: String? = nil) -> String {
        var lines: [String] = ["# \(title ?? page.title)", ""]
        for category in page.categories {
            lines.append(MarkdownExport.category(category))
            lines.append("")
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines) + "\n"
    }

    /// Square brackets in a title would end the link text early.
    private static func escape(_ title: String) -> String {
        title
            .replacingOccurrences(of: "[", with: "\\[")
            .replacingOccurrences(of: "]", with: "\\]")
    }
}
