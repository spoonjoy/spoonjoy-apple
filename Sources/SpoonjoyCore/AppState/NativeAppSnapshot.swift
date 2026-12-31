import Foundation

public enum NativeAppSnapshotError: Error, Equatable {
    case unsupportedSchemaVersion(Int)
}

/// A capture that waits behind the one Capture shows, with what its import is waiting for.
public struct NativeWaitingCapture: Codable, Equatable {
    public let draft: CaptureDraft
    public let pendingImport: NativeQueuedMutation?
    public let providerBlocker: String?
}

public struct NativeAppSnapshot: Codable, Equatable {
    public let schemaVersion: Int
    public let accountID: String?
    public let environment: NativeCacheEnvironment?
    public let hasCompletedFirstRun: Bool
    public let cookProgressByRecipeID: [String: CookModeProgress]
    public let spoonCookLogDraftsByRecipeID: [String: SpoonCookLogDraftState]
    /// The server's cook session as last seen, per recipe: the base for replaying this device's changes.
    public let cookSessionServerByRecipeID: [String: CookServerSnapshot]
    /// When a cook of each recipe ended on this device, until the server has heard: what it holds from before then is the
    /// ended cook's.
    public let cookEndsByRecipeID: [String: String]
    /// The cook's layout choices. Nil until their account was read or they changed one.
    public let recipeLayout: RecipeLayoutRecord?
    public let shoppingList: ShoppingListState?
    public let captureDraft: CaptureDraft?
    /// Captures behind `captureDraft`, next first. Capture shows one at a time, and someone who captured both before
    /// and after signing in has more than one.
    public let waitingCaptures: [NativeWaitingCapture]
    /// Cook logs behind the one shown for the same recipe, next first. A log has one photo, so two logs with a photo
    /// each can't become one.
    public let waitingCookLogs: [SpoonCookLogDraftState]
    public let pendingCaptureImport: NativeQueuedMutation?
    public let captureImportProviderBlocker: String?
    public let pendingMutations: MutationQueue
    public let lastOpenedRoute: String?
    public let savedAt: String

    public init(
        schemaVersion: Int,
        accountID: String? = nil,
        environment: NativeCacheEnvironment? = nil,
        hasCompletedFirstRun: Bool,
        cookProgressByRecipeID: [String: CookModeProgress],
        spoonCookLogDraftsByRecipeID: [String: SpoonCookLogDraftState] = [:],
        cookSessionServerByRecipeID: [String: CookServerSnapshot] = [:],
        cookEndsByRecipeID: [String: String] = [:],
        recipeLayout: RecipeLayoutRecord? = nil,
        shoppingList: ShoppingListState?,
        captureDraft: CaptureDraft?,
        waitingCaptures: [NativeWaitingCapture] = [],
        waitingCookLogs: [SpoonCookLogDraftState] = [],
        pendingCaptureImport: NativeQueuedMutation? = nil,
        captureImportProviderBlocker: String? = nil,
        pendingMutations: MutationQueue,
        lastOpenedRoute: String?,
        savedAt: String
    ) {
        self.schemaVersion = schemaVersion
        self.accountID = accountID
        self.environment = environment
        self.hasCompletedFirstRun = hasCompletedFirstRun
        self.cookProgressByRecipeID = cookProgressByRecipeID
        self.spoonCookLogDraftsByRecipeID = spoonCookLogDraftsByRecipeID
        self.cookSessionServerByRecipeID = cookSessionServerByRecipeID
        self.cookEndsByRecipeID = cookEndsByRecipeID
        self.recipeLayout = recipeLayout
        self.shoppingList = shoppingList
        self.captureDraft = captureDraft
        self.waitingCaptures = waitingCaptures
        self.waitingCookLogs = waitingCookLogs
        self.pendingCaptureImport = pendingCaptureImport
        self.captureImportProviderBlocker = captureImportProviderBlocker
        self.pendingMutations = pendingMutations
        self.lastOpenedRoute = lastOpenedRoute
        self.savedAt = savedAt
    }

    public static func bootstrap(
        shoppingList: ShoppingListState?,
        accountID: String? = nil,
        environment: NativeCacheEnvironment? = nil,
        savedAt: String
    ) -> NativeAppSnapshot {
        NativeAppSnapshot(
            schemaVersion: 1,
            accountID: accountID,
            environment: environment,
            hasCompletedFirstRun: false,
            cookProgressByRecipeID: [:],
            spoonCookLogDraftsByRecipeID: [:],
            shoppingList: shoppingList,
            captureDraft: nil,
            pendingCaptureImport: nil,
            captureImportProviderBlocker: nil,
            pendingMutations: MutationQueue(),
            lastOpenedRoute: nil,
            savedAt: savedAt
        )
    }

