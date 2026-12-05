import SwiftUI
import UIKit

/// Presents SwiftUI views from UIKit, on top of whatever is currently shown
/// (works even while another sheet is open – SwiftUI's `.sheet` would not).
@MainActor
enum ModalPresenter {
    @discardableResult
    static func present<Content: View>(_ content: Content, modal: Bool = true,
                                       largeOnly: Bool = false) -> UIViewController? {
        guard let presenter = DialogPresenter.topViewController() else { return nil }
        let host = UIHostingController(rootView: content)
        host.isModalInPresentation = modal
        if let sheet = host.sheetPresentationController {
            sheet.detents = largeOnly ? [.large()] : [.medium(), .large()]
            sheet.prefersGrabberVisible = true
        }
        presenter.present(host, animated: true)
        return host
    }
}

/// A window above the app's main window, used for the lock screen and the
/// app-switcher privacy cover so they also hide open sheets.
@MainActor
final class OverlayWindow {
    private var window: UIWindow?

    var isVisible: Bool { window != nil }

    func show<Content: View>(_ content: Content) {
        guard window == nil else { return }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive })
            ?? scenes.first(where: { $0.activationState == .foregroundInactive })
            ?? scenes.first else { return }
        let window = UIWindow(windowScene: scene)
        window.windowLevel = .alert + 1
        let host = UIHostingController(rootView: content)
        host.view.backgroundColor = .clear
        window.rootViewController = host
        window.isHidden = false
        self.window = window
    }

    func hide() {
        window?.isHidden = true
        window = nil
    }
}
