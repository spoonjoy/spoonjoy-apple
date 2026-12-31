import Foundation
#if canImport(OSLog)
import OSLog
#endif

public enum NativeSyncBootstrapRequest {
    public static func defaultRequest(cursor: PaginationCursor?) -> APIRequestBuilder {
        PrivateSyncRequests.sync(cursor: cursor, limit: 20)
    }
}

public struct NativeSyncData: Decodable, Equatable, Sendable {
    public let freshness: NativeSyncFreshness
    public let entries: [NativeSyncEntry]
    public let nextCursor: PaginationCursor?
    public let hasMore: Bool
    /// What the server called itself, when the app filed the page under the server's address instead (`scoped(to:)`).
    var serverEnvironment: NativeCacheEnvironment?

    private enum CodingKeys: String, CodingKey {
        case freshness
        case entries
        case nextCursor
        case hasMore
    }
}

public struct NativeSyncFreshness: Decodable, Equatable, Sendable {
    public let accountID: String
    public let environment: NativeCacheEnvironment
    public let schemaVersion: Int
    public let sourceEndpoint: String
    public let generatedAt: String
    public let lastValidatedAt: String

    private enum CodingKeys: String, CodingKey {
        case accountID = "accountId"
        case environment
        case schemaVersion
        case sourceEndpoint
        case generatedAt
        case lastValidatedAt
    }
}

extension NativeSyncData {
    /// The page filed under the server the app talks to. The app keys a preview or a server the cook chose by its
    /// address, while the server only knows its own kind: `preview`, or `local` or `production` for a self-hosted one
    /// (#536). A page left under the server's own word is stored where the kitchen never looks, so it shows empty.
    func scoped(to environment: NativeCacheEnvironment?) -> NativeSyncData {
        guard let environment, case .previewHost = environment else {
            return self
        }
        return NativeSyncData(
            freshness: NativeSyncFreshness(
                accountID: freshness.accountID,
                environment: environment,
                schemaVersion: freshness.schemaVersion,
                sourceEndpoint: freshness.sourceEndpoint,
                generatedAt: freshness.generatedAt,
                lastValidatedAt: freshness.lastValidatedAt
            ),
            entries: entries,
            nextCursor: nextCursor,
            hasMore: hasMore,
            serverEnvironment: freshness.environment
        )
    }
}

public enum NativeSyncEntryKind: String, Codable, Equatable, Hashable, Sendable {
    case profile
    case notificationPreferences
    case recipe
    case cookbook
    case spoon
    case shoppingItem
    /// The meal plan, one record this device writes (`MealPlanSync`). The account sync never sends it.
    case mealPlan
    /// The cook's whole Saved list, in one record. It comes from its own route, never from account sync.
    case savedRecipes
    /// The cook's tags, categories and tools (`KitchenOrganizers`), one record. Account sync doesn't carry them; the app
    /// reads them from their own endpoint.
    case organizers
    /// The cook's households, one record this device writes (`HouseholdSync`). The account sync never sends it.
    case households
}

public enum NativeSyncEntryAction: String, Codable, Equatable, Sendable {
    case upsert
    case delete
}

public enum NativeSyncResourceType: String, Codable, Equatable, Hashable, Sendable {
    case profile
    case notificationPreferences
    case recipe
    case cookbook
    case spoon
    case shoppingItem
}

public struct NativeSyncEntry: Decodable, Equatable, Sendable {
    public let action: NativeSyncEntryAction
    public let kind: NativeSyncEntryKind
    public let resourceID: String
    public let updatedAt: String
    public let payload: JSONValue?
    public let tombstone: NativeSyncTombstone?

    private enum CodingKeys: String, CodingKey {
        case action
        case kind
        case resourceID = "resourceId"
        case updatedAt
        case payload
        case tombstone
    }
}

public struct NativeSyncTombstone: Codable, Equatable, Sendable {
    public let resourceType: NativeSyncResourceType
    public let resourceID: String
    public let parentResourceID: String?
    public let title: String?
    public let deletedAt: String
    public let updatedAt: String

    public var token: String { resourceID }

    public init(
        resourceType: NativeSyncResourceType,
        resourceID: String,
        parentResourceID: String?,
        title: String?,
        deletedAt: String,
        updatedAt: String
    ) {
        self.resourceType = resourceType
        self.resourceID = resourceID
        self.parentResourceID = parentResourceID
        self.title = title
        self.deletedAt = deletedAt
        self.updatedAt = updatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case resourceType
        case resourceID = "resourceId"
        case parentResourceID = "parentResourceId"
        case title
        case deletedAt
        case updatedAt
    }
}

public enum NativeSyncCheckpointError: Error, Equatable, Sendable {
    case emptyGlobalCursor
    case emptyShoppingCursor
    case emptyUpdatedAt
}

public struct NativeSyncCheckpoint: Codable, Equatable, Sendable {
    public let globalCursor: PaginationCursor?
    public let shoppingCursor: ShoppingSyncCursor?
    public let updatedAt: String

    public init(
        globalCursor: PaginationCursor?,
        shoppingCursor: ShoppingSyncCursor?,
        updatedAt: String
    ) throws {
        let updatedAt = updatedAt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !updatedAt.isEmpty else {
            throw NativeSyncCheckpointError.emptyUpdatedAt
        }

        self.globalCursor = globalCursor
        self.shoppingCursor = shoppingCursor
        self.updatedAt = updatedAt
    }

    public init(globalCursorRaw: String?, shoppingCursorRaw: String?, updatedAt: String) throws {
        let globalCursor = try Self.cursor(rawValue: globalCursorRaw, emptyError: .emptyGlobalCursor, make: PaginationCursor.init(rawValue:))
        let shoppingCursor = try Self.cursor(rawValue: shoppingCursorRaw, emptyError: .emptyShoppingCursor, make: ShoppingSyncCursor.init(rawValue:))
        try self.init(globalCursor: globalCursor, shoppingCursor: shoppingCursor, updatedAt: updatedAt)
    }

    public func updating(
        globalCursor: PaginationCursor?,
        shoppingCursor: ShoppingSyncCursor?,
        at updatedAt: String
    ) throws -> NativeSyncCheckpoint {
        try NativeSyncCheckpoint(globalCursor: globalCursor, shoppingCursor: shoppingCursor, updatedAt: updatedAt)
    }

    private static func cursor<Cursor>(
        rawValue: String?,
        emptyError: NativeSyncCheckpointError,
        make: (String) -> Cursor?
    ) throws -> Cursor? {
        guard let rawValue else {
            return nil
        }
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let cursor = make(trimmed) else {
            throw emptyError
        }
        return cursor
    }
}

public enum NativeSyncStoreError: Error, Equatable, Sendable {
    case missingCheckpoint
    case unavailable(String)
    /// The account was deleted on the server, so nothing is kept for it any more.
    case accountDeleted
}

public struct NativeSyncCachedRecord: Codable, Equatable, Sendable {
    public let kind: NativeSyncEntryKind
    public let resourceID: String
    public let payload: JSONValue
    public let serverRevision: NativeServerRevision?

    public init(kind: NativeSyncEntryKind, resourceID: String, payload: JSONValue, serverRevision: NativeServerRevision?) {
        self.kind = kind
        self.resourceID = resourceID
        self.payload = payload
        self.serverRevision = serverRevision
    }

    public var cacheKey: String {
        "\(kind.rawValue):\(resourceID)"
    }
}

public struct NativeSyncApplyResult: Equatable, Sendable {
    public let upsertedCacheKeys: [String]
    public let removedCacheKeys: [String]
    public let tombstones: [NativeSyncTombstone]
}

public struct NativeSyncSnapshot: Codable, Equatable, Sendable {
    public let accountID: String?
    public let environment: NativeCacheEnvironment?
    public let checkpoint: NativeSyncCheckpoint?
    public let queue: NativeMutationQueue
    public let cachedRecords: [NativeSyncCachedRecord]
    public let tombstones: [NativeSyncTombstone]
    /// Pending edits kept for other accounts, and edits made before a sync named the account.
    public let parkedQueues: [NativeParkedMutationQueue]

    public static let empty = NativeSyncSnapshot(
        accountID: nil,
        environment: nil,
        checkpoint: nil,
        queue: NativeMutationQueue(),
        cachedRecords: [],
        tombstones: []
    )

    public init(
        accountID: String? = nil,
        environment: NativeCacheEnvironment? = nil,
        checkpoint: NativeSyncCheckpoint?,
        queue: NativeMutationQueue,
        cachedRecords: [NativeSyncCachedRecord] = [],
        tombstones: [NativeSyncTombstone] = [],
        parkedQueues: [NativeParkedMutationQueue] = []
    ) {
        self.accountID = accountID
        self.environment = environment
        self.checkpoint = checkpoint
        self.queue = queue
        self.cachedRecords = cachedRecords
        self.tombstones = tombstones
        self.parkedQueues = parkedQueues
    }
}

extension NativeSyncSnapshot {
    private enum CodingKeys: String, CodingKey {
        case accountID
        case environment
        case checkpoint
        case queue
        case cachedRecords
        case tombstones
        case parkedQueues
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        accountID = try container.decodeIfPresent(String.self, forKey: .accountID)
        environment = try container.decodeIfPresent(NativeCacheEnvironment.self, forKey: .environment)
        checkpoint = try container.decodeIfPresent(NativeSyncCheckpoint.self, forKey: .checkpoint)
        queue = try container.decodeIfPresent(NativeMutationQueue.self, forKey: .queue) ?? NativeMutationQueue()
        cachedRecords = try container.decodeIfPresent([NativeSyncCachedRecord].self, forKey: .cachedRecords) ?? []
        tombstones = try container.decodeIfPresent([NativeSyncTombstone].self, forKey: .tombstones) ?? []
        parkedQueues = try container.decodeIfPresent([NativeParkedMutationQueue].self, forKey: .parkedQueues) ?? []
    }
}

public struct NativeSyncTombstoneLog: Equatable, Sendable {
    public private(set) var entries: [NativeSyncTombstone]

    public init(_ entries: [NativeSyncTombstone] = []) {
        self.entries = entries
    }

    public mutating func append(_ tombstone: NativeSyncTombstone) {
        entries.append(tombstone)
    }

    public func map<T>(_ transform: (NativeSyncTombstone) -> T) throws -> [T] {
        entries.map(transform)
    }
}

public protocol NativeSyncStore: Actor {
    func loadQueue() throws -> NativeMutationQueue
    func saveQueue(_ queue: NativeMutationQueue) throws
    func saveQueue(_ queue: NativeMutationQueue, accountID: String?, environment: NativeCacheEnvironment?) throws
    func saveQueue(
        _ queue: NativeMutationQueue,
        accountID: String?,
        environment: NativeCacheEnvironment?,
        upsertingCachedRecords cachedRecords: [NativeSyncCachedRecord],
        deletingCachedRecordKeys deletedCacheKeys: Set<String>
    ) throws
    func loadCheckpoint() throws -> NativeSyncCheckpoint
    func saveCheckpoint(_ checkpoint: NativeSyncCheckpoint) throws
    func clearCheckpoint() throws
    func appendTombstone(_ tombstone: NativeSyncTombstone) throws
    func cachedRecord(kind: NativeSyncEntryKind, resourceID: String) throws -> NativeSyncCachedRecord?
    func apply(syncData: NativeSyncData, validatedAt: Date) throws -> NativeSyncApplyResult
    func loadSnapshot() throws -> NativeSyncSnapshot
    /// Reads and rewrites the queue in one step of this actor, so no other writer can change the queue in between.
    /// Every change to a live queue goes through here; nothing writes back a queue it loaded earlier.
    ///
    /// `transform` receives the stored state with the queue that belongs to `accountID` and `environment`: the stored
    /// queue when the stored scope matches, otherwise an empty queue. The store saves what `transform` returns under
    /// that scope and returns what it saved.
    @discardableResult
    func updateQueue(
        accountID: String?,
        environment: NativeCacheEnvironment?,
        _ transform: @Sendable (NativeSyncSnapshot) throws -> NativeQueueUpdate
    ) throws -> NativeQueueUpdate
    /// The changes queued now for one account, in order and without their staged photos, also while the store serves another.
    func queuedMutations(accountID: String?, environment: NativeCacheEnvironment?) throws -> [NativeQueuedMutation]
    /// Removes everything kept for an account that was deleted on the server, whichever account the store serves now,
    /// and leaves every other account's data alone. A sync still running for it can't save anything afterwards: `apply`
    /// and `updateQueue` throw `accountDeleted`. Returns the edits it removed.
    @discardableResult
    func forgetAccount(_ accountID: String, environment: NativeCacheEnvironment) throws -> NativeMutationQueue
    /// Whether a damaged file of saved changes was put aside and nobody has been told yet.
    func hasUnseenDamagedFile() -> Bool
    /// The person has been told. The files stay.
    func markDamagedFilesSeen() throws
    /// Whether this queued change can be sent now. One that is in the file waits while the file can't be written, and so
    /// does every change while the file still holds one that has left the queue: once the app closed, the old file would
    /// send it again, after changes made later.
    func canSend(_ clientMutationID: String) -> Bool
}

public extension NativeSyncStore {
    /// A store with no file has nothing to fall back to.
    func canSend(_: String) -> Bool { true }
    func hasUnseenDamagedFile() -> Bool { false }
    func markDamagedFilesSeen() throws {}
}

/// What one `updateQueue` step writes: the next queue and the cache records that change with it.
public struct NativeQueueUpdate: Sendable {
    public let queue: NativeMutationQueue
    public let upsertingCachedRecords: [NativeSyncCachedRecord]
    public let deletingCachedRecordKeys: Set<String>
    /// The sign-in whose edits `queue` has taken over. The same save empties its own entry.
    let takingOverFrom: String?

    /// What a store that can't write this to its file does about it.
    /// Public because the update stores it: other modules that hold an update need this type to link in Release.
    public enum NotWritten: Sendable {
        /// Keeps it in memory, and fails.
        case fail
        /// Goes back to what it had, and fails.
        case takeBack
        /// Keeps it in memory, where a later write takes it along, and says so in `isWritten`.
        case keep
    }

    private(set) var ifNotWritten = NotWritten.fail
    /// Whether what the store returns is in its file too.
    fileprivate(set) var isWritten = true

    public init(
        queue: NativeMutationQueue,
        upsertingCachedRecords: [NativeSyncCachedRecord] = [],
        deletingCachedRecordKeys: Set<String> = []
    ) {
        self.init(queue: queue, upsertingCachedRecords: upsertingCachedRecords, deletingCachedRecordKeys: deletingCachedRecordKeys, takingOverFrom: nil)
    }

    init(
        queue: NativeMutationQueue,
        upsertingCachedRecords: [NativeSyncCachedRecord] = [],
        deletingCachedRecordKeys: Set<String> = [],
        takingOverFrom: String?
    ) {
        self.takingOverFrom = takingOverFrom
        self.queue = queue
        self.upsertingCachedRecords = upsertingCachedRecords
        self.deletingCachedRecordKeys = deletingCachedRecordKeys
    }

    /// For a change whose maker is told when it couldn't be saved. Left in the queue, it would be sent all the same, and
    /// saving it again would fail because it is queued already.
    public func takenBackIfNotWritten() -> NativeQueueUpdate {
        var update = self
        update.ifNotWritten = .takeBack
        return update
    }

    /// For what is worth going on with though it couldn't be saved: a full disk mustn't keep changes from being sent.
    func keptIfNotWritten() -> NativeQueueUpdate {
        var update = self
        update.ifNotWritten = .keep
        return update
    }
}

extension NativeSyncStore {
    /// Drops every edit queued for this scope, in one step, and returns them.
    func emptyQueue(accountID: String?, environment: NativeCacheEnvironment?) throws -> [NativeQueuedMutation] {
        let emptied = OSAllocatedUnfairLock(initialState: [NativeQueuedMutation]())
        try updateQueue(accountID: accountID, environment: environment) { snapshot in
            emptied.withLock { $0 = snapshot.queue.mutations }
            return NativeQueueUpdate(queue: NativeMutationQueue())
        }
        return emptied.withLock { $0 }
    }

    /// Appends `mutations` to the queue for this scope in one step.
    @discardableResult
    public func appendMutations(
        _ mutations: [NativeQueuedMutation],
        accountID: String?,
        environment: NativeCacheEnvironment?,
        upsertingCachedRecords cachedRecords: [NativeSyncCachedRecord] = []
    ) throws -> NativeMutationQueue {
        try updateQueue(accountID: accountID, environment: environment) { snapshot in
            NativeQueueUpdate(queue: try snapshot.queue.appending(contentsOf: mutations), upsertingCachedRecords: cachedRecords).takenBackIfNotWritten()
        }.queue
    }

    /// Appends `mutations` in one step and, only while this scope's cache holds no shopping items and no shopping
    /// edit is queued, seeds the cache with `shoppingRecords`. Those must come from a list with no queued edit
    /// applied: a cached list that already holds a queued edit gets it applied again on the next launch.
    @discardableResult
    public func appendMutations(
        _ mutations: [NativeQueuedMutation],
        accountID: String?,
        environment: NativeCacheEnvironment?,
        seedingShoppingRecords shoppingRecords: [NativeSyncCachedRecord]
    ) throws -> NativeMutationQueue {
        try updateQueue(accountID: accountID, environment: environment) { snapshot in
            let canSeed = !snapshot.cachedRecords.contains { $0.kind == .shoppingItem } &&
                !snapshot.queue.mutations.contains(where: \.mutatesShoppingCache)
            return NativeQueueUpdate(
                queue: try snapshot.queue.appending(contentsOf: mutations),
                upsertingCachedRecords: canSeed ? shoppingRecords : []
            ).takenBackIfNotWritten()
        }.queue
    }

    /// Drops changes still waiting to turn notifications on for this device, in one step.
    public func removeDeviceRegistrations(accountID: String?, environment: NativeCacheEnvironment?) throws {
        try updateQueue(accountID: accountID, environment: environment) { snapshot in
            NativeQueueUpdate(queue: try NativeMutationQueue(
                mutations: snapshot.queue.mutations.filter { $0.queueableKind != .apnsDeviceRegister }
            ))
        }
    }

    /// Removes the named mutations from the queue for this scope in one step.
    @discardableResult
    public func removeMutations(
        clientMutationIDs: Set<String>,
        accountID: String?,
        environment: NativeCacheEnvironment?
    ) throws -> NativeMutationQueue {
        try updateQueue(accountID: accountID, environment: environment) { snapshot in
            NativeQueueUpdate(queue: try snapshot.queue.removing(clientMutationIDs: clientMutationIDs))
        }.queue
    }
}

public actor InMemoryNativeSyncStore: NativeSyncStore {
    private var accountID: String?
    private var environment: NativeCacheEnvironment?
    private var checkpoint: NativeSyncCheckpoint?
    private var queue: NativeMutationQueue
    private var records: [String: NativeSyncCachedRecord]
    public private(set) var tombstones: NativeSyncTombstoneLog
    private var parkedQueues: [NativeParkedMutationQueue] = []
    private var deletedAccounts = Set<String>()

    public init(
        accountID: String? = nil,
        environment: NativeCacheEnvironment? = nil,
        checkpoint: NativeSyncCheckpoint?,
        queue: NativeMutationQueue,
        cachedRecords: [NativeSyncCachedRecord] = []
    ) {
        self.accountID = accountID
        self.environment = environment
        self.checkpoint = checkpoint
        self.queue = queue
        self.records = Dictionary(uniqueKeysWithValues: cachedRecords.map { ($0.cacheKey, $0) })
        self.tombstones = NativeSyncTombstoneLog()
    }

    public func loadQueue() throws -> NativeMutationQueue {
        queue
    }

    public func saveQueue(_ queue: NativeMutationQueue) {
        self.queue = queue
    }

    public func saveQueue(_ queue: NativeMutationQueue, accountID: String?, environment: NativeCacheEnvironment?) {
        saveQueue(queue, accountID: accountID, environment: environment, upsertingCachedRecords: [], deletingCachedRecordKeys: [])
    }

    public func saveQueue(
        _ queue: NativeMutationQueue,
        accountID: String?,
        environment: NativeCacheEnvironment?,
        upsertingCachedRecords cachedRecords: [NativeSyncCachedRecord],
        deletingCachedRecordKeys deletedCacheKeys: Set<String>
    ) {
        var queue = queue
        if self.accountID != accountID || self.environment != environment {
            enterScope(accountID: accountID, environment: environment)
            queue = NativeMutationQueueParking.saving(queue, after: self.queue)
        }
        commit(queue, upsertingCachedRecords: cachedRecords, deletingCachedRecordKeys: deletedCacheKeys)
    }

    private func commit(
        _ queue: NativeMutationQueue,
        upsertingCachedRecords cachedRecords: [NativeSyncCachedRecord],
        deletingCachedRecordKeys deletedCacheKeys: Set<String>
    ) {
        for deletedCacheKey in deletedCacheKeys {
            records.removeValue(forKey: deletedCacheKey)
        }
        for cachedRecord in cachedRecords {
            records[cachedRecord.cacheKey] = cachedRecord
        }
        self.queue = queue
    }

    /// Starts serving another account: parks the current account's edits and clears its cache, then brings back the
    /// new account's parked edits.
    private func enterScope(accountID: String?, environment: NativeCacheEnvironment?) {
        let entered = NativeMutationQueueParking.entering(
            accountID: accountID,
            environment: environment,
            leavingAccountID: self.accountID,
            leavingEnvironment: self.environment,
            activeQueue: queue,
            parked: parkedQueues
        )
        self.accountID = accountID
        self.environment = environment
        checkpoint = nil
        records = [:]
        tombstones = NativeSyncTombstoneLog()
        parkedQueues = entered.parked
        queue = entered.queue
    }

    public func loadCheckpoint() throws -> NativeSyncCheckpoint {
        guard let checkpoint else {
            throw NativeSyncStoreError.missingCheckpoint
        }
        return checkpoint
    }

    public func saveCheckpoint(_ checkpoint: NativeSyncCheckpoint) {
        self.checkpoint = checkpoint
    }

    public func clearCheckpoint() {
        checkpoint = nil
    }

    public func appendTombstone(_ tombstone: NativeSyncTombstone) {
        tombstones.append(tombstone)
    }

    public func cachedRecord(kind: NativeSyncEntryKind, resourceID: String) throws -> NativeSyncCachedRecord? {
        records["\(kind.rawValue):\(resourceID)"]
    }

    public func apply(syncData: NativeSyncData, validatedAt: Date) throws -> NativeSyncApplyResult {
        if deletedAccounts.contains(syncData.freshness.accountID) { throw NativeSyncStoreError.accountDeleted }
        if shouldResetForIncomingSyncData(syncData) {
            enterScope(accountID: syncData.freshness.accountID, environment: syncData.freshness.environment)
        }
        accountID = syncData.freshness.accountID
        environment = syncData.freshness.environment
        // Builds before #536 filed this account's Siri and Shortcuts edits under the server's own word for itself.
        if let serverEnvironment = syncData.serverEnvironment {
            let misfiled = NativeMutationQueueParking.taking(accountID: accountID, environment: serverEnvironment, from: parkedQueues)
            queue = NativeMutationQueueParking.interleaved(misfiled.queue, queue)
            parkedQueues = misfiled.parked
        }

        var upserted: [String] = []
        var removed: [String] = []
        var appliedTombstones: [NativeSyncTombstone] = []

        for entry in syncData.entries {
            let key = "\(entry.kind.rawValue):\(entry.resourceID)"
            switch entry.action {
            case .upsert:
                if let payload = entry.payload {
                    records[key] = NativeSyncCachedRecord(
                        kind: entry.kind,
                        resourceID: entry.resourceID,
                        payload: payload,
                        serverRevision: .updatedAt(entry.updatedAt)
                    )
                    upserted.append(key)
                }
            case .delete:
                records.removeValue(forKey: key)
                removed.append(key)
                if let tombstone = entry.tombstone {
                    tombstones.append(tombstone)
                    appliedTombstones.append(tombstone)
                }
            }
        }

        tombstones = NativeSyncTombstoneLog(NativeSyncTombstone.pruned(tombstones.entries, cachedRecords: records, serverTime: syncData.freshness.generatedAt))
        if let cursor = syncData.nextCursor {
            checkpoint = try NativeSyncCheckpoint(
                globalCursor: cursor,
                shoppingCursor: checkpoint?.shoppingCursor,
                updatedAt: Self.isoString(validatedAt)
            )
        }

        return NativeSyncApplyResult(
            upsertedCacheKeys: upserted,
            removedCacheKeys: removed,
            tombstones: appliedTombstones
        )
    }

    public func loadSnapshot() -> NativeSyncSnapshot {
        snapshot(queue: queue)
    }

    @discardableResult
    public func updateQueue(
        accountID: String?,
        environment: NativeCacheEnvironment?,
        _ transform: @Sendable (NativeSyncSnapshot) throws -> NativeQueueUpdate
    ) throws -> NativeQueueUpdate {
        if let accountID, deletedAccounts.contains(accountID) { throw NativeSyncStoreError.accountDeleted }
        let scopeMatches = self.accountID == accountID && self.environment == environment
        if !scopeMatches && NativeMutationQueueParking.isUnnamed(accountID) {
            let update = try transform(NativeSyncSnapshot(
                environment: environment,
                checkpoint: nil,
                queue: NativeMutationQueueParking.unnamedQueue(of: accountID, environment: environment, in: parkedQueues)
            ))
            parkedQueues = NativeMutationQueueParking.replacingUnnamedQueue(of: accountID, environment: environment, with: update.queue, in: parkedQueues)
            return NativeQueueUpdate(queue: update.queue)
        }
        if !scopeMatches {
            enterScope(accountID: accountID, environment: environment)
        }
        let update = try transform(snapshot(queue: queue))
        parkedQueues = NativeMutationQueueParking.emptying(update.takingOverFrom, environment: environment, in: parkedQueues)
        commit(update.queue, upsertingCachedRecords: update.upsertingCachedRecords, deletingCachedRecordKeys: update.deletingCachedRecordKeys)
        return NativeQueueUpdate(
            queue: queue,
            upsertingCachedRecords: update.upsertingCachedRecords,
            deletingCachedRecordKeys: update.deletingCachedRecordKeys
        )
    }

    public func queuedMutations(accountID: String?, environment: NativeCacheEnvironment?) -> [NativeQueuedMutation] {
        let isServed = self.accountID == accountID && self.environment == environment
        let queued = isServed ? queue : NativeMutationQueueParking.taking(accountID: accountID, environment: environment, from: parkedQueues).queue
        return queued.mutations
    }

    @discardableResult
    public func forgetAccount(_ accountID: String, environment: NativeCacheEnvironment) -> NativeMutationQueue {
        deletedAccounts.insert(accountID)
        let parked = NativeMutationQueueParking.taking(accountID: accountID, environment: environment, from: parkedQueues)
        parkedQueues = parked.parked
        var removed = parked.queue
        if self.accountID == accountID, self.environment == environment {
            removed = NativeMutationQueueParking.merged([removed, queue])
            queue = NativeMutationQueue()
            records = [:]
            checkpoint = nil
            tombstones = NativeSyncTombstoneLog()
        }
        return removed
    }

    private func snapshot(queue: NativeMutationQueue) -> NativeSyncSnapshot {
        NativeSyncSnapshot(
            accountID: accountID,
            environment: environment,
            checkpoint: checkpoint,
            queue: queue,
            cachedRecords: records.values.sorted { $0.cacheKey < $1.cacheKey },
            tombstones: tombstones.entries,
            parkedQueues: parkedQueues
        )
    }

    private static func isoString(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

    private func shouldResetForIncomingSyncData(_ syncData: NativeSyncData) -> Bool {
        guard let accountID, let environment else {
            return true
        }
        return accountID != syncData.freshness.accountID || environment != syncData.freshness.environment
    }
}

public actor FileBackedNativeSyncStore: NativeSyncStore {
    private let fileURL: URL
    private let store: JSONFileStore<NativeSyncSnapshot>
    private let mediaResolver: (any NativeStagedMediaResolving)?
    private var accountID: String?
    private var environment: NativeCacheEnvironment?
    private var checkpoint: NativeSyncCheckpoint?
    private var queue: NativeMutationQueue
    private var records: [String: NativeSyncCachedRecord]
    private var tombstones: [NativeSyncTombstone]
    private var parkedQueues: [NativeParkedMutationQueue]
    /// Kept in memory only, because a sync that could bring an account back ends with the app.
    private var deletedAccounts = Set<String>()
    private var isOpen: Bool
    /// Every change in the file, for whoever made it.
    private var savedChangeIDs = Set<String>()
    private var lastWriteFailed = false

    /// A store that opens its file the first time it is used. While the file can't be read, every call fails and leaves
    /// the file as it is, and the next call tries again. A file that can be read but is damaged is moved aside, never
    /// deleted, and the store starts empty.
    public init(openingOnUse fileURL: URL, mediaResolver: (any NativeStagedMediaResolving)? = nil) {
        self.fileURL = fileURL
        self.store = JSONFileStore<NativeSyncSnapshot>(fileURL: fileURL)
        self.mediaResolver = mediaResolver
        self.queue = NativeMutationQueue()
        self.records = [:]
        self.tombstones = []
        self.parkedQueues = []
        self.isOpen = false
    }

    private func open() throws {
        guard !isOpen else {
            return
        }
        let data: Data
        do {
            data = try Data(contentsOf: fileURL)
        } catch CocoaError.fileReadNoSuchFile {
            isOpen = true
            return
        } catch {
            throw NativeSyncStoreError.unavailable("Could not open Spoonjoy sync store: \(error)")
        }
        if let snapshot = try? JSONDecoder().decode(NativeSyncSnapshot.self, from: data) {
            accountID = snapshot.accountID
            environment = snapshot.environment
            checkpoint = snapshot.checkpoint
            queue = snapshot.queue
            for record in snapshot.cachedRecords {
                records[record.cacheKey] = record
            }
            tombstones = snapshot.tombstones
            parkedQueues = snapshot.parkedQueues
            try removeDeletedAccounts()
            savedChangeIDs = changeIDs
        } else {
            let keptURL = fileURL.deletingLastPathComponent().appendingPathComponent(damagedFilePrefix + UUID().uuidString)
            try FileManager.default.moveItem(at: fileURL, to: keptURL)
        }
        isOpen = true
    }

    /// An account can be deleted while the file can't be read. What the file holds of it goes once it opens.
    private func removeDeletedAccounts() throws {
        guard !deletedAccounts.isEmpty else {
            return
        }
        parkedQueues.removeAll { $0.accountID.map(deletedAccounts.contains) == true }
        if let accountID, deletedAccounts.contains(accountID) {
            clearServedAccount()
        }
        try persist()
    }

    private func clearServedAccount() {
        queue = NativeMutationQueue()
        records = [:]
        checkpoint = nil
        tombstones = []
    }

    private var damagedFilePrefix: String { "\(fileURL.lastPathComponent).damaged-" }
    private static let seenExtension = "seen"

    private func unseenDamagedFiles() -> [URL] {
        let files = try? FileManager.default.contentsOfDirectory(at: fileURL.deletingLastPathComponent(), includingPropertiesForKeys: nil)
        return (files ?? []).filter { $0.lastPathComponent.hasPrefix(damagedFilePrefix) && $0.pathExtension != Self.seenExtension }
    }

    public func hasUnseenDamagedFile() -> Bool {
        !unseenDamagedFiles().isEmpty
    }

    public func markDamagedFilesSeen() throws {
        for file in unseenDamagedFiles() {
            try FileManager.default.moveItem(at: file, to: file.appendingPathExtension(Self.seenExtension))
        }
    }

    public init(
        fileURL: URL,
        mediaResolver: (any NativeStagedMediaResolving)? = nil,
        fallback: NativeSyncSnapshot = .empty
    ) throws {
        self.fileURL = fileURL
        self.store = JSONFileStore<NativeSyncSnapshot>(fileURL: fileURL)
        self.mediaResolver = mediaResolver
        self.isOpen = true

        let snapshot = try store.load()?.value ?? fallback
        self.accountID = snapshot.accountID
        self.environment = snapshot.environment
        self.checkpoint = snapshot.checkpoint
        self.queue = snapshot.queue
        self.records = Dictionary(uniqueKeysWithValues: snapshot.cachedRecords.map { ($0.cacheKey, $0) })
        self.tombstones = snapshot.tombstones
        self.parkedQueues = snapshot.parkedQueues
        self.savedChangeIDs = Set((snapshot.parkedQueues.map(\.queue) + [snapshot.queue]).flatMap { $0.mutations.map(\.clientMutationID) })
    }

    public func loadQueue() throws -> NativeMutationQueue {
        try open()
        if let mediaResolver {
            return try queue.resolvingStagedMedia(using: mediaResolver)
        }
        return queue
    }

    public func saveQueue(_ queue: NativeMutationQueue) throws {
        try open()
        if let mediaResolver {
            self.queue = try queue.resolvingStagedMedia(using: mediaResolver)
        } else {
            self.queue = queue
        }
        try persist()
    }

    public func saveQueue(_ queue: NativeMutationQueue, accountID: String?, environment: NativeCacheEnvironment?) throws {
        try saveQueue(queue, accountID: accountID, environment: environment, upsertingCachedRecords: [], deletingCachedRecordKeys: [])
    }

    public func saveQueue(
        _ queue: NativeMutationQueue,
        accountID: String?,
        environment: NativeCacheEnvironment?,
        upsertingCachedRecords cachedRecords: [NativeSyncCachedRecord],
        deletingCachedRecordKeys deletedCacheKeys: Set<String>
    ) throws {
        try open()
        var queue = queue
        if self.accountID != accountID || self.environment != environment {
            enterScope(accountID: accountID, environment: environment)
            queue = NativeMutationQueueParking.saving(queue, after: self.queue)
        }
        try install(queue, upsertingCachedRecords: cachedRecords, deletingCachedRecordKeys: deletedCacheKeys)
        try persist()
    }

    private func install(
        _ queue: NativeMutationQueue,
        upsertingCachedRecords cachedRecords: [NativeSyncCachedRecord],
        deletingCachedRecordKeys deletedCacheKeys: Set<String>
    ) throws {
        for deletedCacheKey in deletedCacheKeys {
            records.removeValue(forKey: deletedCacheKey)
        }
        for cachedRecord in cachedRecords {
            records[cachedRecord.cacheKey] = cachedRecord
        }
        self.queue = try resolved(queue)
    }

    private func resolved(_ queue: NativeMutationQueue) throws -> NativeMutationQueue {
        guard let mediaResolver else {
            return queue
        }
        return try queue.resolvingStagedMedia(using: mediaResolver)
    }

    /// Starts serving another account: parks the current account's edits and clears its cache, then brings back the
    /// new account's parked edits. Parked edits keep their staged photos
    /// on disk; the photos are read again when the edits come back.
    private func enterScope(accountID: String?, environment: NativeCacheEnvironment?) {
        let entered = NativeMutationQueueParking.entering(
            accountID: accountID,
            environment: environment,
            leavingAccountID: self.accountID,
            leavingEnvironment: self.environment,
            activeQueue: queue,
            parked: parkedQueues
        )
        self.accountID = accountID
        self.environment = environment
        checkpoint = nil
        records = [:]
        tombstones = []
        parkedQueues = entered.parked
        queue = entered.queue
    }

    public func loadCheckpoint() throws -> NativeSyncCheckpoint {
        try open()
        guard let checkpoint else {
            throw NativeSyncStoreError.missingCheckpoint
        }
        return checkpoint
    }

    public func saveCheckpoint(_ checkpoint: NativeSyncCheckpoint) throws {
        try open()
        self.checkpoint = checkpoint
        persistWhatASyncRead()
    }

    public func clearCheckpoint() throws {
        try open()
        checkpoint = nil
        persistWhatASyncRead()
    }

    public func appendTombstone(_ tombstone: NativeSyncTombstone) throws {
        try open()
        tombstones.append(tombstone)
        persistWhatASyncRead()
    }

    public func cachedRecord(kind: NativeSyncEntryKind, resourceID: String) throws -> NativeSyncCachedRecord? {
        try open()
        return records["\(kind.rawValue):\(resourceID)"]
    }

    public func apply(syncData: NativeSyncData, validatedAt: Date) throws -> NativeSyncApplyResult {
        if deletedAccounts.contains(syncData.freshness.accountID) { throw NativeSyncStoreError.accountDeleted }
        try open()
        if shouldResetForIncomingSyncData(syncData) {
            enterScope(accountID: syncData.freshness.accountID, environment: syncData.freshness.environment)
        }
        accountID = syncData.freshness.accountID
        environment = syncData.freshness.environment
        // Builds before #536 filed this account's Siri and Shortcuts edits under the server's own word for itself.
        if let serverEnvironment = syncData.serverEnvironment {
            let misfiled = NativeMutationQueueParking.taking(accountID: accountID, environment: serverEnvironment, from: parkedQueues)
            queue = try resolved(NativeMutationQueueParking.interleaved(misfiled.queue, queue))
            parkedQueues = misfiled.parked
        }

        var upserted: [String] = []
        var removed: [String] = []
        var appliedTombstones: [NativeSyncTombstone] = []

        for entry in syncData.entries {
            let key = "\(entry.kind.rawValue):\(entry.resourceID)"
            switch entry.action {
            case .upsert:
                if let payload = entry.payload {
                    records[key] = NativeSyncCachedRecord(
                        kind: entry.kind,
                        resourceID: entry.resourceID,
                        payload: payload,
                        serverRevision: .updatedAt(entry.updatedAt)
                    )
                    upserted.append(key)
                }
            case .delete:
                records.removeValue(forKey: key)
                removed.append(key)
                if let tombstone = entry.tombstone {
                    tombstones.append(tombstone)
                    appliedTombstones.append(tombstone)
                }
            }
        }

        tombstones = NativeSyncTombstone.pruned(tombstones, cachedRecords: records, serverTime: syncData.freshness.generatedAt)
        if let cursor = syncData.nextCursor {
            checkpoint = try NativeSyncCheckpoint(
                globalCursor: cursor,
                shoppingCursor: checkpoint?.shoppingCursor,
                updatedAt: NativeSyncClockFormatting.isoString(validatedAt)
            )
        }

        persistWhatASyncRead()
        return NativeSyncApplyResult(
            upsertedCacheKeys: upserted,
            removedCacheKeys: removed,
            tombstones: appliedTombstones
        )
    }

    public func loadSnapshot() throws -> NativeSyncSnapshot {
        try open()
        return snapshot()
    }

    @discardableResult
    public func updateQueue(
        accountID: String?,
        environment: NativeCacheEnvironment?,
        _ transform: @Sendable (NativeSyncSnapshot) throws -> NativeQueueUpdate
    ) throws -> NativeQueueUpdate {
        if let accountID, deletedAccounts.contains(accountID) { throw NativeSyncStoreError.accountDeleted }
        try open()
        let scopeMatches = self.accountID == accountID && self.environment == environment
        if !scopeMatches && NativeMutationQueueParking.isUnnamed(accountID) {
            let update = try transform(NativeSyncSnapshot(
                environment: environment,
                checkpoint: nil,
                queue: try resolved(NativeMutationQueueParking.unnamedQueue(of: accountID, environment: environment, in: parkedQueues))
            ))
            let before = (queue, records, parkedQueues)
            parkedQueues = NativeMutationQueueParking.replacingUnnamedQueue(of: accountID, environment: environment, with: update.queue, in: parkedQueues)
            var saved = NativeQueueUpdate(queue: update.queue)
            saved.isWritten = try write(update, after: before)
            return saved
        }
        if !scopeMatches {
            enterScope(accountID: accountID, environment: environment)
            queue = try resolved(queue)
        }
        let update = try transform(snapshot())
        let before = (queue, records, parkedQueues)
        parkedQueues = NativeMutationQueueParking.emptying(update.takingOverFrom, environment: environment, in: parkedQueues)
        try install(update.queue, upsertingCachedRecords: update.upsertingCachedRecords, deletingCachedRecordKeys: update.deletingCachedRecordKeys)
        let isWritten = try write(update, after: before)
        var saved = NativeQueueUpdate(
            queue: queue,
            upsertingCachedRecords: update.upsertingCachedRecords,
            deletingCachedRecordKeys: update.deletingCachedRecordKeys
        )
        saved.isWritten = isWritten
        return saved
    }

    public func queuedMutations(accountID: String?, environment: NativeCacheEnvironment?) throws -> [NativeQueuedMutation] {
        try open()
        let isServed = self.accountID == accountID && self.environment == environment
        let queued = isServed ? queue : NativeMutationQueueParking.taking(accountID: accountID, environment: environment, from: parkedQueues).queue
        return queued.mutations
    }

    @discardableResult
    public func forgetAccount(_ accountID: String, environment: NativeCacheEnvironment) throws -> NativeMutationQueue {
        // Not before the file is open: the caller needs the changes that opening it would remove.
        defer { deletedAccounts.insert(accountID) }
        try open()
        let parked = NativeMutationQueueParking.taking(accountID: accountID, environment: environment, from: parkedQueues)
        parkedQueues = parked.parked
        var removed = parked.queue
        if self.accountID == accountID, self.environment == environment {
            removed = NativeMutationQueueParking.merged([removed, queue])
            clearServedAccount()
        }
        try persist()
        return removed
    }

    private func persist() throws {
        lastWriteFailed = true
        try store.save(snapshot())
        lastWriteFailed = false
        savedChangeIDs = changeIDs
    }

    /// Every change here, for whoever made it.
    private var changeIDs: Set<String> {
        Set((parkedQueues.map(\.queue) + [queue]).flatMap { $0.mutations.map(\.clientMutationID) })
    }

    public func canSend(_ clientMutationID: String) -> Bool {
        let fileMustChange = savedChangeIDs.contains(clientMutationID) || !savedChangeIDs.isSubset(of: changeIDs)
        guard lastWriteFailed, fileMustChange else { return true }
        return (try? persist()) != nil
    }

    /// Writes the file once `update` is in memory, and returns whether it could. `before` is what it changed there.
    private func write(
        _ update: NativeQueueUpdate,
        after before: (NativeMutationQueue, [String: NativeSyncCachedRecord], [NativeParkedMutationQueue])
    ) throws -> Bool {
        do {
            try persist()
            return true
        } catch {
            if update.ifNotWritten == .takeBack { (queue, records, parkedQueues) = before }
            guard update.ifNotWritten == .keep else { throw error }
            return false
        }
    }

    /// The server has all of this. When it can't be written, the sync still goes on to send the changes waiting here,
    /// and a later write takes it along.
    private func persistWhatASyncRead() {
        try? persist()
    }

    private func snapshot(queue: NativeMutationQueue? = nil) -> NativeSyncSnapshot {
        return NativeSyncSnapshot(
            accountID: accountID,
            environment: environment,
            checkpoint: checkpoint,
            queue: queue ?? self.queue,
            cachedRecords: records.values.sorted { $0.cacheKey < $1.cacheKey },
            tombstones: tombstones,
            parkedQueues: parkedQueues
        )
    }

    private func shouldResetForIncomingSyncData(_ syncData: NativeSyncData) -> Bool {
        guard let accountID, let environment else {
            return true
        }
        return accountID != syncData.freshness.accountID || environment != syncData.freshness.environment
    }
}

public enum NativeReplayTarget: String, Codable, Equatable, Sendable {
    case remote
    case localCache
}

public struct NativeStagedMediaUpload: Codable, Equatable, Sendable {
    public let localStageID: String
    public let fileName: String
    public let contentType: String
    public let byteCount: Int
    public let data: Data

    public init(localStageID: String, fileName: String, contentType: String, data: Data) {
        self.init(
            localStageID: localStageID,
            fileName: fileName,
            contentType: contentType,
            byteCount: data.count,
            data: data
        )
    }

    public init(localStageID: String, fileName: String, contentType: String, byteCount: Int, data: Data = Data()) {
        self.localStageID = localStageID
        self.fileName = fileName
        self.contentType = contentType
        self.byteCount = max(byteCount, data.count)
        self.data = data
    }

    public static func == (lhs: NativeStagedMediaUpload, rhs: NativeStagedMediaUpload) -> Bool {
        lhs.localStageID == rhs.localStageID &&
            lhs.fileName == rhs.fileName &&
            lhs.contentType == rhs.contentType &&
            lhs.byteCount == rhs.byteCount &&
            lhs.data == rhs.data
    }

    private enum CodingKeys: String, CodingKey {
        case localStageID = "localStageId"
        case fileName
        case contentType
        case byteCount
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        localStageID = try container.decode(String.self, forKey: .localStageID)
        fileName = try container.decode(String.self, forKey: .fileName)
        contentType = try container.decode(String.self, forKey: .contentType)
        byteCount = try container.decodeIfPresent(Int.self, forKey: .byteCount) ?? 0
        data = Data()
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(localStageID, forKey: .localStageID)
        try container.encode(fileName, forKey: .fileName)
        try container.encode(contentType, forKey: .contentType)
        try container.encode(byteCount, forKey: .byteCount)
    }

    public func replacingData(_ data: Data) -> NativeStagedMediaUpload {
        NativeStagedMediaUpload(
            localStageID: localStageID,
            fileName: fileName,
            contentType: contentType,
            data: data
        )
    }
}

public enum NativeStagedMediaDirectoryError: Error, Equatable, Sendable {
    case missingStage(String)
    case unreadableStage(String)
}

public protocol NativeStagedMediaResolving: Sendable {
    func data(for upload: NativeStagedMediaUpload) throws -> Data
}

public struct NativeStagedMediaDirectory: NativeStagedMediaResolving {
    private let directoryURL: URL

    public init(directoryURL: URL) {
        self.directoryURL = directoryURL
    }

    public func save(_ upload: NativeStagedMediaUpload) throws {
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        try upload.data.write(to: fileURL(for: upload.localStageID), options: .atomic)
    }

    public func delete(_ upload: NativeStagedMediaUpload) throws {
        try delete(localStageID: upload.localStageID)
    }

    public func delete(localStageID: String) throws {
        let url = fileURL(for: localStageID)
        guard FileManager.default.fileExists(atPath: url.path) else {
            return
        }
        try FileManager.default.removeItem(at: url)
    }

    public func data(for upload: NativeStagedMediaUpload) throws -> Data {
        let url = fileURL(for: upload.localStageID)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw NativeStagedMediaDirectoryError.missingStage(upload.localStageID)
        }

        do {
            return try Data(contentsOf: url)
        } catch {
            throw NativeStagedMediaDirectoryError.unreadableStage(upload.localStageID)
        }
    }

    private func fileURL(for localStageID: String) -> URL {
        directoryURL.appendingPathComponent(Self.hex(localStageID), isDirectory: false)
    }

    private static func hex(_ value: String) -> String {
        value.utf8.map { String(format: "%02x", $0) }.joined()
    }
}

