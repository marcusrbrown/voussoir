import Foundation
import Testing
import VoussoirCore

@Test func dataDirectoryOverrideMovesEverything() {
    let paths = AppPaths(environment: ["VOUSSOIR_DATA_DIR": "/tmp/v"])
    #expect(paths.workspace.path == "/tmp/v/workspace.json")
    #expect(paths.engine.path == "/tmp/v/Chromium")
}

@Test func preparedPathsAreRealAndPrivate() throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "voussoir-\(UUID())")
    defer { try? FileManager.default.removeItem(at: folder) }
    let link = FileManager.default.temporaryDirectory.appending(path: "voussoir-link-\(UUID())")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(at: link, withDestinationURL: folder)
    defer { try? FileManager.default.removeItem(at: link) }

    let paths = try AppPaths(root: link).prepared()

    #expect(paths.root.path.hasSuffix(folder.lastPathComponent))
    #expect(paths.root.path.hasPrefix("/private/var/"))
    let mode = try FileManager.default.attributesOfItem(atPath: paths.engine.path)[.posixPermissions] as? Int
    #expect(mode == 0o700)
}
