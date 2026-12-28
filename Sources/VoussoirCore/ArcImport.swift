import CryptoKit
import Foundation

/// Reads Arc's sidebar files into a `Workspace`. It never writes to Arc's folder.
public enum ArcImport {
    public struct Result: Equatable, Sendable {
        public var workspace: Workspace
        public var summary: Summary
        /// Each tab's icon in Arc's folder, for the tabs that have an ID to find it by. The file may not exist.
        public var icons: [Tab.ID: String]
    }

    public struct Summary: Equatable, Sendable {
        /// `tabs` includes split panes and favorites.
        public var spaces, folders, tabs, splits, favorites: Int
        /// Reason to the number of things left out or changed.
        public var skipped: [String: Int]
    }

    public enum Failure: Error, Equatable {
        /// A profile whose name is not a folder name.
        case oddProfile(String)
        case notFound
        case unreadable(String)
        case noSpaces
    }

    private static let sidebarFile = "StorableSidebar.json"
    private static let localStateFile = "User Data/Local State"
    private static let linkRoutingFile = "StorableLinkRouting.json"
    private static let windowsFile = "StorableWindows.json"
    private static let systemProfile = "__ARC_SYSTEM_PROFILE"

    public static func load(from arcDirectory: URL) throws -> Result {
        func read(_ name: String) throws -> Data? {
            let file = arcDirectory.appending(path: name)
            guard FileManager.default.fileExists(atPath: file.path) else { return nil }
            do { return try Data(contentsOf: file) } catch { throw Failure.unreadable(name) }
        }
        guard let sidebar = try read(sidebarFile) else { throw Failure.notFound }
        return try decode(
            sidebar: sidebar, localState: read(localStateFile), linkRouting: read(linkRoutingFile),
            windows: read(windowsFile))
    }

    public static func decode(sidebar: Data, localState: Data?, linkRouting: Data?, windows: Data?) throws -> Result {
        guard let root = json(sidebar) else { throw Failure.unreadable(sidebarFile) }
        let containers = objects(value(root, "sidebar", "containers"))
        guard let container = containers.first(where: { $0["spaces"] != nil && $0["items"] != nil }) else {
            throw Failure.unreadable(sidebarFile)
        }

        var reader = Reader()
        for item in objects(container["items"]) {
            guard let id = item["id"] as? String else { reader.skip("item without an id"); continue }
            if reader.items[id] == nil { reader.items[id] = item } else { reader.skip("duplicate item id") }
        }

        var spaces: [Space] = []
        var spaceIDs: [String: Space.ID] = [:]
        for object in objects(container["spaces"]) {
            guard let arcID = object["id"] as? String, spaceIDs[arcID] == nil else {
                reader.skip("space without a unique id")
                continue
            }
            let space = reader.space(object)
            spaceIDs[arcID] = space.id
            spaces.append(space)
        }
        guard let first = spaces.first else { throw Failure.noSpaces }

        var favorites: [Profile.ID: [Tab]] = [:]
        for (profile, containerID) in pairs(container["topAppsContainerIDs"]) {
            let nodes = reader.roots(containerID, pinned: true)
            // Favorites are a flat list.
            for node in nodes {
                if case .tab = node {} else { reader.skip("group flattened in favorites") }
            }
            favorites[profileID(profile), default: []] += nodes.flatMap(\.tabs)
        }

        for (id, item) in reader.items where value(item, "data", "tab") != nil && !reader.seen.contains(id) {
            reader.skip("tab in no space")
        }

        let profiles = reader.profiles(localState, used: spaces.map(\.profileID) + favorites.keys, favorites: favorites)
        // They name folders, so none may lead anywhere else.
        if let odd = profiles.first(where: { ["", ".", ".."].contains($0.id) || $0.id.contains("/") }) { throw Failure.oddProfile(odd.id) }
        let routes = reader.routes(linkRouting, spaceIDs: spaceIDs)

        var activeSpaceID = first.id
        if let windows {
            if let state = json(windows) as? JSONObject {
                if let focused = state["lastFocusedSpaceID"] as? String, let id = spaceIDs[focused] { activeSpaceID = id }
            } else {
                reader.skip("unreadable \(windowsFile)")
            }
        }

        let workspace = Workspace(profiles: profiles, spaces: spaces, activeSpaceID: activeSpaceID, routes: routes)
        return Result(workspace: workspace, summary: summary(of: workspace, skipped: reader.skipped), icons: reader.icons)
    }

