import AppKit
import CryptoKit
import Observation

/// Site icons on disk, so tabs that are not loaded still show one. Named by the MD5 of the page's address, as Arc names
/// its own, which lets an import copy them over.
@Observable
final class FaviconStore {
    @ObservationIgnored private let folder: URL
    @ObservationIgnored private var cache: [String: NSImage?] = [:]
    /// Views read this to notice a new icon.
    private var revision = 0

    init(folder: URL) {
        self.folder = folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    func icon(for url: String) -> NSImage? {
        _ = revision
        if let known = cache[url] { return known }
        let image = NSImage(contentsOf: file(for: url))
        cache[url] = .some(image)
        return image
    }

    func store(_ image: NSImage, for url: String) {
        guard !url.isEmpty else { return }
        cache[url] = .some(image)
        revision += 1
        guard let tiff = image.tiffRepresentation, let bitmap = NSBitmapImageRep(data: tiff),
              let png = bitmap.representation(using: .png, properties: [:]) else { return }
        try? png.write(to: file(for: url), options: .atomic)
    }

    /// Copies the icons Arc saved for these addresses. Never replaces one that is already here.
    func importIcons(from arcDirectory: URL, for urls: [String]) {
        let source = arcDirectory.appending(path: "SidebarItemsFaviconCache", directoryHint: .isDirectory)
        for url in Set(urls) {
            try? FileManager.default.copyItem(at: source.appending(path: name(for: url)), to: file(for: url))
        }
        cache.removeAll()
        revision += 1
    }

    private func file(for url: String) -> URL { folder.appending(path: name(for: url)) }

    private func name(for url: String) -> String {
        Insecure.MD5.hash(data: Data(url.utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
