import Foundation
import VoussoirCore

/// `Voussoir --mcp`: the server an agent starts. It speaks the protocol on standard input and output and asks the running
/// app for the rest, so an agent's connection outlives the app's restarts. No window, no Chromium.
enum AgentCommand {
    static func run() -> Never {
        let paths = AppPaths(), output = AgentOutput()
        var server = MCPServer(version: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "0")
        // It ends with its input, whatever is still being read.
        while let line = readLine(strippingNewline: true) {
            guard !line.isEmpty else { continue }
            switch server.step(Data(line.utf8)) {
            case .none: break
            case .reply(let data): output.write(data)
            case .cancel(let id): output.cancel(id)
            case .call(let id, let call, let finish):
                output.expect(id)
                DispatchQueue.global().async { output.write(finish(AgentSocket.ask(call, at: paths.agentSocket)), for: id) }
            }
        }
        exit(0)
    }
}

/// One message at a time, and none for a request that was cancelled.
private nonisolated final class AgentOutput: @unchecked Sendable {
    private let lock = NSLock()
    private var expected: Set<String> = []

    func expect(_ id: String) { lock.withLock { _ = expected.insert(id) } }
    func cancel(_ id: String) { lock.withLock { _ = expected.remove(id) } }
    func write(_ data: Data) { lock.withLock { try? FileHandle.standardOutput.write(contentsOf: data) } }
    func write(_ data: Data, for id: String) {
        lock.withLock { if expected.remove(id) != nil { try? FileHandle.standardOutput.write(contentsOf: data) } }
    }
}
