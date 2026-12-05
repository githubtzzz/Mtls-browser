import Foundation

/// Minimal ASN.1 DER reader – just enough to inspect X.509 certificates.
/// iOS offers no public API for validity dates, issuer DN or extensions,
/// so we parse the certificate ourselves (read-only, never used for trust decisions).
struct DERElement {
    let tag: UInt8
    /// Complete TLV encoding (tag + length + content).
    let raw: Data
    /// Content octets only.
    let content: Data

    var isConstructed: Bool { tag & 0x20 != 0 }
    var tagClass: UInt8 { tag & 0xC0 }
    var tagNumber: UInt8 { tag & 0x1F }

    func children() throws -> [DERElement] {
        try DERReader.parseAll(content)
    }
}

enum DERError: Error, Equatable {
    case truncated
    case unsupportedLength
    case unsupportedTag
    case unexpectedStructure(String)
}

enum DERTag {
    static let boolean: UInt8 = 0x01
    static let integer: UInt8 = 0x02
    static let bitString: UInt8 = 0x03
    static let octetString: UInt8 = 0x04
    static let null: UInt8 = 0x05
    static let oid: UInt8 = 0x06
    static let utf8String: UInt8 = 0x0C
    static let printableString: UInt8 = 0x13
    static let teletexString: UInt8 = 0x14
    static let ia5String: UInt8 = 0x16
    static let utcTime: UInt8 = 0x17
    static let generalizedTime: UInt8 = 0x18
    static let universalString: UInt8 = 0x1C
    static let bmpString: UInt8 = 0x1E
    static let sequence: UInt8 = 0x30
    static let set: UInt8 = 0x31
}

enum DERReader {
    static func parse(_ data: Data) throws -> DERElement {
        let bytes = [UInt8](data)
        var offset = 0
        let element = try parse(bytes, offset: &offset)
        return element
    }

    static func parseAll(_ data: Data) throws -> [DERElement] {
        let bytes = [UInt8](data)
        var offset = 0
        var result: [DERElement] = []
        while offset < bytes.count {
            result.append(try parse(bytes, offset: &offset))
        }
        return result
    }

    private static func parse(_ bytes: [UInt8], offset: inout Int) throws -> DERElement {
        let start = offset
        guard offset < bytes.count else { throw DERError.truncated }
        let tag = bytes[offset]
        guard tag & 0x1F != 0x1F else { throw DERError.unsupportedTag }
        offset += 1

        guard offset < bytes.count else { throw DERError.truncated }
        let first = bytes[offset]
        offset += 1
        var length = 0
        if first & 0x80 == 0 {
            length = Int(first)
        } else {
            let count = Int(first & 0x7F)
            guard count >= 1, count <= 4 else { throw DERError.unsupportedLength }
            guard offset + count <= bytes.count else { throw DERError.truncated }
            for _ in 0..<count {
                length = (length << 8) | Int(bytes[offset])
                offset += 1
            }
        }
        guard length >= 0, offset + length <= bytes.count else { throw DERError.truncated }
        let content = Data(bytes[offset..<(offset + length)])
        offset += length
        let raw = Data(bytes[start..<offset])
        return DERElement(tag: tag, raw: raw, content: content)
    }

    // MARK: - Primitive decoders

    static func oid(_ element: DERElement) throws -> String {
        guard element.tag == DERTag.oid else { throw DERError.unexpectedStructure("OID expected") }
        let bytes = [UInt8](element.content)
        guard let first = bytes.first else { throw DERError.truncated }
        var arcs: [UInt64] = []
        let firstArc: UInt64 = first < 40 ? 0 : (first < 80 ? 1 : 2)
        arcs.append(firstArc)
        arcs.append(UInt64(first) - firstArc * 40)
        var value: UInt64 = 0
        for byte in bytes.dropFirst() {
            value = (value << 7) | UInt64(byte & 0x7F)
            if byte & 0x80 == 0 {
                arcs.append(value)
                value = 0
            }
        }
        return arcs.map(String.init).joined(separator: ".")
    }

    static func string(_ element: DERElement) -> String? {
        let content = element.content
        switch element.tag {
        case DERTag.utf8String:
            return String(data: content, encoding: .utf8)
        case DERTag.printableString, DERTag.ia5String:
            return String(data: content, encoding: .ascii)
        case DERTag.teletexString:
            return String(data: content, encoding: .isoLatin1)
        case DERTag.bmpString:
            return String(data: content, encoding: .utf16BigEndian)
        case DERTag.universalString:
            return String(data: content, encoding: .utf32BigEndian)
        default:
            // Context-specific IA5 (e.g. SubjectAltName dNSName) and unknown types.
            return String(data: content, encoding: .utf8)
        }
    }

    static func time(_ element: DERElement) throws -> Date {
        guard let text = String(data: element.content, encoding: .ascii) else {
            throw DERError.unexpectedStructure("time not ASCII")
        }
        var digits = Array(text)
        guard digits.last == "Z" else { throw DERError.unexpectedStructure("time must be UTC") }
        digits.removeLast()

        func number(_ range: Range<Int>) throws -> Int {
            guard range.upperBound <= digits.count, let value = Int(String(digits[range])) else {
                throw DERError.unexpectedStructure("invalid time")
            }
            return value
        }

        var components = DateComponents()
        var index: Int
        switch element.tag {
        case DERTag.utcTime:
            let year = try number(0..<2)
            // RFC 5280 4.1.2.5.1: YY >= 50 → 19YY, otherwise 20YY.
            components.year = year >= 50 ? 1900 + year : 2000 + year
            index = 2
        case DERTag.generalizedTime:
            components.year = try number(0..<4)
            index = 4
        default:
            throw DERError.unexpectedStructure("time expected")
        }
        components.month = try number(index..<(index + 2))
        components.day = try number((index + 2)..<(index + 4))
        components.hour = try number((index + 4)..<(index + 6))
        components.minute = try number((index + 6)..<(index + 8))
        if digits.count >= index + 10 {
            components.second = try number((index + 8)..<(index + 10))
        } else {
            components.second = 0
        }

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        guard let date = calendar.date(from: components) else {
            throw DERError.unexpectedStructure("invalid date")
        }
        return date
    }
}
