import Foundation

/// What Chromium keeps per profile, changed while it is not running: at launch, before the engine starts.
public struct LoginStorage: Sendable {
    /// Files with encrypted values.
    static let encrypted = ["Cookies", "Extension Cookies", "Login Data", "Login Data For Account", "Web Data", "Account Web Data"]
    /// What an import brings: cookies, passwords, cards and form entries, history, site icons, and what sites stored.
    static let imported = ["Cookies", "Login Data", "Web Data", "History", "Favicons", "Local Storage", "IndexedDB"]
    /// SQLite's files beside a database belong to it.
    private static let companions = ["-journal", "-wal", "-shm"]

    let paths: AppPaths
    private var files: FileManager { .default }

    public init(paths: AppPaths) { self.paths = paths }

    /// Present once this data folder is encrypted with the Keychain's secret.
    private var marker: URL { paths.root.appending(path: "uses-keychain") }
    /// The move to the Keychain's secret, until every file is in place. Only means something once the marker is there.
    var migration: URL { paths.root.appending(path: "Moving to the Keychain", directoryHint: .isDirectory) }
    /// Complete and already encrypted for Voussoir. The next launch puts it in place.
    private var waiting: URL { paths.root.appending(path: "Waiting import", directoryHint: .isDirectory) }
    /// What the last import replaced.
    private var replaced: URL { paths.root.appending(path: "Replaced by import", directoryHint: .isDirectory) }

    public var usesKeychain: Bool { exists(marker) }

    /// Call before the engine starts. Finishes a waiting import, and moves the data to the Keychain's secret when
    /// `mayUseKeychain`. Once there it stays: Chromium drops logins it can't read.
    public func prepare(mayUseKeychain: Bool, secret: () throws -> String = LoginSecret.own) throws {
        guard !isInUse else { return }
        // Cut short before the marker, the originals are untouched: start over. After it, finish.
        if usesKeychain { try putInPlace(migration, keepingOld: false) } else { try remove(migration) }
        try putInPlace(waiting, keepingOld: true)
        guard mayUseKeychain, !usesKeychain else { return }
        try stageMigration(to: LoginKey(secret: try secret()))
        try Data().write(to: marker)
        // Copies under the public key must not stay behind.
        try putInPlace(migration, keepingOld: false)
    }

    func stageMigration(to key: LoginKey) throws {
        let profiles = try profileFolders(in: paths.engine)
        try stage(Self.encrypted, in: migration, from: paths.engine, profiles: Dictionary(uniqueKeysWithValues: profiles.map { ($0, $0) }), old: .mock, new: key)
    }

    /// Copies another Chromium's profiles for the next launch to put in place. `profiles` names, for each of
    /// Voussoir's folders, the one to copy.
    /// That browser must not be running.
    public func stageImport(from userData: URL, profiles: [String: String], key: LoginKey, ownSecret: () throws -> String = LoginSecret.own) throws {
        try stage(Self.imported, in: waiting, from: userData, profiles: profiles, old: key, new: usesKeychain ? LoginKey(secret: try ownSecret()) : .mock)
    }

    public struct WrongKey: LocalizedError {
        public var errorDescription: String? { "The Keychain's secret does not open these logins." }
    }

    private func stage(_ names: [String], in folder: URL, from source: URL, profiles: [String: String], old: LoginKey, new: LoginKey) throws {
        let partial = folder.appendingPathExtension("partial")
        try remove(partial)
        try makeFolder(partial)
        var count = LoginDatabase.Count()
        for (to, from) in profiles {
            let target = partial.appending(path: to, directoryHint: .isDirectory)
            try makeFolder(target)
            for name in names {
                for file in ([""] + Self.companions).map({ name + $0 }) where exists(source.appending(path: from).appending(path: file)) {
                    // A link copied as a link would lead back to the original.
                    try files.copyItem(at: source.appending(path: from).appending(path: file).resolvingSymlinksInPath(), to: target.appending(path: file))
                }
                let copy = target.appending(path: name)
                var isFolder: ObjCBool = false
                guard files.fileExists(atPath: copy.path, isDirectory: &isFolder), !isFolder.boolValue else { continue }
                let recoded = try LoginDatabase.recode(copy, from: old, to: new)
                count.changed += recoded.changed
                count.unreadable += recoded.unreadable
                // Their content is in the database now, which can then be moved in one step.
                for file in Self.companions { try remove(target.appending(path: name + file)) }
            }
        }
        // A wrong key still seems to open a few.
        if count.unreadable > count.changed {
            try remove(partial)
            throw WrongKey()
        }
        // What an earlier import replaced must be gone before this one can start replacing.
        if folder == waiting { try remove(replaced) }
        try remove(folder)
        try files.moveItem(at: partial, to: folder)
    }

    /// Moves staged files into place, each in one step, so a launch that is cut short leaves the rest for the next.
    private func putInPlace(_ folder: URL, keepingOld: Bool) throws {
        guard exists(folder) else { return }
        for profile in try files.contentsOfDirectory(atPath: folder.path) {
            let source = folder.appending(path: profile, directoryHint: .isDirectory)
            let target = paths.profile(profile), old = replaced.appending(path: profile, directoryHint: .isDirectory)
            try makeFolder(target)
            if keepingOld { try makeFolder(old) }
            for name in try files.contentsOfDirectory(atPath: source.path) {
                for file in ([""] + Self.companions).map({ name + $0 }) where exists(target.appending(path: file)) {
                    if keepingOld { try files.moveItem(at: target.appending(path: file), to: old.appending(path: file)) } else { try remove(target.appending(path: file)) }
                }
                try files.moveItem(at: source.appending(path: name), to: target.appending(path: name))
            }
        }
        try remove(folder)
    }

    /// Chromium's lock is a link named after its process.
    private var isInUse: Bool {
        guard let owner = try? files.destinationOfSymbolicLink(atPath: paths.engine.appending(path: "SingletonLock").path),
              let pid = owner.split(separator: "-").last.flatMap({ pid_t($0) }) else { return false }
        return kill(pid, 0) == 0
    }

    private func profileFolders(in folder: URL) throws -> [String] {
        guard exists(folder) else { return [] }
        return try files.contentsOfDirectory(atPath: folder.path).filter { profile in
            Self.encrypted.contains { exists(folder.appending(path: profile).appending(path: $0)) }
        }
    }

    private func exists(_ url: URL) -> Bool { files.fileExists(atPath: url.path) }
    private func remove(_ url: URL) throws { if exists(url) { try files.removeItem(at: url) } }
    private func makeFolder(_ url: URL) throws {
        try files.createDirectory(at: url, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }
}
