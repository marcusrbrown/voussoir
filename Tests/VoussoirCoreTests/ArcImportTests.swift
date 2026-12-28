import Foundation
import Testing
import VoussoirCore

private let workID = "11111111-1111-1111-1111-111111111111"
private let homeID = "22222222-2222-2222-2222-222222222222"

private func data(_ object: Any) throws -> Data {
    try JSONSerialization.data(withJSONObject: object)
}

private func id(_ number: Int) -> String {
    String(format: "00000000-0000-0000-0000-%012d", number)
}

private func item(_ itemID: String, _ kind: String, _ content: [String: Any] = [:], children: [String] = [], title: String? = nil)
    -> [String: Any]
{
    [
        "id": itemID, "childrenIds": children, "title": title ?? NSNull(), "createdAt": 1000.0,
        "data": [kind: content],
    ]
}

private func tab(_ number: Int, url: String = "https://example.com/", title: String? = nil, lastActive: Double? = nil)
    -> [String: Any]
{
    var content: [String: Any] = ["savedTitle": "Page \(number)", "savedURL": url]
    content["timeLastActiveAt"] = lastActive
    return item(id(number), "tab", content, title: title)
}

private func folder(_ number: Int, _ name: String, _ children: [Int]) -> [String: Any] {
    item(id(number), "list", children: children.map(id), title: name)
}

private func custom(_ directory: String) -> [String: Any] {
    ["custom": ["_0": ["directoryBasename": directory, "machineID": "m"]]]
}

/// A space whose pinned and Today containers hold the given item numbers.
private func space(_ spaceID: String, pinned: [Int] = [], today: [Int] = [], extra: [String: Any] = [:]) -> (
    space: [String: Any], containers: [[String: Any]]
) {
    var space: [String: Any] = [
        "id": spaceID, "title": "Space \(spaceID.prefix(1))",
        "containerIDs": ["unpinned", "today-\(spaceID)", "pinned", "pinned-\(spaceID)"],
    ]
    space.merge(extra) { _, new in new }
    return (
        space,
        [
            item("pinned-\(spaceID)", "itemContainer", children: pinned.map(id)),
            item("today-\(spaceID)", "itemContainer", children: today.map(id)),
        ])
}

/// Arc writes items and spaces as id, object, id, object.
private func sidebar(
    _ spaces: [(space: [String: Any], containers: [[String: Any]])], items: [[String: Any]] = [],
    topApps: [Any] = []
) throws -> Data {
    func flat(_ objects: [[String: Any]]) -> [Any] { objects.flatMap { [$0["id"]!, $0] } }
    let container: [String: Any] = [
        "spaces": flat(spaces.map(\.space)), "items": flat(spaces.flatMap(\.containers) + items),
        "topAppsContainerIDs": topApps,
    ]
    return try data(["sidebar": ["containers": [["global": [String: Any]()], container]]])
}

private func decode(_ sidebar: Data, localState: Data? = nil, linkRouting: Data? = nil, windows: Data? = nil) throws
    -> ArcImport.Result
{
    try ArcImport.decode(sidebar: sidebar, localState: localState, linkRouting: linkRouting, windows: windows)
}

private func theme(_ color: [String: Any]) -> [String: Any] {
    ["background": ["single": ["_0": ["style": ["color": ["_0": color]]]]]]
}

private func rule(_ match: String, _ text: String, to spaceID: String) -> [String: Any] {
    [
        "id": UUID().uuidString,
        "sourceComponents": [["componentType": ["urlMatch": ["_0": [match: [String: Any]()], "_1": text]]]],
        "destination": ["space": ["_0": ["space": ["_0": spaceID]]]],
    ]
}

