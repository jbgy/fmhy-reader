//
//  WikiCollection.swift
//  fmhy
//
//  A named list of links, the same object FMHY X calls a collection. Kept in
//  SwiftData so a collection works offline; the FMHY X account is where it
//  crosses devices.
//

import Foundation
import SwiftData

/// One link inside a collection. Stored as JSON so the wire shape and the
/// local shape stay the same three fields.
struct CollectionItem: Codable, Hashable, Identifiable, Sendable {
    var url: String
    var title: String
    var summary: String
    var pageSlug: String
    var addedAt: Date

    var id: String { url }
    var link: URL? { URL(string: url) }
}

@Model
final class WikiCollection {
    /// The server's collection id: stable across devices, so a rename on one
    /// is the same collection on the next.
    @Attribute(.unique) var id: String
    var name: String
    var itemsData: Data
    /// When this copy last changed, in milliseconds, matching the wire format.
    var updated: Int
    /// The public share token, when the collection was shared on FMHY X.
    var share: String?
    /// A deleted collection is kept as a tombstone so the next sync does not
    /// bring it back from a device that had not heard yet.
    var isDeleted: Bool
    var createdAt: Date

    init(
        id: String = UUID().uuidString,
        name: String,
        items: [CollectionItem] = [],
        updated: Int? = nil,
        share: String? = nil,
        isDeleted: Bool = false,
        createdAt: Date = .now
    ) {
        self.id = id
        self.name = name
        self.itemsData = (try? JSONEncoder().encode(items)) ?? Data()
        self.updated = updated ?? Self.nowMilliseconds()
        self.share = share
        self.isDeleted = isDeleted
        self.createdAt = createdAt
    }

    var items: [CollectionItem] {
        get {
            (try? JSONDecoder().decode([CollectionItem].self, from: itemsData)) ?? []
        }
        set {
            itemsData = (try? JSONEncoder().encode(newValue)) ?? Data()
        }
    }

    /// Bumps the timestamp so this copy wins the next merge.
    func touch() {
        updated = Self.nowMilliseconds()
    }

    static func nowMilliseconds() -> Int {
        Int(Date().timeIntervalSince1970 * 1000)
    }
}

extension CollectionItem {
    init(_ item: FmhyXItem) {
        self.init(
            url: item.u,
            title: item.t?.isEmpty == false
                ? item.t!
                : (URL(string: item.u)?.host ?? item.u),
            summary: item.d ?? "",
            pageSlug: item.p ?? "",
            addedAt: Date(timeIntervalSince1970: Double(item.at) / 1000)
        )
    }

    var wire: FmhyXItem {
        FmhyXItem(
            u: url,
            t: title,
            p: pageSlug.isEmpty ? nil : pageSlug,
            d: summary.isEmpty ? nil : summary,
            h: nil,
            at: Int(addedAt.timeIntervalSince1970 * 1000)
        )
    }
}

extension WikiCollection {
    /// What the merge sees.
    var mergeForm: FmhyXCollectionsMerge.Local {
        FmhyXCollectionsMerge.Local(
            id: id,
            name: name,
            items: items.map(\.wire),
            share: share,
            updated: updated,
            deleted: isDeleted
        )
    }
}

/// Small operations the menus share; all of them keep `updated` honest.
enum CollectionActions {
    @discardableResult
    static func create(
        named name: String,
        adding item: CollectionItem? = nil,
        in context: ModelContext
    ) -> WikiCollection? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let collection = WikiCollection(name: trimmed)
        if let item {
            collection.items = [item]
        }
        context.insert(collection)
        try? context.save()
        return collection
    }

    static func add(_ item: CollectionItem, to collection: WikiCollection, in context: ModelContext) {
        var items = collection.items
        guard !items.contains(where: { $0.url == item.url }) else { return }
        items.append(item)
        collection.items = items
        collection.touch()
        try? context.save()
    }

    static func remove(_ item: CollectionItem, from collection: WikiCollection, in context: ModelContext) {
        collection.items = collection.items.filter { $0.url != item.url }
        collection.touch()
        try? context.save()
    }

    static func rename(_ collection: WikiCollection, to name: String, in context: ModelContext) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed != collection.name else { return }
        collection.name = trimmed
        collection.touch()
        try? context.save()
    }

    /// Deleted, not removed: the tombstone is what tells the other device.
    static func delete(_ collection: WikiCollection, in context: ModelContext) {
        collection.isDeleted = true
        collection.items = []
        collection.touch()
        try? context.save()
    }

    static func item(for entry: WikiEntry, context: EntryContext) -> CollectionItem {
        CollectionItem(
            url: entry.url.absoluteString,
            title: entry.title,
            summary: entry.summary,
            pageSlug: context.pageSlug,
            addedAt: .now
        )
    }

    static func item(for bookmark: Bookmark) -> CollectionItem {
        CollectionItem(
            url: bookmark.urlString,
            title: bookmark.title,
            summary: bookmark.summary,
            pageSlug: bookmark.pageSlug,
            addedAt: bookmark.createdAt
        )
    }
}