    public var pendingMutationCount: Int {
        pendingMutations.mutations.count
    }

    public var offlineState: OfflineState {
        shoppingList == nil
            ? .unavailable
            : .available(snapshotCount: max(1, pendingMutationCount), lastRestoredAt: savedAt)
    }

    public func validated() throws -> NativeAppSnapshot {
        guard schemaVersion == 1 else {
            throw NativeAppSnapshotError.unsupportedSchemaVersion(schemaVersion)
        }

        return self
    }

    public func cookProgress(for recipeID: String) -> CookModeProgress? {
        cookProgressByRecipeID[recipeID]
    }

    public func spoonCookLogDraft(for recipeID: String) -> SpoonCookLogDraftState? {
        spoonCookLogDraftsByRecipeID[recipeID]
    }

    public func isScoped(accountID: String?, environment: NativeCacheEnvironment?) -> Bool {
        self.accountID == accountID && self.environment == environment
    }

    public func completingFirstRun(savedAt: String) -> NativeAppSnapshot {
        copy(hasCompletedFirstRun: true, savedAt: savedAt)
    }

    /// Saves a change made on this device. Finish cooking leaves an end for the server to hear; carrying on with the same
    /// cook takes it back, and starting the next cook does not.
    public func updatingCookProgress(_ progress: CookModeProgress, savedAt: String) -> NativeAppSnapshot {
        let recipeID = progress.recipeID
        let previous = cookProgressByRecipeID[recipeID]
        var nextEnds = cookEndsByRecipeID
        if let finishedAt = progress.finishedAt {
            if previous?.finishedAt != finishedAt {
                nextEnds[recipeID] = finishedAt
            }
        } else if previous?.isFinished == true, previous?.startedAt == progress.startedAt, progress.hasStarted {
            nextEnds[recipeID] = nil
        }
        var nextProgress = cookProgressByRecipeID
        nextProgress[recipeID] = progress

        return copy(cookProgressByRecipeID: nextProgress, cookEndsByRecipeID: nextEnds, savedAt: savedAt)
    }

    /// Saves the progress after an exchange with the server, with the server state to replay against next time.
    /// `heardEnd` is the end the server heard in it; one from a later Finish stays.
    public func updatingCookSync(
        progress: CookModeProgress?,
        server: CookServerSnapshot?,
        heardEnd: String? = nil,
        recipeID: String,
        savedAt: String
    ) -> NativeAppSnapshot {
        var nextProgress = cookProgressByRecipeID
        if let progress {
            nextProgress[recipeID] = progress
        }
        var nextServer = cookSessionServerByRecipeID
        nextServer[recipeID] = server
        var nextEnds = cookEndsByRecipeID
        if nextEnds[recipeID] == heardEnd {
            nextEnds[recipeID] = nil
        }

        return copy(
            cookProgressByRecipeID: nextProgress,
            cookSessionServerByRecipeID: nextServer,
            cookEndsByRecipeID: nextEnds,
            savedAt: savedAt
        )
    }

    public func updatingSpoonCookLogDraft(
        _ draft: SpoonCookLogDraftState?,
        forRecipeID recipeID: String,
        savedAt: String
    ) -> NativeAppSnapshot {
        let trimmedRecipeID = recipeID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedRecipeID.isEmpty else {
            return copy(savedAt: savedAt)
        }

        var nextDrafts = spoonCookLogDraftsByRecipeID
        if let draft = draft?.persistable {
            nextDrafts[draft.recipeID] = draft
        } else {
            nextDrafts.removeValue(forKey: trimmedRecipeID)
        }
        return copy(spoonCookLogDraftsByRecipeID: nextDrafts, savedAt: savedAt)
    }

    /// Shows each cook log that waited behind one that is gone now. This happens when saved work is loaded, not when a
    /// log becomes empty: someone may only be rewriting it.
    func showingWaitingCookLogs() -> NativeAppSnapshot {
        var drafts = spoonCookLogDraftsByRecipeID
        var waiting: [SpoonCookLogDraftState] = []
        for log in waitingCookLogs {
            if drafts[log.recipeID] == nil {
                drafts[log.recipeID] = log
            } else {
                waiting.append(log)
            }
        }
        return copy(spoonCookLogDraftsByRecipeID: drafts, waitingCookLogs: waiting, savedAt: savedAt)
    }

