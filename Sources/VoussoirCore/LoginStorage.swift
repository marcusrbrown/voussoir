import Foundation

/// What Chromium keeps per profile, changed while it is not running: at launch, before the engine starts.
public struct LoginStorage: Sendable {
    /// Files with encrypted values.
    static let encrypted = ["Cookies", "Extension Cookies", "Login Data", "Login Data For Account", "Web Data", "Account Web Data"]
    /// What an import brings: cookies, passwords, cards and form entries, history, site icons, and what sites stored.
    static let imported = ["Cookies", "Login Data", "Web Data", "History", "Favicons", "Local Storage", "IndexedDB"]
    /// SQLite's files beside a database belong to it.
    private static let companions = ["", "-journal", "-wal", "-shm"]

    let paths: AppPaths
    private var files: FileManager { .default }

    public init(paths: AppPaths) { self.paths = paths }

    /// Present once this data folder is encrypted with the Keychain's secret.
    private var marker: URL { paths.root.appending(path: "uses-keychain") }
    /// Complete and already encrypted for Voussoir. The next launch puts it in place.
    private var waiting: URL { paths.root.appending(path: "Waiting import", directoryHint: .isDirectory) }
    /// What the last import replaced.
    private var replaced: URL { paths.root.appending(path: "Replaced by import", directoryHint: .isDirectory) }

    public var usesKeychain: Bool { exists(marker) }

    /// Call before the engine starts. Finishes a waiting import, and moves the data to the Keychain's secret when
    /// `mayUseKeychain`. Once there it stays: Chromium drops logins it can't read.
    public func prepare(mayUseKeychain: Bool, secret: () throws -> String = LoginSecret.own) throws {
        guard !isInUse else { return }
        try finishImport(keepingOld: true)
        guard mayUseKeychain, !usesKeychain else { return }
        let key = LoginKey(secret: try secret())
        let profiles = try profileFolders(in: paths.engine)
        try stage(Self.encrypted, from: paths.engine, profiles: Dictionary(uniqueKeysWithValues: profiles.map { ($0, $0) }), old: .mock, new: key)
        try Data().write(to: marker)
        try finishImport(keepingOld: false)
    }

    /// Copies another Chromium's profiles for the next launch to put in place. `profiles` maps its folders to Voussoir's.
    /// That browser must not be running.
    public func stageImport(from userData: URL, profiles: [String: String], key: LoginKey, ownSecret: () throws -> String = LoginSecret.own) throws {
        try stage(Self.imported, from: userData, profiles: profiles, old: key, new: usesKeychain ? LoginKey(secret: try ownSecret()) : .mock)
    }

    public struct WrongKey: LocalizedError {
        public var errorDescription: String? { "The Keychain's secret does not open these logins." }
    }

    private func stage(_ names: [String], from source: URL, profiles: [String: String], old: LoginKey, new: LoginKey) throws {
        let partial = waiting.appendingPathExtension("partial")
        try remove(partial)
        try makeFolder(partial)
        var count = LoginDatabase.Count()
        for (from, to) in profiles.sorted(by: { $0.key < $1.key }) {
            let target = partial.appending(path: to, directoryHint: .isDirectory)
            // Two profiles can't become one.
            guard !exists(target) else { continue }
            try makeFolder(target)
            for name in names {
                for file in Self.companions.map({ name + $0 }) where exists(source.appending(path: from).appending(path: file)) {
                    try files.copyItem(at: source.appending(path: from).appending(path: file), to: target.appending(path: file))
                }
                guard Self.encrypted.contains(name), exists(target.appending(path: name)) else { continue }
                let recoded = try LoginDatabase.recode(target.appending(path: name), from: old, to: new)
                count.changed += recoded.changed
                count.unreadable += recoded.unreadable
            }
        }
        // A wrong key still seems to open a few.
        if count.unreadable > count.changed {
            try remove(partial)
            throw WrongKey()
        }
        try remove(waiting)
        try files.moveItem(at: partial, to: waiting)
    }

    /// Moves staged files into place, one at a time, so a launch that is cut short leaves the rest for the next.
    private func finishImport(keepingOld: Bool) throws {
        guard exists(waiting) else { return }
        for profile in try files.contentsOfDirectory(atPath: waiting.path) {
            let source = waiting.appending(path: profile, directoryHint: .isDirectory)
            let target = paths.profile(profile), old = replaced.appending(path: profile, directoryHint: .isDirectory)
            try makeFolder(target)
            if keepingOld { try makeFolder(old) }
            // A database comes after its companions: until it moves, this runs again for all of them.
            for name in Set(try files.contentsOfDirectory(atPath: source.path).map(Self.database)) where exists(source.appending(path: name)) {
                for file in Self.companions.map({ name + $0 }) where exists(target.appending(path: file)) {
                    try remove(old.appending(path: file))
                    if keepingOld { try files.moveItem(at: target.appending(path: file), to: old.appending(path: file)) } else { try remove(target.appending(path: file)) }
                }
                for file in Self.companions.reversed().map({ name + $0 }) where exists(source.appending(path: file)) {
                    try files.moveItem(at: source.appending(path: file), to: target.appending(path: file))
                }
            }
        }
        try remove(waiting)
    }

    private static func database(_ file: String) -> String {
        companions.dropFirst().first(where: file.hasSuffix).map { String(file.dropLast($0.count)) } ?? file
    }

    /// Chromium's lock is a link named after its process.
    private var isInUse: Bool {
        guard let owner = try? files.destinationOfSymbolicLink(atPath: paths.engine.appending(path: "SingletonLock").path),
              let pid = owner.split(separator: "-").last.flatMap({ pid_t($0) }) else { return false }
        return kill(pid, 0) == 0
    }

    private func profileFolders(in folder: URL) throws -> [String] {
        guard exists(folder) else { return [] }
        return try files.contentsOfDirectory(atPath: folder.path).filter { exists(folder.appending(path: $0).appending(path: "Cookies")) }
    }

    private func exists(_ url: URL) -> Bool { files.fileExists(atPath: url.path) }
    private func remove(_ url: URL) throws { if exists(url) { try files.removeItem(at: url) } }
    private func makeFolder(_ url: URL) throws {
        try files.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }
}
