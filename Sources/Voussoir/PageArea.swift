import AppKit
import SwiftUI
import VoussoirCore

/// Shows the visible pages as rounded cards. Dragging the gap between two panes resizes them.
final class PageArea: NSView {
    private let model: BrowserModel
    private var cards: [Tab.ID: CardView] = [:]
    private(set) var glance: GlanceView?
    private var order: [Tab.ID] = []
    private var split: Split?
    private var dragged: (gap: Int, fractions: [Double])?
    private lazy var empty = {
        let host = NSHostingView(rootView: EmptyPage(model: model))
        host.sizingOptions = []
        host.safeAreaRegions = []
        return host
    }()

    static let gap: CGFloat = 8

    init(model: BrowserModel) {
        self.model = model
        super.init(frame: .zero)
        track { [weak self] in self?.update() }
    }

    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }

    private func update() {
        let tabs = model.visibleTabs.filter { model.pages[$0.id] != nil }
        split = tabs.count > 1 ? model.workspace.split(with: tabs[0].id) : nil
        order = tabs.map(\.id)
        let selected = model.workspace.activeSpace.selectedTabID
        let fills = model.isPageFullscreen

        for (id, card) in cards where !order.contains(id) || card.page !== model.pages[id] || !card.isRight(model.draws(id)) {
            card.removeFromSuperview()
            cards[id] = nil
        }
        for id in order {
            let card = cards[id] ?? CardView(page: model.pages[id]!, isStandIn: !model.draws(id), showsTips: { [weak model] in model?.workspace.preferences.showsTips == true }) { [weak model] in model?.select(id) }
            if cards[id] == nil {
                cards[id] = card
                // Moving the glance up afterwards could cost it the keyboard.
                if let glance { addSubview(card, positioned: .below, relativeTo: glance) } else { addSubview(card) }
            }
            if !card.isStandIn {
                CrashCover.update(card.page, in: card)
                AgentBar.update(model, id, in: card)
            }
            card.isHidden = fills && id != selected
            card.setStyle(rounded: !fills && model.isSidebarVisible, focused: order.count > 1 && id == selected && !fills)
        }
        if order.isEmpty { addSubview(empty) } else { empty.removeFromSuperview() }
        let over = selected.map(model.draws) == true ? model.glance : nil
        if glance?.page !== over {
            glance?.removeFromSuperview()
            glance = over.map { GlanceView(page: $0, model: model) }
            if let glance {
                addSubview(glance)
                glance.appear()
                // From the page below. Not from the command bar or the sidebar.
                if let window, let holder = window.firstResponder, holder === window || (holder as? NSView)?.isDescendant(of: self) == true { model.focusPage() }
            }
        } else if let glance, subviews.last !== glance {
            addSubview(glance, positioned: .above, relativeTo: nil)
        }
        glance?.setStyle(rounded: !fills && model.isSidebarVisible)
        // The one below it is covered.
        if let glance, let selected { AgentBar.update(model, selected, in: glance.card) }
        needsLayout = true
        // A page that has come here from another window has left the keyboard there.
        if let window, window.isKeyWindow, window.firstResponder === window { model.focusPage() }
    }

    override func layout() {
        super.layout()
        empty.frame = bounds
        glance?.frame = bounds
        guard !order.isEmpty else { return }
        if model.isPageFullscreen {
            for id in order { cards[id]?.frame = bounds }
            return
        }
        for (id, frame) in zip(order, frames(dragged?.fractions ?? split?.fractions ?? [1])) { cards[id]?.frame = frame }
    }

    /// The pictures of pages that another window has.
    var standIns: [CardView] { cards.values.filter(\.isStandIn) }

    /// The selected page's card, where the find bar goes.
    var selectedFrame: NSRect { model.workspace.activeSpace.selectedTabID.flatMap { cards[$0]?.frame } ?? bounds }

    private var isVertical: Bool { split?.axis == .vertical }
    private var length: CGFloat { (isVertical ? bounds.height : bounds.width) - Self.gap * CGFloat(order.count - 1) }

    private func frames(_ fractions: [Double]) -> [NSRect] {
        var at: CGFloat = 0
        return fractions.map { fraction in
            let size = (length * fraction).rounded()
            defer { at += size + Self.gap }
            return isVertical
                ? NSRect(x: 0, y: at, width: bounds.width, height: size) : NSRect(x: at, y: 0, width: size, height: bounds.height)
        }
    }

    // MARK: Resizing panes

    private func gapIndex(at point: NSPoint) -> Int? {
        guard let split else { return nil }
        let position = isVertical ? point.y : point.x
        return frames(split.fractions).dropLast().firstIndex {
            let end = isVertical ? $0.maxY : $0.maxX
            return position >= end && position <= end + Self.gap
        }
    }

    override func resetCursorRects() {
        guard let split else { return }
        for frame in frames(split.fractions).dropLast() {
            let gap = isVertical
                ? NSRect(x: 0, y: frame.maxY, width: bounds.width, height: Self.gap)
                : NSRect(x: frame.maxX, y: 0, width: Self.gap, height: bounds.height)
            addCursorRect(gap, cursor: isVertical ? .resizeUpDown : .resizeLeftRight)
        }
    }

    override func mouseDown(with event: NSEvent) {
        guard let split, let gap = gapIndex(at: convert(event.locationInWindow, from: nil)) else { return super.mouseDown(with: event) }
        dragged = (gap, split.fractions)
    }

    override func mouseDragged(with event: NSEvent) {
        guard var drag = dragged, length > 0 else { return super.mouseDragged(with: event) }
        let point = convert(event.locationInWindow, from: nil)
        let start = isVertical ? frames(drag.fractions)[drag.gap].minY : frames(drag.fractions)[drag.gap].minX
        let both = drag.fractions[drag.gap] + drag.fractions[drag.gap + 1]
        let least = min(0.15, both / 2)
        let wanted = Double(((isVertical ? point.y : point.x) - start) / length)
        drag.fractions[drag.gap] = min(max(wanted, least), both - least)
        drag.fractions[drag.gap + 1] = both - drag.fractions[drag.gap]
        dragged = drag
        needsLayout = true
    }

    override func mouseUp(with event: NSEvent) {
        guard let drag = dragged, let split else { return super.mouseUp(with: event) }
        dragged = nil
        model.resize(split, to: drag.fractions)
        window?.invalidateCursorRects(for: self)
    }
}

