import AppKit
import Observation
import VoussoirCore
import WebKit

struct AgentWork: Equatable {
    let agent: String
    /// The latest, as in: clicked “Save”.
    let step: String
}

/// What windows share: the tabs, the live pages behind them, and what is saved. Each private window has one of its own.
@Observable
final class Session {
    private(set) var pages: [Tab.ID: Page] = [:]
    /// Shift-clicked links' pages, each over the page of the tab it is from.
    private(set) var glances: [Tab.ID: Page] = [:]
    /// The open windows, in the order they were used. The last normal one stays when it is closed, out of sight.
    private(set) var windows: [BrowserModel] = []

    /// Small pictures of the tabs used last, for the switcher. Only in memory.
    private(set) var pictures: [Tab.ID: CGImage] = [:]
    /// Pinned tabs and favorites that the user has closed, and tabs an agent has opened, until the user goes to them. Forgotten when
    /// the app quits.
    @ObservationIgnored var putAway: Set<Tab.ID> = []

    let favicons: FaviconStore
    let extensions: Extensions
    let downloads: Downloads
    /// Nil where the app can't update itself, and in a private window.
    var updater: Updater?
    /// Tabs an agent has opened or read, and its name, until the user goes to them.
    var agentMarks: [Tab.ID: String] = [:]
    /// What agents are doing on pages right now.
    var agentWork: [Tab.ID: AgentWork] = [:]
    /// Nothing is saved, and pages keep their data in memory until the last private window closes.
    let isPrivate: Bool
    /// Opens a private window with a link.
    @ObservationIgnored var openPrivately: (String) -> Void = { _ in }
    /// Opens another window with a link, in a space of its profile.
    @ObservationIgnored var openWindow: (String, Profile.ID) -> Void = { _, _ in }
    @ObservationIgnored private let paths: AppPaths
    /// Nil in a private window.
    @ObservationIgnored private let file: WorkspaceFile?
    @ObservationIgnored let webKitStore: (Profile.ID) -> WKWebsiteDataStore
    @ObservationIgnored private var pendingSave: Task<Void, Never>?
    @ObservationIgnored private var archiver: Timer?
    /// The sites that WebKit has been to since the app started, by profile.
    @ObservationIgnored private var firstVisits: [String: Task<Void, Never>] = [:]

