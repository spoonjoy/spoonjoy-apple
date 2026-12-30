import Foundation

public protocol ShoppingSurfaceRepository: Sendable {
    func fetchShoppingList() async throws -> ShoppingListState
}

public struct LiveShoppingSurfaceRepository: ShoppingSurfaceRepository {
    private let transport: any SpoonjoyAPITransport
    private let configuration: APIClientConfiguration

    public init(
        transport: any SpoonjoyAPITransport = URLSessionAPITransport(),
        configuration: APIClientConfiguration
    ) {
        self.transport = transport
        self.configuration = configuration
    }

    public func fetchShoppingList() async throws -> ShoppingListState {
        let envelope = try await transport.send(
            ShoppingListRequests.readShoppingList(),
            configuration: configuration,
            decode: ShoppingListReadData.self
        )
        return ShoppingListState(readData: envelope.data)
    }
}

public enum ShoppingSurfaceConnectivity: Equatable, Sendable {
    case online
    case offline
}

public enum ShoppingSurfaceLoadState: Equatable, Sendable {
    case needsLiveLoad
    case loaded
}

public enum ShoppingActionConfirmation: Equatable, Sendable {
    case required
    case confirmed
}

public struct ShoppingActionConfirmationPrompt: Equatable, Sendable {
    public let title: String
    public let message: String
    public let confirmButtonTitle: String
    public let isDestructive: Bool

    public init(title: String, message: String, confirmButtonTitle: String, isDestructive: Bool) {
        self.title = title
        self.message = message
        self.confirmButtonTitle = confirmButtonTitle
        self.isDestructive = isDestructive
    }
}

public struct ShoppingSurfaceEmptyState: Equatable, Sendable {
    public let title: String
    public let message: String
    public let systemImage: String

    public init(title: String, message: String, systemImage: String) {
        self.title = title
        self.message = message
        self.systemImage = systemImage
    }
}

public enum ShoppingReceiptStateRole: Equatable, Sendable {
    case ordinary
    case success
}

/// What an empty receipt offers, so a view branches on the action rather than on its title.
public enum ShoppingReceiptAction: Equatable, Sendable {
    case addItem
    case clearChecked
    case reviewQueuedWork

    public var title: String {
        switch self {
        case .addItem: "Add item"
        case .clearChecked: "Clear checked"
        case .reviewQueuedWork: "Review queued work"
        }
    }
}

public struct ShoppingReceiptState: Equatable, Sendable {
    public let title: String
    public let message: String
    public let systemImage: String
    public let action: ShoppingReceiptAction?
    public let duplicateCountLabel: String?
    public let role: ShoppingReceiptStateRole

    public init(
        title: String,
        message: String,
        systemImage: String,
        action: ShoppingReceiptAction? = nil,
        duplicateCountLabel: String? = nil,
        role: ShoppingReceiptStateRole = .ordinary
    ) {
        self.title = title
        self.message = message
        self.systemImage = systemImage
        self.action = action
        self.duplicateCountLabel = duplicateCountLabel
        self.role = role
    }

    public var actionTitle: String? {
        action?.title
    }

    public var isSuccess: Bool {
        role == .success
    }

    public var emptyState: ShoppingSurfaceEmptyState {
        ShoppingSurfaceEmptyState(title: title, message: message, systemImage: systemImage)
    }
}

public struct ShoppingSurfaceConflictBanner: Equatable, Sendable {
    public let localClientMutationID: String
    public let message: String
    public let actionTitle: String

    public init(localClientMutationID: String, message: String, actionTitle: String) {
        self.localClientMutationID = localClientMutationID
        self.message = message
        self.actionTitle = actionTitle
    }
}

public enum ShoppingSurfaceAction: Equatable, Sendable {
    case addItem(name: String, quantity: Double?, unit: String?, categoryKey: String?, iconKey: String?, clientMutationID: String)
    case setItemChecked(itemID: String, checked: Bool, clientMutationID: String)
    case deleteItem(itemID: String, clientMutationID: String, confirmation: ShoppingActionConfirmation)
    case addRecipeIngredients(recipeID: String, scaleFactor: Double, recipeIngredients: [RecipeIngredient], clientMutationID: String)
    case clearCompleted(clientMutationID: String, confirmation: ShoppingActionConfirmation)
    case clearAll(clientMutationID: String, confirmation: ShoppingActionConfirmation)
}

public enum ShoppingSurfaceMutationKind: String, Equatable, Sendable {
    case addItem
    case setItemChecked
    case deleteItem
    case addRecipeIngredients
    case clearCompleted
    case clearAll
}

public struct ShoppingSurfaceMutationIdentity: Equatable, Sendable {
    public let kind: ShoppingSurfaceMutationKind
    public let clientMutationID: String
    public let itemID: String?

    public init(kind: ShoppingSurfaceMutationKind, clientMutationID: String, itemID: String? = nil) {
        self.kind = kind
        self.clientMutationID = clientMutationID
        self.itemID = itemID
    }
}

public struct ShoppingSurfaceMutationPlan: Equatable {
    public let identity: ShoppingSurfaceMutationIdentity?
    public let action: ShoppingSurfaceAction?
    public let remoteRequestBuilder: APIRequestBuilder?
    public let queuedMutation: NativeQueuedMutation?
    public let offlineFallbackMutation: NativeQueuedMutation?
    public let originalShoppingList: ShoppingListState?
    public let updatedShoppingList: ShoppingListState?
    public let blockedReason: String?
    public let confirmationPrompt: ShoppingActionConfirmationPrompt?

    /// What the queue keeps to send later.
    var savedForLater: NativeQueuedMutation? { offlineFallbackMutation ?? queuedMutation }

    public init(
        identity: ShoppingSurfaceMutationIdentity? = nil,
        action: ShoppingSurfaceAction? = nil,
        remoteRequestBuilder: APIRequestBuilder? = nil,
        queuedMutation: NativeQueuedMutation? = nil,
        offlineFallbackMutation: NativeQueuedMutation? = nil,
        originalShoppingList: ShoppingListState? = nil,
        updatedShoppingList: ShoppingListState? = nil,
        blockedReason: String? = nil,
        confirmationPrompt: ShoppingActionConfirmationPrompt? = nil
    ) {
        self.identity = identity
        self.action = action
        self.remoteRequestBuilder = remoteRequestBuilder
        self.queuedMutation = queuedMutation
        self.offlineFallbackMutation = offlineFallbackMutation
        self.originalShoppingList = originalShoppingList
        self.updatedShoppingList = updatedShoppingList
        self.blockedReason = blockedReason
        self.confirmationPrompt = confirmationPrompt
    }
}

public enum ShoppingSurfaceMutationOutcome: Equatable, Sendable {
    case synced
    case queuedForSync
    case recovering

    /// What the list says once a change is made. Nil when nothing says it was: the list's feedback asks for a retry.
    public var statusMessage: String? {
        switch self {
        case .synced: "Shopping list updated"
        case .queuedForSync: "Saved for sync"
        case .recovering: nil
        }
    }
}

public enum RecipeShoppingListCoverage {
    public static func hasAllRecipeIngredients(_ recipe: Recipe, in shoppingList: ShoppingListState?) -> Bool {
        guard let shoppingList else {
            return false
        }

        let recipeKeys = Set(recipe.steps.flatMap(\.ingredients).compactMap { ingredient in
            IngredientKey(name: ingredient.name, unit: ingredient.unit)
        })
        guard !recipeKeys.isEmpty else {
            return false
        }

        let shoppingKeys = Set(shoppingList.activeItems.compactMap { item in
            IngredientKey(name: item.name, unit: item.unit)
        })
        return recipeKeys.isSubset(of: shoppingKeys)
    }

    private struct IngredientKey: Hashable {
        let name: String
        let unit: String?

        init?(name: String, unit: String?) {
            let normalizedName = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !normalizedName.isEmpty else {
                return nil
            }

            self.name = normalizedName
            let normalizedUnit = unit?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            self.unit = normalizedUnit?.isEmpty == false ? normalizedUnit : nil
        }
    }
}

public enum ShoppingSurfaceMutationExecutor {
    @MainActor
    public static func perform(
        _ plan: ShoppingSurfaceMutationPlan,
        queueMutation: (NativeQueuedMutation) async throws -> Void,
        executeRemoteRequest: (APIRequestBuilder) async throws -> Void,
        recordShoppingList: (ShoppingListState) -> Void
    ) async throws -> ShoppingSurfaceMutationOutcome {
        func recordOptimisticListIfNeeded() {
            if let updatedShoppingList = plan.updatedShoppingList {
                recordShoppingList(updatedShoppingList)
            }
        }

        if let queuedMutation = plan.queuedMutation {
            try await queueMutation(queuedMutation)
            recordOptimisticListIfNeeded()
            return .queuedForSync
        }

        var didSyncRemotely = false
        if let requestBuilder = plan.remoteRequestBuilder {
            do {
                try await executeRemoteRequest(requestBuilder)
                didSyncRemotely = true
            } catch let error as APITransportError where error.isOffline {
                if let offlineFallbackMutation = plan.offlineFallbackMutation {
                    try await queueMutation(offlineFallbackMutation)
                    recordOptimisticListIfNeeded()
                    return .queuedForSync
                }
                throw error
            }
        }

        if !didSyncRemotely, let updatedShoppingList = plan.updatedShoppingList {
            recordShoppingList(updatedShoppingList)
        }

        return .synced
    }
}

@MainActor
public final class ShoppingMutationCoordinator {
    public typealias PersistAlreadyAppliedBatch = @MainActor ([NativeQueuedMutation]) async throws -> Void
    public typealias ExecuteRemote = @MainActor (APIRequestBuilder) async throws -> Void
    public typealias FetchShoppingList = @MainActor () async throws -> ShoppingListState
    public typealias RecordShoppingList = @MainActor (ShoppingListState) -> Void
    public typealias RecordFeedback = @MainActor (ShoppingMutationFeedback?) -> Void
    public typealias RequestSync = @MainActor () -> Void
    /// Whether nothing saved on the device has to be written down before a change with this ID is sent.
    public typealias CanSend = @MainActor (String) async -> Bool
    public typealias Sleep = @MainActor (Duration) async -> Void

    /// How long an add waits for the server before it is saved to the queue instead. Siri runs this add while the
    /// list is on screen, so it answers as soon as Siri's other shopping actions do.
    public static let addTimeout = NativeIntentWriteSync.defaultTimeout

    /// Thrown in place of a request's own result when an add in the journal has run out of time.
    private struct OutOfTime: Error {}

