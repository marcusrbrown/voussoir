#if DEBUG
import AppKit
import VoussoirCore
import WebKit

/// Signs in to sites in Chromium, and looks at what WebKit gets of it.
enum WebKitLoginCheck {
    static func run(_ request: CheckRequest, app: AppDelegate) {
        Task {
            var failures = 0
            func check(_ name: String, _ passed: Bool, _ detail: Any?) {
                if !passed { failures += 1 }
                print("\(passed ? "PASS" : "FAIL") \(name)\(passed ? "" : ": \(detail ?? "nil")")")
            }
            let model = app.windows[0].model, origin = request.origin
            // Another site to the browser, and the same server.
            let other = origin.replacing("127.0.0.1", with: "localhost")
            let (work, home) = (model.workspace.spaces[0], model.workspace.spaces[1])
            /// Opens a page and returns its title, which for /cookies has the cookies that the site got.
            @MainActor func open(_ url: String, in space: Space) async -> String {
                model.open(url, in: space.id)
                let name = url.split(separator: "/").last!.split(separator: "?")[0]
                _ = await UICheck.until(seconds: 15) { model.currentPage?.title.hasPrefix("Page \(name)") == true && model.currentPage?.isLoading == false }
                return "\(model.currentPage is WebKitPage ? "WebKit" : "Chromium"): \(model.currentPage?.title ?? "none")"
            }
            @MainActor func domains(_ profile: Profile.ID) async -> Set<String> { Set(await model.session.webKitStore(profile).httpCookieStore.allCookies().map(\.domain)) }

            // Two sites in one profile, and one in another profile, none of whose pages stays.
            for url in ["\(origin)/sign-in?as=home", "\(other)/sign-in?as=home"] {
                _ = await open(url, in: home)
                model.closeSelected()
            }
            check("no page of that profile is left", !model.pages.values.contains { $0.profileID == home.profileID }, model.pages.values.map(\.profileID))
            _ = await open("\(origin)/sign-in?as=work", in: work)
            _ = await open("\(other)/sign-in", in: work)
            check("the site knows the user in Chromium", await open("\(other)/cookies", in: work) == "Chromium: Page cookies login=kept; session=kept", model.currentPage?.title)
            check("and WebKit has nothing", await domains(work.profileID).isEmpty, await domains(work.profileID))

            model.switchEngine()
            _ = await UICheck.until(seconds: 15) { model.currentPage is WebKitPage && model.currentPage?.title.hasPrefix("Page cookies") == true }
            check("a site that moves to WebKit knows the user there", model.currentPage?.title == "Page cookies login=kept; session=kept", model.currentPage?.title)
            let seen = try? await model.currentPage?.evaluate("document.cookie", asUser: true) as? String
            check("its scripts still can't read the login", seen == "", seen)
            check("nothing of other sites goes along", await domains(work.profileID) == ["localhost"], await domains(work.profileID))

            _ = await open("\(other)/sign-in?as=mine", in: work)
            check("a login in WebKit stays", await open("\(other)/cookies", in: work) == "WebKit: Page cookies login=mine; session=kept", model.currentPage?.title)
            var asked: [String] = []
            await model.copyLogin { asked.append($0); return false }
            check("the command asks before it replaces one", await open("\(other)/cookies", in: work) == "WebKit: Page cookies login=mine; session=kept" && asked == ["localhost"], "\(asked) \(model.currentPage?.title ?? "")")
            await model.copyLogin { _ in true }
            check("and does when the user agrees", await UICheck.until { model.currentPage?.title == "Page cookies login=kept; session=kept" }, model.currentPage?.title)

            // Where the page goes to sign the user in.
            let player = model.currentPage
            _ = try? await player?.evaluate("void (location.href = '\(origin)/cookies')")
            _ = await UICheck.until { player?.title == "Page cookies none" }
            check("the command is not for a site that Chromium draws", player is WebKitPage && !model.session.canCopyLogin(for: player!.url), player?.url)
            let none = await model.session.copyLogin(for: "\(origin)/cookies", profileID: work.profileID, replaces: true)
            check("which gets nothing", await domains(work.profileID) == ["localhost"] && none == .nothing, none)

            // A login that is in WebKit before the first visit.
            let early = HTTPCookie(properties: [.name: "login", .value: "early", .domain: "localhost", .path: "/"])!
            await model.session.webKitStore(home.profileID).httpCookieStore.setCookie(early)
            check("a login that was there first stays", await open("\(other)/cookies", in: home) == "WebKit: Page cookies login=early", model.currentPage?.title)
            check("and is never replaced without asking", await model.session.copyLogin(for: "\(other)/cookies", profileID: home.profileID, replaces: false) == .otherLogin, nil)

            // The choice of engine is for all profiles.
            _ = await open("\(origin)/start", in: work)
            model.switchEngine()
            _ = await UICheck.until { model.currentPage is WebKitPage && model.currentPage?.isLoading == false }
            // From one site to another in the same tab.
            _ = await open("\(other)/start", in: home)
            let pages = Engine.pageCount, tab = model.currentPage as? WebKitPage
            tab?.load("\(origin)/cookies")
            _ = await UICheck.until(seconds: 15) { tab?.title.hasPrefix("Page cookies") == true }
            check("a profile without a page gets its own login, also when its tab goes on to the site", tab?.title == "Page cookies login=home; session=kept", tab?.title)
            check("and no page stays for it", await UICheck.until { Engine.pageCount == pages }, "\(pages) before, \(Engine.pageCount) now")

            app.openPrivateWindow("\(other)/cookies", inBackground: true)
            @MainActor func hidden() -> Page? { app.privateWindows.first?.model.currentPage }
            _ = await UICheck.until(seconds: 20) { hidden()?.title.hasPrefix("Page cookies") == true }
            check("a private window gets none", hidden() is WebKitPage && hidden()?.title == "Page cookies none", hidden()?.title)
            print("DONE failures=\(failures)")
            NSApp.terminate(nil)
        }
        UICheck.limit()
    }
}
#endif
