/// Runs this device's Spotlight writes and removals one at a time, in the order they were asked for, so a write that is
/// under way when an account's entries are removed can't put them back afterwards.
public actor SpotlightMaintenanceQueue {
    public static let shared = SpotlightMaintenanceQueue()

    private var tail: Task<Void, Never>?

    public init() {}

    /// Queues work without waiting for it, so a slow Spotlight service never holds up the app.
    public func enqueue(_ job: @escaping @Sendable () async -> Void) {
        let previous = tail
        tail = Task(priority: .utility) {
            await previous?.value
            await job()
        }
    }

    /// Queues a write of one account's entries. It asks who is signed in when its turn comes, and writes nothing if the
    /// account has signed out by then. An `accountID` of nil is a write that holds nobody's entries, so it always runs.
    public func enqueueWrite(
        for accountID: String?,
        isSignedIn: @escaping @Sendable (String) async -> Bool,
        _ write: @escaping @Sendable () async -> Void
    ) {
        enqueue {
            if let accountID, await !isSignedIn(accountID) {
                return
            }
            await write()
        }
    }

    /// Queues work, waits for it and reports its error.
    public func run(_ job: @escaping @Sendable () async throws -> Void) async throws {
        let previous = tail
        let work = Task {
            await previous?.value
            try await job()
        }
        tail = Task(priority: .utility) {
            _ = await work.result
        }
        try await work.value
    }
}
