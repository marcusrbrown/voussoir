import AppKit
import SwiftUI
import VoussoirCore

/// Has VoiceOver say something that otherwise only shows.
func announce(_ text: String) {
    #if DEBUG
    if AccessibilityCheck.isRecording { AccessibilityCheck.announced.append(text) }
    #endif
    NSAccessibility.post(element: NSApp.mainWindow ?? NSApp as Any, notification: .announcementRequested, userInfo: [
        .announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue,
    ])
}

extension BrowserModel {
    /// What an agent does in the tab, or that one has used it.
    func agentNote(on id: Tab.ID) -> String? {
        session.agentWork[id].map { "\($0.agent) \($0.step)" } ?? session.agentMarks[id].map { "Used by \($0)" }
    }

    func glanceNote(on id: Tab.ID) -> String? {
        session.glances[id].map { "“\($0.title.isEmpty ? $0.url : $0.title)” is open over this page" }
    }

    func isAudible(_ id: Tab.ID) -> Bool { pages[id]?.isAudible == true || session.glances[id]?.isAudible == true }

    /// What a tab's row shows beside its name, in words.
    func state(of tab: Tab) -> String {
        var parts: [String] = []
        if tab.home != nil, pages[tab.id] == nil { parts.append("Not loaded") }
        if pages[tab.id]?.hasCrashed == true { parts.append("Crashed") }
        if isAudible(tab.id) { parts.append("Playing sound") }
        return (parts + [glanceNote(on: tab.id), agentNote(on: tab.id)].compactMap { $0 }).joined(separator: ", ")
    }
}

extension View {
    /// Makes a row do what a click does for the keyboard and VoiceOver too. It is no Button, as that would keep the row from
    /// being dragged. `isOff` while the row holds a text field, which needs Return and the space bar itself.
    func activates(isOff: Bool = false, _ action: @escaping () -> Void) -> some View {
        onTapGesture(perform: action)
            .focusable(interactions: .activate)
            .onKeyPress(keys: [.return, .space]) { _ in
                if isOff { return .ignored }
                action()
                return .handled
            }
            .accessibilityElement(children: isOff ? .contain : .ignore)
            .accessibilityAddTraits(isOff ? [] : .isButton)
            .accessibilityAction { if !isOff { action() } }
    }

    /// The fill of a row or a tile.
    func surface(_ opacity: Double, radius: CGFloat, isSelected: Bool = false) -> some View {
        modifier(Surface(opacity: opacity, shape: RoundedRectangle(cornerRadius: radius, style: .continuous), isSelected: isSelected))
    }

    /// The thin line around a bar.
    func edge(_ shape: some InsettableShape) -> some View { modifier(Edge(shape: shape)) }

    /// What a bar lies on, over a page.
    func backdrop(_ shape: some Shape) -> some View { modifier(Backdrop(shape: shape)) }
}

private struct Surface: ViewModifier {
    let opacity: Double
    let shape: RoundedRectangle
    let isSelected: Bool
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiates

    func body(content: Content) -> some View {
        content
            .background(.primary.opacity(contrast == .increased ? opacity * 1.5 : opacity), in: shape)
            .overlay { if isSelected, contrast == .increased || differentiates { shape.strokeBorder(.primary.opacity(0.8), lineWidth: 1.5) } }
    }
}

private struct Edge<S: InsettableShape>: ViewModifier {
    let shape: S
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View { content.overlay { shape.strokeBorder(.primary.opacity(contrast == .increased ? 0.6 : 0.12)) } }
}

private struct Backdrop<S: Shape>: ViewModifier {
    let shape: S
    @Environment(\.accessibilityReduceTransparency) private var isOpaque

    func body(content: Content) -> some View {
        content.background(isOpaque ? AnyShapeStyle(Color(nsColor: .windowBackgroundColor)) : AnyShapeStyle(.regularMaterial), in: shape)
    }
}
