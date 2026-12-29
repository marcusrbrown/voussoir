import Foundation

/// The saved workspace. A file that cannot be read is kept beside the new one, never overwritten.
public struct WorkspaceFile: Sendable {
    private struct Stored: Codable {
        var version: Int
        var workspace: Workspace
    }

    /// Apart from the rest, so windows that can't be read never cost the tabs.
    private struct StoredWindows: Codable { var windows: [WindowView] }

    public enum Loaded: Equatable, Sendable {
        /// The windows are in the order they were used, the last one at the end. None in a file from before there were several.
        case workspace(Workspace, windows: [WindowView])
        /// No file yet.
        case missing
        /// Unreadable; moved to this URL.
        case damaged(URL)
    }

    public static let version = 1
    public let url: URL

    public init(url: URL) { self.url = url }

    public func load(now: Date = .now) throws -> Loaded {
        guard FileManager.default.fileExists(atPath: url.path) else { return .missing }
        let data = try Data(contentsOf: url)
        if let stored = try? JSONDecoder().decode(Stored.self, from: data), stored.version == Self.version,
           stored.workspace.isValid {
            return .workspace(stored.workspace, windows: (try? JSONDecoder().decode(StoredWindows.self, from: data))?.windows ?? [])
        }
        let kept = url.deletingPathExtension().appendingPathExtension("damaged-\(Int(now.timeIntervalSince1970)).json")
        try FileManager.default.moveItem(at: url, to: kept)
        return .damaged(kept)
    }

    public func save(_ workspace: Workspace, windows: [WindowView] = []) throws {
        struct Both: Encodable {
            let stored: Stored, windows: StoredWindows
            func encode(to encoder: Encoder) throws {
                try stored.encode(to: encoder)
                try windows.encode(to: encoder)
            }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let both = Both(stored: Stored(version: Self.version, workspace: workspace), windows: StoredWindows(windows: windows))
        try encoder.encode(both).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

extension Workspace {
    /// What the rest of the app relies on; decoding does not go through `init`.
    var isValid: Bool {
        !profiles.isEmpty && space(activeSpaceID) != nil && spaces.allSatisfy { profile($0.profileID) != nil }
    }
}