    public func updatingShoppingList(
        _ shoppingList: ShoppingListState,
        queuedMutation: QueuedMutation?,
        savedAt: String
    ) throws -> NativeAppSnapshot {
        let nextMutations: MutationQueue
        if let queuedMutation {
            nextMutations = try pendingMutations.appending(queuedMutation)
        } else {
            nextMutations = pendingMutations
        }

        return copy(
            shoppingList: shoppingList,
            pendingMutations: nextMutations,
            savedAt: savedAt
        )
    }

    public func updatingCaptureDraft(_ captureDraft: CaptureDraft, savedAt: String) -> NativeAppSnapshot {
        recordingCaptureDraft(captureDraft, savedAt: savedAt)
    }

    public func recordingCaptureDraft(_ captureDraft: CaptureDraft, savedAt: String) -> NativeAppSnapshot {
        let draftImportSource = try? captureDraft.importSource()
        let pendingImportMatchesDraft = draftImportSource.map { pendingCaptureImport?.recipeImportSource == $0 } ?? false
        let shouldClearPendingImport = pendingCaptureImport != nil && !pendingImportMatchesDraft
        let shouldClearProviderBlocker = captureImportProviderBlocker != nil && self.captureDraft != captureDraft

        return copy(
            captureDraft: captureDraft,
            pendingCaptureImport: shouldClearPendingImport ? .some(nil) : nil,
            captureImportProviderBlocker: (shouldClearPendingImport || shouldClearProviderBlocker) ? .some(nil) : nil,
            savedAt: savedAt
        )
    }

    public func discardingCaptureDraft(id: String, savedAt: String) -> NativeAppSnapshot {
        guard captureDraft?.id == id else {
            return copy(savedAt: savedAt)
        }
        return showingNextCapture(savedAt: savedAt)
    }

    /// The capture on screen is done with, so the next one takes its place.
    private func showingNextCapture(savedAt: String) -> NativeAppSnapshot {
        let next = waitingCaptures.first
        return copy(
            captureDraft: .some(next?.draft),
            waitingCaptures: Array(waitingCaptures.dropFirst()),
            pendingCaptureImport: .some(next?.pendingImport),
            captureImportProviderBlocker: .some(next?.providerBlocker),
            savedAt: savedAt
        )
    }

    public func recordingCaptureImportRetry(_ mutation: NativeQueuedMutation, savedAt: String) -> NativeAppSnapshot {
        copy(pendingCaptureImport: mutation, captureImportProviderBlocker: .some(nil), savedAt: savedAt)
    }

    public func recordingCaptureImportProviderBlocker(resourceID: String, savedAt: String) -> NativeAppSnapshot {
        let trimmed = resourceID.trimmingCharacters(in: .whitespacesAndNewlines)
        return copy(
            pendingCaptureImport: .some(nil),
            captureImportProviderBlocker: trimmed.isEmpty ? "recipe-import" : trimmed,
            savedAt: savedAt
        )
    }

    public func clearingDrainedCaptureImport(clientMutationIDs: Set<String>, savedAt: String) -> NativeAppSnapshot {
        let isDrained = { (mutation: NativeQueuedMutation?) in mutation.map { clientMutationIDs.contains($0.clientMutationID) } ?? false }
        let remaining = copy(waitingCaptures: waitingCaptures.filter { !isDrained($0.pendingImport) }, savedAt: savedAt)
        return isDrained(pendingCaptureImport) ? remaining.showingNextCapture(savedAt: savedAt) : remaining
    }

    /// Adds the work saved between signing in and the sync that named this account. Two unfinished
    /// cooks of one recipe become one, and a finished cook gives way to a newer one. Two cook logs for one recipe become one, unless each has a photo. Then, as with two
    /// captures, the newer is shown and the older waits behind it.
    func addingWork(from unnamed: NativeAppSnapshot) -> NativeAppSnapshot {
        var progress = cookProgressByRecipeID
        var ends = cookEndsByRecipeID
        for (recipeID, theirs) in unnamed.cookProgressByRecipeID {
            guard let own = progress[recipeID] else {
                progress[recipeID] = theirs
                continue
            }
            let (older, newer) = Self.isTime(theirs.updatedAt, before: own.updatedAt) ? (theirs, own) : (own, theirs)
            progress[recipeID] = older.continued(by: newer)
        }
        for (recipeID, end) in unnamed.cookEndsByRecipeID where !Self.isTime(end, before: ends[recipeID]) {
            ends[recipeID] = end
        }
        var cookLogs = spoonCookLogDraftsByRecipeID
        var waitingCookLogs = unnamed.waitingCookLogs + waitingCookLogs
        for (recipeID, newer) in unnamed.spoonCookLogDraftsByRecipeID {
            if let older = cookLogs[recipeID], older.stagedPhoto != nil, newer.stagedPhoto != nil {
                waitingCookLogs.insert(older, at: unnamed.waitingCookLogs.count)
                cookLogs[recipeID] = newer
            } else {
                cookLogs[recipeID] = cookLogs[recipeID]?.adding(newer) ?? newer
            }
        }
        var waiting = unnamed.waitingCaptures
        if let captureDraft, unnamed.captureDraft != nil {
            waiting.append(NativeWaitingCapture(draft: captureDraft, pendingImport: pendingCaptureImport, providerBlocker: captureImportProviderBlocker))
        }
        let shown = unnamed.captureDraft == nil ? self : unnamed
        return copy(
            hasCompletedFirstRun: true,
            cookProgressByRecipeID: progress,
            spoonCookLogDraftsByRecipeID: cookLogs,
            cookEndsByRecipeID: ends,
            captureDraft: .some(shown.captureDraft),
            waitingCaptures: waiting + waitingCaptures,
            waitingCookLogs: waitingCookLogs,
            pendingCaptureImport: .some(shown.pendingCaptureImport),
            captureImportProviderBlocker: .some(shown.captureImportProviderBlocker),
            lastOpenedRoute: .some(unnamed.lastOpenedRoute ?? lastOpenedRoute),
            savedAt: unnamed.savedAt
        )
    }

