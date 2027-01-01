import Foundation

/// A site's cookies, on their way from Chromium to WebKit.
public enum SiteCookies {
    /// Whether one of a site's hosts gets a cookie for `domain`. Those of other hosts stay out, as they can be someone else's.
    public static func belong(_ domain: String, to hosts: [String]) -> Bool {
        let domain = domain.lowercased()
        // With a dot it is for what is below it too.
        return hosts.contains { domain.hasPrefix(".") ? ".\($0)".hasSuffix(domain) : $0 == domain }
    }

    /// The ones of a site's hosts in Chromium's answer to Network.getAllCookies. Not those that are only for the site inside
    /// another one.
    public static func read(_ answer: [String: Any], for hosts: [String], now: Date = .now) -> [HTTPCookie] {
        (answer["cookies"] as? [[String: Any]] ?? []).compactMap { cookie in
            guard let domain = cookie["domain"] as? String, belong(domain, to: hosts), cookie["partitionKey"] == nil, cookie["partitionKeyOpaque"] == nil else { return nil }
            var properties: [HTTPCookiePropertyKey: Any] = [.domain: domain, .path: cookie["path"] as? String ?? "/"]
            if cookie["session"] as? Bool == true {
                properties[.discard] = "TRUE"
            } else {
                let expires = Date(timeIntervalSince1970: cookie["expires"] as? Double ?? 0)
                guard expires > now else { return nil }
                properties[.expires] = expires
            }
            if cookie["secure"] as? Bool == true { properties[.secure] = "TRUE" }
            // Foundation reads this one, without a name for it.
            if cookie["httpOnly"] as? Bool == true { properties[HTTPCookiePropertyKey("HttpOnly")] = "TRUE" }
            switch cookie["sameSite"] as? String {
            case "Strict": properties[.sameSitePolicy] = HTTPCookieStringPolicy.sameSiteStrict.rawValue
            case "Lax": properties[.sameSitePolicy] = HTTPCookieStringPolicy.sameSiteLax.rawValue
            default: break
            }
            (properties[.name], properties[.value]) = (cookie["name"], cookie["value"])
            return HTTPCookie(properties: properties)
        }
    }
}
