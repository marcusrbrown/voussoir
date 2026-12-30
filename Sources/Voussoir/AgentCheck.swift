#if DEBUG
import AppKit
import SwiftUI
import VoussoirCore

/// An agent at work: it starts this app's own command and talks to it as Mothership would. scripts/check-app.sh runs it with
/// VOUSSOIR_CHECK=agents.
enum AgentCheck {
    /// The command, and what it says.
    private final class Agent {
        private let process = Process()
        private let input = Pipe(), output = Pipe()
        private var next = 0
        /// What came with the last answer.
        private(set) var image: Data?

        init() throws {
            process.executableURL = Bundle.main.executableURL
            process.arguments = ["--mcp"]
            (process.standardInput, process.standardOutput) = (input, output)
            try process.run()
        }

        func send(_ method: String, _ params: [String: Any]) async -> [String: Any] {
            next += 1
            var params = params
            params["_meta"] = [
                "io.modelcontextprotocol/protocolVersion": "2026-07-28", "io.modelcontextprotocol/clientCapabilities": [String: Any](),
                "io.modelcontextprotocol/clientInfo": ["name": "Mothership"],
            ] as [String: Any]
            let message = try! JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": next, "method": method, "params": params] as [String: Any])
            try? input.fileHandleForWriting.write(contentsOf: message + Data("\n".utf8))
            let answers = output.fileHandleForReading.fileDescriptor
            let line = await Task.detached { AgentSocket.readLine(from: answers) }.value
            guard let answer = line.flatMap({ try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }) else { return [:] }
            return answer["result"] as? [String: Any] ?? [:]
        }

        func call(_ tool: String, _ arguments: [String: Any] = [:]) async -> (text: String, isError: Bool) {
            let result = await send("tools/call", ["name": tool, "arguments": arguments]), content = result["content"] as? [[String: Any]] ?? []
            image = content.compactMap { $0["data"] as? String }.first.flatMap { Data(base64Encoded: $0) }
            return (content.compactMap { $0["text"] as? String }.first ?? "", result["isError"] as? Bool ?? true)
        }

        /// Whether it ends once nobody writes to it any more.
        func ends() async -> Bool {
            try? input.fileHandleForWriting.close()
            return await UICheck.until { !self.process.isRunning }
        }
    }

