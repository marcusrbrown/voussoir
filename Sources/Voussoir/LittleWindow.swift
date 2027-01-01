import AppKit
import SwiftUI
import VoussoirCore

/// A panel that leaves the app in front alone, as only those open over another app's full screen window. For an ordinary
/// one, macOS goes to the desktop.
private final class LittleWindow: NSPanel {
    override var canBecomeMain: Bool { true }

    /// Esc closes a panel, and what the user has typed with it. An ordinary window stays.
    override func cancelOperation(_ sender: Any?) { _ = nextResponder?.tryToPerform(#selector(cancelOperation), with: sender) }

    /// A click in another app's window brings that app forward. In a panel it does not.
    override func sendEvent(_ event: NSEvent) {
        if [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(event.type), !NSApp.isActive {
            NSApp.activate(ignoringOtherApps: true)
            orderFrontRegardless()
        }
        super.sendEvent(event)
    }
}

/// A small window for a link another app opened. ⌘O keeps the page as a tab; closing the window forgets it.
final class LittleWindowController: NSWindowController, NSWindowDelegate {
    private static var open: Set<LittleWindowController> = []

    private let session: Session
    /// Where its tabs go: the window used last.
    private var model: BrowserModel { session.current }
    private var page: Page
    /// The page and its title bar.
    private var content: NSView?
    private var isAdopted = false
    /// Where ⌘O puts the page, as its button says.
    private let space: Space

    /// Over the page that has the link, or else in the middle of the screen.
    static func show(_ url: String, model: BrowserModel, over opener: Page? = nil, inBackground: Bool = false) {
        var frame: NSRect?
        if let view = opener?.view, let around = view.window?.convertToScreen(view.convert(view.bounds, to: nil)) {
            let dx = min(around.width * 0.08, max(around.width - 480, 0) / 2), dy = min(around.height * 0.06, max(around.height - 360, 0) / 2)
            frame = around.insetBy(dx: dx, dy: dy)
        }
        _ = LittleWindowController(page: model.pageForLittleWindow(url, profileID: opener?.profileID), model: model, frame: frame, takesKeys: !inBackground)
    }

    /// `takesKeys` only for what the user has just asked for: a panel gets the keyboard even while another app is in front.
    private init(page: Page, model: BrowserModel, from opener: NSWindow? = nil, frame: NSRect? = nil, takesKeys: Bool) {
        session = model.session
        self.page = page
        space = model.workspace.space(using: page.profileID) ?? model.workspace.activeSpace
        let window = LittleWindow(
            contentRect: NSRect(x: 0, y: 0, width: 920, height: 720),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView, .nonactivatingPanel], backing: .buffered, defer: false)
        window.collectionBehavior = .fullScreenAuxiliary
        window.hidesOnDeactivate = false
        window.tabbingMode = .disallowed
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self
        fill()
        // On the screen of the app that the link comes from.
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? window.screen
        if let area = screen?.visibleFrame {
            let size = NSSize(width: min(920, area.width), height: min(720, area.height))
            window.setFrame(NSRect(x: area.midX - size.width / 2, y: area.midY - size.height / 2, width: size.width, height: size.height), display: false)
        }
        if let frame { window.setFrame(frame, display: false) }
        if takesKeys {
            window.makeKeyAndOrderFront(nil)
            page.focus()
        } else if let opener {
            window.order(.below, relativeTo: opener.windowNumber)
        } else {
            window.orderBack(nil)
        }
        Self.open.insert(self)
    }

    required init?(coder: NSCoder) { nil }

    /// Lays out the page, in place of the one before.
    private func fill() {
        guard let window else { return }
        content?.removeFromSuperview()
        let content = NSView(frame: window.contentView!.bounds)
        content.autoresizingMask = [.width, .height]
        window.contentView!.addSubview(content)
        self.content = content
        page.delegate = self
        let header = NSHostingView(rootView: LittleHeader(page: page, spaceName: space.name) { [weak self] in self?.adopt() })
        // It is the title bar, so it does not make room for one.
        header.safeAreaRegions = []
        for view in [header, page.view] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: content.topAnchor),
            header.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            header.heightAnchor.constraint(equalToConstant: window.frame.height - window.contentLayoutRect.height),
            page.view.topAnchor.constraint(equalTo: header.bottomAnchor),
            page.view.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            page.view.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            page.view.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
        track { [weak page, weak content] in if let page, let content { CrashCover.update(page, in: content) } }
        LinkBar.follow(page, in: content) { [weak session] in session?.current.workspace.preferences.showsTips == true }
    }

    /// The page behind the key window, when that is a little window.
    static var key: LittleWindowController? { open.first { $0.window?.isKeyWindow == true } }
    /// The newest one, for checks, whose windows are never key.
    static var latest: LittleWindowController? { open.max { $0.window!.windowNumber < $1.window!.windowNumber } }
    var currentPage: Page { page }

    func adopt() {
        page.view.removeFromSuperview()
        page.view.translatesAutoresizingMaskIntoConstraints = true
        isAdopted = model.adopt(page, in: space.id)
        // The user has just pressed ⌘O or the button here.
        let hasUser = window?.isKeyWindow == true
        close()
        guard hasUser else { return }
        NSApp.activate()
        (NSApp.delegate as? AppDelegate)?.showMainWindow()
    }

    func windowWillClose(_ notification: Notification) {
        // The engine keeps a hidden window attached to ours. Showing it again would bring this one back.
        window?.childWindows?.forEach { window?.removeChildWindow($0) }
        if !isAdopted { page.close() }
        Self.open.remove(self)
    }
}

extension LittleWindowController: PageDelegate {
    func pageDidChange(_ page: Page) { window?.title = page.title }
    func page(_ page: Page, didLoadFavicon image: NSImage) { model.page(page, didLoadFavicon: image) }
    func page(_ page: Page, opensTab url: String, inBackground: Bool) { model.open(url, using: page.profileID) }

