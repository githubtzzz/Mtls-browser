import Foundation
import Observation
import SwiftData
import WebKit

/// Tabs, navigation entry points, history recording.
@MainActor
@Observable
final class BrowserModel {
    private static let savedTabsKey = "savedTabURLs"
    private static let savedTabProfilesKey = "savedTabProfiles"
    /// Set while a launch is young; still set at the next launch means the app crashed early.
    private static let launchInProgressKey = "launchInProgress"
    private static let historyRetention: TimeInterval = 90 * 24 * 60 * 60

    private(set) var tabs: [BrowserTab] = []
    var selectedTabID: UUID?
    /// Incremented to move keyboard focus into the address bar (⌘L, ⌘T).
    var addressFocusRequest = 0

    let authHandler: AuthenticationHandler
    let downloads: DownloadManager
    let settings: BrowserSettings
    let siteConfig: SiteConfigStore
    @ObservationIgnored private let context: ModelContext

    init(authHandler: AuthenticationHandler, downloads: DownloadManager, settings: BrowserSettings,
         siteConfig: SiteConfigStore, context: ModelContext) {
        self.authHandler = authHandler
        self.downloads = downloads
        self.settings = settings
        self.siteConfig = siteConfig
        self.context = context
        // Crash-loop guard: if the previous launch died within its first seconds, a restored
        // tab is the likely trigger, so start with an empty tab instead.
        let defaults = UserDefaults.standard
        let crashedEarly = defaults.bool(forKey: Self.launchInProgressKey)
        defaults.set(true, forKey: Self.launchInProgressKey)
        restoreTabs(skip: crashedEarly)
        pruneHistory()
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(15))
            Self.markLaunchStable()
        }
    }

    private static func markLaunchStable() {
        UserDefaults.standard.set(false, forKey: launchInProgressKey)
    }

    var selectedTab: BrowserTab? {
        tabs.first { $0.id == selectedTabID } ?? tabs.first
    }

    // MARK: - Tabs

    func makeConfiguration(profileID: UUID? = nil) -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = profileID.map { WKWebsiteDataStore(forIdentifier: $0) } ?? .default()
        configuration.allowsInlineMediaPlayback = true
        configuration.preferences.isElementFullscreenEnabled = true
        configuration.defaultWebpagePreferences.preferredContentMode = .recommended
        WebCompatibility.install(into: configuration.userContentController)
        return configuration
    }

    @discardableResult
    func newTab(url: URL? = nil, select: Bool = true, profileID: UUID? = nil) -> BrowserTab {
        // Profiles are Pro; without it new tabs use the default profile.
        let profileID = profileID.flatMap { siteConfig.isActive && siteConfig.profile(withID: $0) != nil ? $0 : nil }
        let tab = BrowserTab(configuration: makeConfiguration(profileID: profileID), browser: self, profileID: profileID)
        tabs.append(tab)
        if select { selectedTabID = tab.id }
        if let url { tab.load(url) }
        return tab
    }

    /// Used for window.open / target=_blank: WebKit dictates the configuration.
    func openTab(configuration: WKWebViewConfiguration, profileID: UUID? = nil) -> BrowserTab {
        let tab = BrowserTab(configuration: configuration, browser: self, profileID: profileID)
        tabs.append(tab)
        selectedTabID = tab.id
        return tab
    }

    func select(_ tab: BrowserTab) {
        selectedTabID = tab.id
    }

    func close(_ tab: BrowserTab) {
        guard let index = tabs.firstIndex(where: { $0.id == tab.id }) else { return }
        tab.stopLoading()
        tabs.remove(at: index)
        if tabs.isEmpty {
            newTab()
        } else if selectedTabID == tab.id {
            selectedTabID = tabs[min(index, tabs.count - 1)].id
        }
    }

    /// ⌘T: new empty tab with focus in the address bar.
    func newTabFromKeyboard() {
        newTab()
        focusAddressBar()
    }

    func focusAddressBar() {
        addressFocusRequest += 1
    }

    func closeSelectedTab() {
        if let tab = selectedTab { close(tab) }
    }

    /// ⌃Tab / ⌃⇧Tab
    func selectAdjacentTab(offset: Int) {
        guard let current = selectedTab, let index = tabs.firstIndex(where: { $0.id == current.id }),
              !tabs.isEmpty else { return }
        let next = (index + offset + tabs.count) % tabs.count
        selectedTabID = tabs[next].id
    }

    func closeAllTabs() {
        tabs.forEach { $0.stopLoading() }
        tabs.removeAll()
        newTab()
    }

    /// Opens address bar input (URL or search) in the selected tab.
    func open(input: String) {
        guard let url = URLInputParser.url(from: input, searchEngine: settings.searchEngine) else { return }
        open(url)
    }

    func open(_ url: URL, inNewTab: Bool = false) {
        if inNewTab || selectedTab == nil {
            newTab(url: url, profileID: selectedTab?.profileID)
        } else {
            selectedTab?.load(url)
        }
    }

    func saveTabs() {
        // Going to the background is a normal end of a launch, not a crash.
        Self.markLaunchStable()
        let saved = settings.restoreTabs ? tabs.filter { $0.url != nil } : []
        UserDefaults.standard.set(saved.compactMap { $0.url?.absoluteString }, forKey: Self.savedTabsKey)
        UserDefaults.standard.set(saved.map { $0.profileID?.uuidString ?? "" }, forKey: Self.savedTabProfilesKey)
    }

    private func restoreTabs(skip: Bool) {
        let defaults = UserDefaults.standard
        let urls = settings.restoreTabs && !skip ? (defaults.stringArray(forKey: Self.savedTabsKey) ?? []) : []
        let profiles = defaults.stringArray(forKey: Self.savedTabProfilesKey) ?? []
        var restored = 0
        for (index, string) in urls.enumerated() {
            guard let url = URL(string: string) else { continue }
            let profileID = index < profiles.count ? UUID(uuidString: profiles[index]) : nil
            newTab(url: url, select: false, profileID: profileID)
            restored += 1
        }
        if restored == 0 {
            newTab()
        } else {
            selectedTabID = tabs.last?.id
        }
    }

    // MARK: - Profiles

    func tabs(inProfile profileID: UUID) -> [BrowserTab] {
        tabs.filter { $0.profileID == profileID }
    }

    /// Closes the profile's tabs and removes its cookies and website data.
    func deleteProfile(_ profileID: UUID) async {
        siteConfig.deleteProfile(id: profileID)
        await removeProfileData([profileID])
    }

    /// Website data of profiles that no longer exist (e.g. deleted on another device).
    func removeProfileData(_ profileIDs: [UUID]) async {
        for profileID in profileIDs {
            for tab in tabs(inProfile: profileID) { close(tab) }
        }
        // Give WebKit a moment to release the closed web views' stores.
        try? await Task.sleep(for: .milliseconds(300))
        for profileID in profileIDs {
            try? await WKWebsiteDataStore.remove(forIdentifier: profileID)
        }
    }

    // MARK: - History

    func recordVisit(title: String, url: URL) {
        guard url.scheme == "http" || url.scheme == "https" else { return }
        var descriptor = FetchDescriptor<HistoryEntry>(sortBy: [SortDescriptor(\.visitedAt, order: .reverse)])
        descriptor.fetchLimit = 1
        if let last = try? context.fetch(descriptor).first, last.urlString == url.absoluteString {
            last.visitedAt = Date()
            if !title.isEmpty { last.title = title }
        } else {
            context.insert(HistoryEntry(title: title, urlString: url.absoluteString))
        }
        try? context.save()
    }

    func clearHistory() {
        try? context.delete(model: HistoryEntry.self)
        try? context.save()
    }

    private func pruneHistory() {
        let cutoff = Date().addingTimeInterval(-Self.historyRetention)
        try? context.delete(model: HistoryEntry.self, where: #Predicate { $0.visitedAt < cutoff })
        try? context.save()
    }

    // MARK: - Bookmarks

    func isBookmarked(_ url: URL?) -> Bool {
        guard let urlString = url?.absoluteString else { return false }
        var descriptor = FetchDescriptor<Bookmark>(predicate: #Predicate { $0.urlString == urlString })
        descriptor.fetchLimit = 1
        return ((try? context.fetchCount(descriptor)) ?? 0) > 0
    }

    func toggleBookmark(for tab: BrowserTab) {
        guard let urlString = tab.url?.absoluteString else { return }
        let descriptor = FetchDescriptor<Bookmark>(predicate: #Predicate { $0.urlString == urlString })
        let existing = (try? context.fetch(descriptor)) ?? []
        if existing.isEmpty {
            context.insert(Bookmark(title: tab.displayTitle, urlString: urlString))
        } else {
            for bookmark in existing {
                context.delete(bookmark)
            }
        }
        try? context.save()
    }

    // MARK: - Website data

    /// Removes cookies, caches and storage of all sites and forgets per-session certificate choices.
    func clearWebsiteData() async {
        let types = WKWebsiteDataStore.allWebsiteDataTypes()
        await WKWebsiteDataStore.default().removeData(ofTypes: types, modifiedSince: .distantPast)
        for profile in siteConfig.profiles {
            await WKWebsiteDataStore(forIdentifier: profile.id).removeData(ofTypes: types, modifiedSince: .distantPast)
        }
        authHandler.resetAllSessions()
    }
}
