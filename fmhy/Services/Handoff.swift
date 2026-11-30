//
//  Handoff.swift
//  fmhy
//
//  Hands the section being read to the same app on another device. The slug is
//  the whole payload, so a link that lands on a device without that section
//  cached still opens the right page.
//

import Foundation

@MainActor
enum Handoff {
    static let sectionType = "dev.jbugel.fmhy.section"

    private static var current: NSUserActivity?

    static func announce(section slug: String, title: String) {
        let activity = NSUserActivity(activityType: sectionType)
        activity.title = title
        activity.userInfo = ["slug": slug]
        activity.isEligibleForHandoff = true
        activity.becomeCurrent()

        // Only one section is "being read", so the last one stops advertising.
        if let current, current !== activity {
            current.invalidate()
        }
        current = activity
    }

    static func end() {
        current?.invalidate()
        current = nil
    }
}
