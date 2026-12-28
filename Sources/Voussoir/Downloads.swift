import AppKit
import Observation
import VoussoirCore

/// The downloads a window lists, kept in a file when it has one.
@Observable
final class Downloads {
    @ObservationIgnored static var folder = URL.downloadsDirectory
    /// Places given to downloads that have not ended, in lowercase as the disk ignores case. Chromium's file only gets its
    /// name at the end.
    @ObservationIgnored private static var claimed: Set<String> = []
    private static func isTaken(_ file: URL) -> Bool {
        // Not fileExists, which misses a link to nowhere.
        claimed.contains(file.path.lowercased()) || (try? FileManager.default.attributesOfItem(atPath: file.path)) != nil
    }

    private var list: DownloadList
    @ObservationIgnored private let file: URL?

    init(file: URL?) {
        self.file = file
        list = file.map(DownloadList.init(contentsOf:)) ?? DownloadList()
    }

    var items: [Download] { list.items }
    var isRunning: Bool { items.contains(where: \.isRunning) }

    func update(_ download: Download) {
        if !download.isRunning { Self.release(download.file) }
        if list.update(download) { save() }
    }

    func remove(_ id: Download.ID) {
        // One that has ended gave its place back, and another can have it by now.
        if let download = items.first(where: { $0.id == id }), download.isRunning { Self.release(download.file) }
        list.remove(id)
        save()
    }

    func removeEnded() {
        list.removeEnded()
        save()
    }

    private func save() {
        guard let file else { return }
        do { try list.save(to: file) } catch { NSLog("Voussoir: could not save the downloads: \(error.localizedDescription)") }
    }

    /// A free place in the Downloads folder, held until its download ends.
    static func claim(_ name: String, in folder: URL = folder) -> URL {
        let file = DownloadList.place(name, in: folder, isTaken: isTaken)
        claimed.insert(file.path.lowercased())
        return file
    }

    static func release(_ file: URL) { claimed.remove(file.path.lowercased()) }

    /// Chromium asks for every download. `saveAs` is one the user wants to pick a place for.
    static func choosePlace(for name: String, saveAs: Bool, _ done: @escaping (String?) -> Void) {
        guard saveAs else { return done(claim(name).path) }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = (name as NSString).lastPathComponent
        panel.directoryURL = folder
        panel.begin { answer in
            guard answer == .OK, let file = panel.url else { return done(nil) }
            // The panel has asked about a file that exists, but can't know of one still on its way.
            if claimed.insert(file.path.lowercased()).inserted { return done(file.path) }
            done(claim(file.lastPathComponent, in: file.deletingLastPathComponent()).path)
        }
    }
}
