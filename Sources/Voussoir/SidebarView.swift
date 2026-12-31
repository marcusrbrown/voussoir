import SwiftUI
import UniformTypeIdentifiers
import VoussoirCore

/// SwiftUI has a `Tab` too.
typealias Tab = VoussoirCore.Tab

extension ThemeColor {
    var color: Color { Color(.sRGB, red: red, green: green, blue: blue) }
}

extension UTType {
    nonisolated static let sidebarItem = UTType(exportedAs: "dev.mrbro.voussoir.sidebar-item")
}

struct SidebarItem: Codable, Transferable {
    let id: UUID
    static var transferRepresentation: some TransferRepresentation { CodableRepresentation(contentType: .sidebarItem) }
}

struct SidebarView: View {
    @Bindable var model: BrowserModel

    private var space: Space { model.workspace.activeSpace }

    var body: some View {
        VStack(spacing: 0) {
            Toolbar(model: model)
            AddressPill(model: model)
            if !model.workspace.activeFavorites.isEmpty { FavoritesGrid(model: model) }
            SpaceTitle(model: model, space: space)
            ScrollView {
                LazyVStack(spacing: 2) {
                    Rows(model: model, nodes: space.pinned, section: .pinned(space.id))
                    DropTail(model: model, section: .pinned(space.id))
                    TodayHeader(model: model)
                    NewTabRow { model.commandBar = .newTab }
                    Rows(model: model, nodes: space.today, section: .today(space.id))
                    DropTail(model: model, section: .today(space.id)).frame(minHeight: 60)
                }
                .padding(.horizontal, 8)
            }
            .scrollIndicators(.never)
            .id(space.id)
            if let updater = model.session.updater, updater.isReady { UpdateRow(updater: updater) }
            SpaceSwitcher(model: model)
        }
        .font(.system(size: 13))
        .environment(\.showsTips, model.workspace.preferences.showsTips)
    }
}

// MARK: Top

private struct Toolbar: View {
    let model: BrowserModel

    var body: some View {
        HStack(spacing: 2) {
            Spacer()
            if !model.isPrivate { ExtensionsButton(model: model) }
            IconButton("sidebar.left", help: model.isSidebarVisible ? "Hide Sidebar (⌘S)" : "Keep Sidebar Open (⌘S)") { model.isSidebarVisible.toggle() }
            IconButton("arrow.left", help: "Back (⌘[)") { model.frontPage?.goBack() }
                .disabled(model.frontPage?.canGoBack != true)
            IconButton("arrow.right", help: "Forward (⌘])") { model.frontPage?.goForward() }
                .disabled(model.frontPage?.canGoForward != true)
            if model.frontPage?.isLoading == true {
                IconButton("xmark", help: "Stop") { model.frontPage?.stop() }
            } else {
                IconButton("arrow.clockwise", help: "Reload (⌘R)") { model.frontPage?.reload() }
                    .disabled(model.frontPage == nil)
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 44)
    }
}

private struct ExtensionsButton: View {
    let model: BrowserModel
    @State private var isShowing = false
    @State private var frame = CGRect.zero

    var body: some View {
        IconButton("puzzlepiece.extension", help: "Extensions") { isShowing = true }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame = $0 }
            .popover(isPresented: $isShowing) { list }
    }

