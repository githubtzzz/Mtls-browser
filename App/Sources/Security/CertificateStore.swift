import Foundation
import Observation
import Security
import SwiftData

/// The app's own certificate store: client identities (keychain) + trust anchors and
/// host bindings (SwiftData). All UI and the TLS challenge handler go through this type.
@MainActor
@Observable
final class CertificateStore {
    private(set) var identities: [ClientIdentity] = []
    private(set) var trustAnchors: [TrustAnchor] = []
    private(set) var bindings: [String: String] = [:]
    private(set) var lastError: String?

    /// Pro (bought or in the trial). Without it only one identity and one CA are used;
    /// the others stay stored but locked.
    var isUnlimited = true
    private(set) var preferredFreeIdentityID: String?
    private(set) var preferredFreeAnchorID: String?

    /// Called after every local change to bindings or names (used by iCloud sync).
    @ObservationIgnored var onMetadataChange: (() -> Void)?

    @ObservationIgnored private let context: ModelContext
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let tokenIdentities: () -> [TokenIdentity]
    private static let freeIdentityKey = "freeIdentityFingerprint"
    private static let syncedNamesKey = "syncedIdentityNames"
    private static let freeAnchorKey = "freeAnchorFingerprint"

    /// - Parameter tokenIdentities: hardware identities (injectable for tests).
    init(context: ModelContext, defaults: UserDefaults = .standard,
         tokenIdentities: @escaping () -> [TokenIdentity] = TokenKeychain.identities) {
        self.context = context
        self.defaults = defaults
        self.tokenIdentities = tokenIdentities
        preferredFreeIdentityID = defaults.string(forKey: Self.freeIdentityKey)
        preferredFreeAnchorID = defaults.string(forKey: Self.freeAnchorKey)
        reload()
    }

    // MARK: - Free version

    /// Identities stored in the app's keychain (not on a hardware token). Only these count
    /// towards the free limit; hardware keys are a Pro feature.
    var softwareIdentities: [ClientIdentity] {
        identities.filter { !$0.isHardware }
    }

    var hardwareIdentities: [ClientIdentity] {
        identities.filter(\.isHardware)
    }

    /// The identity used without Pro.
    var freeIdentityID: String? {
        FreeTierPolicy.freeChoice(softwareIdentities.map { ($0.id, $0.importedAt) }, preferred: preferredFreeIdentityID)
    }

    /// The custom CA used without Pro.
    var freeAnchorID: String? {
        FreeTierPolicy.freeChoice(trustAnchors.map { ($0.id, $0.importedAt) }, preferred: preferredFreeAnchorID)
    }

    func isUsable(_ identity: ClientIdentity) -> Bool {
        isUnlimited || (!identity.isHardware && identity.id == freeIdentityID)
    }

    func isUsable(_ anchor: TrustAnchor) -> Bool {
        isUnlimited || anchor.id == freeAnchorID
    }

    var usableIdentities: [ClientIdentity] {
        identities.filter(isUsable)
    }

    var lockedCount: Int {
        identities.count - usableIdentities.count + trustAnchors.filter { !isUsable($0) }.count
    }

    func useInFreeVersion(_ identity: ClientIdentity) {
        preferredFreeIdentityID = identity.id
        defaults.set(identity.id, forKey: Self.freeIdentityKey)
    }

    func useInFreeVersion(_ anchor: TrustAnchor) {
        preferredFreeAnchorID = anchor.id
        defaults.set(anchor.id, forKey: Self.freeAnchorKey)
    }

    // MARK: - Loading

    func reload() {
        do {
            try loadIdentities()
            try loadTrustAnchors()
            try loadBindings()
        } catch {
            lastError = error.localizedDescription
        }
    }

