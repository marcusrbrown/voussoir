import Foundation
import SQLite3
import Testing
@testable import VoussoirCore

private let arcKey = LoginKey(secret: "arc"), ownKey = LoginKey(secret: "own")

/// A data folder and an Arc folder, both temporary.
private final class Fixture {
    let base = FileManager.default.temporaryDirectory.appending(path: "voussoir-logins-\(UUID().uuidString)", directoryHint: .isDirectory)
    var paths: AppPaths { AppPaths(root: base.appending(path: "data", directoryHint: .isDirectory)) }
    var storage: LoginStorage { LoginStorage(paths: paths) }
    var arc: URL { base.appending(path: "arc", directoryHint: .isDirectory) }

    deinit { try? FileManager.default.removeItem(at: base) }

    /// `inLog` leaves the rows in the file beside the database, for as long as the returned connection is open.
    @discardableResult
    func write(_ values: [String], key: LoginKey, to file: URL, inLog: Bool = false) throws -> OpaquePointer? {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        var db: OpaquePointer?
        defer { if !inLog { sqlite3_close(db) } }
        let rows = values.map { "('\($0)', x'\(key.encrypt(Data($0.utf8)).map { String(format: "%02x", $0) }.joined())')" }
        let sql = "CREATE TABLE cookies (name TEXT, encrypted_value BLOB); INSERT INTO cookies VALUES \(rows.joined(separator: ","))"
        #expect(sqlite3_open(file.path, &db) == SQLITE_OK && sqlite3_exec(db, (inLog ? "PRAGMA journal_mode = WAL; " : "") + sql, nil, nil, nil) == SQLITE_OK)
        return inLog ? db : nil
    }

    func read(_ file: URL, key: LoginKey) -> [String?] {
        var db: OpaquePointer?, statement: OpaquePointer?
        defer { sqlite3_finalize(statement); sqlite3_close(db) }
        sqlite3_open_v2(file.path, &db, SQLITE_OPEN_READONLY, nil)
        sqlite3_prepare_v2(db, "SELECT encrypted_value FROM cookies ORDER BY rowid", -1, &statement, nil)
        var values: [String?] = []
        while sqlite3_step(statement) == SQLITE_ROW {
            let blob = Data(bytes: sqlite3_column_blob(statement, 0), count: Int(sqlite3_column_bytes(statement, 0)))
            values.append(key.decrypt(blob).map { String(decoding: $0, as: UTF8.self) })
        }
        return values
    }
}

@Test func encryptsAsChromiumDoes() {
    // From `openssl enc -aes-128-cbc` with PBKDF2-SHA1 of "mock_password", salt "saltysalt", 1003 rounds, 16 spaces as IV.
    let known = Data("v10".utf8) + Data([0xe8, 0xbd, 0xac, 0xfe, 0x40, 0x9c, 0xd5, 0xa2, 0x3b, 0xa1, 0x79, 0x0f, 0xfc, 0x45, 0x64, 0x72])
    #expect(LoginKey.mock.encrypt(Data("voussoir".utf8)) == known)
    #expect(LoginKey.mock.decrypt(known) == Data("voussoir".utf8))
    #expect(LoginKey.mock.decrypt(LoginKey.mock.encrypt(Data())) == Data())
    #expect(LoginKey.mock.decrypt(Data("v10".utf8)) == nil)
    #expect(LoginKey.mock.decrypt(Data("plain text".utf8)) == nil)
}

@Test func movingToTheKeychainKeepsLogins() throws {
    let x = Fixture()
    let cookies = x.paths.profile("Default").appending(path: "Cookies")
    try x.write(["a", "b"], key: .mock, to: cookies)
    try x.storage.prepare(mayUseKeychain: false) { "own" }
    #expect(!x.storage.usesKeychain)
    #expect(x.read(cookies, key: .mock) == ["a", "b"])

    for _ in 0..<2 { try x.storage.prepare(mayUseKeychain: true) { "own" } }
    #expect(x.storage.usesKeychain)
    #expect(x.read(cookies, key: ownKey) == ["a", "b"])
    // Copies under the public key must not stay behind.
    #expect(try FileManager.default.contentsOfDirectory(atPath: x.paths.root.path).sorted() == ["Chromium", "uses-keychain"])

    // An unsigned build on the same folder keeps using the Keychain.
    try x.storage.prepare(mayUseKeychain: false) { "own" }
    #expect(x.storage.usesKeychain)
}