    /// Resumes a continuation once and ignores later results.
    @MainActor
    private final class Answer<Value: Sendable> {
        private var continuation: CheckedContinuation<Value, Error>?
        /// The answer to give if time runs out after the send ended, while the list is still being read.
        var whenLate: Result<Value, Error>?

        init(_ continuation: CheckedContinuation<Value, Error>) {
            self.continuation = continuation
        }

        func give(_ result: Result<Value, Error>) {
            continuation?.resume(with: result)
            continuation = nil
        }
    }

    private struct Entry {
        var plan: ShoppingSurfaceMutationPlan
        let generation: UInt64
        let scopeEpoch: UInt64
        let answer: Answer<ShoppingSurfaceMutationOutcome>
        var isOutOfTime = false
    }

    private struct PendingRecovery {
        let plan: ShoppingSurfaceMutationPlan
        let generation: UInt64
        var requiresReplay: Bool
        var feedback: ShoppingMutationFeedback
        /// The list was read after the server took this, and doesn't show the item a waiting change needs.
        var itemIsMissing = false
    }

    /// A change as the queue would hold it, and when it was made.
    private struct Unsent {
        let change: NativeQueuedMutation
        let generation: UInt64
    }

    /// What is known of a change that is off the journal while the list is read again.
    private enum Outcome {
        case made, refused
    }

    private struct ProductEvidence: Equatable {
        let quantity: Double?
        let categoryKey: String
        let iconKey: String
        let isChecked: Bool

        var sortKey: String {
            let quantityKey = quantity.map { String($0) } ?? "nil"
            return "\(quantityKey)|\(categoryKey)|\(iconKey)|\(isChecked)"
        }
    }

    private struct ProductKey: Hashable {
        let name: String
        let unit: String
    }

    private let persistAlreadyAppliedBatch: PersistAlreadyAppliedBatch
    private let executeRemote: ExecuteRemote
    private let fetchShoppingList: FetchShoppingList
    private let recordShoppingList: RecordShoppingList
    private let recordFeedback: RecordFeedback
    private let requestSync: RequestSync?
    private let canSend: CanSend?
    private let sleep: Sleep?
    private var entries: [Entry] = [] {
        didSet {
            let waiters = entriesWaiters
            entriesWaiters = []
            waiters.forEach { $0.resume() }
        }
    }
    private var entriesWaiters: [CheckedContinuation<Void, Never>] = []
    private var isDraining = false
    private var baselineShoppingList: ShoppingListState?
    private var nextGeneration: UInt64 = 0
    private var scopeEpoch: UInt64 = 0
    private var drainTask: Task<Void, Never>?
    private var finishing: (entry: Entry, outcome: Outcome)?
    private var pendingPersistenceBatch: [Unsent] = []
    private var pendingPersistenceIdentity: ShoppingSurfaceMutationIdentity?
    /// Changes in the queue, for the next sync to send, that couldn't be written: closing the app loses them.
    private var notWritten: [String] = []
    private var hasUnsavedChanges: Bool { !pendingPersistenceBatch.isEmpty || !notWritten.isEmpty }
    /// The newest change made by the time the last save finished. Up to it, changes follow that save into the queue.
    private var savedThroughGeneration: UInt64 = 0
    private var isSaving = false
    private var saveWaiters: [CheckedContinuation<Void, Never>] = []
    private var pendingRecoveries: [PendingRecovery] = []
    /// The newest change the server turned down, until one started after it is made, or it is made again.
    private var refusal: ShoppingMutationFeedback?
    private var generationAtRefusal: UInt64 = 0
    private var recoveryWaiters: [CheckedContinuation<Void, Never>] = []
    /// Ends the wait for the drain's current request.
    private var stopWaiting: (@MainActor () -> Void)?

    public init(
        persistAlreadyAppliedBatch: @escaping PersistAlreadyAppliedBatch,
        executeRemote: @escaping ExecuteRemote,
        fetchShoppingList: @escaping FetchShoppingList,
        recordShoppingList: @escaping RecordShoppingList,
        recordFeedback: @escaping RecordFeedback = { _ in },
        requestSync: RequestSync? = nil,
        canSend: CanSend? = nil,
        sleep: Sleep? = nil
    ) {
        self.persistAlreadyAppliedBatch = persistAlreadyAppliedBatch
        self.executeRemote = executeRemote
        self.fetchShoppingList = fetchShoppingList
        self.recordShoppingList = recordShoppingList
        self.recordFeedback = recordFeedback
        self.requestSync = requestSync
        self.canSend = canSend
        self.sleep = sleep
    }

    public convenience init(
        persistAlreadyApplied: @escaping @MainActor (NativeQueuedMutation) async throws -> Void,
        executeRemote: @escaping ExecuteRemote,
        fetchShoppingList: @escaping FetchShoppingList,
        recordShoppingList: @escaping RecordShoppingList,
        recordFeedback: @escaping RecordFeedback = { _ in },
        requestSync: RequestSync? = nil,
        sleep: Sleep? = nil
    ) {
        self.init(
            persistAlreadyAppliedBatch: { batch in
                for mutation in batch {
                    try await persistAlreadyApplied(mutation)
                }
            },
            executeRemote: executeRemote,
            fetchShoppingList: fetchShoppingList,
            recordShoppingList: recordShoppingList,
            recordFeedback: recordFeedback,
            requestSync: requestSync,
            sleep: sleep
        )
    }

    public func submit(_ plan: ShoppingSurfaceMutationPlan) async throws -> ShoppingSurfaceMutationOutcome {
        if let blockedReason = plan.blockedReason {
            throw ShoppingMutationCoordinatorError.blocked(blockedReason)
        }
        return try await withCheckedThrowingContinuation { continuation in
            if entries.isEmpty, pendingRecoveries.isEmpty {
                baselineShoppingList = plan.originalShoppingList
            }
            nextGeneration &+= 1
            let entry = Entry(
                plan: plan,
                generation: nextGeneration,
                scopeEpoch: scopeEpoch,
                answer: Answer(continuation)
            )
            entries.append(entry)
            if case .addItem = plan.action {
                startTimer(for: entry)
            }
            reprojectVisibleState()
            guard !isDraining else { return }
            isDraining = true
            let drainEpoch = scopeEpoch
            drainTask = Task { @MainActor [weak self] in
                await self?.drain(scopeEpoch: drainEpoch)
            }
        }
    }

    /// Lets go of every change still waiting, as they are one person's and someone else may be next, and returns them in
    /// the order they were made, for the caller to keep for that person. One whose answer is still out is among them: sent
    /// again under its own ID, it is made once. Whatever is still under way must check `scopeEpoch` after each wait, so
    /// that it neither goes on nor puts anything back.
    @discardableResult
    public func resetScope() -> [NativeQueuedMutation] {
        let unsent = unsentChanges()
        scopeEpoch &+= 1
        drainTask?.cancel()
        drainTask = nil
        stopWaiting?()
        let cancelledEntries = entries
        entries.removeAll()
        baselineShoppingList = nil
        finishing = nil
        pendingPersistenceBatch = []
        pendingPersistenceIdentity = nil
        // The queue keeps these for their maker.
        notWritten = []
        // The next person's changes don't wait for a save of the last person's.
        endSaving()
        pendingRecoveries = []
        signalRecoveryChange()
        refusal = nil
        isDraining = false
        recordFeedback(nil)
        cancelledEntries.forEach { $0.answer.give(.failure(CancellationError())) }
        return unsent
    }

    /// Everything the server may not have, oldest first. A change it took comes along only when a waiting one names the
    /// item it added: sent again, it says which item that is.
    private func unsentChanges() -> [NativeQueuedMutation] {
        var waiting = entries
        var unsent = pendingPersistenceBatch + pendingRecoveries.filter(\.requiresReplay).compactMap { Self.unsent($0.plan, $0.generation) }
        var made = pendingRecoveries.filter { !$0.requiresReplay }.compactMap { Self.unsent($0.plan, $0.generation) }
        if let (entry, outcome) = finishing {
            switch outcome {
            case .made: made += [Self.unsent(entry.plan, entry.generation)].compactMap(\.self)
            case .refused:
                let neverAdded = availabilityCreatedItemIDs(for: entry.plan)
                waiting.removeAll { dependsOnRejectedItem($0.plan, rejectedLocalItemIDs: neverAdded) }
            }
        }
        unsent += waiting.compactMap { Self.unsent($0.plan, $0.generation) }
        let needed = made.filter { creator in
            unsent.contains { $0.change.referencesLocalIDs(createdBy: creator.change.clientMutationID) }
        }
        return (unsent + needed).sorted { $0.generation < $1.generation }.map(\.change)
    }

    private static func unsent(_ plan: ShoppingSurfaceMutationPlan, _ generation: UInt64) -> Unsent? {
        plan.savedForLater.map { Unsent(change: $0, generation: generation) }
    }

    /// Saves every change made here so far, for one that is about to enter the queue another way, as Siri's do. None waits
    /// for its answer any longer: the queue sends it again under its own ID, ahead of the one about to enter.
    func saveChangesUnderWay() async {
        guard let last = entries.last else {
            await persist([])
            return
        }
        let epoch = scopeEpoch
        runOutOfTime(last)
        while epoch == scopeEpoch, entries.contains(where: { $0.generation <= last.generation && canBeSaved($0) }) {
            await withCheckedContinuation { entriesWaiters.append($0) }
        }
    }

    private func startTimer(for entry: Entry) {
        Task { @MainActor [weak self, sleep] in
            if let sleep {
                await sleep(Self.addTimeout)
            } else {
                try? await Task.sleep(for: Self.addTimeout)
            }
            self?.runOutOfTime(entry)
        }
    }

    private func runOutOfTime(_ entry: Entry) {
        guard let index = entries.firstIndex(where: { $0.generation == entry.generation }) else {
            if let whenLate = entry.answer.whenLate {
                entry.answer.give(whenLate)
            }
            return
        }
        entries[index].isOutOfTime = true
        stopWaiting?()
        signalRecoveryChange()
    }

    /// Runs one of the drain's requests, and stops waiting for it when an add in the journal runs out of time.
    private func beforeTimeRunsOut<Value: Sendable>(
        _ request: @escaping @MainActor () async throws -> Value
    ) async throws -> Value {
        if entries.contains(where: \.isOutOfTime) { throw OutOfTime() }
        return try await withCheckedThrowingContinuation { continuation in
            let answer = Answer(continuation)
            let task = Task { @MainActor in
                do {
                    // Called off before it began, as when its maker signs out: it would be sent as whoever is next.
                    try Task.checkCancellation()
                    answer.give(.success(try await request()))
                } catch {
                    answer.give(.failure(error))
                }
            }
            stopWaiting = {
                task.cancel()
                answer.give(.failure(OutOfTime()))
            }
        }
    }

