import SwiftUI
import VoussoirCore

/// The command bar, over the pages. A click beside it, Esc or choosing a tab in the sidebar closes it.
struct CommandBarOverlay: View {
    let model: BrowserModel
    @State private var text: String
    @State private var selection = 0
    /// Where the pointer was when the rows last changed. Until it moves, it is not choosing the one that came up under it.
    @State private var restingPointer = NSEvent.mouseLocation

    init(model: BrowserModel) {
        self.model = model
        _text = State(initialValue: model.commandBar == .editAddress ? model.frontPage?.url ?? "" : "")
    }

    private var suggestions: [CommandBar.Suggestion] { CommandBar.suggestions(for: text, in: model.workspace) }

    var body: some View {
        let rows = suggestions, current = chosen(of: rows)
        ZStack(alignment: .top) {
            Color.black.opacity(0.001).contentShape(.rect).onTapGesture(perform: close).accessibilityHidden(true)
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    BarField(prompt: "Search or enter an address", text: $text, size: 18) { command in
                        switch command {
                        case #selector(NSResponder.insertNewline): run(rows)
                        case #selector(NSResponder.moveDown): choose(chosen(of: rows) + 1, of: rows)
                        case #selector(NSResponder.moveUp): choose(chosen(of: rows) - 1, of: rows)
                        case #selector(NSResponder.cancelOperation): close()
                        default: return false
                        }
                        return true
                    }
                }
                .padding(.horizontal, 16)
                .frame(height: 54)
                if !rows.isEmpty {
                    Divider()
                    VStack(spacing: 2) {
                        ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                            SuggestionRow(model: model, suggestion: row, isSelected: index == current)
                                .onContinuousHover { if case .active = $0, NSEvent.mouseLocation != restingPointer { selection = index } }
                                .onTapGesture { perform(row) }
                                .accessibilityAction { perform(row) }
                        }
                    }
                    .padding(8)
                }
            }
            .background(Color(nsColor: .windowBackgroundColor), in: .rect(cornerRadius: 14, style: .continuous))
            .edge(.rect(cornerRadius: 14, style: .continuous))
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Command Bar")
            .shadow(color: .black.opacity(0.3), radius: 30, y: 12)
            .frame(maxWidth: 640)
            .padding(.horizontal, 24)
            .padding(.top, 120)
        }
        .onChange(of: text) { (selection, restingPointer) = (0, NSEvent.mouseLocation) }
    }

    private func close() {
        model.commandBar = nil
        model.focusPage()
    }

    /// There can be fewer rows than when it was chosen, as tabs come and go.
    private func chosen(of rows: [CommandBar.Suggestion]) -> Int { min(selection, max(rows.count - 1, 0)) }

    /// The keyboard stays in the text field, so VoiceOver would not notice.
    private func choose(_ wanted: Int, of rows: [CommandBar.Suggestion]) {
        guard !rows.isEmpty else { return }
        let index = min(max(wanted, 0), rows.count - 1)
        (selection, restingPointer) = (index, NSEvent.mouseLocation)
        announce(rows[index].spoken(searchName: model.workspace.preferences.searchName))
    }

    private func run(_ rows: [CommandBar.Suggestion]) {
        if !rows.isEmpty { perform(rows[chosen(of: rows)]) }
    }

    private func perform(_ suggestion: CommandBar.Suggestion) {
        switch suggestion {
        case .go(let input): return model.submit(input)
        case .tab(let tab, _): model.select(tab.id)
        case .archived(let tab): model.restore(tab.id)
        case .space(let space): model.show(space.id)
        }
        close()
    }
}

/// A text field that has the keys, and its whole text selected, from the moment it is in the window. SwiftUI's own gets
/// them later, and until then what the user types goes to the page.
struct BarField: NSViewRepresentable {
    let prompt: String
    @Binding var text: String
    let size: CGFloat
    /// Return, Esc and the arrows, by their AppKit names. True when it did something.
    let onCommand: (Selector) -> Bool

    final class Field: NSTextField {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.makeFirstResponder(self)
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: BarField
        init(_ parent: BarField) { self.parent = parent }

        func controlTextDidChange(_ notification: Notification) {
            if let field = notification.object as? NSTextField { parent.text = field.stringValue }
        }

