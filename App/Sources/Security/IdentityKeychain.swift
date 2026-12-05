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
/// Pro users can opt in per certificate to the iCloud Keychain (end-to-end encrypted, `WhenUnlocked`).
enum IdentityKeychain {
    static let accessibility = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
    static let synchronizedAccessibility = kSecAttrAccessibleWhenUnlocked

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
            kSecAttrSynchronizable as String: kSecAttrSynchronizableAny,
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
                kSecAttrSynchronizable as String: kSecAttrSynchronizableAny,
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
                kSecAttrSynchronizable as String: kSecAttrSynchronizableAny,
            ] as CFDictionary)
            guard status == errSecSuccess || status == errSecItemNotFound else {
                throw KeychainError.status(status)
            }
        }
    }

    /// DER of all certificates stored in the iCloud Keychain by this app.
    static func synchronizedCertificateDER() -> Set<Data> {
        let query: [String: Any] = [
            kSecClass as String: kSecClassCertificate,
            kSecMatchLimit as String: kSecMatchLimitAll,
            kSecReturnData as String: true,
            kSecAttrSynchronizable as String: true,
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return [] }
        return Set((result as? [Data]) ?? [])
    }

    /// Moves an identity into the iCloud Keychain (or back to this device only).
    /// The new copy is written first and the old one removed afterwards, so the key is never lost.
    static func setSynchronized(_ identity: SecIdentity, _ synchronized: Bool, label: String) throws {
        var certificate: SecCertificate?
        var privateKey: SecKey?
        SecIdentityCopyCertificate(identity, &certificate)
        SecIdentityCopyPrivateKey(identity, &privateKey)
        guard let certificate, let privateKey else { throw KeychainError.status(errSecItemNotFound) }

        // Re-create the key outside the keychain so it can be stored with other attributes.
        var error: Unmanaged<CFError>?
        guard let keyData = SecKeyCopyExternalRepresentation(privateKey, &error) as Data?,
              let attributes = SecKeyCopyAttributes(privateKey) as? [String: Any],
              let keyType = attributes[kSecAttrKeyType as String] else {
            throw KeychainError.status(errSecInteractionNotAllowed)
        }
        guard let newKey = SecKeyCreateWithData(keyData as CFData, [
            kSecAttrKeyType as String: keyType,
            kSecAttrKeyClass as String: kSecAttrKeyClassPrivate,
        ] as CFDictionary, &error) else {
            throw KeychainError.status(errSecParam)
        }

        let access = synchronized ? synchronizedAccessibility : accessibility
        for (itemClass, value) in [(kSecClassKey, newKey as AnyObject), (kSecClassCertificate, certificate as AnyObject)] {
            let status = SecItemAdd([
                kSecClass as String: itemClass,
                kSecValueRef as String: value,
                kSecAttrLabel as String: label,
                kSecAttrAccessible as String: access,
                kSecAttrSynchronizable as String: synchronized,
            ] as CFDictionary, nil)
            guard status == errSecSuccess || status == errSecDuplicateItem else {
                throw KeychainError.status(status)
            }
        }

        // Remove the old copies (the other synchronizable state).
        for (itemClass, value) in [(kSecClassCertificate, certificate as AnyObject), (kSecClassKey, privateKey as AnyObject)] {
            let status = SecItemDelete([
                kSecClass as String: itemClass,
                kSecValueRef as String: value,
                kSecAttrSynchronizable as String: !synchronized,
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
