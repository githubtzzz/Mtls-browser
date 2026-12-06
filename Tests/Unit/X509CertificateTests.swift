import XCTest
@testable import MTLSBrowser

final class X509CertificateTests: XCTestCase {
    func testParsesRootCA() throws {
        let ca = try Fixtures.certificate("ca")
        XCTAssertEqual(ca.subject.commonName, "mTLS Browser Test Root CA")
        XCTAssertEqual(ca.subject.organization, "mTLS Browser Test")
        XCTAssertTrue(ca.isCA)
        XCTAssertTrue(ca.isSelfIssued)
        XCTAssertEqual(ca.fingerprint, Fixtures.caFingerprint)
        XCTAssertEqual(ca.publicKeyAlgorithm, .rsa)
        // notAfter is encoded as GeneralizedTime (year > 2049)
        XCTAssertEqual(Calendar(identifier: .gregorian).component(.year, from: ca.notAfter), 2056)
        XCTAssertLessThan(ca.notBefore, ca.notAfter)
    }

    func testParsesClientCertificate() throws {
        let client = try Fixtures.certificate("client")
        let ca = try Fixtures.certificate("ca")
        XCTAssertEqual(client.subject.commonName, "Alice Example")
        XCTAssertEqual(client.issuer.der, ca.subject.der)
        XCTAssertFalse(client.isCA)
        XCTAssertTrue(client.allowsClientAuth)
        XCTAssertEqual(client.extendedKeyUsages, [X509Certificate.ekuClientAuth])
        XCTAssertEqual(client.subjectAlternativeNames, ["email:alice@example.test"])
        XCTAssertEqual(client.fingerprint, Fixtures.clientFingerprint)
        XCTAssertEqual(client.subject.displayString, "CN=Alice Example, O=mTLS Browser Test, C=DE")
        XCTAssertTrue(client.isValid(at: client.notBefore.addingTimeInterval(60)))
        XCTAssertFalse(client.isValid(at: client.notAfter.addingTimeInterval(60)))
    }

    func testParsesECCertificate() throws {
        let chainClient = try Fixtures.certificate("chain-client")
        XCTAssertEqual(chainClient.publicKeyAlgorithm, .ec(curve: "1.2.840.10045.3.1.7"))
        XCTAssertEqual(chainClient.publicKeyAlgorithm.displayName, "ECDSA P-256")
        XCTAssertEqual(chainClient.issuer.commonName, "mTLS Browser Test Intermediate CA")
    }

    func testOIDDecoding() throws {
        let element = try DERReader.parse(Data([0x06, 0x09, 0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x01, 0x01]))
        XCTAssertEqual(try DERReader.oid(element), "1.2.840.113549.1.1.1")
    }

    func testUTCTimePivot() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!  // UTCTime is UTC; local zones shift the year
        let before = try DERReader.parse(Data(DERBuilder.tlv(DERTag.utcTime, Array("491231235959Z".utf8))))
        let after = try DERReader.parse(Data(DERBuilder.tlv(DERTag.utcTime, Array("500101000000Z".utf8))))
        XCTAssertEqual(calendar.component(.year, from: try DERReader.time(before)), 2049)
        XCTAssertEqual(calendar.component(.year, from: try DERReader.time(after)), 1950)
    }

    func testTruncatedInputThrows() {
        XCTAssertThrowsError(try DERReader.parse(Data([0x30, 0x05, 0x01])))
        XCTAssertThrowsError(try X509Certificate(der: Data([0x30, 0x00])))
    }

    func testNameEquivalenceIgnoresEncodingAndCase() throws {
        let utf8 = try X509Name(der: DERBuilder.name(cn: "Test  CA"))
        let printable = try X509Name(der: DERBuilder.name(cn: "test ca", stringTag: DERTag.printableString))
        let other = try X509Name(der: DERBuilder.name(cn: "Other CA"))
        XCTAssertNotEqual(utf8.der, printable.der)
        XCTAssertTrue(utf8.isEquivalent(to: printable))
        XCTAssertFalse(utf8.isEquivalent(to: other))
    }
}

final class CertificateFileParserTests: XCTestCase {
    func testPEMBundle() throws {
        let certificates = try CertificateFileParser.certificates(from: Fixtures.data("chain", "pem"))
        XCTAssertEqual(certificates.count, 2)
    }

    func testDER() throws {
        let certificates = try CertificateFileParser.certificates(from: Fixtures.data("ca", "der"))
        XCTAssertEqual(certificates.count, 1)
    }

    func testGarbageThrows() {
        XCTAssertThrowsError(try CertificateFileParser.certificates(from: Data("hello".utf8)))
    }

    func testImportFileKind() {
        XCTAssertEqual(ImportFileKind(url: URL(fileURLWithPath: "/a/b.P12")), .pkcs12)
        XCTAssertEqual(ImportFileKind(url: URL(fileURLWithPath: "/a/b.pfx")), .pkcs12)
        XCTAssertEqual(ImportFileKind(url: URL(fileURLWithPath: "/a/b.pem")), .certificate)
        XCTAssertNil(ImportFileKind(url: URL(fileURLWithPath: "/a/b.txt")))
    }
}
