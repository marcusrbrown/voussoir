import AppKit
import CraEngine
import Observation
import VoussoirCore

/// One window's state. The tabs are the session's, and which space and tab are shown is the window's own.
@Observable
final class BrowserModel {
    enum CommandBarMode { case newTab, editAddress }

    let session: Session
    /// The session's tabs, with the space and tabs this window has selected.
    private(set) var workspace: Workspace
    // One bar at a time, as only one can have the keyboard.
    var commandBar: CommandBarMode? { didSet { if commandBar != nil { isFinding = false } } }
    var isSidebarVisible: Bool { didSet { session.scheduleSave() } }
    /// The hidden sidebar lies over the page while the pointer is on it.
    var isSidebarPeeking = false
    /// As in Arc, a hidden sidebar stays out over a window with no tab, to choose one from.
    var holdsSidebar: Bool { !isSidebarVisible && selectedTab == nil }
    var isFinding = false { didSet { if isFinding { commandBar = nil } } }
    private(set) var switcher: TabSwitcher?
    /// Whether Control is down. The checks set their own.
    @ObservationIgnored var holdsControl: () -> Bool = { NSEvent.modifierFlags.contains(.control) }
    /// The row whose name is being edited.
    var renaming: UUID?
    /// Where the window is on the desktop, and whether the user has it full screen.
    @ObservationIgnored var frame: CGRect? { didSet { if frame != oldValue { session.scheduleSave() } } }
    @ObservationIgnored var isFullScreen = false { didSet { if isFullScreen != oldValue { session.scheduleSave() } } }

    /// Records the window's place for the saved file.
    @ObservationIgnored var recordPlace: () -> (record: Data, space: SpacePlace?)? = { nil }

    /// Adds a window to the session, as it was saved.
    init(_ workspace: Workspace, in session: Session, view: WindowView? = nil) {
        self.session = session
        self.workspace = view.map(workspace.shown) ?? workspace
        isSidebarVisible = view?.isSidebarVisible ?? true
        frame = view?.frame
        isFullScreen = view?.isFullScreen ?? false
        session.add(self)
    }

    /// What the window shows, and where it is.
    var view: WindowView {
        var view = WindowView(workspace)
        (view.frame, view.isFullScreen, view.isSidebarVisible) = (frame, isFullScreen, isSidebarVisible)
        return view
    }

    var savedView: WindowView {
        var view = view
        if let place = recordPlace() { (view.place, view.spacePlace) = place }
        return view
    }

    // MARK: Reading

    var pages: [Tab.ID: Page] { session.pages }
    var favicons: FaviconStore { session.favicons }
    var extensions: Extensions { session.extensions }
    var downloads: Downloads { session.downloads }
    var isPrivate: Bool { session.isPrivate }

    /// The tabs on screen: the selected one, or every pane of its split.
    var visibleTabs: [Tab] {
        guard let id = workspace.activeSpace.selectedTabID else { return [] }
        return workspace.split(with: id)?.panes ?? workspace.tab(id).map { [$0] } ?? []
    }

    var selectedTab: Tab? { workspace.activeSpace.selectedTabID.flatMap(workspace.tab) }
    /// The selected tab's page, which another window may be drawing.
    var currentPage: Page? { workspace.activeSpace.selectedTabID.flatMap { pages[$0] } }

    /// The page over the selected tab's, from a Shift-clicked link.
    var glance: Page? { workspace.activeSpace.selectedTabID.flatMap { session.glances[$0] } }
    /// What the user looks at.
    var frontPage: Page? { glance ?? currentPage }

    /// Whether this window draws a tab's page, rather than another one that shows it too.
    func draws(_ id: Tab.ID) -> Bool { session.holder(of: id) === self }
    /// The page has asked for the whole window, and this is the window.
    var isPageFullscreen: Bool { frontPage?.isFullscreen == true && workspace.activeSpace.selectedTabID.map(draws) == true }

    // MARK: Changing

