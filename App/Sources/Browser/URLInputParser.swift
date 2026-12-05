import Foundation

enum SearchEngine: String, CaseIterable, Identifiable {
    case duckDuckGo
    case google
    case ecosia
    case startpage

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .duckDuckGo: return "DuckDuckGo"
        case .google: return "Google"
        case .ecosia: return "Ecosia"
        case .startpage: return "Startpage"
        }
    }

    func searchURL(for query: String) -> URL? {
        var components: URLComponents?
        switch self {
        case .duckDuckGo: components = URLComponents(string: "https://duckduckgo.com/")
        case .google: components = URLComponents(string: "https://www.google.com/search")
        case .ecosia: components = URLComponents(string: "https://www.ecosia.org/search")
        case .startpage: components = URLComponents(string: "https://www.startpage.com/do/search")
        }
        components?.queryItems = [URLQueryItem(name: "q", value: query)]
        return components?.url
    }
}

/// Turns address bar input into a URL: explicit URLs, bare hosts or a search query.
enum URLInputParser {
    static let allowedSchemes: Set<String> = ["http", "https", "about", "data", "file"]

    static func url(from rawInput: String, searchEngine: SearchEngine) -> URL? {
        let input = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else { return nil }
        let hasWhitespace = input.contains { $0.isWhitespace }

        // host:port[/path] → https
        if !hasWhitespace, input.range(of: #"^[A-Za-z0-9.\-\[\]]+:\d{1,5}(/.*)?$"#, options: .regularExpression) != nil {
            return URL(string: "https://\(input)")
        }

        // Explicit scheme
        if !hasWhitespace,
           let schemeRange = input.range(of: #"^[A-Za-z][A-Za-z0-9+.\-]*:"#, options: .regularExpression) {
            let scheme = input[schemeRange].dropLast().lowercased()
            if allowedSchemes.contains(scheme), let url = URL(string: input) {
                return url
            }
        }

        // Bare host, IP address or localhost
        if !hasWhitespace, looksLikeHost(input), let url = URL(string: "https://\(input)"), url.host != nil {
            return url
        }

        return searchEngine.searchURL(for: input)
    }

    private static func looksLikeHost(_ input: String) -> Bool {
        let hostPart = input.split(separator: "/", maxSplits: 1).first.map(String.init) ?? input
        if hostPart.lowercased() == "localhost" { return true }
        guard hostPart.contains("."), !hostPart.hasPrefix("."), !hostPart.hasSuffix(".") else { return false }
        let tld = hostPart.split(separator: ".").last ?? ""
        // IPv4 or a TLD made of letters
        let labels = hostPart.split(separator: ".")
        let isIPv4 = labels.count == 4 && labels.allSatisfy { label in
            label.allSatisfy(\.isASCII) && Int(label).map { (0...255).contains($0) } == true
        }
        return isIPv4 || (tld.count >= 2 && tld.allSatisfy(\.isLetter)) || tld.hasPrefix("xn--")
    }
}
