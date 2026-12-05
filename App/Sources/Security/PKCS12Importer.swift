import Foundation
import Security

struct PKCS12Contents {
    let identity: SecIdentity
    let certificate: SecCertificate
    /// Additional certificates (intermediates / CA) shipped in the file, leaf excluded.
    let chain: [SecCertificate]
}

enum PKCS12Error: LocalizedError, Equatable {
    case wrongPassword
    case noIdentity
    case unreadable(OSStatus)

    var errorDescription: String? {
        switch self {
        case .wrongPassword:
            return String(localized: "The password is incorrect.")
        case .noIdentity:
            return String(localized: "The file does not contain a certificate with a private key.")
        case .unreadable(let status):
            return String(localized: "The file could not be read (error \(Int(status))). If it was created with OpenSSL 3, try exporting it with the -legacy option.")
        }
    }
}

enum PKCS12Importer {
    /// Decodes a PKCS#12 blob in memory. Nothing is written to the keychain.
    static func parse(_ data: Data, password: String) throws -> [PKCS12Contents] {
        let options = [kSecImportExportPassphrase as String: password] as CFDictionary
        var rawItems: CFArray?
        let status = SecPKCS12Import(data as CFData, options, &rawItems)
        switch status {
        case errSecSuccess:
            break
        case errSecAuthFailed, errSecPkcs12VerifyFailure:
            throw PKCS12Error.wrongPassword
        default:
            throw PKCS12Error.unreadable(status)
        }

        let items = (rawItems as? [[String: Any]]) ?? []
        let contents: [PKCS12Contents] = items.compactMap { item in
            guard let rawIdentity = item[kSecImportItemIdentity as String] else { return nil }
            // swiftlint:disable:next force_cast
            let identity = rawIdentity as! SecIdentity
            var certificate: SecCertificate?
            guard SecIdentityCopyCertificate(identity, &certificate) == errSecSuccess,
                  let leaf = certificate else { return nil }
            let leafData = SecCertificateCopyData(leaf) as Data
            let chain = (item[kSecImportItemCertChain as String] as? [SecCertificate] ?? [])
                .filter { SecCertificateCopyData($0) as Data != leafData }
            return PKCS12Contents(identity: identity, certificate: leaf, chain: chain)
        }
        guard !contents.isEmpty else { throw PKCS12Error.noIdentity }
        return contents
    }
}
