#if DEBUG
import AppKit
import VoussoirCore

/// An agent at work: it starts this app's own command and talks to it as Mothership would. scripts/check-app.sh runs it with
/// VOUSSOIR_CHECK=agents.
enum AgentCheck {
    /// The command, and what it says.
    private final class Agent {
        private let process = Process()
        private let input = Pipe(), output = Pipe()
        private var next = 0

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
            let result = await send("tools/call", ["name": tool, "arguments": arguments])
            return ((result["content"] as? [[String: Any]])?.first?["text"] as? String ?? "", result["isError"] as? Bool ?? true)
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
            check("an agent finds the tools", tools?.count == 5, tools)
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
}
#endif
