import Foundation
import Security

enum KeychainError: LocalizedError {
    case status(OSStatus)

    var errorDescription: String? {
        switch self {
        case .status(let status):
            let message = SecCopyErrorMessageString(status, nil) as String? ?? ""
            return String(localized: "Keychain error \(Int(status)): \(message)")
        }
    }
}

/// Thin wrapper around the app's private keychain.
/// Items are stored "when unlocked, this device only": no iCloud sync, no backup restore to other devices.
enum IdentityKeychain {
    static let accessibility = kSecAttrAccessibleWhenUnlockedThisDeviceOnly

    static func add(_ identity: SecIdentity, label: String) throws {
        let query: [String: Any] = [
            kSecValueRef as String: identity,
            kSecAttrLabel as String: label,
            kSecAttrAccessible as String: accessibility,
        ]
        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess || status == errSecDuplicateItem else {
            throw KeychainError.status(status)
        }
    }

    static func allIdentities() throws -> [SecIdentity] {
        let query: [String: Any] = [
            kSecClass as String: kSecClassIdentity,
            kSecMatchLimit as String: kSecMatchLimitAll,
            kSecReturnRef as String: true,
        ]
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            return (result as? [SecIdentity]) ?? []
        case errSecItemNotFound:
            return []
        default:
            throw KeychainError.status(status)
        }
    }

    /// Deletes the certificate and – unless another identity still uses it – the private key.
    static func delete(_ identity: SecIdentity) throws {
        var certificate: SecCertificate?
        var privateKey: SecKey?
        SecIdentityCopyCertificate(identity, &certificate)
        SecIdentityCopyPrivateKey(identity, &privateKey)

        if let certificate {
            let status = SecItemDelete([
                kSecClass as String: kSecClassCertificate,
                kSecValueRef as String: certificate,
            ] as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else {
                throw KeychainError.status(status)
            }
        }

        guard let privateKey else { return }
        let keyFingerprint = publicKeyData(of: privateKey)
        let stillUsed = try allIdentities().contains { other in
            var otherKey: SecKey?
            SecIdentityCopyPrivateKey(other, &otherKey)
            return otherKey.flatMap(publicKeyData(of:)) == keyFingerprint
        }
        if !stillUsed {
            let status = SecItemDelete([
                kSecClass as String: kSecClassKey,
                kSecValueRef as String: privateKey,
            ] as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else {
                throw KeychainError.status(status)
            }
        }
    }

    private static func publicKeyData(of privateKey: SecKey) -> Data? {
        guard let publicKey = SecKeyCopyPublicKey(privateKey) else { return nil }
        return SecKeyCopyExternalRepresentation(publicKey, nil) as Data?
    }

    static func keySizeInBits(of identity: SecIdentity) -> Int? {
        var privateKey: SecKey?
        SecIdentityCopyPrivateKey(identity, &privateKey)
        guard let privateKey,
              let attributes = SecKeyCopyAttributes(privateKey) as? [String: Any] else { return nil }
        return attributes[kSecAttrKeySizeInBits as String] as? Int
    }
}