public enum NativeCaptureTextSource: String, Codable, Equatable, Sendable {
    case camera
    case photoLibrary = "photo-library"
}

public struct NativeCaptureTextMetadata: Codable, Equatable, Sendable {
    public let source: NativeCaptureTextSource
    public let assetIdentifier: String?

    public init(source: NativeCaptureTextSource, assetIdentifier: String?) {
        self.source = source
        self.assetIdentifier = assetIdentifier
    }

    public init?(jsonValue: JSONValue) {
        guard case .object(let object) = jsonValue,
              case .string(let sourceRawValue)? = object["source"],
              let source = NativeCaptureTextSource(rawValue: sourceRawValue) else {
            return nil
        }

        let assetIdentifier: String?
        if case .string(let value)? = object["assetIdentifier"] {
            assetIdentifier = value
        } else {
            assetIdentifier = nil
        }

        self.init(source: source, assetIdentifier: assetIdentifier)
    }

    func jsonValue() -> JSONValue {
        var object: [String: JSONValue] = ["source": .string(source.rawValue)]
        if let assetIdentifier {
            object["assetIdentifier"] = .string(assetIdentifier)
        }
        return .object(object)
    }
}

public enum NativeMutationSource: Codable, Equatable, Sendable {
    case url(URL)
    case text(String)
    case textWithMetadata(String, sourceURL: URL?, capture: NativeCaptureTextMetadata?)
    case jsonLD(JSONValue, sourceURL: URL?)
    case videoURL(URL)

    public init?(jsonValue: JSONValue) {
        guard case .object(let object) = jsonValue,
              case .string(let type)? = object["type"] else {
            return nil
        }

        switch type {
        case "url":
            guard case .string(let value)? = object["url"],
                  let url = URL(string: value) else {
                return nil
            }
            self = .url(url)
        case "text":
            guard case .string(let text)? = object["text"] else {
                return nil
            }
            let sourceURL: URL?
            if case .string(let value)? = object["url"] {
                sourceURL = URL(string: value)
            } else {
                sourceURL = nil
            }
            let capture: NativeCaptureTextMetadata?
            if let value = object["capture"] {
                capture = NativeCaptureTextMetadata(jsonValue: value)
            } else {
                capture = nil
            }
            self = .textWithMetadata(text, sourceURL: sourceURL, capture: capture)
        case "json-ld":
            guard let jsonLD = object["jsonLd"] else {
                return nil
            }
            let sourceURL: URL?
            if case .string(let value)? = object["url"] {
                sourceURL = URL(string: value)
            } else {
                sourceURL = nil
            }
            self = .jsonLD(jsonLD, sourceURL: sourceURL)
        case "video-url":
            guard case .string(let value)? = object["url"],
                  let url = URL(string: value) else {
                return nil
            }
            self = .videoURL(url)
        default:
            return nil
        }
    }

    public func jsonValue() -> JSONValue {
        switch self {
        case .url(let url):
            return JSONValue.object([
                "type": JSONValue.string("url"),
                "url": JSONValue.string(url.absoluteString)
            ])
        case .text(let text):
            return JSONValue.object([
                "type": JSONValue.string("text"),
                "text": JSONValue.string(text)
            ])
        case .textWithMetadata(let text, let sourceURL, let capture):
            var object: [String: JSONValue] = [
                "type": .string("text"),
                "text": .string(text)
            ]
            if let sourceURL {
                object["url"] = .string(sourceURL.absoluteString)
            }
            if let capture {
                object["capture"] = capture.jsonValue()
            }
            return .object(object)
        case .jsonLD(let jsonLD, let sourceURL):
            return .object([
                "type": .string("json-ld"),
                "jsonLd": jsonLD,
                "url": sourceURL.map { .string($0.absoluteString) } ?? .null
            ])
        case .videoURL(let url):
            return .object(["type": .string("video-url"), "url": .string(url.absoluteString)])
        }
    }
}

public enum NativeQueuedMutationRequestError: Error, Equatable, Sendable {
    case localOnlyMutation
    case missingField(String)
    case missingMedia(String)
    /// The request is built from what the server has when the change is sent.
    case needsServerState
}

public enum NativeQueuedMutationKind: String, Codable, CaseIterable, Equatable, Sendable {
    case recipeCreate = "recipe.create"
    case recipeUpdate = "recipe.update"
    case recipeDelete = "recipe.delete"
    case recipeFork = "recipe.fork"
    case recipeStepCreate = "recipe.step.create"
    case recipeStepUpdate = "recipe.step.update"
    case recipeStepDelete = "recipe.step.delete"
    case recipeStepReorder = "recipe.step.reorder"
    case recipeIngredientAdd = "recipe.ingredient.add"
    case recipeIngredientDelete = "recipe.ingredient.delete"
    case recipeOutputUsesReplace = "recipe.outputUses.replace"
    case recipeOrganize = "recipe.organize"
    case cookbookCreate = "cookbook.create"
    case cookbookUpdate = "cookbook.update"
    case cookbookDelete = "cookbook.delete"
    case cookbookAddRecipe = "cookbook.addRecipe"
    case cookbookRemoveRecipe = "cookbook.removeRecipe"
    case savedRecipeKeep = "savedRecipe.keep"
    case savedRecipeRemove = "savedRecipe.remove"
    case shoppingAddItem = "shopping.addItem"
    case shoppingCheckItem = "shopping.checkItem"
    case shoppingDeleteItem = "shopping.deleteItem"
    case shoppingAddFromRecipe = "shopping.addFromRecipe"
    case shoppingClearCompleted = "shopping.clearCompleted"
    case shoppingClearAll = "shopping.clearAll"
    case planAddEntry = "plan.addEntry"
    case planMoveEntry = "plan.moveEntry"
    case planRemoveEntry = "plan.removeEntry"
    case planShop = "plan.shop"
    case householdAddItem = "household.addItem"
    case householdCheckItem = "household.checkItem"
    case householdRemoveItem = "household.removeItem"
    case spoonCreate = "spoon.create"
    case spoonCreatePhoto = "spoon.createPhoto"
    case spoonUpdate = "spoon.update"
    case spoonDelete = "spoon.delete"
    case coverUpload = "cover.upload"
    case coverSetActive = "cover.setActive"
    case coverSetNoCover = "cover.setNoCover"
    case coverArchive = "cover.archive"
    case coverRegenerate = "cover.regenerate"
    case coverFromSpoon = "cover.fromSpoon"
    case profileDisplayUpdate = "profile.display.update"
    case profilePhotoUpload = "profile.photo.upload"
    case profilePhotoRemove = "profile.photo.remove"
    case notificationPreferenceUpdate = "notification.preference.update"
    case apnsDeviceRegister = "apns.device.register"
    case apnsDeviceRevoke = "apns.device.revoke"
    case captureDraftCreate = "capture.draft.create"
    case captureDraftEdit = "capture.draft.edit"
    case captureDraftDiscard = "capture.draft.discard"
    case recipeImportSubmit = "recipe.import.submit"

    public var type: String { rawValue }

    public static let allOfflineProductKinds: [NativeQueuedMutationKind] = [
        .recipeCreate,
        .recipeUpdate,
        .recipeDelete,
        .recipeFork,
        .recipeStepCreate,
        .recipeStepUpdate,
        .recipeStepDelete,
        .recipeStepReorder,
        .recipeIngredientAdd,
        .recipeIngredientDelete,
        .recipeOutputUsesReplace,
        .recipeOrganize,
        .cookbookCreate,
        .cookbookUpdate,
        .cookbookDelete,
        .cookbookAddRecipe,
        .cookbookRemoveRecipe,
        .savedRecipeKeep,
        .savedRecipeRemove,
        .shoppingAddItem,
        .shoppingCheckItem,
        .shoppingDeleteItem,
        .shoppingAddFromRecipe,
        .shoppingClearCompleted,
        .shoppingClearAll,
        .planAddEntry,
        .planMoveEntry,
        .planRemoveEntry,
        .planShop,
        .householdAddItem,
        .householdCheckItem,
        .householdRemoveItem,
        .spoonCreate,
        .spoonCreatePhoto,
        .spoonUpdate,
        .spoonDelete,
        .coverUpload,
        .coverSetActive,
        .coverSetNoCover,
        .coverArchive,
        .coverRegenerate,
        .coverFromSpoon,
        .profileDisplayUpdate,
        .profilePhotoUpload,
        .profilePhotoRemove,
        .notificationPreferenceUpdate,
        .apnsDeviceRegister,
        .apnsDeviceRevoke,
        .captureDraftCreate,
        .captureDraftEdit,
        .captureDraftDiscard,
        .recipeImportSubmit
    ]
}

public struct NativeQueuedMutation: Codable, Equatable, Sendable {
    public let id: String
    public let clientMutationID: String
    public let createdAt: String
    public let payloadSchemaVersion: Int
    public private(set) var retryCount: Int
    public private(set) var nextRetryAt: String?
    public private(set) var lastError: String?
    /// Why the server will never take this change (a meal whose recipe is gone). It stays in the queue so its page can
    /// say so, and is not sent again. Nil for every other change, and in queues saved before there were refusals.
    public private(set) var refusal: String?
    /// Whether the server may have made this change without its answer arriving. Saved before a change to the meal plan
    /// or an item for a shared list is sent, so it holds even if the app quits meanwhile. False for every other change, and in queues saved before.
    public private(set) var mayBeOnServer: Bool
    /// Why the server turned this change down, saved with it so the app can say so however it is opened. It stays while
    /// the change can't be sent again, and is nil once the change is settled.
    public private(set) var conflict: NativeSyncConflict?
    public let queueableKind: NativeQueuedMutationKind
    private let values: [String: JSONValue]
    private let media: [String: NativeStagedMediaUpload]

    public var idempotencyKey: String { clientMutationID }

    public var stagedMediaUploadCount: Int { media.count }

    public var stagedMediaUploadByteCount: Int {
        media.values.reduce(0) { $0 + $1.byteCount }
    }

    public var stagedMediaUploadStageIDs: Set<String> {
        Set(media.values.map(\.localStageID))
    }

    public var recipeImportSource: NativeMutationSource? {
        guard queueableKind == .recipeImportSubmit,
              let source = values["source"] else {
            return nil
        }

        return NativeMutationSource(jsonValue: source)
    }

    public var recipeID: String? {
        stringValue("recipeId")
    }

    public var optimisticRecipeID: String? {
        queueableKind == .recipeCreate ? "recipe_local_\(clientMutationID)" : recipeID
    }

    public var optimisticCookbookID: String? {
        queueableKind == .cookbookCreate ? stringValue("serverCookbookId") ?? "cookbook_local_\(clientMutationID)" : stringValue("cookbookId")
    }

    /// The recipe this change logs a cook of; nil for every other change.
    public var loggedCookRecipeID: String? {
        [.spoonCreate, .spoonCreatePhoto].contains(queueableKind) ? recipeID : nil
    }

    public var optimisticSpoonID: String? {
        switch queueableKind {
        case .spoonCreate, .spoonCreatePhoto:
            stringValue("serverSpoonId") ?? "spoon_local_\(clientMutationID)"
        case .spoonUpdate, .spoonDelete:
            stringValue("spoonId")
        default:
            nil
        }
    }

    public var profileDisplayUpdateValues: (email: String, username: String)? {
        guard queueableKind == .profileDisplayUpdate,
              let email = stringValue("email"),
              let username = stringValue("username") else {
            return nil
        }
        return (email, username)
    }

    public var notificationPreferenceUpdateValues: SettingsNotificationPreferences? {
        guard queueableKind == .notificationPreferenceUpdate,
              let notifySpoonOnMyRecipe = boolValue("notifySpoonOnMyRecipe"),
              let notifyForkOfMyRecipe = boolValue("notifyForkOfMyRecipe"),
              let notifyCookbookSaveOfMine = boolValue("notifyCookbookSaveOfMine"),
              let notifyFellowChefOriginCook = boolValue("notifyFellowChefOriginCook") else {
            return nil
        }
        return SettingsNotificationPreferences(
            notifySpoonOnMyRecipe: notifySpoonOnMyRecipe,
            notifyForkOfMyRecipe: notifyForkOfMyRecipe,
            notifyCookbookSaveOfMine: notifyCookbookSaveOfMine,
            notifyFellowChefOriginCook: notifyFellowChefOriginCook
        )
    }

    public func blocksDependencyKey(_ dependencyKey: String) -> Bool {
        self.dependencyKey == dependencyKey || dependentDependencyKeysBlockedWithThisMutation.contains(dependencyKey)
    }

    /// `recipes` include one this deletes, which says which cookbooks it was in. `wasInCookbook` says whether the
    /// recipe this files or takes out was in the cookbook before; nil when the app can't tell. `deletedFrom` are the
    /// cookbooks a recipe this deletes was in; nil goes by the ones it names.
    public func applyingOptimisticCookbookMutation(
        to cookbooks: [Cookbook],
        fallbackChef: ChefSummary,
        recipes: [Recipe],
        now: String,
        wasInCookbook: Bool? = nil,
        deletedFrom: Set<String>? = nil
    ) -> [Cookbook] {
        switch queueableKind {
        case .cookbookCreate:
            return upsertingCookbook(optimisticCreatedCookbook(fallbackChef: fallbackChef, now: now), into: cookbooks)
        case .cookbookUpdate:
            guard let cookbookID = stringValue("cookbookId") else {
                return cookbooks
            }
            return cookbooks.map { cookbook in
                guard cookbook.id == cookbookID else {
                    return cookbook
                }
                return cookbook.copy(
                    title: stringValue("title") ?? cookbook.title,
                    updatedAt: now
                )
            }
        case .cookbookDelete:
            guard let cookbookID = stringValue("cookbookId") else {
                return cookbooks
            }
            return cookbooks.filter { $0.id != cookbookID }
        case .cookbookAddRecipe:
            guard let cookbookID = stringValue("cookbookId"),
                  let recipeID = stringValue("recipeId") else {
                return cookbooks
            }
            // Another cook's recipe may not be on this device. It still counts.
            let added = recipes.first { $0.id == recipeID }.map { [RecipeSummary(recipe: $0)] } ?? []
            return cookbooks.map { cookbook in
                guard cookbook.id == cookbookID else {
                    return cookbook
                }
                let isListed = cookbook.recipes.contains { $0.id == recipeID }
                return changing(
                    cookbook,
                    rows: isListed ? cookbook.recipes : cookbook.recipes + added,
                    countBy: isListed || wasInCookbook == true ? 0 : 1,
                    now: isListed ? cookbook.updatedAt : now
                )
            }
        case .cookbookRemoveRecipe:
            guard let cookbookID = stringValue("cookbookId"),
                  let recipeID = stringValue("recipeId") else {
                return cookbooks
            }
            return cookbooks.map { cookbook in
                guard cookbook.id == cookbookID else {
                    return cookbook
                }
                return changing(
                    cookbook,
                    rows: cookbook.recipes.filter { $0.id != recipeID },
                    countBy: wasInCookbook == false ? 0 : -1,
                    now: now
                )
            }
        case .recipeDelete:
            let named = recipes.first { $0.id == recipeID }?.cookbooks.map(\.id) ?? []
            let cookbookIDs = deletedFrom ?? Set(named)
            return cookbooks.map { cookbook in
                let rows = cookbook.recipes.filter { $0.id != recipeID }
                guard rows.count < cookbook.recipes.count || cookbookIDs.contains(cookbook.id) else {
                    return cookbook
                }
                return cookbook.copy(updatedAt: cookbook.updatedAt, recipeCount: max(rows.count, cookbook.recipeCount - 1), recipes: rows)
            }
        default:
            return cookbooks
        }
    }

    /// The server's answer, once there is one, says how many recipes the cookbook has. The answer to a change it had
    /// taken before is from then, so a cookbook synced since stays as it is.
    private func changing(_ cookbook: Cookbook, rows: [RecipeSummary], countBy change: Int, now: String) -> Cookbook {
        guard let answer = answeredCookbook else {
            return cookbook.copy(updatedAt: now, recipeCount: cookbook.recipeCount + change, rows: rows)
        }
        guard !answer.isRepeat || answer.updatedAt > cookbook.updatedAt else {
            return cookbook
        }
        return cookbook.copy(updatedAt: answer.updatedAt, recipeCount: answer.recipeCount, rows: rows)
    }

    /// The cooks as they will read once this edit or deletion of one is sent. Other changes leave them alone.
    func applyingCookChange(to cooks: [RecipeDetailRecentSpoon]) -> [RecipeDetailRecentSpoon] {
        switch (queueableKind, stringValue("spoonId")) {
        case (.spoonUpdate, let spoonID?):
            return cooks.updatingRecentSpoon(id: spoonID) { updatedSpoon($0, updatedAt: createdAt) }
        case (.spoonDelete, let spoonID?):
            return cooks.markingRecentSpoonDeleted(id: spoonID, deletedAt: createdAt)
        default:
            return cooks
        }
    }

    /// `cookbooks` say what a cookbook a recipe is put in is called.
    public func applyingOptimisticRecipeMutation(
        to recipes: [Recipe],
        cookbooks: [Cookbook] = [],
        fallbackChef: ChefSummary,
        now: String
    ) -> [Recipe] {
        switch queueableKind {
        case .cookbookAddRecipe:
            guard let cookbook = cookbooks.first(where: { $0.id == cookbookID }) else {
                return recipes
            }
            let link = CookbookLink(id: cookbook.id, title: cookbook.title, href: cookbook.href, canonicalURL: cookbook.canonicalURL)
            return recipes.map { recipe in
                guard recipe.id == recipeID, !recipe.cookbooks.contains(where: { $0.id == link.id }) else {
                    return recipe
                }
                return recipe.copy(updatedAt: recipe.updatedAt, cookbooks: recipe.cookbooks + [link])
            }
        case .cookbookRemoveRecipe, .cookbookDelete:
            return recipes.map { recipe in
                guard queueableKind == .cookbookDelete || recipe.id == recipeID,
                      recipe.cookbooks.contains(where: { $0.id == cookbookID }) else {
                    return recipe
                }
                return recipe.copy(updatedAt: recipe.updatedAt, cookbooks: recipe.cookbooks.filter { $0.id != cookbookID })
            }
        case .recipeCreate:
            return upsertingRecipe(optimisticCreatedRecipe(fallbackChef: fallbackChef, now: now), into: recipes)
        case .recipeUpdate:
            return recipes.map { recipe in
                guard recipe.id == recipeID else {
                    return recipe
                }
                // An edit sends only the fields the cook changed; the others keep the recipe's values.
                return recipe.copy(
                    title: stringValue("title") ?? recipe.title,
                    description: containsValue("description") ? optionalStringValue("description") : recipe.description,
                    servings: containsValue("servings") ? optionalStringValue("servings") : recipe.servings,
                    updatedAt: now
                )
            }
        case .recipeDelete:
            guard let recipeID else {
                return recipes
            }
            return recipes.filter { $0.id != recipeID }
        case .recipeStepCreate:
            return applyingToRecipe(in: recipes, updatedAt: now) { recipe in
                recipe.copy(
                    updatedAt: now,
                    steps: recipe.steps.inserting(
                        optimisticStep(now: now),
                        outputStepNumsForInsertedStep: intArrayValue("outputStepNums"),
                        clientMutationID: clientMutationID
                    )
                )
            }
        case .recipeStepUpdate:
            return applyingToRecipe(in: recipes, updatedAt: now) { recipe in
                recipe.copy(updatedAt: now, steps: recipe.steps.map { step in
                    guard step.id == stringValue("stepId") else {
                        return step
                    }
                    return step.copy(
                        stepTitle: optionalStringValue("stepTitle"),
                        description: stringValue("description") ?? step.description,
                        duration: intValue("duration"),
                        usingSteps: outputUses(inputStepNum: step.stepNum, recipe: recipe)
                    )
                })
            }
        case .recipeStepDelete:
            return applyingToRecipe(in: recipes, updatedAt: now) { recipe in
                guard let stepID = stringValue("stepId") else {
                    return recipe
                }
                return recipe.copy(updatedAt: now, steps: recipe.steps.deleting(stepID: stepID, clientMutationID: clientMutationID))
            }
        case .recipeStepReorder:
            return applyingToRecipe(in: recipes, updatedAt: now) { recipe in
                guard let stepID = stringValue("stepId"), let toStepNum = intValue("toStepNum") else {
                    return recipe
                }
                return recipe.copy(updatedAt: now, steps: recipe.steps.reordered(stepID: stepID, toStepNum: toStepNum, clientMutationID: clientMutationID))
            }
        case .recipeIngredientAdd:
            return applyingToRecipe(in: recipes, updatedAt: now) { recipe in
                guard let stepID = stringValue("stepId") else {
                    return recipe
                }
                return recipe.copy(updatedAt: now, steps: recipe.steps.map { step in
                    guard step.id == stepID else {
                        return step
                    }
                    return step.copy(ingredients: step.ingredients + [optimisticIngredient()])
                })
            }
        case .recipeIngredientDelete:
            return applyingToRecipe(in: recipes, updatedAt: now) { recipe in
                guard let stepID = stringValue("stepId"), let ingredientID = stringValue("ingredientId") else {
                    return recipe
                }
                return recipe.copy(updatedAt: now, steps: recipe.steps.map { step in
                    guard step.id == stepID else {
                        return step
                    }
                    return step.copy(ingredients: step.ingredients.filter { $0.id != ingredientID })
                })
            }
        case .recipeOutputUsesReplace:
            return applyingToRecipe(in: recipes, updatedAt: now) { recipe in
                guard let inputStepID = stringValue("inputStepId") else {
                    return recipe
                }
                return recipe.copy(updatedAt: now, steps: recipe.steps.map { step in
                    guard step.id == inputStepID else {
                        return step
                    }
                    return step.copy(usingSteps: outputUses(inputStepNum: step.stepNum, recipe: recipe))
                })
            }
        case .spoonCreate, .spoonCreatePhoto:
            return applyingToCooks(in: recipes) { recipe in
                recipe.recentSpoons.upsertingRecentSpoon(
                    optimisticCreatedSpoon(for: recipe, fallbackChef: fallbackChef, now: now)
                )
            }
        case .spoonUpdate:
            guard let spoonID = stringValue("spoonId") else {
                return recipes
            }
            return applyingToCooks(in: recipes) { recipe in
                recipe.recentSpoons.updatingRecentSpoon(id: spoonID) { updatedSpoon($0, updatedAt: now) }
            }
        case .spoonDelete:
            guard let spoonID = stringValue("spoonId") else {
                return recipes
            }
            return applyingToCooks(in: recipes) { $0.recentSpoons.markingRecentSpoonDeleted(id: spoonID, deletedAt: now) }
        case .coverSetNoCover, .coverSetActive:
            return clearingActiveRecipeCover(in: recipes, updatedAt: now)
        case .coverArchive:
            guard boolValue("confirmNoCover") == true || optionalStringValue("replacementCoverId") != nil else {
                return recipes
            }
            return clearingActiveRecipeCover(in: recipes, updatedAt: now)
        case .coverFromSpoon:
            guard boolValue("activate") == true else {
                return recipes
            }
            return clearingActiveRecipeCover(in: recipes, updatedAt: now)
        case .coverRegenerate:
            guard boolValue("activateWhenReady") == true else {
                return recipes
            }
            return clearingActiveRecipeCover(in: recipes, updatedAt: now)
        default:
            return recipes
        }
    }

    public func applyingOptimisticShoppingMutation(
        to shoppingList: ShoppingListState?,
        recipes: [Recipe],
        fallbackChef: ChefSummary,
        now: String
    ) -> ShoppingListState? {
        if let added = addedShoppingItems {
            return optimisticShoppingListBase(shoppingList, fallbackChef: fallbackChef, now: now)
                .replacingItems(addedBy: clientMutationID, with: added.items)
        }
        switch queueableKind {
        case .shoppingAddItem:
            guard let name = stringValue("name") else {
                return shoppingList
            }
            let base = optimisticShoppingListBase(shoppingList, fallbackChef: fallbackChef, now: now)
            guard let updated = try? base.addingOrRestoringItem(
                name: name,
                quantity: doubleValue("quantity"),
                unit: optionalStringValue("unit"),
                categoryKey: optionalStringValue("categoryKey"),
                iconKey: optionalStringValue("iconKey"),
                clientMutationID: clientMutationID
            ).shoppingList else {
                return shoppingList
            }
            return updated.replacingShoppingItemID(
                "item_local_\(clientMutationID)",
                with: optionalStringValue("serverItemId")
            )
        case .shoppingCheckItem:
            guard let itemID = stringValue("itemId"),
                  let checked = boolValue("checked"),
                  let shoppingList else {
                return shoppingList
            }
            return (try? shoppingList.settingChecked(
                checked,
                itemID: itemID,
                checkedAt: checked ? now : nil,
                updatedAt: now,
                nextSortIndex: (shoppingList.activeItems.map(\.sortIndex).max() ?? -1) + 1
            )) ?? shoppingList
        case .shoppingDeleteItem:
            guard let itemID = stringValue("itemId"),
                  let shoppingList else {
                return shoppingList
            }
            return (try? shoppingList.removingItem(id: itemID, deletedAt: now)) ?? shoppingList
        case .shoppingAddFromRecipe:
            let ingredients = shoppingRecipeIngredientsForReplay(recipes: recipes)
            guard !ingredients.isEmpty else {
                return shoppingList
            }
            return ingredients.enumerated().reduce(
                optimisticShoppingListBase(shoppingList, fallbackChef: fallbackChef, now: now)
            ) { currentList, pair in
                let (index, ingredientValue) = pair
                guard case .object(let ingredient) = ingredientValue else {
                    return currentList
                }
                let ingredientMutationID = "\(clientMutationID)-ingredient-\(index + 1)"
                let quantity = doubleValue("quantity", in: ingredient)
                let updated = (try? currentList.addingOrRestoringItem(
                    name: stringValue("name", in: ingredient) ?? "",
                    quantity: quantity,
                    unit: optionalStringValue("unit", in: ingredient),
                    categoryKey: nil,
                    iconKey: nil,
                    clientMutationID: ingredientMutationID
                ).shoppingList) ?? currentList
                return updated.replacingShoppingItemID(
                    "item_local_\(ingredientMutationID)",
                    with: serverShoppingItemID(at: index)
                )
            }
        case .shoppingClearCompleted:
            return removingShoppingItems(from: shoppingList, deletedAt: now) { $0.checked || $0.checkedAt != nil }
        case .shoppingClearAll:
            return removingShoppingItems(from: shoppingList, deletedAt: now) { _ in true }
        default:
            return shoppingList
        }
    }

    public var replayTarget: NativeReplayTarget {
        switch queueableKind {
        case .captureDraftCreate, .captureDraftEdit, .captureDraftDiscard:
            .localCache
        default:
            .remote
        }
    }

    public var dependencyKey: String {
        switch queueableKind {
        case .recipeCreate:
            "recipe:new:\(clientMutationID)"
        case .recipeUpdate, .recipeDelete, .recipeFork, .recipeStepCreate, .recipeStepUpdate, .recipeStepDelete, .recipeStepReorder, .recipeIngredientAdd, .recipeIngredientDelete, .recipeOutputUsesReplace, .recipeOrganize, .spoonCreate, .spoonCreatePhoto, .spoonUpdate, .spoonDelete, .coverUpload, .coverSetActive, .coverSetNoCover, .coverArchive, .coverRegenerate, .coverFromSpoon:
            "recipe:\(stringValue("recipeId") ?? "")"
        case .cookbookCreate:
            "cookbook:new:\(clientMutationID)"
        case .cookbookUpdate, .cookbookDelete, .cookbookAddRecipe, .cookbookRemoveRecipe:
            "cookbook:\(stringValue("cookbookId") ?? "")"
        case .savedRecipeKeep, .savedRecipeRemove:
            "saved:\(stringValue("recipeId") ?? "")"
        case .shoppingAddItem, .shoppingAddFromRecipe:
            "shopping:new:\(clientMutationID)"
        case .shoppingCheckItem, .shoppingDeleteItem:
            // A stored change with no item id cannot be tied to one item, so it orders on the whole list.
            stringValue("itemId").map(Self.shoppingItemDependencyKey(itemID:)) ?? Self.shoppingListDependencyKey
        case .shoppingClearCompleted, .shoppingClearAll:
            Self.shoppingListDependencyKey
        case .planAddEntry, .planMoveEntry, .planRemoveEntry, .planShop:
            planDependencyKey
        case .householdAddItem, .householdCheckItem, .householdRemoveItem:
            householdDependencyKey
        case .profileDisplayUpdate, .profilePhotoUpload, .profilePhotoRemove:
            "profile:me"
        case .notificationPreferenceUpdate:
            "notification-preferences"
        case .apnsDeviceRegister, .apnsDeviceRevoke:
            "apns:\(stringValue("deviceId") ?? stringValue("token") ?? clientMutationID)"
        case .captureDraftCreate, .captureDraftEdit, .captureDraftDiscard:
            "capture:\(stringValue("draftId") ?? clientMutationID)"
        case .recipeImportSubmit:
            "import:\(clientMutationID)"
        }
    }