/// Both sides of the marker: `marked` is whether the launch that was cut short got to write it.
@Test(arguments: [false, true]) func aMoveCutShortFinishesOnTheNextLaunch(marked: Bool) throws {
    let x = Fixture()
    let cookies = x.paths.profile("Default").appending(path: "Cookies")
    try x.write(["a"], key: .mock, to: cookies)
    try x.storage.stageMigration(to: ownKey)
    if marked { try Data().write(to: x.paths.root.appending(path: "uses-keychain")) }

    try x.storage.prepare(mayUseKeychain: true) { "own" }
    #expect(x.storage.usesKeychain)
    #expect(x.read(cookies, key: ownKey) == ["a"])
    #expect(try FileManager.default.contentsOfDirectory(atPath: x.paths.root.path).sorted() == ["Chromium", "uses-keychain"])
}

@Test func aRefusedKeychainChangesNothing() throws {
    let x = Fixture()
    let cookies = x.paths.profile("Default").appending(path: "Cookies")
    try x.write(["a"], key: .mock, to: cookies)
    #expect(throws: KeychainError.self) { try x.storage.prepare(mayUseKeychain: true) { throw KeychainError(status: -128) } }
    #expect(!x.storage.usesKeychain)
    #expect(x.read(cookies, key: .mock) == ["a"])
}

@Test func anImportWaitsForTheNextLaunchAndKeepsWhatItReplaces() throws {
    let x = Fixture()
    let files = FileManager.default
    try x.storage.prepareEmpty()
    let cookies = x.paths.profile("Default").appending(path: "Cookies")
    try x.write(["mine"], key: ownKey, to: cookies)
    try x.write(["arc"], key: arcKey, to: x.arc.appending(path: "Default/Cookies"))
    try x.write(["job"], key: arcKey, to: x.arc.appending(path: "Profile 1/Cookies"))
    try files.createDirectory(at: x.arc.appending(path: "Default/Local Storage/leveldb"), withIntermediateDirectories: true)
    try Data("site".utf8).write(to: x.arc.appending(path: "Default/Local Storage/leveldb/1.log"))
    try Data("arc only".utf8).write(to: x.arc.appending(path: "Default/Preferences"))

    try x.storage.stageImport(from: x.arc, profiles: ["Default": "Default", "Profile 7": "Profile 1"], key: arcKey) { "own" }
    #expect(x.read(cookies, key: ownKey) == ["mine"])

    try x.storage.prepare(mayUseKeychain: true) { "own" }
    #expect(x.read(cookies, key: ownKey) == ["arc"])
    #expect(x.read(x.paths.profile("Profile 7").appending(path: "Cookies"), key: ownKey) == ["job"])
    #expect(try Data(contentsOf: x.paths.profile("Default").appending(path: "Local Storage/leveldb/1.log")) == Data("site".utf8))
    #expect(!files.fileExists(atPath: x.paths.profile("Default").appending(path: "Preferences").path))
    #expect(x.read(x.paths.root.appending(path: "Replaced by import/Default/Cookies"), key: ownKey) == ["mine"])
    #expect(x.read(x.arc.appending(path: "Default/Cookies"), key: arcKey) == ["arc"])
    #expect(!files.fileExists(atPath: x.paths.root.appending(path: "Waiting import").path))
}

@Test func theWrongSecretImportsNothing() throws {
    let x = Fixture()
    try x.storage.prepareEmpty()
    try x.write((0..<4).map { "cookie \($0)" }, key: arcKey, to: x.arc.appending(path: "Default/Cookies"))
    #expect(throws: LoginStorage.WrongKey.self) {
        try x.storage.stageImport(from: x.arc, profiles: ["Default": "Default"], key: LoginKey(secret: "other")) { "own" }
    }
    #expect(try FileManager.default.contentsOfDirectory(atPath: x.paths.root.path) == ["uses-keychain"])
}

/// Chromium can leave its last changes in a file beside the database.
@Test func anImportTakesChangesNotYetInTheDatabase() throws {
    let x = Fixture()
    try x.storage.prepareEmpty()
    let cookies = x.arc.appending(path: "Default/Cookies")
    let writer = try x.write(["late"], key: arcKey, to: cookies, inLog: true)
    defer { sqlite3_close(writer) }
    #expect(try Data(contentsOf: cookies.deletingLastPathComponent().appending(path: "Cookies-wal")).count > 0)

    try x.storage.stageImport(from: x.arc, profiles: ["Default": "Default"], key: arcKey) { "own" }
    #expect(try FileManager.default.contentsOfDirectory(atPath: x.paths.root.appending(path: "Waiting import/Default").path) == ["Cookies"])
    try x.storage.prepare(mayUseKeychain: true) { "own" }
    #expect(x.read(x.paths.profile("Default").appending(path: "Cookies"), key: ownKey) == ["late"])
}

