import AppKit
import SwiftUI
import VoussoirCore

final class MainWindowController: NSWindowController, NSWindowDelegate {
    let model: BrowserModel
    private unowned let app: AppDelegate

    init(model: BrowserModel, app: AppDelegate) {
        self.model = model
        self.app = app
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1280, height: 820),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: false)
        window.titlebarAppearsTransparent = true
        window.titleVisibility = .hidden
        window.isReleasedWhenClosed = false
        window.minSize = NSSize(width: 640, height: 420)
        window.collectionBehavior = [.fullScreenPrimary]
        // macOS would make tabs of full screen windows, beside our own.
        window.tabbingMode = .disallowed
        // The app brings its windows back itself.
        window.isRestorable = false
        super.init(window: window)
        window.contentView = MainView(model: model)
        window.center()
        if let frame = model.frame {
            window.setFrame(frame.reachable(on: NSScreen.screens.map(\.visibleFrame)), display: false)
        } else if !model.isPrivate {
            // From when there was one window.
            window.setFrameUsingName("Main")
        }
        if model.isPrivate { window.appearance = NSAppearance(named: .darkAqua) }
        model.frame = window.frame
        window.delegate = self
        model.recordPlace = { [weak self] in
            // One that is closed, or full screen only for a video, comes back on the desktop.
            guard let self, let window = self.window, window.isVisible, !enteredForPage else { return nil }
            return (WindowPlace.record(of: window), isInFullScreen ? app.placeToSave(of: self) : nil)
        }

        track { [weak self] in
            guard let self, let window = self.window else { return }
            // Not the one given to init, which this would keep after the window has closed.
            let model = self.model
            window.title = (model.selectedTab?.displayName ?? model.workspace.activeSpace.name) + (model.isPrivate && model.selectedTab != nil ? " (Private)" : "")
            let isFullscreen = model.isPageFullscreen
            for button in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
                window.standardWindowButton(button)?.isHidden = !(model.isSidebarVisible || model.isSidebarPeeking) || isFullscreen
            }
            if isFullscreen != isInFullScreen, isFullscreen || enteredForPage {
                enteredForPage = isFullscreen
                window.toggleFullScreen(nil)
            }
        }
    }

    required init?(coder: NSCoder) { nil }

    // MARK: Closing

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard model.isPrivate, model.downloads.isRunning else { return true }
        let alert = NSAlert()
        guard ChromiumPage.canStopDownloads(in: model.downloads) else {
            alert.messageText = "This private window can't close yet"
            alert.informativeText = "Its download can't be stopped while another one is running. Close it when either has finished."
            alert.runModal()
            return false
        }
        alert.messageText = "Close this private window?"
        alert.informativeText = "A download is still running and will stop."
        alert.addButton(withTitle: "Close")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    func windowWillClose(_ notification: Notification) {
        model.stopSwitching()
        // The last normal window only hides, and is there again with a click in the Dock.
        guard let window, model.isPrivate || model.session.windows.count > 1 else { return }
        // Its tab stays, and must not take the next window that shows it to full screen.
        if model.isPageFullscreen { model.frontPage?.leaveFullscreen() }
        // The engine keeps a hidden window attached to ours.
        window.childWindows?.forEach { window.removeChildWindow($0) }
        window.contentView = nil
        if model.isPrivate { model.session.end() } else { model.session.remove(model) }
        app.windowEnded(self)
    }

    // MARK: Place

    private enum FullScreen { case out, entering, entered }
    /// `entered` until it is all the way out, as the frame is not one to come back to before.
    private var fullScreen = FullScreen.out
    var isInFullScreen: Bool { fullScreen != .out }
    /// The window went full screen because a page did, so it leaves with the page.
    private var enteredForPage = false

    func windowDidMove(_ notification: Notification) { noteFrame() }
    func windowDidResize(_ notification: Notification) { noteFrame() }
    private func noteFrame() { if let window, !isInFullScreen { model.frame = window.frame } }

    /// Where its full screen space was before the last restart.
    var oldPlace: SpacePlace?

    /// Goes back to the desktop or full screen space the window was on.
    func returnToPlace(_ record: Data) {
        guard let window else { return }
        // On the way, the window has frames that are not the user's.
        let frame = model.frame
        WindowPlace.restore(window, from: record)
        model.frame = frame
        if !isInFullScreen, let frame { window.setFrame(frame.reachable(on: NSScreen.screens.map(\.visibleFrame)), display: false) }
    }

    /// Goes full screen, and returns once it is.
    func enterFullScreen() async {
        for _ in 0..<4 {
            // macOS does it for a window that opens in front of a full screen one, and a toggle would undo that.
            if fullScreen == .out { window?.toggleFullScreen(nil) }
            for _ in 0..<30 where fullScreen != .entered { try? await Task.sleep(for: .milliseconds(50)) }
            // It is still moving things for a moment, and calling any window forward then can take this one out again.
            try? await Task.sleep(for: .milliseconds(500))
            if fullScreen == .entered { return }
        }
    }

    func windowWillEnterFullScreen(_ notification: Notification) { fullScreen = .entering }

    func windowDidEnterFullScreen(_ notification: Notification) {
        fullScreen = .entered
        model.isFullScreen = !enteredForPage
    }

    func windowDidFailToEnterFullScreen(_ window: NSWindow) { (fullScreen, model.isFullScreen) = (.out, false) }

    func windowDidExitFullScreen(_ notification: Notification) {
        // macOS leaves a window that opened in full screen as large as the screen.
        if let frame = model.frame { window?.setFrame(frame.reachable(on: NSScreen.screens.map(\.visibleFrame)), display: true) }
        (fullScreen, enteredForPage, model.isFullScreen) = (.out, false, false)
        noteFrame()
        if model.isPageFullscreen { model.frontPage?.leaveFullscreen() }
    }
}

