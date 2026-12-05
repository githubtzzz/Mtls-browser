import SwiftData
import SwiftUI

enum BrowserSheet: String, Identifiable {
    case tabs, library, certificates, downloads, settings, siteInfo
    var id: String { rawValue }
}

struct BrowserView: View {
    @Environment(BrowserModel.self) private var browser
    @Environment(\.horizontalSizeClass) private var sizeClass
    @State private var activeSheet: BrowserSheet?

    var body: some View {
        VStack(spacing: 0) {
            if let tab = browser.selectedTab {
                if sizeClass == .regular {
                    regularTopBar(tab: tab)
                } else {
                    compactTopBar(tab: tab)
                }
                ZStack {
                    WebViewContainer(tab: tab)
                    if tab.url == nil && tab.loadError == nil {
                        StartPageView { activeSheet = .certificates }
                    }
                    if let error = tab.loadError {
                        ErrorPageView(tab: tab, error: error) { activeSheet = .certificates }
                    }
                }
                if sizeClass != .regular {
                    compactBottomBar(tab: tab)
                }
            }
        }
        .sheet(item: $activeSheet) { sheet in
            switch sheet {
            case .tabs: TabsView()
            case .library: LibraryView()
            case .certificates: CertificatesView()
            case .downloads: DownloadsView()
            case .settings: SettingsView()
            case .siteInfo:
                if let tab = browser.selectedTab {
                    SiteInfoView(tab: tab) { activeSheet = .certificates }
                }
            }
        }
    }

    /// iPhone: address bar on top, buttons at the bottom.
    private func compactTopBar(tab: BrowserTab) -> some View {
        VStack(spacing: 0) {
            AddressBar(tab: tab) { activeSheet = .siteInfo }
                .id(tab.id)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
            LoadingBar(tab: tab)
        }
        .background(.bar)
    }

    private func compactBottomBar(tab: BrowserTab) -> some View {
        HStack {
            ToolbarButton(kind: .back, tab: tab, activeSheet: $activeSheet)
            Spacer()
            ToolbarButton(kind: .forward, tab: tab, activeSheet: $activeSheet)
            Spacer()
            ToolbarButton(kind: .share, tab: tab, activeSheet: $activeSheet)
            Spacer()
            ToolbarButton(kind: .library, tab: tab, activeSheet: $activeSheet)
            Spacer()
            ToolbarButton(kind: .tabs, tab: tab, activeSheet: $activeSheet)
            Spacer()
            ToolbarButton(kind: .menu, tab: tab, activeSheet: $activeSheet)
        }
        .font(.title3)
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(.bar)
    }

    /// iPad / wide windows: one toolbar row like desktop browsers, plus a tab strip.
    private func regularTopBar(tab: BrowserTab) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 18) {
                ToolbarButton(kind: .back, tab: tab, activeSheet: $activeSheet)
                ToolbarButton(kind: .forward, tab: tab, activeSheet: $activeSheet)
                AddressBar(tab: tab) { activeSheet = .siteInfo }
                    .id(tab.id)
                    .frame(maxWidth: 760)
                    .frame(maxWidth: .infinity)
                ToolbarButton(kind: .share, tab: tab, activeSheet: $activeSheet)
                ToolbarButton(kind: .library, tab: tab, activeSheet: $activeSheet)
                ToolbarButton(kind: .newTab, tab: tab, activeSheet: $activeSheet)
                ToolbarButton(kind: .tabs, tab: tab, activeSheet: $activeSheet)
                ToolbarButton(kind: .menu, tab: tab, activeSheet: $activeSheet)
            }
            .font(.title3)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            LoadingBar(tab: tab)
            if browser.tabs.count > 1 {
                TabStrip()
            }
        }
        .background(.bar)
    }
}

struct LoadingBar: View {
    let tab: BrowserTab

    var body: some View {
        ProgressView(value: tab.isLoading ? tab.progress : 0)
            .progressViewStyle(.linear)
            .opacity(tab.isLoading ? 1 : 0)
    }
}

/// Horizontal tab bar shown in regular width (iPad).
struct TabStrip: View {
    @Environment(BrowserModel.self) private var browser

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(browser.tabs) { tab in
                        item(for: tab).id(tab.id)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
            }
            .onChange(of: browser.selectedTabID) { _, id in
                withAnimation { proxy.scrollTo(id) }
            }
        }
    }

    private func item(for tab: BrowserTab) -> some View {
        let isSelected = tab.id == browser.selectedTab?.id
        return HStack(spacing: 6) {
            Text(tab.displayTitle)
                .font(.subheadline)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                browser.close(tab)
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.bold())
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text("Close Tab"))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .frame(width: 200)
        .background(isSelected ? AnyShapeStyle(.background) : AnyShapeStyle(.clear),
                    in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
        .onTapGesture { browser.select(tab) }
    }
}

