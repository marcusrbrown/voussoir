#if DEBUG
import AppKit
import VoussoirCore

/// Several windows on the same tabs, and the same ones after a restart. scripts/check-app.sh runs it with
/// VOUSSOIR_CHECK=windows, then windows-again on what that left. The windows stay behind others, which rules out full screen; that has a check of its own.
enum WindowCheck {
    // Every frame here fits a display of 1024 x 768, as GitHub's machines have.

    private static func file(_ request: CheckRequest) -> URL { request.folder.appending(path: "windows.json") }

    static func run(_ request: CheckRequest, app: AppDelegate) {
        Task {
            var failures = 0
            @MainActor func check(_ name: String, _ passed: Bool, _ detail: Any?) {
                if !passed { failures += 1 }
                print("\(passed ? "PASS" : "FAIL") \(name)\(passed ? "" : ": \(detail ?? "nil")")")
            }
            // Checks run behind other apps, so say what AppKit would.
            @MainActor func use(_ controller: MainWindowController) { NotificationCenter.default.post(name: NSWindow.didBecomeMainNotification, object: controller.window) }
            @MainActor func picture(_ controller: MainWindowController, _ name: String) async {
                try? await Task.sleep(for: .milliseconds(500))
                await UICheck.snapshot(controller.window!.contentView as! MainView, model: controller.model, to: request.folder.appending(path: "\(name).png"))
            }

            let first = app.windows[0], one = first.model
            first.window!.setFrame(NSRect(x: 60, y: 120, width: 800, height: 520), display: false)
            one.open("\(request.origin)/shared")
            _ = await UICheck.until { one.selectedTab?.title == "Page shared" }
            let shared = one.selectedTab!.id
            _ = try? await one.currentPage?.evaluate("window.kept = 'yes'")

            app.openNewWindow(inBackground: true)
            let second = app.windows[1], two = second.model
            check("a new window is as large as the one in front", second.window!.frame.size == first.window!.frame.size && second.window!.frame.origin != first.window!.frame.origin, second.window!.frame)
            check("shows the same space with nothing open", two.workspace.activeSpaceID == one.workspace.activeSpaceID && two.selectedTab == nil && two.commandBar == .newTab, two.workspace)
            check("and has the same tabs", two.workspace.withNothingSelected() == one.workspace.withNothingSelected(), nil)

            let view = second.window!.contentView as! MainView
            @MainActor func sidebarTakesClicks() -> Bool {
                view.layoutSubtreeIfNeeded()
                return two.commandBar != nil && view.isSidebar(at: NSPoint(x: 100, y: 300))
            }
            check("its sidebar can be used beside the command bar", await UICheck.until { two.isSidebarVisible && sidebarTakesClicks() }, view.overlays)
            view.pointer = { second.window!.convertPoint(toScreen: NSPoint(x: 600, y: 300)) }
            two.isSidebarVisible = false
            check("a hidden one stays out while there is no tab", await UICheck.until { two.isSidebarPeeking && view.overlays.count == 3 } && sidebarTakesClicks(), view.overlays)
            try? await Task.sleep(for: .milliseconds(800))
            check("wherever the pointer is", two.isSidebarPeeking, nil)
            await picture(second, "15-window-hidden-sidebar")
            view.pointer = { second.window!.convertPoint(toScreen: NSPoint(x: 100, y: 300)) }
            two.select(shared)
            check("choosing a tab there closes the bar", two.commandBar == nil && two.selectedTab?.id == shared, two.commandBar)
            try? await Task.sleep(for: .milliseconds(800))
            check("and leaves the sidebar under the pointer", two.isSidebarPeeking, nil)
            view.pointer = { second.window!.convertPoint(toScreen: NSPoint(x: 600, y: 300)) }
            check("until that goes", await UICheck.until { !two.isSidebarPeeking && view.overlays.isEmpty }, view.overlays)
            app.openNewWindow(inBackground: true)
            check("the next window has a hidden one too", !app.windows[2].model.isSidebarVisible && app.windows[2].model.isSidebarPeeking, nil)
            app.windows[2].window!.close()
            two.isSidebarVisible = true
            use(first)
            use(second)

            two.submit(.address("\(request.origin)/mine"))
            check("a tab opens in its own window", await UICheck.until { two.selectedTab?.title == "Page mine" && two.currentPage?.view.window === second.window }, two.selectedTab)
            check("and is in the other's sidebar", one.selectedTab?.id == shared && one.workspace.tab(two.selectedTab!.id)?.title == "Page mine", one.workspace)
            let mine = two.selectedTab!.id
            two.show(two.workspace.spaces[1].id)
            check("each window has its own space", one.workspace.activeSpace.name == "Work" && two.workspace.activeSpace.name == "Home", nil)

            two.select(shared)
            check("a tab goes to the window that asks for it", await UICheck.until { two.currentPage?.view.window === second.window }, two.currentPage?.view.window)
            let kept = try? await two.currentPage?.evaluate("window.kept") as? String
            check("as it was", kept == "yes" && one.selectedTab?.id == shared, kept)
            check("a picture stands in for it", await UICheck.until { (first.window!.contentView as! MainView).standIns.map { $0.picture != nil } == [true] }, nil)
            await picture(first, "13-window-stand-in")
            await picture(second, "14-window")
            use(first)
            check("and back when that one is used again", await UICheck.until { one.currentPage?.view.window === first.window }, one.currentPage?.view.window)
            check("and the picture is gone", (first.window!.contentView as! MainView).standIns.isEmpty, nil)
            check("menus act on that window", app.frontModel === one, nil)

            one.close(shared)
            check("a tab closed in one window makes way in the other", await UICheck.until { two.selectedTab != nil && two.selectedTab?.id != shared && one.selectedTab?.id == two.selectedTab?.id }, two.selectedTab)
            two.select(mine)
            use(second)
            _ = try? await two.currentPage?.evaluate("window.open('/popup') === null", asUser: true)
            check("a popup opens in its page's window", await UICheck.until { two.selectedTab?.title == "Page popup" && one.selectedTab?.title != "Page popup" }, one.selectedTab)

            let selected = [one.selectedTab?.id, two.selectedTab?.id]
            let behind = two.page(two.currentPage!, popupFor: "\(request.origin)/behind", inBackground: true)
            let popup = two.pages.first { $0.value === behind }?.key
            check("one behind it is in both sidebars", popup != nil && one.workspace.tab(popup!) != nil && two.workspace.tab(popup!) != nil, popup)
            check("and changes neither's tab", [one.selectedTab?.id, two.selectedTab?.id] == selected, selected)
            if let popup { two.close(popup) }

            one.open("\(request.origin)/edited")
            _ = await UICheck.until { one.selectedTab?.title == "Page edited" }
            one.commandBar = .editAddress
            two.close(one.selectedTab!.id)
            check("an address is not edited once its tab is closed in another window", one.commandBar == nil && one.selectedTab != nil, one.commandBar)
            one.commandBar = .editAddress
            one.show(one.workspace.spaces[1].id)
            check("nor in another space", one.commandBar == nil, one.commandBar)
            one.commandBar = .newTab
            one.show(one.workspace.spaces[0].id)
            check("but a new tab can still go there", one.commandBar == .newTab, one.commandBar)
            one.commandBar = nil
            use(second)

            two.page(two.currentPage!, opensWindow: "\(request.origin)/linked", .new)
            check("a page's menu opens a link in a new window", await UICheck.until { app.windows.count == 3 && app.windows[2].model.selectedTab?.title == "Page linked" }, app.windows.count)
            weak let closing = app.windows[2].model
            let seen = app.windows[2].model.selectedTab!.id
            one.updateTab(seen) { $0.lastActiveAt = .distantPast }
            app.windows[2].window!.close()
            check("closing a window forgets it", await UICheck.until { app.windows.count == 2 && closing == nil }, closing)
            check("and its tab was in use until then", one.workspace.tab(seen)!.lastActiveAt > .now - 30, one.workspace.tab(seen)?.lastActiveAt)
            check("but not its tabs", one.workspace.activeTabs.contains { $0.title == "Page linked" } && one.pages.values.contains { $0.title == "Page linked" }, nil)

            // Selected in the first window, in a space it does not show now, and not looked at for a year.
            one.select(mine)
            one.show(one.workspace.spaces[1].id)
            one.updateTab(mine) { $0.lastActiveAt = .distantPast }
            two.show(two.workspace.spaces[1].id)
            use(second)
            two.archiveIdleTabs()
            check("a tab stays while any window has it selected", one.workspace.space(one.workspace.spaces[0].id)?.selectedTabID == mine, one.workspace)

            for window in [one, two] { window.show(window.workspace.spaces[0].id) }

            two.isFullScreen = true
            app.openNewWindow(inBackground: true)
            check("one opened from a full screen window is full screen too", app.windows[2].model.isFullScreen, nil)
            app.windows[2].window!.close()
            first.window!.close()
            second.window!.close()
            check("the last window only hides", app.windows.count == 1 && app.windows[0] === second && second.window!.contentView != nil, app.windows.count)
            app.openNewWindow(inBackground: true)
            check("and is the one a new window shows", app.windows.count == 1 && second.window!.isVisible, app.windows.count)

            // What a restart has to bring back.
            app.openNewWindow(inBackground: true)
            let other = app.windows[1]
            other.window!.setFrame(NSRect(x: 60, y: 120, width: 800, height: 520), display: false)
            other.model.submit(.address("\(request.origin)/other"))
            _ = await UICheck.until { other.model.selectedTab?.title == "Page other" }
            second.window!.setFrame(NSRect(x: 200, y: 160, width: 760, height: 500), display: false)
            two.select(mine)
            two.isSidebarVisible = false
            use(other)
            use(second)
            let views = two.session.windows.map(\.view)
            check("the one used last is saved last", views.count == 2 && views[1].frame == second.window!.frame && !views[1].isSidebarVisible, views)
            try? JSONEncoder().encode(views).write(to: file(request))
            print("DONE failures=\(failures)")
            // As ⌘Q does.
            NSApp.terminate(nil)
        }
        UICheck.limit()
    }

