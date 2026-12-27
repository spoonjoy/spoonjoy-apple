import Foundation

// Cross-device cook progress. The website keeps one cook session per chef and recipe on the server
// (cook-session protocol v1) and this file is the native side of the same rules, ported from the
// website's `app/lib/cook-session-sync.ts`.
//
// Merge rule: the server holds numbered revisions. The app remembers the last server state it saw (the
// "base") and treats everything that differs from the base as its own pending changes. When the server has
// moved on, the pending changes are replayed on top of the server's state: a changed step or scale wins
// over the server's, and checks and unchecks are applied item by item, so two devices checking different
// ingredients both keep their checks. A cook finished or cleared elsewhere stays ended: a step changed here alone does
// not start it again. A step is matched by its id when both sides have one: the server keeps the
// step by id, so another device's copy of an edited recipe can have the same step at another index.

/// The part of cook progress the server can represent. Completed steps stay on the device.
public struct CookSyncProgress: Codable, Equatable, Sendable {
    public let activeStepIndex: Int
    /// The current step's id. The server keeps the step by id and works out its index in the recipe as it holds it,
    /// so the same step can have another index on a device that loaded another version of the recipe. Nil in progress
    /// saved before steps were kept by id, and from a server that has not named it.
    public let activeStepID: String?
    public let scaleFactor: Double
    public let checkedIngredientIDs: [String]
    public let checkedStepOutputIDs: [String]

    public init(
        activeStepIndex: Int,
        activeStepID: String? = nil,
        scaleFactor: Double,
        checkedIngredientIDs: [String],
        checkedStepOutputIDs: [String]
    ) {
        self.activeStepIndex = activeStepIndex
        self.activeStepID = activeStepID
        self.scaleFactor = scaleFactor
        self.checkedIngredientIDs = checkedIngredientIDs
        self.checkedStepOutputIDs = checkedStepOutputIDs
    }

    /// What a session holds when it starts.
    public static let initial = CookSyncProgress(
        activeStepIndex: 0,
        scaleFactor: 1,
        checkedIngredientIDs: [],
        checkedStepOutputIDs: []
    )

    private enum CodingKeys: String, CodingKey {
        case activeStepIndex
        case activeStepID = "activeStepId"
        case scaleFactor
        case checkedIngredientIDs = "checkedIngredientIds"
        case checkedStepOutputIDs = "checkedStepOutputIds"
    }

    /// Whether both are on the same step: by id when both have one, otherwise by index.
    public func isOnSameStep(as other: CookSyncProgress) -> Bool {
        if let activeStepID, let otherStepID = other.activeStepID {
            return activeStepID == otherStepID
        }
        return activeStepIndex == other.activeStepIndex
    }

    /// Equal when the step and scale match and each checked list holds the same ids, in any order.
    public func isSame(as other: CookSyncProgress) -> Bool {
        isOnSameStep(as: other) &&
            scaleFactor == other.scaleFactor &&
            Set(checkedIngredientIDs) == Set(other.checkedIngredientIDs) &&
            Set(checkedStepOutputIDs) == Set(other.checkedStepOutputIDs)
    }

    /// Whether anything is checked or a step was turned. Cooking now lists no cook without either, whatever its scale.
    public var holdsACook: Bool {
        activeStepIndex > 0 || !checkedIngredientIDs.isEmpty || !checkedStepOutputIDs.isEmpty
    }

    /// Where this step is in the recipe as loaded: found by its id, or by its index when it has no id or the recipe's
    /// step ids are not known. Nil when the recipe does not have that step (a step id from another version of the
    /// recipe, or an index past its last step).
    func knownStepIndex(in bounds: CookSyncBounds) -> Int? {
        if let activeStepID, !bounds.stepIDs.isEmpty {
            return bounds.stepIDs.firstIndex(of: activeStepID)
        }
        return (0..<bounds.stepCount).contains(activeStepIndex) ? activeStepIndex : nil
    }

    /// Puts the step (found by its id) and scale in range and keeps only ids that exist in the recipe as loaded.
    public func normalized(to bounds: CookSyncBounds) -> CookSyncProgress {
        let index = knownStepIndex(in: bounds) ?? min(max(activeStepIndex, 0), max(bounds.stepCount - 1, 0))
        return CookSyncProgress(
            activeStepIndex: index,
            activeStepID: bounds.stepIDs.indices.contains(index) ? bounds.stepIDs[index] : nil,
            scaleFactor: scaleFactor.isFinite ? (min(max(scaleFactor, 0.25), 50) * 100).rounded() / 100 : 1,
            checkedIngredientIDs: Self.unique(checkedIngredientIDs).filter(bounds.ingredientIDs.contains),
            checkedStepOutputIDs: Self.unique(checkedStepOutputIDs).filter(bounds.stepOutputIDs.contains)
        )
    }

