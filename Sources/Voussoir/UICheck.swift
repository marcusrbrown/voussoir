#if DEBUG
import AppKit
import WebKit
import VoussoirCore

/// Drives the real window through its main flows on made-up tabs, checks each
/// one, and leaves pictures in the folder. scripts/check-app.sh runs it with VOUSSOIR_CHECK=ui. The app draws the pictures itself, so no screen recording permission is needed.
enum UICheck {
    private static func fixture(_ origin: String) -> Workspace {
        func tab(_ name: String, pinned: Bool = false) -> Tab {
            Tab(title: name, url: "\(origin)/\(name)", home: pinned ? "\(origin)/\(name)" : nil)
        }
        let work = Space(
            name: "Work", icon: .emoji("🖤"), color: ThemeColor(red: 0.4, green: 0.4, blue: 0.54), profileID: "Default",
            pinned: [
                .folder(Folder(name: "Reference", children: [.tab(tab("swift", pinned: true)), .tab(tab("webkit", pinned: true))], isExpanded: true)),
                .tab(tab("issues", pinned: true)),
                .split(Split(panes: [tab("left", pinned: true), tab("right", pinned: true)])),
            ],
            today: [.tab(tab("news")), .tab(tab("mail"))])
        let home = Space(name: "Home", icon: .symbol("house"), color: ThemeColor(red: 0.2, green: 0.9, blue: 0.58), profileID: "Profile 1")
        return Workspace(
            profiles: [Profile(id: "Default", name: "Me", favorites: [tab("calendar", pinned: true)]), Profile(id: "Profile 1", name: "Job")],
            spaces: [work, home], activeSpaceID: work.id, routes: [LinkRoute(match: .contains("routed"), spaceID: home.id)], blocksAds: false)
    }

    static func prepare(_ paths: AppPaths, origin: String) throws { try WorkspaceFile(url: paths.workspace).save(fixture(origin)) }

