#if DEBUG
import AppKit
import VoussoirCore

/// Private windows: what they share, what they keep apart and what is left of them. scripts/check-app.sh runs it with
/// VOUSSOIR_CHECK=private, then looks for "only-in-private" in everything the app saved.
enum PrivateCheck {
    static func run(_ request: CheckRequest, app: AppDelegate, model main: BrowserModel, paths: AppPaths) {
        Downloads.folder = request.folder.appending(path: "private-downloads", directoryHint: .isDirectory)
        let site = request.origin.replacing("127.0.0.1", with: "localhost")
        Task {
            var failures = 0
            @MainActor func check(_ name: String, _ passed: Bool, _ detail: Any?) {
                if !passed { failures += 1 }
                print("\(passed ? "PASS" : "FAIL") \(name)\(passed ? "" : ": \(detail ?? "nil")")")
            }
            /// Opens a page and returns its title.
            @MainActor func title(of url: String, in model: BrowserModel) async -> String? {
                model.open(url)
                let page = model.currentPage
                _ = await UICheck.until { page?.isLoading == false && page?.title.hasPrefix("Page") == true }
                return page?.title
            }
            @MainActor func openPrivate(_ url: String? = nil) -> BrowserModel {
                app.openPrivateWindow(url, inBackground: true)
                return app.privateWindows.last!.model
            }
            let kept = "Page cookies login=kept; session=kept", none = "Page cookies none"

            _ = await title(of: "\(request.origin)/sign-in", in: main)
            let signedIn = await title(of: "\(request.origin)/cookies", in: main)
            check("the main window is signed in", signedIn == kept, signedIn)
            let tabs = main.workspace

            var first: BrowserModel! = openPrivate()
            first.commandBar = nil
            await UICheck.snapshot(app.privateWindows[0].window!.contentView as! MainView, model: first, to: request.folder.appending(path: "11-private-empty.png"))
            let apart = await title(of: "\(request.origin)/cookies", in: first)
            check("a private window is not", apart == none, apart)
            _ = await title(of: "\(request.origin)/sign-in?only-in-private", in: first)
            var second: BrowserModel! = openPrivate("\(request.origin)/only-in-private")
            let shared = await title(of: "\(request.origin)/cookies", in: second)
            check("private windows share a sign-in", shared == kept, shared)
            try? await Task.sleep(for: .milliseconds(400))
            await UICheck.snapshot(app.privateWindows[1].window!.contentView as! MainView, model: second, to: request.folder.appending(path: "12-private.png"))

            _ = try? await second.currentPage?.evaluate("window.open('/popup-only-in-private') === null", asUser: true)
            check("a popup stays in its window", await UICheck.until { second.selectedTab?.title == "Page popup-only-in-private" }, second.workspace)
            check("and is private", (second.currentPage as? ChromiumPage)?.browser.isIncognito == true, nil)
            _ = try? await second.currentPage?.evaluate("""
                void Object.assign(document.createElement('a'), { href: '/shift-only-in-private' }).dispatchEvent(new MouseEvent('click', { shiftKey: true, bubbles: true }))
                """, asUser: true)
            let shifted = await UICheck.until { app.privateWindows.contains { $0.model.selectedTab?.title == "Page shift-only-in-private" } }
            check("a ⇧-clicked link stays private", shifted, app.privateWindows.map(\.model.workspace))
            second.currentPage?.delegate?.page(second.currentPage!, opensWindow: "\(request.origin)/menu-only-in-private", isPrivate: true)
            check("so does one from a page's menu", await UICheck.until { app.privateWindows.last?.model.selectedTab?.title == "Page menu-only-in-private" }, nil)

            second.open("\(request.origin)/file?only-in-private")
            check("a private download finishes", await UICheck.until { second.downloads.items.first?.state == .done }, second.downloads.items)
            check("and is listed only there", main.downloads.items.isEmpty && first.downloads.items.isEmpty, main.downloads.items)

            _ = await title(of: "\(site)/start", in: first)
            first.switchEngine()
            _ = await title(of: "\(site)/sign-in?only-in-private", in: first)
            let webKit = await title(of: "\(site)/cookies", in: first)
            check("WebKit pages can be private too", webKit == kept && first.currentPage is WebKitPage, webKit)
            check("a private window's choice of engine ends with it", !main.workspace.usesWebKit(site), nil)
            check("the main window has not changed", main.workspace == tabs, main.workspace)
            _ = await title(of: "\(site)/start", in: main)
            main.switchEngine()
            let mainWebKit = await title(of: "\(site)/cookies", in: main)
            check("and its WebKit pages are not signed in", mainWebKit == none && main.currentPage is WebKitPage, mainWebKit)

            // Checks run behind other apps, so say what AppKit would.
            func bringForward(_ window: NSWindow?) { NotificationCenter.default.post(name: NSWindow.didBecomeMainNotification, object: window) }
            let tools = NSWindow()
            tools.isReleasedWhenClosed = false
            bringForward(app.mainWindow)
            check("menus act on the main window", app.frontModel === main, nil)
            bringForward(app.privateWindows[1].window)
            bringForward(tools)
            check("or on a private one, even behind its developer tools", app.frontModel === second, nil)
            LittleWindowController.show("\(request.origin)/little", model: main)
            bringForward(LittleWindowController.latest?.window)
            check("until a little window is in front", app.frontModel === main, nil)
            LittleWindowController.latest?.close()

            // What could keep the session alive: downloads, and a page that asks before it closes.
            for (model, address) in [(second!, request.origin), (first!, site)] {
                model.open("\(address)/slow?only-in-private")
                let inWebKit = model.currentPage is WebKitPage, window = app.privateWindows.first { $0.model === model }?.window
                if inWebKit, await UICheck.until({ window?.attachedSheet != nil }), let sheet = window?.attachedSheet {
                    window?.endSheet(sheet, returnCode: .alertFirstButtonReturn)
                }
                check("a slow download starts in \(inWebKit ? "WebKit" : "Chromium")", await UICheck.until { model.downloads.isRunning }, model.downloads.items)
            }
            second.open("\(request.origin)/stay")
            _ = await UICheck.until { second.selectedTab?.title == "Page stay" }
            _ = try? await second.currentPage?.evaluate("void addEventListener('beforeunload', event => event.preventDefault())", asUser: true)
            weak let closing = second
            (first, second) = (nil, nil)
            for controller in app.privateWindows { controller.window?.close() }
            check("closing the windows ends them", app.privateWindows.isEmpty, app.privateWindows)
            check("and frees their tabs", await UICheck.until { closing == nil }, nil)
            for (engine, address) in [("Chromium", request.origin), ("WebKit", site)] {
                let after = await title(of: "\(address)/cookies", in: openPrivate())
                check("and their sign-in, in \(engine)", after == none, after)
            }
            try? await Task.sleep(for: .seconds(2))
            let files = ((try? FileManager.default.contentsOfDirectory(atPath: Downloads.folder.path)) ?? []).filter { $0 != "check.html" }
            check("and their downloads", files.isEmpty && !ChromiumPage.isDownloadingPrivately, files)
            check("the main window is still signed in", await title(of: "\(request.origin)/cookies", in: main) == kept, nil)
            print("DONE failures=\(failures)")
            app.privateWindows.forEach { $0.window?.close() }
            main.save()
            Engine.quit()
        }
        UICheck.limit()
    }
}
#endif
