import Foundation
import Security
import XCTest
@testable import MTLSBrowser

enum Fixtures {
    static let password = "test"
    static let clientFingerprint = "fc63e49fc7c3de9bbd2710e12b0c36cf7a7b2bb799ea51897b7d5c7eef8cf183"
    static let caFingerprint = "15550bb094056d91bb01031c1539d8e88c67190ceeb3d74c702b4bba120509c6"
    static let chainClientFingerprint = "e6d0ca78c7295fc31ffd26a898cac1fdb3f6ea1ebdbe966192687a8e26570375"

    private final class BundleToken {}

    static func data(_ name: String, _ ext: String) throws -> Data {
        let bundle = Bundle(for: BundleToken.self)
        let url = try XCTUnwrap(bundle.url(forResource: name, withExtension: ext), "missing fixture \(name).\(ext)")
        return try Data(contentsOf: url)
    }

    static func certificate(_ name: String) throws -> X509Certificate {
        let secCertificate = try XCTUnwrap(CertificateFileParser.certificates(from: data(name, "pem")).first)
        return try X509Certificate(der: SecCertificateCopyData(secCertificate) as Data)
    }

    static func identity(_ name: String) throws -> ClientIdentity {
        let contents = try XCTUnwrap(PKCS12Importer.parse(data(name, "p12"), password: password).first)
        let certificate = try X509Certificate(der: SecCertificateCopyData(contents.certificate) as Data)
        return ClientIdentity(identity: contents.identity,
                              certificate: certificate,
                              displayName: name,
                              chain: contents.chain,
                              importedAt: Date())
    }
}

/// Tiny DER encoder for hand-built test structures.
enum DERBuilder {
    static func tlv(_ tag: UInt8, _ content: [UInt8]) -> [UInt8] {
        precondition(content.count < 128)
        return [tag, UInt8(content.count)] + content
    }

    static func name(cn: String, stringTag: UInt8 = DERTag.utf8String) -> Data {
        let oid = tlv(DERTag.oid, [0x55, 0x04, 0x03])
        let value = tlv(stringTag, Array(cn.utf8))
        let atv = tlv(DERTag.sequence, oid + value)
        let rdn = tlv(DERTag.set, atv)
        return Data(tlv(DERTag.sequence, rdn))
    }
}
