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

@Test func aTypedSearchAddressIsUsedWheneverItIsPicked() {
    let own = "https://search.example.com/?q=%s", google = SearchEngine.all[0].template
    var choice = SearchChoice(template: google)
    choice.pick(nil)
    #expect(choice.isCustom && choice.template == google)
    choice.typed = "https://search.example.com/"
    #expect(choice.template == google)
    choice.typed = own
    #expect(choice.template == own)
    choice.pick(google)
    #expect(!choice.isCustom && choice.template == google && choice.typed == own)
    choice.pick(nil)
    #expect(choice.isCustom && choice.template == own)
    #expect(SearchChoice(template: own) == choice)
}

@Test(arguments: [true, false]) func anImportKeepsWhereTheUsersLinksGo(byRule: Bool) {
    var workspace = Workspace.fresh()
    let home = workspace.activeSpaceID
    if byRule {
        workspace.routes = [LinkRoute(match: .contains("github.com"), spaceID: home)]
    } else {
        workspace.preferences.linkSpaceID = home
    }
    let space = Space(name: "Arc", profileID: "Default")
    var imported = Workspace(profiles: [Profile(id: "Default", name: "Me")], spaces: [space], activeSpaceID: space.id)
    imported.routes = [LinkRoute(match: .contains("example.org"), spaceID: space.id)]
    workspace.takeImport(imported)
    #expect(workspace.spaces.map(\.id) == [home, space.id])
    #expect(workspace.routedSpace(for: "https://github.com/a") == home)
    #expect(workspace.routedSpace(for: "https://example.com") == (byRule ? nil : home))
    #expect(workspace.routedSpace(for: "https://example.org") == space.id)
}

@Test func aPrivateWindowTakesChoicesButNoTabs() {
    var workspace = Workspace.fresh()
    workspace.open("https://example.com")
    workspace.routes = [LinkRoute(match: .contains("github.com"), spaceID: workspace.activeSpaceID)]
    workspace.preferences.searchTemplate = "https://kagi.com/search?q=%s"
    workspace.preferences.linkSpaceID = workspace.activeSpaceID
    workspace.setUsesWebKit(true, for: "https://example.com")
    let window = workspace.forPrivateWindow()
    #expect(window.activeTabs.isEmpty && window.archive.isEmpty && window.routes.isEmpty)
    #expect(window.preferences.searchName == "Kagi" && window.usesWebKit("https://example.com"))
    #expect(window.preferences.archiveAfterHours == nil && window.routedSpace(for: "https://github.com") == nil)
    #expect(window.isValid && workspace.space(window.activeSpaceID) == nil)
}

@Test func theChoicesThatStartOnAreKept() throws {
    var preferences = Preferences()
    #expect(preferences.showsTips && preferences.updatesItself && preferences.peeksFromPinned)
    (preferences.showsTips, preferences.updatesItself, preferences.peeksFromPinned) = (false, false, false)
    #expect(try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(preferences)) == preferences)
}