    func page(_ page: Page, popupFor url: String, inBackground: Bool) -> Page? {
        let host = model.popupPage(openedBy: page)
        _ = LittleWindowController(page: host, model: model, from: window, takesKeys: !inBackground && window?.isKeyWindow == true)
        return host
    }

    func page(_ page: Page, peeksAt url: String, from link: String, newTab: Bool) -> Bool { false }
    func page(_ page: Page, fits url: String) -> Bool { model.page(page, fits: url) }

    func page(_ page: Page, handsOff url: String) {
        // In the same window: a new one could get the keyboard while the user is in another app by now.
        let old = page
        self.page = model.pageForLittleWindow(url, profileID: old.profileID)
        fill()
        if window?.isKeyWindow == true { self.page.focus() }
        old.delegate = nil
        old.close()
    }

    func pageDidClose(_ page: Page) { close() }
    func pageBecameDownload(_ page: Page) { close() }
    var downloads: Downloads { model.downloads }
    func page(_ page: Page, opensWindow url: String, _ kind: LinkWindow) { model.page(page, opensWindow: url, kind) }
}

private struct LittleHeader: View {
    let page: Page
    let spaceName: String
    let adopt: () -> Void

    var body: some View {
        HStack {
            // As wide as the button, so that the address is in the middle of the window.
            button.hidden()
            HStack(spacing: 4) {
                if page.url.hasPrefix("http:") { Image(systemName: "lock.open").foregroundStyle(.orange).tip("This page is not encrypted").accessibilityLabel("Not encrypted") }
                Text(URL(string: page.url)?.host() ?? page.url).lineLimit(1).foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity)
            button
        }
        .font(.system(size: 12))
        .padding(.horizontal, 6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var button: some View {
        Button("Open in \(spaceName)  ⌘O", action: adopt).controlSize(.small).lineLimit(1).frame(minWidth: 70, alignment: .trailing)
    }
}
