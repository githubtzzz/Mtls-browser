import Foundation
import LocalAuthentication
import Observation

/// Face ID / passcode lock for the whole app. While locked, no private key is handed to WebKit.
@MainActor
@Observable
final class AppLock {
    static let enabledKey = "appLockEnabled"

    private(set) var isLocked: Bool
    private(set) var isAuthenticating = false
    private(set) var lastError: String?

    var isEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: Self.enabledKey)
            if !isEnabled { unlock() }
        }
    }

    @ObservationIgnored private var waiters: [CheckedContinuation<Void, Never>] = []

    /// - Parameter forceDisabled: used for UI tests, where no passcode prompt can be answered.
    init(forceDisabled: Bool = false) {
        let defaults = UserDefaults.standard
        defaults.register(defaults: [Self.enabledKey: true])
        let enabled = !forceDisabled && defaults.bool(forKey: Self.enabledKey)
        isEnabled = enabled
        isLocked = enabled
    }

    /// Name of the available biometry for UI texts.
    var biometryName: String {
        let context = LAContext()
        _ = context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        switch context.biometryType {
        case .faceID: return "Face ID"
        case .touchID: return "Touch ID"
        case .opticID: return "Optic ID"
        default: return String(localized: "Device passcode")
        }
    }

    func lock() {
        guard isEnabled else { return }
        isLocked = true
    }

    func authenticate() async {
        guard isLocked, !isAuthenticating else { return }
        isAuthenticating = true
        defer { isAuthenticating = false }

        let context = LAContext()
        var error: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &error) else {
            // No passcode set (or simulator): nothing to authenticate against.
            lastError = error?.localizedDescription
            unlock()
            return
        }
        do {
            let reason = String(localized: "Unlock to access your client certificates.")
            if try await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason) {
                lastError = nil
                unlock()
            }
        } catch {
            lastError = error.localizedDescription
        }
    }

    /// Suspends until the app is unlocked. Returns immediately if the lock is disabled.
    func waitUntilUnlocked() async {
        guard isLocked else { return }
        await withCheckedContinuation { continuation in
            waiters.append(continuation)
        }
    }

    private func unlock() {
        isLocked = false
        let pending = waiters
        waiters.removeAll()
        pending.forEach { $0.resume() }
    }
}
