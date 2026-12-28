import AppKit
import CraEngine
import Observation
import VoussoirCore
import WebKit

/// The open window's state: the saved workspace and the live pages behind its tabs.
@Observable
final class BrowserModel {
    enum CommandBarMode { case newTab, editAddress }

    private(set) var workspace: Workspace
    private(set) var pages: [Tab.ID: Page] = [:]
    // One bar at a time, as only one can have the keyboard.
    var commandBar: CommandBarMode? { didSet { if commandBar != nil { isFinding = false } } }
    var isSidebarVisible = true
    /// The hidden sidebar lies over the page while the pointer is on it.
    var isSidebarPeeking = false
    var isFinding = false { didSet { if isFinding { commandBar = nil } } }
    /// The row whose name is being edited.
    var renaming: UUID?

    let favicons: FaviconStore
    let extensions: Extensions
    let downloads: Downloads
    /// A private window's model saves nothing, and its pages keep their data in memory until the last such window closes.
    let isPrivate: Bool
    /// Opens a private window with a link.
    @ObservationIgnored var openPrivately: (String) -> Void = { _ in }
    @ObservationIgnored private let paths: AppPaths
    /// Nil in a private window.
    @ObservationIgnored private let file: WorkspaceFile?
    @ObservationIgnored private let webKitStore: (Profile.ID) -> WKWebsiteDataStore
    @ObservationIgnored private var pendingSave: Task<Void, Never>?
    @ObservationIgnored private var archiver: Timer?

