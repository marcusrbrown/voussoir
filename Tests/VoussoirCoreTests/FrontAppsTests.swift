import Foundation
import Testing
@testable import VoussoirCore

@Suite struct FrontAppsTests {
    private let start = Date(timeIntervalSinceReferenceDate: 800_000_000)

    @Test func aLinkIsFromTheAppInFront() {
        var apps = FrontApps(front: "Terminal")
        #expect(apps.caller(now: start) == "Terminal")
        // It brings us forward before the link is there.
        apps.cameForward(nil, now: start)
        #expect(apps.caller(now: start + 0.5) == "Terminal")
        #expect(apps.caller(now: start + 5) == nil)
        apps.cameForward("Mail", now: start + 6)
        #expect(apps.caller(now: start + 60) == "Mail" && apps.before == "Terminal")
        apps.cameForward(nil, now: start + 61)
        #expect(apps.before == "Mail")
    }

    @Test func aLinkCanStartTheApp() {
        var apps = FrontApps(front: "Mail")
        #expect(apps.starter == "Mail")
        apps.cameForward(nil, now: start)
        #expect(apps.starter == "Mail" && apps.caller(now: start + 30) == nil)
    }

    @Test func theWindowIsLargeButFitsTheScreen() {
        let screen = CGRect(x: 0, y: 44, width: 1800, height: 1125)
        #expect(LittleWindowSize.frame(saved: nil, on: screen) == CGRect(x: 200, y: 157, width: 1400, height: 900))
        #expect(LittleWindowSize.frame(saved: nil, on: CGRect(x: 0, y: 0, width: 1280, height: 800)).size == CGSize(width: 1240, height: 760))
        #expect(LittleWindowSize.frame(saved: CGSize(width: 1800, height: 1169), on: screen) == screen)
        #expect(LittleWindowSize.frame(saved: CGSize(width: 900, height: 10), on: screen).size == CGSize(width: 900, height: 360))
    }
}
