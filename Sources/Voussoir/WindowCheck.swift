#if DEBUG
import AppKit
import VoussoirCore

/// Several windows on the same tabs, and the same ones after a restart. scripts/check-app.sh runs it with
/// VOUSSOIR_CHECK=windows, then windows-again on what that left. The windows stay behind others and are never full screen.
enum WindowCheck {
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
            first.window!.setFrame(NSRect(x: 60, y: 120, width: 1000, height: 700), display: false)
            one.open("\(request.origin)/shared")
            _ = await UICheck.until { one.selectedTab?.title == "Page shared" }
            let shared = one.selectedTab!.id
            _ = try? await one.currentPage?.evaluate("window.kept = 'yes'")

            app.openNewWindow(inBackground: true)
            let second = app.windows[1], two = second.model
            check("a new window is as large as the one in front", second.window!.frame.size == first.window!.frame.size && second.window!.frame.origin != first.window!.frame.origin, second.window!.frame)
            check("shows the same space with nothing open", two.workspace.activeSpaceID == one.workspace.activeSpaceID && two.selectedTab == nil && two.commandBar == .newTab, two.workspace)
            check("and has the same tabs", two.workspace.withNothingSelected() == one.workspace.withNothingSelected(), nil)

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

            two.page(two.currentPage!, opensWindow: "\(request.origin)/linked", .new)
            check("a page's menu opens a link in a new window", await UICheck.until { app.windows.count == 3 && app.windows[2].model.selectedTab?.title == "Page linked" }, app.windows.count)
            weak let closing = app.windows[2].model
            app.windows[2].window!.close()
            check("closing a window forgets it", await UICheck.until { app.windows.count == 2 && closing == nil }, closing)
            check("but not its tabs", one.workspace.activeTabs.contains { $0.title == "Page linked" } && one.pages.values.contains { $0.title == "Page linked" }, nil)

            // Selected in the first window, in a space it does not show now, and not looked at for a year.
            one.select(mine)
            one.updateTab(mine) { $0.lastActiveAt = .distantPast }
            one.show(one.workspace.spaces[1].id)
            two.show(two.workspace.spaces[1].id)
            use(second)
            two.archiveIdleTabs()
            check("a tab stays while any window has it selected", one.workspace.space(one.workspace.spaces[0].id)?.selectedTabID == mine, one.workspace)

            for window in [one, two] { window.show(window.workspace.spaces[0].id) }

            two.isFullScreen = true
            app.openNewWindow(inBackground: true)
            check("one opened from a full screen window is full screen too", app.windows[2].model.isFullScreen, nil)
            app.windows[2].window!.close()
            second.window!.setFrame(NSRect(x: 200, y: 160, width: 900, height: 640), display: false)
            two.isSidebarVisible = false
            use(first)
            use(second)
            let views = one.session.windows.map(\.view)
            check("the one used last is saved last", views.count == 2 && views[1].frame == second.window!.frame && !views[1].isSidebarVisible, views)
            try? JSONEncoder().encode(views).write(to: file(request))
            one.session.save()

            first.window!.close()
            second.window!.close()
            check("the last window only hides", app.windows.count == 1 && app.windows[0] === second && second.window!.contentView != nil, app.windows.count)
            app.openNewWindow(inBackground: true)
            check("and is the one a new window shows", app.windows.count == 1 && second.window!.isVisible, app.windows.count)
            // As it was before they were closed.
            let saved = WorkspaceFile(url: app.paths.workspace)
            try? saved.save(two.workspace, windows: views)
            print("DONE failures=\(failures)")
            Engine.quit()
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
            check("the one used last is in use", app.frontModel === app.windows.last?.model, nil)
            print("DONE failures=\(failures)")
            Engine.quit()
        }
        UICheck.limit()
    }
}
#endif
