import Foundation
import Testing
@testable import VoussoirCore

@Test func streamingServicesUseWebKit() {
    let workspace = Workspace.fresh()
    for url in [
        "https://www.netflix.com/browse", "https://NETFLIX.com", "https://open.spotify.com/playlist/1", "https://tv.apple.com/us",
        "https://www.amazon.com/gp/video/storefront", "https://www.amazon.co.uk/gp/video", "https://music.amazon.de/",
    ] { #expect(workspace.usesWebKit(url), "\(url)") }
    for url in [
        "https://accounts.spotify.com/login", "https://www.amazon.com/dp/1", "https://amazon.com/gp/videogames", "https://notnetflix.com",
        "https://netflix.com.example.com", "https://example.com/netflix.com", "https://github.com", "chrome://extensions", "about:blank", "",
    ] { #expect(!workspace.usesWebKit(url), "\(url)") }
}

@Test func theUserPicksASitesEngine() {
    var workspace = Workspace.fresh()
    workspace.setUsesWebKit(true, for: "https://www.example.com/watch")
    #expect(workspace.usesWebKit("https://example.com/") && workspace.usesWebKit("https://play.example.com/"))
    #expect(!workspace.usesWebKit("https://example.org/"))
    workspace.setUsesWebKit(false, for: "https://play.example.com/")
    #expect(!workspace.usesWebKit("https://play.example.com/") && workspace.usesWebKit("https://example.com/"))

    workspace.setUsesWebKit(false, for: "https://www.netflix.com/browse")
    #expect(!workspace.usesWebKit("https://netflix.com/"))
    workspace.setUsesWebKit(true, for: "https://www.netflix.com/browse")
    #expect(workspace.webKitSites == ["example.com": true, "play.example.com": false])

    workspace.setUsesWebKit(true, for: "chrome://extensions")
    #expect(!workspace.usesWebKit("chrome://extensions"))
}

/// A workspace saved before there was a choice of engine must still open.
@Test func anOlderWorkspaceStillOpens() throws {
    let workspace = Workspace.fresh()
    let saved = try JSONSerialization.jsonObject(with: JSONEncoder().encode(workspace)) as! [String: Any]
    #expect(saved["webKitSites"] == nil)
    #expect(try JSONDecoder().decode(Workspace.self, from: JSONSerialization.data(withJSONObject: saved)) == workspace)
}

@Test func webKitLoginsBelongToTheDataFolder() throws {
    let files = FileManager.default
    let paths = AppPaths(root: files.temporaryDirectory.appending(path: "voussoir-webkit-\(UUID().uuidString)", directoryHint: .isDirectory))
    defer { try? files.removeItem(at: paths.root) }
    func stores() throws -> [UUID] {
        try files.createDirectory(at: paths.root, withIntermediateDirectories: true)
        let stores = WebKitStores(paths: paths)
        return [stores.id(for: "Default"), stores.id(for: "Profile 1")]
    }
    let first = try stores()
    #expect(first[0] != first[1])
    #expect(try stores() == first)
    // The same place again, but a new folder.
    try files.removeItem(at: paths.root)
    #expect(try Set(stores()).isDisjoint(with: first))
}
