//
//  SpotlightIndex.swift
//  fmhy
//
//  Puts the wiki's links in the system search index. The catalogue is public
//  content, and the app is offline-first, so finding "uBlock" from Spotlight is
//  more useful than making people remember which section it lives in.
//

import CoreSpotlight
import Foundation
import UniformTypeIdentifiers

enum SpotlightIndex {
    static let domain = "dev.jbugel.fmhy.entries"
    static let activityType = "dev.jbugel.fmhy.entry"
    static let enabledKey = "spotlight.enabled"
    /// Fingerprint of what is indexed, so a relaunch does not rewrite 12k rows.
    private static let stampKey = "spotlight.indexedStamp"

    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
    }

    static func setEnabled(_ enabled: Bool) {
        UserDefaults.standard.set(enabled, forKey: enabledKey)
        if enabled {
            UserDefaults.standard.removeObject(forKey: stampKey)
        } else {
            clear()
        }
    }

    /// Reindexes only when the loaded wiki actually changed.
    @MainActor
    static func refresh(store: WikiStore) {
        guard isEnabled, !store.searchIndex.isEmpty else { return }
        let stamp = "\(store.searchIndex.count)-\(Int(store.lastUpdated?.timeIntervalSince1970 ?? 0))"
        guard UserDefaults.standard.string(forKey: stampKey) != stamp else { return }

        let items = store.searchIndex
        Task.detached(priority: .background) {
            let index = CSSearchableIndex.default()
            do {
                try await index.deleteSearchableItems(withDomainIdentifiers: [domain])
                var batch: [CSSearchableItem] = []
                for item in items {
                    batch.append(searchableItem(for: item))
                    if batch.count == 500 {
                        try await index.indexSearchableItems(batch)
                        batch.removeAll(keepingCapacity: true)
                    }
                }
                if !batch.isEmpty {
                    try await index.indexSearchableItems(batch)
                }
                UserDefaults.standard.set(stamp, forKey: stampKey)
            } catch {
                // Spotlight is a convenience: a refused index costs nothing and
                // must not surface as an error in the reader.
            }
        }
    }

    static func clear() {
        UserDefaults.standard.removeObject(forKey: stampKey)
        CSSearchableIndex.default().deleteSearchableItems(withDomainIdentifiers: [domain]) { _ in }
    }

    private static func searchableItem(for item: SearchItem) -> CSSearchableItem {
        let attributes = CSSearchableItemAttributeSet(contentType: .url)
        attributes.title = item.entry.title
        attributes.contentDescription = item.entry.summary.isEmpty
            ? "\(item.pageTitle) · \(item.groupTitle)"
            : item.entry.summary
        attributes.keywords = [item.pageTitle, item.groupTitle, "FMHY"]
        attributes.url = item.entry.url

        return CSSearchableItem(
            uniqueIdentifier: item.entry.url.absoluteString,
            domainIdentifier: domain,
            attributeSet: attributes
        )
    }
}
