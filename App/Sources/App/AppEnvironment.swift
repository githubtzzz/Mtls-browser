import Foundation
import Observation
import SwiftData

/// Wires the app's long-lived services together.
@MainActor
final class AppEnvironment {
    let container: ModelContainer
    let store: CertificateStore
    let appLock: AppLock
    let prompts: CertificatePromptCenter
    let authHandler: AuthenticationHandler
    let downloads: DownloadManager
    let settings: BrowserSettings
    let browser: BrowserModel
    let importer: ImportCoordinator
    let purchases: PurchaseManager

    init(uiTesting: Bool = false) {
        let inMemory = uiTesting
        container = PersistenceSchema.makeContainer(inMemory: inMemory)
        store = CertificateStore(context: container.mainContext)
        appLock = AppLock(forceDisabled: uiTesting)
        prompts = CertificatePromptCenter()
        authHandler = AuthenticationHandler(store: store, prompts: prompts, appLock: appLock)
        downloads = DownloadManager(authHandler: authHandler)
        settings = BrowserSettings()
        browser = BrowserModel(authHandler: authHandler, downloads: downloads, settings: settings,
                               context: container.mainContext)
        // UI tests never talk to StoreKit; "-uiTestingPro" shows the Pro state.
        purchases = uiTesting
            ? PurchaseManager(forcedPro: ProcessInfo.processInfo.arguments.contains("-uiTestingPro"))
            : PurchaseManager()
        if !uiTesting {
            purchases.reminder = TrialReminder()
        }
        importer = ImportCoordinator(store: store, purchases: purchases)
        store.isUnlimited = purchases.isPro
        purchases.onProChange = { [weak store] isPro in
            if store?.isUnlimited != isPro { store?.isUnlimited = isPro }
        }
        downloads.onImportableDownload = { [weak importer] url in
            importer?.handle(url: url)
        }
    }
}