@Test func arcSidebarKeepsStructureAndNames() throws {
    let split = item(
        id(20), "splitView",
        ["itemWidthFactors": [id(21), 0.25] as [Any], "layoutOrientation": "vertical"], children: [id(21), id(22)])
    let result = try decode(
        sidebar(
            [
                space(workID, pinned: [1], today: [20, 4]),
                space(homeID, extra: ["profile": custom("Profile 1")]),
            ],
            items: [
                folder(1, "Reading", [2, 3]), tab(2, url: "https://a.example/", title: "Mine", lastActive: 2000),
                folder(3, "Empty", []), tab(4), split, tab(21), tab(22),
            ]))

    let work = result.workspace.spaces[0]
    #expect(result.workspace.spaces.map(\.id.uuidString) == [workID, homeID])
    #expect(result.workspace.activeSpaceID.uuidString == workID)
    #expect(work.name == "Space 1")
    #expect(work.profileID == "Default")
    #expect(result.workspace.spaces[1].profileID == "Profile 1")

    guard case .folder(let reading) = work.pinned.first, case .tab(let renamed) = reading.children.first else {
        Issue.record("expected a folder holding a tab")
        return
    }
    #expect(reading.id.uuidString == id(1))
    #expect(reading.name == "Reading")
    #expect(reading.children.count == 2)
    #expect(renamed.id.uuidString == id(2))
    #expect(renamed.name == "Mine")
    #expect(renamed.title == "Page 2")
    #expect(renamed.url == "https://a.example/")
    #expect(renamed.home == "https://a.example/")
    #expect(renamed.createdAt == Date(timeIntervalSinceReferenceDate: 1000))
    #expect(renamed.lastActiveAt == Date(timeIntervalSinceReferenceDate: 2000))

    guard case .split(let panes) = work.today.first, case .tab(let loose) = work.today.last else {
        Issue.record("expected a split and a tab")
        return
    }
    #expect(panes.id.uuidString == id(20))
    #expect(panes.axis == .vertical)
    #expect(panes.panes.map(\.id.uuidString) == [id(21), id(22)])
    #expect(panes.fractions == [0.25, 0.75])
    #expect(loose.home == nil)
    #expect(loose.name == nil)
    #expect(loose.lastActiveAt == loose.createdAt)

    let summary = result.summary
    let counts: [Int] = [summary.spaces, summary.folders, summary.tabs, summary.splits, summary.favorites]
    let expected: [Int] = [2, 2, 4, 1, 0]
    #expect(counts == expected)
    #expect(summary.skipped.isEmpty)
}

@Test func arcProfilesAndFavorites() throws {
    let localState = try data([
        "profile": [
            "info_cache": [
                "Profile 1": ["name": "Work"], "Default": ["name": "Me"],
                "Profile 3": ["name": "__ARC_SYSTEM_PROFILE"],
            ]
        ]
    ])
    let result = try decode(
        sidebar(
            [space(workID, extra: ["profile": custom("Profile 2")])],
            items: [
                item("top-default", "itemContainer", children: [id(1)]),
                item("top-work", "itemContainer", children: [id(2), id(3)]), tab(1), tab(2), tab(3),
            ],
            topApps: [["default": true], "top-default", custom("Profile 1"), "top-work"]),
        localState: localState)

    let profiles = result.workspace.profiles
    #expect(profiles.map(\.id) == ["Default", "Profile 1", "Profile 2"])
    #expect(profiles.map(\.name) == ["Me", "Work", "Profile 2"])
    #expect(profiles.map { $0.favorites.map(\.id.uuidString) } == [[id(1)], [id(2), id(3)], []])
    #expect(profiles[1].favorites[0].home == "https://example.com/")
    #expect(result.summary.favorites == 3)
    #expect(result.summary.tabs == 3)
    #expect(result.summary.skipped.isEmpty)
}

