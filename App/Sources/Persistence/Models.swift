import Foundation
import SwiftData

/// Metadata for a client identity. The identity itself (certificate + private key)
/// lives in the keychain; it is matched via the certificate's SHA-256 fingerprint.
@Model
final class IdentityRecord {
    @Attribute(.unique) var fingerprint: String
    var displayName: String
    var importedAt: Date
    /// DER encoded intermediate certificates sent along with the leaf certificate.
    var chainDER: [Data]

    init(fingerprint: String, displayName: String, importedAt: Date = Date(), chainDER: [Data] = []) {
        self.fingerprint = fingerprint
        self.displayName = displayName
        self.importedAt = importedAt
        self.chainDER = chainDER
    }
}

/// An additional CA certificate trusted for server authentication (in this app only).
@Model
final class TrustAnchorRecord {
    @Attribute(.unique) var fingerprint: String
    var der: Data
    var importedAt: Date

    init(fingerprint: String, der: Data, importedAt: Date = Date()) {
        self.fingerprint = fingerprint
        self.der = der
        self.importedAt = importedAt
    }
}

/// Remembered choice: which client identity to present to a host.
@Model
final class HostBinding {
    @Attribute(.unique) var host: String
    var identityFingerprint: String
    var createdAt: Date

    init(host: String, identityFingerprint: String, createdAt: Date = Date()) {
        self.host = host
        self.identityFingerprint = identityFingerprint
        self.createdAt = createdAt
    }
}

/// Pro: which certificate to use for hosts matching a pattern (wildcards allowed).
@Model
final class SiteRule {
    @Attribute(.unique) var id: UUID
    var pattern: String
    /// nil = connect without a client certificate.
    var identityFingerprint: String?
    var createdAt: Date

    init(id: UUID = UUID(), pattern: String, identityFingerprint: String?, createdAt: Date = Date()) {
        self.id = id
        self.pattern = pattern
        self.identityFingerprint = identityFingerprint
        self.createdAt = createdAt
    }
}

/// Pro: a browser profile with its own cookies and website data, optionally with a fixed certificate.
@Model
final class BrowserProfile {
    @Attribute(.unique) var id: UUID
    var name: String
    var identityFingerprint: String?
    var createdAt: Date

    init(id: UUID = UUID(), name: String, identityFingerprint: String? = nil, createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.identityFingerprint = identityFingerprint
        self.createdAt = createdAt
    }
}

@Model
final class Bookmark {
    var title: String
    var urlString: String
    var createdAt: Date

    init(title: String, urlString: String, createdAt: Date = Date()) {
        self.title = title
        self.urlString = urlString
        self.createdAt = createdAt
    }

    var url: URL? { URL(string: urlString) }
}

@Model
final class HistoryEntry {
    var title: String
    var urlString: String
    var visitedAt: Date

    init(title: String, urlString: String, visitedAt: Date = Date()) {
        self.title = title
        self.urlString = urlString
        self.visitedAt = visitedAt
    }

    var url: URL? { URL(string: urlString) }
}

enum PersistenceSchema {
    static let models: [any PersistentModel.Type] = [
        IdentityRecord.self,
        TrustAnchorRecord.self,
        HostBinding.self,
        Bookmark.self,
        HistoryEntry.self,
        SiteRule.self,
        BrowserProfile.self,
    ]

    @MainActor
    static func makeContainer(inMemory: Bool = false) -> ModelContainer {
        let schema = Schema(models)
        let configuration = ModelConfiguration(schema: schema, isStoredInMemoryOnly: inMemory)
        do {
            return try ModelContainer(for: schema, configurations: [configuration])
        } catch {
            // Never lose the keychain because of a broken metadata store: fall back to memory.
            assertionFailure("ModelContainer failed: \(error)")
            // swiftlint:disable:next force_try
            return try! ModelContainer(for: schema, configurations: [ModelConfiguration(isStoredInMemoryOnly: true)])
        }
    }
}
