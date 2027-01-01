import Foundation
import Testing
@testable import VoussoirCore

private let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
private let hour = 3600.0

private func tab(_ url: String, home: String? = nil) -> Tab { Tab(title: url, url: url, home: home, createdAt: start) }

/// `#expect` cannot call a mutating method itself.
private func did(_ change: () -> Bool) -> Bool { change() }

/// Work: pinned [folder[a], split[b, c]], today [d, e]. Home: today [f]. Favorite g on Default. Work2 uses another profile.
private struct Fixture {
    let a = tab("a", home: "a"), b = tab("b", home: "b"), c = tab("c", home: "c")
    let d = tab("d"), e = tab("e"), f = tab("f"), g = tab("g", home: "g"), h = tab("h")
    let folder: Folder
    let split: Split
    var workspace: Workspace

    init() {
        folder = Folder(name: "Folder", children: [.tab(a)])
        split = Split(panes: [b, c])
        let work = Space(name: "Work", profileID: "Default", pinned: [.folder(folder), .split(split)], today: [.tab(d), .tab(e)], selectedTabID: d.id)
        let home = Space(name: "Home", profileID: "Default", today: [.tab(f)])
        let other = Space(name: "Other", profileID: "Profile 1", today: [.tab(h)])
        workspace = Workspace(
            profiles: [Profile(id: "Default", name: "Me", favorites: [g]), Profile(id: "Profile 1", name: "Job")],
            spaces: [work, home, other], activeSpaceID: work.id)
    }
}

@Test func findsTabsWhereverTheyAre() {
    let x = Fixture()
    let work = x.workspace.spaces[0].id
    #expect(x.workspace.section(of: x.a.id) == .pinned(work))
    #expect(x.workspace.section(of: x.c.id) == .pinned(work))
    #expect(x.workspace.section(of: x.d.id) == .today(work))
    #expect(x.workspace.section(of: x.g.id) == .favorites("Default"))
    #expect(x.workspace.section(of: UUID()) == nil)
    #expect(x.workspace.activeTabs.map(\.url) == ["g", "a", "b", "c", "d", "e"])
    #expect(x.workspace.profileID(of: x.h.id) == "Profile 1")
}

@Test func openPutsTheTabOnTopOrUnderItsOpener() {
    var x = Fixture()
    x.workspace.open("new")
    x.workspace.open("child", after: x.d.id, select: false)
    #expect(x.workspace.activeSpace.today.flatMap(\.tabs).map(\.url) == ["new", "d", "child", "e"])
    #expect(x.workspace.tab(x.workspace.activeSpace.selectedTabID!)?.url == "new")
}

@Test func selectFollowsTheTabToItsSpace() {
    var x = Fixture()
    x.workspace.select(x.f.id)
    #expect(x.workspace.activeSpace.name == "Home")
    // A favorite opens in the space that is already showing.
    x.workspace.select(x.g.id)
    #expect(x.workspace.activeSpace.name == "Home")
    #expect(x.workspace.activeSpace.selectedTabID == x.g.id)
}

@Test func closingATodayTabArchivesItAndShowsTheNext() {
    var x = Fixture()
    x.workspace.close(x.d.id, now: start)
    #expect(x.workspace.tab(x.d.id) == nil)
    #expect(x.workspace.archive.map(\.tab.url) == ["d"])
    #expect(x.workspace.activeSpace.selectedTabID == x.e.id)
    #expect(did { x.workspace.restore(x.d.id) })
    #expect(x.workspace.activeSpace.today.flatMap(\.tabs).map(\.url) == ["d", "e"])
    #expect(x.workspace.archive.isEmpty)
}

@Test func closingAPinnedTabSendsItHome() {
    var x = Fixture()
    x.workspace.updateTab(x.a.id) { $0.url = "elsewhere" }
    x.workspace.select(x.a.id)
    x.workspace.close(x.a.id)
    #expect(x.workspace.tab(x.a.id)?.url == "a")
    #expect(x.workspace.activeSpace.selectedTabID == nil)
    #expect(x.workspace.archive.isEmpty)
}

