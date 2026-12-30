import CoreGraphics
import Foundation

/// What one window shows of the workspace, and where the window is. All windows share the tabs.
public struct WindowView: Codable, Equatable, Sendable {
    public var spaceID: Space.ID
    public var selected: [Space.ID: Tab.ID]
    /// On the desktop, also while the window is full screen. Nil where there has been none yet.
    public var frame: CGRect?
    public var isFullScreen = false
    public var isSidebarVisible = true
    /// macOS's own record of the window's desktop or full screen space. Only in the saved file.
    public var place: Data?
    /// Of a full screen window. Only in the saved file, too.
    public var spacePlace: SpacePlace?

    /// How `workspace` is shown now.
    public init(_ workspace: Workspace) {
        spaceID = workspace.activeSpaceID
        selected = [:]
        for space in workspace.spaces { selected[space.id] = space.selectedTabID }
    }
}

extension CGRect {
    /// Where a window can be reached: here, or in the middle of the first screen when the one it was on is gone.
    public func reachable(on screens: [CGRect]) -> CGRect {
        // Enough of its top to drag it by. The y axis points up.
        let top = CGRect(x: minX, y: maxY - 40, width: width, height: 40)
        if screens.contains(where: { $0.intersection(top).width >= 100 && $0.intersection(top).height >= 20 }) { return self }
        guard let screen = screens.first else { return self }
        let size = CGSize(width: min(width, screen.width), height: min(height, screen.height))
        return CGRect(origin: CGPoint(x: screen.midX - size.width / 2, y: screen.midY - size.height / 2), size: size)
    }

    /// For another window of the same size: a little to the right and down, as far as its screen allows.
    public func cascaded(on screens: [CGRect]) -> CGRect {
        let moved = offsetBy(dx: 24, dy: -24)
        guard let screen = screens.first(where: { $0.contains(CGPoint(x: midX, y: midY)) }) else { return moved }
        return CGRect(x: max(min(moved.minX, screen.maxX - width), min(minX, screen.minX)), y: max(moved.minY, min(minY, screen.minY)), width: width, height: height)
    }
}

extension Workspace {
    /// The same tabs as a saved window showed them. What is gone by now is not selected.
    public func shown(in view: WindowView) -> Workspace {
        var new = self
        if space(view.spaceID) != nil { new.activeSpaceID = view.spaceID }
        for index in new.spaces.indices { new.spaces[index].selectedTabID = view.selected[spaces[index].id].flatMap { has($0, in: spaces[index]) ? $0 : nil } }
        return new
    }

    /// The same tabs in a window that had them as `old` until now. A selected tab that is gone gives way to its neighbor.
    public func shown(like old: Workspace) -> Workspace {
        var new = self
        if space(old.activeSpaceID) != nil { new.activeSpaceID = old.activeSpaceID }
        for index in new.spaces.indices {
            let now = spaces[index], before = old.space(now.id)
            guard let id = before?.selectedTabID, !has(id, in: now) else {
                new.spaces[index].selectedTabID = before?.selectedTabID
                continue
            }
            let row = before!.today.flatMap(\.tabs).map(\.id), left = now.today.flatMap(\.tabs).map(\.id)
            // As on closing it here: a pinned tab or favorite leaves nothing selected.
            new.spaces[index].selectedTabID = row.firstIndex(of: id).flatMap { at in
                row[(at + 1)...].first(where: left.contains) ?? row[..<at].last(where: left.contains)
            }
        }
        return new
    }

    /// For a new window: the space in use, with nothing open.
    public func withNothingSelected() -> Workspace {
        var new = self
        for index in new.spaces.indices { new.spaces[index].selectedTabID = nil }
        return new
    }

    /// Whether a space shows a tab: one of its own, or a favorite of its profile.
    private func has(_ id: Tab.ID, in space: Space) -> Bool {
        switch section(of: id) {
        case .pinned(let owner), .today(let owner): owner == space.id
        case .favorites(let profile): profile == space.profileID
        case nil: false
        }
    }
}
