// Another app for scripts/check-app.sh --full-screen: goes full screen, then opens a link in Voussoir, as a chat app would.
// Without a link it only stays there.
// Usage: neighbor [<link> <Voussoir.app>]
import AppKit

@MainActor final class Neighbor: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var window: NSWindow!

    func applicationDidFinishLaunching(_ notification: Notification) {
        window = NSWindow(contentRect: NSRect(x: 100, y: 100, width: 600, height: 400), styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.collectionBehavior = .fullScreenPrimary
        window.delegate = self
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        Task {
            // macOS can still be on its way from another space, and ignores this then.
            while !window.styleMask.contains(.fullScreen) {
                try? await Task.sleep(for: .seconds(2))
                if !window.styleMask.contains(.fullScreen) { window.toggleFullScreen(nil) }
            }
        }
    }

    func windowDidEnterFullScreen(_ notification: Notification) {
        guard CommandLine.arguments.count > 2 else { return }
        Task {
            try? await Task.sleep(for: .seconds(4))
            _ = try? await NSWorkspace.shared.open(
                [URL(string: CommandLine.arguments[1])!], withApplicationAt: URL(filePath: CommandLine.arguments[2]), configuration: .init())
        }
    }
}

let neighbor = Neighbor()
NSApplication.shared.setActivationPolicy(.regular)
NSApplication.shared.delegate = neighbor
NSApplication.shared.run()
