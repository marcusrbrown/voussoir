import CryptoKit
import Foundation

/// Sites that open in WebKit. The large streaming services refuse Chromium's Widevine without a paid certification; WebKit
/// plays them with Apple's FairPlay, which every Mac app may use.
enum StreamingSites {
    /// Each stands for its subdomains too. These are players, not whole companies: other sites sign people in through
    /// accounts.spotify.com and the like, which has to finish in the engine it started in.
    private static let hosts = [
        "netflix.com", "disneyplus.com", "max.com", "hbomax.com", "primevideo.com", "hulu.com", "paramountplus.com",
        "peacocktv.com", "tv.apple.com", "music.apple.com", "open.spotify.com", "listen.tidal.com", "www.deezer.com",
        "crunchyroll.com", "hotstar.com", "jiohotstar.com", "skyshowtime.com", "nowtv.com", "wowtv.de", "showmax.com",
        "joyn.de", "joyn.at", "joyn.ch", "rakuten.tv", "v.qq.com",
    ]

    static func includes(_ url: URL, host: String) -> Bool {
        if hosts.contains(where: { host.isSite($0) }) { return true }
        // Amazon's shops share their address with Prime Video; amazon.com, amazon.de, amazon.co.uk.
        if host.wholeMatch(of: /music\.amazon\.[a-z.]{2,6}/) != nil { return true }
        return host.wholeMatch(of: /(www\.)?amazon\.[a-z.]{2,6}/) != nil && (url.path() + "/").hasPrefix("/gp/video/")
    }
}

extension String {
    fileprivate func isSite(_ site: String) -> Bool { self == site || hasSuffix("." + site) }
}

extension Workspace {
    private static func webAddress(_ url: String) -> (url: URL, host: String)? {
        guard let parsed = URL(string: url), ["http", "https"].contains(parsed.scheme?.lowercased()), let host = parsed.host()?.lowercased(),
              !host.isEmpty else { return nil }
        return (parsed, host)
    }

    /// Whether an address opens in WebKit instead of Chromium: the user's choice for the site, or else the built-in list.
    public func usesWebKit(_ url: String) -> Bool {
        guard let (parsed, host) = Self.webAddress(url) else { return false }
        let choices = (webKitSites ?? [:]).filter { host.isSite($0.key) }
        return choices.max { $0.key.count < $1.key.count }?.value ?? StreamingSites.includes(parsed, host: host)
    }

    /// The hosts whose logins go along to WebKit with an address: its own, and the one with or without "www.", which often leads
    /// to it, when that opens in WebKit too. None when the address does not.
    public func webKitHosts(of url: String) -> [String] {
        guard usesWebKit(url), let (_, host) = Self.webAddress(url), var parts = URLComponents(string: url) else { return [] }
        let other = host.hasPrefix("www.") ? String(host.dropFirst(4)) : "www." + host
        parts.host = other
        return parts.string.map(usesWebKit) == true ? [host, other] : [host]
    }

    /// Chooses the engine for an address's whole site.
    public mutating func setUsesWebKit(_ on: Bool, for url: String) {
        guard let (_, host) = Self.webAddress(url) else { return }
        let site = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        webKitSites?[site] = nil
        // Only what differs from the list is a choice.
        if usesWebKit(url) != on { webKitSites = (webKitSites ?? [:]).merging([site: on]) { $1 } }
        if webKitSites?.isEmpty == true { webKitSites = nil }
    }
}

/// WebKit keeps cookies and site data by identifier, in ~/Library/WebKit rather than in our folder. The identifiers come
/// from a number that is kept in the folder, so a new folder never starts with an old one's logins.
public struct WebKitStores: Sendable {
    private let seed: String

    public init(paths: AppPaths) {
        let file = paths.root.appending(path: "webkit-stores")
        if let saved = try? String(contentsOf: file, encoding: .utf8), UUID(uuidString: saved) != nil {
            seed = saved
        } else {
            seed = UUID().uuidString
            try? seed.write(to: file, atomically: true, encoding: .utf8)
        }
    }

    public func id(for profile: Profile.ID) -> UUID {
        let digest = Array(SHA256.hash(data: Data("\(seed)|\(profile)".utf8)))
        return digest.withUnsafeBytes { NSUUID(uuidBytes: $0.bindMemory(to: UInt8.self).baseAddress!) as UUID }
    }
}
