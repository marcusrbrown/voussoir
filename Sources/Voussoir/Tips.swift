import AppKit
import SwiftUI
import VoussoirCore

extension EnvironmentValues {
    /// Whether the user wants tooltips.
    @Entry var showsTips = true
}

extension View {
    func tip(_ text: String) -> some View { modifier(Tip(text: text)) }
    /// A tab's whole title, which its row can cut off, and where it is.
    func tip(_ tab: Tab) -> some View { tip("\(tab.displayName)\n\(tab.url.prefix(300))") }
}

private struct Tip: ViewModifier {
    let text: String
    @Environment(\.showsTips) private var isOn

    func body(content: Content) -> some View { content.help(isOn ? text : "") }
}

/// The address of the link under the pointer, at the bottom of the page.
struct LinkBar: View {
    let page: Page
    /// On the right, while the pointer is where the bar would be.
    let isAside: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    /// The pointer goes through to the page.
    final class Host: NSHostingView<LinkBar> {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if window == nil { rootView.page.pointerLeft() }
        }
    }

    /// Shows the bar over the page in `view` for as long as that has it.
    static func follow(_ page: Page, in view: NSView, isOn: @escaping () -> Bool) {
        track { [weak page, weak view] in if let page, let view { update(page, in: view, isOn: isOn()) } }
    }

    private static func update(_ page: Page, in view: NSView, isOn: Bool) {
        let old = view.subviews.lazy.compactMap { $0 as? Host }.first
        guard isOn, !page.hasCrashed, !page.hoveredLink.isEmpty else {
            guard let old else { return }
            // Once it has faded, and if the pointer is not on the next link by then.
            Task {
                let isGone = !isOn || page.hasCrashed
                try? await Task.sleep(for: .milliseconds(isGone ? 0 : 250))
                if isGone || page.hoveredLink.isEmpty { old.removeFromSuperview() }
            }
            return
        }
        let pointer = view.window.map { view.convert($0.mouseLocationOutsideOfEventStream, from: nil) } ?? .zero
        let bar = LinkBar(page: page, isAside: pointer.x < view.bounds.width / 2 && pointer.y < 48)
        if let old { return old.rootView = bar }
        let host = Host(rootView: bar)
        host.safeAreaRegions = []
        host.sizingOptions = []
        host.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(host, positioned: .above, relativeTo: page.view)
        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: view.leadingAnchor), host.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.bottomAnchor.constraint(equalTo: view.bottomAnchor), host.heightAnchor.constraint(equalToConstant: 40),
        ])
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 6, style: .continuous)
        HStack {
            if isAside { Spacer(minLength: 0) }
            if !page.hoveredLink.isEmpty {
                Text(page.hoveredLink)
                    .font(.system(size: 11.5)).lineLimit(1).truncationMode(.middle)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(reduceTransparency ? AnyShapeStyle(Color(nsColor: .windowBackgroundColor)) : AnyShapeStyle(.regularMaterial), in: shape)
                    .overlay { shape.strokeBorder(.primary.opacity(contrast == .increased ? 0.6 : 0.12)) }
                    .transition(.opacity)
            }
            if !isAside { Spacer(minLength: 0) }
        }
        .padding(8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: page.hoveredLink.isEmpty)
        // VoiceOver says a link's own name.
        .accessibilityHidden(true)
    }
}
