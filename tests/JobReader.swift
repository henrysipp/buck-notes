import Toolkit
import os

public func jobCount(tools: Tools) -> Int {
    tools.startupJobs.count
}

struct Batch: Sendable {
    let limit: Int
}

public func jobCount(tools: Tools, limit: Int) -> Int {
    let batch: Toolbox<Scoped<Sockets, Batch>> = tools.scoped(Batch(limit: limit))
    batch.logger.debug("Counting jobs")
    return min(batch.startupJobs.count, batch.limit)
}
