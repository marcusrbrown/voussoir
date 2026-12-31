import Foundation

// Finding things.
extension Workspace {
    public enum Section: Equatable, Hashable, Sendable {
        case favorites(Profile.ID)
        case pinned(Space.ID)
        case today(Space.ID)
    }

    public var activeSpace: Space {
        get { spaces.first { $0.id == activeSpaceID }! }
        set { spaces[spaces.firstIndex { $0.id == activeSpaceID }!] = newValue }
    }

    public func space(_ id: Space.ID) -> Space? { spaces.first { $0.id == id } }
    public func profile(_ id: Profile.ID) -> Profile? { profiles.first { $0.id == id } }

    /// The favorites the active space shows.
    public var activeFavorites: [Tab] { profile(activeSpace.profileID)?.favorites ?? [] }

    public func section(of id: UUID) -> Section? {
        for space in spaces {
            if space.pinned.contains(id) { return .pinned(space.id) }
            if space.today.contains(id) { return .today(space.id) }
        }
        return profiles.first { $0.favorites.contains { $0.id == id } }.map { .favorites($0.id) }
    }

    public func tab(_ id: Tab.ID) -> Tab? {
        for space in spaces {
            if let tab = space.pinned.tab(id) ?? space.today.tab(id) { return tab }
        }
        return profiles.lazy.flatMap(\.favorites).first { $0.id == id }
    }

    /// The split a tab is a pane of.
    public func split(with tabID: Tab.ID) -> Split? {
        spaces.lazy.compactMap { $0.pinned.split(with: tabID) ?? $0.today.split(with: tabID) }.first
    }

    /// The profile a tab's page runs in.
    public func profileID(of tabID: Tab.ID) -> Profile.ID? {
        switch section(of: tabID) {
        case .favorites(let id): id
        case .pinned(let id), .today(let id): space(id)?.profileID
        case nil: nil
        }
    }

    /// The active space's tabs from top to bottom, as next and previous tab walk them.
    public var activeTabs: [Tab] {
        activeFavorites + activeSpace.pinned.flatMap(\.tabs) + activeSpace.today.flatMap(\.tabs)
    }

    /// The space a link from another app goes to: by the first rule that claims it, or else the one chosen for the rest.
    /// Nil is a little window.
    public func routedSpace(for url: String) -> Space.ID? {
        routes.first { $0.accepts(url) && space($0.spaceID) != nil }?.spaceID ?? preferences.linkSpaceID.flatMap(space)?.id
    }
}

// Changing tabs.
extension Workspace {
    public mutating func updateTab(_ id: Tab.ID, _ change: (inout Tab) -> Void) {
        for index in spaces.indices {
            if spaces[index].pinned.edit(id, change) || spaces[index].today.edit(id, change) { return }
        }
        for index in profiles.indices {
            if let tab = profiles[index].favorites.firstIndex(where: { $0.id == id }) {
                change(&profiles[index].favorites[tab])
                return
            }
        }
    }

    /// Adds a Today tab at the top of a space, or right under `opener` when that is a Today tab there.
    @discardableResult
    public mutating func open(
        _ url: String, in spaceID: Space.ID? = nil, after opener: Tab.ID? = nil, select: Bool = true, now: Date = .now
    ) -> Tab.ID {
        let target = spaces.firstIndex { $0.id == spaceID ?? activeSpaceID } ?? spaces.firstIndex { $0.id == activeSpaceID }!
        let tab = Tab(url: url, createdAt: now)
        let row = opener.flatMap { id in spaces[target].today.firstIndex { $0.tabs.contains { $0.id == id } } }
        spaces[target].today.insert(.tab(tab), at: row.map { $0 + 1 } ?? 0)
        if select { spaces[target].selectedTabID = tab.id }
        return tab.id
    }

    /// Shows a tab, switching to its space if it is in another one.
    public mutating func select(_ id: Tab.ID) {
        switch section(of: id) {
        case .pinned(let spaceID), .today(let spaceID): activeSpaceID = spaceID
        case .favorites(let profileID):
            // A favorite shows in every space of its profile; stay in this one if it is among them.
            guard let space = space(using: profileID) else { return }
            activeSpaceID = space.id
        case nil: return
        }
        activeSpace.selectedTabID = id
    }

