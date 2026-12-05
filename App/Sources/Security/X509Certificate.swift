import CryptoKit
import Foundation

/// One attribute of a distinguished name, e.g. CN=Alice.
struct X509NameAttribute: Hashable {
    let oid: String
    let value: String

    var shortName: String {
        X509NameAttribute.shortNames[oid] ?? oid
    }

    static let shortNames: [String: String] = [
        "2.5.4.3": "CN",
        "2.5.4.4": "SN",
        "2.5.4.5": "serialNumber",
        "2.5.4.6": "C",
        "2.5.4.7": "L",
        "2.5.4.8": "ST",
        "2.5.4.9": "street",
        "2.5.4.10": "O",
        "2.5.4.11": "OU",
        "2.5.4.12": "title",
        "2.5.4.42": "GN",
        "2.5.4.97": "organizationIdentifier",
        "1.2.840.113549.1.9.1": "E",
        "0.9.2342.19200300.100.1.1": "UID",
        "0.9.2342.19200300.100.1.25": "DC",
    ]
}

/// An X.501 Name (issuer or subject).
struct X509Name: Hashable {
    /// DER encoding of the Name SEQUENCE – exactly what TLS servers send in
    /// the CertificateRequest "certificate_authorities" list.
    let der: Data
    let attributes: [X509NameAttribute]

    var commonName: String? {
        attributes.last { $0.oid == "2.5.4.3" }?.value
    }

    var organization: String? {
        attributes.first { $0.oid == "2.5.4.10" }?.value
    }

    /// RFC 4514-like rendering, most significant RDN last (like OpenSSL's default order reversed).
    var displayString: String {
        attributes.reversed().map { "\($0.shortName)=\($0.value)" }.joined(separator: ", ")
    }

    /// Human readable short label (CN, else O, else full DN).
    var shortDisplay: String {
        commonName ?? organization ?? displayString
    }

    /// Loose comparison used as fallback when DER bytes differ only in string
    /// encoding (PrintableString vs UTF8String) or case/whitespace.
    func isEquivalent(to other: X509Name) -> Bool {
        if der == other.der { return true }
        guard attributes.count == other.attributes.count else { return false }
        return zip(attributes, other.attributes).allSatisfy { lhs, rhs in
            lhs.oid == rhs.oid && X509Name.normalize(lhs.value) == X509Name.normalize(rhs.value)
        }
    }

    static func normalize(_ value: String) -> String {
        value
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
            .lowercased()
    }

    init(der: Data) throws {
        self.der = der
        let name = try DERReader.parse(der)
        guard name.tag == DERTag.sequence else { throw DERError.unexpectedStructure("Name") }
        var attributes: [X509NameAttribute] = []
        for rdn in try name.children() {
            guard rdn.tag == DERTag.set else { throw DERError.unexpectedStructure("RDN") }
            for atv in try rdn.children() {
                let parts = try atv.children()
                guard parts.count >= 2 else { throw DERError.unexpectedStructure("AttributeTypeAndValue") }
                let oid = try DERReader.oid(parts[0])
                let value = DERReader.string(parts[1]) ?? parts[1].content.hexString
                attributes.append(X509NameAttribute(oid: oid, value: value))
            }
        }
        self.attributes = attributes
    }
}

enum PublicKeyAlgorithm: Hashable {
    case rsa
    case ec(curve: String?)
    case ed25519
    case other(String)

    var displayName: String {
        switch self {
        case .rsa: return "RSA"
        case .ec(let curve):
            switch curve {
            case "1.2.840.10045.3.1.7": return "ECDSA P-256"
            case "1.3.132.0.34": return "ECDSA P-384"
            case "1.3.132.0.35": return "ECDSA P-521"
            default: return "ECDSA"
            }
        case .ed25519: return "Ed25519"
        case .other(let oid): return oid
        }
    }
}

/// Read-only view of an X.509 certificate.
struct X509Certificate: Hashable {
    let der: Data
    let serialNumber: Data
    let issuer: X509Name
    let subject: X509Name
    let notBefore: Date
    let notAfter: Date
    let publicKeyAlgorithm: PublicKeyAlgorithm
    let extendedKeyUsages: [String]
    let isCA: Bool
    let subjectAlternativeNames: [String]

    static let ekuClientAuth = "1.3.6.1.5.5.7.3.2"
    static let ekuServerAuth = "1.3.6.1.5.5.7.3.1"
    static let ekuAny = "2.5.29.37.0"

    /// Lower-case hex SHA-256 over the DER encoding – used as stable identifier.
    var fingerprint: String {
        SHA256.hash(data: der).map { String(format: "%02x", $0) }.joined()
    }

    /// Upper-case, colon separated SHA-256 for display.
    var fingerprintDisplay: String {
        SHA256.hash(data: der).map { String(format: "%02X", $0) }.joined(separator: ":")
    }

    var serialNumberDisplay: String {
        serialNumber.map { String(format: "%02X", $0) }.joined(separator: ":")
    }

