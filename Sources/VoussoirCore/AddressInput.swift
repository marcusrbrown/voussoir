import Foundation

/// What typed text means: an address to open, or words to search for.
public enum AddressInput: Equatable, Sendable {
    case address(String)
    case search(String)

    /// Nil for blank text.
    public init?(_ text: String) {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if let url = Self.address(text) { self = .address(url) } else { self = .search(text) }
    }

    /// Where it leads. `template` is a search engine's address, with `%s` for the words.
    public func url(searchingWith template: String) -> String {
        switch self {
        case .address(let url): url
        case .search(let words):
            // Query encoding leaves "+" and "&" alone, which would change the search.
            template.replacing("%s", with: words.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(.init(charactersIn: "-._~"))) ?? "")
        }
    }

    private static let schemes: Set<String> = [
        "http", "https", "file", "about", "chrome", "chrome-extension", "view-source", "data", "blob",
    ]

    private static func address(_ text: String) -> String? {
        if let colon = text.firstIndex(of: ":"), schemes.contains(text[..<colon].lowercased()) { return text }
        guard !text.contains(where: \.isWhitespace) else { return nil }
        if text.hasPrefix("/") { return URL(fileURLWithPath: text).absoluteString }

        let host = text.prefix { !"/?#".contains($0) }
        // A name before "@" is an e-mail address, not a host.
        guard !host.isEmpty, !host.contains("@") else { return nil }
        let isIPv6 = host.hasPrefix("[") && host.contains("]")
        let parts = isIPv6 ? [] : host.split(separator: ":", omittingEmptySubsequences: false)
        if parts.count > 2 || (parts.count == 2 && UInt16(parts[1]) == nil) { return nil }
        let name = isIPv6 ? "" : parts[0].lowercased()
        let labels = name.split(separator: ".", omittingEmptySubsequences: false)
        let isIPv4 = labels.count == 4 && labels.allSatisfy { UInt8($0) != nil }

        // Machines on this network rarely have a certificate.
        if isIPv6 || isIPv4 || name == "localhost" || [".local", ".localhost", ".home.arpa", ".lan"].contains(where: name.hasSuffix) {
            return "http://\(text)"
        }
        if parts.count == 2, labels.count == 1 { return "http://\(text)" }
        guard labels.count > 1, labels.allSatisfy({ !$0.isEmpty }), let last = labels.last, last.count > 1,
              last.allSatisfy(\.isLetter) || last.hasPrefix("xn--") else { return nil }
        return "https://\(text)"
    }
}