/// One page, clipped to rounded corners. While another window has the page, a dimmed picture of it stands in.
final class CardView: NSView {
    let page: Page
    let isStandIn: Bool
    private let onPress: () -> Void
    private var monitor: Any?

    init(page: Page, isStandIn: Bool, showsTips: @escaping () -> Bool, onPress: @escaping () -> Void) {
        self.page = page
        self.isStandIn = isStandIn
        self.onPress = onPress
        super.init(frame: .zero)
        wantsLayer = true
        layer!.cornerCurve = .continuous
        layer!.masksToBounds = true
        guard isStandIn else {
            page.view.autoresizingMask = [.width, .height]
            page.view.frame = bounds
            addSubview(page.view)
            LinkBar.follow(page, in: self, isOn: showsTips)
            return
        }
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("\(page.title), shown in another window")
        Task { [weak self] in
            // It may still be on its way to the other window.
            for _ in 0..<20 where self != nil && self?.picture == nil {
                self?.picture = await page.picture()
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
    }

    private(set) var picture: CGImage? { didSet { needsDisplay = true } }

    override func draw(_ dirtyRect: NSRect) {
        guard let picture else { return }
        // As wide as the card, from the top.
        let height = bounds.width * CGFloat(picture.height) / CGFloat(max(picture.width, 1))
        NSImage(cgImage: picture, size: .zero).draw(
            in: NSRect(x: 0, y: bounds.height - height, width: bounds.width, height: height), from: .zero, operation: .sourceOver, fraction: 0.5)
    }

    /// Whether the card still is what it should be. A page that went to another window took its view along.
    func isRight(_ draws: Bool) -> Bool { isStandIn == !draws && (isStandIn || page.view.superview === self) }

    required init?(coder: NSCoder) { nil }

    func setStyle(rounded: Bool, focused: Bool) {
        layer!.cornerRadius = rounded ? 10 : 0
        layer!.borderWidth = focused ? 2 : 0
        layer!.borderColor = NSColor.controlAccentColor.cgColor
    }

    // The page takes the click itself, so the card watches for presses inside it to become the selected pane.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        monitor.map(NSEvent.removeMonitor)
        monitor = window == nil ? nil : NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            // Only what lands on the page: the command bar and find bar can cover it.
            if let self, event.window === window, window?.contentView?.hitTest(event.locationInWindow)?.isDescendant(of: self) == true { onPress() }
            return event
        }
    }
}

