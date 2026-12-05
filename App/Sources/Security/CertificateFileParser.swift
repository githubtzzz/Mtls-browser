import Foundation
import Security
import UniformTypeIdentifiers

enum CertificateFileError: LocalizedError {
    case noCertificates

    var errorDescription: String? {
        String(localized: "The file does not contain any certificates.")
    }
}

/// Reads one or many X.509 certificates from PEM or DER data.
enum CertificateFileParser {
    static func certificates(from data: Data) throws -> [SecCertificate] {
        var ders: [Data] = []
        if let text = String(data: data, encoding: .utf8), text.contains("-----BEGIN CERTIFICATE-----") {
            ders = pemBlocks(in: text, label: "CERTIFICATE")
        } else {
            ders = [data]
        }
        let certificates = ders.compactMap { SecCertificateCreateWithData(nil, $0 as CFData) }
        guard !certificates.isEmpty else { throw CertificateFileError.noCertificates }
        return certificates
    }

    static func pemBlocks(in text: String, label: String) -> [Data] {
        let begin = "-----BEGIN \(label)-----"
        let end = "-----END \(label)-----"
        var result: [Data] = []
        var remainder = Substring(text)
        while let start = remainder.range(of: begin),
              let stop = remainder.range(of: end, range: start.upperBound..<remainder.endIndex) {
            let body = remainder[start.upperBound..<stop.lowerBound]
            if let data = Data(base64Encoded: String(body), options: .ignoreUnknownCharacters) {
                result.append(data)
            }
            remainder = remainder[stop.upperBound...]
        }
        return result
    }
}

/// File types the app knows how to import.
enum ImportFileKind {
    case pkcs12
    case certificate

    static let pkcs12Types: [UTType] = [.pkcs12]
    static var certificateTypes: [UTType] {
        var types: [UTType] = [.x509Certificate]
        for ext in ["pem", "crt", "cer", "der"] {
            if let type = UTType(filenameExtension: ext), !types.contains(type) {
                types.append(type)
            }
        }
        return types
    }

    init?(url: URL) {
        switch url.pathExtension.lowercased() {
        case "p12", "pfx":
            self = .pkcs12
        case "pem", "crt", "cer", "der":
            self = .certificate
        default:
            return nil
        }
    }
}
