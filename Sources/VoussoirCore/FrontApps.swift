import Foundation

/// Which app was in front before this one, for a window that goes back to it. `App` is the system's word for a running app.
/// After Cra's LittleWindowReturn.swift (MIT, ThirdParty/cra).
public struct FrontApps<App: Equatable> {
    /// An app that opens a link brings us forward at about the moment the link comes, before or after it.
    static var grace: TimeInterval { 1 }

    /// The other app that came forward last.
    private var other: App?
    /// The one that was in front when we came forward, and when that was. Nil while another app is in front.
    public private(set) var before: App?
    private var since: Date?

    public init(front: App?) { other = front }

    /// An app came forward. Nil is us.
    public mutating func cameForward(_ app: App?, now: Date = .now) {
        if let app { (other, since) = (app, nil) } else { (before, since) = (other, now) }
    }

    /// The app that a link which has started us is from. That can take a while, and our coming forward is not always noted by then.
    public var starter: App? { since == nil ? other : before }

    /// The app that a link coming now is from. Nil when we have been in front for longer.
    public func caller(now: Date = .now) -> App? {
        guard let since else { return other }
        return now.timeIntervalSince(since) <= Self.grace ? before : nil
    }
}

/// How large a window for a link from another app is: as the user left the last one, or else large, and never more than the
/// screen has room for.
public enum LittleWindowSize {
    static let standard = CGSize(width: 1400, height: 900)
    static let smallest = CGSize(width: 480, height: 360)

    public static func frame(saved: CGSize?, on area: CGRect) -> CGRect {
        let wanted = saved ?? CGSize(width: min(standard.width, area.width - 40), height: min(standard.height, area.height - 40))
        let size = CGSize(width: min(max(wanted.width, smallest.width), area.width), height: min(max(wanted.height, smallest.height), area.height))
        return CGRect(x: (area.midX - size.width / 2).rounded(), y: (area.midY - size.height / 2).rounded(), width: size.width, height: size.height)
    }
}