@Test func arcIconsAndColors() throws {
    func decorated(_ spaceID: String, _ info: [String: Any]) -> (space: [String: Any], containers: [[String: Any]]) {
        space(spaceID, extra: ["customInfo": info])
    }
    let single = theme(["blendedSingleColor": ["_0": ["color": ["red": 1.2, "green": -0.1, "blue": 0.5]]]])
    let gradient = theme([
        "blendedGradient": [
            "_0": ["baseColors": [["red": 0.1, "green": 0.2, "blue": 0.3], ["red": 0.9, "green": 0.9, "blue": 0.9]]]
        ]
    ])
    let result = try decode(
        sidebar([
            decorated(workID, ["iconType": ["emoji_v2": "🖤", "emoji": 128420], "windowTheme": single]),
            decorated(homeID, ["iconType": ["icon": "bulb"], "windowTheme": gradient]),
            decorated(id(31), ["iconType": ["emoji": 128420]]),
            decorated(id(32), ["iconType": ["icon": "not-an-icon"]]),
            space(id(33)),
        ]))

    let spaces = result.workspace.spaces
    #expect(spaces.map(\.icon) == [.emoji("🖤"), .symbol("lightbulb"), .emoji("🖤"), nil, nil])
    #expect(spaces[0].color == ThemeColor(red: 1, green: 0, blue: 0.5))
    #expect(spaces[1].color == ThemeColor(red: 0.1, green: 0.2, blue: 0.3))
    #expect(spaces[2].color == nil)
    #expect(result.summary.skipped == ["unknown space icon": 1])
}

@Test func arcRoutesAndActiveSpace() throws {
    var twoConditions = rule("contains", "x", to: homeID)
    twoConditions["sourceComponents"] = [["componentType": [:]], ["componentType": [:]]]
    let routing = try data([
        "rules": [
            rule("contains", "example.com", to: homeID), rule("equals", "https://a.example/", to: workID),
            rule("is", "https://b.example/", to: workID), rule("startsWith", "x", to: workID),
            rule("contains", "x", to: id(99)), twoConditions,
        ]
    ])
    let result = try decode(
        sidebar([space(workID), space(homeID)]), linkRouting: routing,
        windows: data(["lastFocusedSpaceID": homeID]))

    #expect(
        result.workspace.routes.map(\.match) == [
            .contains("example.com"), .equals("https://a.example/"), .equals("https://b.example/"),
        ])
    #expect(result.workspace.routes.map(\.spaceID.uuidString) == [homeID, workID, workID])
    #expect(result.workspace.activeSpaceID.uuidString == homeID)
    #expect(
        result.summary.skipped == [
            "route with an unknown match": 1, "route to a missing space": 1, "route without exactly one condition": 1,
        ])

    let stale = try decode(sidebar([space(workID), space(homeID)]), windows: data(["lastFocusedSpaceID": id(99)]))
    #expect(stale.workspace.activeSpaceID.uuidString == workID)
}

@Test func arcDamageIsCountedNotFatal() throws {
    let onePane = item(id(20), "splitView", children: [id(21), id(22)])
    let noPanes = item(id(30), "splitView", children: [id(31)])
    let result = try decode(
        sidebar(
            [space(workID, pinned: [1, 9], today: [20, 30, 5, 6, 6])],
            items: [
                folder(1, "Loop", [1, 2]), tab(2), onePane, tab(21), tab(22, url: ""), noPanes, tab(31, url: ""),
                item(id(5), "easel", children: [id(7)]), tab(7), tab(6),
            ]),
        localState: Data("not json".utf8), linkRouting: Data("{}".utf8), windows: Data("[".utf8))

    let space = result.workspace.spaces[0]
    #expect(space.pinned.flatMap(\.tabs).map(\.id.uuidString) == [id(2)])
    #expect(space.today.map(\.id.uuidString) == [id(21), id(6)])
    #expect(result.summary.splits == 0)
    #expect(
        result.summary.skipped == [
            "missing item": 1, "item listed twice": 2, "tab without a URL": 2, "split without panes": 1, "easel": 1,
            "tab in no space": 1, "unreadable Local State": 1, "unreadable StorableLinkRouting.json": 1,
            "unreadable StorableWindows.json": 1,
        ])
}

