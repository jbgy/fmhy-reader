//
//  SettingsView.swift
//  fmhy
//
//  The choices that used to live in sidebar and bookmark menus, in one place.
//

import SwiftUI
import SwiftData

/// How the app should follow the system appearance.
enum AppearanceMode: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

struct SettingsView: View {
    @Environment(WikiStore.self) private var store
    @Environment(\.modelContext) private var modelContext
    @Query private var bookmarks: [Bookmark]
    private let releases = AppReleaseMonitor.shared

    @AppStorage("appearanceMode") private var appearance: AppearanceMode = .system
    @AppStorage("overviewHintDismissed") private var hintDismissed = false
    @AppStorage(WikiStore.autoRefreshKey) private var autoRefresh = true
    @AppStorage(BookmarkBackup.enabledKey) private var backupEnabled = false
    @AppStorage(SpotlightIndex.enabledKey) private var spotlightEnabled = true
    @AppStorage(LinkHealthStore.enabledKey) private var linkChecks = false
    private let health = LinkHealthStore.shared

    @State private var showDomainSheet = false
    /// The build number is a detail most people never need, so it waits behind
    /// a tap on the version row.
    @State private var showBuild = false
    @State private var tokenDraft = ""
    @State private var isConnecting = false
    private var sync: FmhyXSync { .shared }

    var body: some View {
        Form {
            appearanceSection
            overviewSection
            updatesSection
            domainSection
            bookmarkSection
            spotlightSection
            linkCheckSection
            fmhyXSection
            keyboardSection
            aboutSection
        }
        .formStyle(.grouped)
        .navigationTitle("Settings")
        #if os(macOS)
        .frame(width: 480, height: 580)
        #endif
        .sheet(isPresented: $showDomainSheet) {
            InstanceSetupView(isFirstRun: false)
        }
        .onAppear {
            // The two toggles are stored in defaults read by their own stores;
            // this keeps the switches showing what is actually in effect.
            linkChecks = health.isEnabled
        }
    }

    // MARK: - Sections

