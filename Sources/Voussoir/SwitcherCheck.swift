#if DEBUG
import AppKit
import VoussoirCore

/// Goes back and forth between tabs with Control-Tab, as the keyboard would.
enum SwitcherCheck {
    static func run(_ request: CheckRequest, app: AppDelegate) {
        Task {
            var failures = 0
            func check(_ name: String, _ passed: Bool, _ detail: Any?) {
                if !passed { failures += 1 }
                print("\(passed ? "PASS" : "FAIL") \(name)\(passed ? "" : ": \(detail ?? "nil")")")
            }
            let model = app.windows[0].model, window = app.windows[0].window!, main = window.contentView as! MainView
            var isControlDown = false
            model.holdsControl = { isControlDown }
            @MainActor func send(_ type: NSEvent.EventType, _ key: String, _ code: UInt16, _ modifiers: NSEvent.ModifierFlags) {
                NSApp.sendEvent(NSEvent.keyEvent(
                    with: type, location: .zero, modifierFlags: modifiers, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                    characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: code)!)
            }
            @MainActor func tab(_ offset: Int = 1) {
                isControlDown = true
                if model.switcher != nil { return send(.keyDown, offset > 0 ? "\t" : "\u{19}", 48, offset > 0 ? .control : [.control, .shift]) }
                // The menu takes a made-up ⌃⇧⇥ for ⌃⇥. The full screen check presses the real one.
                if offset > 0 { UICheck.press("\t", .control, code: 48) } else { model.switchTab(by: offset) }
            }
            @MainActor func letGo() {
                isControlDown = false
                send(.flagsChanged, "", 59, [])
            }
            @MainActor func title() -> String { model.selectedTab?.title ?? "none" }
            @MainActor func state() -> String {
                "on \(title()), chosen \(model.switcher.map { $0.rows[$0.selection].name } ?? "nothing"), shown \(model.switcher?.isShown == true), rows \(model.workspace.recentRows(without: model.session.putAway).map(\.name))"
            }
            for name in ["one", "two", "three"] {
                model.open("\(request.origin)/\(name)")
                _ = await UICheck.until { title() == "Page \(name)" && model.currentPage?.isLoading == false }
                // For its picture.
                _ = await UICheck.until { model.session.pictures[model.selectedTab!.id] != nil }
            }

            let items = NSApp.mainMenu!.items.flatMap { $0.submenu?.items ?? [] }.filter { $0.title.hasPrefix("Recent Tabs") }
            check("the menu has ⌃⇥ and ⌃⇧⇥", items.map(\.keyEquivalent) == ["\t", "\t"] && items.map(\.keyEquivalentModifierMask) == [.control, [.control, .shift]], items)

            tab()
            letGo()
            check("a tap goes to the tab before", title() == "Page two" && model.switcher == nil, state())
            tab()
            letGo()
            check("and another one back", title() == "Page three", state())
            check("without showing anything", main.overlays.isEmpty, main.overlays)

            tab()
            check("held, it shows the tabs", await UICheck.until { model.switcher?.isShown == true && main.overlays.count == 1 }, state())
            check("the last five, this one first", model.switcher?.rows.map(\.name).prefix(3) == ["Page three", "Page two", "Page one"] && model.switcher?.rows.count == 5, state())
            check("with pictures of them", model.switcher?.rows.prefix(3).allSatisfy { model.session.pictures[$0.id] != nil } == true, model.session.pictures.count)
            await UICheck.snapshot(main, model: model, to: request.folder.appending(path: "31-switcher.png"))
            check("still on the same tab", title() == "Page three", state())
            tab()
            check("each ⇥ goes one on", model.switcher?.selection == 2, state())
            tab(-1)
            tab(-1)
            check("⇧⇥ goes back", model.switcher?.selection == 0, state())
            tab(-1)
            check("and round", model.switcher?.selection == 4, state())
            tab()
            check("both ways", model.switcher?.selection == 0, state())
            send(.keyDown, "\u{1b}", 53, .control)
            check("Esc stays", model.switcher == nil && title() == "Page three", state())
            letGo()
            check("also once ⌃ is let go", title() == "Page three", state())

            tab()
            tab()
            _ = await UICheck.until { model.switcher?.isShown == true }
            letGo()
            check("letting go opens the chosen one", title() == "Page one" && model.switcher == nil, state())
            check("the panel is gone", await UICheck.until { main.overlays.isEmpty }, main.overlays)
            tab(-1)
            check("backwards starts at the other end", model.switcher?.selection == 4, state())
            tab()
            letGo()
            check("back at the first, nothing changes", title() == "Page one" && model.switcher == nil, state())

            // A split is one row.
            let left = model.workspace.activeSpace.pinned.flatMap(\.tabs).first { $0.title == "left" }!.id
            model.select(left)
            let split = model.workspace.split(with: left)!
            check("a split is one row", model.workspace.recentRows(without: model.session.putAway).first?.tabs.count == split.panes.count, state())
            tab()
            _ = await UICheck.until { model.switcher?.isShown == true }
            try? await Task.sleep(for: .milliseconds(300))
            await UICheck.snapshot(main, model: model, to: request.folder.appending(path: "32-switcher-split.png"))
            letGo()
            check("which it leaves as a whole", title() == "Page one", state())
            model.select(split.panes[1].id)
            tab()
            letGo()
            tab()
            letGo()
            check("and comes back to in the same pane", model.selectedTab?.id == split.panes[1].id, state())

            // Closing.
            model.select(left)
            split.panes.forEach { model.close($0.id) }
            check("a pinned tab that was closed, in both panes, is left out", !model.workspace.recentRows(without: model.session.putAway).contains { $0.id == split.id }, state())
            check("and its picture is gone", split.panes.allSatisfy { model.session.pictures[$0.id] == nil }, nil)
            tab()
            letGo()
            check("with no tab open, a tap goes to the last one", title() == "Page one", state())
            tab()
            let next = model.switcher!.rows[1].target
            model.close(next)
            letGo()
            check("a tab closed meanwhile is not opened", title() == "Page one" && model.switcher == nil, state())

            // Another space.
            let other = model.workspace.spaces.first { $0.id != model.workspace.activeSpaceID }!
            model.open("\(request.origin)/far", in: other.id)
            _ = await UICheck.until { title() == "Page far" }
            tab()
            letGo()
            check("it goes to a tab in another space", title() == "Page one" && model.workspace.activeSpaceID != other.id, state())
            tab()
            letGo()
            check("and back", title() == "Page far" && model.workspace.activeSpaceID == other.id, state())
            // By way of the space, which shows the tab it had.
            model.show(model.workspace.spaces.first { $0.id != other.id }!.id)
            tab()
            letGo()
            check("also when the space was changed", title() == "Page far", state())
            _ = model.openBehind("\(request.origin)/agent", in: other.id)
            tab()
            letGo()
            check("not to what an agent opened", title() == "Page one", state())

            // A tab that takes the place of a closed one is not put away any more.
            let behind = model.openBehind("\(request.origin)/agent", in: model.workspace.activeSpaceID)
            model.open("\(request.origin)/short")
            model.closeSelected()
            check("the next tab after a closed one", model.selectedTab?.id == behind && !model.session.putAway.contains(behind), state())

            // What another window still shows was not put away.
            let far = model.workspace.spaces.flatMap(\.today).flatMap(\.tabs).first { $0.title == "Page far" }!.id
            model.togglePin(far)
            app.openNewWindow(inBackground: true)
            _ = await UICheck.until { app.windows.count == 2 }
            let second = app.windows[1].model
            second.select(far)
            model.select(far)
            model.close(far)
            check("a tab that another window shows stays", !model.session.putAway.contains(far) && second.selectedTab?.id == far, state())

            // A window that closes had one pane of the split in front.
            second.select(split.panes[1].id)
            second.select(split.panes[0].id)
            app.windows[1].window!.close()
            _ = await UICheck.until { app.windows.count == 1 }
            let row = model.workspace.recentRows(limit: 9).first { $0.id == split.id }
            check("a closed window leaves the pane that was in front", row?.target == split.panes[0].id, row?.tabs.map(\.lastActiveAt))

            // While Control is held.
            for name in ["first", "second"] {
                model.open("\(request.origin)/\(name)")
                _ = await UICheck.until { title() == "Page \(name)" }
            }
            tab()
            _ = await UICheck.until { model.switcher?.isShown == true }
            NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)
            check("another window that takes the keys ends it", await UICheck.until { model.switcher == nil } && title() == "Page second", state())
            letGo()
            check("for good", title() == "Page second", state())

            let front = model.selectedTab!.id
            let pin = model.workspace.spaces.flatMap(\.pinned).flatMap(\.tabs).first { $0.title == "issues" }!.id
            model.select(pin)
            model.select(front)
            tab()
            let isOnPin = model.switcher?.rows[1].tabs.contains { $0.id == pin } == true
            model.close(pin)
            letGo()
            check("a pinned tab closed meanwhile is not opened either", isOnPin && title() == "Page second" && model.pages[pin] == nil, state())

            AccessibilityCheck.turnOn()
            tab()
            _ = await UICheck.until { model.switcher?.isShown == true }
            main.layoutSubtreeIfNeeded()
            @MainActor func buttons() -> [AccessibilityCheck.Element] {
                AccessibilityCheck.tree(main, intoPages: false).first { $0.label == "Recent Tabs" }.map { AccessibilityCheck.tree($0.object).filter { $0.role == "AXButton" } } ?? []
            }
            // SwiftUI makes them some time after the cards.
            _ = await UICheck.until { !buttons().isEmpty }
            let cards = buttons()
            let third = model.switcher?.rows[2]
            check("the cards are buttons, and one is selected", cards.map(\.label) == model.switcher?.rows.map(\.name) && cards.map(\.isSelected) == [false, true, false, false, false], cards.map(\.line))
            check("any of them can be pressed", cards.count > 2 && cards[2].press() && model.selectedTab?.id == third?.target && model.switcher == nil, state())
            letGo()
            print("DONE failures=\(failures)")
            NSApp.terminate(nil)
        }
        UICheck.limit()
    }
}
#endif
