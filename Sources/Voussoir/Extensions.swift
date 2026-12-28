import AppKit
import CraEngine
import Observation
import VoussoirCore

/// Chrome extensions, per profile: what is installed, their toolbar buttons, and uBlock Origin.
@Observable
final class Extensions {
    private(set) var installed: [Profile.ID: [InstalledExtension]] = [:]
    /// Why uBlock Origin could not be installed, until it can.
    private(set) var blockerProblem: String?

    @ObservationIgnored private let paths: AppPaths
    @ObservationIgnored private var blocksAds: Bool
    @ObservationIgnored private var package: Task<(file: URL, manifest: String), Error>?

    init(paths: AppPaths, blocksAds: Bool) {
        self.paths = paths
        self.blocksAds = blocksAds
        CraEngineRuntime.setExtensionSettingsChangeHandler { [weak self] in self?.reload() }
        CraEngineRuntime.setProfileLoadedHandler { [weak self] _ in self?.reload(); self?.updateBlocker() }
        reload()
        updateBlocker()
    }

    /// The default profile is nil to the engine.
    private func enginePath(_ id: Profile.ID) -> String? { id == Profile.defaultID ? nil : paths.profile(id).path }

    private var loadedProfiles: [Profile.ID] {
        let folders = (try? FileManager.default.contentsOfDirectory(atPath: paths.engine.path)) ?? []
        return folders.filter { ($0 == Profile.defaultID || $0.hasPrefix("Profile ")) && CraEngineRuntime.loadState(ofProfile: enginePath($0)) == 2 }
    }

    func reload() {
        for id in loadedProfiles {
            guard let settings = CraEngineRuntime.extensionSettings(forProfile: enginePath(id)) else { continue }
            let list = InstalledExtension.list(settings: settings, profile: paths.profile(id))
            if installed[id] != list { installed[id] = list }
        }
    }

    // MARK: uBlock Origin

    func setBlocksAds(_ on: Bool) {
        blocksAds = on
        updateBlocker()
    }

    /// Makes every loaded profile match the setting.
    private func updateBlocker() {
        for id in loadedProfiles {
            if let blocker = installed[id]?.first(where: { $0.id == UBlockOrigin.extensionID }) {
                if blocker.isEnabled != blocksAds {
                    CraEngineRuntime.setExtensionEnabled(blocker.id, enabled: blocksAds, profilePath: enginePath(id))
                }
            } else if blocksAds {
                Task { await installBlocker(in: id) }
            }
        }
    }

    private func installBlocker(in id: Profile.ID) async {
        do {
            let task = package ?? Task { try await Self.download() }
            package = task
            let (file, manifest) = try await task.value
            // The engine checks the package's signature against this ID.
            let problem: String? = await withCheckedContinuation { done in
                CraEngineRuntime.installPackage(file.path, extension: UBlockOrigin.extensionID, manifest: manifest, profilePath: enginePath(id)) {
                    done.resume(returning: $0)
                }
            }
            if let problem { throw Problem(message: problem) }
            blockerProblem = nil
            reload()
            if id == Profile.defaultID { allowBlockerInPrivate() }
        } catch {
            package = nil
            blockerProblem = (error as? Problem)?.message ?? error.localizedDescription
            NSLog("Voussoir: uBlock Origin was not installed: %@", "\(error)")
        }
    }

    /// Lets uBlock Origin work in private windows, which Chrome leaves to a switch on its extensions page. The profile
    /// remembers it. The extension starts again when it changes, so only then.
    func allowBlockerInPrivate() {
        guard blocksAds, installed[Profile.defaultID]?.contains(where: { $0.id == UBlockOrigin.extensionID }) == true else { return }
        let page = ChromiumPage(url: "chrome://extensions", profile: nil)
        Task {
            defer { page.close() }
            let allow = """
                (async () => {
                  const id = '\(UBlockOrigin.extensionID)', ours = chrome.developerPrivate;
                  if ((await ours.getExtensionInfo(id)).incognitoAccess.isActive) return 'was on';
                  await ours.updateExtensionConfiguration({ extensionId: id, incognitoAccess: true });
                  return (await ours.getExtensionInfo(id)).incognitoAccess.isActive ? 'on' : 'off';
                })()
                """
            var result: String?
            for _ in 0..<50 where result == nil {
                try? await Task.sleep(for: .milliseconds(100))
                result = try? await page.evaluate(allow) as? String
            }
            if result != "on", result != "was on" { NSLog("Voussoir: uBlock Origin does not run in private windows: %@", result ?? "no answer") }
        }
    }

