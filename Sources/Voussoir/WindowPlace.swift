import AppKit

/// macOS's own record of where a window is: on which desktop, or where among the full screen spaces. From it a window
/// comes back in full screen at once, where going there again takes a second and ends up behind the other spaces.
enum WindowPlace {
    static func record(of window: NSWindow) -> Data {
        let coder = NSKeyedArchiver(requiringSecureCoding: true), delegate = WithoutViews()
        coder.delegate = delegate
        window.encodeRestorableState(with: coder)
        coder.finishEncoding()
        return coder.encodedData
    }

    /// The window is on screen afterwards if it was in full screen.
    static func restore(_ window: NSWindow, from record: Data) {
        guard let coder = try? ToItsSpace(forReadingFrom: record) else { return }
        window.restoreState(with: coder)
        coder.finishDecoding()
    }

    /// The window's views can't be archived and are made anew.
    private final class WithoutViews: NSObject, NSKeyedArchiverDelegate {
        func archiver(_ archiver: NSKeyedArchiver, willEncode object: Any) -> Any? { object is NSResponder ? nil : object }
    }

    /// Asks for the desktop the window was on. Without this, macOS does that only after a restart of the Mac. Chromium does
    /// the same in native_widget_ns_window_bridge.mm; there is no public way.
    private nonisolated final class ToItsSpace: NSKeyedUnarchiver {
        @objc func _windowRestorationOptions() -> AnyObject? { (NSClassFromString("NSWindowRestorationOptions") as? NSObject.Type)?.init() }
    }
}
