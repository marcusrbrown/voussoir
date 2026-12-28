import AppKit
import CraEngine
import VoussoirCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    let paths: AppPaths
    let logins: LoginStorage
    private(set) var model: BrowserModel?
    private var controller: MainWindowController?
    /// Links that arrived before the engine was ready.
    private var waiting: [String] = []

    private static let arcDirectory = URL.applicationSupportDirectory.appending(path: "Arc", directoryHint: .isDirectory)

    init(paths: AppPaths, logins: LoginStorage) { (self.paths, self.logins) = (paths, logins) }

    var mainWindow: NSWindow? { controller?.window }

    /// The engine is up: load the workspace and show the window. Checks run in the background, behind other apps.
    func start(inBackground: Bool = false) {
        let loaded: WorkspaceFile.Loaded
        do { loaded = try WorkspaceFile(url: paths.workspace).load() } catch {
            // Starting empty here would later save over a file that may be fine.
            report("Voussoir can't read its saved tabs", "\(paths.workspace.path): \(error.localizedDescription)")
            return Engine.quit()
        }
        let workspace = if case .workspace(let saved) = loaded { saved } else { Workspace.fresh() }
        let model = BrowserModel(workspace: workspace, paths: paths)
        self.model = model
        controller = MainWindowController(model: model)
        Menus.install(model: model, app: self)
        CraEngineRuntime.setStrayPageHandler { [weak model] url, profile in model?.open(url, using: profile ?? Profile.defaultID) }
        CraEngineRuntime.setSaveAsDownloadDestinationHandler { _, name, saveAs, done in Downloads.choosePlace(for: name, saveAs: saveAs, done) }
        CraEngineRuntime.setRelaunchHandler { [weak self] urls in
            self?.showMainWindow()
            urls.forEach { self?.openExternal($0) }
        }
        if inBackground {
            controller?.window?.orderBack(nil)
        } else {
            NSApp.setActivationPolicy(.regular)
            showMainWindow()
            NSApp.activate()
        }
        waiting.forEach(openExternal)
        waiting = []

        switch loaded {
        case .damaged(let kept): report("Your saved tabs could not be read", "Voussoir started empty and kept the old file at \(kept.path).")
        case .missing where FileManager.default.fileExists(atPath: Self.arcDirectory.appending(path: "StorableSidebar.json").path): importFromArc()
        default: break
        }
    }

    func showMainWindow() { controller?.window?.makeKeyAndOrderFront(nil) }

    func importFromArc() {
        guard let model, let window = mainWindow else { return }
        let result: ArcImport.Result
        do { result = try ArcImport.load(from: Self.arcDirectory) } catch {
            return report("Nothing to import from Arc", "\(error)")
        }
        let found = result.summary
        let alert = NSAlert()
        alert.messageText = "Import from Arc?"
        alert.informativeText = "Found \(found.spaces) Spaces, \(found.tabs) tabs and \(found.folders) folders. Arc's files are only read."
        if !found.skipped.isEmpty {
            alert.informativeText += "\n\nCan't be imported: " + found.skipped.sorted { $0.key < $1.key }.map { "\($0.key) (\($0.value))" }.joined(separator: ", ")
        }
        let withLogins = NSButton(checkboxWithTitle: "Bring logins, passwords, cards and history too", target: nil, action: nil)
        if logins.usesKeychain {
            alert.informativeText += """
                \n\nFor logins, macOS may ask for your Mac password twice, both times for “Arc Safe Storage”: once for the \
                key itself, and once because another developer's app made it. Voussoir then restarts. \
                They replace the logins, history and site data these Spaces have in Voussoir.
                """
            withLogins.state = .on
            alert.accessoryView = withLogins
        } else {
            alert.informativeText += "\n\nLogins stay behind: this copy of Voussoir is not signed, so it can't protect them."
        }
        alert.addButton(withTitle: "Import")
        alert.addButton(withTitle: "Not Now")
        alert.beginSheetModal(for: window) { [self] response in
            guard response == .alertFirstButtonReturn else { return }
            Self.apply(result, from: Self.arcDirectory, to: model)
            if logins.usesKeychain, withLogins.state == .on { importLogins(for: result.workspace, into: model) }
        }
    }

    /// Brings each imported space's profile over from Arc, then restarts to put them in place.
    private func importLogins(for imported: Workspace, into model: BrowserModel) {
        let title = "Your logins were not imported"
        let userData = Self.arcDirectory.appending(path: "User Data", directoryHint: .isDirectory)
        guard NSRunningApplication.runningApplications(withBundleIdentifier: "company.thebrowser.Browser").isEmpty else {
            return report(title, "Quit Arc first, then choose Import from Arc again.")
        }
        // A newer Chromium's files may not open in an older one.
        let version = (try? String(contentsOf: userData.appending(path: "Last Version"), encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard version.compare(CraEngineRuntime.chromiumVersion(), options: .numeric) != .orderedDescending else {
            return report(title, "Arc has a newer Chromium (\(version)) than Voussoir (\(CraEngineRuntime.chromiumVersion())).")
        }
        guard let profiles = model.workspace.profileSources(in: imported) else {
            return report(title, "Spaces from two Arc profiles share one profile in Voussoir, which would mix their logins. Delete those Spaces here, then import again.")
        }
        Task { [logins] in
            do {
                try await Task.detached { try logins.stageImport(from: userData, profiles: profiles, key: LoginKey(secret: LoginSecret.arc())) }.value
            } catch { return report(title, error.localizedDescription) }
            model.save()
            Engine.relaunch()
        }
    }

    static func apply(_ result: ArcImport.Result, from arcDirectory: URL, to model: BrowserModel) {
        model.importWorkspace(result.workspace)
        let tabs = result.workspace.spaces.flatMap { $0.pinned + $0.today }.flatMap(\.tabs) + result.workspace.profiles.flatMap(\.favorites)
        model.favicons.importIcons(tabs.compactMap { tab in result.icons[tab.id].map { (tab.url, arcDirectory.appending(path: $0)) } })
    }

    static var isDefaultBrowser: Bool {
        NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https://example.com")!)?.standardizedFileURL == Bundle.main.bundleURL.standardizedFileURL
    }

    func becomeDefaultBrowser() {
        NSWorkspace.shared.setDefaultApplication(at: Bundle.main.bundleURL, toOpenURLsWithScheme: "http") { error in
            guard let error else { return }
            Task { @MainActor in self.report("Voussoir is not the default browser", error.localizedDescription) }
        }
    }

    private func openExternal(_ url: String) {
        guard let model else { return waiting.append(url) }
        if model.route(url) { showMainWindow() } else { LittleWindowController.show(url, model: model) }
    }

    private func report(_ title: String, _ detail: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = detail
        alert.runModal()
    }

    // MARK: NSApplicationDelegate

    func application(_ application: NSApplication, open urls: [URL]) { urls.forEach { openExternal($0.absoluteString) } }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { showMainWindow() }
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        model?.save()
        guard model?.downloads.isRunning == true else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "Quit while a download is running?"
        alert.informativeText = "It will stop. You can start it again from the list of downloads."
        alert.addButton(withTitle: "Quit")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn ? .terminateNow : .terminateCancel
    }
}
