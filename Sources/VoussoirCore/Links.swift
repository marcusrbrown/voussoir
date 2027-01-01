import Foundation

/// Where a link leads, seen from the page it is on.
public enum Links {
    /// Whether a click in a pinned tab opens over its page: when it leads to another site than the tab's, or asks for a new tab.
    /// `link` is the one under the pointer or with the focus, and `url` where it leads, which can differ. Without a link it is a
    /// script or a form, as for signing in, which needs the tab itself.
    public static func peek(from page: String, home: String, link: String, to url: String, opensTab: Bool) -> Bool {
        if opensTab { return host(url) != nil && host(link) != nil && link.prefix { $0 != "#" } != page.prefix { $0 != "#" } }
        return leave(page, for: link) && leave(page, for: url) && leave(home, for: url)
    }

    /// Whether a page may ask to open such a link in another app. Some would give that app a script or a file of the page's choice,
    /// as `applescript:` does with Script Editor.
    public static func canOpenApp(scheme: String) -> Bool { !refused.contains(scheme.lowercased()) }

    /// Chromium's `kDeniedSchemes`, in external_protocol_handler.cc.
    private static let refused: Set = [
        "afp", "applescript", "data", "disk", "disks", "file", "hcp", "ie.http", "javascript", "mk", "ms-help", "nntp", "res", "shell", "vbscript",
        "view-source", "vnd.ms.radio",
    ]

    /// Whether an address is on another site than the page.
    static func leave(_ page: String, for url: String) -> Bool {
        guard let from = host(page), let to = host(url) else { return false }
        return site(from) != site(to)
    }

    /// The site that an address is on.
    public static func siteName(of url: String) -> String? { host(url).map(site) }

    /// What someone registers, such as example.com, so that signing in at accounts.example.com stays on the site. The full
    /// list of suffixes is long and changes. This knows the common shapes, and otherwise takes two names for one site.
    static func site(_ host: String) -> String {
        let names = host.split(separator: ".")
        guard names.count > 2, !host.contains(":"), names.last?.allSatisfy(\.isNumber) == false else { return host }
        let two = names.suffix(2).joined(separator: "."), last = names[names.count - 1], second = names[names.count - 2]
        let isSuffix = shared.contains(two) || last.count == 2 && ["ac", "co", "com", "edu", "go", "gob", "gov", "ne", "net", "or", "org"].contains(second)
        return isSuffix ? names.suffix(3).joined(separator: ".") : two
    }

    /// Where everyone gets a site under the same name.
    private static let shared: Set = [
        "blogspot.com", "fly.dev", "github.io", "gitlab.io", "herokuapp.com", "netlify.app", "onrender.com", "pages.dev", "vercel.app", "web.app", "workers.dev",
    ]

    public static func host(_ url: String) -> String? {
        guard let url = URL(string: url), ["http", "https"].contains(url.scheme?.lowercased()), let host = url.host()?.lowercased(), !host.isEmpty else { return nil }
        return host
    }
}