@Test func arcFilesThatCannotBeImported() throws {
    #expect(throws: ArcImport.Failure.noSpaces) { try decode(sidebar([])) }
    #expect(throws: ArcImport.Failure.unreadable("StorableSidebar.json")) { try decode(Data("nope".utf8)) }
    #expect(throws: ArcImport.Failure.unreadable("StorableSidebar.json")) { try decode(Data("{}".utf8)) }
    let nowhere = FileManager.default.temporaryDirectory.appending(path: "voussoir-arc-\(UUID())")
    #expect(throws: ArcImport.Failure.notFound) { try ArcImport.load(from: nowhere) }
}

@Test func arcDirectoryNeedsOnlyTheSidebar() throws {
    let directory = FileManager.default.temporaryDirectory.appending(path: "voussoir-arc-\(UUID())")
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: directory) }
    try sidebar([space(workID)]).write(to: directory.appending(path: "StorableSidebar.json"))

    let result = try ArcImport.load(from: directory)

    #expect(result.workspace.profiles == [Profile(id: "Default", name: "Default")])
    #expect(result.workspace.activeSpaceID.uuidString == workID)
    #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path) == ["StorableSidebar.json"])
}

private let arcDirectory = ProcessInfo.processInfo.environment["VOUSSOIR_ARC_DIR"]

/// Runs against a real Arc folder. Only counts may reach the output: the contents are private.
@Test(.enabled(if: arcDirectory != nil)) func everyArcTabIsImportedOrCounted() throws {
    let directory = URL(filePath: arcDirectory ?? "")
    let result = try ArcImport.load(from: directory)

    let raw = try Data(contentsOf: directory.appending(path: "StorableSidebar.json"))
    let root = try JSONSerialization.jsonObject(with: raw) as? [String: Any]
    let containers = (root?["sidebar"] as? [String: Any])?["containers"] as? [Any] ?? []
    let items = containers.compactMap { ($0 as? [String: Any])?["items"] as? [Any] }.flatMap { $0 }
    let sourceTabs = Set(
        items.compactMap { item -> UUID? in
            guard let item = item as? [String: Any], (item["data"] as? [String: Any])?["tab"] != nil else { return nil }
            return (item["id"] as? String).flatMap(UUID.init(uuidString:))
        })

    let workspace = result.workspace
    let imported = Set(
        workspace.spaces.flatMap { ($0.pinned + $0.today).flatMap(\.tabs) }.map(\.id)
            + workspace.profiles.flatMap(\.favorites).map(\.id))
    let missing = sourceTabs.subtracting(imported).count
    let counted =
        (result.summary.skipped["tab without a URL"] ?? 0) + (result.summary.skipped["tab in no space"] ?? 0)
    let invented = imported.subtracting(sourceTabs).count
    let profilesInUse = Set(
        workspace.spaces.map(\.profileID) + workspace.profiles.filter { !$0.favorites.isEmpty }.map(\.id))

    let summary = result.summary
    let icons = result.icons.values.count { FileManager.default.fileExists(atPath: directory.appending(path: $0).path) }
    print(
        """
        Arc import: source tabs \(sourceTabs.count), spaces \(summary.spaces), folders \(summary.folders), \
        tabs \(summary.tabs), favorites \(summary.favorites), splits \(summary.splits), \
        routes \(workspace.routes.count), profiles \(workspace.profiles.count), in use \(profilesInUse.count), \
        skipped \(summary.skipped), icons \(icons)
        """)

    #expect(!sourceTabs.isEmpty)
    #expect(missing == counted)
    #expect(invented == 0)
    #expect(summary.tabs == imported.count)
    #expect(icons > summary.tabs * 9 / 10, "icon files are looked up under the wrong names")
}

