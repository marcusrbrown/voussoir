/// A window's full screen space among those of its display. macOS makes a new one, at the right end, when the app comes back.
public struct SpacePlace: Codable, Equatable, Sendable {
    public let name: String
    /// All of the display's spaces, from left to right.
    public let row: [String]

    public init(name: String, row: [String]) { (self.name, self.row) = (name, row) }
}

/// The order of macOS's spaces, each by its identifier, from left to right.
public enum SpaceOrder {
    /// Whether the spaces that are in both are in the same order.
    public static func agree(_ one: [String], _ other: [String]) -> Bool {
        let both = Set(one).intersection(other)
        return one.filter(both.contains) == other.filter(both.contains)
    }

    /// `now` with our own spaces back where they were in `old`: each to the right of the one that was on its left, as far as
    /// that is still there. One that `old` does not have stays.
    public static func restored(_ now: [String], from old: [String], own: Set<String>) -> [String] {
        let moved = old.filter { own.contains($0) && now.contains($0) }
        var order = now.filter { !moved.contains($0) }
        for id in moved {
            let at = old.firstIndex(of: id)!
            if let left = old[..<at].last(where: order.contains) {
                order.insert(id, at: order.firstIndex(of: left)! + 1)
            } else if let right = old[at...].dropFirst().first(where: order.contains) {
                order.insert(id, at: order.firstIndex(of: right)!)
            } else {
                order.append(id)
            }
        }
        return order
    }

    /// `now` with every window's space where the old one was.
    public static func restored(_ now: [String], windows: [(old: SpacePlace, now: String)]) -> [String] {
        // Those of one display were saved with the same row.
        var rows: [[String]] = []
        for window in windows where !rows.contains(window.old.row) { rows.append(window.old.row) }
        return rows.reduce(now) { order, row in
            // Split View puts two windows in one space.
            var new: [String: [String]] = [:], own: Set<String> = []
            for window in windows where window.old.row == row && own.insert(window.now).inserted { new[window.old.name, default: []].append(window.now) }
            return restored(order, from: row.flatMap { new[$0] ?? [$0] }, own: own)
        }
    }
}
