import Testing
@testable import VoussoirCore

@Suite struct LinksTests {
    @Test(arguments: [
        ("https://example.com/a", "https://example.com/b", false), ("https://mail.example.com", "https://accounts.example.com/signin", false),
        ("https://www.example.com", "https://EXAMPLE.com", false), ("https://example.com", "https://example.org", true),
        ("https://one.co.uk", "https://two.co.uk", true), ("https://shop.one.co.uk", "https://one.co.uk", false),
        ("https://one.github.io", "https://two.github.io", true), ("https://github.com", "https://gist.github.com", false),
        ("http://127.0.0.1:80", "http://localhost:80", true), ("http://127.0.0.1", "http://10.0.0.1", true), ("http://127.0.0.1:1", "http://127.0.0.1:2", false),
    ])
    func aLinkLeavesTheSite(page: String, url: String, leaves: Bool) { #expect(Links.leave(page, for: url) == leaves) }

    @Test func onlyTheWebHasSites() {
        #expect(!Links.leave("https://example.com", for: "mailto:me@example.org") && !Links.leave("chrome://extensions", for: "https://example.com"))
    }

    private let home = "https://app.example.com/", there = "https://other.org/a"

    private func peeks(from page: String? = nil, _ link: String, to url: String? = nil, opensTab: Bool = false) -> Bool {
        Links.peek(from: page ?? home, home: home, link: link, to: url ?? link, opensTab: opensTab)
    }

    @Test func linksAwayPeek() {
        #expect(peeks(there) && !peeks("https://example.com/b"))
        // Many sites count clicks on the way.
        #expect(peeks(there, to: "https://count.net/?to=other.org") && peeks(there, to: "https://www.example.com/out", opensTab: true))
    }

    @Test func scriptsAndFormsStay() {
        let signIn = "https://login.net/authorize"
        #expect(!peeks("", to: signIn) && !peeks(home + "#", to: signIn) && !peeks("https://app.example.com/login", to: signIn))
        #expect(!peeks("", to: there, opensTab: true) && !peeks(home + "#", to: there, opensTab: true) && !peeks("javascript:void(0)", to: there, opensTab: true))
    }

    @Test func theWayHomeStays() {
        #expect(!peeks(from: "https://login.net/", "https://app.example.com/callback") && peeks(from: "https://login.net/", there))
    }

    @Test func newTabsPeekOnTheSameSiteToo() {
        #expect(peeks("https://app.example.com/b", opensTab: true) && !peeks("blob:https://app.example.com/1", opensTab: true) && !peeks("about:blank", opensTab: true))
    }

    @Test(arguments: ["spotify", "mailto", "zoommtg"])
    func pagesCanAskForAnApp(scheme: String) { #expect(Links.canOpenApp(scheme: scheme)) }

    @Test(arguments: ["applescript", "AppleScript", "file", "afp", "disk", "disks", "javascript", "view-source"])
    func pagesCanNotAskForWhatChromeRefuses(scheme: String) { #expect(!Links.canOpenApp(scheme: scheme)) }
}
