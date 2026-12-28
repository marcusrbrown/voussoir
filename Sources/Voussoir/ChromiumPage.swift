import AppKit
import CraEngine
import Observation

/// A page drawn by Chromium. The only type that talks to the engine's browser object.
@Observable
final class ChromiumPage: NSObject, Page {
    private(set) var title = ""
    private(set) var url: String
    private(set) var isLoading = false
    private(set) var progress = 0.0
    private(set) var canGoBack = false
    private(set) var canGoForward = false
    private(set) var isAudible = false
    private(set) var isFullscreen = false
    private(set) var findResult: (active: Int, count: Int)?

    let profileID: String
    @ObservationIgnored private(set) var browser: CraBrowser!
    @ObservationIgnored private var findSession = UUID()
    @ObservationIgnored private var devToolsWindow: NSWindow?
    @ObservationIgnored weak var delegate: PageDelegate?
    @ObservationIgnored private let isPopup: Bool
    @ObservationIgnored private var staysInChromium = false

    /// `profile` is the absolute path of a Chromium profile folder; nil is the default profile.
    /// A nil `url` makes a host for a popup the engine is about to open.
    init(url: String?, profile: URL?, delegate: PageDelegate? = nil) {
        self.url = url ?? ""
        self.delegate = delegate
        isPopup = url == nil
        profileID = profile?.lastPathComponent ?? "Default"
        super.init()
        browser = CraBrowser(
            frame: NSRect(x: 0, y: 0, width: 1024, height: 768), url: url, delegate: self,
            incognito: false, profilePath: profile?.path
        )
    }

    var view: NSView { browser.containerView }

    func load(_ url: String) { browser.loadURL(url) }
    func reload(ignoringCache: Bool) { ignoringCache ? browser.reloadIgnoringCache() : browser.reload() }
    func stop() { browser.stopLoading() }
    func goBack() { browser.goBack() }
    func goForward() { browser.goForward() }
    func focus() { browser.setFocused(true) }
    func print() { browser.print() }
    func leaveFullscreen() { browser.exitFullscreen() }

    func close() {
        devToolsWindow?.close()
        browser.close()
    }

    /// Chromium's zoom levels are powers of 1.2; 0 is 100 %.
    func zoom(by steps: Double?) { browser.setZoomLevel(steps.map { browser.zoomLevel() + $0 } ?? 0) }

    func toggleDevTools() { browser.hasDevTools ? browser.closeDevTools() : browser.showDevTools() }

    func find(_ text: String, forward: Bool, isNewSearch: Bool) {
        guard !text.isEmpty else { return stopFinding() }
        if isNewSearch { findSession = UUID() }
        browser.findText(text, forward: forward, matchCase: false, findNext: !isNewSearch, generation: findSession, quote: false)
    }

    func stopFinding() {
        findResult = nil
        browser.stopFinding(false)
    }

    /// The page's ID in the DevTools protocol.
    func targetID() async throws -> String? {
        (try await devTools("Target.getTargetInfo", [:])["targetInfo"] as? [String: Any])?["targetId"] as? String
    }

    func evaluate(_ expression: String, asUser: Bool) async throws -> Any? {
        let object = try await devTools("Runtime.evaluate", [
            "expression": expression, "returnByValue": true, "awaitPromise": true, "userGesture": asUser,
        ])
        if let details = object["exceptionDetails"] { throw PageError.evaluation("\(details)") }
        return (object["result"] as? [String: Any])?["value"]
    }

    private func devTools(_ method: String, _ params: [String: Any]) async throws -> [String: Any] {
        let params = String(decoding: try JSONSerialization.data(withJSONObject: params), as: UTF8.self)
        let json: String = try await withCheckedThrowingContinuation { continuation in
            browser.sendDevToolsMethod(method, params: params) { result, error in
                if let result { continuation.resume(returning: result) }
                else { continuation.resume(throwing: PageError.evaluation(error ?? "no result")) }
            }
        }
        return try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] ?? [:]
    }
}

extension ChromiumPage: CraBrowserDelegate {
    func browser(_ browser: CraBrowser, didChangeTitle title: String) {
        self.title = title
        delegate?.pageDidChange(self)
    }

    func browser(_ browser: CraBrowser, didChangeURL url: String) {
        self.url = url
        delegate?.pageDidChange(self)
        // The engine never asks about the first address of a popup.
        if isPopup, !staysInChromium, delegate?.page(self, fits: url) == false { leave(for: url, isStopped: false) }
    }

    func browser(_ browser: CraBrowser, didChangeLoading loading: Bool, canGoBack: Bool, canGoForward: Bool) {
        isLoading = loading
        self.canGoBack = canGoBack
        self.canGoForward = canGoForward
    }

    func browser(_ browser: CraBrowser, didChangeProgress progress: Double) { self.progress = progress }
    func browser(_ browser: CraBrowser, didChangeAudible audible: Bool) { isAudible = audible }
    func browser(_ browser: CraBrowser, didChangeFullscreen fullscreen: Bool) { isFullscreen = fullscreen }

    func browser(_ browser: CraBrowser, didFinishLoadingURL url: String, title: String, statusCode: Int) {}

    func browser(_ browser: CraBrowser, didLoadFavicon image: NSImage, forURL iconURL: String) {
        delegate?.page(self, didLoadFavicon: image)
    }