@Test func pinningSetsAHomeAndUnpinningDropsIt() {
    var x = Fixture()
    let work = x.workspace.activeSpaceID
    x.workspace.togglePin(x.d.id)
    #expect(x.workspace.section(of: x.d.id) == .pinned(work))
    #expect(x.workspace.tab(x.d.id)?.home == "d")
    x.workspace.togglePin(x.d.id)
    #expect(x.workspace.section(of: x.d.id) == .today(work))
    #expect(x.workspace.tab(x.d.id)?.home == nil)
    // A pane takes its whole split with it.
    x.workspace.togglePin(x.b.id)
    #expect(x.workspace.section(of: x.c.id) == .today(work))
    #expect(x.workspace.split(with: x.b.id)?.id == x.split.id)
}

@Test func moveIntoFoldersAndFavorites() {
    var x = Fixture()
    let work = x.workspace.activeSpaceID
    #expect(did { x.workspace.move(x.e.id, to: .pinned(work), folder: x.folder.id, before: x.a.id) })
    guard case .folder(let folder) = x.workspace.activeSpace.pinned[0] else { Issue.record("no folder"); return }
    #expect(folder.children.flatMap(\.tabs).map(\.url) == ["e", "a"])
    #expect(did { x.workspace.move(x.d.id, to: .favorites("Default"), before: x.g.id) })
    #expect(x.workspace.activeFavorites.map(\.url) == ["d", "g"])
}

@Test func impossibleMovesChangeNothing() {
    var x = Fixture()
    let before = x.workspace
    let work = x.workspace.activeSpaceID
    #expect(!did { x.workspace.move(x.folder.id, to: .favorites("Default")) })
    #expect(!did { x.workspace.move(x.folder.id, to: .pinned(work), folder: x.folder.id) })
    #expect(!did { x.workspace.move(x.d.id, to: .pinned(work), before: UUID()) })
    #expect(!did { x.workspace.move(x.d.id, to: .pinned(UUID())) })
    #expect(!did { x.workspace.move(x.folder.id, to: .pinned(work), before: x.a.id) })
    #expect(x.workspace == before)
}

@Test func splitsJoinSeparateAndSurviveAClose() {
    var x = Fixture()
    #expect(did { x.workspace.makeSplit(x.d.id, with: x.e.id) })
    #expect(x.workspace.split(with: x.e.id)?.panes.map(\.url) == ["d", "e"])
    #expect(!did { x.workspace.makeSplit(x.d.id, with: x.h.id) }, "another profile")
    x.workspace.close(x.d.id)
    #expect(x.workspace.split(with: x.e.id) == nil)
    #expect(x.workspace.tab(x.e.id) != nil)
    x.workspace.separate(x.split.id)
    #expect(x.workspace.split(with: x.b.id) == nil)
    #expect(x.workspace.activeSpace.pinned.count == 3)
}

@Test func idleTodayTabsAreArchivedAndTheRestStay() {
    var x = Fixture()
    x.workspace.updateTab(x.e.id) { $0.lastActiveAt = start + 11 * hour }
    let closed = x.workspace.archiveIdle(for: 12 * hour, keep: [x.h.id], now: start + 13 * hour)
    // d is selected, e is recent, h is in use, pinned tabs never go.
    #expect(closed == [x.f.id])
    #expect(x.workspace.archive.first?.archivedAt == start + 13 * hour)
}

@Test func mergeCanRunTwice() {
    var target = Workspace.fresh()
    let x = Fixture()
    target.merge(x.workspace, now: start + 20 * hour)
    let once = target
    target.merge(x.workspace, now: start + 30 * hour)
    #expect(target == once)
    #expect(target.spaces.count == 4)
    #expect(target.profiles.map(\.id) == ["Default", "Profile 1"])
    #expect(target.tab(x.d.id)?.lastActiveAt == start + 20 * hour)
}