    /// Every change goes through here, so pages, other windows and the saved file always follow the workspace.
    @discardableResult
    private func edit<Result>(_ change: (inout Workspace) -> Result) -> Result {
        let left = workspace.activeSpace.selectedTabID, leaving = visibleTabs
        let result = apply { workspace in
            defer { workspace.noteUse(after: left) }
            return change(&workspace)
        }
        // The views follow later, so they can still be seen.
        if workspace.activeSpace.selectedTabID != left { leaving.forEach { session.takePicture(of: $0.id) } }
        session.changed(by: self)
        return result
    }

    private func apply<Result>(_ change: (inout Workspace) -> Result) -> Result {
        let edited = workspace.activeSpace.selectedTabID
        let result = change(&workspace)
        // The address in the command bar is the one of the tab that was selected.
        if commandBar == .editAddress, workspace.activeSpace.selectedTabID != edited { commandBar = nil }
        return result
    }

    /// Another window showed these tabs until now, and had `selected` in front.
    func noteUse(of tabs: [Tab], selected: Tab.ID?) {
        let now = Date.now
        edit { workspace in tabs.forEach { tab in workspace.updateTab(tab.id) { $0.lastActiveAt = tab.id == selected ? now + 0.001 : now } } }
    }

    /// Another window changed the tabs.
    func follow(_ changed: Workspace) {
        let new = changed.shown(like: workspace)
        if new != workspace { apply { $0 = new } }
    }

    /// Gives the page the keyboard, if it is this window's.
    func focusPage() {
        guard let id = workspace.activeSpace.selectedTabID, draws(id), let page = frontPage else { return }
        // Still in the window it comes from, which focusing it would bring forward.
        if let holder = page.view.window?.windowController as? MainWindowController, holder.model !== self { page.view.removeFromSuperview() }
        page.focus()
    }

    private func makePage(url: String?, profileID: Profile.ID, openedBy opener: Page? = nil) -> Page {
        session.makePage(url: url, profileID: profileID, openedBy: opener, for: self)
    }

    /// Whether a page of the engine it has can go to `url`.
    func page(_ page: Page, fits url: String) -> Bool { workspace.usesWebKit(url) == (page is WebKitPage) }

    /// Shows an address in the tab with a new page, which gets the engine for it.
    private func replacePage(of id: Tab.ID, with url: String) {
        session.unload(id, keepsGlance: true)
        edit { $0.updateTab(id) { $0.url = url } }
        if id == workspace.activeSpace.selectedTabID { focusPage() }
    }

    private func id(of page: Page) -> Tab.ID? { session.id(of: page) }

    // MARK: Tabs

    func open(_ url: String, in space: Space.ID? = nil) {
        edit {
            let id = $0.open(url, in: space)
            $0.select(id)
        }
    }

    /// Opens a tab without going to it.
    func openBehind(_ url: String, in space: Space.ID) -> Tab.ID {
        let id = edit { $0.open(url, in: space, select: false) }
        session.putAway.insert(id)
        return id
    }

    /// Takes clicking and typing away from agents, at once.
    func stopAgents() {
        var preferences = workspace.preferences
        preferences.agentsMayAct = false
        setPreferences(preferences)
        session.agentWork = [:]
    }

    /// Whether what this page opens stays behind: it does while an agent works on the page out of sight.
    private func staysBehind(_ opener: Tab.ID?) -> Bool { opener.map { session.agentWork[$0] != nil && !session.visibleTabIDs.contains($0) } ?? false }

    func submit(_ input: AddressInput) {
        let url = input.url(searchingWith: workspace.preferences.searchTemplate)
        if commandBar == .editAddress, let page = frontPage {
            if self.page(page, fits: url) { page.load(url) } else { self.page(page, handsOff: url) }
        } else {
            open(url)
        }
        commandBar = nil
        focusPage()
    }

    func select(_ id: Tab.ID, takesKeys: Bool = true) {
        commandBar = nil
        session.agentMarks[id] = nil
        edit { $0.select(id) }
        if takesKeys { focusPage() }
    }

    func close(_ id: Tab.ID) {
        session.agentMarks[id] = nil
        edit { $0.close(id) }
        if workspace.tab(id) != nil, !session.visibleTabIDs.contains(id) { session.putAway.insert(id) }
        session.unload(id)
        // A favorite or pinned tab can still be on screen, as a pane of a split or in another window.
        session.reconcile()
    }