    var isSelfIssued: Bool { issuer.isEquivalent(to: subject) }

    /// True if the certificate may be used for TLS client authentication
    /// (no EKU extension means "any purpose").
    var allowsClientAuth: Bool {
        extendedKeyUsages.isEmpty
            || extendedKeyUsages.contains(Self.ekuClientAuth)
            || extendedKeyUsages.contains(Self.ekuAny)
    }

    func isValid(at date: Date = Date()) -> Bool {
        date >= notBefore && date <= notAfter
    }

    func daysUntilExpiry(from date: Date = Date()) -> Int {
        Calendar.current.dateComponents([.day], from: date, to: notAfter).day ?? 0
    }

    init(der: Data) throws {
        self.der = der
        let certificate = try DERReader.parse(der)
        guard certificate.tag == DERTag.sequence else { throw DERError.unexpectedStructure("Certificate") }
        let certParts = try certificate.children()
        guard let tbs = certParts.first, tbs.tag == DERTag.sequence else {
            throw DERError.unexpectedStructure("TBSCertificate")
        }
        var fields = try tbs.children()
        // Optional explicit version [0]
        if let first = fields.first, first.tag == 0xA0 {
            fields.removeFirst()
        }
        guard fields.count >= 6 else { throw DERError.unexpectedStructure("TBSCertificate fields") }
        guard fields[0].tag == DERTag.integer else { throw DERError.unexpectedStructure("serial") }
        serialNumber = fields[0].content
        issuer = try X509Name(der: fields[2].raw)

        let validity = try fields[3].children()
        guard validity.count == 2 else { throw DERError.unexpectedStructure("validity") }
        notBefore = try DERReader.time(validity[0])
        notAfter = try DERReader.time(validity[1])

        subject = try X509Name(der: fields[4].raw)

        // SubjectPublicKeyInfo ::= SEQUENCE { algorithm AlgorithmIdentifier, subjectPublicKey BIT STRING }
        let spki = try fields[5].children()
        let algorithm = try spki.first?.children() ?? []
        let algorithmOID = try algorithm.first.map(DERReader.oid) ?? ""
        switch algorithmOID {
        case "1.2.840.113549.1.1.1", "1.2.840.113549.1.1.10":
            publicKeyAlgorithm = .rsa
        case "1.2.840.10045.2.1":
            var curve: String?
            if algorithm.count > 1 {
                curve = try? DERReader.oid(algorithm[1])
            }
            publicKeyAlgorithm = .ec(curve: curve)
        case "1.3.101.112":
            publicKeyAlgorithm = .ed25519
        default:
            publicKeyAlgorithm = .other(algorithmOID)
        }

        var ekus: [String] = []
        var isCA = false
        var sans: [String] = []
        if let extensionsWrapper = fields.dropFirst(6).first(where: { $0.tag == 0xA3 }),
           let extensionList = try extensionsWrapper.children().first {
            for ext in try extensionList.children() {
                let parts = try ext.children()
                guard let oidElement = parts.first, let value = parts.last,
                      value.tag == DERTag.octetString else { continue }
                let oid = try DERReader.oid(oidElement)
                switch oid {
                case "2.5.29.37": // extKeyUsage
                    let sequence = try DERReader.parse(value.content)
                    ekus = try sequence.children().map(DERReader.oid)
                case "2.5.29.19": // basicConstraints
                    let sequence = try DERReader.parse(value.content)
                    if let flag = try sequence.children().first, flag.tag == DERTag.boolean {
                        isCA = flag.content.first.map { $0 != 0 } ?? false
                    }
                case "2.5.29.17": // subjectAltName
                    let sequence = try DERReader.parse(value.content)
                    for name in try sequence.children() {
                        switch name.tag {
                        case 0x81: // rfc822Name
                            if let text = DERReader.string(name) { sans.append("email:\(text)") }
                        case 0x82: // dNSName
                            if let text = DERReader.string(name) { sans.append("DNS:\(text)") }
                        case 0x86: // URI
                            if let text = DERReader.string(name) { sans.append("URI:\(text)") }
                        case 0x87: // iPAddress
                            sans.append("IP:\(X509Certificate.formatIP(name.content))")
                        default:
                            break
                        }
                    }
                default:
                    break
                }
            }
        }
        extendedKeyUsages = ekus
        self.isCA = isCA
        subjectAlternativeNames = sans
    }

    private static func formatIP(_ data: Data) -> String {
        let bytes = [UInt8](data)
        if bytes.count == 4 {
            return bytes.map(String.init).joined(separator: ".")
        }
        if bytes.count == 16 {
            return stride(from: 0, to: 16, by: 2)
                .map { String(format: "%x", (UInt16(bytes[$0]) << 8) | UInt16(bytes[$0 + 1])) }
                .joined(separator: ":")
        }
        return data.hexString
    }
}

extension Data {
    var hexString: String {
        map { String(format: "%02x", $0) }.joined()
    }
}