    /// Notes when tabs were used, after another one than `left` may have been selected. That one was in use until now.
    public mutating func noteUse(after left: Tab.ID?, now: Date = .now) {
        guard activeSpace.selectedTabID != left else { return }
        if let left { updateTab(left) { $0.lastActiveAt = now } }
        // A little later, so that the order is clear.
        if let id = activeSpace.selectedTabID { updateTab(id) { $0.lastActiveAt = now + 0.001 } }
    }

    /// Closes a tab: a Today tab goes to the archive, a pinned tab or favorite stays in the sidebar at its home address.
    public mutating func close(_ id: Tab.ID, now: Date = .now) {
        guard let section = section(of: id), let tab = tab(id) else { return }
        switch section {
        case .favorites, .pinned:
            updateTab(id) { if let home = $0.home { $0.url = home } }
        case .today(let spaceID):
            let index = spaces.firstIndex { $0.id == spaceID }!
            let next = neighbor(of: id, in: spaces[index].today)
            spaces[index].today.removeTab(id)
            archive.insert(ArchivedTab(tab: tab, spaceID: spaceID, archivedAt: now), at: 0)
            for other in spaces.indices where spaces[other].selectedTabID == id { spaces[other].selectedTabID = next }
            return
        }
        for index in spaces.indices where spaces[index].selectedTabID == id { spaces[index].selectedTabID = nil }
    }

    private func neighbor(of id: Tab.ID, in nodes: [Node]) -> Tab.ID? {
        let tabs = nodes.flatMap(\.tabs)
        guard let index = tabs.firstIndex(where: { $0.id == id }) else { return nil }
        if index + 1 < tabs.count { return tabs[index + 1].id }
        return index > 0 ? tabs[index - 1].id : nil
    }

    /// Archives Today tabs nobody has looked at for `limit`. `keep` are tabs in use, such as one playing sound.
    @discardableResult
    public mutating func archiveIdle(for limit: TimeInterval, keep: Set<Tab.ID> = [], now: Date = .now) -> [Tab.ID] {
        var closed: [Tab.ID] = []
        for space in spaces {
            for node in space.today {
                // A split goes as one: it is as fresh as its newest pane.
                let tabs = node.tabs
                let inUse = tabs.contains { keep.contains($0.id) || $0.id == space.selectedTabID }
                guard !inUse, tabs.allSatisfy({ now.timeIntervalSince($0.lastActiveAt) > limit }) else { continue }
                closed += tabs.map(\.id)
            }
        }
        for id in closed { close(id, now: now) }
        return closed
    }

    /// Puts an archived tab back in its space, or in the active one if that space is gone.
    @discardableResult
    public mutating func restore(_ id: Tab.ID) -> Bool {
        guard let index = archive.firstIndex(where: { $0.id == id }) else { return false }
        let archived = archive.remove(at: index)
        let target = spaces.firstIndex { $0.id == archived.spaceID } ?? spaces.firstIndex { $0.id == activeSpaceID }!
        spaces[target].today.insert(.tab(archived.tab), at: 0)
        select(id)
        return true
    }
}

// Arranging the sidebar.
extension Workspace {
    /// Moves a tab, folder or split. `folder` puts it inside one; `before` puts it above that row, else it goes last.
    /// Only tabs can be favorites. A move that makes no sense changes nothing.
    @discardableResult
    public mutating func move(_ id: UUID, to section: Section, folder: Folder.ID? = nil, before: UUID? = nil) -> Bool {
        guard id != before, id != folder, let from = self.section(of: id) else { return false }
        var trial = self
        guard var node = trial.take(id, from: from) else { return false }

        // A page cannot change profile, so its new place decides where it runs; the app reloads it there.
        switch section {
        case .favorites, .pinned: node.editTabs { if $0.home == nil { $0.home = $0.url } }
        case .today: node.editTabs { $0.home = nil }
        }

        switch section {
        case .favorites(let profileID):
            guard case .tab(let tab) = node, let index = trial.profiles.firstIndex(where: { $0.id == profileID }) else { return false }
            let at = trial.profiles[index].favorites.firstIndex { $0.id == before } ?? trial.profiles[index].favorites.endIndex
            trial.profiles[index].favorites.insert(tab, at: at)
        case .pinned(let spaceID):
            guard let index = trial.spaces.firstIndex(where: { $0.id == spaceID }),
                  trial.spaces[index].pinned.place(node, folder: folder, before: before) else { return false }
        case .today(let spaceID):
            guard let index = trial.spaces.firstIndex(where: { $0.id == spaceID }),
                  trial.spaces[index].today.place(node, folder: folder, before: before) else { return false }
        }
        trial.dropLostSelections()
        self = trial
        return true
    }