    func closeGlance() {
        guard let id = workspace.activeSpace.selectedTabID, glance != nil else { return }
        session.setGlance(nil, over: id)
        focusPage()
    }

    /// Makes a tab of the glance, next to the one it is from.
    func keepGlance() {
        guard let id = workspace.activeSpace.selectedTabID, let page = session.takeGlance(over: id) else { return }
        page.view.removeFromSuperview()
        _ = adopt(page, in: workspace.activeSpaceID, after: id)
        focusPage()
    }

    func closeSelected() { if let id = workspace.activeSpace.selectedTabID { close(id) } }

    func reopenLast() { if let last = workspace.archive.first { restore(last.id) } }
    func restore(_ id: Tab.ID) { edit { _ = $0.restore(id) } }

    /// The next of the tabs used last, or the one before it.
    func switchTab(by offset: Int) {
        if let switcher { return switcher.step(by: offset) }
        let rows = workspace.recentRows(without: session.putAway)
        guard rows.count > (selectedTab == nil ? 0 : 1) else { return }
        commandBar = nil
        visibleTabs.forEach { session.takePicture(of: $0.id) }
        switcher = TabSwitcher(rows: rows, selection: offset < 0 ? rows.count - 1 : selectedTab == nil ? 0 : 1) { [weak self] row in self?.endSwitching(to: row) }
        // Chosen in the menu, or Control was up again already.
        if !holdsControl() { switcher?.pick() }
    }

    func stopSwitching() { endSwitching(to: nil) }