    private static func summary(of workspace: Workspace, skipped: [String: Int]) -> Summary {
        var folders = 0
        var splits = 0
        func count(_ nodes: [Node]) {
            for node in nodes {
                switch node {
                case .tab: break
                case .folder(let folder):
                    folders += 1
                    count(folder.children)
                case .split: splits += 1
                }
            }
        }
        for space in workspace.spaces { count(space.pinned + space.today) }
        let favorites = workspace.profiles.reduce(0) { $0 + $1.favorites.count }
        let sidebarTabs = workspace.spaces.flatMap { $0.pinned + $0.today }.flatMap(\.tabs).count
        return Summary(
            spaces: workspace.spaces.count, folders: folders, tabs: sidebarTabs + favorites, splits: splits,
            favorites: favorites, skipped: skipped)
    }

    private typealias JSONObject = [String: Any]

    private struct Reader {
        var items: [String: JSONObject] = [:]
        var seen: Set<String> = []
        var skipped: [String: Int] = [:]
        var icons: [Tab.ID: String] = [:]

        mutating func skip(_ reason: String) {
            skipped[reason, default: 0] += 1
        }

        /// Each item is used once, which also stops cycles.
        mutating func take(_ id: String) -> JSONObject? {
            guard let item = items[id] else {
                skip("missing item")
                return nil
            }
            guard seen.insert(id).inserted else {
                skip("item listed twice")
                return nil
            }
            return item
        }

        mutating func roots(_ containerID: Any, pinned: Bool) -> [Node] {
            guard let id = containerID as? String, let container = take(id) else { return [] }
            return children(of: container, pinned: pinned)
        }

        mutating func children(of item: JSONObject, pinned: Bool) -> [Node] {
            strings(item["childrenIds"]).compactMap { node($0, pinned: pinned) }
        }

        mutating func node(_ id: String, pinned: Bool) -> Node? {
            guard let item = take(id) else { return nil }
            let data = item["data"] as? JSONObject ?? [:]
            if data["tab"] != nil { return tab(item, pinned: pinned).map(Node.tab) }
            if data["list"] != nil {
                let name = item["title"] as? String ?? "Untitled"
                return .folder(Folder(id: uuid(item["id"]), name: name, children: children(of: item, pinned: pinned)))
            }
            if let view = data["splitView"] as? JSONObject { return split(item, view: view, pinned: pinned) }
            skip(data.keys.first ?? "item without a kind")
            return nil
        }

        mutating func tab(_ item: JSONObject, pinned: Bool) -> Tab? {
            let saved = value(item, "data", "tab") as? JSONObject ?? [:]
            guard let url = saved["savedURL"] as? String, !url.isEmpty else {
                skip("tab without a URL")
                return nil
            }
            let name = item["title"] as? String
            let id = uuid(item["id"])
            if let arcID = item["id"] as? String { icons[id] = iconFile(arcID) }
            return Tab(
                id: id, title: saved["savedTitle"] as? String ?? "", name: name == "" ? nil : name,
                url: url, home: pinned ? url : nil, createdAt: date(item["createdAt"]) ?? .now,
                lastActiveAt: date(saved["timeLastActiveAt"]))
        }

        mutating func split(_ item: JSONObject, view: JSONObject, pinned: Bool) -> Node? {
            var widths: [String: Double] = [:]
            for (id, width) in pairs(view["itemWidthFactors"]) {
                if let id = id as? String, let width = width as? Double { widths[id] = width }
            }
            var panes: [Tab] = []
            var given: [Double?] = []
            for id in strings(item["childrenIds"]) {
                guard let child = take(id) else { continue }
                guard value(child, "data", "tab") != nil else {
                    skip("non-tab in a split")
                    continue
                }
                guard let pane = tab(child, pinned: pinned) else { continue }
                panes.append(pane)
                given.append(widths[id])
            }
            if panes.count < 2 {
                if let only = panes.first { return .tab(only) }
                skip("split without panes")
                return nil
            }
            // Arc leaves out some widths; those panes share what is left.
            let known = given.compactMap { $0 }
            let rest = (1 - known.reduce(0, +)) / Double(max(given.count - known.count, 1))
            let axis: Split.Axis = view["layoutOrientation"] as? String == "vertical" ? .vertical : .horizontal
            return .split(Split(id: uuid(item["id"]), axis: axis, panes: panes, fractions: given.map { $0 ?? rest }))
        }

        mutating func space(_ object: JSONObject) -> Space {
            var pinned: [Node] = []
            var today: [Node] = []
            for (label, containerID) in pairs(object["containerIDs"]) {
                switch label as? String {
                case "pinned": pinned += roots(containerID, pinned: true)
                case "unpinned": today += roots(containerID, pinned: false)
                default: skip("unknown space section")
                }
            }
            return Space(
                id: uuid(object["id"]), name: object["title"] as? String ?? "Untitled",
                icon: icon(value(object, "customInfo", "iconType")),
                color: color(value(object, "customInfo", "windowTheme")),
                profileID: profileID(object["profile"]), pinned: pinned, today: today)
        }