    /// Like `normalized(to:)`, but leaves alone what `server` already holds: a checked id from a newer version of
    /// the recipe, and a step or scale this device did not change. The server checked those against its own
    /// recipe, and sending the trimmed value would erase another device's progress. Only this device's own
    /// changes are fitted to the recipe as it loaded it.
    public func normalized(to bounds: CookSyncBounds, keeping server: CookSyncProgress) -> CookSyncProgress {
        let fitted = normalized(to: bounds)
        let step = isOnSameStep(as: server) ? server : fitted
        let serverIngredients = Set(server.checkedIngredientIDs)
        let serverOutputs = Set(server.checkedStepOutputIDs)
        return CookSyncProgress(
            activeStepIndex: step.activeStepIndex,
            activeStepID: step.activeStepID,
            scaleFactor: scaleFactor == server.scaleFactor ? scaleFactor : fitted.scaleFactor,
            checkedIngredientIDs: Self.unique(checkedIngredientIDs).filter { bounds.ingredientIDs.contains($0) || serverIngredients.contains($0) },
            checkedStepOutputIDs: Self.unique(checkedStepOutputIDs).filter { bounds.stepOutputIDs.contains($0) || serverOutputs.contains($0) }
        )
    }

    /// Puts back into this device's progress what `base` held outside this device's recipe. The device cannot
    /// show or keep those ids or that step, so their absence here is not a change the cook made.
    public func restoringUnknown(from base: CookSyncProgress, bounds: CookSyncBounds) -> CookSyncProgress {
        let ingredients = Set(checkedIngredientIDs)
        let outputs = Set(checkedStepOutputIDs)
        let keepsBaseStep = base.knownStepIndex(in: bounds) == nil && isOnSameStep(as: base.normalized(to: bounds))
        return CookSyncProgress(
            activeStepIndex: keepsBaseStep ? base.activeStepIndex : activeStepIndex,
            activeStepID: keepsBaseStep ? base.activeStepID : activeStepID,
            scaleFactor: scaleFactor,
            checkedIngredientIDs: checkedIngredientIDs + base.checkedIngredientIDs.filter { !bounds.ingredientIDs.contains($0) && !ingredients.contains($0) },
            checkedStepOutputIDs: checkedStepOutputIDs + base.checkedStepOutputIDs.filter { !bounds.stepOutputIDs.contains($0) && !outputs.contains($0) }
        )
    }

    /// Replays `local`'s changes since `base` on top of `remote`.
    public static func merge(
        base: CookSyncProgress,
        local: CookSyncProgress,
        remote: CookSyncProgress
    ) -> CookSyncProgress {
        let checkedIngredientIDs = mergeIDs(
            base: base.checkedIngredientIDs,
            local: local.checkedIngredientIDs,
            remote: remote.checkedIngredientIDs
        )
        let checkedStepOutputIDs = mergeIDs(
            base: base.checkedStepOutputIDs,
            local: local.checkedStepOutputIDs,
            remote: remote.checkedStepOutputIDs
        )
        // The cook had checks, and the server is at the first step with none: it was finished or cleared on another
        // device. A page turned here belonged to that cook, and would put the recipe back in Cooking now. Checking
        // something starts it again, on the step it was checked at. This is spoonjoy-v2's mergeCookProgress rule.
        let hadChecks = !base.checkedIngredientIDs.isEmpty || !base.checkedStepOutputIDs.isEmpty
        let remoteHasChecks = !remote.checkedIngredientIDs.isEmpty || !remote.checkedStepOutputIDs.isEmpty
        let ended = hadChecks && remote.activeStepIndex == 0 && !remoteHasChecks
        let keepsLocalStep = ended
            ? !checkedIngredientIDs.isEmpty || !checkedStepOutputIDs.isEmpty
            : !local.isOnSameStep(as: base)
        let step = keepsLocalStep ? local : remote
        return CookSyncProgress(
            activeStepIndex: step.activeStepIndex,
            activeStepID: step.activeStepID,
            scaleFactor: local.scaleFactor != base.scaleFactor ? local.scaleFactor : remote.scaleFactor,
            checkedIngredientIDs: checkedIngredientIDs,
            checkedStepOutputIDs: checkedStepOutputIDs
        )
    }

