import Foundation
import Observation
import UIKit
import WebKit

/// One browser tab, owning its WKWebView and mirroring its state for SwiftUI.
@MainActor
@Observable
final class BrowserTab: NSObject, Identifiable {
    let id = UUID()
    let webView: WKWebView
    /// Pro profile (own cookies and website data); nil = default.
    let profileID: UUID?

    private(set) var title = ""
    private(set) var url: URL?
    private(set) var canGoBack = false
    private(set) var canGoForward = false
    private(set) var isLoading = false
    private(set) var progress: Double = 0
    private(set) var hasOnlySecureContent = false
    var loadError: LoadError?

    @ObservationIgnored weak var browser: BrowserModel?
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []

    init(configuration: WKWebViewConfiguration, browser: BrowserModel, profileID: UUID? = nil) {
        webView = WKWebView(frame: .zero, configuration: configuration)
        self.profileID = profileID
        self.browser = browser
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        webView.allowsLinkPreview = true
        #if DEBUG
        webView.isInspectable = true
        #endif
        observeWebView()
    }

    var displayTitle: String {
        if !title.isEmpty { return title }
        if let host = url?.host { return host }
        return String(localized: "New Tab")
    }

    var hostKey: String? { url.flatMap(HostKey.make(url:)) }

    // MARK: - Navigation

    func load(_ url: URL) {
        loadError = nil
        self.url = url
        webView.load(URLRequest(url: url))
    }

    func goBack() { webView.goBack() }
    func goForward() { webView.goForward() }

    func reload() {
        if let failed = loadError?.url {
            load(failed)
        } else {
            webView.reload()
        }
    }

    func stopLoading() { webView.stopLoading() }

    private func observeWebView() {
        observations = [
            webView.observe(\.title, options: [.initial, .new]) { [weak self] webView, _ in
                Self.onMain { self?.title = webView.title ?? "" }
            },
            webView.observe(\.url, options: [.initial, .new]) { [weak self] webView, _ in
                Self.onMain {
                    if let url = webView.url { self?.url = url }
                }
            },
            webView.observe(\.canGoBack, options: [.initial, .new]) { [weak self] webView, _ in
                Self.onMain { self?.canGoBack = webView.canGoBack }
            },
            webView.observe(\.canGoForward, options: [.initial, .new]) { [weak self] webView, _ in
                Self.onMain { self?.canGoForward = webView.canGoForward }
            },
            webView.observe(\.isLoading, options: [.initial, .new]) { [weak self] webView, _ in
                Self.onMain { self?.isLoading = webView.isLoading }
            },
            webView.observe(\.estimatedProgress, options: [.initial, .new]) { [weak self] webView, _ in
                Self.onMain { self?.progress = webView.estimatedProgress }
            },
            webView.observe(\.hasOnlySecureContent, options: [.initial, .new]) { [weak self] webView, _ in
                Self.onMain { self?.hasOnlySecureContent = webView.hasOnlySecureContent }
            },
        ]
    }

    /// KVO normally fires on the main thread; if WebKit ever reports from elsewhere,
    /// hop over instead of trapping in `MainActor.assumeIsolated`.
    private nonisolated static func onMain(_ body: @escaping @MainActor () -> Void) {
        if Thread.isMainThread {
            MainActor.assumeIsolated(body)
        } else {
            DispatchQueue.main.async { MainActor.assumeIsolated(body) }
        }
    }

    private func handle(_ error: Error) {
        let error = error as NSError
        if error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled { return }
        // 102 = frame load interrupted (e.g. the response became a download)
        if error.domain == "WebKitErrorDomain" && error.code == 102 { return }
        let failingURL = (error.userInfo[NSURLErrorFailingURLErrorKey] as? URL) ?? webView.url
        loadError = LoadError(url: failingURL, error: error)
        if let failingURL { url = failingURL }
    }
}

// MARK: - WKNavigationDelegate

extension BrowserTab: WKNavigationDelegate {
    private static let webSchemes: Set<String> = ["http", "https", "about", "data", "blob", "file"]
    private static let downloadMIMETypes: Set<String> = [
        "application/x-pkcs12", "application/pkcs12",
        "application/x-x509-ca-cert", "application/x-x509-user-cert", "application/pkix-cert",
    ]

    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        decisionHandler(policy(for: navigationAction))
    }

    private func policy(for navigationAction: WKNavigationAction) -> WKNavigationActionPolicy {
        if navigationAction.shouldPerformDownload {
            return .download
        }
        guard let url = navigationAction.request.url, let scheme = url.scheme?.lowercased() else {
            return .allow
        }
        if Self.webSchemes.contains(scheme) {
            return .allow
        }
        // mailto:, tel:, maps, App Store … – only on explicit link taps.
        if navigationAction.navigationType == .linkActivated {
            UIApplication.shared.open(url)
        }
        return .cancel
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        decisionHandler(policy(for: navigationResponse))
    }

    private func policy(for navigationResponse: WKNavigationResponse) -> WKNavigationResponsePolicy {
        if let response = navigationResponse.response as? HTTPURLResponse,
           let disposition = response.value(forHTTPHeaderField: "Content-Disposition"),
           disposition.lowercased().hasPrefix("attachment") {
            return .download
        }
        if let mimeType = navigationResponse.response.mimeType?.lowercased(),
           Self.downloadMIMETypes.contains(mimeType) {
            return .download
        }
        if let ext = navigationResponse.response.url?.pathExtension.lowercased(), ["p12", "pfx"].contains(ext) {
            return .download
        }
        return navigationResponse.canShowMIMEType ? .allow : .download
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        browser?.downloads.track(download)
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        browser?.downloads.track(download)
    }

    func webView(_ webView: WKWebView, didReceive challenge: URLAuthenticationChallenge,
                 completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard let handler = browser?.authHandler else {
            completionHandler(.performDefaultHandling, nil)
            return
        }
        Task { @MainActor in
            let (disposition, credential) = await handler.handle(challenge, profileID: self.profileID)
            completionHandler(disposition, credential)
        }
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        loadError = nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if let url = webView.url {
            browser?.recordVisit(title: webView.title ?? "", url: url)
        }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        handle(error)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        handle(error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        webView.reload()
    }
}

// MARK: - WKUIDelegate

extension BrowserTab: WKUIDelegate {
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        browser?.openTab(configuration: configuration, profileID: profileID).webView
    }

    func webViewDidClose(_ webView: WKWebView) {
        browser?.close(self)
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        Task { @MainActor in
            await DialogPresenter.alert(title: frame.securityOrigin.host, message: message)
            completionHandler()
        }
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        Task { @MainActor in
            completionHandler(await DialogPresenter.confirm(title: frame.securityOrigin.host, message: message))
        }
    }

    func webView(_ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String,
                 defaultText: String?, initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (String?) -> Void) {
        Task { @MainActor in
            completionHandler(await DialogPresenter.prompt(title: frame.securityOrigin.host, message: prompt,
                                                           defaultText: defaultText))
        }
    }
}