    init(workspace: Workspace, paths: AppPaths) {
        self.workspace = workspace
        self.paths = paths
        isPrivate = false
        file = WorkspaceFile(url: paths.workspace)
        let stores = WebKitStores(paths: paths)
        webKitStore = { WKWebsiteDataStore(forIdentifier: stores.id(for: $0)) }
        extensions = Extensions(paths: paths, blocksAds: workspace.blocksAds)
        favicons = FaviconStore(folder: paths.root.appending(path: "Favicons", directoryHint: .isDirectory))
        downloads = Downloads(file: paths.downloads)
        reconcile()
        archiver = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.archiveIdleTabs() }
        }
    }

    /// For a private window opened from `main`, with `store` for its WebKit pages.
    init(privateFrom main: BrowserModel, store: WKWebsiteDataStore) {
        workspace = main.workspace.forPrivateWindow()
        paths = main.paths
        isPrivate = true
        openPrivately = main.openPrivately
        file = nil
        webKitStore = { _ in store }
        extensions = main.extensions
        favicons = FaviconStore(folder: nil)
        downloads = Downloads(file: nil)
    }

    // MARK: Reading

    /// The tabs on screen: the selected one, or every pane of its split.
    var visibleTabs: [Tab] {
        guard let id = workspace.activeSpace.selectedTabID else { return [] }
        return workspace.split(with: id)?.panes ?? workspace.tab(id).map { [$0] } ?? []
    }

    var selectedTab: Tab? { workspace.activeSpace.selectedTabID.flatMap(workspace.tab) }
    var currentPage: Page? { workspace.activeSpace.selectedTabID.flatMap { pages[$0] } }

    // MARK: Changing

    /// Every change goes through here, so pages and the saved file always follow the workspace.
    @discardableResult
    private func edit<Result>(_ change: (inout Workspace) -> Result) -> Result {
        let result = change(&workspace)
        reconcile()
        scheduleSave()
        return result
    }

    private func reconcile() {
        // A page whose tab is gone, changed profile, or belongs to a profile no space shows.
        for (id, page) in pages where workspace.profileID(of: id) != page.profileID || workspace.space(using: page.profileID) == nil {
            unload(id)
        }
        for tab in visibleTabs where pages[tab.id] == nil {
            pages[tab.id] = makePage(url: tab.url, profileID: workspace.profileID(of: tab.id)!)
        }
    }

    /// The address picks the engine. A popup without one gets its opener's, or the two could not talk.
    private func makePage(url: String?, profileID: Profile.ID, openedBy opener: Page? = nil) -> Page {
        if url.map(workspace.usesWebKit) ?? (opener is WebKitPage) {
            return WebKitPage(url: url, profileID: profileID, store: webKitStore(profileID), delegate: self)
        }
        return ChromiumPage(url: url, profile: profileID == Profile.defaultID ? nil : paths.profile(profileID), isPrivate: isPrivate, delegate: self)
    }

    /// Whether a page of the engine it has can go to `url`.
    func page(_ page: Page, fits url: String) -> Bool { workspace.usesWebKit(url) == (page is WebKitPage) }

    /// Shows an address in the tab with a new page, which gets the engine for it.
    private func replacePage(of id: Tab.ID, with url: String) {
        unload(id)
        edit { $0.updateTab(id) { $0.url = url } }
        if id == workspace.activeSpace.selectedTabID { currentPage?.focus() }
    }

    private func unload(_ id: Tab.ID) {
        guard let page = pages.removeValue(forKey: id) else { return }
        page.delegate = nil
        page.close()
    }

    /// Closes every page and stops their downloads, as a private window does when it closes.
    func end() {
        ChromiumPage.stopDownloads(in: downloads)
        DownloadFollower.stopDownloads(in: downloads)
        pages.keys.forEach(unload)
    }

    private func id(of page: Page) -> Tab.ID? { pages.first { $0.value === page }?.key }

    // MARK: Tabs

    func open(_ url: String, in space: Space.ID? = nil) {
        edit {
            let id = $0.open(url, in: space)
            $0.select(id)
        }
    }

    func submit(_ input: AddressInput) {
        let url = input.url(searchingWith: workspace.preferences.searchTemplate)
        if commandBar == .editAddress, let page = currentPage, let id = id(of: page) {
            if self.page(page, fits: url) { page.load(url) } else { replacePage(of: id, with: url) }
        } else {
            open(url)
        }
        commandBar = nil
        currentPage?.focus()
    }

    func select(_ id: Tab.ID) {
        edit { $0.select(id) }
        currentPage?.focus()
    }

    func close(_ id: Tab.ID) {
        edit { $0.close(id) }
        unload(id)
        // A favorite or pinned tab can still be on screen as a pane of a split.
        reconcile()
    }

    func closeSelected() { if let id = workspace.activeSpace.selectedTabID { close(id) } }

    func reopenLast() { if let last = workspace.archive.first { restore(last.id) } }
    func restore(_ id: Tab.ID) { edit { _ = $0.restore(id) } }

    func step(by offset: Int) {
        let tabs = workspace.activeTabs
        guard !tabs.isEmpty else { return }
        guard let index = tabs.firstIndex(where: { $0.id == workspace.activeSpace.selectedTabID }) else { return select(tabs[0].id) }
        select(tabs[(index + offset + tabs.count) % tabs.count].id)
    }

    func selectTab(at index: Int) {
        let tabs = workspace.activeTabs
        if tabs.indices.contains(index) { select(tabs[index].id) }
    }

    func togglePin(_ id: Tab.ID) { edit { $0.togglePin(id) } }
    func addToFavorites(_ id: Tab.ID) { edit { w in _ = w.profileID(of: id).map { w.move(id, to: .favorites($0)) } } }
    func rename(_ id: Tab.ID, to name: String) { edit { $0.updateTab(id) { $0.name = name.isEmpty ? nil : name } } }
    func delete(_ id: UUID) { edit { $0.delete(id) } }
    func clearToday() {
        let keep = visibleTabs.map(\.id)
        let ids = workspace.activeSpace.today.flatMap(\.tabs).map(\.id).filter { !keep.contains($0) }
        edit { w in ids.forEach { w.close($0) } }
    }

    func split(with id: Tab.ID) {
        guard let selected = workspace.activeSpace.selectedTabID else { return }
        edit { _ = $0.makeSplit(selected, with: id) }
    }

    func separate(_ id: Split.ID) { edit { $0.separate(id) } }
    func resize(_ split: Split, to fractions: [Double]) {
        edit { $0.updateSplit(with: split.panes[0].id) { $0.fractions = fractions } }
    }

    @discardableResult
    func move(_ id: UUID, to section: Workspace.Section, folder: Folder.ID? = nil, before: UUID? = nil) -> Bool {
        edit { $0.move(id, to: section, folder: folder, before: before) }
    }

    func archiveIdleTabs() {
        guard let hours = workspace.preferences.archiveAfterHours else { return }
        let audible = Set(pages.filter { $0.value.isAudible }.keys)
        edit { _ = $0.archiveIdle(for: TimeInterval(hours) * 3600, keep: audible) }
    }

    // MARK: Folders and spaces

    func addFolder() { renaming = edit { $0.addFolder(named: "New Folder") } }
    func toggleFolder(_ id: Folder.ID) { edit { $0.updateFolder(id) { $0.isExpanded.toggle() } } }
    func renameFolder(_ id: Folder.ID, to name: String) { edit { $0.updateFolder(id) { if !name.isEmpty { $0.name = name } } } }

    func show(_ space: Space.ID) {
        guard workspace.space(space) != nil else { return }
        edit { $0.activeSpaceID = space }
        currentPage?.focus()
    }

    func stepSpace(by offset: Int) {
        let index = workspace.spaces.firstIndex { $0.id == workspace.activeSpaceID }! + offset
        if workspace.spaces.indices.contains(index) { show(workspace.spaces[index].id) }
    }

    func showSpace(at index: Int) {
        if workspace.spaces.indices.contains(index) { show(workspace.spaces[index].id) }
    }

    /// `profileID` nil makes a new profile named after the space.
    func addSpace(named name: String, icon: Space.Icon?, profileID: Profile.ID?) {
        edit { w in
            let profile = profileID == nil ? Profile(id: w.unusedProfileID, name: name) : nil
            w.addSpace(Space(name: name, icon: icon, profileID: profileID ?? profile!.id), profile: profile)
        }
    }

    func updateSpace(_ space: Space) { edit { w in if let i = w.spaces.firstIndex(where: { $0.id == space.id }) { w.spaces[i] = space } } }
    func deleteSpace(_ id: Space.ID) { edit { $0.deleteSpace(id) } }

    func importWorkspace(_ imported: Workspace) { edit { $0.takeImport(imported) } }

    func setPreferences(_ preferences: Preferences) { edit { $0.preferences = preferences } }
    func setRoutes(_ routes: [LinkRoute]) { edit { $0.routes = routes } }

    func setBlocksAds(_ on: Bool) {
        edit { $0.blocksAds = on }
        extensions.setBlocksAds(on)
    }

    /// Moves the current page's whole site to the other engine.
    func switchEngine() {
        guard let page = currentPage, let id = id(of: page) else { return }
        edit { $0.setUsesWebKit(!(page is WebKitPage), for: page.url) }
        if !self.page(page, fits: page.url) { replacePage(of: id, with: page.url) }
    }

    // MARK: Links from outside

    /// Opens a link another app sent. False when it belongs in a little window.
    func route(_ url: String) -> Bool {
        guard let space = workspace.routedSpace(for: url) else { return false }
        open(url, in: space)
        return true
    }

    /// Whether a download can be got again, with its profile's logins.
    func canRetry(_ download: Download) -> Bool { download.source != nil && workspace.space(using: download.profileID) != nil }
    func retry(_ download: Download) { if let source = download.source { open(source, using: download.profileID) } }

    /// Opens a link in a space of the profile it came from. Without one, nothing opens: another profile has other logins.
    func open(_ url: String, using profileID: Profile.ID) {
        if let space = workspace.space(using: profileID) { open(url, in: space.id) }
    }

    /// Takes a little window's page as a tab, in `space` or another one of its profile. False when there is none left.
    func adopt(_ page: Page, in space: Space.ID) -> Bool {
        let wanted = workspace.space(space).flatMap { $0.profileID == page.profileID ? $0 : nil }
        guard let target = wanted ?? workspace.space(using: page.profileID) else { return false }
        page.delegate = self
        let id = workspace.open(page.url, in: target.id, select: false)
        pages[id] = page
        edit {
            $0.updateTab(id) { $0.title = page.title }
            $0.select(id)
        }
        return true
    }

    func popupPage(openedBy page: Page) -> Page { makePage(url: nil, profileID: page.profileID, openedBy: page) }

    /// In the active space's profile, unless another page passes on its own.
    func pageForLittleWindow(_ url: String, profileID: Profile.ID? = nil) -> Page {
        makePage(url: url, profileID: profileID ?? workspace.activeSpace.profileID)
    }

    // MARK: Saving

    private func scheduleSave() {
        guard file != nil, pendingSave == nil else { return }
        pendingSave = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            self?.save()
        }
    }

    func save() {
        pendingSave?.cancel()
        pendingSave = nil
        do { try file?.save(workspace) } catch { NSLog("Voussoir: could not save the workspace: %@", "\(error)") }
    }
}

