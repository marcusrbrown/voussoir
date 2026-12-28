import AppKit
import SwiftUI
import VoussoirCore

final class MainWindowController: NSWindowController, NSWindowDelegate {
    private let model: BrowserModel

    init(model: BrowserModel) {
        self.model = model
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1280, height: 820),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 640, height: 420)
        window.collectionBehavior = [.fullScreenPrimary]
        super.init(window: window)
        window.contentView = MainView(model: model)
        window.delegate = self
        window.center()
        window.setFrameAutosaveName("Main")

        track { [weak self] in
            guard let self, let window = self.window else { return }
            window.title = model.selectedTab?.displayName ?? model.workspace.activeSpace.name
            let isFullscreen = model.currentPage?.isFullscreen == true
            for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
                window.standardWindowButton(button)?.isHidden = !model.isSidebarVisible || isFullscreen
            }
            if isFullscreen != window.styleMask.contains(.fullScreen), isFullscreen || enteredForPage {
                enteredForPage = isFullscreen
                window.toggleFullScreen(nil)
            }
        }
    }

    /// The window went full screen because a page did, so it leaves with the page.
    private var enteredForPage = false

    required init?(coder: NSCoder) { nil }

    func windowDidExitFullScreen(_ notification: Notification) {
        enteredForPage = false
        if model.currentPage?.isFullscreen == true { model.currentPage?.leaveFullscreen() }
    }
}

/// Sidebar on the left, pages on the right, overlays on top.
final class MainView: NSView {
    private let model: BrowserModel
    private let tint = NSView()
    private let sidebar: NSHostingView<SidebarView>
    private let pages: PageArea
    private var overlay: NSView?
    private var findBar: NSView?
    private var shownBar: BrowserModel.CommandBarMode?
    private var foundPage: Page?
    private var swipe: CGFloat = 0
    private var scrollMonitor: Any?
    private let resizer = SidebarResizer()
    private var width: CGFloat

    private static let widthKey = "sidebarWidth"

    init(model: BrowserModel) {
        self.model = model
        sidebar = NSHostingView(rootView: SidebarView(model: model))
        sidebar.sizingOptions = []
        // The toolbar shares its row with the window buttons.
        sidebar.safeAreaRegions = []
        pages = PageArea(model: model)
        let saved = UserDefaults.standard.double(forKey: Self.widthKey)
        width = saved > 0 ? saved : 252
        super.init(frame: NSRect(x: 0, y: 0, width: 1280, height: 820))
        // Beside the pages, never around them: whatever lies inside a material is blended into it.
        let material = NSVisualEffectView(frame: bounds)
        material.material = .sidebar
        material.autoresizingMask = [.width, .height]
        addSubview(material)
        tint.wantsLayer = true
        for view in [tint, sidebar, pages, resizer] { addSubview(view) }
        resizer.onDrag = { [weak self] x in self?.setWidth(x) }

        track { [weak self] in
            guard let self else { return }
            // A light wash, so the system's label colours stay readable on any theme.
            let color = model.workspace.activeSpace.color.map { NSColor(srgbRed: $0.red, green: $0.green, blue: $0.blue, alpha: 0.22) }
            tint.layer?.backgroundColor = color?.cgColor
            sidebar.isHidden = !model.isSidebarVisible || model.currentPage?.isFullscreen == true
            resizer.isHidden = sidebar.isHidden
            needsLayout = true
        }
        track { [weak self] in self?.updateOverlays() }
        scrollMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            self?.swipeSpaces(event) == true ? nil : event
        }
    }

    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }

    private func setWidth(_ x: CGFloat) {
        width = min(max(x, 200), 420)
        UserDefaults.standard.set(width, forKey: Self.widthKey)
        needsLayout = true
    }

    /// Rebuilt only when what they are for changes, or typed text would be lost whenever any tab loads.
    private func updateOverlays() {
        if shownBar != model.commandBar {
            shownBar = model.commandBar
            overlay?.removeFromSuperview()
            overlay = shownBar == nil ? nil : add(CommandBarOverlay(model: model), fills: true)
        }
        let page = model.isFinding ? model.currentPage : nil
        if foundPage !== page {
            foundPage = page
            findBar?.removeFromSuperview()
            findBar = page.map { add(FindBar(model: model, page: $0), fills: false) }
        }
        needsLayout = true
    }

    /// What covers the pages, back to front.
    var overlays: [NSView] { [findBar, overlay].compactMap { $0 } }

    private func add(_ view: some View, fills: Bool) -> NSView {
        let host = NSHostingView(rootView: view)
        host.sizingOptions = fills ? [] : [.intrinsicContentSize]
        host.safeAreaRegions = []
        addSubview(host)
        return host
    }

    override func layout() {
        super.layout()
        tint.frame = bounds
        overlay?.frame = bounds
        let isFullscreen = model.currentPage?.isFullscreen == true
        let left = sidebar.isHidden ? PageArea.gap : width
        sidebar.frame = NSRect(x: 0, y: 0, width: width, height: bounds.height)
        resizer.frame = NSRect(x: width - 4, y: 0, width: 6, height: bounds.height)
        pages.frame = isFullscreen
            ? bounds
            : NSRect(
                x: left, y: PageArea.gap, width: max(bounds.width - left - PageArea.gap, 0),
                height: max(bounds.height - 2 * PageArea.gap, 0))
        if let findBar {
            let size = findBar.fittingSize
            pages.layoutSubtreeIfNeeded()
            let card = pages.convert(pages.selectedFrame, to: self)
            findBar.frame = NSRect(x: max(card.maxX - size.width, card.minX), y: card.minY, width: size.width, height: size.height)
        }
    }

    /// Two fingers sideways over the sidebar go to the next or previous space.
    private func swipeSpaces(_ event: NSEvent) -> Bool {
        // The row of spaces at the bottom scrolls sideways itself.
        let area = NSRect(x: 0, y: 0, width: sidebar.frame.width, height: sidebar.frame.height - 40)
        guard event.window === window, !sidebar.isHidden, area.contains(convert(event.locationInWindow, from: nil)),
              event.hasPreciseScrollingDeltas else { return false }
        if event.phase == .began { swipe = 0 }
        guard event.momentumPhase == [], abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) else { return false }
        // NaN marks a swipe that has already switched.
        guard !swipe.isNaN else { return true }
        swipe += event.scrollingDeltaX
        if abs(swipe) > 60 {
            model.stepSpace(by: swipe < 0 ? 1 : -1)
            swipe = .nan
        }
        return true
    }
}

private final class SidebarResizer: NSView {
    var onDrag: ((CGFloat) -> Void)?
    override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }
    override func mouseDown(with event: NSEvent) {}
    override func mouseDragged(with event: NSEvent) { onDrag?(event.locationInWindow.x) }
}