    private func fetchBeforeTimeRunsOut() async throws -> ShoppingListState {
        try await beforeTimeRunsOut { [fetchShoppingList] in try await fetchShoppingList() }
    }

    /// Takes the journal's first entry out, with the answer it gets if its time runs out, or already has, before the
    /// list is read.
    private func removeFirstEntry(whenLate: Result<ShoppingSurfaceMutationOutcome, Error>) {
        let entry = entries.removeFirst()
        entry.answer.whenLate = whenLate
        if entry.isOutOfTime { entry.answer.give(whenLate) }
    }

    /// Moves the journal to the queue that survives the app closing, under the same ids, so the server applies each
    /// change once even if it also received the request given up on. Changes to an item whose own add has no copy to
    /// save stay, because only that add's confirmation gives them the item's real id.
    private func saveForLater() async {
        for index in entries.indices {
            entries[index].isOutOfTime = false
        }
        await persist(entries.filter(canBeSaved))
    }

    private func canBeSaved(_ entry: Entry) -> Bool {
        entry.plan.savedForLater != nil && !depends(entry.plan, on: recoveriesNotSaved)
    }

    /// Recoveries with no copy to save, which only Retry can finish.
    private var recoveriesNotSaved: [PendingRecovery] {
        pendingRecoveries.filter { $0.plan.savedForLater == nil }
    }

    private func drain(scopeEpoch drainEpoch: UInt64) async {
        while drainEpoch == scopeEpoch, !entries.isEmpty, !Task.isCancelled {
            if entries.contains(where: \.isOutOfTime) {
                await saveForLater()
                continue
            }
            if depends(entries[0].plan, on: pendingRecoveries) {
                // No read will give the item its real id, but sending its add again does, and makes it only once.
                if depends(entries[0].plan, on: pendingRecoveries.filter(\.itemIsMissing)), canBeSaved(entries[0]) {
                    await saveForLater()
                    continue
                }
                await withCheckedContinuation { recoveryWaiters.append($0) }
                continue
            }
            let entry = entries[0]
            let mustWait = await waitsForRoom(entry)
            guard isCurrent(entry), !entries[0].isOutOfTime else { continue }
            if mustWait || goesToTheQueue(entry) {
                await persist(Array(entries.prefix(while: canBeSaved)))
                continue
            }
            await performFirstEntry()
        }
        guard drainEpoch == scopeEpoch else { return }
        if entries.isEmpty, pendingRecoveries.isEmpty {
            baselineShoppingList = nil
        }
        drainTask = nil
        isDraining = false
    }

    /// Whether `entry` is saved to go out with the next sync. Sent right away, it would overtake the changes made before
    /// it that are in the queue, that couldn't be saved, or that got no answer and have to be sent again.
    private func goesToTheQueue(_ entry: Entry) -> Bool {
        let followsASave = hasUnsavedChanges || entry.generation <= savedThroughGeneration
            || pendingRecoveries.contains { $0.requiresReplay && $0.plan.savedForLater != nil }
        return (entry.plan.queuedMutation != nil || followsASave) && canBeSaved(entry)
    }

    /// Whether an earlier change that has been sent is still in the file because the device is full. If the app closed, the
    /// file would send that one again, so `entry` waits in the queue until it can be taken out.
    private func waitsForRoom(_ entry: Entry) async -> Bool {
        guard let canSend, canBeSaved(entry), let change = entry.plan.savedForLater else { return false }
        return await !canSend(change.clientMutationID)
    }

    private func performFirstEntry() async {
        let entry = entries[0]
        let plan = entry.plan

        guard let remoteRequest = plan.remoteRequestBuilder else {
            entries.removeFirst()
            commitPlanToBaseline(plan)
            reprojectVisibleState()
            clearRefusal(madeSince: entry)
            entry.answer.give(.success(.synced))
            return
        }

        var remoteError: Error?
        do {
            try await beforeTimeRunsOut { [executeRemote] in try await executeRemote(remoteRequest) }
        } catch {
            remoteError = error
        }

        guard isCurrent(entry), !(remoteError is OutOfTime) else { return }
        if let error = remoteError as? APITransportError, error.isOffline {
            await persistOfflineRemainder(error: error)
            return
        }
        // Without a session the server hasn't turned anything down, so the changes are saved for their maker.
        if let remoteError, Self.isWithoutSession(remoteError) {
            await persistOfflineRemainder(error: remoteError)
            return
        }
        if let error = remoteError as? APITransportError, error.isIndeterminate {
            await recoverIndeterminate(entry)
            return
        }
        if let remoteError {
            await rejectDefinite(entry, error: remoteError)
            return
        }
        removeFirstEntry(whenLate: .success(.synced))
        finishing = (entry, .made)
        let confirmed = confirmedRecoveries
        let reconciled = try? await fetchBeforeTimeRunsOut()
        if endedBySignOut(entry) { return }
        finishing = nil
        if let reconciled {
            baselineShoppingList = reconciled
            settleReflectedRecoveries(in: reconciled, confirmed: confirmed)
            reprojectVisibleState()
            clearRefusal(madeSince: entry)
            entry.answer.give(.success(.synced))
        } else {
            enqueueRecovery(entry, requiresReplay: false, feedback: ShoppingMutationFeedback(
                identity: plan.identity,
                state: .recovering,
                title: "Your change was saved",
                message: "The list here may be out of date. Retry to refresh it.",
                retryIntent: .reconcileOnly(plan.identity)
            ))
            reprojectVisibleState()
            entry.answer.give(.success(.recovering))
        }
    }

    /// Whether the account changed while `entry`, already off the journal, was being finished. Nothing it found may
    /// reach the next account's list.
    private func endedBySignOut(_ entry: Entry) -> Bool {
        guard entry.scopeEpoch != scopeEpoch else { return false }
        entry.answer.give(.failure(CancellationError()))
        return true
    }

    public func retryPendingPersistence() async throws -> ShoppingSurfaceMutationOutcome {
        guard hasUnsavedChanges else { return .synced }
        try await save([])
        publishCurrentFeedback()
        return .queuedForSync
    }

    /// After a sync: tries again to write what it left in the queue, and stops asking for a retry once nothing is left.
    func checkUnwrittenChanges() async {
        guard !notWritten.isEmpty else { return }
        try? await save([], asksForSync: false)
        publishCurrentFeedback()
    }

    /// Saves `batch` after the changes that couldn't be saved before it. One save runs at a time, so changes are kept in
    /// the order they were made.
    private func save(_ batch: [Unsent], asksForSync: Bool = true) async throws {
        let epoch = scopeEpoch
        while isSaving, epoch == scopeEpoch {
            await withCheckedContinuation { saveWaiters.append($0) }
        }
        guard epoch == scopeEpoch else { throw CancellationError() }
        let unsaved = pendingPersistenceBatch + batch
        guard !unsaved.isEmpty || !notWritten.isEmpty else { return }
        isSaving = true
        defer {
            if epoch == scopeEpoch { endSaving() }
        }
        do {
            try await persistAlreadyAppliedBatch(unsaved.map(\.change))
            guard epoch == scopeEpoch else { throw CancellationError() }
            pendingPersistenceBatch = []
            notWritten = []
            savedThroughGeneration = nextGeneration
            // Asked for once a save, so a sync that finds no connection starts no other.
            if asksForSync { requestSync?() }
        } catch let error as ShoppingChangesNotWritten where epoch == scopeEpoch {
            // The queue has them, so they go out with the next sync, and a sync can have sent the earlier ones by now.
            pendingPersistenceBatch = []
            notWritten = (notWritten + unsaved.map(\.change.clientMutationID)).filter(error.queued.contains)
            savedThroughGeneration = nextGeneration
            if asksForSync { requestSync?() }
            if !notWritten.isEmpty { throw error }
        } catch {
            if epoch == scopeEpoch { pendingPersistenceBatch = unsaved }
            throw error
        }
    }

    private func endSaving() {
        isSaving = false
        let waiters = saveWaiters
        saveWaiters = []
        waiters.forEach { $0.resume() }
    }

    public func retryCurrentRecovery() async throws -> ShoppingSurfaceMutationOutcome {
        if hasUnsavedChanges {
            return try await retryPendingPersistence()
        }
        guard let pendingRecovery = pendingRecoveries.first else { return .synced }
        let plan = pendingRecovery.plan
        let epoch = scopeEpoch
        let confirmed = confirmedRecoveries
        let preflight = try? await fetchShoppingList()
        guard epoch == scopeEpoch else { throw CancellationError() }
        // While Retry waits, a timed-out add can save this change for the next sync.
        if let preflight, isPending(pendingRecovery) {
            baselineShoppingList = preflight
            settleReflectedRecoveries(in: preflight, confirmed: confirmed)
            reprojectVisibleState()
            if !isPending(pendingRecovery) { return .synced }
            if mutationIsReflected(plan, in: preflight) {
                return settleRecovery(plan, with: preflight) ? .synced : .recovering
            }
        }
        guard isPending(pendingRecovery) else { return .synced }
        if pendingRecovery.requiresReplay, let request = plan.remoteRequestBuilder {
            do {
                try await executeRemote(request)
            } catch {
                // Only the server's own answer turns it down. Anything else leaves it to be tried later.
                if let answer = error as? APITransportError, !answer.isOffline, !answer.isIndeterminate, !Self.isWithoutSession(error),
                   let index = recoveryIndex(of: pendingRecovery) {
                    pendingRecoveries.remove(at: index)
                    refuse(plan, error: error)
                    signalRecoveryChange()
                }
                throw error
            }
            guard epoch == scopeEpoch else { throw CancellationError() }
            // Another retry, or another change's read of the list, or an add being saved, may have settled this one meanwhile.
            guard let index = recoveryIndex(of: pendingRecovery) else { return .synced }
            pendingRecoveries[index].requiresReplay = false
            pendingRecoveries[index].feedback = Self.unconfirmed(plan, retryIntent: .reconcileOnly(plan.identity))
        }
        let reconciled = try await fetchShoppingList()
        guard epoch == scopeEpoch else { throw CancellationError() }
        guard isPending(pendingRecovery) else { return .synced }
        baselineShoppingList = reconciled
        settleConfirmedRecoveries(confirmed, in: reconciled)
        reprojectVisibleState()
        guard isPending(pendingRecovery) else { return .synced }
        guard mutationIsReflected(plan, in: reconciled) else {
            publishCurrentFeedback()
            return .recovering
        }
        return settleRecovery(plan, with: reconciled) ? .synced : .recovering
    }

