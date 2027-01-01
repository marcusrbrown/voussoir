import Foundation

/// A site's cookies, on their way from Chromium to WebKit.
public enum SiteCookies {
    /// Whether a cookie for `domain` is one that the page at an address gets, with or without "www." in front of the host, as one
    /// often leads to the other. Those of other hosts stay out, as they can be someone else's.
    public static func belong(_ domain: String, to url: String) -> Bool {
        guard let host = Links.host(url) else { return false }
        let domain = domain.lowercased(), name = domain.hasPrefix(".") ? String(domain.dropFirst()) : domain
        let site = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        // With the dot it is also for what is below it.
        return [site, "www." + site].contains(name) || domain.hasPrefix(".") && host.hasSuffix(domain)
    }

    /// The ones of an address's site in Chromium's answer to Network.getAllCookies. Not those that are only for the site
    /// inside another one.
    public static func read(_ answer: [String: Any], for url: String, now: Date = .now) -> [HTTPCookie] {
        (answer["cookies"] as? [[String: Any]] ?? []).compactMap { cookie in
            guard let domain = cookie["domain"] as? String, belong(domain, to: url), cookie["partitionKey"] == nil, cookie["partitionKeyOpaque"] == nil,
                  let name = cookie["name"] as? String, let value = cookie["value"] as? String else { return nil }
            var properties: [HTTPCookiePropertyKey: Any] = [.name: name, .value: value, .domain: domain, .path: cookie["path"] as? String ?? "/"]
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
            return HTTPCookie(properties: properties)
        }
    }
}
