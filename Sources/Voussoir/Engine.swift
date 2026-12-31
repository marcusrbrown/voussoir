import AppKit
import CraEngine
import ObjectiveC
import VoussoirCore

/// NSApplication for the engine, which requires its own subclass. Info.plist names it as the principal class.
@objc(VoussoirApplication)
final class VoussoirApplication: CraApplication {}

/// Chromium's start and stop. The engine owns the run loop from `run` until the app quits.
enum Engine {
    /// How many pages Chromium still has.
    static var pageCount: Int { CraEngineRuntime.liveBrowserCount() }

    /// Starts Chromium and blocks until quit. `onReady` runs once pages can be made.
    /// Returns false when Chromium did not start, which includes another running copy holding the same data folder.
    /// `extensions` are unpacked extension folders to load in every profile.
    static func run(paths: AppPaths, useKeychain: Bool, extensions: [URL] = [], onReady: @escaping () -> Void) -> Bool {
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
            useMockKeychain: !useKeychain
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

    /// An ad hoc signature changes on every build, so macOS would ask for Keychain access each time. A team's does not.
    static var isSignedByTeam: Bool {
        var code: SecCode?, file: SecStaticCode?, info: CFDictionary?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code, SecCodeCopyStaticCode(code, [], &file) == errSecSuccess, let file,
              SecCodeCopySigningInformation(file, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess else { return false }
        return (info as? [CFString: Any])?[kSecCodeInfoTeamIdentifier] is String
    }

    /// Quits, and starts this app again once it is gone.
    static func relaunch() {
        openWhenGone()
        quit()
    }

    static func openWhenGone() {
        let waiter = Process()
        waiter.executableURL = URL(filePath: "/bin/sh")
        waiter.arguments = ["-c", "while kill -0 \"$0\" 2>/dev/null; do sleep 0.2; done; exec open \"$1\"", "\(getpid())", Bundle.main.bundlePath]
        try? waiter.run()
    }

    static func quit() { CraEngineRuntime.closeAllBrowsersAndQuit() }

    /// Chrome's AppController replaces NSApp.delegate when anything first asks for it. Answering nil keeps ours in place.
    private static func keepChromeAppControllerOut() {
        guard let controller = NSClassFromString("AppController"),
              let method = class_getClassMethod(controller, NSSelectorFromString("sharedController")) else { return }
        let none: @convention(block) (AnyObject) -> AnyObject? = { _ in nil }
        method_setImplementation(method, imp_implementationWithBlock(none))
    }

    /// Asks the whole browser, over the DevTools protocol.
    static func devTools(_ method: String, _ params: [String: Any]) async throws -> [String: Any] {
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