    var dependentDependencyKeysBlockedWithThisMutation: Set<String> {
        switch queueableKind {
        case .recipeCreate:
            ["recipe:recipe_local_\(clientMutationID)"]
        case .cookbookCreate:
            ["cookbook:cookbook_local_\(clientMutationID)"]
        default:
            []
        }
    }

    static let shoppingListDependencyKey = "shopping-list"

    /// Each shopping item orders on its own, so a change the server turns down holds only that item. An item added on
    /// this device (`item_local_<id>`, or `item_local_<id>-ingredient-<n>` from a recipe) orders with the edit that
    /// added it, and waits for it.
    static func shoppingItemDependencyKey(itemID: String) -> String {
        let localPrefix = "item_local_"
        guard itemID.hasPrefix(localPrefix) else {
            return "shopping:item:\(itemID)"
        }
        let local = itemID.dropFirst(localPrefix.count)
        let addingClientMutationID = local.range(of: "-ingredient-", options: .backwards).map { local[..<$0.lowerBound] } ?? local
        return "shopping:new:\(addingClientMutationID)"
    }

    /// Whether a held edit with one of `blockedDependencyKeys` keeps this edit from being sent. Clearing the list waits
    /// while any shopping change is held, so it never runs ahead of a check it would have cleared. The reverse holds too:
    /// while a clear is held, the shopping changes queued after it wait, so the clear cannot wipe them when it goes through.
    func isHeld(byBlockedDependencyKeys blockedDependencyKeys: Set<String>) -> Bool {
        if blockedDependencyKeys.contains(dependencyKey) {
            return true
        }
        if dependencyKey == Self.shoppingListDependencyKey {
            return blockedDependencyKeys.contains { $0.hasPrefix("shopping:") || $0 == Self.planShopDependencyKey }
        }
        if mutatesMealPlan {
            return isPlanChangeHeld(byBlockedDependencyKeys: blockedDependencyKeys)
        }
        return dependencyKey.hasPrefix("shopping:") && blockedDependencyKeys.contains(Self.shoppingListDependencyKey)
    }

    /// True when this edit names an id that the edit `clientMutationID` created on this device (`recipe_local_<id>`,
    /// `item_local_<id>-ingredient-2` and so on), so it cannot be sent without that edit.
    func referencesLocalIDs(createdBy clientMutationID: String) -> Bool {
        let marker = "_local_\(clientMutationID)"
        return values.values.contains { $0.containsLocalIDMarker(marker) }
    }

    init(
        clientMutationID: String,
        createdAt: String,
        queueableKind: NativeQueuedMutationKind,
        values: [String: JSONValue] = [:],
        media: [String: NativeStagedMediaUpload] = [:]
    ) {
        self.id = "native:\(clientMutationID)"
        self.clientMutationID = clientMutationID
        self.createdAt = createdAt
        self.payloadSchemaVersion = 1
        self.retryCount = 0
        self.nextRetryAt = nil
        self.lastError = nil
        self.refusal = nil
        self.mayBeOnServer = false
        self.queueableKind = queueableKind
        self.values = values
        self.media = media
    }

    private init(
        id: String,
        clientMutationID: String,
        createdAt: String,
        payloadSchemaVersion: Int,
        retryCount: Int,
        nextRetryAt: String?,
        lastError: String?,
        refusal: String?,
        mayBeOnServer: Bool,
        conflict: NativeSyncConflict? = nil,
        queueableKind: NativeQueuedMutationKind,
        values: [String: JSONValue],
        media: [String: NativeStagedMediaUpload]
    ) {
        self.id = id
        self.clientMutationID = clientMutationID
        self.createdAt = createdAt
        self.payloadSchemaVersion = payloadSchemaVersion
        self.retryCount = retryCount
        self.nextRetryAt = nextRetryAt
        self.lastError = lastError
        self.refusal = refusal
        self.mayBeOnServer = mayBeOnServer
        self.conflict = conflict
        self.queueableKind = queueableKind
        self.values = values
        self.media = media
    }

    public func recordingRetry(message: String, nextRetryAt: String) -> NativeQueuedMutation {
        var copy = self
        copy.retryCount += 1
        copy.lastError = message
        copy.nextRetryAt = nextRetryAt
        return copy
    }

    public func recordingError(_ message: String) -> NativeQueuedMutation {
        var copy = self
        copy.lastError = message
        copy.conflict = nil
        return copy
    }

    /// This change, held because the server turned it down. One this build can't read says so itself, so that isn't saved: a
    /// build that can read it has nothing to hold it for.
    func recording(_ conflict: NativeSyncConflict) -> NativeQueuedMutation {
        var copy = recordingError(conflict.message)
        guard unreadableConflict == nil else {
            copy.conflict = nil
            return copy
        }
        if case .recipeEdit(let clash) = conflict.kind, let edit = recipeEdit {
            // A saved version that gave way to a newer one has nothing left to send or to show.
            let left = edit.changes.filter { change in !change.givesWay || clash.unconflicted.contains { $0.field == change.field } }
            if left != edit.changes {
                copy = copy.replacingRecipeEdit(NativeRecipeEdit(changes: left, expectedUpdatedAt: edit.expectedUpdatedAt))
            }
        }
        copy.conflict = conflict
        return copy
    }

    func recordingRefusal(_ message: String) -> NativeQueuedMutation {
        var copy = recordingError(message)
        copy.refusal = message
        copy.mayBeOnServer = false
        return copy
    }

    func recordingSend() -> NativeQueuedMutation {
        var copy = self
        copy.mayBeOnServer = true
        return copy
    }

    public func replacingResourceIDs(_ replacements: [String: String]) -> NativeQueuedMutation {
        guard !replacements.isEmpty else {
            return self
        }

        var nextValues = values
        for key in Self.resourceIdentifierValueKeys {
            guard case .string(let value)? = nextValues[key],
                  let replacement = replacements[value] else {
                continue
            }
            nextValues[key] = .string(replacement)
        }

        return NativeQueuedMutation(
            id: id,
            clientMutationID: clientMutationID,
            createdAt: createdAt,
            payloadSchemaVersion: payloadSchemaVersion,
            retryCount: retryCount,
            nextRetryAt: nextRetryAt,
            lastError: lastError,
            refusal: refusal,
            mayBeOnServer: mayBeOnServer,
            conflict: conflict,
            queueableKind: queueableKind,
            values: nextValues,
            media: media
        )
    }

    public func recordingIDRemaps(_ idRemaps: [NativeSyncIDRemap]) -> NativeQueuedMutation {
        let replacements = Dictionary(idRemaps.map { ($0.localID, $0.serverID) }, uniquingKeysWith: { _, latest in latest })
        guard !replacements.isEmpty else {
            return self
        }

        var nextValues = values
        switch queueableKind {
        case .recipeCreate:
            nextValues["serverRecipeId"] = replacements["recipe_local_\(clientMutationID)"].map(JSONValue.string)
            let serverStepIDs = stepsValue("steps").indices.map { index in
                replacements["step_local_\(clientMutationID)_\(index + 1)"].map(JSONValue.string) ?? .null
            }
            nextValues["serverStepIds"] = .array(serverStepIDs)
            nextValues["serverStepIngredientIds"] = .array(stepsValue("steps").enumerated().map { stepIndex, step in
                guard case .object(let object) = step else {
                    return .array([])
                }
                return .array(ingredientsValue("ingredients", in: object).indices.map { ingredientIndex in
                    replacements["ingredient_local_\(clientMutationID)_\(stepIndex + 1)_\(ingredientIndex + 1)"].map(JSONValue.string) ?? .null
                })
            })
        case .recipeStepCreate:
            nextValues["serverStepId"] = replacements["step_local_\(clientMutationID)"].map(JSONValue.string)
            nextValues["serverIngredientIds"] = .array(ingredientsValue("ingredients").indices.map { index in
                replacements["ingredient_local_\(clientMutationID)_\(index + 1)"].map(JSONValue.string) ?? .null
            })
        case .recipeIngredientAdd:
            nextValues["serverIngredientId"] = replacements["ingredient_local_\(clientMutationID)"].map(JSONValue.string)
        case .shoppingAddItem:
            nextValues["serverItemId"] = replacements["item_local_\(clientMutationID)"].map(JSONValue.string)
        case .shoppingAddFromRecipe:
            let serverItemIDs = indexedServerShoppingItemIDs(from: replacements)
            if !serverItemIDs.isEmpty {
                nextValues["serverItemIds"] = .array(serverItemIDs)
            }
        case .planAddEntry:
            nextValues["serverEntryId"] = replacements[Self.localPlanEntryID(addedBy: clientMutationID)].map(JSONValue.string)
        case .householdAddItem:
            nextValues["serverHouseholdItemId"] = replacements[Self.localHouseholdItemID(addedBy: clientMutationID)].map(JSONValue.string)
        case .cookbookCreate:
            nextValues["serverCookbookId"] = replacements["cookbook_local_\(clientMutationID)"].map(JSONValue.string)
        case .spoonCreate, .spoonCreatePhoto:
            nextValues["serverSpoonId"] = replacements["spoon_local_\(clientMutationID)"].map(JSONValue.string)
        default:
            break
        }

        return replacingValues(nextValues)
    }

    private func replacingValues(_ nextValues: [String: JSONValue]) -> NativeQueuedMutation {
        NativeQueuedMutation(
            id: id,
            clientMutationID: clientMutationID,
            createdAt: createdAt,
            payloadSchemaVersion: payloadSchemaVersion,
            retryCount: retryCount,
            nextRetryAt: nextRetryAt,
            lastError: lastError,
            refusal: refusal,
            mayBeOnServer: mayBeOnServer,
            queueableKind: queueableKind,
            values: nextValues,
            media: media
        )
    }

    public func requestBuilder() throws -> APIRequestBuilder {
        switch queueableKind {
        case .recipeCreate:
            return try APIRequestSupport.privateJSON(method: .post, pathComponents: ["api", "v1", "recipes"], body: recipeCreateRequestBody())
        case .recipeUpdate:
            return try json(.patch, ["api", "v1", "recipes", requiredString("recipeId")], excluding: ["recipeId", Self.recipeEditBaseKey, Self.recipeEditGivesWayKey])
        case .recipeDelete:
            return try queryDeleteNoBody(["api", "v1", "recipes", requiredString("recipeId")])
        case .recipeFork:
            return try json(.post, ["api", "v1", "recipes", requiredString("recipeId"), "fork"], excluding: ["recipeId", "titleOverride"])
        case .recipeStepCreate:
            return try json(.post, ["api", "v1", "recipes", requiredString("recipeId"), "steps"], excluding: ["recipeId"])
        case .recipeStepUpdate:
            return try json(.patch, ["api", "v1", "recipes", requiredString("recipeId"), "steps", requiredString("stepId")], excluding: ["recipeId", "stepId"])
        case .recipeStepDelete:
            return try bodyDelete(["api", "v1", "recipes", requiredString("recipeId"), "steps", requiredString("stepId")], excluding: ["recipeId", "stepId"])
        case .recipeStepReorder:
            return try json(.post, ["api", "v1", "recipes", requiredString("recipeId"), "steps", "reorder"], excluding: ["recipeId"])
        case .recipeIngredientAdd:
            return try json(.post, ["api", "v1", "recipes", requiredString("recipeId"), "steps", requiredString("stepId"), "ingredients"], excluding: ["recipeId", "stepId"])
        case .recipeIngredientDelete:
            return try headerDelete(["api", "v1", "recipes", requiredString("recipeId"), "steps", requiredString("stepId"), "ingredients", requiredString("ingredientId")])
        case .recipeOutputUsesReplace:
            return try json(.put, ["api", "v1", "recipes", requiredString("recipeId"), "step-output-uses"], excluding: ["recipeId"])
        case .cookbookCreate:
            return try json(.post, ["api", "v1", "cookbooks"])
        case .cookbookUpdate:
            return try json(.patch, ["api", "v1", "cookbooks", requiredString("cookbookId")], excluding: ["cookbookId"])
        case .cookbookDelete:
            return try queryDeleteNoBody(["api", "v1", "cookbooks", requiredString("cookbookId")])
        case .cookbookAddRecipe:
            return try json(.post, ["api", "v1", "cookbooks", requiredString("cookbookId"), "recipes", requiredString("recipeId")], excluding: ["cookbookId", "recipeId", Self.recipeSummaryKey])
        case .cookbookRemoveRecipe:
            return try bodyDelete(["api", "v1", "cookbooks", requiredString("cookbookId"), "recipes", requiredString("recipeId")], excluding: ["cookbookId", "recipeId"])
        case .savedRecipeKeep:
            return try json(.put, ["api", "v1", "saved-recipes", requiredString("recipeId")], excluding: ["recipeId", Self.recipeSummaryKey])
        case .savedRecipeRemove:
            return try bodyDelete(["api", "v1", "saved-recipes", requiredString("recipeId")], excluding: ["recipeId"])
        case .shoppingAddItem:
            return try json(.post, ["api", "v1", "shopping-list", "items"])
        case .shoppingCheckItem:
            return try json(.patch, ["api", "v1", "shopping-list", "items", requiredString("itemId")], excluding: ["itemId"])
        case .shoppingDeleteItem:
            return try headerDelete(["api", "v1", "shopping-list", "items", requiredString("itemId")])
        case .shoppingAddFromRecipe:
            return try json(.post, ["api", "v1", "shopping-list", "add-from-recipe"])
        case .shoppingClearCompleted:
            return try json(.post, ["api", "v1", "shopping-list", "clear-completed"])
        case .shoppingClearAll:
            return try json(.post, ["api", "v1", "shopping-list", "clear-all"])
        case .planAddEntry:
            return try json(.post, ["api", "v1", "plan", "entries"])
        case .planMoveEntry:
            return try json(.patch, ["api", "v1", "plan", "entries", requiredString("entryId")], excluding: ["entryId"])
        case .planRemoveEntry:
            return try queryDeleteNoBody(["api", "v1", "plan", "entries", requiredString("entryId")])
        case .planShop:
            return try json(.post, ["api", "v1", "plan", "shopping-list"])
        case .householdAddItem:
            return try json(.post, ["api", "v1", "households", requiredString("householdId"), "lists", requiredString("householdListId"), "items"], excluding: Self.householdPathKeys)
        case .householdCheckItem:
            return try json(.patch, ["api", "v1", "households", requiredString("householdId"), "lists", requiredString("householdListId"), "items", requiredString("householdItemId")], excluding: Self.householdPathKeys)
        case .householdRemoveItem:
            return try queryDeleteNoBody(["api", "v1", "households", requiredString("householdId"), "lists", requiredString("householdListId"), "items", requiredString("householdItemId")])
        case .spoonCreate:
            return try json(.post, ["api", "v1", "recipes", requiredString("recipeId"), "spoons"], excluding: ["recipeId"])
        case .spoonCreatePhoto:
            return try multipart(.post, ["api", "v1", "recipes", requiredString("recipeId"), "spoons"], fileField: "photo", mediaKey: "photo")
        case .spoonUpdate:
            return try json(.patch, ["api", "v1", "recipes", requiredString("recipeId"), "spoons", requiredString("spoonId")], excluding: ["recipeId", "spoonId"])
        case .spoonDelete:
            return try headerDelete(["api", "v1", "recipes", requiredString("recipeId"), "spoons", requiredString("spoonId")])
        case .coverUpload:
            return try coverUploadRequestBuilder()
        case .coverSetActive:
            return try json(.patch, ["api", "v1", "recipes", requiredString("recipeId"), "covers", requiredString("coverId")], excluding: ["recipeId", "coverId"])
        case .coverSetNoCover:
            return try json(.patch, ["api", "v1", "recipes", requiredString("recipeId"), "covers"], excluding: ["recipeId"])
        case .coverArchive:
            return try queryDeleteWithBody(["api", "v1", "recipes", requiredString("recipeId"), "covers", requiredString("coverId")], excluding: ["recipeId", "coverId"])
        case .coverRegenerate:
            return try json(.post, ["api", "v1", "recipes", requiredString("recipeId"), "covers", "regenerate"], excluding: ["recipeId"])
        case .coverFromSpoon:
            return try json(.post, ["api", "v1", "recipes", requiredString("recipeId"), "covers", "from-spoon", requiredString("spoonId")], excluding: ["recipeId", "spoonId"])
        case .profileDisplayUpdate:
            return try json(.patch, ["api", "v1", "me"])
        case .profilePhotoUpload:
            return try multipart(.post, ["api", "v1", "me", "photo"], fileField: "photo", mediaKey: "photo")
        case .profilePhotoRemove:
            return headerDelete(["api", "v1", "me", "photo"])
        case .notificationPreferenceUpdate:
            return try json(.patch, ["api", "v1", "me", "notification-preferences"])
        case .apnsDeviceRegister:
            return try json(.post, ["api", "v1", "me", "apns-devices"])
        case .apnsDeviceRevoke:
            return try headerDelete(["api", "v1", "me", "apns-devices", requiredString("deviceId")])
        case .recipeImportSubmit:
            return try json(.post, ["api", "v1", "recipes", "import"]).waiting(upTo: APIRequestTimeout.recipeImportSeconds)
        case .captureDraftCreate, .captureDraftEdit, .captureDraftDiscard:
            throw NativeQueuedMutationRequestError.localOnlyMutation
        case .recipeOrganize:
            throw NativeQueuedMutationRequestError.needsServerState
        }
    }

    private func json(_ method: APIRequestMethod, _ pathComponents: [String], excluding excludedKeys: Set<String> = []) throws -> APIRequestBuilder {
        try APIRequestSupport.privateJSON(method: method, pathComponents: pathComponents, body: requestBody(includeClientMutation: true, excluding: excludedKeys))
    }

    private static let householdPathKeys: Set<String> = ["householdId", "householdListId", "householdItemId"]

    private func queryDeleteNoBody(_ pathComponents: [String]) throws -> APIRequestBuilder {
        try APIRequestSupport.privateJSONDelete(
            pathComponents: pathComponents,
            clientMutationID: clientMutationID,
            idempotency: .query
        )
    }

    private func queryDeleteWithBody(_ pathComponents: [String], excluding excludedKeys: Set<String>) throws -> APIRequestBuilder {
        try APIRequestSupport.privateJSONDelete(
            pathComponents: pathComponents,
            clientMutationID: clientMutationID,
            idempotency: .query,
            body: requestBody(includeClientMutation: false, excluding: excludedKeys)
        )
    }

    private func bodyDelete(_ pathComponents: [String], excluding excludedKeys: Set<String>) throws -> APIRequestBuilder {
        try APIRequestSupport.privateJSONDelete(
            pathComponents: pathComponents,
            clientMutationID: clientMutationID,
            idempotency: .body,
            body: requestBody(includeClientMutation: false, excluding: excludedKeys)
        )
    }

    private func headerDelete(_ pathComponents: [String]) -> APIRequestBuilder {
        APIRequestBuilder(
            method: .delete,
            pathComponents: pathComponents,
            queryItems: [],
            headers: ["X-Client-Mutation-Id": clientMutationID],
            defaultAuthorization: .includeBearerToken,
            responseCachePolicy: .privateNoStore
        )
    }

    private func multipart(
        _ method: APIRequestMethod,
        _ pathComponents: [String],
        fileField: String,
        mediaKey: String
    ) throws -> APIRequestBuilder {
        let media = try requiredMedia(mediaKey)
        var fields: [String: String] = ["clientMutationId": clientMutationID]
        for (key, value) in values where key != "recipeId" && key != "photo" && key != "image" {
            switch value {
            case .string(let string):
                fields[key] = string
            case .bool(let bool):
                fields[key] = String(bool)
            case .null, .number, .array, .object:
                break
            }
        }
        return try APIRequestSupport.privateMultipart(
            method: method,
            pathComponents: pathComponents,
            fileField: fileField,
            file: UploadFile(fileName: media.fileName, contentType: media.contentType, data: media.data),
            fields: fields
        )
    }

    private func coverUploadRequestBuilder() throws -> APIRequestBuilder {
        let media = try RecipeCoverImageNormalizer.serverUpload.normalize(upload: requiredMedia("photo"))
        var fields: [String: String] = [
            "clientMutationId": clientMutationID,
            "activateWhenReady": String(boolValue("activateWhenReady") ?? boolValue("activate") ?? true),
            "generateEditorial": String(boolValue("generateEditorial") ?? true),
            "postAsSpoon": String(boolValue("postAsSpoon") ?? false)
        ]
        if let note = stringValue("note") {
            fields["note"] = note
        }
        if let nextTime = stringValue("nextTime") {
            fields["nextTime"] = nextTime
        }
        if let cookedAt = stringValue("cookedAt") {
            fields["cookedAt"] = cookedAt
        }

        return try APIRequestSupport.privateMultipart(
            method: .post,
            pathComponents: ["api", "v1", "recipes", requiredString("recipeId"), "image"],
            fileField: "photo",
            file: UploadFile(fileName: media.fileName, contentType: media.contentType, data: media.data),
            fields: fields
        )
    }

    /// POST /api/v1/recipes rejects outputStepNums on a step as an unknown request body field. Creates queued by
    /// builds that still stored it on each step replay without it.
    private func recipeCreateRequestBody() -> [String: Any] {
        var body = requestBody(includeClientMutation: true, excluding: [])
        body["steps"] = (body["steps"] as? [Any])?.map { step in
            (step as? [String: Any])?.filter { $0.key != "outputStepNums" } ?? step
        }
        return body
    }

    private func requestBody(includeClientMutation: Bool, excluding excludedKeys: Set<String>) -> [String: Any] {
        var body: [String: Any] = [:]
        if includeClientMutation {
            body["clientMutationId"] = clientMutationID
        }
        for (key, value) in values where !excludedKeys.contains(key) && !Self.internalValueKeys.contains(key) {
            body[key] = APIRequestSupport.jsonObject(from: value)
        }
        return body
    }

    private func requiredString(_ key: String) throws -> String {
        guard let value = stringValue(key) else {
            throw NativeQueuedMutationRequestError.missingField(key)
        }
        return value
    }

    func stringValue(_ key: String) -> String? {
        guard case .string(let value)? = values[key] else {
            return nil
        }
        return value
    }

    private func requiredMedia(_ key: String) throws -> NativeStagedMediaUpload {
        guard let value = media[key] else {
            throw NativeQueuedMutationRequestError.missingMedia(key)
        }
        return value
    }

    private static let internalValueKeys: Set<String> = [
        "serverRecipeId",
        "serverStepId",
        "serverStepIds",
        "serverIngredientId",
        "serverIngredientIds",
        "serverStepIngredientIds",
        "serverItemId",
        "serverItemIds",
        "serverCookbookId",
        "serverSpoonId",
        "shoppingRecipeIngredients",
        "serverEntryId",
        "plannedRecipeTitle",
        "plannedRecipeCover",
        "serverHouseholdItemId",
        "householdListName"
    ]

    private static let resourceIdentifierValueKeys: Set<String> = [
        "recipeId",
        "stepId",
        "inputStepId",
        "ingredientId",
        "cookbookId",
        "itemId",
        "entryId",
        "householdItemId",
        "spoonId",
        "coverId",
        "replacementCoverId",
        "deviceId",
        "draftId"
    ]
}

extension [NativeQueuedMutation] {
    /// The recipes and cookbooks as they will read once the server has these changes, which say in both places which
    /// recipes a cookbook holds. A changed recipe reads as changed at `recipesUpdatedAt`, or when its change was made.
    /// `saved` and the changes in `waiting`, which `recipes` and `cookbooks` already have, help say which recipes are
    /// in which cookbooks.
    func applyingOptimistically(
        toRecipes recipes: [Recipe],
        cookbooks: [Cookbook],
        saved: SavedRecipes? = nil,
        after waiting: [NativeQueuedMutation] = [],
        fallbackChef: ChefSummary,
        recipesUpdatedAt: String? = nil
    ) -> (recipes: [Recipe], cookbooks: [Cookbook]) {
        var recipesBefore: [[Recipe]] = []
        var current = (recipes: recipes, cookbooks: cookbooks)
        for mutation in self {
            recipesBefore.append(current.recipes)
            current = (
                mutation.applyingOptimisticRecipeMutation(
                    to: current.recipes,
                    cookbooks: current.cookbooks,
                    fallbackChef: fallbackChef,
                    now: recipesUpdatedAt ?? mutation.createdAt
                ),
                mutation.applyingOptimisticCookbookMutation(
                    to: current.cookbooks,
                    fallbackChef: fallbackChef,
                    recipes: current.recipes,
                    now: mutation.createdAt
                )
            )
        }
        // A recipe filed and then edited reads in its cookbook as it does after the edit. A deleted one is only in the
        // recipes from before its deletion, which say which cookbooks it was in.
        let edited = current.recipes
        var places = CookbookPlaces(recipes: recipes, cookbooks: cookbooks, saved: saved, waiting: waiting)
        return (edited, zip(self, recipesBefore).reduce(cookbooks) { cookbooks, change in
            change.0.applyingOptimisticCookbookMutation(
                to: cookbooks,
                fallbackChef: fallbackChef,
                recipes: edited + change.1,
                now: change.0.createdAt,
                wasInCookbook: places.apply(change.0),
                deletedFrom: places.delete(change.0)
            )
        })
    }
}

/// Which recipes are known to be in which cookbooks, or known not to be.
private struct CookbookPlaces {
    private struct Place: Hashable {
        let cookbookID: String
        let recipeID: String
    }

    private var isIn: [Place: Bool] = [:]

    /// The server's Saved says it best: a synced recipe can still name a cookbook it was since taken out of.
    init(recipes: [Recipe], cookbooks: [Cookbook], saved: SavedRecipes?, waiting: [NativeQueuedMutation]) {
        for cookbook in cookbooks {
            for recipe in cookbook.recipes {
                isIn[Place(cookbookID: cookbook.id, recipeID: recipe.id)] = true
            }
        }
        let filed: [(String, [String])] = saved.map { $0.recipes.map { ($0.summary.id, $0.cookbookIDs) } } ?? recipes.map { ($0.id, $0.cookbooks.map(\.id)) }
        for (recipeID, cookbookIDs) in filed {
            for cookbookID in cookbookIDs {
                isIn[Place(cookbookID: cookbookID, recipeID: recipeID)] = true
            }
        }
        for mutation in waiting {
            _ = apply(mutation)
        }
    }

    /// Files or takes out the recipe `mutation` names, and says whether it was in the cookbook before.
    mutating func apply(_ mutation: NativeQueuedMutation) -> Bool? {
        guard mutation.changesOneCookbookPlace, let cookbookID = mutation.cookbookID, let recipeID = mutation.recipeID else {
            return nil
        }
        return isIn.updateValue(mutation.queueableKind == .cookbookAddRecipe, forKey: Place(cookbookID: cookbookID, recipeID: recipeID))
    }

    /// The cookbooks the recipe `mutation` deletes was in; nil when it deletes none.
    mutating func delete(_ mutation: NativeQueuedMutation) -> Set<String>? {
        guard mutation.queueableKind == .recipeDelete, let recipeID = mutation.recipeID else {
            return nil
        }
        let places = isIn.filter { $0.key.recipeID == recipeID && $0.value }.keys
        for place in places {
            isIn[place] = false
        }
        return Set(places.map(\.cookbookID))
    }
}

extension NativeQueuedMutation {
    var mutatesRecipeCache: Bool {
        switch queueableKind {
        case .recipeCreate,
             .recipeUpdate,
             .recipeDelete,
             .recipeStepCreate,
             .recipeStepUpdate,
             .recipeStepDelete,
             .recipeStepReorder,
             .recipeIngredientAdd,
             .recipeIngredientDelete,
             .recipeOutputUsesReplace,
             .spoonCreate,
             .spoonCreatePhoto,
             .spoonUpdate,
             .spoonDelete,
             .coverSetNoCover,
             .coverSetActive:
            return true
        case .coverArchive:
            return boolValue("confirmNoCover") == true || optionalStringValue("replacementCoverId") != nil
        case .coverFromSpoon:
            return boolValue("activate") == true
        case .coverRegenerate:
            return boolValue("activateWhenReady") == true
        default:
            return false
        }
    }

    var mutatesOrganizersCache: Bool {
        queueableKind == .recipeOrganize
    }

    var mutatesShoppingCache: Bool {
        switch queueableKind {
        case .shoppingAddItem,
             .shoppingCheckItem,
             .shoppingDeleteItem,
             .shoppingAddFromRecipe,
             .shoppingClearCompleted,
             .shoppingClearAll:
            return true
        default:
            return false
        }
    }

    /// Whether the server changes the shopping list for it. What the meal plan adds is known only once the server answers.
    var changesShoppingList: Bool {
        mutatesShoppingCache || queueableKind == .planShop
    }

    var mutatesSavedRecipesCache: Bool {
        queueableKind == .savedRecipeKeep || queueableKind == .savedRecipeRemove
    }

    var mutatesCookbookCache: Bool {
        switch queueableKind {
        case .cookbookCreate,
             .cookbookUpdate,
             .cookbookDelete,
             .cookbookAddRecipe,
             .cookbookRemoveRecipe,
             .recipeDelete:
            return true
        default:
            return false
        }
    }
}

extension NativeQueuedMutation {
    func applyingToRecipe(in recipes: [Recipe], updatedAt: String, update: (Recipe) -> Recipe) -> [Recipe] {
        guard let recipeID else {
            return recipes
        }
        return recipes.map { recipe in
            recipe.id == recipeID ? update(recipe).copy(updatedAt: updatedAt) : recipe
        }
    }

    /// Changes a recipe's cooks, which doesn't edit the recipe, so its `updatedAt` stays. When a cook's photo becomes the
    /// cover, sync brings the server's cover and date.
    func applyingToCooks(in recipes: [Recipe], update: (Recipe) -> [RecipeDetailRecentSpoon]) -> [Recipe] {
        recipes.map { $0.id == recipeID ? $0.replacingRecentSpoons(update($0)) : $0 }
    }

    func clearingActiveRecipeCover(in recipes: [Recipe], updatedAt: String) -> [Recipe] {
        applyingToRecipe(in: recipes, updatedAt: updatedAt) { recipe in
            recipe.copy(
                coverImageURL: .some(nil),
                coverProvenanceLabel: .some(nil),
                coverSourceType: .some(nil),
                coverVariant: .some(nil),
                updatedAt: updatedAt
            )
        }
    }

    func upsertingRecipe(_ recipe: Recipe, into recipes: [Recipe]) -> [Recipe] {
        guard recipes.contains(where: { $0.id == recipe.id }) else {
            return (recipes + [recipe]).sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        }
        return recipes.map { $0.id == recipe.id ? recipe : $0 }
    }

    func optimisticCreatedRecipe(fallbackChef: ChefSummary, now: String) -> Recipe {
        let id = stringValue("serverRecipeId") ?? "recipe_local_\(clientMutationID)"
        let canonicalURL = URL(string: "https://spoonjoy.app/recipes/\(id)")!
        return Recipe(
            id: id,
            title: stringValue("title") ?? "Untitled Recipe",
            description: optionalStringValue("description"),
            servings: optionalStringValue("servings"),
            chef: fallbackChef,
            coverImageURL: nil,
            coverProvenanceLabel: nil,
            coverSourceType: nil,
            coverVariant: nil,
            href: "/recipes/\(id)",
            canonicalURL: canonicalURL,
            attribution: RecipeAttribution(
                creditText: "Queued offline by \(fallbackChef.username) on Spoonjoy",
                canonicalURL: canonicalURL,
                sourceURLRaw: nil,
                sourceHost: nil,
                sourceRecipe: nil
            ),
            createdAt: createdAt,
            updatedAt: now,
            steps: stepsValue("steps").enumerated().map { index, step in
                optimisticStep(from: step, index: index + 1, now: now)
            },
            cookbooks: []
        )
    }

    func upsertingCookbook(_ cookbook: Cookbook, into cookbooks: [Cookbook]) -> [Cookbook] {
        guard cookbooks.contains(where: { $0.id == cookbook.id }) else {
            return (cookbooks + [cookbook]).sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
        }
        return cookbooks.map { $0.id == cookbook.id ? cookbook : $0 }
    }

    func optimisticCreatedCookbook(fallbackChef: ChefSummary, now: String) -> Cookbook {
        let id = optimisticCookbookID ?? "cookbook_local_\(clientMutationID)"
        let title = stringValue("title") ?? "Untitled Cookbook"
        let canonicalURL = URL(string: "https://spoonjoy.app/cookbooks/\(id)")!
        return Cookbook(
            id: id,
            title: title,
            chef: fallbackChef,
            recipeCount: 0,
            cover: CookbookCover(imageURLs: []),
            href: "/cookbooks/\(id)",
            canonicalURL: canonicalURL,
            attribution: CookbookAttribution(
                creditText: "\(title) by \(fallbackChef.username) on Spoonjoy",
                canonicalURL: canonicalURL
            ),
            createdAt: createdAt,
            updatedAt: now,
            recipes: []
        )
    }

    func optimisticCreatedSpoon(for recipe: Recipe, fallbackChef: ChefSummary, now: String) -> RecipeDetailRecentSpoon {
        RecipeDetailRecentSpoon(
            id: stringValue("serverSpoonId") ?? "spoon_local_\(clientMutationID)",
            chefID: fallbackChef.id,
            recipeID: recipeID ?? recipe.id,
            cookedAt: optionalStringValue("cookedAt") ?? now,
            photoURL: optionalURLValue("photoUrl"),
            note: optionalStringValue("note"),
            nextTime: optionalStringValue("nextTime"),
            deletedAt: nil,
            createdAt: createdAt,
            updatedAt: now,
            chef: fallbackChef
        )
    }

    func updatedSpoon(_ spoon: RecipeDetailRecentSpoon, updatedAt: String) -> RecipeDetailRecentSpoon {
        RecipeDetailRecentSpoon(
            id: spoon.id,
            chefID: spoon.chefID,
            recipeID: spoon.recipeID,
            cookedAt: containsValue("cookedAt") ? optionalStringValue("cookedAt") : spoon.cookedAt,
            photoURL: containsValue("photoUrl") ? optionalURLValue("photoUrl") : spoon.photoURL,
            note: containsValue("note") ? optionalStringValue("note") : spoon.note,
            nextTime: containsValue("nextTime") ? optionalStringValue("nextTime") : spoon.nextTime,
            deletedAt: spoon.deletedAt,
            createdAt: spoon.createdAt,
            updatedAt: updatedAt,
            chef: spoon.chef
        )
    }

    func optimisticStep(now: String) -> RecipeStep {
        let stepNum = intValue("stepNum") ?? 1
        return RecipeStep(
            id: stringValue("serverStepId") ?? "step_local_\(clientMutationID)",
            stepNum: stepNum,
            stepTitle: optionalStringValue("stepTitle"),
            description: stringValue("description") ?? "",
            duration: intValue("duration"),
            ingredients: ingredientsValue("ingredients").enumerated().map { index, ingredient in
                optimisticIngredient(from: ingredient, index: index + 1)
            },
            usingSteps: outputUses(inputStepNum: stepNum, recipe: nil)
        )
    }

    func optimisticStep(from value: JSONValue, index: Int, now _: String) -> RecipeStep {
        guard case .object(let object) = value else {
            return RecipeStep(id: serverStepID(at: index) ?? "step_local_\(clientMutationID)_\(index)", stepNum: index, stepTitle: nil, description: "", duration: nil, ingredients: [])
        }
        let stepNum = intValue("stepNum", in: object) ?? index
        return RecipeStep(
            id: serverStepID(at: index) ?? "step_local_\(clientMutationID)_\(index)",
            stepNum: stepNum,
            stepTitle: optionalStringValue("stepTitle", in: object),
            description: stringValue("description", in: object) ?? "",
            duration: intValue("duration", in: object),
            ingredients: ingredientsValue("ingredients", in: object).enumerated().map { ingredientIndex, ingredient in
                optimisticIngredient(from: ingredient, stepIndex: index, ingredientIndex: ingredientIndex + 1)
            },
            usingSteps: outputUses(inputStepNum: stepNum, outputStepNums: intArrayValue("outputStepNums", in: object), recipe: nil)
        )
    }

    func optimisticIngredient() -> RecipeIngredient {
        RecipeIngredient(
            id: stringValue("serverIngredientId") ?? "ingredient_local_\(clientMutationID)",
            name: stringValue("name") ?? "",
            quantity: doubleValue("quantity") ?? 1,
            unit: optionalStringValue("unit")
        )
    }

