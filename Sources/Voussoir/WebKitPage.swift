import AppKit
import Observation
import VoussoirCore
import WebKit

/// A page drawn by WebKit, for sites whose protected video or music Chromium can't play. It has its own logins, which start as a
/// copy of Chromium's, and Chrome extensions don't reach it.
@Observable
final class WebKitPage: NSObject, Page {
    private(set) var title = ""
    private(set) var url: String
    private(set) var isLoading = false
    private(set) var progress = 0.0
    private(set) var canGoBack = false
    private(set) var canGoForward = false
    private(set) var isAudible = false
    let isFullscreen = false
    private(set) var hasCrashed = false
    private(set) var hoveredLink = ""
    private(set) var findResult: (active: Int, count: Int)?

    let profileID: String
    @ObservationIgnored weak var delegate: PageDelegate?
    /// Holds the web view, which a popup only gets once WebKit has made its configuration.
    @ObservationIgnored let view = NSView()
    @ObservationIgnored private(set) var web: WKWebView?
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    @ObservationIgnored private var zoomLevel = 0.0
    /// The address behind the error page on screen.
    @ObservationIgnored private var failedURL: String?

    /// Runs before the page goes to an address.
    @ObservationIgnored private let prepare: (String) async -> Void

    /// `store` holds the profile's cookies and site data. A nil `url` makes a host for a popup.
    init(url: String?, profileID: String, store: WKWebsiteDataStore, delegate: PageDelegate? = nil, prepare: @escaping (String) async -> Void) {
        self.url = url ?? ""
        self.profileID = profileID
        self.delegate = delegate
        self.prepare = prepare
        super.init()
        guard let url else { return }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = store
        makeWebView(configuration)
        load(url)
    }

    @discardableResult
    private func makeWebView(_ configuration: WKWebViewConfiguration) -> WKWebView {
        configuration.preferences.isElementFullscreenEnabled = true
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        // Off by default outside Safari, which leaves players' own Picture in Picture buttons dead.
        if configuration.preferences.responds(to: Selector(("_setAllowsPictureInPictureMediaPlayback:"))) {
            configuration.preferences.setValue(true, forKey: "allowsPictureInPictureMediaPlayback")
        }
        configuration.applicationNameForUserAgent = Self.safari
        let web = FocusedWebView(frame: view.bounds, configuration: configuration)
        web.autoresizingMask = [.width, .height]
        web.navigationDelegate = self
        web.uiDelegate = self
        web.allowsBackForwardNavigationGestures = true
        web.allowsMagnification = true
        web.isInspectable = true
        view.addSubview(web)
        self.web = web
        observe(web)
        return web
    }

    /// The services pick their protection by browser, and turn away ones they don't know.
    private static let safari: String = {
        let version = Bundle(path: "/Applications/Safari.app")?.infoDictionary?["CFBundleShortVersionString"] as? String
        return "Version/\((version ?? "18.0").split(separator: ".").prefix(2).joined(separator: ".")) Safari/605.1.15"
    }()

    private func observe(_ web: WKWebView) {
        func on<Value>(_ path: KeyPath<WKWebView, Value>, _ change: @escaping @MainActor (WebKitPage, WKWebView) -> Void) {
            observations.append(web.observe(path) { [weak self] web, _ in
                MainActor.assumeIsolated { if let self { change(self, web) } }
            })
        }
        on(\.title) { page, web in
            // Empty while the next page starts to load.
            guard let title = web.title, !title.isEmpty else { return }
            page.title = title
            page.delegate?.pageDidChange(page)
        }
        on(\.url) { page, web in
            guard let url = web.url?.absoluteString else { return }
            page.url = url
            page.delegate?.pageDidChange(page)
        }
        on(\.isLoading) { $0.isLoading = $1.isLoading }
        on(\.estimatedProgress) { $0.progress = $1.estimatedProgress }
        on(\.canGoBack) { $0.canGoBack = $1.canGoBack }
        on(\.canGoForward) { $0.canGoForward = $1.canGoForward }
        // WebKit tells only Safari, by a private name. Without it a playing tab has no speaker and can be archived.
        if web.responds(to: Selector((Self.playing))) { web.addObserver(self, forKeyPath: Self.playing, context: nil) }
    }

    private static let playing = "_isPlayingAudio"

    nonisolated override func observeValue(
        forKeyPath path: String?, of object: Any?, change: [NSKeyValueChangeKey: Any]?, context: UnsafeMutableRawPointer?
    ) {
        MainActor.assumeIsolated { isAudible = web?.value(forKey: Self.playing) as? Bool ?? false }
    }

    // MARK: Page

    func load(_ url: String) {
        guard let address = URL(string: url) else { return }
        failedURL = nil
        web?.load(URLRequest(url: address))
    }