    private var list: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(model.extensions.installed[model.workspace.activeSpace.profileID, default: []].filter(\.isEnabled)) { item in
                Button { press(item) } label: {
                    HStack(spacing: 8) {
                        if let icon = item.icon.flatMap(NSImage.init(contentsOf:)) {
                            Image(nsImage: icon).resizable().frame(width: 18, height: 18)
                        } else {
                            Image(systemName: "puzzlepiece.extension").frame(width: 18)
                        }
                        Text(item.name).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .frame(height: 28)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .disabled(!item.hasAction || !(model.frontPage is ChromiumPage))
            }
            Divider().padding(.vertical, 4)
            Toggle("Block ads with uBlock Origin", isOn: Binding { model.workspace.blocksAds } set: { model.setBlocksAds($0) })
            if let problem = model.extensions.blockerProblem, model.workspace.blocksAds {
                Text(problem).font(.caption).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            Button("Manage Extensions") { open("chrome://extensions") }.buttonStyle(.link)
            Button("Chrome Web Store") { open("https://chromewebstore.google.com/category/extensions") }.buttonStyle(.link)
        }
        .padding(12)
        .frame(width: 260, alignment: .leading)
    }

    private func open(_ url: String) {
        isShowing = false
        model.open(url)
    }

    private func press(_ item: InstalledExtension) {
        isShowing = false
        guard let page = model.frontPage as? ChromiumPage, let window = page.view.window, let content = window.contentView else { return }
        // SwiftUI's global space starts at the top left of the window's content.
        let anchor = window.convertPoint(toScreen: NSPoint(x: frame.minX, y: content.bounds.height - frame.maxY - 4))
        Task {
            do { try await model.extensions.press(item.id, on: page, anchor: anchor) } catch {
                NSLog("Voussoir: %@'s button did not work: %@", item.name, "\(error)")
            }
        }
    }
}

private struct AddressPill: View {
    let model: BrowserModel

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var url: URL? { model.frontPage.flatMap { URL(string: $0.url) } }
    private var host: String? { url.map { $0.host()?.replacing(/^www\./, with: "") ?? $0.absoluteString } }

    /// What the pill shows, in words.
    private var spoken: String {
        guard let host else { return "None" }
        return [host, url?.scheme == "http" ? "not encrypted" : nil, model.frontPage is WebKitPage ? "in Safari's engine" : nil, model.frontPage?.isLoading == true ? "loading" : nil]
            .compactMap { $0 }.joined(separator: ", ")
    }

    var body: some View {
        Button { model.commandBar = model.frontPage == nil ? .newTab : .editAddress } label: {
            HStack(spacing: 6) {
                if url?.scheme == "http" {
                    Image(systemName: "lock.open").foregroundStyle(.orange).tip("This page is not encrypted")
                }
                if model.frontPage is WebKitPage {
                    Image(systemName: "safari").foregroundStyle(.secondary)
                        .tip("This site plays in Safari's engine. It has its own logins, and extensions don't run here.")
                }
                Text(host ?? "Search or enter an address")
                    .foregroundStyle(url == nil ? .secondary : .primary)
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .frame(height: 34)
            .surface(0.08, radius: 9)
            .overlay(alignment: .bottomLeading) {
                if let page = model.frontPage, page.isLoading {
                    GeometryReader { box in
                        Capsule().fill(.primary.opacity(0.5))
                            .frame(width: max(box.size.width * page.progress, 12), height: 2)
                            .frame(maxHeight: .infinity, alignment: .bottom)
                    }
                    .padding(.horizontal, 9)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: page.progress)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Address")
        .accessibilityValue(spoken)
        .padding(.horizontal, 8)
        .padding(.bottom, 8)
    }
}

private struct FavoritesGrid: View {
    let model: BrowserModel

    var body: some View {
        let section = Workspace.Section.favorites(model.workspace.activeSpace.profileID)
        let favorites = model.workspace.activeFavorites
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: min(favorites.count, 4)), spacing: 6) {
            ForEach(favorites) { tab in
                let isSelected = model.workspace.activeSpace.selectedTabID == tab.id
                Button { model.select(tab.id) } label: {
                    Favicon(model: model, tab: tab, size: 18)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .surface(isSelected ? 0.2 : 0.08, radius: 10, isSelected: isSelected)
                        .overlay(alignment: .topTrailing) { AgentMark(model: model, tab: tab).font(.caption).padding(5) }
                        .overlay(alignment: .bottomTrailing) { GlanceMark(model: model, tab: tab).font(.caption).padding(5) }
                }
                .buttonStyle(.plain)
                .tip(tab)
                .accessibilityLabel(tab.displayName)
                .accessibilityValue(model.state(of: tab))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
                .accessibilityActions { ShiftActions(model: model, id: tab.id) }
                .contextMenu { TabMenu(model: model, tab: tab) }
                .draggable(SidebarItem(id: tab.id))
                .modifier(DropBefore(model: model, id: tab.id, section: section, edge: .leading))
            }
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 8)
    }
}

private struct SpaceTitle: View {
    let model: BrowserModel
    let space: Space

