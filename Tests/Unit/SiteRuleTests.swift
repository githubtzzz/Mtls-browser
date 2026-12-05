import SwiftData
import XCTest
@testable import MTLSBrowser

final class SiteRulePatternTests: XCTestCase {
    private func pattern(_ text: String) throws -> SiteRulePattern {
        try SiteRulePattern.parse(text).get()
    }

    func testParsing() throws {
        XCTAssertEqual(try pattern(" Intranet.Example.com ").normalized, "intranet.example.com")
        XCTAssertEqual(try pattern("*.example.com").normalized, "*.example.com")
        XCTAssertEqual(try pattern("git.example.com:8443").port, 8443)
        XCTAssertEqual(try pattern("https://user@portal.example.com/login?x=1").normalized, "portal.example.com")
        XCTAssertEqual(SiteRulePattern.parse(""), .failure(.empty))
        XCTAssertEqual(SiteRulePattern.parse("*"), .failure(.wildcardPosition))
        XCTAssertEqual(SiteRulePattern.parse("foo.*.com"), .failure(.wildcardPosition))
        XCTAssertEqual(SiteRulePattern.parse("exa mple.com"), .failure(.invalidCharacters))
        XCTAssertEqual(SiteRulePattern.parse("example..com"), .failure(.invalidCharacters))
        XCTAssertEqual(SiteRulePattern.parse("example.com:99999"), .failure(.invalidPort))
        XCTAssertEqual(SiteRulePattern.parse("example.com:abc"), .failure(.invalidPort))
    }

    func testMatching() throws {
        let wildcard = try pattern("*.example.com")
        XCTAssertTrue(wildcard.matches(hostKey: "a.example.com"))
        XCTAssertTrue(wildcard.matches(hostKey: "a.b.example.com:8443"))
        XCTAssertFalse(wildcard.matches(hostKey: "example.com"))
        XCTAssertFalse(wildcard.matches(hostKey: "badexample.com"))

        let exact = try pattern("example.com")
        XCTAssertTrue(exact.matches(hostKey: "example.com"))
        XCTAssertTrue(exact.matches(hostKey: "example.com:8443"), "no port in the pattern = any port")
        XCTAssertFalse(exact.matches(hostKey: "www.example.com"))

        let withPort = try pattern("example.com:8443")
        XCTAssertTrue(withPort.matches(hostKey: "example.com:8443"))
        XCTAssertFalse(withPort.matches(hostKey: "example.com"))

        let https = try pattern("example.com:443")
        XCTAssertTrue(https.matches(hostKey: "example.com"), "host keys omit port 443")
    }

    func testMostSpecificRuleWins() throws {
        let rules: [SiteRuleResolver.Candidate] = [
            .init(pattern: try pattern("*.example.com"), action: .use(fingerprint: "wide")),
            .init(pattern: try pattern("*.dev.example.com"), action: .use(fingerprint: "dev")),
            .init(pattern: try pattern("public.dev.example.com"), action: .noCertificate),
            .init(pattern: try pattern("api.example.com:8443"), action: .use(fingerprint: "api-port")),
            .init(pattern: try pattern("api.example.com"), action: .use(fingerprint: "api")),
        ]
        XCTAssertEqual(SiteRuleResolver.resolve(hostKey: "www.example.com", rules: rules), .use(fingerprint: "wide"))
        XCTAssertEqual(SiteRuleResolver.resolve(hostKey: "x.dev.example.com", rules: rules), .use(fingerprint: "dev"))
        XCTAssertEqual(SiteRuleResolver.resolve(hostKey: "public.dev.example.com", rules: rules), .noCertificate)
        XCTAssertEqual(SiteRuleResolver.resolve(hostKey: "api.example.com:8443", rules: rules), .use(fingerprint: "api-port"))
        XCTAssertEqual(SiteRuleResolver.resolve(hostKey: "api.example.com", rules: rules), .use(fingerprint: "api"))
        XCTAssertNil(SiteRuleResolver.resolve(hostKey: "example.org", rules: rules))
    }
}

@MainActor
final class SiteConfigStoreTests: XCTestCase {
    private var containers: [ModelContainer] = []

    private func makeStore() -> SiteConfigStore {
        let container = PersistenceSchema.makeContainer(inMemory: true)
        containers.append(container)
        return SiteConfigStore(context: container.mainContext)
    }

    func testRulesAndProfilesResolve() throws {
        let config = makeStore()
        var changes = 0
        config.onChange = { changes += 1 }

        config.saveRule(id: nil, pattern: try SiteRulePattern.parse("*.example.com").get(), identityFingerprint: "A")
        config.saveRule(id: nil, pattern: try SiteRulePattern.parse("*.example.com").get(), identityFingerprint: "B")
        XCTAssertEqual(config.rules.count, 1, "same pattern replaces the rule")
        XCTAssertEqual(config.resolve(hostKey: "www.example.com", profileID: nil), .use(fingerprint: "B"))

        let profile = try XCTUnwrap(config.addProfile(name: "  Customer  ", identityFingerprint: "P"))
        XCTAssertEqual(profile.name, "Customer")
        XCTAssertEqual(config.resolve(hostKey: "www.example.com", profileID: profile.id), .use(fingerprint: "P"),
                       "the profile's certificate beats rules")

        config.updateProfile(id: profile.id, name: "Customer", identityFingerprint: nil)
        XCTAssertEqual(config.resolve(hostKey: "www.example.com", profileID: profile.id), .use(fingerprint: "B"))

        config.isActive = false
        XCTAssertNil(config.resolve(hostKey: "www.example.com", profileID: nil), "rules are Pro")

        config.deleteRule(id: try XCTUnwrap(config.rules.first).id)
        config.deleteProfile(id: profile.id)
        XCTAssertTrue(config.rules.isEmpty)
        XCTAssertTrue(config.profiles.isEmpty)
        XCTAssertEqual(changes, 6)
        XCTAssertNil(config.lastError)
    }