    /// Goes full screen for real, so it has the screen for some seconds. scripts/check-app.sh runs it only with --full-screen.
    static func runFullScreen(_ request: CheckRequest, app: AppDelegate) {
        Task {
            var failures = 0
            @MainActor func check(_ name: String, _ passed: Bool, _ detail: Any?) {
                if !passed { failures += 1 }
                print("\(passed ? "PASS" : "FAIL") \(name)\(passed ? "" : ": \(detail ?? "nil")")")
            }
            @MainActor func fullScreen() -> [Bool] { (app.windows + app.privateWindows).map { $0.window!.styleMask.contains(.fullScreen) } }
            /// Whether just these windows end up full screen, and stay so once macOS has finished moving them.
            @MainActor func settle(_ expected: [Bool]) async -> Bool {
                guard await UICheck.until(seconds: 20, { fullScreen() == expected }) else { return false }
                try? await Task.sleep(for: .seconds(1.5))
                return fullScreen() == expected
            }
            let first = app.windows[0], frame = NSRect(x: 80, y: 120, width: 800, height: 520)
            first.window!.setFrame(frame, display: true)
            first.model.isSidebarVisible = false
            await first.enterFullScreen()
            check("a window goes full screen", await settle([true]) && first.model.isFullScreen, fullScreen())
            // Moves the pointer.
            if ProcessInfo.processInfo.environment["CI"] != nil {
                await scroll(over: first, origin: request.origin, check)
                await rest(over: first, check)
                await switchTabs(in: first, origin: request.origin, check)
            }

            app.openNewWindow()
            check("so is a new one from it", await settle([true, true]) && app.windows[1].model.isFullScreen, fullScreen())
            let second = app.windows[1], view = second.window!.contentView as! MainView
            check("with the hidden sidebar out and the command bar", !second.model.isSidebarVisible && second.model.isSidebarPeeking && second.model.commandBar == .newTab && view.overlays.count == 3, view.overlays)
            app.openPrivateWindow()
            _ = await UICheck.until { !app.privateWindows.isEmpty }
            check("and a private one", await settle([true, true, true]), fullScreen())
            app.privateWindows[0].window!.close()
            _ = await settle([true, true])

            app.openNewWindow()
            check("and the next one", await settle([true, true, true]), fullScreen())
            let third = app.windows[2]
            third.window!.toggleFullScreen(nil)
            check("one leaves full screen by itself", await settle([true, true, false]) && !third.model.isFullScreen, fullScreen())
            check("and has the size of the first", third.window!.frame.size == frame.size, third.window!.frame)
            app.openNewWindow()
            check("one from a window that is not full screen isn't either", await settle([true, true, false, false]), fullScreen())
            app.windows[3].window!.close()
            first.window!.makeKeyAndOrderFront(nil)
            check("a click goes back to another", await UICheck.until(seconds: 10) { app.frontModel === first.model }, nil)

            // A site for WebKit, which a little window goes to later.
            let site = request.origin.replacing("127.0.0.1", with: "localhost")
            first.model.open("\(site)/film")
            _ = await UICheck.until { first.model.selectedTab?.title == "Page film" }
            first.model.switchEngine()
            _ = await UICheck.until { first.model.currentPage is WebKitPage }
            first.model.closeSelected()

            // Another app is full screen and opens a link. Voussoir's own windows are on other spaces.
            let neighbor = Process()
            neighbor.executableURL = URL(filePath: request.neighbor ?? "")
            neighbor.arguments = ["\(request.origin)/linked", Bundle.main.bundlePath]
            try? neighbor.run()
            var there: UInt64?
            let isThere = await UICheck.until(seconds: 20) { NSWorkspace.shared.frontmostApplication?.processIdentifier == neighbor.processIdentifier && !app.windows.contains { $0.window!.isOnActiveSpace } }
            for _ in 0..<60 where LittleWindowController.latest == nil {
                there = Spaces.active
                try? await Task.sleep(for: .milliseconds(100))
            }
            // Longer than macOS takes to go to another space.
            try? await Task.sleep(for: .seconds(2))
            var little = LittleWindowController.latest?.window
            check("a link from an app in full screen opens over it", isThere && there != nil && Spaces.active == there && little?.isOnActiveSpace == true, "\(String(describing: there)) \(String(describing: Spaces.active)) \(isThere) \(String(describing: little?.isOnActiveSpace))")
            check("and has the keyboard", little?.isKeyWindow == true, NSApp.keyWindow)
            // The user goes back to the other app. Then the page goes to a site in the other engine, and opens a popup.
            NSRunningApplication(processIdentifier: neighbor.processIdentifier)?.activate()
            _ = await UICheck.until { !NSApp.isActive && NSApp.keyWindow == nil }
            @MainActor func isBehind() -> Bool { !NSApp.isActive && NSApp.keyWindow == nil && NSWorkspace.shared.frontmostApplication?.processIdentifier == neighbor.processIdentifier }
            let wasBehind = isBehind(), oldFrame = little?.frame
            _ = try? await LittleWindowController.latest?.currentPage.evaluate("void (location.href = '\(site)/moved')")
            _ = await UICheck.until { LittleWindowController.latest?.currentPage is WebKitPage }
            try? await Task.sleep(for: .seconds(1))
            little = LittleWindowController.latest?.window
            check("a page that changes engine leaves the keyboard there", wasBehind && isBehind() && LittleWindowController.latest?.currentPage is WebKitPage, "\(wasBehind) \(isBehind()) \(String(describing: NSApp.keyWindow))")
            check("and the window in its place", little?.isVisible == true && little?.isOnActiveSpace == true && little?.frame == oldFrame, little?.frame)
            if let opener = LittleWindowController.latest {
                _ = opener.page(opener.currentPage, popupFor: "", inBackground: true)
                try? await Task.sleep(for: .seconds(1))
                check("and so does a popup", LittleWindowController.latest !== opener && isBehind(), NSApp.keyWindow)
                if LittleWindowController.latest !== opener { LittleWindowController.latest?.close() }
            }
            // Then the user clicks into the little window.
            if let little, let click = NSEvent.mouseEvent(with: .leftMouseDown, location: NSPoint(x: 300, y: 300), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: little.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) { little.sendEvent(click) }
            _ = await UICheck.until { NSApp.isActive }
            try? await Task.sleep(for: .seconds(2))
            check("a click into it brings it forward right there", wasBehind && NSApp.isActive && Spaces.active == there && little?.isKeyWindow == true, "\(wasBehind) \(NSApp.isActive) \(String(describing: Spaces.active)) \(String(describing: there))")
            little?.cancelOperation(nil)
            check("and Esc leaves it open", little?.isVisible == true, nil)
            let size = UserDefaults.standard.string(forKey: LittleWindowController.sizeKey), ours = NSSize(width: 900, height: 600)
            if size == nil, let area = little?.screen?.visibleFrame { check("it is large", little?.frame == LittleWindowSize.frame(saved: nil, on: area), little?.frame) }
            if let little { little.setFrame(NSRect(origin: little.frame.origin, size: ours), display: true) }
            @MainActor func isBack() -> Bool { !NSApp.isActive && NSWorkspace.shared.frontmostApplication?.processIdentifier == neighbor.processIdentifier && Spaces.active == there }
            little?.performClose(nil)
            check("closing it goes back to the other app", await UICheck.until { little?.isVisible == false } && isBack(), "\(String(describing: NSWorkspace.shared.frontmostApplication)) \(String(describing: Spaces.active))")
            try? await Task.sleep(for: .seconds(1.5))
            check("for good", isBack() && LittleWindowController.latest == nil, "\(String(describing: NSApp.keyWindow?.title)) \(String(describing: Spaces.active))")

            // The close button, while the user is in the other app.
            // The link comes through macOS, which brings Voussoir forward, so that the other app can come forward again.
            let link = Process()
            link.executableURL = URL(filePath: "/usr/bin/open")
            link.arguments = ["-a", Bundle.main.bundlePath, "\(request.origin)/zero"]
            try? link.run()
            _ = await UICheck.until { LittleWindowController.latest?.currentPage.title == "Page zero" && NSWorkspace.shared.frontmostApplication == .current }
            check("a link that comes through macOS is from the other app", LittleWindowController.latest?.caller?.processIdentifier == neighbor.processIdentifier, LittleWindowController.latest?.caller)
            NSRunningApplication(processIdentifier: neighbor.processIdentifier)?.activate()
            let isAway = await UICheck.until { isBehind() }
            check("the next one has the size that the user gave it", LittleWindowController.latest?.window?.frame.size == ours, LittleWindowController.latest?.window?.frame)
            UserDefaults.standard.set(size, forKey: LittleWindowController.sizeKey)
            if let zero = LittleWindowController.latest?.window, let button = zero.standardWindowButton(.closeButton) {
                let place = zero.convertPoint(toScreen: button.convert(NSPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil)), top = NSScreen.screens[0].frame.height
                @MainActor func post(_ type: CGEventType) async {
                    CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: CGPoint(x: place.x, y: top - place.y), mouseButton: .left)?.post(tap: .cghidEventTap)
                    try? await Task.sleep(for: .milliseconds(120))
                }
                // A real click, so only on a machine of its own and only onto this window.
                @MainActor func isOurs() -> Bool { isMachine && isBehind() && NSWindow.windowNumber(at: place, belowWindowWithWindowNumber: 0) == zero.windowNumber }
                if isAway, isOurs() { await post(.mouseMoved) }
                if isAway, isOurs() {
                    await post(.leftMouseDown)
                    await post(.leftMouseUp)
                    let isClosed = await UICheck.until { !zero.isVisible }
                    try? await Task.sleep(for: .seconds(1))
                    check("its close button leaves the user in the other app", isClosed && isBack(), "\(isClosed) \(String(describing: NSWorkspace.shared.frontmostApplication))")
                } else {
                    print("NOTE its close button: not clicked, behind \(isBehind())")
                    zero.close()
                }
            }

            // Three links. The front one of the others comes next, and the other app at the end.
            for name in ["first", "one", "two"] {
                app.application(NSApp, open: [URL(string: "\(request.origin)/\(name)")!])
                _ = await UICheck.until { LittleWindowController.latest?.currentPage.title == "Page \(name)" }
            }
            let two = LittleWindowController.latest, order = LittleWindowController.onScreen.map(\.currentPage.title)
            check("each opens in front of the ones before", order == ["Page two", "Page one", "Page first"], order)
            two?.window?.performClose(nil)
            let isNext = await UICheck.until { LittleWindowController.key != nil && LittleWindowController.key !== two }
            let one = LittleWindowController.key
            check("the one in front of the others comes next", isNext && one?.currentPage.title == "Page one" && Spaces.active == there, one?.currentPage.title)
            one?.window?.performClose(nil)
            _ = await UICheck.until { LittleWindowController.key != nil && LittleWindowController.key !== one }
            LittleWindowController.key?.window?.performClose(nil)
            check("and after the last, the app", await UICheck.until { LittleWindowController.latest == nil } && isBack(), NSWorkspace.shared.frontmostApplication)

            // The user goes on in a window of Voussoir's before closing it.
            app.application(NSApp, open: [URL(string: "\(request.origin)/three")!])
            _ = await UICheck.until { LittleWindowController.latest?.currentPage.title == "Page three" }
            let hadCaller = LittleWindowController.latest?.caller?.processIdentifier == neighbor.processIdentifier
            NSApp.activate(ignoringOtherApps: true)
            _ = await UICheck.until { NSApp.isActive }
            try? await Task.sleep(for: .seconds(1))
            first.window!.makeKeyAndOrderFront(nil)
            _ = await UICheck.until(seconds: 10) { app.frontModel === first.model && first.window!.isKeyWindow }
            check("one that was left for another window stays there", hadCaller && LittleWindowController.latest?.caller == nil, LittleWindowController.latest?.caller)
            LittleWindowController.latest?.window?.close()
            neighbor.terminate()
            neighbor.waitUntilExit()
            try? await Task.sleep(for: .seconds(2))
            NSApp.activate(ignoringOtherApps: true)
            first.window!.makeKeyAndOrderFront(nil)
            _ = await UICheck.until(seconds: 10) { first.window!.isKeyWindow && first.window!.isOnActiveSpace }

            // The one used first lies left of the other, though it is used last.
            check("each has its place among the spaces", Spaces.order(of: asSaved(app)) == [2, 0], [Spaces.order(of: asSaved(app)), asSaved(app).map(\.model.view)])
            save(app, for: request)
            print("DONE failures=\(failures)")
            // As ⌘Q does.
            NSApp.terminate(nil)
        }
        UICheck.limit()
    }

    /// Presses the real Control-Tab, with a page that has the keyboard.
    private static func switchTabs(in controller: MainWindowController, origin: String, _ check: (String, Bool, Any?) -> Void) async {
        let model = controller.model, window = controller.window!, start = model.selectedTab?.id
        for name in ["near", "now"] {
            model.open("\(origin)/\(name)")
            _ = await UICheck.until { model.selectedTab?.title == "Page \(name)" && model.currentPage?.isLoading == false }
        }
        let opened = model.workspace.recentRows(limit: 2).map(\.target)
        @MainActor func pageHasKeys() -> Bool { (window.firstResponder as? NSView).map { $0.isDescendant(of: model.currentPage!.view) } == true }
        @MainActor func state() -> String { "on \(model.selectedTab?.title ?? "none"), \(model.switcher.map { "chosen \($0.selection)" } ?? "nothing shown"), keys at \(String(describing: window.firstResponder)), front \(NSWorkspace.shared.frontmostApplication?.localizedName ?? "none")" }
        @MainActor func press(_ lines: String...) -> Process {
            let script = Process()
            script.executableURL = URL(filePath: "/usr/bin/osascript")
            script.arguments = ["-e", (["tell application \"System Events\""] + lines + ["end tell"]).joined(separator: "\n")]
            try? script.run()
            return script
        }
        model.focusPage()
        _ = await UICheck.until { pageHasKeys() }
        _ = press("key code 48 using control down")
        check("a real ⌃⇥ goes to the tab before", await UICheck.until { model.selectedTab?.title == "Page near" && model.switcher == nil }, state())
        check("whose page has the keyboard", await UICheck.until { pageHasKeys() }, state())
        let last = model.workspace.recentRows(without: model.session.putAway).last!
        _ = press("key code 48 using {control down, shift down}")
        check("a real ⌃⇧⇥ goes to the other end", await UICheck.until { model.selectedTab?.id == last.target && model.switcher == nil }, state())
        model.select(opened[0])
        _ = await UICheck.until { pageHasKeys() }
        let third = model.workspace.recentRows(without: model.session.putAway)[2]
        let script = press("key down control", "key code 48", "delay 2", "key code 48", "delay 1", "key up control")
        check("held, it shows the tabs", await UICheck.until { model.switcher?.isShown == true }, state())
        check("and opens the chosen one once let go", await UICheck.until { !script.isRunning && model.switcher == nil && model.selectedTab?.id == third.target }, state())
        opened.forEach(model.close)
        if let start { model.select(start) }
    }

    /// Results that come up under a pointer at rest must not be chosen by it.
    private static func rest(over controller: MainWindowController, _ check: (String, Bool, Any?) -> Void) async {
        let model = controller.model, window = controller.window!, main = window.contentView as! MainView
        AccessibilityCheck.turnOn()
        model.commandBar = .newTab
        _ = await UICheck.until { window.firstResponder is NSTextView }
        let area = main.overlays.last!.frame, half = min(640, area.width - 48) / 2 - 24
        model.commandBar = nil
        @MainActor func place(_ x: CGFloat, _ y: CGFloat) -> NSPoint { window.convertPoint(toScreen: main.convert(NSPoint(x: x, y: y), to: nil)) }
        // On GitHub's machines a dialog of macOS can lie over a part of the window.
        let free = stride(from: area.midX - half, through: area.midX + half, by: 20).filter { x in
            [270, 325].allSatisfy { NSWindow.windowNumber(at: place(x, $0), belowWindowWithWindowNumber: 0) == window.windowNumber }
        }
        guard let x = free.dropFirst().first else { return print("NOTE the pointer over results: something covers the window") }
        @MainActor func point(to y: CGFloat) {
            let place = place(x, y)
            CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: CGPoint(x: place.x, y: NSScreen.screens[0].frame.height - place.y), mouseButton: .left)?.post(tap: .cghidEventTap)
        }
        let chosen = { AccessibilityCheck.rows(in: main).firstIndex(where: \.isSelected) }
        // Where the fourth row will be.
        point(to: 316)
        try? await Task.sleep(for: .milliseconds(500))
        model.commandBar = .newTab
        _ = await UICheck.until { window.firstResponder is NSTextView }
        for letter in ["e", "w"] {
            let field = window.firstResponder as? NSTextView
            field?.selectAll(nil)
            field?.insertText(letter, replacementRange: NSRange(location: NSNotFound, length: 0))
            _ = await UICheck.until { AccessibilityCheck.rows(in: main).first?.label.hasPrefix("\(letter), ") == true }
            try? await Task.sleep(for: .seconds(1))
            check("a pointer at rest chooses no result for \(letter)", chosen() == 0 && AccessibilityCheck.rows(in: main).count > 3, AccessibilityCheck.rows(in: main).map(\.line))
        }
        for (y, row) in [(320.0, 3), (280, 2)] {
            // As a hand does, not in one jump.
            for step in 0..<10 {
                point(to: y - 5 + Double(step) / 2)
                try? await Task.sleep(for: .milliseconds(20))
            }
            let isRight = await UICheck.until { chosen() == row }
            let isOnTop = NSWindow.windowNumber(at: NSEvent.mouseLocation, belowWindowWithWindowNumber: 0) == window.windowNumber
            check("one that moves chooses row \(row)", isRight, (chosen(), "on top: \(isOnTop)", free))
        }
        model.commandBar = nil
    }

    /// Real scrolling beside a glance and on it, by a mouse wheel and by a trackpad.
    private static func scroll(over controller: MainWindowController, origin: String, _ check: (String, Bool, Any?) -> Void) async {
        let model = controller.model, main = controller.window!.contentView as! MainView
        model.open("\(origin)/links")
        _ = await UICheck.until { model.currentPage?.title == "Page links" && model.currentPage?.isLoading == false }
        guard let page = model.currentPage else { return check("a page to scroll", false, nil) }
        page.delegate?.page(page, opensWindow: "\(origin)/next", .glance)
        _ = await UICheck.until { model.glance?.title == "Page next" && main.glance != nil }
        guard let glance = main.glance else { return check("a glance to scroll beside", false, model.glance) }
        for page in [page, glance.page] { _ = try? await page.evaluate("void (document.body.style.height = '9000px')") }
        try? await Task.sleep(for: .seconds(1))
        @MainActor func moved(_ page: Page) async -> Double { (try? await page.evaluate("scrollY") as? Double) ?? -1 }
        @MainActor func scroll(at point: NSPoint, phased: Bool) async {
            let place = controller.window!.convertPoint(toScreen: glance.convert(point, to: nil)), top = NSScreen.screens[0].frame.height
            CGEvent(mouseEventSource: nil, mouseType: .mouseMoved, mouseCursorPosition: CGPoint(x: place.x, y: top - place.y), mouseButton: .left)?.post(tap: .cghidEventTap)
            try? await Task.sleep(for: .milliseconds(300))
            for step in 0..<12 {
                let event = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 1, wheel1: step == 11 ? 0 : -40, wheel2: 0, wheel3: 0)
                if phased {
                    event?.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
                    // Began, changed, ended.
                    event?.setIntegerValueField(.scrollWheelEventScrollPhase, value: step == 0 ? 1 : step == 11 ? 4 : 2)
                }
                event?.post(tap: .cghidEventTap)
                try? await Task.sleep(for: .milliseconds(30))
            }
            try? await Task.sleep(for: .milliseconds(700))
        }
        for (name, phased) in [("wheel", false), ("trackpad", true)] {
            await scroll(at: NSPoint(x: 24, y: glance.bounds.midY), phased: phased)
            let below = await moved(page)
            check("a \(name) beside a glance does not scroll the page below", below == 0, below)
            _ = try? await page.evaluate("scrollTo(0, 0)")
            await scroll(at: NSPoint(x: glance.bounds.midX, y: glance.bounds.midY), phased: phased)
            let (over, under) = (await moved(glance.page), await moved(page))
            check("and on it only the glance", over > 0 && under == 0, [over, under])
            _ = try? await glance.page.evaluate("scrollTo(0, 0)")
        }
        model.closeGlance()
        model.closeSelected()
    }

    private struct FullScreenState: Codable { let views: [WindowView], row: [String] }

    /// The order to go back to. Not there when this Mac's spaces are not fit for it.
    private static func orderFile(_ request: CheckRequest) -> URL { request.folder.appending(path: "window-order.json") }
    private static var isMachine: Bool { ProcessInfo.processInfo.environment["CI"] != nil }

    /// Two full screen windows with another app's between them. The user quits then.
    static func runOrder(_ request: CheckRequest, app: AppDelegate) {
        try? FileManager.default.removeItem(at: orderFile(request))
        Task {
            let first = app.windows[0]
            await first.enterFullScreen()
            let between = Process()
            between.executableURL = URL(filePath: request.neighbor ?? "")
            try? between.run()
            _ = await UICheck.until(seconds: 20) { Spaces.row(of: app.windows).last == "-" && NSWorkspace.shared.frontmostApplication?.processIdentifier == between.processIdentifier }
            try? await Task.sleep(for: .seconds(2))
            NSApp.activate(ignoringOtherApps: true)
            first.window!.makeKeyAndOrderFront(nil)
            _ = await UICheck.until(seconds: 10) { first.window!.isKeyWindow && first.window!.isOnActiveSpace }
            try? await Task.sleep(for: .seconds(1))
            app.openNewWindow()
            _ = await UICheck.until(seconds: 20) { Set(Spaces.row(of: app.windows)).isSuperset(of: ["0", "1"]) }
            try? await Task.sleep(for: .seconds(2))
            var row: [String] { Spaces.row(of: app.windows) }
            // Another desktop or display makes for another row. Nothing is moved there.
            guard Spaces.displays.count == 1, row.count == 4, let display = Spaces.displays.first, let one = row.firstIndex(of: "0"), let two = row.firstIndex(of: "1") else {
                print("\(isMachine ? "FAIL" : "SKIP") the order of windows: it takes one display with one desktop: \(row)")
                print("DONE failures=\(isMachine ? 1 : 0)")
                return NSApp.terminate(nil)
            }
            // Where macOS put them differs. The user drags them there in Mission Control.
            let wanted = ["-", "0", "-", "1"]
            if row != wanted {
                var others = display.names.enumerated().filter { ![one, two].contains($0.offset) }.map(\.element)
                others.insert(display.names[one], at: 1)
                Spaces.arrange([(display, others + [display.names[two]])])
                try? await Task.sleep(for: .seconds(6))
            }
            let isThere = row == wanted
            print("\(isThere ? "PASS" : "FAIL") another app's window is between two of ours: \(row)")
            if isThere { try? JSONEncoder().encode(row).write(to: orderFile(request)) }
            print("DONE failures=\(isThere ? 0 : 1)")
            NSApp.terminate(nil)
        }
        UICheck.limit()
    }

    /// The Dock restarts here, which can upset what comes after it, so nothing does.
    static func runOrderAgain(_ request: CheckRequest, app: AppDelegate) {
        Task {
            var failures = 0
            func check(_ name: String, _ passed: Bool, _ detail: Any?) {
                if !passed { failures += 1 }
                print("\(passed ? "PASS" : "FAIL") \(name)\(passed ? "" : ": \(detail ?? "nil")")")
            }
            guard let old = try? JSONDecoder().decode([String].self, from: Data(contentsOf: orderFile(request))) else {
                print("\(isMachine ? "FAIL" : "SKIP") the order of windows: there is none to go back to")
                print("DONE failures=\(isMachine ? 1 : 0)")
                return NSApp.terminate(nil)
            }
            var row: [String] { Spaces.row(of: app.windows) }
            _ = await UICheck.until(seconds: 20) { app.rowsAtLaunch != nil }
            // Now and then macOS gets it right by itself.
            let isRight = row == old
            if isRight { print("SKIP moving them back: macOS has put them there") }
            check("the command is there when they are not where they were", app.windows.count == 2 && old.count == 4 && app.canRestoreOrder == !isRight, "\(row) \(old)")
            let names = app.windows.map { controller in Spaces.displays.lazy.compactMap { $0.name(of: controller.window!) }.first }
            let saved = app.windows.map { $0.model.savedView.spacePlace?.row.map { name in names.firstIndex(of: name).map(String.init) ?? "-" } }
            check("another restart would still know where", saved == [old, old], saved)
            let dock = Spaces.dock
            app.restoreOrder()
            if !isRight { check("the Dock restarts", await UICheck.until(seconds: 20) { Spaces.dock != nil && Spaces.dock != dock }, dock) }
            try? await Task.sleep(for: .seconds(4))
            check("Restore Window Order puts them there", row == old && !app.canRestoreOrder, "\(row) \(old)")
            check("still in full screen", app.windows.allSatisfy { $0.window!.styleMask.contains(.fullScreen) }, nil)
            if ProcessInfo.processInfo.environment["CI"] != nil {
                let seen = await Spaces.walk(app.windows)
                check("also for ⌃→", seen == old, seen)
            }
            print("DONE failures=\(failures)")
            NSApp.terminate(nil)
        }
        UICheck.limit()
    }

    private static func save(_ app: AppDelegate, for request: CheckRequest) {
        let windows = asSaved(app)
        try? JSONEncoder().encode(FullScreenState(views: windows.map(\.model.view), row: Spaces.row(of: windows))).write(to: file(request))
    }

    /// The windows by when they were used, which is how a restart opens them.
    private static func asSaved(_ app: AppDelegate) -> [MainWindowController] {
        app.windows[0].model.session.windows.compactMap { model in app.windows.first { $0.model === model } }
    }

    static func runFullScreenAgain(_ request: CheckRequest, app: AppDelegate) {
        // Right after the start, before macOS could have moved anything.
        let atOnce = app.windows.map { $0.window!.styleMask.contains(.fullScreen) }
        Task {
            let state = try? JSONDecoder().decode(FullScreenState.self, from: Data(contentsOf: file(request)))
            let views = state?.views ?? []
            var now: [WindowView] { app.windows.map(\.model.view) }
            var fullScreen: [Bool] { app.windows.map { $0.window!.styleMask.contains(.fullScreen) } }
            var failures = 0
            func check(_ name: String, _ passed: Bool, _ detail: Any?) {
                if !passed { failures += 1 }
                print("\(passed ? "PASS" : "FAIL") \(name)\(passed ? "" : ": \(detail ?? "nil")")")
            }
            check("a restart opens in full screen at once", views.count == 3 && atOnce == views.map(\.isFullScreen), atOnce)
            _ = await UICheck.until(seconds: 20) { now == views }
            try? await Task.sleep(for: .seconds(1.5))
            check("a restart brings back what was open", views.count == 3 && now == views, [now, views])
            check("full screen where it was", fullScreen == views.map(\.isFullScreen) && fullScreen.count { $0 } == 2, fullScreen)
            check("in the same place among the spaces", Spaces.order(of: app.windows) == state?.row.compactMap(Int.init), "\(Spaces.row(of: app.windows)) \(state?.row ?? [])")
            let last = app.windows.last!
            var isInFront: Bool { last.window!.isKeyWindow && last.window!.isOnActiveSpace && app.frontModel === last.model }
            _ = await UICheck.until(seconds: 5) { isInFront }
            try? await Task.sleep(for: .seconds(1.5))
            check("with the one used last in front", isInFront, app.windows.map { $0.window!.isKeyWindow })
            // What the user does while windows still open comes first.
            app.openNewWindow(inBackground: true)
            let closed = app.windows.last!
            async let retries: Void = app.bringForward(closed, of: app.windows, since: UserInput())
            closed.window!.close()
            await retries
            check("a window closed meanwhile stays closed", !closed.window!.isVisible && app.windows.count == 3, app.windows.count)
            LittleWindowController.show("\(request.origin)/little", model: last.model)
            _ = await UICheck.until { LittleWindowController.key != nil }
            await app.bringForward(last, of: app.windows, since: UserInput())
            check("and a little window keeps the keyboard", LittleWindowController.key != nil, NSApp.keyWindow?.title)
            LittleWindowController.key?.window?.close()

            // A click into another window, while the one used last is still being brought forward.
            if let other = app.windows.first(where: { $0 !== last && $0.model.isFullScreen }) {
                let input = UserInput()
                async let retries: Void = app.bringForward(last, of: app.windows, since: input)
                other.window!.makeKeyAndOrderFront(nil)
                let click = NSEvent.mouseEvent(with: .leftMouseDown, location: NSPoint(x: 300, y: 2), modifierFlags: [], timestamp: 0, windowNumber: other.window!.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)
                NSApp.postEvent(click!, atStart: false)
                await retries
                try? await Task.sleep(for: .seconds(1.5))
                check("a window the user clicks stays in front", other.window!.isKeyWindow && other.window!.isOnActiveSpace, app.windows.map { $0.window!.isKeyWindow })
                last.window!.makeKeyAndOrderFront(nil)
                _ = await UICheck.until(seconds: 5) { isInFront }
            }

            // The next restart has one in front that is not full screen.
            if let other = app.windows.first(where: { !$0.model.isFullScreen }) {
                other.window!.makeKeyAndOrderFront(nil)
                check("one that is not full screen comes to the front", await UICheck.until(seconds: 10) { app.frontModel === other.model }, nil)
                try? await Task.sleep(for: .seconds(1.5))
                save(app, for: request)
            }
            print("DONE failures=\(failures)")
            NSApp.terminate(nil)
        }
        UICheck.limit()
    }

    static func runAgain(_ request: CheckRequest, app: AppDelegate) {
        Task {
            let views = (try? JSONDecoder().decode([WindowView].self, from: Data(contentsOf: file(request)))) ?? []
            let now = app.windows.map(\.model.view)
            var failures = 0
            func check(_ name: String, _ passed: Bool, _ detail: Any?) {
                if !passed { failures += 1 }
                print("\(passed ? "PASS" : "FAIL") \(name)\(passed ? "" : ": \(detail ?? "nil")")")
            }
            check("a restart brings the windows back", views.count == 2 && now.count == 2, now)
            check("each where it was", now.map(\.frame) == views.map(\.frame) && app.windows.map { $0.window!.frame } == views.map(\.frame), now)
            check("with its space, tab, sidebar and full screen", now == views, [now, views])
            let loaded = await UICheck.until { app.windows.allSatisfy { $0.model.currentPage?.title.hasPrefix("Page") == true } }
            check("and its page", loaded, app.windows.map(\.model.selectedTab))
            print("DONE failures=\(failures)")
            Engine.quit()
        }
        UICheck.limit()
    }
}