    var body: some View {
        HStack(spacing: 6) {
            SpaceIcon(space: space).accessibilityHidden(true)
            if model.renaming == space.id {
                RenameField(name: space.name) { name in
                    var space = space
                    if !name.isEmpty { space.name = name }
                    model.updateSpace(space)
                    model.renaming = nil
                }
            } else {
                Text(space.name).fontWeight(.semibold).lineLimit(1).accessibilityAddTraits(.isHeader)
            }
            Spacer()
            if !model.isPrivate { options }
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 16)
        .frame(height: 30)
    }

    private var options: some View {
        Menu {
            Button("New Folder") { model.addFolder() }
            Button("Rename Space…") { model.renaming = space.id }
            Divider()
            Button("Delete Space", role: .destructive) { model.deleteSpace(space.id) }
                .disabled(model.workspace.spaces.count < 2)
        } label: {
            Image(systemName: "ellipsis")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("Space options")
    }
}

// MARK: Rows

private struct Rows: View {
    let model: BrowserModel
    let nodes: [Node]
    let section: Workspace.Section
    var folder: Folder.ID?
    var depth = 0

    var body: some View {
        ForEach(nodes) { node in
            switch node {
            case .tab(let tab): TabRow(model: model, tab: tab, section: section, folder: folder, depth: depth)
            case .split(let split): SplitRow(model: model, split: split, section: section, folder: folder, depth: depth)
            case .folder(let item):
                FolderRow(model: model, folder: item, section: section, parent: folder, depth: depth)
                if item.isExpanded {
                    AnyView(Rows(model: model, nodes: item.children, section: section, folder: item.id, depth: depth + 1))
                }
            }
        }
    }
}

/// Says that an agent has used the tab since the user last went to it.
private struct AgentMark: View {
    let model: BrowserModel
    let tab: Tab

    var body: some View {
        if let note = model.agentNote(on: tab.id) {
            let isWorking = model.session.agentWork[tab.id] != nil
            // Two shapes, as not everyone can tell the colors apart.
            Image(systemName: isWorking ? "cursorarrow.rays" : "sparkles").foregroundStyle(isWorking ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary)).tip(note)
        }
    }
}

/// Says that a link is open over the tab's page.
private struct GlanceMark: View {
    let model: BrowserModel
    let tab: Tab

    var body: some View {
        if let note = model.glanceNote(on: tab.id) { Image(systemName: "rectangle.on.rectangle").foregroundStyle(.secondary).tip(note) }
    }
}

private struct TabRow: View {
    let model: BrowserModel
    let tab: Tab
    let section: Workspace.Section
    let folder: Folder.ID?
    let depth: Int
    @State private var isHovered = false

    private var isPinned: Bool { tab.home != nil }
    private var page: Page? { model.pages[tab.id] }
    /// A pinned tab that is not loaded has nothing to close.
    private var canClose: Bool { !isPinned || page != nil }

    var body: some View {
        let isSelected = model.workspace.activeSpace.selectedTabID == tab.id
        HStack(spacing: 8) {
            Favicon(model: model, tab: tab, size: 16)
            if model.renaming == tab.id {
                RenameField(name: tab.displayName) {
                    model.rename(tab.id, to: $0)
                    model.renaming = nil
                }
            } else {
                Text(tab.displayName).lineLimit(1).opacity(isPinned && page == nil ? 0.75 : 1)
            }
            Spacer(minLength: 0)
            GlanceMark(model: model, tab: tab)
            AgentMark(model: model, tab: tab)
            if model.isAudible(tab.id) { Image(systemName: "speaker.wave.2").foregroundStyle(.secondary) }
            if isHovered, canClose {
                IconButton(isPinned ? "minus" : "xmark", help: isPinned ? "Unload Tab" : "Close Tab (⌘W)", size: 24) { model.close(tab.id) }
            }
        }
        .modifier(RowStyle(isSelected: isSelected, isHovered: isHovered, depth: depth))
        .onHover { isHovered = $0 }
        .activates(isOff: model.renaming == tab.id) { model.select(tab.id) }
        .tip(tab)
        .accessibilityLabel(tab.displayName)
        .accessibilityValue(model.state(of: tab))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityActions {
            if canClose { Button(isPinned ? "Unload Tab" : "Close Tab") { model.close(tab.id) } }
            ShiftActions(model: model, id: tab.id)
        }
        .contextMenu { TabMenu(model: model, tab: tab) }
        .draggable(SidebarItem(id: tab.id))
        .modifier(DropBefore(model: model, id: tab.id, section: section, folder: folder))
    }
}

private struct SplitRow: View {
    let model: BrowserModel
    let split: Split
    let section: Workspace.Section
    let folder: Folder.ID?
    let depth: Int
    @State private var isHovered = false