/// Sidebar on the left, pages on the right, overlays on top.
final class MainView: NSView {
    private let model: BrowserModel
    private let tint = NSView()
    private let sidebar: NSHostingView<SidebarView>
    private let backing = SidebarBacking()
    private let pages: PageArea
    private var overlay: NSView?
    private var switcher: NSView?
    private var picturing: Task<Void, Never>?
    private var findBar: NSView?
    private var shownBar: BrowserModel.CommandBarMode?
    private var foundPage: Page?
    private var swipe: CGFloat = 0
    private var scrollMonitor: Any?
    private let resizer = SidebarResizer()
    private var width: CGFloat
    private var edge: NSTrackingArea?
    /// Where the pointer is on the screen. The UI check sets its own.
    var pointer: () -> NSPoint = { NSEvent.mouseLocation }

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
        for view in [tint, pages, backing, sidebar, resizer] { addSubview(view) }
        resizer.onDrag = { [weak self] x in self?.setWidth(x) }
        resizer.onStep = { [weak self] change in self.map { $0.setWidth($0.width + change) } }

        track { [weak self] in
            guard let self else { return }
            let model = self.model
            // A light wash, so the system's label colours stay readable on any theme.
            let color = model.workspace.activeSpace.color.map { NSColor(srgbRed: $0.red, green: $0.green, blue: $0.blue, alpha: 0.22) }
            tint.layer?.backgroundColor = color?.cgColor
            backing.tint = color
            let wasHidden = sidebar.isHidden
            sidebar.isHidden = !(model.isSidebarVisible || model.isSidebarPeeking) || model.isPageFullscreen
            resizer.isHidden = sidebar.isHidden
            backing.isHidden = sidebar.isHidden || model.isSidebarVisible
            if wasHidden, !backing.isHidden { slideIn() }
            needsLayout = true
        }
        track { [weak self] in self?.updateOverlays() }
        track { [weak self] in
            guard let self else { return }
            switcher?.removeFromSuperview()
            switcher = self.model.switcher.flatMap { $0.isShown ? $0 : nil }.map { add(TabSwitcherView(model: self.model, switcher: $0, width: bounds.width), fills: false) }
            needsLayout = true
        }
        // Once a page has settled.
        track { [weak self] in
            guard let model = self?.model else { return }
            let tabs = model.visibleTabs.map(\.id)
            guard !tabs.contains(where: { model.pages[$0]?.isLoading != false }) else { return }
            self?.picturing?.cancel()
            self?.picturing = Task { [weak model] in
                try? await Task.sleep(for: .seconds(1))
                if let model, !Task.isCancelled { tabs.filter(model.draws).forEach(model.session.takePicture) }
            }
        }
        track { [weak self] in
            guard let self else { return }
            let model = self.model
            if model.holdsSidebar || model.isSidebarPeeking { peek() }
        }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        scrollMonitor.map(NSEvent.removeMonitor)
        scrollMonitor = window == nil ? nil : NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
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

