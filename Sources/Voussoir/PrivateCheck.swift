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
            @MainActor func openPrivate(_ url: String? = nil) async -> BrowserModel {
                let count = app.privateWindows.count
                app.openPrivateWindow(url, inBackground: true)
                _ = await UICheck.until(seconds: 30) { app.privateWindows.count > count }
                return app.privateWindows.last!.model
            }
            let kept = "Page cookies login=kept; session=kept", none = "Page cookies none"

            _ = await title(of: "\(request.origin)/sign-in", in: main)
            let signedIn = await title(of: "\(request.origin)/cookies", in: main)
            check("the main window is signed in", signedIn == kept, signedIn)
            let tabs = main.workspace

            var first: BrowserModel! = await openPrivate()
            first.commandBar = nil
            await UICheck.snapshot(app.privateWindows[0].window!.contentView as! MainView, model: first, to: request.folder.appending(path: "11-private-empty.png"))
            let apart = await title(of: "\(request.origin)/cookies", in: first)
            check("a private window is not", apart == none, apart)
            _ = await title(of: "\(request.origin)/sign-in?only-in-private", in: first)
            var second: BrowserModel! = await openPrivate("\(request.origin)/only-in-private")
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
            let shifted = await UICheck.until { second.glance?.title == "Page shift-only-in-private" }
            check("a ⇧-clicked link stays private", shifted && (second.glance as? ChromiumPage)?.browser.isIncognito == true, second.glance?.title)
            second.closeGlance()
            second.currentPage?.delegate?.page(second.currentPage!, opensWindow: "\(request.origin)/menu-only-in-private", .privately)
            check("so does one from a page's menu", await UICheck.until { app.privateWindows.last?.model.selectedTab?.title == "Page menu-only-in-private" }, nil)
            second.page(second.currentPage!, opensWindow: "\(request.origin)/shift-click-in-private", .little)
            check("and a little window's link", await UICheck.until { app.privateWindows.last?.model.selectedTab?.title == "Page shift-click-in-private" } && LittleWindowController.latest == nil, app.privateWindows.map(\.model.workspace))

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
            LittleWindowController.show("\(request.origin)/little", model: main, inBackground: true)
            bringForward(LittleWindowController.latest?.window)
            check("until a little window is in front", app.frontModel === main, nil)
            LittleWindowController.latest?.close()

            // Each profile numbers its downloads, and the engine is told to stop one by its number alone.
            @MainActor func number(_ model: BrowserModel) -> Int { model.downloads.items.compactMap { Int($0.id.split(separator: " ").last ?? "") }.max() ?? 0 }
            for _ in 0..<8 where ChromiumPage.canStopDownloads(in: second.downloads) {
                let model = number(main) <= number(second) ? main : second!, count = model.downloads.items.count
                model.open("\(request.origin)/slow\(model === main ? "" : "?only-in-private")")
                _ = await UICheck.until { model.downloads.items.count > count }
            }
            check("a download that shares its number can't be stopped", !ChromiumPage.canStopDownloads(in: second.downloads), [number(main), number(second)])
            let bothDone = await UICheck.until(seconds: 30) { !main.downloads.isRunning && !second.downloads.isRunning }
            check("so its window waits for it", bothDone && ChromiumPage.canStopDownloads(in: second.downloads), second.downloads.items)

            // What could keep the session alive: downloads, and a page that asks before it closes. They must not finish by themselves
            // before the windows close, on a slow machine either.
            for (model, address) in [(second!, request.origin), (first!, site)] {
                model.open("\(address)/slower?only-in-private")
                let inWebKit = model.currentPage is WebKitPage, window = app.privateWindows.first { $0.model === model }?.window
                if inWebKit, await UICheck.until({ window?.attachedSheet != nil }), let sheet = window?.attachedSheet {
                    window?.endSheet(sheet, returnCode: .alertFirstButtonReturn)
                }
                check("a slow download starts in \(inWebKit ? "WebKit" : "Chromium")", await UICheck.until { model.downloads.isRunning }, model.downloads.items)
            }
            let place = first.downloads.items.first(where: \.isRunning)!.file
            try? Data("mine".utf8).write(to: place)
            let others = Set((main.downloads.items + first.downloads.items + second.downloads.items).filter { !$0.isRunning }.map(\.file.lastPathComponent))
            second.open("\(request.origin)/stay")
            _ = await UICheck.until { second.selectedTab?.title == "Page stay" }
            _ = try? await second.currentPage?.evaluate("void addEventListener('beforeunload', event => event.preventDefault())", asUser: true)
            weak let closing = second
            (first, second) = (nil, nil)
            for controller in app.privateWindows { controller.window?.close() }
            check("closing the windows ends them", app.privateWindows.isEmpty, app.privateWindows)
            check("and frees their tabs", await UICheck.until { closing == nil }, nil)
            // At once, while the engine is still taking the last session down.
            let third = await openPrivate()
            for (engine, address) in [("Chromium", request.origin), ("WebKit", site)] {
                let after = await title(of: "\(address)/cookies", in: third)
                check("and their sign-in, in \(engine)", after == none, after)
            }
            try? await Task.sleep(for: .seconds(2))
            let files = ((try? FileManager.default.contentsOfDirectory(atPath: Downloads.folder.path)) ?? []).filter { !others.contains($0) && $0 != place.lastPathComponent }
            check("and their downloads", files.isEmpty && !ChromiumPage.isDownloadingPrivately, files)
            check("but not a file that took its place meanwhile", (try? String(contentsOf: place, encoding: .utf8)) == "mine", place)
            check("the main window is still signed in", await title(of: "\(request.origin)/cookies", in: main) == kept, nil)
            app.privateWindows.forEach { $0.window?.close() }
            // As when the engine still has the last session: nothing has ended this one.
            let session = PrivateSession()
            _ = await session.begin()
            let last = session.context
            check("a new session is never the last one", await session.begin() && session.context != last && last != nil, last)
            print("DONE failures=\(failures)")
            main.session.save()
            Engine.quit()
        }
        UICheck.limit()
    }
}
#endif