    public func updatingRecipeLayout(_ recipeLayout: RecipeLayoutRecord, savedAt: String) -> NativeAppSnapshot {
        copy(recipeLayout: recipeLayout, savedAt: savedAt)
    }

    private static func isTime(_ time: String, before other: String?) -> Bool {
        guard let other = other.flatMap(NativeSyncClockFormatting.date(from:)), let time = NativeSyncClockFormatting.date(from: time) else {
            return false
        }
        return time < other
    }

    /// Whether anything in here was made on this device and may be nowhere else.
    var holdsWork: Bool {
        captureDraft != nil || pendingCaptureImport != nil || !cookProgressByRecipeID.isEmpty || !cookEndsByRecipeID.isEmpty
            || !spoonCookLogDraftsByRecipeID.isEmpty || !waitingCookLogs.isEmpty || !pendingMutations.mutations.isEmpty
            || !(recipeLayout?.changes.isEmpty ?? true)
    }

    public func recordingOpenedRoute(_ route: AppRoute, savedAt: String) -> NativeAppSnapshot {
        copy(lastOpenedRoute: route.stateIdentifier, savedAt: savedAt)
    }

    public func copyForCacheMigration(pendingMutations: MutationQueue) -> NativeAppSnapshot {
        copy(pendingMutations: pendingMutations, savedAt: savedAt)
    }

    private func copy(
        hasCompletedFirstRun: Bool? = nil,
        cookProgressByRecipeID: [String: CookModeProgress]? = nil,
        spoonCookLogDraftsByRecipeID: [String: SpoonCookLogDraftState]? = nil,
        cookSessionServerByRecipeID: [String: CookServerSnapshot]? = nil,
        cookEndsByRecipeID: [String: String]? = nil,
        recipeLayout: RecipeLayoutRecord? = nil,
        shoppingList: ShoppingListState?? = nil,
        captureDraft: CaptureDraft?? = nil,
        waitingCaptures: [NativeWaitingCapture]? = nil,
        waitingCookLogs: [SpoonCookLogDraftState]? = nil,
        pendingCaptureImport: NativeQueuedMutation?? = nil,
        captureImportProviderBlocker: String?? = nil,
        pendingMutations: MutationQueue? = nil,
        lastOpenedRoute: String?? = nil,
        savedAt: String
    ) -> NativeAppSnapshot {
        NativeAppSnapshot(
            schemaVersion: schemaVersion,
            accountID: accountID,
            environment: environment,
            hasCompletedFirstRun: hasCompletedFirstRun ?? self.hasCompletedFirstRun,
            cookProgressByRecipeID: cookProgressByRecipeID ?? self.cookProgressByRecipeID,
            spoonCookLogDraftsByRecipeID: spoonCookLogDraftsByRecipeID ?? self.spoonCookLogDraftsByRecipeID,
            cookSessionServerByRecipeID: cookSessionServerByRecipeID ?? self.cookSessionServerByRecipeID,
            cookEndsByRecipeID: cookEndsByRecipeID ?? self.cookEndsByRecipeID,
            recipeLayout: recipeLayout ?? self.recipeLayout,
            shoppingList: shoppingList ?? self.shoppingList,
            captureDraft: captureDraft ?? self.captureDraft,
            waitingCaptures: waitingCaptures ?? self.waitingCaptures,
            waitingCookLogs: waitingCookLogs ?? self.waitingCookLogs,
            pendingCaptureImport: pendingCaptureImport ?? self.pendingCaptureImport,
            captureImportProviderBlocker: captureImportProviderBlocker ?? self.captureImportProviderBlocker,
            pendingMutations: pendingMutations ?? self.pendingMutations,
            lastOpenedRoute: lastOpenedRoute ?? self.lastOpenedRoute,
            savedAt: savedAt
        )
    }
}