    /// Moves a row, or the split that a tab is in, one place up or down among those beside it.
    @discardableResult
    public mutating func shift(_ id: UUID, by offset: Int) -> Bool {
        let row = split(with: id)?.id ?? id
        switch section(of: row) {
        case .favorites(let profileID):
            let index = profiles.firstIndex { $0.id == profileID }!
            guard let from = profiles[index].favorites.firstIndex(where: { $0.id == row }), profiles[index].favorites.indices.contains(from + offset) else { return false }
            profiles[index].favorites.swapAt(from, from + offset)
            return true
        case .pinned(let spaceID): return spaces[spaces.firstIndex { $0.id == spaceID }!].pinned.shift(row, by: offset)
        case .today(let spaceID): return spaces[spaces.firstIndex { $0.id == spaceID }!].today.shift(row, by: offset)
        case nil: return false
        }
    }

    private mutating func take(_ id: UUID, from section: Section) -> Node? {
        switch section {
        case .favorites(let profileID):
            let index = profiles.firstIndex { $0.id == profileID }!
            return profiles[index].favorites.firstIndex { $0.id == id }.map { .tab(profiles[index].favorites.remove(at: $0)) }
        case .pinned(let spaceID): return spaces[spaces.firstIndex { $0.id == spaceID }!].pinned.take(id)
        case .today(let spaceID): return spaces[spaces.firstIndex { $0.id == spaceID }!].today.take(id)
        }
    }

    /// Pins a Today tab, or sends a pinned tab or favorite back to Today.
    public mutating func togglePin(_ id: Tab.ID) {
        let row = split(with: id)?.id ?? id
        switch section(of: id) {
        case .today(let spaceID): move(row, to: .pinned(spaceID))
        case .pinned(let spaceID): move(row, to: .today(spaceID), before: space(spaceID)?.today.first?.id)
        case .favorites: move(row, to: .today(activeSpaceID), before: activeSpace.today.first?.id)
        case nil: break
        }
    }

    @discardableResult
    public mutating func addFolder(named name: String, in spaceID: Space.ID? = nil) -> Folder.ID {
        let folder = Folder(name: name, isExpanded: true)
        spaces[spaces.firstIndex { $0.id == spaceID ?? activeSpaceID }!].pinned.insert(.folder(folder), at: 0)
        return folder.id
    }

    public mutating func updateFolder(_ id: Folder.ID, _ change: (inout Folder) -> Void) {
        for index in spaces.indices where spaces[index].pinned.editFolder(id, change) || spaces[index].today.editFolder(id, change) { return }
    }

    /// Removes a tab, folder or split for good, without archiving it.
    public mutating func delete(_ id: UUID) {
        guard let section = section(of: id), let node = take(id, from: section) else { return }
        let gone = Set(node.tabs.map(\.id))
        for index in spaces.indices where spaces[index].selectedTabID.map(gone.contains) ?? false { spaces[index].selectedTabID = nil }
    }

    /// Shows `other` beside `id`. Both must be in the same profile. The split takes the place of `id`'s row.
    @discardableResult
    public mutating func makeSplit(_ id: Tab.ID, with other: Tab.ID, axis: Split.Axis = .horizontal) -> Bool {
        guard id != other, let profile = profileID(of: id), profile == profileID(of: other), split(with: other) == nil,
              let home = section(of: id), case .some = tab(other) else { return false }
        if case .favorites = home { return false }
        if case .favorites = section(of: other) { return false }
        var trial = self
        guard case .tab(var pane)? = trial.take(other, from: section(of: other)!) else { return false }
        if case .pinned = home { pane.home = pane.home ?? pane.url } else { pane.home = nil }
        func join(_ nodes: inout [Node]) -> Bool { nodes.join(pane, to: id, axis: axis) }
        switch home {
        case .pinned(let spaceID): guard join(&trial.spaces[trial.spaces.firstIndex { $0.id == spaceID }!].pinned) else { return false }
        case .today(let spaceID): guard join(&trial.spaces[trial.spaces.firstIndex { $0.id == spaceID }!].today) else { return false }
        case .favorites: return false
        }
        trial.dropLostSelections()
        self = trial
        return true
    }

