import Foundation

/// What GitHub says about the commits of main. A commit goes into a script's arguments, so only a whole hash counts as one.
public enum Updates {
    /// How the commit a copy was built from relates to the newest one.
    public enum Relation: Equatable, Sendable {
        /// The same, or newer than what has passed its checks so far.
        case current
        case behind
        /// Not on main: a test build.
        case elsewhere
    }

    public static func isCommit(_ text: String) -> Bool { text.wholeMatch(of: /[0-9a-f]{40}/) != nil }

    /// The newest commit whose checks have passed, from a list of workflow runs.
    public static func newest(in runs: Data) throws -> String? {
        struct Answer: Decodable {
            struct Run: Decodable { let head_sha: String, head_branch: String?, event: String, conclusion: String? }
            let workflow_runs: [Run]
        }
        return try JSONDecoder().decode(Answer.self, from: runs).workflow_runs.first {
            $0.head_branch == "main" && $0.event == "push" && $0.conclusion == "success" && isCommit($0.head_sha)
        }?.head_sha
    }

    /// From GitHub's comparisons of the copy's own commit with the tip of main, and with the newest commit that has passed. The
    /// second alone would take a branch on top of that one for a newer main.
    public static func relation(toMain main: Data, toNewest newest: Data) throws -> Relation {
        let toMain = try JSONDecoder().decode(Comparison.self, from: main).status
        guard toMain == "ahead" || toMain == "identical" else { return .elsewhere }
        return try JSONDecoder().decode(Comparison.self, from: newest).status == "ahead" ? .behind : .current
    }

    private struct Comparison: Decodable { let status: String }
}
