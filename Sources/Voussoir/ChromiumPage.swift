import AppKit
import CraEngine
import Observation
import VoussoirCore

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
    private(set) var hasCrashed = false
    private(set) var hoveredLink = ""
    /// The link under the pointer or with the focus, also while the page is out of sight.
    @ObservationIgnored private var link = (url: "", isFocused: false)
    @ObservationIgnored private var hasShownSomething = false
    private(set) var findResult: (active: Int, count: Int)?

    let profileID: String
    @ObservationIgnored private(set) var browser: CraBrowser!
    @ObservationIgnored private var findSession = UUID()
    @ObservationIgnored private var devToolsWindow: NSWindow?
    @ObservationIgnored weak var delegate: PageDelegate?
    @ObservationIgnored private let isPopup: Bool
    /// Made out of sight, so its video waits until the page is shown.
    @ObservationIgnored private let isBehind: Bool
    @ObservationIgnored private var staysInChromium = false
    @ObservationIgnored private static let launch = UUID().uuidString
    /// Downloads under way, the list each is in, and the pages of its profile that closed meanwhile.
    @ObservationIgnored private static var downloading: [Download.ID: (number: UInt32, list: Downloads, store: String, closed: [ChromiumPage])] = [:]

    /// `profile` is the absolute path of a Chromium profile folder; nil is the default profile.
    /// A private page shares nothing with the profile, only with other private pages.
    /// A nil `url` makes a host for a popup the engine is about to open.
    init(url: String?, profile: URL?, isPrivate: Bool = false, isBehind: Bool = false, delegate: PageDelegate? = nil) {
        self.url = url ?? ""
        self.delegate = delegate
        isPopup = url == nil
        self.isBehind = isBehind
        profileID = profile?.lastPathComponent ?? "Default"
        super.init()
        browser = CraBrowser(
            frame: NSRect(x: 0, y: 0, width: 1024, height: 768), url: url, delegate: self,
            incognito: isPrivate, profilePath: profile?.path
        )
    }

    var view: NSView { browser.containerView }
    /// Whose cookies and downloads the page has.
    private var store: String { browser.isIncognito ? Self.privateStore : profileID }
    private static let privateStore = "Private"
    static var isDownloadingPrivately: Bool { downloading.values.contains { $0.store == privateStore } }

    /// The engine finds a download by its number alone, so one that shares it with another profile's can't be stopped.
    static func canStopDownloads(in list: Downloads) -> Bool {
        downloading.values.allSatisfy { download in download.list !== list || downloading.values.count { $0.number == download.number } == 1 }
    }

    /// Stops the downloads of a window that closes.
    static func stopDownloads(in list: Downloads) {
        guard canStopDownloads(in: list) else { return }
        for download in downloading.values where download.list === list { CraEngineRuntime.controlDownload(download.number, action: .cancel) }
    }

    func load(_ url: String) { browser.loadURL(url) }
    func reload(ignoringCache: Bool) { ignoringCache ? browser.reloadIgnoringCache() : browser.reload() }
    func stop() { browser.stopLoading() }
    func goBack() { browser.goBack() }
    func goForward() { browser.goForward() }
    func focus() { browser.setFocused(true) }
    func print() { browser.print() }
    func leaveFullscreen() { browser.exitFullscreen() }

    func close() {
        // Once its own page is gone, the engine reports a download through the page of its profile that had the focus last,
        // if that still exists.
        for (id, download) in Self.downloading where download.store == store {
            Self.downloading[id]!.closed.append(self)
            let key = NSApp.keyWindow
            browser.setFocused(true)
            if NSApp.keyWindow !== key { key?.makeKey() }
        }
        devToolsWindow?.close()
        browser.close()
    }

    func picture() async -> CGImage? {
        guard browser.pictureSize != .zero else { return nil }
        return await withCheckedContinuation { done in
            browser.copyPicture(in: NSRect(origin: .zero, size: browser.pictureSize), pixels: .zero) { done.resume(returning: $0?.copy()) }
        }
    }

    /// Chromium's zoom levels are powers of 1.2; 0 is 100 %.
    func zoom(by steps: Double?) { browser.setZoomLevel(steps.map { browser.zoomLevel() + $0 } ?? 0) }

    func toggleDevTools() { browser.hasDevTools ? browser.closeDevTools() : browser.showDevTools() }

    func find(_ text: String, forward: Bool, isNewSearch: Bool) {
        guard !text.isEmpty else { return stopFinding() }
        if isNewSearch { findSession = UUID() }
        browser.findText(text, forward: forward, matchCase: false, findNext: !isNewSearch, generation: findSession, quote: false)
    }

    func pointerLeft() { hoveredLink = "" }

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

    /// Every cookie of the page's profile, as Chromium tells them. Nil when it doesn't within three seconds. For `Session.copyLogin`
    /// only: these are logins.
    func allCookies() async -> [String: Any]? {
        var answer: [String: Any]?, isAsking = false
        for _ in 0..<60 where answer == nil {
            // A new page refuses until it is ready.
            if !isAsking {
                isAsking = true
                Task {
                    answer = try? await devTools("Network.getAllCookies", [:])
                    isAsking = false
                }
            }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return answer
    }

    func devTools(_ method: String, _ params: [String: Any]) async throws -> [String: Any] {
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

extension ChromiumPage {
    /// Tells pages when their process ends and when they have one again. Call once, before the first page.
    static func watchForCrashes() {
        guard CraEngineRuntime.responds(to: #selector(CraEngineRuntime.setPageEndedHandler(_:))) else { return }
        // A tab that an extension put to sleep ends too, with a normal exit, and loads again when it is shown.
        CraEngineRuntime.setPageEndedHandler { browser, ended, _ in
            (browser.delegate as? ChromiumPage)?.hasCrashed = !ended.isEmpty && ended != "normal exit"
        }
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

    func browser(_ browser: CraBrowser, requestsWindowWithURL url: String, kind: CraLinkWindow) {
        delegate?.page(self, opensWindow: url, kind == .incognito || browser.isIncognito ? .privately : kind == .new ? .new : .little)
    }

    /// The link that the user's last click or key was for, unless that asks for a tab, as with ⌘.
    private var usedLink: String {
        LastInput.hasCommand || LastInput.kind == .middleClick || LastInput.kind == .key && !link.isFocused ? "" : link.url
    }

    /// A Shift-click would open a window of its own, and other clicks can lead away from a pinned tab.
    func browser(_ browser: CraBrowser, opensPeekForURL url: String, shiftClick: Bool, newTab: Bool) -> Bool {
        guard shiftClick || delegate?.page(self, peeksAt: url, from: usedLink, newTab: newTab) == true else { return false }
        // From a glance it closes this page, which has to answer first.
        Task { delegate?.page(self, opensWindow: url, .glance) }
        return true
    }

    /// A page that holds on to the one it opens needs that itself, as for signing in.
    func browser(_ browser: CraBrowser, keepsOpenedPageForURL url: String) -> Bool { true }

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

    func browserStartsHidden(_ browser: CraBrowser) -> Bool { isBehind }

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

    func browser(_ browser: CraBrowser, didUpdateDownload info: CraDownloadInfo) {
        // Every profile counts its own from 1, and so do private pages.
        let id = "\(Self.launch) \(store) \(info.identifier)"
        guard let list = Self.downloading[id]?.list ?? delegate?.downloads else { return }
        let state: Download.State
        switch info.state {
        case .inProgress: state = .running(fraction: info.totalBytes > 0 ? Double(info.receivedBytes) / Double(info.totalBytes) : nil)
        case .complete: state = .done
        case .cancelled, .interrupted: state = .failed
        case .removed:
            Self.downloading[id] = nil
            return list.remove(id)
        @unknown default: return
        }
        // Before it has a place, as the page can close while the user picks one.
        if info.state == .inProgress, Self.downloading[id] == nil, !hasShownSomething { Task { delegate?.pageBecameDownload(self) } }
        if info.state != .inProgress { Self.downloading[id] = nil } else if Self.downloading[id] == nil { Self.downloading[id] = (info.identifier, list, store, []) }
        guard !info.fullPath.isEmpty else { return }
        list.update(Download(id: id, file: URL(fileURLWithPath: info.fullPath), source: info.url, profileID: profileID, state: state))
    }

    // Keys. Chrome keeps a few shortcuts from pages; every other key goes to the page first.
    func browser(_ browser: CraBrowser, handleKeyEvent event: NSEvent) -> Bool {
        Menus.isReserved(event) && NSApp.mainMenu?.performKeyEquivalent(with: event) == true
    }

    func browser(_ browser: CraBrowser, handleUnhandledKeyEvent event: NSEvent) -> Bool {
        if event.isPlainEscape, let glance = GlanceView.around(view) {
            glance.escape()
            return true
        }
        return NSApp.mainMenu?.performKeyEquivalent(with: event) == true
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

    func browser(_ browser: CraBrowser, didChangeCommittedLoad isCommitted: Bool) { if isCommitted { hasShownSomething = true } }
    func browser(_ browser: CraBrowser, didChangeStatusMessage message: String) {
        hoveredLink = message
        link = (message, LastInput.kind == .key && !LastInput.hasMoved)
    }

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