    /// Turns a split back into separate tabs.
    public mutating func separate(_ splitID: Split.ID) {
        for index in spaces.indices where spaces[index].pinned.separate(splitID) || spaces[index].today.separate(splitID) { return }
    }

    /// A first launch takes an import as it is; later ones add what is missing. The user's own choices stay.
    public mutating func takeImport(_ imported: Workspace, now: Date = .now) {
        guard isUntouched else { return merge(imported, now: now) }
        var new = imported
        (new.blocksAds, new.webKitSites, new.savedPreferences) = (blocksAds, webKitSites, savedPreferences)
        new.freshenToday(now: now)
        self = new
    }

    /// What a private window starts with: the user's choices, and none of their tabs or rules.
    public func forPrivateWindow() -> Workspace {
        let profile = Profile(id: Profile.defaultID, name: "Private")
        let space = Space(name: "Private", icon: .symbol("eyeglasses"), color: ThemeColor(red: 0.35, green: 0.25, blue: 0.5), profileID: profile.id)
        var new = Workspace(profiles: [profile], spaces: [space], activeSpaceID: space.id)
        (new.blocksAds, new.webKitSites, new.savedPreferences) = (blocksAds, webKitSites, savedPreferences)
        new.preferences.archiveAfterHours = nil
        new.preferences.linkSpaceID = nil
        return new
    }

    /// Adds another workspace's profiles, spaces and rules. Spaces and tabs already here stay as they are, so an import can
    /// run twice. Its Today tabs count as fresh from now.
    public mutating func merge(_ other: Workspace, now: Date = .now) {
        var other = other
        other.freshenToday(now: now)
        var known = Set(profiles.flatMap(\.favorites).map(\.id) + archive.map(\.id))
        for space in spaces { known.formUnion((space.pinned + space.today).flatMap(\.tabs).map(\.id)) }

        // The same folder name can be someone else's profile here, with its own logins.
        var ids: [Profile.ID: Profile.ID] = [:]
        for space in other.spaces {
            if let own = self.space(space.id) { ids[space.profileID] = ids[space.profileID] ?? own.profileID }
        }
        for profile in other.profiles {
            let new = profile.favorites.filter { !known.contains($0.id) }
            let match = profiles.firstIndex {
                if let id = ids[profile.id] { return $0.id == id }
                if profile.id == Profile.defaultID { return $0.id == profile.id }
                // Two profiles can share a name, but never one's logins.
                return $0.id != Profile.defaultID && $0.name == profile.name && !ids.values.contains($0.id)
            }
            if let match {
                ids[profile.id] = profiles[match].id
                profiles[match].favorites += new
            } else {
                let id = self.profile(profile.id) == nil ? profile.id : unusedProfileID
                ids[profile.id] = id
                profiles.append(Profile(id: id, name: profile.name, favorites: new))
            }
        }
        for var space in other.spaces where self.space(space.id) == nil {
            space.profileID = ids[space.profileID]!
            space.pinned.removeTabs(known)
            space.today.removeTabs(known)
            spaces.append(space)
        }
        for route in other.routes where !routes.contains(where: { $0.id == route.id }) { routes.append(route) }
    }

    /// For each profile here that the spaces of a merged workspace use, the profile it was there. Nil when two became one.
    public func profileSources(in merged: Workspace) -> [Profile.ID: Profile.ID]? {
        var sources: [Profile.ID: Profile.ID] = [:]
        for space in merged.spaces {
            guard let own = self.space(space.id)?.profileID else { continue }
            guard sources[own, default: space.profileID] == space.profileID else { return nil }
            sources[own] = space.profileID
        }
        return sources
    }