    /// The fields of `target` that differ from `self`, as the `changes` of a protocol PATCH. A changed step goes by its
    /// id as well as its index when it has one, so the server finds it wherever its own copy of the recipe has it.
    public func changes(to target: CookSyncProgress) -> CookSyncChanges {
        let stepChanged = !isOnSameStep(as: target)
        return CookSyncChanges(
            activeStepIndex: stepChanged ? target.activeStepIndex : nil,
            activeStepID: stepChanged ? target.activeStepID : nil,
            scaleFactor: scaleFactor != target.scaleFactor ? target.scaleFactor : nil,
            checkedIngredientIDs: Set(checkedIngredientIDs) != Set(target.checkedIngredientIDs) ? target.checkedIngredientIDs : nil,
            checkedStepOutputIDs: Set(checkedStepOutputIDs) != Set(target.checkedStepOutputIDs) ? target.checkedStepOutputIDs : nil
        )
    }

    private static func mergeIDs(base: [String], local: [String], remote: [String]) -> [String] {
        let baseSet = Set(base)
        let localSet = Set(local)
        let unchecked = Set(base.filter { !localSet.contains($0) })
        var merged = remote.filter { !unchecked.contains($0) }
        for id in local where !baseSet.contains(id) && !merged.contains(id) {
            merged.append(id)
        }
        return merged
    }

    private static func unique(_ ids: [String]) -> [String] {
        var seen = Set<String>()
        return ids.filter { seen.insert($0).inserted }
    }
}

/// The `changes` object of a protocol PATCH: only the fields that differ.
public struct CookSyncChanges: Equatable, Sendable {
    public let activeStepIndex: Int?
    /// The changed step's id, which the server goes by when it has one.
    public let activeStepID: String?
    public let scaleFactor: Double?
    public let checkedIngredientIDs: [String]?
    public let checkedStepOutputIDs: [String]?

    public init(
        activeStepIndex: Int? = nil,
        activeStepID: String? = nil,
        scaleFactor: Double? = nil,
        checkedIngredientIDs: [String]? = nil,
        checkedStepOutputIDs: [String]? = nil
    ) {
        self.activeStepIndex = activeStepIndex
        self.activeStepID = activeStepID
        self.scaleFactor = scaleFactor
        self.checkedIngredientIDs = checkedIngredientIDs
        self.checkedStepOutputIDs = checkedStepOutputIDs
    }

    public var isEmpty: Bool {
        activeStepIndex == nil && activeStepID == nil && scaleFactor == nil && checkedIngredientIDs == nil && checkedStepOutputIDs == nil
    }

    /// The wire form, with the server's field names.
    public var jsonObject: [String: Any] {
        var object: [String: Any] = [:]
        object["activeStepIndex"] = activeStepIndex
        object["activeStepId"] = activeStepID
        object["scaleFactor"] = scaleFactor
        object["checkedIngredientIds"] = checkedIngredientIDs
        object["checkedStepOutputIds"] = checkedStepOutputIDs
        return object
    }
}

/// What the recipe as loaded allows: the server refuses ids and steps that are not in the recipe.
public struct CookSyncBounds: Equatable, Sendable {
    public let stepCount: Int
    /// The recipe's step ids in order, so a step is found by its id. Empty when only the number of steps is known.
    public let stepIDs: [String]
    public let ingredientIDs: Set<String>
    public let stepOutputIDs: Set<String>

    public init(stepCount: Int, ingredientIDs: Set<String>, stepOutputIDs: Set<String>) {
        self.stepCount = stepCount
        stepIDs = []
        self.ingredientIDs = ingredientIDs
        self.stepOutputIDs = stepOutputIDs
    }

    public init(stepIDs: [String], ingredientIDs: Set<String>, stepOutputIDs: Set<String>) {
        stepCount = stepIDs.count
        self.stepIDs = stepIDs
        self.ingredientIDs = ingredientIDs
        self.stepOutputIDs = stepOutputIDs
    }
}

/// The server's session state as last seen: the revision to send back and the progress it held.
public struct CookServerSnapshot: Codable, Equatable, Sendable {
    public let attemptID: String
    public let revision: Int
    public let progress: CookSyncProgress
    /// When any device last wrote it, by the server's clock. Nil in state saved before this was kept.
    public let updatedAt: String?

