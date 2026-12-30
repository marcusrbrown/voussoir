import AppKit
import VoussoirCore

/// macOS's spaces. There is no public way to ask about them, or to move one.
enum Spaces {
    struct Display {
        let id: String
        /// From left to right.
        let spaces: [(id: UInt64, name: String)]
        var names: [String] { spaces.map(\.name) }
    }

    private static func symbol<T>(_ name: String, as type: T.Type) -> T? { dlsym(UnsafeMutableRawPointer(bitPattern: -2), name).map { unsafeBitCast($0, to: type) } }
    private static let connection = symbol("CGSMainConnectionID", as: (@convention(c) () -> Int32).self)?()
    private static let move = symbol("SLSMoveManagedSpaceToDisplayIndex", as: (@convention(c) (Int32, UInt64, CFString, Int32) -> Void).self)

    static var displays: [Display] {
        guard let connection, let all = symbol("CGSCopyManagedDisplaySpaces", as: (@convention(c) (Int32) -> Unmanaged<CFArray>?).self)?(connection)?.takeRetainedValue() as? [[String: Any]] else { return [] }
        return all.map { display in
            Display(id: display["Display Identifier"] as? String ?? "", spaces: (display["Spaces"] as? [[String: Any]] ?? []).compactMap { space in
                // The first desktop has an empty name.
                (space["id64"] as? NSNumber).map { ($0.uint64Value, space["uuid"] as? String ?? "") }
            })
        }
    }

    static func id(of window: NSWindow) -> UInt64? {
        // 7: on any space, in front or not.
        guard let connection, let found = symbol("CGSCopySpacesForWindows", as: (@convention(c) (Int32, Int32, CFArray) -> Unmanaged<CFArray>?).self)?(connection, 7, [window.windowNumber] as CFArray) else { return nil }
        return (found.takeRetainedValue() as? [NSNumber])?.first?.uint64Value
    }

    /// Where a full screen window is now.
    static func place(of window: NSWindow) -> SpacePlace? {
        guard let id = id(of: window) else { return nil }
        for display in displays {
            if let space = display.spaces.first(where: { $0.id == id }) { return SpacePlace(name: space.name, row: display.names) }
        }
        return nil
    }

    static var canArrange: Bool { connection != nil && move != nil }

    static func arrange(_ orders: [(display: Display, names: [String])]) {
        guard let connection, let move, !orders.isEmpty else { return }
        for (display, names) in orders {
            var now = display.names
            for (index, name) in names.enumerated() where now[index] != name {
                move(connection, display.spaces.first { $0.name == name }!.id, display.id as CFString, Int32(index))
                now.remove(at: now.firstIndex(of: name)!)
                now.insert(name, at: index)
            }
        }
        // Mission Control and ⌃→ follow the Dock's own copy of the order, which it makes when it starts. macOS starts it again.
        for dock in NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock") { kill(dock.processIdentifier, SIGTERM) }
    }
}
