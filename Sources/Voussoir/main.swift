import AppKit
import VoussoirCore

if CommandLine.arguments.dropFirst().first == "--mcp" { AgentCommand.run() }

// The engine's private DevTools pipe, which presses extension buttons, can only use descriptors 3 and 4. Hold them before
// anything else opens a file; the engine takes them over.
let null = open("/dev/null", O_RDWR | O_CLOEXEC)
for descriptor in [Int32(3), 4] where descriptor != null && fcntl(descriptor, F_GETFD) == -1 {
    dup2(null, descriptor)
    _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC)
}
setvbuf(stdout, nil, _IOLBF, 0)
let paths = try AppPaths().prepared()
#if DEBUG
let request = CheckRequest()
let extensions = request?.kind == .ui ? [request!.folder.appending(path: "extension")] : []
let mayUseKeychain = Engine.isSignedByTeam && request?.kind != .loginSource
#else
let extensions: [URL] = []
let mayUseKeychain = Engine.isSignedByTeam
#endif

let app = VoussoirApplication.shared
// Before the app comes forward, as a link can start it.
LittleWindowController.followApps()
let logins = LoginStorage(paths: paths)
do {
    try logins.prepare(mayUseKeychain: mayUseKeychain)
    #if DEBUG
    if request?.kind == .logins { try LoginCheck.importSource(request!, into: logins) }
    #endif
} catch {
    // Chromium drops logins it can't read, and would keep new ones unprotected. Not starting it leaves the next launch to try again.
    NSLog("Voussoir: could not prepare the saved logins: \(error.localizedDescription)")
    #if DEBUG
    if request != nil { exit(1) }
    #endif
    app.setActivationPolicy(.regular)
    app.activate()
    let alert = NSAlert()
    alert.messageText = "Voussoir can't open your saved logins"
    alert.informativeText = "\(error.localizedDescription)\n\nYour logins are still there. Open Voussoir again to retry."
    alert.addButton(withTitle: "Quit")
    alert.runModal()
    exit(1)
}

let delegate = AppDelegate(paths: paths, logins: logins)
app.delegate = delegate

let ran = Engine.run(paths: paths, useKeychain: logins.usesKeychain, extensions: extensions) {
    #if DEBUG
    switch request?.kind {
    case .engine: return EngineCheck.start(origin: request!.origin, paths: paths)
    case .loginSource, .logins: return LoginCheck.start(request!, paths: paths, logins: logins)
    case .ui, .peek, .switcher, .webKitLogins, .accessibility, .downloads, .privateWindow, .windows, .windowsAgain, .fullScreen, .fullScreenAgain, .order, .orderAgain, .agents, .acting, .blocker, .streaming, .updates, .updatesAgain:
        if ![.windowsAgain, .fullScreenAgain, .orderAgain, .updatesAgain].contains(request?.kind) { try! UICheck.prepare(paths, origin: request!.origin) }
        // WebKit keeps these outside the throwaway folder, and in use until the app is gone. The script removes them.
        for profile in ["Default", "Profile 1"] { print("STORE \(WebKitStores(paths: paths).id(for: profile))") }
        // Only a window in front can go full screen.
        delegate.start(inBackground: ![.fullScreen, .fullScreenAgain, .order, .orderAgain].contains(request?.kind))
        if request?.kind == .fullScreen { return WindowCheck.runFullScreen(request!, app: delegate) }
        if request?.kind == .order { return WindowCheck.runOrder(request!, app: delegate) }
        if request?.kind == .orderAgain { return WindowCheck.runOrderAgain(request!, app: delegate) }
        if request?.kind == .fullScreenAgain { return WindowCheck.runFullScreenAgain(request!, app: delegate) }
        if request?.kind == .updates { return UpdateCheck.run(request!, app: delegate, paths: paths) }
        if request?.kind == .updatesAgain { return UpdateCheck.runAgain(request!, app: delegate, paths: paths) }
        if request?.kind == .peek { return PeekCheck.run(request!, app: delegate) }
        if request?.kind == .switcher { return SwitcherCheck.run(request!, app: delegate) }
        if request?.kind == .webKitLogins { return WebKitLoginCheck.run(request!, app: delegate) }
        if request?.kind == .accessibility { return AccessibilityCheck.run(request!, app: delegate) }
        if request?.kind == .downloads { return DownloadCheck.run(request!, model: delegate.model!, paths: paths) }
        if request?.kind == .windows { return WindowCheck.run(request!, app: delegate) }
        if request?.kind == .agents { return AgentCheck.run(request!, app: delegate) }
        if request?.kind == .acting { return AgentCheck.runActing(request!, app: delegate) }
        if request?.kind == .windowsAgain { return WindowCheck.runAgain(request!, app: delegate) }
        if request?.kind == .privateWindow { return PrivateCheck.run(request!, app: delegate, model: delegate.model!, paths: paths) }
        if request?.kind == .blocker { return UICheck.runBlocker(app: delegate, model: delegate.model!, origin: request!.origin) }
        if request?.kind == .streaming { return UICheck.runStreaming(model: delegate.model!, origin: request!.origin) }
        return UICheck.run(app: delegate, model: delegate.model!, origin: request!.origin, folder: request!.folder)
    case nil: break
    }
    #endif
    delegate.start()
}
delegate.finish()
exit(ran ? 0 : 1)