    private func recoveryIndex(of recovery: PendingRecovery) -> Int? {
        pendingRecoveries.firstIndex { $0.generation == recovery.generation }
    }

    private static func isWithoutSession(_ error: any Error) -> Bool {
        error is TokenRefreshError || (error as? APITransportError)?.retryDecision == .refreshAuthentication
    }

    private func persistOfflineRemainder(error: Error) async {
        let ready = entriesReadyToSave()
        guard ready.allSatisfy({ $0.plan.savedForLater != nil }) else {
            await rejectDefinite(entries[0], error: error)
            return
        }
        await persist(ready)
    }

    /// Every change but the ones waiting on a recovery with no copy to save, whose item may never be made, and those
    /// that would come out differently if they were sent before them: a clear or an add of the same product, and all
    /// that follows it, since a later change can be for something it adds.
    private func entriesReadyToSave() -> [Entry] {
        let unsettled = recoveriesNotSaved.reduce(into: Set<ProductKey>()) { $0.formUnion(affectedProductKeys(for: $1.plan)) }
        var isHolding = false
        var holdsTheRest = false
        return entries.filter { entry in
            if holdsTheRest { return false }
            if depends(entry.plan, on: recoveriesNotSaved) {
                isHolding = true
                return false
            }
            guard isHolding else { return true }
            switch entry.plan.action {
            case .clearCompleted, .clearAll: holdsTheRest = true
            default: holdsTheRest = !affectedProductKeys(for: entry.plan).isDisjoint(with: unsettled)
            }
            return !holdsTheRest
        }
    }

    /// Saves `ready` for the next sync, after the earlier changes that still need sending: the ones whose answer was
    /// lost, and the adds whose items `ready` changes, because sending the add again gives its item the real id and no
    /// read could confirm it after that change. The server takes a change it already has as the same one.
    private func persist(_ ready: [Entry]) async {
        let epoch = scopeEpoch
        let earlier = pendingRecoveries.filter { recovery in
            recovery.requiresReplay || ready.contains { changesItem($0.plan, addedBy: recovery) }
        }
        // The server has made these, and they add nothing. The sync after this save reads the list they were waiting for,
        // and until then they mustn't be shown on top of `ready`, where a clear would hide what was added after it.
        let made = pendingRecoveries.filter { !ready.isEmpty && !$0.requiresReplay && affectedProductKeys(for: $0.plan).isEmpty }
        let batch = earlier.compactMap { Self.unsent($0.plan, $0.generation) } + ready.compactMap { Self.unsent($0.plan, $0.generation) }
        let result: Result<ShoppingSurfaceMutationOutcome, Error>
        do {
            try await save(batch)
            result = .success(.queuedForSync)
        } catch {
            result = .failure(ShoppingMutationCoordinatorError.unsaved)
        }
        // Signing out has ended these already.
        guard epoch == scopeEpoch else { return }
        // A retry may have settled or ended some of them meanwhile.
        let generations = Set(batch.map(\.generation) + made.map(\.generation))
        let recovered = pendingRecoveries.filter { generations.contains($0.generation) }
        let finished = entries.filter { generations.contains($0.generation) }
        pendingRecoveries.removeAll { generations.contains($0.generation) }
        entries.removeAll { generations.contains($0.generation) }
        baselineShoppingList = projectedState(from: projectedState(from: baselineShoppingList, recovering: recovered), applying: finished.map(\.plan))
        reprojectVisibleState()
        switch result {
        case .success: finished.last.map(clearRefusal(madeSince:))
        case .failure: pendingPersistenceIdentity = ready.last?.plan.identity
        }
        publishCurrentFeedback()
        finished.forEach { $0.answer.give(result) }
    }

    private func rejectDefinite(_ entry: Entry, error: Error) async {
        removeFirstEntry(whenLate: .failure(error))
        // An item that is gone shouldn't come back onto the list.
        if !entries.isEmpty || ChangeFailure.isGone(error) {
            finishing = (entry, .refused)
            let confirmed = confirmedRecoveries
            let reconciled = try? await fetchBeforeTimeRunsOut()
            if endedBySignOut(entry) { return }
            finishing = nil
            if let reconciled {
                baselineShoppingList = reconciled
                settleConfirmedRecoveries(confirmed, in: reconciled)
            }
        }
        refuse(entry.plan, error: error)
        entry.answer.give(.failure(error))
    }

    /// Takes a change the server turned down off the list, with the changes that waited on what it would have added.
    private func refuse(_ plan: ShoppingSurfaceMutationPlan, error: Error) {
        let rejectedLocalItemIDs = availabilityCreatedItemIDs(for: plan)
        let dependentEntries = entries.filter { dependsOnRejectedItem($0.plan, rejectedLocalItemIDs: rejectedLocalItemIDs) }
        entries.removeAll { candidate in
            dependentEntries.contains { $0.generation == candidate.generation }
        }
        reprojectVisibleState()
        let failure = plan.action.map { ShoppingChangeFailure($0, in: plan.originalShoppingList, error: error) }
        refusal = ShoppingMutationFeedback(
            identity: plan.identity,
            state: .failed,
            title: failure?.title ?? "Couldn't update your list",
            message: failure?.message ?? ChangeFailure.tryAgain,
            retryIntent: .resubmitWithNewID(plan.identity)
        )
        generationAtRefusal = nextGeneration
        publishCurrentFeedback()
        dependentEntries.forEach {
            $0.answer.give(.failure(ShoppingMutationCoordinatorError.dependencyRejected($0.plan.identity)))
        }
    }

    private func recoverIndeterminate(_ entry: Entry) async {
        // The entry stays in the journal while the list is read: nobody knows yet whether the server has the change, so
        // if time runs out it is saved like one that was never sent.
        let confirmed = confirmedRecoveries
        var reconciled: ShoppingListState?
        do {
            reconciled = try await fetchBeforeTimeRunsOut()
        } catch is OutOfTime {
            return
        } catch {}
        guard isCurrent(entry) else { return }
        if let reconciled { settleConfirmedRecoveries(confirmed, in: reconciled) }
        let isOnTheServer = reconciled.map { mutationIsReflected(entry.plan, in: $0) } ?? false
        if !isOnTheServer, isSavedOnceItsAnswerIsLost(entry.plan) {
            baselineShoppingList = reconciled ?? baselineShoppingList
            entries[0].isOutOfTime = true
            return
        }
        entries.removeFirst()
        if let reconciled {
            baselineShoppingList = reconciled
            if isOnTheServer {
                guard rebindDependentEntries(createdBy: entry.plan, in: reconciled) else {
                    enqueueRecovery(
                        entry,
                        requiresReplay: false,
                        feedback: Self.unconfirmed(entry.plan, retryIntent: .reconcileOnly(entry.plan.identity))
                    )
                    reprojectVisibleState()
                    entry.answer.give(.success(.recovering))
                    return
                }
                reprojectVisibleState()
                clearRefusal(madeSince: entry)
                entry.answer.give(.success(.synced))
                return
            }
        }
        enqueueRecovery(
            entry,
            requiresReplay: true,
            feedback: Self.unconfirmed(entry.plan, retryIntent: .reconcileThenReplaySameID(entry.plan.identity))
        )
        reprojectVisibleState()
        entry.answer.give(.success(.recovering))
    }

    /// Whether a change whose answer was lost is saved now, as if time had run out, instead of waiting for Retry. Siri says
    /// an add will sync, so it can't wait only in memory. A clear sent again on Retry would take what was added after it,
    /// and Siri can add to the queue without this journal knowing.
    private func isSavedOnceItsAnswerIsLost(_ plan: ShoppingSurfaceMutationPlan) -> Bool {
        switch plan.action {
        case .addItem, .clearCompleted, .clearAll: plan.savedForLater != nil
        default: false
        }
    }

    private func settleRecovery(_ plan: ShoppingSurfaceMutationPlan, with reconciled: ShoppingListState) -> Bool {
        baselineShoppingList = reconciled
        guard rebindDependentEntries(createdBy: plan, in: reconciled) else {
            reprojectVisibleState()
            publishCurrentFeedback()
            return false
        }
        pendingRecoveries.removeAll { $0.plan.identity == plan.identity }
        signalRecoveryChange()
        reprojectVisibleState()
        publishCurrentFeedback()
        return true
    }

    /// The changes the server is known to have. Taken before the list is read, because only a read that starts after a
    /// change was made can settle it.
    private var confirmedRecoveries: Set<UInt64> {
        Set(pendingRecoveries.filter { !$0.requiresReplay }.map(\.generation))
    }

    /// Ends the wait of changes the server had before `reconciled` was read. They are in it, whatever it shows: a later
    /// change, here or on another device, may have altered or removed what they made. One whose item a waiting change
    /// still needs is saved with that change instead.
    private func settleConfirmedRecoveries(_ confirmed: Set<UInt64>, in reconciled: ShoppingListState) {
        guard !confirmed.isEmpty else { return }
        for recovery in pendingRecoveries where confirmed.contains(recovery.generation) {
            if rebindDependentEntries(createdBy: recovery.plan, in: reconciled) {
                pendingRecoveries.removeAll { $0.generation == recovery.generation }
            } else if let index = recoveryIndex(of: recovery) {
                pendingRecoveries[index].itemIsMissing = recovery.plan.savedForLater != nil
            }
        }
        signalRecoveryChange()
        publishCurrentFeedback()
    }

    private func settleReflectedRecoveries(in reconciled: ShoppingListState, confirmed: Set<UInt64>) {
        var didSettle = false
        if let endIndex = pendingRecoveries.indices.reversed().first(where: { index in
            let prefix = pendingRecoveries[...index]
            let keys = prefix.reduce(into: Set<ProductKey>()) { result, recovery in
                result.formUnion(affectedProductKeys(for: recovery.plan))
            }
            guard !keys.isEmpty,
                  let expected = pendingRecoveries[index].plan.updatedShoppingList
            else { return false }
            return cumulativeNonAdditiveEvidenceMatches(prefix.map(\.plan), expected: expected, in: reconciled) &&
                productEvidenceMatches(expected, in: reconciled, keys: keys)
        }) {
            let prefix = Array(pendingRecoveries[...endIndex])
            if rebindDependentEntries(createdBy: prefix.map(\.plan), cumulativelyIn: reconciled) {
                pendingRecoveries.removeFirst(endIndex + 1)
                didSettle = true
            }
        }
        settleConfirmedRecoveries(confirmed, in: reconciled)
        while let recovery = pendingRecoveries.first,
              mutationIsReflected(recovery.plan, in: reconciled),
              rebindDependentEntries(createdBy: recovery.plan, in: reconciled) {
            pendingRecoveries.removeFirst()
            didSettle = true
        }
        if didSettle {
            signalRecoveryChange()
            publishCurrentFeedback()
        }
    }

