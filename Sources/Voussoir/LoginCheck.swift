#if DEBUG
import AppKit
import CraEngine
import VoussoirCore

/// Proves that logins survive a move between profiles and keys, in two launches: one signs in to a page under the mock
/// Keychain, the next imports that data folder as if it were Arc's. A signed build uses the real Keychain for the second.
enum LoginCheck {
    static func importSource(_ request: CheckRequest, into logins: LoginStorage) throws {
        let source = AppPaths(root: request.source).engine
        try logins.stageImport(from: source, profiles: ["Profile 1": "Default"], key: .mock)
        try logins.prepare(mayUseKeychain: false)
    }

    static func start(_ request: CheckRequest, paths: AppPaths, logins: LoginStorage) {
        let timeout = Task {
            try await Task.sleep(for: .seconds(30))
            print("FAIL stuck")
            exit(1)
        }
        Task {
            var failures = 0
            func check(_ name: String, _ passed: Bool, _ detail: Any?) {
                if !passed { failures += 1 }
                print("\(passed ? "PASS" : "FAIL") \(name)\(passed ? "" : ": \(detail ?? "nil")")")
            }
            do {
                if request.kind == .loginSource {
                    let page = ChromiumPage(url: "\(request.origin)/sign-in", profile: nil)
                    await loaded(page)
                    let stored = try await page.evaluate("""
                        localStorage.token = 'local'; new Promise(done => { const open = indexedDB.open('db'); \
                        open.onupgradeneeded = () => open.result.createObjectStore('s'); open.onsuccess = () => { \
                        const t = open.result.transaction('s', 'readwrite'); t.objectStore('s').put('indexed', 'token'); \
                        t.oncomplete = () => done('stored') } })
                        """) as? String
                    check("the source signs in", stored == "stored", stored)
                } else {
                    print("INFO keychain \(logins.usesKeychain ? "real" : "mock")")
                    check("a signed build uses the Keychain", logins.usesKeychain == Engine.isSignedByTeam, nil)
                    let page = ChromiumPage(url: "\(request.origin)/cookies", profile: paths.profile("Profile 1"))
                    await loaded(page)
                    check("a site gets its login cookie", page.title.contains("login=kept"), page.title)
                    check("and the one meant to last until quitting", page.title.contains("session=kept"), page.title)
                    let stored = try await page.evaluate("""
                        new Promise(done => { const open = indexedDB.open('db'); open.onsuccess = () => { \
                        const get = open.result.transaction('s').objectStore('s').get('token'); \
                        get.onsuccess = () => done(localStorage.token + ' ' + get.result) }; open.onerror = () => done('none') })
                        """) as? String
                    check("what the site stored is there", stored == "local indexed", stored)
                    let other = ChromiumPage(url: "\(request.origin)/cookies", profile: nil)
                    await loaded(other)
                    check("the other profile got nothing", !other.title.contains("kept"), other.title)
                }
            } catch { check("no error", false, error) }
            timeout.cancel()
            print("DONE failures=\(failures)")
            fflush(stdout)
            Engine.quit()
        }
    }

    private static func loaded(_ page: Page) async {
        while page.title.isEmpty || page.isLoading { try? await Task.sleep(for: .milliseconds(20)) }
    }
}
#endif