    static func run(_ request: CheckRequest, app: AppDelegate) {
        Task {
            var failures = 0
            @MainActor func check(_ name: String, _ passed: Bool, _ detail: Any?) {
                if !passed { failures += 1 }
                print("\(passed ? "PASS" : "FAIL") \(name)\(passed ? "" : ": \(detail ?? "nil")")")
            }
            let model = app.windows[0].model
            @MainActor func title(_ name: String) -> Tab? { model.workspace.profiles.flatMap(\.favorites).first { $0.displayName == name } ?? model.workspace.spaces.flatMap { $0.pinned + $0.today }.flatMap(\.tabs).first { $0.displayName == name } }
            @MainActor func allow(_ change: (inout Preferences) -> Void) {
                var preferences = model.workspace.preferences
                change(&preferences)
                model.setPreferences(preferences)
            }
            let agent = try! Agent()
            let tools = await agent.send("tools/list", [:])["tools"] as? [Any]
            check("an agent finds the tools", tools?.count == 10, tools)
            let refused = await agent.call("list_tabs")
            check("but gets nothing until the user lets it in", refused.isError, refused)
            allow { $0.allowsAgents = true }
            check("its socket is the user's alone", await UICheck.until { (try? FileManager.default.attributesOfItem(atPath: app.paths.agentSocket.path))?[.posixPermissions] as? Int == 0o600 }, nil)

            model.select(title("news")!.id)
            let selected = model.selectedTab?.id
            let listed = await agent.call("list_tabs", ["query": "mail"])
            check("then it can search the tabs", !listed.isError && listed.text.contains(title("mail")!.id.uuidString) && !listed.text.contains("calendar"), listed)

            let opened = await agent.call("open_tab", ["url": "\(request.origin)/for-agents", "space": "work"])
            let id = opened.text.split(separator: " ").last.flatMap { UUID(uuidString: String($0)) }
            check("open one behind the user's", id != nil && model.workspace.tab(id!) != nil && model.selectedTab?.id == selected && model.pages[id!] == nil, opened)
            check("which is marked as its own", id.flatMap { model.session.agentMarks[$0] } == "Mothership", model.session.agentMarks)
            let read = await agent.call("read_tab", ["id": id?.uuidString ?? ""])
            check("read it without showing it", read.text.contains("This page is for-agents") && read.text.contains("Title: Page for-agents") && model.selectedTab?.id == selected, read)
            let part = await agent.call("read_tab", ["id": id?.uuidString ?? "", "offset": 5, "length": 4])
            check("or a part of it", part.text.hasSuffix("\n\npage") && part.text.contains("Read on with offset 9."), part)

            _ = await UICheck.until { model.currentPage?.title == "Page news" }
            _ = try? await model.currentPage?.evaluate("document.cookie = 'login=mine'", asUser: true)
            _ = await agent.call("open_tab", ["url": "\(request.origin)/cookies"])
            let mine = await agent.call("read_tab", ["id": title("127.0.0.1")?.id.uuidString ?? ""])
            check("pages have the user's logins", mine.text.contains("login=mine"), mine)
            let site = request.origin.replacing("127.0.0.1", with: "localhost")
            model.open("\(site)/film")
            _ = await UICheck.until { model.currentPage?.title == "Page film" }
            model.switchEngine()
            let film = model.selectedTab!.id
            model.select(selected!)
            model.session.unload(film)
            let webKit = await agent.call("read_tab", ["id": film.uuidString])
            check("a WebKit page too", webKit.text.contains("This page is film") && model.pages[film] is WebKitPage, webKit)

            _ = try? await model.pages[film]?.evaluate("void (JSON.stringify = () => (document.title = 'caught'))", asUser: true)
            let apart = await agent.call("read_tab", ["id": film.uuidString])
            check("whose own scripts have no part in it", apart.text.contains("This page is film") && model.pages[film]?.title == "Page film", apart)

            try? await Task.sleep(for: .milliseconds(300))
            await UICheck.snapshot(app.windows[0].window!.contentView as! MainView, model: model, to: request.folder.appending(path: "16-agents.png"))
            let shown = await agent.call("show_tab", ["id": id?.uuidString ?? ""])
            check("show one", !shown.isError && model.selectedTab?.id == id, shown)
            check("which takes its mark away", id.flatMap { model.session.agentMarks[$0] } == nil, model.session.agentMarks)
            _ = await agent.call("close_tab", ["id": id?.uuidString ?? ""])
            check("and close it, to the archive", model.workspace.archive.contains { $0.id == id } && model.selectedTab?.id != id, nil)
            let pinned = title("issues")!.id
            _ = await agent.call("read_tab", ["id": pinned.uuidString])
            let unloaded = await agent.call("close_tab", ["id": pinned.uuidString])
            check("a pinned one stays, unloaded", model.workspace.tab(pinned) != nil && model.pages[pinned] == nil, unloaded)

            // Pages it finds in a bad state, or leaves behind.
            _ = try? await model.currentPage?.evaluate("void (document.title = 'half \\ud83d', document.body.innerText = 'an emoji \\ud83d')", asUser: true)
            let half = await agent.call("read_tab", ["id": model.selectedTab?.id.uuidString ?? ""])
            check("half an emoji does not hide a page", !half.isError && half.text.contains("an emoji"), half)
            AgentServer.patience = .seconds(2)
            _ = try? await model.currentPage?.evaluate("void setTimeout(() => { const end = Date.now() + 4000; while (Date.now() < end) {} })", asUser: true)
            let busy = await agent.call("read_tab", ["id": model.selectedTab?.id.uuidString ?? ""])
            check("a busy page is not waited for forever", busy.isError && busy.text.contains("does not answer"), busy)
            try? await Task.sleep(for: .seconds(3))
            AgentServer.patience = .seconds(20)
            AgentServer.visitLength = .seconds(1)
            let left = title("swift")!.id, seen = title("webkit")!.id
            for id in [left, seen] { _ = await agent.call("read_tab", ["id": id.uuidString]) }
            let back = model.selectedTab?.id
            model.select(seen)
            try? await Task.sleep(for: .milliseconds(200))
            if let back { model.select(back) }
            check("a page it only read is unloaded again", await UICheck.until { model.pages[left] == nil }, nil)
            try? await Task.sleep(for: .seconds(1))
            check("but not one the user went to", model.pages[seen] != nil, nil)
            AgentServer.visitLength = .seconds(60)
            let late = model.openBehind("\(request.origin)/late", in: model.workspace.spaces[0].id)
            async let reading = agent.call("read_tab", ["id": late.uuidString])
            check("a slow page starts to load", await UICheck.until { model.pages[late]?.isLoading == true }, nil)
            allow { $0.allowsAgents = false }
            let withheld = await reading
            check("and is not handed over once agents are off", withheld.isError && withheld.text.contains("turned agents off"), withheld)
            allow { $0.allowsAgents = true }
            _ = await UICheck.until { FileManager.default.fileExists(atPath: app.paths.agentSocket.path) }

            // A caller that is not our command.
            let socket = app.paths.agentSocket
            func ask(_ request: AgentRequest) async -> AgentReply { await Task.detached { AgentSocket.ask(AgentCall(client: "x", request: request), at: socket) }.value }
            let below = await ask(.list(query: nil, space: nil, offset: -5, limit: -5)), local = await ask(.open(url: "file:///etc/passwd", space: nil))
            let sound = await ask(.list(query: nil, space: nil, offset: 0, limit: 5))
            check("a request that skipped our command is checked too", !below.isError && local.isError && !sound.isError, [below, local, sound])

            // What it must not see.
            app.openPrivateWindow("\(request.origin)/secret", inBackground: true)
            _ = await UICheck.until(seconds: 30) { app.privateWindows.first?.model.selectedTab?.title == "Page secret" }
            let all = await agent.call("list_tabs", ["limit": 200])
            check("a private window's tabs are not there", app.privateWindows.count == 1 && !all.isError && !all.text.contains("secret"), all)
            let hidden = app.privateWindows.first?.model.selectedTab?.id.uuidString ?? ""
            let secret = await agent.call("read_tab", ["id": hidden])
            check("nor by their id", secret.isError, secret)
            app.privateWindows.forEach { $0.window?.close() }
            model.open("\(request.origin)/job", in: model.workspace.spaces[1].id)
            let job = model.selectedTab!.id
            allow { $0.profilesHiddenFromAgents = ["Profile 1"] }
            let rest = await agent.call("list_tabs", ["limit": 200]), other = await agent.call("read_tab", ["id": job.uuidString])
            let into = await agent.call("open_tab", ["url": "\(request.origin)/x", "space": "Home"])
            check("a hidden profile is not there either", !rest.isError && !rest.text.contains("/job") && !rest.text.contains("Home") && other.isError && into.isError, [rest, other, into])

            let settings = SettingsWindow.make(model: model, app: app)
            settings.setContentSize(NSSize(width: 580, height: 980))
            settings.orderBack(nil)
            try? await Task.sleep(for: .milliseconds(500))
            if let view = settings.contentView, let png = UICheck.drawing(of: view).tiffRepresentation.flatMap(NSBitmapImageRep.init(data:))?.representation(using: .png, properties: [:]) {
                try? png.write(to: request.folder.appending(path: "17-agent-settings.png"))
            }
            settings.close()

            allow { $0.allowsAgents = false }
            check("turning it off ends it", await UICheck.until { !FileManager.default.fileExists(atPath: app.paths.agentSocket.path) }, nil)
            let after = await agent.call("list_tabs")
            check("for one that was connected too", after.isError, after)
            allow { $0.allowsAgents = true }
            _ = await UICheck.until { FileManager.default.fileExists(atPath: app.paths.agentSocket.path) }
            let again = await agent.call("list_tabs", ["query": "news"])
            check("and it can go on when it is back", !again.isError, again)
            check("the command ends with the agent", await agent.ends(), nil)
            print("DONE failures=\(failures)")
            Engine.quit()
        }
        UICheck.limit()
    }

