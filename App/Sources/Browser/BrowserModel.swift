import Foundation
import Observation
import SwiftData
import WebKit

/// Tabs, navigation entry points, history recording.
@MainActor
@Observable
final class BrowserModel {
    private static let savedTabsKey = "savedTabURLs"
    private static let historyRetention: TimeInterval = 90 * 24 * 60 * 60

    private(set) var tabs: [BrowserTab] = []
    var selectedTabID: UUID?
    /// Incremented to move keyboard focus into the address bar (⌘L, ⌘T).
    var addressFocusRequest = 0

    let authHandler: AuthenticationHandler
    let downloads: DownloadManager
    let settings: BrowserSettings
    @ObservationIgnored private let context: ModelContext

    init(authHandler: AuthenticationHandler, downloads: DownloadManager, settings: BrowserSettings, context: ModelContext) {
        self.authHandler = authHandler
        self.downloads = downloads
        self.settings = settings
        self.context = context
        restoreTabs()
        pruneHistory()
    }

    var selectedTab: BrowserTab? {
        tabs.first { $0.id == selectedTabID } ?? tabs.first
    }

    // MARK: - Tabs

    func makeConfiguration() -> WKWebViewConfiguration {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.allowsInlineMediaPlayback = true
        configuration.preferences.isElementFullscreenEnabled = true
        configuration.defaultWebpagePreferences.preferredContentMode = .recommended
        return configuration
    }

    @discardableResult
    func newTab(url: URL? = nil, select: Bool = true) -> BrowserTab {
        let tab = BrowserTab(configuration: makeConfiguration(), browser: self)
        tabs.append(tab)
        if select { selectedTabID = tab.id }
        if let url { tab.load(url) }
        return tab
    }

    /// Used for window.open / target=_blank: WebKit dictates the configuration.
    func openTab(configuration: WKWebViewConfiguration) -> BrowserTab {
        let tab = BrowserTab(configuration: configuration, browser: self)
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
            newTab(url: url)
        } else {
            selectedTab?.load(url)
        }
    }

    func saveTabs() {
        let urls = settings.restoreTabs ? tabs.compactMap { $0.url?.absoluteString } : []
        UserDefaults.standard.set(urls, forKey: Self.savedTabsKey)
    }

    private func restoreTabs() {
        let urls = settings.restoreTabs
            ? (UserDefaults.standard.stringArray(forKey: Self.savedTabsKey) ?? []).compactMap(URL.init(string:))
            : []
        if urls.isEmpty {
            newTab()
        } else {
            urls.forEach { newTab(url: $0, select: false) }
            selectedTabID = tabs.last?.id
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
        let store = WKWebsiteDataStore.default()
        await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
        authHandler.resetAllSessions()
    }
}