    var body: some View {
        let selected = model.workspace.activeSpace.selectedTabID
        HStack(spacing: 4) {
            ForEach(split.panes) { tab in
                HStack(spacing: 6) {
                    Favicon(model: model, tab: tab, size: 16)
                    Text(tab.displayName).lineLimit(1)
                    Spacer(minLength: 0)
                    GlanceMark(model: model, tab: tab)
                    AgentMark(model: model, tab: tab)
                }
                .padding(.horizontal, 6)
                .frame(height: 24)
                .surface(tab.id == selected ? 0.14 : 0.05, radius: 6, isSelected: tab.id == selected)
                .contentShape(.rect)
                .activates { model.select(tab.id) }
                .tip(tab)
                .accessibilityLabel(tab.displayName)
                .accessibilityValue(["Split View", model.state(of: tab)].filter { !$0.isEmpty }.joined(separator: ", "))
                .accessibilityAddTraits(tab.id == selected ? .isSelected : [])
                .accessibilityActions { ShiftActions(model: model, id: split.id) }
                .contextMenu { TabMenu(model: model, tab: tab) }
            }
        }
        .modifier(RowStyle(isSelected: split.panes.contains { $0.id == selected }, isHovered: isHovered, depth: depth, inset: 4))
        .onHover { isHovered = $0 }
        .draggable(SidebarItem(id: split.id))
        .modifier(DropBefore(model: model, id: split.id, section: section, folder: folder))
    }
}

private struct FolderRow: View {
    let model: BrowserModel
    let folder: Folder
    let section: Workspace.Section
    let parent: Folder.ID?
    let depth: Int
    @State private var isHovered = false
    @State private var isTargeted = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: folder.isExpanded ? "folder" : "folder.fill").frame(width: 16).foregroundStyle(.secondary)
            if model.renaming == folder.id {
                RenameField(name: folder.name) {
                    model.renameFolder(folder.id, to: $0)
                    model.renaming = nil
                }
            } else {
                Text(folder.name).lineLimit(1)
            }
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(.secondary)
                .rotationEffect(.degrees(folder.isExpanded ? 90 : 0))
        }
        .modifier(RowStyle(isSelected: isTargeted, isHovered: isHovered, depth: depth))
        .onHover { isHovered = $0 }
        .activates(isOff: model.renaming == folder.id) { withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) { model.toggleFolder(folder.id) } }
        .accessibilityLabel(folder.name)
        .accessibilityValue(folder.isExpanded ? "Folder, expanded" : "Folder, collapsed")
        .accessibilityActions { ShiftActions(model: model, id: folder.id) }
        .contextMenu {
            Button("Rename…") { model.renaming = folder.id }
            Button("Delete Folder and Its Tabs", role: .destructive) { model.delete(folder.id) }
        }
        .draggable(SidebarItem(id: folder.id))
        .dropDestination(for: SidebarItem.self) { items, _ in
            items.first.map { model.move($0.id, to: section, folder: folder.id) } ?? false
        } isTargeted: { isTargeted = $0 }
    }
}

/// For what the mouse does by dragging.
private struct ShiftActions: View {
    let model: BrowserModel
    let id: UUID

    var body: some View {
        Button("Move Up") { model.shift(id, by: -1) }
        Button("Move Down") { model.shift(id, by: 1) }
    }
}

