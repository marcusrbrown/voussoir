import AppKit
import SwiftUI
import VoussoirCore

/// Control-Tab: goes through the rows used last for as long as Control is held, and to the chosen one when it is let go.
@Observable
final class TabSwitcher {
    let rows: [RecentRow]
    private(set) var selection: Int
    /// A quick tap goes back and forth between two tabs, and shows nothing.
    private(set) var isShown = false
    @ObservationIgnored private let finish: (RecentRow?) -> Void
    @ObservationIgnored private var monitor: Any?
    @ObservationIgnored private var observers: [NSObjectProtocol] = []

    init(rows: [RecentRow], selection: Int, finish: @escaping (RecentRow?) -> Void) {
        (self.rows, self.selection, self.finish) = (rows, selection, finish)
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.flagsChanged, .keyDown]) { [weak self] event in
            guard let self else { return event }
            return takes(event) ? nil : event
        }
        // The keys are for another app or window now.
        observers = [NSApplication.didResignActiveNotification, NSWindow.didResignKeyNotification].map { name in
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.finish(nil) }
            }
        }
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(200))
            guard let self, monitor != nil else { return }
            isShown = true
            say()
        }
    }

    /// Before it is let go, as the page has the keyboard and must have it back at once.
    func end() {
        monitor.map(NSEvent.removeMonitor)
        observers.forEach(NotificationCenter.default.removeObserver)
        (monitor, observers) = (nil, [])
    }

    func step(by offset: Int) { choose((selection + offset + rows.count) % rows.count) }

    func choose(_ index: Int) {
        guard index != selection else { return }
        selection = index
        if isShown { say() }
    }

    func pick() { finish(rows[selection]) }

    private func say() { announce(rows[selection].name) }

    private func takes(_ event: NSEvent) -> Bool {
        if event.type == .flagsChanged {
            if !event.modifierFlags.contains(.control) { pick() }
            return false
        }
        switch event.keyCode {
        case 53: finish(nil)
        case 36, 76: pick()
        case 48: step(by: event.modifierFlags.contains(.shift) ? -1 : 1)
        default: return false
        }
        return true
    }
}

struct TabSwitcherView: View {
    let model: BrowserModel
    let switcher: TabSwitcher
    /// The window's, which can be too narrow for cards of full size.
    let width: CGFloat
    /// The panel can come up under the pointer, which chooses nothing until it moves.
    @State private var restingPointer = NSEvent.mouseLocation

    private var card: CGFloat { min(180, (width - 72) / CGFloat(switcher.rows.count) - 2) }

    var body: some View {
        HStack(spacing: 2) {
            ForEach(Array(switcher.rows.enumerated()), id: \.element.id) { index, row in
                let isSelected = index == switcher.selection
                VStack(spacing: 9) {
                    Preview(model: model, row: row, size: CGSize(width: card - 22, height: (card - 22) * 2 / 3))
                    HStack(spacing: 7) {
                        ForEach(row.tabs) { Favicon(model: model, tab: $0, size: 16) }
                        if row.tabs.count == 1 { Text(row.name).fontWeight(.medium).lineLimit(1) }
                    }
                    .frame(maxWidth: .infinity, alignment: row.tabs.count == 1 ? .leading : .center)
                    .frame(height: 18)
                }
                .padding(11)
                .frame(width: card)
                .surface(isSelected ? 0.14 : 0, radius: 10, isSelected: isSelected)
                .contentShape(.rect)
                .onContinuousHover { if case .active = $0, NSEvent.mouseLocation != restingPointer { switcher.choose(index) } }
                .activates {
                    switcher.choose(index)
                    switcher.pick()
                }
                .accessibilityLabel(row.name)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .font(.system(size: 13))
        .padding(14)
        .background { RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color(nsColor: .windowBackgroundColor)).shadow(color: .black.opacity(0.3), radius: 20, y: 8) }
        .edge(.rect(cornerRadius: 20, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Recent Tabs")
        // Room for the shadow.
        .padding(50)
    }

    private struct Preview: View {
        let model: BrowserModel
        let row: RecentRow
        let size: CGSize

        var body: some View {
            HStack(spacing: 3) {
                ForEach(Array(zip(row.tabs, row.fractions)), id: \.0.id) { tab, fraction in
                    let width = (size.width - 3 * CGFloat(row.tabs.count - 1)) * fraction
                    Group {
                        if let picture = model.session.pictures[tab.id] {
                            Image(decorative: picture, scale: 2).resizable().aspectRatio(contentMode: .fill)
                        } else {
                            Rectangle().fill(.primary.opacity(0.06)).overlay { Favicon(model: model, tab: tab, size: 28).opacity(0.6) }
                        }
                    }
                    .frame(width: width, height: size.height, alignment: .top)
                    .clipShape(.rect(cornerRadius: 6, style: .continuous))
                }
            }
            .edge(.rect(cornerRadius: 6, style: .continuous))
        }
    }
}