    public init(attemptID: String, revision: Int, progress: CookSyncProgress, updatedAt: String? = nil) {
        self.attemptID = attemptID
        self.revision = revision
        self.progress = progress
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case attemptID = "attemptId"
        case revision
        case progress
        case updatedAt
    }

    /// Whether everything here belongs to the cook that ended on this device at `endedAt`: it is the state this device
    /// last saw, or nobody has written since. A later write, one with no time, or another session may be a live cook on
    /// another device. `endedAt` is this device's clock and the write's time is the server's, so a clock that is minutes
    /// off can misjudge a write that close to the end.
    func isFromCook(endedAt: String, known: CookServerSnapshot?) -> Bool {
        if let known {
            guard known.attemptID == attemptID else {
                return false
            }
            if known.revision == revision {
                return true
            }
        }
        guard let written = CookingNowBoard.date(updatedAt), let ended = CookingNowBoard.date(endedAt) else {
            return false
        }
        return written <= ended
    }
}

public enum CookSyncResult: Equatable, Sendable {
    /// The session, or nil when this chef has not started one for the recipe.
    case state(CookServerSnapshot?)
    /// 409: the server has newer progress (a stale revision or a new attempt).
    case conflict(CookServerSnapshot)
    /// 404: the session is gone (PATCH), or the recipe is (start, read).
    case missing
    /// 400: the server refused this request's content.
    case rejected
    /// 401: the sign-in ended or was refused.
    case unauthenticated
    /// Will not succeed by retrying: 503 protocol unavailable (sync is off), 403, 412, 428 and other 4xx.
    case stopped
    /// May succeed later: no network, 429, and 5xx other than 503 protocol unavailable.
    case transient(retryAfterSeconds: Int?)
}

public protocol CookSessionClient: Sendable {
    func read(recipeID: String) async -> CookSyncResult
    func start(recipeID: String) async -> CookSyncResult
    func patch(
        recipeID: String,
        server: CookServerSnapshot,
        changes: CookSyncChanges,
        mutationID: String
    ) async -> CookSyncResult
}

public enum CookSyncOutcome: Equatable, Sendable {
    /// The server has everything this device has.
    case synced
    /// The server could not be reached; changes wait and go at the next sync.
    case retryLater
    /// The server will not take progress right now (sync is off, access refused). Progress stays on this
    /// device and nothing is shown; the next recipe open tries again.
    case off
    /// The sign-in ended. Progress stays on this device.
    case signedOut
}

public struct CookSyncReconciliation: Equatable, Sendable {
    /// The device's progress after the exchange (merged with the server's, or the server's when it refused ours).
    public let progress: CookSyncProgress
    /// The server state to remember as the base for the next exchange.
    public let server: CookServerSnapshot?
    public let outcome: CookSyncOutcome
}

/// One exchange with the server for one recipe: reads the server's latest state when asked (or when none is
/// known), starts the session when there is progress to keep, and sends the device's changes, replaying them
/// on top of the server's state whenever it has moved on. It never waits between attempts: a transient
/// failure ends the exchange and the next sync tries again.
public struct CookSessionReconciler: Sendable {
    public static let maxRounds = 4

    private let client: any CookSessionClient
    private let mutationID: @Sendable () -> String

    public init(
        client: any CookSessionClient,
        mutationID: @escaping @Sendable () -> String = { UUID().uuidString.lowercased() }
    ) {
        self.client = client
        self.mutationID = mutationID
    }

