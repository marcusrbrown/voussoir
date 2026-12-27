import AppKit
import CraEngine
import ObjectiveC
import VoussoirCore

/// NSApplication for the engine, which requires its own subclass. Info.plist names it as the principal class.
@objc(VoussoirApplication)
final class VoussoirApplication: CraApplication {}

/// Chromium's start and stop. The engine owns the run loop from `run` until the app quits.
enum Engine {
    /// Starts Chromium and blocks until quit. `onReady` runs once pages can be made.
    /// Returns false when Chromium did not start, which includes another running copy holding the same data folder.
    /// `extensions` are unpacked extension folders to load in every profile.
    static func run(paths: AppPaths, extensions: [URL] = [], onReady: @escaping () -> Void) -> Bool {
        keepChromeAppControllerOut()
        if !extensions.isEmpty {
            CraEngineRuntime.setExtensionPaths(extensions.map(\.path), profiles: extensions.map { _ in "*" }.joined(separator: ","))
        }
        let started = CraEngineRuntime.initialize(
            withCachePath: paths.engine.path,
            userAgentProduct: "",
            logPath: paths.engineLog.path,
            locale: nil,
            useChromeStyle: false,
            // An ad hoc signature changes on every build, so macOS would ask for Keychain access each time.
            useMockKeychain: true
        )
        guard started else { return false }
        var ready = false
        CraEngineRuntime.whenReady {
            ready = true
            onReady()
        }
        CraEngineRuntime.runMessageLoop()
        CraEngineRuntime.shutdown()
        return ready
    }

    static func quit() { CraEngineRuntime.closeAllBrowsersAndQuit() }

    /// Chrome's AppController replaces NSApp.delegate when anything first asks for it. Answering nil keeps ours in place.
    private static func keepChromeAppControllerOut() {
        guard let controller = NSClassFromString("AppController"),
              let method = class_getClassMethod(controller, NSSelectorFromString("sharedController")) else { return }
        let none: @convention(block) (AnyObject) -> AnyObject? = { _ in nil }
        method_setImplementation(method, imp_implementationWithBlock(none))
    }
}