    func reload(ignoringCache: Bool) {
        if let failedURL { load(failedURL) } else if ignoringCache { web?.reloadFromOrigin() } else { web?.reload() }
    }

    func stop() { web?.stopLoading() }
    func goBack() { web?.goBack() }
    func goForward() { web?.goForward() }
    func focus() { web?.window?.makeFirstResponder(web) }
    func leaveFullscreen() { web.map(MediaPresentations.close) }

    func print() {
        guard let web, let window = web.window else { return }
        let operation = web.printOperation(with: .shared)
        operation.view?.frame = web.bounds
        operation.runModal(for: window, delegate: nil, didRun: nil, contextInfo: nil)
    }

    func picture() async -> CGImage? {
        try? await web?.takeSnapshot(configuration: nil).cgImage(forProposedRect: nil, context: nil, hints: nil)
    }

    func close() {
        guard let web else { return }
        observations = []
        if web.responds(to: Selector((Self.playing))) { web.removeObserver(self, forKeyPath: Self.playing) }
        web.navigationDelegate = nil
        web.uiDelegate = nil
        web.stopLoading()
        web.pauseAllMediaPlayback()
        MediaPresentations.close(web)
        self.web = nil
        Task { [view] in
            // WebKit traps when a view goes while its own full screen is still opening or closing.
            for _ in 0..<50 where web.fullscreenState != .notInFullscreen { try? await Task.sleep(for: .milliseconds(100)) }
            web.removeFromSuperview()
            view.removeFromSuperview()
            // Otherwise the page, and its sound, goes on for as long as anything still holds the view.
            if web.responds(to: Selector(("_close"))) { web.perform(Selector(("_close"))) }
        }
    }

    func zoom(by steps: Double?) {
        zoomLevel = steps.map { zoomLevel + $0 } ?? 0
        web?.pageZoom = pow(1.2, zoomLevel)
    }

    func toggleDevTools() {
        guard let web, web.responds(to: Selector(("_inspector"))) else { return }
        _ = (web.value(forKey: "_inspector") as? NSObject)?.perform(Selector(("show")))
    }

    func find(_ text: String, forward: Bool, isNewSearch: Bool) {
        guard !text.isEmpty else { return stopFinding() }
        let configuration = WKFindConfiguration()
        configuration.backwards = !forward
        web?.find(text, configuration: configuration) { [weak self] result in
            // WebKit doesn't count them.
            self?.findResult = result.matchFound ? nil : (0, 0)
        }
    }

    func pointerLeft() { hoveredLink = "" }

    func stopFinding() { findResult = nil }

    /// WebKit always runs this as if the user had asked for it. What the user has not asked for stays out of reach of the
    /// page's own scripts, which could use that.
    func evaluate(_ expression: String, asUser: Bool) async throws -> Any? {
        try await web?.callAsyncJavaScript("return await (\(expression))", contentWorld: asUser ? .page : .defaultClient)
    }

    /// A file of up to a megabyte.
    private static func small(_ url: URL) async -> Data? {
        guard let (bytes, _) = try? await URLSession(configuration: .ephemeral).bytes(from: url) else { return nil }
        var data = Data()
        do {
            for try await byte in bytes {
                data.append(byte)
                if data.count > 1 << 20 { return nil }
            }
        } catch { return nil }
        return data
    }

    private func loadFavicon() async {
        let link = "return [...document.querySelectorAll('link[rel~=icon]')].map(l => l.href).pop() ?? new URL('/favicon.ico', location).href"
        let host = web?.url?.host()
        // Not among the page's own scripts, which could change what this does.
        guard let address = (try? await web?.callAsyncJavaScript(link, contentWorld: .defaultClient)) as? String, let icon = URL(string: address), ["http", "https"].contains(icon.scheme),
              let data = await Self.small(icon), let image = NSImage(data: data),
              host == web?.url?.host() else { return }
        delegate?.page(self, didLoadFavicon: image)
    }
}

// MARK: Navigation