    private func loadIdentities() throws {
        let records = try context.fetch(FetchDescriptor<IdentityRecord>())
        var recordsByFingerprint = Dictionary(records.map { ($0.fingerprint, $0) }, uniquingKeysWith: { first, _ in first })
        var loaded: [ClientIdentity] = []
        var seen = Set<String>()
        let synchronizedDER = IdentityKeychain.synchronizedCertificateDER()
        let syncedNames = defaults.dictionary(forKey: Self.syncedNamesKey) as? [String: String] ?? [:]

        for secIdentity in try IdentityKeychain.allIdentities() {
            var secCertificate: SecCertificate?
            guard SecIdentityCopyCertificate(secIdentity, &secCertificate) == errSecSuccess,
                  let secCertificate,
                  let certificate = try? X509Certificate(der: SecCertificateCopyData(secCertificate) as Data),
                  seen.insert(certificate.fingerprint).inserted
            else { continue }

            let record: IdentityRecord
            if let existing = recordsByFingerprint.removeValue(forKey: certificate.fingerprint) {
                record = existing
            } else {
                record = IdentityRecord(fingerprint: certificate.fingerprint,
                                        displayName: syncedNames[certificate.fingerprint]
                                            ?? certificate.subject.shortDisplay)
                context.insert(record)
            }
            let chain = record.chainDER.compactMap { SecCertificateCreateWithData(nil, $0 as CFData) }
            loaded.append(ClientIdentity(identity: secIdentity,
                                         certificate: certificate,
                                         displayName: record.displayName,
                                         chain: chain,
                                         importedAt: record.importedAt,
                                         isSynchronized: synchronizedDER.contains(certificate.der)))
        }
        // Hardware tokens: listed while a smart card extension provides them; no metadata stored.
        for token in tokenIdentities() {
            var secCertificate: SecCertificate?
            guard SecIdentityCopyCertificate(token.identity, &secCertificate) == errSecSuccess,
                  let secCertificate,
                  let certificate = try? X509Certificate(der: SecCertificateCopyData(secCertificate) as Data),
                  seen.insert(certificate.fingerprint).inserted
            else { continue }
            loaded.append(ClientIdentity(identity: token.identity,
                                         certificate: certificate,
                                         displayName: certificate.subject.shortDisplay,
                                         chain: [],
                                         importedAt: .distantPast,
                                         tokenID: token.tokenID))
        }

        // Metadata without keychain item (e.g. restored backup on another device): drop it.
        for orphan in recordsByFingerprint.values {
            context.delete(orphan)
        }
        try context.save()
        identities = loaded.sorted { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
    }

    private func loadTrustAnchors() throws {
        let records = try context.fetch(FetchDescriptor<TrustAnchorRecord>(sortBy: [SortDescriptor(\.importedAt)]))
        trustAnchors = records.compactMap { record in
            guard let secCertificate = SecCertificateCreateWithData(nil, record.der as CFData),
                  let certificate = try? X509Certificate(der: record.der) else { return nil }
            return TrustAnchor(secCertificate: secCertificate, certificate: certificate, importedAt: record.importedAt)
        }
    }

    private func loadBindings() throws {
        let records = try context.fetch(FetchDescriptor<HostBinding>())
        bindings = Dictionary(records.map { ($0.host, $0.identityFingerprint) }, uniquingKeysWith: { first, _ in first })
    }

    // MARK: - Identities

    func identity(withFingerprint fingerprint: String) -> ClientIdentity? {
        identities.first { $0.id == fingerprint }
    }

    /// Like `identity(withFingerprint:)`, but nil for locked identities. Used for TLS.
    func usableIdentity(withFingerprint fingerprint: String) -> ClientIdentity? {
        identity(withFingerprint: fingerprint).flatMap { isUsable($0) ? $0 : nil }
    }

    /// Imports all identities of a PKCS#12 file. Returns the imported identities.
    @discardableResult
    func importPKCS12(_ data: Data, password: String, displayName: String? = nil) throws -> [ClientIdentity] {
        let contents = try PKCS12Importer.parse(data, password: password)
        var fingerprints: [String] = []
        for item in contents {
            let der = SecCertificateCopyData(item.certificate) as Data
            let certificate = try X509Certificate(der: der)
            let name: String
            if let displayName, !displayName.trimmingCharacters(in: .whitespaces).isEmpty, contents.count == 1 {
                name = displayName.trimmingCharacters(in: .whitespaces)
            } else {
                name = certificate.subject.shortDisplay
            }
            try IdentityKeychain.add(item.identity, label: name)

            let chainDER = item.chain.map { SecCertificateCopyData($0) as Data }
            if let existing = try record(for: certificate.fingerprint) {
                existing.displayName = name
                existing.chainDER = chainDER
            } else {
                context.insert(IdentityRecord(fingerprint: certificate.fingerprint, displayName: name, chainDER: chainDER))
            }
            fingerprints.append(certificate.fingerprint)
        }
        try context.save()
        reload()
        onMetadataChange?()
        return fingerprints.compactMap(identity(withFingerprint:))
    }

    func rename(_ identity: ClientIdentity, to name: String) {
        guard !identity.isHardware else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        perform {
            try self.record(for: identity.id)?.displayName = trimmed
        }
    }

    func delete(_ identity: ClientIdentity) {
        guard !identity.isHardware else { return }
        perform {
            try IdentityKeychain.delete(identity.identity)
            if let record = try self.record(for: identity.id) {
                self.context.delete(record)
            }
            let bindings = try self.context.fetch(FetchDescriptor<HostBinding>())
            for binding in bindings where binding.identityFingerprint == identity.id {
                self.context.delete(binding)
            }
        }
    }

    /// Pro: store this identity in the iCloud Keychain, or back on this device only.
    func setSynchronized(_ identity: ClientIdentity, _ synchronized: Bool) {
        guard !identity.isHardware else { return }
        perform {
            try IdentityKeychain.setSynchronized(identity.identity, synchronized, label: identity.displayName)
        }
    }

    /// Applies bindings and names from iCloud sync (does not call `onMetadataChange`).
    func applySynced(bindings newBindings: [String: String], names: [String: String]) {
        defaults.set(names, forKey: Self.syncedNamesKey)
        perform(notify: false) {
            try self.context.delete(model: HostBinding.self)
            for (host, fingerprint) in newBindings {
                self.context.insert(HostBinding(host: host, identityFingerprint: fingerprint))
            }
            for record in try self.context.fetch(FetchDescriptor<IdentityRecord>()) {
                if let name = names[record.fingerprint], !name.isEmpty {
                    record.displayName = name
                }
            }
        }
    }

    private func record(for fingerprint: String) throws -> IdentityRecord? {
        var descriptor = FetchDescriptor<IdentityRecord>(predicate: #Predicate { $0.fingerprint == fingerprint })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    // MARK: - Trust anchors

    var anchorCertificates: [SecCertificate] {
        trustAnchors.filter(isUsable).map(\.secCertificate)
    }

    /// Parses certificates without storing them (for the confirmation screen).
    func previewCertificates(_ data: Data) throws -> [X509Certificate] {
        try CertificateFileParser.certificates(from: data).map {
            try X509Certificate(der: SecCertificateCopyData($0) as Data)
        }
    }

    /// Adds all certificates contained in `data` as trust anchors. Returns the number added.
    @discardableResult
    func importTrustAnchors(_ data: Data) throws -> Int {
        let certificates = try previewCertificates(data)
        let existing = Set(trustAnchors.map(\.id))
        var added = 0
        for certificate in certificates where !existing.contains(certificate.fingerprint) {
            context.insert(TrustAnchorRecord(fingerprint: certificate.fingerprint, der: certificate.der))
            added += 1
        }
        try context.save()
        reload()
        return added
    }

    func delete(_ anchor: TrustAnchor) {
        perform {
            let fingerprint = anchor.id
            try self.context.delete(model: TrustAnchorRecord.self, where: #Predicate { $0.fingerprint == fingerprint })
        }
    }

    // MARK: - Host bindings

    func boundIdentity(forHost host: String) -> ClientIdentity? {
        bindings[host].flatMap(identity(withFingerprint:))
    }

    func usableBoundIdentity(forHost host: String) -> ClientIdentity? {
        bindings[host].flatMap(usableIdentity(withFingerprint:))
    }

    func hosts(boundTo identity: ClientIdentity) -> [String] {
        bindings.filter { $0.value == identity.id }.map(\.key).sorted()
    }

    func bind(host: String, to identity: ClientIdentity) {
        perform {
            if let existing = try self.binding(for: host) {
                existing.identityFingerprint = identity.id
                existing.createdAt = Date()
            } else {
                self.context.insert(HostBinding(host: host, identityFingerprint: identity.id))
            }
        }
    }

    func removeBinding(host: String) {
        perform {
            if let existing = try self.binding(for: host) {
                self.context.delete(existing)
            }
        }
    }

    func removeAllBindings() {
        perform {
            try self.context.delete(model: HostBinding.self)
        }
    }

    private func binding(for host: String) throws -> HostBinding? {
        var descriptor = FetchDescriptor<HostBinding>(predicate: #Predicate { $0.host == host })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    // MARK: - Helpers

    /// Identities that expire within `days` days (or are already expired).
    func expiringIdentities(within days: Int = 30, now: Date = Date()) -> [ClientIdentity] {
        identities.filter { $0.certificate.daysUntilExpiry(from: now) <= days }
    }

    private func perform(notify: Bool = true, _ work: () throws -> Void) {
        lastError = nil
        do {
            try work()
            try context.save()
        } catch {
            lastError = error.localizedDescription
        }
        reload()
        if notify { onMetadataChange?() }
    }
}