    static func run(app: AppDelegate, model: BrowserModel, origin: String, folder: URL) {
        Task {
            var failures = 0
            @MainActor func check(_ name: String, _ passed: Bool, _ detail: @autoclosure () -> Any? = nil) {
                if !passed { failures += 1 }
                print("\(passed ? "PASS" : "FAIL") \(name)\(passed ? "" : ": \(detail() ?? "")")")
            }
            @MainActor func id(_ title: String) -> Tab.ID { model.workspace.spaces.flatMap { $0.pinned + $0.today }.flatMap(\.tabs).first { $0.title == title }!.id }
            @MainActor func painted(_ page: Page?) async -> Bool {
                guard let page = page as? ChromiumPage else { return false }
                return await until { page.browser.pictureSize != .zero && !page.isLoading }
            }
            @MainActor func picture(_ name: String) async {
                try? await Task.sleep(for: .milliseconds(400))
                await snapshot(app.mainWindow!.contentView as! MainView, model: model, to: folder.appending(path: "\(name).png"))
            }

            check("nothing loads until a tab is chosen", model.pages.isEmpty)
            await picture("1-empty")

            model.select(id("news"))
            check("a chosen tab paints", await painted(model.currentPage))
            check("outside the window's material, which would lighten it", model.currentPage?.view.effectiveAppearance.allowsVibrancy == false)
            check("the page names its tab", await until { model.selectedTab?.title == "Page news" }, model.selectedTab?.title)
            await picture("2-tab")

            model.currentPage?.focus()
            press("t")
            let mainView = app.mainWindow!.contentView as! MainView
            check("⌘T opens the command bar", await until { mainView.overlays.last != nil && model.commandBar == .newTab })
            check("which takes the keys at once", await until(tries: 4) { (app.mainWindow!.firstResponder as? NSView)?.isDescendant(of: mainView.overlays.last!) == true }, app.mainWindow!.firstResponder)
            await picture("3-command-bar")
            check("and keeps them", (app.mainWindow!.firstResponder as? NSView)?.isDescendant(of: mainView.overlays.last!) == true, app.mainWindow!.firstResponder)
            let selected = try? await model.currentPage?.evaluate("getSelection().toString()") as? String
            check("without selecting the page's text", selected == "", selected)
            // Letters go through the input system, which only serves the app in front.
            @MainActor func type(_ text: String) { (app.mainWindow!.firstResponder as? NSTextView)?.insertText(text, replacementRange: NSRange(location: NSNotFound, length: 0)) }
            @MainActor func hit(_ key: String, _ code: UInt16) {
                let window = app.mainWindow!
                window.sendEvent(NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                    characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: code)!)
            }
            type("\(origin)/keys")
            try? await Task.sleep(for: .milliseconds(100))
            hit("\r", 36)
            check("what is typed there opens", await until { model.selectedTab?.title == "Page keys" }, model.selectedTab?.title)
            press("l")
            check("⌘L selects the address", await until {
                (app.mainWindow!.firstResponder as? NSTextView).map { $0.string == "\(origin)/keys" && $0.selectedRange().length == $0.string.count } == true
            }, app.mainWindow!.firstResponder)
            hit("\u{1b}", 53)
            check("Esc closes it", await until { model.commandBar == nil && mainView.overlays.isEmpty })
            check("and gives the keys back to the page", await until {
                (app.mainWindow!.firstResponder as? NSView).map { $0.isDescendant(of: model.currentPage!.view) } == true
            }, app.mainWindow!.firstResponder)
            press("f")
            check("⌘F takes the keys too", await until { (app.mainWindow!.firstResponder as? NSView)?.isDescendant(of: mainView.overlays.last ?? NSView()) == true }, app.mainWindow!.firstResponder)
            type("keys")
            check("and finds", await until { (model.currentPage?.findResult?.count ?? 0) > 0 }, model.currentPage?.findResult)
            @MainActor func pageHasKeys() -> Bool { (app.mainWindow!.firstResponder as? NSView).map { $0.isDescendant(of: model.currentPage!.view) } == true }
            /// Whether a bar other than `old` is up and has the keyboard.
            @MainActor func isReplaced(_ old: NSView?) async -> Bool {
                await until {
                    guard let new = mainView.overlays.last, new !== old, mainView.overlays.count == 1 else { return false }
                    return (app.mainWindow!.firstResponder as? NSView)?.isDescendant(of: new) == true
                }
            }
            var shown: NSView? = mainView.overlays.last
            press("t")
            check("⌘T takes its place", await isReplaced(shown) && !model.isFinding, app.mainWindow!.firstResponder)
            shown = mainView.overlays.last
            press("f")
            check("and the other way round", await isReplaced(shown) && model.commandBar == nil, app.mainWindow!.firstResponder)
            hit("\u{1b}", 53)
            check("until Esc, which leaves the keys to the page", await until { !model.isFinding && mainView.overlays.isEmpty && pageHasKeys() }, app.mainWindow!.firstResponder)
            model.closeSelected()
            model.commandBar = .newTab
            model.submit(AddressInput("\(origin)/typed")!)
            check("an address opens in a new tab", await until { model.selectedTab?.title == "Page typed" }, model.selectedTab?.title)
            check("and closes the command bar", model.commandBar == nil)

            let typed = model.selectedTab!.id
            model.close(typed)
            check("closing archives the tab and frees its page", model.pages[typed] == nil && model.workspace.archive.first?.id == typed)
            model.reopenLast()
            check("a closed tab comes back", model.selectedTab?.id == typed)

            model.select(id("left"))
            let panes = model.visibleTabs.compactMap { model.pages[$0.id] }
            check("a split shows both pages", panes.count == 2, panes.count)
            for pane in panes { check("pane \(pane.url.suffix(5)) paints", await painted(pane)) }
            await picture("4-split")

            // Shortcuts, as the menu bar gets them.
            let arrow = { (key: Int) in String(UnicodeScalar(key)!) }
            press("t")
            check("⌘T opens the command bar", model.commandBar == .newTab)
            press("w")
            check("⌘W closes it and leaves the tab", model.commandBar == nil && model.selectedTab?.id == id("Page left"), model.selectedTab?.title)
            press(arrow(NSDownArrowFunctionKey), [.command, .option])
            check("⌥⌘↓ goes to the next tab", model.selectedTab?.title == "Page right", model.selectedTab?.title)
            press("2", .control)
            check("⌃2 goes to the second space", model.workspace.activeSpace.name == "Home", model.workspace.activeSpace.name)
            press(arrow(NSLeftArrowFunctionKey), [.command, .option])
            check("⌥⌘← goes back", model.workspace.activeSpace.name == "Work", model.workspace.activeSpace.name)
            press("s")
            check("⌘S hides the sidebar", !model.isSidebarVisible)
            let main = app.mainWindow!.contentView as! MainView
            check("which gives the pages the whole window", await until {
                model.visibleTabs.compactMap { model.pages[$0.id]?.view }.reduce(.null) { $0.union($1.convert($1.bounds, to: main)) } == main.bounds
            })
            @MainActor func point(_ x: CGFloat) -> NSPoint { app.mainWindow!.convertPoint(toScreen: NSPoint(x: x, y: 300)) }
            main.pointer = { point(5) }
            main.peek()
            check("the left edge brings it back over the page", await until { main.overlays.count == 2 })
            await picture("5-peek")
            check("where it stays under the pointer", model.isSidebarPeeking)
            model.renaming = id("mail")
            try? await Task.sleep(for: .milliseconds(200))
            main.pointer = { point(700) }
            try? await Task.sleep(for: .milliseconds(700))
            check("and while a name is being edited", model.isSidebarPeeking, app.mainWindow!.firstResponder)
            // A favorite has no field for its name, so nothing is being edited.
            model.renaming = model.workspace.activeFavorites[0].id
            check("and goes when the pointer leaves", await until { main.overlays.isEmpty })
            model.renaming = nil
            main.pointer = { point(5) }
            main.peek()
            press("s")
            check("⌘S keeps it open", await until { model.isSidebarVisible && !model.isSidebarPeeking && main.overlays.isEmpty })
            model.select(id("Page left"))

            model.isFinding = true
            model.currentPage?.find("page", isNewSearch: true)
            check("find counts matches", await until { model.currentPage?.findResult?.count == 2 }, model.currentPage?.findResult as Any)
            let bar = (app.mainWindow!.contentView as! MainView).overlays.first
            model.rename(id("mail"), to: "renamed")
            try? await Task.sleep(for: .milliseconds(100))
            check("other changes leave the find bar alone", bar != nil && (app.mainWindow!.contentView as! MainView).overlays.first === bar)
            await picture("6-find")
            model.isFinding = false

            let issues = id("issues")
            model.select(issues)
            _ = await painted(model.currentPage)
            model.currentPage?.load("\(origin)/elsewhere")
            check("a pinned tab can wander", await until { model.selectedTab?.url.hasSuffix("/elsewhere") == true })
            model.close(issues)
            check("closing it sends it home", model.workspace.tab(issues)?.url == "\(origin)/issues" && model.pages[issues] == nil)

            check("a routed link goes to its space", model.route("\(origin)/routed") && model.workspace.activeSpace.name == "Home")
            check("in that space's profile", model.currentPage?.profileID == "Profile 1")
            _ = await painted(model.currentPage)
            app.mainWindow!.appearance = NSAppearance(named: .aqua)
            await picture("7-second-space-light")

            // A link under the pointer, and a Shift-click on it.
            model.open("\(origin)/links")
            _ = await until { model.currentPage?.title == "Page links" && model.currentPage?.isLoading == false }
            if let page = model.currentPage as? ChromiumPage {
                @MainActor func mouse(_ type: String, _ button: String, shift: Bool = false) async {
                    // Now, as the link moves while the page gets its size.
                    let place = try? await page.evaluate("(() => { const box = document.querySelector('a').getBoundingClientRect(); return [box.x + box.width / 2, box.y + box.height / 2] })()") as? [Double]
                    _ = try? await page.devTools("Input.dispatchMouseEvent", ["type": type, "x": place?.first ?? 0, "y": place?.last ?? 0, "button": button, "buttons": type == "mousePressed" ? 1 : 0, "clickCount": button == "left" ? 1 : 0, "modifiers": shift ? 8 : 0])
                }
                @MainActor func bar() -> NSView? { page.view.superview?.subviews.first { $0 is LinkBar.Host } }
                for _ in 0..<5 where page.hoveredLink.isEmpty {
                    await mouse("mouseMoved", "none")
                    _ = await until(seconds: 2) { !page.hoveredLink.isEmpty }
                }
                check("a link shows its address", await until { page.hoveredLink == "\(origin)/next" && bar() != nil }, page.hoveredLink)
                try? await Task.sleep(for: .milliseconds(300))
                await picture("21-link-address")
                var preferences = model.workspace.preferences
                preferences.showsTips = false
                model.setPreferences(preferences)
                check("unless the user has turned that off", await until { bar() == nil }, bar())
                preferences.showsTips = true
                model.setPreferences(preferences)
                let tabs = model.workspace.allTabIDs
                await mouse("mousePressed", "left", shift: true)
                await mouse("mouseReleased", "left", shift: true)
                let main = app.mainWindow!.contentView as! MainView
                check("a Shift-click opens the link over the page", await until { model.glance?.title == "Page next" && main.glance?.page === model.glance }, model.glance?.title)
                check("in no tab or window", model.workspace.allTabIDs == tabs && model.currentPage === page && LittleWindowController.latest == nil, nil)
                check("and has the keyboard", await until { (app.mainWindow!.firstResponder as? NSView)?.isDescendant(of: main.glance ?? NSView()) == true }, app.mainWindow!.firstResponder)
                try? await Task.sleep(for: .milliseconds(300))
                await picture("22-glance")
                func again() async {
                    await mouse("mousePressed", "left", shift: true)
                    await mouse("mouseReleased", "left", shift: true)
                    _ = await until { model.glance?.title == "Page next" && main.glance != nil }
                }
                let kept = model.glance, tab = model.selectedTab!.id
                press("l")
                check("⌘L shows the address in it", await until { (app.mainWindow!.firstResponder as? NSTextView)?.string == "\(origin)/next" }, app.mainWindow!.firstResponder)
                model.submit(AddressInput("\(origin)/edited")!)
                check("and changes only that", await until { model.glance?.title == "Page edited" } && model.glance === kept && model.currentPage === page && page.title == "Page links", model.glance?.title)
                model.isFinding = true
                _ = await until { main.overlays.count == 1 }
                main.glance?.escape()
                check("Esc closes the find bar first", !model.isFinding && model.glance === kept, model.glance)
                press("t")
                model.submit(AddressInput("\(origin)/aside")!)
                check("a new tab leaves it alone", await until { model.selectedTab?.title == "Page aside" && main.glance == nil }, model.selectedTab)
                model.closeSelected()
                model.select(tab)
                _ = await until { main.glance?.page === kept }
                model.step(by: 1)
                check("it stays with its tab", await until { main.glance == nil } && model.selectedTab?.id != tab, model.selectedTab)
                model.select(tab)
                check("and comes back with it", await until { main.glance?.page === kept && kept != nil }, main.glance)
                press("w")
                check("⌘W closes only the glance", await until { main.glance == nil } && model.selectedTab?.id == tab && model.currentPage === page, model.selectedTab)
                await again()
                hit("\u{1b}", 53)
                check("Esc closes it too", await until { model.glance == nil && main.glance == nil }, model.glance)
                await again()
                // Straight to the view, as a window that is not in front takes the first click for itself. It can be too new to have a size.
                main.layoutSubtreeIfNeeded()
                let size = main.glance?.bounds.size
                if let glance = main.glance {
                    let beside = glance.convert(NSPoint(x: 12, y: glance.bounds.midY), to: nil)
                    let view = main.hitTest(main.convert(beside, to: main.superview))
                    if let view, GlanceView.around(view) === glance { view.mouseDown(with: NSEvent.mouseEvent(with: .leftMouseDown, location: beside, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: app.mainWindow!.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!) }
                }
                check("and so does a click beside it", await until { model.glance == nil && main.glance == nil } && model.selectedTab?.id == tab, size)
                await again()
                let page = model.glance
                press("o")
                check("⌘O keeps it as a tab, still loaded", await until { model.selectedTab?.title == "Page next" && model.currentPage === page && page != nil && model.glance == nil }, model.selectedTab)
                model.closeSelected()
                model.select(tab)
            }
            model.closeSelected()

            check("other links are left for a little window", !model.route("\(origin)/other"))
            LittleWindowController.show("\(origin)/other", model: model, inBackground: true)
            let little = LittleWindowController.latest
            let littleWindow = little?.window
            check("which paints", await painted(little?.currentPage))
            if let content = littleWindow?.contentView {
                content.layoutSubtreeIfNeeded()
                let drawn = drawing(of: content)
                save(NSImage(size: drawn.size, flipped: false) { rect in
                    content.effectiveAppearance.performAsCurrentDrawingAppearance { NSColor.windowBackgroundColor.setFill() }
                    rect.fill()
                    drawn.draw(in: rect)
                    return true
                }, to: folder.appending(path: "20-little-window.png"))
            }
            let kept = little?.currentPage
            // It belongs to Home's profile, and still does after a switch to a space with another one.
            model.show(model.workspace.spaces[0].id)
            little?.adopt()
            check("and goes back to a space of its own profile", model.workspace.activeSpace.name == "Home", model.workspace.activeSpace.name)
            check("and can become a tab without reloading", model.currentPage === kept && model.selectedTab?.title == "Page other", model.selectedTab?.title)

            _ = try? await model.currentPage?.evaluate("window.open('/popup'); 0", asUser: true)
            check("a popup opens as a tab", await until { model.selectedTab?.title == "Page popup" }, model.selectedTab?.title)
            _ = try? await model.currentPage?.evaluate("window.close(); 0")
            check("a page can close its own tab", await until { model.selectedTab?.title != "Page popup" })

            model.open("\(origin)/extended")
            _ = await painted(model.currentPage)
            let ran = try? await model.currentPage?.evaluate("document.documentElement.dataset.extension") as? String
            check("an extension's script runs in pages", ran == "ran", ran)
            let button = model.extensions.installed["Profile 1"]?.first { $0.name == "Check" }
            check("the extension is listed with its button", button?.hasAction == true, model.extensions.installed)
            if ProcessInfo.processInfo.environment["CI"] == nil {
                print("SKIP its button: the popup would bring the app to the front, over whatever the user is doing")
            } else if let button, let page = model.currentPage as? ChromiumPage {
                let anchor = app.mainWindow!.convertPoint(toScreen: NSPoint(x: 100, y: 700))
                do { try await model.extensions.press(button.id, on: page, anchor: anchor) } catch { check("its button works", false, error) }
                var opened: String?
                for _ in 0..<50 where opened == nil {
                    opened = try? await page.evaluate("document.documentElement.dataset.popup ?? null") as? String
                    try? await Task.sleep(for: .milliseconds(50))
                }
                check("its button opens its popup for this page", opened == "opened", opened)
                // macOS shows no popup for a window on another desktop.
                if app.mainWindow!.isOnActiveSpace {
                    let popup = NSApp.windows.first { window in
                        let across = abs(window.frame.minX - anchor.x), down = abs(window.frame.maxY - anchor.y)
                        return window.isVisible && across < 1 && down < 1
                    }
                    check("the popup hangs from the button", popup != nil, NSApp.windows.filter(\.isVisible).map { "\($0.className) \($0.title) \($0.frame)" })
                } else {
                    print("SKIP the popup hangs from the button: the window is on another desktop")
                }
            }

            var preferences = model.workspace.preferences
            preferences.searchTemplate = "\(origin)/search-%s"
            preferences.linkSpaceID = model.workspace.spaces[0].id
            model.setPreferences(preferences)
            model.submit(.search("arch"))
            check("a search goes to the chosen engine", await until { model.selectedTab?.title == "Page search-arch" }, model.selectedTab?.title)
            check("a link without a rule goes to the chosen space", model.route("\(origin)/unclaimed") && model.workspace.activeSpace.name == "Work")
            let settings = SettingsWindow.make(model: model, app: app)
            settings.orderBack(nil)
            try? await Task.sleep(for: .milliseconds(500))
            if let view = settings.contentView, let png = drawing(of: view).tiffRepresentation.flatMap(NSBitmapImageRep.init(data:))?.representation(using: .png, properties: [:]) {
                try? png.write(to: folder.appending(path: "9-settings.png"))
            }
            settings.close()
            model.setPreferences(Preferences())

            model.open("\(origin)/fragile")
            _ = await painted(model.currentPage)
            weak let fragile = model.currentPage
            _ = try? await fragile?.evaluate("window.before = true")
            @MainActor func covers() -> Int { (app.mainWindow!.contentView as! MainView).cardCovers.count }
            fragile?.load("chrome://crash")
            check("a crashed page says so", await until { fragile?.hasCrashed == true && covers() == 1 }, covers())
            await picture("9-crashed")
            let enter = NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: app.mainWindow!.windowNumber, context: nil,
                characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36)!
            check("but leaves Return alone", !app.mainWindow!.performKeyEquivalent(with: enter) && fragile?.hasCrashed == true)
            // What its button does.
            fragile?.reload()
            check("and goes away when it is loaded again", await until { fragile?.hasCrashed == false && covers() == 0 && fragile?.isLoading == false }, covers())
            let text = try? await fragile?.evaluate("window.before === undefined && document.body.innerText") as? String
            check("with the same page, drawn anew", text?.contains("This page is fragile") == true && fragile?.url == "\(origin)/fragile", [text, fragile?.url])
            model.closeSelected()
            check("and is gone once closed", await until { fragile == nil })

            await checkPermissions(over: app.mainWindow!, origin: origin, check: check)
            await checkEngines(model: model, origin: origin, folder: folder, check: check, picture: picture)

            let arc = folder.appending(path: "arc", directoryHint: .isDirectory)
            do {
                try makeArcFolder(arc)
                let before = model.workspace.spaces.count
                AppDelegate.apply(try ArcImport.load(from: arc), from: arc, to: model)
                check("an Arc import adds its space", model.workspace.spaces.count == before + 1 && model.workspace.spaces.last?.name == "From Arc")
                check("with its icons", model.favicons.icon(for: "https://arc.example/") != nil)
            } catch { check("an Arc import works", false, error) }

            check("the little window is gone", littleWindow?.isVisible == false)

            model.session.save()
            guard case .workspace(let saved, var views)? = try? WorkspaceFile(url: app.paths.workspace).load() else { fatalError("no saved workspace") }
            check("each window's place is saved", views.allSatisfy { $0.place != nil }, views)
            for index in views.indices { views[index].place = nil }
            check("and the rest of the workspace", saved == model.workspace && views == model.session.windows.map(\.view), views)
            print("DONE failures=\(failures)")
            Engine.quit()
        }
        limit()
    }

    /// The question that a page's request for a permission asks.
    private static func checkPermissions(
        over window: NSWindow, origin: String, check: @MainActor (String, Bool, @autoclosure () -> Any?) -> Void
    ) async {
        var allowed: Bool?
        func button(_ title: String, in view: NSView?) -> NSButton? {
            if let button = view as? NSButton, button.title == title { return button }
            return view?.subviews.compactMap { button(title, in: $0) }.first
        }
        func ask() async -> NSWindow? {
            allowed = nil
            PermissionPrompt.ask(origin: origin, kinds: 8, over: window) { allowed = $0 }
            _ = await until { window.attachedSheet != nil }
            return window.attachedSheet
        }
        let allow = button("Allow", in: await ask()?.contentView)
        allow?.performClick(nil)
        try? await Task.sleep(for: .milliseconds(100))
        check("a permission can't be allowed the moment it is asked for", allow != nil && allowed == nil && window.attachedSheet != nil, allowed)
        _ = await until { allow?.isEnabled == true }
        allow?.performClick(nil)
        check("but soon after", await until { allowed == true && window.attachedSheet == nil }, allowed)
        button("Don't Allow", in: await ask()?.contentView)?.performClick(nil)
        check("and refused at once", await until { allowed == false && window.attachedSheet == nil }, allowed)
    }

    /// Sites that open in WebKit. The check server answers as localhost too, which makes another site of it.
    private static func checkEngines(
        model: BrowserModel, origin: String, folder: URL, check: @MainActor (String, Bool, @autoclosure () -> Any?) -> Void,
        picture: @MainActor (String) async -> Void
    ) async {
        let site = origin.replacing("127.0.0.1", with: "localhost")
        model.open("\(site)/film")
        _ = await until { model.selectedTab?.title == "Page film" }
        check("sites start in Chromium", model.currentPage is ChromiumPage, nil)
        model.switchEngine()
        check("a site can move to WebKit", await until { model.currentPage is WebKitPage && model.currentPage?.isLoading == false }, model.currentPage)
        let agent = try? await model.currentPage?.evaluate("navigator.userAgent") as? String
        check("which looks like Safari", agent?.contains(/Version\/[0-9.]+ Safari\//) == true && agent?.contains("Chrome") == false, agent)
        await picture("8-webkit")
        if let film = model.currentPage as? WebKitPage, let process = film.web?.value(forKey: "_webProcessIdentifier") as? pid_t, process > 0 {
            kill(process, SIGKILL)
            check("a crashed WebKit page says so", await until { film.hasCrashed }, nil)
            film.reload()
            let back = await until { !film.hasCrashed && !film.isLoading }
            let title = try? await film.evaluate("document.title") as? String
            check("and loads again", back && title == "Page film", title)
        } else {
            check("a WebKit page has a process", false, nil)
        }

        _ = try? await model.currentPage?.evaluate("window.open('/popup') === null", asUser: true)
        check("a WebKit popup opens as a tab", await until { model.selectedTab?.title == "Page popup" }, model.selectedTab?.title)
        let opener = try? await model.currentPage?.evaluate("opener !== null") as? Bool
        check("with its opener", opener == true && model.currentPage is WebKitPage, opener)
        _ = try? await model.currentPage?.evaluate("window.close()")
        check("and can close itself", await until { model.selectedTab?.title != "Page popup" }, model.selectedTab?.title)

        Downloads.folder = folder.appending(path: "downloads", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: Downloads.folder, withIntermediateDirectories: true)
        weak var closed: WKWebView?
        let window = NSApp.windows.first { $0.contentView is MainView }
        /// Answers the question a download asks. False when none comes.
        func answer(_ yes: Bool) async -> Bool {
            guard await until({ window?.attachedSheet != nil }), let sheet = window?.attachedSheet else { return false }
            window?.endSheet(sheet, returnCode: yes ? .alertFirstButtonReturn : .alertSecondButtonReturn)
            return true
        }
        for count in 1...2 {
            model.open("\(site)/file")
            closed = (model.currentPage as? WebKitPage)?.web
            check("a download asks first", await answer(true), nil)
            _ = await until { model.downloads.items.count == count }
            model.closeSelected()
        }
        check("a closed page is gone", await until { closed == nil }, nil)
        let saved = await until { model.downloads.items.filter { $0.state == .done }.count == 2 }
        check("downloads from WebKit finish after their tab closes", saved, model.downloads.items)
        check("and don't replace each other", Set(model.downloads.items.map(\.file.lastPathComponent)) == ["check.html", "check (1).html"], model.downloads.items)
        model.open("\(site)/slow")
        _ = await answer(true)
        if await until({ model.downloads.isRunning }), let place = model.downloads.items.first(where: \.isRunning)?.file {
            try? Data("mine".utf8).write(to: place)
            _ = await until(seconds: 10) { !model.downloads.isRunning }
            let kept = try? String(contentsOf: place, encoding: .utf8), item = model.downloads.items.first { $0.file.lastPathComponent == "slow (1).html" }
            check("one whose place was taken gets another", kept == "mine" && item?.state == .done, model.downloads.items)
            if let item { model.downloads.remove(item.id) }
        } else {
            check("a slow download starts", false, model.downloads.items)
        }
        model.closeSelected()
        model.open("\(origin)/sender")
        _ = await until { model.selectedTab?.title == "Page sender" }
        _ = try? await model.currentPage?.evaluate("void (location.href = '\(site)/file')")
        check("so does one that a Chromium page led to", await answer(false), nil)
        try? await Task.sleep(for: .milliseconds(300))
        check("and no means no", model.downloads.items.count == 2 && window?.attachedSheet == nil, model.downloads.items)

        model.open("\(origin)/start")
        _ = await until { model.selectedTab?.title == "Page start" }
        let tab = model.selectedTab?.id
        _ = try? await model.currentPage?.evaluate("void (location.href = '\(site)/next')")
        check("a link to such a site changes the engine", await until { model.currentPage is WebKitPage && model.selectedTab?.title == "Page next" }, model.selectedTab)
        check("in the same tab", model.selectedTab?.id == tab, nil)

        model.open("\(origin)/links")
        _ = await until { model.currentPage?.title == "Page links" }
        if let below = model.currentPage {
            below.delegate?.page(below, opensWindow: "\(origin)/next", .glance)
            _ = await until { model.glance?.title == "Page next" }
            let glance = model.glance
            _ = try? await glance?.evaluate("void (document.body.innerHTML = '<input value=typed>', document.querySelector('input').focus())")
            _ = try? await below.evaluate("void (location.href = '\(site)/next')")
            check("a page under a glance changes engine", await until { model.currentPage is WebKitPage && model.currentPage?.title == "Page next" }, model.currentPage)
            let typed = try? await model.glance?.evaluate("document.querySelector('input')?.value") as? String
            check("and leaves what is typed there", glance != nil && model.glance === glance && typed == "typed", typed)
            check("and the keyboard", (below.view.window ?? model.currentPage?.view.window).flatMap { $0.firstResponder as? NSView }.flatMap(GlanceView.around) != nil, model.currentPage?.view.window?.firstResponder)
            model.closeGlance()
        }
        model.closeSelected()

        // The same out of sight, where the tab gets no page for now. Then it goes to another profile.
        model.open("\(origin)/links")
        _ = await until { model.currentPage?.title == "Page links" }
        if let below = model.currentPage, let tab = model.selectedTab?.id {
            below.delegate?.page(below, opensWindow: "\(origin)/next", .glance)
            _ = await until { model.glance?.title == "Page next" }
            let glance = model.glance
            model.open("\(origin)/aside")
            _ = await until { model.selectedTab?.title == "Page aside" }
            _ = try? await below.evaluate("void (location.href = '\(site)/next')")
            check("a hidden glance stays too", await until { model.pages[tab] == nil } && glance != nil && model.session.glances[tab] === glance, [model.pages[tab], model.session.glances[tab]])
            if let other = model.workspace.spaces.first(where: { $0.profileID != model.workspace.profileID(of: tab) }) { model.move(tab, to: .today(other.id)) }
            check("but not in another profile", model.workspace.profileID(of: tab) != glance?.profileID && model.session.glances[tab] == nil, model.session.glances[tab])
            model.closeSelected()
            model.close(tab)
        }

        model.open("\(origin)/opener")
        _ = await until { model.selectedTab?.title == "Page opener" }
        let opening = model.currentPage
        _ = try? await opening?.evaluate("void (addEventListener('message', event => { document.title = event.data }), window.open('\(site)/account'))", asUser: true)
        check("a popup that has an opener keeps its engine", await until { model.selectedTab?.title == "Page account" && model.currentPage is ChromiumPage }, model.selectedTab)
        _ = try? await model.currentPage?.evaluate("opener.postMessage('signed in', '*')")
        check("and can answer it", await until { opening?.title == "signed in" }, opening?.title)
        _ = try? await opening?.evaluate("void setTimeout(blank => { blank.location = '\(site)/later' }, 300, window.open(''))", asUser: true)
        check("also one that opens blank", await until { model.selectedTab?.title == "Page later" && model.currentPage is ChromiumPage }, model.selectedTab)
        let hasOpener = try? await model.currentPage?.evaluate("opener !== null") as? Bool
        check("and keeps its opener", hasOpener == true, hasOpener)
        _ = try? await opening?.evaluate(
            "void Object.assign(document.createElement('a'), { href: '\(site)/linked', target: '_blank' }).click()", asUser: true)
        check("a link to a new tab has none, and changes engine", await until { model.selectedTab?.title == "Page linked" && model.currentPage is WebKitPage }, model.selectedTab)

        // The tab has its title from the page that Chromium began to load.
        _ = await until { model.currentPage?.title == "Page linked" }
        // A real one, as WebKit does not believe a script about the keys.
        if let page = model.currentPage as? WebKitPage, let web = page.view.subviews.first, let window = web.window,
           let place = try? await page.evaluate("(() => { const box = document.querySelector('a').getBoundingClientRect(); return [box.x + box.width / 2, box.y + box.height / 2] })()") as? [Double] {
            let point = web.convert(NSPoint(x: place[0], y: web.isFlipped ? place[1] : web.bounds.height - place[1]), to: nil)
            for (type, send) in [(NSEvent.EventType.leftMouseDown, web.mouseDown), (.leftMouseUp, web.mouseUp)] {
                NSEvent.mouseEvent(with: type, location: point, modifierFlags: .shift, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1).map(send)
            }
        }
        check("a Shift-click opens a glance from there too", await until { model.glance?.title == "Page next" && model.glance is WebKitPage }, model.glance?.title)
        // Once the page has the keyboard.
        if let window = model.currentPage?.view.window {
            _ = await until { (window.firstResponder as? NSView).flatMap(GlanceView.around) != nil }
            NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53).map(window.sendEvent)
        }
        check("and Esc closes it", await until { model.glance == nil }, model.glance)
        model.closeGlance()

        LittleWindowController.show("\(origin)/little", model: model, inBackground: true)
        let little = LittleWindowController.latest
        _ = await until { little?.currentPage.title == "Page little" }
        _ = try? await little?.currentPage.evaluate("void (location.href = '\(site)/moved')")
        check("a little window changes too", await until { LittleWindowController.latest?.currentPage.title == "Page moved" && LittleWindowController.latest?.currentPage is WebKitPage }, nil)
        LittleWindowController.latest?.close()

        model.switchEngine()
        check("and back to Chromium", await until { model.currentPage is ChromiumPage && model.currentPage?.title == "Page linked" }, model.currentPage)
    }

    /// Plays EZDRM's public test stream, which is protected with FairPlay, and sound from a tab that is not in front.
    static func runStreaming(model: BrowserModel, origin: String) {
        Task {
            var failures = 0
            @MainActor func check(_ name: String, _ passed: Bool, _ detail: Any?) {
                if !passed { failures += 1 }
                print("\(passed ? "PASS" : "FAIL") \(name)\(passed ? "" : ": \(detail ?? "nil")")")
            }
            model.open("\(origin)/stream")
            _ = await until { model.selectedTab?.title == "Page stream" }
            model.switchEngine()
            _ = await until { model.selectedTab?.title == "Page stream" && model.currentPage?.isLoading == false }
            let page = model.currentPage as? WebKitPage
            // Its servers answer their own pages only, so this one takes their address.
            page?.web?.loadSimulatedRequest(URLRequest(url: URL(string: "https://fps.ezdrm.com/demo/video/voussoir.html")!), responseHTML: """
                <!doctype html><title>Protected</title><video id="v" muted playsinline style="width: 640px"></video><script>
                window.steps = [];
                const v = document.getElementById('v'), note = step => steps.push('' + step);
                const asset = '09cc0377-6dd4-40cb-b09d-b582236e70fe';
                // Apple's format for a key request: the stream's own data, then the asset and the certificate with their lengths.
                const request = (start, certificate) => {
                  const name = new Uint8Array(new Uint16Array([...asset].map(c => c.charCodeAt(0))).buffer);
                  const length = bytes => new Uint8Array(new Uint32Array([bytes.byteLength]).buffer);
                  return new Uint8Array([...start, ...length(name), ...name, ...length(certificate), ...certificate]);
                };
                v.addEventListener('error', () => note('video error ' + v.error?.message));
                fetch('eleisure.cer').then(answer => answer.arrayBuffer()).then(certificate => {
                  v.addEventListener('webkitneedkey', event => {
                    v.webkitSetMediaKeys(new WebKitMediaKeys('com.apple.fps.1_0'));
                    const session = v.webkitKeys.createSession('video/mp4', request(event.initData, new Uint8Array(certificate)));
                    session.addEventListener('webkitkeymessage', async event => {
                      const answer = await fetch('/api/licenses/' + asset, {
                        method: 'POST', headers: { 'Content-Type': 'application/octet-stream' }, body: event.message });
                      note('license ' + answer.status);
                      session.update(new Uint8Array(await answer.arrayBuffer()));
                    });
                    session.addEventListener('webkitkeyerror', () => note('key error ' + session.error?.systemCode));
                  });
                  v.src = 'ezdrm.m3u8';
                  v.play().catch(note);
                }).catch(note);
                </script>
                """)
            var state: String?
            for _ in 0..<80 where state?.hasPrefix("played") != true {
                try? await Task.sleep(for: .milliseconds(250))
                state = try? await page?.evaluate(
                    "(v.currentTime > 2 ? 'played ' : 'at ' + v.currentTime + ' ') + v.videoWidth + 'x' + v.videoHeight + ' ' + steps.join(', ')", asUser: true) as? String
            }
            check("a FairPlay stream plays", state?.hasPrefix("played") == true, state)
            print("INFO \(state ?? "nil")")

            // Barely audible: WebKit does not count silence as playing.
            let site = origin.replacing("127.0.0.1", with: "localhost")
            model.open("\(site)/music")
            _ = await until { model.selectedTab?.title == "Page music" }
            model.switchEngine()
            _ = await until { model.currentPage is WebKitPage && model.selectedTab?.title == "Page music" && model.currentPage?.isLoading == false }
            let music = model.currentPage as? WebKitPage
            _ = try? await music?.evaluate("""
                (async () => {
                  window.audio = new AudioContext(); const tone = audio.createOscillator(), quiet = audio.createGain();
                  quiet.gain.value = 0.002; tone.connect(quiet).connect(audio.destination); tone.start(); await audio.resume();
                })()
                """, asUser: true)
            check("a playing tab shows it", await until { music?.isAudible == true }, nil)
            model.open("\(origin)/elsewhere")
            try? await Task.sleep(for: .seconds(1))
            let before = try? await music?.evaluate("audio.currentTime", asUser: true) as? Double
            try? await Task.sleep(for: .seconds(3))
            let after = try? await music?.evaluate("audio.currentTime", asUser: true) as? Double
            check("and goes on playing behind another", (after ?? 0) - (before ?? 0) > 2.5 && music?.isAudible == true, [before, after])
            weak var stream: WKWebView?, sound: WKWebView?
            (stream, sound) = (page?.web, music?.web)
            for (id, page) in model.pages where page is WebKitPage { model.close(id) }
            check("closed pages are gone, and their sound with them", await until { stream == nil && sound == nil }, nil)
            print("DONE failures=\(failures)")
            Engine.quit()
        }
        limit()
    }

    /// Installs the real uBlock Origin from its GitHub releases, then asks for an address every list blocks.
    static func runBlocker(app: AppDelegate, model: BrowserModel, origin: String) {
        Task {
            var failures = 0
            @MainActor func check(_ name: String, _ passed: Bool, _ detail: Any?) {
                if !passed { failures += 1 }
                print("\(passed ? "PASS" : "FAIL") \(name)\(passed ? "" : ": \(detail ?? "")")")
            }
            model.open("\(origin)/ads")
            _ = await until { model.selectedTab?.title == "Page ads" }
            let request = "fetch('https://ads.pubmatic.com/AdServer/js/pwt.js?' + Math.random(), {mode: 'no-cors'}).then(() => 'loaded', () => 'blocked')"
            let before = try? await model.currentPage?.evaluate(request) as? String
            check("an ad server answers without a blocker", before == "loaded", before)

            model.setBlocksAds(true)
            let installed = await until(seconds: 60) {
                model.extensions.installed["Default"]?.contains { $0.id == UBlockOrigin.extensionID && $0.isEnabled } == true
            }
            check("uBlock Origin is installed and on", installed, model.extensions.blockerProblem)
            var after: String?
            // Pages opened before it was there are not watched, and its filter lists take a moment to load.
            model.open("\(origin)/after")
            _ = await until { model.selectedTab?.title == "Page after" }
            for _ in 0..<60 where after != "blocked" {
                after = try? await model.currentPage?.evaluate(request) as? String
                try? await Task.sleep(for: .milliseconds(500))
            }
            check("an ad server is blocked", after == "blocked", after)

            app.openPrivateWindow("\(origin)/private", inBackground: true)
            guard await until(seconds: 30, { !app.privateWindows.isEmpty }) else { fatalError("no private window opened") }
            let window = app.privateWindows[0].model
            _ = await until { window.selectedTab?.title == "Page private" }
            after = nil
            for _ in 0..<60 where after != "blocked" {
                after = try? await window.currentPage?.evaluate(request) as? String
                try? await Task.sleep(for: .milliseconds(500))
            }
            check("in private windows too", after == "blocked", after)

            model.setBlocksAds(false)
            let off = await until { model.extensions.installed["Default"]?.first { $0.id == UBlockOrigin.extensionID }?.isEnabled == false }
            check("the switch turns it off", off, nil)
            print("DONE failures=\(failures)")
            Engine.quit()
        }
        limit()
    }

    static func press(_ key: String, _ modifiers: NSEvent.ModifierFlags = .command, code: UInt16 = 0) {
        let event = NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: modifiers, timestamp: 0, windowNumber: 0, context: nil,
            characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: code)!
        _ = NSApp.mainMenu!.performKeyEquivalent(with: event)
    }

    static func limit() {
        Task {
            try await Task.sleep(for: .seconds(110))
            print("FAIL stuck with \(Engine.pageCount) pages and \(NSApp.windows.filter(\.isVisible).map(\.className))")
            exit(1)
        }
    }

    /// The smallest folder Arc could leave: one space, one tab and that tab's icon.
    private static func makeArcFolder(_ folder: URL) throws {
        let icons = folder.appending(path: "SidebarItemsFaviconCache", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: icons, withIntermediateDirectories: true)
        let sidebar = """
            {"sidebar": {"containers": [{"global": {}}, {
              "topAppsContainerIDs": [],
              "spaces": ["S", {"id": "S", "title": "From Arc", "containerIDs": ["pinned", "P", "unpinned", "U"]}],
              "items": [
                "P", {"id": "P", "childrenIds": ["T"], "data": {"itemContainer": {}}},
                "U", {"id": "U", "childrenIds": [], "data": {"itemContainer": {}}},
                "T", {"id": "T", "childrenIds": [], "data": {"tab": {"savedTitle": "Arc tab", "savedURL": "https://arc.example/"}}}
              ]}]}}
            """
        try Data(sidebar.utf8).write(to: folder.appending(path: "StorableSidebar.json"))
        let dot = NSImage(size: NSSize(width: 32, height: 32), flipped: false) { NSColor.systemRed.setFill(); $0.fill(); return true }
        // MD5 of the tab's ID, T
        try NSBitmapImageRep(data: dot.tiffRepresentation!)!.representation(using: .png, properties: [:])!
            .write(to: icons.appending(path: "b9ece18c950afbfa6b0fdbfa4ff731d3"))
    }

    static func until(seconds: Int = 5, tries: Int? = nil, _ condition: @MainActor () -> Bool) async -> Bool {
        for _ in 0..<(tries ?? seconds * 20) {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return false
    }

    /// AppKit draws the window's own views; each page's picture comes from the engine and goes between them and the overlays.
    static func snapshot(_ view: MainView, model: BrowserModel, to file: URL) async {
        view.layoutSubtreeIfNeeded()
        var layers = [(view.bounds, drawing(of: view))]
        for tab in model.visibleTabs {
            guard let page = model.pages[tab.id] else { continue }
            let picture = model.draws(tab.id) ? await page.picture() : nil
            if let picture { layers.append((page.view.convert(page.view.bounds, to: view), NSImage(cgImage: picture, size: page.view.bounds.size))) }
        }
        if let glance = view.glance {
            layers.append((glance.convert(glance.bounds, to: view), drawing(of: glance)))
            if let picture = await glance.page.picture() { layers.append((glance.page.view.convert(glance.page.view.bounds, to: view), NSImage(cgImage: picture, size: glance.page.view.bounds.size))) }
        }
        layers += view.cardCovers.map { ($0.convert($0.bounds, to: view), drawing(of: $0)) }
        layers += view.overlays.map { ($0.frame, drawing(of: $0)) }
        let result = NSImage(size: view.bounds.size, flipped: view.isFlipped) { rect in
            NSColor.windowBackgroundColor.setFill()
            rect.fill()
            for (frame, image) in layers {
                image.draw(in: frame, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            }
            return true
        }
        save(result, to: file)
    }

    static func save(_ image: NSImage, to file: URL) {
        guard let tiff = image.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return }
        try? png.write(to: file)
    }

    static func drawing(of view: NSView) -> NSImage {
        let image = NSImage(size: view.bounds.size)
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return image }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        image.addRepresentation(bitmap)
        return image
    }
}
#endif
