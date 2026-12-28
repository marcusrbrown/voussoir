import Foundation
import Testing
@testable import VoussoirCore

@Test(arguments: [
    ("example.com", "https://example.com"),
    ("example.com/a b".replacingOccurrences(of: " ", with: "%20"), "https://example.com/a%20b"),
    ("HTTPS://Example.com", "HTTPS://Example.com"),
    ("localhost:3000/x", "http://localhost:3000/x"),
    ("127.0.0.1", "http://127.0.0.1"),
    ("[::1]:8080", "http://[::1]:8080"),
    ("printer.local", "http://printer.local"),
    ("nas:5000", "http://nas:5000"),
    ("about:blank", "about:blank"),
    ("/etc/hosts", "file:///etc/hosts"),
    ("xn--bcher-kva.example", "https://xn--bcher-kva.example"),
])
func addresses(text: String, url: String) {
    #expect(AddressInput(text) == .address(url))
}

@Test(arguments: ["swift concurrency", "node.js tutorial", "3.14", "hello", "me@example.com", "what is a:b", "a:b", "foo..com", "c++"])
func searches(text: String) {
    #expect(AddressInput(text) == .search(text))
}

@Test func searchTextIsFullyEncoded() {
    let words = AddressInput("a+b & c")
    #expect(words?.url(searchingWith: Preferences().searchTemplate) == "https://www.google.com/search?q=a%2Bb%20%26%20c")
    #expect(words?.url(searchingWith: "https://example.com/%s/all") == "https://example.com/a%2Bb%20%26%20c/all")
    #expect(AddressInput("example.com")?.url(searchingWith: "https://example.org/%s") == "https://example.com")
    #expect(AddressInput("  \n") == nil)
}

private let workspace: Workspace = {
    let issues = Tab(title: "Issues", url: "https://github.com/issues", home: "https://github.com/issues")
    let mail = Tab(title: "Inbox", url: "https://mail.example.com")
    let old = Tab(title: "Issue tracker", url: "https://old.example.com")
    let space = Space(name: "Work", profileID: "Default", pinned: [.folder(Folder(name: "F", children: [.tab(issues)]))], today: [.tab(mail)])
    return Workspace(
        profiles: [Profile(id: "Default", name: "Me")], spaces: [space], activeSpaceID: space.id,
        archive: [ArchivedTab(tab: old, spaceID: space.id, archivedAt: .now)])
}()

private func titles(_ text: String) -> [String] {
    CommandBar.suggestions(for: text, in: workspace).map {
        switch $0 {
        case .go(.address(let url)): "open \(url)"
        case .go(.search(let words)): "search \(words)"
        case .tab(let tab, _): tab.title
        case .archived(let tab): "archived \(tab.title)"
        case .space(let space): "space \(space.name)"
        }
    }
}

@Test func commandBarRanksOpenTabsThenArchive() {
    #expect(titles("issue") == ["Issues", "search issue", "archived Issue tracker"])
    #expect(titles("github issues") == ["search github issues", "Issues"])
    #expect(titles("wor") == ["space Work", "search wor"])
}

@Test func typedAddressComesFirst() {
    #expect(titles("mail.example.com") == ["open https://mail.example.com", "Inbox"])
}

@Test func emptyCommandBarShowsRecentTabs() {
    #expect(Set(titles("")) == ["Issues", "Inbox"])
}
