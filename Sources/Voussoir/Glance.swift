import AppKit
import SwiftUI
import VoussoirCore

/// A Shift-clicked link's page, over the one it is on. A click beside it, Esc or ⌘W closes it, and ⌘O keeps it as a tab.
final class GlanceView: NSView {
    let page: Page
    private let model: BrowserModel
    let card: CardView
    private let shade = Shade()
    private let backing = NSView()
    private let buttons: NSView

    init(page: Page, model: BrowserModel) {
        self.page = page
        self.model = model
        card = CardView(page: page, isStandIn: false, showsTips: { [weak model] in model?.workspace.preferences.showsTips == true }) {}
        buttons = NSHostingView(rootView: GlanceButtons(model: model))
        super.init(frame: .zero)
        wantsLayer = true
        // The card clips what is outside it, so this lies below.
        backing.wantsLayer = true
        backing.layer!.shadowOpacity = 0.5
        backing.layer!.shadowRadius = 24
        backing.layer!.shadowOffset = CGSize(width: 0, height: 8)
        for view in [shade, backing, card, buttons] { addSubview(view) }
        track { [weak page, weak card] in if let page, let card { CrashCover.update(page, in: card) } }
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Glance")
    }

    required init?(coder: NSCoder) { nil }
    override var isFlipped: Bool { true }

    /// The one that has a page's view.
    static func around(_ view: NSView) -> GlanceView? { sequence(first: view, next: \.superview).lazy.compactMap { $0 as? GlanceView }.first }

    func appear() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let fade = CABasicAnimation(keyPath: "opacity")
        fade.fromValue = 0
        fade.duration = 0.12
        layer!.add(fade, forKey: "appear")
    }

    /// `rounded`: beside the sidebar, where the page below has round corners too.
    func setStyle(rounded: Bool) {
        shade.layer!.cornerRadius = rounded ? 10 : 0
        needsLayout = true
    }

    override func layout() {
        super.layout()
        // A video takes the whole window.
        let fills = page.isFullscreen
        card.setStyle(rounded: !fills, focused: false)
        // Light in both appearances, as what is around it is dark in both.
        card.layer!.borderWidth = fills ? 0 : 1
        card.layer!.borderColor = NSColor.white.withAlphaComponent(NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? 0.8 : 0.28).cgColor
        card.frame = fills ? bounds : bounds.insetBy(dx: min(max(bounds.width * 0.08, 52), bounds.width / 4), dy: 20)
        backing.frame = card.frame
        backing.layer!.shadowPath = CGPath(roundedRect: backing.bounds, cornerWidth: 10, cornerHeight: 10, transform: nil)
        shade.frame = bounds
        buttons.isHidden = fills
        buttons.frame = NSRect(origin: NSPoint(x: card.frame.maxX + 10, y: card.frame.minY), size: buttons.fittingSize)
    }

    // What the card and the buttons leave.
    override func mouseDown(with event: NSEvent) { model.closeGlance() }
    override func rightMouseDown(with event: NSEvent) {}
    // The page below does not scroll, nor does it once the glance has nothing more to scroll.
    override func scrollWheel(with event: NSEvent) {}

    // Esc comes here when the page has no use for it. It takes away what is in front.
    override func keyDown(with event: NSEvent) { if event.isPlainEscape { escape() } else { super.keyDown(with: event) } }
    override func cancelOperation(_ sender: Any?) { escape() }
    func escape() {
        if page.isFullscreen { return page.leaveFullscreen() }
        guard model.isFinding else { return model.closeGlance() }
        model.isFinding = false
        model.focusPage()
    }

    /// Darkens the page below, which takes no notice of the pointer here.
    private final class Shade: NSView {
        init() {
            super.init(frame: .zero)
            wantsLayer = true
            layer!.backgroundColor = NSColor.black.withAlphaComponent(0.4).cgColor
            layer!.cornerCurve = .continuous
        }

        required init?(coder: NSCoder) { nil }
        /// Chromium asks what is under the pointer by this name. Not for a view around a page, which would get no pointer either.
        @objc func nonWebContentView() -> Bool { true }
    }
}

extension NSEvent {
    var isPlainEscape: Bool { keyCode == 53 && modifierFlags.isDisjoint(with: [.command, .shift, .option, .control]) }
}

private struct GlanceButtons: View {
    let model: BrowserModel

    var body: some View {
        VStack(spacing: 8) {
            button("xmark", help: "Close (Esc)") { model.closeGlance() }
            button("arrow.up.left.and.arrow.down.right", help: "Open as Tab (⌘O)") { model.keepGlance() }
        }
        .environment(\.showsTips, model.workspace.preferences.showsTips)
    }

    private func button(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        IconButton(symbol, help: help, size: 30, action: action)
            .backdrop(.circle)
            .edge(.circle)
            .clipShape(.circle)
    }
}
