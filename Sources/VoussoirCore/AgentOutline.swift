import Foundation

/// What can be used on a page, read from Chromium's accessibility tree: buttons, links and fields under their headings.
public struct AgentOutline: Sendable {
    struct Item: Equatable, Sendable {
        /// Chromium's number for the element. Nil for a heading, which only says where things are.
        var node: Int?
        var role: String
        var name: String
        var details: [String] = []
    }

    let items: [Item]

    /// `tree` is the answer to `Accessibility.getFullAXTree`.
    public init(tree: [[String: Any]]) {
        var nodes: [String: [String: Any]] = [:]
        for node in tree { if let id = node["nodeId"] as? String { nodes[id] = node } }
        var found: [Item] = []
        // Depth first is the page's order. Without a parent: the page itself.
        var waiting = tree.filter { $0["parentId"] == nil }.compactMap { $0["nodeId"] as? String }
        while let id = waiting.popLast() {
            guard let node = nodes.removeValue(forKey: id) else { continue }
            let children = node["childIds"] as? [String] ?? []
            let item = node["ignored"] as? Bool == true ? nil : Self.item(node)
            if let item { found.append(item) }
            if let item, item.role == "combobox" {
                // A closed menu's options are not on the page.
                let options = Self.options(under: children, in: nodes)
                if !options.isEmpty { found[found.count - 1].details.append("options: " + options.prefix(30).joined(separator: ", ") + (options.count > 30 ? ", …" : "")) }
                continue
            }
            waiting += children.reversed()
        }
        items = found
    }

    private static let used: Set = [
        "button", "link", "textbox", "searchbox", "combobox", "listbox", "option", "checkbox", "radio", "switch", "slider", "spinbutton",
        "menuitem", "menuitemcheckbox", "menuitemradio", "tab", "treeitem",
    ]

    private static func item(_ node: [String: Any]) -> Item? {
        let role = text(node["role"]), name = short(text(node["name"]), 120)
        if role == "heading" { return name.isEmpty ? nil : Item(role: role, name: name) }
        var properties: [String: String] = [:]
        for property in node["properties"] as? [[String: Any]] ?? [] { if let key = property["name"] as? String { properties[key] = text(property["value"]) } }
        func has(_ key: String) -> Bool { ["1", "true"].contains(properties[key]) }
        guard let number = node["backendDOMNodeId"] as? Int, role != "RootWebArea", used.contains(role) || has("focusable") else { return nil }
        var item = Item(node: number, role: role, name: name)
        let value = text(node["value"])
        // Chromium masks a password itself. How long it is stays out as well.
        if !value.isEmpty { item.details.append(value.allSatisfy { $0 == "•" } ? "filled in" : "\"\(short(value, 200))\"") }
        switch properties["checked"] {
        case "true", "1": item.details.append("checked")
        case "mixed": item.details.append("partly checked")
        case .some: item.details.append("not checked")
        case nil: break
        }
        if let expanded = properties["expanded"] { item.details.append(["1", "true"].contains(expanded) ? "open" : "closed") }
        for (key, word) in [("selected", "selected"), ("disabled", "disabled"), ("readonly", "read only"), ("required", "required"), ("focused", "has the focus")] where has(key) { item.details.append(word) }
        return item
    }

    private static func options(under ids: [String], in nodes: [String: [String: Any]]) -> [String] {
        ids.flatMap { id -> [String] in
            guard let node = nodes[id] else { return [] }
            return text(node["role"]) == "option" ? [short(text(node["name"]), 60)] : options(under: node["childIds"] as? [String] ?? [], in: nodes)
        }
    }

    private static func text(_ value: Any?) -> String { (value as? [String: Any])?["value"].map { "\($0)" } ?? "" }

    private static func short(_ text: String, _ length: Int) -> String {
        let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        return line.count > length ? line.prefix(length) + "…" : line
    }

    /// `document` goes into every id, so one from an earlier page is recognized. With a query, only what matches it, and no headings.
    public func text(document: String, query: String?, offset: Int, limit: Int = 200) -> String {
        let shown = query.map { query in items.filter { $0.node != nil && ("\($0.role) \($0.name)".localizedStandardContains(query)) } } ?? items
        guard !shown.isEmpty else { return query == nil ? "Nothing here can be clicked or filled in." : "Nothing here matches." }
        let part = shown.dropFirst(offset).prefix(limit), end = min(offset, shown.count) + part.count
        var lines = part.map { item in
            guard let node = item.node else { return "# \(item.name)" }
            return "[\(document)-\(node)] \(item.role)" + (item.name.isEmpty ? "" : " \"\(item.name)\"") + (item.details.isEmpty ? "" : ": " + item.details.joined(separator: ", "))
        }
        if end < shown.count { lines.append("\(shown.count - end) more. Go on with offset \(end).") }
        return lines.joined(separator: "\n")
    }
}
