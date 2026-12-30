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
