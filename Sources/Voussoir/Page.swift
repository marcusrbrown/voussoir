import AppKit
import CraEngine
import Observation

/// One live web page. The only type that talks to the engine's browser object.
@Observable
final class Page: NSObject {
    private(set) var title = ""
    private(set) var url: String
    private(set) var isLoading = false
    private(set) var progress = 0.0
    private(set) var canGoBack = false
    private(set) var canGoForward = false
    private(set) var favicon: NSImage?

    @ObservationIgnored private(set) var browser: CraBrowser!
    @ObservationIgnored var onFinishLoad: ((_ url: String, _ status: Int) -> Void)?
    @ObservationIgnored var onOpenTab: ((_ url: String, _ inBackground: Bool) -> Void)?
    /// The page opened another one (window.open, target=_blank). Return a page made with a nil URL, which becomes it and
    /// keeps the link to its opener, or nil to block it.
    @ObservationIgnored var onPopup: ((_ url: String, _ inBackground: Bool) -> Page?)?
    @ObservationIgnored var onClose: (() -> Void)?

    /// `profile` is the absolute path of a Chromium profile folder; nil is the default profile.
    /// A nil `url` makes a host for a popup the engine is about to open.
    init(url: String?, profile: URL?) {
        self.url = url ?? ""
        super.init()
        browser = CraBrowser(
            frame: NSRect(x: 0, y: 0, width: 1024, height: 768), url: url, delegate: self,
            incognito: false, profilePath: profile?.path
        )
    }

    var view: NSView { browser.containerView }

    func load(_ url: String) { browser.loadURL(url) }
    func reload() { browser.reload() }
    func goBack() { browser.goBack() }
    func goForward() { browser.goForward() }
    func close() { browser.close() }

    /// Evaluates an expression in the page and returns its JSON-compatible value.
    func evaluate(_ expression: String, asUser: Bool = false) async throws -> Any? {
        let params = try JSONSerialization.data(withJSONObject: [
            "expression": expression, "returnByValue": true, "awaitPromise": true, "userGesture": asUser,
        ])
        let json: String = try await withCheckedThrowingContinuation { continuation in
            browser.sendDevToolsMethod("Runtime.evaluate", params: String(decoding: params, as: UTF8.self)) { result, error in
                if let result { continuation.resume(returning: result) }
                else { continuation.resume(throwing: PageError.evaluation(error ?? "no result")) }
            }
        }
        let object = try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]
        if let details = object?["exceptionDetails"] { throw PageError.evaluation("\(details)") }
        return (object?["result"] as? [String: Any])?["value"]
    }
}

enum PageError: Error { case evaluation(String) }

extension Page: CraBrowserDelegate {
    func browser(_ browser: CraBrowser, didChangeTitle title: String) { self.title = title }
    func browser(_ browser: CraBrowser, didChangeURL url: String) { self.url = url }

    func browser(_ browser: CraBrowser, didChangeLoading loading: Bool, canGoBack: Bool, canGoForward: Bool) {
        isLoading = loading
        self.canGoBack = canGoBack
        self.canGoForward = canGoForward
    }

    func browser(_ browser: CraBrowser, didChangeProgress progress: Double) { self.progress = progress }

    func browser(_ browser: CraBrowser, didFinishLoadingURL url: String, title: String, statusCode: Int) {
        onFinishLoad?(url, statusCode)
    }

    func browser(_ browser: CraBrowser, didLoadFavicon image: NSImage, forURL iconURL: String) { favicon = image }
    func browser(_ browser: CraBrowser, didChangeStatusMessage message: String) {}
    func browser(_ browser: CraBrowser, didReportThemeColor hex: String) {}
    func browser(_ browser: CraBrowser, didChangeFullscreen fullscreen: Bool) {}

    func browser(_ browser: CraBrowser, requestsNewTabWithURL url: String, inBackground background: Bool) {
        onOpenTab?(url, background)
    }

    func browser(_ browser: CraBrowser, popupHostForURL url: String, inBackground background: Bool) -> CraBrowser? {
        onPopup?(url, background)?.browser
    }

    func devToolsHostView(for browser: CraBrowser) -> NSView? { nil }
    func browser(_ browser: CraBrowser, didCreateDevToolsView view: NSView) {}
    func browserDidCloseDevTools(_ browser: CraBrowser) {}
    func browser(_ browser: CraBrowser, didCreateHostWindow window: NSWindow) {}
    func browser(_ browser: CraBrowser, devToolsPageBounds bounds: NSRect) {}
    func browser(_ browser: CraBrowser, devToolsDocked docked: Bool) {}
    func browser(_ browser: CraBrowser, handleKeyEvent event: NSEvent) -> Bool { false }
    func browser(_ browser: CraBrowser, handleUnhandledKeyEvent event: NSEvent) -> Bool { false }
    func browser(_ browser: CraBrowser, didUpdateDownload download: CraDownloadInfo) {}

    func browser(
        _ browser: CraBrowser, requestsPermissionForOrigin origin: String, kinds: UInt,
        completion: @escaping (Bool) -> Void
    ) {
        completion(false)
    }

    func browserDidReceiveFocus(_ browser: CraBrowser) {}
    func browserDidClose(_ browser: CraBrowser) { onClose?() }
}
