import Foundation

/// What the user picks in Settings.
public struct Preferences: Codable, Equatable, Sendable {
    /// The address of a search, with `%s` where the words go.
    public var searchTemplate = SearchEngine.all[0].template
    /// How long a Today tab waits before it is archived. Nil keeps it until it is closed.
    public var archiveAfterHours: Int? = 12
    /// Where links from other apps open when no rule claims them. Nil is a little window.
    public var linkSpaceID: Space.ID?
    /// Whether tabs and buttons explain themselves under the pointer, and links show their address.
    public var showsTips = true
    /// Whether links that lead away from a pinned tab or favorite open over its page.
    public var peeksFromPinned = true
    /// Whether a copy that can update itself looks for updates.
    public var updatesItself = true
    /// Whether agents on this Mac can use the tabs, and the profiles they never see.
    public var allowsAgents = false
    public var profilesHiddenFromAgents: Set<Profile.ID> = []
    /// Whether they can also click and type in them.
    public var agentsMayAct = false

    public init() {}

    /// Files from before a setting existed, or from after, still open.
    public init(from decoder: Decoder) throws {
        let saved = try decoder.container(keyedBy: CodingKeys.self)
        searchTemplate = try saved.decodeIfPresent(String.self, forKey: .searchTemplate) ?? searchTemplate
        // Not there means never.
        archiveAfterHours = try saved.decodeIfPresent(Int.self, forKey: .archiveAfterHours)
        linkSpaceID = try saved.decodeIfPresent(Space.ID.self, forKey: .linkSpaceID)
        showsTips = try saved.decodeIfPresent(Bool.self, forKey: .showsTips) ?? showsTips
        peeksFromPinned = try saved.decodeIfPresent(Bool.self, forKey: .peeksFromPinned) ?? peeksFromPinned
        updatesItself = try saved.decodeIfPresent(Bool.self, forKey: .updatesItself) ?? updatesItself
        allowsAgents = try saved.decodeIfPresent(Bool.self, forKey: .allowsAgents) ?? allowsAgents
        profilesHiddenFromAgents = try saved.decodeIfPresent(Set<Profile.ID>.self, forKey: .profilesHiddenFromAgents) ?? []
        agentsMayAct = try saved.decodeIfPresent(Bool.self, forKey: .agentsMayAct) ?? agentsMayAct
    }

    /// The search engine's name, or its host for one the user typed in.
    public var searchName: String {
        SearchEngine.all.first { $0.template == searchTemplate }?.name
            ?? URL(string: searchTemplate.replacing("%s", with: ""))?.host() ?? "the web"
    }
}

public struct SearchEngine: Equatable, Sendable {
    public let name: String
    public let template: String

    public static let all = [
        SearchEngine(name: "Google", template: "https://www.google.com/search?q=%s"),
        SearchEngine(name: "DuckDuckGo", template: "https://duckduckgo.com/?q=%s"),
        SearchEngine(name: "Kagi", template: "https://kagi.com/search?q=%s"),
        SearchEngine(name: "Brave Search", template: "https://search.brave.com/search?q=%s"),
        SearchEngine(name: "Bing", template: "https://www.bing.com/search?q=%s"),
        SearchEngine(name: "Ecosia", template: "https://www.ecosia.org/search?q=%s"),
    ]

    /// Whether an address the user typed can be searched with.
    public static func isUsable(_ template: String) -> Bool {
        guard template.contains("%s"), let url = URL(string: template.replacing("%s", with: "words")) else { return false }
        return ["http", "https"].contains(url.scheme?.lowercased()) && url.host()?.isEmpty == false
    }
}

/// The choice of search engine as it is made: one of ours, or an address the user is typing.
public struct SearchChoice: Equatable, Sendable {
    /// The one in use. An unfinished address leaves the last good one here.
    public private(set) var template: String
    public private(set) var isCustom: Bool
    public var typed: String { didSet { useTyped() } }

    public init(template: String) {
        self.template = template
        isCustom = !SearchEngine.all.contains { $0.template == template }
        typed = isCustom ? template : ""
    }

    /// Nil is the typed address.
    public mutating func pick(_ template: String?) {
        isCustom = template == nil
        if let template { self.template = template } else { useTyped() }
    }

    private mutating func useTyped() {
        if isCustom, SearchEngine.isUsable(typed) { template = typed }
    }
}