    /// A space no longer shows a tab that left it.
    private mutating func dropLostSelections() {
        for index in spaces.indices {
            guard let id = spaces[index].selectedTabID else { continue }
            let favorites = profile(spaces[index].profileID)?.favorites ?? []
            if spaces[index].pinned.tab(id) == nil, spaces[index].today.tab(id) == nil, !favorites.contains(where: { $0.id == id }) {
                spaces[index].selectedTabID = nil
            }
        }
    }

    /// The space to open something of a profile in: the active one when it fits.
    public func space(using profileID: Profile.ID) -> Space? {
        activeSpace.profileID == profileID ? activeSpace : spaces.first { $0.profileID == profileID }
    }

    /// Restarts the archive clock of every Today tab.
    public mutating func freshenToday(now: Date = .now) {
        for space in spaces.indices {
            for row in spaces[space].today.indices { spaces[space].today[row].editTabs { $0.lastActiveAt = now } }
        }
    }

    /// Adds a space and shows it.
    public mutating func addSpace(_ space: Space, profile: Profile? = nil) {
        if let profile, self.profile(profile.id) == nil { profiles.append(profile) }
        guard self.profile(space.profileID) != nil else { return }
        spaces.append(space)
        activeSpaceID = space.id
    }

    /// Removes a space and archives its tabs. The last space stays.
    public mutating func deleteSpace(_ id: Space.ID, now: Date = .now) {
        guard spaces.count > 1, let index = spaces.firstIndex(where: { $0.id == id }) else { return }
        let space = spaces.remove(at: index)
        archive.insert(
            contentsOf: (space.pinned + space.today).flatMap(\.tabs).map { ArchivedTab(tab: $0, spaceID: id, archivedAt: now) }, at: 0)
        routes.removeAll { $0.spaceID == id }
        if activeSpaceID == id { activeSpaceID = spaces[min(index, spaces.count - 1)].id }
    }

    /// A Chromium folder name no profile here uses.
    public var unusedProfileID: Profile.ID {
        (1...).lazy.map { "Profile \($0)" }.first { self.profile($0) == nil }!
    }
}

// Rows can nest: folders hold folders, tabs and splits.
extension [Node] {
    func contains(_ id: UUID) -> Bool {
        contains { node in
            if node.id == id { return true }
            switch node {
            case .tab: return false
            case .folder(let folder): return folder.children.contains(id)
            case .split(let split): return split.panes.contains { $0.id == id }
            }
        }
    }

    func tab(_ id: Tab.ID) -> Tab? { lazy.flatMap(\.tabs).first { $0.id == id } }

    /// All folders, each before those inside it.
    public var folders: [Folder] {
        flatMap { node -> [Folder] in
            guard case .folder(let folder) = node else { return [] }
            return [folder] + folder.children.folders
        }
    }

    func split(with id: Tab.ID) -> Split? {
        for node in self {
            switch node {
            case .tab: continue
            case .folder(let folder): if let split = folder.children.split(with: id) { return split }
            case .split(let split): if split.panes.contains(where: { $0.id == id }) { return split }
            }
        }
        return nil
    }

    /// Runs `change` on each row until it answers something. A folder's children are tried through the folder.
    private mutating func first<Result>(_ change: (inout [Node], Int) -> Result?) -> Result? {
        for index in indices {
            if let result = change(&self, index) { return result }
            if case .folder(var folder) = self[index], let result = folder.children.first(change) {
                self[index] = .folder(folder)
                return result
            }
        }
        return nil
    }

    mutating func edit(_ id: Tab.ID, _ change: (inout Tab) -> Void) -> Bool {
        first { nodes, index in
            switch nodes[index] {
            case .tab(var tab) where tab.id == id:
                change(&tab)
                nodes[index] = .tab(tab)
                return true
            case .split(var split):
                guard let pane = split.panes.firstIndex(where: { $0.id == id }) else { return nil }
                change(&split.panes[pane])
                nodes[index] = .split(split)
                return true
            default: return nil
            }
        } ?? false
    }

