import Foundation

/// The saved workspace. A file that cannot be read is kept beside the new one, never overwritten.
public struct WorkspaceFile: Sendable {
    private struct Stored: Codable {
        var version: Int
        var workspace: Workspace
    }

    public enum Loaded: Equatable, Sendable {
        case workspace(Workspace)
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
            return .workspace(stored.workspace)
        }
        let kept = url.deletingPathExtension().appendingPathExtension("damaged-\(Int(now.timeIntervalSince1970)).json")
        try FileManager.default.moveItem(at: url, to: kept)
        return .damaged(kept)
    }

    public func save(_ workspace: Workspace) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        try encoder.encode(Stored(version: Self.version, workspace: workspace)).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

extension Workspace {
    /// What the rest of the app relies on; decoding does not go through `init`.
    var isValid: Bool {
        !profiles.isEmpty && space(activeSpaceID) != nil && spaces.allSatisfy { profile($0.profileID) != nil }
    }
}
