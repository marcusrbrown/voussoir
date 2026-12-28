import CraEngine

/// What the Chromium pages of private windows share. The engine takes it down some time after the last of them has closed,
/// and until then gives new ones the same session, sign-ins and all.
final class PrivateSession {
    /// Chromium's name for the session that pages were last let into.
    private(set) var context: String?
    private var isEnding = false
    private var ended: ContinuousClock.Instant?
    private var beginning: Task<Bool, Never>?

    /// Returns once private pages get a session that is new. False if the engine does not let go of the last one.
    func begin() async -> Bool {
        let task = beginning ?? Task { await findNew() }
        beginning = task
        defer { beginning = nil }
        return await task.value
    }

    private func findNew() async -> Bool {
        for attempt in 0..<8 {
            for _ in 0..<100 where isEnding { try? await Task.sleep(for: .milliseconds(50)) }
            // Mostly gone within a tenth of a second. A page that opens too early keeps it alive, so wait longer each time.
            if let ended { try? await Task.sleep(until: ended + .milliseconds(100 << attempt), clock: .continuous) }
            let probe = ChromiumPage(url: "about:blank", profile: nil, isPrivate: true)
            let found = await Self.context(of: probe)
            probe.close()
            if let found, found != context {
                context = found
                return true
            }
            end()
        }
        return false
    }

    private static func context(of page: ChromiumPage) async -> String? {
        for _ in 0..<100 {
            // Until the engine has made the page there is no one to ask.
            if let id = try? await page.targetID(),
               let targets = try? await Engine.devTools("Target.getTargets", [:])["targetInfos"] as? [[String: Any]],
               let context = targets.first(where: { $0["targetId"] as? String == id })?["browserContextId"] as? String { return context }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return nil
    }

    /// Ends the session, for when no private window is left.
    func end() {
        guard !isEnding else { return }
        isEnding = true
        Task {
            // With a download running the engine asks first, in a window nobody sees.
            while ChromiumPage.isDownloadingPrivately { try? await Task.sleep(for: .milliseconds(50)) }
            CraEngineRuntime.endIncognitoSession()
            ended = .now
            isEnding = false
        }
    }
}