        mutating func icon(_ type: Any?) -> Space.Icon? {
            guard let type = type as? JSONObject else { return nil }
            if let emoji = type["emoji_v2"] as? String, !emoji.isEmpty { return .emoji(emoji) }
            if let scalar = (type["emoji"] as? Int).flatMap({ UnicodeScalar($0) }) { return .emoji(String(scalar)) }
            if let name = type["icon"] as? String, let symbol = symbols[name] { return .symbol(symbol) }
            skip("unknown space icon")
            return nil
        }

        /// `used` are the profiles that need to exist even if Local State does not list them.
        mutating func profiles(_ localState: Data?, used: [Profile.ID], favorites: [Profile.ID: [Tab]]) -> [Profile] {
            var names: [Profile.ID: String] = [:]
            if let localState {
                if let cache = value(json(localState), "profile", "info_cache") as? JSONObject {
                    for (folder, info) in cache {
                        let name = value(info, "name") as? String ?? ""
                        if folder == systemProfile || name == systemProfile { continue }
                        names[folder] = name.isEmpty ? folder : name
                    }
                } else {
                    skip("unreadable Local State")
                }
            }
            for folder in used + [Profile.defaultID] where names[folder] == nil { names[folder] = folder }
            let others = names.keys.filter { $0 != Profile.defaultID }
                .sorted { $0.localizedStandardCompare($1) == .orderedAscending }
            return ([Profile.defaultID] + others).map {
                Profile(id: $0, name: names[$0] ?? $0, favorites: favorites[$0] ?? [])
            }
        }

        mutating func routes(_ linkRouting: Data?, spaceIDs: [String: Space.ID]) -> [LinkRoute] {
            guard let linkRouting else { return [] }
            guard let rules = value(json(linkRouting), "rules") as? [Any] else {
                skip("unreadable \(linkRoutingFile)")
                return []
            }
            return rules.compactMap { rule in
                let sources = value(rule, "sourceComponents") as? [Any] ?? []
                guard sources.count == 1 else {
                    skip("route without exactly one condition")
                    return nil
                }
                guard let match = match(value(sources[0], "componentType", "urlMatch")) else {
                    skip("route with an unknown match")
                    return nil
                }
                guard let arcID = value(rule, "destination", "space", "_0", "space", "_0") as? String,
                    let spaceID = spaceIDs[arcID]
                else {
                    skip("route to a missing space")
                    return nil
                }
                return LinkRoute(id: uuid(value(rule, "id")), match: match, spaceID: spaceID)
            }
        }

        private func match(_ urlMatch: Any?) -> LinkRoute.Match? {
            guard let kind = value(urlMatch, "_0") as? JSONObject, let text = value(urlMatch, "_1") as? String,
                !text.isEmpty
            else { return nil }
            if kind["contains"] != nil { return .contains(text) }
            if kind["equals"] != nil || kind["is"] != nil { return .equals(text) }
            return nil
        }
    }