    private func enqueueRecovery(
        _ entry: Entry,
        requiresReplay: Bool,
        feedback: ShoppingMutationFeedback
    ) {
        let plan = entry.plan
        guard !pendingRecoveries.contains(where: { $0.plan.identity == plan.identity }) else { return }
        pendingRecoveries.append(PendingRecovery(plan: plan, generation: entry.generation, requiresReplay: requiresReplay, feedback: feedback))
        publishCurrentFeedback()
    }

    /// Changes waiting on Retry come before one the server turned down, which is over.
    private func publishCurrentFeedback() {
        recordFeedback(unsavedFeedback ?? pendingRecoveries.first?.feedback ?? refusal)
    }

    private var unsavedFeedback: ShoppingMutationFeedback? {
        guard hasUnsavedChanges else { return nil }
        return ShoppingMutationFeedback(
            identity: pendingPersistenceIdentity,
            state: .failed,
            title: "Couldn't save your shopping changes",
            message: "They're on this list but not saved yet. Retry before you close Spoonjoy.",
            retryIntent: .persistAlreadyAppliedBatch(notWritten + pendingPersistenceBatch.map(\.change.clientMutationID))
        )
    }

    /// A change sent without an answer: it may have been made.
    private static func unconfirmed(_ plan: ShoppingSurfaceMutationPlan, retryIntent: ShoppingMutationRetryIntent) -> ShoppingMutationFeedback {
        let change = plan.action.map { ShoppingChangeFailure($0, in: plan.originalShoppingList).change } ?? "update your list"
        return ShoppingMutationFeedback(
            identity: plan.identity,
            state: .recovering,
            title: "Spoonjoy tried to \(change)",
            message: "There's no answer yet, so it may not be saved. Retry to check.",
            retryIntent: retryIntent
        )
    }

    private func clearRefusal(madeSince entry: Entry) {
        let (refused, made) = (refusal?.identity, entry.plan.identity)
        guard entry.generation > generationAtRefusal || refused?.kind == made?.kind && refused?.itemID == made?.itemID else { return }
        refusal = nil
        publishCurrentFeedback()
    }

    private func locallyCreatedItemIDs(for plan: ShoppingSurfaceMutationPlan) -> Set<String> {
        guard let action = plan.action else { return [] }
        switch action {
        case .addItem(_, _, _, _, _, let clientMutationID):
            return ["item_local_\(clientMutationID)"]
        case .addRecipeIngredients(_, _, let ingredients, let clientMutationID):
            return Set(ingredients.indices.map { "item_local_\(clientMutationID)-ingredient-\($0 + 1)" })
        case .setItemChecked, .deleteItem, .clearCompleted, .clearAll:
            return []
        }
    }

    private func additiveTargetItemIDs(for plan: ShoppingSurfaceMutationPlan) -> Set<String> {
        let keys = affectedProductKeys(for: plan)
        var itemIDs = locallyCreatedItemIDs(for: plan)
        guard !keys.isEmpty,
              let original = plan.originalShoppingList,
              let updated = plan.updatedShoppingList
        else { return itemIDs }
        itemIDs.formUnion(updated.receiptItems.filter { item in
            keys.contains(productKey(for: item)) && original.item(id: item.id) != item
        }.map(\.id))
        return itemIDs
    }

    private func availabilityCreatedItemIDs(for plan: ShoppingSurfaceMutationPlan) -> Set<String> {
        let keys = affectedProductKeys(for: plan)
        var itemIDs = locallyCreatedItemIDs(for: plan)
        guard !keys.isEmpty,
              let original = plan.originalShoppingList,
              let updated = plan.updatedShoppingList
        else { return itemIDs }
        itemIDs.formUnion(updated.receiptItems.filter { item in
            guard keys.contains(productKey(for: item)) else { return false }
            let originalItem = original.item(id: item.id)
            return originalItem == nil || originalItem?.deletedAt != nil
        }.map(\.id))
        return itemIDs
    }

    private func dependsOnRejectedItem(
        _ plan: ShoppingSurfaceMutationPlan,
        rejectedLocalItemIDs: Set<String>
    ) -> Bool {
        guard let action = plan.action else { return false }
        switch action {
        case .setItemChecked(let itemID, _, _), .deleteItem(let itemID, _, _):
            return rejectedLocalItemIDs.contains(itemID)
        case .addItem, .addRecipeIngredients, .clearCompleted, .clearAll:
            return false
        }
    }

    private func depends(_ plan: ShoppingSurfaceMutationPlan, on recoveries: [PendingRecovery]) -> Bool {
        recoveries.contains { recovery in
            dependsOnRejectedItem(plan, rejectedLocalItemIDs: additiveTargetItemIDs(for: recovery.plan))
        }
    }

    private func changesItem(_ plan: ShoppingSurfaceMutationPlan, addedBy recovery: PendingRecovery) -> Bool {
        let added = affectedProductKeys(for: recovery.plan)
        if case .clearAll = plan.action { return !added.isEmpty }
        return depends(plan, on: [recovery]) || !added.isDisjoint(with: affectedProductKeys(for: plan))
    }

    private func rebindDependentEntries(createdBy creator: ShoppingSurfaceMutationPlan, in reconciled: ShoppingListState) -> Bool {
        rebindDependentEntries(createdBy: [creator], cumulativelyIn: reconciled)
    }

    private func rebindDependentEntries(
        createdBy creators: [ShoppingSurfaceMutationPlan],
        cumulativelyIn reconciled: ShoppingListState
    ) -> Bool {
        let localIDs = creators.reduce(into: Set<String>()) { result, creator in
            result.formUnion(locallyCreatedItemIDs(for: creator))
        }
        let targetedIDs = Set(entries.compactMap { entry -> String? in
            switch entry.plan.action {
            case .setItemChecked(let itemID, _, _), .deleteItem(let itemID, _, _):
                return localIDs.contains(itemID) ? itemID : nil
            case .addItem, .addRecipeIngredients, .clearCompleted, .clearAll, .none:
                return nil
            }
        })
        var mappings: [String: String] = [:]
        for creator in creators {
            guard let expected = creator.updatedShoppingList else { continue }
            for localID in locallyCreatedItemIDs(for: creator) where targetedIDs.contains(localID) {
                guard let expectedItem = expected.item(id: localID) else { continue }
                let key = productKey(name: expectedItem.name, unit: expectedItem.unit)
                let candidates = reconciled.receiptItems.filter { productKey(for: $0) == key }
                if candidates.count == 1, let resolvedID = candidates.first?.id {
                    mappings[localID] = resolvedID
                }
            }
        }
        guard targetedIDs.isSubset(of: Set(mappings.keys)) else { return false }
        for index in entries.indices {
            entries[index].plan = rebound(entries[index].plan, using: mappings, in: reconciled)
        }
        return true
    }

    private func rebound(
        _ plan: ShoppingSurfaceMutationPlan,
        using mappings: [String: String],
        in reconciled: ShoppingListState
    ) -> ShoppingSurfaceMutationPlan {
        switch plan.action {
        case .setItemChecked(let itemID, let checked, let clientMutationID):
            guard let resolvedID = mappings[itemID] else { return plan }
            let plannedAt = reconciled.updatedAt
            let updated = try? reconciled.settingChecked(
                checked,
                itemID: resolvedID,
                checkedAt: plannedAt,
                updatedAt: plannedAt,
                nextSortIndex: reconciled.items.count
            )
            let offline = NativeQueuedMutation.shoppingCheckItem(
                itemID: resolvedID,
                checked: checked,
                clientMutationID: clientMutationID,
                createdAt: plannedAt
            )
            let remote = try? ShoppingListRequests.setItemChecked(id: resolvedID, checked: checked, clientMutationID: clientMutationID)
            return ShoppingSurfaceMutationPlan(
                identity: ShoppingSurfaceMutationIdentity(kind: .setItemChecked, clientMutationID: clientMutationID, itemID: resolvedID),
                action: .setItemChecked(itemID: resolvedID, checked: checked, clientMutationID: clientMutationID),
                remoteRequestBuilder: plan.remoteRequestBuilder == nil ? nil : remote,
                queuedMutation: plan.queuedMutation == nil ? nil : offline,
                offlineFallbackMutation: plan.offlineFallbackMutation == nil ? nil : offline,
                originalShoppingList: reconciled,
                updatedShoppingList: updated
            )
        case .deleteItem(let itemID, let clientMutationID, let confirmation):
            guard let resolvedID = mappings[itemID] else { return plan }
            let plannedAt = reconciled.updatedAt
            let offline = NativeQueuedMutation.shoppingDeleteItem(itemID: resolvedID, clientMutationID: clientMutationID, createdAt: plannedAt)
            let remote = try? ShoppingListRequests.deleteItem(id: resolvedID, clientMutationID: clientMutationID, idempotency: .header)
            return ShoppingSurfaceMutationPlan(
                identity: ShoppingSurfaceMutationIdentity(kind: .deleteItem, clientMutationID: clientMutationID, itemID: resolvedID),
                action: .deleteItem(itemID: resolvedID, clientMutationID: clientMutationID, confirmation: confirmation),
                remoteRequestBuilder: plan.remoteRequestBuilder == nil ? nil : remote,
                queuedMutation: plan.queuedMutation == nil ? nil : offline,
                offlineFallbackMutation: plan.offlineFallbackMutation == nil ? nil : offline,
                originalShoppingList: reconciled,
                updatedShoppingList: try? reconciled.removingItem(id: resolvedID, deletedAt: plannedAt)
            )
        case .addItem, .addRecipeIngredients, .clearCompleted, .clearAll, .none:
            return plan
        }
    }

