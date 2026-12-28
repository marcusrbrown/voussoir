#if DEBUG
import AppKit
import CraEngine
import SwiftUI
import VoussoirCore

/// Downloads in two profiles, some of which outlive their tab. scripts/check-app.sh runs it with VOUSSOIR_CHECK=downloads.
enum DownloadCheck {
    static func run(_ request: CheckRequest, model: BrowserModel, paths: AppPaths) {
        Downloads.folder = request.folder.appending(path: "chromium-downloads", directoryHint: .isDirectory)
        try? FileManager.default.createDirectory(at: Downloads.folder, withIntermediateDirectories: true)
        Task {
            var failures = 0
            @MainActor func check(_ name: String, _ passed: Bool, _ detail: Any?) {
                if !passed { failures += 1 }
                print("\(passed ? "PASS" : "FAIL") \(name)\(passed ? "" : ": \(detail ?? "nil")")")
            }
            @MainActor func named(_ name: String) -> Download? { model.downloads.items.first { $0.file.lastPathComponent == name } }
            let (work, home) = (model.workspace.spaces[0].id, model.workspace.spaces[1].id)
            model.open("\(request.origin)/file", in: work)
            // All of it is there at once, but Chromium can take over ten seconds to finish a new profile's first on a slow machine.
            check("a download finishes", await UICheck.until(seconds: 30) { named("check.html")?.state == .done }, model.downloads.items)
            check("without asking where to put it", !NSApp.windows.contains { $0 is NSSavePanel }, NSApp.windows)
            model.open("\(request.origin)/file", in: home)
            check("one in another profile has its own row and file", await UICheck.until(seconds: 30) { named("check (1).html")?.state == .done } && model.downloads.items.count == 2, model.downloads.items)

            for _ in 1...2 { model.open("\(request.origin)/slow", in: home) }
            let running = await UICheck.until { named("slow.html")?.isRunning == true && named("slow (1).html")?.isRunning == true }
            check("two of one name run side by side", running, model.downloads.items)
            check("a restart now would find them stopped", DownloadList(contentsOf: paths.downloads).items.filter { $0.state == .failed }.count == 2, nil)
            while let tab = model.workspace.space(home)?.today.flatMap(\.tabs).first { model.close(tab.id) }
            check("their profile has no page left", !model.pages.values.contains { $0.profileID == "Profile 1" }, model.pages)
            check("and they still run", named("slow.html")?.isRunning == true, model.downloads.items)
            check("they outlive their tabs", await UICheck.until { named("slow.html")?.state == .done && named("slow (1).html")?.state == .done }, model.downloads.items)
            let sizes = Set(model.downloads.items.filter { $0.file.lastPathComponent.hasPrefix("slow") }.map { (try? Data(contentsOf: $0.file))?.count ?? 0 })
            check("complete", sizes.count == 1 && sizes.first! > 100, sizes)
            check("and are saved as they are listed", DownloadList(contentsOf: paths.downloads).items == model.downloads.items, nil)

            var again = named("check (1).html")!
            again.state = .failed
            model.downloads.update(again)
            model.retry(again)
            let replaced = await UICheck.until { named("check (2).html")?.state == .done } && named("check (1).html") == nil && model.downloads.items.count == 4
            check("one that failed can be got again, in its place", replaced, model.downloads.items)

            // A place to save in that the user takes a while to pick, in a tab that closes meanwhile.
            var pick: ((String?) -> Void)?
            CraEngineRuntime.setSaveAsDownloadDestinationHandler { _, _, _, done in pick = done }
            model.open("\(request.origin)/slow", in: home)
            _ = await UICheck.until { pick != nil }
            while let tab = model.workspace.space(home)?.today.flatMap(\.tabs).first { model.close(tab.id) }
            try? await Task.sleep(for: .seconds(1))
            pick?(Downloads.folder.appending(path: "picked.html").path)
            check("a tab can close while its download is given a place", await UICheck.until { named("picked.html")?.state == .done }, model.downloads.items)
            let claims = [Downloads.claim("Twice.txt"), Downloads.claim("twice.txt")].map(\.lastPathComponent)
            check("places that differ only in case are one", claims == ["Twice.txt", "twice (1).txt"], claims)
            @MainActor func item(_ id: String, _ state: Download.State) -> Download {
                Download(id: id, file: Downloads.folder.appending(path: "again.txt"), source: nil, profileID: "Default", state: state)
            }
            _ = Downloads.claim("again.txt")
            model.downloads.update(item("first", .running(fraction: nil)))
            model.downloads.update(item("first", .done))
            _ = Downloads.claim("again.txt")
            model.downloads.update(item("second", .running(fraction: nil)))
            model.downloads.remove("first")
            let third = Downloads.claim("again.txt").lastPathComponent
            check("removing one row leaves another's place alone", third == "again (1).txt", third)
            model.downloads.update(item("second", .done))
            model.downloads.remove("second")
            try? FileManager.default.createSymbolicLink(at: Downloads.folder.appending(path: "nowhere.txt"), withDestinationURL: URL(filePath: "/nowhere/at-all"))
            let link = Downloads.claim("nowhere.txt").lastPathComponent
            check("a link to nowhere is a taken place", link == "nowhere (1).txt", link)

            try? FileManager.default.removeItem(at: named("slow (1).html")!.file)
            for (name, state) in [("A report with a name too long for its row.pdf", Download.State.running(fraction: 0.4)), ("stopped.zip", .failed)] {
                let file = Downloads.folder.appending(path: name)
                model.downloads.update(Download(id: name, file: file, source: "\(request.origin)/\(name)", profileID: "Default", state: state))
            }
            let list = NSHostingView(rootView: DownloadsList(model: model).background(Color(nsColor: .windowBackgroundColor)))
            let window = NSWindow(contentRect: NSRect(origin: .zero, size: list.fittingSize), styleMask: .borderless, backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = list
            window.orderBack(nil)
            try? await Task.sleep(for: .milliseconds(400))
            UICheck.save(UICheck.drawing(of: list), to: request.folder.appending(path: "10-downloads.png"))
            window.close()
            model.downloads.remove("A report with a name too long for its row.pdf")
            model.downloads.removeEnded()
            check("clearing the list clears the file", DownloadList(contentsOf: paths.downloads).items.isEmpty, nil)
            print("DONE failures=\(failures)")
            Engine.quit()
        }
        UICheck.limit()
    }
}
#endif
