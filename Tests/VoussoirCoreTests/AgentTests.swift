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
    #expect(tools.compactMap { $0["name"] as? String } == ["list_tabs", "open_tab", "read_tab", "show_tab", "close_tab"])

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
    #expect((listed?["tools"] as? [Any])?.count == 5 && listed?["resultType"] == nil)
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

@Test func savedFilesFromBeforeAgentsKeepThemOut() throws {
    let old = try JSONDecoder().decode(Preferences.self, from: Data(#"{"searchTemplate":"https://a.example/%s"}"#.utf8))
    #expect(!old.allowsAgents && old.profilesHiddenFromAgents.isEmpty)
}
