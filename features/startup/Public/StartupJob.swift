/// One instance per app assembly. Long-lived jobs should cooperate with cancellation.
public protocol StartupJob: Sendable {
    @MainActor func run() async
}

/// Jobs are independent. A long-lived observer must not delay the next job.
public func runStartupJobs(_ jobs: [any StartupJob]) async {
    await withTaskGroup(of: Void.self) { group in
        for job in jobs {
            _ = group.addTaskUnlessCancelled { await job.run() }
        }
    }
}

/// Owned by the app, independent of window creation and view appearances.
public final class StartupJobs {
    private let task: Task<Void, Never>

    public init(_ jobs: [any StartupJob]) {
        task = Task { await runStartupJobs(jobs) }
    }

    deinit { task.cancel() }
}
