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
        let button = standardWindowButton(.closeButton)
        // The close button only closes it. The user stays in the other app.
        let isClosing = button.map { $0.convert($0.bounds, to: nil).contains(event.locationInWindow) } == true
        if [.leftMouseDown, .rightMouseDown, .otherMouseDown].contains(event.type), !NSApp.isActive, !isClosing {
            NSApp.activate(ignoringOtherApps: true)
            orderFrontRegardless()
        }
        super.sendEvent(event)
    }
}

/// A small window for a link another app opened. ⌘O keeps the page as a tab; closing the window forgets it, and goes back to
/// that app, or to the one the user last came from.
final class LittleWindowController: NSWindowController, NSWindowDelegate {
    private static var open: Set<LittleWindowController> = []
    private static var apps = FrontApps<NSRunningApplication>(front: nil)
    static let sizeKey = "littleWindowSize"

    /// Notes which apps come forward. Call once, at the start.
    static func followApps() {
        let front = NSWorkspace.shared.frontmostApplication
        apps = FrontApps(front: front == .current ? nil : front)
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated {
                // Not what asks for a password, or the login window.
                guard app == .current || app?.activationPolicy == .regular else { return }
                apps.cameForward(app == .current ? nil : app)
                // The user has come from another app since, so that is where they go back to.
                if app == .current { for little in open where little.caller != nil { little.caller = apps.before } }
            }
        }
    }

    /// The user went on in another window of ours, so that is where they are when a little one closes.
    static func forgetCallers() { open.forEach { $0.caller = nil } }

    private let session: Session
    /// Where its tabs go: the window used last.
    private var model: BrowserModel { session.current }
    private var page: Page
    /// The page and its title bar.
    private var content: NSView?
    private var isAdopted = false
    /// The app that the link is from.
    private(set) var caller: NSRunningApplication?
    private var isLeaving = false
    /// Where ⌘O puts the page, as its button says.
    private let space: Space

    /// Over the page that has the link, or else in the middle of the screen.
    static func show(_ url: String, model: BrowserModel, over opener: Page? = nil, inBackground: Bool = false, hasWaited: Bool = false) {
        var frame: NSRect?
        if let view = opener?.view, let around = view.window?.convertToScreen(view.convert(view.bounds, to: nil)) {
            let dx = min(around.width * 0.08, max(around.width - 480, 0) / 2), dy = min(around.height * 0.06, max(around.height - 360, 0) / 2)
            frame = around.insetBy(dx: dx, dy: dy)
        }
        _ = LittleWindowController(page: model.pageForLittleWindow(url, profileID: opener?.profileID), model: model, frame: frame, takesKeys: !inBackground, hasWaited: hasWaited)
    }

    /// `takesKeys` only for what the user has just asked for: a panel gets the keyboard even while another app is in front.
    private init(page: Page, model: BrowserModel, from opener: NSWindow? = nil, frame: NSRect? = nil, takesKeys: Bool, hasWaited: Bool = false) {
        session = model.session
        self.page = page
        space = model.workspace.space(using: page.profileID) ?? model.workspace.activeSpace
        let window = LittleWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1400, height: 900),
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
            let saved = UserDefaults.standard.string(forKey: Self.sizeKey).map(NSSizeFromString)
            window.setFrame(LittleWindowSize.frame(saved: saved, on: area), display: false)
        }
        if let frame { window.setFrame(frame, display: false) }
        if takesKeys {
            // One that a page opened goes back to the page.
            if frame == nil, opener == nil { caller = hasWaited ? Self.apps.starter : Self.apps.caller() }
            // Otherwise it comes behind the other little ones while another app is in front.
            window.orderFrontRegardless()
            window.makeKey()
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

    /// The ones on this desktop, from front to back.
    static var onScreen: [LittleWindowController] {
        (NSWindow.windowNumbers() ?? []).compactMap { number in open.first { $0.window?.windowNumber == number.intValue } }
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

    /// The size the user gives one, by hand or with another app, is for the next ones too.
    func windowDidResize(_ notification: Notification) {
        guard let window, window.isVisible else { return }
        UserDefaults.standard.set(NSStringFromSize(window.frame.size), forKey: Self.sizeKey)
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool { !goesBack() }

    /// Closes the window, and goes back to the app that the link is from.
    private func leave() { if !goesBack() { close() } }

    /// Brings that app forward first. Otherwise macOS gives the keyboard to another window of ours, and goes to its desktop.
    private func goesBack() -> Bool {
        if isLeaving { return true }
        guard let window, window.isKeyWindow, let caller, !caller.isTerminated else { return false }
        // Another little one on this desktop comes next, the front one, and goes back when it closes.
        if let next = Self.onScreen.first(where: { $0 !== self }) {
            if next.caller == nil { next.caller = caller }
            next.window?.makeKeyAndOrderFront(nil)
            return false
        }
        isLeaving = true
        NSApp.yieldActivation(to: caller)
        caller.activate(from: .current)
        Task {
            for _ in 0..<50 where NSApp.isActive || NSWorkspace.shared.frontmostApplication != caller { try? await Task.sleep(for: .milliseconds(10)) }
            close()
        }
        return true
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

    func pageDidClose(_ page: Page) { leave() }
    func pageBecameDownload(_ page: Page) { leave() }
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