@Test func anImportCutShortKeepsBothSides() throws {
    let x = Fixture()
    let files = FileManager.default
    try x.storage.prepareEmpty()
    let profile = x.paths.profile("Default"), replaced = x.paths.root.appending(path: "Replaced by import/Default")
    try x.write(["mine"], key: ownKey, to: profile.appending(path: "Cookies"))
    try Data("mine".utf8).write(to: profile.appending(path: "Cookies-journal"))
    try x.write(["arc"], key: arcKey, to: x.arc.appending(path: "Default/Cookies"))
    try x.storage.stageImport(from: x.arc, profiles: ["Default": "Default"], key: arcKey) { "own" }
    // The launch ended after its first move.
    try files.createDirectory(at: replaced, withIntermediateDirectories: true)
    try files.moveItem(at: profile.appending(path: "Cookies"), to: replaced.appending(path: "Cookies"))

    try x.storage.prepare(mayUseKeychain: true) { "own" }
    #expect(x.read(profile.appending(path: "Cookies"), key: ownKey) == ["arc"])
    #expect(!files.fileExists(atPath: profile.appending(path: "Cookies-journal").path))
    #expect(try Data(contentsOf: replaced.appending(path: "Cookies-journal")) == Data("mine".utf8))
    try files.removeItem(at: replaced.appending(path: "Cookies-journal"))
    #expect(x.read(replaced.appending(path: "Cookies"), key: ownKey) == ["mine"])
}

@Test func aSecondImportReplacesTheFirstOnesBackup() throws {
    let x = Fixture()
    let files = FileManager.default
    try x.storage.prepareEmpty()
    let cookies = x.paths.profile("Default").appending(path: "Cookies"), replaced = x.paths.root.appending(path: "Replaced by import")
    try x.write(["mine"], key: ownKey, to: cookies)
    for value in ["first", "second"] {
        try? files.removeItem(at: x.arc)
        try x.write([value], key: arcKey, to: x.arc.appending(path: "Default/Cookies"))
        try x.storage.stageImport(from: x.arc, profiles: ["Default": "Default"], key: arcKey) { "own" }
        #expect(!files.fileExists(atPath: replaced.path))
        try x.storage.prepare(mayUseKeychain: true) { "own" }
    }
    #expect(x.read(cookies, key: ownKey) == ["second"])
    #expect(x.read(replaced.appending(path: "Default/Cookies"), key: ownKey) == ["first"])
}

@Test func anImportNeverWritesThroughALink() throws {
    let x = Fixture()
    try x.storage.prepareEmpty()
    let original = x.base.appending(path: "elsewhere/Cookies")
    try x.write(["arc"], key: arcKey, to: original)
    try FileManager.default.createDirectory(at: x.arc.appending(path: "Default"), withIntermediateDirectories: true)
    try FileManager.default.createSymbolicLink(at: x.arc.appending(path: "Default/Cookies"), withDestinationURL: original)
    try x.storage.stageImport(from: x.arc, profiles: ["Default": "Default"], key: arcKey) { "own" }
    #expect(x.read(original, key: arcKey) == ["arc"])
}

@Test func aProfileWithOnlyPasswordsMovesToo() throws {
    let x = Fixture()
    let passwords = x.paths.profile("Profile 1").appending(path: "Login Data")
    try x.write(["a"], key: .mock, to: passwords)
    try x.storage.prepare(mayUseKeychain: true) { "own" }
    #expect(x.read(passwords, key: ownKey) == ["a"])
}

@Test func nothingMovesWhileChromiumRuns() throws {
    let x = Fixture()
    let cookies = x.paths.profile("Default").appending(path: "Cookies")
    try x.write(["a"], key: .mock, to: cookies)
    let lock = x.paths.engine.appending(path: "SingletonLock").path
    try FileManager.default.createSymbolicLink(atPath: lock, withDestinationPath: "my-mac.local-\(getpid())")
    try x.storage.prepare(mayUseKeychain: true) { "own" }
    #expect(!x.storage.usesKeychain)
    #expect(x.read(cookies, key: .mock) == ["a"])
}

private extension LoginStorage {
    /// A data folder that already uses the Keychain.
    func prepareEmpty() throws {
        try FileManager.default.createDirectory(at: paths.root, withIntermediateDirectories: true)
        try prepare(mayUseKeychain: true) { "own" }
    }
}