extension WebKitPage: WKNavigationDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = action.request.url, let scheme = url.scheme?.lowercased() else { return .allow }
        if action.shouldPerformDownload { return .download }
        guard ["http", "https", "about", "blob", "data"].contains(scheme) else {
            // Another app's link, as in Spotify's "Open in Desktop app". Never one that Chromium refuses, and never without the user.
            if action.isByUser, Links.canOpenApp(scheme: scheme), webView.window?.attachedSheet == nil { Task { await openInApp(url) } }
            return .cancel
        }
        if action.opensAsTab, action.isShiftClick {
            // From a glance it closes this page, which has to answer first.
            Task { delegate?.page(self, opensWindow: url.absoluteString, .glance) }
            return .cancel
        }
        // WebKit counts buttons as bits; 4 is the middle one.
        if action.opensAsTab, action.modifierFlags.contains(.command) || action.buttonNumber == 4 {
            delegate?.page(self, opensTab: url.absoluteString, inBackground: !action.modifierFlags.contains(.shift))
            return .cancel
        }
        if action.isPlainClick, action.targetFrame?.isMainFrame == true, delegate?.page(self, peeksAt: url.absoluteString, from: url.absoluteString, newTab: false) == true {
            Task { delegate?.page(self, opensWindow: url.absoluteString, .glance) }
            return .cancel
        }
        if action.targetFrame?.isMainFrame == true { await prepare(url.absoluteString) }
        return .allow
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        let disposition = (response.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Disposition")?.lowercased() ?? ""
        return response.canShowMIMEType && !disposition.hasPrefix("attachment") ? .allow : .download
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        failedURL = nil
        hasCrashed = false
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        // A page without a title must not keep the last one's.
        title = webView.title ?? ""
        delegate?.pageDidChange(self)
        Task { await loadFavicon() }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { failed(error) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { failed(error) }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { hasCrashed = true }

    private func failed(_ error: Error) {
        let error = error as NSError
        // Cancelled, or turned into a download, is not a failure.
        guard error.domain == NSURLErrorDomain, error.code != NSURLErrorCancelled else { return }
        let address = error.userInfo[NSURLErrorFailingURLErrorKey] as? URL ?? URL(string: url)
        guard let address, let message = CFXMLCreateStringByEscapingEntities(nil, error.localizedDescription as CFString, nil) else { return }
        web?.loadSimulatedRequest(URLRequest(url: address), responseHTML: """
            <!doctype html><meta name="color-scheme" content="light dark"><title>Can't open this page</title>
            <body style="font: 16px system-ui; margin: 20vh auto; max-width: 480px"><h2>Can't open this page</h2><p>\(message)</p>
            """)
        failedURL = address.absoluteString
    }

    private func openInApp(_ url: URL) async {
        guard let app = NSWorkspace.shared.urlForApplication(toOpen: url) else { return }
        let name = FileManager.default.displayName(atPath: app.path)
        if await ask("Open this link in \(name)?", from: web?.url?.host(), button: "Open") { NSWorkspace.shared.open(url) }
    }
}

// MARK: Popups and dialogs

extension WebKitPage: WKUIDelegate {
    func webView(
        _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        let url = action.request.url?.absoluteString ?? ""
        if action.opensAsTab, action.isShiftClick {
            Task { delegate?.page(self, opensWindow: url, .glance) }
            return nil
        }
        if action.isPlainClick, delegate?.page(self, peeksAt: url, from: url, newTab: true) == true {
            Task { delegate?.page(self, opensWindow: url, .glance) }
            return nil
        }
        if action.opensAsTab {
            delegate?.page(self, opensTab: url, inBackground: action.modifierFlags.contains(.command) && !action.modifierFlags.contains(.shift))
            return nil
        }
        // WebKit loads the address itself, into a view made with this configuration.
        return (delegate?.page(self, popupFor: url, inBackground: false) as? WebKitPage)?.makeWebView(configuration)
    }

    func webViewDidClose(_ webView: WKWebView) { delegate?.pageDidClose(self) }

    /// WebKit tells only Safari, by a private name.
    @objc(_webView:mouseDidMoveOverElement:withFlags:userInfo:)
    func webView(_ webView: WKWebView, pointerMovedOver element: NSObject, flags: UInt, userInfo: Any?) {
        guard element.responds(to: Selector(("absoluteLinkURL"))) else { return }
        let link = (element.value(forKey: "absoluteLinkURL") as? URL)?.absoluteString ?? ""
        if link != hoveredLink { hoveredLink = link }
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async {
        _ = await ask(message, from: frame.securityOrigin.host, button: "OK", canCancel: false)
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String, initiatedByFrame frame: WKFrameInfo) async -> Bool {
        await ask(message, from: frame.securityOrigin.host, button: "OK")
    }

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters, initiatedByFrame frame: WKFrameInfo) async -> [URL]? {
        guard let window = webView.window else { return nil }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = parameters.allowsDirectories
        return await panel.beginSheetModal(for: window) == .OK ? panel.urls : nil
    }

    fileprivate func ask(_ message: String, from host: String?, button: String, canCancel: Bool = true) async -> Bool {
        guard let window = web?.window else { return false }
        let alert = NSAlert()
        alert.messageText = host ?? "This page"
        alert.informativeText = message
        alert.addButton(withTitle: button)
        if canCancel { alert.addButton(withTitle: "Cancel") }
        return await alert.beginSheetModal(for: window) == .alertFirstButtonReturn
    }
}

extension WKNavigationAction {
    /// A link to an address that means the same in any page, unlike a blob, which only its own page can read.
    fileprivate var opensAsTab: Bool { navigationType == .linkActivated && ["http", "https"].contains(request.url?.scheme?.lowercased()) }

    /// With ⌘ as well it is for a tab in front.
    fileprivate var isShiftClick: Bool { buttonNumber != 4 && modifierFlags.intersection([.shift, .command, .option]) == .shift }

    fileprivate var isPlainClick: Bool { opensAsTab && isByUser && buttonNumber != 4 && !modifierFlags.contains(.command) }

    /// Scripts can click links too. Only WebKit's private word for it tells them from the user.
    fileprivate var isByUser: Bool { responds(to: Selector(("_isUserInitiated"))) && value(forKey: "_isUserInitiated") as? Bool == true }
}

// MARK: Downloads

extension WebKitPage {
    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        DownloadFollower.follow(download, of: self)
    }

    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        DownloadFollower.follow(download, of: self)
    }
}

