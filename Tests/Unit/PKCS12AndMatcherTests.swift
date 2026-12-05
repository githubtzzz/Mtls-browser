import XCTest
@testable import MTLSBrowser

final class PKCS12ImporterTests: XCTestCase {
    func testImportsModernPKCS12() throws {
        let contents = try PKCS12Importer.parse(Fixtures.data("client", "p12"), password: Fixtures.password)
        XCTAssertEqual(contents.count, 1)
        let der = SecCertificateCopyData(contents[0].certificate) as Data
        XCTAssertEqual(try X509Certificate(der: der).fingerprint, Fixtures.clientFingerprint)
    }

    func testImportsLegacyPKCS12() throws {
        let contents = try PKCS12Importer.parse(Fixtures.data("client-legacy", "p12"), password: Fixtures.password)
        XCTAssertEqual(contents.count, 1)
    }

    func testImportsChain() throws {
        let contents = try PKCS12Importer.parse(Fixtures.data("chain-client", "p12"), password: Fixtures.password)
        XCTAssertEqual(contents.count, 1)
        XCTAssertEqual(contents[0].chain.count, 2, "intermediate + root, leaf excluded")
    }

    func testWrongPassword() {
        XCTAssertThrowsError(try PKCS12Importer.parse(Fixtures.data("client", "p12"), password: "wrong")) { error in
            XCTAssertEqual(error as? PKCS12Error, .wrongPassword)
        }
    }

    func testCredentialCarriesChain() throws {
        let identity = try Fixtures.identity("chain-client")
        let credential = identity.credential()
        XCTAssertNotNil(credential.identity)
        XCTAssertEqual(credential.certificates.count, 2)
        XCTAssertEqual(credential.persistence, URLCredential.Persistence.none)
    }
}

final class IdentityMatcherTests: XCTestCase {
    func testMatchesIssuingCA() throws {
        let client = try Fixtures.identity("client")
        let ca = try Fixtures.certificate("ca")
        let other = try Fixtures.certificate("other-ca")
        XCTAssertTrue(IdentityMatcher.matches(client, acceptedIssuers: [ca.subject.der]))
        XCTAssertTrue(IdentityMatcher.matches(client, acceptedIssuers: [other.subject.der, ca.subject.der]))
        XCTAssertFalse(IdentityMatcher.matches(client, acceptedIssuers: [other.subject.der]))
    }

    func testEmptyListMatchesEverything() throws {
        XCTAssertTrue(IdentityMatcher.matches(try Fixtures.identity("client"), acceptedIssuers: []))
    }

    func testMatchesCAUpTheChain() throws {
        let chainClient = try Fixtures.identity("chain-client")
        let root = try Fixtures.certificate("ca")
        let intermediate = try Fixtures.certificate("intermediate")
        XCTAssertTrue(IdentityMatcher.matches(chainClient, acceptedIssuers: [root.subject.der]))
        XCTAssertTrue(IdentityMatcher.matches(chainClient, acceptedIssuers: [intermediate.subject.der]))
    }

    func testPartition() throws {
        let client = try Fixtures.identity("client")
        let chainClient = try Fixtures.identity("chain-client")
        let intermediate = try Fixtures.certificate("intermediate")
        let split = IdentityMatcher.partition([client, chainClient], acceptedIssuers: [intermediate.subject.der])
        XCTAssertEqual(split.matching.map(\.id), [chainClient.id])
        XCTAssertEqual(split.others.map(\.id), [client.id])
    }
}
