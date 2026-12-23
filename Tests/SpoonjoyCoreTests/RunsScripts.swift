import Foundation
import Testing

/// Runs a suite's tests on threads of their own. A test that waits for a script holds its thread until the script
/// ends, and Swift has only as many shared threads as the Mac has cores: a few such tests stop every other test.
struct RunsScripts: SuiteTrait, TestTrait, TestScoping {
    let isRecursive = true

    func provideScope(for _: Test, testCase _: Test.Case?, performing function: @Sendable () async throws -> Void) async throws {
        try await withTaskExecutorPreference(ScriptThreads.shared, operation: function)
    }
}

extension Trait where Self == RunsScripts {
    static var runsScripts: Self { Self() }
}

private final class ScriptThreads: TaskExecutor {
    static let shared = ScriptThreads()
    private let queue = OperationQueue()

    init() { queue.maxConcurrentOperationCount = ProcessInfo.processInfo.activeProcessorCount }

    func enqueue(_ job: consuming ExecutorJob) {
        let job = UnownedJob(job)
        queue.addOperation { job.runSynchronously(on: self.asUnownedTaskExecutor()) }
    }
}
