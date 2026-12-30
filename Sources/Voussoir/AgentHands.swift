import AppKit
import VoussoirCore

/// What an agent sees and does on a page, through Chromium's DevTools. It works while the tab is out of sight, and nothing is
/// put into the page.
extension ChromiumPage {
    private struct Element { let node: Int, document: String, name: String, tag: String, type: String }
    /// Throws when the user has said stop. Asked right before every input, as each one takes the page some time.
    typealias Check = @MainActor () throws -> Void

    // MARK: Seeing

    func outline() async throws -> (AgentOutline, document: String) {
        let tree = try await devTools("Accessibility.getFullAXTree", [:])["nodes"] as? [[String: Any]] ?? []
        return (AgentOutline(tree: tree), try await document())
    }

    /// Different for every document, so an element's id can't mean something else on the next page.
    private func document() async throws -> String {
        let frame = (try await devTools("Page.getFrameTree", [:])["frameTree"] as? [String: Any])?["frame"] as? [String: Any]
        return (frame?["loaderId"] as? String ?? "").prefix(6).lowercased()
    }

    /// A JPEG of what is in view, with a pixel for each point of the page's view, as clicks are counted.
    func screenshot() async throws -> (image: Data, size: CGSize) {
        let encoded = try await devTools("Page.captureScreenshot", ["format": "png"])["data"] as? String
        let size = view.bounds.size
        guard let data = encoded.flatMap({ Data(base64Encoded: $0) }), let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: max(size.width, size.height),
              ] as CFDictionary),
              let jpeg = NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.75])
        else { throw AgentProblem("The page could not be drawn.") }
        return (jpeg, CGSize(width: image.width, height: image.height))
    }

    /// The part of the document that is in view.
    private func viewport() async throws -> CGRect {
        let view = try await devTools("Page.getLayoutMetrics", [:])["cssVisualViewport"] as? [String: Any]
        func number(_ key: String) -> Double { (view?[key] as? NSNumber)?.doubleValue ?? 0 }
        return CGRect(x: number("pageX"), y: number("pageY"), width: number("clientWidth"), height: number("clientHeight"))
    }

    // MARK: Doing

    /// While an agent works on it, the page behaves as the one in front: Chromium ignores clicks on a hidden page. It also
    /// can't open the file dialog, which is the user's.
    func startWork() async throws {
        _ = try await devTools("Emulation.setFocusEmulationEnabled", ["enabled": true])
        _ = try await devTools("Page.enable", [:])
        _ = try await devTools("Page.setInterceptFileChooserDialog", ["enabled": true])
    }

    func endWork() async {
        _ = try? await devTools("Page.setInterceptFileChooserDialog", ["enabled": false])
        _ = try? await devTools("Page.disable", [:])
        _ = try? await devTools("Emulation.setFocusEmulationEnabled", ["enabled": false])
    }

    /// Clicks, and returns what was clicked.
    func click(_ target: AgentTarget, check: Check) async throws -> String {
        guard case .element(let id) = target else {
            guard case .point(let x, let y) = target else { return "" }
            // The picture has the view's points. Chromium counts in the page's units, which zooming makes larger or smaller.
            let zoom = pow(1.2, browser.zoomLevel()), point = CGPoint(x: x / zoom, y: y / zoom)
            try await movePointer(to: point, check: check)
            guard let hit = await node(at: point, in: try await viewport()) else { throw AgentProblem("There is nothing to click at \(Int(x)), \(Int(y)).") }
            if try await describe(hit).tag == "SELECT" { throw Self.menuProblem }
            try await press(at: point, check: check)
            return "at \(Int(x)), \(Int(y))"
        }
        let element = try await element(id)
        if element.type == "file" { throw AgentProblem("That asks for a file, which only the user can choose.") }
        if element.tag == "SELECT" { throw Self.menuProblem }
        try await click(element, check: check)
        return element.name
    }

    private func click(_ element: Element, check: Check) async throws {
        try check()
        do { _ = try await devTools("DOM.scrollIntoViewIfNeeded", ["backendNodeId": element.node]) } catch { throw AgentProblem("\(element.name) is not visible on the page.") }
        var point = try await place(of: element)
        // The pointer can move the element, or bring up something that covers it.
        for _ in 0..<3 {
            try await movePointer(to: point, check: check)
            let now = try await place(of: element)
            if abs(now.x - point.x) < 1, abs(now.y - point.y) < 1 { return try await press(at: point, check: check) }
            point = now
        }
        throw AgentProblem("\(element.name) keeps moving.")
    }

    /// Its menu is a window of macOS, which would take the user's mouse and keyboard.
    private static let menuProblem = AgentProblem("That is a menu. Pick from it with type_in_tab and the option's text.")

    /// Finds the field that has the focus, and whether it takes text.
    private static let focused = """
        let field = (this.ownerDocument ?? document).activeElement
        while (field?.shadowRoot?.activeElement) field = field.shadowRoot.activeElement
        const others = /^(checkbox|radio|button|submit|reset|image|range|color|date|time|month|week|datetime-local)$/
        const takesText = !!field && (field.isContentEditable || field.tagName === 'IFRAME'
          || ['INPUT', 'TEXTAREA'].includes(field.tagName) && !field.readOnly && !field.disabled && !others.test(field.type))
        """

    /// Fills in a field and returns its name.
    func type(_ text: String, into id: String?, appends: Bool, submits: Bool, check: Check) async throws -> String {
        var name = "the field with the focus"
        if let id {
            let element = try await element(id)
            name = element.name
            if element.tag == "SELECT" {
                if submits { throw AgentProblem("submit is for fields. Pick from the menu without it, then click the form's button.") }
                try await pick(text, in: element, check: check)
                return name
            }
            if element.type == "file" { throw AgentProblem("That asks for a file, which only the user can choose.") }
            try check()
            do { _ = try await devTools("DOM.focus", ["backendNodeId": element.node]) } catch { try await click(element, check: check) }
        }
        guard try await hasFocus(id) else { throw AgentProblem("\(id == nil ? "Nothing that takes text has the focus" : "\(name) takes no text").") }
        // As ⌘A or ⌘↓ would, for whatever kind of field it is.
        try await key("", 0, command: appends ? "moveToEndOfDocument" : "selectAll", check: check)
        // The page hears every key, and can go to another field on one.
        guard try await hasFocus(id) else { throw AgentProblem("The page has moved the focus away from \(name). Nothing was typed.") }
        if text.isEmpty, !appends {
            try await press(.backspace, check: check)
        } else {
            try check()
            _ = try await devTools("Input.insertText", ["text": text])
        }
        if submits {
            guard try await hasFocus(id) else { throw AgentProblem("\(name) is filled in, but the page has moved the focus away from it. Enter was not pressed.") }
            try await press(.enter, check: check)
        }
        return name
    }

    /// Whether the element, or anything at all without one, has the focus and takes text.
    private func hasFocus(_ id: String?) async throws -> Bool {
        guard let id else { return try await evaluate("(function () { \(Self.focused); return takesText }).call(document)", asUser: false) as? Bool == true }
        // A disabled field leaves the focus where it was, in another one.
        return try await call("""
            function () {
              \(Self.focused)
              if (!takesText || field.isContentEditable && field.contains(this)) return takesText
              for (let node = field; node; node = node.parentNode ?? node.host) if (node === this) return true
              return false
            }
            """, on: try await element(id).node, with: "") as? Bool == true
    }

    func press(_ key: AgentKey, check: Check) async throws {
        let event = key.event
        if [.space, .up, .down].contains(key) {
            let tag = try await evaluate("(function () { \(Self.focused); return field?.tagName }).call(document)", asUser: false) as? String
            if tag == "SELECT" { throw Self.menuProblem }
        }
        try await self.key(event.key, event.number, text: event.text, command: event.command, isShifted: key == .backTab, check: check)
    }

    private func key(_ key: String, _ number: Int, text: String? = nil, command: String? = nil, isShifted: Bool = false, check: Check) async throws {
        var event: [String: Any] = ["type": text == nil ? "rawKeyDown" : "keyDown", "key": key, "code": key == " " ? "Space" : key, "windowsVirtualKeyCode": number, "modifiers": isShifted ? 8 : 0]
        event["text"] = text
        event["commands"] = command.map { [$0] }
        try check()
        _ = try await devTools("Input.dispatchKeyEvent", event)
        // Whatever the user says meanwhile, the key does not stay down.
        event["type"] = "keyUp"
        event["text"] = nil
        event["commands"] = nil
        _ = try await devTools("Input.dispatchKeyEvent", event)
    }

    private func movePointer(to point: CGPoint, check: Check) async throws {
        try check()
        _ = try await devTools("Input.dispatchMouseEvent", ["type": "mouseMoved", "x": point.x, "y": point.y, "button": "none", "buttons": 0])
    }

    private func press(at point: CGPoint, check: Check) async throws {
        try check()
        // The button does not stay down either.
        for (type, buttons) in [("mousePressed", 1), ("mouseReleased", 0)] {
            _ = try await devTools("Input.dispatchMouseEvent", ["type": type, "x": point.x, "y": point.y, "button": "left", "buttons": buttons, "clickCount": 1])
        }
    }

    // MARK: Elements

    private func element(_ id: String) async throws -> Element {
        let parts = id.split(separator: "-")
        guard parts.count == 2, let node = Int(parts[1]) else { throw AgentProblem("element has to be an id from inspect_tab.") }
        guard String(parts[0]) == (try await document()) else { throw AgentProblem("That was on an earlier page. Inspect the tab again.") }
        let (tag, type) = try await describe(node)
        return Element(node: node, document: String(parts[0]), name: await name(of: node), tag: tag, type: type)
    }

    private func describe(_ node: Int) async throws -> (tag: String, type: String) {
        guard let description = try? await devTools("DOM.describeNode", ["backendNodeId": node])["node"] as? [String: Any] else { throw AgentProblem("That is no longer on the page. Inspect the tab again.") }
        let attributes = description["attributes"] as? [String] ?? []
        let tag = description["nodeName"] as? String ?? ""
        return (tag, tag == "INPUT" ? zip(attributes, attributes.dropFirst()).first { $0.0 == "type" }?.1.lowercased() ?? "" : "")
    }

    /// What lies at a point of the view. Chromium asks for it in the document's units, not those of what is in view.
    private func node(at point: CGPoint, in view: CGRect) async -> Int? {
        (try? await devTools("DOM.getNodeForLocation", ["x": Int(point.x + view.minX), "y": Int(point.y + view.minY)]))?["backendNodeId"] as? Int
    }

    private func name(of node: Int) async -> String {
        let found = (try? await devTools("Accessibility.getPartialAXTree", ["backendNodeId": node, "fetchRelatives": false]))?["nodes"] as? [[String: Any]]
        func text(_ key: String) -> String { ((found?.first?[key] as? [String: Any])?["value"] as? String ?? "").split(whereSeparator: \.isWhitespace).joined(separator: " ") }
        let name = text("name"), role = text("role")
        return name.isEmpty ? (role.isEmpty || role == "none" ? "something without a name" : "a \(role)") : "“\(name.prefix(60))”"
    }

    /// Where to click an element: in the middle of it, if that is really the element.
    private func place(of element: Element) async throws -> CGPoint {
        guard try await document() == element.document else { throw AgentProblem("The page has changed. Inspect the tab again.") }
        let view = try await viewport()
        let quads = (try? await devTools("DOM.getContentQuads", ["backendNodeId": element.node]))?["quads"] as? [[Double]] ?? []
        let shown = quads.lazy.compactMap { quad -> CGRect? in
            guard quad.count == 8 else { return nil }
            let x = [quad[0], quad[2], quad[4], quad[6]], y = [quad[1], quad[3], quad[5], quad[7]]
            let box = CGRect(x: x.min()!, y: y.min()!, width: x.max()! - x.min()!, height: y.max()! - y.min()!).intersection(CGRect(origin: .zero, size: view.size))
            return box.width >= 1 && box.height >= 1 ? box : nil
        }.first
        guard let shown else { throw AgentProblem("\(element.name) is not visible on the page.") }
        let point = CGPoint(x: shown.midX, y: shown.midY)
        guard let hit = await node(at: point, in: view) else { throw AgentProblem("\(element.name) can't be reached with a click.") }
        if hit != element.node {
            // Something inside it, or the label of a field that the page draws itself.
            let isPart = try await call("""
                function (hit) {
                  for (let node = hit; node; node = node.parentNode ?? node.host) if (node === this || node.control === this) return true
                  return false
                }
                """, on: element.node, with: hit) as? Bool
            guard isPart == true else { throw AgentProblem("\(element.name) is covered by \(await name(of: hit)). Take a picture of the tab to see what is in the way.") }
        }
        return point
    }

    private func pick(_ text: String, in menu: Element, check: Check) async throws {
        let others = try await call("""
            function (text) {
              const wanted = text.trim().toLowerCase(), options = [...this.options]
              const option = options.find(option => !option.disabled && [option.label.trim().toLowerCase(), option.value.toLowerCase()].includes(wanted))
              if (!option) return options.slice(0, 50).map(option => option.label.trim()).join(', ')
              option.selected = true
              for (const type of ['input', 'change']) this.dispatchEvent(new Event(type, { bubbles: true }))
              return null
            }
            """, on: menu.node, with: text, check: check) as? String
        if let others { throw AgentProblem("\(menu.name) has no option “\(text)”. It has: \(others)") }
    }

    /// Calls a function of ours with an element as `this`. One that changes the page needs a check.
    private func call(_ function: String, on node: Int, with argument: Any, check: Check = {}) async throws -> Any? {
        func object(_ node: Int) async throws -> String? {
            (try await devTools("DOM.resolveNode", ["backendNodeId": node, "objectGroup": "agent"])["object"] as? [String: Any])?["objectId"] as? String
        }
        guard let this = try await object(node) else { throw AgentProblem("That is no longer on the page. Inspect the tab again.") }
        let value: [String: Any] = if let node = argument as? Int { ["objectId": try await object(node) ?? ""] } else { ["value": argument] }
        try check()
        let answer = try await devTools("Runtime.callFunctionOn", ["objectId": this, "functionDeclaration": function, "arguments": [value], "returnByValue": true, "userGesture": true])
        _ = try? await devTools("Runtime.releaseObjectGroup", ["objectGroup": "agent"])
        return (answer["result"] as? [String: Any])?["value"]
    }
}
