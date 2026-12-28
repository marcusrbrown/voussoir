import AppKit
import SwiftUI
import VoussoirCore

/// A small window for a link another app opened. ⌘O keeps the page as a tab; closing the window forgets it.
final class LittleWindowController: NSWindowController, NSWindowDelegate {
    private static var open: Set<LittleWindowController> = []

    private let session: Session
    /// Where its tabs go: the window used last.
    private var model: BrowserModel { session.current }
    private let page: Page
    private var isAdopted = false
    /// Where ⌘O puts the page, as its button says.
    private let space: Space

    static func show(_ url: String, model: BrowserModel, profileID: Profile.ID? = nil) {
        _ = LittleWindowController(page: model.pageForLittleWindow(url, profileID: profileID), model: model)
    }

    private init(page: Page, model: BrowserModel) {
        session = model.session
        self.page = page
        space = model.workspace.space(using: page.profileID) ?? model.workspace.activeSpace
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 920, height: 720),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        super.init(window: window)
        page.delegate = self
        window.delegate = self

        let header = NSHostingView(rootView: LittleHeader(page: page, spaceName: space.name) { [weak self] in self?.adopt() })
        let content = window.contentView!
        for view in [header, page.view] {
            view.translatesAutoresizingMaskIntoConstraints = false
            content.addSubview(view)
        }
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: content.topAnchor),
            header.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            header.heightAnchor.constraint(equalToConstant: 40),
            page.view.topAnchor.constraint(equalTo: header.bottomAnchor),
            page.view.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            page.view.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            page.view.bottomAnchor.constraint(equalTo: content.bottomAnchor),
        ])
        track { [weak page, weak content] in if let page, let content { CrashCover.update(page, in: content) } }
        window.center()
        window.makeKeyAndOrderFront(nil)
        page.focus()
        Self.open.insert(self)
    }

    required init?(coder: NSCoder) { nil }

    /// The page behind the key window, when that is a little window.
    static var key: LittleWindowController? { open.first { $0.window?.isKeyWindow == true } }
    /// The newest one, for checks, whose windows are never key.
    static var latest: LittleWindowController? { open.max { $0.window!.windowNumber < $1.window!.windowNumber } }
    var currentPage: Page { page }

    func adopt() {
        page.view.removeFromSuperview()
        page.view.translatesAutoresizingMaskIntoConstraints = true
        isAdopted = model.adopt(page, in: space.id)
        close()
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
        _ = LittleWindowController(page: host, model: model)
        return host
    }

    func page(_ page: Page, fits url: String) -> Bool { model.page(page, fits: url) }

    func page(_ page: Page, handsOff url: String) {
        let next = LittleWindowController(page: model.pageForLittleWindow(url, profileID: page.profileID), model: model)
        if let frame = window?.frame { next.window?.setFrame(frame, display: true) }
        close()
    }

    func pageDidClose(_ page: Page) { close() }
    var downloads: Downloads { model.downloads }
    func page(_ page: Page, opensWindow url: String, _ kind: LinkWindow) { model.page(page, opensWindow: url, kind) }
}

private struct LittleHeader: View {
    let page: Page
    let spaceName: String
    let adopt: () -> Void

    var body: some View {
        HStack {
            Spacer().frame(width: 70)
            Spacer()
            Text(URL(string: page.url)?.host() ?? page.url).lineLimit(1).foregroundStyle(.secondary)
            Spacer()
            Button("Open in \(spaceName)  ⌘O", action: adopt).controlSize(.small)
        }
        .font(.system(size: 12))
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