private struct RowStyle: ViewModifier {
    let isSelected: Bool
    let isHovered: Bool
    let depth: Int
    var inset: CGFloat = 8

    func body(content: Content) -> some View {
        content
            .padding(.leading, inset + CGFloat(depth) * 14)
            .padding(.trailing, inset == 8 ? 6 : inset)
            .frame(height: 32)
            .frame(maxWidth: .infinity)
            .surface(isSelected ? 0.16 : isHovered ? 0.07 : 0, radius: 8, isSelected: isSelected)
            .contentShape(.rect)
    }
}

/// Drops a dragged row above this one.
private struct DropBefore: ViewModifier {
    let model: BrowserModel
    let id: UUID
    let section: Workspace.Section
    var folder: Folder.ID?
    var edge: Alignment = .top
    @State private var isTargeted = false

    func body(content: Content) -> some View {
        content
            .overlay(alignment: edge) {
                if isTargeted {
                    Capsule().fill(Color.accentColor)
                        .frame(width: edge == .leading ? 3 : nil, height: edge == .leading ? nil : 3)
                }
            }
            .dropDestination(for: SidebarItem.self) { items, _ in
                items.first.map { model.move($0.id, to: section, folder: folder, before: id) } ?? false
            } isTargeted: { isTargeted = $0 }
    }
}

/// The space after a section's last row, where a drop goes last.
private struct DropTail: View {
    let model: BrowserModel
    let section: Workspace.Section
    @State private var isTargeted = false

    var body: some View {
        Color.clear
            .frame(height: 10)
            .frame(maxWidth: .infinity)
            .contentShape(.rect)
            .overlay(alignment: .top) { if isTargeted { Capsule().fill(Color.accentColor).frame(height: 3) } }
            .dropDestination(for: SidebarItem.self) { items, _ in
                items.first.map { model.move($0.id, to: section) } ?? false
            } isTargeted: { isTargeted = $0 }
    }
}

private struct TodayHeader: View {
    let model: BrowserModel

    var body: some View {
        HStack(spacing: 8) {
            Rectangle().fill(.primary.opacity(0.12)).frame(height: 1)
                .accessibilityElement().accessibilityLabel("Today").accessibilityAddTraits(.isHeader)
            if model.workspace.activeSpace.today.count > 1 {
                Button("Clear") { model.clearToday() }
                    .buttonStyle(.plain)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .tip("Archive the tabs below, except the one that is open")
                    .accessibilityLabel("Clear Today")
            }
        }
        .padding(.horizontal, 8)
        .frame(height: 20)
    }
}

private struct NewTabRow: View {
    let action: () -> Void
    @State private var isHovered = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "plus").frame(width: 16)
            Text("New Tab")
            Spacer()
        }
        .foregroundStyle(.secondary)
        .modifier(RowStyle(isSelected: false, isHovered: isHovered, depth: 0))
        .onHover { isHovered = $0 }
        .activates(action)
        .accessibilityLabel("New Tab")
    }
}

private struct TabMenu: View {
    let model: BrowserModel
    let tab: Tab

    var body: some View {
        let section = model.workspace.section(of: tab.id)
        let split = model.workspace.split(with: tab.id)
        let isFavorite = if case .favorites = section { true } else { false }
        let folders = model.workspace.activeSpace.pinned.folders
        Button("Copy Link") { copyToPasteboard(tab.url) }
        // Only a tab with a row of its own has a field to type in.
        if split == nil, !isFavorite { Button("Rename…") { model.renaming = tab.id } }
        Divider()
        Button(tab.home == nil ? "Pin Tab" : "Move to Today") { model.togglePin(tab.id) }
        if !isFavorite { Button("Add to Favorites") { model.addToFavorites(tab.id) } }
        if let split {
            Button("Separate Split") { model.separate(split.id) }
        } else if let selected = model.selectedTab, selected.id != tab.id {
            Button("Open Beside “\(selected.displayName)”") { model.split(with: tab.id) }
        }
        if !folders.isEmpty {
            Menu("Move to Folder") {
                ForEach(folders) { folder in Button(folder.name) { model.move(split?.id ?? tab.id, to: .pinned(model.workspace.activeSpaceID), folder: folder.id) } }
            }
        }
        Menu("Move to Space") {
            ForEach(model.workspace.spaces) { space in
                Button(space.name) {
                    model.move(split?.id ?? tab.id, to: tab.home == nil ? .today(space.id) : .pinned(space.id))
                }
            }
        }
        Divider()
        if tab.home == nil {
            Button("Close Tab") { model.close(tab.id) }
        } else {
            Button("Delete Tab", role: .destructive) { model.delete(tab.id) }
        }
    }
}

