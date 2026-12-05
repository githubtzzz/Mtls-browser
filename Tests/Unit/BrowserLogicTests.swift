import XCTest
@testable import MTLSBrowser

final class URLInputParserTests: XCTestCase {
    private func parse(_ input: String) -> String? {
        URLInputParser.url(from: input, searchEngine: .duckDuckGo)?.absoluteString
    }

    func testExplicitURLs() {
        XCTAssertEqual(parse("https://example.com/path?q=1"), "https://example.com/path?q=1")
        XCTAssertEqual(parse("http://intranet"), "http://intranet")
        XCTAssertEqual(parse("  https://example.com  "), "https://example.com")
    }

    func testBareHosts() {
        XCTAssertEqual(parse("example.com"), "https://example.com")
        XCTAssertEqual(parse("sub.example.de/login"), "https://sub.example.de/login")
        XCTAssertEqual(parse("localhost"), "https://localhost")
        XCTAssertEqual(parse("localhost:8443"), "https://localhost:8443")
        XCTAssertEqual(parse("192.168.1.20:8443/x"), "https://192.168.1.20:8443/x")
        XCTAssertEqual(parse("10.0.0.1"), "https://10.0.0.1")
    }

    func testSearch() {
        XCTAssertEqual(parse("mtls client certificate"), "https://duckduckgo.com/?q=mtls%20client%20certificate")
        XCTAssertEqual(parse("1.5"), "https://duckduckgo.com/?q=1.5")
        XCTAssertEqual(parse("javascript:alert(1)"), "https://duckduckgo.com/?q=javascript:alert(1)")
        XCTAssertNil(parse("   "))
    }

    func testSearchEngines() {
        for engine in SearchEngine.allCases {
            XCTAssertNotNil(engine.searchURL(for: "a b"), engine.displayName)
        }
    }
}

final class HostKeyTests: XCTestCase {
    func testDefaultPortIsOmitted() {
        XCTAssertEqual(HostKey.make(host: "Example.COM", port: 443), "example.com")
        XCTAssertEqual(HostKey.make(host: "example.com", port: 8443), "example.com:8443")
        XCTAssertEqual(HostKey.make(url: URL(string: "https://example.com/x")!), "example.com")
        XCTAssertEqual(HostKey.make(url: URL(string: "https://example.com:9443/x")!), "example.com:9443")
    }
}

final class LoadErrorTests: XCTestCase {
    func testClassifiesTLSErrors() {
        let rejected = LoadError(url: nil, error: NSError(domain: NSURLErrorDomain, code: NSURLErrorClientCertificateRejected))
        XCTAssertEqual(rejected.kind, .clientCertificateRejected)
        XCTAssertTrue(rejected.isClientCertificateProblem)

        let untrusted = LoadError(url: nil, error: NSError(domain: NSURLErrorDomain, code: NSURLErrorServerCertificateUntrusted))
        XCTAssertEqual(untrusted.kind, .serverUntrusted)
        XCTAssertFalse(untrusted.isClientCertificateProblem)
    }
}

final class DownloadDestinationTests: XCTestCase {
    func testUniqueNames() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let first = DownloadManager.uniqueDestination(for: "cert.p12", in: directory)
        XCTAssertEqual(first.lastPathComponent, "cert.p12")
        try Data().write(to: first)
        XCTAssertEqual(DownloadManager.uniqueDestination(for: "cert.p12", in: directory).lastPathComponent, "cert (1).p12")
        XCTAssertEqual(DownloadManager.uniqueDestination(for: "../evil", in: directory).lastPathComponent, ".._evil")
    }
}