extension BrowserModel: PageDelegate {
    func pageDidChange(_ page: Page) {
        guard let id = id(of: page) else { return }
        edit {
            $0.updateTab(id) {
                $0.title = page.title
                if !page.url.isEmpty { $0.url = page.url }
            }
        }
    }

    func page(_ page: Page, didLoadFavicon image: NSImage) { favicons.store(image, for: page.url) }

    func page(_ page: Page, opensTab url: String, inBackground: Bool) {
        let opener = id(of: page)
        guard let space = workspace.space(using: page.profileID) else { return }
        edit {
            let id = $0.open(url, in: space.id, after: opener, select: false)
            if !inBackground { $0.select(id) }
        }
    }

    func page(_ page: Page, popupFor url: String, inBackground: Bool) -> Page? {
        guard let opener = id(of: page), let space = workspace.space(using: page.profileID) else { return nil }
        let host = popupPage(openedBy: page)
        let id = workspace.open(url, in: space.id, after: opener, select: false)
        pages[id] = host
        edit { if !inBackground { $0.select(id) } }
        return host
    }

    func page(_ page: Page, opensWindow url: String, isPrivate: Bool) {
        if isPrivate { openPrivately(url) } else { LittleWindowController.show(url, model: self, profileID: page.profileID) }
    }

    func page(_ page: Page, handsOff url: String) { if let id = id(of: page) { replacePage(of: id, with: url) } }

    func pageDidClose(_ page: Page) { if let id = id(of: page) { close(id) } }
}
