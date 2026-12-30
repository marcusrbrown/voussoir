import Foundation

/// What a local agent can ask of the running app.
public enum AgentRequest: Codable, Equatable, Sendable {
    case list(query: String?, space: String?, offset: Int, limit: Int)
    case open(url: String, space: String?)
    case read(Tab.ID, offset: Int, length: Int)
    case show(Tab.ID)
    case close(Tab.ID)
    case inspect(Tab.ID, query: String?, offset: Int)
    case screenshot(Tab.ID)
    case click(Tab.ID, AgentTarget)
    /// Into an element, or into what has the focus.
    case type(Tab.ID, text: String, into: String?, appends: Bool, submits: Bool)
    case press(Tab.ID, AgentKey)

    /// Whether it does something to a page, which the user allows separately.
    public var acts: Bool {
        switch self {
        case .click, .type, .press: true
        case .list, .open, .read, .show, .close, .inspect, .screenshot: false
        }
    }

    public init(tool: String, arguments: [String: Any]) throws(AgentProblem) {
        func text(_ key: String) -> String? { (arguments[key] as? String).flatMap { $0.isEmpty ? nil : $0 } }
        func number(_ key: String, _ standard: Int) throws(AgentProblem) -> Int {
            guard let value = arguments[key], !(value is NSNull) else { return standard }
            guard let number = value as? Int else { throw AgentProblem("\(key) has to be a whole number.") }
            return number
        }
        func flag(_ key: String) -> Bool { arguments[key] as? Bool ?? false }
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
        case "inspect_tab": .inspect(try id(), query: text("query"), offset: try number("offset", 0))
        case "screenshot_tab": .screenshot(try id())
        case "click_tab":
            if let element = text("element") {
                .click(try id(), .element(element))
            } else if let x = arguments["x"] as? NSNumber, let y = arguments["y"] as? NSNumber {
                .click(try id(), .point(x: x.doubleValue, y: y.doubleValue))
            } else { throw AgentProblem("Say what to click: an element from inspect_tab, or x and y from screenshot_tab.") }
        case "type_in_tab":
            if let typed = arguments["text"] as? String {
                .type(try id(), text: typed, into: text("element"), appends: flag("append"), submits: flag("submit"))
            } else { throw AgentProblem("text has to be a string. An empty one clears the field.") }
        case "press_key":
            if let key = text("key").flatMap(AgentKey.init) { .press(try id(), key) } else {
                throw AgentProblem("key has to be one of \(AgentKey.allCases.map(\.rawValue).joined(separator: ", ")).")
            }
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
        case .inspect(let id, let query, let offset): return .inspect(id, query: query, offset: max(offset, 0))
        case .click(_, .point(let x, let y)):
            guard (0...100_000).contains(x), (0...100_000).contains(y) else { throw AgentProblem("x and y have to be inside the picture from screenshot_tab.") }
            return self
        case .type(_, let text, _, _, _):
            guard text.count <= 100_000 else { throw AgentProblem("That is too much text for one call.") }
            return self
        case .show, .close, .screenshot, .click, .press: return self
        }
    }
}

public enum AgentTarget: Codable, Equatable, Sendable {
    /// An id from the page's outline.
    case element(String)
    /// In the page's own units, from the top left of what is in view.
    case point(x: Double, y: Double)
}

/// A key an agent can press. Text goes in by itself.
public enum AgentKey: String, Codable, CaseIterable, Sendable {
    case enter = "Enter", tab = "Tab", backTab = "Shift+Tab", escape = "Escape", space = "Space", backspace = "Backspace", delete = "Delete"
    case left = "ArrowLeft", up = "ArrowUp", right = "ArrowRight", down = "ArrowDown"
    case pageUp = "PageUp", pageDown = "PageDown", home = "Home", end = "End"

    /// What Chromium has to be told: the key's web name, its number, the text it types, and what macOS makes of it in a field.
    public var event: (key: String, number: Int, text: String?, command: String?) {
        switch self {
        case .enter: ("Enter", 13, "\r", nil)
        case .tab, .backTab: ("Tab", 9, nil, nil)
        case .escape: ("Escape", 27, nil, nil)
        case .space: (" ", 32, " ", nil)
        case .backspace: ("Backspace", 8, nil, "deleteBackward")
        case .delete: ("Delete", 46, nil, "deleteForward")
        case .left: ("ArrowLeft", 37, nil, "moveLeft")
        case .up: ("ArrowUp", 38, nil, "moveUp")
        case .right: ("ArrowRight", 39, nil, "moveRight")
        case .down: ("ArrowDown", 40, nil, "moveDown")
        case .pageUp: ("PageUp", 33, nil, "scrollPageUp")
        case .pageDown: ("PageDown", 34, nil, "scrollPageDown")
        case .home: ("Home", 36, nil, "scrollToBeginningOfDocument")
        case .end: ("End", 35, nil, "scrollToEndOfDocument")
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
    /// A JPEG that goes with the text.
    public let image: Data?
    public init(_ text: String, image: Data? = nil) { (self.text, isError, self.image) = (text, false, image) }
    public init(_ problem: AgentProblem) { (text, isError, image) = (problem.message, true, nil) }
}

// MARK: What agents see

extension Workspace {
    /// Not in a profile that the user keeps from them.
    public func agentsMayUse(_ profile: Profile.ID) -> Bool { !preferences.profilesHiddenFromAgents.contains(profile) }

    public var allTabIDs: Set<Tab.ID> {
        Set(profiles.flatMap(\.favorites).map(\.id) + spaces.flatMap { ($0.pinned + $0.today).flatMap(\.tabs) }.map(\.id))
    }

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
