import Foundation

/// What a local agent can ask of the running app.
public enum AgentRequest: Codable, Equatable, Sendable {
    case list(query: String?, space: String?, offset: Int, limit: Int)
    case open(url: String, space: String?)
    case read(Tab.ID, offset: Int, length: Int)
    case show(Tab.ID)
    case close(Tab.ID)

    public init(tool: String, arguments: [String: Any]) throws(AgentProblem) {
        func text(_ key: String) -> String? { (arguments[key] as? String).flatMap { $0.isEmpty ? nil : $0 } }
        func number(_ key: String, _ standard: Int) throws(AgentProblem) -> Int {
            guard let value = arguments[key], !(value is NSNull) else { return standard }
            guard let number = value as? Int else { throw AgentProblem("\(key) has to be a whole number.") }
            return number
        }
        func id() throws(AgentProblem) -> Tab.ID {
            guard let id = text("id").flatMap(UUID.init) else { throw AgentProblem("id has to be a tab's id from list_tabs or open_tab.") }
            return id
        }
        let asked: AgentRequest = switch tool {
        case "list_tabs": .list(query: text("query"), space: text("space"), offset: try number("offset", 0), limit: try number("limit", 50))
        case "open_tab": .open(url: text("url") ?? "", space: text("space"))
        case "read_tab": .read(try id(), offset: try number("offset", 0), length: try number("length", 20000))
        case "show_tab": .show(try id())
        case "close_tab": .close(try id())
        default: throw AgentProblem("There is no tool named \(tool).")
        }
        self = try asked.checked()
    }

    /// With its numbers in range and only a web address. The app asks again, as not every caller has to be `Voussoir --mcp`.
    public func checked() throws(AgentProblem) -> AgentRequest {
        switch self {
        case .list(let query, let space, let offset, let limit): return .list(query: query, space: space, offset: max(offset, 0), limit: min(max(limit, 1), 200))
        case .read(let id, let offset, let length): return .read(id, offset: max(offset, 0), length: min(max(length, 1), 100_000))
        case .open(let url, _):
            guard let parts = URL(string: url), ["http", "https"].contains(parts.scheme?.lowercased()), parts.host()?.isEmpty == false else {
                throw AgentProblem("url has to be a full http or https address.")
            }
            return self
        case .show, .close: return self
        }
    }
}

/// Said to the agent in place of a result.
public struct AgentProblem: Error, Equatable, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
}

/// One line to the app over its socket, and the one line back.
public struct AgentCall: Codable, Equatable, Sendable {
    public let client: String
    public let request: AgentRequest
    public init(client: String, request: AgentRequest) { (self.client, self.request) = (client, request) }
}

public struct AgentReply: Codable, Equatable, Sendable {
    public let text: String
    public let isError: Bool
    public init(_ text: String) { (self.text, isError) = (text, false) }
    public init(_ problem: AgentProblem) { (text, isError) = (problem.message, true) }
}

// MARK: What agents see

extension Workspace {
    /// Not in a profile that the user keeps from them.
    public func agentsMayUse(_ profile: Profile.ID) -> Bool { !preferences.profilesHiddenFromAgents.contains(profile) }

    /// A tab that agents may use. One they may not is no different from one that is gone.
    public func agentTab(_ id: Tab.ID) throws(AgentProblem) -> Tab {
        guard let tab = tab(id), let profile = profileID(of: id), agentsMayUse(profile) else { throw AgentProblem("There is no tab with that id.") }
        return tab
    }

    /// The space of that name, or the one in front, if agents may use it.
    public func agentSpace(named name: String?) throws(AgentProblem) -> Space {
        let open = spaces.filter { agentsMayUse($0.profileID) }
        let names = open.map(\.name).joined(separator: ", ")
        if let name {
            guard let space = open.first(where: { $0.name.localizedCaseInsensitiveCompare(name) == .orderedSame }) else { throw AgentProblem("There is no space named \(name). There are: \(names)") }
            return space
        }
        guard agentsMayUse(activeSpace.profileID) else { throw AgentProblem("Name a space to open it in. There are: \(names)") }
        return activeSpace
    }

    /// The tabs agents may use, in the sidebar's order, as JSON.
    public func agentList(query: String?, space: String?, offset: Int, limit: Int) throws(AgentProblem) -> String {
        let wanted = try space.map { name throws(AgentProblem) in try agentSpace(named: name) }
        var found: [AgentList.Item] = []
        func add(_ tabs: [Tab], _ section: String, _ space: String?, _ profile: Profile.ID) {
            for tab in tabs where query.map({ tab.displayName.localizedStandardContains($0) || tab.url.localizedStandardContains($0) }) ?? true {
                found.append(AgentList.Item(id: tab.id.uuidString, title: tab.displayName, url: tab.url, section: section, space: space, profile: self.profile(profile)?.name ?? profile))
            }
        }
        for profile in profiles where agentsMayUse(profile.id) && (wanted == nil || wanted?.profileID == profile.id) { add(profile.favorites, "favorite", nil, profile.id) }
        for space in spaces where agentsMayUse(space.profileID) && (wanted == nil || wanted?.id == space.id) {
            add(space.pinned.flatMap(\.tabs), "pinned", space.name, space.profileID)
            add(space.today.flatMap(\.tabs), "today", space.name, space.profileID)
        }
        let list = AgentList(total: found.count, spaces: spaces.filter { agentsMayUse($0.profileID) }.map(\.name), tabs: Array(found.dropFirst(offset).prefix(limit)))
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return String(decoding: (try? encoder.encode(list)) ?? Data(), as: UTF8.self)
    }
}

private struct AgentList: Encodable {
    struct Item: Encodable { let id, title, url, section: String; let space: String?; let profile: String }
    let total: Int
    let spaces: [String]
    let tabs: [Item]
}
