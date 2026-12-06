import SwiftData
import XCTest
@testable import MTLSBrowser

@MainActor
final class CertificateStoreTests: XCTestCase {
    private func makeStore(tokens: @escaping () -> [TokenIdentity] = { [] }) throws -> CertificateStore {
        try Self.wipeKeychain()
        addTeardownBlock { try? Self.wipeKeychain() }
        let container = PersistenceSchema.makeContainer(inMemory: true)
        containers.append(container)
        let defaults = UserDefaults(suiteName: "store-\(UUID().uuidString)")!
        return CertificateStore(context: container.mainContext, defaults: defaults, tokenIdentities: tokens)
    }

    /// Keeps the in-memory containers alive for the duration of a test.
    private var containers: [ModelContainer] = []

    /// Keychain access needs a signed host app; skip instead of failing on unsigned CI builds.
    nonisolated private static func wipeKeychain() throws {
        do {
            for identity in try IdentityKeychain.allIdentities() {
                try IdentityKeychain.delete(identity)
            }
        } catch KeychainError.status(let status) where status == errSecMissingEntitlement {
            throw XCTSkip("Keychain not available in this test environment (\(status))")
        }
    }

    func testImportBindAndDelete() throws {
        let store = try makeStore()
        let imported = try store.importPKCS12(Fixtures.data("client", "p12"), password: Fixtures.password,
                                              displayName: "Work")
        XCTAssertEqual(imported.count, 1)
        XCTAssertEqual(store.identities.count, 1)
        let identity = try XCTUnwrap(store.identities.first)
        XCTAssertEqual(identity.displayName, "Work")
        XCTAssertEqual(identity.id, Fixtures.clientFingerprint)

        // Importing again does not duplicate.
        try store.importPKCS12(Fixtures.data("client", "p12"), password: Fixtures.password)
        XCTAssertEqual(store.identities.count, 1)

        store.bind(host: "example.com", to: identity)
        XCTAssertEqual(store.boundIdentity(forHost: "example.com")?.id, identity.id)
        XCTAssertEqual(store.hosts(boundTo: identity), ["example.com"])

        store.rename(identity, to: "Renamed")
        XCTAssertEqual(store.identities.first?.displayName, "Renamed")

        store.delete(identity)
        XCTAssertNil(store.lastError)
        XCTAssertTrue(store.identities.isEmpty)
        XCTAssertTrue(store.bindings.isEmpty)
        XCTAssertTrue(try IdentityKeychain.allIdentities().isEmpty)
    }

    func testFreeVersionLocksAllButOne() throws {
        let store = try makeStore()
        try store.importPKCS12(Fixtures.data("client", "p12"), password: Fixtures.password)
        try store.importPKCS12(Fixtures.data("chain-client", "p12"), password: Fixtures.password)
        try store.importTrustAnchors(Fixtures.data("ca", "pem"))
        try store.importTrustAnchors(Fixtures.data("other-ca", "pem"))
        XCTAssertEqual(store.identities.count, 2)
        XCTAssertEqual(store.trustAnchors.count, 2)
        XCTAssertEqual(store.usableIdentities.count, 2)
        XCTAssertEqual(store.lockedCount, 0)

        store.isUnlimited = false
        XCTAssertEqual(store.usableIdentities.count, 1)
        XCTAssertEqual(store.anchorCertificates.count, 1)
        XCTAssertEqual(store.lockedCount, 2)
        let locked = try XCTUnwrap(store.identities.first { !store.isUsable($0) })
        XCTAssertNil(store.usableIdentity(withFingerprint: locked.id))
        XCTAssertNotNil(store.identity(withFingerprint: locked.id), "locked identities stay stored")

        store.bind(host: "example.com", to: locked)
        XCTAssertNil(store.usableBoundIdentity(forHost: "example.com"))

        store.useInFreeVersion(locked)
        XCTAssertEqual(store.usableIdentities.map(\.id), [locked.id])
        XCTAssertEqual(store.usableBoundIdentity(forHost: "example.com")?.id, locked.id)

        store.isUnlimited = true
        XCTAssertEqual(store.lockedCount, 0)
        XCTAssertEqual(store.anchorCertificates.count, 2)
    }

    func testKeySyncMovesIdentityAndKeepsIt() throws {
        let store = try makeStore()
        try store.importPKCS12(Fixtures.data("client", "p12"), password: Fixtures.password, displayName: "Work")
        let identity = try XCTUnwrap(store.identities.first)
        XCTAssertFalse(identity.isSynchronized)

        do {
            try IdentityKeychain.setSynchronized(identity.identity, true, label: "Work")
        } catch KeychainError.status(let status) where status == errSecMissingEntitlement || status == errSecNotAvailable {
            throw XCTSkip("iCloud Keychain not available in this test environment (\(status))")
        }
        store.reload()
        XCTAssertEqual(store.identities.count, 1, "no duplicate after moving")
        XCTAssertEqual(store.identities.first?.isSynchronized, true)
        XCTAssertEqual(store.identities.first?.displayName, "Work")

        store.setSynchronized(try XCTUnwrap(store.identities.first), false)
        XCTAssertNil(store.lastError)
        XCTAssertEqual(store.identities.count, 1)
        XCTAssertEqual(store.identities.first?.isSynchronized, false)
        XCTAssertNotNil(store.identities.first?.credential())
    }