    /// `endedAt` is when a cook of this recipe ended on this device, while the server has not heard: `local` is then the
    /// cleared progress, or the next cook's. It replaces whatever the ended cook left on the server, another device's
    /// checks included. When another device wrote after the end, its cook is live: nothing of it is cleared, and only
    /// what this device's next cook added joins it.
    public func reconcile(
        recipeID: String,
        local: CookSyncProgress,
        known: CookServerSnapshot?,
        endedAt: String? = nil,
        pull: Bool,
        bounds: CookSyncBounds
    ) async -> CookSyncReconciliation {
        var known = known
        var remote = known
        var local = local

        if pull || known == nil {
            switch await client.read(recipeID: recipeID) {
            case .state(let state):
                remote = state
            case let result:
                return failure(result, local: local, known: known)
            }
        }

        // First keep what the server holds that this device cannot show. The server never prunes checks a recipe
        // edit removed and refuses a list that names them, so if it refuses, send again fitted to this recipe.
        var fitsThisRecipeOnly = false
        for _ in 0..<Self.maxRounds {
            if remote == nil {
                // Nothing on the server yet: only start a session once there is progress to keep.
                if local.isSame(as: .initial) || (endedAt != nil && !local.holdsACook) {
                    return CookSyncReconciliation(progress: local, server: nil, outcome: .synced)
                }
                switch await client.start(recipeID: recipeID) {
                case .state(let state?):
                    remote = state
                case let result:
                    return failure(result, local: local, known: known)
                }
            }

            let current = remote!
            let replacesServer = endedAt.map { current.isFromCook(endedAt: $0, known: known) } ?? false
            let base: CookSyncProgress
            if replacesServer {
                base = current.progress
            } else if endedAt == nil, let known, known.attemptID == current.attemptID {
                base = known.progress
            } else {
                // The scale a finished cook left behind is not a change to a cook on another device.
                base = CookSyncProgress(
                    activeStepIndex: 0,
                    scaleFactor: endedAt != nil && current.progress.holdsACook ? local.scaleFactor : 1,
                    checkedIngredientIDs: [],
                    checkedStepOutputIDs: []
                )
            }
            let fitted = CookSyncProgress.merge(base: base, local: local, remote: current.progress).normalized(to: bounds)
            // The ended cook's checks go even when this device's copy of the recipe no longer has them.
            var merged = fitsThisRecipeOnly || replacesServer
                ? fitted
                : CookSyncProgress.merge(base: base, local: local.restoringUnknown(from: base, bounds: bounds), remote: current.progress)
                    .normalized(to: bounds, keeping: current.progress)
            if replacesServer, merged.activeStepIndex == 0 {
                // The first step goes by its index alone: the server refuses an id its copy of the recipe no longer has,
                // and every recipe has a first step.
                merged = CookSyncProgress(
                    activeStepIndex: 0,
                    scaleFactor: merged.scaleFactor,
                    checkedIngredientIDs: merged.checkedIngredientIDs,
                    checkedStepOutputIDs: merged.checkedStepOutputIDs
                )
            }
            // A refused change that kept nothing extra would be refused again as it is.
            let canRetryFitted = !fitsThisRecipeOnly && !merged.isSame(as: fitted)
            if merged.isSame(as: current.progress) {
                return CookSyncReconciliation(progress: merged, server: current, outcome: .synced)
            }

            let result = await client.patch(
                recipeID: recipeID,
                server: current,
                changes: current.progress.changes(to: merged),
                mutationID: mutationID()
            )
            switch result {
            case .state(let state?):
                // Anything the cook changed since is replayed by the caller against `merged`.
                known = state
                local = merged
                remote = state
            case .conflict(let state):
                // Keep the base the pending changes were made against, and replay them on the newer state.
                remote = state
            case .missing:
                known = nil
                remote = nil
            case .rejected where canRetryFitted:
                fitsThisRecipeOnly = true
            case .rejected where replacesServer:
                // Taking the server's progress would bring the finished cook back, so the end waits instead.
                return failure(result, local: local, known: known)
            case .rejected:
                return await adoptServerProgress(recipeID: recipeID, local: local, known: known, bounds: bounds)
            default:
                return failure(result, local: local, known: known)
            }
        }
        return CookSyncReconciliation(progress: local, server: known, outcome: .retryLater)
    }

    private func failure(_ result: CookSyncResult, local: CookSyncProgress, known: CookServerSnapshot?) -> CookSyncReconciliation {
        let outcome: CookSyncOutcome
        switch result {
        case .transient:
            outcome = .retryLater
        case .unauthenticated:
            outcome = .signedOut
        default:
            outcome = .off
        }
        return CookSyncReconciliation(progress: local, server: known, outcome: outcome)
    }

    // The server refused this device's progress (the recipe changed since the device loaded it). Show the
    // server's progress instead of sending the same refused change again. The server's state is remembered as
    // the server holds it, so the next exchange does not read ids this device cannot show as unchecks.
    private func adoptServerProgress(
        recipeID: String,
        local: CookSyncProgress,
        known: CookServerSnapshot?,
        bounds: CookSyncBounds
    ) async -> CookSyncReconciliation {
        switch await client.read(recipeID: recipeID) {
        case .state(let state):
            let serverProgress = state?.progress ?? .initial
            return CookSyncReconciliation(
                progress: serverProgress.normalized(to: bounds, keeping: serverProgress),
                server: state,
                outcome: .synced
            )
        case let result:
            return failure(result, local: local, known: known)
        }
    }
}
