import Foundation

/// Where Voussoir keeps its data. `VOUSSOIR_DATA_DIR` moves all of it, which tests use to stay off the real profile.
public struct AppPaths: Sendable {
    public let root: URL

    public init(root: URL) { self.root = root }

    public init(environment: [String: String] = ProcessInfo.processInfo.environment) {
        if let override = environment["VOUSSOIR_DATA_DIR"], !override.isEmpty {
            root = URL(fileURLWithPath: override, isDirectory: true)
        } else {
            root = URL.applicationSupportDirectory.appending(path: "Voussoir", directoryHint: .isDirectory)
        }
    }

    /// Makes the data folder, private to this user, and returns the paths with every symlink resolved. Chromium refuses
    /// a profile whose path is not literally inside its own data directory. (`resolvingSymlinksInPath` leaves /var alone.)
    public func prepared() throws -> AppPaths {
        try FileManager.default.createDirectory(
            at: engine, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        guard let real = realpath(root.path, nil) else { throw CocoaError(.fileNoSuchFile) }
        defer { free(real) }
        return AppPaths(root: URL(fileURLWithPath: String(cString: real), isDirectory: true))
    }

    /// Chromium's user data directory.
    public var engine: URL { root.appending(path: "Chromium", directoryHint: .isDirectory) }
    public var engineLog: URL { root.appending(path: "chromium.log") }
    /// A profile's folder, by its Chromium name ("Default", "Profile 1").
    public func profile(_ folder: String) -> URL { engine.appending(path: folder, directoryHint: .isDirectory) }
    public var workspace: URL { root.appending(path: "workspace.json") }
    /// Where `Voussoir --mcp` reaches the app.
    public var agentSocket: URL { root.appending(path: "agents.sock") }
    public var downloads: URL { root.appending(path: "downloads.json") }
}