    init(paths: AppPaths, blocksAds: Bool) {
        self.paths = paths
        isPrivate = false
        file = WorkspaceFile(url: paths.workspace)
        let stores = WebKitStores(paths: paths)
        webKitStore = { WKWebsiteDataStore(forIdentifier: stores.id(for: $0)) }
        extensions = Extensions(paths: paths, blocksAds: blocksAds)
        favicons = FaviconStore(folder: paths.root.appending(path: "Favicons", directoryHint: .isDirectory))
        downloads = Downloads(file: paths.downloads)
        archiver = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.current.archiveIdleTabs() }
        }
    }

    /// For a private window opened from `main`, with `store` for its WebKit pages.
    init(privateFrom main: Session, store: WKWebsiteDataStore) {
        paths = main.paths
        isPrivate = true
        openPrivately = main.openPrivately
        file = nil
        webKitStore = { _ in store }
        extensions = main.extensions
        favicons = FaviconStore(folder: nil)
        downloads = Downloads(file: nil)
    }

    // MARK: Windows

    /// The window used last.
    var current: BrowserModel { windows.last! }

    func add(_ window: BrowserModel) {
        windows.append(window)
        reconcile()
        scheduleSave()
    }

    /// The user is in this window now, so the pages it shows are drawn here.
    func use(_ window: BrowserModel) {
        guard window !== windows.last, let index = windows.firstIndex(where: { $0 === window }) else { return }
        windows.append(windows.remove(at: index))
        reconcile()
        scheduleSave()
    }

    /// The window is gone. Its pages stay loaded, as its tabs are everyone's.
    func remove(_ window: BrowserModel) {
        windows.removeAll { $0 === window }
        for page in Array(pages.values) + glances.values where page.delegate === window { page.delegate = current }
        current.noteUse(of: window.visibleTabs, selected: window.workspace.activeSpace.selectedTabID)
        reconcile()
        scheduleSave()
    }

    /// The window that draws a tab's page: of those that show the tab, the one used last.
    func holder(of id: Tab.ID) -> BrowserModel? { windows.last { $0.visibleTabs.contains { $0.id == id } } }

    /// The tabs on screen in any window.
    var visibleTabIDs: Set<Tab.ID> { Set(windows.flatMap(\.visibleTabs).map(\.id)) }

    // MARK: Pages

    /// A window changed the tabs. The others show the same ones, each its own space and tab.
    func changed(by window: BrowserModel) {
        for other in windows where other !== window { other.follow(window.workspace) }
        reconcile()
        scheduleSave()
    }

    func reconcile() {
        guard let workspace = windows.last?.workspace else { return }
        // A page whose tab is gone, changed profile, or belongs to a profile no space shows. A tab can have only a glance.
        for (id, page) in Array(pages) + Array(glances) where workspace.profileID(of: id) != page.profileID || workspace.space(using: page.profileID) == nil {
            unload(id)
        }
        // The window used last goes last, so it ends up with a page that several show.
        for window in windows {
            for tab in window.visibleTabs {
                putAway.remove(tab.id)
                glances[tab.id]?.delegate = window
                if let page = pages[tab.id] { page.delegate = window }
                else { pages[tab.id] = makePage(url: tab.url, profileID: workspace.profileID(of: tab.id)!, for: window) }
            }
        }
    }

    /// The address picks the engine. A popup without one gets its opener's, or the two could not talk.
    func makePage(url: String?, profileID: Profile.ID, openedBy opener: Page? = nil, isBehind: Bool = false, for window: BrowserModel) -> Page {
        if url.map(window.workspace.usesWebKit) ?? (opener is WebKitPage) {
            return WebKitPage(url: url, profileID: profileID, store: webKitStore(profileID), delegate: window) { [weak self] in await self?.prepare(for: $0, profileID: profileID) }
        }
        return ChromiumPage(url: url, profile: profileID == Profile.defaultID ? nil : paths.profile(profileID), isPrivate: isPrivate, isBehind: isBehind, delegate: window)
    }

    /// A WebKit page is about to go to an address. The first time, it goes there with the profile's login.
    private func prepare(for url: String, profileID: Profile.ID) async {
        guard let host = Links.host(url), canCopyLogin(for: url) else { return }
        let key = "\(profileID) \(host)"
        // Two pages of a site can open at once.
        if firstVisits[key] == nil {
            firstVisits[key] = Task { if await !hasWebKitLogin(for: url, profileID: profileID) { _ = await copyLogin(for: url, profileID: profileID, replaces: false) } }
        }
        await firstVisits[key]?.value
    }

    /// Not for a site that only signs the user in to another one.
    func canCopyLogin(for url: String) -> Bool { !isPrivate && current.workspace.usesWebKit(url) }

    /// Whether WebKit has cookies of an address's site, which can be a login.
    func hasWebKitLogin(for url: String, profileID: Profile.ID) async -> Bool {
        await webKitStore(profileID).httpCookieStore.allCookies().contains { SiteCookies.belong($0.domain, to: url) }
    }

    /// Copies the login at an address from the profile's Chromium to its WebKit, in memory. False when there is none, or when
    /// WebKit has one and the user has not agreed to replace it.
    func copyLogin(for url: String, profileID: Profile.ID, replaces: Bool) async -> Bool {
        guard canCopyLogin(for: url) else { return false }
        let open = pages.values.lazy.compactMap { $0 as? ChromiumPage }.first { $0.profileID == profileID && !$0.hasCrashed }
        let page = open ?? ChromiumPage(url: "about:blank", profile: profileID == Profile.defaultID ? nil : paths.profile(profileID), isBehind: true)
        defer { if open == nil { page.close() } }
        let new = SiteCookies.read(await page.allCookies() ?? [:], for: url), store = webKitStore(profileID).httpCookieStore
        guard !new.isEmpty else { return false }
        // The user can have signed in there meanwhile. Parts of two logins don't go together.
        let old = await store.allCookies().filter { SiteCookies.belong($0.domain, to: url) }
        guard old.isEmpty || replaces else { return false }
        for cookie in old { await store.deleteCookie(cookie) }
        for cookie in new { await store.setCookie(cookie) }
        return true
    }

    func keep(_ page: Page, for id: Tab.ID) { pages[id] = page }

    /// The tab's page, made without showing it if there is none yet.
    func load(_ id: Tab.ID) -> Page? {
        if let page = pages[id] { return page }
        guard let tab = current.workspace.tab(id), let profile = current.workspace.profileID(of: id) else { return nil }
        let page = makePage(url: tab.url, profileID: profile, isBehind: true, for: current)
        pages[id] = page
        return page
    }

    func id(of page: Page) -> Tab.ID? { pages.first { $0.value === page }?.key }

    /// Keeps what a page looks like, if it can be seen.
    func takePicture(of id: Tab.ID) {
        // A page that is only starting to load is blank.
        guard let page = pages[id], !page.isLoading || pictures[id] != nil, !page.hasCrashed else { return }
        Task {
            guard pages[id] === page, let picture = await page.picture().flatMap(Self.small), pages[id] === page else { return }
            pictures[id] = picture
            let recent = Set(current.workspace.recentRows(limit: 8, without: putAway).flatMap(\.tabs).map(\.id))
            if pictures.keys.contains(where: { !recent.contains($0) }) { pictures = pictures.filter { recent.contains($0.key) } }
        }
    }

    /// The top left of a picture, as large as a card shows it.
    private static func small(_ picture: CGImage) -> CGImage? {
        guard picture.width > 0, picture.height > 0 else { return nil }
        let width = CGFloat(picture.width), height = CGFloat(picture.height), scale = max(320 / width, 214 / height)
        let context = CGContext(data: nil, width: 320, height: 214, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        context?.interpolationQuality = .high
        context?.draw(picture, in: CGRect(x: 0, y: 214 - height * scale, width: width * scale, height: height * scale))
        return context?.makeImage()
    }

    /// The tab whose page has this one over it.
    func opener(of glance: Page) -> Tab.ID? { glances.first { $0.value === glance }?.key }

    /// Lays a page over a tab's, in place of the one there. Nil takes that away.
    func setGlance(_ page: Page?, over id: Tab.ID) {
        guard let old = takeGlance(over: id) else { return glances[id] = page }
        glances[id] = page
        old.delegate = nil
        old.close()
    }

    func takeGlance(over id: Tab.ID) -> Page? { glances.removeValue(forKey: id) }

    /// `keepsGlance`: the tab only gets another page, and the user may be typing in the glance over it.
    func unload(_ id: Tab.ID, keepsGlance: Bool = false) {
        if !keepsGlance { setGlance(nil, over: id) }
        pictures[id] = nil
        guard let page = pages.removeValue(forKey: id) else { return }
        page.delegate = nil
        page.close()
    }

    /// Closes every page and stops their downloads, as a private window does when it closes.
    func end() {
        ChromiumPage.stopDownloads(in: downloads)
        DownloadFollower.stopDownloads(in: downloads)
        for id in Set(pages.keys).union(glances.keys) { unload(id) }
        // They and the session hold each other.
        windows = []
    }

    // MARK: Saving

    func scheduleSave() {
        guard file != nil, pendingSave == nil else { return }
        pendingSave = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            self?.save()
        }
    }

    func save() {
        pendingSave?.cancel()
        pendingSave = nil
        do { try file?.save(current.workspace, windows: windows.map(\.savedView)) } catch { NSLog("Voussoir: could not save the workspace: %@", "\(error)") }
    }
}