    private func endSwitching(to row: RecentRow?) {
        switcher?.end()
        switcher = nil
        guard let row, !row.tabs.contains(where: { $0.id == workspace.activeSpace.selectedTabID }) else { return }
        // It can have been closed meanwhile, which a pinned one outlives.
        if workspace.tab(row.target) != nil, !row.tabs.allSatisfy({ session.putAway.contains($0.id) }) { select(row.target) }
    }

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
    #if DEBUG
    func updateTab(_ id: Tab.ID, _ change: (inout Tab) -> Void) { edit { $0.updateTab(id, change) } }
    #endif
    func rename(_ id: Tab.ID, to name: String) { edit { $0.updateTab(id) { $0.name = name.isEmpty ? nil : name } } }
    func delete(_ id: UUID) { edit { $0.delete(id) } }
    func clearToday() {
        let keep = session.visibleTabIDs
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

    func shift(_ id: UUID, by offset: Int) { edit { $0.shift(id, by: offset) } }

    func archiveIdleTabs() {
        guard let hours = workspace.preferences.archiveAfterHours else { return }
        // A tab stays while a window has it selected in any space.
        let selected = session.windows.flatMap { $0.workspace.spaces.compactMap(\.selectedTabID) }
        let inUse = session.visibleTabIDs.union(selected).union(pages.filter { $0.value.isAudible }.keys).union(session.glances.filter { $0.value.isAudible }.keys)
        edit { _ = $0.archiveIdle(for: TimeInterval(hours) * 3600, keep: inUse) }
    }

    // MARK: Folders and spaces

    func addFolder() { renaming = edit { $0.addFolder(named: "New Folder") } }
    func toggleFolder(_ id: Folder.ID) { edit { $0.updateFolder(id) { $0.isExpanded.toggle() } } }
    func renameFolder(_ id: Folder.ID, to name: String) { edit { $0.updateFolder(id) { if !name.isEmpty { $0.name = name } } } }

    func show(_ space: Space.ID) {
        guard workspace.space(space) != nil else { return }
        edit { $0.activeSpaceID = space }
        focusPage()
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

    /// Signs the current page, which WebKit draws, in as the profile is in its other tabs. `agrees` asks the user to give up the
    /// login that is there.
    func copyLogin(agrees: @MainActor (String) -> Bool = agreesToReplaceLogin) async {
        guard let page = currentPage as? WebKitPage, let site = Links.siteName(of: page.url) else { return }
        let url = page.url
        // The page can go on to another site meanwhile.
        func isThere() -> Bool { Links.host(page.url) == Links.host(url) }
        var result = await session.copyLogin(for: url, profileID: page.profileID, replaces: false)
        if result == .otherLogin {
            guard isThere(), agrees(site), isThere() else { return }
            result = await session.copyLogin(for: url, profileID: page.profileID, replaces: true)
        }
        guard isThere() else { return }
        if result == .copied { return page.reload() }
        let alert = NSAlert()
        alert.messageText = "There is no login to copy"
        alert.informativeText = "This profile has none for \(site) outside Safari's engine. You can sign in on the page itself."
        alert.runModal()
    }

    private static func agreesToReplaceLogin(at site: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = "Replace your login at \(site)?"
        alert.informativeText = "This tab gets the one from this profile's other tabs. If you are not signed in there, you will be signed out here."
        alert.addButton(withTitle: "Replace")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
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
    func adopt(_ page: Page, in space: Space.ID, after opener: Tab.ID? = nil) -> Bool {
        let wanted = workspace.space(space).flatMap { $0.profileID == page.profileID ? $0 : nil }
        guard let target = wanted ?? workspace.space(using: page.profileID) else { return false }
        page.delegate = self
        edit {
            let id = $0.open(page.url, in: target.id, after: opener, select: false)
            // Before anything looks for the tab's page, and makes one.
            session.keep(page, for: id)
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
        let opener = id(of: page) ?? session.opener(of: page)
        guard let space = workspace.space(using: page.profileID) else { return }
        let isAgents = staysBehind(opener)
        let id = edit {
            let id = $0.open(url, in: space.id, after: opener, select: false)
            if !inBackground, !isAgents { $0.select(id) }
            return id
        }
        if isAgents { session.putAway.insert(id) }
    }

    func page(_ page: Page, popupFor url: String, inBackground: Bool) -> Page? {
        guard let opener = id(of: page) ?? session.opener(of: page), let space = workspace.space(using: page.profileID) else { return nil }
        let host = popupPage(openedBy: page), isAgents = staysBehind(opener)
        let id = edit {
            let id = $0.open(url, in: space.id, after: opener, select: false)
            session.keep(host, for: id)
            if !inBackground, !isAgents { $0.select(id) }
            return id
        }
        if isAgents { session.putAway.insert(id) }
        return host
    }

    func page(_ page: Page, opensWindow url: String, _ kind: LinkWindow) {
        switch kind {
        case .new: session.openWindow(url, page.profileID)
        // A little one would outlast the private windows.
        case .little: if isPrivate { session.openPrivately(url) } else { LittleWindowController.show(url, model: self, over: page) }
        case .privately: session.openPrivately(url)
        case .glance:
            // A little window's page has no tab to lie over.
            guard let id = id(of: page) ?? session.opener(of: page) else { return self.page(page, opensWindow: url, .little) }
            session.setGlance(makePage(url: url, profileID: page.profileID), over: id)
            if id == workspace.activeSpace.selectedTabID { focusPage() }
        }
    }

    /// A pinned tab or favorite is a place the user comes back to, so links away from it don't take it along.
    func page(_ page: Page, peeksAt url: String, from link: String, newTab: Bool) -> Bool {
        // A link in a glance opens there. An agent goes where it clicks.
        guard workspace.preferences.peeksFromPinned, let id = id(of: page), let home = workspace.tab(id)?.home, session.agentWork[id] == nil else { return false }
        return Links.peek(from: page.url, home: home, link: link, to: url, opensTab: newTab)
    }

    func pageBecameDownload(_ page: Page) {
        // An empty tab stays, as the user may have opened it.
        guard let id = session.opener(of: page) else { return }
        session.setGlance(nil, over: id)
        if id == workspace.activeSpace.selectedTabID { focusPage() }
    }

    func page(_ page: Page, handsOff url: String) {
        if let id = id(of: page) { replacePage(of: id, with: url) } else { self.page(page, opensWindow: url, .glance) }
    }

    func pageDidClose(_ page: Page) {
        if let id = id(of: page) { close(id) } else if let id = session.opener(of: page) { session.setGlance(nil, over: id) }
    }
}