@Test func deletingAFolderClearsTheSelectionInsideIt() {
    var x = Fixture()
    x.workspace.select(x.a.id)
    x.workspace.delete(x.folder.id)
    #expect(x.workspace.tab(x.a.id) == nil)
    #expect(x.workspace.activeSpace.selectedTabID == nil)
}

@Test func routesPickTheFirstRuleWithASpace() {
    var x = Fixture()
    x.workspace.routes = [
        LinkRoute(match: .contains("example"), spaceID: UUID()),
        LinkRoute(match: .contains("Example.com"), spaceID: x.workspace.spaces[1].id),
    ]
    #expect(x.workspace.routedSpace(for: "https://example.com/x") == x.workspace.spaces[1].id)
    #expect(x.workspace.routedSpace(for: "https://other.net") == nil)
}

@Test func deletingASpaceArchivesItsTabsAndKeepsTheLastOne() {
    var x = Fixture()
    let work = x.workspace.activeSpaceID
    x.workspace.routes = [LinkRoute(match: .contains("x"), spaceID: work)]
    x.workspace.deleteSpace(work, now: start)
    #expect(x.workspace.activeSpace.name == "Home")
    #expect(x.workspace.archive.map(\.tab.url) == ["a", "b", "c", "d", "e"])
    #expect(x.workspace.routes.isEmpty)
    for space in x.workspace.spaces { x.workspace.deleteSpace(space.id) }
    #expect(x.workspace.spaces.count == 1)
    #expect(x.workspace.unusedProfileID == "Profile 2")
}

@Test func movingTheSelectedTabAwayClearsTheOldSelection() {
    var x = Fixture()
    let other = x.workspace.spaces[2].id
    #expect(did { x.workspace.move(x.d.id, to: .today(other)) })
    #expect(x.workspace.activeSpace.name == "Work")
    #expect(x.workspace.activeSpace.selectedTabID == nil)
    #expect(x.workspace.profileID(of: x.d.id) == "Profile 1")
}

@Test func leavingATabCountsAsUsingIt() {
    var x = Fixture()
    x.workspace.select(x.f.id)
    x.workspace.noteUse(after: x.d.id, now: start + 20 * hour)
    let left = x.workspace.tab(x.d.id)!.lastActiveAt, new = x.workspace.tab(x.f.id)!.lastActiveAt
    #expect(left == start + 20 * hour && new > left)
    let before = x.workspace
    x.workspace.noteUse(after: x.f.id)
    #expect(x.workspace == before)
}

@Test func mergeLeavesMovedAndArchivedTabsAlone() {
    let x = Fixture()
    var target = x.workspace
    target.move(x.g.id, to: .today(target.spaces[1].id))
    target.close(x.d.id)
    target.deleteSpace(target.spaces[0].id)
    target.merge(x.workspace)
    let ids = (target.spaces.flatMap { $0.pinned + $0.today }.flatMap(\.tabs) + target.profiles.flatMap(\.favorites)).map(\.id) + target.archive.map(\.id)
    #expect(Set(ids).count == ids.count)
}

@Test func mergeKeepsProfilesWithDifferentNamesApart() {
    var target = Workspace.fresh()
    target.addSpace(Space(name: "Mine", profileID: "Profile 1"), profile: Profile(id: "Profile 1", name: "Mine"))
    let x = Fixture()
    target.merge(x.workspace)
    target.merge(x.workspace)
    #expect(target.profiles.map(\.name) == ["Personal", "Mine", "Job"])
    #expect(target.spaces.first { $0.name == "Other" }?.profileID == "Profile 2")
    #expect(target.spaces.first { $0.name == "Work" }?.profileID == "Default")
}

@Test func mergeKeepsTwoProfilesOfOneNameApart() {
    var target = Workspace.fresh()
    var x = Fixture()
    x.workspace.addSpace(Space(name: "Third", profileID: "Profile 9"), profile: Profile(id: "Profile 9", name: "Job"))
    target.merge(x.workspace)
    target.merge(x.workspace)
    #expect(target.profiles.map(\.name) == ["Personal", "Job", "Job"])
    let other = target.spaces.first { $0.name == "Other" }, third = target.spaces.first { $0.name == "Third" }
    #expect(other != nil && third != nil && other?.profileID != third?.profileID)
}