    func optimisticIngredient(from value: JSONValue, index: Int) -> RecipeIngredient {
        guard case .object(let object) = value else {
            return RecipeIngredient(id: serverIngredientID(at: index) ?? "ingredient_local_\(clientMutationID)_\(index)", name: "", quantity: 1, unit: nil)
        }
        return RecipeIngredient(
            id: serverIngredientID(at: index) ?? "ingredient_local_\(clientMutationID)_\(index)",
            name: stringValue("name", in: object) ?? "",
            quantity: doubleValue("quantity", in: object) ?? 1,
            unit: optionalStringValue("unit", in: object)
        )
    }

    func optimisticIngredient(from value: JSONValue, stepIndex: Int, ingredientIndex: Int) -> RecipeIngredient {
        let id = serverIngredientID(stepIndex: stepIndex, ingredientIndex: ingredientIndex)
            ?? "ingredient_local_\(clientMutationID)_\(stepIndex)_\(ingredientIndex)"
        guard case .object(let object) = value else {
            return RecipeIngredient(id: id, name: "", quantity: 1, unit: nil)
        }
        return RecipeIngredient(
            id: id,
            name: stringValue("name", in: object) ?? "",
            quantity: doubleValue("quantity", in: object) ?? 1,
            unit: optionalStringValue("unit", in: object)
        )
    }

    func outputUses(inputStepNum: Int, recipe: Recipe?) -> [RecipeStepOutputUse] {
        outputUses(inputStepNum: inputStepNum, outputStepNums: intArrayValue("outputStepNums"), recipe: recipe)
    }

    func outputUses(inputStepNum: Int, outputStepNums: [Int], recipe: Recipe?) -> [RecipeStepOutputUse] {
        outputStepNums.filter { $0 < inputStepNum }.uniqued().map { outputStepNum in
            let source = recipe?.steps.first { $0.stepNum == outputStepNum }
            return RecipeStepOutputUse(
                id: "use_local_\(clientMutationID)_\(inputStepNum)_\(outputStepNum)",
                inputStepNum: inputStepNum,
                outputStepNum: outputStepNum,
                outputOfStep: RecipeStepOutputReference(stepNum: outputStepNum, stepTitle: source?.stepTitle)
            )
        }
    }

    func optionalStringValue(_ key: String) -> String? {
        optionalStringValue(key, in: values)
    }

    func optionalURLValue(_ key: String) -> URL? {
        optionalStringValue(key).flatMap(URL.init(string:))
    }

    func containsValue(_ key: String) -> Bool {
        values[key] != nil
    }

    func optionalStringValue(_ key: String, in object: [String: JSONValue]) -> String? {
        guard let value = object[key] else {
            return nil
        }
        if case .null = value {
            return nil
        }
        guard case .string(let string) = value else {
            return nil
        }
        return string
    }

    func stringValue(_ key: String, in object: [String: JSONValue]) -> String? {
        guard case .string(let value)? = object[key] else {
            return nil
        }
        return value
    }

    func serverStepID(at oneBasedIndex: Int) -> String? {
        guard oneBasedIndex > 0,
              case .array(let values)? = values["serverStepIds"],
              values.indices.contains(oneBasedIndex - 1),
              case .string(let value) = values[oneBasedIndex - 1],
              !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return value
    }

    func serverIngredientID(at oneBasedIndex: Int) -> String? {
        guard oneBasedIndex > 0,
              case .array(let values)? = values["serverIngredientIds"],
              values.indices.contains(oneBasedIndex - 1),
              case .string(let value) = values[oneBasedIndex - 1],
              !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return value
    }

    func serverIngredientID(stepIndex: Int, ingredientIndex: Int) -> String? {
        guard stepIndex > 0,
              ingredientIndex > 0,
              case .array(let stepValues)? = values["serverStepIngredientIds"],
              stepValues.indices.contains(stepIndex - 1),
              case .array(let ingredientValues) = stepValues[stepIndex - 1],
              ingredientValues.indices.contains(ingredientIndex - 1),
              case .string(let value) = ingredientValues[ingredientIndex - 1],
              !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return value
    }

    func intValue(_ key: String) -> Int? {
        intValue(key, in: values)
    }

    func intValue(_ key: String, in object: [String: JSONValue]) -> Int? {
        guard case .number(let value)? = object[key], value.rounded() == value else {
            return nil
        }
        return Int(value)
    }

    func doubleValue(_ key: String) -> Double? {
        doubleValue(key, in: values)
    }

    func doubleValue(_ key: String, in object: [String: JSONValue]) -> Double? {
        guard case .number(let value)? = object[key] else {
            return nil
        }
        return value
    }

    func boolValue(_ key: String) -> Bool? {
        guard case .bool(let value)? = values[key] else {
            return nil
        }
        return value
    }

    func optimisticShoppingListBase(
        _ shoppingList: ShoppingListState?,
        fallbackChef: ChefSummary,
        now: String
    ) -> ShoppingListState {
        shoppingList ?? ShoppingListState(
            id: "native-shopping-list",
            chef: fallbackChef,
            items: [],
            nextCursor: "",
            updatedAt: now
        )
    }

    func removingShoppingItems(
        from shoppingList: ShoppingListState?,
        deletedAt: String,
        matching predicate: (ShoppingListItem) -> Bool
    ) -> ShoppingListState? {
        guard var updated = shoppingList else {
            return nil
        }

        for item in updated.receiptItems where predicate(item) {
            updated = try! updated.removingItem(id: item.id, deletedAt: deletedAt)
        }

        return updated
    }

    func shoppingRecipeIngredientsForReplay(recipes: [Recipe]) -> [JSONValue] {
        let descriptors = shoppingRecipeIngredientsValue()
        if !descriptors.isEmpty {
            return descriptors
        }

        guard let recipeID = stringValue("recipeId"),
              let recipe = recipes.first(where: { $0.id == recipeID }) else {
            return []
        }

        let scaleFactor = doubleValue("scaleFactor") ?? 1
        return recipe.steps.flatMap(\.ingredients).map { ingredient in
            .object([
                "name": .string(ingredient.name),
                "quantity": .number(ingredient.quantity * scaleFactor),
                "unit": ingredient.unit.map(JSONValue.string) ?? .null
            ])
        }
    }

    func intArrayValue(_ key: String) -> [Int] {
        intArrayValue(key, in: values)
    }

    func intArrayValue(_ key: String, in object: [String: JSONValue]) -> [Int] {
        guard case .array(let values)? = object[key] else {
            return []
        }
        return values.compactMap { value in
            guard case .number(let number) = value, number.rounded() == number else {
                return nil
            }
            return Int(number)
        }
    }

    func stepsValue(_ key: String) -> [JSONValue] {
        guard case .array(let values)? = values[key] else {
            return []
        }
        return values
    }

    func ingredientsValue(_ key: String) -> [JSONValue] {
        ingredientsValue(key, in: values)
    }

    func ingredientsValue(_ key: String, in object: [String: JSONValue]) -> [JSONValue] {
        guard case .array(let values)? = object[key] else {
            return []
        }
        return values
    }

    var addedShoppingItems: NativeSyncAddedShoppingItems? {
        try? values["addedItems"]?.decoded(NativeSyncAddedShoppingItems.self)
    }

    /// The server applied a repeated add earlier, so this device may already have downloaded what became of its items
    /// since. That is newer than the add's answer, which the server saved when it applied it.
    func keepingNewerShoppingItems(cached: [ShoppingListItem], tombstones: [NativeSyncTombstone]) -> NativeQueuedMutation {
        guard let added = addedShoppingItems, added.isRepeat else { return self }
        let stillCurrent = added.items.filter { item in
            !cached.contains { $0.id == item.id && $0.updatedAt >= item.updatedAt } &&
                !tombstones.contains { $0.resourceID == item.id && $0.updatedAt >= item.updatedAt }
        }
        return recordingAddedShoppingItems(NativeSyncAddedShoppingItems(items: stillCurrent, isRepeat: true))
    }

    func recordingAddedShoppingItems(_ added: NativeSyncAddedShoppingItems?) -> NativeQueuedMutation {
        guard let added, let value = try? JSONValue.encoded(added) else { return self }
        var nextValues = values
        nextValues["addedItems"] = value
        return replacingValues(nextValues)
    }

    func addedShoppingItems(from responseData: JSONValue) -> NativeSyncAddedShoppingItems? {
        let answered: [JSONValue]
        switch queueableKind {
        case .shoppingAddItem: answered = responseData.objectValue("item").map { [.object($0)] } ?? []
        case .shoppingAddFromRecipe: answered = responseData.objectArrayValue("items")
        case .shoppingCheckItem, .shoppingDeleteItem, .shoppingClearCompleted, .shoppingClearAll:
            return responseData.isRepeatedAnswer ? NativeSyncAddedShoppingItems(items: [], isRepeat: true) : nil
        default: return nil
        }
        guard !answered.isEmpty, let items = try? answered.map({ try $0.decoded(ShoppingListItem.self) }) else { return nil }
        return NativeSyncAddedShoppingItems(items: items, isRepeat: responseData.isRepeatedAnswer)
    }

    /// A check, removal or clear the server made earlier and only answers again. The sync downloaded what came of it
    /// before sending it, so making it here too would undo what was added or changed since.
    var isRepeatedShoppingChange: Bool {
        ![.shoppingAddItem, .shoppingAddFromRecipe].contains(queueableKind) && addedShoppingItems?.isRepeat == true
    }

    /// Files a recipe in a cookbook, or takes it out.
    var changesOneCookbookPlace: Bool {
        queueableKind == .cookbookAddRecipe || queueableKind == .cookbookRemoveRecipe
    }

    var answeredCookbook: NativeSyncAnsweredCookbook? {
        try? values["answeredCookbook"]?.decoded(NativeSyncAnsweredCookbook.self)
    }

    func recordingAnsweredCookbook(_ cookbook: NativeSyncAnsweredCookbook?) -> NativeQueuedMutation {
        guard let cookbook, let value = try? JSONValue.encoded(cookbook) else { return self }
        var nextValues = values
        nextValues["answeredCookbook"] = value
        return replacingValues(nextValues)
    }

    func answeredCookbook(from responseData: JSONValue) -> NativeSyncAnsweredCookbook? {
        guard changesOneCookbookPlace,
              let cookbook = responseData.objectValue("cookbook"),
              case .number(let count)? = cookbook["recipeCount"],
              let updatedAt = cookbook.stringValue("updatedAt") else {
            return nil
        }
        return NativeSyncAnsweredCookbook(
            recipeCount: Int(count), updatedAt: updatedAt, isRepeat: responseData.objectValue("mutation")?["replayed"] == .bool(true)
        )
    }

    func idRemaps(from responseData: JSONValue) -> [NativeSyncIDRemap] {
        switch queueableKind {
        case .recipeCreate:
            let recipe = responseData.objectValue("recipe") ?? [:]
            let requestSteps = stepsValue("steps")
            var remaps = [NativeSyncIDRemap]()
            appendRemap(
                localID: "recipe_local_\(clientMutationID)",
                serverID: recipe.stringValue("id") ?? responseData.objectStringValue("recipeId"),
                to: &remaps
            )
            for (responseIndex, step) in recipe.arrayValue("steps").enumerated() {
                let localStepIndex = localStepIndex(forResponseStep: step, fallbackIndex: responseIndex + 1)
                guard requestSteps.indices.contains(localStepIndex - 1) else {
                    continue
                }
                appendRemap(
                    localID: "step_local_\(clientMutationID)_\(localStepIndex)",
                    serverID: step.objectStringValue("id"),
                    to: &remaps
                )
                appendIngredientRemaps(
                    localIDPrefix: "ingredient_local_\(clientMutationID)_\(localStepIndex)",
                    requestIngredients: requestIngredients(forStepAt: localStepIndex - 1, in: requestSteps),
                    responseIngredients: step.objectArrayValue("ingredients"),
                    to: &remaps
                )
            }
            return remaps
        case .recipeStepCreate:
            let step = responseData.objectValue("step") ?? [:]
            var remaps = [NativeSyncIDRemap]()
            appendRemap(
                localID: "step_local_\(clientMutationID)",
                serverID: step.stringValue("id") ?? responseData.objectStringValue("stepId"),
                to: &remaps
            )
            appendIngredientRemaps(
                localIDPrefix: "ingredient_local_\(clientMutationID)",
                requestIngredients: ingredientsValue("ingredients"),
                responseIngredients: step.arrayValue("ingredients"),
                to: &remaps
            )
            return remaps
        case .recipeIngredientAdd:
            var remaps = [NativeSyncIDRemap]()
            appendRemap(
                localID: "ingredient_local_\(clientMutationID)",
                serverID: responseData.objectValue("ingredient")?.stringValue("id") ?? responseData.objectStringValue("ingredientId"),
                to: &remaps
            )
            return remaps
        case .shoppingAddItem:
            var remaps = [NativeSyncIDRemap]()
            appendRemap(
                localID: "item_local_\(clientMutationID)",
                serverID: responseData.objectValue("item")?.stringValue("id") ?? responseData.objectStringValue("itemId"),
                to: &remaps
            )
            return remaps
        case .shoppingAddFromRecipe:
            var remaps = [NativeSyncIDRemap]()
            let requestIngredients = shoppingRecipeIngredientsValue()
            let responseItems = responseData.objectArrayValue("items")
            if requestIngredients.isEmpty {
                for (index, item) in responseItems.enumerated() {
                    appendRemap(
                        localID: "item_local_\(clientMutationID)-ingredient-\(index + 1)",
                        serverID: item.objectStringValue("id"),
                        to: &remaps
                    )
                }
            } else {
                appendShoppingItemRemaps(
                    localIDPrefix: "item_local_\(clientMutationID)-ingredient",
                    requestIngredients: requestIngredients,
                    responseItems: responseItems,
                    to: &remaps
                )
            }
            return remaps
        case .planAddEntry:
            // A meal that was planned and has since been removed is answered with its id and no entry. It isn't on the
            // plan, so nothing gets that id.
            var remaps = [NativeSyncIDRemap]()
            appendRemap(
                localID: Self.localPlanEntryID(addedBy: clientMutationID),
                serverID: responseData.objectValue("entry")?.stringValue("id"),
                to: &remaps
            )
            return remaps
        case .householdAddItem:
            var remaps = [NativeSyncIDRemap]()
            appendRemap(
                localID: Self.localHouseholdItemID(addedBy: clientMutationID),
                serverID: addedHouseholdItemID(in: responseData),
                to: &remaps
            )
            return remaps
        case .cookbookCreate:
            var remaps = [NativeSyncIDRemap]()
            appendRemap(
                localID: "cookbook_local_\(clientMutationID)",
                serverID: responseData.objectValue("cookbook")?.stringValue("id") ?? responseData.objectStringValue("cookbookId"),
                to: &remaps
            )
            return remaps
        case .spoonCreate, .spoonCreatePhoto:
            var remaps = [NativeSyncIDRemap]()
            appendRemap(
                localID: "spoon_local_\(clientMutationID)",
                serverID: responseData.objectValue("spoon")?.stringValue("id") ?? responseData.objectStringValue("spoonId"),
                to: &remaps
            )
            return remaps
        default:
            return []
        }
    }

    func localStepIndex(forResponseStep step: JSONValue, fallbackIndex: Int) -> Int {
        guard case .object(let object) = step,
              let stepNum = intValue("stepNum", in: object),
              stepNum > 0 else {
            return fallbackIndex
        }
        return stepNum
    }

    func requestIngredients(forStepAt index: Int, in steps: [JSONValue]) -> [JSONValue] {
        guard steps.indices.contains(index),
              case .object(let object) = steps[index] else {
            return []
        }
        return ingredientsValue("ingredients", in: object)
    }

    func appendIngredientRemaps(
        localIDPrefix: String,
        requestIngredients: [JSONValue],
        responseIngredients: [JSONValue],
        to remaps: inout [NativeSyncIDRemap]
    ) {
        var usedResponseIndexes = Set<Int>()
        for (requestIndex, requestIngredient) in requestIngredients.enumerated() {
            appendRemap(
                localID: "\(localIDPrefix)_\(requestIndex + 1)",
                serverID: matchingResponseIngredientID(
                    for: requestIngredient,
                    in: responseIngredients,
                    usedResponseIndexes: &usedResponseIndexes
                ),
                to: &remaps
            )
        }
    }

    func appendShoppingItemRemaps(
        localIDPrefix: String,
        requestIngredients: [JSONValue],
        responseItems: [JSONValue],
        to remaps: inout [NativeSyncIDRemap]
    ) {
        var usedResponseIndexes = Set<Int>()
        for (requestIndex, requestIngredient) in requestIngredients.enumerated() {
            appendRemap(
                localID: "\(localIDPrefix)-\(requestIndex + 1)",
                serverID: matchingResponseShoppingItemID(
                    for: requestIngredient,
                    requestIngredients: requestIngredients,
                    in: responseItems,
                    usedResponseIndexes: &usedResponseIndexes
                ),
                to: &remaps
            )
        }
    }

    func matchingResponseIngredientID(
        for requestIngredient: JSONValue,
        in responseIngredients: [JSONValue],
        usedResponseIndexes: inout Set<Int>
    ) -> String? {
        guard case .object(let requestObject) = requestIngredient,
              let requestName = normalizedIngredientText(stringValue("name", in: requestObject) ?? stringValue("ingredientName", in: requestObject)),
              let requestUnit = normalizedIngredientText(optionalStringValue("unit", in: requestObject)),
              let requestQuantity = doubleValue("quantity", in: requestObject) else {
            return nil
        }

        for (responseIndex, responseIngredient) in responseIngredients.enumerated() where !usedResponseIndexes.contains(responseIndex) {
            guard case .object(let responseObject) = responseIngredient,
                  let serverID = responseObject.stringValue("id"),
                  let responseName = normalizedIngredientText(responseObject.stringValue("name")),
                  let responseUnit = normalizedIngredientText(responseObject.stringValue("unit")),
                  let responseQuantity = doubleValue("quantity", in: responseObject),
                  responseName == requestName,
                  responseUnit == requestUnit,
                  quantitiesMatch(responseQuantity, requestQuantity) else {
                continue
            }

            usedResponseIndexes.insert(responseIndex)
            return serverID
        }

        return nil
    }

    func matchingResponseShoppingItemID(
        for requestIngredient: JSONValue,
        requestIngredients: [JSONValue],
        in responseItems: [JSONValue],
        usedResponseIndexes: inout Set<Int>
    ) -> String? {
        guard case .object(let requestObject) = requestIngredient,
              let requestName = normalizedIngredientText(stringValue("name", in: requestObject)),
              let requestQuantity = doubleValue("quantity", in: requestObject) else {
            return nil
        }
        let requestUnit = normalizedOptionalIngredientText(optionalStringValue("unit", in: requestObject))

        for (responseIndex, responseItem) in responseItems.enumerated() where !usedResponseIndexes.contains(responseIndex) {
            guard case .object(let responseObject) = responseItem,
                  let serverID = responseObject.stringValue("id"),
                  let responseName = normalizedIngredientText(responseObject.stringValue("name")),
                  let responseQuantity = doubleValue("quantity", in: responseObject),
                  responseName == requestName,
                  normalizedOptionalIngredientText(responseObject.stringValue("unit")) == requestUnit,
                  quantitiesMatch(responseQuantity, requestQuantity) else {
                continue
            }

            usedResponseIndexes.insert(responseIndex)
            return serverID
        }

        guard let aggregateQuantity = aggregateShoppingQuantity(
            matchingName: requestName,
            matchingUnit: requestUnit,
            in: requestIngredients
        ) else {
            return nil
        }

        for responseItem in responseItems {
            guard case .object(let responseObject) = responseItem,
                  let serverID = responseObject.stringValue("id"),
                  let responseName = normalizedIngredientText(responseObject.stringValue("name")),
                  let responseQuantity = doubleValue("quantity", in: responseObject),
                  responseName == requestName,
                  normalizedOptionalIngredientText(responseObject.stringValue("unit")) == requestUnit,
                  quantitiesMatch(responseQuantity, aggregateQuantity) else {
                continue
            }

            return serverID
        }

        return nil
    }

    func aggregateShoppingQuantity(
        matchingName requestName: String,
        matchingUnit requestUnit: String?,
        in requestIngredients: [JSONValue]
    ) -> Double? {
        let matchingQuantities = requestIngredients.compactMap { ingredient -> Double? in
            guard case .object(let object) = ingredient,
                  normalizedIngredientText(stringValue("name", in: object)) == requestName,
                  normalizedOptionalIngredientText(optionalStringValue("unit", in: object)) == requestUnit else {
                return nil
            }
            return doubleValue("quantity", in: object)
        }

        guard matchingQuantities.count > 1 else {
            return nil
        }
        return matchingQuantities.reduce(0, +)
    }

    func normalizedIngredientText(_ value: String?) -> String? {
        guard let normalized = value?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !normalized.isEmpty else {
            return nil
        }
        return normalized
    }

    func normalizedOptionalIngredientText(_ value: String?) -> String? {
        let normalized = value?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return normalized?.isEmpty == false ? normalized : nil
    }

    func quantitiesMatch(_ lhs: Double, _ rhs: Double) -> Bool {
        abs(lhs - rhs) <= 0.000_000_1
    }

    func appendRemap(localID: String, serverID: String?, to remaps: inout [NativeSyncIDRemap]) {
        guard let serverID,
              !serverID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              localID != serverID else {
            return
        }

        remaps.append(NativeSyncIDRemap(localID: localID, serverID: serverID))
    }

    func indexedServerShoppingItemIDs(from replacements: [String: String]) -> [JSONValue] {
        let prefix = "item_local_\(clientMutationID)-ingredient-"
        let indexedReplacements = replacements.compactMap { localID, serverID -> (Int, String)? in
            guard localID.hasPrefix(prefix),
                  let index = Int(localID.dropFirst(prefix.count)),
                  index > 0 else {
                return nil
            }
            return (index, serverID)
        }
        guard let maxIndex = indexedReplacements.map(\.0).max() else {
            return []
        }

        var serverItemIDs = Array(repeating: JSONValue.null, count: maxIndex)
        for (index, serverID) in indexedReplacements {
            serverItemIDs[index - 1] = .string(serverID)
        }
        return serverItemIDs
    }

    func serverShoppingItemID(at index: Int) -> String? {
        guard case .array(let serverItemIDs)? = values["serverItemIds"],
              serverItemIDs.indices.contains(index),
              case .string(let serverItemID) = serverItemIDs[index] else {
            return nil
        }
        return serverItemID
    }

    func shoppingRecipeIngredientsValue() -> [JSONValue] {
        arrayValue("shoppingRecipeIngredients")
    }

    func arrayValue(_ key: String) -> [JSONValue] {
        guard case .array(let array)? = values[key] else {
            return []
        }
        return array
    }
}

extension JSONValue {
    static func encoded<Value: Encodable>(_ value: Value) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(value))
    }

    func decoded<Value: Decodable>(_ type: Value.Type) throws -> Value {
        try JSONDecoder().decode(type, from: JSONEncoder().encode(self))
    }
}

private extension JSONValue {
    func objectValue(_ key: String) -> [String: JSONValue]? {
        guard case .object(let object) = self,
              case .object(let child)? = object[key] else {
            return nil
        }
        return child
    }

    func objectStringValue(_ key: String) -> String? {
        guard case .object(let object) = self else {
            return nil
        }
        return object.stringValue(key)
    }

    func objectArrayValue(_ key: String) -> [JSONValue] {
        guard case .object(let object) = self else {
            return []
        }
        return object.arrayValue(key)
    }

}

private extension Dictionary where Key == String, Value == JSONValue {
    func stringValue(_ key: String) -> String? {
        guard case .string(let value)? = self[key] else {
            return nil
        }
        return value
    }

    func arrayValue(_ key: String) -> [JSONValue] {
        guard case .array(let values)? = self[key] else {
            return []
        }
        return values
    }
}

private extension Recipe {
    func copy(
        title: String? = nil,
        description: String?? = nil,
        servings: String?? = nil,
        coverImageURL: URL?? = nil,
        coverProvenanceLabel: String?? = nil,
        coverSourceType: RecipeCoverSourceType?? = nil,
        coverVariant: RecipeCoverVariant?? = nil,
        updatedAt: String,
        steps: [RecipeStep]? = nil,
        cookbooks: [CookbookLink]? = nil,
        recentSpoons: [RecipeDetailRecentSpoon]? = nil
    ) -> Recipe {
        Recipe(
            id: id,
            title: title ?? self.title,
            description: description ?? self.description,
            servings: servings ?? self.servings,
            chef: chef,
            coverImageURL: coverImageURL ?? self.coverImageURL,
            coverProvenanceLabel: coverProvenanceLabel ?? self.coverProvenanceLabel,
            coverSourceType: coverSourceType ?? self.coverSourceType,
            coverVariant: coverVariant ?? self.coverVariant,
            href: href,
            canonicalURL: canonicalURL,
            attribution: attribution(retitled: title),
            createdAt: createdAt,
            updatedAt: updatedAt,
            steps: steps ?? self.steps,
            cookbooks: cookbooks ?? self.cookbooks,
            recentSpoons: recentSpoons ?? self.recentSpoons
        )
    }

    /// The attribution after a title change. The server's generated credit, "<title> by <chef> on Spoonjoy",
    /// follows the new title, as the server writes it after the edit; any other credit stays as it is.
    func attribution(retitled newTitle: String?) -> RecipeAttribution {
        guard let newTitle, attribution.creditText == "\(title) by \(chef.username) on Spoonjoy" else {
            return attribution
        }
        return RecipeAttribution(
            creditText: "\(newTitle) by \(chef.username) on Spoonjoy",
            canonicalURL: attribution.canonicalURL,
            sourceURLRaw: attribution.sourceURLRaw,
            sourceHost: attribution.sourceHost,
            sourceRecipe: attribution.sourceRecipe
        )
    }
}

private extension Cookbook {
    /// The same cookbook with these rows, counting at least them. Rows that didn't change leave the cover alone.
    func copy(updatedAt: String, recipeCount: Int, rows: [RecipeSummary]) -> Cookbook {
        let count = max(rows.count, recipeCount)
        return copy(updatedAt: updatedAt, recipeCount: count, recipes: rows == recipes && count > 0 ? nil : rows)
    }

    /// The server syncs a cookbook with its `recipeCount` and no recipes, so neither the count nor the cover can be
    /// taken from its recipes unless it holds them all. One left with no recipes has no cover.
    func copy(title: String? = nil, updatedAt: String, recipeCount: Int? = nil, recipes: [RecipeSummary]? = nil) -> Cookbook {
        let nextRecipes = recipes ?? self.recipes
        let nextTitle = title ?? self.title
        let holdsEveryRecipe = self.recipes.count >= self.recipeCount
        let nextCount = recipeCount ?? self.recipeCount
        let nextCover = holdsEveryRecipe || nextCount == 0 ? recipes.map { CookbookCover(imageURLs: $0.map(\.displayCoverImageURL)) } ?? cover : cover
        return Cookbook(
            id: id,
            title: nextTitle,
            chef: chef,
            recipeCount: nextCount,
            cover: nextCover,
            href: href,
            canonicalURL: canonicalURL,
            attribution: CookbookAttribution(
                creditText: "\(nextTitle) by \(chef.username) on Spoonjoy",
                canonicalURL: canonicalURL
            ),
            createdAt: createdAt,
            updatedAt: updatedAt,
            recipes: nextRecipes
        )
    }
}

private extension Array where Element == RecipeDetailRecentSpoon {
    func upsertingRecentSpoon(_ spoon: RecipeDetailRecentSpoon) -> [RecipeDetailRecentSpoon] {
        var remaining = filter { $0.id != spoon.id }
        remaining.insert(spoon, at: 0)
        return remaining.sorted {
            ($0.cookedAt ?? $0.createdAt) > ($1.cookedAt ?? $1.createdAt)
        }
    }

    func updatingRecentSpoon(
        id: String,
        update: (RecipeDetailRecentSpoon) -> RecipeDetailRecentSpoon
    ) -> [RecipeDetailRecentSpoon] {
        map { spoon in
            spoon.id == id ? update(spoon) : spoon
        }
    }

    func markingRecentSpoonDeleted(id: String, deletedAt: String) -> [RecipeDetailRecentSpoon] {
        updatingRecentSpoon(id: id) { spoon in
            RecipeDetailRecentSpoon(
                id: spoon.id,
                chefID: spoon.chefID,
                recipeID: spoon.recipeID,
                cookedAt: spoon.cookedAt,
                photoURL: spoon.photoURL,
                note: spoon.note,
                nextTime: spoon.nextTime,
                deletedAt: deletedAt,
                createdAt: spoon.createdAt,
                updatedAt: deletedAt,
                chef: spoon.chef
            )
        }
    }
}

private extension RecipeStep {
    func copy(
        stepNum: Int? = nil,
        stepTitle: String?? = nil,
        description: String? = nil,
        duration: Int?? = nil,
        ingredients: [RecipeIngredient]? = nil,
        usingSteps: [RecipeStepOutputUse]? = nil
    ) -> RecipeStep {
        RecipeStep(
            id: id,
            stepNum: stepNum ?? self.stepNum,
            stepTitle: stepTitle ?? self.stepTitle,
            description: description ?? self.description,
            duration: duration ?? self.duration,
            ingredients: ingredients ?? self.ingredients,
            usingSteps: usingSteps ?? self.usingSteps
        )
    }
}

private extension [RecipeStep] {
    func sortedByStepNumber() -> [RecipeStep] {
        sorted { left, right in
            if left.stepNum == right.stepNum {
                return left.id < right.id
            }
            return left.stepNum < right.stepNum
        }
    }

    func inserting(
        _ step: RecipeStep,
        outputStepNumsForInsertedStep outputStepNums: [Int],
        clientMutationID: String
    ) -> [RecipeStep] {
        var steps = sortedByStepNumber()
        let oldStepIDByStepNum = steps.stepIDByStepNum()
        let existingStepIDs = Set(steps.map(\.id))
        let boundedStepNum = Swift.min(Swift.max(step.stepNum, 1), steps.count + 1)
        steps.insert(step.copy(stepNum: boundedStepNum, usingSteps: []), at: boundedStepNum - 1)
        var renumbered = steps.renumberedRemappingOutputUses(
            oldStepIDByStepNum: oldStepIDByStepNum,
            remappedStepIDs: existingStepIDs,
            clientMutationID: clientMutationID
        )
        if let insertedIndex = renumbered.firstIndex(where: { $0.id == step.id }) {
            let inputStepNum = renumbered[insertedIndex].stepNum
            renumbered[insertedIndex] = renumbered[insertedIndex].copy(
                usingSteps: renumbered.outputUses(
                    inputStepNum: inputStepNum,
                    outputStepNums: outputStepNums,
                    clientMutationID: clientMutationID
                )
            )
        }
        return renumbered
    }

    func deleting(stepID: String, clientMutationID: String) -> [RecipeStep] {
        let steps = sortedByStepNumber()
        let oldStepIDByStepNum = steps.stepIDByStepNum()
        let remaining = steps.filter { $0.id != stepID }
        return remaining.renumberedRemappingOutputUses(
            oldStepIDByStepNum: oldStepIDByStepNum,
            remappedStepIDs: Set(remaining.map(\.id)),
            clientMutationID: clientMutationID
        )
    }

    func reordered(stepID: String, toStepNum: Int, clientMutationID: String) -> [RecipeStep] {
        var steps = sortedByStepNumber()
        let oldStepIDByStepNum = steps.stepIDByStepNum()
        guard let currentIndex = steps.firstIndex(where: { $0.id == stepID }) else {
            return steps
        }

        let moving = steps.remove(at: currentIndex)
        let boundedStepNum = Swift.min(Swift.max(toStepNum, 1), steps.count + 1)
        steps.insert(moving, at: boundedStepNum - 1)
        return steps.renumberedRemappingOutputUses(
            oldStepIDByStepNum: oldStepIDByStepNum,
            remappedStepIDs: Set(steps.map(\.id)),
            clientMutationID: clientMutationID
        )
    }

    private func renumberedRemappingOutputUses(
        oldStepIDByStepNum: [Int: String],
        remappedStepIDs: Set<String>,
        clientMutationID: String
    ) -> [RecipeStep] {
        let numbered = enumerated().map { index, step in
            step.copy(stepNum: index + 1)
        }
        var newStepNumByID: [String: Int] = [:]
        for step in numbered {
            newStepNumByID[step.id] = step.stepNum
        }
        return numbered.map { step in
            guard remappedStepIDs.contains(step.id) else {
                return step
            }

            let remappedOutputStepNums = step.usingSteps.compactMap { outputUse -> Int? in
                guard let outputStepID = oldStepIDByStepNum[outputUse.outputStepNum],
                      let newOutputStepNum = newStepNumByID[outputStepID],
                      newOutputStepNum < step.stepNum else {
                    return nil
                }
                return newOutputStepNum
            }
            return step.copy(usingSteps: numbered.outputUses(
                inputStepNum: step.stepNum,
                outputStepNums: remappedOutputStepNums,
                clientMutationID: clientMutationID
            ))
        }
    }

    private func outputUses(inputStepNum: Int, outputStepNums: [Int], clientMutationID: String) -> [RecipeStepOutputUse] {
        outputStepNums
            .filter { $0 < inputStepNum }
            .uniqued()
            .map { outputStepNum in
                let source = first { $0.stepNum == outputStepNum }
                return RecipeStepOutputUse(
                    id: "use_local_\(clientMutationID)_\(inputStepNum)_\(outputStepNum)",
                    inputStepNum: inputStepNum,
                    outputStepNum: outputStepNum,
                    outputOfStep: RecipeStepOutputReference(stepNum: outputStepNum, stepTitle: source?.stepTitle)
                )
            }
    }

    private func stepIDByStepNum() -> [Int: String] {
        var stepIDByStepNum: [Int: String] = [:]
        for step in self {
            stepIDByStepNum[step.stepNum] = step.id
        }
        return stepIDByStepNum
    }
}

private extension Array where Element == Int {
    func uniqued() -> [Int] {
        var seen = Set<Int>()
        return sorted().filter { seen.insert($0).inserted }
    }
}

public extension NativeQueuedMutation {
    static func recipeCreate(clientMutationID: String, title: String, description: String?, servings: String?, steps: [RecipeStepDraft], createdAt: String) throws -> NativeQueuedMutation {
        try validateCreateRecipeSteps(steps)
        return NativeQueuedMutation(clientMutationID: clientMutationID, createdAt: createdAt, queueableKind: .recipeCreate, values: [
            "title": .string(title),
            "description": stringOrNull(description),
            "servings": stringOrNull(servings),
            "steps": stepDrafts(steps)
        ])
    }

    static func recipeUpdate(recipeID: String, clientMutationID: String, title: String, description: String?, servings: String?, createdAt: String) -> NativeQueuedMutation {
        NativeQueuedMutation(clientMutationID: clientMutationID, createdAt: createdAt, queueableKind: .recipeUpdate, values: [
            "recipeId": .string(recipeID),
            "title": .string(title),
            "description": stringOrNull(description),
            "servings": stringOrNull(servings)
        ])
    }

    /// A recipe edit that sends only the changed fields, based on `edit.expectedUpdatedAt`: the recipe's
    /// version when the cook made the edit, not when it is sent. The values each field had then travel with it,
    /// so a turned-down edit can be compared with the recipe as it is now.
    static func recipeUpdate(recipeID: String, clientMutationID: String, edit: NativeRecipeEdit, createdAt: String) -> NativeQueuedMutation {
        NativeQueuedMutation(
            clientMutationID: clientMutationID,
            createdAt: createdAt,
            queueableKind: .recipeUpdate,
            values: recipeEditValues(edit, into: ["recipeId": .string(recipeID)])
        )
    }

    static func recipeDelete(recipeID: String, clientMutationID: String, createdAt: String) -> NativeQueuedMutation {
        NativeQueuedMutation(clientMutationID: clientMutationID, createdAt: createdAt, queueableKind: .recipeDelete, values: ["recipeId": .string(recipeID)])
    }

    static func recipeFork(recipeID: String, clientMutationID: String, titleOverride: String, createdAt: String) -> NativeQueuedMutation {
        NativeQueuedMutation(clientMutationID: clientMutationID, createdAt: createdAt, queueableKind: .recipeFork, values: [
            "recipeId": .string(recipeID),
            "title": .string(titleOverride),
            "titleOverride": .string(titleOverride)
        ])
    }

    static func recipeStepCreate(recipeID: String, clientMutationID: String, stepNum: Int, stepTitle: String?, description: String, duration: Int?, ingredients: [RecipeIngredientDraft], outputStepNums: [Int], createdAt: String) throws -> NativeQueuedMutation {
        try validateIngredients(ingredients, fieldPrefix: "ingredients")
        return NativeQueuedMutation(clientMutationID: clientMutationID, createdAt: createdAt, queueableKind: .recipeStepCreate, values: [
            "recipeId": .string(recipeID),
            "stepNum": .number(Double(stepNum)),
            "stepTitle": stringOrNull(stepTitle),
            "description": .string(description),
            "duration": intOrNull(duration),
            "ingredients": ingredientDrafts(ingredients),
            "outputStepNums": .array(outputStepNums.map { .number(Double($0)) })
        ])
    }

