import Foundation

/// A place Control-Tab goes to: a tab, or a split as a whole.
public struct RecentRow: Identifiable, Equatable, Sendable {
    /// The tab's or the split's.
    public let id: UUID
    /// The panes, from the first to the last, and how they share the space.
    public let tabs: [Tab]
    public let fractions: [Double]

    /// The tab to select: the pane used last.
    public var target: Tab.ID { tabs.max { $0.lastActiveAt < $1.lastActiveAt }!.id }
    var lastActiveAt: Date { tabs.map(\.lastActiveAt).max() ?? .distantPast }
    public var name: String { tabs.map(\.displayName).joined(separator: " and ") }
}

extension Workspace {
    /// The rows of all spaces, the current one first and then by when they were last used. `closed` are pinned tabs that the
    /// user has put away.
    public func recentRows(limit: Int = 5, without closed: Set<Tab.ID> = []) -> [RecentRow] {
        let selected = activeSpace.selectedTabID
        func isCurrent(_ row: RecentRow) -> Bool { row.tabs.contains { $0.id == selected } }
        let favorites = profiles.filter { space(using: $0.id) != nil }.flatMap(\.favorites).map { Node.tab($0) }
        let nodes: [Node] = favorites + spaces.flatMap { $0.pinned + $0.today }
        let open: [RecentRow] = nodes.flatMap(\.recentRows).filter { row in isCurrent(row) || !row.tabs.allSatisfy { closed.contains($0.id) } }
        let sorted = open.filter { !isCurrent($0) }.sorted { $0.lastActiveAt > $1.lastActiveAt }
        return Array((open.filter(isCurrent) + sorted).prefix(limit))
    }
}

extension Node {
    fileprivate var recentRows: [RecentRow] {
        switch self {
        case .tab(let tab): [RecentRow(id: tab.id, tabs: [tab], fractions: [1])]
        case .split(let split): [RecentRow(id: split.id, tabs: split.panes, fractions: split.fractions)]
        case .folder(let folder): folder.children.flatMap(\.recentRows)
        }
    }
}
