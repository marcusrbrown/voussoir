import Foundation

/// A file a page saved, or is saving.
public struct Download: Identifiable, Codable, Equatable, Sendable {
    public enum State: Codable, Equatable, Sendable { case running(fraction: Double?), done, failed }
    /// Unique across profiles and launches, unlike the engines' own numbers.
    public let id: String
    public let file: URL
    /// Where to get it again. Nil for one that had no web address.
    public let source: String?
    public let profileID: Profile.ID
    public var state: State

    public init(id: String, file: URL, source: String?, profileID: Profile.ID, state: State) {
        self.id = id
        self.file = file
        self.source = source.flatMap { $0.hasPrefix("http://") || $0.hasPrefix("https://") ? $0 : nil }
        self.profileID = profileID
        self.state = state
    }

    public var isRunning: Bool { if case .running = state { true } else { false } }
}

/// The newest downloads, newest first.
public struct DownloadList: Equatable, Sendable {
    public private(set) var items: [Download] = []
    static let limit = 50

    public init() {}

    /// What an earlier launch saved. One that was still running then has stopped. A missing or damaged file is an empty list.
    public init(contentsOf file: URL) {
        guard let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode([Download].self, from: data) else { return }
        items = saved
        for index in items.indices where items[index].isRunning { items[index].state = .failed }
    }

    public func save(to file: URL) throws {
        try JSONEncoder().encode(items).write(to: file, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
    }

    /// Returns whether a download began or ended, which is worth saving. Progress is not.
    public mutating func update(_ download: Download) -> Bool {
        if let index = items.firstIndex(where: { $0.id == download.id }) {
            let wasRunning = items[index].isRunning
            items[index] = download
            return wasRunning != download.isRunning
        }
        // One that is got again takes the place of the one that failed.
        items.removeAll { $0.state == .failed && $0.source != nil && $0.source == download.source && $0.profileID == download.profileID }
        items.insert(download, at: 0)
        while items.count > Self.limit, let oldest = items.lastIndex(where: { !$0.isRunning }) { items.remove(at: oldest) }
        return true
    }

    public mutating func remove(_ id: Download.ID) { items.removeAll { $0.id == id } }
    public mutating func removeEnded() { items.removeAll { !$0.isRunning } }

    /// A place for `name` in `folder`, numbered when it is taken. An extension's name can have folders of its own.
    public static func place(_ name: String, in folder: URL, isTaken: (URL) -> Bool) -> URL {
        let parts = name.split(separator: "/").filter { $0 != "." && $0 != ".." }.map(String.init)
        let last = (parts.last ?? "download") as NSString
        let folder = parts.dropLast().reduce(folder) { $0.appending(path: $1, directoryHint: .isDirectory) }
        var file = folder.appending(path: last as String), number = 1
        while isTaken(file) {
            let numbered = "\(last.deletingPathExtension) (\(number))"
            file = folder.appending(path: last.pathExtension.isEmpty ? numbered : "\(numbered).\(last.pathExtension)")
            number += 1
        }
        return file
    }
}
