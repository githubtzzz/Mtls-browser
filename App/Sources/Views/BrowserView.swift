import SwiftData
import SwiftUI

enum BrowserSheet: String, Identifiable {
    case tabs, library, certificates, downloads, settings, siteInfo
    var id: String { rawValue }
}

struct BrowserView: View {
    @Environment(BrowserModel.self) private var browser
    @State private var activeSheet: BrowserSheet?

    var body: some View {
        VStack(spacing: 0) {
            if let tab = browser.selectedTab {
                AddressBar(tab: tab) { activeSheet = .siteInfo }
                    .id(tab.id)
                ZStack {
                    WebViewContainer(tab: tab)
                    if tab.url == nil && tab.loadError == nil {
                        StartPageView { activeSheet = .certificates }
                    }
                    if let error = tab.loadError {
                        ErrorPageView(tab: tab, error: error) { activeSheet = .certificates }
                    }
                }
                BrowserToolbar(tab: tab, activeSheet: $activeSheet)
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
}

struct AddressBar: View {
    @Environment(BrowserModel.self) private var browser
    @Environment(AuthenticationHandler.self) private var auth
    let tab: BrowserTab
    let showSiteInfo: () -> Void

    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                if !focused {
                    Button(action: showSiteInfo) {
                        Image(systemName: securityIcon)
                            .foregroundStyle(securityColor)
                            .frame(width: 24)
                    }
                    .accessibilityLabel(Text("Site information"))
                    .disabled(tab.url == nil)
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
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)

            ProgressView(value: tab.isLoading ? tab.progress : 0)
                .progressViewStyle(.linear)
                .opacity(tab.isLoading ? 1 : 0)
        }
        .background(.bar)
        .onAppear { text = displayText }
        .onChange(of: tab.url) { _, _ in
            if !focused { text = displayText }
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

struct BrowserToolbar: View {
    @Environment(BrowserModel.self) private var browser
    @Environment(DownloadManager.self) private var downloads
    @Query private var bookmarks: [Bookmark]
    let tab: BrowserTab
    @Binding var activeSheet: BrowserSheet?

    var body: some View {
        HStack {
            Button { tab.goBack() } label: { Image(systemName: "chevron.backward") }
                .disabled(!tab.canGoBack)
                .accessibilityLabel(Text("Back"))
            Spacer()
            Button { tab.goForward() } label: { Image(systemName: "chevron.forward") }
                .disabled(!tab.canGoForward)
                .accessibilityLabel(Text("Forward"))
            Spacer()
            if let url = tab.url {
                ShareLink(item: url) { Image(systemName: "square.and.arrow.up") }
            } else {
                Image(systemName: "square.and.arrow.up").foregroundStyle(.tertiary)
            }
            Spacer()
            Button { activeSheet = .library } label: { Image(systemName: "book") }
                .accessibilityLabel(Text("Bookmarks and history"))
            Spacer()
            Button { activeSheet = .tabs } label: {
                ZStack {
                    Image(systemName: "square.on.square")
                    Text(verbatim: "\(browser.tabs.count)")
                        .font(.system(size: 9, weight: .bold))
                        .offset(x: -2, y: 2)
                }
            }
            .accessibilityLabel(Text("Tabs"))
            Spacer()
            menu
        }
        .font(.title3)
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(.bar)
    }

    private var isBookmarked: Bool {
        guard let urlString = tab.url?.absoluteString else { return false }
        return bookmarks.contains { $0.urlString == urlString }
    }

    private var menu: some View {
        Menu {
            Button { browser.newTab() } label: { Label("New Tab", systemImage: "plus.square.on.square") }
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