    static func recipeStepUpdate(recipeID: String, stepID: String, clientMutationID: String, stepTitle: String?, description: String, duration: Int?, outputStepNums: [Int], createdAt: String) -> NativeQueuedMutation {
        NativeQueuedMutation(clientMutationID: clientMutationID, createdAt: createdAt, queueableKind: .recipeStepUpdate, values: [
            "recipeId": .string(recipeID),
            "stepId": .string(stepID),
            "stepTitle": stringOrNull(stepTitle),
            "description": .string(description),
            "duration": intOrNull(duration),
            "outputStepNums": .array(outputStepNums.map { .number(Double($0)) })
        ])
    }

    static func recipeStepDelete(recipeID: String, stepID: String, clientMutationID: String, createdAt: String) -> NativeQueuedMutation {
        NativeQueuedMutation(clientMutationID: clientMutationID, createdAt: createdAt, queueableKind: .recipeStepDelete, values: ["recipeId": .string(recipeID), "stepId": .string(stepID)])
    }

    static func recipeStepReorder(recipeID: String, stepID: String, toStepNum: Int, clientMutationID: String, createdAt: String) -> NativeQueuedMutation {
        NativeQueuedMutation(clientMutationID: clientMutationID, createdAt: createdAt, queueableKind: .recipeStepReorder, values: ["recipeId": .string(recipeID), "stepId": .string(stepID), "toStepNum": .number(Double(toStepNum))])
    }

    static func recipeIngredientAdd(recipeID: String, stepID: String, clientMutationID: String, quantity: Double, unit: String?, name: String, createdAt: String) throws -> NativeQueuedMutation {
        guard let unit else {
            throw NativeQueuedMutationRequestError.missingField("ingredient.unit")
        }
        return NativeQueuedMutation(clientMutationID: clientMutationID, createdAt: createdAt, queueableKind: .recipeIngredientAdd, values: ["recipeId": .string(recipeID), "stepId": .string(stepID), "quantity": .number(quantity), "unit": .string(unit), "name": .string(name)])
    }

    static func recipeIngredientDelete(recipeID: String, stepID: String, ingredientID: String, clientMutationID: String, createdAt: String) -> NativeQueuedMutation {
        NativeQueuedMutation(clientMutationID: clientMutationID, createdAt: createdAt, queueableKind: .recipeIngredientDelete, values: ["recipeId": .string(recipeID), "stepId": .string(stepID), "ingredientId": .string(ingredientID)])
    }

    static func recipeOutputUsesReplace(recipeID: String, inputStepID: String, outputStepNums: [Int], clientMutationID: String, createdAt: String) -> NativeQueuedMutation {
        NativeQueuedMutation(clientMutationID: clientMutationID, createdAt: createdAt, queueableKind: .recipeOutputUsesReplace, values: ["recipeId": .string(recipeID), "inputStepId": .string(inputStepID), "outputStepNums": .array(outputStepNums.map { .number(Double($0)) })])
    }

    static func cookbookCreate(clientMutationID: String, title: String, createdAt: String) -> NativeQueuedMutation {
        NativeQueuedMutation(clientMutationID: clientMutationID, createdAt: createdAt, queueableKind: .cookbookCreate, values: ["title": .string(title)])
    }

    static func cookbookUpdate(cookbookID: String, title: String, clientMutationID: String, createdAt: String) -> NativeQueuedMutation {
        NativeQueuedMutation(clientMutationID: clientMutationID, createdAt: createdAt, queueableKind: .cookbookUpdate, values: ["cookbookId": .string(cookbookID), "title": .string(title)])
    }

    static func cookbookDelete(cookbookID: String, clientMutationID: String, createdAt: String) -> NativeQueuedMutation {
        NativeQueuedMutation(clientMutationID: clientMutationID, createdAt: createdAt, queueableKind: .cookbookDelete, values: ["cookbookId": .string(cookbookID)])
    }

    /// `recipe` lets Saved show a recipe this device has no copy of, before the change is sent.
    static func cookbookAddRecipe(cookbookID: String, recipeID: String, recipe: RecipeSummary? = nil, clientMutationID: String, createdAt: String) -> NativeQueuedMutation {
        var values: [String: JSONValue] = ["cookbookId": .string(cookbookID), "recipeId": .string(recipeID)]
        values[recipeSummaryKey] = recipe.flatMap { try? JSONValue.encoded($0) }
        return NativeQueuedMutation(clientMutationID: clientMutationID, createdAt: createdAt, queueableKind: .cookbookAddRecipe, values: values)
    }

    /// `recipe` lets Saved show a recipe this device has no copy of, before the change is sent.
    static func savedRecipeKeep(recipe: RecipeSummary, clientMutationID: String, createdAt: String) -> NativeQueuedMutation {
        var values: [String: JSONValue] = ["recipeId": .string(recipe.id)]
        values[recipeSummaryKey] = try? JSONValue.encoded(recipe)
        return NativeQueuedMutation(clientMutationID: clientMutationID, createdAt: createdAt, queueableKind: .savedRecipeKeep, values: values)
    }

    static func savedRecipeRemove(recipeID: String, clientMutationID: String, createdAt: String) -> NativeQueuedMutation {
        NativeQueuedMutation(clientMutationID: clientMutationID, createdAt: createdAt, queueableKind: .savedRecipeRemove, values: ["recipeId": .string(recipeID)])
    }

    static func cookbookRemoveRecipe(cookbookID: String, recipeID: String, clientMutationID: String, createdAt: String) -> NativeQueuedMutation {
        NativeQueuedMutation(clientMutationID: clientMutationID, createdAt: createdAt, queueableKind: .cookbookRemoveRecipe, values: ["cookbookId": .string(cookbookID), "recipeId": .string(recipeID)])
    }

    static func shoppingAddItem(name: String, quantity: Double?, unit: String?, categoryKey: String?, iconKey: String?, clientMutationID: String, createdAt: String) -> NativeQueuedMutation {
        NativeQueuedMutation(clientMutationID: clientMutationID, createdAt: createdAt, queueableKind: .shoppingAddItem, values: ["name": .string(name), "quantity": doubleOrNull(quantity), "unit": stringOrNull(unit), "categoryKey": stringOrNull(categoryKey), "iconKey": stringOrNull(iconKey)])
    }

    static func shoppingCheckItem(itemID: String, checked: Bool, clientMutationID: String, createdAt: String) -> NativeQueuedMutation {
        NativeQueuedMutation(clientMutationID: clientMutationID, createdAt: createdAt, queueableKind: .shoppingCheckItem, values: ["itemId": .string(itemID), "checked": .bool(checked)])
    }

    static func shoppingDeleteItem(itemID: String, clientMutationID: String, createdAt: String) -> NativeQueuedMutation {
        NativeQueuedMutation(clientMutationID: clientMutationID, createdAt: createdAt, queueableKind: .shoppingDeleteItem, values: ["itemId": .string(itemID)])
    }

    static func shoppingAddFromRecipe(
        recipeID: String,
        scaleFactor: Double,
        recipeIngredients: [RecipeIngredient] = [],
        clientMutationID: String,
        createdAt: String
    ) -> NativeQueuedMutation {
        var values: [String: JSONValue] = [
            "recipeId": .string(recipeID),
            "scaleFactor": .number(scaleFactor)
        ]
        if !recipeIngredients.isEmpty {
            values["shoppingRecipeIngredients"] = .array(recipeIngredients.map { ingredient in
                .object([
                    "name": .string(ingredient.name),
                    "quantity": .number(ingredient.quantity * scaleFactor),
                    "unit": stringOrNull(ingredient.unit)
                ])
            })
        }
        return NativeQueuedMutation(clientMutationID: clientMutationID, createdAt: createdAt, queueableKind: .shoppingAddFromRecipe, values: values)
    }

    static func shoppingClearCompleted(clientMutationID: String, createdAt: String) -> NativeQueuedMutation {
        NativeQueuedMutation(clientMutationID: clientMutationID, createdAt: createdAt, queueableKind: .shoppingClearCompleted)
    }

    static func shoppingClearAll(clientMutationID: String, createdAt: String) -> NativeQueuedMutation {
        NativeQueuedMutation(clientMutationID: clientMutationID, createdAt: createdAt, queueableKind: .shoppingClearAll)
    }

    static func intentMutation(from mutation: QueuedMutation) throws -> NativeQueuedMutation {
        switch mutation.kind {
        case .shoppingAdd(let name, let quantity, let unit, let categoryKey, let iconKey):
            NativeQueuedMutation.shoppingAddItem(
                name: name,
                quantity: quantity,
                unit: unit,
                categoryKey: categoryKey,
                iconKey: iconKey,
                clientMutationID: mutation.clientMutationID,
                createdAt: mutation.createdAt
            )
        case .shoppingCheck(let itemID, let checked):
            NativeQueuedMutation.shoppingCheckItem(
                itemID: itemID,
                checked: checked,
                clientMutationID: mutation.clientMutationID,
                createdAt: mutation.createdAt
            )
        case .shoppingDelete(let itemID):
            NativeQueuedMutation.shoppingDeleteItem(
                itemID: itemID,
                clientMutationID: mutation.clientMutationID,
                createdAt: mutation.createdAt
            )
        }
    }

    static func spoonCreate(recipeID: String, clientMutationID: String, note: String?, nextTime: String?, cookedAt: String?, photoURL: String?, useAsRecipeCover: Bool, createdAt: String) -> NativeQueuedMutation {
        NativeQueuedMutation(clientMutationID: clientMutationID, createdAt: createdAt, queueableKind: .spoonCreate, values: ["recipeId": .string(recipeID), "note": stringOrNull(note), "nextTime": stringOrNull(nextTime), "cookedAt": stringOrNull(cookedAt), "photoUrl": stringOrNull(photoURL), "useAsRecipeCover": .bool(useAsRecipeCover)])
    }

    static func spoonCreatePhoto(recipeID: String, photo: NativeStagedMediaUpload, clientMutationID: String, note: String?, nextTime: String?, cookedAt: String?, useAsRecipeCover: Bool, createdAt: String) -> NativeQueuedMutation {
        NativeQueuedMutation(clientMutationID: clientMutationID, createdAt: createdAt, queueableKind: .spoonCreatePhoto, values: ["recipeId": .string(recipeID), "note": stringOrNull(note), "nextTime": stringOrNull(nextTime), "cookedAt": stringOrNull(cookedAt), "useAsRecipeCover": .bool(useAsRecipeCover)], media: ["photo": photo])
    }

    static func spoonUpdate(recipeID: String, spoonID: String, clientMutationID: String, note: String?, nextTime: String?, cookedAt: String?, photoURL: String?, createdAt: String) -> NativeQueuedMutation {
        NativeQueuedMutation(clientMutationID: clientMutationID, createdAt: createdAt, queueableKind: .spoonUpdate, values: ["recipeId": .string(recipeID), "spoonId": .string(spoonID), "note": stringOrNull(note), "nextTime": stringOrNull(nextTime), "cookedAt": stringOrNull(cookedAt), "photoUrl": stringOrNull(photoURL)])
    }

    static func spoonDelete(recipeID: String, spoonID: String, clientMutationID: String, createdAt: String) -> NativeQueuedMutation {
        NativeQueuedMutation(clientMutationID: clientMutationID, createdAt: createdAt, queueableKind: .spoonDelete, values: ["recipeId": .string(recipeID), "spoonId": .string(spoonID)])
    }

    static func coverUpload(recipeID: String, image: NativeStagedMediaUpload, clientMutationID: String, activate: Bool, generateEditorial: Bool, createdAt: String) -> NativeQueuedMutation {
        coverUpload(
            recipeID: recipeID,
            photo: image,
            clientMutationID: clientMutationID,
            activateWhenReady: activate,
            generateEditorial: generateEditorial,
            postAsSpoon: false,
            note: nil,
            nextTime: nil,
            cookedAt: nil,
            createdAt: createdAt
        )
    }

    static func coverUpload(
        recipeID: String,
        photo: NativeStagedMediaUpload,
        clientMutationID: String,
        activate: Bool,
        generateEditorial: Bool,
        postAsSpoon: Bool,
        note: String?,
        nextTime: String?,
        cookedAt: String?,
        createdAt: String
    ) -> NativeQueuedMutation {
        coverUpload(
            recipeID: recipeID,
            photo: photo,
            clientMutationID: clientMutationID,
            activateWhenReady: activate,
            generateEditorial: generateEditorial,
            postAsSpoon: postAsSpoon,
            note: note,
            nextTime: nextTime,
            cookedAt: cookedAt,
            createdAt: createdAt
        )
    }

    static func coverUpload(
        recipeID: String,
        photo: NativeStagedMediaUpload,
        clientMutationID: String,
        activateWhenReady: Bool,
        generateEditorial: Bool,
        postAsSpoon: Bool,
        note: String?,
        nextTime: String?,
        cookedAt: String?,
        createdAt: String
    ) -> NativeQueuedMutation {
        NativeQueuedMutation(
            clientMutationID: clientMutationID,
            createdAt: createdAt,
            queueableKind: .coverUpload,
            values: [
                "recipeId": .string(recipeID),
                "activateWhenReady": .bool(activateWhenReady),
                "generateEditorial": .bool(generateEditorial),
                "postAsSpoon": .bool(postAsSpoon),
                "note": stringOrNull(note),
                "nextTime": stringOrNull(nextTime),
                "cookedAt": stringOrNull(cookedAt)
            ],
            media: ["photo": photo]
        )
    }

    static func coverSetActive(recipeID: String, coverID: String, clientMutationID: String, variant: RecipeCoverVariant, createdAt: String) -> NativeQueuedMutation {
        NativeQueuedMutation(clientMutationID: clientMutationID, createdAt: createdAt, queueableKind: .coverSetActive, values: ["recipeId": .string(recipeID), "coverId": .string(coverID), "variant": .string(variant.rawValue)])
    }

    static func coverSetNoCover(recipeID: String, clientMutationID: String, confirmNoCover: Bool, createdAt: String) -> NativeQueuedMutation {
        NativeQueuedMutation(clientMutationID: clientMutationID, createdAt: createdAt, queueableKind: .coverSetNoCover, values: ["recipeId": .string(recipeID), "confirmNoCover": .bool(confirmNoCover)])
    }

    static func coverArchive(recipeID: String, coverID: String, clientMutationID: String, replacementCoverID: String?, replacementVariant: RecipeCoverVariant?, confirmNoCover: Bool, deleteSafeObjects: Bool, createdAt: String) -> NativeQueuedMutation {
        let replacementVariantValue: JSONValue
        if let replacementVariant {
            replacementVariantValue = .string(replacementVariant.rawValue)
        } else {
            replacementVariantValue = .null
        }

        return NativeQueuedMutation(clientMutationID: clientMutationID, createdAt: createdAt, queueableKind: .coverArchive, values: [
            "recipeId": .string(recipeID),
            "coverId": .string(coverID),
            "replacementCoverId": stringOrNull(replacementCoverID),
            "replacementVariant": replacementVariantValue,
            "confirmNoCover": .bool(confirmNoCover),
            "deleteSafeObjects": .bool(deleteSafeObjects)
        ])
    }

    static func coverRegenerate(
        recipeID: String,
        coverID: String,
        promptAddition: String? = nil,
        activateWhenReady: Bool,
        clientMutationID: String,
        createdAt: String
    ) -> NativeQueuedMutation {
        var values: [String: JSONValue] = [
            "recipeId": .string(recipeID),
            "coverId": .string(coverID),
            "activateWhenReady": .bool(activateWhenReady)
        ]
        if let promptAddition {
            values["promptAddition"] = .string(promptAddition)
        }
        return NativeQueuedMutation(clientMutationID: clientMutationID, createdAt: createdAt, queueableKind: .coverRegenerate, values: values)
    }

    static func coverFromSpoon(recipeID: String, spoonID: String, clientMutationID: String, activate: Bool, generateEditorial: Bool, createdAt: String) -> NativeQueuedMutation {
        NativeQueuedMutation(clientMutationID: clientMutationID, createdAt: createdAt, queueableKind: .coverFromSpoon, values: ["recipeId": .string(recipeID), "spoonId": .string(spoonID), "activate": .bool(activate), "generateEditorial": .bool(generateEditorial)])
    }

    static func profileDisplayUpdate(email: String, username: String, clientMutationID: String, createdAt: String) -> NativeQueuedMutation {
        NativeQueuedMutation(clientMutationID: clientMutationID, createdAt: createdAt, queueableKind: .profileDisplayUpdate, values: ["email": .string(email), "username": .string(username)])
    }

    static func profilePhotoUpload(photo: NativeStagedMediaUpload, clientMutationID: String, createdAt: String) -> NativeQueuedMutation {
        NativeQueuedMutation(clientMutationID: clientMutationID, createdAt: createdAt, queueableKind: .profilePhotoUpload, media: ["photo": photo])
    }

    static func profilePhotoRemove(clientMutationID: String, createdAt: String) -> NativeQueuedMutation {
        NativeQueuedMutation(clientMutationID: clientMutationID, createdAt: createdAt, queueableKind: .profilePhotoRemove)
    }

    static func notificationPreferenceUpdate(
        notifySpoonOnMyRecipe: Bool,
        notifyForkOfMyRecipe: Bool,
        notifyCookbookSaveOfMine: Bool,
        notifyFellowChefOriginCook: Bool,
        clientMutationID: String,
        createdAt: String
    ) -> NativeQueuedMutation {
        NativeQueuedMutation(clientMutationID: clientMutationID, createdAt: createdAt, queueableKind: .notificationPreferenceUpdate, values: [
            "notifySpoonOnMyRecipe": .bool(notifySpoonOnMyRecipe),
            "notifyForkOfMyRecipe": .bool(notifyForkOfMyRecipe),
            "notifyCookbookSaveOfMine": .bool(notifyCookbookSaveOfMine),
            "notifyFellowChefOriginCook": .bool(notifyFellowChefOriginCook)
        ])
    }

    static func apnsDeviceRegister(deviceID: String, platform: NativeAPNSPlatform, environment: APNSEnvironment, token: String, deviceName: String?, appVersion: String?, clientMutationID: String, createdAt: String) -> NativeQueuedMutation {
        NativeQueuedMutation(clientMutationID: clientMutationID, createdAt: createdAt, queueableKind: .apnsDeviceRegister, values: [
            "deviceId": .string(deviceID),
            "platform": .string(platform.rawValue),
            "environment": .string(environment.rawValue),
            "token": .string(token),
            "deviceName": stringOrNull(deviceName),
            "appVersion": stringOrNull(appVersion)
        ])
    }

    static func apnsDeviceRevoke(deviceID: String, clientMutationID: String, createdAt: String) -> NativeQueuedMutation {
        NativeQueuedMutation(clientMutationID: clientMutationID, createdAt: createdAt, queueableKind: .apnsDeviceRevoke, values: ["deviceId": .string(deviceID)])
    }

    static func captureDraftCreate(draftID: String, source: NativeMutationSource, clientMutationID: String, createdAt: String) -> NativeQueuedMutation {
        NativeQueuedMutation(clientMutationID: clientMutationID, createdAt: createdAt, queueableKind: .captureDraftCreate, values: ["draftId": .string(draftID), "source": source.jsonValue()])
    }

    static func captureDraftEdit(draftID: String, source: NativeMutationSource, clientMutationID: String, createdAt: String) -> NativeQueuedMutation {
        NativeQueuedMutation(clientMutationID: clientMutationID, createdAt: createdAt, queueableKind: .captureDraftEdit, values: ["draftId": .string(draftID), "source": source.jsonValue()])
    }

    static func captureDraftDiscard(draftID: String, clientMutationID: String, createdAt: String) -> NativeQueuedMutation {
        NativeQueuedMutation(clientMutationID: clientMutationID, createdAt: createdAt, queueableKind: .captureDraftDiscard, values: ["draftId": .string(draftID)])
    }

    static func recipeImportSubmit(source: NativeMutationSource, clientMutationID: String, createdAt: String) -> NativeQueuedMutation {
        NativeQueuedMutation(clientMutationID: clientMutationID, createdAt: createdAt, queueableKind: .recipeImportSubmit, values: ["source": source.jsonValue()])
    }

    private static func stringOrNull(_ value: String?) -> JSONValue {
        value.map(JSONValue.string) ?? .null
    }

    private static func intOrNull(_ value: Int?) -> JSONValue {
        value.map { .number(Double($0)) } ?? .null
    }

    private static func doubleOrNull(_ value: Double?) -> JSONValue {
        if let value {
            return .number(value)
        }

        return .null
    }

    /// Queued recipe-create steps replay as the `POST /api/v1/recipes` body, which rejects outputStepNums.
    private static func stepDrafts(_ steps: [RecipeStepDraft]) -> JSONValue {
        .array(steps.map { step in
            .object([
                "stepTitle": stringOrNull(step.stepTitle),
                "description": .string(step.description),
                "duration": intOrNull(step.duration),
                "ingredients": ingredientDrafts(step.ingredients)
            ])
        })
    }

    private static func ingredientDrafts(_ ingredients: [RecipeIngredientDraft]) -> JSONValue {
        .array(ingredients.map { ingredient in
            var object: [String: JSONValue] = [
                "quantity": .number(ingredient.quantity),
                "name": .string(ingredient.name)
            ]
            if let unit = ingredient.unit {
                object["unit"] = .string(unit)
            }
            return .object(object)
        })
    }

    private static func validateCreateRecipeSteps(_ steps: [RecipeStepDraft]) throws {
        for (stepIndex, step) in steps.enumerated() {
            for (ingredientIndex, ingredient) in step.ingredients.enumerated() {
                if ingredient.unit == nil {
                    throw NativeQueuedMutationRequestError.missingField("steps.\(stepIndex).ingredients.\(ingredientIndex).unit")
                }
            }
        }
    }

    private static func validateIngredients(_ ingredients: [RecipeIngredientDraft], fieldPrefix: String) throws {
        for (ingredientIndex, ingredient) in ingredients.enumerated() {
            if ingredient.unit == nil {
                throw NativeQueuedMutationRequestError.missingField("\(fieldPrefix).\(ingredientIndex).unit")
            }
        }
    }
}

extension NativeQueuedMutation {
    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case id
        case clientMutationID = "clientMutationId"
        case createdAt
        case retryCount
        case nextRetryAt
        case lastError
        case refusal
        case mayBeOnServer
        case conflict
        case kind
    }

    private static let encodedSchemaVersion = 1

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let schemaVersion = try container.decode(Int.self, forKey: .schemaVersion)
        guard schemaVersion == Self.encodedSchemaVersion else {
            throw DecodingError.dataCorruptedError(
                forKey: .schemaVersion,
                in: container,
                debugDescription: "Unsupported native queued mutation schema version \(schemaVersion)."
            )
        }

        let kindContainer = try container.nestedContainer(keyedBy: DynamicCodingKey.self, forKey: .kind)
        let typeKey = DynamicCodingKey("type")
        let type = try kindContainer.decode(String.self, forKey: typeKey)
        guard let queueableKind = NativeQueuedMutationKind(rawValue: type) else {
            throw DecodingError.dataCorruptedError(
                forKey: typeKey,
                in: kindContainer,
                debugDescription: "Unknown native queued mutation type \(type)."
            )
        }

        var values: [String: JSONValue] = [:]
        var media: [String: NativeStagedMediaUpload] = [:]
        for key in kindContainer.allKeys {
            guard key.stringValue != "type" else { continue }
            if queueableKind.mediaFieldNames.contains(key.stringValue) {
                let upload = try kindContainer.decode(NativeStagedMediaUpload.self, forKey: key)
                if queueableKind == .coverUpload, key.stringValue == "image" {
                    media["photo"] = media["photo"] ?? upload
                } else {
                    media[key.stringValue] = upload
                }
            } else {
                values[key.stringValue] = try kindContainer.decode(JSONValue.self, forKey: key)
            }
        }

        self.init(
            id: try container.decode(String.self, forKey: .id),
            clientMutationID: try container.decode(String.self, forKey: .clientMutationID),
            createdAt: try container.decode(String.self, forKey: .createdAt),
            payloadSchemaVersion: schemaVersion,
            retryCount: try container.decodeIfPresent(Int.self, forKey: .retryCount) ?? 0,
            nextRetryAt: try container.decodeIfPresent(String.self, forKey: .nextRetryAt),
            lastError: try container.decodeIfPresent(String.self, forKey: .lastError),
            refusal: try container.decodeIfPresent(String.self, forKey: .refusal),
            mayBeOnServer: try container.decodeIfPresent(Bool.self, forKey: .mayBeOnServer) ?? false,
            // One a newer build saved may not decode here. The change still loads; the next sync asks the server again.
            conflict: try? container.decodeIfPresent(NativeSyncConflict.self, forKey: .conflict),
            queueableKind: queueableKind,
            values: values,
            media: media
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(Self.encodedSchemaVersion, forKey: .schemaVersion)
        try container.encode(id, forKey: .id)
        try container.encode(clientMutationID, forKey: .clientMutationID)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(retryCount, forKey: .retryCount)
        try container.encodeIfPresent(nextRetryAt, forKey: .nextRetryAt)
        try container.encodeIfPresent(lastError, forKey: .lastError)
        try container.encodeIfPresent(refusal, forKey: .refusal)
        try container.encodeIfPresent(mayBeOnServer ? true : nil, forKey: .mayBeOnServer)
        try container.encodeIfPresent(conflict, forKey: .conflict)

        var kindContainer = container.nestedContainer(keyedBy: DynamicCodingKey.self, forKey: .kind)
        try kindContainer.encode(queueableKind.rawValue, forKey: DynamicCodingKey("type"))
        for key in values.keys.sorted() {
            try kindContainer.encode(values[key], forKey: DynamicCodingKey(key))
        }
        for key in media.keys.sorted() {
            try kindContainer.encode(media[key], forKey: DynamicCodingKey(key))
        }
    }

    /// Shown on the held-change banner when a queued edit's photo is no longer on this device.
    public static let missingStagedPhotoMessage = "The photo for this change is no longer on this device. Discard the change, then add the photo again."

    /// Staged photos this edit names whose bytes are not loaded: after resolving, the ones missing from disk.
    var missingStagedMediaStageIDs: [String] {
        media.values.filter { $0.data.isEmpty }.map(\.localStageID).sorted()
    }

    /// Loads each staged photo from disk. A photo that is gone stays unloaded, so only this edit is affected: the drain
    /// turns it into a conflict instead of sending it, and every other edit still loads, queues and syncs.
    func resolvingStagedMedia(using resolver: any NativeStagedMediaResolving) throws -> NativeQueuedMutation {
        var resolvedMedia: [String: NativeStagedMediaUpload] = [:]
        for (key, upload) in media {
            resolvedMedia[key] = upload.data.isEmpty ? (try? resolver.data(for: upload)).map(upload.replacingData) ?? upload : upload
        }

        return NativeQueuedMutation(
            id: id,
            clientMutationID: clientMutationID,
            createdAt: createdAt,
            payloadSchemaVersion: payloadSchemaVersion,
            retryCount: retryCount,
            nextRetryAt: nextRetryAt,
            lastError: lastError,
            refusal: refusal,
            mayBeOnServer: mayBeOnServer,
            conflict: conflict,
            queueableKind: queueableKind,
            values: values,
            media: resolvedMedia
        )
    }

    func saveStagedMedia(to directory: NativeStagedMediaDirectory?) throws {
        guard let directory else {
            return
        }
        for upload in media.values where !upload.data.isEmpty {
            try directory.save(upload)
        }
    }
}

private extension NativeQueuedMutationKind {
    var mediaFieldNames: Set<String> {
        switch self {
        case .spoonCreatePhoto, .profilePhotoUpload:
            ["photo"]
        case .coverUpload:
            ["photo", "image"]
        default:
            []
        }
    }
}

struct DynamicCodingKey: CodingKey, Hashable {
    let stringValue: String
    let intValue: Int?

    init(_ stringValue: String) {
        self.stringValue = stringValue
        self.intValue = nil
    }

    init?(stringValue: String) {
        self.init(stringValue)
    }

    init?(intValue: Int) {
        self.stringValue = String(intValue)
        self.intValue = intValue
    }
}

public enum NativeMutationQueueError: Error, Equatable, Sendable {
    case emptyClientMutationID
    case duplicateClientMutationID(String)
}

public struct NativeMutationQueue: Codable, Equatable, Sendable {
    public let mutations: [NativeQueuedMutation]

    public init() {
        mutations = []
    }

    /// For edits taken from queues that were already validated, with duplicates removed.
    init(validatedMutations mutations: [NativeQueuedMutation]) {
        self.mutations = mutations
    }

    public init(mutations: [NativeQueuedMutation]) throws {
        self.mutations = try Self.validatedMutations(mutations)
    }

    /// What holds each change that is held: the server turned it down, or this build can't read it.
    var heldConflicts: [NativeSyncConflict] {
        mutations.enumerated().compactMap { index, mutation in
            guard let refused = mutation.refusedConflict else {
                return mutation.conflict ?? mutation.unreadableConflict
            }
            return mutation.isRefusalSettled(by: Array(mutations.dropFirst(index + 1))) ? nil : refused
        }
    }

    public func appending(_ mutation: NativeQueuedMutation) throws -> NativeMutationQueue {
        try NativeMutationQueue(mutations: mutations + [mutation])
    }

    public func appending(contentsOf nextMutations: [NativeQueuedMutation]) throws -> NativeMutationQueue {
        try NativeMutationQueue(mutations: mutations + nextMutations)
    }

    public func removing(clientMutationIDs drainedIDs: Set<String>) throws -> NativeMutationQueue {
        try NativeMutationQueue(mutations: mutations.filter { !drainedIDs.contains($0.clientMutationID) })
    }

    /// This queue with `mutation` in place of its earlier self, or unchanged when it isn't queued any more.
    func replacing(_ mutation: NativeQueuedMutation) -> NativeMutationQueue {
        NativeMutationQueue(validatedMutations: mutations.map { $0.clientMutationID == mutation.clientMutationID ? mutation : $0 })
    }

    public func resolvingStagedMedia(using resolver: any NativeStagedMediaResolving) throws -> NativeMutationQueue {
        try NativeMutationQueue(mutations: mutations.map { try $0.resolvingStagedMedia(using: resolver) })
    }

    private static func validatedMutations(_ mutations: [NativeQueuedMutation]) throws -> [NativeQueuedMutation] {
        var seenClientMutationIDs = Set<String>()
        for mutation in mutations {
            let clientMutationID = mutation.clientMutationID.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clientMutationID.isEmpty else {
                throw NativeMutationQueueError.emptyClientMutationID
            }
            guard seenClientMutationIDs.insert(clientMutationID).inserted else {
                throw NativeMutationQueueError.duplicateClientMutationID(clientMutationID)
            }
        }
        return mutations
    }
}

public enum NativeOfflineAction: Equatable, Sendable {
    case queuedMutation(NativeQueuedMutation)
    case oauthSignIn
    case oauthCallback
    case apiTokenCreate
    case apiTokenRevoke
    case providerConnectionDisconnect
    case logout
    case sessionRevoke
    case passkeyOrPasswordChange
    case providerLink
    case apnsPermissionPrompt
    case apnsDeviceTokenAcquisition
    case providerSecretBlockedCoverRegeneration
    case providerSecretBlockedImport
    case destructiveProductionApproval
    case accountExport
    case accountDeletion
}

public struct NativeOfflineMutationDecision: Equatable, Sendable {
    public let queueableKind: NativeQueuedMutationKind?
    public let onlineOnlyReason: String?
}

public enum NativeOfflineMutationPolicy {
    public static func decision(for action: NativeOfflineAction) throws -> NativeOfflineMutationDecision {
        switch action {
        case .queuedMutation(let mutation):
            NativeOfflineMutationDecision(queueableKind: mutation.queueableKind, onlineOnlyReason: nil)
        case .oauthSignIn:
            NativeOfflineMutationDecision(queueableKind: nil, onlineOnlyReason: "OAuth sign-in is online-only and was not queued.")
        case .oauthCallback:
            NativeOfflineMutationDecision(queueableKind: nil, onlineOnlyReason: "OAuth callback exchange is online-only and was not queued.")
        case .apiTokenCreate:
            NativeOfflineMutationDecision(queueableKind: nil, onlineOnlyReason: "Access key creation is online-only and was not queued.")
        case .apiTokenRevoke:
            NativeOfflineMutationDecision(queueableKind: nil, onlineOnlyReason: "Access key revocation is online-only and was not queued.")
        case .providerConnectionDisconnect:
            NativeOfflineMutationDecision(queueableKind: nil, onlineOnlyReason: "Provider disconnect is online-only and was not queued.")
        case .logout:
            NativeOfflineMutationDecision(queueableKind: nil, onlineOnlyReason: "Logout is online-only and was not queued.")
        case .sessionRevoke:
            NativeOfflineMutationDecision(queueableKind: nil, onlineOnlyReason: "Session revocation is online-only and was not queued.")
        case .passkeyOrPasswordChange:
            NativeOfflineMutationDecision(queueableKind: nil, onlineOnlyReason: "Credential changes are online-only and were not queued.")
        case .providerLink:
            NativeOfflineMutationDecision(queueableKind: nil, onlineOnlyReason: "Provider linking is online-only and was not queued.")
        case .apnsPermissionPrompt:
            NativeOfflineMutationDecision(queueableKind: nil, onlineOnlyReason: "Notification permission prompts are online-only and were not queued.")
        case .apnsDeviceTokenAcquisition:
            NativeOfflineMutationDecision(queueableKind: nil, onlineOnlyReason: "Device token acquisition is online-only and was not queued.")
        case .providerSecretBlockedCoverRegeneration:
            NativeOfflineMutationDecision(queueableKind: nil, onlineOnlyReason: "Provider-secret-blocked cover regeneration is online-only and was not queued.")
        case .providerSecretBlockedImport:
            NativeOfflineMutationDecision(queueableKind: nil, onlineOnlyReason: "Provider-secret-blocked import is online-only and was not queued.")
        case .destructiveProductionApproval:
            NativeOfflineMutationDecision(queueableKind: nil, onlineOnlyReason: "Destructive production approvals are online-only and were not queued.")
        case .accountExport:
            NativeOfflineMutationDecision(queueableKind: nil, onlineOnlyReason: "Downloading your data is online-only and was not queued.")
        case .accountDeletion:
            NativeOfflineMutationDecision(queueableKind: nil, onlineOnlyReason: "Deleting your account is online-only and was not queued.")
        }
    }
}

public struct NativeSyncRetrySchedule: Equatable, Sendable {
    public init() {}

    public func baseDelaySeconds(forRetryCount retryCount: Int) -> Int {
        switch retryCount {
        case ...0:
            5
        case 1:
            30
        case 2:
            300
        default:
            1_800
        }
    }

    public func jitteredDelaySeconds(forRetryCount retryCount: Int, randomUnit: Double) -> Int {
        let unit = min(max(randomUnit, 0.0), 1.0)
        let multiplier = 0.8 + (unit * 0.4)
        return Int((Double(baseDelaySeconds(forRetryCount: retryCount)) * multiplier).rounded())
    }
}

public enum NativeVisibleStaleSurface: Equatable, Sendable {
    case recipeDetail(id: String)
    case cookbookDetail(id: String)
    case profile(id: String)
    case shoppingList
}

public enum NativeSyncTriggerEvent: Equatable, Sendable {
    case launch
    case foreground
    case accountChanged(accountID: String)
    case environmentChanged(NativeCacheEnvironment)
    case networkRecovered
    case visibleStaleSurface(NativeVisibleStaleSurface)
}

/// When the app comes to the front it drains pending edits again, so an edit whose send was cancelled or
/// failed while the app was in the background goes out as soon as the person returns.
public enum NativeSceneSyncPolicy {
    public static func shouldSync(wasActive: Bool, isActive: Bool) -> Bool {
        !wasActive && isActive
    }

    /// Leaving the app sends cook changes still waiting for their pause, so another device sees the step before
    /// this one is suspended, as the web page does when its tab is hidden.
    public static func sendsCookChanges(wasActive: Bool, isActive: Bool) -> Bool {
        wasActive && !isActive
    }
}

public protocol NativeSyncTriggerRunning: Sendable {
    func bootstrapAndDrain(
        configuration: APIClientConfiguration,
        trigger: NativeCacheRevalidationTrigger,
        scope: NativeSyncExecutionScope
    ) async throws -> NativeSyncReport
}

public struct NativeSyncExecutionScope: Equatable, Sendable {
    public let expectedAccountID: String?
    public let environment: NativeCacheEnvironment?
    /// What the edits made since this sign-in, before a sync named its account, are filed under. The account the sync
    /// names gets those, and nobody else's.
    public let unnamedOwner: String?
    /// True to leave newly planned meals queued, because the plan hasn't been read yet and is about to be. If an answer
    /// is then lost, the server's copy can be told from meals that were already there.
    public let holdsNewMeals: Bool

    public static let unbound = NativeSyncExecutionScope(expectedAccountID: nil, environment: nil)

    public init(
        expectedAccountID: String?,
        environment: NativeCacheEnvironment?,
        unnamedOwner: String? = nil,
        holdsNewMeals: Bool = false
    ) {
        self.expectedAccountID = expectedAccountID
        self.environment = environment
        self.unnamedOwner = unnamedOwner
        self.holdsNewMeals = holdsNewMeals
    }
}

public struct NativeSyncTriggerCoordinator: Sendable {
    private let runner: any NativeSyncTriggerRunning
    private let configuration: APIClientConfiguration
    private let scope: NativeSyncExecutionScope

