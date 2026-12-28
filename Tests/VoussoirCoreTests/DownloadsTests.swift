import Foundation
import Testing
@testable import VoussoirCore

private func download(_ id: String, _ state: Download.State, source: String? = "https://example.com/a") -> Download {
    Download(id: id, file: URL(filePath: "/tmp/\(id)"), source: source, profileID: "Default", state: state)
}

@Test func downloadsComeBackAfterARestart() throws {
    let file = FileManager.default.temporaryDirectory.appending(path: "\(UUID()).json")
    defer { try? FileManager.default.removeItem(at: file) }
    var list = DownloadList()
    #expect(DownloadList(contentsOf: file) == list)
    _ = list.update(download("a", .done))
    _ = list.update(download("b", .running(fraction: 0.5)))
    try list.save(to: file)
    #expect(DownloadList(contentsOf: file).items == [download("b", .failed), download("a", .done)])
    #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o600)
    try Data("no".utf8).write(to: file)
    #expect(DownloadList(contentsOf: file) == DownloadList())
}

@Test func onlyBeginningsAndEndsAreSaved() {
    var list = DownloadList()
    let saves = [.running(fraction: nil), .running(fraction: 0.5), .done].map { list.update(download("a", $0)) }
    #expect(saves == [true, false, true])
    #expect(list.items.count == 1)
}

@Test func theListDropsItsOldestButNeverOneThatRuns() {
    var list = DownloadList()
    _ = list.update(download("running", .running(fraction: nil)))
    for number in 0..<DownloadList.limit { _ = list.update(download("\(number)", .done)) }
    #expect(list.items.count == DownloadList.limit)
    #expect(list.items.last?.id == "running" && !list.items.contains { $0.id == "0" })
    list.removeEnded()
    #expect(list.items.map(\.id) == ["running"])

    for number in 0...DownloadList.limit { _ = list.update(download("\(number)", .running(fraction: nil))) }
    #expect(list.items.count == DownloadList.limit + 2)
    for number in 0...DownloadList.limit { _ = list.update(download("\(number)", .done)) }
    #expect(list.items.count == DownloadList.limit && list.items.contains { $0.id == "running" })
}

@Test func onlyWebAddressesAreKeptAsSources() {
    #expect(download("a", .done, source: "data:text/plain,hello").source == nil)
    #expect(download("a", .done, source: "blob:https://example.com/1").source == nil)
    #expect(download("a", .done).source == "https://example.com/a")
}

@Test(arguments: [
    ("a.txt", "/d/a (2).txt"), ("b.txt", "/d/b.txt"), ("Sub/c.txt", "/d/c.txt"), ("../../a.zip", "/d/a.zip"), ("LICENSE", "/d/LICENSE (1)"), ("", "/d/download"),
])
func downloadsNeverTakeATakenPlace(name: String, path: String) {
    let taken = ["/d/a.txt", "/d/a (1).txt", "/d/LICENSE"]
    #expect(DownloadList.place(name, in: URL(filePath: "/d", directoryHint: .isDirectory)) { taken.contains($0.path) }.path == path)
}

@Test func gettingItAgainReplacesTheOneThatFailed() {
    var list = DownloadList()
    for item in [download("a", .failed), download("b", .done), download("c", .failed, source: "https://example.com/c"), download("d", .failed, source: nil)] { _ = list.update(item) }
    _ = list.update(download("again", .running(fraction: nil)))
    #expect(list.items.map(\.id) == ["again", "d", "c", "b"])
}
