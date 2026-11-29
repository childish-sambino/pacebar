import Foundation

public enum ReadTrigger: Sendable {
    /// The poll loop, a wake refresh, the network retry, or the popover opening.
    case automatic
    /// The Refresh button or its shortcut.
    case explicit
}

/// Runs the Keychain read for Claude Code's sign-in, one at a time. A Keychain prompt keeps
/// the real reader (`security`) running until the user answers, so a second call while
/// one is outstanding shares that read instead of raising another prompt.
///
/// After a denied or failed read, automatic triggers stop reading until an explicit
/// refresh succeeds, so a Deny isn't followed by the same prompt every poll.
public actor KeychainReader {
    public typealias Runner = @Sendable () async -> Result<Data, FetchProblem>

    private let runner: Runner
    private var inFlight: Task<Result<Data, FetchProblem>, Never>?
    private var lastDenial: FetchProblem?

    public init(runner: @escaping Runner) {
        self.runner = runner
    }

    public func read(_ trigger: ReadTrigger) async -> Result<Data, FetchProblem> {
        if let inFlight { return await inFlight.value }
        if trigger == .automatic, let lastDenial { return .failure(lastDenial) }
        let runner = runner
        let task = Task {
            let result = await runner()
            self.finish(result)
            return result
        }
        inFlight = task
        return await task.value
    }

    private func finish(_ result: Result<Data, FetchProblem>) {
        inFlight = nil
        // Exit 44 (item not found) is a sign-in problem, not a denial, so it never blocks later reads.
        if case .failure(let problem) = result, case .keychain = problem {
            lastDenial = problem
        } else {
            lastDenial = nil
        }
    }
}
