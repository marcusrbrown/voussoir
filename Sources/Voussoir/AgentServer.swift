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
    static var visitLength = Duration.seconds(60), patience = Duration.seconds(20)

    init(session: Session, file: URL) {
        self.session = session
        self.file = file
        track { [weak self] in
            guard let self else { return }
            if self.session.current.workspace.preferences.allowsAgents { start() } else { stop() }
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
        do throws(AgentProblem) { return AgentReply(try await perform(try call.request.checked(), for: call.client)) } catch { return AgentReply(error) }
    }

    private func perform(_ request: AgentRequest, for client: String) async throws(AgentProblem) -> String {
        let window = session.current, workspace = window.workspace
        // One that was connected already.
        try checkAllowed()
        switch request {
        case .list(let query, let space, let offset, let limit):
            return try workspace.agentList(query: query, space: space, offset: offset, limit: limit)
        case .open(let url, let name):
            let space = try workspace.agentSpace(named: name)
            let id = window.openBehind(url, in: space.id)
            session.agentMarks[id] = client
            return "Opened in \(space.name). id: \(id.uuidString)"
        case .read(let id, let offset, let length):
            _ = try workspace.agentTab(id)
            session.agentMarks[id] = client
            return try await read(id, offset: offset, length: length)
        case .show(let id):
            let tab = try workspace.agentTab(id)
            // Not out of a private window, a little one or Settings, where the user may be typing.
            let key = NSApp.keyWindow
            window.select(id, takesKeys: key == nil || (key?.windowController as? MainWindowController)?.model === window)
            return "Voussoir shows \(tab.displayName)."
        case .close(let id):
            let tab = try workspace.agentTab(id)
            window.close(id)
            return tab.home == nil ? "Closed. The user can get it back from the archive." : "Unloaded. It stays in the sidebar, as it is pinned there."
        }
    }

    private func checkAllowed() throws(AgentProblem) {
        guard session.current.workspace.preferences.allowsAgents else { throw AgentProblem("The user has turned agents off in Voussoir's settings.") }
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
            let found = await answer(of: page, by: deadline)
            answered = found != nil
            content = found.flatMap { try? JSONDecoder().decode(Content.self, from: Data($0.utf8)) } ?? content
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

    /// The page's text as JSON. Nil when it does not say in time: a dialog holds it, or a script that does not end.
    private func answer(of page: Page, by deadline: ContinuousClock.Instant) async -> String? {
        await withCheckedContinuation { continuation in
            var isDone = false
            func finish(_ answer: String?) {
                guard !isDone else { return }
                isDone = true
                continuation.resume(returning: answer)
            }
            Task {
                // Half an emoji, as a script that shortens text can leave, is no valid JSON.
                finish(try? await page.evaluate("""
                    JSON.stringify({ state: location.href === 'about:blank' ? 'loading' : document.readyState, title: document.title.toWellFormed(), url: location.href, text: (document.body?.innerText ?? '').toWellFormed() })
                    """, asUser: false) as? String)
            }
            Task {
                try? await Task.sleep(until: deadline, clock: .continuous)
                finish(nil)
            }
        }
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
