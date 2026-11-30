//
//  BookmarksView.swift
//  fmhy
//
//  Saved links, grouped into folders, with JSON export/import.
//

import SwiftUI
import SwiftData
import UniformTypeIdentifiers

private struct BookmarkSection: Identifiable {
    /// nil leaves the header off a list that has no folders to tell apart.
    let title: String?
    let items: [Bookmark]
    var id: String { title ?? "" }
}

struct BookmarksView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(WikiStore.self) private var store
    @Environment(\.openWikiURL) private var openURL
    @Query(sort: \Bookmark.createdAt, order: .reverse) private var bookmarks: [Bookmark]

    @State private var query = ""
    @State private var isExporting = false
    @State private var isImporting = false
    @State private var isNamingFolder = false
    @State private var newFolderName = ""
    @State private var folderTarget: Bookmark?
    @State private var exportDocument: BookmarkExportDocument?
    @State private var statusMessage: String?
    @State private var importRequest: BookmarkImportRequest?
    /// nil shows every saved link; a status narrows the shelf to it.
    @State private var statusFilter: ShelfStatus?
    @State private var noteTarget: Bookmark?
    @State private var noteDraft = ""
    /// Backed by the same defaults key as `BookmarkBackup`, so the menu and the
    /// footer redraw the moment the copy is turned on or off.
    @AppStorage(BookmarkBackup.enabledKey) private var backupEnabled = false
    private let health = LinkHealthStore.shared
    @State private var replaceTarget: Bookmark?
    @State private var showCollections = false
    @Query(filter: #Predicate<WikiCollection> { $0.isDeleted == false }, sort: \WikiCollection.name)
    private var collections: [WikiCollection]

    private var folders: [String] {
        Set(bookmarks.compactMap { $0.folder }.filter { !$0.isEmpty }).sorted()
    }

    private var filtered: [Bookmark] {
        var items = bookmarks
        if let statusFilter {
            items = items.filter { $0.status == statusFilter }
        }
        let text = query.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return items }
        return items.filter {
            $0.title.localizedCaseInsensitiveContains(text)
                || $0.summary.localizedCaseInsensitiveContains(text)
                || $0.pageTitle.localizedCaseInsensitiveContains(text)
                || $0.groupTitle.localizedCaseInsensitiveContains(text)
                || $0.note.localizedCaseInsensitiveContains(text)
                || ($0.folder ?? "").localizedCaseInsensitiveContains(text)
        }
    }

    /// Bookmarks whose own section is loaded and no longer lists the link:
    /// FMHY dropped them, so the list should say so instead of pretending the
    /// link is still part of the wiki.
    private var gone: [Bookmark] {
        bookmarks.filter { store.isGoneFromWiki(urlString: $0.urlString, slug: $0.pageSlug) }
    }

    private var sections: [BookmarkSection] {
        var buckets: [String: [Bookmark]] = [:]
        for bookmark in filtered {
            buckets[bookmark.folder ?? "", default: []].append(bookmark)
        }

        var result: [BookmarkSection] = []
        if let unfiled = buckets.removeValue(forKey: ""), !unfiled.isEmpty {
            // On its own the loose list needs no name: a lone "Unfiled" header
            // above every saved link reads like a folder the user never made.
            result.append(BookmarkSection(title: buckets.isEmpty ? nil : "Unfiled", items: unfiled))
        }
        for name in buckets.keys.sorted() {
            result.append(BookmarkSection(title: name, items: buckets[name] ?? []))
        }
        return result
    }

    var body: some View {
        Group {
            if bookmarks.isEmpty {
                ContentUnavailableView {
                    Label("No Bookmarks Yet", systemImage: "star")
                } description: {
                    Text("Tap the star next to any link to keep it here, available offline.")
                } actions: {
                    if let backup = BookmarkBackup.store.records() {
                        Button("Restore \(backup.count) from Backup") { beginRestore(backup) }
                    }
                }
            } else if filtered.isEmpty {
                ContentUnavailableView.search(text: query)
            } else {
                VStack(spacing: 0) {
                    statusBar
                    List {
                    if !gone.isEmpty {
                        Section {
                            Button(role: .destructive) {
                                removeGone()
                            } label: {
                                Label(
                                    "Remove \(gone.count) link\(gone.count == 1 ? "" : "s") no longer in FMHY",
                                    systemImage: "trash"
                                )
                            }
                        } footer: {
                            Text("FMHY dropped these from the wiki. They stay saved until you remove them.")
                        }
                    }

                    ForEach(sections) { section in
                        if let title = section.title {
                            Section(title) { rows(section.items) }
                        } else {
                            Section { rows(section.items) }
                        }
                    }

                    Section {} footer: {
                        Text(statusMessage ?? footerText)
                    }
                }
                #if os(iOS)
                .listStyle(.insetGrouped)
                #else
                .listStyle(.inset)
                #endif
                .inlineSearchable(text: $query, prompt: "Search bookmarks")
                }
            }
        }
        .navigationTitle("Bookmarks")
        .toolbar { toolbarContent }
        .alert(
            noteTarget.map { "Note on \($0.title)" } ?? "Note",
            isPresented: Binding(
                get: { noteTarget != nil },
                set: { if !$0 { noteTarget = nil } }
            )
        ) {
            TextField("Why you saved it", text: $noteDraft)
            Button("Cancel", role: .cancel) {
                noteTarget = nil
                noteDraft = ""
            }
            Button("Save") { saveNote() }
        } message: {
            Text("Private to this device, and included in exports.")
        }
        .alert("New Folder", isPresented: $isNamingFolder) {
            TextField("Folder name", text: $newFolderName)
            Button("Cancel", role: .cancel) { folderTarget = nil }
            Button("Create") { createFolder() }
        } message: {
            Text("The bookmark moves into that folder.")
        }
        .fileExporter(
            isPresented: $isExporting,
            document: exportDocument,
            contentType: .json,
            defaultFilename: BookmarkArchive.suggestedFilename()
        ) { result in
            switch result {
            case .success:
                statusMessage = "Exported \(bookmarks.count) bookmark\(bookmarks.count == 1 ? "" : "s")."
            case .failure(let error):
                statusMessage = "Export failed: \(error.localizedDescription)"
            }
        }
        .fileImporter(isPresented: $isImporting, allowedContentTypes: [.json]) { result in
            handleImport(result)
        }
        // A file or a backup holds whatever it holds; the reader picks which of
        // those links the list should adopt before anything is written.
        .sheet(item: $replaceTarget) { bookmark in
            ReplaceLinkView(bookmark: bookmark)
        }
        .sheet(isPresented: $showCollections) {
            CollectionsSheet()
        }
        .sheet(item: $importRequest) { request in
            BookmarkImportView(
                request: request,
                existingURLs: Set(bookmarks.map(\.urlString)),
                onCancel: { importRequest = nil },
                onImport: { records in
                    apply(records, from: request)
                    importRequest = nil
                }
            )
        }
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        #if os(iOS)
        ToolbarItem(placement: .primaryAction) {
            exportImportMenu
        }
        #else
        ToolbarItem(placement: .automatic) {
            exportImportMenu
        }
        #endif
    }

    private var exportImportMenu: some View {
        Menu {
            Button("Export Bookmarks…", systemImage: "square.and.arrow.up") {
                startExport()
            }
            Button("Import Bookmarks…", systemImage: "square.and.arrow.down") {
                statusMessage = nil
                isImporting = true
            }
            Divider()
            Button("Collections…", systemImage: "folder") {
                showCollections = true
            }
            Divider()
            // A menu toggle only redraws its checkmark when an observed value
            // changes, so the action is spelled out instead.
            Button(
                backupEnabled ? "Turn Off Automatic Backup" : "Turn On Automatic Backup",
                systemImage: backupEnabled ? "externaldrive.badge.xmark" : "externaldrive.badge.checkmark"
            ) {
                backupEnabled.toggle()
                setBackup(backupEnabled)
            }
            if BookmarkBackup.store.exists, let backup = BookmarkBackup.store.records() {
                Button(
                    "Restore \(backup.count) Bookmark\(backup.count == 1 ? "" : "s") from Backup",
                    systemImage: "arrow.counterclockwise"
                ) {
                    beginRestore(backup)
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .help("Bookmark folders, export and import")
    }

    // MARK: - Rows

    @ViewBuilder
    private func rows(_ items: [Bookmark]) -> some View {
        ForEach(items) { bookmark in
            row(bookmark)
                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                    Button(role: .destructive) {
                        remove(bookmark)
                    } label: {
                        Label("Remove", systemImage: "trash")
                    }
                }
        }
    }

    private func row(_ bookmark: Bookmark) -> some View {
        Button {
            if let url = bookmark.url { openURL(url) }
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "star.fill")
                    .font(.caption)
                    .foregroundStyle(.yellow)
                    .frame(width: 16, height: 20)

                VStack(alignment: .leading, spacing: 3) {
                    Text(bookmark.title)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)

                    Text(contextLine(bookmark))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)

                    if !bookmark.summary.isEmpty {
                        Text(bookmark.summary)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }

                    if let status = bookmark.status {
                        Label(status.title, systemImage: status.symbol)
                            .font(.caption2)
                            .foregroundStyle(status.tint)
                    }

                    if !bookmark.note.isEmpty {
                        Text(bookmark.note)
                            .font(.caption2.italic())
                            .foregroundStyle(.secondary)
                            .lineLimit(3)
                    }

                    if store.isGoneFromWiki(urlString: bookmark.urlString, slug: bookmark.pageSlug) {
                        Label("No longer in FMHY", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }

                    if let result = health.result(for: bookmark.urlString) {
                        switch result.state {
                        case .dead:
                            Label("Not responding", systemImage: "wifi.exclamationmark")
                                .font(.caption2)
                                .foregroundStyle(.orange)
                        case .moved:
                            Label(
                                result.target.flatMap { URL(string: $0)?.host } ?? "Moved",
                                systemImage: "arrow.turn.down.right"
                            )
                            .font(.caption2)
                            .foregroundStyle(.orange)
                        case .ok:
                            EmptyView()
                        }
                    }
                }

                Spacer(minLength: 0)
            }
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contextMenu {
            if let url = bookmark.url {
                Button("Open", systemImage: "safari") { openURL(url) }
                Button("Open in Default Browser", systemImage: "arrow.up.forward.app") {
                    ExternalBrowser.open(url)
                }
                Button("Copy Link", systemImage: "doc.on.doc") {
                    Clipboard.copy(url.absoluteString)
                }
                Button("Copy as Markdown", systemImage: "text.badge.plus") {
                    Clipboard.copy("- [\(bookmark.title)](\(url.absoluteString))") 
                }
                Button("Report a Broken Link…", systemImage: "exclamationmark.bubble") {
                    if let report = FmhyReport.url(
                        title: bookmark.title,
                        url: url,
                        pageTitle: bookmark.pageTitle,
                        groupTitle: bookmark.groupTitle
                    ) {
                        ExternalBrowser.open(report)
                    }
                }
                Divider()
            }

            if let result = health.result(for: bookmark.urlString), result.state != .ok {
                Button("Check This Link", systemImage: "arrow.triangle.2.circlepath") {
                    Task { await health.check(urls: [bookmark.urlString]) }
                }
                if result.state == .moved, let raw = result.target, let target = URL(string: raw) {
                    Button("Open New Address", systemImage: "arrow.turn.down.right") {
                        openURL(target)
                    }
                }
                if result.state == .dead {
                    Button("Find a Replacement…", systemImage: "magnifyingglass") {
                        replaceTarget = bookmark
                    }
                }
                Divider()
            }

            Menu("Add to Collection", systemImage: "folder.badge.plus") {
                ForEach(collections) { collection in
                    Button(collection.name) {
                        CollectionActions.add(
                            CollectionActions.item(for: bookmark),
                            to: collection,
                            in: modelContext
                        )
                        statusMessage = "Added to \(collection.name)."
                    }
                }
                if !collections.isEmpty { Divider() }
                Button("New Collection…", systemImage: "plus") {
                    let name = String(bookmark.title.prefix(40))
                    if let created = CollectionActions.create(
                        named: name,
                        adding: CollectionActions.item(for: bookmark),
                        in: modelContext
                    ) {
                        statusMessage = "Created \(created.name)."
                    }
                }
            }

            Menu("Status", systemImage: "checklist") {
                ForEach(ShelfStatus.allCases) { status in
                    Button {
                        setStatus(bookmark, status: status)
                    } label: {
                        Label(
                            status.title,
                            systemImage: bookmark.status == status ? "checkmark" : status.symbol
                        )
                    }
                }
                if bookmark.status != nil {
                    Divider()
                    Button("Clear Status", systemImage: "minus.circle") {
                        setStatus(bookmark, status: nil)
                    }
                }
            }

            Button(bookmark.note.isEmpty ? "Add Note…" : "Edit Note…", systemImage: "note.text") {
                noteTarget = bookmark
                noteDraft = bookmark.note
            }

            Menu("Move to Folder", systemImage: "folder") {
                Button("Unfiled") { assign(bookmark, folder: nil) }
                if !folders.isEmpty {
                    Divider()
                    ForEach(folders, id: \.self) { name in
                        Button(name) { assign(bookmark, folder: name) }
                    }
                }
                Divider()
                Button("New Folder…") {
                    folderTarget = bookmark
                    newFolderName = ""
                    isNamingFolder = true
                }
            }

            Button("Remove Bookmark", systemImage: "trash", role: .destructive) {
                remove(bookmark)
            }
        }
    }

    private func contextLine(_ bookmark: Bookmark) -> String {
        bookmark.groupTitle.isEmpty
            ? bookmark.pageTitle
            : "\(bookmark.pageTitle) · \(bookmark.groupTitle)"
    }

    // MARK: - Shelf

    /// Counts come from the whole list, not the filtered one, so a chip never
    /// reports the number it is currently hiding.
    private var statusBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                statusChip(title: "All", count: bookmarks.count, active: statusFilter == nil) {
                    statusFilter = nil
                }
                ForEach(ShelfStatus.allCases) { status in
                    statusChip(
                        title: status.title,
                        count: bookmarks.filter { $0.status == status }.count,
                        active: statusFilter == status
                    ) {
                        statusFilter = statusFilter == status ? nil : status
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .background(.bar)
    }

    private func statusChip(
        title: String,
        count: Int,
        active: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Text(title)
                    .lineLimit(1)
                Text("\(count)")
                    .monospacedDigit()
                    .opacity(0.65)
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(active ? Color.white : Color.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(
                active ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary.opacity(0.6)),
                in: .capsule
            )
            .contentShape(.capsule)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(active ? [.isSelected] : [])
    }

    private func setStatus(_ bookmark: Bookmark, status: ShelfStatus?) {
        bookmark.status = status
        try? modelContext.save()
        BookmarkBackup.snapshot(in: modelContext)
        statusMessage = status.map { "Marked \($0.title.lowercased())." } ?? "Status cleared."
    }

    private func saveNote() {
        guard let bookmark = noteTarget else { return }
        bookmark.note = noteDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        try? modelContext.save()
        BookmarkBackup.snapshot(in: modelContext)
        statusMessage = bookmark.note.isEmpty ? "Note removed." : "Note saved."
        noteTarget = nil
        noteDraft = ""
    }

    // MARK: - Actions

    private func remove(_ bookmark: Bookmark) {
        withAnimation {
            modelContext.delete(bookmark)
            try? modelContext.save()
        }
        BookmarkBackup.snapshot(in: modelContext)
    }

    private func removeGone() {
        let items = gone
        guard !items.isEmpty else { return }
        withAnimation {
            items.forEach(modelContext.delete)
            try? modelContext.save()
        }
        BookmarkBackup.snapshot(in: modelContext)
        statusMessage = "Removed \(items.count) link\(items.count == 1 ? "" : "s") the wiki no longer lists."
    }

    private func assign(_ bookmark: Bookmark, folder: String?) {
        bookmark.folder = folder
        try? modelContext.save()
        BookmarkBackup.snapshot(in: modelContext)
        statusMessage = folder.map { "Moved to \($0)." } ?? "Moved to Unfiled."
    }

    private var footerText: String {
        var parts = ["\(bookmarks.count) saved"]
        parts.append(backupEnabled ? "automatic backup on" : "stored only on this device")
        if health.isEnabled, health.deadCount > 0 {
            parts.append("\(health.deadCount) not responding")
        }
        return parts.joined(separator: " · ")
    }

    /// Turning the copy on writes it right away; turning it off removes it.
    private func setBackup(_ enabled: Bool) {
        BookmarkBackup.isEnabled = enabled
        if enabled {
            BookmarkBackup.snapshot(in: modelContext)
            statusMessage = bookmarks.isEmpty
                ? "Backup on · a copy is written after the next bookmark."
                : "Backup on · \(bookmarks.count) bookmarks copied."
        } else {
            BookmarkBackup.store.remove()
            statusMessage = "Backup off · the copy was removed."
        }
    }

    private func beginRestore(_ records: [BookmarkRecord]) {
        statusMessage = nil
        importRequest = BookmarkImportRequest(records: records, source: .backup)
    }

    private func apply(_ records: [BookmarkRecord], from request: BookmarkImportRequest) {
        guard !records.isEmpty else {
            statusMessage = "Nothing was selected, so nothing changed."
            return
        }
        let outcome = withAnimation { BookmarkImport.merge(records, into: modelContext) }
        if request.source == .backup { BookmarkBackup.acceptRestore() }
        statusMessage = "Imported \(outcome.added) new, updated \(outcome.updated) existing."
    }

    private func createFolder() {
        let name = newFolderName.trimmingCharacters(in: .whitespaces)
        defer {
            newFolderName = ""
        }
        guard !name.isEmpty, let bookmark = folderTarget else {
            folderTarget = nil
            return
        }
        assign(bookmark, folder: name)
        folderTarget = nil
    }

    private func startExport() {
        exportDocument = BookmarkExportDocument(data: BookmarkArchive.encode(bookmarks.map { BookmarkRecord(bookmark: $0) }))
        statusMessage = nil
        isExporting = true
    }

    private func handleImport(_ result: Result<URL, Error>) {
        do {
            let url = try result.get()
            let scoped = url.startAccessingSecurityScopedResource()
            defer {
                if scoped { url.stopAccessingSecurityScopedResource() }
            }

            let records = try BookmarkArchive.decode(Data(contentsOf: url))
            guard !records.isEmpty else {
                statusMessage = "That file holds no bookmarks."
                return
            }
            statusMessage = nil
            importRequest = BookmarkImportRequest(records: records, source: .file)
        } catch {
            statusMessage = "Import failed: \(error.localizedDescription)"
        }
    }

}

/// JSON document used by the share sheet.
struct BookmarkExportDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }

    let data: Data

    init(data: Data) {
        self.data = data
    }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
