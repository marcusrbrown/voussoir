import AppKit
import CraEngine
import VoussoirCore
import WebKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    let paths: AppPaths
    let logins: LoginStorage
    private var session: Session?
    private var agents: AgentServer?
    /// The normal window used last.
    var model: BrowserModel? { session?.current }
    private(set) var windows: [MainWindowController] = []
    /// Links that arrived before the engine was ready.
    private var waiting: [String] = []

    private static let arcDirectory = URL.applicationSupportDirectory.appending(path: "Arc", directoryHint: .isDirectory)

    init(paths: AppPaths, logins: LoginStorage) { (self.paths, self.logins) = (paths, logins) }

    // MARK: Windows

    /// The browser window the user was in last. Settings or a page's developer tools can be in front of it.
    private var front: MainWindowController? { lastPrivate ?? main }
    private var main: MainWindowController? { windows.first { $0.model === session?.current } }
    /// Nil once a normal window or a little one was in front after it.
    private weak var lastPrivate: MainWindowController?

    private var isComingForward = false
    func applicationWillBecomeActive(_ notification: Notification) { isComingForward = true }
    func applicationDidBecomeActive(_ notification: Notification) { isComingForward = false }

    @objc private func windowBecameMain(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        // While the app is only coming forward, macOS picks one for a moment.
        if NSApp.isActive, !isComingForward, !(window.delegate is LittleWindowController) { LittleWindowController.forgetCallers() }
        if let controller = privateWindows.first(where: { $0.window === window }) { return lastPrivate = controller }
        if let controller = windows.first(where: { $0.window === window }) { session?.use(controller.model) }
        else if !(window.delegate is LittleWindowController) { return }
        lastPrivate = nil
    }

    var frontWindow: NSWindow? { front?.window }
    var frontModel: BrowserModel? { front?.model }
    var mainWindow: NSWindow? { main?.window }

    /// Another window on the same tabs: as large as the one in front, or full screen like it, with nothing open yet.
    /// A link opens in a space of its profile.
    func openNewWindow(_ link: (url: String, profileID: Profile.ID)? = nil, inBackground: Bool = false) {
        guard let session, let front else { return }
        if let mainWindow, !mainWindow.isVisible, !mainWindow.isMiniaturized {
            // The last one was closed, and waits to be shown again.
            showMainWindow()
        } else {
            let model = BrowserModel(session.current.workspace.withNothingSelected(), in: session)
            model.isSidebarVisible = front.model.isSidebarVisible
            model.frame = front.model.frame?.cascaded(on: NSScreen.screens.map(\.visibleFrame))
            let controller = MainWindowController(model: model, app: self)
            windows.append(controller)
            show(controller, inFullScreen: front.model.isFullScreen, inBackground: inBackground)
        }
        if let link { session.current.open(link.url, using: link.profileID) } else { session.current.commandBar = .newTab }
    }

    private func show(_ controller: MainWindowController, inFullScreen: Bool, inBackground: Bool) {
        guard !inBackground else {
            controller.window?.orderBack(nil)
            return controller.model.isFullScreen = inFullScreen
        }
        controller.window?.makeKeyAndOrderFront(nil)
        if inFullScreen { Task { await controller.enterFullScreen() } }
    }

    func windowEnded(_ controller: MainWindowController) {
        guard controller.model.isPrivate else { return windows.removeAll { $0 === controller } }
        privateWindows.removeAll { $0 === controller }
        if lastPrivate === controller { lastPrivate = nil }
        guard privateWindows.isEmpty else { return }
        privateStore = nil
        privateSession.end()
    }

    private(set) var privateWindows: [MainWindowController] = []
    /// What the open private windows' WebKit pages share.
    private var privateStore: WKWebsiteDataStore?

    private let privateSession = PrivateSession()

    func openPrivateWindow(_ url: String? = nil, inBackground: Bool = false) {
        guard privateWindows.isEmpty else { return showPrivateWindow(url, inBackground: inBackground) }
        Task {
            if await privateSession.begin() { return showPrivateWindow(url, inBackground: inBackground) }
            report("A private window can't open", "The last one's sign-ins could not be cleared. They will be once Voussoir has quit.")
        }
    }

    private func showPrivateWindow(_ url: String?, inBackground: Bool) {
        guard let session, let front else { return }
        let store = privateStore ?? .nonPersistent()
        privateStore = store
        let model = BrowserModel(session.current.workspace.forPrivateWindow(), in: Session(privateFrom: session, store: store))
        model.isSidebarVisible = front.model.isSidebarVisible
        model.frame = front.model.frame?.cascaded(on: NSScreen.screens.map(\.visibleFrame))
        let controller = MainWindowController(model: model, app: self)
        privateWindows.append(controller)
        if let url { model.open(url) } else { model.commandBar = .newTab }
        show(controller, inFullScreen: front.model.isFullScreen, inBackground: inBackground)
        session.extensions.allowBlockerInPrivate()
    }

    /// The engine is up: load the workspace and show the window. Checks run in the background, behind other apps.
    func start(inBackground: Bool = false) {
        let loaded: WorkspaceFile.Loaded
        do { loaded = try WorkspaceFile(url: paths.workspace).load() } catch {
            // Starting empty here would later save over a file that may be fine.
            report("Voussoir can't read its saved tabs", "\(paths.workspace.path): \(error.localizedDescription)")
            return Engine.quit()
        }
        let (workspace, views) = if case .workspace(let saved, let windows) = loaded { (saved, windows) } else { (Workspace.fresh(), []) }
        ChromiumPage.watchForCrashes()
        LastInput.follow()
        let session = Session(paths: paths, blocksAds: workspace.blocksAds)
        self.session = session
        session.updater = Updater(source: .own, paths: paths)
        session.updater?.start { [weak session] in session?.windows.last?.workspace.preferences.updatesItself == true }
        session.openPrivately = { [weak self] in self?.openPrivateWindow($0) }
        session.openWindow = { [weak self] in self?.openNewWindow(($0, $1)) }
        for view in views.isEmpty ? [nil] : views.map(Optional.init) {
            windows.append(MainWindowController(model: BrowserModel(workspace, in: session, view: view), app: self))
        }
        agents = AgentServer(session: session, file: paths.agentSocket)
        Menus.install(app: self)
        NotificationCenter.default.addObserver(self, selector: #selector(windowBecameMain), name: NSWindow.didBecomeMainNotification, object: nil)
        CraEngineRuntime.setStrayPageHandler { [weak self] url, profile in
            // Only a private page has no profile.
            if let profile { self?.model?.open(url, using: profile) } else { self?.openPrivateWindow(url) }
        }
        CraEngineRuntime.setSaveAsDownloadDestinationHandler { _, name, saveAs, done in Downloads.choosePlace(for: name, saveAs: saveAs, done) }
        CraEngineRuntime.setRelaunchHandler { [weak self] urls in
            self?.showMainWindow()
            urls.forEach { self?.openExternal($0) }
        }
        if !inBackground { NSApp.setActivationPolicy(.regular) }
        // Showing one can make it the one in use.
        let last = main
        for (controller, view) in zip(windows, views) {
            if let place = view.place { controller.returnToPlace(place) }
            controller.oldPlace = view.spacePlace
        }
        if inBackground {
            windows.forEach { $0.window?.orderBack(nil) }
        } else {
            for controller in windows where !controller.model.isFullScreen { controller.window?.orderFront(nil) }
            // It has just been opened, so it does not wait for the app in front to give way.
            NSApp.activate(ignoringOtherApps: true)
            let fullScreen = windows.filter(\.model.isFullScreen)
            if fullScreen.isEmpty {
                last?.window?.makeKeyAndOrderFront(nil)
            } else {
                let opened = windows, input = UserInput()
                Task {
                    // One without a record of its place. One after another, as macOS refuses a second while it moves the first.
                    for controller in fullScreen where !controller.isInFullScreen { await controller.enterFullScreen() }
                    if let last { await bringForward(last, of: opened, since: input) }
                    rowsAtLaunch = Dictionary(Spaces.displays.map { ($0.id, $0.names) }) { first, _ in first }
                }
            }
        }
        waiting.forEach { openExternal($0, hasWaited: true) }
        waiting = []

        switch loaded {
        case .damaged(let kept): report("Your saved tabs could not be read", "Voussoir started empty and kept the old file at \(kept.path).")
        case .missing where FileManager.default.fileExists(atPath: Self.arcDirectory.appending(path: "StorableSidebar.json").path): importFromArc()
        default: break
        }
    }

    func showFrontWindow() { frontWindow?.makeKeyAndOrderFront(nil) }
    /// Leaves the window used last in front of the others a restart has opened. macOS goes to each full screen space once it
    /// has made it, so only then does it stay there.
    func bringForward(_ last: MainWindowController, of opened: [MainWindowController], since input: UserInput) async {
        var steady = 0
        for _ in 0..<6 where steady < 2 {
            try? await Task.sleep(for: .milliseconds(400))
            // The user has picked a window, closed this one, or is in one that has opened since.
            guard !input.hasCome, let window = last.window, window.isVisible, NSApp.keyWindow.map({ key in opened.contains { $0.window === key } }) ?? true else { return }
            if window.isKeyWindow, window.isOnActiveSpace { steady += 1; continue }
            steady = 0
            window.makeKeyAndOrderFront(nil)
        }
    }

    /// Each display's spaces after the start, by the display's identifier. Nil until macOS has finished with the windows.
    private(set) var rowsAtLaunch: [String: [String]]?

    /// The display's spaces with those of our full screen windows where they were before the last restart.
    private func oldRow(of display: Spaces.Display) -> [String] {
        SpaceOrder.restored(display.names, windows: windows.compactMap { controller in
            guard controller.isInFullScreen, let window = controller.window, let old = controller.oldPlace, let name = display.name(of: window) else { return nil }
            return (old, name)
        })
    }

    /// The displays where they are elsewhere now.
    private var oldOrders: [(display: Spaces.Display, names: [String])] {
        Spaces.displays.map { ($0, oldRow(of: $0)) }.filter { $0.display.names != $0.names }
    }

    /// For the saved file. The old order stays for as long as nobody has moved anything, so that it outlasts another restart: one for
    /// all windows, those opened since included.
    func placeToSave(of controller: MainWindowController) -> SpacePlace? {
        for display in Spaces.displays {
            guard let name = controller.window.flatMap(display.name) else { continue }
            let isUntouched = rowsAtLaunch.map { SpaceOrder.agree($0[display.id] ?? [], display.names) } ?? true
            return SpacePlace(name: name, row: isUntouched ? oldRow(of: display) : display.names)
        }
        return controller.oldPlace
    }

    var canRestoreOrder: Bool { Spaces.canArrange && !oldOrders.isEmpty }
    func restoreOrder() {
        Spaces.arrange(oldOrders)
        for controller in windows { controller.oldPlace = nil }
    }

    func showMainWindow() { mainWindow?.makeKeyAndOrderFront(nil) }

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
            model.session.save()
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

    /// `hasWaited`: the link has started the app.
    private func openExternal(_ url: String, hasWaited: Bool = false) {
        guard let model else { return waiting.append(url) }
        if model.route(url) { showMainWindow() } else { LittleWindowController.show(url, model: model, hasWaited: hasWaited) }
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

    /// Once Chromium has stopped.
    func finish() { session?.updater?.finish() }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        session?.save()
        session?.updater?.willQuit()
        guard ([session].compactMap { $0 } + privateWindows.map(\.model.session)).contains(where: \.downloads.isRunning) else { return .terminateNow }
        let alert = NSAlert()
        alert.messageText = "Quit while a download is running?"
        alert.informativeText = "It will stop."
        alert.addButton(withTitle: "Quit")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn ? .terminateNow : .terminateCancel
    }
}

/// What the user last did in any of our windows.
enum LastInput {
    enum Kind { case click, middleClick, key }

    private(set) static var kind = Kind.click
    private(set) static var hasCommand = false
    /// Whether the pointer has moved since.
    private(set) static var hasMoved = false
    private static var monitor: Any?

    static func follow() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .otherMouseDown, .keyDown, .mouseMoved]) { event in
            hasMoved = event.type == .mouseMoved
            guard !hasMoved else { return event }
            kind = event.type == .keyDown ? .key : event.type == .otherMouseDown ? .middleClick : .click
            hasCommand = event.modifierFlags.contains(.command)
            return event
        }
    }
}

/// Notices the user's first click or key in any of our windows.
final class UserInput {
    private(set) var hasCome = false
    private var monitor: Any?

    init() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown]) { [weak self] event in
            self?.hasCome = true
            return event
        }
    }

    isolated deinit { monitor.map(NSEvent.removeMonitor) }
}
