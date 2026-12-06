import Foundation
import Observation
@preconcurrency import Security

/// Answers TLS authentication challenges coming from WebKit (page loads and downloads):
/// - client certificate requests are answered from the app's certificate store,
/// - server trust is evaluated against system roots plus the app's own trust anchors.
@MainActor
@Observable
final class AuthenticationHandler {
    /// Which identity was presented per host in this app session (for the site info UI).
    private(set) var presentedIdentities: [String: String] = [:]

    @ObservationIgnored private let store: CertificateStore
    @ObservationIgnored private let siteConfig: SiteConfigStore
    @ObservationIgnored private let prompts: CertificatePromptCenter
    @ObservationIgnored private let appLock: AppLock
    /// Per-session decisions (not persisted): fingerprint, or nil for "no certificate".
    @ObservationIgnored private var sessionDecisions: [String: String?] = [:]
    /// Coalesces parallel challenges (sub-resources) for the same host into one prompt.
    @ObservationIgnored private var pending: [String: Task<CertificateDecision, Never>] = [:]

    init(store: CertificateStore, siteConfig: SiteConfigStore, prompts: CertificatePromptCenter, appLock: AppLock) {
        self.store = store
        self.siteConfig = siteConfig
        self.prompts = prompts
        self.appLock = appLock
    }

    /// - Parameter profileID: the tab's Pro profile, if any.
    func handle(_ challenge: URLAuthenticationChallenge,
                profileID: UUID? = nil) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        switch challenge.protectionSpace.authenticationMethod {
        case NSURLAuthenticationMethodClientCertificate:
            return await handleClientCertificate(challenge, profileID: profileID)
        case NSURLAuthenticationMethodServerTrust:
            return await handleServerTrust(challenge)
        default:
            return (.performDefaultHandling, nil)
        }
    }

    /// Forget the per-session choice for a host so the next connection asks again.
    func resetSession(forHost hostKey: String) {
        sessionDecisions.removeValue(forKey: hostKey)
        presentedIdentities.removeValue(forKey: hostKey)
    }

    func resetAllSessions() {
        sessionDecisions.removeAll()
        presentedIdentities.removeAll()
    }

    // MARK: - Client certificates

    private func handleClientCertificate(_ challenge: URLAuthenticationChallenge, profileID: UUID?)
        async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        let space = challenge.protectionSpace
        let hostKey = HostKey.make(host: space.host, port: space.port)

        await appLock.waitUntilUnlocked()

        // Pro: the profile's certificate, then the most specific site rule.
        switch siteConfig.resolve(hostKey: hostKey, profileID: profileID) {
        case .use(let fingerprint):
            if let identity = store.usableIdentity(withFingerprint: fingerprint) {
                return present(identity, for: hostKey)
            }
            // Deleted or locked: fall back to the normal flow.
        case .noCertificate:
            return (.performDefaultHandling, nil)
        case nil:
            break
        }

        if let bound = store.usableBoundIdentity(forHost: hostKey) {
            return present(bound, for: hostKey)
        }
        if let decision = sessionDecisions[hostKey] {
            if let fingerprint = decision, let identity = store.usableIdentity(withFingerprint: fingerprint) {
                return present(identity, for: hostKey)
            }
            if decision == nil {
                return (.performDefaultHandling, nil)
            }
        }
        guard !store.usableIdentities.isEmpty else {
            return (.performDefaultHandling, nil)
        }

        let decision: CertificateDecision
        if let running = pending[hostKey] {
            decision = await running.value
        } else {
            let split = IdentityMatcher.partition(store.usableIdentities, acceptedIssuers: space.distinguishedNames ?? [])
            let task = Task { @MainActor in
                await self.prompts.ask(hostKey: hostKey, matching: split.matching, others: split.others)
            }
            pending[hostKey] = task
            decision = await task.value
            pending[hostKey] = nil
            record(decision, for: hostKey)
        }

        switch decision {
        case .use(let fingerprint, _):
            guard let identity = store.usableIdentity(withFingerprint: fingerprint) else {
                return (.performDefaultHandling, nil)
            }
            return present(identity, for: hostKey)
        case .noCertificate:
            return (.performDefaultHandling, nil)
        case .cancel:
            return (.cancelAuthenticationChallenge, nil)
        }
    }

    private func record(_ decision: CertificateDecision, for hostKey: String) {
        switch decision {
        case .use(let fingerprint, let remember):
            if remember, let identity = store.identity(withFingerprint: fingerprint) {
                store.bind(host: hostKey, to: identity)
            } else {
                sessionDecisions[hostKey] = .some(fingerprint)
            }
        case .noCertificate:
            sessionDecisions[hostKey] = .some(nil)
        case .cancel:
            break
        }
    }

    private func present(_ identity: ClientIdentity, for hostKey: String)
        -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        presentedIdentities[hostKey] = identity.id
        return (.useCredential, identity.credential())
    }

    // MARK: - Server trust

    private func handleServerTrust(_ challenge: URLAuthenticationChallenge)
        async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        let anchors = store.anchorCertificates
        guard !anchors.isEmpty, let trust = challenge.protectionSpace.serverTrust else {
            return (.performDefaultHandling, nil)
        }
        if await ServerTrustEvaluator.evaluate(trust, additionalAnchors: anchors) {
            return (.useCredential, URLCredential(trust: trust))
        }
        // Let WebKit fail with its regular error (shown on our error page).
        return (.performDefaultHandling, nil)
    }
}

enum ServerTrustEvaluator {
    /// Evaluates `trust` against the system roots plus `additionalAnchors`.
    /// Hostname and validity checks of the default SSL policy stay in place.
    static func evaluate(_ trust: SecTrust, additionalAnchors: [SecCertificate]) async -> Bool {
        guard SecTrustSetAnchorCertificates(trust, additionalAnchors as CFArray) == errSecSuccess,
              SecTrustSetAnchorCertificatesOnly(trust, false) == errSecSuccess else {
            return false
        }
        return await withCheckedContinuation { continuation in
            // Resume exactly once: a double resume of a checked continuation traps.
            let once = ResumeOnce(continuation)
            let queue = DispatchQueue(label: "app.mutls.trust-evaluation")
            queue.async {
                let status = SecTrustEvaluateAsyncWithError(trust, queue) { _, trusted, _ in
                    once.resume(trusted)
                }
                if status != errSecSuccess {
                    once.resume(false)
                }
            }
        }
    }
}

/// Thread-safe wrapper that forwards only the first result to a continuation.
final class ResumeOnce<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Value, Never>?

    init(_ continuation: CheckedContinuation<Value, Never>) {
        self.continuation = continuation
    }

    func resume(_ value: Value) {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume(returning: value)
    }
}