    func testApplySyncedBindingsAndNames() throws {
        let store = try makeStore()
        try store.importPKCS12(Fixtures.data("client", "p12"), password: Fixtures.password, displayName: "Old")
        var notified = false
        store.onMetadataChange = { notified = true }
        store.applySynced(bindings: ["a.example.com": Fixtures.clientFingerprint],
                          names: [Fixtures.clientFingerprint: "From iCloud"])
        XCTAssertFalse(notified)
        XCTAssertEqual(store.identities.first?.displayName, "From iCloud")
        XCTAssertEqual(store.boundIdentity(forHost: "a.example.com")?.id, Fixtures.clientFingerprint)
    }

    func testHardwareTokenIdentities() throws {
        // A PKCS#12 identity kept in memory stands in for a smart card identity.
        let token = try XCTUnwrap(PKCS12Importer.parse(Fixtures.data("chain-client", "p12"),
                                                      password: Fixtures.password).first)
        let store = try makeStore(tokens: { [TokenIdentity(identity: token.identity, tokenID: "yubikey-1")] })
        try store.importPKCS12(Fixtures.data("client", "p12"), password: Fixtures.password)

        XCTAssertEqual(store.identities.count, 2)
        let hardware = try XCTUnwrap(store.hardwareIdentities.first)
        XCTAssertEqual(hardware.id, Fixtures.chainClientFingerprint)
        XCTAssertEqual(hardware.tokenID, "yubikey-1")
        XCTAssertEqual(store.softwareIdentities.map(\.id), [Fixtures.clientFingerprint])
        XCTAssertNotNil(hardware.credential())

        // Hardware keys are Pro and do not use up the free slot.
        store.isUnlimited = false
        XCTAssertFalse(store.isUsable(hardware))
        XCTAssertEqual(store.usableIdentities.map(\.id), [Fixtures.clientFingerprint])
        store.isUnlimited = true
        XCTAssertNotNil(store.usableIdentity(withFingerprint: hardware.id))

        // Managed by the smart card extension: no delete, rename or iCloud move.
        store.delete(hardware)
        store.rename(hardware, to: "Renamed")
        store.setSynchronized(hardware, true)
        XCTAssertEqual(store.hardwareIdentities.count, 1)
        XCTAssertEqual(store.hardwareIdentities.first?.displayName, hardware.displayName)
        XCTAssertFalse(store.hardwareIdentities.first?.isSynchronized ?? true)
    }

    func testTokenQueryNeverThrows() {
        // On the simulator there is no smart card extension; the query must just return nothing.
        XCTAssertNotNil(TokenKeychain.identities())
    }

    func testChainIsKept() throws {
        let store = try makeStore()
        try store.importPKCS12(Fixtures.data("chain-client", "p12"), password: Fixtures.password)
        let identity = try XCTUnwrap(store.identities.first)
        XCTAssertEqual(identity.chain.count, 2)
        XCTAssertEqual(identity.id, Fixtures.chainClientFingerprint)
    }

    func testTrustAnchors() throws {
        let store = try makeStore()
        XCTAssertEqual(try store.importTrustAnchors(Fixtures.data("chain", "pem")), 2)
        XCTAssertEqual(try store.importTrustAnchors(Fixtures.data("ca", "der")), 0, "root already present")
        XCTAssertEqual(store.anchorCertificates.count, 2)
        let anchor = try XCTUnwrap(store.trustAnchors.first)
        store.delete(anchor)
        XCTAssertEqual(store.trustAnchors.count, 1)
    }
}

@MainActor
final class AuthenticationHandlerTests: XCTestCase {
    func testPromptCenterQueuesRequests() async throws {
        let center = CertificatePromptCenter()
        async let first = center.ask(hostKey: "a.example", matching: [], others: [])
        async let second = center.ask(hostKey: "b.example", matching: [], others: [])

        var seen: [String] = []
        for _ in 0..<2 {
            for _ in 0..<100 where center.current == nil { await Task.yield() }
            let request = try XCTUnwrap(center.current)
            seen.append(request.hostKey)
            center.resolve(request.hostKey == "a.example" ? .noCertificate : .cancel)
        }
        XCTAssertEqual(Set(seen), ["a.example", "b.example"])
        XCTAssertNil(center.current)

        let results = await [first, second]
        XCTAssertEqual(results, [.noCertificate, .cancel])
    }

    func testStaleAnswerDoesNotResolveNextRequest() async throws {
        let center = CertificatePromptCenter()
        async let first = center.ask(hostKey: "grafana.example", matching: [], others: [])
        for _ in 0..<100 where center.current == nil { await Task.yield() }
        let firstRequest = try XCTUnwrap(center.current)
        center.resolve(.noCertificate, for: firstRequest.id)
        _ = await first

        async let second = center.ask(hostKey: "auth.example", matching: [], others: [])
        for _ in 0..<100 where center.current == nil { await Task.yield() }
        let secondRequest = try XCTUnwrap(center.current)
        // A second tap in the first (already dismissed) picker must be ignored.
        center.resolve(.cancel, for: firstRequest.id)
        XCTAssertEqual(center.current?.id, secondRequest.id)
        center.resolve(.noCertificate, for: secondRequest.id)
        let result = await second
        XCTAssertEqual(result, .noCertificate)
    }

    func testResumeOnceIgnoresSecondResult() async {
        let value = await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            let once = ResumeOnce(continuation)
            once.resume(true)
            once.resume(false)
        }
        XCTAssertTrue(value)
    }
}