func copyToPasteboard(_ text: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(text, forType: .string)
}

// MARK: Bottom

private struct UpdateRow: View {
    let updater: Updater

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.down.app").foregroundStyle(.secondary)
            Text("Update ready").lineLimit(1)
            Spacer(minLength: 4)
            Button("Restart") { updater.restart() }.controlSize(.small).accessibilityLabel("Restart to Update")
        }
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .frame(height: 34)
        .surface(0.08, radius: 9)
        .padding(.horizontal, 8)
        .tip("Voussoir installs it when you restart or quit")
    }
}

private struct SpaceSwitcher: View {
    let model: BrowserModel
    @State private var isAdding = false
    @State private var isShowingDownloads = false
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        HStack(spacing: 2) {
            IconButton("arrow.down.circle", help: "Downloads") { isShowingDownloads = true }
                .popover(isPresented: $isShowingDownloads) { DownloadsList(model: model) }
            Spacer(minLength: 4)
            if !model.isPrivate { spaces }
        }
        .padding(.horizontal, 8)
        .frame(height: 40)
    }

    @ViewBuilder private var spaces: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 2) {
                ForEach(model.workspace.spaces) { space in
                    let isActive = space.id == model.workspace.activeSpaceID
                    Button { model.show(space.id) } label: {
                        SpaceIcon(space: space)
                            .frame(width: 24, height: 28)
                            .opacity(isActive ? 1 : contrast == .increased ? 0.8 : 0.45)
                            .saturation(isActive ? 1 : 0.3)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .tip(space.name)
                    .accessibilityLabel(space.name)
                    .accessibilityAddTraits(isActive ? .isSelected : [])
                    .dropDestination(for: SidebarItem.self) { items, _ in
                        guard let id = items.first?.id else { return false }
                        let isPinned = if case .today = model.workspace.section(of: id) { false } else { true }
                        return model.move(id, to: isPinned ? .pinned(space.id) : .today(space.id))
                    }
                }
            }
        }
        .scrollIndicators(.never)
        .scrollBounceBehavior(.basedOnSize)
        .fixedSize(horizontal: model.workspace.spaces.count < 7, vertical: true)
        Spacer(minLength: 4)
        IconButton("plus", help: "New Space") { isAdding = true }
            .popover(isPresented: $isAdding) { NewSpaceForm(model: model) { isAdding = false } }
    }
}

struct DownloadsList: View {
    let model: BrowserModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.downloads.items.isEmpty {
                Text("No downloads yet").foregroundStyle(.secondary)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(model.downloads.items) { DownloadRow(model: model, download: $0) }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: 360)
                .fixedSize(horizontal: false, vertical: true)
                Button("Clear List") { model.downloads.removeEnded() }
                    .controlSize(.small)
                    .disabled(model.downloads.items.allSatisfy(\.isRunning))
            }
        }
        .padding(12)
        .frame(width: 280, alignment: .leading)
    }
}

private struct DownloadRow: View {
    let model: BrowserModel
    let download: Download