    /// Arc's icon names to SF Symbols names available on macOS 15.0.
    private static let symbols = [
        "airplane": "airplane", "alarm": "alarm", "american-football": "football", "apps": "square.grid.2x2",
        "archive": "archivebox", "bag": "bag", "balloon": "balloon", "bandage": "bandage", "barbell": "dumbbell",
        "baseball": "baseball", "basket": "basket", "basketball": "basketball", "bed": "bed.double", "beer": "mug",
        "bicycle": "bicycle", "boat": "sailboat", "book": "book", "bookmark": "bookmark", "briefcase": "briefcase",
        "brush": "paintbrush", "bug": "ladybug", "build": "wrench.and.screwdriver", "bulb": "lightbulb", "bus": "bus",
        "business": "building.2", "cafe": "cup.and.saucer", "calculator": "plus.forwardslash.minus",
        "calendar": "calendar", "camera": "camera", "car": "car", "card": "creditcard", "cart": "cart",
        "chatbubble": "bubble.left", "chatbubbles": "bubble.left.and.bubble.right", "checkbox": "checkmark.square",
        "clipboard": "clipboard", "cloud": "cloud", "code": "chevron.left.forwardslash.chevron.right",
        "code-slash": "chevron.left.forwardslash.chevron.right", "cog": "gearshape", "color-palette": "paintpalette",
        "compass": "safari", "construct": "wrench.and.screwdriver", "cube": "cube", "desktop": "desktopcomputer",
        "diamond": "diamond", "document": "doc", "document-text": "doc.text", "ear": "ear", "earth": "globe",
        "extension-puzzle": "puzzlepiece.extension", "eye": "eye", "fast-food": "takeoutbag.and.cup.and.straw",
        "film": "film", "fish": "fish", "fitness": "figure.run", "flag": "flag", "flame": "flame", "flash": "bolt",
        "flask": "flask", "flower": "camera.macro", "folder": "folder", "football": "soccerball",
        "game-controller": "gamecontroller", "gift": "gift", "git-branch": "arrow.triangle.branch",
        "glasses": "eyeglasses", "globe": "globe", "grid": "square.grid.2x2", "hammer": "hammer",
        "happy": "face.smiling", "headset": "headphones", "heart": "heart", "home": "house", "image": "photo",
        "key": "key", "laptop": "laptopcomputer", "leaf": "leaf", "library": "books.vertical", "link": "link",
        "list": "list.bullet", "location": "location", "lock-closed": "lock", "mail": "envelope", "map": "map",
        "medkit": "cross.case", "megaphone": "megaphone", "mic": "mic", "moon": "moon", "musical-note": "music.note",
        "musical-notes": "music.note", "newspaper": "newspaper", "notifications": "bell", "paper-plane": "paperplane",
        "paw": "pawprint", "pencil": "pencil", "people": "person.2", "person": "person", "phone-portrait": "iphone",
        "pie-chart": "chart.pie", "pin": "pin", "planet": "globe.americas", "pricetag": "tag", "print": "printer",
        "radio": "radio", "receipt": "doc.plaintext", "ribbon": "rosette", "school": "graduationcap",
        "search": "magnifyingglass", "server": "server.rack", "settings": "gearshape", "shield": "shield",
        "shirt": "tshirt", "sparkles": "sparkles", "star": "star", "stats-chart": "chart.bar", "sunny": "sun.max",
        "terminal": "terminal", "thumbs-up": "hand.thumbsup", "ticket": "ticket", "time": "clock", "train": "tram",
        "trash": "trash", "trophy": "trophy", "tv": "tv", "umbrella": "umbrella", "videocam": "video",
        "wallet": "wallet.pass", "water": "drop", "wifi": "wifi", "wine": "wineglass",
    ]

    private static func color(_ theme: Any?) -> ThemeColor? {
        let color = value(theme, "background", "single", "_0", "style", "color", "_0")
        let rgb =
            value(color, "blendedSingleColor", "_0", "color")
            ?? (value(color, "blendedGradient", "_0", "baseColors") as? [Any])?.first
        guard let red = value(rgb, "red") as? Double, let green = value(rgb, "green") as? Double,
            let blue = value(rgb, "blue") as? Double
        else { return nil }
        // Arc stores extended sRGB, which can leave 0...1.
        func clamped(_ channel: Double) -> Double { min(max(channel, 0), 1) }
        return ThemeColor(red: clamped(red), green: clamped(green), blue: clamped(blue))
    }

    /// Arc's profile object, in spaces and favorites, to a Chromium profile folder.
    private static func profileID(_ profile: Any?) -> Profile.ID {
        guard value(profile, "custom") != nil else { return Profile.defaultID }
        // Without a name it is not the default profile either; the empty one stops the import.
        return value(profile, "custom", "_0", "directoryBasename") as? String ?? ""
    }

    /// Arc names a tab's icon file after the MD5 of the tab's ID.
    private static func iconFile(_ arcID: String) -> String {
        "SidebarItemsFaviconCache/" + Insecure.MD5.hash(data: Data(arcID.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// Some of Arc's IDs are names. Those give the same UUID on every import, so a second one finds them.
    private static func uuid(_ id: Any?) -> UUID {
        guard let id = id as? String else { return UUID() }
        if let uuid = UUID(uuidString: id) { return uuid }
        let hash = Array(SHA256.hash(data: Data(id.utf8)))
        return hash.withUnsafeBytes { NSUUID(uuidBytes: $0.bindMemory(to: UInt8.self).baseAddress) as UUID }
    }

    /// Arc counts seconds from 2001.
    private static func date(_ seconds: Any?) -> Date? {
        (seconds as? Double).map(Date.init(timeIntervalSinceReferenceDate:))
    }

    private static func json(_ data: Data) -> Any? {
        try? JSONSerialization.jsonObject(with: data)
    }

    private static func value(_ root: Any?, _ path: String...) -> Any? {
        path.reduce(root) { current, key in (current as? JSONObject)?[key] }
    }

    private static func objects(_ array: Any?) -> [JSONObject] {
        (array as? [Any])?.compactMap { $0 as? JSONObject } ?? []
    }

    private static func strings(_ array: Any?) -> [String] {
        (array as? [Any])?.compactMap { $0 as? String } ?? []
    }

    /// Arc writes dictionaries as flat arrays: key, value, key, value.
    private static func pairs(_ array: Any?) -> [(Any, Any)] {
        let flat = array as? [Any] ?? []
        return stride(from: 0, to: flat.count - 1, by: 2).map { (flat[$0], flat[$0 + 1]) }
    }
}