    private func mutationIsReflected(_ plan: ShoppingSurfaceMutationPlan, in shoppingList: ShoppingListState) -> Bool {
        guard let action = plan.action else {
            return plan.updatedShoppingList == shoppingList
        }
        switch action {
        case .addItem(let name, _, let unit, _, _, _):
            return productEvidenceMatches(plan, in: shoppingList, keys: [(normalized(name), normalized(unit))])
        case .setItemChecked(let itemID, let checked, _):
            return shoppingList.item(id: itemID)?.isEffectivelyChecked == checked
        case .deleteItem(let itemID, _, _):
            return shoppingList.item(id: itemID)?.deletedAt != nil || shoppingList.item(id: itemID) == nil
        case .addRecipeIngredients(_, _, let ingredients, _):
            let keys = ingredients.map { (normalized($0.name), normalized($0.unit)) }
            return productEvidenceMatches(plan, in: shoppingList, keys: keys)
        case .clearCompleted:
            let completedIDs = plan.originalShoppingList?.completedItems.map(\.id) ?? []
            return completedIDs.allSatisfy { shoppingList.item(id: $0)?.deletedAt != nil || shoppingList.item(id: $0) == nil }
        case .clearAll:
            let receiptIDs = plan.originalShoppingList?.receiptItems.map(\.id) ?? []
            return receiptIDs.allSatisfy { shoppingList.item(id: $0)?.deletedAt != nil || shoppingList.item(id: $0) == nil }
        }
    }

    private func cumulativeNonAdditiveEvidenceMatches(
        _ plans: [ShoppingSurfaceMutationPlan],
        expected: ShoppingListState,
        in reconciled: ShoppingListState
    ) -> Bool {
        var itemIDs = Set<String>()
        for plan in plans {
            switch plan.action {
            case .setItemChecked(let itemID, _, _), .deleteItem(let itemID, _, _):
                itemIDs.insert(itemID)
            case .clearCompleted, .clearAll:
                itemIDs.formUnion(expected.items.filter { $0.deletedAt != nil }.map(\.id))
            case .addItem, .addRecipeIngredients:
                break
            case .none:
                return false
            }
        }
        return itemIDs.allSatisfy { itemID in
            let expectedItem = expected.item(id: itemID)
            let reconciledItem = reconciled.item(id: itemID)
            let expectedIsActive = expectedItem?.deletedAt == nil && expectedItem != nil
            let reconciledIsActive = reconciledItem?.deletedAt == nil && reconciledItem != nil
            guard expectedIsActive == reconciledIsActive else { return false }
            guard expectedIsActive else { return true }
            return expectedItem?.isEffectivelyChecked == reconciledItem?.isEffectivelyChecked
        }
    }

    private func normalized(_ value: String?) -> String {
        value?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
    }

    private func productKey(name: String?, unit: String?) -> ProductKey {
        ProductKey(name: normalized(name), unit: normalized(unit))
    }

    private func productKey(for item: ShoppingListItem) -> ProductKey {
        productKey(name: item.name, unit: item.unit)
    }

    private func affectedProductKeys(for plan: ShoppingSurfaceMutationPlan) -> Set<ProductKey> {
        switch plan.action {
        case .addItem(let name, _, let unit, _, _, _):
            return [productKey(name: name, unit: unit)]
        case .addRecipeIngredients(_, _, let ingredients, _):
            return Set(ingredients.map { productKey(name: $0.name, unit: $0.unit) })
        case .setItemChecked, .deleteItem, .clearCompleted, .clearAll, .none:
            return []
        }
    }

    private func projectingProductTargets(
        from plan: ShoppingSurfaceMutationPlan,
        keys: Set<ProductKey>,
        onto baseline: ShoppingListState
    ) -> ShoppingListState? {
        guard !keys.isEmpty, let expected = plan.updatedShoppingList else { return nil }
        let matchingItems = baseline.items.filter { keys.contains(productKey(for: $0)) }
        let currentMatches = matchingItems.filter { $0.deletedAt == nil } + matchingItems.filter { $0.deletedAt != nil }
        let expectedMatches = expected.receiptItems.filter { keys.contains(productKey(for: $0)) }
        var currentByKey = Dictionary(grouping: currentMatches, by: productKey(for:))
        var replacedIDs = Set<String>()
        let projectedMatches = expectedMatches.map { item in
            let key = productKey(for: item)
            guard var matches = currentByKey[key], !matches.isEmpty else { return item }
            let current = matches.removeFirst()
            currentByKey[key] = matches
            replacedIDs.insert(current.id)
            return ShoppingListItem(
                id: current.id,
                name: item.name,
                quantity: item.quantity,
                unit: item.unit,
                checked: item.checked,
                checkedAt: item.checkedAt,
                deletedAt: item.deletedAt,
                categoryKey: item.categoryKey,
                iconKey: item.iconKey,
                sortIndex: item.sortIndex,
                updatedAt: item.updatedAt
            )
        }
        var items = baseline.items.filter { item in
            !replacedIDs.contains(item.id) && (item.deletedAt != nil || !keys.contains(productKey(for: item)))
        }
        items += projectedMatches
        return ShoppingListState(id: baseline.id, chef: baseline.chef, items: items, nextCursor: baseline.nextCursor, updatedAt: baseline.updatedAt)
    }

    private func productEvidenceMatches(
        _ plan: ShoppingSurfaceMutationPlan,
        in shoppingList: ShoppingListState,
        keys: [(String, String)]
    ) -> Bool {
        guard let expectedShoppingList = plan.updatedShoppingList else { return false }
        return productEvidenceMatches(
            expectedShoppingList,
            in: shoppingList,
            keys: Set(keys.map { ProductKey(name: $0.0, unit: $0.1) })
        )
    }

    private func productEvidenceMatches(
        _ expected: ShoppingListState,
        in shoppingList: ShoppingListState,
        keys: Set<ProductKey>
    ) -> Bool {
        keys.allSatisfy { key in
            productEvidence(in: expected, name: key.name, unit: key.unit) ==
                productEvidence(in: shoppingList, name: key.name, unit: key.unit)
        }
    }

    private func productEvidence(
        in shoppingList: ShoppingListState,
        name: String,
        unit: String
    ) -> [ProductEvidence] {
        shoppingList.receiptItems
            .filter { normalized($0.name) == name && normalized($0.unit) == unit }
            .map {
                ProductEvidence(
                    quantity: $0.quantity,
                    categoryKey: normalized($0.categoryKey),
                    iconKey: normalized($0.iconKey),
                    isChecked: $0.isEffectivelyChecked
                )
            }
            .sorted { $0.sortKey < $1.sortKey }
    }

    private func commitPlanToBaseline(_ plan: ShoppingSurfaceMutationPlan) {
        baselineShoppingList = projectedState(from: baselineShoppingList, applying: [plan])
    }

    private func reprojectVisibleState() {
        let recovering = projectedState(from: baselineShoppingList, recovering: pendingRecoveries)
        guard let visible = projectedState(from: recovering, applying: entries.map(\.plan)) else { return }
        recordShoppingList(visible)
    }

    private func projectedState(from baseline: ShoppingListState?, recovering recoveries: [PendingRecovery]) -> ShoppingListState? {
        var visible = baseline
        for (index, recovery) in recoveries.enumerated() {
            let keys = affectedProductKeys(for: recovery.plan)
            if !keys.isEmpty, let expected = recovery.plan.updatedShoppingList {
                let laterKeys = recoveries.dropFirst(index + 1).reduce(into: Set<ProductKey>()) { result, later in
                    result.formUnion(affectedProductKeys(for: later.plan))
                }
                var projectionKeys = keys.subtracting(laterKeys)
                if let baseline {
                    projectionKeys = projectionKeys.filter { key in
                        !productEvidenceMatches(expected, in: baseline, keys: [key])
                    }
                }
                if let current = visible,
                   let targeted = projectingProductTargets(from: recovery.plan, keys: projectionKeys, onto: current) {
                    visible = targeted
                }
                continue
            }
            visible = optimisticShoppingList(for: recovery.plan, baseline: visible) ?? visible
        }
        return visible
    }

    private func signalRecoveryChange() {
        let waiters = recoveryWaiters
        recoveryWaiters.removeAll()
        waiters.forEach { $0.resume() }
    }

    private func isPending(_ recovery: PendingRecovery) -> Bool {
        recoveryIndex(of: recovery) != nil
    }

    private func isCurrent(_ entry: Entry) -> Bool {
        entry.scopeEpoch == scopeEpoch && entries.first?.generation == entry.generation
    }

    private func projectedState(
        from baseline: ShoppingListState?,
        applying plans: [ShoppingSurfaceMutationPlan]
    ) -> ShoppingListState? {
        plans.reduce(baseline) { partial, plan in
            optimisticShoppingList(for: plan, baseline: partial) ?? partial
        }
    }

    private func optimisticShoppingList(
        for plan: ShoppingSurfaceMutationPlan,
        baseline: ShoppingListState?
    ) -> ShoppingListState? {
        guard let action = plan.action, let baseline else {
            return plan.updatedShoppingList
        }

        switch action {
        case .addItem(let name, let quantity, let unit, let categoryKey, let iconKey, let clientMutationID):
            return try? baseline.addingOrRestoringItem(
                name: name,
                quantity: quantity,
                unit: unit,
                categoryKey: categoryKey,
                iconKey: iconKey,
                clientMutationID: clientMutationID
            ).shoppingList
        case .setItemChecked(let itemID, let checked, _):
            let plannedItem = plan.updatedShoppingList?.item(id: itemID)
            let timestamp = plannedItem?.updatedAt ?? baseline.updatedAt
            let nextSortIndex = (baseline.activeItems.map(\.sortIndex).max() ?? -1) + 1
            return try? baseline.settingChecked(
                checked,
                itemID: itemID,
                checkedAt: checked ? timestamp : nil,
                updatedAt: timestamp,
                nextSortIndex: nextSortIndex
            )
        case .deleteItem(let itemID, _, _):
            let deletedAt = plan.updatedShoppingList?.item(id: itemID)?.deletedAt ?? baseline.updatedAt
            return try? baseline.removingItem(id: itemID, deletedAt: deletedAt)
        case .addRecipeIngredients(let recipeID, let scaleFactor, let recipeIngredients, let clientMutationID):
            return try? baseline.addingRecipeIngredients(
                recipeID: recipeID,
                scaleFactor: scaleFactor,
                recipeIngredients: recipeIngredients,
                clientMutationID: clientMutationID
            )
        case .clearCompleted:
            return clearingItems(in: baseline, where: { $0.checked || $0.checkedAt != nil }, plan: plan)
        case .clearAll:
            return clearingItems(in: baseline, where: { $0.deletedAt == nil }, plan: plan)
        }
    }