extension NativeAppSnapshot {
    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case accountID
        case environment
        case hasCompletedFirstRun
        case cookProgressByRecipeID
        case spoonCookLogDraftsByRecipeID
        case cookSessionServerByRecipeID
        case cookEndsByRecipeID
        case recipeLayout
        case shoppingList
        case captureDraft
        case waitingCaptures
        case waitingCookLogs
        case pendingCaptureImport
        case captureImportProviderBlocker
        case pendingMutations
        case lastOpenedRoute
        case savedAt
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            schemaVersion: try container.decode(Int.self, forKey: .schemaVersion),
            accountID: try container.decodeIfPresent(String.self, forKey: .accountID),
            environment: try container.decodeIfPresent(NativeCacheEnvironment.self, forKey: .environment),
            hasCompletedFirstRun: try container.decode(Bool.self, forKey: .hasCompletedFirstRun),
            cookProgressByRecipeID: try container.decode([String: CookModeProgress].self, forKey: .cookProgressByRecipeID),
            spoonCookLogDraftsByRecipeID: try container.decodeIfPresent([String: SpoonCookLogDraftState].self, forKey: .spoonCookLogDraftsByRecipeID) ?? [:],
            cookSessionServerByRecipeID: try container.decodeIfPresent([String: CookServerSnapshot].self, forKey: .cookSessionServerByRecipeID) ?? [:],
            cookEndsByRecipeID: try container.decodeIfPresent([String: String].self, forKey: .cookEndsByRecipeID) ?? [:],
            recipeLayout: try container.decodeIfPresent(RecipeLayoutRecord.self, forKey: .recipeLayout),
            shoppingList: try container.decodeIfPresent(ShoppingListState.self, forKey: .shoppingList),
            captureDraft: try container.decodeIfPresent(CaptureDraft.self, forKey: .captureDraft),
            waitingCaptures: try container.decodeIfPresent([NativeWaitingCapture].self, forKey: .waitingCaptures) ?? [],
            waitingCookLogs: try container.decodeIfPresent([SpoonCookLogDraftState].self, forKey: .waitingCookLogs) ?? [],
            pendingCaptureImport: try container.decodeIfPresent(NativeQueuedMutation.self, forKey: .pendingCaptureImport),
            captureImportProviderBlocker: try container.decodeIfPresent(String.self, forKey: .captureImportProviderBlocker),
            pendingMutations: try container.decode(MutationQueue.self, forKey: .pendingMutations),
            lastOpenedRoute: try container.decodeIfPresent(String.self, forKey: .lastOpenedRoute),
            savedAt: try container.decode(String.self, forKey: .savedAt)
        )
    }
}

public enum NativeAppStateLocation {
    public static let appDirectoryName = "Spoonjoy"
    public static let fileName = "native-app-state.json"

    public static func defaultFileURL(
        applicationSupportURLs: [URL]? = nil,
        fileManager: FileManager = .default,
        temporaryDirectory: URL = URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
    ) -> URL {
        let baseURL = (applicationSupportURLs ?? fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)).first ??
            temporaryDirectory
        let directoryURL = baseURL.appendingPathComponent(appDirectoryName, isDirectory: true)
        try? fileManager.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        return directoryURL.appendingPathComponent(fileName)
    }
}

/// Cook progress and an opened route recorded before the launch restore knows whose kitchen is on screen. They wait
/// in their own file beside the app state, so an app killed before the restore finishes replays them at the next
/// launch instead of losing them.
public struct NativeLaunchPendingRecords: Codable, Equatable {
    public var cookProgress: [CookModeProgress]
    public var routeStateIdentifier: String?

    public init(cookProgress: [CookModeProgress] = [], routeStateIdentifier: String? = nil) {
        self.cookProgress = cookProgress
        self.routeStateIdentifier = routeStateIdentifier
    }

    /// How old a pending record may be and still replay. A clear that failed would otherwise replay it every launch.
    public static let replayWindow: TimeInterval = 24 * 60 * 60

