import Foundation
import Testing
@testable import VoussoirCore

private func withFolder(_ body: (URL) throws -> Void) throws {
    let folder = FileManager.default.temporaryDirectory.appending(path: "voussoir-\(UUID())")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    try body(folder)
}

@Test func savesAndLoads() throws {
    try withFolder { folder in
        let file = WorkspaceFile(url: folder.appending(path: "workspace.json"))
        #expect(try file.load() == .missing)
        var workspace = Workspace.fresh()
        workspace.open("https://example.com", now: Date(timeIntervalSinceReferenceDate: 8e8))
        try file.save(workspace)
        #expect(try file.load() == .workspace(workspace, windows: []))
        let mode = try FileManager.default.attributesOfItem(atPath: file.url.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
    }
}

@Test func keepsADamagedFile() throws {
    try withFolder { folder in
        let file = WorkspaceFile(url: folder.appending(path: "workspace.json"))
        try Data("{".utf8).write(to: file.url)
        guard case .damaged(let kept) = try file.load() else { Issue.record("not reported"); return }
        #expect(try Data(contentsOf: kept) == Data("{".utf8))
        #expect(try file.load() == .missing)
    }
}
