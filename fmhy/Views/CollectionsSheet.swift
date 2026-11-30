//
//  CollectionsSheet.swift
//  fmhy
//
//  Named lists of links, the same object FMHY X calls a collection: a setup to
//  hand to someone, or a shelf of things to try. Local first, synced when an
//  account is connected.
//

import SwiftUI
import SwiftData

struct CollectionsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query(
        filter: #Predicate<WikiCollection> { $0.isDeleted == false },
        sort: \WikiCollection.createdAt,
        order: .reverse
    )
    private var collections: [WikiCollection]

    @State private var dialog: Dialog?
    @State private var draft = ""
    private let sync = FmhyXSync.shared

    private enum Dialog {
        case naming
        case renaming(WikiCollection)
        case deleting(WikiCollection)

        var title: String {
            switch self {
            case .naming: "New Collection"
            case .renaming: "Rename Collection"
            case .deleting(let collection): "Delete “\(collection.name)”?"
            }
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if collections.isEmpty {
                    ContentUnavailableView {
                        Label("No Collections Yet", systemImage: "folder.badge.plus")
                    } description: {
                        Text("A collection is a named list of links, like a privacy setup or things to try next.")
                    } actions: {
                        Button("New Collection") { begin(.naming) }
                            .buttonStyle(.borderedProminent)
                    }
                } else {
                    list
                }
            }
            .navigationTitle("Collections")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        begin(.naming)
                    } label: {
                        Label("New Collection", systemImage: "plus")
                    }
                }
            }
            .alert(
                dialog?.title ?? "",
                isPresented: Binding(
                    get: { dialog != nil },
                    set: { if !$0 { dialog = nil } }
                )
            ) {
                dialogButtons
            } message: {
                switch dialog {
                case .deleting:
                    Text("It is removed on every device you sync, and its share link stops working. Your bookmarks stay.")
                case .naming, .renaming:
                    Text("Only you, and whoever you share it with, will see the name.")
                case .none:
                    Text("")
                }
            }
        }
    }

    private var list: some View {
        List {
            Section {
                ForEach(collections) { collection in
                    NavigationLink {
                        CollectionDetailView(collection: collection)
                    } label: {
                        row(collection)
                    }
                    .swipeActions {
                        Button(role: .destructive) {
                            dialog = .deleting(collection)
                        } label: {
                            Label("Delete", systemImage: "trash")
                        }
                    }
                    .contextMenu {
                        Button("Rename…", systemImage: "pencil") {
                            begin(.renaming(collection))
                        }
                        Button("Delete", systemImage: "trash", role: .destructive) {
                            dialog = .deleting(collection)
                        }
                    }
                }
            } footer: {
                Text(
                    sync.isConnected
                        ? "Collections sync with your FMHY X account, and work offline on this device in between."
                        : "Collections live on this device. Connect an FMHY X account in Settings to use them on every device."
                )
            }
        }
        #if os(iOS)
        .listStyle(.insetGrouped)
        #else
        .listStyle(.inset)
        #endif
    }

    private func row(_ collection: WikiCollection) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "folder")
                .font(.callout)
                .foregroundStyle(.tint)
                .frame(width: 22)

            VStack(alignment: .leading, spacing: 2) {
                Text(collection.name)
                    .font(.callout.weight(.semibold))
                Text("\(collection.items.count) link\(collection.items.count == 1 ? "" : "s")")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)

            if collection.share?.isEmpty == false {
                Image(systemName: "person.2")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Shared")
            }
        }
    }

    @ViewBuilder
    private var dialogButtons: some View {
        switch dialog {
        case .naming, .renaming:
            TextField("Name", text: $draft)
                #if os(iOS)
                .textInputAutocapitalization(.words)
                #endif
            Button("Cancel", role: .cancel) { dialog = nil }
            Button("Save") { commitName() }
        case .deleting(let collection):
            Button("Delete", role: .destructive) {
                CollectionActions.delete(collection, in: modelContext)
                dialog = nil
            }
            Button("Cancel", role: .cancel) { dialog = nil }
        case .none:
            EmptyView()
        }
    }

    private func begin(_ next: Dialog) {
        dialog = next
        if case .renaming(let collection) = next {
            draft = collection.name
        } else {
            draft = ""
        }
    }

    private func commitName() {
        let name = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else {
            dialog = nil
            return
        }
        switch dialog {
        case .renaming(let collection):
            CollectionActions.rename(collection, to: name, in: modelContext)
        default:
            CollectionActions.create(named: name, in: modelContext)
        }
        dialog = nil
    }
}

struct CollectionDetailView: View {
    let collection: WikiCollection

    @Environment(\.modelContext) private var modelContext
    @Environment(\.openWikiURL) private var openURL

    var body: some View {
        List {
            if collection.items.isEmpty {
                ContentUnavailableView {
                    Label("Nothing Here Yet", systemImage: "link")
                } description: {
                    Text("Open Bookmarks and use “Add to Collection” on a saved link.")
                }
            } else {
                Section {
                    ForEach(collection.items) { item in
                        Button {
                            if let link = item.link { openURL(link) }
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title)
                                    .font(.callout.weight(.semibold))
                                    .foregroundStyle(.primary)
                                if let host = item.link?.host {
                                    Text(host)
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                }
                                if !item.summary.isEmpty {
                                    Text(item.summary)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                    .onDelete { offsets in
                        var items = collection.items
                        items.remove(atOffsets: offsets)
                        collection.items = items
                        collection.touch()
                        try? modelContext.save()
                    }
                }
            }

            if let share = collection.share, !share.isEmpty {
                Section {
                    LabeledContent("Status") {
                        Text("Shared on FMHY X")
                            .foregroundStyle(.secondary)
                    }
                    Button("Copy Share Code", systemImage: "doc.on.doc") {
                        Clipboard.copy(share)
                    }
                } footer: {
                    Text("The code is what FMHY X turns into the public link; anyone holding it can view the list but not change it.")
                }
            }
        }
        .navigationTitle(collection.name)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
    }
}
