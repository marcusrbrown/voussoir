#if DEBUG
import AppKit
import VoussoirCore

/// Goes through the app the way VoiceOver does: by the names, values and actions in its accessibility tree.
enum AccessibilityCheck {
    /// What VoiceOver was asked to say, while the check runs. It can be about private tabs.
    static var announced: [String] = []
    static var isRecording = false

    /// A part of the tree. SwiftUI's and Chromium's know some of AppKit's methods each, so every one is asked for first.
    struct Element {
        let object: NSObject
        let depth: Int

        private func ask(_ name: String) -> Any? {
            let selector = Selector((name))
            return object.responds(to: selector) ? object.perform(selector)?.takeUnretainedValue() : nil
        }
        private func call(_ name: String) -> Bool {
            let selector = Selector((name))
            guard object.responds(to: selector) else { return false }
            typealias Method = @convention(c) (NSObject, Selector) -> Bool
            return unsafeBitCast(object.method(for: selector), to: Method.self)(object, selector)
        }

        var role: String { ask("accessibilityRole") as? String ?? "" }
        var label: String { [ask("accessibilityLabel"), ask("accessibilityTitle")].compactMap { $0 as? String }.first { !$0.isEmpty } ?? "" }
        var value: String { ask("accessibilityValue").map { "\($0)" } ?? "" }
        var isSelected: Bool { call("isAccessibilitySelected") }
        var isFocused: Bool { call("isAccessibilityFocused") }
        var children: [NSObject] { (ask("accessibilityChildren") as? [Any] ?? []).compactMap { $0 as? NSObject } }
        var actions: [NSAccessibilityCustomAction] { ask("accessibilityCustomActions") as? [NSAccessibilityCustomAction] ?? [] }
        func press() -> Bool { call("accessibilityPerformPress") }
        func increment() -> Bool { call("accessibilityPerformIncrement") }
        func decrement() -> Bool { call("accessibilityPerformDecrement") }
        func act(_ name: String) -> Bool { actions.first { $0.name == name }?.handler?() ?? false }

        var line: String {
            String(repeating: "  ", count: depth) + role + " “\(label)”" + (value.isEmpty ? "" : " = \(value.prefix(120))") + (isSelected ? " selected" : "")
                + (actions.isEmpty ? "" : " \(actions.map(\.name))")
        }
    }

    /// Everything below `root`, from top to bottom. `intoPages`: also what the pages say themselves.
    static func tree(_ root: NSObject, intoPages: Bool = true, depth: Int = 0) -> [Element] {
        let element = Element(object: root, depth: depth)
        guard depth < 60, intoPages || element.role != "AXWebArea" else { return [element] }
        return [element] + element.children.flatMap { tree($0, intoPages: intoPages, depth: depth + 1) }
    }

    /// As VoiceOver does when it starts. Before that, SwiftUI and Chromium have no tree.
    static func turnOn() {
        let setValue = "accessibilitySetValue:forAttribute:"
        NSApp.perform(Selector(setValue), with: NSNumber(value: true), with: "AXEnhancedUserInterface")
    }

    /// Has the app believe that one of macOS's display settings is on.
    private static func pretend(_ setting: String) {
        guard let method = class_getInstanceMethod(NSWorkspace.self, Selector(setting)) else { return print("FAIL no setting \(setting)") }
        let isOn: @convention(block) (AnyObject) -> Bool = { _ in true }
        method_setImplementation(method, imp_implementationWithBlock(isOn))
        NSWorkspace.shared.notificationCenter.post(name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: NSWorkspace.shared)
    }

    /// The command bar's rows.
    static func rows(in main: MainView) -> [Element] {
        tree(main, intoPages: false).first { $0.role == "AXGroup" && $0.label == "Command Bar" }.map { tree($0.object).filter { $0.role == "AXButton" } } ?? []
    }