    /// The progress worth replaying: the newest per recipe (records can arrive out of order), unless older than the
    /// replay window or than what the kitchen already holds. A record without a readable time cannot be aged, so it
    /// is dropped; held progress without one counts as oldest.
    public func progressToReplay(over current: [String: CookModeProgress], at now: Date) -> [CookModeProgress] {
        // One slot per recipe, in the order recipes first appear.
        var newest: [(progress: CookModeProgress, time: Date)] = []
        for progress in cookProgress {
            guard let time = Self.time(of: progress), now.timeIntervalSince(time) <= Self.replayWindow else {
                continue
            }
            if let slot = newest.firstIndex(where: { $0.progress.recipeID == progress.recipeID }) {
                if time >= newest[slot].time {
                    newest[slot] = (progress, time)
                }
            } else {
                newest.append((progress, time))
            }
        }
        return newest.filter { candidate in
            guard let held = current[candidate.progress.recipeID], let heldTime = Self.time(of: held) else {
                return true
            }
            return candidate.time >= heldTime
        }.map(\.progress)
    }

    private static func time(of progress: CookModeProgress) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: progress.updatedAt) {
            return date
        }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: progress.updatedAt)
    }
}

/// The app state file: the snapshot in use, written as it always was, and beside it the work of whoever else has used
/// this device. Theirs stays until they sign in again, and no other account is shown it.
/// Public because `NativeAppStateStore` stores it: app code that holds a store needs this type to link in Release.
public struct NativeAppStateFile: Codable, Equatable {
    private enum CodingKeys: String, CodingKey {
        case setAside
    }

    var current: NativeAppSnapshot
    var setAside: [NativeAppSnapshot] = []

    init(current: NativeAppSnapshot) {
        self.current = current
    }

    public init(from decoder: Decoder) throws {
        current = try NativeAppSnapshot(from: decoder)
        setAside = try decoder.container(keyedBy: CodingKeys.self).decodeIfPresent([NativeAppSnapshot].self, forKey: .setAside) ?? []
    }

    public func encode(to encoder: Encoder) throws {
        try current.encode(to: encoder)
        if !setAside.isEmpty {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(setAside, forKey: .setAside)
        }
    }

    func snapshot(accountID: String?, environment: NativeCacheEnvironment?) -> NativeAppSnapshot? {
        ([current] + setAside).first { $0.isScoped(accountID: accountID, environment: environment) }
    }

    /// Puts `snapshot` in use. The one it takes over from is set aside if it belongs to someone else and holds work.
    mutating func use(_ snapshot: NativeAppSnapshot) {
        let previous = current
        current = snapshot
        setAside.removeAll { $0.isScoped(accountID: snapshot.accountID, environment: snapshot.environment) }
        if previous.holdsWork, !previous.isScoped(accountID: snapshot.accountID, environment: snapshot.environment) {
            setAside.append(previous)
        }
    }
}

struct NativeForgottenAppWork {
    let snapshots: [NativeAppSnapshot]
    let stagedMediaIDs: Set<String>
}

private struct NativeAppSavedMediaOwner: Codable, Equatable {
    let accountID: String?
    let environment: NativeCacheEnvironment?
    let stagedMediaIDs: Set<String>
}

private struct NativeAppWorkOwnerBinding: Codable, Equatable {
    let unnamedOwner: String
    let accountID: String
    let environment: NativeCacheEnvironment?
}

private struct NativeAppSavedMediaIndex: Codable, Equatable {
    var owners: [NativeAppSavedMediaOwner] = []
    var bindings: [NativeAppWorkOwnerBinding] = []

    init(snapshots: [NativeAppSnapshot] = []) {
        refresh(snapshots)
    }

    mutating func refresh(_ snapshots: [NativeAppSnapshot]) {
        owners = []
        for snapshot in snapshots {
            let IDs = Set((snapshot.waitingCookLogs + Array(snapshot.spoonCookLogDraftsByRecipeID.values))
                .compactMap { $0.stagedPhoto?.localStageID })
            if !IDs.isEmpty {
                owners.append(NativeAppSavedMediaOwner(
                    accountID: snapshot.accountID,
                    environment: snapshot.environment,
                    stagedMediaIDs: IDs
                ))
            }
        }
    }

    mutating func bind(_ unnamedOwner: String, to account: NativeAppSnapshot) {
        guard let accountID = account.accountID else { return }
        bindings.removeAll { $0.unnamedOwner == unnamedOwner && $0.environment == account.environment }
        bindings.append(NativeAppWorkOwnerBinding(
            unnamedOwner: unnamedOwner,
            accountID: accountID,
            environment: account.environment
        ))
    }

    func ownersIncludingBindings(_ owners: Set<String>, in environment: NativeCacheEnvironment) -> Set<String> {
        var result = owners
        var changed = true
        while changed {
            let previous = result
            for binding in bindings where binding.environment == environment &&
                result.contains(binding.unnamedOwner) {
                result.insert(binding.accountID)
            }
            changed = previous != result
        }
        return result
    }

