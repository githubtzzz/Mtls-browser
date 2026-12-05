import Foundation
import Observation
import SwiftData

/// Wires the app's long-lived services together.
@MainActor
final class AppEnvironment {
    let container: ModelContainer
    let store: CertificateStore
    let siteConfig: SiteConfigStore
    let appLock: AppLock
    let prompts: CertificatePromptCenter
    let authHandler: AuthenticationHandler
    let downloads: DownloadManager
    let settings: BrowserSettings
    let browser: BrowserModel
    let importer: ImportCoordinator
    let purchases: PurchaseManager
    let sync: SyncService
    let expiry: ExpiryNotifier

    init(uiTesting: Bool = false) {
        let inMemory = uiTesting
        container = PersistenceSchema.makeContainer(inMemory: inMemory)

        // UI tests never talk to StoreKit; "-uiTestingPro" shows the Pro state.
        purchases = uiTesting
            ? PurchaseManager(forcedPro: ProcessInfo.processInfo.arguments.contains("-uiTestingPro"))
            : PurchaseManager()
        if !uiTesting {
            purchases.reminder = TrialReminder()
        }

        store = CertificateStore(context: container.mainContext)
        siteConfig = SiteConfigStore(context: container.mainContext)
        store.isUnlimited = purchases.isPro
        siteConfig.isActive = purchases.isPro

        appLock = AppLock(forceDisabled: uiTesting)
        prompts = CertificatePromptCenter()
        authHandler = AuthenticationHandler(store: store, siteConfig: siteConfig, prompts: prompts, appLock: appLock)
        downloads = DownloadManager(authHandler: authHandler)
        settings = BrowserSettings()
        browser = BrowserModel(authHandler: authHandler, downloads: downloads, settings: settings,
                               siteConfig: siteConfig, context: container.mainContext)
        importer = ImportCoordinator(store: store, purchases: purchases)
        sync = SyncService(settings: settings, siteConfig: siteConfig, store: store,
                           kvs: uiTesting ? nil : .default)
        expiry = ExpiryNotifier()

        downloads.onImportableDownload = { [weak importer] url in
            importer?.handle(url: url)
        }
        downloads.profileForDownload = { [weak browser] download in
            browser?.tabs.first { $0.webView === download.webView }?.profileID
        }

        // Pro on/off: certificate locking, rules and profiles, sync.
        sync.isPro = purchases.isPro
        purchases.onProChange = { [weak store, weak siteConfig, weak sync] isPro in
            if store?.isUnlimited != isPro { store?.isUnlimited = isPro }
            if siteConfig?.isActive != isPro { siteConfig?.isActive = isPro }
            if sync?.isPro != isPro { sync?.isPro = isPro }
        }

        // Local changes go to iCloud; remote profile deletions remove the website data.
        store.onMetadataChange = { [weak sync] in sync?.localDidChange() }
        siteConfig.onChange = { [weak sync] in sync?.localDidChange() }
        settings.onChange = { [weak sync] in sync?.localDidChange() }
        sync.onProfilesRemoved = { [weak browser] ids in
            Task { await browser?.removeProfileData(ids) }
        }
        sync.activate()
    }
}
