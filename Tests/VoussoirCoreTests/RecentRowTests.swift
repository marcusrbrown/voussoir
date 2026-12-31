import Foundation
import Testing
@testable import VoussoirCore

@Suite struct RecentRowTests {
    private let start = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func tab(_ name: String, _ minute: Double, home: Bool = false) -> Tab {
        Tab(title: name, url: name, home: home ? name : nil, createdAt: start, lastActiveAt: start + minute * 60)
    }

    private func workspace() -> Workspace {
        let split = Split(panes: [tab("left", 3, home: true), tab("right", 7, home: true)])
        let today = [tab("news", 9), tab("mail", 1)]
        let work = Space(name: "Work", profileID: "Default", pinned: [.folder(Folder(name: "F", children: [.tab(tab("deep", 6, home: true))])), .split(split)], today: today.map { .tab($0) }, selectedTabID: today[1].id)
        let home = Space(name: "Home", profileID: "Profile 1", today: [.tab(tab("far", 8))])
        return Workspace(
            profiles: [Profile(id: "Default", name: "Me", favorites: [tab("star", 5, home: true)]), Profile(id: "Profile 1", name: "Job"), Profile(id: "Gone", name: "Gone", favorites: [tab("lost", 10, home: true)])],
            spaces: [work, home], activeSpaceID: work.id)
    }

    @Test func theCurrentRowComesFirstThenTheLastUsed() {
        let rows = workspace().recentRows(limit: 9)
        #expect(rows.map(\.name) == ["mail", "news", "far", "left and right", "deep", "star"])
        #expect(workspace().recentRows().count == 5)
    }

    @Test func aSplitIsOneRowAndGoesToThePaneUsedLast() {
        let workspace = workspace(), row = workspace.recentRows()[3]
        #expect(row.tabs.count == 2 && row.fractions == [0.5, 0.5] && workspace.tab(row.target)?.title == "right")
    }

    @Test func whatWasPutAwayIsLeftOut() {
        var workspace = workspace()
        let split = workspace.recentRows()[3], star = workspace.recentRows(limit: 9)[5]
        #expect(!workspace.recentRows(limit: 9, without: [star.id]).contains(star))
        // One pane is still there.
        #expect(workspace.recentRows(limit: 9, without: [split.tabs[0].id]).contains(split))
        #expect(!workspace.recentRows(limit: 9, without: Set(split.tabs.map(\.id))).contains(split))
        workspace.select(star.id)
        #expect(workspace.recentRows(without: [star.id]).first?.id == star.id)
    }
}