    public init(
        runner: any NativeSyncTriggerRunning,
        configuration: APIClientConfiguration,
        scope: NativeSyncExecutionScope = .unbound
    ) {
        self.runner = runner
        self.configuration = configuration
        self.scope = scope
    }

    @discardableResult
    public func handle(_ event: NativeSyncTriggerEvent) async throws -> NativeSyncReport {
        try await runner.bootstrapAndDrain(configuration: configuration, trigger: event.cacheTrigger, scope: scope)
    }

    public func scoped(
        configuration: APIClientConfiguration,
        scope: NativeSyncExecutionScope
    ) -> NativeSyncTriggerCoordinator {
        NativeSyncTriggerCoordinator(runner: runner, configuration: configuration, scope: scope)
    }
}

private extension NativeSyncTriggerEvent {
    var cacheTrigger: NativeCacheRevalidationTrigger {
        switch self {
        case .launch:
            .launch
        case .foreground:
            .foreground
        case .accountChanged:
            .accountChanged
        case .environmentChanged:
            .environmentChanged
        case .networkRecovered:
            .networkRecovered
        case .visibleStaleSurface:
            .visibleSurfaceOpened
        }
    }
}

public enum NativeServerRevision: Codable, Equatable, Sendable {
    case updatedAt(String)
    case tombstone(String)
    case etag(String)
    case optimistic(String)
}

public enum NativeSyncConflictKind: Codable, Equatable, Sendable {
    case validation
    /// A recipe edit the server turned down because the recipe was changed elsewhere in a field the edit
    /// changes too. The cook chooses which version to keep.
    case recipeEdit(NativeRecipeEditConflict)
}

public struct NativeSyncConflict: Codable, Equatable, Sendable {
    public let clientMutationID: String
    public let kind: NativeSyncConflictKind
    public let serverRevision: NativeServerRevision?
    public let message: String

    public init(clientMutationID: String, kind: NativeSyncConflictKind, serverRevision: NativeServerRevision?, message: String) {
        self.clientMutationID = clientMutationID
        self.kind = kind
        self.serverRevision = serverRevision
        self.message = message
    }
}

public enum NativeSyncPauseReason: Equatable, Sendable {
    case authRequired(String)
}

public enum NativeSyncMutationBlocker: Equatable, Sendable {
    case providerSecret(resourceID: String)
}

public struct NativeSyncReport: Equatable, Sendable {
    /// Whether what came of the sync is in the file, so a relaunch starts from it.
    var isWritten = true
    /// Whether changes wait until the device has room to save what comes of them.
    var isHeldForSpace = false
    public let trigger: NativeCacheRevalidationTrigger
    public let bootstrapCursor: PaginationCursor?
    public let accountID: String?
    public let environment: NativeCacheEnvironment?
    public let shoppingEntityPurgeIdentifiers: [String]
    public let shoppingEntityPurgeDomainIdentifiers: [String]
    public let shoppingEntityPurgeRequests: [NativeShoppingEntityIndexPurgeRequest]
    public let spoonEntityPurgeIdentifiers: [String]
    public let spoonEntityPurgeDomainIdentifiers: [String]
    public let spoonEntityPurgeRequests: [NativeSpoonEntityIndexPurgeRequest]
    public let captureDraftEntityPurgeIdentifiers: [String]
    public let captureDraftEntityPurgeDomainIdentifiers: [String]
    public let captureDraftEntityPurgeRequests: [NativeCaptureDraftEntityIndexPurgeRequest]
    public let chefProfileEntityPurgeIdentifiers: [String]
    public let chefProfileEntityPurgeDomainIdentifiers: [String]
    public let chefProfileEntityPurgeRequests: [NativeChefProfileEntityIndexPurgeRequest]
    public let recipeCookbookEntityPurgeIdentifiers: [String]
    public let recipeCookbookEntityPurgeDomainIdentifiers: [String]
    public let recipeCookbookEntityPurgeRequests: [NativeRecipeCookbookEntityIndexPurgeRequest]
    public let drainedClientMutationIDs: [String]
    public let drainedMutations: [NativeQueuedMutation]
    /// What each drained `planShop` came to, by `clientMutationID`.
    public let planShopAnswers: [String: MealPlanShopAnswer]
    public let conflicts: [NativeSyncConflict]
    public let blockers: [NativeSyncMutationBlocker]
    public let pausedReason: NativeSyncPauseReason?
    public let retryAfterSeconds: Int?

    public init(
        trigger: NativeCacheRevalidationTrigger,
        bootstrapCursor: PaginationCursor?,
        accountID: String? = nil,
        environment: NativeCacheEnvironment? = nil,
        shoppingEntityPurgeIdentifiers: [String] = [],
        shoppingEntityPurgeDomainIdentifiers: [String] = [],
        shoppingEntityPurgeRequests: [NativeShoppingEntityIndexPurgeRequest] = [],
        spoonEntityPurgeIdentifiers: [String] = [],
        spoonEntityPurgeDomainIdentifiers: [String] = [],
        spoonEntityPurgeRequests: [NativeSpoonEntityIndexPurgeRequest] = [],
        captureDraftEntityPurgeIdentifiers: [String] = [],
        captureDraftEntityPurgeDomainIdentifiers: [String] = [],
        captureDraftEntityPurgeRequests: [NativeCaptureDraftEntityIndexPurgeRequest] = [],
        chefProfileEntityPurgeIdentifiers: [String] = [],
        chefProfileEntityPurgeDomainIdentifiers: [String] = [],
        chefProfileEntityPurgeRequests: [NativeChefProfileEntityIndexPurgeRequest] = [],
        recipeCookbookEntityPurgeIdentifiers: [String] = [],
        recipeCookbookEntityPurgeDomainIdentifiers: [String] = [],
        recipeCookbookEntityPurgeRequests: [NativeRecipeCookbookEntityIndexPurgeRequest] = [],
        drainedClientMutationIDs: [String],
        drainedMutations: [NativeQueuedMutation] = [],
        planShopAnswers: [String: MealPlanShopAnswer] = [:],
        conflicts: [NativeSyncConflict],
        blockers: [NativeSyncMutationBlocker] = [],
        pausedReason: NativeSyncPauseReason?,
        retryAfterSeconds: Int?
    ) {
        self.trigger = trigger
        self.bootstrapCursor = bootstrapCursor
        self.accountID = accountID
        self.environment = environment
        self.shoppingEntityPurgeIdentifiers = shoppingEntityPurgeIdentifiers
        self.shoppingEntityPurgeDomainIdentifiers = shoppingEntityPurgeDomainIdentifiers
        self.shoppingEntityPurgeRequests = Self.purgeRequests(
            explicit: shoppingEntityPurgeRequests,
            fallbackIdentifiers: shoppingEntityPurgeIdentifiers,
            fallbackDomainIdentifiers: shoppingEntityPurgeDomainIdentifiers,
            accountID: accountID,
            environment: environment,
            makeRequest: { NativeShoppingEntityIndexPurgeRequest(identifiers: $0, domainIdentifiers: $1, accountID: $2, environment: $3) }
        )
        self.spoonEntityPurgeIdentifiers = spoonEntityPurgeIdentifiers
        self.spoonEntityPurgeDomainIdentifiers = spoonEntityPurgeDomainIdentifiers
        self.spoonEntityPurgeRequests = Self.purgeRequests(
            explicit: spoonEntityPurgeRequests,
            fallbackIdentifiers: spoonEntityPurgeIdentifiers,
            fallbackDomainIdentifiers: spoonEntityPurgeDomainIdentifiers,
            accountID: accountID,
            environment: environment,
            makeRequest: { NativeSpoonEntityIndexPurgeRequest(identifiers: $0, domainIdentifiers: $1, accountID: $2, environment: $3) }
        )
        self.captureDraftEntityPurgeIdentifiers = captureDraftEntityPurgeIdentifiers
        self.captureDraftEntityPurgeDomainIdentifiers = captureDraftEntityPurgeDomainIdentifiers
        self.captureDraftEntityPurgeRequests = Self.purgeRequests(
            explicit: captureDraftEntityPurgeRequests,
            fallbackIdentifiers: captureDraftEntityPurgeIdentifiers,
            fallbackDomainIdentifiers: captureDraftEntityPurgeDomainIdentifiers,
            accountID: accountID,
            environment: environment,
            makeRequest: { NativeCaptureDraftEntityIndexPurgeRequest(identifiers: $0, domainIdentifiers: $1, accountID: $2, environment: $3) }
        )
        self.chefProfileEntityPurgeIdentifiers = chefProfileEntityPurgeIdentifiers
        self.chefProfileEntityPurgeDomainIdentifiers = chefProfileEntityPurgeDomainIdentifiers
        self.chefProfileEntityPurgeRequests = Self.purgeRequests(
            explicit: chefProfileEntityPurgeRequests,
            fallbackIdentifiers: chefProfileEntityPurgeIdentifiers,
            fallbackDomainIdentifiers: chefProfileEntityPurgeDomainIdentifiers,
            accountID: accountID,
            environment: environment,
            makeRequest: { NativeChefProfileEntityIndexPurgeRequest(identifiers: $0, domainIdentifiers: $1, accountID: $2, environment: $3) }
        )
        self.recipeCookbookEntityPurgeIdentifiers = recipeCookbookEntityPurgeIdentifiers
        self.recipeCookbookEntityPurgeDomainIdentifiers = recipeCookbookEntityPurgeDomainIdentifiers
        self.recipeCookbookEntityPurgeRequests = Self.purgeRequests(
            explicit: recipeCookbookEntityPurgeRequests,
            fallbackIdentifiers: recipeCookbookEntityPurgeIdentifiers,
            fallbackDomainIdentifiers: recipeCookbookEntityPurgeDomainIdentifiers,
            accountID: accountID,
            environment: environment,
            makeRequest: { NativeRecipeCookbookEntityIndexPurgeRequest(identifiers: $0, domainIdentifiers: $1, accountID: $2, environment: $3) }
        )
        self.drainedClientMutationIDs = drainedClientMutationIDs
        self.drainedMutations = drainedMutations
        self.planShopAnswers = planShopAnswers
        self.conflicts = conflicts
        self.blockers = blockers
        self.pausedReason = pausedReason
        self.retryAfterSeconds = retryAfterSeconds
    }

    private static func purgeRequests<Request>(
        explicit: [Request],
        fallbackIdentifiers: [String],
        fallbackDomainIdentifiers: [String],
        accountID: String?,
        environment: NativeCacheEnvironment?,
        makeRequest: (_ identifiers: [String], _ domainIdentifiers: [String], _ accountID: String?, _ environment: NativeCacheEnvironment?) -> Request
    ) -> [Request] {
        guard explicit.isEmpty,
              !fallbackIdentifiers.isEmpty || !fallbackDomainIdentifiers.isEmpty else {
            return explicit
        }
        return [makeRequest(fallbackIdentifiers, fallbackDomainIdentifiers, accountID, environment)]
    }
}

public enum NativeSyncBootstrapResult: Equatable, Sendable {
    case success(cursor: PaginationCursor?, tombstones: [NativeSyncTombstone])
    case syncData(NativeSyncData)
}

public enum NativeSyncBootstrapPagingError: Error, Equatable, Sendable {
    case missingNextCursor(page: Int)
    case repeatedCursor(String, page: Int)
}

private struct NativeSyncBootstrapApplication: Sendable {
    var cursor: PaginationCursor?
    var accountID: String?
    var environment: NativeCacheEnvironment?
    var tombstones: [NativeSyncTombstone] = []
    var removedCacheKeys: [String] = []
    var pagesApplied: Int = 0
    var entriesApplied: Int = 0
    var kindCounts: [NativeSyncEntryKind: Int] = [:]

    mutating func recordPage(syncData: NativeSyncData, applyResult: NativeSyncApplyResult) {
        cursor = syncData.nextCursor
        accountID = syncData.freshness.accountID
        environment = syncData.freshness.environment
        tombstones.append(contentsOf: applyResult.tombstones)
        removedCacheKeys.append(contentsOf: applyResult.removedCacheKeys)
        pagesApplied += 1
        entriesApplied += syncData.entries.count
        for entry in syncData.entries {
            kindCounts[entry.kind, default: 0] += 1
        }
    }

    mutating func recordLegacy(cursor: PaginationCursor?, tombstones: [NativeSyncTombstone]) {
        self.cursor = cursor
        self.tombstones.append(contentsOf: tombstones)
    }
}

private struct NativeSyncBootstrapAttemptFailure: Error {
    let page: Int
    let underlying: Error
}

private enum NativeSyncTelemetry {
#if canImport(OSLog)
    private static let logger = Logger(subsystem: "app.spoonjoy", category: "sync")
#endif

    static func drainCachePatchSkipped(reason: String, mutations: Int) {
#if canImport(OSLog)
        logger.notice(
            "native_sync_drain_cache_patch_skipped reason=\(reason, privacy: .public) mutations=\(mutations, privacy: .public)"
        )
#endif
    }

    static func bootstrapStarted(
        trigger: NativeCacheRevalidationTrigger,
        cursor: PaginationCursor?,
        scope: NativeSyncExecutionScope
    ) {
#if canImport(OSLog)
        logger.info(
            "native_sync_bootstrap_started trigger=\(trigger.rawValue, privacy: .public) cursor_present=\(cursor != nil, privacy: .public) scope_account_bound=\(scope.expectedAccountID != nil, privacy: .public) scope_environment=\(scope.environment?.rawValue ?? "unbound", privacy: .public)"
        )
#endif
    }

    static func bootstrapPageApplied(
        trigger: NativeCacheRevalidationTrigger,
        page: Int,
        syncData: NativeSyncData,
        applyResult: NativeSyncApplyResult
    ) {
#if canImport(OSLog)
        logger.info(
            "native_sync_bootstrap_page_applied trigger=\(trigger.rawValue, privacy: .public) page=\(page, privacy: .public) account_id=\(syncData.freshness.accountID, privacy: .public) environment=\(syncData.freshness.environment.rawValue, privacy: .public) entries=\(syncData.entries.count, privacy: .public) removed=\(applyResult.removedCacheKeys.count, privacy: .public) tombstones=\(applyResult.tombstones.count, privacy: .public) has_more=\(syncData.hasMore, privacy: .public) next_cursor_present=\(syncData.nextCursor != nil, privacy: .public) kind_counts=\(kindCountsSummary(syncData.entries), privacy: .public)"
        )
#endif
    }

    static func bootstrapCompleted(
        trigger: NativeCacheRevalidationTrigger,
        application: NativeSyncBootstrapApplication
    ) {
#if canImport(OSLog)
        logger.info(
            "native_sync_bootstrap_completed trigger=\(trigger.rawValue, privacy: .public) pages=\(application.pagesApplied, privacy: .public) entries=\(application.entriesApplied, privacy: .public) account_id=\(application.accountID ?? "none", privacy: .public) environment=\(application.environment?.rawValue ?? "none", privacy: .public) final_cursor_present=\(application.cursor != nil, privacy: .public) tombstones=\(application.tombstones.count, privacy: .public) removed=\(application.removedCacheKeys.count, privacy: .public) kind_counts=\(kindCountsSummary(application.kindCounts), privacy: .public)"
        )
#endif
    }

    static func bootstrapCursorReset(
        trigger: NativeCacheRevalidationTrigger,
        error: Error
    ) {
#if canImport(OSLog)
        let context = errorContext(error)
        logger.info(
            "native_sync_bootstrap_cursor_reset trigger=\(trigger.rawValue, privacy: .public) error_type=\(context.type, privacy: .public) request_id=\(context.requestID, privacy: .public) status=\(context.status, privacy: .public) code=\(context.code, privacy: .public)"
        )
#endif
    }

    static func bootstrapFailed(
        trigger: NativeCacheRevalidationTrigger,
        page: Int,
        error: Error
    ) {
#if canImport(OSLog)
        let context = errorContext(error)
        logger.error(
            "native_sync_bootstrap_failed trigger=\(trigger.rawValue, privacy: .public) page=\(page, privacy: .public) error_type=\(context.type, privacy: .public) request_id=\(context.requestID, privacy: .public) status=\(context.status, privacy: .public) code=\(context.code, privacy: .public) retry=\(context.retry, privacy: .public)"
        )
#endif
    }

#if canImport(OSLog)
    private static func kindCountsSummary(_ entries: [NativeSyncEntry]) -> String {
        kindCountsSummary(Dictionary(grouping: entries, by: \.kind).mapValues(\.count))
    }

    private static func kindCountsSummary(_ counts: [NativeSyncEntryKind: Int]) -> String {
        counts
            .sorted { $0.key.rawValue < $1.key.rawValue }
            .map { "\($0.key.rawValue):\($0.value)" }
            .joined(separator: ",")
    }

    private static func errorContext(_ error: Error) -> (type: String, requestID: String, status: String, code: String, retry: String) {
        let type = String(describing: Swift.type(of: error))
        guard let transportError = error as? APITransportError else {
            return (type, "none", "none", "none", "none")
        }

        let retry: String
        switch transportError.retryDecision {
        case .retrySameRequest(let afterSeconds):
            retry = afterSeconds.map { "retry_same_request:\($0)" } ?? "retry_same_request"
        case .refreshAuthentication:
            retry = "refresh_authentication"
        case .doNotRetry:
            retry = "do_not_retry"
        }

        return (
            type,
            transportError.requestID ?? transportError.apiError?.requestID ?? "none",
            transportError.statusCode.map(String.init) ?? "none",
            transportError.apiError?.code ?? "none",
            retry
        )
    }
#endif
}

public struct NativeSyncIDRemap: Equatable, Sendable {
    public let localID: String
    public let serverID: String

    public init(localID: String, serverID: String) {
        self.localID = localID
        self.serverID = serverID
    }
}

private extension JSONValue {
    /// Whether the server had taken this change before, and answers it as it did then.
    var isRepeatedAnswer: Bool { objectValue("mutation")?["replayed"] == .bool(true) }
}

/// The shopping items the server answered an add with. A check, removal or clear has none, and is only noted as a repeat.
public struct NativeSyncAddedShoppingItems: Codable, Equatable, Sendable {
    public let items: [ShoppingListItem]
    /// The server had taken this change before, so `items` are as they were then and may have changed since.
    public let isRepeat: Bool

    public init(items: [ShoppingListItem], isRepeat: Bool) {
        self.items = items
        self.isRepeat = isRepeat
    }
}

/// What the server answered about a cookbook when a recipe was put in it or taken out.
public struct NativeSyncAnsweredCookbook: Codable, Equatable, Sendable {
    public let recipeCount: Int
    public let updatedAt: String
    /// The server had taken this change before, so this is how the cookbook was then.
    public let isRepeat: Bool

    public init(recipeCount: Int, updatedAt: String, isRepeat: Bool) {
        self.recipeCount = recipeCount
        self.updatedAt = updatedAt
        self.isRepeat = isRepeat
    }
}

public enum NativeSyncMutationResult: Equatable, Sendable {
    /// `planShop` is what shopping for planned meals came to; nil for every other change. `saved` is a recipe edit as it
    /// turned out, when some of it gave way to what the server has. `savedAt` is the version a recipe edit made, when the
    /// server had saved it before and only answers it again.
    case success(
        serverRevision: NativeServerRevision?,
        idRemaps: [NativeSyncIDRemap] = [],
        addedItems: NativeSyncAddedShoppingItems? = nil,
        planShop: MealPlanShopAnswer? = nil,
        saved: NativeRecipeEdit? = nil,
        savedAt: String? = nil,
        cookbook: NativeSyncAnsweredCookbook? = nil
    )
    case conflict(kind: NativeSyncConflictKind, serverRevision: NativeServerRevision?, message: String)
    case authFailure(message: String)
    case blocked(NativeSyncMutationBlocker, message: String)
    /// The server will never take this change, however often it is sent.
    case refused(message: String)
    /// `rebased` is the recipe edit to send from now on, put on top of the recipe as it is now. Save it first: the server
    /// takes one change ID for one edit only, and answers an exact repeat of it again. `saved` is the whole edit as it
    /// turns out once the server takes `rebased`, which leaves out what the server already has.
    case retry(afterSeconds: Int, message: String, rebased: NativeRecipeEdit? = nil, saved: NativeRecipeEdit? = nil)
}

public protocol NativeSyncTransport: Sendable {
    func bootstrap(request: APIRequest, configuration: APIClientConfiguration) async throws -> NativeSyncBootstrapResult
    func send(_ mutation: NativeQueuedMutation, configuration: APIClientConfiguration) async throws -> NativeSyncMutationResult
    /// The cook's tags, categories and tools, or `.unchanged` when they are still `knownVersion`.
    func readOrganizers(knownVersion: String?, configuration: APIClientConfiguration) async throws -> KitchenOrganizersAnswer
}

public extension NativeSyncTransport {
    /// A server without them has nothing new to say.
    func readOrganizers(knownVersion _: String?, configuration _: APIClientConfiguration) async throws -> KitchenOrganizersAnswer {
        .unchanged
    }
}

public struct URLSessionNativeSyncTransport: NativeSyncTransport {
    private let apiTransport: URLSessionAPITransport

    public init(apiTransport: URLSessionAPITransport = URLSessionAPITransport()) {
        self.apiTransport = apiTransport
    }

    public func bootstrap(request: APIRequest, configuration: APIClientConfiguration) async throws -> NativeSyncBootstrapResult {
        let envelope = try await apiTransport.send(
            request,
            configuration: configuration,
            decode: NativeSyncData.self
        )
        return .syncData(envelope.data)
    }

    public func readOrganizers(knownVersion: String?, configuration: APIClientConfiguration) async throws -> KitchenOrganizersAnswer {
        try await apiTransport.send(
            KitchenOrganizers.readRequest(knownVersion: knownVersion),
            configuration: configuration,
            decode: KitchenOrganizersAnswer.self
        ).data
    }

    public func send(_ mutation: NativeQueuedMutation, configuration: APIClientConfiguration) async throws -> NativeSyncMutationResult {
        do {
            if mutation.queueableKind == .recipeImportSubmit {
                return try await sendRecipeImportSubmit(mutation, configuration: configuration)
            }
            if mutation.queueableKind == .coverRegenerate || mutation.queueableKind == .coverFromSpoon {
                return try await sendProviderCoverMutation(mutation, configuration: configuration)
            }
            if mutation.queueableKind == .recipeOrganize {
                return try await sendRecipeOrganize(mutation, configuration: configuration)
            }
            let builder = try mutation.requestBuilder()
            let label = Self.diagnosticLabel(for: builder)
            do {
                let envelope = try await apiTransport.send(builder, configuration: configuration, decode: JSONValue.self)
                NativeSyncDiagnostics.shared.recordSend(method: label.method, path: label.path, outcome: "ok")
                return .success(
                    serverRevision: nil,
                    idRemaps: mutation.idRemaps(from: envelope.data),
                    addedItems: mutation.addedShoppingItems(from: envelope.data),
                    planShop: mutation.queueableKind == .planShop ? MealPlanShopAnswer(envelope.data) : nil,
                    savedAt: mutation.recipeEdit.flatMap { _ in Self.versionSavedBefore(envelope.data) },
                    cookbook: mutation.answeredCookbook(from: envelope.data)
                )
            } catch let error as APITransportError {
                NativeSyncDiagnostics.shared.recordSend(method: label.method, path: label.path, outcome: Self.diagnosticOutcome(for: error))
                throw error
            }
        } catch let error as APITransportError {
            return try Self.recipeEditConflictResult(for: error, mutation: mutation) ?? Self.mutationResult(for: error, mutation: mutation)
        }
    }

    /// The version of the recipe the edit made, when the server had already saved it and only answers it again.
    private static func versionSavedBefore(_ data: JSONValue) -> String? {
        guard case .object(let data) = data,
              case .object(let mutation)? = data["mutation"], mutation["replayed"] == .bool(true),
              case .object(let recipe)? = data["recipe"], case .string(let updatedAt)? = recipe["updatedAt"] else {
            return nil
        }
        return updatedAt
    }

    /// A recipe edit the server turned down because the recipe changed after the edit read it. When nobody
    /// else changed the fields it changes, it is to be sent again, based on the current version; when they did,
    /// it is held as a conflict carrying both versions, for the cook to choose. `nil` for any other failure.
    private static func recipeEditConflictResult(for error: APITransportError, mutation: NativeQueuedMutation) -> NativeSyncMutationResult? {
        guard error.isRecipeEditConflict,
              let edit = mutation.recipeEdit,
              let server = error.apiError.flatMap(NativeRecipeServerVersion.init(editConflict:)) else {
            return nil
        }
        switch edit.merged(with: server) {
        case .alreadySaved:
            return .success(serverRevision: .updatedAt(server.updatedAt), saved: edit.afterGivingWay(to: server))
        case .conflict(let conflict):
            return .conflict(kind: .recipeEdit(conflict), serverRevision: .updatedAt(server.updatedAt), message: NativeRecipeEditConflict.message)
        case .resend(let rebased):
            return .retry(
                afterSeconds: NativeSyncRetrySchedule().baseDelaySeconds(forRetryCount: mutation.retryCount),
                message: NativeRecipeEditConflict.message,
                rebased: rebased,
                saved: edit.afterGivingWay(to: server) ?? edit
            )
        }
    }

    /// Files a recipe under what the cook picked. The change is a list of adds and removes, and the server takes whole
    /// lists of names, so it is worked out from what the server has now: a rename or another change made elsewhere
    /// meanwhile stands. If the recipe's list changes between the read and the write, it is read once more.
    private func sendRecipeOrganize(_ mutation: NativeQueuedMutation, configuration: APIClientConfiguration) async throws -> NativeSyncMutationResult {
        guard let recipeID = mutation.recipeID, let change = mutation.organizerChange else {
            // Held where the cook can discard it: throwing would stop every sync here, and nothing behind it would go.
            return .conflict(kind: .validation, serverRevision: nil, message: NativeQueuedMutation.unreadableMessage)
        }
        for _ in 1...2 {
            if try await makeOrganizerChange(change, on: recipeID, for: mutation, configuration: configuration) {
                return .success(serverRevision: nil)
            }
        }
        return .retry(
            afterSeconds: NativeSyncRetrySchedule().baseDelaySeconds(forRetryCount: mutation.retryCount),
            message: "This recipe's tags, categories and tools are changing somewhere else."
        )
    }

    /// Reads what the server has and makes the change on top of it. False when the recipe's list changed in between.
    private func makeOrganizerChange(
        _ change: RecipeOrganizerChange,
        on recipeID: String,
        for mutation: NativeQueuedMutation,
        configuration: APIClientConfiguration
    ) async throws -> Bool {
        let answer = try await apiTransport.send(KitchenOrganizers.readRequest(), configuration: configuration, decode: KitchenOrganizers.self)
        guard let request = try answer.data.request(making: change, on: recipeID, clientMutationID: mutation.clientMutationID) else {
            return true
        }
        let label = Self.diagnosticLabel(for: request)
        do {
            _ = try await apiTransport.send(request, configuration: configuration, decode: JSONValue.self)
            NativeSyncDiagnostics.shared.recordSend(method: label.method, path: label.path, outcome: "ok")
            return true
        } catch let error as APITransportError {
            NativeSyncDiagnostics.shared.recordSend(method: label.method, path: label.path, outcome: Self.diagnosticOutcome(for: error))
            guard error.isRecipeEditConflict else {
                throw error
            }
            return false
        }
    }

    private func sendRecipeImportSubmit(_ mutation: NativeQueuedMutation, configuration: APIClientConfiguration) async throws -> NativeSyncMutationResult {
        let envelope = try await apiTransport.send(
            try mutation.requestBuilder(),
            configuration: configuration,
            decode: RecipeImportResponse.self
        )
        if let providerSecretResourceID = envelope.data.providerSecretBlockerResourceID {
            return .blocked(
                .providerSecret(resourceID: providerSecretResourceID),
                message: "Recipe import setup is required before Spoonjoy can finish this import."
            )
        }
        return .success(serverRevision: nil)
    }

    private func sendProviderCoverMutation(_ mutation: NativeQueuedMutation, configuration: APIClientConfiguration) async throws -> NativeSyncMutationResult {
        let envelope = try await apiTransport.send(
            try mutation.requestBuilder(),
            configuration: configuration,
            decode: JSONValue.self
        )
        if let providerSecretResourceID = Self.providerSecretBlockerResourceID(in: envelope.data, defaultResourceID: "recipe-covers") {
            return .blocked(
                .providerSecret(resourceID: providerSecretResourceID),
                message: "Image provider setup is required before Spoonjoy can finish cover generation."
            )
        }
        return .success(serverRevision: nil, idRemaps: mutation.idRemaps(from: envelope.data))
    }

    private static func diagnosticLabel(for builder: APIRequestBuilder) -> (method: String, path: String) {
        (builder.method.rawValue.uppercased(), "/" + builder.pathComponents.joined(separator: "/"))
    }

    private static func diagnosticOutcome(for error: APITransportError) -> String {
        let status = error.statusCode.map(String.init) ?? "no status (\(error.kind))"
        let code = error.apiError?.code ?? "no code"
        let message = error.apiError?.message ?? "no message"
        return "\(status) \(code): \(message)"
    }

    private static func mutationResult(
        for error: APITransportError,
        mutation: NativeQueuedMutation
    ) throws -> NativeSyncMutationResult {
        let message = error.apiError?.message ?? "Native sync request failed."

        if mutation.queueableKind == .coverRegenerate || mutation.queueableKind == .coverFromSpoon,
           let apiError = error.apiError,
           let providerSecretResourceID = coverProviderSecretBlockerResourceID(in: apiError) {
            return .blocked(.providerSecret(resourceID: providerSecretResourceID), message: message)
        }

        if error.statusCode == 401 {
            return .authFailure(message: message)
        }

        // Someone else already removed this shopping item. Removing it wanted it gone, and there is nothing left to
        // check, so the edit is done; holding it would stop every later change to the item.
        if error.statusCode == 404, mutation.queueableKind == .shoppingCheckItem || mutation.queueableKind == .shoppingDeleteItem {
            return .success(serverRevision: nil)
        }

        if let answer = mutation.planAnswer(to: error, message: message) ?? mutation.householdAnswer(to: error, message: message) {
            return answer
        }

        // The recipe was deleted or made private before this save was sent. Saved is read again after the sync, without
        // it. An older server that has no Saved doesn't name the recipe, and that save stays held.
        if error.statusCode == 404, mutation.queueableKind == .savedRecipeKeep, error.apiError?.details["resource"] == .string("recipe") {
            return .success(serverRevision: nil)
        }

        if case .retrySameRequest(let afterSeconds) = error.retryDecision {
            return .retry(
                afterSeconds: afterSeconds ?? NativeSyncRetrySchedule().baseDelaySeconds(forRetryCount: mutation.retryCount),
                message: message
            )
        }

        // A request the server turned down must stay in the queue where the person can see and resolve it,
        // never abort the whole sync and leave the edit unseen. A turned-down request is held as a
        // conflict; any other failure is retried later.
        if let status = error.statusCode, (400..<500).contains(status) {
            return .conflict(kind: .validation, serverRevision: nil, message: message)
        }

        return .retry(afterSeconds: NativeSyncRetrySchedule().baseDelaySeconds(forRetryCount: mutation.retryCount), message: message)
    }

    private static func coverProviderSecretBlockerResourceID(in apiError: APIError) -> String? {
        if let resourceID = providerSecretBlockerResourceID(in: .object(apiError.details), defaultResourceID: "recipe-covers") {
            return resourceID
        }
        return apiError.code.lowercased().contains("provider_secret") ? "recipe-covers" : nil
    }

    private static func providerSecretBlockerResourceID(in value: JSONValue, defaultResourceID: String) -> String? {
        switch value {
        case .object(let object):
            if isProviderSecretBlocker(object) {
                return normalizedProviderSecretResourceID(object["resource"], defaultResourceID: defaultResourceID)
            }
            if case .array(let blockers)? = object["blockers"] {
                for blocker in blockers {
                    if let resourceID = providerSecretBlockerResourceID(in: blocker, defaultResourceID: defaultResourceID) {
                        return resourceID
                    }
                }
            }
            return nil
        case .array(let values):
            for value in values {
                if let resourceID = providerSecretBlockerResourceID(in: value, defaultResourceID: defaultResourceID) {
                    return resourceID
                }
            }
            return nil
        case .string, .number, .bool, .null:
            return nil
        }
    }

    private static func isProviderSecretBlocker(_ object: [String: JSONValue]) -> Bool {
        guard case .string(let capability)? = object["capability"] else {
            return false
        }
        return capability.caseInsensitiveCompare("ProviderSecret") == .orderedSame
    }

    private static func normalizedProviderSecretResourceID(_ value: JSONValue?, defaultResourceID: String) -> String {
        guard case .string(let resourceID)? = value else {
            return defaultResourceID
        }
        let trimmed = resourceID.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? defaultResourceID : trimmed
    }
}

public final class NativeSyncEngine: NativeSyncTriggerRunning, @unchecked Sendable {
    private let store: any NativeSyncStore
    private let transport: any NativeSyncTransport
    private let clock: @Sendable () -> Date
    private let readDiagnostics: NativeSyncReadDiagnostics

    public init(
        store: any NativeSyncStore,
        transport: any NativeSyncTransport,
        clock: @escaping @Sendable () -> Date = Date.init,
        readDiagnostics: NativeSyncReadDiagnostics = .shared
    ) {
        self.store = store
        self.transport = transport
        self.clock = clock
        self.readDiagnostics = readDiagnostics
    }

    /// Reads the account's tags, categories and tools and saves them. Returns them as the cook sees them, with the
    /// changes still waiting to be sent, or nil when the saved copy stays.
    ///
    /// Account sync doesn't carry them, so this runs beside it. A change sent while the server was answering is in the
    /// saved copy and may not be in the answer, so the copy then stays and the next read replaces it.
    func refreshOrganizers(configuration: APIClientConfiguration, accountID: String, environment: NativeCacheEnvironment) async throws -> KitchenOrganizers? {
        let isOurs = { (snapshot: NativeSyncSnapshot) in snapshot.accountID == accountID && snapshot.environment == environment }
        let snapshot = try await store.loadSnapshot()
        guard isOurs(snapshot) else {
            return nil
        }
        let saved = KitchenOrganizers.cached(in: snapshot.cachedRecords)
        // Someone else may have signed in while the server answered.
        guard case .changed(let organizers) = try await transport.readOrganizers(knownVersion: saved?.version, configuration: configuration),
              isOurs(try await store.loadSnapshot()) else {
            return nil
        }
        let record = try organizers.cachedRecord()
        let update = try await store.updateQueue(accountID: accountID, environment: environment) { snapshot in
            NativeQueueUpdate(
                queue: snapshot.queue,
                upsertingCachedRecords: KitchenOrganizers.cached(in: snapshot.cachedRecords) == saved ? [record] : []
            )
        }
        return update.upsertingCachedRecords.isEmpty ? nil : organizers.applying(update.queue.mutations)
    }

    public func bootstrapAndDrain(
        configuration: APIClientConfiguration,
        trigger: NativeCacheRevalidationTrigger
    ) async throws -> NativeSyncReport {
        try await bootstrapAndDrain(configuration: configuration, trigger: trigger, scope: .unbound)
    }