/// Reports one download until it ends, which can be after its page has closed.
final class DownloadFollower: NSObject, WKDownloadDelegate {
    private static var running: [ObjectIdentifier: DownloadFollower] = [:]

    private let download: WKDownload
    private let page: WebKitPage
    private let list: Downloads?
    private var item: Download?
    /// Where the file is until it is complete, in a folder of its own.
    private let partial = FileManager.default.temporaryDirectory.appending(path: "voussoir-\(UUID())", directoryHint: .isDirectory).appending(path: "download")

    private init(_ download: WKDownload, page: WebKitPage) {
        self.download = download
        self.page = page
        list = page.delegate?.downloads
    }

    static func follow(_ download: WKDownload, of page: WebKitPage) {
        let follower = DownloadFollower(download, page: page)
        running[ObjectIdentifier(download)] = follower
        download.delegate = follower
    }

    /// Stops the downloads of a window that closes.
    static func stopDownloads(in list: Downloads) {
        for follower in running.values where follower.list === list {
            follower.download.cancel { _ in follower.end(follower.download, .failed) }
        }
    }

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String) async -> URL? {
        let name = URL(filePath: suggestedFilename).lastPathComponent
        // Always, because WebKit does not say whether the user or a script started it.
        let isWanted = await page.ask("Download “\(name)”?", from: response.url?.host(), button: "Download")
        if page.web?.backForwardList.currentItem == nil { page.delegate?.pageBecameDownload(page) }
        guard isWanted else { return nil }
        let file = Downloads.claim(name)
        item = Download(
            id: UUID().uuidString, file: file, source: response.url?.absoluteString, profileID: page.profileID, state: .running(fraction: nil))
        report()
        try? FileManager.default.createDirectory(at: partial.deletingLastPathComponent(), withIntermediateDirectories: true)
        return partial
    }

    func downloadDidFinish(_ download: WKDownload) { end(download, .done) }
    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) { end(download, .failed) }

    private func end(_ download: WKDownload, _ state: Download.State) {
        guard Self.running[ObjectIdentifier(download)] != nil else { return }
        let isInPlace = state == .done && finish()
        item?.state = isInPlace ? .done : .failed
        try? FileManager.default.removeItem(at: partial.deletingLastPathComponent())
        report()
        Self.running[ObjectIdentifier(download)] = nil
    }

    /// Puts the complete file in its place, or in another one if something is there by now.
    private func finish() -> Bool {
        guard let file = item?.file else { return false }
        if (try? FileManager.default.moveItem(at: partial, to: file)) != nil { return true }
        let other = Downloads.claim(file.lastPathComponent)
        Downloads.release(file)
        item?.file = other
        return (try? FileManager.default.moveItem(at: partial, to: other)) != nil
    }

    private func report() { if let item { list?.update(item) } }
}

/// Keeps the browser's own shortcuts from the page, as Chromium's pages do.
private final class FocusedWebView: WKWebView {
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if window?.firstResponder === self, Menus.isReserved(event), NSApp.mainMenu?.performKeyEquivalent(with: event) == true { return true }
        return super.performKeyEquivalent(with: event)
    }
}

/// Closes a page's Picture in Picture and full-screen video. macOS 15's WebKit calls the completion block later without
/// having kept it, and Swift frees its block when the call returns, so WebKit gets one that lives as long as the app.
/// From Cra (ThirdParty/cra/LICENSE).
private enum MediaPresentations {
    private static let done: @convention(block) () -> Void = {}
    private static let selector = NSSelectorFromString("closeAllMediaPresentationsWithCompletionHandler:")

    static func close(_ web: WKWebView) {
        typealias Close = @convention(c) (AnyObject, Selector, AnyObject?) -> Void
        guard let method = class_getMethodImplementation(type(of: web), selector) else { return }
        unsafeBitCast(method, to: Close.self)(web, selector, unsafeBitCast(done, to: AnyObject.self))
    }
}
