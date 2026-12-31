#if DEBUG
import AppKit
import SwiftUI
import VoussoirCore

/// Updates, with a server in GitHub's place and a repository that only copies this build. scripts/check-app.sh starts a copy of
/// the app for it, which replaces itself, and then the one that is there afterwards.
enum UpdateCheck {
    private static func make(_ request: CheckRequest, comparison: String, signedAs name: String = "dev.mrbro.voussoir", paths: AppPaths) -> Updater {
        Updater(source: Updater.Source(
            api: "\(request.origin)/github/\(request.upstream.commit)/\(comparison)", repository: request.upstream.repository,
            requirement: "identifier \"\(name)\"", signer: "check"), paths: paths)!
    }

    static func run(_ request: CheckRequest, app: AppDelegate, paths: AppPaths) {
        Task {
            var failures = 0
            func check(_ name: String, _ passed: Bool, _ detail: Any?) {
                if !passed { failures += 1 }
                print("\(passed ? "PASS" : "FAIL") \(name)\(passed ? "" : ": \(detail ?? "nil")")")
            }
            let session = app.windows[0].model.session, folder = paths.root.appending(path: "Updates")
            @MainActor func look(_ comparison: String, signedAs name: String = "dev.mrbro.voussoir", byUser: Bool = false) async -> Updater {
                let updater = make(request, comparison: comparison, signedAs: name, paths: paths)
                session.updater = updater
                updater.check(byUser: byUser)
                _ = await UICheck.until(seconds: 60) { !updater.isBusy }
                return updater
            }

            check("this copy was built from another commit", !request.upstream.commit.isEmpty && Bundle.main.infoDictionary?["VoussoirCommit"] as? String != request.upstream.commit, nil)
            var updater = await look("ahead-behind", byUser: true)
            check("a copy from main that is newer than what has passed stays", updater.phase == .current && !updater.isReady, updater.phase)
            for status in ["behind-behind", "diverged", "unknown"] {
                updater = await look(status)
                check("so does a test build, \(status)", updater.phase == .testBuild && !updater.isReady, updater.phase)
            }
            check("nothing is built for them", !FileManager.default.fileExists(atPath: folder.path), nil)

            // A test build on top of main, and the user asks.
            updater = await look("behind-behind", signedAs: "someone.else", byUser: true)
            let isRefused = if case .failed(let problem) = updater.phase { problem.contains("signed") } else { false }
            check("a version signed by someone else is refused", isRefused && !updater.isReady, updater.phase)
            await picture(app, "23-update-failed", request)

            updater = await look("ahead")
            check("a newer version is built", updater.phase == .ready && updater.isReady, (updater.phase, try? String(contentsOf: folder.appending(path: "build.log"), encoding: .utf8)))
            check("and waits until the app quits", Bundle.main.infoDictionary?["VoussoirCommit"] as? String != request.upstream.commit, nil)
            await UICheck.snapshot(app.windows[0].window!.contentView as! MainView, model: app.windows[0].model, to: request.folder.appending(path: "24-update-ready.png"))
            await picture(app, "25-update-settings", request)
            let built = try? folder.appending(path: "ready/Voussoir.app").resourceValues(forKeys: [.creationDateKey]).creationDate
            updater.check(byUser: true)
            _ = await UICheck.until { !updater.isBusy }
            let now = try? folder.appending(path: "ready/Voussoir.app").resourceValues(forKeys: [.creationDateKey]).creationDate
            check("only once", updater.phase == .ready && now == built && built != nil, updater.phase)

            // After a quit that did not install it. First as a copy in another place.
            let errand = folder.appending(path: "ready/errand.json"), own = try! Data(contentsOf: errand)
            var other = try! JSONSerialization.jsonObject(with: own) as! [String: String]
            other["place"] = "/Applications/Other.app"
            try! JSONSerialization.data(withJSONObject: other).write(to: errand)
            let elsewhere = make(request, comparison: "ahead", paths: paths)
            elsewhere.start { false }
            try? await Task.sleep(for: .seconds(3))
            check("another copy leaves it alone", !elsewhere.isReady && FileManager.default.fileExists(atPath: folder.appending(path: "ready/Voussoir.app").path), elsewhere.phase)
            try! own.write(to: errand)
            let next = make(request, comparison: "ahead", paths: paths)
            session.updater = next
            next.start { false }
            check("it is still good after a crash", await UICheck.until(seconds: 20) { next.isReady && next.phase == .ready }, next.phase)
            print("DONE failures=\(failures)")
            NSApp.terminate(nil)
        }
        UICheck.limit()
    }

    static func runAgain(_ request: CheckRequest, app: AppDelegate, paths: AppPaths) {
        Task {
            var failures = 0
            func check(_ name: String, _ passed: Bool, _ detail: Any?) {
                if !passed { failures += 1 }
                print("\(passed ? "PASS" : "FAIL") \(name)\(passed ? "" : ": \(detail ?? "nil")")")
            }
            let old = paths.root.appending(path: "Updates/ready/Voussoir.app")
            check("the new version is in place", Bundle.main.infoDictionary?["VoussoirCommit"] as? String == request.upstream.commit, Bundle.main.infoDictionary?["VoussoirCommit"])
            check("and the old one beside", FileManager.default.fileExists(atPath: old.path), nil)
            let updater = make(request, comparison: "ahead", paths: paths)
            app.windows[0].model.session.updater = updater
            updater.start { false }
            check("until the new one has started", await UICheck.until(seconds: 20) { !FileManager.default.fileExists(atPath: old.path) } && !updater.isReady, nil)
            updater.check(byUser: true)
            _ = await UICheck.until { !updater.isBusy }
            check("which is the newest", updater.phase == .current, updater.phase)
            print("DONE failures=\(failures)")
            NSApp.terminate(nil)
        }
        UICheck.limit()
    }

    private static func picture(_ app: AppDelegate, _ name: String, _ request: CheckRequest) async {
        let settings = SettingsWindow.make(model: app.windows[0].model, app: app)
        settings.orderBack(nil)
        try? await Task.sleep(for: .milliseconds(500))
        if let view = settings.contentView { UICheck.save(UICheck.drawing(of: view), to: request.folder.appending(path: "\(name).png")) }
        settings.close()
    }
}
#endif