struct AddressBar: View {
    @Environment(BrowserModel.self) private var browser
    @Environment(AuthenticationHandler.self) private var auth
    let tab: BrowserTab
    let showSiteInfo: () -> Void

    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            if !focused {
                Button(action: showSiteInfo) {
                    Image(systemName: securityIcon)
                        .foregroundStyle(securityColor)
                        .frame(width: 24)
                }
                .accessibilityLabel(Text("Site information"))
                .disabled(tab.url == nil)
                ProfileBadge(profileID: tab.profileID)
            }
            TextField("Search or enter address", text: $text)
                .keyboardType(.webSearch)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.go)
                .focused($focused)
                .onSubmit {
                    browser.open(input: text)
                    focused = false
                }
            if focused {
                Button("Cancel") { focused = false }
            } else if tab.url != nil {
                Button {
                    tab.isLoading ? tab.stopLoading() : tab.reload()
                } label: {
                    Image(systemName: tab.isLoading ? "xmark" : "arrow.clockwise")
                }
                .accessibilityLabel(tab.isLoading ? Text("Stop") : Text("Reload"))
            }
        }
        .font(.body)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
        .onAppear { text = displayText }
        .onChange(of: tab.url) { _, _ in
            if !focused { text = displayText }
        }
        .onChange(of: browser.addressFocusRequest) { _, _ in
            focused = true
        }
        .onChange(of: focused) { _, isFocused in
            text = isFocused ? (tab.url?.absoluteString ?? "") : displayText
        }
    }

    private var displayText: String {
        guard let url = tab.url else { return "" }
        return url.host ?? url.absoluteString
    }

    private var usesClientCertificate: Bool {
        guard let hostKey = tab.hostKey else { return false }
        return auth.presentedIdentities[hostKey] != nil
    }

    private var securityIcon: String {
        guard let url = tab.url, url.scheme == "https" else {
            return tab.url == nil ? "magnifyingglass" : "lock.open.fill"
        }
        if usesClientCertificate { return "person.badge.key.fill" }
        return tab.hasOnlySecureContent ? "lock.fill" : "lock.trianglebadge.exclamationmark.fill"
    }

    private var securityColor: Color {
        guard let url = tab.url else { return .secondary }
        if url.scheme != "https" { return .orange }
        return usesClientCertificate ? .accentColor : .primary
    }
}

/// One toolbar control; composed differently for iPhone (bottom bar) and iPad (top bar).
struct ToolbarButton: View {
    enum Kind { case back, forward, share, library, newTab, tabs, menu }

    @Environment(BrowserModel.self) private var browser
    @Environment(DownloadManager.self) private var downloads
    @Environment(SiteConfigStore.self) private var siteConfig
    @Query private var bookmarks: [Bookmark]
    let kind: Kind
    let tab: BrowserTab
    @Binding var activeSheet: BrowserSheet?

    var body: some View {
        switch kind {
        case .back:
            Button { tab.goBack() } label: { Image(systemName: "chevron.backward") }
                .disabled(!tab.canGoBack)
                .accessibilityLabel(Text("Back"))
        case .forward:
            Button { tab.goForward() } label: { Image(systemName: "chevron.forward") }
                .disabled(!tab.canGoForward)
                .accessibilityLabel(Text("Forward"))
        case .share:
            if let url = tab.url {
                ShareLink(item: url) { Image(systemName: "square.and.arrow.up") }
                    .accessibilityLabel(Text("Share"))
            } else {
                Image(systemName: "square.and.arrow.up").foregroundStyle(.tertiary)
            }
        case .library:
            Button { activeSheet = .library } label: { Image(systemName: "book") }
                .accessibilityLabel(Text("Bookmarks and history"))
        case .newTab:
            Button { browser.newTab() } label: { Image(systemName: "plus") }
                .accessibilityLabel(Text("New Tab"))
        case .tabs:
            Button { activeSheet = .tabs } label: {
                ZStack {
                    Image(systemName: "square.on.square")
                    Text(verbatim: "\(browser.tabs.count)")
                        .font(.system(size: 9, weight: .bold))
                        .offset(x: -2, y: 2)
                }
            }
            .accessibilityLabel(Text("Tabs"))
        case .menu:
            menu
        }
    }

    private var isBookmarked: Bool {
        guard let urlString = tab.url?.absoluteString else { return false }
        return bookmarks.contains { $0.urlString == urlString }
    }

    private var menu: some View {
        Menu {
            Button { browser.newTab() } label: { Label("New Tab", systemImage: "plus.square.on.square") }
            if siteConfig.isActive && !siteConfig.profiles.isEmpty {
                Menu {
                    ForEach(siteConfig.profiles) { profile in
                        Button(profile.name) { browser.newTab(profileID: profile.id) }
                    }
                } label: {
                    Label("New Tab in Profile", systemImage: "person.crop.square")
                }
            }
            if tab.url != nil {
                Button { browser.toggleBookmark(for: tab) } label: {
                    if isBookmarked {
                        Label("Remove Bookmark", systemImage: "bookmark.slash")
                    } else {
                        Label("Add Bookmark", systemImage: "bookmark")
                    }
                }
            }
            Divider()
            Button { activeSheet = .certificates } label: {
                Label("Certificates", systemImage: "person.badge.key")
            }
            Button { activeSheet = .downloads } label: {
                if downloads.activeCount > 0 {
                    Label("Downloads (\(downloads.activeCount))", systemImage: "arrow.down.circle")
                } else {
                    Label("Downloads", systemImage: "arrow.down.circle")
                }
            }
            Button { activeSheet = .settings } label: { Label("Settings", systemImage: "gear") }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .accessibilityLabel(Text("More"))
    }
}
