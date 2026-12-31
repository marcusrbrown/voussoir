#if DEBUG
import AppKit
import VoussoirCore

/// Clicks links in pinned tabs and others, and looks at where they open.
enum PeekCheck {
    static func run(_ request: CheckRequest, app: AppDelegate) {
        Task {
            var failures = 0
            func check(_ name: String, _ passed: Bool, _ detail: Any?) {
                if !passed { failures += 1 }
                print("\(passed ? "PASS" : "FAIL") \(name)\(passed ? "" : ": \(detail ?? "nil")")")
            }
            let model = app.windows[0].model, origin = request.origin
            // Another site to the browser, and the same server.
            let other = origin.replacing("127.0.0.1", with: "localhost")
            let pinned = model.workspace.activeSpace.pinned.flatMap(\.tabs).first { $0.title == "issues" }!.id

            /// Goes to a tab that shows only a link, or something else to click, and clicks on it. In Chromium's count, ⌘ is 4 and ⇧ 8.
            @MainActor func click(_ link: String = "", of whole: String? = nil, on site: String? = nil, in tab: Tab.ID, modifiers: Int = 0) async {
                model.select(tab)
                model.currentPage?.load("\(site ?? origin)/start")
                _ = await UICheck.until { model.currentPage?.title == "Page start" && model.currentPage?.isLoading == false }
                guard let page = model.currentPage as? ChromiumPage else { return }
                LastInput.value = (.click, modifiers & 4 != 0)
                _ = try? await page.evaluate("void (document.body.innerHTML = `<style>a, button { position: fixed; inset: 0; background: silver }</style>\(whole ?? "<a \(link)>link</a>")`)")
                _ = await UICheck.until { page.browser.pictureSize != .zero }
                for type in ["mouseMoved", "mousePressed", "mouseReleased"] {
                    _ = try? await page.devTools("Input.dispatchMouseEvent", [
                        "type": type, "x": 200, "y": 200, "button": type == "mouseMoved" ? "none" : "left", "buttons": type == "mousePressed" ? 1 : 0,
                        "clickCount": type == "mouseMoved" ? 0 : 1, "modifiers": modifiers,
                    ])
                    if type == "mouseMoved", whole == nil, link.contains("href") { _ = await UICheck.until { !page.hoveredLink.isEmpty } }
                }
            }
            @MainActor func state() -> String { "tab \(model.currentPage?.url ?? "-") glance \(model.glance?.url ?? "-") tabs \(model.workspace.allTabIDs.count)" }

            let tabs = model.workspace.allTabIDs.count
            await click("href=\(other)/next", in: pinned)
            check("a link to another site opens over a pinned tab", await UICheck.until { model.glance?.title == "Page next" }, state())
            check("which stays where it is", model.currentPage?.url == "\(origin)/start" && model.workspace.allTabIDs.count == tabs, state())
            if let glance = model.glance as? ChromiumPage {
                _ = try? await glance.evaluate("location.href = '\(origin)/deeper'", asUser: true)
                check("a link in there opens in there", await UICheck.until { model.glance === glance && glance.title == "Page deeper" } && model.workspace.allTabIDs.count == tabs, state())
            }
            model.closeGlance()

            await click("href=\(origin)/next target=_blank", in: pinned)
            check("so does one that asks for a new tab", await UICheck.until { model.glance?.title == "Page next" } && model.workspace.allTabIDs.count == tabs, state())
            model.closeGlance()

            await click("href=\(origin)/next", in: pinned)
            check("one on the same site opens in the tab", await UICheck.until { model.currentPage?.title == "Page next" } && model.glance == nil, state())

            await click("href=\(other)/next", in: pinned, modifiers: 4)
            check("a ⌘-click opens a tab behind", await UICheck.until { model.workspace.allTabIDs.count == tabs + 1 } && model.glance == nil && model.workspace.activeSpace.selectedTabID == pinned, state())

            await click("href=\(origin)/next target=_blank", in: pinned, modifiers: 4 | 8)
            check("with ⇧ in front", await UICheck.until { model.selectedTab?.title == "Page next" && model.selectedTab?.id != pinned } && model.glance == nil, state())
            model.closeSelected()

            // What needs the tab itself.
            await click(of: "<button onclick=\"location.href = '\(other)/next'\">Sign in</button>", in: pinned)
            check("a script's way to another site stays in the tab", await UICheck.until { model.currentPage?.title == "Page next" } && model.glance == nil && model.selectedTab?.id == pinned, state())
            await click("href=\(origin)/next", on: other, in: pinned)
            check("so does the way back home", await UICheck.until { model.currentPage?.url == "\(origin)/next" } && model.glance == nil, state())
            await click(of: "<form method=post action=\(origin)/send target=_blank><input name=a value=b><button>Send</button></form>", in: pinned)
            check("a form in a new tab keeps what it sends", await UICheck.until { model.selectedTab?.title == "Page posted 3 bytes" } && model.glance == nil, state())
            model.closeSelected()

            Downloads.folder = request.folder.appending(path: "peek-downloads", directoryHint: .isDirectory)
            try? FileManager.default.createDirectory(at: Downloads.folder, withIntermediateDirectories: true)
            await click("href=\(other)/file", in: pinned)
            check("a file on another site downloads", await UICheck.until(seconds: 30) { model.downloads.items.first?.state == .done }, model.downloads.items)
            check("and leaves nothing over the page", await UICheck.until { model.glance == nil } && model.currentPage?.title == "Page start" && model.selectedTab?.id == pinned, state())

            // The keyboard. Return is for the link that has the focus, not for one that the pointer rests on.
            @MainActor func press(_ key: String, _ code: Int, _ text: String = "") async {
                guard let page = model.currentPage as? ChromiumPage else { return }
                LastInput.value = (.key, false)
                for type in ["keyDown", "keyUp"] { _ = try? await page.devTools("Input.dispatchKeyEvent", ["type": type, "key": key, "code": key, "windowsVirtualKeyCode": code, "text": type == "keyDown" ? text : ""]) }
            }
            @MainActor func focused() async -> String {
                _ = try? await (model.currentPage as? ChromiumPage)?.devTools("Emulation.setFocusEmulationEnabled", ["enabled": true])
                await press("Tab", 9)
                return (try? await model.currentPage?.evaluate("document.activeElement.tagName") as? String) ?? "nothing"
            }
            await click(of: "<a href=\(other)/next onclick='return false'>link</a><form method=post action=\(origin)/send target=_blank><input name=a value=b></form>", in: pinned)
            let field = await focused()
            await press("Enter", 13, "\r")
            check("Return in a field sends the form", await UICheck.until { model.selectedTab?.title == "Page posted 3 bytes" } && model.glance == nil, "\(field), \(state())")
            model.closeSelected()
            await click(of: "<a href=\(other)/next style='top: 60%'>link</a>", in: pinned)
            let link = await focused()
            await press("Enter", 13, "\r")
            check("Return on a link opens it over the page", await UICheck.until { model.glance?.title == "Page next" } && model.currentPage?.title == "Page start", "\(link), \(state())")
            model.closeGlance()

            // With the pointer still on the link, after another tab.
            await click("href=\(other)/next", in: pinned)
            _ = await UICheck.until { model.glance != nil }
            model.closeGlance()
            model.select(model.workspace.activeSpace.today.flatMap(\.tabs)[0].id)
            try? await Task.sleep(for: .seconds(1))
            model.select(pinned)
            _ = await UICheck.until { (model.currentPage as? ChromiumPage)?.browser.pictureSize != .zero }
            LastInput.value = (.click, false)
            for type in ["mouseMoved", "mousePressed", "mouseReleased"] {
                _ = try? await (model.currentPage as? ChromiumPage)?.devTools("Input.dispatchMouseEvent", [
                    "type": type, "x": 201, "y": 201, "button": type == "mouseMoved" ? "none" : "left", "buttons": type == "mousePressed" ? 1 : 0, "clickCount": type == "mouseMoved" ? 0 : 1,
                ])
                // The page may tell about the link again, or not.
                try? await Task.sleep(for: .milliseconds(300))
            }
            check("a link still does that after another tab", await UICheck.until { model.glance?.title == "Page next" } && model.currentPage?.title == "Page start", state())
            model.closeGlance()

            // A page that keeps hold of its window, as for signing in.
            await click("href=\(other)/next onclick=\"window.child = window.open('\(other)/child'); return false\"", in: pinned)
            check("a window that the page holds on to is a tab", await UICheck.until { model.workspace.allTabIDs.count == tabs + 2 } && model.glance == nil, state())

            model.session.agentWork[pinned] = .init(agent: "Check", step: "clicks")
            await click("href=\(other)/next", in: pinned)
            check("an agent goes where it clicks", await UICheck.until { model.currentPage?.title == "Page next" } && model.glance == nil, state())
            model.session.agentWork[pinned] = nil

            var preferences = model.workspace.preferences
            preferences.peeksFromPinned = false
            model.setPreferences(preferences)
            await click("href=\(other)/next", in: pinned)
            check("with the setting off, the tab follows the link", await UICheck.until { model.currentPage?.title == "Page next" } && model.glance == nil, state())
            preferences.peeksFromPinned = true
            model.setPreferences(preferences)

            await click("href=\(other)/next", in: model.workspace.activeSpace.today.flatMap(\.tabs)[0].id)
            check("so does a Today tab", await UICheck.until { model.currentPage?.title == "Page next" } && model.glance == nil, state())

            // The same in a tab that WebKit draws.
            model.open("\(other)/film")
            _ = await UICheck.until { model.currentPage?.title == "Page film" && model.currentPage?.isLoading == false }
            model.togglePin(model.selectedTab!.id)
            model.switchEngine()
            _ = await UICheck.until { model.currentPage is WebKitPage && model.currentPage?.title == "Page film" && model.currentPage?.isLoading == false }
            for (target, name) in [("", "a link to another site"), ("_blank", "one that asks for a new tab")] {
                let before = model.workspace.allTabIDs.count
                _ = try? await model.currentPage?.evaluate(
                    "(() => { const link = document.createElement('a'); link.href = '\(origin)/next'; link.target = '\(target)'; document.body.append(link); link.click(); return 0 })()", asUser: true)
                check("in WebKit, \(name) opens over a pinned tab", await UICheck.until { model.glance?.title == "Page next" } && model.currentPage?.title == "Page film" && model.workspace.allTabIDs.count == before, state())
                model.closeGlance()
            }
            print("DONE failures=\(failures)")
            NSApp.terminate(nil)
        }
        UICheck.limit()
    }
}
#endif