    /// Syncs and drains the queue. Every pass on this engine's store takes its turn (`NativeSyncDrainTurns`), whichever
    /// engine runs it, because each pass sends and writes back its own loaded copy of the queue. Cancelling a pass that
    /// is still waiting for its turn throws `CancellationError` and leaves the queue untouched.
    public func bootstrapAndDrain(
        configuration: APIClientConfiguration,
        trigger: NativeCacheRevalidationTrigger,
        scope: NativeSyncExecutionScope
    ) async throws -> NativeSyncReport {
        try await NativeSyncDrainTurns.take(on: store)
        defer { NativeSyncDrainTurns.hand(on: store) }
        NativeSyncDrainTurns.countDrain(on: store)
        let previousSnapshot = try await store.loadSnapshot()
        let previousCheckpoint = Self.reusableCheckpoint(from: previousSnapshot, scope: scope)
        let bootstrapApplication = try await applyBootstrap(
            configuration: configuration.belonging(to: scope.expectedAccountID),
            trigger: trigger,
            startingCursor: previousCheckpoint?.globalCursor,
            previousCheckpoint: previousCheckpoint,
            scope: scope
        )
        let bootstrapCursor = bootstrapApplication.cursor
        let bootstrapAccountID = bootstrapApplication.accountID
        let bootstrapEnvironment = bootstrapApplication.environment
        let bootstrapTombstones = bootstrapApplication.tombstones
        let bootstrapRemovedCacheKeys = bootstrapApplication.removedCacheKeys

        // Applying a bootstrap moves the store to the account the server named, parking any other account's edits and
        // bringing back that account's, so the stored queue is then that account's. Without an account in the
        // bootstrap, the stored queue is replayed only when it was stored for the account the session expects.
        let canReplayStoredQueue = bootstrapAccountID != nil || Self.canReuseStoredState(previousSnapshot, scope: scope)
        let queueAccountID = bootstrapAccountID ?? scope.expectedAccountID
        let queueEnvironment = bootstrapEnvironment ?? scope.environment
        var shoppingEntityPurgeIdentifiers: [String] = []
        var shoppingEntityPurgeDomainIdentifiers: [String] = []
        var shoppingEntityPurgeRequests: [NativeShoppingEntityIndexPurgeRequest] = []
        var spoonEntityPurgeIdentifiers: [String] = []
        var spoonEntityPurgeDomainIdentifiers: [String] = []
        var spoonEntityPurgeRequests: [NativeSpoonEntityIndexPurgeRequest] = []
        let captureDraftEntityPurgeIdentifiers: [String] = []
        let captureDraftEntityPurgeDomainIdentifiers: [String] = []
        let captureDraftEntityPurgeRequests: [NativeCaptureDraftEntityIndexPurgeRequest] = []
        var chefProfileEntityPurgeIdentifiers: [String] = []
        var chefProfileEntityPurgeDomainIdentifiers: [String] = []
        var chefProfileEntityPurgeRequests: [NativeChefProfileEntityIndexPurgeRequest] = []
        var recipeCookbookEntityPurgeIdentifiers: [String] = []
        var recipeCookbookEntityPurgeDomainIdentifiers: [String] = []
        var recipeCookbookEntityPurgeRequests: [NativeRecipeCookbookEntityIndexPurgeRequest] = []
        if let accountScopePurge = Self.shoppingEntityAccountScopePurgePlan(
            previousSnapshot: previousSnapshot,
            nextAccountID: queueAccountID,
            nextEnvironment: queueEnvironment
        ) {
            let identifiers = ShoppingEntityCatalog.purgeEntityIdentifiers(
                accountID: accountScopePurge.accountID,
                environment: accountScopePurge.environment,
                plan: accountScopePurge.plan
            )
            let domainIdentifiers = ShoppingEntityCatalog.purgeDomainIdentifiers(
                accountID: accountScopePurge.accountID,
                environment: accountScopePurge.environment,
                plan: accountScopePurge.plan
            )
            shoppingEntityPurgeIdentifiers.append(contentsOf: identifiers)
            shoppingEntityPurgeDomainIdentifiers.append(contentsOf: domainIdentifiers)
            if !identifiers.isEmpty || !domainIdentifiers.isEmpty {
                shoppingEntityPurgeRequests.append(NativeShoppingEntityIndexPurgeRequest(
                    identifiers: identifiers,
                    domainIdentifiers: domainIdentifiers,
                    accountID: accountScopePurge.accountID,
                    environment: accountScopePurge.environment
                ))
            }
        }
        if let accountScopePurge = Self.spoonEntityAccountScopePurgePlan(
            previousSnapshot: previousSnapshot,
            nextAccountID: queueAccountID,
            nextEnvironment: queueEnvironment
        ) {
            let identifiers = SpoonEntityCatalog.purgeEntityIdentifiers(
                accountID: accountScopePurge.accountID,
                environment: accountScopePurge.environment,
                plan: accountScopePurge.plan
            )
            let domainIdentifiers = SpoonEntityCatalog.purgeDomainIdentifiers(
                accountID: accountScopePurge.accountID,
                environment: accountScopePurge.environment,
                plan: accountScopePurge.plan
            )
            spoonEntityPurgeIdentifiers.append(contentsOf: identifiers)
            spoonEntityPurgeDomainIdentifiers.append(contentsOf: domainIdentifiers)
            if !identifiers.isEmpty || !domainIdentifiers.isEmpty {
                spoonEntityPurgeRequests.append(NativeSpoonEntityIndexPurgeRequest(
                    identifiers: identifiers,
                    domainIdentifiers: domainIdentifiers,
                    accountID: accountScopePurge.accountID,
                    environment: accountScopePurge.environment
                ))
            }
        }
        if let accountScopePurge = Self.recipeCookbookEntityAccountScopePurgePlan(
            previousSnapshot: previousSnapshot,
            nextAccountID: queueAccountID,
            nextEnvironment: queueEnvironment
        ) {
            let identifiers = RecipeCookbookEntityCatalog.purgeEntityIdentifiers(
                accountID: accountScopePurge.accountID,
                environment: accountScopePurge.environment,
                plan: accountScopePurge.plan
            )
            let domainIdentifiers = RecipeCookbookEntityCatalog.purgeDomainIdentifiers(
                accountID: accountScopePurge.accountID,
                environment: accountScopePurge.environment,
                plan: accountScopePurge.plan
            )
            recipeCookbookEntityPurgeIdentifiers.append(contentsOf: identifiers)
            recipeCookbookEntityPurgeDomainIdentifiers.append(contentsOf: domainIdentifiers)
            if !identifiers.isEmpty || !domainIdentifiers.isEmpty {
                recipeCookbookEntityPurgeRequests.append(NativeRecipeCookbookEntityIndexPurgeRequest(
                    identifiers: identifiers,
                    domainIdentifiers: domainIdentifiers,
                    accountID: accountScopePurge.accountID,
                    environment: accountScopePurge.environment
                ))
            }
        }
        if let queueAccountID, let unnamedOwner = scope.unnamedOwner {
            // What they made before this sign-in was on screen comes first.
            for owner in [AuthSession.returningOwner(of: queueAccountID), unnamedOwner] {
                try await store.giveEdits(of: owner, to: queueAccountID, environment: queueEnvironment)
            }
        }
        // A queue stored for another account is left alone: the save below parks it when it moves the store.
        var originalQueue: NativeMutationQueue
        if canReplayStoredQueue {
            originalQueue = try await store.loadQueue()
        } else if queueAccountID != nil {
            // The store still serves another account, and the bootstrap did not name one. Move it to the account
            // this session expects, in one step: the other account's edits are parked, and this account's come back,
            // including any queued while the bootstrap request was in flight.
            originalQueue = try await store.updateQueue(accountID: queueAccountID, environment: queueEnvironment) { snapshot in
                NativeQueueUpdate(queue: snapshot.queue).keptIfNotWritten()
            }.queue
        } else {
            originalQueue = NativeMutationQueue()
        }
        let loadedClientMutationIDs = Set(originalQueue.mutations.map(\.clientMutationID))
        var remaining: [NativeQueuedMutation] = []
        var drainedClientMutationIDs: [String] = []
        var drainedMutations: [NativeQueuedMutation] = []
        var planShopAnswers: [String: MealPlanShopAnswer] = [:]
        var conflicts: [NativeSyncConflict] = []
        var blockers: [NativeSyncMutationBlocker] = []
        var blockedDependencyKeys = Set<String>()
        var pausedReason: NativeSyncPauseReason?
        var retryAfterSeconds: Int?
        var isHeldForSpace = false
        // A page may still name a meal or a shared item by the id it had here before the server took it.
        var idReplacements: [String: String] = [:]
        if originalQueue.mutations.contains(where: \.changesThingMadeHere) {
            let snapshot = try await store.loadSnapshot()
            idReplacements = MealPlanSync.savedPlan(in: snapshot)?.serverIDs ?? [:]
            for (localID, serverID) in HouseholdSync.saved(in: snapshot)?.serverIDs ?? [:] {
                idReplacements[localID] = serverID
            }
        }

        var index = 0
        // An accepted edit leaves the queue as soon as the server takes it. If the sync then fails, write the
        // accepted edits into the cache before giving up, so they do not vanish from the screen until the next sync.
        do {
            while index < originalQueue.mutations.count {
                // A cancelled drain stops here. Every mutation not yet sent stays queued, unchanged, for the
                // next sync trigger; a cancelled request must not be sent again from inside a cancelled task.
                if Task.isCancelled {
                    remaining.append(contentsOf: originalQueue.mutations.dropFirst(index).map { $0.replacingResourceIDs(idReplacements) })
                    break
                }
                let next = originalQueue.mutations[index].replacingResourceIDs(idReplacements)
                // An edit discarded while this drain was running is neither sent nor written back. Another window can have
                // moved the store to someone else meanwhile, which parks this account's edits and discards none.
                let waiting = try await store.queuedMutations(accountID: queueAccountID, environment: queueEnvironment)
                guard let place = waiting.firstIndex(where: { $0.clientMutationID == next.clientMutationID }) else {
                    index += 1
                    continue
                }
                if let refusal = next.refusedConflict {
                    let later = originalQueue.mutations.dropFirst(index + 1).map { $0.replacingResourceIDs(idReplacements) }
                    if next.isRefusalSettled(by: later) {
                        index += 1
                        continue
                    }
                    // Its page still shows why, and nothing waits for it but changes to a meal it never planned.
                    remaining.append(next)
                    conflicts.append(refusal)
                    index += 1
                    continue
                }
                if next.changesThingMadeHere {
                    // The server doesn't know this meal by the id it has here, so this change is never sent under it.
                    // It waits while the meal does. If the meal isn't waiting, it is off the plan: refused and then
                    // removed, or removed on another device before the server said what it is called. The same goes for
                    // an item on a shared list.
                    guard let add = remaining.first(where: { $0.makesThingHere && $0.dependencyKey == next.dependencyKey }) else {
                        index += 1
                        continue
                    }
                    if add.refusal != nil {
                        remaining.append(next)
                        index += 1
                        continue
                    }
                }
                // A choice made while this drain was running takes the held edit's place, and goes before later edits.
                for settled in waiting[..<place] where !loadedClientMutationIDs.contains(settled.clientMutationID) {
                    blockedDependencyKeys.insert(settled.dependencyKey)
                }
                guard !next.isHeld(byBlockedDependencyKeys: blockedDependencyKeys) else {
                    remaining.append(next)
                    if next.mutatesMealPlan {
                        // A held add holds the changes to its meal, and shopping for the week.
                        blockedDependencyKeys.insert(next.dependencyKey)
                    }
                    index += 1
                    continue
                }

                guard next.replayTarget == .remote else {
                    remaining.append(next)
                    index += 1
                    continue
                }

                if scope.holdsNewMeals, next.isNewMeal {
                    remaining.append(next)
                    blockedDependencyKeys.insert(next.dependencyKey)
                    index += 1
                    continue
                }

                if let delay = next.retryDelayRemaining(at: clock()), delay > 0 {
                    remaining.append(next)
                    blockedDependencyKeys.insert(next.dependencyKey)
                    retryAfterSeconds = Self.shortestRetryDelay(retryAfterSeconds, delay)
                    index += 1
                    continue
                }

                let canSend: Bool
                if next.isMarkedBeforeSending, !next.mayBeOnServer {
                    // Saved first: if the answer never comes, `MealPlanSync` and `HouseholdSync` must know the server may
                    // have made the change.
                    let marked = next.recordingSend()
                    canSend = (try? await store.updateQueue(accountID: queueAccountID, environment: queueEnvironment) { snapshot in
                        NativeQueueUpdate(queue: snapshot.queue.replacing(marked)).takenBackIfNotWritten()
                    }) != nil
                } else {
                    canSend = await store.canSend(next.clientMutationID)
                }
                guard canSend else {
                    // The device is full. This waits for room, and everything behind it does too, to stay in order.
                    remaining.append(contentsOf: originalQueue.mutations.dropFirst(index).map { $0.replacingResourceIDs(idReplacements) })
                    isHeldForSpace = true
                    break
                }

                guard let (mutation, result) = try await send(next, configuration: configuration.belonging(to: queueAccountID), queueAccountID: queueAccountID, queueEnvironment: queueEnvironment) else {
                    index += 1
                    continue
                }
                switch result {
                case .success(let revision, let idRemaps, let addedItems, let planShop, let saved, let savedAt, let cookbook):
                    planShopAnswers[mutation.clientMutationID] = planShop
                    drainedClientMutationIDs.append(mutation.clientMutationID)
                    let accepted = (saved.map(mutation.replacingRecipeEdit) ?? mutation)
                        .recordingIDRemaps(idRemaps)
                        .recordingAddedShoppingItems(addedItems)
                        .recordingAnsweredCookbook(cookbook)
                    // A downloaded recipe that already has the edit can have newer values too, so the edit isn't written over it.
                    if await !downloadedRecipe(changedBy: mutation, isAtLeast: savedAt) {
                        drainedMutations.append(accepted)
                    }
                    for remap in idRemaps {
                        idReplacements[remap.localID] = remap.serverID
                    }
                    // Take the accepted edit off the queue now, and point the rest at any new server ids, so a failure
                    // later in this sync cannot send it again.
                    let acceptedClientMutationID = mutation.clientMutationID
                    let replacementsSoFar = idReplacements
                    try await store.updateQueue(accountID: queueAccountID, environment: queueEnvironment) { snapshot in
                        NativeQueueUpdate(
                            queue: try NativeMutationQueue(mutations: snapshot.queue.mutations.compactMap { queued in
                                queued.clientMutationID == acceptedClientMutationID ? nil : queued.replacingResourceIDs(replacementsSoFar)
                            }),
                            // In the same save, so an item never leaves the screen if the app quits before this sync ends.
                            upsertingCachedRecords: try HouseholdSync.cachedRecord(applyingSent: accepted, in: snapshot).map { [$0] } ?? []
                        ).keptIfNotWritten()
                    }
                    if case .tombstone(let token)? = revision {
                        try await store.appendTombstone(mutation.tombstone(token: token, at: clock()))
                    }
                case .conflict(let kind, let revision, let message):
                    let conflict = NativeSyncConflict(
                        clientMutationID: mutation.clientMutationID,
                        kind: kind,
                        serverRevision: revision,
                        message: message
                    )
                    remaining.append(mutation.recording(conflict))
                    conflicts.append(conflict)
                    // Saved now, so losing the connection or closing the app before this sync ends doesn't lose the answer.
                    try await store.updateQueue(accountID: queueAccountID, environment: queueEnvironment) { snapshot in
                        NativeQueueUpdate(queue: try NativeMutationQueue(mutations: snapshot.queue.mutations.map { queued in
                            queued.clientMutationID == conflict.clientMutationID ? queued.recording(conflict) : queued
                        })).keptIfNotWritten()
                    }
                    blockedDependencyKeys.insert(mutation.dependencyKey)
                    blockedDependencyKeys.formUnion(mutation.dependentDependencyKeysBlockedWithThisMutation)
                case .refused(let message):
                    // Remember the refusal now, so a failure later in this sync cannot send the change again. The next
                    // turn of the loop finds it, and keeps the change for its page or drops it.
                    let refused = mutation.recordingRefusal(message)
                    originalQueue = originalQueue.replacing(refused)
                    try await store.updateQueue(accountID: queueAccountID, environment: queueEnvironment) { snapshot in
                        NativeQueueUpdate(queue: snapshot.queue.replacing(refused)).keptIfNotWritten()
                    }
                    continue
                case .authFailure(let message):
                    pausedReason = .authRequired(message)
                    remaining.append(mutation)
                    remaining.append(contentsOf: originalQueue.mutations.dropFirst(index + 1).map { $0.replacingResourceIDs(idReplacements) })
                    index = originalQueue.mutations.count
                    continue
                case .blocked(let blocker, let message):
                    blockers.append(blocker)
                    remaining.append(mutation.recordingError(message))
                    blockedDependencyKeys.insert(mutation.dependencyKey)
                    blockedDependencyKeys.formUnion(mutation.dependentDependencyKeysBlockedWithThisMutation)
                case .retry(let afterSeconds, let message, _, _):
                    let sent = mutation.isMarkedBeforeSending ? mutation.recordingSend() : mutation
                    if Task.isCancelled {
                        // The request was cut short by cancellation (a screen change cancels the sync task that
                        // was running). Nothing failed, so do not back the edit off: keep it, unchanged, ready
                        // for the next drain, which may start right away.
                        remaining.append(sent)
                        remaining.append(contentsOf: originalQueue.mutations.dropFirst(index + 1).map { $0.replacingResourceIDs(idReplacements) })
                        index = originalQueue.mutations.count
                        continue
                    }
                    retryAfterSeconds = Self.shortestRetryDelay(retryAfterSeconds, afterSeconds)
                    remaining.append(sent.recordingRetry(
                        message: message,
                        nextRetryAt: NativeSyncClockFormatting.isoString(clock().addingTimeInterval(TimeInterval(afterSeconds)))
                    ))
                    blockedDependencyKeys.insert(mutation.dependencyKey)
                    blockedDependencyKeys.formUnion(mutation.dependentDependencyKeysBlockedWithThisMutation)
                }

                index += 1
            }
        } catch {
            if !drainedMutations.isEmpty {
                let accepted = drainedMutations
                _ = try? await store.updateQueue(accountID: queueAccountID, environment: queueEnvironment) { snapshot in
                    let cachePatch = try Self.drainedCachePatch(drainedMutations: accepted, snapshot: snapshot, accountID: queueAccountID)
                    return NativeQueueUpdate(
                        queue: snapshot.queue,
                        upsertingCachedRecords: cachePatch.upserting,
                        deletingCachedRecordKeys: cachePatch.deletingCacheKeys
                    )
                }
            }
            throw error
        }

        let drained = drainedMutations
        let unsent = remaining
        let replacements = idReplacements
        // Write the drain's outcome into the queue as it is now, in one store step: edits this drain loaded are
        // replaced by what is left of them, and edits queued while it ran stay, pointed at any new server ids.
        // Writing back the queue loaded at the start would erase those later edits.
        let savedDrain = try await store.updateQueue(accountID: queueAccountID, environment: queueEnvironment) { snapshot in
            let cachePatch = try Self.drainedCachePatch(drainedMutations: drained, snapshot: snapshot, accountID: queueAccountID)
            return NativeQueueUpdate(
                queue: try Self.queueAfterDrain(
                    current: snapshot.queue,
                    loadedClientMutationIDs: loadedClientMutationIDs,
                    unsent: unsent,
                    idReplacements: replacements
                ),
                upsertingCachedRecords: cachePatch.upserting,
                deletingCachedRecordKeys: cachePatch.deletingCacheKeys
            ).keptIfNotWritten()
        }
        let removedCacheKeys = Set(bootstrapRemovedCacheKeys).union(savedDrain.deletingCachedRecordKeys)
        let currentShoppingRequestStart = shoppingEntityPurgeIdentifiers.count
        let currentShoppingDomainRequestStart = shoppingEntityPurgeDomainIdentifiers.count
        let currentSpoonRequestStart = spoonEntityPurgeIdentifiers.count
        let currentSpoonDomainRequestStart = spoonEntityPurgeDomainIdentifiers.count
        let currentChefProfileRequestStart = chefProfileEntityPurgeIdentifiers.count
        let currentChefProfileDomainRequestStart = chefProfileEntityPurgeDomainIdentifiers.count
        let currentRecipeCookbookRequestStart = recipeCookbookEntityPurgeIdentifiers.count
        let currentRecipeCookbookDomainRequestStart = recipeCookbookEntityPurgeDomainIdentifiers.count
        if let queueAccountID, let queueEnvironment {
            let makeTombstonePurge = ShoppingEntityIndexPurgePlan.tombstonePurge(tombstones:accountID:environment:)
            let makeCacheDeletePurge = ShoppingEntityIndexPurgePlan.cacheDeletePurge(accountID:environment:shoppingItemIDs:)
            let purgeShoppingEntityIdentifiers = ShoppingEntityCatalog.purgeEntityIdentifiers(accountID:environment:plan:)
            let makeSpoonTombstonePurge = SpoonEntityIndexPurgePlan.tombstonePurge(tombstones:accountID:environment:)
            let makeSpoonCacheDeletePurge = SpoonEntityIndexPurgePlan.cacheDeletePurge(accountID:environment:spoonIDs:)
            let purgeSpoonEntityIdentifiers = SpoonEntityCatalog.purgeEntityIdentifiers(accountID:environment:plan:)
            let makeChefProfileTombstonePurge = ChefProfileEntityIndexPurgePlan.tombstonePurge(tombstones:accountID:environment:)
            let makeChefProfileCacheDeletePurge = ChefProfileEntityIndexPurgePlan.cacheDeletePurge(accountID:environment:profileIDs:)
            let purgeChefProfileEntityIdentifiers = ChefProfileEntityCatalog.purgeEntityIdentifiers(accountID:environment:plan:)
            let makeRecipeCookbookTombstonePurge = RecipeCookbookEntityIndexPurgePlan.tombstonePurge(tombstones:accountID:environment:)
            let makeRecipeCookbookCacheDeletePurge = RecipeCookbookEntityIndexPurgePlan.cacheDeletePurge(accountID:environment:recipeIDs:cookbookIDs:)
            let purgeRecipeCookbookEntityIdentifiers = RecipeCookbookEntityCatalog.purgeEntityIdentifiers(accountID:environment:plan:)
            let shoppingItemTombstones = bootstrapTombstones.filter { $0.resourceType == NativeSyncResourceType.shoppingItem }
            let tombstonePurgePlan = makeTombstonePurge(shoppingItemTombstones, queueAccountID, queueEnvironment)
            shoppingEntityPurgeIdentifiers.append(contentsOf: purgeShoppingEntityIdentifiers(queueAccountID, queueEnvironment, tombstonePurgePlan))
            shoppingEntityPurgeDomainIdentifiers.append(contentsOf: ShoppingEntityCatalog.purgeDomainIdentifiers(
                accountID: queueAccountID,
                environment: queueEnvironment,
                    plan: tombstonePurgePlan
                ))
            let deletedShoppingItemIDs = removedCacheKeys.compactMap { cacheKey -> String? in
                let prefix = "\(NativeSyncEntryKind.shoppingItem.rawValue):"
                guard cacheKey.hasPrefix(prefix) else {
                    return nil
                }
                return String(cacheKey.dropFirst(prefix.count))
            }
            if !deletedShoppingItemIDs.isEmpty {
                let cacheDeletePurgePlan = makeCacheDeletePurge(queueAccountID, queueEnvironment, deletedShoppingItemIDs)
                shoppingEntityPurgeIdentifiers.append(contentsOf: purgeShoppingEntityIdentifiers(queueAccountID, queueEnvironment, cacheDeletePurgePlan))
                shoppingEntityPurgeDomainIdentifiers.append(contentsOf: ShoppingEntityCatalog.purgeDomainIdentifiers(
                    accountID: queueAccountID,
                    environment: queueEnvironment,
                    plan: cacheDeletePurgePlan
                ))
            }
            let spoonTombstones = bootstrapTombstones.filter { $0.resourceType == NativeSyncResourceType.spoon }
            let spoonTombstonePurgePlan = makeSpoonTombstonePurge(spoonTombstones, queueAccountID, queueEnvironment)
            spoonEntityPurgeIdentifiers.append(contentsOf: purgeSpoonEntityIdentifiers(queueAccountID, queueEnvironment, spoonTombstonePurgePlan))
            spoonEntityPurgeDomainIdentifiers.append(contentsOf: SpoonEntityCatalog.purgeDomainIdentifiers(
                accountID: queueAccountID,
                environment: queueEnvironment,
                plan: spoonTombstonePurgePlan
            ))
            let deletedSpoonIDs = removedCacheKeys.compactMap { cacheKey -> String? in
                let prefix = "\(NativeSyncEntryKind.spoon.rawValue):"
                guard cacheKey.hasPrefix(prefix) else {
                    return nil
                }
                return String(cacheKey.dropFirst(prefix.count))
            }
            if !deletedSpoonIDs.isEmpty {
                let spoonCacheDeletePurgePlan = makeSpoonCacheDeletePurge(queueAccountID, queueEnvironment, deletedSpoonIDs)
                spoonEntityPurgeIdentifiers.append(contentsOf: purgeSpoonEntityIdentifiers(queueAccountID, queueEnvironment, spoonCacheDeletePurgePlan))
                spoonEntityPurgeDomainIdentifiers.append(contentsOf: SpoonEntityCatalog.purgeDomainIdentifiers(
                    accountID: queueAccountID,
                    environment: queueEnvironment,
                    plan: spoonCacheDeletePurgePlan
                ))
            }
            let chefProfileTombstones = bootstrapTombstones.filter { $0.resourceType == NativeSyncResourceType.profile }
            let chefProfileTombstonePurgePlan = makeChefProfileTombstonePurge(chefProfileTombstones, queueAccountID, queueEnvironment)
            chefProfileEntityPurgeIdentifiers.append(contentsOf: purgeChefProfileEntityIdentifiers(queueAccountID, queueEnvironment, chefProfileTombstonePurgePlan))
            chefProfileEntityPurgeDomainIdentifiers.append(contentsOf: ChefProfileEntityCatalog.purgeDomainIdentifiers(
                accountID: queueAccountID,
                environment: queueEnvironment,
                plan: chefProfileTombstonePurgePlan
            ))
            let deletedChefProfileIDs = removedCacheKeys.compactMap { cacheKey -> String? in
                let prefix = "\(NativeSyncEntryKind.profile.rawValue):"
                guard cacheKey.hasPrefix(prefix) else {
                    return nil
                }
                return String(cacheKey.dropFirst(prefix.count))
            }
            if !deletedChefProfileIDs.isEmpty {
                let chefProfileCacheDeletePurgePlan = makeChefProfileCacheDeletePurge(queueAccountID, queueEnvironment, deletedChefProfileIDs)
                chefProfileEntityPurgeIdentifiers.append(contentsOf: purgeChefProfileEntityIdentifiers(queueAccountID, queueEnvironment, chefProfileCacheDeletePurgePlan))
                chefProfileEntityPurgeDomainIdentifiers.append(contentsOf: ChefProfileEntityCatalog.purgeDomainIdentifiers(
                    accountID: queueAccountID,
                    environment: queueEnvironment,
                    plan: chefProfileCacheDeletePurgePlan
                ))
            }
            let recipeCookbookTombstones = bootstrapTombstones.filter {
                $0.resourceType == NativeSyncResourceType.recipe || $0.resourceType == NativeSyncResourceType.cookbook
            }
            let recipeCookbookTombstonePurgePlan = makeRecipeCookbookTombstonePurge(recipeCookbookTombstones, queueAccountID, queueEnvironment)
            recipeCookbookEntityPurgeIdentifiers.append(contentsOf: purgeRecipeCookbookEntityIdentifiers(queueAccountID, queueEnvironment, recipeCookbookTombstonePurgePlan))
            recipeCookbookEntityPurgeDomainIdentifiers.append(contentsOf: RecipeCookbookEntityCatalog.purgeDomainIdentifiers(
                accountID: queueAccountID,
                environment: queueEnvironment,
                plan: recipeCookbookTombstonePurgePlan
            ))
            let deletedRecipeIDs = removedCacheKeys.compactMap { cacheKey -> String? in
                let prefix = "\(NativeSyncEntryKind.recipe.rawValue):"
                guard cacheKey.hasPrefix(prefix) else {
                    return nil
                }
                return String(cacheKey.dropFirst(prefix.count))
            }
            let deletedCookbookIDs = removedCacheKeys.compactMap { cacheKey -> String? in
                let prefix = "\(NativeSyncEntryKind.cookbook.rawValue):"
                guard cacheKey.hasPrefix(prefix) else {
                    return nil
                }
                return String(cacheKey.dropFirst(prefix.count))
            }
            if !deletedRecipeIDs.isEmpty || !deletedCookbookIDs.isEmpty {
                let recipeCookbookCacheDeletePurgePlan = makeRecipeCookbookCacheDeletePurge(
                    queueAccountID,
                    queueEnvironment,
                    deletedRecipeIDs,
                    deletedCookbookIDs
                )
                recipeCookbookEntityPurgeIdentifiers.append(contentsOf: purgeRecipeCookbookEntityIdentifiers(queueAccountID, queueEnvironment, recipeCookbookCacheDeletePurgePlan))
                recipeCookbookEntityPurgeDomainIdentifiers.append(contentsOf: RecipeCookbookEntityCatalog.purgeDomainIdentifiers(
                    accountID: queueAccountID,
                    environment: queueEnvironment,
                    plan: recipeCookbookCacheDeletePurgePlan
                ))
            }
            let currentShoppingIdentifiers = Array(shoppingEntityPurgeIdentifiers[currentShoppingRequestStart...])
            let currentShoppingDomainIdentifiers = Array(shoppingEntityPurgeDomainIdentifiers[currentShoppingDomainRequestStart...])
            if !currentShoppingIdentifiers.isEmpty || !currentShoppingDomainIdentifiers.isEmpty {
                shoppingEntityPurgeRequests.append(NativeShoppingEntityIndexPurgeRequest(
                    identifiers: Self.uniquePreservingOrder(currentShoppingIdentifiers),
                    domainIdentifiers: Self.uniquePreservingOrder(currentShoppingDomainIdentifiers),
                    accountID: queueAccountID,
                    environment: queueEnvironment
                ))
            }
            let currentSpoonIdentifiers = Array(spoonEntityPurgeIdentifiers[currentSpoonRequestStart...])
            let currentSpoonDomainIdentifiers = Array(spoonEntityPurgeDomainIdentifiers[currentSpoonDomainRequestStart...])
            if !currentSpoonIdentifiers.isEmpty || !currentSpoonDomainIdentifiers.isEmpty {
                spoonEntityPurgeRequests.append(NativeSpoonEntityIndexPurgeRequest(
                    identifiers: Self.uniquePreservingOrder(currentSpoonIdentifiers),
                    domainIdentifiers: Self.uniquePreservingOrder(currentSpoonDomainIdentifiers),
                    accountID: queueAccountID,
                    environment: queueEnvironment
                ))
            }
            let currentChefProfileIdentifiers = Array(chefProfileEntityPurgeIdentifiers[currentChefProfileRequestStart...])
            let currentChefProfileDomainIdentifiers = Array(chefProfileEntityPurgeDomainIdentifiers[currentChefProfileDomainRequestStart...])
            if !currentChefProfileIdentifiers.isEmpty || !currentChefProfileDomainIdentifiers.isEmpty {
                chefProfileEntityPurgeRequests.append(NativeChefProfileEntityIndexPurgeRequest(
                    identifiers: Self.uniquePreservingOrder(currentChefProfileIdentifiers),
                    domainIdentifiers: Self.uniquePreservingOrder(currentChefProfileDomainIdentifiers),
                    accountID: queueAccountID,
                    environment: queueEnvironment
                ))
            }
            let currentRecipeCookbookIdentifiers = Array(recipeCookbookEntityPurgeIdentifiers[currentRecipeCookbookRequestStart...])
            let currentRecipeCookbookDomainIdentifiers = Array(recipeCookbookEntityPurgeDomainIdentifiers[currentRecipeCookbookDomainRequestStart...])
            if !currentRecipeCookbookIdentifiers.isEmpty || !currentRecipeCookbookDomainIdentifiers.isEmpty {
                recipeCookbookEntityPurgeRequests.append(NativeRecipeCookbookEntityIndexPurgeRequest(
                    identifiers: Self.uniquePreservingOrder(currentRecipeCookbookIdentifiers),
                    domainIdentifiers: Self.uniquePreservingOrder(currentRecipeCookbookDomainIdentifiers),
                    accountID: queueAccountID,
                    environment: queueEnvironment
                ))
            }
        }
        shoppingEntityPurgeIdentifiers = Self.uniquePreservingOrder(shoppingEntityPurgeIdentifiers)
        shoppingEntityPurgeDomainIdentifiers = Self.uniquePreservingOrder(shoppingEntityPurgeDomainIdentifiers)
        spoonEntityPurgeIdentifiers = Self.uniquePreservingOrder(spoonEntityPurgeIdentifiers)
        spoonEntityPurgeDomainIdentifiers = Self.uniquePreservingOrder(spoonEntityPurgeDomainIdentifiers)
        chefProfileEntityPurgeIdentifiers = Self.uniquePreservingOrder(chefProfileEntityPurgeIdentifiers)
        chefProfileEntityPurgeDomainIdentifiers = Self.uniquePreservingOrder(chefProfileEntityPurgeDomainIdentifiers)
        recipeCookbookEntityPurgeIdentifiers = Self.uniquePreservingOrder(recipeCookbookEntityPurgeIdentifiers)
        recipeCookbookEntityPurgeDomainIdentifiers = Self.uniquePreservingOrder(recipeCookbookEntityPurgeDomainIdentifiers)

        var report = NativeSyncReport(
            trigger: trigger,
            bootstrapCursor: bootstrapCursor,
            accountID: bootstrapAccountID,
            environment: bootstrapEnvironment,
            shoppingEntityPurgeIdentifiers: shoppingEntityPurgeIdentifiers,
            shoppingEntityPurgeDomainIdentifiers: shoppingEntityPurgeDomainIdentifiers,
            shoppingEntityPurgeRequests: shoppingEntityPurgeRequests,
            spoonEntityPurgeIdentifiers: spoonEntityPurgeIdentifiers,
            spoonEntityPurgeDomainIdentifiers: spoonEntityPurgeDomainIdentifiers,
            spoonEntityPurgeRequests: spoonEntityPurgeRequests,
            captureDraftEntityPurgeIdentifiers: captureDraftEntityPurgeIdentifiers,
            captureDraftEntityPurgeDomainIdentifiers: captureDraftEntityPurgeDomainIdentifiers,
            captureDraftEntityPurgeRequests: captureDraftEntityPurgeRequests,
            chefProfileEntityPurgeIdentifiers: chefProfileEntityPurgeIdentifiers,
            chefProfileEntityPurgeDomainIdentifiers: chefProfileEntityPurgeDomainIdentifiers,
            chefProfileEntityPurgeRequests: chefProfileEntityPurgeRequests,
            recipeCookbookEntityPurgeIdentifiers: recipeCookbookEntityPurgeIdentifiers,
            recipeCookbookEntityPurgeDomainIdentifiers: recipeCookbookEntityPurgeDomainIdentifiers,
            recipeCookbookEntityPurgeRequests: recipeCookbookEntityPurgeRequests,
            drainedClientMutationIDs: drainedClientMutationIDs,
            drainedMutations: drainedMutations,
            planShopAnswers: planShopAnswers,
            conflicts: conflicts,
            blockers: blockers,
            pausedReason: pausedReason,
            retryAfterSeconds: retryAfterSeconds
        )
        report.isWritten = savedDrain.isWritten
        report.isHeldForSpace = isHeldForSpace
        return report
    }

    private func applyBootstrap(
        configuration: APIClientConfiguration,
        trigger: NativeCacheRevalidationTrigger,
        startingCursor: PaginationCursor?,
        previousCheckpoint: NativeSyncCheckpoint?,
        scope: NativeSyncExecutionScope
    ) async throws -> NativeSyncBootstrapApplication {
        func applyBootstrapPages(
            startingCursor: PaginationCursor?,
            previousCheckpoint: NativeSyncCheckpoint?
        ) async throws -> NativeSyncBootstrapApplication {
            var application = NativeSyncBootstrapApplication()
            var cursor = startingCursor
            var seenCursors = Set<String>()
            if let cursor {
                seenCursors.insert(cursor.rawValue)
            }

            var page = 0
            var shouldContinue = true
            do {
                while shouldContinue {
                    page += 1
                    let bootstrapRequest = try NativeSyncBootstrapRequest.defaultRequest(cursor: cursor)
                        .urlRequest(configuration: configuration)
                    readDiagnostics.recordSyncStarted()
                    let bootstrapResult = try await transport.bootstrap(request: bootstrapRequest, configuration: configuration)

                    switch bootstrapResult {
                    case .success(let cursor, let tombstones):
                        application.recordLegacy(cursor: cursor, tombstones: tombstones)
                        for tombstone in tombstones {
                            try await store.appendTombstone(tombstone)
                        }
                        if let cursor {
                            let checkpoint = try NativeSyncCheckpoint(
                                globalCursor: cursor,
                                shoppingCursor: previousCheckpoint?.shoppingCursor,
                                updatedAt: NativeSyncClockFormatting.isoString(clock())
                            )
                            try await store.saveCheckpoint(checkpoint)
                        }
                        NativeSyncTelemetry.bootstrapCompleted(trigger: trigger, application: application)
                        return application
                    case .syncData(let syncData):
                        let scopedSyncData = syncData.scoped(to: scope.environment)
                        readDiagnostics.recordSyncDecoded(syncData, applied: scopedSyncData, scope: scope)
                        let applyResult = try await store.apply(syncData: scopedSyncData, validatedAt: clock())
                        readDiagnostics.recordSyncApplied(applyResult)
                        application.recordPage(syncData: scopedSyncData, applyResult: applyResult)
                        NativeSyncTelemetry.bootstrapPageApplied(
                            trigger: trigger,
                            page: page,
                            syncData: scopedSyncData,
                            applyResult: applyResult
                        )

                        if !scopedSyncData.hasMore {
                            shouldContinue = false
                            continue
                        }

                        guard let nextCursor = scopedSyncData.nextCursor else {
                            throw NativeSyncBootstrapPagingError.missingNextCursor(page: page)
                        }

                        guard seenCursors.insert(nextCursor.rawValue).inserted else {
                            throw NativeSyncBootstrapPagingError.repeatedCursor(nextCursor.rawValue, page: page)
                        }

                        cursor = nextCursor
                    }
                }
                NativeSyncTelemetry.bootstrapCompleted(trigger: trigger, application: application)
                return application
            } catch {
                readDiagnostics.recordSyncFailed(error)
                throw NativeSyncBootstrapAttemptFailure(page: max(page, 1), underlying: error)
            }
        }

        NativeSyncTelemetry.bootstrapStarted(trigger: trigger, cursor: startingCursor, scope: scope)

        do {
            return try await applyBootstrapPages(
                startingCursor: startingCursor,
                previousCheckpoint: previousCheckpoint
            )
        } catch let failure as NativeSyncBootstrapAttemptFailure {
            if Self.shouldRetryWithoutStoredCursor(failure.underlying, startingCursor: startingCursor, page: failure.page) {
                NativeSyncTelemetry.bootstrapCursorReset(trigger: trigger, error: failure.underlying)
                try await store.clearCheckpoint()
                NativeSyncTelemetry.bootstrapStarted(trigger: trigger, cursor: nil, scope: scope)
                do {
                    return try await applyBootstrapPages(
                        startingCursor: nil,
                        previousCheckpoint: nil
                    )
                } catch let retryFailure as NativeSyncBootstrapAttemptFailure {
                    NativeSyncTelemetry.bootstrapFailed(trigger: trigger, page: retryFailure.page, error: retryFailure.underlying)
                    throw retryFailure.underlying
                }
            }

            NativeSyncTelemetry.bootstrapFailed(trigger: trigger, page: failure.page, error: failure.underlying)
            throw failure.underlying
        }
    }