    mutating func forget(_ ownersToForget: Set<String>, in environment: NativeCacheEnvironment) -> Set<String> {
        let matches = owners.filter {
            $0.environment == environment && $0.accountID.map(ownersToForget.contains) == true
        }
        owners.removeAll {
            $0.environment == environment && $0.accountID.map(ownersToForget.contains) == true
        }
        bindings.removeAll {
            $0.environment == environment &&
                (ownersToForget.contains($0.unnamedOwner) || ownersToForget.contains($0.accountID))
        }
        return Set(matches.flatMap(\.stagedMediaIDs))
    }
}

private final class NativeAppStateWriteFence: @unchecked Sendable {
    private struct OwnerScope: Hashable {
        let filePath: String
        let accountID: String
        let environment: NativeCacheEnvironment?
    }

    static let shared = NativeAppStateWriteFence()
    private let lock = NSRecursiveLock()
    private var forgotten = Set<OwnerScope>()

    func withWriteLock<Value>(
        fileURL: URL,
        requiring snapshot: NativeAppSnapshot,
        alsoOwner: String? = nil,
        _ operation: () throws -> Value
    ) throws -> Value {
        lock.lock()
        defer { lock.unlock() }
        if let accountID = snapshot.accountID,
           forgotten.contains(scope(fileURL: fileURL, accountID: accountID, environment: snapshot.environment)) {
            throw NativeAppStateStoreError.ownerForgotten
        }
        if let alsoOwner,
           forgotten.contains(scope(fileURL: fileURL, accountID: alsoOwner, environment: snapshot.environment)) {
            throw NativeAppStateStoreError.ownerForgotten
        }
        return try operation()
    }

    func forgetting<Value>(
        _ owners: Set<String>,
        in environment: NativeCacheEnvironment,
        fileURL: URL,
        _ operation: () throws -> Value
    ) throws -> Value {
        lock.lock()
        defer { lock.unlock() }
        for owner in owners {
            forgotten.insert(scope(fileURL: fileURL, accountID: owner, environment: environment))
        }
        return try operation()
    }

    func markForgotten(_ owners: Set<String>, in environment: NativeCacheEnvironment, fileURL: URL) {
        lock.lock()
        defer { lock.unlock() }
        for owner in owners {
            forgotten.insert(scope(fileURL: fileURL, accountID: owner, environment: environment))
        }
    }

    private func scope(fileURL: URL, accountID: String, environment: NativeCacheEnvironment?) -> OwnerScope {
        OwnerScope(filePath: fileURL.standardizedFileURL.path, accountID: accountID, environment: environment)
    }
}

enum NativeAppStateStoreError: Error, Equatable {
    case ownerForgotten
}