    private func clearingItems(
        in baseline: ShoppingListState,
        where shouldClear: (ShoppingListItem) -> Bool,
        plan: ShoppingSurfaceMutationPlan
    ) -> ShoppingListState {
        let deletedAt = plan.updatedShoppingList?.updatedAt ?? baseline.updatedAt
        return ShoppingListState(
            id: baseline.id,
            chef: baseline.chef,
            items: baseline.items.map { shouldClear($0) ? $0.removing(deletedAt: deletedAt) : $0 },
            nextCursor: baseline.nextCursor,
            updatedAt: deletedAt
        )
    }
}

/// The changes are in the queue, so a sync sends them, but its file couldn't be written.
struct ShoppingChangesNotWritten: Error {
    /// Every change in the queue.
    let queued: Set<String>
}

public enum ShoppingMutationCoordinatorError: Error, Equatable, Sendable {
    case blocked(String)
    case dependencyRejected(ShoppingSurfaceMutationIdentity?)
    /// The change is on the list but couldn't be saved. The coordinator holds it, and its feedback asks for a retry, so
    /// making it again would make it twice.
    case unsaved
}

public enum ShoppingMutationFeedbackState: Equatable, Sendable {
    case recovering
    case failed
}

public enum ShoppingMutationRetryIntent: Equatable, Sendable {
    case resubmitWithNewID(ShoppingSurfaceMutationIdentity?)
    case reconcileThenReplaySameID(ShoppingSurfaceMutationIdentity?)
    case reconcileOnly(ShoppingSurfaceMutationIdentity?)
    case persistAlreadyAppliedBatch([String])
}

public struct ShoppingMutationFeedback: Equatable, Sendable {
    public let identity: ShoppingSurfaceMutationIdentity?
    public let state: ShoppingMutationFeedbackState
    public let title: String
    public let message: String
    public let retryIntent: ShoppingMutationRetryIntent

    /// Whether the coordinator's own retry finishes this. A change the server turned down has to be made again instead.
    public var isFinishedByRecovery: Bool {
        if case .resubmitWithNewID = retryIntent { return false }
        return true
    }

    /// Whether changes the list shows couldn't be saved.
    public var isUnsaved: Bool {
        if case .persistAlreadyAppliedBatch = retryIntent { return true }
        return false
    }

    public init(
        identity: ShoppingSurfaceMutationIdentity?,
        state: ShoppingMutationFeedbackState,
        title: String,
        message: String,
        retryIntent: ShoppingMutationRetryIntent
    ) {
        self.identity = identity
        self.state = state
        self.title = title
        self.message = message
        self.retryIntent = retryIntent
    }
}

public struct ShoppingAddItemFormState: Equatable, Sendable {
    public var itemName: String
    public var itemQuantity: String
    public var itemUnit: String
    public var actionStatusMessage: String?
    public var actionFailure: ShoppingChangeFailure?

    public init(
        itemName: String = "",
        itemQuantity: String = "",
        itemUnit: String = "",
        actionStatusMessage: String? = nil,
        actionFailure: ShoppingChangeFailure? = nil
    ) {
        self.itemName = itemName
        self.itemQuantity = itemQuantity
        self.itemUnit = itemUnit
        self.actionStatusMessage = actionStatusMessage
        self.actionFailure = actionFailure
    }

    @MainActor
    public mutating func submit(
        viewModel: ShoppingSurfaceViewModel,
        clientMutationID: String,
        actionDidPlan: @MainActor (ShoppingSurfaceMutationPlan) async throws -> ShoppingSurfaceMutationOutcome
    ) async {
        let trimmedName = itemName.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedQuantity = itemQuantity.trimmingCharacters(in: .whitespacesAndNewlines)
        func failure(reason: String? = nil, error: (any Error)? = nil) -> ShoppingChangeFailure {
            ShoppingChangeFailure(
                .addItem(name: trimmedName, quantity: nil, unit: nil, categoryKey: nil, iconKey: nil, clientMutationID: clientMutationID),
                in: viewModel.shoppingList,
                reason: reason,
                error: error
            )
        }
        guard !trimmedName.isEmpty else {
            actionFailure = failure(reason: "Enter an item before adding it to your shopping list.")
            actionStatusMessage = nil
            return
        }

        let quantity: Double?
        if trimmedQuantity.isEmpty {
            quantity = nil
        } else if let parsedQuantity = Double(trimmedQuantity), parsedQuantity.isFinite, parsedQuantity > 0 {
            quantity = parsedQuantity
        } else {
            actionFailure = failure(reason: "Enter a valid quantity.")
            actionStatusMessage = nil
            return
        }

        do {
            let plan = try viewModel.plan(.addItem(
                name: trimmedName,
                quantity: quantity,
                unit: itemUnit,
                categoryKey: nil,
                iconKey: nil,
                clientMutationID: clientMutationID
            ))

            do {
                actionStatusMessage = try await actionDidPlan(plan).statusMessage
            } catch ShoppingMutationCoordinatorError.unsaved {
                // It is on the list, so the form is done with it.
                actionStatusMessage = nil
            }
            itemName = ""
            itemQuantity = ""
            itemUnit = ""
            actionFailure = nil
        } catch {
            actionFailure = failure(error: error)
            actionStatusMessage = nil
        }
    }
}

public struct ShoppingSurfaceViewModel {
    public private(set) var shoppingList: ShoppingListState?
    public let queuedMutations: [NativeQueuedMutation]
    public let conflicts: [NativeSyncConflict]
    public let connectivity: ShoppingSurfaceConnectivity

    private let now: @Sendable () -> String

    public init(
        shoppingList: ShoppingListState?,
        queuedMutations: [NativeQueuedMutation],
        conflicts: [NativeSyncConflict],
        connectivity: ShoppingSurfaceConnectivity,
        now: @escaping @Sendable () -> String
    ) {
        self.shoppingList = shoppingList
        self.queuedMutations = queuedMutations
        self.conflicts = conflicts
        self.connectivity = connectivity
        self.now = now
    }

    public static func load(
        repository: any ShoppingSurfaceRepository,
        queuedMutations: [NativeQueuedMutation],
        conflicts: [NativeSyncConflict],
        connectivity: ShoppingSurfaceConnectivity,
        now: @escaping @Sendable () -> String
    ) async throws -> ShoppingSurfaceViewModel {
        let shoppingList = try await repository.fetchShoppingList()
        return ShoppingSurfaceViewModel(
            shoppingList: shoppingList,
            queuedMutations: queuedMutations,
            conflicts: conflicts,
            connectivity: connectivity,
            now: now
        )
    }

    public var loadState: ShoppingSurfaceLoadState {
        shoppingList == nil ? .needsLiveLoad : .loaded
    }

    public var sections: [ShoppingListReceiptSection] {
        shoppingList?.receiptSections ?? []
    }

    public var duplicateItemIDs: [String] {
        shoppingList?.duplicateItemIDs ?? []
    }

    public var activeCountLabel: String {
        "\(shoppingList?.activeItems.count ?? 0) active"
    }

    public var shoppingRunSummary: String {
        guard let shoppingList else {
            return "Ready to sync"
        }

        let activeCount = shoppingList.activeItems.count
        let completedCount = shoppingList.completedItems.count
        if completedCount > 0 {
            return "\(activeCount) active · \(completedCount) checked"
        }

        return "\(activeCount) active"
    }

    public func presentation(
        mode: ShoppingListViewMode = .all,
        activeCategory: String = "all"
    ) -> ShoppingPresentationModel? {
        shoppingList.map {
            ShoppingPresentationModel(
                shoppingList: $0,
                mode: mode,
                activeCategory: activeCategory
            )
        }
    }

    public var shoppingReceiptState: ShoppingReceiptState? {
        guard let shoppingList else {
            return emptyReceiptState
        }

        guard shoppingList.activeItems.isEmpty else {
            return nil
        }

        if let queuedReceiptState {
            return queuedReceiptState
        }

        if !shoppingList.completedItems.isEmpty {
            return allCompleteState
        }

        return emptyReceiptState
    }

    public var emptyState: ShoppingSurfaceEmptyState? {
        shoppingReceiptState?.emptyState
    }

    public var emptyReceiptState: ShoppingReceiptState {
        ShoppingReceiptState(
            title: loadState == .needsLiveLoad ? "Sync the receipt" : "Receipt is empty",
            message: loadState == .needsLiveLoad
                ? "Connect to Spoonjoy to load your current shopping list."
                : "Add an item or pull ingredients from a recipe.",
            systemImage: loadState == .needsLiveLoad ? "arrow.clockwise" : "cart",
            action: loadState == .needsLiveLoad ? nil : .addItem
        )
    }

    public var allCompleteState: ShoppingReceiptState {
        ShoppingReceiptState(
            title: "All checked off",
            message: "Nice. Clear checked items when you're ready to reset the receipt.",
            systemImage: "checkmark.circle",
            action: .clearChecked,
            role: .success
        )
    }

    public var queuedReceiptState: ShoppingReceiptState? {
        guard let queuedWorkSummary else {
            return nil
        }

        return ShoppingReceiptState(
            title: "Saved for sync",
            message: queuedWorkSummary,
            systemImage: "arrow.triangle.2.circlepath",
            action: .reviewQueuedWork
        )
    }

    public var queuedWorkSummary: String? {
        let count = shoppingQueuedMutations.count
        guard count > 0 else {
            return nil
        }

        return count == 1 ? "1 shopping change waiting to sync" : "\(count) shopping changes waiting to sync"
    }

    public var conflictBanner: ShoppingSurfaceConflictBanner? {
        guard let conflict = shoppingConflicts.first else {
            return nil
        }

        return ShoppingSurfaceConflictBanner(
            localClientMutationID: conflict.clientMutationID,
            message: conflict.message,
            actionTitle: "Review shopping conflict"
        )
    }

    public var offlineIndicator: OfflineIndicatorState {
        if let conflict = shoppingConflicts.first {
            return OfflineIndicatorState(
                display: .conflict(recordID: conflict.clientMutationID, mutationID: conflict.clientMutationID),
                dismissal: nil
            )
        }

        let shoppingQueue = shoppingQueuedMutations
        if !shoppingQueue.isEmpty {
            return OfflineIndicatorState(
                display: .queuedWork(count: shoppingQueue.count, oldestClientMutationID: shoppingQueue.first?.clientMutationID),
                dismissal: nil
            )
        }

        if connectivity == .offline {
            return OfflineIndicatorState(display: .offline, dismissal: nil)
        }

        return OfflineIndicatorState(display: .synced, dismissal: nil)
    }

