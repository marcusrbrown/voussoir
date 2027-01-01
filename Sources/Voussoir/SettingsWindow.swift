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
        let content = NSHostingView(rootView: SettingsView(session: model.session, becomeDefault: app.becomeDefaultBrowser))
        content.sizingOptions = []
        window.contentView = content
        window.center()
        return window
    }
}

struct SettingsView: View {
    let session: Session
    let becomeDefault: () -> Void
    @State private var isDefault = AppDelegate.isDefaultBrowser

    /// Whichever window is there: these choices are for all of them.
    private var model: BrowserModel { session.current }
    private var preferences: Binding<Preferences> { Binding { model.workspace.preferences } set: { model.setPreferences($0) } }

    var body: some View {
        Form {
            Section {
                LabeledContent("Default browser") {
                    if isDefault { Text("Voussoir").foregroundStyle(.secondary) } else { Button("Make Voussoir the Default", action: becomeDefault) }
                }
                SearchPicker(preferences: preferences)
                Toggle("Block ads with uBlock Origin", isOn: Binding { model.workspace.blocksAds } set: { model.setBlocksAds($0) })
                Toggle("Show tooltips and link addresses", isOn: preferences.showsTips)
                Toggle("Open links that leave a pinned tab over its page", isOn: preferences.peeksFromPinned)
            }
            if let updater = session.updater { UpdateSection(updater: updater, isOn: preferences.updatesItself) }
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
            AgentSection(model: model, preferences: preferences)
        }
        .formStyle(.grouped)
        .environment(\.showsTips, model.workspace.preferences.showsTips)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in isDefault = AppDelegate.isDefaultBrowser }
    }
}

private struct UpdateSection: View {
    let updater: Updater
    @Binding var isOn: Bool

    var body: some View {
        Section {
            Toggle("Keep Voussoir up to date", isOn: $isOn)
            LabeledContent {
                if updater.isReady { Button("Restart Now") { updater.restart() } }
                if !updater.isBusy { Button("Check Now") { updater.check(byUser: true) } }
            } label: {
                Text(status).fixedSize(horizontal: false, vertical: true)
            }
        } header: {
            Text("Updates")
        } footer: {
            Text("Voussoir asks GitHub every four hours, and builds a new version on this Mac once it has passed its checks.").font(.caption).foregroundStyle(.secondary)
        }
    }

    private var status: String {
        switch updater.phase {
        case .checking: "Asking GitHub…"
        case .building: "Building the new version. This takes a few minutes, and you can go on working."
        case _ where updater.isReady: "A new version is ready. It is installed when you restart or quit Voussoir."
        case .idle, .ready: "Build \(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "")"
        case .current: "This is the newest version."
        case .testBuild: "This is a test build, which stays until you choose Check Now."
        case .failed(let problem): "Could not update. \(problem)"
        }
    }
}

private struct AgentSection: View {
    let model: BrowserModel
    @Binding var preferences: Preferences

    private var command: String { "\(Bundle.main.executablePath ?? "") --mcp" }

    var body: some View {
        Section {
            Toggle("Let agents on this Mac use Voussoir", isOn: $preferences.allowsAgents)
            if preferences.allowsAgents {
                ForEach(model.workspace.profiles) { profile in
                    Toggle("Tabs in \(profile.name)", isOn: Binding { !preferences.profilesHiddenFromAgents.contains(profile.id) } set: { isOn in
                        if isOn { preferences.profilesHiddenFromAgents.remove(profile.id) } else { preferences.profilesHiddenFromAgents.insert(profile.id) }
                    })
                }
                Toggle("Let them click and type", isOn: $preferences.agentsMayAct)
                LabeledContent("MCP command") {
                    Text(command).font(.callout.monospaced()).textSelection(.enabled).lineLimit(2)
                    IconButton("doc.on.doc", help: "Copy", size: 24) { copyToPasteboard(command) }
                }
            }
        } header: {
            Text("Agents")
        } footer: {
            Text("""
                An agent can list, open, show and close your tabs, and read any page in them as you see it, also where you are signed in. It never sees private windows.
                Clicking and typing, it acts as you, with your logins. A bar on the page says what it does and stops it, as does Tabs > Stop Agents.
                """)
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

private struct SearchPicker: View {
    @Binding var preferences: Preferences
    @State private var choice: SearchChoice

    init(preferences: Binding<Preferences>) {
        _preferences = preferences
        _choice = State(initialValue: SearchChoice(template: preferences.wrappedValue.searchTemplate))
    }

    var body: some View {
        Picker("Search with", selection: Binding { choice.isCustom ? nil : choice.template } set: { choice.pick($0) }) {
            ForEach(SearchEngine.all, id: \.template) { Text($0.name).tag(String?($0.template)) }
            Divider()
            Text("Another address").tag(String?.none)
        }
        .onChange(of: choice.template) { preferences.searchTemplate = choice.template }
        if choice.isCustom {
            TextField("Address", text: $choice.typed, prompt: Text("https://example.com/search?q=%s"))
            if !SearchEngine.isUsable(choice.typed) {
                Text("Type the engine's address with %s in place of the words. Until then, searches go to \(preferences.searchName).")
                    .font(.caption).foregroundStyle(.secondary)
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
            IconButton("arrow.up", help: "Move Up", size: 24, action: moveUp).disabled(model.workspace.routes.first?.id == route.id)
            IconButton("trash", help: "Delete Rule", size: 24) { model.setRoutes(model.workspace.routes.filter { $0.id != route.id }) }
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
