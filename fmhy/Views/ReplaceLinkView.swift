//
//  ReplaceLinkView.swift
//  fmhy
//
//  When a saved link stops answering, the useful next question is "what else
//  does this job". The wiki already groups things that do the same job, so the
//  rows in the same category and group are the honest candidates.
//

import SwiftUI
import SwiftData

struct ReplaceLinkView: View {
    let bookmark: Bookmark

    @Environment(\.modelContext) private var modelContext
    @Environment(WikiStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Query private var saved: [Bookmark]

    @State private var alternatives: [WikiEntry] = []
    @State private var isLoading = true

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("Link") {
                        Text(bookmark.title)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    if let host = bookmark.url?.host {
                        LabeledContent("Host") {
                            Text(host)
                                .foregroundStyle(.orange)
                        }
                    }
                } footer: {
                    Text("Nothing is removed from FMHY; this only swaps the link in your own list.")
                }

                Section("Same job in FMHY") {
                    if isLoading {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Loading \(bookmark.pageTitle)…")
                                .foregroundStyle(.secondary)
                        }
                    } else if alternatives.isEmpty {
                        Text("This section has no other link in the same group.")
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(alternatives) { entry in
                            Button {
                                replace(with: entry)
                            } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(entry.title)
                                        .font(.callout.weight(.semibold))
                                    if !entry.summary.isEmpty {
                                        Text(entry.summary)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(2)
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .navigationTitle("Replace Link")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .task { await load() }
        }
    }

    private func load() async {
        await store.loadIfNeeded(slug: bookmark.pageSlug)
        guard let page = store.pages[bookmark.pageSlug] else {
            isLoading = false
            return
        }

        let alreadySaved = Set(saved.map(\.urlString))
        alternatives = page.categories
            .filter { $0.title == bookmark.categoryTitle }
            .flatMap { $0.groups.filter { $0.title == bookmark.groupTitle } }
            .flatMap(\.entries)
            .filter { $0.url.absoluteString != bookmark.urlString }
            .filter { !alreadySaved.contains($0.url.absoluteString) }
        isLoading = false
    }

    private func replace(with entry: WikiEntry) {
        bookmark.urlString = entry.url.absoluteString
        bookmark.title = entry.title
        bookmark.summary = entry.summary
        try? modelContext.save()
        BookmarkBackup.snapshot(in: modelContext)
        LinkHealthStore.shared.forget(entry.url.absoluteString)
        dismiss()
    }
}
