import SwiftUI

struct RootView: View {
    @Environment(AppLock.self) private var appLock
    @Environment(BrowserModel.self) private var browser
    @Environment(CertificateStore.self) private var store
    @Environment(CertificatePromptCenter.self) private var prompts
    @Environment(ImportCoordinator.self) private var importer
    @Environment(PurchaseManager.self) private var purchases
    @Environment(ExpiryNotifier.self) private var expiry
    @Environment(SyncService.self) private var sync
    @Environment(\.scenePhase) private var scenePhase

    @State private var overlay = OverlayWindow()
    @State private var importController: UIViewController?
    /// True from entering the background until the app is active again. The privacy
    /// cover follows this instead of `.inactive`: AutoFill, passkey and Face ID sheets
    /// make the scene inactive mid-touch, and adding a window then crashes UIKit's
    /// gesture handling.
    @State private var wasInBackground = false

    var body: some View {
        BrowserView()
            .onOpenURL { url in
                if url.isFileURL {
                    importer.handle(url: url)
                } else {
                    browser.open(url, inNewTab: true)
                }
            }
            .onAppear {
                updateOverlay()
                Task { await appLock.authenticate() }
            }
            .onChange(of: scenePhase) { _, phase in
                switch phase {
                case .background:
                    wasInBackground = true
                    appLock.lock()
                    browser.saveTabs()
                case .active:
                    wasInBackground = false
                    purchases.updateState()
                    // Hardware keys may have been added in the smart card extension meanwhile.
                    store.reload()
                    sync.syncNow()
                    updateExpiryReminders()
                    Task { await appLock.authenticate() }
                default:
                    break
                }
                updateOverlay()
            }
            .onChange(of: appLock.isLocked) { _, _ in updateOverlay() }
            .onChange(of: prompts.current?.id) { _, _ in presentCertificatePrompt() }
            .onChange(of: importer.pending?.id) { _, _ in presentImport() }
            .onChange(of: importer.paywall) { _, _ in presentPaywall() }
            .onChange(of: store.identities.map(\.id)) { _, _ in updateExpiryReminders() }
            .onChange(of: purchases.isPro) { _, _ in updateExpiryReminders() }
            .onChange(of: expiry.isEnabled) { _, _ in updateExpiryReminders() }
            .onChange(of: importer.resultMessage) { _, message in
                guard let message else { return }
                Task {
                    await DialogPresenter.alert(title: nil, message: message)
                    importer.resultMessage = nil
                }
            }
    }

    private func updateOverlay() {
        let cover = appLock.isLocked || wasInBackground
        if cover {
            if !overlay.isVisible {
                overlay.show(LockView().environment(appLock))
            }
        } else {
            overlay.hide()
        }
    }

    private func presentCertificatePrompt() {
        guard let request = prompts.current else { return }
        var controller: UIViewController?
        let picker = CertificatePickerView(request: request) { decision in
            controller?.dismiss(animated: true)
            controller = nil
            prompts.resolve(decision, for: request.id)
        }
        controller = ModalPresenter.present(picker, modal: true)
        if controller == nil {
            // Resolve after this update pass instead of re-entering onChange.
            Task { @MainActor in prompts.resolve(.cancel, for: request.id) }
        }
    }

    private func updateExpiryReminders() {
        let identities = store.identities
        let isPro = purchases.isPro
        Task { await expiry.update(identities: identities, isPro: isPro) }
    }

    private func presentPaywall() {
        guard let reason = importer.paywall else { return }
        var controller: UIViewController?
        let paywall = PaywallView(reason: reason) {
            controller?.dismiss(animated: true)
            importer.paywall = nil
        }
        .environment(purchases)
        controller = ModalPresenter.present(paywall, modal: true, largeOnly: true)
        if controller == nil {
            importer.paywall = nil
        }
    }

    private func presentImport() {
        importController?.dismiss(animated: true)
        importController = nil
        guard let pending = importer.pending else { return }
        let sheet = ImportSheet(pending: pending)
            .environment(importer)
        importController = ModalPresenter.present(sheet, modal: true)
    }
}