public struct NativeAppStateStore {
    private let store: JSONFileStore<NativeAppStateFile>
    private let pendingLaunchStore: JSONFileStore<NativeLaunchPendingRecords>
    private let savedMediaIndex: JSONFileStore<NativeAppSavedMediaIndex>
    private let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
        store = JSONFileStore<NativeAppStateFile>(fileURL: fileURL)
        pendingLaunchStore = JSONFileStore<NativeLaunchPendingRecords>(
            fileURL: fileURL.deletingPathExtension().appendingPathExtension("launch-pending.json")
        )
        savedMediaIndex = JSONFileStore<NativeAppSavedMediaIndex>(
            fileURL: fileURL.deletingPathExtension().appendingPathExtension("media-index.json")
        )
    }

    /// What earlier launches recorded before their restore finished. A missing or unreadable file reads as empty:
    /// a lost replay costs one step, and must never block the launch.
    public func loadPendingLaunchRecords() -> NativeLaunchPendingRecords {
        (try? pendingLaunchStore.load())?.value ?? NativeLaunchPendingRecords()
    }

    public func savePendingLaunchRecords(_ records: NativeLaunchPendingRecords) throws {
        try pendingLaunchStore.save(records)
    }

    public func clearPendingLaunchRecords() throws {
        try pendingLaunchStore.delete()
    }

    /// The snapshot in use, whoever it belongs to.
    public func loadOrCreate(fallback: NativeAppSnapshot) throws -> JSONFileStoreRecord<NativeAppSnapshot> {
        if let record = try store.load() {
            return JSONFileStoreRecord(value: try record.value.current.validated(), source: record.source)
        }

        return JSONFileStoreRecord(value: fallback, source: .fallback)
    }

    /// What is saved for the account and environment of `fallback`, or `fallback` when that is nothing.
    public func loadOwn(fallback: NativeAppSnapshot) throws -> NativeAppSnapshot {
        try store.load()?.value.snapshot(accountID: fallback.accountID, environment: fallback.environment)?.validated() ?? fallback
    }

    /// Saves `snapshot`, which must be built on `loadOwn` for its account. Another account's work is set aside, not replaced.
    public func save(_ snapshot: NativeAppSnapshot) throws {
        let snapshot = try snapshot.validated()
        try NativeAppStateWriteFence.shared.withWriteLock(fileURL: fileURL, requiring: snapshot) {
            var file = try store.load()?.value ?? NativeAppStateFile(current: snapshot)
            file.use(snapshot)
            var media = (try? savedMediaIndex.load()?.value) ?? NativeAppSavedMediaIndex()
            media.refresh([file.current] + file.setAside)
            try savedMediaIndex.save(media)
            try store.save(file)
        }
    }

    /// Gives `account` the work saved between its sign-in and the sync that named it, if there is any.
    func giveWork(of unnamedOwner: String, to account: NativeAppSnapshot) throws {
        try NativeAppStateWriteFence.shared.withWriteLock(fileURL: fileURL, requiring: account, alsoOwner: unnamedOwner) {
            var media = (try? savedMediaIndex.load()?.value) ?? NativeAppSavedMediaIndex()
            media.bind(unnamedOwner, to: account)
            guard var file = try store.load()?.value,
                  let unnamed = file.snapshot(accountID: unnamedOwner, environment: account.environment) else {
                try savedMediaIndex.save(media)
                return
            }
            let own = try loadOwn(fallback: account)
            if file.current == unnamed {
                file.current = own
            }
            file.setAside.removeAll { $0 == unnamed }
            file.use(own.addingWork(from: unnamed))
            media.refresh([file.current] + file.setAside)
            try savedMediaIndex.save(media)
            try store.save(file)
        }
    }

    /// Forgets the work of `owners` in `environment` and returns its drafts and staged photos. `signedOut` takes its place
    /// if it was in use, and the place of a file that can't be read. Other cooks' work remains untouched.
    func forget(_ owners: Set<String>, in environment: NativeCacheEnvironment, leaving signedOut: NativeAppSnapshot) throws -> NativeForgottenAppWork {
        try NativeAppStateWriteFence.shared.forgetting(owners, in: environment, fileURL: fileURL) {
            let saved: NativeAppStateFile?
            do {
                saved = try store.load()?.value
            } catch {
                var media = (try? savedMediaIndex.load()?.value) ?? NativeAppSavedMediaIndex()
                let ownersToForget = media.ownersIncludingBindings(owners, in: environment)
                NativeAppStateWriteFence.shared.markForgotten(ownersToForget, in: environment, fileURL: fileURL)
                let stagedMediaIDs = media.forget(ownersToForget, in: environment)
                try savedMediaIndex.save(media)
                try store.save(NativeAppStateFile(current: signedOut))
                return NativeForgottenAppWork(snapshots: [], stagedMediaIDs: stagedMediaIDs)
            }

            guard var file = saved else {
                var media = (try? savedMediaIndex.load()?.value) ?? NativeAppSavedMediaIndex()
                let ownersToForget = media.ownersIncludingBindings(owners, in: environment)
                NativeAppStateWriteFence.shared.markForgotten(ownersToForget, in: environment, fileURL: fileURL)
                let stagedMediaIDs = media.forget(ownersToForget, in: environment)
                try savedMediaIndex.save(media)
                return NativeForgottenAppWork(snapshots: [], stagedMediaIDs: stagedMediaIDs)
            }
            var media = (try? savedMediaIndex.load()?.value) ?? NativeAppSavedMediaIndex(snapshots: [file.current] + file.setAside)
            let ownersToForget = media.ownersIncludingBindings(owners, in: environment)
            NativeAppStateWriteFence.shared.markForgotten(ownersToForget, in: environment, fileURL: fileURL)
            let isDeleted = { (snapshot: NativeAppSnapshot) in snapshot.environment == environment && snapshot.accountID.map(ownersToForget.contains) == true }
            let theirs = ([file.current] + file.setAside).filter(isDeleted)
            let stagedMediaIDs = media.forget(ownersToForget, in: environment)
                .union(theirs.flatMap { snapshot in
                    (snapshot.waitingCookLogs + Array(snapshot.spoonCookLogDraftsByRecipeID.values))
                        .compactMap { $0.stagedPhoto?.localStageID }
                })
            file.setAside.removeAll(where: isDeleted)
            if isDeleted(file.current) {
                file.current = signedOut
            }
            try savedMediaIndex.save(media)
            try store.save(file)
            return NativeForgottenAppWork(snapshots: theirs, stagedMediaIDs: stagedMediaIDs)
        }
    }
}
