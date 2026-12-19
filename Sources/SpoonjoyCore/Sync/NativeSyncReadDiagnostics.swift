import Foundation

/// What the kitchen sync read and what the app then showed, for the self-hosted server journey only. It keeps counts
/// and yes-or-no answers, never identifiers, names, addresses or the server's replies, so a failed journey can say
/// which step lost a recipe. The journey sets the environment key; without it nothing is recorded or counted.
public final class NativeSyncReadDiagnostics: @unchecked Sendable {
    public static let environmentKey = "SPOONJOY_JOURNEY_SYNC_READS"
    public static let shared = NativeSyncReadDiagnostics()

    private let lock = NSLock()
    private var isEnabled = false
    private var started = 0
    private var decoded = 0
    private var failed = 0
    private var lastFailure = "none"
    private var recipesReceived = 0
    private var recipesApplied = 0
    private var serverSaidLocal: Bool?
    private var relabelled: Bool?
    private var serverEnvironmentMatches: Bool?
    private var serverAccountMatches: Bool?
    private var storedKitchen: String?
    private var shownKitchen: String?

    public init() {}

    public static func isRequested(environment: [String: String]) -> Bool {
        switch environment[environmentKey]?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "1", "true", "yes":
            true
        default:
            false
        }
    }

    public var enabled: Bool {
        lock.withLock { isEnabled }
    }

    public func enable() {
        lock.withLock { isEnabled = true }
    }

    /// A sync page request is about to leave.
    public func recordSyncStarted() {
        update { $0.started += 1 }
    }

    /// The server answered a page and it decoded. `reply` is the page as the server labelled it and `applied` the page
    /// as it will be applied, after relabelling to the app's environment. Only yes-or-no answers about the labels are
    /// kept: whether the server said `local`, whether relabelling changed it, and whether the result matches the app.
    public func recordSyncDecoded(_ reply: NativeSyncData, applied: NativeSyncData, scope: NativeSyncExecutionScope) {
        update { diagnostics in
            diagnostics.decoded += 1
            diagnostics.recipesReceived += applied.entries.filter { $0.kind == .recipe && $0.action == .upsert }.count
            diagnostics.serverSaidLocal = reply.freshness.environment == .local
            diagnostics.relabelled = reply.freshness.environment != applied.freshness.environment
            diagnostics.serverEnvironmentMatches = scope.environment.map { $0 == applied.freshness.environment }
            diagnostics.serverAccountMatches = scope.expectedAccountID.map { $0 == applied.freshness.accountID }
        }
    }

    /// The decoded page reached the device's sync store.
    public func recordSyncApplied(_ result: NativeSyncApplyResult) {
        update { $0.recipesApplied += result.upsertedCacheKeys.filter { $0.hasPrefix("\(NativeSyncEntryKind.recipe.rawValue):") }.count }
    }

    /// A sync page failed: with no answer, with an answer that was not a success, with one that did not decode, or
    /// for another reason, such as the store refusing it. The started and decoded counts say how far it got.
    public func recordSyncFailed(_ error: Error) {
        update { diagnostics in
            diagnostics.failed += 1
            diagnostics.lastFailure = Self.failureClass(error)
        }
    }

    /// The stored kitchen the app reads back, checked against the signed-in chef and the app's server.
    public func recordStoredKitchen(
        accountID: String?,
        environment: NativeCacheEnvironment?,
        expectedAccountID: String?,
        expectedEnvironment: NativeCacheEnvironment
    ) {
        update { diagnostics in
            diagnostics.storedKitchen = [
                "trusted chef \(Self.answer(expectedAccountID != nil))",
                "account matches \(Self.answer(expectedAccountID != nil && accountID == expectedAccountID))",
                "environment matches \(Self.answer(environment == expectedEnvironment))"
            ].joined(separator: ", ")
        }
    }

    /// What the kitchen shows after a sync: every recipe it holds and the ones Recipes › Mine lists.
    public func recordKitchenShown(_ content: NativeShellContentState) {
        update { diagnostics in
            diagnostics.shownKitchen = "recipes \(content.recipes.count), mine \(content.myRecipesCatalog.rows.count)"
        }
    }

    public var summary: String {
        lock.withLock {
            guard started > 0 || storedKitchen != nil || shownKitchen != nil else {
                return "no sync reads"
            }
            let reads = [
                "started \(started)",
                "decoded \(decoded)",
                "failed \(failed) (last: \(lastFailure))",
                "recipes received \(recipesReceived)",
                "recipes applied \(recipesApplied)",
                "server said local \(Self.answer(serverSaidLocal))",
                "relabelled \(Self.answer(relabelled))",
                "environment matches after relabelling \(Self.answer(serverEnvironmentMatches))",
                "server account matches \(Self.answer(serverAccountMatches))"
            ].joined(separator: ", ")
            return "sync: \(reads) | stored: \(storedKitchen ?? "not read") | shown: \(shownKitchen ?? "not shown")"
        }
    }

    private func update(_ change: (NativeSyncReadDiagnostics) -> Void) {
        lock.withLock {
            guard isEnabled else {
                return
            }
            change(self)
        }
    }

    private static func failureClass(_ error: Error) -> String {
        guard let error = error as? APITransportError else {
            return "other"
        }
        switch error.kind {
        case .apiError:
            return "answered \(error.statusCode.map(String.init) ?? "without a status")"
        case .nonJSONResponse, .malformedJSONResponse:
            return "answered, did not decode"
        case .offline, .cancelled, .invalidRequestURL, .nonHTTPResponse, .networkFailure:
            return "no answer"
        }
    }

    private static func answer(_ value: Bool?) -> String {
        value.map { $0 ? "yes" : "no" } ?? "unknown"
    }
}
