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

    private func read(_ cookies: [String: Any]..., for hosts: [String] = ["www.example.com"]) -> [HTTPCookie] {
        SiteCookies.read(["cookies": cookies], for: hosts, now: now)
    }

    @Test func onlyWhatTheHostsGetGoes() {
        let all = [
            cookie("whole", ".example.com"), cookie("page", "www.example.com"), cookie("bare", "example.com"), cookie("beside", "console.aws.example.com"),
            cookie("below", "api.www.example.com"), cookie("other", ".example.org"), cookie("lookalike", "notexample.com"), cookie("suffix", "com")]
        func names(_ hosts: String...) -> [String] { SiteCookies.read(["cookies": all], for: hosts, now: now).map(\.name) }
        #expect(names("www.example.com") == ["whole", "page"])
        #expect(names("www.example.com", "example.com") == ["whole", "page", "bare"])
        #expect(names("example.com") == ["whole", "bare"])
        #expect(names("tv.example.com") == ["whole"])
        #expect(names().isEmpty)
        // A name that many share.
        #expect(read(cookie("a", "one.azurewebsites.net"), cookie("b", "two.azurewebsites.net"), for: ["one.azurewebsites.net"]).map(\.name) == ["a"])
        #expect(read(cookie("a", "127.0.0.1"), cookie("b", "localhost"), for: ["127.0.0.1"]).map(\.name) == ["a"])
    }

    @Test func hostsThatLeadToEachOther() {
        var workspace = Workspace.fresh()
        #expect(workspace.webKitHosts(of: "https://netflix.com/browse") == ["netflix.com", "www.netflix.com"])
        #expect(workspace.webKitHosts(of: "https://www.amazon.de/gp/video/storefront") == ["www.amazon.de", "amazon.de"])
        // The one without "www." opens in Chromium.
        #expect(workspace.webKitHosts(of: "https://www.deezer.com/") == ["www.deezer.com"])
        #expect(workspace.webKitHosts(of: "https://accounts.spotify.com").isEmpty && workspace.webKitHosts(of: "about:blank").isEmpty)
        workspace.setUsesWebKit(true, for: "http://127.0.0.1:80/film")
        #expect(workspace.webKitHosts(of: "http://127.0.0.1:80/").first == "127.0.0.1")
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
        #expect(SiteCookies.read([:], for: ["example.com"]).isEmpty)
    }
}
