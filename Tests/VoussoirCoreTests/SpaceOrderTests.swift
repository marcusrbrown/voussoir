import Testing
@testable import VoussoirCore

@Suite struct SpaceOrderTests {
    /// As after a restart: ours (capitals) are new, at the right end.
    @Test func windowsGoBackBetweenTheOthers() {
        let old = ["desk", "A", "x", "B", "y", "C", "z"]
        #expect(SpaceOrder.restored(["desk", "x", "y", "z", "C", "A", "B"], from: old, own: ["A", "B", "C"]) == old)
    }

    @Test func aNeighborThatIsGoneLeavesTheNextOne() {
        let old = ["desk", "x", "A", "B", "y"]
        #expect(SpaceOrder.restored(["desk", "y", "A", "B"], from: old, own: ["A", "B"]) == ["desk", "A", "B", "y"])
        #expect(SpaceOrder.restored(["y", "A"], from: ["x", "A", "y"], own: ["A"]) == ["A", "y"])
        #expect(SpaceOrder.restored(["new", "A"], from: ["x", "A"], own: ["A"]) == ["new", "A"])
    }

    @Test func whatTheOldOrderDoesNotHaveStays() {
        #expect(SpaceOrder.restored(["desk", "x", "N", "new", "A"], from: ["desk", "A", "x"], own: ["A", "N"]) == ["desk", "A", "x", "N", "new"])
        #expect(SpaceOrder.restored(["desk", "A"], from: [], own: ["A"]) == ["desk", "A"])
    }

    @Test func newSpacesTakeThePlacesOfTheOldOnes() {
        let row = ["desk", "old1", "x", "old2"]
        let windows = [(old: SpacePlace(name: "old2", row: row), now: "new2"), (old: SpacePlace(name: "old1", row: row), now: "new1")]
        #expect(SpaceOrder.restored(["desk", "x", "new2", "new1"], windows: windows) == ["desk", "new1", "x", "new2"])
        #expect(SpaceOrder.restored(["desk", "new1", "x", "new2"], windows: windows) == ["desk", "new1", "x", "new2"])
        #expect(SpaceOrder.restored(["desk", "x"], windows: []) == ["desk", "x"])
    }

    /// A window opened after a restart is saved in the same row as the ones from before it.
    @Test func anotherRestartKeepsTheOrder() {
        // B is new. A is still where macOS put it.
        let saved = SpaceOrder.restored(["desk", "x", "A1", "B1"], windows: [(old: SpacePlace(name: "A", row: ["desk", "A", "x"]), now: "A1")])
        #expect(saved == ["desk", "A1", "x", "B1"])
        let a = (old: SpacePlace(name: "A1", row: saved), now: "A2"), b = (old: SpacePlace(name: "B1", row: saved), now: "B2")
        for windows in [[a, b], [b, a]] {
            for now in [["desk", "x", "A2", "B2"], ["desk", "x", "B2", "A2"], ["desk", "A2", "x", "B2"]] {
                #expect(SpaceOrder.restored(now, windows: windows) == ["desk", "A2", "x", "B2"])
            }
        }
    }

    @Test func splitViewHoldsTwoWindowsInOneSpace() {
        let row = ["desk", "A", "x", "B"]
        // Put together since.
        #expect(SpaceOrder.restored(["desk", "x", "AB"], windows: [(old: SpacePlace(name: "A", row: row), now: "AB"), (old: SpacePlace(name: "B", row: row), now: "AB")]) == ["desk", "AB", "x"])
        // Together before: macOS brings back each in a space of its own.
        let old = SpacePlace(name: "AB", row: ["desk", "AB", "x"])
        #expect(SpaceOrder.restored(["desk", "x", "a", "b"], windows: [(old: old, now: "a"), (old: old, now: "b")]) == ["desk", "a", "b", "x"])
    }

    @Test func onlyTheOrderOfWhatBothHaveCounts() {
        #expect(SpaceOrder.agree(["desk", "x", "A"], ["desk", "new", "A"]))
        #expect(!SpaceOrder.agree(["desk", "x", "A"], ["desk", "A", "x"]))
    }
}
