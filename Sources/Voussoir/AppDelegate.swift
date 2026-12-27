import AppKit
import CraEngine
import VoussoirCore

final class AppDelegate: NSObject, NSApplicationDelegate {
    let paths: AppPaths
    private(set) var model: BrowserModel?
    private var controller: MainWindowController?
    /// Links that arrived before the engine was ready.
    private var waiting: [String] = []

    private static let arcDirectory = URL.applicationSupportDirectory.appending(path: "Arc", directoryHint: .isDirectory)

    init(paths: AppPaths) { self.paths = paths }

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
        CraEngineRuntime.setStrayPageHandler { [weak model] url, _ in model?.open(url) }
        CraEngineRuntime.setSaveAsDownloadDestinationHandler { _, name, asks, done in Self.chooseDestination(name, asks: asks, done) }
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
        alert.messageText = "Import your Arc sidebar?"
        alert.informativeText = """
            Found \(found.spaces) Spaces, \(found.tabs) tabs and \(found.folders) folders. \
            Arc's files are only read. Logins, passwords and history are not imported.
            """
        if !found.skipped.isEmpty {
            alert.informativeText += "\n\nCan't be imported: " + found.skipped.sorted { $0.key < $1.key }.map { "\($0.key) (\($0.value))" }.joined(separator: ", ")
        }
        alert.addButton(withTitle: "Import")
        alert.addButton(withTitle: "Not Now")
        alert.beginSheetModal(for: window) { response in
            guard response == .alertFirstButtonReturn else { return }
            Self.apply(result.workspace, from: Self.arcDirectory, to: model)
        }
    }

    static func apply(_ imported: Workspace, from arcDirectory: URL, to model: BrowserModel) {
        model.importWorkspace(imported)
        let tabs = imported.spaces.flatMap { $0.pinned + $0.today }.flatMap(\.tabs) + imported.profiles.flatMap(\.favorites)
        model.favicons.importIcons(from: arcDirectory, for: tabs.map(\.url))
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

    private static func chooseDestination(_ name: String, asks: Bool, _ done: @escaping (String?) -> Void) {
        let folder = URL.downloadsDirectory
        guard asks else { return done(unusedName(name, in: folder).path) }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = name
        panel.directoryURL = folder
        panel.begin { done($0 == .OK ? panel.url?.path : nil) }
    }

    /// "file.zip", then "file 2.zip", and so on.
    private static func unusedName(_ name: String, in folder: URL) -> URL {
        let file = folder.appending(path: name)
        let base = file.deletingPathExtension().lastPathComponent
        let names = sequence(first: 2) { $0 + 1 }.lazy.map {
            folder.appending(path: file.pathExtension.isEmpty ? "\(base) \($0)" : "\(base) \($0).\(file.pathExtension)")
        }
        let isFree = { (url: URL) in !FileManager.default.fileExists(atPath: url.path) }
        return isFree(file) ? file : names.first(where: isFree)!
    }

    // MARK: NSApplicationDelegate

    func application(_ application: NSApplication, open urls: [URL]) { urls.forEach { openExternal($0.absoluteString) } }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { showMainWindow() }
        return true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        model?.save()
        return .terminateNow
    }
}
