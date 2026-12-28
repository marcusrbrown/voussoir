import AppKit
import SwiftUI
import VoussoirCore

enum SettingsWindow {
    private static var window: NSWindow?

    static func show(model: BrowserModel, app: AppDelegate) {
        let window = window ?? make(model: model, app: app)
        self.window = window
        window.makeKeyAndOrderFront(nil)
    }

    static func make(model: BrowserModel, app: AppDelegate) -> NSWindow {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 580, height: 640), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        window.title = "Settings"
        window.isReleasedWhenClosed = false
        window.contentMinSize = NSSize(width: 480, height: 360)
        let content = NSHostingView(rootView: SettingsView(model: model, becomeDefault: app.becomeDefaultBrowser))
        content.sizingOptions = []
        window.contentView = content
        window.center()
        return window
    }
}

struct SettingsView: View {
    let model: BrowserModel
    let becomeDefault: () -> Void
    @State private var isDefault = AppDelegate.isDefaultBrowser

    private var preferences: Binding<Preferences> { Binding { model.workspace.preferences } set: { model.setPreferences($0) } }

    var body: some View {
        Form {
            Section {
                LabeledContent("Default browser") {
                    if isDefault { Text("Voussoir").foregroundStyle(.secondary) } else { Button("Make Voussoir the Default", action: becomeDefault) }
                }
                SearchPicker(template: preferences.searchTemplate)
                Toggle("Block ads with uBlock Origin", isOn: Binding { model.workspace.blocksAds } set: { model.setBlocksAds($0) })
            }
            Section("Today tabs") {
                Picker("Archive after", selection: preferences.archiveAfterHours) {
                    Text("12 hours").tag(Int?(12))
                    Text("1 day").tag(Int?(24))
                    Text("1 week").tag(Int?(24 * 7))
                    Text("30 days").tag(Int?(24 * 30))
                    Divider()
                    Text("Never").tag(Int?.none)
                }
            }
            Section {
                // The chosen space can be gone.
                Picker("Open in", selection: Binding { preferences.wrappedValue.linkSpaceID.flatMap(model.workspace.space)?.id } set: { preferences.wrappedValue.linkSpaceID = $0 }) {
                    Text("A little window").tag(Space.ID?.none)
                    Divider()
                    ForEach(model.workspace.spaces) { Text($0.name).tag(Optional($0.id)) }
                }
                ForEach(model.workspace.routes) { RouteRow(model: model, route: $0) }
                Button("Add Rule", systemImage: "plus") {
                    model.setRoutes(model.workspace.routes + [LinkRoute(match: .contains(""), spaceID: model.workspace.activeSpaceID)])
                }
            } header: {
                Text("Links from other apps")
            } footer: {
                Text("The first rule that fits a link picks its space.").font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in isDefault = AppDelegate.isDefaultBrowser }
    }
}

private struct SearchPicker: View {
    @Binding var template: String
    @State private var isCustom: Bool
    @State private var typed: String

    init(template: Binding<String>) {
        _template = template
        let isCustom = !SearchEngine.all.contains { $0.template == template.wrappedValue }
        _isCustom = State(initialValue: isCustom)
        _typed = State(initialValue: isCustom ? template.wrappedValue : "")
    }

    var body: some View {
        Picker("Search with", selection: Binding { isCustom ? "" : template } set: { choice in
            isCustom = choice.isEmpty
            if !choice.isEmpty { template = choice }
        }) {
            ForEach(SearchEngine.all, id: \.template) { Text($0.name).tag($0.template) }
            Divider()
            Text("Another address").tag("")
        }
        if isCustom {
            TextField("Address", text: $typed, prompt: Text("https://example.com/search?q=%s"))
                .onChange(of: typed) { if SearchEngine.isUsable(typed) { template = typed } }
            if !SearchEngine.isUsable(typed) {
                Text("Type the engine's address with %s in place of the words.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

private struct RouteRow: View {
    let model: BrowserModel
    let route: LinkRoute

    private enum Kind { case contains, equals }

    private var parts: (kind: Kind, text: String) {
        switch route.match {
        case .contains(let text): (.contains, text)
        case .equals(let text): (.equals, text)
        }
    }

    private func change(kind: Kind? = nil, text: String? = nil, space: Space.ID? = nil) {
        var new = route
        let text = text ?? parts.text
        new.match = (kind ?? parts.kind) == .contains ? .contains(text) : .equals(text)
        new.spaceID = space ?? route.spaceID
        model.setRoutes(model.workspace.routes.map { $0.id == route.id ? new : $0 })
    }

    var body: some View {
        HStack {
            Picker("Address", selection: Binding { parts.kind } set: { change(kind: $0) }) {
                Text("Contains").tag(Kind.contains)
                Text("Is").tag(Kind.equals)
            }
            .fixedSize()
            TextField("Text", text: Binding { parts.text } set: { change(text: $0) }, prompt: Text("github.com"))
            Picker("Space", selection: Binding { route.spaceID } set: { change(space: $0) }) {
                ForEach(model.workspace.spaces) { Text($0.name).tag($0.id) }
                // A rule can outlive its space.
                if model.workspace.space(route.spaceID) == nil { Text("Deleted space").tag(route.spaceID) }
            }
            .fixedSize()
            IconButton("arrow.up", help: "Move Up", size: 22, action: moveUp).disabled(model.workspace.routes.first?.id == route.id)
            IconButton("trash", help: "Delete Rule", size: 22) { model.setRoutes(model.workspace.routes.filter { $0.id != route.id }) }
        }
        .labelsHidden()
    }

    private func moveUp() {
        var routes = model.workspace.routes
        guard let index = routes.firstIndex(where: { $0.id == route.id }), index > 0 else { return }
        routes.swapAt(index, index - 1)
        model.setRoutes(routes)
    }
}
