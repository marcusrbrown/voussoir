import Foundation
import Testing
@testable import VoussoirCore

private func object(_ data: Data) -> [String: Any] { (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:] }

private func send(_ server: inout MCPServer, _ message: String) -> [String: Any]? {
    if case .reply(let data) = server.step(Data(message.utf8)) { object(data) } else { nil }
}

private let meta = #""_meta":{"io.modelcontextprotocol/protocolVersion":"2026-07-28","io.modelcontextprotocol/clientInfo":{"name":"mothership"},"io.modelcontextprotocol/clientCapabilities":{}}"#

@Test func aModernClientNeedsNoHandshake() throws {
    var server = MCPServer(version: "1")
    let discovered = try #require(send(&server, #"{"jsonrpc":"2.0","id":"a","method":"server/discover","params":{\#(meta)}}"#))
    let result = try #require(discovered["result"] as? [String: Any])
    #expect(discovered["id"] as? String == "a" && result["supportedVersions"] as? [String] == ["2026-07-28"])
    #expect(result["resultType"] as? String == "complete" && result["ttlMs"] as? Int != nil && result["cacheScope"] as? String == "public")

    let listed = try #require(send(&server, #"{"jsonrpc":"2.0","id":2,"method":"tools/list","params":{\#(meta)}}"#)?["result"] as? [String: Any])
    let tools = try #require(listed["tools"] as? [[String: Any]])
    #expect(tools.compactMap { $0["name"] as? String } == ["list_tabs", "open_tab", "read_tab", "show_tab", "close_tab", "inspect_tab", "screenshot_tab", "click_tab", "type_in_tab", "press_key"])
    let keys = tools.last.flatMap { $0["inputSchema"] as? [String: Any] }.flatMap { $0["properties"] as? [String: Any] }.flatMap { $0["key"] as? [String: Any] }
    #expect(keys?["enum"] as? [String] == AgentKey.allCases.map(\.rawValue))

    let old = send(&server, #"{"jsonrpc":"2.0","id":3,"method":"tools/list","params":{"_meta":{"io.modelcontextprotocol/protocolVersion":"1900-01-01"}}}"#)?["error"] as? [String: Any]
    #expect(old?["code"] as? Int == -32022)
    // Neither a version nor a handshake.
    let bare = send(&server, #"{"jsonrpc":"2.0","id":4,"method":"tools/list"}"#)?["error"] as? [String: Any]
    #expect(bare?["code"] as? Int == -32602)
}

@Test func anOlderClientOpensWithInitialize() throws {
    var server = MCPServer(version: "1")
    // A client that knows both asks this first, and falls back on any other error.
    let probe = send(&server, #"{"jsonrpc":"2.0","id":0,"method":"ping"}"#)?["error"] as? [String: Any]
    #expect(probe?["code"] as? Int == -32602)
    let opened = try #require(send(&server, #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"panthea","version":"1"}}}"#)?["result"] as? [String: Any])
    #expect(opened["protocolVersion"] as? String == "2025-06-18")
    #expect(send(&server, #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#) == nil)
    let listed = send(&server, #"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#)?["result"] as? [String: Any]
    #expect((listed?["tools"] as? [Any])?.count == 10 && listed?["resultType"] == nil)
    #expect(send(&server, #"{"jsonrpc":"2.0","id":3,"method":"ping"}"#)?["result"] != nil)

    guard case .call(let id, let call, let finish) = server.step(Data(#"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"list_tabs","arguments":{"query":"pr"}}}"#.utf8)) else {
        Issue.record("no call")
        return
    }
    #expect(call == AgentCall(client: "panthea", request: .list(query: "pr", space: nil, offset: 0, limit: 50)) && id == "4")
    let answer = finish(AgentReply("one\ntwo"))
    #expect(answer.last == 10 && answer.dropLast().contains(10) == false)
    #expect(((object(answer)["result"] as? [String: Any])?["content"] as? [[String: Any]])?.first?["text"] as? String == "one\ntwo")
    guard case .cancel("4") = server.step(Data(#"{"jsonrpc":"2.0","method":"notifications/cancelled","params":{"requestId":4}}"#.utf8)) else {
        Issue.record("no cancel")
        return
    }
}

@Test func aBadCallIsExplainedToTheAgent() throws {
    let id = UUID()
    #expect(try AgentRequest(tool: "read_tab", arguments: ["id": id.uuidString, "length": 9_999_999]) == .read(id, offset: 0, length: 100_000))
    #expect(try AgentRequest(tool: "list_tabs", arguments: ["offset": -5, "limit": 0]) == .list(query: nil, space: nil, offset: 0, limit: 1))
    for url in ["file:///etc/passwd", "javascript:alert(1)", "chrome://settings", "example.com", "https://"] {
        #expect(throws: AgentProblem.self) { try AgentRequest(tool: "open_tab", arguments: ["url": url]) }
    }
    #expect(throws: AgentProblem.self) { try AgentRequest.open(url: "file:///etc/passwd", space: nil).checked() }
    #expect(try AgentRequest.read(id, offset: -1, length: -1).checked() == .read(id, offset: 0, length: 1))
    #expect(throws: AgentProblem.self) { try AgentRequest(tool: "read_tab", arguments: ["id": "7"]) }
    #expect(throws: AgentProblem.self) { try AgentRequest(tool: "run_script", arguments: [:]) }

    var server = MCPServer(version: "1")
    let refused = send(&server, #"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{\#(meta),"name":"close_tab","arguments":{}}}"#)?["result"] as? [String: Any]
    #expect(refused?["isError"] as? Bool == true)
}

@Test func agentsNeverSeeAHiddenProfile() throws {
    let open = Tab(title: "Pull requests", url: "https://github.com/pulls"), bank = Tab(title: "Balance", url: "https://bank.example")
    let pinned = Tab(title: "Mail", url: "https://mail.example", home: "https://mail.example"), star = Tab(title: "Star", url: "https://star.example", home: "https://star.example")
    let work = Space(name: "Work", profileID: "Default", pinned: [.tab(pinned)], today: [.tab(open)]), money = Space(name: "Money", profileID: "Profile 1", today: [.tab(bank)])
    var workspace = Workspace(profiles: [Profile(id: "Default", name: "Me", favorites: [star]), Profile(id: "Profile 1", name: "Private")], spaces: [work, money], activeSpaceID: money.id)
    func titles(_ query: String? = nil, _ space: String? = nil, offset: Int = 0, limit: Int = 50) throws -> [String] {
        let list = object(Data(try workspace.agentList(query: query, space: space, offset: offset, limit: limit).utf8))
        return (list["tabs"] as? [[String: Any]])?.compactMap { $0["title"] as? String } ?? []
    }
    #expect(try titles() == ["Star", "Mail", "Pull requests", "Balance"])
    #expect(try titles("GITHUB") == ["Pull requests"])
    #expect(try titles(nil, "work", offset: 1, limit: 1) == ["Mail"])
    #expect(try workspace.agentSpace(named: nil).id == money.id)

    workspace.preferences.profilesHiddenFromAgents = ["Profile 1"]
    #expect(try titles() == ["Star", "Mail", "Pull requests"])
    #expect(try !workspace.agentList(query: nil, space: nil, offset: 0, limit: 50).contains("Money"))
    #expect(throws: AgentProblem.self) { try workspace.agentTab(bank.id) }
    #expect(throws: AgentProblem("There is no space named Money. There are: Work")) { try workspace.agentSpace(named: "Money") }
    // The one in front is hidden.
    #expect(throws: AgentProblem.self) { try workspace.agentSpace(named: nil) }
    #expect(try workspace.agentSpace(named: "WORK").id == work.id)
}

@Test func actionsSayWhatTheyActOn() throws {
    let id = UUID()
    func parsed(_ tool: String, _ arguments: [String: Any]) throws -> AgentRequest { try AgentRequest(tool: tool, arguments: arguments.merging(["id": id.uuidString]) { $1 }) }
    #expect(try parsed("click_tab", ["element": "ab-3"]) == .click(id, .element("ab-3")))
    #expect(try parsed("click_tab", ["x": 3, "y": 4.5]) == .click(id, .point(x: 3, y: 4.5)))
    #expect(try parsed("type_in_tab", ["text": "a", "submit": true]) == .type(id, text: "a", into: nil, appends: false, submits: true))
    #expect(try parsed("press_key", ["key": "Shift+Tab"]) == .press(id, .backTab))
    for (tool, arguments) in [("click_tab", ["x": 3]), ("click_tab", ["x": -1, "y": 2]), ("click_tab", [:]), ("press_key", ["key": "F1"]), ("type_in_tab", ["text": 42]), ("type_in_tab", [:])] as [(String, [String: Any])] {
        #expect(throws: AgentProblem.self) { try parsed(tool, arguments) }
    }
    #expect(try parsed("press_key", ["key": "Enter"]).acts && !parsed("screenshot_tab", [:]).acts && !parsed("inspect_tab", [:]).acts)
}

@Test func aPictureGoesBeforeItsText() throws {
    var server = MCPServer(version: "1")
    guard case .call(_, _, let finish) = server.step(Data(#"{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{\#(meta),"name":"screenshot_tab","arguments":{"id":"\#(UUID())"}}}"#.utf8)) else {
        Issue.record("no call")
        return
    }
    let content = (object(finish(AgentReply("800 x 600", image: Data([1, 2, 3]))))["result"] as? [String: Any])?["content"] as? [[String: Any]]
    #expect(content?.map { $0["type"] as? String } == ["image", "text"] && content?.first?["data"] as? String == "AQID")
}

@Test func anOutlineHasWhatCanBeUsed() throws {
    func node(_ id: Int, _ role: String, _ name: String = "", parent: Int? = 1, children: [Int] = [], value: String? = nil, _ properties: [String: Any] = [:]) -> [String: Any] {
        var node: [String: Any] = ["nodeId": "\(id)", "backendDOMNodeId": id * 10, "role": ["value": role], "name": ["value": name], "childIds": children.map(String.init)]
        node["parentId"] = parent.map(String.init)
        node["value"] = value.map { ["value": $0] }
        node["properties"] = properties.map { ["name": $0, "value": ["value": $1]] }
        return node
    }
    // Chromium answers level by level.
    let outline = AgentOutline(tree: [
        node(1, "RootWebArea", "Page", parent: nil, children: [2, 3, 6, 7, 8, 9], ["focusable": true]),
        node(2, "heading", "Sign  in\n now"), node(3, "generic", children: [4, 5]), node(6, "combobox", "Color", children: [10], value: "Red", ["focusable": true, "expanded": false]),
        node(7, "textbox", "Password", value: "•••", ["focusable": true, "required": true]), node(8, "paragraph", "Text"), node(9, "generic", "Card", ["focusable": 1]),
        node(4, "button", "Go", parent: 3, ["focusable": true]), node(5, "checkbox", "Agree", parent: 3, ["checked": "false"]),
        node(10, "MenuListPopup", parent: 6, children: [11, 12]), node(11, "option", "Red", parent: 10), node(12, "option", "Green", parent: 10),
    ])
    #expect(outline.text(document: "d", query: nil, offset: 0) == """
        # Sign in now
        [d-40] button "Go"
        [d-50] checkbox "Agree": not checked
        [d-60] combobox "Color": "Red", closed, options: Red, Green
        [d-70] textbox "Password": filled in, required
        [d-90] generic "Card"
        """)
    #expect(outline.text(document: "d", query: "BUTTON", offset: 0) == "[d-40] button \"Go\"")
    #expect(outline.text(document: "d", query: nil, offset: 1, limit: 1) == "[d-40] button \"Go\"\n4 more. Go on with offset 2.")
}

@Test func savedFilesFromBeforeAgentsKeepThemOut() throws {
    let old = try JSONDecoder().decode(Preferences.self, from: Data(#"{"searchTemplate":"https://a.example/%s"}"#.utf8))
    #expect(old.showsTips && !old.agentsMayAct && !old.allowsAgents && old.profilesHiddenFromAgents.isEmpty)
}