    var body: some View {
        let isThere = download.state == .done && FileManager.default.fileExists(atPath: download.file.path), name = download.file.lastPathComponent
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(name).lineLimit(1).truncationMode(.middle)
                switch download.state {
                case .running(let fraction): ProgressView(value: fraction).controlSize(.small).accessibilityLabel("Downloading \(name)")
                case .done: Text(isThere ? "Done" : "Moved or deleted").font(.caption).foregroundStyle(.secondary)
                case .failed: Text("Did not finish").font(.caption).foregroundStyle(.red)
                }
            }
            Spacer()
            if isThere {
                IconButton("magnifyingglass", help: "Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([download.file]) }
                    .accessibilityLabel("Show \(name) in Finder")
            }
            if download.state == .failed, model.canRetry(download) {
                IconButton("arrow.clockwise", help: "Try Again") { model.retry(download) }
                    .accessibilityLabel("Try \(name) Again")
            }
        }
    }
}

private struct NewSpaceForm: View {
    let model: BrowserModel
    let done: () -> Void
    @State private var name = ""
    @State private var emoji = ""
    /// Nil makes a new profile.
    @State private var profileID: Profile.ID?

    init(model: BrowserModel, done: @escaping () -> Void) {
        self.model = model
        self.done = done
        _profileID = State(initialValue: model.workspace.activeSpace.profileID)
    }

    var body: some View {
        Form {
            TextField("Name", text: $name)
            TextField("Emoji", text: $emoji)
            Picker("Profile", selection: $profileID) {
                ForEach(model.workspace.profiles) { Text($0.name).tag(Optional($0.id)) }
                Divider()
                Text("New profile").tag(Profile.ID?.none)
            }
            Text("Spaces with the same profile share logins.").font(.caption).foregroundStyle(.secondary)
            Button("Create Space", action: create).keyboardShortcut(.defaultAction).disabled(trimmed.isEmpty)
        }
        .padding(16)
        .frame(width: 280)
    }

    private var trimmed: String { name.trimmingCharacters(in: .whitespaces) }

    private func create() {
        model.addSpace(named: trimmed, icon: emoji.first.map { .emoji(String($0)) }, profileID: profileID)
        done()
    }
}

// MARK: Parts

struct SpaceIcon: View {
    let space: Space

    var body: some View {
        switch space.icon {
        case .emoji(let text): Text(text)
        case .symbol(let name): Image(systemName: name)
        case nil: Image(systemName: "circle.fill").font(.system(size: 7))
        }
    }
}

struct Favicon: View {
    let model: BrowserModel
    let tab: Tab
    let size: CGFloat

    var body: some View {
        Group {
            if let image = model.favicons.icon(for: tab.url) ?? tab.home.flatMap(model.favicons.icon) {
                Image(nsImage: image).resizable().interpolation(.high).clipShape(.rect(cornerRadius: size / 5))
            } else {
                Image(systemName: "globe").resizable().foregroundStyle(.secondary)
            }
        }
        .frame(width: size, height: size)
    }
}

struct IconButton: View {
    let symbol: String
    let help: String
    let size: CGFloat
    let action: () -> Void
    @State private var isHovered = false
    @Environment(\.isEnabled) private var isEnabled

    init(_ symbol: String, help: String, size: CGFloat = 28, action: @escaping () -> Void) {
        self.symbol = symbol
        self.help = help
        self.size = size
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.46, weight: .medium))
                .foregroundStyle(.secondary)
                .opacity(isEnabled ? 1 : 0.4)
                .frame(width: size, height: size)
                .background(.primary.opacity(isHovered && isEnabled ? 0.1 : 0), in: .rect(cornerRadius: 6, style: .continuous))
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .onHover { isHovered = $0 }
        .tip(help)
        // Without the shortcut, which the menus say.
        .accessibilityLabel(help.replacing(/\s\(.*\)$/, with: ""))
    }
}

private struct RenameField: View {
    @State private var text: String
    @FocusState private var isFocused: Bool
    private let original: String
    private let commit: (String) -> Void

    init(name: String, commit: @escaping (String) -> Void) {
        _text = State(initialValue: name)
        original = name
        self.commit = commit
    }

    var body: some View {
        TextField("", text: $text)
            .textFieldStyle(.plain)
            .accessibilityLabel("Name")
            .focused($isFocused)
            .onAppear { isFocused = true }
            .onSubmit { commit(text) }
            .onExitCommand { commit(original) }
            .onChange(of: isFocused) { _, focused in if !focused { commit(text) } }
    }
}
