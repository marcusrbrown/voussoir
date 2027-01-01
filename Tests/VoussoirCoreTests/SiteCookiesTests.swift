import Foundation
import Testing
@testable import VoussoirCore

@Suite struct SiteCookiesTests {
    private let now = Date.now
    /// Foundation shortens what lasts longer than 400 days.
    private var later: Double { now.timeIntervalSince1970.rounded() + 30 * 86400 }

    private func cookie(_ name: String, _ domain: String, _ more: [String: Any] = [:]) -> [String: Any] {
        ["name": name, "value": "v", "domain": domain, "path": "/", "session": false, "expires": later].merging(more) { $1 }
    }

    private func read(_ cookies: [String: Any]..., for url: String = "https://www.example.com/watch") -> [HTTPCookie] {
        SiteCookies.read(["cookies": cookies], for: url, now: now)
    }

    @Test func onlyTheSitesOwnCookiesGo() {
        let found = read(
            cookie("whole", ".example.com"), cookie("page", "www.example.com"), cookie("bare", "example.com"), cookie("beside", "console.aws.example.com"),
            cookie("other", ".example.org"), cookie("lookalike", "notexample.com"), cookie("suffix", "com"))
        #expect(found.map(\.name) == ["whole", "page", "bare"])
        #expect(read(cookie("page", "www.example.com"), cookie("below", "api.example.com"), for: "https://example.com").map(\.name) == ["page"])
        // A player beside other things of the same company, and a name that many share.
        let player = read(cookie("whole", ".example.com"), cookie("bare", "example.com"), cookie("beside", "account.example.com"), for: "https://tv.example.com")
        #expect(player.map(\.name) == ["whole"])
        #expect(read(cookie("a", "one.azurewebsites.net"), cookie("b", "two.azurewebsites.net"), for: "https://one.azurewebsites.net").map(\.name) == ["a"])
        #expect(read(cookie("a", ".one.co.uk"), cookie("b", ".two.co.uk"), for: "https://one.co.uk").map(\.name) == ["a"])
        #expect(read(cookie("a", "127.0.0.1"), cookie("b", "localhost"), for: "http://127.0.0.1:80").map(\.name) == ["a"])
        #expect(read(cookie("a", ".example.com"), for: "about:blank").isEmpty)
    }

    @Test func theyKeepWhatTheyAre() throws {
        let kept = try #require(read(cookie("a", ".example.com", ["httpOnly": true, "secure": true, "sameSite": "Strict", "path": "/tv"])).first)
        #expect(kept.isHTTPOnly && kept.isSecure && kept.sameSitePolicy == .sameSiteStrict && kept.path == "/tv" && kept.domain == ".example.com")
        #expect(kept.expiresDate == Date(timeIntervalSince1970: later) && !kept.isSessionOnly)
        let plain = try #require(read(cookie("b", "www.example.com", ["session": true, "expires": -1.0])).first)
        #expect(plain.isSessionOnly && !plain.isHTTPOnly && !plain.isSecure && plain.sameSitePolicy == nil && plain.domain == "www.example.com")
    }

    @Test func oldAndPartitionedOnesStay() {
        #expect(read(cookie("old", ".example.com", ["expires": later - 60 * 86400]), cookie("part", ".example.com", ["partitionKey": ["topLevelSite": "https://example.org"]])).isEmpty)
        #expect(read(cookie("opaque", ".example.com", ["partitionKeyOpaque": true]), cookie("nonce", ".example.com", ["partitionKeyOpaque": false])).isEmpty)
        #expect(SiteCookies.read([:], for: "https://example.com").isEmpty)
    }
}
