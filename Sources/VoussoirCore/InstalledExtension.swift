import Foundation

/// An extension as a Chromium profile's `extensions.settings` preference describes it.
public struct InstalledExtension: Equatable, Sendable, Identifiable {
    public let id: String
    public let name: String
    public let isEnabled: Bool
    /// It has a toolbar button.
    public let hasAction: Bool
    /// The largest icon file, if there is one.
    public let icon: URL?

    /// Everything the user can see in a profile, by name. `profile` is the profile's folder, which holds store installs.
    public static func list(settings json: String, profile: URL) -> [InstalledExtension] {
        guard let settings = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: [String: Any]] else { return [] }
        return settings.compactMap { id, entry in
            // Chromium's own parts have locations of their own (5 and 10).
            guard let path = entry["path"] as? String, ![5, 10].contains(entry["location"] as? Int ?? 0) else { return nil }
            let folder = path.hasPrefix("/")
                ? URL(fileURLWithPath: path, isDirectory: true)
                : profile.appending(path: "Extensions/\(path)", directoryHint: .isDirectory)
            // The preference leaves the manifest out for unpacked extensions.
            let manifest = entry["manifest"] as? [String: Any] ?? object(at: folder.appending(path: "manifest.json"))
            guard let manifest, manifest["theme"] == nil else { return nil }
            let isDisabled = (entry["disable_reasons"] as? [Any])?.isEmpty == false || (entry["disable_reasons"] as? Int ?? 0) != 0
            return InstalledExtension(
                id: id, name: name(manifest, folder: folder), isEnabled: !isDisabled && entry["state"] as? Int != 0,
                hasAction: manifest["action"] != nil || manifest["browser_action"] != nil, icon: icon(manifest, folder: folder))
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    private static func object(at url: URL) -> [String: Any]? {
        (try? Data(contentsOf: url)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
    }

    /// Names may point into the extension's translations: `__MSG_appName__`.
    private static func name(_ manifest: [String: Any], folder: URL) -> String {
        let name = manifest["name"] as? String ?? "Extension"
        guard name.hasPrefix("__MSG_"), name.hasSuffix("__") else { return name }
        let key = name.dropFirst(6).dropLast(2).lowercased()
        for locale in ["en", "en_US", manifest["default_locale"] as? String ?? "en"] {
            let messages = object(at: folder.appending(path: "_locales/\(locale)/messages.json")) ?? [:]
            if let found = messages.first(where: { $0.key.lowercased() == key })?.value as? [String: Any],
               let text = found["message"] as? String { return text }
        }
        return name
    }

    private static func icon(_ manifest: [String: Any], folder: URL) -> URL? {
        let icons = manifest["icons"] as? [String: String] ?? [:]
        guard let path = icons.max(by: { (Int($0.key) ?? 0) < (Int($1.key) ?? 0) })?.value else { return nil }
        let file = folder.appending(path: path).standardizedFileURL
        return file.path.hasPrefix(folder.standardizedFileURL.path) ? file : nil
    }
}
