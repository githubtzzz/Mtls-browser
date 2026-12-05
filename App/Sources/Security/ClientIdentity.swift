import Foundation
import Security

/// A client identity (certificate + private key) available for TLS client authentication.
struct ClientIdentity: Identifiable {
    var id: String { certificate.fingerprint }
    let identity: SecIdentity
    let certificate: X509Certificate
    let displayName: String
    /// Intermediate certificates sent with the leaf.
    let chain: [SecCertificate]
    let importedAt: Date
    /// Stored in the iCloud Keychain instead of this device only (Pro, opt-in).
    var isSynchronized = false
    /// Set for identities on a hardware token (YubiKey/PIV via CryptoTokenKit).
    var tokenID: String?

    var isHardware: Bool { tokenID != nil }

    var chainCertificates: [X509Certificate] {
        chain.compactMap { try? X509Certificate(der: SecCertificateCopyData($0) as Data) }
    }

    func credential() -> URLCredential {
        // `.none`: WebKit asks again for every new connection. Our handler answers from the
        // remembered binding without prompting, so changing a binding takes effect quickly.
        URLCredential(identity: identity, certificates: chain.isEmpty ? nil : chain, persistence: .none)
    }
}

/// An app-specific trust anchor (CA certificate).
struct TrustAnchor: Identifiable {
    var id: String { certificate.fingerprint }
    let secCertificate: SecCertificate
    let certificate: X509Certificate
    let importedAt: Date
}

/// Matches identities against the CA list from a TLS CertificateRequest.
enum IdentityMatcher {
    /// - Parameter acceptedIssuers: DER encoded distinguished names from
    ///   `URLProtectionSpace.distinguishedNames`. Empty means "any CA".
    static func matches(_ identity: ClientIdentity, acceptedIssuers: [Data]) -> Bool {
        guard !acceptedIssuers.isEmpty else { return true }
        let names = acceptedIssuers.compactMap { try? X509Name(der: $0) }
        // The server may name the issuing CA or any CA further up the chain.
        let candidates = [identity.certificate] + identity.chainCertificates
        let issuerNames = candidates.map(\.issuer) + candidates.dropFirst().map(\.subject)
        return issuerNames.contains { issuer in
            names.contains { issuer.isEquivalent(to: $0) }
        }
    }

    /// Splits identities into those the server accepts and the rest.
    static func partition(_ identities: [ClientIdentity], acceptedIssuers: [Data])
        -> (matching: [ClientIdentity], others: [ClientIdentity]) {
        var matching: [ClientIdentity] = []
        var others: [ClientIdentity] = []
        for identity in identities {
            if matches(identity, acceptedIssuers: acceptedIssuers) && identity.certificate.allowsClientAuth {
                matching.append(identity)
            } else {
                others.append(identity)
            }
        }
        return (matching, others)
    }
}

/// Key under which host decisions are stored: "host" or "host:port" for non-default ports.
enum HostKey {
    static func make(host: String, port: Int) -> String {
        let host = host.lowercased()
        return (port == 443 || port == 0) ? host : "\(host):\(port)"
    }

    static func make(url: URL) -> String? {
        guard let host = url.host else { return nil }
        return make(host: host, port: url.port ?? (url.scheme == "http" ? 80 : 443))
    }
}
