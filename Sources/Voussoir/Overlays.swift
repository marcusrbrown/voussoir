import SwiftUI
import VoussoirCore

/// The command bar, over the whole window. A click outside it or Esc closes it.
struct CommandBarOverlay: View {
    let model: BrowserModel
    @State private var text: String
    @State private var selection = 0
    @FocusState private var isFocused: Bool

    init(model: BrowserModel) {
        self.model = model
        _text = State(initialValue: model.commandBar == .editAddress ? model.currentPage?.url ?? "" : "")
    }

    private var suggestions: [CommandBar.Suggestion] { CommandBar.suggestions(for: text, in: model.workspace) }

    var body: some View {
        let rows = suggestions
        ZStack(alignment: .top) {
            Color.black.opacity(0.001).contentShape(.rect).onTapGesture(perform: close)
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField("Search or enter an address", text: $text)
                        .textFieldStyle(.plain)
                        .font(.system(size: 18))
                        .focused($isFocused)
                        .onSubmit { run(rows) }
                }
                .padding(.horizontal, 16)
                .frame(height: 54)
                if !rows.isEmpty {
                    Divider()
                    VStack(spacing: 2) {
                        ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                            SuggestionRow(model: model, suggestion: row, isSelected: index == selection)
                                .onHover { if $0 { selection = index } }
                                .onTapGesture { perform(row) }
                        }
                    }
                    .padding(8)
                }
            }
            .background(Color(nsColor: .windowBackgroundColor), in: .rect(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.primary.opacity(0.12)))
            .shadow(color: .black.opacity(0.3), radius: 30, y: 12)
            .frame(maxWidth: 640)
            .padding(.horizontal, 24)
            .padding(.top, 120)
        }
        .onAppear {
            isFocused = true
            // The address is selected whole, so typing replaces it.
            Task { NSApp.keyWindow?.firstResponder?.tryToPerform(#selector(NSText.selectAll(_:)), with: nil) }
        }
        .onChange(of: text) { selection = 0 }
        .onKeyPress(.downArrow) { selection = min(selection + 1, rows.count - 1); return .handled }
        .onKeyPress(.upArrow) { selection = max(selection - 1, 0); return .handled }
        .onExitCommand(perform: close)
    }

    private func close() {
        model.commandBar = nil
        model.currentPage?.focus()
    }

    private func run(_ rows: [CommandBar.Suggestion]) {
        if rows.indices.contains(selection) { perform(rows[selection]) }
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
        .background(.primary.opacity(isSelected ? 0.1 : 0), in: .rect(cornerRadius: 8, style: .continuous))
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

struct FindBar: View {
    let model: BrowserModel
    let page: Page
    @State private var text = ""
    @FocusState private var isFocused: Bool

    var body: some View {
        HStack(spacing: 6) {
            TextField("Find in page", text: $text)
                .textFieldStyle(.plain)
                .focused($isFocused)
                .frame(width: 180)
                .onSubmit { page.find(text, forward: !NSEvent.modifierFlags.contains(.shift), isNewSearch: false) }
            if let result = page.findResult, !text.isEmpty {
                Text(result.count == 0 ? "No matches" : "\(result.active) of \(result.count)")
                    .foregroundStyle(.secondary).monospacedDigit()
            }
            IconButton("chevron.up", help: "Previous (⇧⌘G)", size: 22) { page.find(text, forward: false, isNewSearch: false) }
            IconButton("chevron.down", help: "Next (⌘G)", size: 22) { page.find(text, isNewSearch: false) }
            IconButton("xmark", help: "Close (Esc)", size: 22, action: close)
        }
        .font(.system(size: 13))
        .padding(.horizontal, 10)
        .frame(height: 36)
        .background(Color(nsColor: .windowBackgroundColor), in: .rect(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.primary.opacity(0.12)))
        .shadow(color: .black.opacity(0.2), radius: 10, y: 4)
        .padding(16)
        .onAppear { isFocused = true }
        .onChange(of: text) { page.find(text, isNewSearch: true) }
        .onExitCommand(perform: close)
        .onDisappear { page.stopFinding() }
    }

    private func close() {
        model.isFinding = false
        page.focus()
    }
}
