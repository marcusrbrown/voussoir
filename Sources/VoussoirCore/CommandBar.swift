import Foundation

/// The rows of the command bar for what has been typed.
public enum CommandBar {
    public enum Suggestion: Equatable, Sendable, Identifiable {
        case go(AddressInput)
        case tab(Tab, spaceName: String)
        case archived(Tab)
        case space(Space)

        public var id: String {
            switch self {
            case .go(.address(let url)): "go:\(url)"
            case .go(.search(let words)): "search:\(words)"
            case .tab(let tab, _): "tab:\(tab.id)"
            case .archived(let tab): "archived:\(tab.id)"
            case .space(let space): "space:\(space.id)"
            }
        }
    }

    public static func suggestions(for text: String, in workspace: Workspace, limit: Int = 8) -> [Suggestion] {
        guard let input = AddressInput(text) else { return recent(in: workspace, limit: limit) }
        let words = text.lowercased().split(whereSeparator: \.isWhitespace).map(String.init)
        var found: [(score: Double, used: Date, suggestion: Suggestion)] = []

        func add(_ tab: Tab, weight: Double, _ suggestion: Suggestion) {
            guard let score = score(tab, words) else { return }
            found.append((score * weight, tab.lastActiveAt, suggestion))
        }
        for space in workspace.spaces {
            for tab in (space.pinned + space.today).flatMap(\.tabs) { add(tab, weight: 1, .tab(tab, spaceName: space.name)) }
            if let score = match(space.name.lowercased(), words) { found.append((score, .distantPast, .space(space))) }
        }
        for profile in workspace.profiles where workspace.space(using: profile.id) != nil {
            for tab in profile.favorites { add(tab, weight: 1.1, .tab(tab, spaceName: profile.name)) }
        }
        for archived in workspace.archive { add(archived.tab, weight: 0.5, .archived(archived.tab)) }

        found.sort { ($0.score, $0.used) > ($1.score, $1.used) }
        let matches = found.prefix(limit - 1).map(\.suggestion)
        // Return on a typed address opens it. For words, a strong match comes before a web search.
        if case .search = input, let best = found.first, best.score >= 1 { return [matches[0], .go(input)] + matches.dropFirst() }
        return [.go(input)] + matches
    }

    private static func recent(in workspace: Workspace, limit: Int) -> [Suggestion] {
        workspace.spaces.flatMap { space in (space.pinned + space.today).flatMap(\.tabs).map { ($0, space.name) } }
            .filter { $0.0.id != workspace.activeSpace.selectedTabID }
            .sorted { $0.0.lastActiveAt > $1.0.lastActiveAt }
            .prefix(limit).map { .tab($0.0, spaceName: $0.1) }
    }

    private static func score(_ tab: Tab, _ words: [String]) -> Double? {
        let title = match(tab.displayName.lowercased(), words)
        let host = (URL(string: tab.url)?.host() ?? "").replacing(/^www\./, with: "")
        let address = match(host.lowercased(), words).map { $0 * 0.95 }
        // Words may be split between the title and the address ("github issues").
        let both = match("\(tab.displayName) \(tab.url)".lowercased(), words).map { min($0, 1) * 0.6 }
        return [title, address, both].compactMap { $0 }.max()
    }

    /// Nil unless every word is there. Higher when a word starts the text or one of its words.
    private static func match(_ text: String, _ words: [String]) -> Double? {
        var total = 0.0
        for word in words {
            guard let range = text.range(of: word) else { return nil }
            if range.lowerBound == text.startIndex {
                total += 1.5
            } else if !text[text.index(before: range.lowerBound)].isLetter {
                total += 1
            } else {
                total += 0.4
            }
        }
        return total / Double(words.count)
    }
}