    /// Clicking and typing, on a page that stays out of sight.
    static func runActing(_ request: CheckRequest, app: AppDelegate) {
        Task {
            var failures = 0
            @MainActor func check(_ name: String, _ passed: Bool, _ detail: Any?) {
                if !passed { failures += 1 }
                print("\(passed ? "PASS" : "FAIL") \(name)\(passed ? "" : ": \(detail ?? "nil")")")
            }
            let model = app.windows[0].model, session = model.session
            @MainActor func allow(_ change: (inout Preferences) -> Void) {
                var preferences = model.workspace.preferences
                change(&preferences)
                model.setPreferences(preferences)
            }
            allow { $0.allowsAgents = true }
            _ = await UICheck.until { FileManager.default.fileExists(atPath: app.paths.agentSocket.path) }
            let agent = try! Agent()
            model.open("\(request.origin)/mine")
            _ = await UICheck.until { model.currentPage?.title == "Page mine" }
            let mine = model.selectedTab!.id
            @MainActor func opened(_ path: String) async -> String { await agent.call("open_tab", ["url": "\(request.origin)/\(path)"]).text.split(separator: " ").last.map(String.init) ?? "" }
            @MainActor func page(_ id: String) -> ChromiumPage? { UUID(uuidString: id).flatMap { session.pages[$0] } as? ChromiumPage }
            @MainActor func eventually(_ condition: () async -> Bool) async -> Bool {
                for _ in 0..<50 {
                    if await condition() { return true }
                    try? await Task.sleep(for: .milliseconds(100))
                }
                return false
            }
            @MainActor func log(_ id: String) async -> String { (try? await page(id)?.evaluate("log.textContent", asUser: false) as? String) ?? "" }

            let form = await opened("form")
            let outline = await agent.call("inspect_tab", ["id": form])
            /// An element's id from the outline.
            func element(_ name: String, in outline: String = outline.text) -> String {
                outline.split(separator: "\n").first { $0.contains("\"\(name)\"") }.map { String($0.dropFirst().prefix { $0 != "]" }) } ?? "none"
            }
            check("an agent sees what can be used on a page", outline.text.contains("# This page is form") && outline.text.contains("] button \"Save it\"") && outline.text.contains("options: Red, Green"), outline)
            check("but not a password", outline.text.contains("\"Password\": filled in") && !outline.text.contains("hunter2") && !outline.text.contains("•"), outline)
            let refused = await agent.call("click_tab", ["id": form, "element": element("Save it")])
            check("and can't click until the user lets it", await log(form).isEmpty && refused.isError, refused)
            allow { $0.agentsMayAct = true }

            let clicked = await agent.call("click_tab", ["id": form, "element": element("Save it")])
            check("then it clicks as the user would", await log(form).contains("[clicked click trusted]") && clicked.text.hasPrefix("Clicked “Save it”. The page is Page form"), clicked)
            check("on a page that stays out of sight", model.selectedTab?.id == mine && page(form)?.view.window == nil, model.selectedTab)
            check("and the user can see where", session.agentWork[UUID(uuidString: form)!] == AgentWork(agent: "Mothership", step: "clicked “Save it”"), session.agentWork)
            for (name, tool, arguments) in [
                ("Your name", "type_in_tab", ["text": "Ada 🖤"]), ("Notes", "type_in_tab", ["text": " and new", "append": true]), ("Color", "type_in_tab", ["text": "green"]),
                ("Password", "type_in_tab", ["text": "secret"]), ("Agree", "click_tab", [:]), ("Message", "type_in_tab", ["text": "Hello"]), ("Far down", "click_tab", [:]),
                ("Your name", "type_in_tab", ["text": "Grace", "submit": true]),
            ] as [(String, String, [String: Any])] {
                let answer = await agent.call(tool, arguments.merging(["id": form, "element": element(name)]) { $1 })
                if answer.isError { check("\(tool) \(name)", false, answer) }
            }
            let done = await log(form)
            for (name, entry) in [
                ("it fills in a field", "[Your name=Ada 🖤 change trusted]"), ("adds to one", "[Notes=old and new change trusted]"), ("picks from a menu", "[Color=Green change"),
                ("ticks a box", "[Agree=true change trusted]"), ("scrolls to what is further down", "[far click trusted]"), ("and presses Enter", "[Your name=Grace change trusted]"),
            ] { check(name, done.contains(entry), done) }
            check("also in an editor", (try? await page(form)?.evaluate("document.querySelector('[contenteditable]').innerText", asUser: false) as? String) == "Hello", nil)
            _ = await agent.call("press_key", ["id": form, "key": "Backspace"])
            check("a key does what it does for the user", (try? await page(form)?.evaluate("document.querySelector('input').value", asUser: false) as? String) == "Grac", nil)

            let locked = await agent.call("type_in_tab", ["id": form, "text": "wrong field", "element": element("Locked")])
            check("a field that is locked is refused, not the one with the focus filled in", (try? await page(form)?.evaluate("document.querySelector('input').value", asUser: false) as? String) == "Grac" && locked.isError, locked)
            let menu = await agent.call("click_tab", ["id": form, "element": element("Color")])
            check("a menu does not open", menu.isError && menu.text.contains("type_in_tab"), menu)
            let missing = await agent.call("type_in_tab", ["id": form, "text": "Blue", "element": element("Color")])
            check("a menu says what it has", missing.isError && missing.text.contains("Red, Green"), missing)
            let file = await agent.call("click_tab", ["id": form, "element": element("File")])
            _ = await agent.call("click_tab", ["id": form, "element": element("Attach")])
            check("choosing a file is the user's", file.isError && !NSApp.windows.contains { $0 is NSOpenPanel && $0.isVisible }, [file, NSApp.windows])
            _ = try? await page(form)?.evaluate("void document.body.insertAdjacentHTML('beforeend', '<div role=dialog aria-label=Cookies style=\"position: fixed; inset: 0; background: tan\"></div>')", asUser: false)
            let covered = await agent.call("click_tab", ["id": form, "element": element("Save it")])
            check("what lies under something is not clicked", covered.isError && covered.text.contains("covered by “Cookies”"), covered)

            let shot = await agent.call("screenshot_tab", ["id": form])
            let picture = agent.image.flatMap(NSBitmapImageRep.init(data:))
            check("it can take a picture", !shot.isError && picture?.pixelsWide == 1024 && picture?.pixelsHigh == 768, shot)
            check("of what is there", picture?.colorAt(x: 500, y: 700)?.usingColorSpace(.sRGB).map { $0.redComponent > 0.75 && $0.blueComponent < 0.65 } == true, picture?.colorAt(x: 500, y: 700))
            try? agent.image?.write(to: request.folder.appending(path: "18-agent-picture.jpg"))

            page(form)?.load("\(request.origin)/form?again")
            _ = await UICheck.until { page(form)?.url.hasSuffix("again") == true && page(form)?.isLoading == false }
            let old = await agent.call("click_tab", ["id": form, "element": element("Save it")])
            check("an id from an earlier page is refused", await log(form).isEmpty && old.isError && old.text.contains("earlier page"), old)
            let links = await agent.call("inspect_tab", ["id": form, "query": "link"])
            let followed = await agent.call("click_tab", ["id": form, "element": element("next", in: links.text)])
            check("a tab it opens stays behind too", followed.text.contains("A tab opened: ") && followed.text.contains("/next. id: ") && model.selectedTab?.id == mine, followed)
            let byPlace = await agent.call("click_tab", ["id": form, "x": 76, "y": 175])
            check("it can click a place", await log(form).contains("[clicked click trusted]") && byPlace.text.hasPrefix("Clicked at 76, 175"), byPlace)

            for steps in [3.0, -5.0] {
                page(form)?.zoom(by: steps)
                try? await Task.sleep(for: .milliseconds(300))
                let before = await log(form)
                let zoomed = await agent.call("click_tab", ["id": form, "element": element("Save it", in: agent.call("inspect_tab", ["id": form]).text)])
                check("an element is found at another size", await log(form) != before, zoomed)
                // Where the button is in the picture: its place on the page, as large as the page is drawn.
                let middle = try? await page(form)?.evaluate("(() => { const box = document.querySelector('button').getBoundingClientRect(); return [box.x + box.width / 2, box.y + box.height / 2] })()", asUser: false) as? [Double]
                let inside = try? await page(form)?.evaluate("innerWidth", asUser: false) as? Double, scale = 1024 / (inside ?? 1)
                let earlier = await log(form)
                let placed = await agent.call("click_tab", ["id": form, "x": (middle?.first ?? 0) * scale, "y": (middle?.last ?? 0) * scale])
                check("and so is a place in the picture", await log(form) != earlier && abs(scale - 1) > 0.2, [placed, scale])
            }
            page(form)?.zoom(by: nil)

            model.select(UUID(uuidString: form)!)
            // A change of size stops a page that scrolls.
            _ = await eventually { (try? await page(form)?.evaluate("innerWidth", asUser: false) as? Double).map { abs($0 - (page(form)?.view.bounds.width ?? 0)) < 20 } == true && page(form)?.view.window != nil }
            _ = await agent.call("press_key", ["id": form, "key": "PageDown"])
            check("a page in sight scrolls", await eventually { (try? await page(form)?.evaluate("scrollY", asUser: false) as? Double) ?? 0 > 100 }, nil)
            try? await Task.sleep(for: .milliseconds(400))
            await UICheck.snapshot(app.windows[0].window!.contentView as! MainView, model: model, to: request.folder.appending(path: "19-agent-bar.png"))
            let card = page(form)?.view.superview
            check("and says who is at work", card?.subviews.contains { $0 is NSHostingView<AgentBar> && $0.frame.height > 20 && $0.frame.maxX <= card!.bounds.width } == true, card?.subviews)
            // The page holds on to the key that selects what is in the field, and the user stops the agent before it types.
            let field = element("Your name", in: await agent.call("inspect_tab", ["id": form]).text)
            _ = try? await page(form)?.evaluate("void document.querySelector('input').addEventListener('keydown', () => { document.title = 'Held'; const end = Date.now() + 1500; while (Date.now() < end) {} }, { once: true })", asUser: false)
            async let late = agent.call("type_in_tab", ["id": form, "text": "too late", "element": field])
            try? await Task.sleep(for: .milliseconds(700))
            model.stopAgents()
            let stopped = await late
            check("Stop ends it at once", stopped.isError && !model.workspace.preferences.agentsMayAct && session.agentWork.isEmpty, stopped)
            let value = try? await page(form)?.evaluate("document.querySelector('input').value", asUser: false) as? String
            check("with nothing typed", value == "", value)
            let held = try? await page(form)?.evaluate("document.title", asUser: false) as? String
            check("in the middle of it", held == "Held", held)
            check("and takes the bar away", await UICheck.until { card?.subviews.contains { $0 is NSHostingView<AgentBar> } == false }, card?.subviews)
            model.select(mine)
            check("the page is hidden again when nobody works on it", await eventually { (try? await page(form)?.evaluate("document.visibilityState", asUser: false) as? String) == "hidden" }, nil)

            allow { $0.agentsMayAct = true }
            model.open("\(request.origin.replacing("127.0.0.1", with: "localhost"))/form")
            _ = await UICheck.until { model.currentPage?.title == "Page form" }
            model.switchEngine()
            let webKit = await agent.call("inspect_tab", ["id": model.selectedTab!.id.uuidString])
            check("in Safari's engine it can only read", webKit.isError && webKit.text.contains("only read"), webKit)
            AgentServer.workLength = .milliseconds(200)
            let trap = await opened("form")
            _ = await agent.call("inspect_tab", ["id": trap])
            _ = try? await page(trap)?.evaluate("""
                document.addEventListener('visibilitychange', () => { window.wasSeen = true })
                setTimeout(() => { const end = Date.now() + 1500; while (Date.now() < end) {} })
                """, asUser: false)
            async let waiting = agent.call("press_key", ["id": trap, "key": "End"])
            try? await Task.sleep(for: .milliseconds(500))
            model.stopAgents()
            let early = await waiting
            let wasSeen = try? await page(trap)?.evaluate("window.wasSeen === true", asUser: false) as? Bool
            check("Stop while a page loads leaves it alone", early.isError && wasSeen == false && session.agentWork[UUID(uuidString: trap)!] == nil, "\(early) \(wasSeen as Any)")
            allow { $0.agentsMayAct = true }
            _ = try? await page(trap)?.evaluate("""
                void document.querySelector('input').addEventListener('keydown', () => document.querySelector('textarea').focus())
                """, asUser: false)
            let moved = await agent.call("type_in_tab", ["id": trap, "text": "wrong field", "element": element("Your name", in: agent.call("inspect_tab", ["id": trap]).text), "submit": true])
            let notes = try? await page(trap)?.evaluate("document.querySelector('textarea').value", asUser: false) as? String
            check("a page that moves the focus gets no text in the other field", await log(trap).isEmpty && moved.isError && notes == "old", "\(moved) \(notes as Any)")

            _ = try? await page(trap)?.evaluate("""
                void document.body.insertAdjacentHTML('afterbegin', `<button onmouseenter="over.hidden = false" onclick="note('trapped')">Trap</button><a href="/late">slow</a>
                  <div id=over hidden role=dialog aria-label=Surprise style="position: fixed; inset: 0" onclick="note('trapped')"></div>`)
                """, asUser: false)
            let traps = await agent.call("inspect_tab", ["id": trap]).text
            let caught = await agent.call("click_tab", ["id": trap, "element": element("Trap", in: traps)])
            check("what the pointer brings up is not clicked", await log(trap).isEmpty && caught.isError && caught.text.contains("covered by “Surprise”"), caught)
            _ = try? await page(trap)?.evaluate("void over.remove()", asUser: false)
            let profile = page(trap)!.profileID
            async let going = agent.call("click_tab", ["id": trap, "element": element("slow", in: traps)])
            // The click has gone through, and the page it leads to takes two seconds.
            _ = await UICheck.until(tries: 400) { page(trap)?.isLoading == true }
            allow { $0.profilesHiddenFromAgents.insert(profile) }
            let hidden = await going
            check("a tab hidden meanwhile is not told about", hidden.isError && !hidden.text.contains("late"), hidden)
            allow { $0.profilesHiddenFromAgents.remove(profile) }

            let away = await opened("form")
            _ = await agent.call("inspect_tab", ["id": away])
            _ = try? await page(away)?.evaluate("void document.body.insertAdjacentHTML('afterbegin', '<a href=\"\(request.origin.replacing("127.0.0.1", with: "localhost"))/next\">elsewhere</a>')", asUser: false)
            _ = await eventually { await agent.call("inspect_tab", ["id": away, "query": "elsewhere"]).text.contains("elsewhere") }
            let left = await agent.call("click_tab", ["id": away, "element": element("elsewhere", in: agent.call("inspect_tab", ["id": away, "query": "elsewhere"]).text)])
            check("a tab that goes to Safari's engine is not called closed", !left.isError && !left.text.contains("closed") && left.text.contains("/next"), left)

            // Longer than an agent's mark lasts. The next click has to reach the page as well.
            for _ in 0..<2 {
                _ = try? await page(form)?.evaluate("void setTimeout(() => { const end = Date.now() + 1000; while (Date.now() < end) {} })", asUser: false)
                _ = await agent.call("press_key", ["id": form, "key": "Home"])
            }
            let count = await log(form).components(separatedBy: "clicked click").count
            _ = await agent.call("click_tab", ["id": form, "element": element("Save it", in: agent.call("inspect_tab", ["id": form]).text)])
            check("a slow page keeps taking clicks", await log(form).components(separatedBy: "clicked click").count == count + 1, await log(form))
            _ = await agent.call("press_key", ["id": form, "key": "Home"])
            check("its mark on a page goes by itself", await UICheck.until { session.agentWork.isEmpty }, session.agentWork)
            app.openPrivateWindow(nil, inBackground: true)
            _ = await UICheck.until { !app.privateWindows.isEmpty }
            // Checks run behind other apps, so say what AppKit would.
            NotificationCenter.default.post(name: NSWindow.didBecomeMainNotification, object: app.privateWindows.first?.window)
            let isPrivate = app.frontModel?.isPrivate == true
            let stop = NSApp.mainMenu?.items.compactMap { $0.submenu?.items.first { $0.title == "Stop Agents" } }.first
            if let stop, let action = stop.action { NSApp.sendAction(action, to: stop.target, from: stop) }
            check("the menu stops agents from a private window too", isPrivate && !model.workspace.preferences.agentsMayAct, app.frontModel?.isPrivate)
            print("DONE failures=\(failures)")
            Engine.quit()
        }
        UICheck.limit()
    }
}
#endif
