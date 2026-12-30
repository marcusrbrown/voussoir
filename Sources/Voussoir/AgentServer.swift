import AppKit
import Dispatch
import VoussoirCore

/// Answers `Voussoir --mcp` over a socket in the data folder, which only this user can open. It is there while Settings
/// lets agents in.
final class AgentServer {
    private let session: Session
    private let file: URL
    private var listener: DispatchSourceRead?
    /// Pages that only an agent has asked for, each with the wait to unload it.
    private var visits: [Tab.ID: Task<Void, Never>] = [:]
    /// How long such a page stays after it was last read, and how long a page may take to answer. The check has less time.
    static var visitLength = Duration.seconds(300), patience = Duration.seconds(20)
    /// Tabs an agent clicks or types in, each with the wait to leave it alone again, and how long that is.
    private var work: [Tab.ID: Task<Void, Never>] = [:]
    static var workLength = Duration.seconds(10)
    /// Tabs with a request under way. Another one waits, or two agents would type into one field.
    private var busy: Set<Tab.ID> = []

    init(session: Session, file: URL) {
        self.session = session
        self.file = file
        track { [weak self] in
            guard let self else { return }
            let preferences = self.session.current.workspace.preferences
            if preferences.allowsAgents { start() } else { stop() }
            if !preferences.allowsAgents || !preferences.agentsMayAct { work.keys.forEach(leave) }
        }
        track { [weak self] in
            // One the user has looked at is theirs.
            for id in self?.session.visibleTabIDs ?? [] { self?.visits.removeValue(forKey: id)?.cancel() }
        }
    }

    private func start() {
        guard listener == nil else { return }
        do {
            listener = AgentSocket.serve(try AgentSocket.listen(at: file)) { [weak self] call in
                await self?.answer(call) ?? AgentReply(AgentProblem("Voussoir is quitting."))
            }
        } catch { NSLog("Voussoir: agents can't connect: \(error.localizedDescription)") }
    }

    func stop() {
        guard let listener else { return }
        listener.cancel()
        self.listener = nil
        try? FileManager.default.removeItem(at: file)
    }

    // MARK: Answers

    private func answer(_ call: AgentCall) async -> AgentReply {
        do throws(AgentProblem) { return try await perform(try call.request.checked(), for: call.client) } catch { return AgentReply(error) }
    }

    private func perform(_ request: AgentRequest, for client: String) async throws(AgentProblem) -> AgentReply {
        let window = session.current, workspace = window.workspace
        // One that was connected already.
        try checkAllowed()
        switch request {
        case .list(let query, let space, let offset, let limit):
            return AgentReply(try workspace.agentList(query: query, space: space, offset: offset, limit: limit))
        case .open(let url, let name):
            let space = try workspace.agentSpace(named: name)
            let id = window.openBehind(url, in: space.id)
            session.agentMarks[id] = client
            return AgentReply("Opened in \(space.name). id: \(id.uuidString)")
        case .read(let id, let offset, let length):
            _ = try workspace.agentTab(id)
            session.agentMarks[id] = client
            return AgentReply(try await read(id, offset: offset, length: length))
        case .show(let id):
            let tab = try workspace.agentTab(id)
            // Not out of a private window, a little one or Settings, where the user may be typing.
            let key = NSApp.keyWindow
            window.select(id, takesKeys: key == nil || (key?.windowController as? MainWindowController)?.model === window)
            return AgentReply("Voussoir shows \(tab.displayName).")
        case .close(let id):
            let tab = try workspace.agentTab(id)
            window.close(id)
            return AgentReply(tab.home == nil ? "Closed. The user can get it back from the archive." : "Unloaded. It stays in the sidebar, as it is pinned there.")
        case .inspect(let id, let query, let offset):
            return try await use(id, for: client) { page, check in
                let (outline, document) = try await page.outline()
                // The user can have hidden the tab meanwhile.
                try check()
                return AgentReply("Title: \(page.title)\nAddress: \(page.url)\n\n\(outline.text(document: document, query: query, offset: offset))")
            }
        case .screenshot(let id):
            return try await use(id, for: client) { page, check in
                let (image, size) = try await page.screenshot()
                try check()
                return AgentReply("\(Int(size.width)) x \(Int(size.height)). Title: \(page.title)\nAddress: \(page.url)", image: image)
            }
        case .click(let id, let target):
            return try await act(on: id, for: client) { page, check in "clicked \(try await page.click(target, check: check))" }
        case .type(let id, let text, let element, let appends, let submits):
            return try await act(on: id, for: client) { page, check in
                let name = try await page.type(text, into: element, appends: appends, submits: submits, check: check)
                return "filled in \(name)\(submits ? " and pressed Enter" : "")"
            }
        case .press(let id, let key):
            return try await act(on: id, for: client) { page, check in
                try await page.press(key, check: check)
                return "pressed \(key.rawValue)"
            }
        }
    }

