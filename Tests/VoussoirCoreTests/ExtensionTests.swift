import Foundation
import Testing
@testable import VoussoirCore

private func manifest(_ codebase: String, app: String = UBlockOrigin.extensionID) -> Data {
    Data("""
        <?xml version="1.0"?><gupdate xmlns="http://www.google.com/update2/response" protocol="2.0">
        <app appid="\(app)"><updatecheck codebase="\(codebase)" version="1.0" /></app></gupdate>
        """.utf8)
}

@Test func takesOnlyUBlockOriginsOwnPackage() {
    let good = "https://github.com/gorhill/uBlock/releases/download/1.0/uBlock0_1.0.chromium.crx"
    #expect(UBlockOrigin.package(in: manifest(good))?.absoluteString == good)
    #expect(UBlockOrigin.package(in: manifest(good, app: "other")) == nil)
    for bad in [
        "http://github.com/gorhill/uBlock/releases/download/1.0/a.crx",
        "https://example.com/gorhill/uBlock/releases/download/1.0/a.crx",
        "https://github.com/gorhill/uBlock/releases/download/../../../other/a.crx",
        "https://github.com/gorhill/uBlock/releases/download/1.0/a.zip",
    ] { #expect(UBlockOrigin.package(in: manifest(bad)) == nil, "\(bad)") }
    #expect(UBlockOrigin.package(in: Data("<".utf8)) == nil)
}

@Test func listsExtensionsWithNamesAndIcons() throws {
    let profile = FileManager.default.temporaryDirectory.appending(path: "voussoir-\(UUID())", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: profile) }
    let locale = profile.appending(path: "Extensions/aaa/1.0/_locales/en")
    try FileManager.default.createDirectory(at: locale, withIntermediateDirectories: true)
    try Data(#"{"AppName": {"message": "Blocker"}}"#.utf8).write(to: locale.appending(path: "messages.json"))
    let json = """
        {"aaa": {"path": "aaa/1.0", "location": 1, "manifest": {"name": "__MSG_appName__", "action": {}, "icons": {"16": "a.png", "128": "b.png"}}},
         "bbb": {"path": "bbb/1.0", "location": 1, "disable_reasons": [1], "manifest": {"name": "Another", "icons": {"16": "../../../x.png"}}},
         "ccc": {"path": "/x/pdf", "location": 5, "manifest": {"name": "Built in"}},
         "ddd": {"path": "ddd/1.0", "location": 1, "manifest": {"name": "Colours", "theme": {}}},
         "eee": {"location": 1}}
        """
    let found = InstalledExtension.list(settings: json, profile: profile)
    #expect(found.map(\.name) == ["Another", "Blocker"])
    #expect(found.map(\.isEnabled) == [false, true])
    #expect(found.map(\.hasAction) == [false, true])
    #expect(found[1].icon?.lastPathComponent == "b.png")
    #expect(found[0].icon == nil)
    #expect(InstalledExtension.list(settings: "nonsense", profile: profile).isEmpty)
}