    private struct Problem: Error { let message: String }

    private static func download() async throws -> (file: URL, manifest: String) {
        let session = URLSession(configuration: .ephemeral)
        func get(_ url: URL) async throws -> Data {
            let (data, response) = try await session.data(from: url)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            return data
        }
        guard let url = UBlockOrigin.package(in: try await get(UBlockOrigin.updateManifest)) else {
            throw Problem(message: "uBlock Origin's update address did not name one of its own packages.")
        }
        let file = FileManager.default.temporaryDirectory.appending(path: "voussoir-\(UUID()).crx")
        try await get(url).write(to: file)
        // The engine refuses a package that asks for more than this manifest, so read it from the package itself.
        let unzip = Process()
        let output = Pipe()
        unzip.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        unzip.arguments = ["-p", "-qq", file.path, "manifest.json"]
        unzip.standardOutput = output
        unzip.standardError = FileHandle.nullDevice
        try unzip.run()
        let manifest = String(decoding: output.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        guard !manifest.isEmpty else { throw Problem(message: "The downloaded uBlock Origin package can't be read.") }
        return (file, manifest)
    }

    // MARK: Buttons

    /// Presses an extension's toolbar button for a page. A popup it opens hangs from `anchor`, its top left on the screen.
    func press(_ extensionID: String, on page: ChromiumPage, anchor: NSPoint) async throws {
        let id = try await page.targetID()
        let targets = try await Self.call("Target.getTargets", ["filter": [["type": "tab"], ["type": "page"]]])["targetInfos"] as? [[String: Any]] ?? []
        // The engine presses the button for the profile's active tab, whichever of its tabs this names.
        guard let profile = targets.first(where: { $0["targetId"] as? String == id })?["browserContextId"] as? String,
              let target = targets.first(where: { $0["type"] as? String == "tab" && $0["browserContextId"] as? String == profile })?["targetId"]
        else { throw Problem(message: "The engine has no tab for this page.") }
        page.focus()
        let known = Set(NSApp.windows.filter(\.isVisible).map(\.windowNumber))
        _ = try await Self.call("Extensions.triggerAction", ["id": extensionID, "targetId": target])
        await Self.placePopup(notIn: known, over: page.view.window, at: anchor)
    }

    /// Chromium shows the popup under its own hidden window, once the popup's page has loaded.
    private static func placePopup(notIn known: Set<Int>, over parent: NSWindow?, at anchor: NSPoint) async {
        for _ in 0..<300 {
            if let popup = NSApp.windows.first(where: { $0.isVisible && !known.contains($0.windowNumber) && $0.holdsPage }) {
                let screen = (parent?.screen ?? NSScreen.main)?.visibleFrame ?? .infinite
                // It grows as its page lays out, so keep its corner in place for a while.
                for _ in 0..<100 where popup.isVisible {
                    let corner = NSPoint(
                        x: min(max(anchor.x, screen.minX), screen.maxX - popup.frame.width),
                        y: max(anchor.y, screen.minY + popup.frame.height))
                    if popup.frame.minX != corner.x || popup.frame.maxY != corner.y { popup.setFrameTopLeftPoint(corner) }
                    try? await Task.sleep(for: .milliseconds(10))
                }
                return
            }
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    private static func call(_ method: String, _ params: [String: Any]) async throws -> [String: Any] {
        let json = String(decoding: try JSONSerialization.data(withJSONObject: params), as: UTF8.self)
        let result: String = try await withCheckedThrowingContinuation { continuation in
            CraEngineRuntime.sendBrowserDevToolsMethod(method, params: json) { result, error in
                if let result { continuation.resume(returning: result) }
                else { continuation.resume(throwing: PageError.evaluation(error ?? "no result")) }
            }
        }
        return try JSONSerialization.jsonObject(with: Data(result.utf8)) as? [String: Any] ?? [:]
    }
}

extension NSWindow {
    /// Shows web content, as an extension's popup does and a tooltip does not.
    fileprivate var holdsPage: Bool {
        func search(_ view: NSView) -> Bool { view.className == "RenderWidgetHostViewCocoa" || view.subviews.contains(where: search) }
        return contentView.map(search) ?? false
    }
}