    static func run(_ request: CheckRequest, app: AppDelegate) {
        Task {
            var failures = 0
            @MainActor func check(_ name: String, _ passed: Bool, _ detail: Any?) {
                if !passed { failures += 1 }
                print("\(passed ? "PASS" : "FAIL") \(name)\(passed ? "" : ": \(detail ?? "nil")")")
            }
            let model = app.windows[0].model, window = app.windows[0].window!, main = window.contentView as! MainView
            // Its page gives it another title.
            let left = model.workspace.activeSpace.pinned.flatMap(\.tabs).first { $0.title == "left" }!.id
            @MainActor func all(intoPages: Bool = true) -> [Element] { tree(main, intoPages: intoPages) }
            @MainActor func find(_ role: String, _ label: String) -> Element? { all().first { $0.role == role && $0.label == label } }
            @MainActor func ours() -> String { all(intoPages: false).map(\.line).joined(separator: "\n") }
            @MainActor func id(_ title: String) -> Tab.ID { model.workspace.spaces.flatMap { $0.pinned + $0.today }.flatMap(\.tabs).first { $0.title == title }!.id }
            @MainActor func hit(_ key: String, _ code: UInt16) {
                window.sendEvent(NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                    characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: code)!)
            }
            @MainActor func type(_ text: String) { (window.firstResponder as? NSTextView)?.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0)) }

            announce("Before the check")
            check("nothing is recorded outside the check", announced.isEmpty, announced)
            isRecording = true
            turnOn()
            model.open("\(request.origin)/form")
            check("a page's own parts are there", await UICheck.until(seconds: 15) { find("AXButton", "Save it") != nil }, all().map(\.line).joined(separator: "\n"))
            try? all().map(\.line).joined(separator: "\n").write(to: request.folder.appending(path: "accessibility.txt"), atomically: true, encoding: .utf8)

            check("the open tab is selected", await UICheck.until { find("AXButton", "Page form")?.isSelected == true }, ours())
            check("and only that", all(intoPages: false).filter { $0.role == "AXButton" && $0.isSelected }.map(\.label) == ["Page form", "Work"], ours())
            check("the address is read, and that it is not encrypted", find("AXButton", "Address")?.value == "127.0.0.1, not encrypted", find("AXButton", "Address")?.value)
            check("a pinned tab says that it is not loaded", find("AXButton", "issues")?.value == "Not loaded", find("AXButton", "issues")?.line)
            check("the parts of the sidebar have headings", ["Work", "Today"].allSatisfy { name in all(intoPages: false).contains { $0.role == "AXHeading" && [$0.label, $0.value].contains(name) } }, ours())
            let nameless = all(intoPages: false).filter { ["AXButton", "AXTextField", "AXMenuButton", "AXPopUpButton", "AXSplitter"].contains($0.role) && $0.label.isEmpty }
            check("everything to press has a name", nameless.isEmpty, nameless.map(\.line))

            check("a folder is one button", find("AXButton", "Reference")?.value == "Folder, expanded" && find("AXButton", "Move") == nil, ours())
            check("which closes it", find("AXButton", "Reference")?.press() == true && find("AXButton", "Reference") != nil, nil)
            check("with its tabs", await UICheck.until { find("AXButton", "Reference")?.value == "Folder, collapsed" && find("AXButton", "swift") == nil }, ours())
            @MainActor func pinned() -> [String] { model.workspace.activeSpace.pinned.flatMap(\.tabs).map(\.title) }
            check("a row moves without the mouse", find("AXButton", "issues")?.act("Move Up") == true && pinned() == ["issues", "swift", "webkit", "left", "right"], pinned())
            check("and a tab closes", find("AXButton", "mail")?.act("Close Tab") == true && !model.workspace.activeSpace.today.flatMap(\.tabs).contains { $0.title == "mail" }, find("AXButton", "mail")?.line)

            // A row takes Return and the space bar for itself, but not from its text field.
            model.renaming = id("issues")
            check("the field for a new name has a name", await UICheck.until { find("AXTextField", "Name") != nil && window.firstResponder is NSTextView }, ours())
            hit(" ", 49)
            type("two words")
            hit(" ", 49)
            hit("\r", 36)
            let name = { model.workspace.tab(id("issues"))?.name }
            check("and takes spaces", await UICheck.until { model.renaming == nil && name()?.trimmingCharacters(in: .whitespaces) == "two words" }, name())
            check("without opening the tab", model.selectedTab?.title == "Page form", model.selectedTab?.title)

            model.select(left)
            _ = await UICheck.until { find("AXSplitter", "Divider after Page left") != nil }
            let split = { model.workspace.split(with: model.workspace.activeSpace.selectedTabID!)?.fractions.first }
            check("the gap between panes can be moved", find("AXSplitter", "Divider after Page left")?.increment() == true && split().map { abs($0 - 0.55) < 0.001 } == true, (split(), ours()))
            check("it says where it is", find("AXSplitter", "Divider after Page left")?.value == "55 percent", find("AXSplitter", "Divider after Page left")?.line)
            let width = find("AXSplitter", "Sidebar Width")?.value
            check("so can the sidebar's edge", find("AXSplitter", "Sidebar Width")?.increment() == true, nil)
            main.layoutSubtreeIfNeeded()
            check("which is wider then", find("AXSplitter", "Sidebar Width")?.value != width, width)
            _ = find("AXSplitter", "Sidebar Width")?.decrement()

            model.commandBar = .newTab
            _ = await UICheck.until { window.firstResponder is NSTextView }
            type("e")
            _ = await UICheck.until { rows(in: main).first?.label.hasPrefix("e, ") == true }
            announced = []
            hit("\u{F701}", 125)
            check("an arrow key says what it has chosen", await UICheck.until { announced.count == 1 && rows(in: main).filter(\.isSelected).map(\.label) == announced }, (announced, rows(in: main).map(\.line)))
            // Tabs can go, or get other titles, while the bar is open.
            for _ in 0..<10 { hit("\u{F701}", 125) }
            let before = rows(in: main).count
            ["webkit", "news"].forEach { model.delete(id($0)) }
            check("with fewer results, the last one is chosen", await UICheck.until { rows(in: main).count < before && rows(in: main).last?.isSelected == true }, rows(in: main).map(\.line))
            announced = []
            hit("\u{F700}", 126)
            check("the arrow keys go on from there", await UICheck.until { rows(in: main).dropLast().last?.isSelected == true } && announced == rows(in: main).filter(\.isSelected).map(\.label), (announced, rows(in: main).map(\.line)))
            check("the bar has a name", find("AXGroup", "Command Bar") != nil, ours())
            hit("\r", 36)
            check("and Return takes it", await UICheck.until { model.commandBar == nil }, model.commandBar)

            model.open("\(request.origin)/form")
            _ = await UICheck.until { model.selectedTab?.title == "Page form" && model.currentPage?.isLoading == false }
            announced = []
            model.isFinding = true
            _ = await UICheck.until { window.firstResponder is NSTextView }
            type("page")
            check("finding says how much there is", await UICheck.until { announced.last?.hasPrefix("1 of ") == true }, announced)
            model.isFinding = false

            announced = []
            model.page(model.currentPage!, opensWindow: "\(request.origin)/next", .glance)
            check("a glance is announced", await UICheck.until { announced == ["A link is open over this page"] }, announced)
            let isRead = await UICheck.until(seconds: 15) { all().contains { [$0.label, $0.value].contains("This page is next") } }
            check("and is all there is to read there", isRead && find("AXButton", "Save it") == nil && find("AXButton", "Close") != nil && find("AXButton", "Open as Tab") != nil, all().map(\.line).joined(separator: "\n"))
            model.closeGlance()
            check("until it closes", await UICheck.until(seconds: 15) { find("AXButton", "Save it") != nil }, ours())

            announced = []
            (model.currentPage as? ChromiumPage)?.load("chrome://crash")
            check("so is a crash", await UICheck.until(seconds: 15) { announced.contains("This page crashed") && find("AXButton", "Load It Again") != nil }, (announced, ours()))

            // macOS's settings, as if the user had switched them on.
            model.select(left)
            main.layoutSubtreeIfNeeded()
            @MainActor func picture(_ name: String) async {
                try? await Task.sleep(for: .milliseconds(600))
                await UICheck.snapshot(main, model: model, to: request.folder.appending(path: "\(name).png"))
            }
            await picture("26-no-setting")
            let plain = UICheck.drawing(of: main).tiffRepresentation
            pretend("accessibilityDisplayShouldDifferentiateWithoutColor")
            await picture("27-without-color")
            check("without color, the chosen tab looks different", UICheck.drawing(of: main).tiffRepresentation != plain, nil)
            pretend("accessibilityDisplayShouldIncreaseContrast")
            for (appearance, name) in [(NSAppearance.Name.accessibilityHighContrastAqua, "28-more-contrast"), (.accessibilityHighContrastDarkAqua, "29-more-contrast-dark")] {
                window.appearance = NSAppearance(named: appearance)
                await picture(name)
            }
            pretend("accessibilityDisplayShouldReduceTransparency")
            model.commandBar = .newTab
            await picture("30-less-transparency")
            print("DONE failures=\(failures)")
            NSApp.terminate(nil)
        }
        UICheck.limit()
    }
}
#endif
