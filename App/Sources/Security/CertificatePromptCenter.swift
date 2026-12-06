import Foundation
import Observation

enum CertificateDecision: Equatable {
    case use(fingerprint: String, remember: Bool)
    case noCertificate
    case cancel
}

struct CertificateRequest: Identifiable {
    let id = UUID()
    let hostKey: String
    let matching: [ClientIdentity]
    let others: [ClientIdentity]
    fileprivate let continuation: CheckedContinuation<CertificateDecision, Never>
}

/// Queues certificate selection prompts and presents them one at a time.
@MainActor
@Observable
final class CertificatePromptCenter {
    private(set) var current: CertificateRequest?
    @ObservationIgnored private var queue: [CertificateRequest] = []

    func ask(hostKey: String, matching: [ClientIdentity], others: [ClientIdentity]) async -> CertificateDecision {
        await withCheckedContinuation { continuation in
            queue.append(CertificateRequest(hostKey: hostKey, matching: matching, others: others,
                                            continuation: continuation))
            presentNextIfIdle()
        }
    }

    /// - Parameter requestID: the request the answer belongs to; a late or repeated
    ///   answer from an already dismissed picker is ignored.
    func resolve(_ decision: CertificateDecision, for requestID: UUID? = nil) {
        guard let request = current, requestID == nil || requestID == request.id else { return }
        current = nil
        request.continuation.resume(returning: decision)
        presentNextIfIdle()
    }

    private func presentNextIfIdle() {
        guard current == nil, !queue.isEmpty else { return }
        current = queue.removeFirst()
    }
}