/// Lies over a page whose process ended, which would otherwise be blank.
struct CrashCover: View {
    let page: Page

    /// Covers the page in `view` when it has crashed, and uncovers it when it runs again.
    static func update(_ page: Page, in view: NSView) {
        let cover = view.subviews.first { $0 is NSHostingView<CrashCover> }
        guard page.hasCrashed else { return cover?.removeFromSuperview() ?? () }
        guard cover == nil else { return }
        let host = NSHostingView(rootView: CrashCover(page: page))
        host.sizingOptions = []
        host.safeAreaRegions = []
        host.frame = page.view.frame
        host.autoresizingMask = [.width, .height]
        view.addSubview(host, positioned: .above, relativeTo: page.view)
    }

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "exclamationmark.triangle").font(.system(size: 32)).foregroundStyle(.secondary)
            Text("This page crashed").font(.title2)
            Text(URL(string: page.url)?.host() ?? page.url).foregroundStyle(.secondary)
            // Not the default button: that would take Return from the command bar and the other pane of a split.
            Button("Load It Again") { page.reload() }.padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}

/// Says on the page what an agent does there, and stops it.
struct AgentBar: View {
    let model: BrowserModel
    let id: Tab.ID

    static func update(_ model: BrowserModel, _ id: Tab.ID, in card: CardView) {
        let bar = card.subviews.first { $0 is NSHostingView<AgentBar> }
        guard model.session.agentWork[id] != nil else { return bar?.removeFromSuperview() ?? () }
        guard bar == nil else { return }
        let host = NSHostingView(rootView: AgentBar(model: model, id: id))
        host.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(host, positioned: .above, relativeTo: card.page.view)
        NSLayoutConstraint.activate([
            host.centerXAnchor.constraint(equalTo: card.centerXAnchor), host.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -16),
            host.widthAnchor.constraint(lessThanOrEqualTo: card.widthAnchor, constant: -32),
        ])
    }

    var body: some View {
        if let work = model.session.agentWork[id] {
            HStack(spacing: 10) {
                Image(systemName: "sparkles").foregroundStyle(.secondary)
                Text("\(Text(work.agent).fontWeight(.semibold)) \(work.step)").lineLimit(1).truncationMode(.middle)
                Button("Stop") { model.stopAgents() }.tip("Stop agents from clicking and typing")
            }
            .padding(.leading, 14)
            .padding([.trailing, .vertical], 8)
            .background(.regularMaterial, in: .capsule)
            .overlay { Capsule().strokeBorder(.separator) }
            .shadow(color: .black.opacity(0.25), radius: 8, y: 2)
            .accessibilityElement(children: .contain)
            .environment(\.showsTips, model.workspace.preferences.showsTips)
        }
    }
}

private struct EmptyPage: View {
    let model: BrowserModel

    var body: some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(.background.opacity(0.55))
            .overlay {
                VStack(spacing: 4) {
                    Button { model.commandBar = .newTab } label: {
                        HStack(spacing: 8) {
                            Text("Search or enter an address")
                            Text("⌘T").foregroundStyle(.tertiary)
                        }
                        .font(.title3)
                        .foregroundStyle(.secondary)
                        .padding(12)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    // The command bar says the same, in front of it.
                    .opacity(model.commandBar == nil ? 1 : 0)
                    if model.isPrivate {
                        Text("Voussoir forgets tabs, history and logins when the last private window closes.\nFiles you download stay, and sites and your network can still see your visits.")
                            .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    }
                }
            }
    }
}

/// Runs `body` now and again after anything observable it read has changed.
func track(_ body: @escaping @MainActor () -> Void) {
    withObservationTracking(body) { Task { @MainActor in track(body) } }
}