    private var appearanceSection: some View {
        Section {
            Picker("Appearance", selection: $appearance) {
                ForEach(AppearanceMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            #if os(macOS)
            .pickerStyle(.segmented)
            #endif
        } footer: {
            Text("System follows the device. The tile grid, sidebar and text colours change with it.")
        }
    }

    private var overviewSection: some View {
        Section {
            Toggle(
                "Show the overview tip",
                isOn: Binding(
                    get: { !hintDismissed },
                    set: { hintDismissed = !$0 }
                )
            )
        } footer: {
            Text("The card explaining that the grid is an index, not the whole wiki.")
        }
    }

    private var updatesSection: some View {
        Section {
            Toggle("Check for wiki updates automatically", isOn: $autoRefresh)

            LabeledContent("Wiki tempo") {
                Text(store.tempoLine)
                    .foregroundStyle(.secondary)
            }

            LabeledContent("Status") {
                Text(store.statusLine)
                    .foregroundStyle(.secondary)
            }

            if let commitLine = store.commitLine {
                LabeledContent("Wiki revision") {
                    Text(commitLine)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Button("Check Now") {
                Task { await store.refreshAll() }
            }
            .disabled(store.isRefreshing || store.needsInstanceSetup)

            if store.isRefreshing {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(store.statusDetail ?? "Checking…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        } footer: {
            Text(
                "Updates are free of API keys: the app reads FMHY's commit feed and downloads only "
                + "the sections that changed. Turning this off keeps the saved copy and leaves the "
                + "\"Check Now\" button working. Sections the wiki rewrites often are re-checked "
                + "when you open them; quiet ones wait days."
            )
        }
    }

    private var domainSection: some View {
        Section {
            LabeledContent("Domain") {
                Text(store.activeInstance?.host ?? store.preferredInstanceID)
                    .foregroundStyle(.secondary)
            }

            if let active = store.activeInstance, active.host != store.preferredInstanceID {
                LabeledContent("Fallback") {
                    Text(active.host)
                        .foregroundStyle(.orange)
                }
            }

            Toggle(
                "Fall back to a working mirror",
                isOn: Binding(
                    get: { store.autoFallback },
                    set: { store.setAutoFallback($0) }
                )
            )

            Button("Change Wiki Domain…") {
                showDomainSheet = true
            }
        } footer: {
            Text("Sections open on the chosen domain; the article text always comes from FMHY's GitHub source.")
        }
    }

    private var bookmarkSection: some View {
        Section {
            LabeledContent("Saved") {
                Text("\(bookmarks.count)")
                    .foregroundStyle(.secondary)
            }

            Toggle("Keep an automatic backup", isOn: $backupEnabled)
                .onChange(of: backupEnabled) { _, enabled in
                    applyBackup(enabled)
                }
        } footer: {
            Text(
                backupEnabled
                    ? "A JSON copy is written next to the app's documents, so a broken store or a "
                        + "reinstall does not lose the list. Visible in the Files app on iPhone."
                    : "Bookmarks live only in the app's database. A backup copy can refill an empty list later."
            )
        }
    }

    private var spotlightSection: some View {
        Section {
            Toggle("Show wiki links in Spotlight", isOn: $spotlightEnabled)
                .onChange(of: spotlightEnabled) { _, enabled in
                    SpotlightIndex.setEnabled(enabled)
                    if enabled { SpotlightIndex.refresh(store: store) }
                }
        } footer: {
            Text(
                spotlightEnabled
                    ? "Every link in the loaded wiki is indexed on this device, so typing a tool's name in system search opens it in the reader. Nothing leaves the device."
                    : "System search no longer offers wiki links."
            )
        }
    }

    private var linkCheckSection: some View {
        Section {
            Toggle("Check my saved links weekly", isOn: $linkChecks)
                .onChange(of: linkChecks) { _, enabled in
                    health.setEnabled(enabled)
                    if enabled {
                        let urls = bookmarks.map(\.urlString)
                        Task { await health.check(urls: urls) }
                    }
                }

            if linkChecks {
                LabeledContent("Last check") {
                    Text(health.summaryLine)
                        .foregroundStyle(health.deadCount == 0 ? Color.secondary : Color.orange)
                }

                Button(health.isChecking ? "Checking…" : "Check Now") {
                    Task { await health.check(urls: bookmarks.map(\.urlString)) }
                }
                .disabled(health.isChecking || bookmarks.isEmpty)
            }
        } footer: {
            Text(
                linkChecks
                    ? "Each saved host is asked for a status code once a week, without following redirects, so a site that went down or moved is marked in Bookmarks. A dead link offers the other links FMHY lists in the same group."
                    : "Off by default: turning this on makes the app contact the sites you saved, once a week."
            )
        }
    }

    private var fmhyXSection: some View {
        Section {
            if sync.isConnected {
                LabeledContent("Status") {
                    Text(statusLine)
                        .foregroundStyle(sync.failure == nil ? Color.secondary : Color.orange)
                }

                if let lastSync = sync.lastSyncLine {
                    LabeledContent("Last sync") {
                        Text(lastSync)
                            .foregroundStyle(.secondary)
                    }
                }

                Button("Sync Now") {
                    Task { await sync.sync(context: modelContext, pageTitle: pageTitle(for:)) }
                }
                .disabled(sync.isSyncing)

                Button("Disconnect", role: .destructive) {
                    sync.disconnect()
                }
            } else {
                SecureField("fmhyx_…", text: $tokenDraft)
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    #endif

                Button(isConnecting ? "Checking…" : "Connect") {
                    isConnecting = true
                    Task {
                        let connected = await sync.connect(
                            tokenDraft,
                            context: modelContext,
                            pageTitle: pageTitle(for:)
                        )
                        isConnecting = false
                        if connected { tokenDraft = "" }
                    }
                }
                .disabled(
                    isConnecting
                        || sync.isSyncing
                        || tokenDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                )
            }
        } footer: {
            Text(
                sync.isConnected
                    ? "Favorites, the Not for me list and your collections are merged with your FMHY X "
                        + "account; the newest change wins, so a link saved or removed here shows up on the "
                        + "other devices too."
                    : "Paste the token from Account on the FMHY X site. The token is stored in the keychain "
                        + "and only favorites, the Not for me list and collections are synced."
            )
        }
    }

    private var statusLine: String {
        if sync.isSyncing { return "Syncing…" }
        if let failure = sync.failure { return failure }
        return sync.message ?? "Connected"
    }

    private func pageTitle(for slug: String) -> String {
        store.catalog.first { $0.slug == slug }?.title ?? ""
    }

    private var keyboardSection: some View {
        Section("Keyboard") {
            shortcutRow("Search every section and link", "⌘K")
            shortcutRow("Move through the sidebar", "↑ ↓")
            shortcutRow("Move through a section's links", "↑ ↓")
            shortcutRow("Open the highlighted link", "↵")
            #if os(macOS)
            shortcutRow("Check for wiki updates", "⇧⌘R")
            shortcutRow("Settings", "⌘,")
            #endif

            Text("⌘K and the arrow keys need a hardware keyboard on iPad.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func shortcutRow(_ title: String, _ keys: String) -> some View {
        HStack(spacing: 8) {
            Text(title)
            Spacer(minLength: 8)
            Text(keys)
                .font(.callout.monospaced())
                .foregroundStyle(.secondary)
        }
    }

    private var aboutSection: some View {
        Section("About") {
            LabeledContent("Sections") {
                Text(store.catalog.count.formatted())
                    .foregroundStyle(.secondary)
            }
            LabeledContent("Links") {
                Text(store.totalEntryCount.formatted())
                    .foregroundStyle(.secondary)
            }
            Button {
                showBuild.toggle()
            } label: {
                HStack(spacing: 8) {
                    Text("Version")
                    Spacer(minLength: 8)
                    Text(showBuild ? Self.version : Self.shortVersion)
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(showBuild ? "Hide the build number" : "Show the build number")

            if let release = releases.available {
                Button {
                    ExternalBrowser.open(AppReleaseFeed.releasesURL)
                } label: {
                    HStack(spacing: 8) {
                        Label("Update available", systemImage: "arrow.down.circle")
                            .foregroundStyle(.tint)
                        Spacer(minLength: 8)
                        Text(release.version)
                            .foregroundStyle(.secondary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Open the release notes for \(release.versionLine)")
            }

            Text("An unofficial reader for FMHY. Not affiliated with or endorsed by the FMHY team.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Actions

    /// The toggle and the bookmarks menu share one defaults key, so this only has
    /// to write or remove the copy itself.
    private func applyBackup(_ enabled: Bool) {
        BookmarkBackup.isEnabled = enabled
        if enabled {
            BookmarkBackup.snapshot(in: modelContext)
        } else {
            BookmarkBackup.store.remove()
        }
    }

    private static var shortVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
    }

    private static var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "—"
        let build = info?["CFBundleVersion"] as? String ?? "—"
        return "\(short) (\(build))"
    }
}

#Preview {
    NavigationStack {
        SettingsView()
    }
    .environment(WikiStore())
    .modelContainer(for: Bookmark.self, inMemory: true)
}