    // MARK: Peeking

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let edge { removeTrackingArea(edge) }
        // It lies over the page, so no wider than a pointer needs.
        let area = NSTrackingArea(
            rect: NSRect(x: 0, y: 0, width: 6, height: bounds.height), options: [.mouseEnteredAndExited, .activeInActiveApp], owner: self)
        addTrackingArea(area)
        edge = area
    }

    override func mouseEntered(with event: NSEvent) {
        if event.trackingArea === edge { peek() } else { super.mouseEntered(with: event) }
    }

    /// Waits to put the sidebar away.
    private var retreat: Task<Void, Never>?

    /// Shows the hidden sidebar over the page until a tab is selected and the pointer has left it.
    func peek() {
        guard !model.isSidebarVisible, !model.isPageFullscreen else { return model.isSidebarPeeking = false }
        if !model.isSidebarPeeking { model.isSidebarPeeking = true }
        guard retreat == nil, !model.holdsSidebar else { return }
        retreat = Task { [weak self] in
            // Asked again and again, because its menus and popovers take the pointer out of it.
            var away = 0
            while let self, !model.isSidebarVisible, !model.holdsSidebar, away < 3 {
                try? await Task.sleep(for: .milliseconds(100))
                away = isSidebarInUse ? 0 : away + 1
            }
            guard let self else { return }
            retreat = nil
            if !model.holdsSidebar { model.isSidebarPeeking = false }
        }
    }

    private var isSidebarInUse: Bool {
        guard let window else { return false }
        let point = convert(window.convertPoint(fromScreen: pointer()), from: nil)
        return sidebar.frame.insetBy(dx: -24, dy: 0).contains(point)
            || NSEvent.pressedMouseButtons != 0
            || RunLoop.main.currentMode == .eventTracking
            || (window.firstResponder as? NSTextView)?.isDescendant(of: sidebar) == true
            || window.childWindows?.contains { $0.isVisible && $0.className.contains("Popover") } == true
    }

    private func slideIn() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let slide = CABasicAnimation(keyPath: "transform.translation.x")
        slide.fromValue = -width
        slide.duration = 0.15
        slide.timingFunction = CAMediaTimingFunction(name: .easeOut)
        for view in [backing, sidebar] { view.layer?.add(slide, forKey: "slide") }
    }

    /// Rebuilt only when what they are for changes, or typed text would be lost whenever any tab loads.
    private func updateOverlays() {
        if shownBar != model.commandBar {
            shownBar = model.commandBar
            overlay?.removeFromSuperview()
            overlay = shownBar == nil ? nil : add(CommandBarOverlay(model: model), fills: true)
        }
        let page = model.isFinding ? model.frontPage : nil
        if foundPage !== page {
            foundPage = page
            findBar?.removeFromSuperview()
            findBar = page.map { add(FindBar(model: model, page: $0), fills: false) }
        }
        // The keys were with a bar that is gone. Not when the user is in another window.
        if let window, window.firstResponder === window, NSApp.keyWindow == nil || window.isKeyWindow { model.focusPage() }
        needsLayout = true
    }

    var cardCovers: [NSView] { pages.subviews.flatMap(\.subviews).filter { $0 is NSHostingView<CrashCover> || $0 is NSHostingView<AgentBar> || $0 is LinkBar.Host } }

    var standIns: [CardView] { pages.standIns }
    var glance: GlanceView? { pages.glance }

    /// Whether a click there, in the window's coordinates, is the sidebar's.
    func isSidebar(at point: NSPoint) -> Bool { hitTest(convert(point, to: superview))?.isDescendant(of: sidebar) == true }

    /// What covers the pages, back to front.
    var overlays: [NSView] { (backing.isHidden ? [] : [backing, sidebar]) + [findBar, overlay, switcher].compactMap { $0 } }

    private func add(_ view: some View, fills: Bool) -> NSView {
        let host = NSHostingView(rootView: view)
        host.sizingOptions = fills ? [] : [.intrinsicContentSize]
        host.safeAreaRegions = []
        addSubview(host)
        // Its text field takes the keys once it is made, which must not wait for the next drawing.
        host.layoutSubtreeIfNeeded()
        return host
    }

    override func layout() {
        super.layout()
        tint.frame = bounds
        let isFullscreen = model.isPageFullscreen
        // Cards beside the sidebar; without it the page has the whole window.
        let left = model.isSidebarVisible ? width : 0, gap = model.isSidebarVisible ? PageArea.gap : 0
        // A tab in the sidebar can be chosen instead.
        let beside = model.holdsSidebar ? width : left
        overlay?.frame = NSRect(x: beside, y: 0, width: max(bounds.width - beside, 0), height: bounds.height)
        sidebar.frame = NSRect(x: 0, y: 0, width: width, height: bounds.height)
        backing.frame = sidebar.frame
        resizer.frame = NSRect(x: width - 4, y: 0, width: 6, height: bounds.height)
        pages.frame = isFullscreen
            ? bounds
            : NSRect(
                x: left, y: gap, width: max(bounds.width - left - gap, 0),
                height: max(bounds.height - 2 * gap, 0))
        if let switcher {
            let size = switcher.fittingSize
            switcher.frame = NSRect(x: ((bounds.width - size.width) / 2).rounded(), y: ((bounds.height - size.height) / 2).rounded(), width: size.width, height: size.height)
        }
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

/// What the sidebar lies on while it covers the page.
private final class SidebarBacking: NSView {
    var tint: NSColor? { didSet { needsDisplay = true } }
    override var wantsUpdateLayer: Bool { true }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        shadow = NSShadow()
        layer?.shadowOpacity = 0.3
        layer?.shadowRadius = 12
    }

    required init?(coder: NSCoder) { nil }

    override func updateLayer() {
        let base = NSColor.windowBackgroundColor
        layer?.backgroundColor = (tint.flatMap { base.blended(withFraction: $0.alphaComponent, of: $0.withAlphaComponent(1)) } ?? base).cgColor
    }
}

private final class SidebarResizer: NSView {
    var onDrag: ((CGFloat) -> Void)?
    var onStep: ((CGFloat) -> Void)?

    init() {
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.splitter)
        setAccessibilityLabel("Sidebar Width")
    }

    required init?(coder: NSCoder) { nil }
    override func accessibilityValue() -> Any? { "\(Int(frame.minX + 4)) points" }
    override func accessibilityPerformIncrement() -> Bool { onStep?(20); return true }
    override func accessibilityPerformDecrement() -> Bool { onStep?(-20); return true }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .resizeLeftRight) }
    override func mouseDown(with event: NSEvent) {}
    override func mouseDragged(with event: NSEvent) { onDrag?(event.locationInWindow.x) }
}
