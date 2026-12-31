import Foundation
import Testing
@testable import VoussoirCore

@Suite struct UpdatesTests {
    private let one = String(repeating: "a1", count: 20), two = String(repeating: "b2", count: 20)

    private func runs(_ runs: [(sha: String, branch: String, event: String, conclusion: String)]) -> Data {
        let list = runs.map { ["head_sha": $0.sha, "head_branch": $0.branch, "event": $0.event, "conclusion": $0.conclusion] }
        return try! JSONSerialization.data(withJSONObject: ["total_count": runs.count, "workflow_runs": list])
    }

    @Test func onlyWhatHasPassedOnMainCounts() throws {
        #expect(try Updates.newest(in: runs([
            (two, "main", "push", "failure"), (two, "feature", "push", "success"), (two, "main", "pull_request", "success"), (one, "main", "push", "success"),
        ])) == one)
        #expect(try Updates.newest(in: runs([])) == nil)
    }

    @Test func onlyAWholeHashIsACommit() throws {
        #expect(try Updates.newest(in: runs([("--upload-pack=x", "main", "push", "success")])) == nil)
        #expect(Updates.isCommit(one) && !Updates.isCommit(one + "-changed") && !Updates.isCommit("a1b2c3d") && !Updates.isCommit(one + "\n"))
    }

    @Test(arguments: [
        ("ahead", "ahead", Updates.Relation.behind), ("ahead", "behind", .current), ("identical", "behind", .current),
        // A branch on top of the newest commit, and one from further back.
        ("behind", "behind", .elsewhere), ("diverged", "ahead", .elsewhere), ("diverged", "diverged", .elsewhere),
    ])
    func aCopyKnowsWhereItStands(main: String, newest: String, relation: Updates.Relation) throws {
        func answer(_ status: String) -> Data { Data(#"{"status":"\#(status)","files":[]}"#.utf8) }
        #expect(try Updates.relation(toMain: answer(main), toNewest: answer(newest)) == relation)
    }
}