    public func replacingShoppingList(_ shoppingList: ShoppingListState) -> ShoppingSurfaceViewModel {
        ShoppingSurfaceViewModel(
            shoppingList: shoppingList,
            queuedMutations: queuedMutations,
            conflicts: conflicts,
            connectivity: connectivity,
            now: now
        )
    }

    public func plan(_ action: ShoppingSurfaceAction) throws -> ShoppingSurfaceMutationPlan {
        switch action {
        case .addItem(let name, let quantity, let unit, let categoryKey, let iconKey, let clientMutationID):
            let normalizedName = Self.normalizedName(name)
            guard !normalizedName.isEmpty else {
                return blocked("Enter an item before adding it to your shopping list.")
            }
            let normalizedUnit = Self.normalizedOptionalName(unit)
            let updated = try shoppingList?.addingOrRestoringItem(
                name: normalizedName,
                quantity: quantity,
                unit: normalizedUnit,
                categoryKey: categoryKey,
                iconKey: iconKey,
                clientMutationID: clientMutationID
            ).shoppingList
            return try mutationPlan(
                action: action,
                online: ShoppingListRequests.addItem(
                    name: normalizedName,
                    quantity: quantity,
                    unit: normalizedUnit,
                    categoryKey: categoryKey,
                    iconKey: iconKey,
                    clientMutationID: clientMutationID
                ),
                offline: NativeQueuedMutation.shoppingAddItem(
                    name: normalizedName,
                    quantity: quantity,
                    unit: normalizedUnit,
                    categoryKey: categoryKey,
                    iconKey: iconKey,
                    clientMutationID: clientMutationID,
                    createdAt: now()
                ),
                updatedShoppingList: updated
            )
        case .setItemChecked(let itemID, let checked, let clientMutationID):
            let plannedAt = now()
            let updated = try shoppingList?.settingChecked(
                checked,
                itemID: itemID,
                checkedAt: checked ? plannedAt : nil,
                updatedAt: plannedAt,
                nextSortIndex: nextActiveSortIndex()
            )
            return try mutationPlan(
                action: action,
                online: ShoppingListRequests.setItemChecked(
                    id: itemID,
                    checked: checked,
                    clientMutationID: clientMutationID
                ),
                offline: NativeQueuedMutation.shoppingCheckItem(
                    itemID: itemID,
                    checked: checked,
                    clientMutationID: clientMutationID,
                    createdAt: plannedAt
                ),
                updatedShoppingList: updated
            )
        case .deleteItem(let itemID, let clientMutationID, let confirmation):
            guard confirmation == .confirmed else {
                return ShoppingSurfaceMutationPlan(confirmationPrompt: deletePrompt(itemID: itemID))
            }
            let plannedAt = now()
            return try mutationPlan(
                action: action,
                online: ShoppingListRequests.deleteItem(
                    id: itemID,
                    clientMutationID: clientMutationID,
                    idempotency: .header
                ),
                offline: NativeQueuedMutation.shoppingDeleteItem(
                    itemID: itemID,
                    clientMutationID: clientMutationID,
                    createdAt: plannedAt
                ),
                updatedShoppingList: try shoppingList?.removingItem(id: itemID, deletedAt: plannedAt)
            )
        case .addRecipeIngredients(let recipeID, let scaleFactor, let recipeIngredients, let clientMutationID):
            let plannedAt = now()
            return try mutationPlan(
                action: action,
                online: ShoppingListRequests.addIngredientsFromRecipe(
                    recipeID: recipeID,
                    scaleFactor: scaleFactor,
                    clientMutationID: clientMutationID
                ),
                offline: NativeQueuedMutation.shoppingAddFromRecipe(
                    recipeID: recipeID,
                    scaleFactor: scaleFactor,
                    recipeIngredients: recipeIngredients,
                    clientMutationID: clientMutationID,
                    createdAt: plannedAt
                ),
                updatedShoppingList: try shoppingList?.addingRecipeIngredients(
                    recipeID: recipeID,
                    scaleFactor: scaleFactor,
                    recipeIngredients: recipeIngredients,
                    clientMutationID: clientMutationID
                )
            )
        case .clearCompleted(let clientMutationID, let confirmation):
            guard confirmation == .confirmed else {
                return ShoppingSurfaceMutationPlan(confirmationPrompt: clearCompletedPrompt)
            }
            let plannedAt = now()
            return try mutationPlan(
                action: action,
                online: ShoppingListRequests.clearCompleted(clientMutationID: clientMutationID),
                offline: NativeQueuedMutation.shoppingClearCompleted(
                    clientMutationID: clientMutationID,
                    createdAt: plannedAt
                ),
                updatedShoppingList: try removingItems(matching: { $0.checked || $0.checkedAt != nil }, deletedAt: plannedAt)
            )
        case .clearAll(let clientMutationID, let confirmation):
            guard confirmation == .confirmed else {
                return ShoppingSurfaceMutationPlan(confirmationPrompt: clearAllPrompt)
            }
            let plannedAt = now()
            return try mutationPlan(
                action: action,
                online: ShoppingListRequests.clearAll(clientMutationID: clientMutationID),
                offline: NativeQueuedMutation.shoppingClearAll(
                    clientMutationID: clientMutationID,
                    createdAt: plannedAt
                ),
                updatedShoppingList: try removingItems(matching: { _ in true }, deletedAt: plannedAt)
            )
        }
    }

    private var shoppingQueuedMutations: [NativeQueuedMutation] {
        queuedMutations.filter { mutation in
            switch mutation.queueableKind {
            case .shoppingAddItem, .shoppingCheckItem, .shoppingDeleteItem, .shoppingAddFromRecipe, .shoppingClearCompleted, .shoppingClearAll:
                true
            default:
                false
            }
        }
    }

    private var shoppingConflicts: [NativeSyncConflict] {
        let shoppingClientMutationIDs = Set(shoppingQueuedMutations.map(\.clientMutationID))
        return conflicts.filter { shoppingClientMutationIDs.contains($0.clientMutationID) }
    }

    private func mutationPlan(
        action: ShoppingSurfaceAction,
        online: APIRequestBuilder,
        offline: NativeQueuedMutation,
        updatedShoppingList: ShoppingListState?
    ) -> ShoppingSurfaceMutationPlan {
        let identity = Self.mutationIdentity(for: action)
        if !shoppingQueuedMutations.isEmpty {
            return ShoppingSurfaceMutationPlan(
                identity: identity,
                action: action,
                queuedMutation: offline,
                originalShoppingList: shoppingList,
                updatedShoppingList: updatedShoppingList
            )
        }

        switch connectivity {
        case .online:
            return ShoppingSurfaceMutationPlan(
                identity: identity,
                action: action,
                remoteRequestBuilder: online,
                offlineFallbackMutation: offline,
                originalShoppingList: shoppingList,
                updatedShoppingList: updatedShoppingList
            )
        case .offline:
            return ShoppingSurfaceMutationPlan(
                identity: identity,
                action: action,
                queuedMutation: offline,
                originalShoppingList: shoppingList,
                updatedShoppingList: updatedShoppingList
            )
        }
    }

    private static func mutationIdentity(for action: ShoppingSurfaceAction) -> ShoppingSurfaceMutationIdentity {
        switch action {
        case .addItem(_, _, _, _, _, let clientMutationID):
            ShoppingSurfaceMutationIdentity(kind: .addItem, clientMutationID: clientMutationID)
        case .setItemChecked(let itemID, _, let clientMutationID):
            ShoppingSurfaceMutationIdentity(kind: .setItemChecked, clientMutationID: clientMutationID, itemID: itemID)
        case .deleteItem(let itemID, let clientMutationID, _):
            ShoppingSurfaceMutationIdentity(kind: .deleteItem, clientMutationID: clientMutationID, itemID: itemID)
        case .addRecipeIngredients(_, _, _, let clientMutationID):
            ShoppingSurfaceMutationIdentity(kind: .addRecipeIngredients, clientMutationID: clientMutationID)
        case .clearCompleted(let clientMutationID, _):
            ShoppingSurfaceMutationIdentity(kind: .clearCompleted, clientMutationID: clientMutationID)
        case .clearAll(let clientMutationID, _):
            ShoppingSurfaceMutationIdentity(kind: .clearAll, clientMutationID: clientMutationID)
        }
    }

    private func removingItems(
        matching predicate: (ShoppingListItem) -> Bool,
        deletedAt: String
    ) throws -> ShoppingListState? {
        guard var updated = shoppingList else {
            return nil
        }

        for item in updated.receiptItems where predicate(item) {
            updated = try updated.removingItem(id: item.id, deletedAt: deletedAt)
        }

        return updated
    }

    private func deletePrompt(itemID: String) -> ShoppingActionConfirmationPrompt {
        let itemName = shoppingList?.item(id: itemID)?.name ?? "this item"
        return ShoppingActionConfirmationPrompt(
            title: "Remove \(itemName)?",
            message: "This removes the item from your shopping list and syncs the change across your devices.",
            confirmButtonTitle: "Remove Item",
            isDestructive: true
        )
    }

    private var clearCompletedPrompt: ShoppingActionConfirmationPrompt {
        ShoppingActionConfirmationPrompt(
            title: "Clear completed items?",
            message: "This removes checked items and syncs the change across your devices.",
            confirmButtonTitle: "Clear Completed",
            isDestructive: true
        )
    }

    private var clearAllPrompt: ShoppingActionConfirmationPrompt {
        ShoppingActionConfirmationPrompt(
            title: "Clear your whole shopping list?",
            message: "This removes every active item and syncs the change across your devices.",
            confirmButtonTitle: "Clear All",
            isDestructive: true
        )
    }

    private func nextActiveSortIndex() -> Int {
        ((shoppingList?.activeItems.map(\.sortIndex).max()) ?? -1) + 1
    }

    private func blocked(_ reason: String) -> ShoppingSurfaceMutationPlan {
        ShoppingSurfaceMutationPlan(blockedReason: reason)
    }

    private static func normalizedName(_ value: String) -> String {
        value.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func normalizedOptionalName(_ value: String?) -> String? {
        guard let normalized = value.map(normalizedName), !normalized.isEmpty else {
            return nil
        }

        return normalized
    }
}

extension ShoppingListState {
    init(readData: ShoppingListReadData) {
        self.init(
            id: readData.shoppingList.id,
            chef: readData.shoppingList.chef,
            items: readData.shoppingList.items,
            nextCursor: readData.nextCursor.rawValue,
            updatedAt: readData.shoppingList.updatedAt
        )
    }
}
