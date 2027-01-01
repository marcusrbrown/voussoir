#if DEBUG
import AppKit
import CraEngine
import VoussoirCore

/// What scripts/check-app.sh asks for. In the environment, because AppKit and Chromium both open loose arguments as links.
struct CheckRequest {
    enum Kind: String { case engine, ui, peek, switcher, webKitLogins = "webkit-logins", accessibility, downloads, privateWindow = "private", windows, windowsAgain = "windows-again", fullScreen = "full-screen", fullScreenAgain = "full-screen-again", order = "window-order", orderAgain = "window-order-again", agents, acting = "agents-acting", blocker, streaming, loginSource = "login-source", logins, updates, updatesAgain = "updates-again" }
    let kind: Kind
    /// Where scripts/check-server.py answers.
    let origin: String
    /// For pictures; also holds the test extension.
    let folder: URL
    /// The data folder the login-source check left behind, for the logins check.
    let source: URL
    /// scripts/neighbor.swift, for the full screen check.
    let neighbor: String?
    /// For the check of updates: a repository in place of ours, and its only commit.
    let upstream: (repository: String, commit: String)

    init?(environment: [String: String] = ProcessInfo.processInfo.environment) {
        guard let kind = environment["VOUSSOIR_CHECK"].flatMap(Kind.init), let origin = environment["VOUSSOIR_CHECK_ORIGIN"],
              let folder = environment["VOUSSOIR_CHECK_FOLDER"] else { return nil }
        self.kind = kind
        self.origin = origin
        neighbor = environment["VOUSSOIR_CHECK_NEIGHBOR"]
        upstream = (environment["VOUSSOIR_CHECK_UPSTREAM"] ?? "", environment["VOUSSOIR_CHECK_COMMIT"] ?? "")
        self.folder = URL(fileURLWithPath: folder, isDirectory: true)
        source = URL(fileURLWithPath: environment["VOUSSOIR_CHECK_SOURCE"] ?? folder, isDirectory: true)
    }
}

/// Proves the pinned engine works under this app's own identity, then quits.
enum EngineCheck {
    private static var window: NSWindow?

    static func start(origin: String, paths: AppPaths) {
        let timeout = Task {
            try await Task.sleep(for: .seconds(30))
            print("FAIL stuck")
            exit(1)
        }
        Task {
            var failures = 0
            func report(_ name: String, _ passed: Bool, _ detail: Any?) {
                if !passed { failures += 1 }
                print("\(passed ? "PASS" : "FAIL") \(name): \(detail.map { "\($0)" } ?? "nil")")
            }
            do {
                print("INFO chromium \(CraEngineRuntime.chromiumVersion())")
                let first = ChromiumPage(url: "\(origin)/", profile: nil)
                show(first)
                await loaded(first)
                report("load", first.title == "Page home", first.title)
                let agent = try await first.evaluate("navigator.userAgent") as? String
                report("user agent has no embedder name", agent.map { !$0.contains("Cra/") && !$0.contains("Voussoir") } ?? false, agent)
                report("webdriver flag is off", try await first.evaluate("navigator.webdriver") as? Bool == false, nil)
                report("H.264 and AAC", try await first.evaluate(
                    "MediaSource.isTypeSupported('video/mp4; codecs=\"avc1.42E01E, mp4a.40.2\"')") as? Bool == true, nil)
                report("WebGL", try await first.evaluate("!!document.createElement('canvas').getContext('webgl2')") as? Bool == true, nil)
                report("painted", first.browser.pictureSize != .zero, first.browser.pictureSize)

                _ = try await first.evaluate("document.cookie = 'who=first; max-age=600'; localStorage.who = 'first'")
                let second = ChromiumPage(url: "\(origin)/", profile: paths.profile("Profile 1"))
                await loaded(second)
                let leaked = try await second.evaluate("document.cookie + (localStorage.who ?? '')") as? String
                report("profiles are separate", leaked == "", leaked)
                let same = ChromiumPage(url: "\(origin)/", profile: nil)
                await loaded(same)
                let shared = try await same.evaluate("document.cookie + ' ' + localStorage.who") as? String
                report("one profile is shared by its tabs", shared == "who=first first", shared)

                let host = PopupHost()
                first.delegate = host
                _ = try await first.evaluate("window.open('/next'); 0", asUser: true)
                if let popup = host.popup { await loaded(popup) }
                let opener = try await host.popup?.evaluate("location.pathname + ' ' + (opener !== null)") as? String
                report("a popup becomes a tab with its opener", opener == "/next true", opener)
            } catch {
                report("no error", false, error)
            }
            timeout.cancel()
            print("DONE failures=\(failures)")
            fflush(stdout)
            Engine.quit()
        }
    }

    private static func show(_ page: ChromiumPage) {
        let window = NSWindow(
            contentRect: NSRect(x: 80, y: 80, width: 900, height: 600), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        page.view.frame = window.contentView!.bounds
        page.view.autoresizingMask = [.width, .height]
        window.contentView!.addSubview(page.view)
        window.orderFrontRegardless()
        self.window = window
    }

    private static func loaded(_ page: Page) async {
        // The check's own time limit ends this if the page never loads.
        while page.title.isEmpty || page.isLoading { try? await Task.sleep(for: .milliseconds(20)) }
    }
}

private final class PopupHost: PageDelegate {
    var popup: ChromiumPage?

    func page(_ page: Page, popupFor url: String, inBackground: Bool) -> Page? {
        popup = ChromiumPage(url: nil, profile: nil)
        return popup
    }

    func pageDidChange(_ page: Page) {}
    func page(_ page: Page, didLoadFavicon image: NSImage) {}
    func page(_ page: Page, opensTab url: String, inBackground: Bool) {}
    func page(_ page: Page, peeksAt url: String, from link: String, newTab: Bool) -> Bool { false }
    func page(_ page: Page, fits url: String) -> Bool { true }
    func page(_ page: Page, handsOff url: String) {}
    func pageBecameDownload(_ page: Page) {}
    func pageDidClose(_ page: Page) {}
    var downloads: Downloads { Downloads(file: nil) }
    func page(_ page: Page, opensWindow url: String, _ kind: LinkWindow) {}
}
#endif