    private func checkAllowed() throws(AgentProblem) {
        guard session.current.workspace.preferences.allowsAgents else { throw AgentProblem("The user has turned agents off in Voussoir's settings.") }
    }

    private func checkMayAct() throws(AgentProblem) {
        try checkAllowed()
        guard session.current.workspace.preferences.agentsMayAct else {
            throw AgentProblem("The user does not let agents click and type now. It is off, or was stopped, under Agents in Voussoir's settings.")
        }
    }

    /// Does something with a tab's page once that has loaded. `work` gets a check to run before each step, which throws when
    /// it took too long.
    private func use<Result: Sendable>(_ id: Tab.ID, for client: String, _ work: @escaping (ChromiumPage, _ check: @escaping ChromiumPage.Check) async throws -> Result) async throws(AgentProblem) -> Result {
        _ = try session.current.workspace.agentTab(id)
        while busy.contains(id) { try? await Task.sleep(for: .milliseconds(50)) }
        busy.insert(id)
        defer { busy.remove(id) }
        let isVisit = session.pages[id] == nil || visits[id] != nil
        guard let page = session.load(id) else { throw AgentProblem("There is no tab with that id.") }
        guard let page = page as? ChromiumPage else { throw AgentProblem("Safari's engine draws this tab, where agents can only read.") }
        session.agentMarks[id] = client
        if isVisit { visit(id) }

        let started = ContinuousClock.now, deadline = started + Self.patience
        var answered = false
        while true {
            // It can fail while the page goes to another one.
            let state = try? await within(deadline) { try await page.evaluate("location.href === 'about:blank' ? 'loading' : document.readyState", asUser: false) as? String }
            if state != nil { answered = true }
            // Some pages never stop loading, and can be used long before.
            if state == "complete" || (state == "interactive" && ContinuousClock.now > started + .seconds(5)) { break }
            guard ContinuousClock.now < deadline else {
                throw AgentProblem(answered ? "The page did not load." : "The page does not answer. It can be busy, or have a question open for the user.")
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
        // Meanwhile the user can have turned agents off, closed the tab or moved it to a hidden profile.
        func check() throws(AgentProblem) {
            try checkAllowed()
            _ = try session.current.workspace.agentTab(id)
            guard session.pages[id] === page, ContinuousClock.now < deadline else { throw AgentProblem("The page is gone, or took too long.") }
        }
        try check()
        guard ["http", "https"].contains(URL(string: page.url)?.scheme) else { throw AgentProblem("Agents can only do this on web pages.") }
        return try await within(deadline) { try await work(page, { try check() }) }
    }

    /// Clicks or types on a tab's page and says where that led. `work` returns what it did, as in: clicked “Save”.
    private func act(on id: Tab.ID, for client: String, _ work: @escaping (ChromiumPage, _ check: @escaping ChromiumPage.Check) async throws -> String) async throws(AgentProblem) -> AgentReply {
        try checkMayAct()
        let before = session.current.workspace.allTabIDs
        defer { leaveLater(id) }
        let step = try await use(id, for: client) { [self] page, isThere in
            @MainActor func check() throws {
                try checkMayAct()
                try isThere()
            }
            // The page can have taken a while to load.
            try check()
            // What it fills in would go with the page.
            visits.removeValue(forKey: id)?.cancel()
            // First, so that Stop finds the page from here on.
            leaveLater(id)
            do {
                try await page.startWork()
                try check()
            } catch {
                leave(id)
                throw error
            }
            session.agentWork[id] = AgentWork(agent: client, step: "is working here")
            let step = try await work(page) { try check() }
            // Not after Stop, or when a dialog held it until long after the answer.
            if (try? check()) != nil { session.agentWork[id] = AgentWork(agent: client, step: step) }
            return step
        }
        // Where it led shows a moment later.
        try? await Task.sleep(for: .milliseconds(400))
        for _ in 0..<100 where session.pages[id]?.isLoading == true { try? await Task.sleep(for: .milliseconds(100)) }
        try checkAllowed()
        let workspace = session.current.workspace
        var said = step.prefix(1).uppercased() + step.dropFirst() + "."
        if workspace.tab(id) != nil {
            // Not if it is hidden by now.
            let tab = try workspace.agentTab(id)
            // A tab out of sight has no page when it has gone to a site that Safari's engine draws.
            let page = session.pages[id]
            said += " The page is \(page?.title ?? tab.displayName), at \(page?.url ?? tab.url)"
        } else { said += " The tab is closed now." }
        for new in workspace.allTabIDs.subtracting(before) {
            guard let tab = try? workspace.agentTab(new) else { continue }
            session.agentMarks[new] = client
            said += "\nA tab opened: \(tab.displayName), at \(tab.url). id: \(new.uuidString)"
        }
        return AgentReply(said)
    }

    /// Ends an agent's work on a page some time after its last step.
    private func leaveLater(_ id: Tab.ID) {
        work[id]?.cancel()
        work[id] = Task { [weak self] in
            try? await Task.sleep(for: Self.workLength)
            while !Task.isCancelled, self?.busy.contains(id) == true { try? await Task.sleep(for: .milliseconds(100)) }
            if !Task.isCancelled { self?.leave(id) }
        }
    }

    private func leave(_ id: Tab.ID) {
        work.removeValue(forKey: id)?.cancel()
        session.agentWork[id] = nil
        if let page = session.pages[id] as? ChromiumPage { Task { await page.endWork() } }
    }

    /// The result of `work`, unless the page does not answer in time: a dialog holds it, or a script that does not end.
    private func within<Result: Sendable>(_ deadline: ContinuousClock.Instant, _ work: @escaping () async throws -> Result) async throws(AgentProblem) -> Result {
        let result: Swift.Result<Result, AgentProblem> = await withCheckedContinuation { continuation in
            var isDone = false
            func finish(_ result: Swift.Result<Result, AgentProblem>) {
                guard !isDone else { return }
                isDone = true
                continuation.resume(returning: result)
            }
            Task {
                do { finish(.success(try await work())) }
                catch let problem as AgentProblem { finish(.failure(problem)) }
                catch { finish(.failure(AgentProblem("The page did not take it: \(error)"))) }
            }
            Task {
                try? await Task.sleep(until: deadline, clock: .continuous)
                finish(.failure(AgentProblem("The page does not answer. It can be busy, or have a question open for the user.")))
            }
        }
        return try result.get()
    }

    private struct Content: Decodable { let state, title, url, text: String }

    private func read(_ id: Tab.ID, offset: Int, length: Int) async throws(AgentProblem) -> String {
        let isVisit = session.pages[id] == nil || visits[id] != nil
        guard let page = session.load(id) else { throw AgentProblem("There is no tab with that id.") }
        if isVisit { visit(id) }
        let deadline = ContinuousClock.now + Self.patience
        var content: Content?, answered = false
        // A page can fill itself in after it has loaded, so an empty one gets three more seconds.
        var empty = 0
        while ContinuousClock.now < deadline, content?.state != "complete" || (content?.text.isEmpty == true && empty < 30) {
            if content?.state == "complete" { empty += 1 }
            guard session.pages[id] === page, !page.hasCrashed else { break }
            // Half an emoji, as a script that shortens text can leave, is no valid JSON.
            let found = try? await within(deadline) {
                try await page.evaluate("""
                    JSON.stringify({ state: location.href === 'about:blank' ? 'loading' : document.readyState, title: document.title.toWellFormed(), url: location.href, text: (document.body?.innerText ?? '').toWellFormed() })
                    """, asUser: false) as? String
            }
            answered = (found ?? nil) != nil
            content = (found ?? nil).flatMap { try? JSONDecoder().decode(Content.self, from: Data($0.utf8)) } ?? content
            try? await Task.sleep(for: .milliseconds(100))
        }
        // Meanwhile the user can have turned agents off, closed the tab or moved it to a hidden profile.
        try checkAllowed()
        _ = try session.current.workspace.agentTab(id)
        guard let content, content.url != "about:blank" else {
            throw AgentProblem(answered || page.isLoading ? "The page did not load." : "The page does not answer. It can be busy, or have a question open for the user.")
        }
        let total = content.text.count, part = String(content.text.dropFirst(offset).prefix(length)), end = min(offset, total) + part.count
        var head = "Title: \(content.title)\nAddress: \(content.url)\nCharacters \(min(offset, total))-\(end) of \(total)"
        if end < total { head += ". Read on with offset \(end)." }
        if content.state != "complete" { head += "\nThe page was still loading." }
        return "\(head)\n\n\(part)"
    }

    /// Unloads a page that was only loaded to be read, some time after the last time.
    private func visit(_ id: Tab.ID) {
        visits[id]?.cancel()
        visits[id] = Task { [weak self] in
            try? await Task.sleep(for: Self.visitLength)
            guard !Task.isCancelled, let self else { return }
            visits[id] = nil
            if !session.visibleTabIDs.contains(id) { session.unload(id) }
        }
    }
}

/// A Unix socket that carries one line each way.
enum AgentSocket {
    nonisolated struct Failure: LocalizedError { let errorDescription: String? }

    private nonisolated static func address(_ file: URL) throws -> sockaddr_un {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let path = file.path.utf8CString
        guard path.count <= MemoryLayout.size(ofValue: address.sun_path) else { throw Failure(errorDescription: "the path of \(file.path) is too long") }
        withUnsafeMutableBytes(of: &address.sun_path) { target in path.withUnsafeBytes { target.copyMemory(from: $0) } }
        return address
    }

    private nonisolated static func open(_ file: URL, _ use: (Int32, UnsafePointer<sockaddr>, socklen_t) -> Int32) throws -> Int32 {
        var address = try address(file)
        let socket = socket(AF_UNIX, SOCK_STREAM, 0)
        guard socket >= 0 else { throw Failure(errorDescription: String(cString: strerror(errno))) }
        _ = fcntl(socket, F_SETFD, FD_CLOEXEC)
        let result = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { use(socket, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard result == 0 else {
            let reason = String(cString: strerror(errno))
            close(socket)
            throw Failure(errorDescription: reason)
        }
        return socket
    }

    nonisolated static func listen(at file: URL) throws -> Int32 {
        // Left by a run that did not quit. Chromium lets only one copy have the data folder.
        unlink(file.path)
        return try open(file) { socket, address, size in
            // Nobody can connect before it listens, and by then it is private.
            guard bind(socket, address, size) == 0, chmod(file.path, 0o600) == 0 else { return -1 }
            return Darwin.listen(socket, 16)
        }
    }

    /// Answers one line per connection until the source is cancelled.
    nonisolated static func serve(_ socket: Int32, _ answer: @escaping @Sendable (AgentCall) async -> AgentReply) -> DispatchSourceRead {
        let source = DispatchSource.makeReadSource(fileDescriptor: socket, queue: .global())
        source.setEventHandler {
            let connection = accept(socket, nil, nil)
            guard connection >= 0 else { return }
            // Beside the others, so a slow one holds up nobody.
            DispatchQueue.global().async {
                // The request is there at once, or this is no caller of ours.
                var wait = timeval(tv_sec: 5, tv_usec: 0)
                setsockopt(connection, SOL_SOCKET, SO_RCVTIMEO, &wait, socklen_t(MemoryLayout<timeval>.size))
                guard let line = readLine(from: connection, limit: 1 << 20) else { return _ = close(connection) }
                guard let call = try? JSONDecoder().decode(AgentCall.self, from: line) else {
                    return write(AgentReply(AgentProblem("Voussoir was updated. Start the agent again.")), to: connection)
                }
                Task {
                    let reply = await answer(call)
                    DispatchQueue.global().async { write(reply, to: connection) }
                }
            }
        }
        source.setCancelHandler { close(socket) }
        source.resume()
        return source
    }

    /// Asks the app, and waits for its answer.
    nonisolated static func ask(_ call: AgentCall, at file: URL) -> AgentReply {
        guard let connection = try? open(file, { connect($0, $1, $2) }) else {
            return AgentReply(AgentProblem("Voussoir is not open, or the user has not let agents in under Settings."))
        }
        send((try? JSONEncoder().encode(call)) ?? Data(), to: connection)
        defer { close(connection) }
        guard let line = readLine(from: connection), let reply = try? JSONDecoder().decode(AgentReply.self, from: line) else {
            return AgentReply(AgentProblem("Voussoir quit before it could answer."))
        }
        return reply
    }

    nonisolated static func write(_ reply: AgentReply, to connection: Int32) {
        send((try? JSONEncoder().encode(reply)) ?? Data(), to: connection)
        close(connection)
    }

    private nonisolated static func send(_ data: Data, to connection: Int32) {
        // The other side can be gone, which must not end the app.
        var on: Int32 = 1
        setsockopt(connection, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        try? FileHandle(fileDescriptor: connection, closeOnDealloc: false).write(contentsOf: data + Data("\n".utf8))
    }

    nonisolated static func readLine(from connection: Int32, limit: Int = .max) -> Data? {
        var line = Data()
        var buffer = [UInt8](repeating: 0, count: 1 << 16)
        while true {
            let count = read(connection, &buffer, buffer.count)
            guard count > 0 else { return nil }
            line.append(contentsOf: buffer[..<count])
            if line.last == 10 { return line.dropLast() }
            if line.count > limit { return nil }
        }
    }
}