/// What only checks ask.
extension Spaces {
    static var dock: pid_t? { NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first?.processIdentifier }

    static var active: UInt64? {
        typealias Ask = @convention(c) (Int32) -> UInt64
        guard let connection = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGSMainConnectionID").map({ unsafeBitCast($0, to: (@convention(c) () -> Int32).self) })?() else { return nil }
        return dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGSGetActiveSpace").map { unsafeBitCast($0, to: Ask.self)(connection) }
    }

    /// The spaces from left to right: the index of the window that has it in full screen, or a dash. Empty when a window's is unknown.
    static func row(of windows: [MainWindowController]) -> [String] {
        var labels: [UInt64: String] = [:]
        for (index, controller) in windows.enumerated() where controller.window!.styleMask.contains(.fullScreen) {
            guard let id = id(of: controller.window!) else { return [] }
            labels[id] = "\(index)"
        }
        let all = displays.flatMap(\.spaces).map(\.id)
        return labels.keys.allSatisfy(all.contains) ? all.map { labels[$0] ?? "-" } : []
    }

    /// The indexes of the windows that are in full screen, from left to right.
    static func order(of windows: [MainWindowController]) -> [Int] { row(of: windows).compactMap(Int.init) }

    /// The same as the user goes through them with ⌃→, which follows the Dock's order. Needs a permission that GitHub's machines have.
    static func walk(_ windows: [MainWindowController]) async -> [String] {
        @MainActor func press(_ key: Int) async {
            let script = Process()
            script.executableURL = URL(filePath: "/usr/bin/osascript")
            script.arguments = ["-e", "tell application \"System Events\" to key code \(key) using control down"]
            try? script.run()
            try? await Task.sleep(for: .seconds(1.2))
        }
        let all = displays.flatMap(\.spaces).map(\.id), row = row(of: windows)
        for _ in all { await press(123) }
        var seen: [Int] = []
        for _ in 0...all.count {
            guard let at = active.flatMap(all.firstIndex), at != seen.last else { break }
            seen.append(at)
            await press(124)
        }
        return seen.map { row.indices.contains($0) ? row[$0] : "?" }
    }
}
#endif
