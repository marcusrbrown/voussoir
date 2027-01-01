import AppKit
import VoussoirCore

private final class Action: NSObject, NSMenuItemValidation {
    private let body: () -> Void
    /// Whether the item has a checkmark; nil disables it.
    private let isOn: () -> Bool?

    init(isOn: @escaping () -> Bool? = { false }, _ body: @escaping () -> Void) {
        self.isOn = isOn
        self.body = body
    }

    @objc func run(_ sender: Any?) { body() }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        let isOn = isOn()
        item.state = isOn == true ? .on : .off
        return isOn != nil
    }
}

/// A menu item that runs a closure.
private func command(
    _ title: String, _ key: String = "", _ modifiers: NSEvent.ModifierFlags = .command, isOn: @escaping () -> Bool? = { false },
    _ body: @escaping () -> Void
) -> NSMenuItem {
    let action = Action(isOn: isOn, body)
    let item = NSMenuItem(title: title, action: #selector(Action.run(_:)), keyEquivalent: key)
    item.keyEquivalentModifierMask = modifiers
    item.target = action
    // A target is not retained; this keeps it for as long as the item.
    item.representedObject = action
    return item
}

enum Menus {
    private static let left = String(UnicodeScalar(NSLeftArrowFunctionKey)!)
    private static let right = String(UnicodeScalar(NSRightArrowFunctionKey)!)
    private static let up = String(UnicodeScalar(NSUpArrowFunctionKey)!)
    private static let down = String(UnicodeScalar(NSDownArrowFunctionKey)!)

    /// Shortcuts a page never sees, as in Chrome: tabs, windows, spaces and quitting.
    static func isReserved(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        switch modifiers {
        case .command: return ["t", "w", "n", "q"].contains(key) || (key.count == 1 && "123456789".contains(key))
        case [.command, .shift]: return ["t", "w", "n"].contains(key)
        case .control: return key == "\t" || (key.count == 1 && "123456789".contains(key))
        case [.control, .shift]: return key == "\t" || key == "\u{19}"
        case [.command, .option]: return [left, right, up, down].contains(key)
        default: return false
        }
    }

    static func install(app: AppDelegate) {
        /// The window the user is in.
        var model: BrowserModel { app.frontModel! }
        /// For what a private window has no part in.
        var main: BrowserModel { app.model! }
        let restoreOrder = command("Restore Window Order", isOn: { app.canRestoreOrder ? false : nil }) { app.restoreOrder() }
        restoreOrder.toolTip = """
            Puts full screen windows back between those of other apps, where they were when you last quit Voussoir. The Dock restarts, which can bring back minimized windows.
            Not available while they are there already, or when Voussoir does not know their places yet.
            """
        /// The page the user is looking at: a little window's when that is in front.
        func page() -> Page? { LittleWindowController.key?.currentPage ?? model.frontPage }

        let bar = NSMenu()
        func menu(_ title: String, _ items: [NSMenuItem]) {
            let item = NSMenuItem()
            item.submenu = NSMenu(title: title)
            item.submenu!.items = items
            bar.addItem(item)
        }
        func system(_ title: String, _ action: Selector, _ key: String = "", _ modifiers: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
            item.keyEquivalentModifierMask = modifiers
            return item
        }

        menu("Voussoir", [
            system("About Voussoir", #selector(NSApplication.orderFrontStandardAboutPanel(_:))),
            .separator(),
            command("Check for Updates…", isOn: { main.session.updater?.isBusy == false ? false : nil }) {
                SettingsWindow.show(model: main, app: app)
                main.session.updater?.check(byUser: true)
            },
            command("Settings…", ",") { SettingsWindow.show(model: main, app: app) },
            .separator(),
            command("Extensions") {
                app.showMainWindow()
                main.open("chrome://extensions")
            },
            command("Import from Arc…") { app.importFromArc() },
            .separator(),
            system("Hide Voussoir", #selector(NSApplication.hide(_:)), "h"),
            system("Hide Others", #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option]),
            .separator(),
            system("Quit Voussoir", #selector(NSApplication.terminate(_:)), "q"),
        ])
        menu("File", [
            command("New Tab", "t") {
                app.showFrontWindow()
                model.commandBar = .newTab
            },
            command("New Window", "n") { app.openNewWindow() },
            command("New Private Window", "n", [.command, .shift]) { app.openPrivateWindow() },
            command("Open Address…", "l") {
                app.showFrontWindow()
                model.commandBar = model.currentPage == nil ? .newTab : .editAddress
            },
            command("Reopen Closed Tab", "t", [.command, .shift]) { model.reopenLast() },
            .separator(),
            command("Keep as Tab", "o") { if let little = LittleWindowController.key { little.adopt() } else { model.keepGlance() } },
            command("Close Tab", "w") {
                guard let window = app.frontWindow else { return }
                if let key = NSApp.keyWindow, key !== window { return key.performClose(nil) }
                // Not while the window is closed or minimized.
                guard window.isVisible else { return }
                if model.commandBar != nil { return model.commandBar = nil }
                if model.glance != nil { return model.closeGlance() }
                if model.isPrivate, model.selectedTab == nil { window.performClose(nil) } else { model.closeSelected() }
            },
            system("Close Window", #selector(NSWindow.performClose(_:)), "w", [.command, .shift]),
            .separator(),
            command("Print…", "p") { page()?.print() },
        ])
        menu("Edit", [
            system("Undo", Selector(("undo:")), "z"),
            system("Redo", Selector(("redo:")), "z", [.command, .shift]),
            .separator(),
            system("Cut", #selector(NSText.cut(_:)), "x"),
            system("Copy", #selector(NSText.copy(_:)), "c"),
            system("Paste", #selector(NSText.paste(_:)), "v"),
            system("Paste and Match Style", #selector(NSTextView.pasteAsPlainText(_:)), "v", [.command, .shift]),
            system("Select All", #selector(NSText.selectAll(_:)), "a"),
            .separator(),
            command("Copy Link to Page", "c", [.command, .shift]) { page().map { copyToPasteboard($0.url) } },
            .separator(),
            command("Find…", "f") { if model.currentPage != nil { model.isFinding = true } },
        ])
        menu("View", [
            command("Toggle Sidebar", "s") { model.isSidebarVisible.toggle() },
            .separator(),
            command("Reload", "r") { page()?.reload() },
            command("Reload Without Cache", "r", [.command, .shift]) { page()?.reload(ignoringCache: true) },
            command("Back", "[") { page()?.goBack() },
            command("Forward", "]") { page()?.goForward() },
            .separator(),
            command("Actual Size", "0") { page()?.zoom(by: nil) },
            command("Zoom In", "+") { page()?.zoom(by: 1) },
            command("Zoom Out", "-") { page()?.zoom(by: -1) },
            .separator(),
            command("Use Safari's Engine for This Site", isOn: {
                // Only for tabs: a little window or a glance in front has a page of its own.
                LittleWindowController.key != nil || model.glance != nil ? nil : model.currentPage.flatMap { $0.url.hasPrefix("http") ? $0 is WebKitPage : nil }
            }) { model.switchEngine() },
            command("Copy Login to Safari's Engine", isOn: {
                LittleWindowController.key == nil && model.glance == nil && model.currentPage.map { $0 is WebKitPage && model.session.canCopyLogin(for: $0.url) } == true ? false : nil
            }) { Task { await model.copyLogin() } },
            command("Developer Tools", "i", [.command, .option]) { page()?.toggleDevTools() },
            system("Enter Full Screen", #selector(NSWindow.toggleFullScreen(_:)), "f", [.command, .control]),
        ])
        menu("Tabs", [
            command("Recent Tabs", "\t", .control) { if LittleWindowController.key == nil { model.switchTab(by: 1) } },
            command("Recent Tabs Backwards", "\t", [.control, .shift]) { if LittleWindowController.key == nil { model.switchTab(by: -1) } },
            .separator(),
            command("Next Tab", down, [.command, .option]) { model.step(by: 1) },
            command("Previous Tab", up, [.command, .option]) { model.step(by: -1) },
            .separator(),
            command("Move Tab Up", up, [.command, .option, .shift]) { model.selectedTab.map { model.shift($0.id, by: -1) } },
            command("Move Tab Down", down, [.command, .option, .shift]) { model.selectedTab.map { model.shift($0.id, by: 1) } },
            command("Pin or Unpin Tab", "d") { model.selectedTab.map { model.togglePin($0.id) } },
            command("New Folder") { model.addFolder() },
            command("Stop Agents", ".", [.command, .option], isOn: { main.workspace.preferences.agentsMayAct ? false : nil }) { main.stopAgents() },
            .separator(),
        ] + (1...9).map { number in command("Tab \(number)", "\(number)") { model.selectTab(at: number - 1) } })
        menu("Spaces", [
            command("Next Space", right, [.command, .option]) { model.stepSpace(by: 1) },
            command("Previous Space", left, [.command, .option]) { model.stepSpace(by: -1) },
            .separator(),
        ] + (1...9).map { number in command("Space \(number)", "\(number)", .control) { model.showSpace(at: number - 1) } })
        menu("Window", [
            system("Minimize", #selector(NSWindow.performMiniaturize(_:)), "m"),
            command("Main Window", "0", [.command, .option]) { app.showMainWindow() },
            restoreOrder,
        ])
        NSApp.mainMenu = bar
        NSApp.windowsMenu = bar.items.last?.submenu
    }
}