    func browser(_ browser: CraBrowser, requestsNewTabWithURL url: String, inBackground background: Bool) {
        delegate?.page(self, opensTab: url, inBackground: background)
    }

    func browser(_ browser: CraBrowser, popupHostForURL url: String, inBackground background: Bool) -> CraBrowser? {
        (delegate?.page(self, popupFor: url, inBackground: background) as? ChromiumPage)?.browser
    }

    func browser(_ browser: CraBrowser, handsOffNavigationToURL url: String, method: String) -> Bool {
        // A form's content can't move to another engine.
        guard method == "GET", !staysInChromium, delegate?.page(self, fits: url) == false else { return false }
        leave(for: url, isStopped: true)
        return true
    }

    /// Makes way for a page of the other engine, unless this is a window whose opener waits to hear from it, as for signing in.
    private func leave(for url: String, isStopped: Bool) {
        // The engine is in the middle of telling us, so this page can't go yet.
        Task {
            guard isPopup, (try? await evaluate("opener !== null")) as? Bool == true else { return delegate?.page(self, handsOff: url) ?? () }
            staysInChromium = true
            if isStopped { load(url) }
        }
    }

    func browserDidClose(_ browser: CraBrowser) {
        if browser.closedByPage { delegate?.pageDidClose(self) }
    }

    func browser(
        _ browser: CraBrowser, didFindMatches count: Int, activeMatch: Int, generation: UUID, quote: Bool, identifier: Int,
        finalUpdate: Bool
    ) {
        guard generation == findSession else { return }
        // -1 means unchanged.
        let last = findResult ?? (0, 0)
        findResult = (activeMatch < 0 ? last.active : activeMatch, count < 0 ? last.count : count)
    }

    func browser(_ browser: CraBrowser, didUpdateDownload download: CraDownloadInfo) {
        let state: Download.State? = switch download.state {
        case .inProgress: .running(fraction: download.totalBytes > 0 ? Double(download.receivedBytes) / Double(download.totalBytes) : nil)
        case .complete: .done
        case .cancelled, .interrupted: .failed
        default: nil
        }
        guard let state, !download.fullPath.isEmpty else { return }
        delegate?.page(self, didUpdate: Download(id: download.identifier, file: URL(fileURLWithPath: download.fullPath), state: state))
    }

    // Keys. Chrome keeps a few shortcuts from pages; every other key goes to the page first.
    func browser(_ browser: CraBrowser, handleKeyEvent event: NSEvent) -> Bool {
        Menus.isReserved(event) && NSApp.mainMenu?.performKeyEquivalent(with: event) == true
    }

    func browser(_ browser: CraBrowser, handleUnhandledKeyEvent event: NSEvent) -> Bool {
        NSApp.mainMenu?.performKeyEquivalent(with: event) == true
    }

    func browser(
        _ browser: CraBrowser, requestsPermissionForOrigin origin: String, kinds: UInt,
        completion: @escaping (Bool) -> Void
    ) {
        PermissionPrompt.ask(origin: origin, kinds: kinds, over: view.window, completion: completion)
    }

    // DevTools open in a window of their own.
    func devToolsHostView(for browser: CraBrowser) -> NSView? { nil }

    func browser(_ browser: CraBrowser, didCreateDevToolsView view: NSView) {
        let window = devToolsWindow ?? NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1000, height: 640),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.title = "DevTools"
        window.delegate = self
        view.frame = window.contentView!.bounds
        view.autoresizingMask = [.width, .height]
        window.contentView!.addSubview(view)
        window.center()
        window.makeKeyAndOrderFront(nil)
        devToolsWindow = window
    }

    func browserDidCloseDevTools(_ browser: CraBrowser) {
        devToolsWindow?.delegate = nil
        devToolsWindow?.close()
        devToolsWindow = nil
    }

    func browser(_ browser: CraBrowser, didChangeStatusMessage message: String) {}
    func browser(_ browser: CraBrowser, didReportThemeColor hex: String) {}
    func browser(_ browser: CraBrowser, didCreateHostWindow window: NSWindow) {}
    func browser(_ browser: CraBrowser, devToolsPageBounds bounds: NSRect) {}
    func browser(_ browser: CraBrowser, devToolsDocked docked: Bool) {}
    func browserDidReceiveFocus(_ browser: CraBrowser) {}
}

extension ChromiumPage: NSWindowDelegate {
    func windowWillClose(_ notification: Notification) { browser.closeDevTools() }
}

enum PermissionPrompt {
    /// The engine's bits, in its order.
    private static let names: [(bit: UInt, name: String)] = [
        (1, "use your camera"), (2, "use your microphone"), (4, "know your location"), (8, "show notifications"),
    ]

    static func ask(origin: String, kinds: UInt, over window: NSWindow?, completion: @escaping (Bool) -> Void) {
        let known = names.filter { kinds & $0.bit != 0 }.map(\.name)
        let alert = NSAlert()
        alert.messageText = "\(URL(string: origin)?.host() ?? origin) wants to \(known.isEmpty ? "use a protected feature" : known.formatted())"
        alert.addButton(withTitle: "Don't Allow")
        alert.addButton(withTitle: "Allow")
        guard let window else { return completion(false) }
        alert.beginSheetModal(for: window) { completion($0 == .alertSecondButtonReturn) }
    }
}