    func testApplySyncedReplacesAndReportsRemovedProfiles() throws {
        let config = makeStore()
        let kept = try XCTUnwrap(config.addProfile(name: "Kept", identityFingerprint: nil))
        let gone = try XCTUnwrap(config.addProfile(name: "Gone", identityFingerprint: nil))
        config.saveRule(id: nil, pattern: try SiteRulePattern.parse("old.example.com").get(), identityFingerprint: nil)
        var notified = false
        config.onChange = { notified = true }

        let newProfile = SyncSnapshot.Profile(id: UUID(), name: "New", identityFingerprint: "X", createdAt: Date())
        let removed = config.applySynced(
            rules: [.init(id: UUID(), pattern: "*.new.example.com", identityFingerprint: "X", createdAt: Date())],
            profiles: [.init(id: kept.id, name: "Renamed", identityFingerprint: nil, createdAt: kept.createdAt), newProfile])

        XCTAssertEqual(removed, [gone.id])
        XCTAssertEqual(config.rules.map(\.pattern.normalized), ["*.new.example.com"])
        XCTAssertEqual(Set(config.profiles.map(\.name)), ["Renamed", "New"])
        XCTAssertFalse(notified, "applying synced data must not trigger another upload")
    }
}

final class SyncSnapshotTests: XCTestCase {
    private func snapshot(device: String, at seconds: TimeInterval, rules: [String] = [], profiles: [UUID] = [],
                          bindings: [String: String] = [:], names: [String: String] = [:],
                          engine: String? = nil) -> SyncSnapshot {
        SyncSnapshot(updatedAt: Date(timeIntervalSince1970: seconds), deviceID: device, searchEngine: engine,
                     restoreTabs: true,
                     rules: rules.map { .init(id: UUID(), pattern: $0, identityFingerprint: nil, createdAt: Date()) },
                     profiles: profiles.map { .init(id: $0, name: "P", identityFingerprint: nil, createdAt: Date()) },
                     bindings: bindings, identityNames: names)
    }

    func testFirstSyncMergesBothSides() {
        let shared = UUID()
        let localOnly = UUID()
        let local = snapshot(device: "A", at: 1, rules: ["a.example.com", "both.example.com"], profiles: [shared, localOnly],
                             bindings: ["x.com": "1", "y.com": "1"], names: ["f": "Local"], engine: "google")
        let remote = snapshot(device: "B", at: 2, rules: ["both.example.com", "b.example.com"], profiles: [shared],
                              bindings: ["y.com": "2"], names: ["f": "Remote"], engine: "duckDuckGo")
        let merged = SyncSnapshot.merged(local: local, remote: remote)
        XCTAssertEqual(Set(merged.rules.map(\.pattern)), ["a.example.com", "both.example.com", "b.example.com"])
        XCTAssertEqual(merged.rules.count, 3)
        XCTAssertEqual(Set(merged.profiles.map(\.id)), [shared, localOnly])
        XCTAssertEqual(merged.bindings, ["x.com": "1", "y.com": "2"])
        XCTAssertEqual(merged.identityNames["f"], "Remote")
        XCTAssertEqual(merged.searchEngine, "duckDuckGo")
        XCTAssertEqual(merged.deviceID, "A")
    }

    func testShouldApply() {
        let remote = snapshot(device: "B", at: 100)
        XCTAssertTrue(SyncSnapshot.shouldApply(remote: remote, deviceID: "A", lastApplied: nil))
        XCTAssertTrue(SyncSnapshot.shouldApply(remote: remote, deviceID: "A", lastApplied: Date(timeIntervalSince1970: 50)))
        XCTAssertFalse(SyncSnapshot.shouldApply(remote: remote, deviceID: "A", lastApplied: Date(timeIntervalSince1970: 100)))
        XCTAssertFalse(SyncSnapshot.shouldApply(remote: remote, deviceID: "B", lastApplied: nil), "own upload")
    }

    func testRoundTripsThroughJSON() throws {
        let original = snapshot(device: "A", at: 1, rules: ["*.example.com"], profiles: [UUID()],
                                bindings: ["a": "b"], names: ["c": "d"], engine: "google")
        let decoded = try JSONDecoder().decode(SyncSnapshot.self, from: JSONEncoder().encode(original))
        XCTAssertEqual(decoded, original)
    }
}

final class ExpiryReminderTests: XCTestCase {
    func testReminderDates() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        let notAfter = calendar.date(from: DateComponents(year: 2027, month: 3, day: 31, hour: 12))!
        let early = calendar.date(from: DateComponents(year: 2027, month: 1, day: 1))!

        let first = ExpiryReminderPolicy.reminderDate(notAfter: notAfter, now: early, calendar: calendar)
        XCTAssertEqual(first, calendar.date(from: DateComponents(year: 2027, month: 3, day: 17, hour: 9)))

        let late = calendar.date(from: DateComponents(year: 2027, month: 3, day: 25))!
        let second = ExpiryReminderPolicy.reminderDate(notAfter: notAfter, now: late, calendar: calendar)
        XCTAssertEqual(second, calendar.date(from: DateComponents(year: 2027, month: 3, day: 30, hour: 9)))

        XCTAssertNil(ExpiryReminderPolicy.reminderDate(notAfter: notAfter, now: notAfter, calendar: calendar))
    }
}