    private static func shouldRetryWithoutStoredCursor(
        _ error: Error,
        startingCursor: PaginationCursor?,
        page: Int
    ) -> Bool {
        guard page == 1,
              startingCursor != nil,
              let transportError = error as? APITransportError else {
            return false
        }
        return transportError.statusCode == 400 && transportError.apiError?.code == "invalid_cursor"
    }

    private static func shortestRetryDelay(_ current: Int?, _ candidate: Int) -> Int {
        guard let current else {
            return candidate
        }

        return min(current, candidate)
    }

    private static func shoppingEntityAccountScopePurgePlan(
        previousSnapshot: NativeSyncSnapshot,
        nextAccountID: String?,
        nextEnvironment: NativeCacheEnvironment?
    ) -> (accountID: String, environment: NativeCacheEnvironment, plan: ShoppingEntityIndexPurgePlan)? {
        guard let previousAccountID = previousSnapshot.accountID,
              let previousEnvironment = previousSnapshot.environment,
              let nextAccountID,
              let nextEnvironment,
              (previousAccountID != nextAccountID || previousEnvironment != nextEnvironment) else {
            return nil
        }

        let shoppingItemIDs = previousSnapshot.cachedRecords.compactMap { record in
            record.kind == .shoppingItem ? record.resourceID : nil
        }
        return (
            accountID: previousAccountID,
            environment: previousEnvironment,
            plan: ShoppingEntityIndexPurgePlan.accountScopePurge(
                accountID: previousAccountID,
                environment: previousEnvironment,
                shoppingItemIDs: shoppingItemIDs
            )
        )
    }

    private static func spoonEntityAccountScopePurgePlan(
        previousSnapshot: NativeSyncSnapshot,
        nextAccountID: String?,
        nextEnvironment: NativeCacheEnvironment?
    ) -> (accountID: String, environment: NativeCacheEnvironment, plan: SpoonEntityIndexPurgePlan)? {
        guard let previousAccountID = previousSnapshot.accountID,
              let previousEnvironment = previousSnapshot.environment,
              let nextAccountID,
              let nextEnvironment,
              (previousAccountID != nextAccountID || previousEnvironment != nextEnvironment) else {
            return nil
        }

        let spoonIDs = previousSnapshot.cachedRecords.flatMap { record -> [String] in
            if record.kind == .spoon {
                return [record.resourceID]
            }
            guard record.kind == .recipe,
                  let recipe = try? JSONDecoder().decode(Recipe.self, from: JSONEncoder().encode(record.payload)) else {
                return []
            }
            return recipe.recentSpoons.map(\.id)
        }
        return (
            accountID: previousAccountID,
            environment: previousEnvironment,
            plan: SpoonEntityIndexPurgePlan.accountScopePurge(
                accountID: previousAccountID,
                environment: previousEnvironment,
                spoonIDs: uniquePreservingOrder(spoonIDs)
            )
        )
    }

    private static func recipeCookbookEntityAccountScopePurgePlan(
        previousSnapshot: NativeSyncSnapshot,
        nextAccountID: String?,
        nextEnvironment: NativeCacheEnvironment?
    ) -> (accountID: String, environment: NativeCacheEnvironment, plan: RecipeCookbookEntityIndexPurgePlan)? {
        guard let previousAccountID = previousSnapshot.accountID,
              let previousEnvironment = previousSnapshot.environment,
              let nextAccountID,
              let nextEnvironment,
              (previousAccountID != nextAccountID || previousEnvironment != nextEnvironment) else {
            return nil
        }

        let recipeIDs = previousSnapshot.cachedRecords.compactMap { record in
            record.kind == .recipe ? record.resourceID : nil
        }
        let cookbookIDs = previousSnapshot.cachedRecords.compactMap { record in
            record.kind == .cookbook ? record.resourceID : nil
        }
        return (
            accountID: previousAccountID,
            environment: previousEnvironment,
            plan: RecipeCookbookEntityIndexPurgePlan.accountScopePurge(
                accountID: previousAccountID,
                environment: previousEnvironment,
                recipeIDs: recipeIDs,
                cookbookIDs: cookbookIDs
            )
        )
    }

    private static func uniquePreservingOrder(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.filter { seen.insert($0).inserted }
    }

    private static func optimisticRevision(for drainedMutations: [NativeQueuedMutation]) -> NativeServerRevision? {
        drainedMutations.first.map { .optimistic($0.clientMutationID) }
    }

    /// The cache changes for edits the server accepted: recipes, shopping items, cookbooks, the meal plan and shared lists.
    static func drainedCachePatch(
        drainedMutations: [NativeQueuedMutation],
        snapshot: NativeSyncSnapshot,
        accountID: String?
    ) throws -> (upserting: [NativeSyncCachedRecord], deletingCacheKeys: Set<String>) {
        var cachePatch: (upserting: [NativeSyncCachedRecord], deletingCacheKeys: Set<String>) = ([], [])
        // A queue can drain before any account is known (a fresh install whose bootstrap named none). The server
        // already has these edits; the next bootstrap brings them into the cache, so skip the optimistic patch.
        guard !drainedMutations.isEmpty else {
            return cachePatch
        }
        guard let accountID else {
            NativeSyncTelemetry.drainCachePatchSkipped(reason: "no_account", mutations: drainedMutations.count)
            return cachePatch
        }
        let kitchenMutations = drainedMutations.filter { $0.mutatesRecipeCache || $0.mutatesCookbookCache }
        if !kitchenMutations.isEmpty {
            let kitchenPatch = try drainedKitchenCachePatch(drainedMutations: kitchenMutations, snapshot: snapshot, accountID: accountID)
            cachePatch.upserting.append(contentsOf: kitchenPatch.upserting)
            cachePatch.deletingCacheKeys.formUnion(kitchenPatch.deletingCacheKeys)
        }
        let shoppingMutations = drainedMutations.filter(\.mutatesShoppingCache)
        if !shoppingMutations.isEmpty {
            let shoppingPatch = try drainedShoppingCachePatch(drainedMutations: shoppingMutations, snapshot: snapshot, accountID: accountID)
            cachePatch.upserting.append(contentsOf: shoppingPatch.upserting)
            cachePatch.deletingCacheKeys.formUnion(shoppingPatch.deletingCacheKeys)
        }
        if let mealPlan = try MealPlanSync.cachedRecord(applyingSent: drainedMutations, in: snapshot) {
            cachePatch.upserting.append(mealPlan)
        }
        if let saved = snapshot.savedRecipes {
            // A recipe created or renamed in this same drain is only right in the patch, so the patch's copies come first.
            let known = (cachePatch.upserting + snapshot.cachedRecords).filter { $0.kind == .recipe }.compactMap { try? $0.payload.decoded(Recipe.self) }
            let changed = saved.applying(drainedMutations, known: known)
            if changed != saved {
                cachePatch.upserting.append(try .savedRecipes(changed))
            }
        }
        let organizerMutations = drainedMutations.filter(\.mutatesOrganizersCache)
        if !organizerMutations.isEmpty, let organizers = KitchenOrganizers.cached(in: snapshot.cachedRecords) {
            cachePatch.upserting.append(try organizers.applying(organizerMutations).cachedRecord())
        }
        return cachePatch
    }

    /// Recipes and cookbooks change together: filing a recipe changes the cookbook's list and the recipe's own.
    private static func drainedKitchenCachePatch(
        drainedMutations: [NativeQueuedMutation],
        snapshot: NativeSyncSnapshot,
        accountID: String
    ) throws -> (upserting: [NativeSyncCachedRecord], deletingCacheKeys: Set<String>) {
        let cachedRecipes = snapshot.cachedRecords
            .filter { $0.kind == .recipe }
            .compactMap { try? $0.payload.decoded(Recipe.self) }
        let cachedCookbooks = snapshot.cachedRecords
            .filter { $0.kind == .cookbook }
            .compactMap { try? $0.payload.decoded(Cookbook.self) }
        let updated = drainedMutations.applyingOptimistically(
            toRecipes: cachedRecipes,
            cookbooks: cachedCookbooks,
            saved: snapshot.savedRecipes,
            fallbackChef: cachedRecipes.first?.chef ?? cachedCookbooks.first?.chef ?? ChefSummary(id: accountID, username: "Spoonjoy")
        )
        let deletedRecipeKeys = Set(cachedRecipes.map(\.id)).subtracting(updated.recipes.map(\.id)).map { "\(NativeSyncEntryKind.recipe.rawValue):\($0)" }
        let deletedCookbookKeys = Set(cachedCookbooks.map(\.id)).subtracting(updated.cookbooks.map(\.id)).map { "\(NativeSyncEntryKind.cookbook.rawValue):\($0)" }
        let deletedSpoonKeys = drainedMutations.compactMap { mutation -> String? in
            guard mutation.queueableKind == .spoonDelete,
                  let spoonID = mutation.optimisticSpoonID else {
                return nil
            }
            return "\(NativeSyncEntryKind.spoon.rawValue):\(spoonID)"
        }
        let revision = optimisticRevision(for: drainedMutations)
        let recipeRecords = try updated.recipes.filter { !cachedRecipes.contains($0) }.map { recipe in
            NativeSyncCachedRecord(kind: .recipe, resourceID: recipe.id, payload: try JSONValue.encoded(recipe), serverRevision: revision)
        }
        let cookbookRecords = try updated.cookbooks.filter { !cachedCookbooks.contains($0) }.map { cookbook in
            NativeSyncCachedRecord(kind: .cookbook, resourceID: cookbook.id, payload: try JSONValue.encoded(cookbook), serverRevision: revision)
        }
        return (recipeRecords + cookbookRecords, Set(deletedRecipeKeys + deletedCookbookKeys + deletedSpoonKeys))
    }

    static func drainedShoppingCachePatch(
        drainedMutations: [NativeQueuedMutation],
        snapshot: NativeSyncSnapshot,
        accountID: String
    ) throws -> (upserting: [NativeSyncCachedRecord], deletingCacheKeys: Set<String>) {
        let drainedMutations = drainedMutations.filter { !$0.isRepeatedShoppingChange }
        guard let firstMutation = drainedMutations.first else {
            NativeSyncTelemetry.drainCachePatchSkipped(reason: "no_shopping_mutations", mutations: 0)
            return ([], [])
        }
        let cachedItems = snapshot.cachedRecords
            .filter { $0.kind == .shoppingItem }
            .compactMap { try? $0.payload.decoded(ShoppingListItem.self) }
        let cachedRecipes = snapshot.cachedRecords
            .filter { $0.kind == .recipe }
            .compactMap { try? $0.payload.decoded(Recipe.self) }
        let fallbackChef = cachedRecipes.first?.chef ?? ChefSummary(id: accountID, username: "Spoonjoy")
        let baseShoppingList: ShoppingListState? = cachedItems.isEmpty
            ? nil
            : ShoppingListState(
                id: "native-shopping-list",
                chef: fallbackChef,
                items: cachedItems,
                nextCursor: snapshot.checkpoint?.shoppingCursor?.rawValue ?? "",
                updatedAt: snapshot.checkpoint?.updatedAt ?? firstMutation.createdAt
            )
        let updated = drainedMutations.reduce(baseShoppingList) { shoppingList, mutation in
            mutation.keepingNewerShoppingItems(cached: cachedItems, tombstones: snapshot.tombstones).applyingOptimisticShoppingMutation(
                to: shoppingList,
                recipes: cachedRecipes,
                fallbackChef: fallbackChef,
                now: mutation.createdAt
            )
        }
        guard let updatedShoppingList = updated else {
            return ([], [])
        }

        let receiptItems = updatedShoppingList.receiptItems
        let receiptItemIDs = Set(receiptItems.map(\.id))
        let deletedCacheKeys = Set(cachedItems.map(\.id).filter { !receiptItemIDs.contains($0) }.map { "\(NativeSyncEntryKind.shoppingItem.rawValue):\($0)" })
        let upserts = try receiptItems.map { item in
            NativeSyncCachedRecord(
                kind: .shoppingItem,
                resourceID: item.id,
                payload: try JSONValue.encoded(item),
                serverRevision: optimisticRevision(for: drainedMutations)
            )
        }
        return (upserts, deletedCacheKeys)
    }

    private static func reusableCheckpoint(
        from snapshot: NativeSyncSnapshot,
        scope: NativeSyncExecutionScope
    ) -> NativeSyncCheckpoint? {
        guard canReuseStoredState(snapshot, scope: scope) else {
            return nil
        }
        return snapshot.checkpoint
    }

    private func downloadedRecipe(changedBy mutation: NativeQueuedMutation, isAtLeast version: String?) async -> Bool {
        guard let version, let recipeID = mutation.recipeID,
              let recipe = try? await store.cachedRecord(kind: .recipe, resourceID: recipeID)?.payload.decoded(Recipe.self) else {
            return false
        }
        return recipe.updatedAt >= version
    }

    /// Sends `mutation` and says what was sent last. A recipe edit that goes on top of a newer version is saved that way,
    /// then sent once more. If the recipe changes again between the two, a clash is held and anything else waits for the
    /// next sync. Nil when the cook settled or discarded the edit before it could be sent again.
    private func send(
        _ mutation: NativeQueuedMutation,
        configuration: APIClientConfiguration,
        queueAccountID: String?,
        queueEnvironment: NativeCacheEnvironment?
    ) async throws -> (NativeQueuedMutation, NativeSyncMutationResult)? {
        if !mutation.missingStagedMediaStageIDs.isEmpty {
            // The photo was removed from this device after the edit was queued; sending would upload nothing.
            return (mutation, .conflict(kind: .validation, serverRevision: nil, message: NativeQueuedMutation.missingStagedPhotoMessage))
        }
        do {
            let result = try await transport.send(mutation, configuration: configuration)
            guard case .retry(_, _, let edit?, let whole) = result else {
                return (mutation, result)
            }
            let resend = mutation.replacingRecipeEdit(edit)
            let saved = try await store.updateQueue(accountID: queueAccountID, environment: queueEnvironment) { snapshot in
                NativeQueueUpdate(queue: snapshot.queue.replacing(resend))
            }.queue
            guard saved.mutations.contains(where: { $0.clientMutationID == resend.clientMutationID }) else {
                return nil
            }
            let answer = try await transport.send(resend, configuration: configuration)
            if case .success(let revision, let idRemaps, _, _, nil, let savedAt, _) = answer {
                return (resend, .success(serverRevision: revision, idRemaps: idRemaps, saved: whole, savedAt: savedAt))
            }
            return (resend, answer)
        } catch is RecipeCoverImageNormalizationError {
            return (mutation, .conflict(
                kind: .validation,
                serverRevision: nil,
                message: "Queued cover photo is unreadable. Choose the photo again."
            ))
        }
    }

    /// The queue after a drain, built from the queue as it is when the drain finishes. An edit the drain loaded is
    /// replaced by its unsent form, or dropped if it was sent or was discarded meanwhile. An edit queued or settled while
    /// the drain ran is kept in place, with local ids the drain resolved replaced by server ids.
    static func queueAfterDrain(
        current: NativeMutationQueue,
        loadedClientMutationIDs: Set<String>,
        unsent: [NativeQueuedMutation],
        idReplacements: [String: String]
    ) throws -> NativeMutationQueue {
        let unsentByID = Dictionary(uniqueKeysWithValues: unsent.map { ($0.clientMutationID, $0) })
        return try NativeMutationQueue(mutations: current.mutations.compactMap { mutation in
            guard loadedClientMutationIDs.contains(mutation.clientMutationID) else {
                return mutation.replacingResourceIDs(idReplacements)
            }
            return unsentByID[mutation.clientMutationID]
        })
    }

    private static func canReuseStoredState(
        _ snapshot: NativeSyncSnapshot,
        scope: NativeSyncExecutionScope
    ) -> Bool {
        guard let expectedAccountID = scope.expectedAccountID,
              let expectedEnvironment = scope.environment else {
            return false
        }
        return snapshot.accountID == expectedAccountID && snapshot.environment == expectedEnvironment
    }
}

private extension NativeQueuedMutation {
    func retryDelayRemaining(at date: Date) -> Int? {
        guard let nextRetryAt,
              let scheduled = NativeSyncClockFormatting.date(from: nextRetryAt) else {
            return nil
        }

        let remaining = scheduled.timeIntervalSince(date)
        guard remaining > 0 else {
            return nil
        }

        return Int(ceil(remaining))
    }

    func tombstone(token: String, at date: Date) -> NativeSyncTombstone {
        let timestamp = NativeSyncClockFormatting.isoString(date)
        return NativeSyncTombstone(
            resourceType: tombstoneResourceType,
            resourceID: token,
            parentResourceID: stringValue("recipeId") ?? stringValue("cookbookId"),
            title: nil,
            deletedAt: timestamp,
            updatedAt: timestamp
        )
    }

    var tombstoneResourceType: NativeSyncResourceType {
        switch queueableKind {
        case .recipeDelete:
            .recipe
        case .cookbookDelete:
            .cookbook
        case .spoonDelete:
            .spoon
        case .shoppingDeleteItem, .shoppingClearCompleted, .shoppingClearAll:
            .shoppingItem
        default:
            .recipe
        }
    }
}

private extension ShoppingListState {
    /// Puts the server's copies of the items an add made or changed in place of this device's own.
    func replacingItems(addedBy clientMutationID: String, with serverItems: [ShoppingListItem]) -> ShoppingListState {
        let localID = "item_local_\(clientMutationID)"
        return ShoppingListState(
            id: id,
            chef: chef,
            items: items.filter { item in
                item.id != localID && !item.id.hasPrefix("\(localID)-ingredient-") && !serverItems.contains { $0.id == item.id }
            } + serverItems,
            nextCursor: nextCursor,
            updatedAt: updatedAt
        )
    }

    func replacingShoppingItemID(_ localID: String, with serverID: String?) -> ShoppingListState {
        guard let serverID,
              !serverID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              serverID != localID else {
            return self
        }

        return ShoppingListState(
            id: id,
            chef: chef,
            items: items.map { item in
                item.id == localID ? item.replacingShoppingItemID(serverID) : item
            },
            nextCursor: nextCursor,
            updatedAt: updatedAt
        )
    }
}

private extension ShoppingListItem {
    func replacingShoppingItemID(_ itemID: String) -> ShoppingListItem {
        ShoppingListItem(
            id: itemID,
            name: name,
            quantity: quantity,
            unit: unit,
            checked: checked,
            checkedAt: checkedAt,
            deletedAt: deletedAt,
            categoryKey: categoryKey,
            iconKey: iconKey,
            sortIndex: sortIndex,
            updatedAt: updatedAt
        )
    }
}

enum NativeSyncClockFormatting {
    static func isoString(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

    static func date(from string: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let fractionalDate = formatter.date(from: string)
        if fractionalDate == nil {
            formatter.formatOptions = [.withInternetDateTime]
            return formatter.date(from: string)
        }

        return fractionalDate
    }
}

private extension JSONValue {
    /// Whether a string in this value names a local id ending in `marker`, either exactly or followed by a `-` suffix.
    func containsLocalIDMarker(_ marker: String) -> Bool {
        switch self {
        case .string(let string):
            var searchRange = string.startIndex..<string.endIndex
            while let found = string.range(of: marker, range: searchRange) {
                if found.upperBound == string.endIndex || string[found.upperBound] == "-" {
                    return true
                }
                searchRange = found.upperBound..<string.endIndex
            }
            return false
        case .array(let values):
            return values.contains { $0.containsLocalIDMarker(marker) }
        case .object(let object):
            return object.values.contains { $0.containsLocalIDMarker(marker) }
        default:
            return false
        }
    }
}

// MARK: - Saved

extension NativeQueuedMutation {
    /// Where a save keeps what a list shows of the recipe. It stays on this device: the request leaves it out.
    static let recipeSummaryKey = "recipeSummary"

    /// Nil once the server has named a recipe made on this device: this copy still has its first id.
    var savedRecipeSummary: RecipeSummary? {
        (try? values[Self.recipeSummaryKey]?.decoded(RecipeSummary.self)).flatMap { $0.id == recipeID ? $0 : nil }
    }

    var cookbookID: String? {
        stringValue("cookbookId")
    }
}

extension NativeSyncCachedRecord {
    private static let savedRecipesID = "me"

    static func savedRecipes(_ saved: SavedRecipes) throws -> NativeSyncCachedRecord {
        NativeSyncCachedRecord(kind: .savedRecipes, resourceID: savedRecipesID, payload: try JSONValue.encoded(saved), serverRevision: nil)
    }

    /// Kept in the list's place when the server answers that it has no Saved, until one sends a list.
    static let noSavedRecipesOnServer = NativeSyncCachedRecord(
        kind: .savedRecipes,
        resourceID: savedRecipesID,
        payload: .object(["unavailable": .bool(true)]),
        serverRevision: nil
    )
}

extension NativeSyncSnapshot {
    /// The cook's Saved as this device last had it, or nil when the server has never sent it.
    var savedRecipes: SavedRecipes? {
        try? cachedRecords.first { $0.kind == .savedRecipes }?.payload.decoded(SavedRecipes.self)
    }

    /// The server answered that it has no Saved, so the cook's cookbooks are all there is.
    var serverHasNoSavedRecipes: Bool {
        cachedRecords.first { $0.kind == .savedRecipes }?.payload == NativeSyncCachedRecord.noSavedRecipesOnServer.payload
    }
}

// MARK: - Tags, categories and tools

public extension NativeQueuedMutation {
    internal static let organizerChangeKey = "organizerChange"

    static func recipeOrganize(recipeID: String, clientMutationID: String, change: RecipeOrganizerChange, createdAt: String) throws -> NativeQueuedMutation {
        NativeQueuedMutation(clientMutationID: clientMutationID, createdAt: createdAt, queueableKind: .recipeOrganize, values: [
            "recipeId": .string(recipeID),
            organizerChangeKey: try JSONValue.encoded(change)
        ])
    }

    /// What this change files the recipe under, for a change to a recipe's tags, categories and tools.
    var organizerChange: RecipeOrganizerChange? {
        guard queueableKind == .recipeOrganize else {
            return nil
        }
        return values[Self.organizerChangeKey].flatMap { try? $0.decoded(RecipeOrganizerChange.self) }
    }

    internal static let unreadableMessage = "This change can't be read. Discard it, then organize the recipe again."

    /// What holds a change to a recipe's tags, categories and tools that this build can't read, as after going back to an
    /// older build. It needs no server to tell, so its recipe offers Discard without a connection too.
    internal var unreadableConflict: NativeSyncConflict? {
        guard queueableKind == .recipeOrganize, organizerChange == nil else {
            return nil
        }
        return NativeSyncConflict(clientMutationID: clientMutationID, kind: .validation, serverRevision: nil, message: Self.unreadableMessage)
    }
}

// MARK: - Recipe edits

extension NativeQueuedMutation {
    /// Where a recipe edit keeps the value each changed field had when the edit was made. It stays on this
    /// device: the request leaves it out.
    static let recipeEditBaseKey = "editBase"
    /// Where a recipe edit keeps the names of the fields that give way. It stays on this device too.
    static let recipeEditGivesWayKey = "editGivesWay"

    /// The recipe edit this mutation sends, for a recipe update.
    public var recipeEdit: NativeRecipeEdit? {
        guard queueableKind == .recipeUpdate else {
            return nil
        }
        let base: [String: JSONValue]
        if case .object(let object)? = values[Self.recipeEditBaseKey] {
            base = object
        } else {
            base = [:]
        }
        let givesWay: [JSONValue]
        if case .array(let fields)? = values[Self.recipeEditGivesWayKey] {
            givesWay = fields
        } else {
            givesWay = []
        }
        return NativeRecipeEdit(
            changes: NativeRecipeEditField.allCases.compactMap { field in
                guard containsValue(field.rawValue) else {
                    return nil
                }
                return NativeRecipeFieldChange(
                    field: field,
                    value: optionalStringValue(field.rawValue),
                    base: base[field.rawValue].map { _ in NativeRecipeFieldBase(optionalStringValue(field.rawValue, in: base)) },
                    givesWay: givesWay.contains(.string(field.rawValue))
                )
            },
            expectedUpdatedAt: stringValue("expectedUpdatedAt")
        )
    }

    /// `mutations` with `held` replaced by the edit the cook settled on. That is a new edit with its own change ID: the
    /// server may already have taken `held`, or still be answering it, and it takes one change ID for one edit only. If
    /// `held` has just left the queue, the server has it: only a saved version the cook chose is left to send, and goes
    /// first, where `held` was.
    static func settlingRecipeEdit(
        _ held: NativeQueuedMutation,
        of recipeID: String,
        with resolved: NativeRecipeEdit,
        clientMutationID: String,
        in mutations: [NativeQueuedMutation]
    ) -> [NativeQueuedMutation] {
        let place = mutations.firstIndex { $0.clientMutationID == held.clientMutationID }
        let left = place == nil
            ? NativeRecipeEdit(changes: resolved.changes.filter(\.givesWay), expectedUpdatedAt: resolved.expectedUpdatedAt)
            : resolved
        var settled = mutations.filter { $0.clientMutationID != held.clientMutationID }
        if !left.isEmpty {
            settled.insert(.recipeUpdate(recipeID: recipeID, clientMutationID: clientMutationID, edit: left, createdAt: held.createdAt), at: place ?? 0)
        }
        return settled
    }

    /// This recipe update with `edit` in place of the edit it sends, keeping its identity, its place in
    /// the queue and the question a held edit asks.
    public func replacingRecipeEdit(_ edit: NativeRecipeEdit) -> NativeQueuedMutation {
        var kept = values
        for key in NativeRecipeEditField.allCases.map(\.rawValue) + ["expectedUpdatedAt", Self.recipeEditBaseKey, Self.recipeEditGivesWayKey] {
            kept[key] = nil
        }
        return NativeQueuedMutation(
            id: id,
            clientMutationID: clientMutationID,
            createdAt: createdAt,
            payloadSchemaVersion: payloadSchemaVersion,
            retryCount: retryCount,
            nextRetryAt: nextRetryAt,
            lastError: lastError,
            refusal: refusal,
            mayBeOnServer: mayBeOnServer,
            conflict: conflict,
            queueableKind: queueableKind,
            values: Self.recipeEditValues(edit, into: kept),
            media: media
        )
    }

    static func recipeEditValues(_ edit: NativeRecipeEdit, into values: [String: JSONValue]) -> [String: JSONValue] {
        var values = values
        var base: [String: JSONValue] = [:]
        for change in edit.changes {
            values[change.field.rawValue] = stringOrNull(change.value)
            if let changeBase = change.base {
                base[change.field.rawValue] = stringOrNull(changeBase.value)
            }
        }
        if let expectedUpdatedAt = edit.expectedUpdatedAt {
            values["expectedUpdatedAt"] = .string(expectedUpdatedAt)
        }
        values[Self.recipeEditBaseKey] = .object(base)
        let givesWay = edit.changes.filter(\.givesWay).map { JSONValue.string($0.field.rawValue) }
        if !givesWay.isEmpty {
            values[Self.recipeEditGivesWayKey] = .array(givesWay)
        }
        return values
    }
}

// MARK: - Meal plan changes

extension NativeQueuedMutation {
    static let planShopDependencyKey = "plan:shop"
    private static let localPlanEntryPrefix = "plan_local_"

    /// Plans a recipe. Its title and picture are only for showing the meal until the server answers.
    public static func planAddEntry(
        cooking recipe: MealPlanRecipe,
        id recipeID: String,
        scaleFactor: Double,
        on date: MealPlanDay,
        _ mealType: MealType,
        clientMutationID: String,
        createdAt: String
    ) -> NativeQueuedMutation {
        NativeQueuedMutation(clientMutationID: clientMutationID, createdAt: createdAt, queueableKind: .planAddEntry, values: [
            "kind": .string(MealPlanEntry.Kind.recipe.rawValue),
            "date": .string(date.text),
            "mealType": .string(mealType.rawValue),
            "recipeId": .string(recipeID),
            "scaleFactor": .number(scaleFactor),
            "plannedRecipeTitle": .string(recipe.title),
            "plannedRecipeCover": stringOrNull(recipe.coverImageURL?.absoluteString)
        ])
    }

    /// Plans a note, such as eating out. Space around its text is taken off just as the server does, so its copy there
    /// reads the same.
    public static func planAddEntry(
        noting title: String,
        note: String,
        on date: MealPlanDay,
        _ mealType: MealType,
        clientMutationID: String,
        createdAt: String
    ) -> NativeQueuedMutation {
        NativeQueuedMutation(clientMutationID: clientMutationID, createdAt: createdAt, queueableKind: .planAddEntry, values: [
            "kind": .string(MealPlanEntry.Kind.note.rawValue),
            "date": .string(date.text),
            "mealType": .string(mealType.rawValue),
            "title": .string(title.trimmingCharacters(in: UnitConversion.javaScriptWhitespace)),
            "note": .string(note.trimmingCharacters(in: UnitConversion.javaScriptWhitespace))
        ])
    }

    /// Moves a meal to a day and type. It names no `baseVersion`: only the cook's own devices change this plan, so the
    /// last move sent is the one they want.
    public static func planMoveEntry(id: String, to date: MealPlanDay, _ mealType: MealType, clientMutationID: String, createdAt: String) -> NativeQueuedMutation {
        NativeQueuedMutation(clientMutationID: clientMutationID, createdAt: createdAt, queueableKind: .planMoveEntry, values: [
            "entryId": .string(id),
            "date": .string(date.text),
            "mealType": .string(mealType.rawValue)
        ])
    }

    public static func planRemoveEntry(id: String, clientMutationID: String, createdAt: String) -> NativeQueuedMutation {
        NativeQueuedMutation(clientMutationID: clientMutationID, createdAt: createdAt, queueableKind: .planRemoveEntry, values: ["entryId": .string(id)])
    }

    /// Puts the ingredients of the meals planned on `days` on the shopping list. The server takes a week at most, so
    /// later days are left out.
    public static func planShop(for days: MealPlanDays, clientMutationID: String, createdAt: String) -> NativeQueuedMutation {
        let last = min(days.to, days.from.adding(days: MealPlanRequests.longestShop - 1))
        return NativeQueuedMutation(clientMutationID: clientMutationID, createdAt: createdAt, queueableKind: .planShop, values: [
            "from": .string(days.from.text),
            "to": .string(last.text)
        ])
    }

    /// The id a planned meal has on this device until the server names it.
    public static func localPlanEntryID(addedBy clientMutationID: String) -> String {
        localPlanEntryPrefix + clientMutationID
    }

    /// The planned meal this change is about. Nil for shopping, and for anything that isn't about the plan.
    public var plannedEntryID: String? {
        queueableKind == .planAddEntry
            ? stringValue("serverEntryId") ?? Self.localPlanEntryID(addedBy: clientMutationID)
            : stringValue("entryId")
    }

    /// The days a queued `planShop` shops for.
    public var plannedShoppingDays: MealPlanDays? {
        guard let from = stringValue("from").flatMap({ MealPlanDay($0) }), let to = stringValue("to").flatMap({ MealPlanDay($0) }) else {
            return nil
        }
        return MealPlanDays(from: from, to: to)
    }

    /// A meal planned here that was never sent.
    var isNewMeal: Bool {
        queueableKind == .planAddEntry && refusal == nil && !mayBeOnServer
    }

    var mutatesMealPlan: Bool {
        [.planAddEntry, .planMoveEntry, .planRemoveEntry, .planShop].contains(queueableKind)
    }

    /// Whether this moves or removes a meal the server hasn't named: one planned on this device.
    var changesMealPlannedHere: Bool {
        queueableKind != .planAddEntry && plannedEntryID?.hasPrefix(Self.localPlanEntryPrefix) == true
    }

    /// Why the server refused this change to the plan, as its page shows it.
    var refusedConflict: NativeSyncConflict? {
        refusal.map { NativeSyncConflict(clientMutationID: clientMutationID, kind: .validation, serverRevision: nil, message: $0) }
    }

    /// Whether one of the `later` changes leaves nothing to say about the server refusing this one: a refused meal
    /// since removed, a refused move or removal of a meal since changed again, or refused shopping since asked for again.
    /// Items on a shared list go by the same rule.
    func isRefusalSettled(by later: [NativeQueuedMutation]) -> Bool {
        later.contains { change in
            change.dependencyKey == dependencyKey && (!makesThingHere || [.planRemoveEntry, .householdRemoveItem].contains(change.queueableKind))
        }
    }

    /// Whether the queue notes that this is being sent before it is, because a lost answer would leave it unclear.
    var isMarkedBeforeSending: Bool {
        mutatesMealPlan || queueableKind == .householdAddItem
    }

    /// Whether this makes a meal or a shared item that later changes can name before the server does.
    var makesThingHere: Bool {
        [.planAddEntry, .householdAddItem].contains(queueableKind)
    }

    /// Whether this changes one the server hasn't named.
    var changesThingMadeHere: Bool {
        changesMealPlannedHere || changesHouseholdItemMadeHere
    }

    /// Each planned meal orders on its own. A meal planned on this device orders with the change that added it, and
    /// waits for it.
    private var planDependencyKey: String {
        guard queueableKind != .planShop else {
            return Self.planShopDependencyKey
        }
        let entryID = plannedEntryID ?? ""
        return entryID.hasPrefix(Self.localPlanEntryPrefix)
            ? "plan:new:\(entryID.dropFirst(Self.localPlanEntryPrefix.count))"
            : "plan:entry:\(entryID)"
    }

    /// Shopping for the plan waits for every change to the plan queued before it, so it buys what the cook sees, and
    /// for a held clearing of the list, which would wipe what it adds. Changes queued after it wait for it in turn. A
    /// meal that cooks a recipe made on this device waits for that recipe.
    private func isPlanChangeHeld(byBlockedDependencyKeys blockedDependencyKeys: Set<String>) -> Bool {
        guard queueableKind != .planShop else {
            return blockedDependencyKeys.contains { $0.hasPrefix("plan:") || $0 == Self.shoppingListDependencyKey }
        }
        if blockedDependencyKeys.contains(Self.planShopDependencyKey) {
            return true
        }
        guard let recipeID, recipeID.hasPrefix("recipe_local_") else {
            return false
        }
        return blockedDependencyKeys.contains("recipe:\(recipeID)")
    }

    /// What a failed answer means for a change to the plan, where the plan has its own rule. Nil otherwise.
    func planAnswer(to error: APITransportError, message: String) -> NativeSyncMutationResult? {
        guard mutatesMealPlan, let apiError = error.apiError else {
            return nil
        }
        let changesEntry = queueableKind == .planMoveEntry || queueableKind == .planRemoveEntry
        switch apiError.code {
        case "recipe_unavailable", "validation_error":
            return .refused(message: message)
        case "not_found" where changesEntry && apiError.details["resource"] == .string("plan_entry"):
            // The meal is gone, so there is nothing left to move or remove. A server without a meal plan also answers
            // not_found, but doesn't say what it didn't find.
            return .success(serverRevision: nil)
        case NativeRecipeServerVersion.editConflictCode where changesEntry && apiError.details["entry"] == .null:
            return .success(serverRevision: nil)
        default:
            return nil
        }
    }

    /// The meal this change plans, first in its place. Nil for any other change.
    var addedMeal: MealPlanEntry? {
        guard queueableKind == .planAddEntry,
              let id = plannedEntryID,
              let date = stringValue("date").flatMap({ MealPlanDay($0) }),
              let mealType = stringValue("mealType").flatMap(MealType.init(rawValue:)) else {
            return nil
        }
        return MealPlanEntry(
            id: id,
            date: date,
            mealType: mealType,
            position: 0,
            kind: recipeID == nil ? .note : .recipe,
            recipe: recipeID.map { recipeID in
                MealPlanRecipe(
                    id: recipeID,
                    title: stringValue("plannedRecipeTitle") ?? "",
                    coverImageURL: stringValue("plannedRecipeCover").flatMap(URL.init(string:))
                )
            },
            title: stringValue("title") ?? "",
            note: stringValue("note") ?? "",
            scaleFactor: doubleValue("scaleFactor") ?? 1
        )
    }

    /// The plan with this change made. `isAnswered` says the server has taken it: only then are the meals of a
    /// `planShop` on the shopping list.
    func applying(to plan: MealPlan?, isAnswered: Bool = false) -> MealPlan? {
        if let meal = addedMeal {
            let plan = plan ?? .unread
            return plan.adding(meal.moved(to: meal.date, meal.mealType, position: plan.nextPosition(on: meal.date, meal.mealType)))
        }
        let date = stringValue("date").flatMap { MealPlanDay($0) }
        let mealType = stringValue("mealType").flatMap(MealType.init(rawValue:))
        switch (queueableKind, plannedEntryID, date, mealType) {
        case (.planMoveEntry, let id?, let date?, let mealType?):
            return plan?.moving(id: id, to: date, mealType)
        case (.planRemoveEntry, let id?, _, _):
            return plan?.removing(id: id)
        case (.planShop, _, _, _) where isAnswered:
            return plannedShoppingDays.flatMap { plan?.listing($0) }
        default:
            return plan
        }
    }
}
