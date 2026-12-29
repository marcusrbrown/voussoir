import Foundation
import Testing
@testable import VoussoirCore

private struct Fixture {
    let a = Tab(title: "a", url: "a"), b = Tab(title: "b", url: "b"), c = Tab(title: "c", url: "c"), p = Tab(title: "p", url: "p", home: "p")
    let star = Tab(title: "star", url: "star", home: "star")
    let work: Space, home: Space
    var workspace: Workspace

    init() {
        work = Space(name: "Work", profileID: "Default", pinned: [.tab(p)], today: [.tab(a), .tab(b), .tab(c)])
        home = Space(name: "Home", profileID: "Profile 1")
        workspace = Workspace(profiles: [Profile(id: "Default", name: "Me", favorites: [star]), Profile(id: "Profile 1", name: "Job")], spaces: [work, home], activeSpaceID: work.id)
    }
}

@Test func eachWindowKeepsItsOwnSpaceAndTab() {
    var x = Fixture()
    x.workspace.select(x.a.id)
    var other = x.workspace.withNothingSelected()
    #expect(other.activeSpace.selectedTabID == nil && other.activeSpaceID == x.work.id)
    other.activeSpaceID = x.home.id
    let opened = other.open("new")
    let first = other.shown(like: x.workspace)
    #expect(first.activeSpaceID == x.work.id && first.activeSpace.selectedTabID == x.a.id)
    #expect(first.space(x.home.id)?.selectedTabID == nil && first.tab(opened) != nil)
}

@Test func aTabClosedInOneWindowGivesWayInTheOthers() {
    var x = Fixture()
    x.workspace.select(x.b.id)
    var other = x.workspace.withNothingSelected()
    other.close(x.b.id)
    #expect(other.shown(like: x.workspace).activeSpace.selectedTabID == x.c.id)
    other.close(x.c.id)
    #expect(other.shown(like: x.workspace).activeSpace.selectedTabID == x.a.id)
    other.close(x.a.id)
    #expect(other.shown(like: x.workspace).activeSpace.selectedTabID == nil)
}

@Test func aWindowLosesWhatMovedOrWasDeleted() {
    var x = Fixture()
    x.workspace.select(x.p.id)
    var other = x.workspace
    other.move(x.p.id, to: .today(x.home.id))
    #expect(other.shown(like: x.workspace).space(x.work.id)?.selectedTabID == nil)
    x.workspace.activeSpaceID = x.home.id
    other.deleteSpace(x.home.id)
    #expect(other.shown(like: x.workspace).activeSpaceID == x.work.id)
    x.workspace.activeSpaceID = x.work.id
    x.workspace.select(x.star.id)
    #expect(x.workspace.withNothingSelected().shown(like: x.workspace).activeSpace.selectedTabID == x.star.id)
}

@Test func windowsAreSavedBesideTheWorkspace() throws {
    let file = WorkspaceFile(url: FileManager.default.temporaryDirectory.appending(path: "\(UUID()).json"))
    defer { try? FileManager.default.removeItem(at: file.url) }
    var x = Fixture()
    x.workspace.select(x.a.id)
    var first = WindowView(x.workspace), second = WindowView(x.workspace.withNothingSelected())
    first.frame = CGRect(x: -900, y: 40, width: 800, height: 600)
    second.isFullScreen = true
    second.isSidebarVisible = false
    try file.save(x.workspace, windows: [second, first])
    #expect(try file.load() == .workspace(x.workspace, windows: [second, first]))
    #expect(x.workspace.withNothingSelected().shown(in: first) == x.workspace)

    // One from before there were windows, and one whose windows make no sense.
    try file.save(x.workspace)
    var json = try JSONSerialization.jsonObject(with: Data(contentsOf: file.url)) as! [String: Any]
    json["windows"] = nil
    try JSONSerialization.data(withJSONObject: json).write(to: file.url)
    #expect(try file.load() == .workspace(x.workspace, windows: []))
    json["windows"] = "?"
    try JSONSerialization.data(withJSONObject: json).write(to: file.url)
    #expect(try file.load() == .workspace(x.workspace, windows: []))

    x.workspace.delete(x.a.id)
    #expect(x.workspace.shown(in: first).activeSpace.selectedTabID == nil)
}

@Test func windowsStayWithinReach() {
    let laptop = CGRect(x: 0, y: 0, width: 1512, height: 944), desk = CGRect(x: 1512, y: 0, width: 2560, height: 1415)
    let window = CGRect(x: 1700, y: 200, width: 1280, height: 820)
    #expect(window.reachable(on: [laptop, desk]) == window)
    #expect(window.reachable(on: [laptop]) == CGRect(x: 116, y: 62, width: 1280, height: 820))
    #expect(CGRect(x: 1700, y: 0, width: 2400, height: 1400).reachable(on: [laptop]) == laptop)
    #expect(window.cascaded(on: [laptop, desk]) == window.offsetBy(dx: 24, dy: -24))
    #expect(laptop.cascaded(on: [laptop]) == laptop)
    #expect(CGRect(x: 230, y: 10, width: 1280, height: 820).cascaded(on: [laptop]) == CGRect(x: 232, y: 0, width: 1280, height: 820))
}
