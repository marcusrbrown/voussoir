import Foundation
import Testing
@testable import VoussoirCore

@Test func searchEnginesAreNamedAndChecked() {
    var preferences = Preferences()
    #expect(preferences.searchName == "Google")
    preferences.searchTemplate = "https://search.example.com/?q=%s"
    #expect(preferences.searchName == "search.example.com")
    #expect(SearchEngine.all.allSatisfy { SearchEngine.isUsable($0.template) })
    for template in ["", "https://example.com", "%s", "example.com/%s", "file:///%s", "javascript:%s"] { #expect(!SearchEngine.isUsable(template), "\(template)") }
}

@Test func linksWithoutARuleGoToTheChosenSpace() {
    var workspace = Workspace.fresh()
    let home = workspace.activeSpaceID
    let work = Space(name: "Work", profileID: "Default")
    workspace.spaces.append(work)
    workspace.routes = [LinkRoute(match: .contains("github.com"), spaceID: work.id)]
    #expect(workspace.routedSpace(for: "https://example.com") == nil)
    workspace.preferences.linkSpaceID = home
    #expect(workspace.routedSpace(for: "https://example.com") == home)
    #expect(workspace.routedSpace(for: "https://github.com/a") == work.id)
    workspace.preferences.linkSpaceID = UUID()
    #expect(workspace.routedSpace(for: "https://example.com") == nil)
}

@Test func choicesSurviveSavingAndAnImport() throws {
    var workspace = Workspace.fresh()
    #expect(workspace.preferences == Preferences())
    workspace.preferences.archiveAfterHours = nil
    workspace.preferences.searchTemplate = "https://kagi.com/search?q=%s"
    workspace.blocksAds = false
    workspace.setUsesWebKit(true, for: "https://example.com")
    let read = try JSONDecoder().decode(Workspace.self, from: JSONEncoder().encode(workspace))
    #expect(read == workspace)

    let partial = try JSONDecoder().decode(Preferences.self, from: Data(#"{"archiveAfterHours": 24, "fromTheFuture": 1}"#.utf8))
    #expect(partial.archiveAfterHours == 24 && partial.searchName == "Google")

    let space = Space(name: "Arc", profileID: "Default")
    let imported = Workspace(profiles: [Profile(id: "Default", name: "Me")], spaces: [space], activeSpaceID: space.id)
    workspace.takeImport(imported)
    #expect(workspace.spaces.map(\.name) == ["Arc"])
    #expect(workspace.preferences == read.preferences && !workspace.blocksAds && workspace.usesWebKit("https://example.com"))
}
