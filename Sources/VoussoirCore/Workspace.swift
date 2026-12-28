import Foundation

/// Everything the sidebar shows. A value type with no engine or UI in it; the app saves it whole.
public struct Workspace: Codable, Equatable, Sendable {
    public var profiles: [Profile]
    public var spaces: [Space]
    public var activeSpaceID: Space.ID
    public var archive: [ArchivedTab]
    /// Rules for links opened from other apps, first match wins.
    public var routes: [LinkRoute]
    /// uBlock Origin is installed and on in every profile.
    public var blocksAds: Bool
    /// The user's choices of engine: true for WebKit, false for Chromium. Optional, so that older saved workspaces still open.
    public internal(set) var webKitSites: [String: Bool]?
    /// Optional for the same reason.
    var savedPreferences: Preferences?
    public var preferences: Preferences {
        get { savedPreferences ?? Preferences() }
        set { savedPreferences = newValue }
    }

    public init(
        profiles: [Profile], spaces: [Space], activeSpaceID: Space.ID, archive: [ArchivedTab] = [], routes: [LinkRoute] = [],
        blocksAds: Bool = true
    ) {
        precondition(!profiles.isEmpty && spaces.contains { $0.id == activeSpaceID })
        self.profiles = profiles
        self.spaces = spaces
        self.activeSpaceID = activeSpaceID
        self.archive = archive
        self.routes = routes
        self.blocksAds = blocksAds
    }

    /// A first launch: one profile and one space.
    public static func fresh() -> Workspace {
        let profile = Profile(id: Profile.defaultID, name: "Personal")
        let space = Space(name: "Home", icon: .symbol("house"), profileID: profile.id)
        return Workspace(profiles: [profile], spaces: [space], activeSpaceID: space.id)
    }
}

/// A set of logins, cookies and extensions. `id` is the Chromium profile folder.
public struct Profile: Codable, Equatable, Sendable, Identifiable {
    public static let defaultID = "Default"

    public let id: String
    public var name: String
    /// Shown in every space that uses this profile.
    public var favorites: [Tab]

    public init(id: String, name: String, favorites: [Tab] = []) {
        self.id = id
        self.name = name
        self.favorites = favorites
    }
}

public struct Space: Codable, Equatable, Sendable, Identifiable {
    public enum Icon: Codable, Equatable, Sendable {
        case emoji(String)
        /// An SF Symbols name.
        case symbol(String)
    }

    public let id: UUID
    public var name: String
    public var icon: Icon?
    public var color: ThemeColor?
    public var profileID: Profile.ID
    public var pinned: [Node]
    public var today: [Node]
    public var selectedTabID: Tab.ID?

    public init(
        id: UUID = UUID(), name: String, icon: Icon? = nil, color: ThemeColor? = nil, profileID: Profile.ID,
        pinned: [Node] = [], today: [Node] = [], selectedTabID: Tab.ID? = nil
    ) {
        self.id = id
        self.name = name
        self.icon = icon
        self.color = color
        self.profileID = profileID
        self.pinned = pinned
        self.today = today
        self.selectedTabID = selectedTabID
    }
}

/// sRGB, each channel 0...1.
public struct ThemeColor: Codable, Equatable, Sendable {
    public var red, green, blue: Double

    public init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }
}

/// One row of a sidebar section.
public enum Node: Codable, Equatable, Sendable, Identifiable {
    case tab(Tab)
    case folder(Folder)
    case split(Split)

    public var id: UUID {
        switch self {
        case .tab(let tab): tab.id
        case .folder(let folder): folder.id
        case .split(let split): split.id
        }
    }

    /// Every tab in this row, in sidebar order.
    public var tabs: [Tab] {
        switch self {
        case .tab(let tab): [tab]
        case .folder(let folder): folder.children.flatMap(\.tabs)
        case .split(let split): split.panes
        }
    }
}

public struct Tab: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    /// The page's own title.
    public var title: String
    /// A name the user gave the tab, shown instead of `title`.
    public var name: String?
    /// Where the tab is now.
    public var url: String
    /// Where a pinned tab or favorite goes back to when closed. Nil for a Today tab.
    public var home: String?
    public var createdAt: Date
    public var lastActiveAt: Date

    public init(
        id: UUID = UUID(), title: String = "", name: String? = nil, url: String, home: String? = nil,
        createdAt: Date = .now, lastActiveAt: Date? = nil
    ) {
        self.id = id
        self.title = title
        self.name = name
        self.url = url
        self.home = home
        self.createdAt = createdAt
        self.lastActiveAt = lastActiveAt ?? createdAt
    }

    public var displayName: String {
        if let name, !name.isEmpty { return name }
        if !title.isEmpty { return title }
        return URL(string: url)?.host() ?? url
    }
}

public struct Folder: Codable, Equatable, Sendable, Identifiable {
    public let id: UUID
    public var name: String
    public var children: [Node]
    public var isExpanded: Bool

    public init(id: UUID = UUID(), name: String, children: [Node] = [], isExpanded: Bool = false) {
        self.id = id
        self.name = name
        self.children = children
        self.isExpanded = isExpanded
    }
}

/// Two or more pages side by side.
public struct Split: Codable, Equatable, Sendable, Identifiable {
    public enum Axis: String, Codable, Sendable { case horizontal, vertical }

    public let id: UUID
    public var axis: Axis
    public var panes: [Tab]
    /// Each pane's share of the space, same order as `panes`, adding up to 1.
    public var fractions: [Double]

    public init(id: UUID = UUID(), axis: Axis = .horizontal, panes: [Tab], fractions: [Double]? = nil) {
        self.id = id
        self.axis = axis
        self.panes = panes
        let given = fractions ?? []
        let total = given.reduce(0, +)
        let usable = given.count == panes.count && total > 0 && given.allSatisfy { $0 > 0 }
        self.fractions = usable ? given.map { $0 / total } : panes.map { _ in 1 / Double(max(panes.count, 1)) }
    }
}

public struct ArchivedTab: Codable, Equatable, Sendable, Identifiable {
    public var tab: Tab
    public var spaceID: Space.ID
    public var archivedAt: Date

    public var id: UUID { tab.id }

    public init(tab: Tab, spaceID: Space.ID, archivedAt: Date) {
        self.tab = tab
        self.spaceID = spaceID
        self.archivedAt = archivedAt
    }
}

/// Sends links from other apps to a space.
public struct LinkRoute: Codable, Equatable, Sendable, Identifiable {
    public enum Match: Codable, Equatable, Sendable {
        /// The address contains this text.
        case contains(String)
        /// The address is exactly this.
        case equals(String)
    }

    public let id: UUID
    public var match: Match
    public var spaceID: Space.ID

    public init(id: UUID = UUID(), match: Match, spaceID: Space.ID) {
        self.id = id
        self.match = match
        self.spaceID = spaceID
    }

    public func accepts(_ url: String) -> Bool {
        switch match {
        case .contains(let text): !text.isEmpty && url.localizedCaseInsensitiveContains(text)
        case .equals(let address): url.caseInsensitiveCompare(address) == .orderedSame
        }
    }
}
