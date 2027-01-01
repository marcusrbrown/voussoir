import AppKit
import Observation

/// One live web page, whichever engine draws it.
protocol Page: AnyObject, Observable {
    var title: String { get }
    var url: String { get }
    var isLoading: Bool { get }
    var progress: Double { get }
    var canGoBack: Bool { get }
    var canGoForward: Bool { get }
    var isAudible: Bool { get }
    /// The page asks for the whole window. WebKit uses a window of its own for this.
    var isFullscreen: Bool { get }
    /// The process that draws the page ended, and nothing is left on screen until it is loaded again.
    var hasCrashed: Bool { get }
    /// The address of the link under the pointer, or nothing.
    var hoveredLink: String { get }
    /// It has left the screen, and the engine does not say that the pointer is no longer on a link.
    func pointerLeft()
    /// Matches for the current search: which one is highlighted (from 1) and how many there are.
    var findResult: (active: Int, count: Int)? { get }

    /// The profile folder's name.
    var profileID: String { get }
    var delegate: PageDelegate? { get set }
    var view: NSView { get }

    func load(_ url: String)
    func reload(ignoringCache: Bool)
    func stop()
    func goBack()
    func goForward()
    func focus()
    func print()
    func leaveFullscreen()
    func close()
    /// What the page looks like now.
    func picture() async -> CGImage?
    /// Steps of a fifth; nil goes back to 100 %.
    func zoom(by steps: Double?)
    func toggleDevTools()
    func find(_ text: String, forward: Bool, isNewSearch: Bool)
    func stopFinding()
    /// Evaluates an expression in the page and returns its JSON-compatible value.
    func evaluate(_ expression: String, asUser: Bool) async throws -> Any?
}

extension Page {
    func reload() { reload(ignoringCache: false) }
    func find(_ text: String, isNewSearch: Bool) { find(text, forward: true, isNewSearch: isNewSearch) }
    func evaluate(_ expression: String) async throws -> Any? { try await evaluate(expression, asUser: false) }
}

enum PageError: Error { case evaluation(String) }

enum LinkWindow {
    case new, little, privately
    /// Over the page itself.
    case glance
}

/// What a page needs from the window or tab that holds it.
protocol PageDelegate: AnyObject {
    /// The title or address changed.
    func pageDidChange(_ page: Page)
    func page(_ page: Page, didLoadFavicon image: NSImage)
    func page(_ page: Page, opensTab url: String, inBackground: Bool)
    /// The page opened another one (window.open, target=_blank). Return a page of the same engine made with a nil URL,
    /// which becomes it and keeps the link to its opener, or nil to block it.
    func page(_ page: Page, popupFor url: String, inBackground: Bool) -> Page?
    /// The page's menu opens a link in a window of its own.
    func page(_ page: Page, opensWindow url: String, _ kind: LinkWindow)
    /// The user clicked something that opens an address in the page itself or in a new tab. `link` is the one that was
    /// clicked, if any. True shows the address over the page, which stays.
    func page(_ page: Page, peeksAt url: String, from link: String, newTab: Bool) -> Bool
    /// Whether a page of this engine is right for an address.
    func page(_ page: Page, fits url: String) -> Bool
    /// The page stopped before an address that doesn't fit it. A page of the other engine takes its place.
    func page(_ page: Page, handsOff url: String)
    /// The page has nothing to show, because its address turned out to be a file.
    func pageBecameDownload(_ page: Page)
    /// The page closed itself.
    func pageDidClose(_ page: Page)
    /// Where the page's downloads are listed.
    var downloads: Downloads { get }
}