        func control(_ control: NSControl, textView: NSTextView, doCommandBy command: Selector) -> Bool {
            // Return and the arrows belong to an input method while it is composing.
            !textView.hasMarkedText() && parent.onCommand(command)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> Field {
        let field = Field(string: text)
        field.placeholderString = prompt
        field.setAccessibilityLabel(prompt)
        field.font = .systemFont(ofSize: size)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.cell?.isScrollable = true
        field.lineBreakMode = .byTruncatingTail
        field.delegate = context.coordinator
        field.setContentHuggingPriority(.defaultLow, for: .horizontal)
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: Field, context: Context) {
        context.coordinator.parent = self
        if field.stringValue != text { field.stringValue = text }
    }
}

private extension CommandBar.Suggestion {
    func spoken(searchName: String) -> String {
        switch self {
        case .go(.address(let url)): url
        case .go(.search(let words)): "\(words), Search \(searchName)"
        case .tab(let tab, let spaceName): "\(tab.displayName), \(spaceName)"
        case .archived(let tab): "\(tab.displayName), Archived"
        case .space(let space): "\(space.name), Space"
        }
    }
}

private struct SuggestionRow: View {
    let model: BrowserModel
    let suggestion: CommandBar.Suggestion
    let isSelected: Bool

    var body: some View {
        HStack(spacing: 10) {
            switch suggestion {
            case .go(.address(let url)):
                Image(systemName: "globe").frame(width: 16)
                Text(url).lineLimit(1)
                Spacer()
            case .go(.search(let words)):
                Image(systemName: "magnifyingglass").frame(width: 16)
                Text(words).lineLimit(1)
                Spacer()
                Text("Search \(model.workspace.preferences.searchName)").foregroundStyle(.secondary)
            case .tab(let tab, let spaceName):
                Favicon(model: model, tab: tab, size: 16)
                Text(tab.displayName).lineLimit(1)
                Spacer()
                Text(spaceName).foregroundStyle(.secondary)
            case .archived(let tab):
                Favicon(model: model, tab: tab, size: 16)
                Text(tab.displayName).lineLimit(1)
                Spacer()
                Text("Archived").foregroundStyle(.secondary)
            case .space(let space):
                SpaceIcon(space: space).frame(width: 16)
                Text(space.name)
                Spacer()
                Text("Space").foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 36)
        .surface(isSelected ? 0.1 : 0, radius: 8, isSelected: isSelected)
        .contentShape(.rect)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(suggestion.spoken(searchName: model.workspace.preferences.searchName))
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

struct FindBar: View {
    let model: BrowserModel
    let page: Page
    @State private var text = ""

    private var matches: String? {
        guard let result = page.findResult, !text.isEmpty else { return nil }
        return result.count == 0 ? "No matches" : "\(result.active) of \(result.count)"
    }

    var body: some View {
        HStack(spacing: 6) {
            BarField(prompt: "Find in page", text: $text, size: 13) { command in
                switch command {
                case #selector(NSResponder.insertNewline): page.find(text, forward: !NSEvent.modifierFlags.contains(.shift), isNewSearch: false)
                case #selector(NSResponder.cancelOperation): close()
                default: return false
                }
                return true
            }
            .frame(width: 180)
            if let matches { Text(matches).foregroundStyle(.secondary).monospacedDigit() }
            IconButton("chevron.up", help: "Previous (⇧⌘G)", size: 24) { page.find(text, forward: false, isNewSearch: false) }
            IconButton("chevron.down", help: "Next (⌘G)", size: 24) { page.find(text, isNewSearch: false) }
            IconButton("xmark", help: "Close (Esc)", size: 24, action: close)
        }
        .font(.system(size: 13))
        .padding(.horizontal, 10)
        .frame(height: 36)
        .background(Color(nsColor: .windowBackgroundColor), in: .rect(cornerRadius: 10, style: .continuous))
        .edge(.rect(cornerRadius: 10, style: .continuous))
        .shadow(color: .black.opacity(0.2), radius: 10, y: 4)
        .padding(16)
        .environment(\.showsTips, model.workspace.preferences.showsTips)
        .onChange(of: text) { page.find(text, isNewSearch: true) }
        .onChange(of: matches) { if let matches { announce(matches) } }
        .onDisappear { page.stopFinding() }
    }

    private func close() {
        model.isFinding = false
        model.focusPage()
    }
}