@Test func iconsAreNamedAfterArcsTabID() throws {
    let sidebar = Data("""
        {"sidebar": {"containers": [{"spaces": [{"id": "s", "containerIDs": ["pinned", "p"]}],
         "items": [{"id": "p", "childrenIds": ["T"], "data": {"itemContainer": {}}},
                   {"id": "T", "childrenIds": [], "data": {"tab": {"savedURL": "https://a.example/"}}}]}]}}
        """.utf8)
    let result = try ArcImport.decode(sidebar: sidebar, localState: nil, linkRouting: nil, windows: nil)
    #expect(Array(result.icons.values) == ["SidebarItemsFaviconCache/b9ece18c950afbfa6b0fdbfa4ff731d3"])
    #expect(result.icons.keys.first == result.workspace.spaces[0].pinned[0].id)
}

@Test func namedArcIDsAreTheSameOnEveryImport() throws {
    let sidebar = Data("""
        {"sidebar": {"containers": [{"spaces": [{"id": "thebrowser.company.defaultPersonalSpaceID", "title": "S", "containerIDs": ["pinned", "p"]}],
         "items": [{"id": "p", "childrenIds": ["gmail"], "data": {"itemContainer": {}}},
                   {"id": "gmail", "childrenIds": [], "data": {"tab": {"savedURL": "https://mail.example/"}}}]}]}}
        """.utf8)
    let first = try ArcImport.decode(sidebar: sidebar, localState: nil, linkRouting: nil, windows: nil).workspace
    let second = try ArcImport.decode(sidebar: sidebar, localState: nil, linkRouting: nil, windows: nil).workspace
    #expect(first.spaces[0].id == second.spaces[0].id)
    #expect(first.spaces[0].pinned[0].id == second.spaces[0].pinned[0].id)
    #expect(first.spaces[0].id != first.spaces[0].pinned[0].id)
}

@Test(arguments: ["../Elsewhere", "..", "", "a/b"]) func aProfileNameThatLeadsElsewhereStopsTheImport(name: String) throws {
    func decode(space: String, listed: String) throws -> ArcImport.Result {
        let sidebar = """
            {"sidebar": {"containers": [{"global": {}}, {
              "topAppsContainerIDs": [],
              "spaces": [
                "S", {"id": "S", "title": "Mine", "containerIDs": ["pinned", "P", "unpinned", "U"]},
                "T", {"id": "T", "title": "Odd", "profile": {"custom": {"_0": \(space)}},
                  "containerIDs": ["pinned", "Q", "unpinned", "V"]}],
              "items": [
                "P", {"id": "P", "childrenIds": [], "data": {"itemContainer": {}}},
                "U", {"id": "U", "childrenIds": [], "data": {"itemContainer": {}}},
                "Q", {"id": "Q", "childrenIds": [], "data": {"itemContainer": {}}},
                "V", {"id": "V", "childrenIds": [], "data": {"itemContainer": {}}}
              ]}]}}
            """
        let localState = #"{"profile": {"info_cache": {"\#(listed)": {"name": "Job"}}}}"#
        return try ArcImport.decode(sidebar: Data(sidebar.utf8), localState: Data(localState.utf8), linkRouting: nil, windows: nil)
    }
    let good = #"{"directoryBasename": "Profile 1"}"#
    #expect(throws: ArcImport.Failure.oddProfile(name)) { try decode(space: #"{"directoryBasename": "\#(name)"}"#, listed: "Profile 1") }
    for nameless in ["{}", #"{"directoryBasename": null}"#, #"{"directoryBasename": 1}"#] {
        #expect(throws: ArcImport.Failure.oddProfile("")) { try decode(space: nameless, listed: "Profile 1") }
    }
    #expect(try decode(space: good, listed: "Profile 1").workspace.spaces.map(\.profileID) == ["Default", "Profile 1"])
    #expect(throws: ArcImport.Failure.oddProfile(name)) { try decode(space: good, listed: name) }
}
