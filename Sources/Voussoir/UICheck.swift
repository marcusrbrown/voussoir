#if DEBUG
import AppKit
import VoussoirCore

/// `Voussoir --ui-check <origin> <folder>`: drives the real window through its main flows on made-up tabs, checks each
/// one, and leaves pictures in the folder. The app draws the pictures itself, so no screen recording permission is needed.
enum UICheck {
    static func arguments(in arguments: [String]) -> (origin: String, folder: URL)? {
        guard let flag = arguments.firstIndex(of: "--ui-check"), arguments.indices.contains(flag + 2) else { return nil }
        return (arguments[flag + 1], URL(fileURLWithPath: arguments[flag + 2], isDirectory: true))
    }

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
            spaces: [work, home], activeSpaceID: work.id, routes: [LinkRoute(match: .contains("routed"), spaceID: home.id)])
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
                guard let page else { return false }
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
            check("the page names its tab", await until { model.selectedTab?.title == "Page news" }, model.selectedTab?.title)
            await picture("2-tab")

            model.commandBar = .newTab
            await picture("3-command-bar")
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

            model.isFinding = true
            model.currentPage?.find("page", isNewSearch: true)
            check("find counts matches", await until { model.currentPage?.findResult?.count == 2 }, model.currentPage?.findResult as Any)
            await picture("5-find")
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
            await picture("6-second-space-light")

            check("other links are left for a little window", !model.route("\(origin)/other"))
            LittleWindowController.show("\(origin)/other", model: model)
            let little = LittleWindowController.latest
            check("which paints", await painted(little?.currentPage))
            let kept = little?.currentPage
            little?.adopt()
            check("and can become a tab without reloading", model.currentPage === kept && model.selectedTab?.title == "Page other", model.selectedTab?.title)

            _ = try? await model.currentPage?.evaluate("window.open('/popup'); 0", asUser: true)
            check("a popup opens as a tab", await until { model.selectedTab?.title == "Page popup" }, model.selectedTab?.title)
            _ = try? await model.currentPage?.evaluate("window.close(); 0")
            check("a page can close its own tab", await until { model.selectedTab?.title != "Page popup" })

            let arc = folder.appending(path: "arc", directoryHint: .isDirectory)
            do {
                try makeArcFolder(arc)
                let before = model.workspace.spaces.count
                AppDelegate.apply(try ArcImport.load(from: arc).workspace, from: arc, to: model)
                check("an Arc import adds its space", model.workspace.spaces.count == before + 1 && model.workspace.spaces.last?.name == "From Arc")
                check("with its icons", model.favicons.icon(for: "https://arc.example/") != nil)
            } catch { check("an Arc import works", false, error) }

            model.save()
            let saved = try? WorkspaceFile(url: app.paths.workspace).load()
            check("the workspace is saved", saved == .workspace(model.workspace))
            print("DONE failures=\(failures)")
            Engine.quit()
        }
        Task {
            try await Task.sleep(for: .seconds(45))
            print("FAIL stuck")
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
        // MD5 of https://arc.example/
        try NSBitmapImageRep(data: dot.tiffRepresentation!)!.representation(using: .png, properties: [:])!
            .write(to: icons.appending(path: "f466d5f887237cf1b86100a1e16b7c4e"))
    }

    private static func until(_ condition: @MainActor () -> Bool) async -> Bool {
        for _ in 0..<100 {
            if condition() { return true }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return false
    }

    /// AppKit draws the window's own views; each page's picture comes from the engine and goes between them and the overlays.
    private static func snapshot(_ view: MainView, model: BrowserModel, to file: URL) async {
        view.layoutSubtreeIfNeeded()
        var layers = [(view.bounds, drawing(of: view))]
        for tab in model.visibleTabs {
            guard let page = model.pages[tab.id], page.browser.pictureSize != .zero else { continue }
            let picture: CGImage? = await withCheckedContinuation { done in
                page.browser.copyPicture(in: NSRect(origin: .zero, size: page.browser.pictureSize), pixels: .zero) { done.resume(returning: $0?.copy()) }
            }
            if let picture { layers.append((page.view.convert(page.view.bounds, to: view), NSImage(cgImage: picture, size: page.view.bounds.size))) }
        }
        layers += view.overlays.map { ($0.frame, drawing(of: $0)) }
        let result = NSImage(size: view.bounds.size, flipped: view.isFlipped) { rect in
            NSColor.windowBackgroundColor.setFill()
            rect.fill()
            for (frame, image) in layers {
                image.draw(in: frame, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
            }
            return true
        }
        guard let tiff = result.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) else { return }
        try? png.write(to: file)
    }

    private static func drawing(of view: NSView) -> NSImage {
        let image = NSImage(size: view.bounds.size)
        guard let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return image }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        image.addRepresentation(bitmap)
        return image
    }
}
#endif
