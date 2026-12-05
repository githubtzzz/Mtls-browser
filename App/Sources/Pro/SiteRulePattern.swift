import Foundation

/// A host pattern for a site rule: `intranet.example.com`, `*.example.com`,
/// optionally with a port (`git.example.com:8443`). Without a port it matches any port.
/// `*.example.com` matches every subdomain at any depth, but not `example.com` itself.
struct SiteRulePattern: Equatable, Hashable {
    let host: String
    let isWildcard: Bool
    let port: Int?

    enum ParseError: Error, Equatable {
        case empty
        case invalidCharacters
        case wildcardPosition
        case invalidPort
    }

    init(host: String, isWildcard: Bool, port: Int?) {
        self.host = host
        self.isWildcard = isWildcard
        self.port = port
    }

    static func parse(_ input: String) -> Result<SiteRulePattern, ParseError> {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        // Accept pasted URLs.
        if let range = text.range(of: "://") { text = String(text[range.upperBound...]) }
        if let slash = text.firstIndex(of: "/") { text = String(text[..<slash]) }
        if let at = text.lastIndex(of: "@") { text = String(text[text.index(after: at)...]) }
        guard !text.isEmpty else { return .failure(.empty) }

        var port: Int?
        if let colon = text.lastIndex(of: ":") {
            let portText = text[text.index(after: colon)...]
            guard let value = Int(portText), (1...65_535).contains(value) else { return .failure(.invalidPort) }
            port = value
            text = String(text[..<colon])
        }

        var isWildcard = false
        if text.hasPrefix("*.") {
            isWildcard = true
            text.removeFirst(2)
        }
        if text.contains("*") { return .failure(.wildcardPosition) }
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789.-")
        guard !text.isEmpty,
              text.unicodeScalars.allSatisfy(allowed.contains),
              !text.hasPrefix("."), !text.hasSuffix("."), !text.contains("..") else {
            return .failure(text.isEmpty ? .empty : .invalidCharacters)
        }
        return .success(SiteRulePattern(host: text, isWildcard: isWildcard, port: port))
    }

    /// The canonical text, e.g. `*.example.com:8443`.
    var normalized: String {
        (isWildcard ? "*." : "") + host + (port.map { ":\($0)" } ?? "")
    }

    /// `hostKey` as produced by `HostKey.make`: `host` or `host:port` (port only when not 443).
    func matches(hostKey: String) -> Bool {
        let (candidateHost, candidatePort) = Self.split(hostKey)
        if let port, port != candidatePort { return false }
        if isWildcard {
            return candidateHost.hasSuffix("." + host)
        }
        return candidateHost == host
    }

    /// Higher wins: exact hosts beat wildcards, longer wildcards beat shorter ones,
    /// a given port beats any port.
    var specificity: Int {
        let labels = host.split(separator: ".").count
        return (isWildcard ? 0 : 10_000) + labels * 10 + (port == nil ? 0 : 1)
    }

    static func split(_ hostKey: String) -> (host: String, port: Int) {
        let key = hostKey.lowercased()
        // IPv6 literals ("[::1]:8443") and plain hosts.
        if key.hasPrefix("["), let close = key.firstIndex(of: "]") {
            let host = String(key[key.index(after: key.startIndex)..<close])
            let rest = key[key.index(after: close)...]
            if rest.hasPrefix(":"), let port = Int(rest.dropFirst()) { return (host, port) }
            return (host, 443)
        }
        let parts = key.split(separator: ":", omittingEmptySubsequences: false)
        if parts.count == 2, let port = Int(parts[1]) {
            return (String(parts[0]), port)
        }
        return (key, 443)
    }
}

/// What a site rule says to do for a matching host.
enum SiteRuleAction: Equatable {
    case use(fingerprint: String)
    case noCertificate
}

enum SiteRuleResolver {
    struct Candidate {
        let pattern: SiteRulePattern
        let action: SiteRuleAction
    }

    /// The most specific matching rule, if any.
    static func resolve(hostKey: String, rules: [Candidate]) -> SiteRuleAction? {
        rules
            .filter { $0.pattern.matches(hostKey: hostKey) }
            .max { $0.pattern.specificity < $1.pattern.specificity }?
            .action
    }
}
