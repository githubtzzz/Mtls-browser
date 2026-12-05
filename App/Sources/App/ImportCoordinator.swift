import Foundation
import Observation

/// Central entry point for importing certificate files, no matter where they come from
/// (file picker, "Open in…", AirDrop, browser download).
@MainActor
@Observable
final class ImportCoordinator {
    enum Pending: Identifiable {
        case pkcs12(data: Data, filename: String)
        case trustAnchors(data: Data, filename: String, certificates: [X509Certificate])

        var id: String {
            switch self {
            case .pkcs12(_, let filename): return "p12-\(filename)"
            case .trustAnchors(_, let filename, _): return "ca-\(filename)"
            }
        }
    }

    var pending: Pending?
    var resultMessage: String?
    /// Set when an import hits a free-version limit; the UI then shows the paywall.
    var paywall: ProLimit?

    @ObservationIgnored private let store: CertificateStore
    @ObservationIgnored private let purchases: PurchaseManager

    init(store: CertificateStore, purchases: PurchaseManager) {
        self.store = store
        self.purchases = purchases
    }

    /// Returns true if another item of this kind may be added; otherwise shows the paywall.
    @discardableResult
    func requestCapacity(for limit: ProLimit) -> Bool {
        let existing: Int
        switch limit {
        case .clientCertificates: existing = store.softwareIdentities.count
        case .trustAnchors: existing = store.trustAnchors.count
        }
        if purchases.allowsAdding(limit, existing: existing) { return true }
        pending = nil
        paywall = limit
        return false
    }

    func handle(url: URL) {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try readFile(at: url)
            handle(data: data, filename: url.lastPathComponent, kind: ImportFileKind(url: url))
        } catch {
            resultMessage = error.localizedDescription
        }
    }

    func handle(data: Data, filename: String, kind: ImportFileKind?) {
        switch kind {
        case .pkcs12:
            guard requestCapacity(for: .clientCertificates) else { return }
            pending = .pkcs12(data: data, filename: filename)
        case .certificate, nil:
            do {
                let certificates = try store.previewCertificates(data)
                guard requestCapacity(for: .trustAnchors) else { return }
                pending = .trustAnchors(data: data, filename: filename, certificates: certificates)
            } catch {
                resultMessage = error.localizedDescription
            }
        }
    }

    /// Throws on wrong password so the sheet can stay open.
    func importPKCS12(password: String, displayName: String) throws {
        guard case .pkcs12(let data, _) = pending else { return }
        guard requestCapacity(for: .clientCertificates) else { return }
        let imported = try store.importPKCS12(data, password: password, displayName: displayName)
        pending = nil
        let names = imported.map(\.displayName).joined(separator: ", ")
        resultMessage = String(localized: "Imported: \(names)")
    }

    func confirmTrustAnchors() {
        guard case .trustAnchors(let data, _, _) = pending else { return }
        guard requestCapacity(for: .trustAnchors) else { return }
        pending = nil
        do {
            let added = try store.importTrustAnchors(data)
            resultMessage = added == 0
                ? String(localized: "These certificates are already trusted.")
                : String(localized: "\(added) CA certificate(s) added.")
        } catch {
            resultMessage = error.localizedDescription
        }
    }

    func cancel() {
        pending = nil
    }

    private func readFile(at url: URL) throws -> Data {
        var coordinationError: NSError?
        var result: Result<Data, Error> = .failure(CocoaError(.fileReadUnknown))
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinationError) { readURL in
            result = Result { try Data(contentsOf: readURL) }
        }
        if let coordinationError { throw coordinationError }
        return try result.get()
    }
}