@Test func aProfileOfTheSameNameDoesNotTakeAnotherOnesPlace() {
    var target = Workspace.fresh()
    var x = Fixture()
    target.merge(x.workspace)
    let before = target.spaces.first { $0.name == "Other" }?.profileID
    x.workspace.addSpace(Space(name: "Third", profileID: "Profile 0"), profile: Profile(id: "Profile 0", name: "Job"))
    x.workspace.profiles.sort { $0.id < $1.id }
    target.merge(x.workspace)
    let third = target.spaces.first { $0.name == "Third" }!.profileID
    #expect(target.spaces.first { $0.name == "Other" }?.profileID == before && third != before)
    #expect(target.profileSources(in: x.workspace) == ["Default": "Default", before!: "Profile 1", third: "Profile 0"])

    for index in target.spaces.indices where target.spaces[index].name == "Third" { target.spaces[index].profileID = before! }
    #expect(target.profileSources(in: x.workspace) == nil)
}

@Test func favoritesOfAProfileWithoutASpaceAreOutOfReach() {
    var x = Fixture()
    x.workspace.profiles[1].favorites = [tab("lonely", home: "lonely")]
    x.workspace.deleteSpace(x.workspace.spaces[2].id)
    let before = x.workspace
    x.workspace.select(x.workspace.profiles[1].favorites[0].id)
    #expect(x.workspace == before)
    #expect(CommandBar.suggestions(for: "lonely", in: x.workspace).count == 1)
}

@Test func aRowMovesAmongThoseBesideIt() {
    var x = Fixture()
    func rows() -> [[UUID]] { [x.workspace.activeSpace.pinned.map(\.id), x.workspace.activeSpace.today.map(\.id)] }
    // A pane takes its split along.
    #expect(did { x.workspace.shift(x.c.id, by: -1) } && did { x.workspace.shift(x.d.id, by: 1) })
    #expect(rows() == [[x.split.id, x.folder.id], [x.e.id, x.d.id]])
    // Nothing goes past an end, nor out of its folder.
    #expect(!did { x.workspace.shift(x.d.id, by: 1) } && !did { x.workspace.shift(x.split.id, by: -1) } && !did { x.workspace.shift(x.a.id, by: 1) })
    #expect(!did { x.workspace.shift(x.g.id, by: 1) } && !did { x.workspace.shift(UUID(), by: 1) })
    #expect(rows() == [[x.split.id, x.folder.id], [x.e.id, x.d.id]])
    #expect(x.workspace.activeSpace.pinned.folders.map(\.id) == [x.folder.id])
}

@Test func rowsMoveInsideFoldersAndAmongFavorites() {
    let a = tab("a", home: "a"), b = tab("b", home: "b"), c = tab("c", home: "c"), d = tab("d", home: "d")
    let inner = Folder(name: "Inner", children: [.tab(a), .tab(b)]), outer = Folder(name: "Outer", children: [.folder(inner)]), last = Folder(name: "Last")
    let space = Space(name: "Work", profileID: "Default", pinned: [.folder(outer), .folder(last)])
    var workspace = Workspace(profiles: [Profile(id: "Default", name: "Me", favorites: [c, d])], spaces: [space], activeSpaceID: space.id)
    #expect(workspace.activeSpace.pinned.folders.map(\.name) == ["Outer", "Inner", "Last"])
    #expect(did { workspace.shift(b.id, by: -1) } && did { workspace.shift(c.id, by: 1) })
    #expect(workspace.activeTabs.map(\.url) == ["d", "c", "b", "a"])
    #expect(!did { workspace.shift(inner.id, by: 1) } && !did { workspace.shift(d.id, by: -1) })
}