    mutating func editFolder(_ id: Folder.ID, _ change: (inout Folder) -> Void) -> Bool {
        first { nodes, index in
            guard case .folder(var folder) = nodes[index], folder.id == id else { return nil }
            change(&folder)
            nodes[index] = .folder(folder)
            return true
        } ?? false
    }

    mutating func shift(_ id: UUID, by offset: Int) -> Bool {
        first { nodes, index in
            guard nodes[index].id == id else { return nil }
            guard nodes.indices.contains(index + offset) else { return false }
            nodes.swapAt(index, index + offset)
            return true
        } ?? false
    }

    /// Takes a row out, or a pane out of its split.
    mutating func take(_ id: UUID) -> Node? {
        first { nodes, index in
            if nodes[index].id == id { return nodes.remove(at: index) }
            guard case .split(var split) = nodes[index], let pane = split.panes.firstIndex(where: { $0.id == id }) else { return nil }
            let tab = split.panes.remove(at: pane)
            split.fractions.remove(at: pane)
            nodes[index] = split.panes.count == 1
                ? .tab(split.panes[0]) : .split(Split(id: split.id, axis: split.axis, panes: split.panes, fractions: split.fractions))
            return .tab(tab)
        }
    }

    mutating func removeTab(_ id: Tab.ID) { _ = take(id) }

    mutating func removeTabs(_ ids: Set<Tab.ID>) {
        for id in flatMap(\.tabs).map(\.id) where ids.contains(id) { removeTab(id) }
    }

    mutating func place(_ node: Node, folder: Folder.ID?, before: UUID?) -> Bool {
        if let folder {
            var placed = false
            let found = editFolder(folder) { placed = $0.children.place(node, folder: nil, before: before) }
            return found && placed
        }
        guard let before else {
            append(node)
            return true
        }
        return first { nodes, index in
            guard nodes[index].id == before else { return nil }
            nodes.insert(node, at: index)
            return true
        } ?? false
    }

    mutating func join(_ pane: Tab, to id: Tab.ID, axis: Split.Axis) -> Bool {
        first { nodes, index in
            switch nodes[index] {
            case .tab(let tab) where tab.id == id:
                nodes[index] = .split(Split(axis: axis, panes: [tab, pane]))
                return true
            case .split(let split):
                guard let at = split.panes.firstIndex(where: { $0.id == id }) else { return nil }
                var panes = split.panes
                panes.insert(pane, at: at + 1)
                nodes[index] = .split(Split(id: split.id, axis: split.axis, panes: panes))
                return true
            default: return nil
            }
        } ?? false
    }

    mutating func separate(_ id: Split.ID) -> Bool {
        first { nodes, index in
            guard case .split(let split) = nodes[index], split.id == id else { return nil }
            nodes.replaceSubrange(index...index, with: split.panes.map(Node.tab))
            return true
        } ?? false
    }
}

extension Node {
    mutating func editTabs(_ change: (inout Tab) -> Void) {
        switch self {
        case .tab(var tab):
            change(&tab)
            self = .tab(tab)
        case .folder(var folder):
            for index in folder.children.indices { folder.children[index].editTabs(change) }
            self = .folder(folder)
        case .split(var split):
            for index in split.panes.indices { change(&split.panes[index]) }
            self = .split(split)
        }
    }
}

extension Workspace {
    /// Still as `fresh()` made it, with nothing that points at its space, so an import may replace it.
    public var isUntouched: Bool {
        spaces.count == 1 && archive.isEmpty && spaces[0].pinned.isEmpty && spaces[0].today.isEmpty
            && profiles.allSatisfy(\.favorites.isEmpty) && routes.isEmpty && preferences.linkSpaceID == nil
    }

    /// Changes the split a tab is a pane of.
    public mutating func updateSplit(with id: Tab.ID, _ change: (inout Split) -> Void) {
        for index in spaces.indices where spaces[index].pinned.editSplit(with: id, change) || spaces[index].today.editSplit(with: id, change) { return }
    }
}

extension [Node] {
    mutating func editSplit(with id: Tab.ID, _ change: (inout Split) -> Void) -> Bool {
        first { nodes, index in
            guard case .split(var split) = nodes[index], split.panes.contains(where: { $0.id == id }) else { return nil }
            change(&split)
            nodes[index] = .split(split)
            return true
        } ?? false
    }
}
