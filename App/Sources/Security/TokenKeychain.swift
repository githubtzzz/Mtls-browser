import Foundation
import Security

/// An identity on a hardware token (YubiKey or other PIV smart card), provided to the system
/// by a CryptoTokenKit smart card extension such as the one in Yubico Authenticator.
/// The private key never leaves the token; signing happens on the key when TLS needs it.
struct TokenIdentity {
    let identity: SecIdentity
    let tokenID: String
}

enum TokenKeychain {
    /// All identities that smart card extensions currently expose (needs the `com.apple.token`
    /// keychain access group). Never throws: no extension or no token simply means no identities.
    static func identities() -> [TokenIdentity] {
        let query: [String: Any] = [
            kSecClass as String: kSecClassIdentity,
            kSecAttrAccessGroup as String: kSecAttrAccessGroupToken,
            kSecMatchLimit as String: kSecMatchLimitAll,
            kSecReturnRef as String: true,
            kSecReturnAttributes as String: true,
        ]
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let items = result as? [[String: Any]] else { return [] }
        return items.compactMap { item in
            guard let ref = item[kSecValueRef as String] else { return nil }
            // swiftlint:disable:next force_cast
            let identity = ref as! SecIdentity
            let tokenID = item[kSecAttrTokenID as String] as? String ?? "token"
            return TokenIdentity(identity: identity, tokenID: tokenID)
        }
    }
}
