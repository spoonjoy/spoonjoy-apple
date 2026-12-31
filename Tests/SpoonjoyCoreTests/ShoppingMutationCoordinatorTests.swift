import Foundation
import Testing
@testable import SpoonjoyCore

@Suite("Shopping mutation coordinator")
struct ShoppingMutationCoordinatorTests {
    @MainActor
    @Test("optimism is immediate and remote writes stay FIFO")
    func optimismIsImmediateAndRemoteWritesStayFIFO() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        var visible = baseline
        var remotePaths: [String] = []
        let gate = ShoppingMutationTestGate()
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyApplied: { _ in },
            executeRemote: { request in
                remotePaths.append(request.pathComponents.joined(separator: "/"))
                try await gate.wait()
            },
            fetchShoppingList: { baseline },
            recordShoppingList: { visible = $0 },
            sleep: ShoppingAddTestDeadline().sleep
        )
        let limit = endLongWaits(in: coordinator)
        defer { limit.cancel() }

        let first = try viewModel(visible).plan(.setItemChecked(
            itemID: "item_lemons",
            checked: true,
            clientMutationID: "cm_fifo_a"
        ))
        let firstTask = Task { try await coordinator.submit(first) }
        await gate.waitUntilEntered(count: 1)
        #expect(visible.item(id: "item_lemons")?.checked == true)

        let second = try viewModel(visible).plan(.addItem(
            name: "mint",
            quantity: 1,
            unit: "bunch",
            categoryKey: "produce",
            iconKey: nil,
            clientMutationID: "cm_fifo_b"
        ))
        let secondTask = Task { try await coordinator.submit(second) }
        await Task.yield()
        #expect(visible.item(id: "item_local_cm_fifo_b")?.name == "mint")
        #expect(remotePaths == ["api/v1/shopping-list/items/item_lemons"])

        await gate.resumeNext()
        await gate.waitUntilEntered(count: 2)
        #expect(remotePaths == [
            "api/v1/shopping-list/items/item_lemons",
            "api/v1/shopping-list/items"
        ])
        await gate.resumeNext()

        #expect(try await firstTask.value == .synced)
        #expect(try await secondTask.value == .synced)
    }

    @MainActor
    @Test("solo definite rejection rolls back without a targeted read")
    func soloDefiniteRejectionRollsBackWithoutTargetedRead() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        var visible = baseline
        var readCount = 0
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyApplied: { _ in },
            executeRemote: { _ in throw ShoppingMutationCoordinatorTestError.rejected },
            fetchShoppingList: {
                readCount += 1
                return baseline
            },
            recordShoppingList: { visible = $0 },
            sleep: neverRunsOut
        )
        let plan = try viewModel(visible).plan(.setItemChecked(
            itemID: "item_lemons",
            checked: true,
            clientMutationID: "cm_solo_reject"
        ))

        await #expect(throws: ShoppingMutationCoordinatorTestError.rejected) {
            try await coordinator.submit(plan)
        }
        #expect(readCount == 0)
        #expect(visible == baseline)
    }

    @MainActor
    @Test("rejection with later work performs one targeted read without clobbering later optimism")
    func rejectionWithLaterWorkReadsOnceAndPreservesLaterOptimism() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        var visible = baseline
        var readCount = 0
        var feedback: ShoppingMutationFeedback?
        let gate = ShoppingMutationTestGate(firstResult: .failure(ShoppingMutationCoordinatorTestError.rejected))
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyApplied: { _ in },
            executeRemote: { _ in try await gate.wait() },
            fetchShoppingList: {
                readCount += 1
                return baseline
            },
            recordShoppingList: { visible = $0 },
            recordFeedback: { feedback = $0 },
            sleep: ShoppingAddTestDeadline().sleep
        )
        let limit = endLongWaits(in: coordinator)
        defer { limit.cancel() }
        let first = try viewModel(visible).plan(.setItemChecked(
            itemID: "item_lemons",
            checked: true,
            clientMutationID: "cm_reject_a"
        ))
        let firstTask = Task { try await coordinator.submit(first) }
        await gate.waitUntilEntered(count: 1)

        let second = try viewModel(visible).plan(.addItem(
            name: "mint",
            quantity: nil,
            unit: nil,
            categoryKey: nil,
            iconKey: nil,
            clientMutationID: "cm_reject_b"
        ))
        let secondTask = Task { try await coordinator.submit(second) }
        await Task.yield()
        await gate.resumeNext()
        await gate.waitUntilEntered(count: 2)

        await #expect(throws: ShoppingMutationCoordinatorTestError.rejected) {
            try await firstTask.value
        }
        #expect(readCount == 1)
        #expect(visible.item(id: "item_lemons")?.checked == false)
        #expect(visible.item(id: "item_local_cm_reject_b")?.name == "mint")

        await gate.resumeNext()
        #expect(try await secondTask.value == .synced)
        #expect(feedback?.identity == first.identity)
        #expect(feedback?.state == .failed)
        #expect(feedback?.title == "Couldn't move lemons to Basket")
        #expect(feedback?.message == "Try again in a moment.")
        #expect(feedback?.isFinishedByRecovery == false)
    }

    @MainActor
    @Test("rejection blocks later work that targets its optimistic local item")
    func rejectionBlocksDependentLocalItemWorkBeforeRemote() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        var visible = baseline
        var readCount = 0
        var remotePaths: [String] = []
        let gate = ShoppingMutationTestGate(firstResult: .failure(ShoppingMutationCoordinatorTestError.rejected))
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyApplied: { _ in },
            executeRemote: { request in
                remotePaths.append(request.pathComponents.joined(separator: "/"))
                try await gate.wait()
            },
            fetchShoppingList: {
                readCount += 1
                return baseline
            },
            recordShoppingList: { visible = $0 },
            sleep: ShoppingAddTestDeadline().sleep
        )
        let limit = endLongWaits(in: coordinator)
        defer { limit.cancel() }
        let add = try viewModel(baseline).plan(.addItem(
            name: "mint",
            quantity: 1,
            unit: "bunch",
            categoryKey: "produce",
            iconKey: "leaf",
            clientMutationID: "cm_dependency_a"
        ))
        let addTask = Task { try await coordinator.submit(add) }
        await gate.waitUntilEntered(count: 1)
        let check = try viewModel(visible).plan(.setItemChecked(
            itemID: "item_local_cm_dependency_a",
            checked: true,
            clientMutationID: "cm_dependency_b"
        ))
        let checkTask = Task { try await coordinator.submit(check) }
        await gate.resumeNext()

        await #expect(throws: ShoppingMutationCoordinatorTestError.rejected) {
            try await addTask.value
        }
        await #expect(throws: ShoppingMutationCoordinatorError.dependencyRejected(check.identity)) {
            try await checkTask.value
        }
        #expect(readCount == 1)
        #expect(remotePaths == ["api/v1/shopping-list/items"])
        #expect(visible.item(id: "item_local_cm_dependency_a") == nil)
    }

    @MainActor
    @Test("confirmed write with failed reconciliation keeps optimistic state")
    func confirmedWriteWithFailedReconciliationKeepsOptimisticState() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        var visible = baseline
        var feedback: ShoppingMutationFeedback?
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyApplied: { _ in },
            executeRemote: { _ in },
            fetchShoppingList: { throw ShoppingMutationCoordinatorTestError.readFailed },
            recordShoppingList: { visible = $0 },
            recordFeedback: { feedback = $0 },
            sleep: neverRunsOut
        )
        let plan = try viewModel(visible).plan(.setItemChecked(
            itemID: "item_lemons",
            checked: true,
            clientMutationID: "cm_confirmed_read_failed"
        ))

        #expect(try await coordinator.submit(plan) == .recovering)
        #expect(visible.item(id: "item_lemons")?.checked == true)
        #expect(feedback?.title == "Your change was saved")
        #expect(feedback?.message == "The list here may be out of date. Retry to refresh it.")
    }

    @MainActor
    @Test("a successful retry clears only the matching retained failure")
    func successfulRetryClearsMatchingRetainedFailure() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        var visible = baseline
        var attempts = 0
        var feedback: ShoppingMutationFeedback?
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyApplied: { _ in },
            executeRemote: { _ in
                attempts += 1
                if attempts == 1 { throw ShoppingMutationCoordinatorTestError.rejected }
            },
            fetchShoppingList: { visible },
            recordShoppingList: { visible = $0 },
            recordFeedback: { feedback = $0 },
            sleep: neverRunsOut
        )
        let failed = try viewModel(baseline).plan(.setItemChecked(
            itemID: "item_lemons",
            checked: true,
            clientMutationID: "cm_retry_target_failed"
        ))
        await #expect(throws: ShoppingMutationCoordinatorTestError.rejected) {
            try await coordinator.submit(failed)
        }
        #expect(feedback?.state == .failed)

        let retry = try viewModel(visible).plan(.setItemChecked(
            itemID: "item_lemons",
            checked: true,
            clientMutationID: "cm_retry_target_succeeded"
        ))
        #expect(try await coordinator.submit(retry) == .synced)
        #expect(feedback == nil)
    }

    @MainActor
    @Test("rapid plans from the same rendered snapshot compose optimism monotonically")
    func rapidPlansFromSameSnapshotComposeMonotonically() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        var visible = baseline
        let gate = ShoppingMutationTestGate()
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyApplied: { _ in },
            executeRemote: { _ in try await gate.wait() },
            fetchShoppingList: { visible },
            recordShoppingList: { visible = $0 },
            sleep: ShoppingAddTestDeadline().sleep
        )
        let limit = endLongWaits(in: coordinator)
        defer { limit.cancel() }
        let staleViewModel = viewModel(baseline)
        let first = try staleViewModel.plan(.setItemChecked(
            itemID: "item_lemons",
            checked: true,
            clientMutationID: "cm_rapid_a"
        ))
        let second = try staleViewModel.plan(.addItem(
            name: "mint",
            quantity: nil,
            unit: nil,
            categoryKey: "produce",
            iconKey: "leaf",
            clientMutationID: "cm_rapid_b"
        ))

        let firstTask = Task { try await coordinator.submit(first) }
        await gate.waitUntilEntered(count: 1)
        let secondTask = Task { try await coordinator.submit(second) }
        await Task.yield()

        #expect(visible.item(id: "item_lemons")?.checked == true)
        #expect(visible.item(id: "item_local_cm_rapid_b")?.name == "mint")

        await gate.resumeNext()
        await gate.waitUntilEntered(count: 2)
        await gate.resumeNext()
        _ = try await firstTask.value
        _ = try await secondTask.value
    }

    @MainActor
    @Test("offline transition queues later optimistic work without another remote write")
    func offlineTransitionQueuesLaterWorkWithoutRemoteWrite() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        var visible = baseline
        var remoteCount = 0
        var persistedIDs: [String] = []
        let offline = APITransportError(
            kind: .offline,
            requestID: nil,
            statusCode: nil,
            apiError: nil,
            retryDecision: .retrySameRequest(afterSeconds: nil)
        )
        let gate = ShoppingMutationTestGate(firstResult: .failure(offline))
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyApplied: { mutation in persistedIDs.append(mutation.clientMutationID) },
            executeRemote: { _ in
                remoteCount += 1
                try await gate.wait()
            },
            fetchShoppingList: { baseline },
            recordShoppingList: { visible = $0 },
            sleep: ShoppingAddTestDeadline().sleep
        )
        let limit = endLongWaits(in: coordinator)
        defer { limit.cancel() }
        let first = try viewModel(baseline).plan(.setItemChecked(
            itemID: "item_lemons",
            checked: true,
            clientMutationID: "cm_offline_a"
        ))
        let firstTask = Task { try await coordinator.submit(first) }
        await gate.waitUntilEntered(count: 1)
        let second = try viewModel(visible).plan(.addItem(
            name: "mint",
            quantity: nil,
            unit: nil,
            categoryKey: "produce",
            iconKey: "leaf",
            clientMutationID: "cm_offline_b"
        ))
        let secondTask = Task { try await coordinator.submit(second) }
        await gate.resumeNext()

        #expect(try await firstTask.value == .queuedForSync)
        #expect(try await secondTask.value == .queuedForSync)
        #expect(remoteCount == 1)
        #expect(persistedIDs == ["cm_offline_a", "cm_offline_b"])
    }

    @MainActor
    @Test("an idle coordinator never carries one account baseline into the next account")
    func idleCoordinatorDoesNotCrossAccountBoundary() async throws {
        let firstAccount = try ShoppingListState.decodeFromBundle()
        let secondAccount = ShoppingListState(
            id: "shopping_second_account",
            chef: firstAccount.chef,
            items: [],
            nextCursor: "second-cursor",
            updatedAt: "2026-08-21T21:00:00.000Z"
        )
        var visible = firstAccount
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyApplied: { _ in },
            executeRemote: { _ in },
            fetchShoppingList: { visible },
            recordShoppingList: { visible = $0 },
            sleep: neverRunsOut
        )

        let firstPlan = try viewModel(firstAccount).plan(.setItemChecked(
            itemID: "item_lemons",
            checked: true,
            clientMutationID: "cm_first_account"
        ))
        _ = try await coordinator.submit(firstPlan)
        visible = secondAccount

        let secondPlan = try viewModel(secondAccount).plan(.addItem(
            name: "sage",
            quantity: nil,
            unit: nil,
            categoryKey: "produce",
            iconKey: "leaf",
            clientMutationID: "cm_second_account"
        ))
        _ = try await coordinator.submit(secondPlan)

        #expect(visible.id == secondAccount.id)
        #expect(visible.item(id: "item_lemons") == nil)
        #expect(visible.item(id: "item_local_cm_second_account")?.name == "sage")
    }

    @MainActor
    @Test("rapid clear completed reduces the latest journal state instead of a stale plan snapshot")
    func rapidClearCompletedPreservesLaterActiveOptimism() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        var visible = baseline
        let gate = ShoppingMutationTestGate()
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyApplied: { _ in },
            executeRemote: { _ in try await gate.wait() },
            fetchShoppingList: { visible },
            recordShoppingList: { visible = $0 },
            sleep: ShoppingAddTestDeadline().sleep
        )
        let limit = endLongWaits(in: coordinator)
        defer { limit.cancel() }
        let staleViewModel = viewModel(baseline)
        let add = try staleViewModel.plan(.addItem(
            name: "sage",
            quantity: nil,
            unit: nil,
            categoryKey: "produce",
            iconKey: "leaf",
            clientMutationID: "cm_before_clear"
        ))
        let clear = try staleViewModel.plan(.clearCompleted(
            clientMutationID: "cm_clear_completed",
            confirmation: .confirmed
        ))

        let addTask = Task { try await coordinator.submit(add) }
        await gate.waitUntilEntered(count: 1)
        let clearTask = Task { try await coordinator.submit(clear) }
        await Task.yield()

        #expect(visible.item(id: "item_local_cm_before_clear")?.name == "sage")
        #expect(visible.completedItems.isEmpty)

        await gate.resumeNext()
        await gate.waitUntilEntered(count: 2)
        await gate.resumeNext()
        _ = try await addTask.value
        _ = try await clearTask.value
    }

    @MainActor
    @Test("offline transition persists the failing and later work as one ordered atomic batch")
    func offlineTransitionPersistsOneAtomicBatch() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        var batches: [[String]] = []
        let offline = APITransportError(
            kind: .offline,
            requestID: nil,
            statusCode: nil,
            apiError: nil,
            retryDecision: .retrySameRequest(afterSeconds: nil)
        )
        let gate = ShoppingMutationTestGate(firstResult: .failure(offline))
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyAppliedBatch: { batch in
                batches.append(batch.map(\.clientMutationID))
            },
            executeRemote: { _ in try await gate.wait() },
            fetchShoppingList: { baseline },
            recordShoppingList: { _ in },
            sleep: ShoppingAddTestDeadline().sleep
        )
        let limit = endLongWaits(in: coordinator)
        defer { limit.cancel() }
        let first = try viewModel(baseline).plan(.setItemChecked(
            itemID: "item_lemons",
            checked: true,
            clientMutationID: "cm_atomic_a"
        ))
        let second = try viewModel(baseline).plan(.addItem(
            name: "sage",
            quantity: nil,
            unit: nil,
            categoryKey: "produce",
            iconKey: "leaf",
            clientMutationID: "cm_atomic_b"
        ))

        let firstTask = Task { try await coordinator.submit(first) }
        await gate.waitUntilEntered(count: 1)
        let secondTask = Task { try await coordinator.submit(second) }
        await gate.resumeNext()

        #expect(try await firstTask.value == .queuedForSync)
        #expect(try await secondTask.value == .queuedForSync)
        #expect(batches == [["cm_atomic_a", "cm_atomic_b"]])
    }

    @MainActor
    @Test("cancelled transport stays optimistic and exposes hidden same-ID recovery")
    func cancellationStaysOptimisticForSameIDRecovery() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        var visible = baseline
        var feedback: ShoppingMutationFeedback?
        let cancelled = APITransportError(
            kind: .cancelled,
            requestID: nil,
            statusCode: nil,
            apiError: nil,
            retryDecision: .doNotRetry
        )
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyAppliedBatch: { _ in },
            executeRemote: { _ in throw cancelled },
            fetchShoppingList: { throw ShoppingMutationCoordinatorTestError.readFailed },
            recordShoppingList: { visible = $0 },
            recordFeedback: { feedback = $0 },
            sleep: neverRunsOut
        )
        let plan = try viewModel(baseline).plan(.setItemChecked(
            itemID: "item_lemons",
            checked: true,
            clientMutationID: "cm_cancelled"
        ))

        #expect(try await coordinator.submit(plan) == .recovering)
        #expect(visible.item(id: "item_lemons")?.isEffectivelyChecked == true)
        #expect(feedback?.state == .recovering)
        #expect(feedback?.title == "Spoonjoy tried to move lemons to Basket")
        #expect(feedback?.message == "There's no answer yet, so it may not be saved. Retry to check.")
        #expect(feedback?.isFinishedByRecovery == true)
        #expect(feedback?.retryIntent == .reconcileThenReplaySameID(plan.identity))
    }

    @MainActor
    @Test("failed atomic persistence retries only the identical batch")
    func persistenceFailureRetriesOnlyIdenticalBatch() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        var attempts: [[String]] = []
        var shouldFail = true
        var remoteCount = 0
        var feedback: ShoppingMutationFeedback?
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyAppliedBatch: { batch in
                attempts.append(batch.map(\.clientMutationID))
                if shouldFail {
                    shouldFail = false
                    throw ShoppingMutationCoordinatorTestError.persistenceFailed
                }
            },
            executeRemote: { _ in remoteCount += 1 },
            fetchShoppingList: { baseline },
            recordShoppingList: { _ in },
            recordFeedback: { feedback = $0 },
            sleep: neverRunsOut
        )
        let offlinePlan = try ShoppingSurfaceViewModel(
            shoppingList: baseline,
            queuedMutations: [],
            conflicts: [],
            connectivity: .offline,
            now: { "2026-08-21T20:00:00.000Z" }
        ).plan(.addItem(
            name: "sage",
            quantity: nil,
            unit: nil,
            categoryKey: "produce",
            iconKey: "leaf",
            clientMutationID: "cm_persist_retry"
        ))

        await #expect(throws: ShoppingMutationCoordinatorError.unsaved) {
            try await coordinator.submit(offlinePlan)
        }
        #expect(feedback?.title == "Couldn't save your shopping changes")
        #expect(feedback?.message == "They're on this list but not saved yet. Retry before you close Spoonjoy.")
        #expect(feedback?.isFinishedByRecovery == true)
        #expect(try await coordinator.retryCurrentRecovery() == .queuedForSync)
        #expect(try await coordinator.retryPendingPersistence() == .synced)
        #expect(attempts == [["cm_persist_retry"], ["cm_persist_retry"]])
        #expect(remoteCount == 0)
    }

    @MainActor
    @Test("a sync is asked for each time waiting changes are saved, so the ones made during a sync are sent too")
    func everySaveAsksForASync() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        var visible = baseline
        var saves = 0
        var syncRequests: [Int] = []
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyAppliedBatch: { _ in
                saves += 1
                if saves == 2 { throw ShoppingMutationCoordinatorTestError.persistenceFailed }
            },
            executeRemote: { _ in },
            fetchShoppingList: { baseline },
            recordShoppingList: { visible = $0 },
            requestSync: { syncRequests.append(saves) },
            sleep: neverRunsOut
        )
        func queue(_ name: String) async throws -> ShoppingSurfaceMutationOutcome {
            try await coordinator.submit(viewModel(visible, connectivity: .offline).plan(.addItem(
                name: name, quantity: nil, unit: nil, categoryKey: nil, iconKey: nil, clientMutationID: "cm_\(name)"
            )))
        }
        #expect(try await queue("mint") == .queuedForSync)
        #expect(syncRequests == [1])
        await #expect(throws: ShoppingMutationCoordinatorError.unsaved) { try await queue("sage") }
        #expect(syncRequests == [1])
        #expect(try await coordinator.retryCurrentRecovery() == .queuedForSync)
        #expect(syncRequests == [1, 3])
    }

    @MainActor
    @Test("scope reset cancels in-flight work before another environment can emit")
    func scopeResetCancelsInFlightJournal() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        let gate = ShoppingMutationTestGate()
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyAppliedBatch: { _ in },
            executeRemote: { _ in try await gate.wait() },
            fetchShoppingList: { baseline },
            recordShoppingList: { _ in },
            sleep: neverRunsOut
        )
        let limit = endLongWaits(in: coordinator)
        defer { limit.cancel() }
        let plan = try viewModel(baseline).plan(.setItemChecked(
            itemID: "item_lemons",
            checked: true,
            clientMutationID: "cm_scope_reset"
        ))
        let task = Task { try await coordinator.submit(plan) }
        await gate.waitUntilEntered(count: 1)

        coordinator.resetScope()
        await #expect(throws: CancellationError.self) {
            try await task.value
        }
        await gate.resumeNext()
    }

    /// Where a change can be when the next cook takes over.
    enum ResetPoint: CaseIterable, Sendable {
        case savingOffline, savingOfflineFails, readingAfterSuccess, readingAfterNoAnswer, readingAfterRefusal
        case retryReading, retrySending, retryReadingAgain, retrySaving
    }

    @MainActor
    @Test("a scope reset at any point answers every waiting change and leaves nothing to try again", arguments: ResetPoint.allCases)
    func scopeResetAtAnyPoint(_ point: ResetPoint) async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        let gate = ShoppingMutationTestGate(
            firstResult: point == .savingOfflineFails ? .failure(ShoppingMutationCoordinatorTestError.persistenceFailed) : .success(())
        )
        let noAnswer = APITransportError(
            kind: .networkFailure, requestID: nil, statusCode: nil, apiError: nil, retryDecision: .retrySameRequest(afterSeconds: nil)
        )
        let isRetry = [.retryReading, .retrySending, .retryReadingAgain, .retrySaving].contains(point)
        var saves = 0, sends = 0, reads = 0, shown = 0
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyAppliedBatch: { _ in
                saves += 1
                if point == .retrySaving, saves == 1 { throw ShoppingMutationCoordinatorTestError.persistenceFailed }
                try await gate.wait()
            },
            executeRemote: { _ in
                sends += 1
                switch point {
                case .readingAfterRefusal: throw ShoppingMutationCoordinatorTestError.rejected
                case .readingAfterNoAnswer: throw noAnswer
                case .retrySending where sends == 2: try await gate.wait()
                default: if isRetry, sends == 1 { throw noAnswer }
                }
            },
            fetchShoppingList: {
                reads += 1
                // A retry reads before and after it sends. The read before it is the change's own.
                if isRetry, reads == 1 { throw ShoppingMutationCoordinatorTestError.readFailed }
                if !isRetry || (point == .retryReading && reads == 2) || (point == .retryReadingAgain && reads == 3) {
                    try await gate.wait()
                }
                return baseline
            },
            recordShoppingList: { _ in shown += 1 },
            sleep: neverRunsOut
        )
        let isSaved = [.savingOffline, .savingOfflineFails, .retrySaving].contains(point)
        let model = ShoppingSurfaceViewModel(
            shoppingList: baseline, queuedMutations: [], conflicts: [], connectivity: isSaved ? .offline : .online,
            now: { "2026-08-21T20:00:00.000Z" }
        )
        let plan = try model.plan(.setItemChecked(itemID: "item_lemons", checked: true, clientMutationID: "cm_reset"))
        let running: [Task<ShoppingSurfaceMutationOutcome, Error>]
        if isRetry {
            _ = try? await coordinator.submit(plan)
            running = [Task { try await coordinator.retryCurrentRecovery() }]
        } else {
            // The second waits behind the first.
            let second = try model.plan(.setItemChecked(itemID: "item_lemons", checked: true, clientMutationID: "cm_reset_2"))
            running = [Task { try await coordinator.submit(plan) }, Task { try await coordinator.submit(second) }]
        }
        await gate.waitUntilEntered(count: 1)

        coordinator.resetScope()
        let shownBeforeReset = shown, sentBeforeReset = sends
        await gate.resumeNext()
        for task in running {
            _ = await task.result
        }
        #expect(shown == shownBeforeReset, "the last cook's list is shown to the next one")
        #expect(try await coordinator.retryCurrentRecovery() == .synced, "nothing is left to try again")
        #expect(sends == sentBeforeReset, "the last cook's change is sent again")
    }

    /// Where a change can be when the person on screen changes.
    enum WaitingPoint: CaseIterable, Sendable {
        case readAfterSending, failedReadAfterSending, readAfterRefusal, readAfterLostAnswer, saving, failedSaving
    }

    @MainActor
    @Test("a change the reset overtakes ends there, and nothing of it comes back", arguments: WaitingPoint.allCases)
    func resetOvertakesAChange(point: WaitingPoint) async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        let fails = [.failedReadAfterSending, .failedSaving].contains(point)
        let gate = ShoppingMutationTestGate(firstResult: fails ? .failure(ShoppingMutationCoordinatorTestError.readFailed) : .success(()))
        let kind: APITransportErrorKind = [.saving, .failedSaving].contains(point) ? .offline : .cancelled
        var shown = 0
        var feedback: ShoppingMutationFeedback?
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyAppliedBatch: { _ in try await gate.wait() },
            executeRemote: { _ in
                if point == .readAfterRefusal { throw ShoppingMutationCoordinatorTestError.rejected }
                if ![.readAfterSending, .failedReadAfterSending].contains(point) {
                    throw APITransportError(kind: kind, requestID: nil, statusCode: nil, apiError: nil, retryDecision: .doNotRetry)
                }
            },
            fetchShoppingList: {
                try await gate.wait()
                return baseline
            },
            recordShoppingList: { _ in shown += 1 },
            recordFeedback: { feedback = $0 },
            sleep: ShoppingAddTestDeadline().sleep
        )
        let plans = try ["cm_first", "cm_second"].map {
            try viewModel(baseline).plan(.addItem(name: $0, quantity: nil, unit: nil, categoryKey: nil, iconKey: nil, clientMutationID: $0))
        }
        let tasks = plans.map { plan in Task { try await coordinator.submit(plan) } }
        await gate.waitUntilEntered(count: 1)
        let shownBefore = shown
        let unsent = coordinator.resetScope().map(\.clientMutationID)
        // The first is the caller's to keep too, unless the server has answered it.
        let isAnswered = [.readAfterSending, .failedReadAfterSending, .readAfterRefusal].contains(point)
        #expect(unsent == (isAnswered ? ["cm_second"] : ["cm_first", "cm_second"]))
        await gate.resumeNext()
        for task in tasks {
            await #expect(throws: (any Error).self) { try await task.value }
        }
        #expect(shown == shownBefore)
        #expect(feedback == nil)
        #expect(try await coordinator.retryCurrentRecovery() == .synced)
    }

    /// What the server says to an add: nothing, that it was made, or that it wasn't.
    enum AddAnswer: CaseIterable, Sendable {
        case made, lost, refused

        var error: APITransportError? {
            switch self {
            case .made: nil
            case .lost: ShoppingMutationCoordinatorTests.cancelled
            case .refused: ShoppingMutationCoordinatorTests.refusal(status: 400)
            }
        }
    }

    @MainActor
    @Test("a check waiting on an add leaves with that add, or not at all if the add was refused", arguments: AddAnswer.allCases)
    func resetKeepsAnAddWithItsCheck(answer: AddAnswer) async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        let gate = ShoppingMutationTestGate()
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyApplied: { _ in },
            executeRemote: { _ in if let error = answer.error { throw error } },
            fetchShoppingList: {
                try await gate.wait()
                return baseline
            },
            recordShoppingList: { _ in },
            sleep: ShoppingAddTestDeadline().sleep
        )
        let limit = endLongWaits(in: coordinator)
        defer { limit.cancel() }
        let mint = try addPlan("mint", to: baseline)
        let check = try viewModel(#require(mint.updatedShoppingList)).plan(.setItemChecked(itemID: "item_local_cm_mint", checked: true, clientMutationID: "cm_check_mint"))
        let tasks = [mint, check].map { plan in Task { try await coordinator.submit(plan) } }
        await gate.waitUntilEntered(count: 1)
        #expect(coordinator.resetScope().map(\.clientMutationID) == (answer == .refused ? [] : ["cm_mint", "cm_check_mint"]))
        await gate.resumeNext()
        for task in tasks {
            await #expect(throws: CancellationError.self) { try await task.value }
        }
        #expect(coordinator.resetScope().isEmpty)
    }

    @MainActor
    @Test("an add waiting on Retry leaves with the check that names it, and alone only if it may not have been made", arguments: [AddAnswer.made, .lost], [false, true])
    func resetKeepsAnAddWaitingOnRetry(answer: AddAnswer, isChecked: Bool) async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        var visible = baseline
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyApplied: { _ in },
            executeRemote: { _ in if let error = answer.error { throw error } },
            fetchShoppingList: {
                if answer == .made { throw ShoppingMutationCoordinatorTestError.readFailed }
                return baseline
            },
            recordShoppingList: { visible = $0 },
            sleep: neverRunsOut
        )
        let limit = endLongWaits(in: coordinator)
        defer { limit.cancel() }
        #expect(try await coordinator.submit(recipePlan("mint", to: baseline)) == .recovering)
        guard isChecked else {
            #expect(coordinator.resetScope().map(\.clientMutationID) == (answer == .made ? [] : ["cm_mint"]))
            return
        }
        let plan = try viewModel(visible).plan(.setItemChecked(itemID: "item_local_cm_mint-ingredient-1", checked: true, clientMutationID: "cm_check_mint"))
        let check = Task { try await coordinator.submit(plan) }
        try await DraftsBeforeFirstSyncTests.wait(for: "the check to be in line") { visible.item(id: "item_local_cm_mint-ingredient-1")?.isEffectivelyChecked == true }
        #expect(coordinator.resetScope().map(\.clientMutationID) == ["cm_mint", "cm_check_mint"])
        await #expect(throws: CancellationError.self) { try await check.value }
    }

    @MainActor
    @Test("a change that finds no session is saved with the ones behind it, as the server never turned it down", arguments: [
        TokenRefreshError.missingSession, TokenRefreshError.sessionExpired,
        APITransportError(kind: .apiError, requestID: nil, statusCode: 401, apiError: nil, retryDecision: .refreshAuthentication)
    ] as [any Error])
    func missingSessionSavesTheChanges(error: any Error) async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        var saved: [String] = []
        var feedback: ShoppingMutationFeedback?
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyApplied: { saved.append($0.clientMutationID) },
            executeRemote: { _ in throw error },
            fetchShoppingList: { throw error },
            recordShoppingList: { _ in },
            recordFeedback: { feedback = $0 },
            sleep: neverRunsOut
        )
        let tasks = try ["mint", "sage"].map { name in
            let plan = try addPlan(name, to: baseline)
            return Task { try await coordinator.submit(plan) }
        }
        for task in tasks {
            #expect(try await task.value == .queuedForSync)
        }
        #expect(saved == ["cm_mint", "cm_sage"])
        #expect(feedback == nil)
    }

    @MainActor
    @Test("an add with no answer is saved ahead of the Clear All made after it, so it can't come back", arguments: [false, true], [false, true])
    func lostAddIsSavedBeforeTheClear(offline: Bool, failsToSaveFirst: Bool) async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        var visible = baseline
        var writes = 0
        var attempts: [[String]] = []
        var feedback: ShoppingMutationFeedback?
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyAppliedBatch: { batch in
                attempts.append(batch.map(\.clientMutationID))
                if failsToSaveFirst, attempts.count == 1 { throw ShoppingMutationCoordinatorTestError.persistenceFailed }
            },
            executeRemote: { _ in
                writes += 1
                throw Self.cancelled
            },
            fetchShoppingList: { baseline },
            recordShoppingList: { visible = $0 },
            recordFeedback: { feedback = $0 },
            sleep: neverRunsOut
        )
        let limit = endLongWaits(in: coordinator)
        defer { limit.cancel() }
        #expect(try await coordinator.submit(recipePlan("mint", to: baseline)) == .recovering)
        let clear = try viewModel(visible, connectivity: offline ? .offline : .online)
            .plan(.clearAll(clientMutationID: "cm_clear", confirmation: .confirmed))
        if failsToSaveFirst {
            await #expect(throws: ShoppingMutationCoordinatorError.unsaved) { try await coordinator.submit(clear) }
            #expect(feedback?.retryIntent == .persistAlreadyAppliedBatch(["cm_mint", "cm_clear"]))
            #expect(try await coordinator.retryCurrentRecovery() == .queuedForSync)
        } else {
            #expect(try await coordinator.submit(clear) == .queuedForSync)
        }
        #expect(attempts == Array(repeating: ["cm_mint", "cm_clear"], count: failsToSaveFirst ? 2 : 1))
        #expect(writes == 1)
        #expect(visible.activeItems.isEmpty)
        #expect(feedback == nil)
        // The queue has both now, so neither is handed over again.
        #expect(coordinator.resetScope().isEmpty)
    }

    @MainActor
    @Test("a change to try again stays when its sign-in is refused, as the server never turned it down")
    func refusedSignInKeepsTheRetry() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        let signInRefused = APITransportError(kind: .apiError, requestID: nil, statusCode: 401, apiError: nil, retryDecision: .refreshAuthentication)
        var writes = 0
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyApplied: { _ in },
            executeRemote: { _ in
                writes += 1
                throw writes == 1 ? Self.cancelled : signInRefused
            },
            fetchShoppingList: { baseline },
            recordShoppingList: { _ in },
            sleep: neverRunsOut
        )
        #expect(try await coordinator.submit(recipePlan("mint", to: baseline)) == .recovering)
        await #expect(throws: signInRefused) { try await coordinator.retryCurrentRecovery() }
        #expect(coordinator.resetScope().map(\.clientMutationID) == ["cm_mint"])
    }

    @MainActor
    @Test("changes that couldn't be sent or saved leave in the order they were made")
    func resetKeepsTheOrder() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyApplied: { _ in throw ShoppingMutationCoordinatorTestError.persistenceFailed },
            executeRemote: { _ in throw Self.cancelled },
            fetchShoppingList: { baseline },
            recordShoppingList: { _ in },
            sleep: neverRunsOut
        )
        let limit = endLongWaits(in: coordinator)
        defer { limit.cancel() }
        #expect(try await coordinator.submit(recipePlan("mint", to: baseline)) == .recovering)
        await #expect(throws: ShoppingMutationCoordinatorError.unsaved) { try await coordinator.submit(addPlan("sage", to: baseline)) }
        #expect(coordinator.resetScope().map(\.clientMutationID) == ["cm_mint", "cm_sage"])
    }

    @MainActor
    @Test("a retry the reset overtakes stops, whichever answer it waits for", arguments: 1...3)
    func resetOvertakesARetry(waitingFor step: Int) async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        let gate = ShoppingMutationTestGate()
        var steps: Int?
        let pause: @MainActor () async throws -> Void = {
            guard let done = steps else { return }
            steps = done + 1
            if done + 1 == step { try await gate.wait() }
        }
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyApplied: { _ in },
            executeRemote: { _ in
                guard steps != nil else {
                    throw APITransportError(kind: .cancelled, requestID: nil, statusCode: nil, apiError: nil, retryDecision: .doNotRetry)
                }
                try await pause()
            },
            fetchShoppingList: {
                try await pause()
                return baseline
            },
            recordShoppingList: { _ in },
            sleep: ShoppingAddTestDeadline().sleep
        )
        let plan = try withoutSavedCopies(baseline).plan(.addItem(name: "mint", quantity: nil, unit: nil, categoryKey: nil, iconKey: nil, clientMutationID: "cm_retry"))
        #expect(try await coordinator.submit(plan) == .recovering)
        steps = 0
        let retry = Task { try await coordinator.retryCurrentRecovery() }
        await gate.waitUntilEntered(count: 1)
        coordinator.resetScope()
        await gate.resumeNext()
        await #expect(throws: CancellationError.self) { try await retry.value }
        #expect(steps == step)
        #expect(try await coordinator.retryCurrentRecovery() == .synced)
    }

    @MainActor
    @Test("a change about to be sent when its maker leaves is never sent, as it would go out as whoever is next")
    func changeAboutToBeSentStaysWithItsMaker() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        let gate = ShoppingMutationTestGate()
        let signedIn = SignedInCoordinator()
        var visible = baseline
        var sends = 0
        var hasRead = false
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyApplied: { _ in },
            executeRemote: { _ in
                sends += 1
                try await gate.wait()
            },
            fetchShoppingList: {
                hasRead = true
                return baseline
            },
            recordShoppingList: { list in
                visible = list
                guard hasRead else { return }
                hasRead = false
                // Runs after the next change has its turn, and before its request begins.
                Task { @MainActor in
                    signedIn.kept = signedIn.coordinator?.resetScope().map(\.clientMutationID) ?? []
                }
            },
            sleep: ShoppingAddTestDeadline().sleep
        )
        signedIn.coordinator = coordinator
        let (milk, soap) = (try addPlan("milk", to: baseline), try addPlan("soap", to: baseline))
        let first = Task { try await coordinator.submit(milk) }
        await gate.waitUntilEntered(count: 1)
        let second = Task { try await coordinator.submit(soap) }
        while !visible.receiptItems.contains(where: { $0.name == "soap" }) { await Task.yield() }
        await gate.resumeNext()

        #expect(try await first.value == .synced)
        await #expect(throws: CancellationError.self) { try await second.value }
        for _ in 0..<20 { await Task.yield() }
        #expect(signedIn.kept == ["cm_soap"])
        #expect(sends == 1)
    }

    @MainActor
    @Test("a retry whose change was settled while it was sent again leaves the others alone", arguments: [false, true])
    func retryOfASettledChange(anotherWaits: Bool) async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        let gate = ShoppingMutationTestGate()
        var server = baseline
        var sentAgain: Int?
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyApplied: { _ in },
            executeRemote: { _ in
                guard let sent = sentAgain else {
                    throw APITransportError(kind: .cancelled, requestID: nil, statusCode: nil, apiError: nil, retryDecision: .doNotRetry)
                }
                sentAgain = sent + 1
                if sent == 0 { try await gate.wait() }
            },
            fetchShoppingList: { server },
            recordShoppingList: { _ in },
            sleep: ShoppingAddTestDeadline().sleep
        )
        let mint = try withoutSavedCopies(baseline).plan(.addItem(name: "mint", quantity: 1, unit: "bunch", categoryKey: "produce", iconKey: nil, clientMutationID: "cm_settled"))
        #expect(try await coordinator.submit(mint) == .recovering)
        if anotherWaits {
            let basil = try withoutSavedCopies(baseline).plan(.addItem(name: "basil", quantity: 1, unit: "bunch", categoryKey: "produce", iconKey: nil, clientMutationID: "cm_waits"))
            #expect(try await coordinator.submit(basil) == .recovering)
        }
        sentAgain = 0
        let first = Task { try await coordinator.retryCurrentRecovery() }
        await gate.waitUntilEntered(count: 1)
        server = try #require(mint.updatedShoppingList)
        #expect(try await coordinator.retryCurrentRecovery() == .synced)
        await gate.resumeNext()
        #expect(try await first.value == .synced)
        #expect(try await coordinator.retryCurrentRecovery() == (anotherWaits ? .recovering : .synced))
        #expect(sentAgain == (anotherWaits ? 2 : 1))
    }

    @MainActor
    @Test("saving again what couldn't be saved stops at a reset too")
    func resetOvertakesSavingAgain() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        let gate = ShoppingMutationTestGate(firstResult: .failure(ShoppingMutationCoordinatorTestError.persistenceFailed))
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyAppliedBatch: { _ in try await gate.wait() },
            executeRemote: { _ in throw APITransportError(kind: .offline, requestID: nil, statusCode: nil, apiError: nil, retryDecision: .doNotRetry) },
            fetchShoppingList: { baseline },
            recordShoppingList: { _ in },
            sleep: neverRunsOut
        )
        let plan = try viewModel(baseline).plan(.setItemChecked(itemID: "item_lemons", checked: true, clientMutationID: "cm_save_again"))
        let change = Task { try await coordinator.submit(plan) }
        await gate.waitUntilEntered(count: 1)
        await gate.resumeNext()
        await #expect(throws: ShoppingMutationCoordinatorError.unsaved) { try await change.value }
        let retry = Task { try await coordinator.retryPendingPersistence() }
        await gate.waitUntilEntered(count: 2)
        coordinator.resetScope()
        await gate.resumeNext()
        await #expect(throws: CancellationError.self) { try await retry.value }
        #expect(try await coordinator.retryPendingPersistence() == .synced)
    }

    @MainActor
    @Test("blocked and local-only plans fail or settle without transport")
    func blockedAndLocalOnlyPlans() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        var visible = baseline
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyAppliedBatch: { _ in },
            executeRemote: { _ in Issue.record("Local-only plan must not execute transport") },
            fetchShoppingList: { baseline },
            recordShoppingList: { visible = $0 },
            sleep: neverRunsOut
        )

        await #expect(throws: ShoppingMutationCoordinatorError.blocked("Not allowed")) {
            try await coordinator.submit(ShoppingSurfaceMutationPlan(blockedReason: "Not allowed"))
        }
        #expect(try await coordinator.retryCurrentRecovery() == .synced)

        let updated = try baseline.settingChecked(
            true,
            itemID: "item_lemons",
            checkedAt: "2026-08-21T20:00:00.000Z",
            updatedAt: "2026-08-21T20:00:00.000Z",
            nextSortIndex: 10
        )
        let outcome = try await coordinator.submit(ShoppingSurfaceMutationPlan(
            originalShoppingList: baseline,
            updatedShoppingList: updated
        ))
        #expect(outcome == .synced)
        #expect(visible.item(id: "item_lemons")?.isEffectivelyChecked == true)
        #expect(viewModel(ShoppingListState(id: baseline.id, chef: baseline.chef, items: [], nextCursor: baseline.nextCursor, updatedAt: baseline.updatedAt)).presentation() != nil)
        #expect(ShoppingSurfaceViewModel(shoppingList: nil, queuedMutations: [], conflicts: [], connectivity: .online, now: { "now" }).presentation() == nil)
        #expect(try await coordinator.submit(ShoppingSurfaceMutationPlan()) == .synced)
    }

    @MainActor
    @Test("recovery retry reconciles confirmed and indeterminate writes")
    func recoveryRetryReconcilesAndReplays() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        var visible = baseline
        var reads = 0
        var writes = 0
        var feedback: ShoppingMutationFeedback?
        let confirmedApplied = try baseline.settingChecked(
            true,
            itemID: "item_lemons",
            checkedAt: "2026-08-21T20:00:00.000Z",
            updatedAt: "2026-08-21T20:00:00.000Z",
            nextSortIndex: 10
        )
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyAppliedBatch: { _ in },
            executeRemote: { _ in writes += 1 },
            fetchShoppingList: {
                reads += 1
                if reads == 1 { throw ShoppingMutationCoordinatorTestError.readFailed }
                return confirmedApplied
            },
            recordShoppingList: { visible = $0 },
            recordFeedback: { feedback = $0 },
            sleep: neverRunsOut
        )
        let confirmed = try viewModel(baseline).plan(.setItemChecked(
            itemID: "item_lemons",
            checked: true,
            clientMutationID: "cm_reconcile_retry"
        ))
        #expect(try await coordinator.submit(confirmed) == .recovering)
        #expect(try await coordinator.retryCurrentRecovery() == .synced)
        #expect(reads == 2)
        #expect(writes == 1)
        #expect(visible == confirmedApplied)
        #expect(feedback == nil)

        let retrySameRequest = APITransportError(
            kind: .networkFailure,
            requestID: nil,
            statusCode: nil,
            apiError: nil,
            retryDecision: .retrySameRequest(afterSeconds: nil)
        )
        var replayReads = 0
        var replayWrites = 0
        let replayCoordinator = ShoppingMutationCoordinator(
            persistAlreadyAppliedBatch: { _ in },
            executeRemote: { _ in
                replayWrites += 1
                if replayWrites == 1 { throw retrySameRequest }
            },
            fetchShoppingList: {
                replayReads += 1
                if replayReads <= 2 { throw ShoppingMutationCoordinatorTestError.readFailed }
                return confirmedApplied
            },
            recordShoppingList: { visible = $0 },
            sleep: neverRunsOut
        )
        let replay = try viewModel(baseline).plan(.setItemChecked(
            itemID: "item_lemons",
            checked: true,
            clientMutationID: "cm_replay_retry"
        ))
        #expect(try await replayCoordinator.submit(replay) == .recovering)
        #expect(try await replayCoordinator.retryCurrentRecovery() == .synced)
        #expect(replayWrites == 2)
        #expect(replayReads == 3)
    }

    @MainActor
    @Test("indeterminate reads verify the mutation before reporting sync")
    func indeterminateSuccessAndIncompleteOfflineFallback() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        var visible = baseline
        var feedback: ShoppingMutationFeedback?
        var writes = 0
        var reads = 0
        let cancelled = APITransportError(kind: .cancelled, requestID: nil, statusCode: nil, apiError: nil, retryDecision: .doNotRetry)
        let plan = try viewModel(baseline).plan(.setItemChecked(itemID: "item_lemons", checked: true, clientMutationID: "cm_cancel_reconciled"))
        let applied = try baseline.settingChecked(
            true,
            itemID: "item_lemons",
            checkedAt: "2026-08-21T20:00:00.000Z",
            updatedAt: "2026-08-21T20:00:00.000Z",
            nextSortIndex: 10
        )
        let recovered = ShoppingMutationCoordinator(
            persistAlreadyAppliedBatch: { _ in },
            executeRemote: { _ in
                writes += 1
                if writes == 1 { throw cancelled }
            },
            fetchShoppingList: {
                reads += 1
                return reads < 3 ? baseline : applied
            },
            recordShoppingList: { visible = $0 },
            recordFeedback: { feedback = $0 },
            sleep: neverRunsOut
        )
        #expect(try await recovered.submit(plan) == .recovering)
        #expect(visible.item(id: "item_lemons")?.isEffectivelyChecked == true)
        #expect(feedback?.retryIntent == .reconcileThenReplaySameID(plan.identity))
        #expect(try await recovered.retryCurrentRecovery() == .synced)
        #expect(writes == 2)
        #expect(reads == 3)
        #expect(visible == applied)
        #expect(feedback == nil)

        let definiteTransportError = APITransportError(
            kind: .networkFailure,
            requestID: nil,
            statusCode: nil,
            apiError: nil,
            retryDecision: .doNotRetry
        )
        let definite = ShoppingMutationCoordinator(
            persistAlreadyAppliedBatch: { _ in },
            executeRemote: { _ in throw definiteTransportError },
            fetchShoppingList: { baseline },
            recordShoppingList: { visible = $0 },
            sleep: neverRunsOut
        )
        await #expect(throws: APITransportError.self) {
            try await definite.submit(plan)
        }

        let offline = APITransportError(kind: .offline, requestID: nil, statusCode: nil, apiError: nil, retryDecision: .doNotRetry)
        let incomplete = ShoppingMutationCoordinator(
            persistAlreadyAppliedBatch: { _ in },
            executeRemote: { _ in throw offline },
            fetchShoppingList: { baseline },
            recordShoppingList: { visible = $0 },
            sleep: neverRunsOut
        )
        let noFallback = ShoppingSurfaceMutationPlan(
            identity: plan.identity,
            action: plan.action,
            remoteRequestBuilder: plan.remoteRequestBuilder,
            originalShoppingList: baseline,
            updatedShoppingList: plan.updatedShoppingList
        )
        await #expect(throws: APITransportError.self) {
            try await incomplete.submit(noFallback)
        }
        #expect(visible == baseline)
    }

    @MainActor
    @Test("local projection covers delete recipe and clear-all action shapes")
    func localProjectionCoversStructuralActions() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        var visible = baseline
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyAppliedBatch: { _ in },
            executeRemote: { _ in Issue.record("Local projection must not execute transport") },
            fetchShoppingList: { visible },
            recordShoppingList: { visible = $0 },
            sleep: neverRunsOut
        )
        func local(_ plan: ShoppingSurfaceMutationPlan) -> ShoppingSurfaceMutationPlan {
            ShoppingSurfaceMutationPlan(
                identity: plan.identity,
                action: plan.action,
                originalShoppingList: plan.originalShoppingList,
                updatedShoppingList: plan.updatedShoppingList
            )
        }

        let delete = try viewModel(visible).plan(.deleteItem(itemID: "item_lemons", clientMutationID: "cm_local_delete", confirmation: .confirmed))
        #expect(try await coordinator.submit(local(delete)) == .synced)
        #expect(visible.item(id: "item_lemons")?.deletedAt != nil)

        let ingredients = [RecipeIngredient(id: "ingredient_mint", name: "mint", quantity: 1, unit: "bunch")]
        let recipe = try viewModel(visible).plan(.addRecipeIngredients(recipeID: "recipe_mint", scaleFactor: 1, recipeIngredients: ingredients, clientMutationID: "cm_local_recipe"))
        #expect(try await coordinator.submit(local(recipe)) == .synced)
        #expect(visible.activeItems.contains { $0.name == "mint" })

        let clear = try viewModel(visible).plan(.clearAll(clientMutationID: "cm_local_clear", confirmation: .confirmed))
        #expect(try await coordinator.submit(local(clear)) == .synced)
        #expect(visible.activeItems.isEmpty)
    }

    @MainActor
    @Test("local projection falls back to baseline metadata for partial plans")
    func localProjectionFallsBackForPartialPlans() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        var visible = ShoppingListState(
            id: baseline.id,
            chef: baseline.chef,
            items: [],
            nextCursor: baseline.nextCursor,
            updatedAt: baseline.updatedAt
        )
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyAppliedBatch: { _ in },
            executeRemote: { _ in Issue.record("Partial local plans must not execute transport") },
            fetchShoppingList: { visible },
            recordShoppingList: { visible = $0 },
            sleep: neverRunsOut
        )
        let incompleteCheck = ShoppingSurfaceMutationPlan(
            action: .setItemChecked(
                itemID: "missing-item",
                checked: false,
                clientMutationID: "cm_partial_check"
            ),
            originalShoppingList: visible
        )
        #expect(try await coordinator.submit(incompleteCheck) == .synced)

        visible = baseline
        let incompleteDelete = ShoppingSurfaceMutationPlan(
            action: .deleteItem(
                itemID: "item_lemons",
                clientMutationID: "cm_partial_delete",
                confirmation: .confirmed
            ),
            originalShoppingList: baseline
        )
        #expect(try await coordinator.submit(incompleteDelete) == .synced)
        #expect(visible.item(id: "item_lemons")?.deletedAt == baseline.updatedAt)

        visible = baseline
        let incompleteClear = ShoppingSurfaceMutationPlan(
            action: .clearAll(
                clientMutationID: "cm_partial_clear",
                confirmation: .confirmed
            ),
            originalShoppingList: baseline
        )
        #expect(try await coordinator.submit(incompleteClear) == .synced)
        #expect(visible.activeItems.isEmpty)
    }

    @MainActor
    @Test("reconciliation evidence covers every shopping action shape")
    func reconciliationEvidenceCoversEveryActionShape() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        let cancelled = APITransportError(
            kind: .cancelled,
            requestID: nil,
            statusCode: nil,
            apiError: nil,
            retryDecision: .doNotRetry
        )

        func reconcile(
            _ plan: ShoppingSurfaceMutationPlan,
            against fetched: ShoppingListState
        ) async throws -> ShoppingSurfaceMutationOutcome {
            let coordinator = ShoppingMutationCoordinator(
                persistAlreadyApplied: { _ in },
                executeRemote: { _ in throw cancelled },
                fetchShoppingList: { fetched },
                recordShoppingList: { _ in },
                sleep: neverRunsOut
            )
            return try await coordinator.submit(plan)
        }

        let add = try withoutSavedCopies(baseline).plan(.addItem(
            name: "  Mint  ",
            quantity: 1,
            unit: nil,
            categoryKey: "produce",
            iconKey: "leaf",
            clientMutationID: "cm_evidence_add"
        ))
        #expect(try await reconcile(add, against: try #require(add.updatedShoppingList)) == .synced)
        #expect(try await reconcile(add, against: baseline) == .recovering)

        let delete = try viewModel(baseline).plan(.deleteItem(
            itemID: "item_lemons",
            clientMutationID: "cm_evidence_delete",
            confirmation: .confirmed
        ))
        #expect(try await reconcile(delete, against: try #require(delete.updatedShoppingList)) == .synced)
        let withoutLemons = ShoppingListState(
            id: baseline.id,
            chef: baseline.chef,
            items: baseline.items.filter { $0.id != "item_lemons" },
            nextCursor: baseline.nextCursor,
            updatedAt: baseline.updatedAt
        )
        #expect(try await reconcile(delete, against: withoutLemons) == .synced)
        #expect(try await reconcile(delete, against: baseline) == .recovering)

        let ingredients = [
            RecipeIngredient(id: "ingredient_mint", name: "mint", quantity: 1, unit: nil),
            RecipeIngredient(id: "ingredient_salt", name: "salt", quantity: 1, unit: "tsp")
        ]
        let recipe = try viewModel(baseline).plan(.addRecipeIngredients(
            recipeID: "recipe_evidence",
            scaleFactor: 1,
            recipeIngredients: ingredients,
            clientMutationID: "cm_evidence_recipe"
        ))
        #expect(try await reconcile(recipe, against: try #require(recipe.updatedShoppingList)) == .synced)
        #expect(try await reconcile(recipe, against: baseline) == .recovering)

        let checked = try baseline.settingChecked(
            true,
            itemID: "item_lemons",
            checkedAt: baseline.updatedAt,
            updatedAt: baseline.updatedAt,
            nextSortIndex: 10
        )
        let clearCompleted = try viewModel(checked).plan(.clearCompleted(
            clientMutationID: "cm_evidence_completed",
            confirmation: .confirmed
        ))
        let clearCompletedEvidence = ShoppingSurfaceMutationPlan(
            identity: clearCompleted.identity,
            action: .clearCompleted(clientMutationID: "cm_evidence_completed", confirmation: .confirmed),
            remoteRequestBuilder: clearCompleted.remoteRequestBuilder,
            originalShoppingList: checked,
            updatedShoppingList: clearCompleted.updatedShoppingList
        )
        #expect(try await reconcile(clearCompletedEvidence, against: try #require(clearCompleted.updatedShoppingList)) == .synced)
        #expect(try await reconcile(clearCompletedEvidence, against: checked) == .recovering)

        let clearAll = try viewModel(baseline).plan(.clearAll(
            clientMutationID: "cm_evidence_all",
            confirmation: .confirmed
        ))
        let clearAllEvidence = ShoppingSurfaceMutationPlan(
            identity: clearAll.identity,
            action: .clearAll(clientMutationID: "cm_evidence_all", confirmation: .confirmed),
            remoteRequestBuilder: clearAll.remoteRequestBuilder,
            originalShoppingList: baseline,
            updatedShoppingList: clearAll.updatedShoppingList
        )
        #expect(try await reconcile(clearAllEvidence, against: try #require(clearAll.updatedShoppingList)) == .synced)
        #expect(try await reconcile(clearAllEvidence, against: baseline) == .recovering)

        let clearCompletedWithoutOriginal = ShoppingSurfaceMutationPlan(
            action: .clearCompleted(clientMutationID: "cm_evidence_completed_partial", confirmation: .confirmed),
            remoteRequestBuilder: clearCompleted.remoteRequestBuilder,
            updatedShoppingList: baseline
        )
        #expect(try await reconcile(clearCompletedWithoutOriginal, against: baseline) == .synced)
        let clearAllWithoutOriginal = ShoppingSurfaceMutationPlan(
            action: .clearAll(clientMutationID: "cm_evidence_all_partial", confirmation: .confirmed),
            remoteRequestBuilder: clearAll.remoteRequestBuilder,
            updatedShoppingList: baseline
        )
        #expect(try await reconcile(clearAllWithoutOriginal, against: baseline) == .synced)

        let seedRequest = try #require(add.remoteRequestBuilder)
        let localOnlyShape = ShoppingSurfaceMutationPlan(
            remoteRequestBuilder: seedRequest,
            originalShoppingList: baseline,
            updatedShoppingList: baseline
        )
        #expect(try await reconcile(localOnlyShape, against: baseline) == .synced)
    }

    @MainActor
    @Test("recovery remains pending until a post-replay read proves the write")
    func recoveryRequiresPostReplayEvidence() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        let applied = try baseline.settingChecked(
            true,
            itemID: "item_lemons",
            checkedAt: baseline.updatedAt,
            updatedAt: baseline.updatedAt,
            nextSortIndex: 10
        )
        let cancelled = APITransportError(kind: .cancelled, requestID: nil, statusCode: nil, apiError: nil, retryDecision: .doNotRetry)
        var writes = 0
        var reads = 0
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyApplied: { _ in },
            executeRemote: { _ in
                writes += 1
                if writes == 1 { throw cancelled }
            },
            fetchShoppingList: {
                reads += 1
                return reads < 4 ? baseline : applied
            },
            recordShoppingList: { _ in },
            sleep: neverRunsOut
        )
        let plan = try viewModel(baseline).plan(.setItemChecked(
            itemID: "item_lemons",
            checked: true,
            clientMutationID: "cm_post_replay_evidence"
        ))

        #expect(try await coordinator.submit(plan) == .recovering)
        #expect(try await coordinator.retryCurrentRecovery() == .recovering)
        #expect(writes == 2)
        #expect(try await coordinator.retryCurrentRecovery() == .synced)
        #expect(writes == 2)
    }

    @MainActor
    @Test("independent indeterminate mutations retain ordered recovery obligations")
    func independentIndeterminateMutationsRetainOrderedRecoveries() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        let checked = try baseline.settingChecked(
            true,
            itemID: "item_lemons",
            checkedAt: baseline.updatedAt,
            updatedAt: baseline.updatedAt,
            nextSortIndex: 10
        )
        let add = try withoutSavedCopies(checked).plan(.addItem(
            name: "mint",
            quantity: 2,
            unit: "bunch",
            categoryKey: "produce",
            iconKey: "leaf",
            clientMutationID: "cm_multi_recovery_b"
        ))
        let appliedBoth = try #require(add.updatedShoppingList)
        let cancelled = APITransportError(kind: .cancelled, requestID: nil, statusCode: nil, apiError: nil, retryDecision: .doNotRetry)
        var writes = 0
        var reads = 0
        var feedback: ShoppingMutationFeedback?
        var visible = baseline
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyApplied: { _ in },
            executeRemote: { _ in
                writes += 1
                if writes <= 2 { throw cancelled }
                Issue.record("Reflected recovery must not replay transport")
            },
            fetchShoppingList: {
                reads += 1
                return switch reads {
                case 1, 2: baseline
                case 3: checked
                default: appliedBoth
                }
            },
            recordShoppingList: { visible = $0 },
            recordFeedback: { feedback = $0 },
            sleep: neverRunsOut
        )
        let check = try viewModel(baseline).plan(.setItemChecked(
            itemID: "item_lemons",
            checked: true,
            clientMutationID: "cm_multi_recovery_a"
        ))

        #expect(try await coordinator.submit(check) == .recovering)
        #expect(try await coordinator.submit(add) == .recovering)
        #expect(feedback?.identity == check.identity)
        #expect(try await coordinator.retryCurrentRecovery() == .synced)
        #expect(feedback?.identity == add.identity)
        #expect(visible.receiptItems.contains { $0.name == "mint" && $0.quantity == 2 })
        #expect(try await coordinator.retryCurrentRecovery() == .synced)
        #expect(feedback == nil)
        #expect(writes == 2)
    }

    @MainActor
    @Test("pending recovery optimism survives an independent successful mutation")
    func pendingRecoveryRemainsProjectedThroughIndependentSuccess() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        var visible = baseline
        let cancelled = APITransportError(kind: .cancelled, requestID: nil, statusCode: nil, apiError: nil, retryDecision: .doNotRetry)
        let check = try viewModel(baseline).plan(.setItemChecked(itemID: "item_lemons", checked: true, clientMutationID: "cm_project_a"))
        let mint = try withoutSavedCopies(baseline).plan(.addItem(name: "mint", quantity: 1, unit: "bunch", categoryKey: "produce", iconKey: "leaf", clientMutationID: "cm_project_b"))
        let serverMint = try #require(mint.updatedShoppingList)
        var writes = 0
        var reads = 0
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyApplied: { _ in },
            executeRemote: { _ in
                writes += 1
                if writes == 1 { throw cancelled }
            },
            fetchShoppingList: {
                reads += 1
                return reads == 1 ? baseline : serverMint
            },
            recordShoppingList: { visible = $0 },
            sleep: neverRunsOut
        )

        #expect(try await coordinator.submit(check) == .recovering)
        #expect(try await coordinator.submit(mint) == .synced)
        #expect(visible.item(id: "item_lemons")?.isEffectivelyChecked == true)
        #expect(visible.receiptItems.contains { $0.name == "mint" })
    }

    @MainActor
    @Test("independent refresh settles reflected additive recovery without double applying")
    func reflectedAddRecoverySettlesDuringIndependentRefresh() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        var visible = baseline
        var feedback: ShoppingMutationFeedback?
        let cancelled = APITransportError(kind: .cancelled, requestID: nil, statusCode: nil, apiError: nil, retryDecision: .doNotRetry)
        let addMint = try withoutSavedCopies(baseline).plan(.addItem(name: "mint", quantity: 2, unit: "bunch", categoryKey: "produce", iconKey: "leaf", clientMutationID: "cm_reflected_add"))
        let serverWithMint = try #require(addMint.updatedShoppingList)
        let addParsley = try withoutSavedCopies(serverWithMint).plan(.addItem(name: "parsley", quantity: 1, unit: "bunch", categoryKey: "produce", iconKey: "leaf", clientMutationID: "cm_after_reflected_add"))
        let serverWithBoth = try #require(addParsley.updatedShoppingList)
        let addBasil = try withoutSavedCopies(serverWithMint).plan(.addItem(name: "basil", quantity: 1, unit: "bunch", categoryKey: "produce", iconKey: "leaf", clientMutationID: "cm_later_recovery"))
        var writes = 0
        var reads = 0
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyApplied: { _ in },
            executeRemote: { _ in
                writes += 1
                if writes <= 2 { throw cancelled }
            },
            fetchShoppingList: {
                reads += 1
                return reads <= 2 ? baseline : serverWithBoth
            },
            recordShoppingList: { visible = $0 },
            recordFeedback: { feedback = $0 },
            sleep: neverRunsOut
        )

        #expect(try await coordinator.submit(addMint) == .recovering)
        #expect(try await coordinator.submit(addBasil) == .recovering)
        #expect(try await coordinator.submit(addParsley) == .synced)
        #expect(visible.receiptItems.first { $0.name == "mint" }?.quantity == 2)
        #expect(visible.receiptItems.contains { $0.name == "basil" })
        #expect(feedback?.identity == addBasil.identity)
        #expect(writes == 3)
    }

    @MainActor
    @Test("later reflected additive recovery is not doubled behind an absent head")
    func laterReflectedRecoverySkipsProjectionWithoutReorderingFeedback() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        var visible = baseline
        var feedback: ShoppingMutationFeedback?
        let cancelled = APITransportError(kind: .cancelled, requestID: nil, statusCode: nil, apiError: nil, retryDecision: .doNotRetry)
        let addMint = try withoutSavedCopies(baseline).plan(.addItem(name: "mint", quantity: 1, unit: "bunch", categoryKey: "produce", iconKey: "leaf", clientMutationID: "cm_head_absent"))
        let addBasil = try withoutSavedCopies(try #require(addMint.updatedShoppingList)).plan(.addItem(name: "basil", quantity: 2, unit: "bunch", categoryKey: "produce", iconKey: "leaf", clientMutationID: "cm_later_reflected"))
        let serverBasil = try #require(try withoutSavedCopies(baseline).plan(.addItem(name: "basil", quantity: 2, unit: "bunch", categoryKey: "produce", iconKey: "leaf", clientMutationID: "cm_later_reflected")).updatedShoppingList)
        let addParsley = try withoutSavedCopies(serverBasil).plan(.addItem(name: "parsley", quantity: 1, unit: "bunch", categoryKey: "produce", iconKey: "leaf", clientMutationID: "cm_refresh_success"))
        let serverBasilParsley = try #require(addParsley.updatedShoppingList)
        let expectedServerBasilQuantity = serverBasil.receiptItems.first { $0.name == "basil" }?.quantity
        var writes = 0
        var reads = 0
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyApplied: { _ in },
            executeRemote: { _ in
                writes += 1
                if writes <= 2 { throw cancelled }
            },
            fetchShoppingList: {
                reads += 1
                return reads <= 2 ? baseline : serverBasilParsley
            },
            recordShoppingList: { visible = $0 },
            recordFeedback: { feedback = $0 },
            sleep: neverRunsOut
        )

        #expect(try await coordinator.submit(addMint) == .recovering)
        #expect(try await coordinator.submit(addBasil) == .recovering)
        #expect(try await coordinator.submit(addParsley) == .synced)
        #expect(visible.receiptItems.first { $0.name == "mint" }?.quantity == 1)
        #expect(visible.receiptItems.first { $0.name == "basil" }?.quantity == expectedServerBasilQuantity)
        #expect(visible.receiptItems.contains { $0.name == "parsley" })
        #expect(feedback?.identity == addMint.identity)
    }

    @MainActor
    @Test("same-product additive recoveries project their latest cumulative target when neither is reflected")
    func sameProductRecoveriesProjectLatestTargetWhenNeitherReflected() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        var visible = baseline
        var feedback: ShoppingMutationFeedback?
        let cancelled = APITransportError(kind: .cancelled, requestID: nil, statusCode: nil, apiError: nil, retryDecision: .doNotRetry)
        let first = try withoutSavedCopies(baseline).plan(.addItem(name: "cumulative thyme", quantity: 1, unit: "bunch", categoryKey: "produce", iconKey: "leaf", clientMutationID: "cm_same_key_neither_a"))
        let firstTarget = try #require(first.updatedShoppingList)
        let second = try withoutSavedCopies(firstTarget).plan(.addItem(name: "cumulative thyme", quantity: 2, unit: "bunch", categoryKey: "produce", iconKey: "leaf", clientMutationID: "cm_same_key_neither_b"))
        var writes = 0
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyApplied: { _ in },
            executeRemote: { _ in
                writes += 1
                throw cancelled
            },
            fetchShoppingList: { baseline },
            recordShoppingList: { visible = $0 },
            recordFeedback: { feedback = $0 },
            sleep: neverRunsOut
        )

        #expect(try await coordinator.submit(first) == .recovering)
        #expect(try await coordinator.submit(second) == .recovering)
        #expect(visible.receiptItems.first { $0.name == "cumulative thyme" }?.quantity == 3)
        #expect(feedback?.identity == first.identity)
        #expect(writes == 2)
    }

    @MainActor
    @Test("same-product additive recoveries settle only the reflected FIFO prefix")
    func sameProductRecoveriesSettleOnlyReflectedPrefix() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        var visible = baseline
        var feedback: ShoppingMutationFeedback?
        let cancelled = APITransportError(kind: .cancelled, requestID: nil, statusCode: nil, apiError: nil, retryDecision: .doNotRetry)
        let first = try withoutSavedCopies(baseline).plan(.addItem(name: "cumulative thyme", quantity: 1, unit: "bunch", categoryKey: "produce", iconKey: "leaf", clientMutationID: "cm_same_key_prefix_a"))
        let firstTarget = try #require(first.updatedShoppingList)
        let second = try withoutSavedCopies(firstTarget).plan(.addItem(name: "cumulative thyme", quantity: 2, unit: "bunch", categoryKey: "produce", iconKey: "leaf", clientMutationID: "cm_same_key_prefix_b"))
        var writes = 0
        var reads = 0
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyApplied: { _ in },
            executeRemote: { _ in
                writes += 1
                if writes <= 2 { throw cancelled }
            },
            fetchShoppingList: {
                reads += 1
                return reads <= 2 ? baseline : firstTarget
            },
            recordShoppingList: { visible = $0 },
            recordFeedback: { feedback = $0 },
            sleep: neverRunsOut
        )

        #expect(try await coordinator.submit(first) == .recovering)
        #expect(try await coordinator.submit(second) == .recovering)
        #expect(try await coordinator.retryCurrentRecovery() == .synced)
        #expect(feedback?.identity == second.identity)
        #expect(visible.receiptItems.first { $0.name == "cumulative thyme" }?.quantity == 3)
        #expect(writes == 2)
    }

    @MainActor
    @Test("same-product additive recoveries settle together when the cumulative target is reflected")
    func sameProductRecoveriesSettleCumulativePrefix() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        var visible = baseline
        var feedback: ShoppingMutationFeedback?
        let cancelled = APITransportError(kind: .cancelled, requestID: nil, statusCode: nil, apiError: nil, retryDecision: .doNotRetry)
        let first = try withoutSavedCopies(baseline).plan(.addItem(name: "cumulative thyme", quantity: 1, unit: "bunch", categoryKey: "produce", iconKey: "leaf", clientMutationID: "cm_same_key_final_a"))
        let firstTarget = try #require(first.updatedShoppingList)
        let second = try withoutSavedCopies(firstTarget).plan(.addItem(name: "cumulative thyme", quantity: 2, unit: "bunch", categoryKey: "produce", iconKey: "leaf", clientMutationID: "cm_same_key_final_b"))
        let cumulativeTarget = try #require(second.updatedShoppingList)
        var writes = 0
        var reads = 0
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyApplied: { _ in },
            executeRemote: { _ in
                writes += 1
                if writes <= 2 { throw cancelled }
                Issue.record("Reflected cumulative recovery must not replay transport")
            },
            fetchShoppingList: {
                reads += 1
                return reads <= 2 ? baseline : cumulativeTarget
            },
            recordShoppingList: { visible = $0 },
            recordFeedback: { feedback = $0 },
            sleep: neverRunsOut
        )

        #expect(try await coordinator.submit(first) == .recovering)
        #expect(try await coordinator.submit(second) == .recovering)
        #expect(try await coordinator.retryCurrentRecovery() == .synced)
        #expect(feedback == nil)
        #expect(visible.receiptItems.first { $0.name == "cumulative thyme" }?.quantity == 3)
        #expect(writes == 2)
    }

    @MainActor
    @Test("same-product additive recovery fails closed for an impossible partial quantity")
    func sameProductRecoveriesFailClosedForImpossiblePartialState() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        var visible = baseline
        var feedback: ShoppingMutationFeedback?
        let cancelled = APITransportError(kind: .cancelled, requestID: nil, statusCode: nil, apiError: nil, retryDecision: .doNotRetry)
        let first = try withoutSavedCopies(baseline).plan(.addItem(name: "cumulative thyme", quantity: 1, unit: "bunch", categoryKey: "produce", iconKey: "leaf", clientMutationID: "cm_same_key_impossible_a"))
        let firstTarget = try #require(first.updatedShoppingList)
        let second = try withoutSavedCopies(firstTarget).plan(.addItem(name: "cumulative thyme", quantity: 2, unit: "bunch", categoryKey: "produce", iconKey: "leaf", clientMutationID: "cm_same_key_impossible_b"))
        let misleading = try #require(try withoutSavedCopies(baseline).plan(.addItem(name: "cumulative thyme", quantity: 2, unit: "bunch", categoryKey: "produce", iconKey: "leaf", clientMutationID: "cm_same_key_impossible_server")).updatedShoppingList)
        var writes = 0
        var reads = 0
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyApplied: { _ in },
            executeRemote: { _ in
                writes += 1
                if writes <= 2 { throw cancelled }
            },
            fetchShoppingList: {
                reads += 1
                return reads <= 2 ? baseline : misleading
            },
            recordShoppingList: { visible = $0 },
            recordFeedback: { feedback = $0 },
            sleep: neverRunsOut
        )

        #expect(try await coordinator.submit(first) == .recovering)
        #expect(try await coordinator.submit(second) == .recovering)
        #expect(try await coordinator.retryCurrentRecovery() == .recovering)
        #expect(feedback?.identity == first.identity)
        #expect(visible.receiptItems.first { $0.name == "cumulative thyme" }?.quantity == 3)
        #expect(writes == 3)
    }

    @MainActor
    @Test("overlapping recipe and interleaved additive recoveries settle from union evidence")
    func overlappingInterleavedRecoveriesSettleFromUnionEvidence() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        var visible = baseline
        var feedback: ShoppingMutationFeedback?
        let cancelled = APITransportError(kind: .cancelled, requestID: nil, statusCode: nil, apiError: nil, retryDecision: .doNotRetry)
        let recipe = try viewModel(baseline).plan(.addRecipeIngredients(
            recipeID: "recipe_cumulative_overlap",
            scaleFactor: 1,
            recipeIngredients: [
                RecipeIngredient(id: "ingredient_overlap_thyme", name: "overlap thyme", quantity: 1, unit: "bunch"),
                RecipeIngredient(id: "ingredient_overlap_sage", name: "overlap sage", quantity: 1, unit: "bunch")
            ],
            clientMutationID: "cm_overlap_recipe"
        ))
        let recipeTarget = try #require(recipe.updatedShoppingList)
        let interleaved = try withoutSavedCopies(recipeTarget).plan(.addItem(name: "overlap parsley", quantity: 1, unit: "bunch", categoryKey: "produce", iconKey: "leaf", clientMutationID: "cm_overlap_interleaved"))
        let interleavedTarget = try #require(interleaved.updatedShoppingList)
        let overlapping = try withoutSavedCopies(interleavedTarget).plan(.addItem(name: "overlap thyme", quantity: 2, unit: "bunch", categoryKey: "produce", iconKey: "leaf", clientMutationID: "cm_overlap_final"))
        let cumulativeTarget = try #require(overlapping.updatedShoppingList)
        var writes = 0
        var reads = 0
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyApplied: { _ in },
            executeRemote: { _ in
                writes += 1
                if writes <= 3 { throw cancelled }
                Issue.record("Union-reflected recoveries must not replay transport")
            },
            fetchShoppingList: {
                reads += 1
                return reads <= 3 ? baseline : cumulativeTarget
            },
            recordShoppingList: { visible = $0 },
            recordFeedback: { feedback = $0 },
            sleep: neverRunsOut
        )

        #expect(try await coordinator.submit(recipe) == .recovering)
        #expect(try await coordinator.submit(interleaved) == .recovering)
        #expect(try await coordinator.submit(overlapping) == .recovering)
        #expect(visible.receiptItems.first { $0.name == "overlap thyme" }?.quantity == 3)
        #expect(visible.receiptItems.first { $0.name == "overlap sage" }?.quantity == 1)
        #expect(visible.receiptItems.first { $0.name == "overlap parsley" }?.quantity == 1)
        #expect(try await coordinator.retryCurrentRecovery() == .synced)
        #expect(feedback == nil)
        #expect(writes == 3)
    }

    @MainActor
    @Test("cumulative recovery atomically rebinds dependent work to the server item")
    func cumulativeRecoveryRebindsDependentWork() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        var visible = baseline
        let cancelled = APITransportError(kind: .cancelled, requestID: nil, statusCode: nil, apiError: nil, retryDecision: .doNotRetry)
        let first = try withoutSavedCopies(baseline).plan(.addItem(name: "dependent cumulative thyme", quantity: 1, unit: "bunch", categoryKey: "produce", iconKey: "leaf", clientMutationID: "cm_cumulative_dependency_a"))
        let firstTarget = try #require(first.updatedShoppingList)
        let localID = try #require(firstTarget.receiptItems.first { $0.name == "dependent cumulative thyme" }?.id)
        let second = try withoutSavedCopies(firstTarget).plan(.addItem(name: "dependent cumulative thyme", quantity: 2, unit: "bunch", categoryKey: "produce", iconKey: "leaf", clientMutationID: "cm_cumulative_dependency_b"))
        let localFinal = try #require(second.updatedShoppingList)
        let serverID = "item_server_cumulative_thyme"
        let serverFinal = ShoppingListState(
            id: localFinal.id,
            chef: localFinal.chef,
            items: localFinal.items.map { item in
                guard item.id == localID else { return item }
                return ShoppingListItem(id: serverID, name: item.name, quantity: item.quantity, unit: item.unit, checked: item.checked, checkedAt: item.checkedAt, deletedAt: item.deletedAt, categoryKey: item.categoryKey, iconKey: item.iconKey, sortIndex: item.sortIndex, updatedAt: item.updatedAt)
            },
            nextCursor: localFinal.nextCursor,
            updatedAt: localFinal.updatedAt
        )
        let serverChecked = try serverFinal.settingChecked(true, itemID: serverID, checkedAt: serverFinal.updatedAt, updatedAt: serverFinal.updatedAt, nextSortIndex: serverFinal.items.count)
        var paths: [String] = []
        var reads = 0
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyApplied: { _ in },
            executeRemote: { request in
                paths.append(request.pathComponents.joined(separator: "/"))
                if paths.count <= 2 { throw cancelled }
            },
            fetchShoppingList: {
                reads += 1
                return switch reads {
                case 1, 2: baseline
                case 3: serverFinal
                default: serverChecked
                }
            },
            recordShoppingList: { visible = $0 },
            sleep: neverRunsOut
        )
        let limit = endLongWaits(in: coordinator)
        defer { limit.cancel() }

        #expect(try await coordinator.submit(first) == .recovering)
        #expect(try await coordinator.submit(second) == .recovering)
        let dependentPlan = try viewModel(visible).plan(.setItemChecked(itemID: localID, checked: true, clientMutationID: "cm_cumulative_dependency_check"))
        let dependent = Task { try await coordinator.submit(dependentPlan) }
        await Task.yield()
        #expect(paths.count == 2)
        #expect(try await coordinator.retryCurrentRecovery() == .synced)
        #expect(try await dependent.value == .synced)
        #expect(paths.count == 3)
        #expect(paths[2].contains(serverID))
        #expect(!paths[2].contains(localID))
        #expect(visible.item(id: serverID)?.isEffectivelyChecked == true)
    }

    @MainActor
    @Test("product evidence keeps delimiter-bearing name and unit pairs distinct")
    func productEvidenceKeysDoNotCollide() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        var visible = baseline
        var feedback: ShoppingMutationFeedback?
        let cancelled = APITransportError(kind: .cancelled, requestID: nil, statusCode: nil, apiError: nil, retryDecision: .doNotRetry)
        let first = try withoutSavedCopies(baseline).plan(.addItem(name: "a|b", quantity: 1, unit: "c", categoryKey: "produce", iconKey: "leaf", clientMutationID: "cm_key_collision_a"))
        let secondOnly = try withoutSavedCopies(baseline).plan(.addItem(name: "a", quantity: 1, unit: "b|c", categoryKey: "produce", iconKey: "leaf", clientMutationID: "cm_key_collision_b_server"))
        let serverSecond = try #require(secondOnly.updatedShoppingList)
        let second = try withoutSavedCopies(try #require(first.updatedShoppingList)).plan(.addItem(name: "a", quantity: 1, unit: "b|c", categoryKey: "produce", iconKey: "leaf", clientMutationID: "cm_key_collision_b"))
        let refresh = try withoutSavedCopies(serverSecond).plan(.addItem(name: "collision parsley", quantity: 1, unit: "bunch", categoryKey: "produce", iconKey: "leaf", clientMutationID: "cm_key_collision_refresh"))
        let serverRefresh = try #require(refresh.updatedShoppingList)
        var writes = 0
        var reads = 0
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyApplied: { _ in },
            executeRemote: { _ in
                writes += 1
                if writes <= 2 { throw cancelled }
            },
            fetchShoppingList: {
                reads += 1
                return reads <= 2 ? baseline : serverRefresh
            },
            recordShoppingList: { visible = $0 },
            recordFeedback: { feedback = $0 },
            sleep: neverRunsOut
        )

        #expect(try await coordinator.submit(first) == .recovering)
        #expect(try await coordinator.submit(second) == .recovering)
        #expect(try await coordinator.submit(refresh) == .synced)
        #expect(feedback?.identity == first.identity)
        #expect(visible.receiptItems.first { $0.name == "a|b" && $0.unit == "c" }?.quantity == 1)
        #expect(visible.receiptItems.first { $0.name == "a" && $0.unit == "b|c" }?.quantity == 1)
    }

    @MainActor
    @Test("later reflected non-additive recovery is not projected behind an absent head")
    func laterReflectedNonAdditiveRecoverySkipsProjection() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        var visible = baseline
        let cancelled = APITransportError(kind: .cancelled, requestID: nil, statusCode: nil, apiError: nil, retryDecision: .doNotRetry)
        let first = try withoutSavedCopies(baseline).plan(.addItem(name: "nonadd head mint", quantity: 1, unit: "bunch", categoryKey: "produce", iconKey: "leaf", clientMutationID: "cm_nonadd_head"))
        let later = try viewModel(try #require(first.updatedShoppingList)).plan(.setItemChecked(itemID: "item_lemons", checked: true, clientMutationID: "cm_nonadd_later"))
        let serverChecked = try baseline.settingChecked(true, itemID: "item_lemons", checkedAt: baseline.updatedAt, updatedAt: baseline.updatedAt, nextSortIndex: baseline.items.count)
        var writes = 0
        var reads = 0
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyApplied: { _ in },
            executeRemote: { _ in
                writes += 1
                if writes <= 2 { throw cancelled }
            },
            fetchShoppingList: {
                reads += 1
                return reads <= 2 ? baseline : serverChecked
            },
            recordShoppingList: { visible = $0 },
            sleep: neverRunsOut
        )

        #expect(try await coordinator.submit(first) == .recovering)
        #expect(try await coordinator.submit(later) == .recovering)
        #expect(try await coordinator.retryCurrentRecovery() == .recovering)
        #expect(visible.receiptItems.contains { $0.name == "nonadd head mint" })
        #expect(visible.item(id: "item_lemons")?.isEffectivelyChecked == true)
        #expect(writes == 3)
    }

    @MainActor
    @Test("mixed additive and non-additive recovery prefix settles when every postcondition is reflected")
    func mixedRecoveryPrefixSettlesFromCompositeEvidence() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        var visible = baseline
        var feedback: ShoppingMutationFeedback?
        let cancelled = APITransportError(kind: .cancelled, requestID: nil, statusCode: nil, apiError: nil, retryDecision: .doNotRetry)
        let first = try withoutSavedCopies(baseline).plan(.addItem(name: "mixed prefix mint", quantity: 1, unit: "bunch", categoryKey: "produce", iconKey: "leaf", clientMutationID: "cm_mixed_prefix_a"))
        let firstTarget = try #require(first.updatedShoppingList)
        let middle = try viewModel(firstTarget).plan(.setItemChecked(itemID: "item_lemons", checked: true, clientMutationID: "cm_mixed_prefix_x"))
        let middleTarget = try #require(middle.updatedShoppingList)
        let last = try withoutSavedCopies(middleTarget).plan(.addItem(name: "mixed prefix mint", quantity: 2, unit: "bunch", categoryKey: "produce", iconKey: "leaf", clientMutationID: "cm_mixed_prefix_b"))
        let finalTarget = try #require(last.updatedShoppingList)
        var writes = 0
        var reads = 0
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyApplied: { _ in },
            executeRemote: { _ in
                writes += 1
                if writes <= 3 { throw cancelled }
                Issue.record("Composite-reflected recovery must not replay transport")
            },
            fetchShoppingList: {
                reads += 1
                return reads <= 3 ? baseline : finalTarget
            },
            recordShoppingList: { visible = $0 },
            recordFeedback: { feedback = $0 },
            sleep: neverRunsOut
        )

        #expect(try await coordinator.submit(first) == .recovering)
        #expect(try await coordinator.submit(middle) == .recovering)
        #expect(try await coordinator.submit(last) == .recovering)
        #expect(try await coordinator.retryCurrentRecovery() == .synced)
        #expect(feedback == nil)
        #expect(visible.receiptItems.first { $0.name == "mixed prefix mint" }?.quantity == 3)
        #expect(visible.item(id: "item_lemons")?.isEffectivelyChecked == true)
        #expect(writes == 3)
    }

    @MainActor
    @Test("mixed recovery settles only its reflected additive and non-additive prefix")
    func mixedRecoverySettlesOnlyReflectedCompositePrefix() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        var visible = baseline
        var feedback: ShoppingMutationFeedback?
        let cancelled = APITransportError(kind: .cancelled, requestID: nil, statusCode: nil, apiError: nil, retryDecision: .doNotRetry)
        let first = try withoutSavedCopies(baseline).plan(.addItem(name: "mixed partial mint", quantity: 1, unit: "bunch", categoryKey: "produce", iconKey: "leaf", clientMutationID: "cm_mixed_partial_a"))
        let middle = try viewModel(try #require(first.updatedShoppingList)).plan(.setItemChecked(itemID: "item_lemons", checked: true, clientMutationID: "cm_mixed_partial_x"))
        let reflectedPrefix = try #require(middle.updatedShoppingList)
        let last = try withoutSavedCopies(reflectedPrefix).plan(.addItem(name: "mixed partial mint", quantity: 2, unit: "bunch", categoryKey: "produce", iconKey: "leaf", clientMutationID: "cm_mixed_partial_b"))
        var writes = 0
        var reads = 0
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyApplied: { _ in },
            executeRemote: { _ in
                writes += 1
                if writes <= 3 { throw cancelled }
            },
            fetchShoppingList: {
                reads += 1
                return reads <= 3 ? baseline : reflectedPrefix
            },
            recordShoppingList: { visible = $0 },
            recordFeedback: { feedback = $0 },
            sleep: neverRunsOut
        )

        #expect(try await coordinator.submit(first) == .recovering)
        #expect(try await coordinator.submit(middle) == .recovering)
        #expect(try await coordinator.submit(last) == .recovering)
        #expect(try await coordinator.retryCurrentRecovery() == .synced)
        #expect(feedback?.identity == last.identity)
        #expect(visible.receiptItems.first { $0.name == "mixed partial mint" }?.quantity == 3)
        #expect(visible.item(id: "item_lemons")?.isEffectivelyChecked == true)
        #expect(writes == 3)
    }

    @MainActor
    @Test("mixed recovery fails closed when cumulative additive evidence omits the middle postcondition")
    func mixedRecoveryFailsClosedWhenMiddlePostconditionIsAbsent() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        var visible = baseline
        var feedback: ShoppingMutationFeedback?
        let cancelled = APITransportError(kind: .cancelled, requestID: nil, statusCode: nil, apiError: nil, retryDecision: .doNotRetry)
        let first = try withoutSavedCopies(baseline).plan(.addItem(name: "mixed impossible mint", quantity: 1, unit: "bunch", categoryKey: "produce", iconKey: "leaf", clientMutationID: "cm_mixed_impossible_a"))
        let firstTarget = try #require(first.updatedShoppingList)
        let middle = try viewModel(firstTarget).plan(.setItemChecked(itemID: "item_lemons", checked: true, clientMutationID: "cm_mixed_impossible_x"))
        let last = try withoutSavedCopies(try #require(middle.updatedShoppingList)).plan(.addItem(name: "mixed impossible mint", quantity: 2, unit: "bunch", categoryKey: "produce", iconKey: "leaf", clientMutationID: "cm_mixed_impossible_b"))
        let additiveOnlyFinal = try #require(try withoutSavedCopies(firstTarget).plan(.addItem(name: "mixed impossible mint", quantity: 2, unit: "bunch", categoryKey: "produce", iconKey: "leaf", clientMutationID: "cm_mixed_impossible_server")).updatedShoppingList)
        var writes = 0
        var reads = 0
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyApplied: { _ in },
            executeRemote: { _ in
                writes += 1
                if writes <= 3 { throw cancelled }
            },
            fetchShoppingList: {
                reads += 1
                return reads <= 3 ? baseline : additiveOnlyFinal
            },
            recordShoppingList: { visible = $0 },
            recordFeedback: { feedback = $0 },
            sleep: neverRunsOut
        )

        #expect(try await coordinator.submit(first) == .recovering)
        #expect(try await coordinator.submit(middle) == .recovering)
        #expect(try await coordinator.submit(last) == .recovering)
        #expect(try await coordinator.retryCurrentRecovery() == .recovering)
        #expect(feedback?.identity == first.identity)
        #expect(visible.receiptItems.first { $0.name == "mixed impossible mint" }?.quantity == 3)
        #expect(visible.item(id: "item_lemons")?.isEffectivelyChecked == true)
        #expect(writes == 4)
    }

    @MainActor
    @Test("mixed recovery final-state evidence covers superseded check delete and clear operations")
    func mixedRecoveryFinalStateEvidenceTable() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        let cancelled = APITransportError(kind: .cancelled, requestID: nil, statusCode: nil, apiError: nil, retryDecision: .doNotRetry)

        func expectSettled(
            _ plans: [ShoppingSurfaceMutationPlan],
            finalState: ShoppingListState,
            initialState: ShoppingListState? = nil,
            submissionStates: [ShoppingListState]? = nil,
            label: String
        ) async throws {
            let initialState = initialState ?? baseline
            var writes = 0
            var reads = 0
            var feedback: ShoppingMutationFeedback?
            var visible = initialState
            let coordinator = ShoppingMutationCoordinator(
                persistAlreadyApplied: { _ in },
                executeRemote: { _ in
                    writes += 1
                    if writes <= plans.count { throw cancelled }
                    Issue.record("\(label) final-state proof replayed transport")
                },
                fetchShoppingList: {
                    reads += 1
                    if reads <= plans.count {
                        return submissionStates?[reads - 1] ?? initialState
                    }
                    return finalState
                },
                recordShoppingList: { visible = $0 },
                recordFeedback: { feedback = $0 },
                sleep: neverRunsOut
            )
            for plan in plans {
                #expect(try await coordinator.submit(plan) == .recovering, Comment(rawValue: label))
            }
            let visibleReceipt = visible.receiptItems.map { "\($0.id)|\($0.name)|\($0.quantity ?? 0)|\($0.unit ?? "")|\($0.isEffectivelyChecked)" }.sorted()
            let expectedReceipt = finalState.receiptItems.map { "\($0.id)|\($0.name)|\($0.quantity ?? 0)|\($0.unit ?? "")|\($0.isEffectivelyChecked)" }.sorted()
            #expect(visibleReceipt == expectedReceipt, Comment(rawValue: "\(label) pending receipt projection"))
            #expect(
                Set(visible.items.filter { $0.deletedAt != nil }.map(\.id)) == Set(finalState.items.filter { $0.deletedAt != nil }.map(\.id)),
                Comment(rawValue: "\(label) pending tombstone projection")
            )
            #expect(Set(visible.items.map(\.id)).count == visible.items.count, Comment(rawValue: "\(label) stable item IDs"))
            #expect(try await coordinator.retryCurrentRecovery() == .synced, Comment(rawValue: label))
            #expect(feedback == nil, Comment(rawValue: label))
            #expect(writes == plans.count, Comment(rawValue: label))
        }

        let checkAdd = try withoutSavedCopies(baseline).plan(.addItem(name: "table check mint", quantity: 1, unit: "bunch", categoryKey: "produce", iconKey: "leaf", clientMutationID: "cm_table_check_add"))
        let check = try viewModel(try #require(checkAdd.updatedShoppingList)).plan(.setItemChecked(itemID: "item_lemons", checked: true, clientMutationID: "cm_table_check"))
        let checkOverlap = try withoutSavedCopies(try #require(check.updatedShoppingList)).plan(.addItem(name: "table check mint", quantity: 2, unit: "bunch", categoryKey: "produce", iconKey: "leaf", clientMutationID: "cm_table_check_overlap"))
        let uncheck = try withoutSavedCopies(try #require(checkOverlap.updatedShoppingList)).plan(.setItemChecked(itemID: "item_lemons", checked: false, clientMutationID: "cm_table_uncheck"))
        try await expectSettled(
            [checkAdd, check, checkOverlap, uncheck],
            finalState: try #require(uncheck.updatedShoppingList),
            submissionStates: [baseline, baseline, baseline, try #require(checkOverlap.updatedShoppingList)],
            label: "check/uncheck"
        )

        let deleteAdd = try withoutSavedCopies(baseline).plan(.addItem(name: "table delete mint", quantity: 1, unit: "bunch", categoryKey: "produce", iconKey: "leaf", clientMutationID: "cm_table_delete_add"))
        let delete = try viewModel(try #require(deleteAdd.updatedShoppingList)).plan(.deleteItem(itemID: "item_lemons", clientMutationID: "cm_table_delete", confirmation: .confirmed))
        let restore = try withoutSavedCopies(try #require(delete.updatedShoppingList)).plan(.addItem(name: "lemons", quantity: 2, unit: "each", categoryKey: "produce", iconKey: "lemon", clientMutationID: "cm_table_restore"))
        try await expectSettled([deleteAdd, delete, restore], finalState: try #require(restore.updatedShoppingList), label: "delete/restore")

        let clearAdd = try withoutSavedCopies(baseline).plan(.addItem(name: "table clear mint", quantity: 1, unit: "bunch", categoryKey: "produce", iconKey: "leaf", clientMutationID: "cm_table_clear_add"))
        let clear = try withoutSavedCopies(try #require(clearAdd.updatedShoppingList)).plan(.clearAll(clientMutationID: "cm_table_clear", confirmation: .confirmed))
        let clearRestore = try withoutSavedCopies(try #require(clear.updatedShoppingList)).plan(.addItem(name: "table clear mint", quantity: 2, unit: "bunch", categoryKey: "produce", iconKey: "leaf", clientMutationID: "cm_table_clear_restore"))
        try await expectSettled([clearAdd, clear, clearRestore], finalState: try #require(clearRestore.updatedShoppingList), label: "clear/restore")

        let checkedBaseline = try baseline.settingChecked(true, itemID: "item_lemons", checkedAt: baseline.updatedAt, updatedAt: baseline.updatedAt, nextSortIndex: baseline.items.count)
        let completedAdd = try withoutSavedCopies(checkedBaseline).plan(.addItem(name: "table completed mint", quantity: 1, unit: "bunch", categoryKey: "produce", iconKey: "leaf", clientMutationID: "cm_table_completed_add"))
        let clearCompleted = try withoutSavedCopies(try #require(completedAdd.updatedShoppingList)).plan(.clearCompleted(clientMutationID: "cm_table_completed_clear", confirmation: .confirmed))
        let completedRestore = try withoutSavedCopies(try #require(clearCompleted.updatedShoppingList)).plan(.addItem(name: "lemons", quantity: 2, unit: "each", categoryKey: "produce", iconKey: "lemon", clientMutationID: "cm_table_completed_restore"))
        try await expectSettled(
            [completedAdd, clearCompleted, completedRestore],
            finalState: try #require(completedRestore.updatedShoppingList),
            initialState: checkedBaseline,
            label: "clear-completed/restore"
        )
    }

    @MainActor
    @Test("clear and restore recovery settles only the exact reflected prefix")
    func clearRestoreRecoverySettlesExactPrefix() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        var feedback: ShoppingMutationFeedback?
        var visible = baseline
        let cancelled = APITransportError(kind: .cancelled, requestID: nil, statusCode: nil, apiError: nil, retryDecision: .doNotRetry)
        let first = try withoutSavedCopies(baseline).plan(.addItem(name: "clear partial mint", quantity: 1, unit: "bunch", categoryKey: "produce", iconKey: "leaf", clientMutationID: "cm_clear_partial_a"))
        let clear = try withoutSavedCopies(try #require(first.updatedShoppingList)).plan(.clearAll(clientMutationID: "cm_clear_partial_x", confirmation: .confirmed))
        let reflectedPrefix = try #require(clear.updatedShoppingList)
        let restore = try withoutSavedCopies(reflectedPrefix).plan(.addItem(name: "clear partial mint", quantity: 2, unit: "bunch", categoryKey: "produce", iconKey: "leaf", clientMutationID: "cm_clear_partial_b"))
        let expectedRestoredQuantity = try #require(restore.updatedShoppingList?.receiptItems.first { $0.name == "clear partial mint" }?.quantity)
        var writes = 0
        var reads = 0
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyApplied: { _ in },
            executeRemote: { _ in
                writes += 1
                if writes <= 3 { throw cancelled }
            },
            fetchShoppingList: {
                reads += 1
                return reads <= 3 ? baseline : reflectedPrefix
            },
            recordShoppingList: { visible = $0 },
            recordFeedback: { feedback = $0 },
            sleep: neverRunsOut
        )

        #expect(try await coordinator.submit(first) == .recovering)
        #expect(try await coordinator.submit(clear) == .recovering)
        #expect(try await coordinator.submit(restore) == .recovering)
        #expect(try await coordinator.retryCurrentRecovery() == .synced)
        #expect(feedback?.identity == restore.identity)
        #expect(visible.receiptItems.count == 1)
        #expect(visible.receiptItems.first?.name == "clear partial mint")
        #expect(visible.receiptItems.first?.quantity == expectedRestoredQuantity)
    }

    @MainActor
    @Test("clear and restore recovery fails closed when cleared rows remain active")
    func clearRestoreRecoveryFailsClosedWhenClearIsAbsent() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        var feedback: ShoppingMutationFeedback?
        let cancelled = APITransportError(kind: .cancelled, requestID: nil, statusCode: nil, apiError: nil, retryDecision: .doNotRetry)
        let first = try withoutSavedCopies(baseline).plan(.addItem(name: "clear impossible mint", quantity: 1, unit: "bunch", categoryKey: "produce", iconKey: "leaf", clientMutationID: "cm_clear_impossible_a"))
        let clear = try withoutSavedCopies(try #require(first.updatedShoppingList)).plan(.clearAll(clientMutationID: "cm_clear_impossible_x", confirmation: .confirmed))
        let restore = try withoutSavedCopies(try #require(clear.updatedShoppingList)).plan(.addItem(name: "clear impossible mint", quantity: 2, unit: "bunch", categoryKey: "produce", iconKey: "leaf", clientMutationID: "cm_clear_impossible_b"))
        let serverWithoutClear = try #require(try withoutSavedCopies(baseline).plan(.addItem(name: "clear impossible mint", quantity: 2, unit: "bunch", categoryKey: "produce", iconKey: "leaf", clientMutationID: "cm_clear_impossible_server")).updatedShoppingList)
        var writes = 0
        var reads = 0
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyApplied: { _ in },
            executeRemote: { _ in
                writes += 1
                if writes <= 3 { throw cancelled }
            },
            fetchShoppingList: {
                reads += 1
                return reads <= 3 ? baseline : serverWithoutClear
            },
            recordShoppingList: { _ in },
            recordFeedback: { feedback = $0 },
            sleep: neverRunsOut
        )

        #expect(try await coordinator.submit(first) == .recovering)
        #expect(try await coordinator.submit(clear) == .recovering)
        #expect(try await coordinator.submit(restore) == .recovering)
        #expect(try await coordinator.retryCurrentRecovery() == .recovering)
        #expect(feedback?.identity == first.identity)
        #expect(writes == 4)
    }

    @MainActor
    @Test("actionless recovery fails closed from composite proof and settles only by exact state")
    func actionlessRecoveryUsesExactStateInsteadOfCompositeProof() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        var feedback: ShoppingMutationFeedback?
        let cancelled = APITransportError(kind: .cancelled, requestID: nil, statusCode: nil, apiError: nil, retryDecision: .doNotRetry)
        let add = try withoutSavedCopies(baseline).plan(.addItem(name: "actionless composite mint", quantity: 1, unit: "bunch", categoryKey: "produce", iconKey: "leaf", clientMutationID: "cm_actionless_composite_add"))
        let target = try #require(add.updatedShoppingList)
        let actionless = ShoppingSurfaceMutationPlan(
            remoteRequestBuilder: add.remoteRequestBuilder,
            originalShoppingList: baseline,
            updatedShoppingList: target
        )
        var writes = 0
        var reads = 0
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyApplied: { _ in },
            executeRemote: { _ in
                writes += 1
                if writes <= 2 { throw cancelled }
            },
            fetchShoppingList: {
                reads += 1
                return reads <= 2 ? baseline : target
            },
            recordShoppingList: { _ in },
            recordFeedback: { feedback = $0 },
            sleep: neverRunsOut
        )

        #expect(try await coordinator.submit(add) == .recovering)
        #expect(try await coordinator.submit(actionless) == .recovering)
        #expect(try await coordinator.retryCurrentRecovery() == .synced)
        #expect(feedback == nil)
        #expect(writes == 2)
    }

    @MainActor
    @Test("dependent local item mutations wait and rebind after add recovery")
    func dependentMutationWaitsForRecoveryAndRebinds() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        var visible = baseline
        let cancelled = APITransportError(kind: .cancelled, requestID: nil, statusCode: nil, apiError: nil, retryDecision: .doNotRetry)
        let add = try withoutSavedCopies(baseline).plan(.addItem(name: "mint", quantity: 1, unit: "bunch", categoryKey: "produce", iconKey: "leaf", clientMutationID: "cm_dependency_add"))
        let optimistic = try #require(add.updatedShoppingList)
        let localMint = try #require(optimistic.item(id: "item_local_cm_dependency_add"))
        let remoteMint = ShoppingListItem(
            id: "item_server_mint",
            name: localMint.name,
            quantity: localMint.quantity,
            unit: localMint.unit,
            checked: localMint.checked,
            checkedAt: localMint.checkedAt,
            deletedAt: localMint.deletedAt,
            categoryKey: localMint.categoryKey,
            iconKey: localMint.iconKey,
            sortIndex: localMint.sortIndex,
            updatedAt: localMint.updatedAt
        )
        let serverAdded = ShoppingListState(
            id: optimistic.id,
            chef: optimistic.chef,
            items: optimistic.items.map { $0.id == localMint.id ? remoteMint : $0 },
            nextCursor: optimistic.nextCursor,
            updatedAt: optimistic.updatedAt
        )
        let serverChecked = try serverAdded.settingChecked(true, itemID: remoteMint.id, checkedAt: serverAdded.updatedAt, updatedAt: serverAdded.updatedAt, nextSortIndex: 20)
        let serverDeleted = try serverChecked.removingItem(id: remoteMint.id, deletedAt: serverChecked.updatedAt)
        var paths: [String] = []
        var persisted: [NativeQueuedMutation] = []
        var reads = 0
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyApplied: { persisted.append($0) },
            executeRemote: { request in
                paths.append(request.pathComponents.joined(separator: "/"))
                if paths.count == 1 { throw cancelled }
            },
            fetchShoppingList: {
                reads += 1
                return switch reads {
                case 1: baseline
                case 2: serverAdded
                case 3: serverChecked
                default: serverDeleted
                }
            },
            recordShoppingList: { visible = $0 },
            sleep: neverRunsOut
        )
        let limit = endLongWaits(in: coordinator)
        defer { limit.cancel() }

        #expect(try await coordinator.submit(add) == .recovering)
        let check = try viewModel(visible).plan(.setItemChecked(itemID: localMint.id, checked: true, clientMutationID: "cm_dependency_check"))
        let dependent = Task { try await coordinator.submit(check) }
        let delete = try viewModel(visible).plan(.deleteItem(itemID: localMint.id, clientMutationID: "cm_dependency_delete", confirmation: .confirmed))
        let dependentDelete = Task { try await coordinator.submit(delete) }
        let independentPlan = try withoutSavedCopies(visible).plan(.addItem(name: "parsley", quantity: 1, unit: "bunch", categoryKey: "produce", iconKey: "leaf", clientMutationID: "cm_dependency_independent"))
        let independent = Task { try await coordinator.submit(independentPlan) }
        let queuedCheck = ShoppingSurfaceMutationPlan(
            identity: ShoppingSurfaceMutationIdentity(kind: .setItemChecked, clientMutationID: "cm_dependency_queued", itemID: localMint.id),
            action: .setItemChecked(itemID: localMint.id, checked: false, clientMutationID: "cm_dependency_queued"),
            queuedMutation: NativeQueuedMutation.shoppingCheckItem(itemID: localMint.id, checked: false, clientMutationID: "cm_dependency_queued", createdAt: baseline.updatedAt),
            originalShoppingList: visible,
            updatedShoppingList: try? visible.settingChecked(false, itemID: localMint.id, checkedAt: nil, updatedAt: baseline.updatedAt, nextSortIndex: 21)
        )
        let queuedDependent = Task { try await coordinator.submit(queuedCheck) }
        await Task.yield()
        #expect(paths.count == 1)
        #expect(try await coordinator.retryCurrentRecovery() == .synced)
        #expect(try await dependent.value == .synced)
        #expect(try await dependentDelete.value == .synced)
        #expect(try await independent.value == .synced)
        #expect(try await queuedDependent.value == .queuedForSync)
        #expect(paths.count == 4)
        #expect(paths[1].contains(remoteMint.id))
        #expect(!paths[1].contains(localMint.id))
        #expect(paths[2].contains(remoteMint.id))
        #expect(persisted.count == 1)
    }

    @MainActor
    @Test("dependent work waits when an indeterminate add restores a deleted server item")
    func dependentWorkWaitsForDeletedServerItemRestore() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        var visible = baseline
        let cancelled = APITransportError(kind: .cancelled, requestID: nil, statusCode: nil, apiError: nil, retryDecision: .doNotRetry)
        let restore = try withoutSavedCopies(baseline).plan(.addItem(name: "basil", quantity: 1, unit: "bunch", categoryKey: "produce", iconKey: "herb", clientMutationID: "cm_restore_deleted_basil"))
        let serverRestored = try #require(restore.updatedShoppingList)
        let restoredID = "item_removed_basil"
        #expect(serverRestored.item(id: restoredID)?.deletedAt == nil)
        let serverChecked = try serverRestored.settingChecked(true, itemID: restoredID, checkedAt: serverRestored.updatedAt, updatedAt: serverRestored.updatedAt, nextSortIndex: serverRestored.items.count)
        let serverDeleted = try serverChecked.removingItem(id: restoredID, deletedAt: serverChecked.updatedAt)
        var paths: [String] = []
        var reads = 0
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyApplied: { _ in },
            executeRemote: { request in
                paths.append(request.pathComponents.joined(separator: "/"))
                if paths.count == 1 { throw cancelled }
            },
            fetchShoppingList: {
                reads += 1
                return switch reads {
                case 1: baseline
                case 2: serverRestored
                case 3: serverChecked
                default: serverDeleted
                }
            },
            recordShoppingList: { visible = $0 },
            sleep: neverRunsOut
        )
        let limit = endLongWaits(in: coordinator)
        defer { limit.cancel() }

        #expect(try await coordinator.submit(restore) == .recovering)
        let check = try viewModel(visible).plan(.setItemChecked(itemID: restoredID, checked: true, clientMutationID: "cm_restore_deleted_check"))
        let checkTask = Task { try await coordinator.submit(check) }
        await Task.yield()
        let delete = try viewModel(visible).plan(.deleteItem(itemID: restoredID, clientMutationID: "cm_restore_deleted_delete", confirmation: .confirmed))
        let deleteTask = Task { try await coordinator.submit(delete) }
        await Task.yield()
        #expect(paths.count == 1)
        #expect(try await coordinator.retryCurrentRecovery() == .synced)
        #expect(try await checkTask.value == .synced)
        #expect(try await deleteTask.value == .synced)
        #expect(paths.count == 3)
        #expect(paths[1].contains(restoredID))
        #expect(paths[2].contains(restoredID))
        #expect(visible.item(id: restoredID)?.deletedAt != nil)
    }

    @MainActor
    @Test("dependent final check waits when an indeterminate add restores a checked server item")
    func dependentCheckWaitsForCheckedServerItemRestore() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        let checkedBaseline = try baseline.settingChecked(true, itemID: "item_lemons", checkedAt: baseline.updatedAt, updatedAt: baseline.updatedAt, nextSortIndex: baseline.items.count)
        var visible = checkedBaseline
        let cancelled = APITransportError(kind: .cancelled, requestID: nil, statusCode: nil, apiError: nil, retryDecision: .doNotRetry)
        let restore = try withoutSavedCopies(checkedBaseline).plan(.addItem(name: "lemons", quantity: 2, unit: "each", categoryKey: "produce", iconKey: "lemon", clientMutationID: "cm_restore_checked_lemons"))
        let serverRestored = try #require(restore.updatedShoppingList)
        #expect(serverRestored.item(id: "item_lemons")?.isEffectivelyChecked == false)
        let serverFinal = try serverRestored.settingChecked(true, itemID: "item_lemons", checkedAt: serverRestored.updatedAt, updatedAt: serverRestored.updatedAt, nextSortIndex: serverRestored.items.count)
        var paths: [String] = []
        var reads = 0
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyApplied: { _ in },
            executeRemote: { request in
                paths.append(request.pathComponents.joined(separator: "/"))
                if paths.count == 1 { throw cancelled }
            },
            fetchShoppingList: {
                reads += 1
                return switch reads {
                case 1: checkedBaseline
                case 2: serverRestored
                default: serverFinal
                }
            },
            recordShoppingList: { visible = $0 },
            sleep: neverRunsOut
        )
        let limit = endLongWaits(in: coordinator)
        defer { limit.cancel() }

        #expect(try await coordinator.submit(restore) == .recovering)
        let finalCheck = try viewModel(visible).plan(.setItemChecked(itemID: "item_lemons", checked: true, clientMutationID: "cm_restore_checked_final"))
        let finalCheckTask = Task { try await coordinator.submit(finalCheck) }
        await Task.yield()
        #expect(paths.count == 1)
        #expect(try await coordinator.retryCurrentRecovery() == .synced)
        #expect(try await finalCheckTask.value == .synced)
        #expect(paths.count == 2)
        #expect(visible.item(id: "item_lemons")?.isEffectivelyChecked == true)
    }

    @MainActor
    @Test("definite restore rejection rejects rapid dependent work on the restored server ID")
    func definiteRestoreRejectionRejectsRapidDependents() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        var visible = baseline
        let gate = ShoppingMutationTestGate(firstResult: .failure(ShoppingMutationCoordinatorTestError.rejected))
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyApplied: { _ in },
            executeRemote: { _ in try await gate.wait() },
            fetchShoppingList: { baseline },
            recordShoppingList: { visible = $0 },
            sleep: ShoppingAddTestDeadline().sleep
        )
        let limit = endLongWaits(in: coordinator)
        defer { limit.cancel() }
        let restore = try withoutSavedCopies(baseline).plan(.addItem(name: "basil", quantity: 1, unit: "bunch", categoryKey: "produce", iconKey: "herb", clientMutationID: "cm_reject_restored_basil"))
        let restoreTask = Task { try await coordinator.submit(restore) }
        await gate.waitUntilEntered(count: 1)
        let restoredID = "item_removed_basil"
        #expect(visible.item(id: restoredID)?.deletedAt == nil)
        let check = try viewModel(visible).plan(.setItemChecked(itemID: restoredID, checked: true, clientMutationID: "cm_reject_restored_check"))
        let checkTask = Task { try await coordinator.submit(check) }
        await Task.yield()
        let delete = try viewModel(visible).plan(.deleteItem(itemID: restoredID, clientMutationID: "cm_reject_restored_delete", confirmation: .confirmed))
        let deleteTask = Task { try await coordinator.submit(delete) }
        await Task.yield()

        await gate.resumeNext()
        await #expect(throws: ShoppingMutationCoordinatorTestError.rejected) { try await restoreTask.value }
        await #expect(throws: ShoppingMutationCoordinatorError.self) { try await checkTask.value }
        await #expect(throws: ShoppingMutationCoordinatorError.self) { try await deleteTask.value }
        #expect(visible.item(id: restoredID)?.deletedAt != nil)
    }

    @MainActor
    @Test("duplicate-key recovery blocks only the row actually changed by the additive plan")
    func duplicateKeyRecoveryDoesNotBlockUnaffectedRow() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        let lemons = try #require(baseline.item(id: "item_lemons"))
        let duplicateID = "item_duplicate_lemons"
        let duplicate = ShoppingListItem(id: duplicateID, name: lemons.name, quantity: lemons.quantity, unit: lemons.unit, checked: lemons.checked, checkedAt: lemons.checkedAt, deletedAt: lemons.deletedAt, categoryKey: lemons.categoryKey, iconKey: lemons.iconKey, sortIndex: lemons.sortIndex + 10, updatedAt: lemons.updatedAt)
        let duplicateBaseline = ShoppingListState(id: baseline.id, chef: baseline.chef, items: baseline.items + [duplicate], nextCursor: baseline.nextCursor, updatedAt: baseline.updatedAt)
        let add = try withoutSavedCopies(duplicateBaseline).plan(.addItem(name: "lemons", quantity: 1, unit: "each", categoryKey: "produce", iconKey: "lemon", clientMutationID: "cm_duplicate_key_add"))
        let serverChecked = try duplicateBaseline.settingChecked(true, itemID: duplicateID, checkedAt: duplicateBaseline.updatedAt, updatedAt: duplicateBaseline.updatedAt, nextSortIndex: duplicateBaseline.items.count)
        let cancelled = APITransportError(kind: .cancelled, requestID: nil, statusCode: nil, apiError: nil, retryDecision: .doNotRetry)
        var paths: [String] = []
        var reads = 0
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyApplied: { _ in },
            executeRemote: { request in
                paths.append(request.pathComponents.joined(separator: "/"))
                if paths.count == 1 { throw cancelled }
            },
            fetchShoppingList: {
                reads += 1
                return reads == 1 ? duplicateBaseline : serverChecked
            },
            recordShoppingList: { _ in },
            sleep: neverRunsOut
        )
        let limit = endLongWaits(in: coordinator)
        defer { limit.cancel() }

        #expect(try await coordinator.submit(add) == .recovering)
        let check = try viewModel(duplicateBaseline).plan(.setItemChecked(itemID: duplicateID, checked: true, clientMutationID: "cm_duplicate_key_check"))
        let checkTask = Task { try await coordinator.submit(check) }
        for _ in 0..<10 where paths.count < 2 { await Task.yield() }
        #expect(paths.count == 2)
        if paths.count < 2 {
            coordinator.resetScope()
            await #expect(throws: CancellationError.self) { try await checkTask.value }
        } else {
            #expect(try await checkTask.value == .synced)
            #expect(paths[1].contains(duplicateID))
        }
    }

    @MainActor
    @Test("ambiguous recipe recovery retains dependent local work")
    func ambiguousRecipeRecoveryRetainsDependentWork() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        let cancelled = APITransportError(kind: .cancelled, requestID: nil, statusCode: nil, apiError: nil, retryDecision: .doNotRetry)
        let recipe = try viewModel(baseline).plan(.addRecipeIngredients(
            recipeID: "recipe_duplicate_mint",
            scaleFactor: 1,
            recipeIngredients: [
                RecipeIngredient(id: "mint_a", name: "mint", quantity: 1, unit: "bunch"),
                RecipeIngredient(id: "mint_b", name: "mint", quantity: 1, unit: "bunch")
            ],
            clientMutationID: "cm_ambiguous_recipe"
        ))
        let optimistic = try #require(recipe.updatedShoppingList)
        let localMint = try #require(optimistic.receiptItems.first { $0.name == "mint" })
        let remoteMint = ShoppingListItem(
            id: "item_server_recipe_mint",
            name: localMint.name,
            quantity: localMint.quantity,
            unit: localMint.unit,
            checked: localMint.checked,
            checkedAt: localMint.checkedAt,
            deletedAt: localMint.deletedAt,
            categoryKey: localMint.categoryKey,
            iconKey: localMint.iconKey,
            sortIndex: localMint.sortIndex,
            updatedAt: localMint.updatedAt
        )
        let serverApplied = ShoppingListState(
            id: optimistic.id,
            chef: optimistic.chef,
            items: optimistic.items.map { $0.id == localMint.id ? remoteMint : $0 },
            nextCursor: optimistic.nextCursor,
            updatedAt: optimistic.updatedAt
        )
        var fetchContinuation: CheckedContinuation<ShoppingListState, Never>?
        var shouldSuspendFetch = true
        var writes = 0
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyApplied: { _ in },
            executeRemote: { _ in
                writes += 1
                if writes == 1 { throw cancelled }
            },
            fetchShoppingList: {
                if shouldSuspendFetch {
                    shouldSuspendFetch = false
                    return await withCheckedContinuation { fetchContinuation = $0 }
                }
                return serverApplied
            },
            recordShoppingList: { _ in },
            sleep: neverRunsOut
        )
        let limit = endLongWaits(in: coordinator)
        defer { limit.cancel() }
        let creator = Task { try await coordinator.submit(recipe) }
        while fetchContinuation == nil { await Task.yield() }
        let unresolvedLocalID = "item_local_cm_ambiguous_recipe-ingredient-2"
        let dependentPlan = ShoppingSurfaceMutationPlan(
            identity: ShoppingSurfaceMutationIdentity(kind: .setItemChecked, clientMutationID: "cm_ambiguous_check", itemID: unresolvedLocalID),
            action: .setItemChecked(itemID: unresolvedLocalID, checked: true, clientMutationID: "cm_ambiguous_check"),
            remoteRequestBuilder: try ShoppingListRequests.setItemChecked(id: unresolvedLocalID, checked: true, clientMutationID: "cm_ambiguous_check"),
            originalShoppingList: optimistic
        )
        let dependent = Task { try await coordinator.submit(dependentPlan) }
        fetchContinuation?.resume(returning: serverApplied)
        #expect(try await creator.value == .recovering)
        #expect(try await coordinator.retryCurrentRecovery() == .recovering)
        #expect(writes == 1)
        coordinator.resetScope()
        await #expect(throws: CancellationError.self) { try await dependent.value }
    }

    @MainActor
    @Test("matching add names do not prove unapplied quantities or recipe scaling")
    func addEvidenceRequiresExactPlannedProductState() async throws {
        let fixture = try ShoppingListState.decodeFromBundle()
        let baseline = try fixture.addingOrRestoringItem(
            name: "mint",
            quantity: 1,
            unit: "bunch",
            categoryKey: "produce",
            iconKey: "leaf",
            clientMutationID: "cm_existing_mint"
        ).shoppingList
        let cancelled = APITransportError(kind: .cancelled, requestID: nil, statusCode: nil, apiError: nil, retryDecision: .doNotRetry)

        func reconcile(_ plan: ShoppingSurfaceMutationPlan) async throws -> ShoppingSurfaceMutationOutcome {
            let coordinator = ShoppingMutationCoordinator(
                persistAlreadyApplied: { _ in },
                executeRemote: { _ in throw cancelled },
                fetchShoppingList: { baseline },
                recordShoppingList: { _ in },
                sleep: neverRunsOut
            )
            return try await coordinator.submit(plan)
        }

        let add = try withoutSavedCopies(baseline).plan(.addItem(
            name: "mint",
            quantity: 3,
            unit: "bunch",
            categoryKey: "spices",
            iconKey: "pot",
            clientMutationID: "cm_add_proof"
        ))
        #expect(try await reconcile(add) == .recovering)

        let recipe = try viewModel(baseline).plan(.addRecipeIngredients(
            recipeID: "recipe_scaled_mint",
            scaleFactor: 2,
            recipeIngredients: [RecipeIngredient(id: "ingredient_mint", name: "mint", quantity: 2, unit: "bunch")],
            clientMutationID: "cm_recipe_proof"
        ))
        #expect(try await reconcile(recipe) == .recovering)

        let existingMint = try #require(baseline.receiptItems.first { $0.name == "mint" })
        let duplicateMint = ShoppingListItem(
            id: "item_duplicate_mint",
            name: " MINT ",
            quantity: nil,
            unit: " BUNCH ",
            checked: false,
            checkedAt: nil,
            deletedAt: nil,
            categoryKey: "produce",
            iconKey: "leaf",
            sortIndex: existingMint.sortIndex + 1,
            updatedAt: existingMint.updatedAt
        )
        let duplicateBaseline = ShoppingListState(
            id: baseline.id,
            chef: baseline.chef,
            items: baseline.items + [duplicateMint],
            nextCursor: baseline.nextCursor,
            updatedAt: baseline.updatedAt
        )
        let duplicatePlan = try withoutSavedCopies(duplicateBaseline).plan(.addItem(
            name: "mint",
            quantity: 1,
            unit: "bunch",
            categoryKey: "produce",
            iconKey: "leaf",
            clientMutationID: "cm_duplicate_proof"
        ))
        let duplicateCoordinator = ShoppingMutationCoordinator(
            persistAlreadyApplied: { _ in },
            executeRemote: { _ in throw cancelled },
            fetchShoppingList: { duplicateBaseline },
            recordShoppingList: { _ in },
            sleep: neverRunsOut
        )
        #expect(try await duplicateCoordinator.submit(duplicatePlan) == .recovering)
        #expect(try await duplicateCoordinator.submit(duplicatePlan) == .recovering)

        let incompletePlan = ShoppingSurfaceMutationPlan(
            action: .addItem(
                name: "mint",
                quantity: 1,
                unit: "bunch",
                categoryKey: "produce",
                iconKey: "leaf",
                clientMutationID: "cm_incomplete_proof"
            ),
            remoteRequestBuilder: add.remoteRequestBuilder,
            originalShoppingList: baseline
        )
        #expect(try await reconcile(incompletePlan) == .recovering)

        var fallbackReads = 0
        let appliedAdd = try #require(add.updatedShoppingList)
        let fallbackCoordinator = ShoppingMutationCoordinator(
            persistAlreadyApplied: { _ in },
            executeRemote: { _ in throw cancelled },
            fetchShoppingList: {
                fallbackReads += 1
                return fallbackReads <= 2 ? baseline : appliedAdd
            },
            recordShoppingList: { _ in },
            sleep: neverRunsOut
        )
        let invalidProjection = ShoppingSurfaceMutationPlan(
            action: .setItemChecked(
                itemID: "missing-item",
                checked: true,
                clientMutationID: "cm_invalid_projection"
            ),
            remoteRequestBuilder: add.remoteRequestBuilder,
            originalShoppingList: baseline
        )
        #expect(try await fallbackCoordinator.submit(add) == .recovering)
        #expect(try await fallbackCoordinator.submit(invalidProjection) == .recovering)
        #expect(try await fallbackCoordinator.retryCurrentRecovery() == .synced)
    }

    @MainActor
    @Test("a retained failure survives an unrelated recovery settling")
    func retainedFailureSurvivesUnrelatedRecoverySettlement() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        let cancelled = APITransportError(kind: .cancelled, requestID: nil, statusCode: nil, apiError: nil, retryDecision: .doNotRetry)
        var writes = 0
        var reads = 0
        var feedback: ShoppingMutationFeedback?
        let add = try withoutSavedCopies(baseline).plan(.addItem(
            name: "mint",
            quantity: 1,
            unit: "bunch",
            categoryKey: "produce",
            iconKey: nil,
            clientMutationID: "cm_retained_recovery"
        ))
        let applied = try #require(add.updatedShoppingList)
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyApplied: { _ in },
            executeRemote: { _ in
                writes += 1
                if writes == 1 { throw ShoppingMutationCoordinatorTestError.rejected }
                throw cancelled
            },
            fetchShoppingList: {
                reads += 1
                return reads == 1 ? baseline : applied
            },
            recordShoppingList: { _ in },
            recordFeedback: { feedback = $0 },
            sleep: neverRunsOut
        )
        let failed = try viewModel(baseline).plan(.setItemChecked(
            itemID: "item_lemons",
            checked: true,
            clientMutationID: "cm_retained_failure"
        ))
        await #expect(throws: ShoppingMutationCoordinatorTestError.rejected) {
            try await coordinator.submit(failed)
        }
        #expect(try await coordinator.submit(add) == .recovering)
        // The change waiting on Retry comes first; the refusal is still there once it settles.
        #expect(feedback?.identity == add.identity)
        #expect(try await coordinator.retryCurrentRecovery() == .synced)
        #expect(feedback?.identity == failed.identity)
    }

    @MainActor
    @Test("dependency analysis covers recipe-created and actionless journal entries")
    func dependencyAnalysisCoversRecipeAndActionlessEntries() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        let ingredients = [RecipeIngredient(id: "ingredient_mint", name: "mint", quantity: 1, unit: "bunch")]
        var visible = baseline
        let recipeGate = ShoppingMutationTestGate(firstResult: .failure(ShoppingMutationCoordinatorTestError.rejected))
        let recipeCoordinator = ShoppingMutationCoordinator(
            persistAlreadyApplied: { _ in },
            executeRemote: { _ in try await recipeGate.wait() },
            fetchShoppingList: { baseline },
            recordShoppingList: { visible = $0 },
            sleep: neverRunsOut
        )
        let limit = endLongWaits(in: recipeCoordinator)
        defer { limit.cancel() }
        let recipe = try viewModel(baseline).plan(.addRecipeIngredients(
            recipeID: "recipe_dependency",
            scaleFactor: 1,
            recipeIngredients: ingredients,
            clientMutationID: "cm_recipe_dependency"
        ))
        let recipeTask = Task { try await recipeCoordinator.submit(recipe) }
        await recipeGate.waitUntilEntered(count: 1)
        let dependent = try viewModel(visible).plan(.deleteItem(
            itemID: "item_local_cm_recipe_dependency-ingredient-1",
            clientMutationID: "cm_recipe_dependency_delete",
            confirmation: .confirmed
        ))
        let dependentTask = Task { try await recipeCoordinator.submit(dependent) }
        await recipeGate.resumeNext()
        await #expect(throws: ShoppingMutationCoordinatorTestError.rejected) { try await recipeTask.value }
        await #expect(throws: ShoppingMutationCoordinatorError.dependencyRejected(dependent.identity)) { try await dependentTask.value }

        let request = try #require(recipe.remoteRequestBuilder)
        let actionlessGate = ShoppingMutationTestGate(firstResult: .failure(ShoppingMutationCoordinatorTestError.rejected))
        let actionlessCoordinator = ShoppingMutationCoordinator(
            persistAlreadyApplied: { _ in },
            executeRemote: { _ in try await actionlessGate.wait() },
            fetchShoppingList: { baseline },
            recordShoppingList: { _ in },
            sleep: neverRunsOut
        )
        let actionless = ShoppingSurfaceMutationPlan(
            remoteRequestBuilder: request,
            originalShoppingList: baseline,
            updatedShoppingList: baseline
        )
        let firstTask = Task { try await actionlessCoordinator.submit(actionless) }
        await actionlessGate.waitUntilEntered(count: 1)
        let secondTask = Task { try await actionlessCoordinator.submit(actionless) }
        await actionlessGate.resumeNext()
        await #expect(throws: ShoppingMutationCoordinatorTestError.rejected) { try await firstTask.value }
        await actionlessGate.waitUntilEntered(count: 2)
        await actionlessGate.resumeNext()
        #expect(try await secondTask.value == .synced)
    }

    @MainActor
    @Test("an add still being sent at its deadline is saved under the same id and synced")
    func slowAddIsSavedAtItsDeadline() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        var visible = baseline
        var savedIDs: [String] = []
        var syncRequests = 0
        let gate = ShoppingMutationTestGate()
        let deadline = ShoppingAddTestDeadline()
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyApplied: { savedIDs.append($0.clientMutationID) },
            executeRemote: { _ in try await gate.wait() },
            fetchShoppingList: { baseline },
            recordShoppingList: { visible = $0 },
            requestSync: { syncRequests += 1 },
            sleep: deadline.sleep
        )
        let add = Task { [plan = try addMint(to: visible, id: "cm_slow_add")] in try await coordinator.submit(plan) }
        await gate.waitUntilEntered(count: 1)

        await deadline.pass()

        #expect(try await add.value == .queuedForSync)
        #expect(savedIDs == ["cm_slow_add"])
        #expect(syncRequests == 1)
        #expect(visible.item(id: "item_local_cm_slow_add")?.name == "mint")

        await gate.resumeNext()
        await Task.yield()
        #expect(savedIDs == ["cm_slow_add"])
        #expect(visible.item(id: "item_local_cm_slow_add")?.name == "mint")
    }

    @MainActor
    @Test("an add waiting behind a slow change is saved with it, in order")
    func addBehindSlowChangeIsSavedWithIt() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        var visible = baseline
        var savedIDs: [String] = []
        let gate = ShoppingMutationTestGate()
        let deadline = ShoppingAddTestDeadline()
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyApplied: { savedIDs.append($0.clientMutationID) },
            executeRemote: { _ in try await gate.wait() },
            fetchShoppingList: { baseline },
            recordShoppingList: { visible = $0 },
            sleep: deadline.sleep
        )
        let check = Task { [plan = try checkLemons(in: visible, id: "cm_slow_check")] in try await coordinator.submit(plan) }
        await gate.waitUntilEntered(count: 1)
        let add = Task { [plan = try addMint(to: visible, id: "cm_waiting_add")] in try await coordinator.submit(plan) }

        await deadline.pass()

        #expect(try await add.value == .queuedForSync)
        #expect(try await check.value == .queuedForSync)
        #expect(savedIDs == ["cm_slow_check", "cm_waiting_add"])
        #expect(visible.item(id: "item_lemons")?.checked == true)
        #expect(visible.item(id: "item_local_cm_waiting_add")?.name == "mint")
        await gate.resumeNext()
    }

    @MainActor
    @Test("an add the server took answers at its deadline while the list is still being read")
    func sentAddAnswersWhileListIsRead() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        var visible = baseline
        var savedIDs: [String] = []
        let gate = ShoppingMutationTestGate()
        let deadline = ShoppingAddTestDeadline()
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyApplied: { savedIDs.append($0.clientMutationID) },
            executeRemote: { _ in },
            fetchShoppingList: {
                try await gate.wait()
                return baseline
            },
            recordShoppingList: { visible = $0 },
            sleep: deadline.sleep
        )
        let add = Task { [plan = try addMint(to: visible, id: "cm_sent_add")] in try await coordinator.submit(plan) }
        await gate.waitUntilEntered(count: 1)

        await deadline.pass()
        #expect(try await add.value == .synced)

        // The read goes on, and the list still ends up as the server has it.
        await gate.resumeNext()
        while visible != baseline { await Task.yield() }
        #expect(savedIDs.isEmpty)
    }

    @MainActor
    @Test("an add waiting for an earlier change's read is saved at its deadline")
    func addBehindSlowReadIsSaved() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        var visible = baseline
        var savedIDs: [String] = []
        let gate = ShoppingMutationTestGate()
        let deadline = ShoppingAddTestDeadline()
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyApplied: { savedIDs.append($0.clientMutationID) },
            executeRemote: { _ in },
            fetchShoppingList: {
                try await gate.wait()
                return baseline
            },
            recordShoppingList: { visible = $0 },
            sleep: deadline.sleep
        )
        let check = Task { [plan = try checkLemons(in: visible, id: "cm_sent_check")] in try await coordinator.submit(plan) }
        await gate.waitUntilEntered(count: 1)
        let add = Task { [plan = try addMint(to: visible, id: "cm_unsent_add")] in try await coordinator.submit(plan) }

        await deadline.pass()

        #expect(try await add.value == .queuedForSync)
        #expect(try await check.value == .recovering)
        #expect(savedIDs == ["cm_unsent_add"])
        await gate.resumeNext()
    }

    @MainActor
    @Test("an add whose answer is lost is saved at once when the list can't show it arrived", arguments: [true, false])
    func lostAddIsSavedAtOnce(readFails: Bool) async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        var visible = baseline
        var savedIDs: [String] = []
        var syncRequests = 0
        var feedback: ShoppingMutationFeedback?
        let sends = ShoppingMutationTestGate(firstResult: .failure(Self.cancelled))
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyApplied: { savedIDs.append($0.clientMutationID) },
            executeRemote: { _ in try await sends.wait() },
            fetchShoppingList: {
                if readFails { throw ShoppingMutationCoordinatorTestError.readFailed }
                return baseline
            },
            recordShoppingList: { visible = $0 },
            recordFeedback: { feedback = $0 },
            requestSync: { syncRequests += 1 },
            sleep: ShoppingAddTestDeadline().sleep
        )
        let add = Task { [plan = try addMint(to: visible, id: "cm_lost_add")] in try await coordinator.submit(plan) }
        await sends.waitUntilEntered(count: 1)
        let check = Task { [plan = try checkLemons(in: visible, id: "cm_later_check")] in try await coordinator.submit(plan) }
        await Task.yield()
        await sends.resumeNext()

        #expect(try await add.value == .queuedForSync)
        #expect(try await check.value == .queuedForSync)
        #expect(savedIDs == ["cm_lost_add", "cm_later_check"])
        #expect(syncRequests == 1)
        #expect(feedback == nil)
        #expect(visible.receiptItems.filter { $0.name == "mint" }.count == 1)
    }

    /// What the cook does between checking an item off and the add that runs out of time.
    enum ChangeInBetween: CaseIterable, Sendable {
        case nothing, clearAll, sameProductAgain
    }

    @MainActor
    @Test("a late add is saved after everything made before it, starting with the unread add those changes need", arguments: ChangeInBetween.allCases)
    func lateAddIsSavedAfterWhatCameBefore(inBetween: ChangeInBetween) async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        var visible = baseline
        var savedIDs: [String] = []
        var feedback: ShoppingMutationFeedback?
        let deadline = ShoppingAddTestDeadline()
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyApplied: { savedIDs.append($0.clientMutationID) },
            executeRemote: { _ in },
            fetchShoppingList: { throw ShoppingMutationCoordinatorTestError.readFailed },
            recordShoppingList: { visible = $0 },
            recordFeedback: { feedback = $0 },
            sleep: deadline.sleep
        )
        let limit = endLongWaits(in: coordinator)
        defer { limit.cancel() }
        #expect(try await coordinator.submit(addMint(to: visible, id: "cm_unread_add")) == .recovering)
        await deadline.pass()

        var changes = [Task { [plan = try viewModel(visible).plan(.setItemChecked(
            itemID: "item_local_cm_unread_add",
            checked: true,
            clientMutationID: "cm_parked_check"
        ))] in try await coordinator.submit(plan) }]
        while visible.item(id: "item_local_cm_unread_add")?.isEffectivelyChecked != true { await Task.yield() }
        switch inBetween {
        case .nothing:
            break
        case .clearAll:
            changes.append(Task { [plan = try viewModel(visible).plan(.clearAll(clientMutationID: "cm_between", confirmation: .confirmed))] in
                try await coordinator.submit(plan)
            })
            while !visible.receiptItems.isEmpty { await Task.yield() }
        case .sameProductAgain:
            changes.append(Task { [plan = try addMint(to: visible, id: "cm_between")] in try await coordinator.submit(plan) })
            while visible.item(id: "item_local_cm_unread_add")?.isEffectivelyChecked != false { await Task.yield() }
        }
        changes.append(Task { [plan = try addItem("basil", to: visible, id: "cm_late_add")] in try await coordinator.submit(plan) })
        while !visible.activeItems.contains(where: { $0.name == "basil" }) { await Task.yield() }

        await deadline.pass()

        for change in changes {
            #expect(try await change.value == .queuedForSync)
        }
        #expect(savedIDs == ["cm_unread_add", "cm_parked_check"] + (inBetween == .nothing ? [] : ["cm_between"]) + ["cm_late_add"])
        #expect(feedback == nil)
        #expect(visible.receiptItems.contains { $0.name == "basil" })
        #expect(visible.receiptItems.filter { $0.name == "mint" }.map(\.isEffectivelyChecked) == (inBetween == .clearAll ? [] : [inBetween == .nothing]))
        #expect(try await coordinator.retryCurrentRecovery() == .synced)
    }

    @MainActor
    @Test("a late add leaves behind a change whose item's own add can't be saved")
    func lateAddLeavesChangeAwaitingItsItem() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        var visible = baseline
        var savedIDs: [String] = []
        let deadline = ShoppingAddTestDeadline()
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyApplied: { savedIDs.append($0.clientMutationID) },
            executeRemote: { _ in },
            fetchShoppingList: { throw ShoppingMutationCoordinatorTestError.readFailed },
            recordShoppingList: { visible = $0 },
            sleep: deadline.sleep
        )
        let unsavable = try withoutSavedCopies(visible).plan(.addItem(
            name: "mint", quantity: nil, unit: nil, categoryKey: nil, iconKey: nil, clientMutationID: "cm_unread_add"
        ))
        #expect(try await coordinator.submit(unsavable) == .recovering)
        await deadline.pass()

        let check = Task { [plan = try viewModel(visible).plan(.setItemChecked(
            itemID: "item_local_cm_unread_add",
            checked: true,
            clientMutationID: "cm_parked_check"
        ))] in try await coordinator.submit(plan) }
        await Task.yield()
        let add = Task { [plan = try addItem("basil", to: visible, id: "cm_late_add")] in try await coordinator.submit(plan) }

        await deadline.pass()

        #expect(try await add.value == .queuedForSync)
        #expect(savedIDs == ["cm_late_add"])
        coordinator.resetScope()
        await #expect(throws: CancellationError.self) { try await check.value }
    }

    /// How a change made after an add the server took ends.
    enum LaterChange: CaseIterable, Sendable {
        case made, refused, lost
    }

    @MainActor
    @Test("an add the server took doesn't come back once the list has been read without it", arguments: LaterChange.allCases)
    func readSettlesTakenAdd(later: LaterChange) async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        let cleared = try #require(try viewModel(baseline).plan(.clearAll(clientMutationID: "cm_server", confirmation: .confirmed)).updatedShoppingList)
        var visible = baseline
        var writes = 0
        var reads = 0
        var feedback: ShoppingMutationFeedback?
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyApplied: { _ in },
            executeRemote: { _ in
                writes += 1
                guard writes > 1 else { return }
                switch later {
                case .made: break
                case .refused: throw Self.refusal(status: 404)
                case .lost: throw Self.cancelled
                }
            },
            fetchShoppingList: {
                reads += 1
                if reads == 1 { throw ShoppingMutationCoordinatorTestError.readFailed }
                return later == .made ? cleared : baseline
            },
            recordShoppingList: { visible = $0 },
            recordFeedback: { feedback = $0 },
            sleep: ShoppingAddTestDeadline().sleep
        )
        let limit = endLongWaits(in: coordinator)
        defer { limit.cancel() }
        #expect(try await coordinator.submit(addPlan("mint", to: baseline)) == .recovering)
        #expect(visible.receiptItems.contains { $0.name == "mint" })

        switch later {
        case .made:
            let clear = try viewModel(visible).plan(.clearAll(clientMutationID: "cm_clear", confirmation: .confirmed))
            #expect(try await coordinator.submit(clear) == .synced)
            #expect(visible.receiptItems.isEmpty)
            #expect(feedback == nil)
        case .refused:
            await #expect(throws: APITransportError.self) { try await coordinator.submit(checkLemons(in: visible, id: "cm_lemons")) }
            #expect(feedback?.state == .failed)
        case .lost:
            let check = try checkLemons(in: visible, id: "cm_lemons")
            #expect(try await coordinator.submit(check) == .recovering)
            #expect(feedback?.identity == check.identity)
        }
        #expect(!visible.receiptItems.contains { $0.name == "mint" })
        #expect(writes == 2)
    }

    @MainActor
    @Test("a change waiting for an item another device altered goes out once the list is read", arguments: [true, false], [false, true])
    func changeAwaitingAlteredItemGoesOut(isDeleted: Bool, firstRetryReadFails: Bool) async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        let add = try addPlan("mint", to: baseline)
        let mint = try #require(add.updatedShoppingList?.item(id: "item_local_cm_mint"))
        let more = ShoppingListItem(
            id: "item_server_mint", name: mint.name, quantity: 3, unit: mint.unit, checked: false, checkedAt: nil, deletedAt: nil,
            categoryKey: mint.categoryKey, iconKey: mint.iconKey, sortIndex: mint.sortIndex, updatedAt: mint.updatedAt
        )
        let server = isDeleted ? baseline : ShoppingListState(
            id: baseline.id, chef: baseline.chef, items: baseline.items + [more], nextCursor: baseline.nextCursor, updatedAt: baseline.updatedAt
        )
        var visible = baseline
        var paths: [String] = []
        var saved: [String] = []
        var failingReads = firstRetryReadFails ? 2 : 1
        var feedback: ShoppingMutationFeedback?
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyApplied: { saved.append($0.clientMutationID) },
            executeRemote: { paths.append($0.pathComponents.joined(separator: "/")) },
            fetchShoppingList: {
                if failingReads > 0 {
                    failingReads -= 1
                    throw ShoppingMutationCoordinatorTestError.readFailed
                }
                return server
            },
            recordShoppingList: { visible = $0 },
            recordFeedback: { feedback = $0 },
            sleep: ShoppingAddTestDeadline().sleep
        )
        let limit = endLongWaits(in: coordinator)
        defer { limit.cancel() }
        #expect(try await coordinator.submit(add) == .recovering)
        let plan = try viewModel(visible).plan(.setItemChecked(itemID: mint.id, checked: true, clientMutationID: "cm_check"))
        let check = Task { try await coordinator.submit(plan) }
        while visible.item(id: mint.id)?.isEffectivelyChecked != true { await Task.yield() }

        _ = try await coordinator.retryCurrentRecovery()

        #expect(try await check.value == (isDeleted ? .queuedForSync : .synced))
        // Sent again under its own ID, the add is made once and tells the queue which item the check is for.
        #expect(saved == (isDeleted ? ["cm_mint", "cm_check"] : []))
        #expect(paths.count == (isDeleted ? 1 : 2))
        #expect(isDeleted || paths.last?.contains("item_server_mint") == true)
        #expect(feedback == nil)
    }

    /// The request Retry is waiting for when an add runs out of time.
    enum RetryStep: CaseIterable, Sendable {
        case notRetrying, firstRead, send, lastRead
    }

    @MainActor
    @Test("an add made after a tick whose answer was lost is saved behind it, wherever Retry has got to", arguments: RetryStep.allCases)
    func lostTickIsSavedBeforeTheAdd(step: RetryStep) async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        let tick = try checkLemons(in: baseline, id: "cm_lost_tick")
        let ticked = try #require(tick.updatedShoppingList)
        var visible = baseline
        var savedIDs: [String] = []
        var feedback: ShoppingMutationFeedback?
        var ticks = 0
        var reads = 0
        let held = ShoppingMutationTestGate()
        let adds = ShoppingMutationTestGate()
        let deadline = ShoppingAddTestDeadline()
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyApplied: { savedIDs.append($0.clientMutationID) },
            executeRemote: { request in
                guard request == tick.remoteRequestBuilder else { return try await adds.wait() }
                ticks += 1
                if ticks == 1 { throw Self.cancelled }
                if step == .send { try await held.wait() }
            },
            fetchShoppingList: {
                reads += 1
                if (step == .firstRead && reads == 2) || (step == .lastRead && reads == 3) { try await held.wait() }
                return ticks > 1 ? ticked : baseline
            },
            recordShoppingList: { visible = $0 },
            recordFeedback: { feedback = $0 },
            sleep: deadline.sleep
        )
        let limit = endLongWaits(in: coordinator)
        defer { limit.cancel() }
        #expect(try await coordinator.submit(tick) == .recovering)
        let retry: Task<ShoppingSurfaceMutationOutcome, Error>? = step == .notRetrying ? nil : Task { try await coordinator.retryCurrentRecovery() }
        if retry != nil { await held.waitUntilEntered(count: 1) }
        let add = Task { [plan = try addMint(to: visible, id: "cm_late_add")] in try await coordinator.submit(plan) }
        // By its last read, Retry has had the server's answer to the tick, so the add is sent, and saved once it is late.
        if step == .lastRead {
            await adds.waitUntilEntered(count: 1)
            await deadline.pass()
        }

        #expect(try await add.value == .queuedForSync)
        await held.resumeNext()
        if let retry { #expect(try await retry.value == .synced) }
        #expect(try await coordinator.retryCurrentRecovery() == .synced)
        #expect(savedIDs == (step == .lastRead ? [] : ["cm_lost_tick"]) + ["cm_late_add"])
        #expect(ticks == (step == .send || step == .lastRead ? 2 : 1))
        #expect(visible.item(id: "item_lemons")?.isEffectivelyChecked == true)
        #expect(visible.receiptItems.contains { $0.name == "mint" })
        #expect(feedback == nil)
        await adds.resumeNext()
    }

    @MainActor
    @Test("before a change enters the queue another way, the ones waiting for an answer or for Retry are saved, and sign-out ends that wait")
    func changesUnderWayAreSaved() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        let request = ShoppingMutationTestGate()
        let save = ShoppingMutationTestGate()
        var visible = baseline
        var writes = 0
        var saves: [[String]] = []
        var feedback: ShoppingMutationFeedback?
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyAppliedBatch: { batch in
                saves.append(batch.map(\.clientMutationID))
                if saves.count == 3 { try await save.wait() }
            },
            executeRemote: { _ in
                writes += 1
                if writes == 1 { throw Self.cancelled }
                try await request.wait()
            },
            fetchShoppingList: { baseline },
            recordShoppingList: { visible = $0 },
            recordFeedback: { feedback = $0 },
            sleep: ShoppingAddTestDeadline().sleep
        )
        let limit = endLongWaits(in: coordinator)
        defer { limit.cancel() }
        await coordinator.saveChangesUnderWay()
        #expect(saves.isEmpty)

        #expect(try await coordinator.submit(checkLemons(in: baseline, id: "cm_lost")) == .recovering)
        await coordinator.saveChangesUnderWay()
        #expect(saves == [["cm_lost"]])
        #expect(feedback == nil)

        let clear = Task { [plan = try viewModel(visible).plan(.clearAll(clientMutationID: "cm_clear", confirmation: .confirmed))] in
            try await coordinator.submit(plan)
        }
        await request.waitUntilEntered(count: 1)
        let add = Task { [plan = try addPlan("mint", to: visible)] in try await coordinator.submit(plan) }
        while !visible.receiptItems.contains(where: { $0.name == "mint" }) { await Task.yield() }
        await coordinator.saveChangesUnderWay()
        #expect(saves == [["cm_lost"], ["cm_clear", "cm_mint"]])
        #expect(try await clear.value == .queuedForSync)
        #expect(try await add.value == .queuedForSync)

        let tick = Task { [plan = try checkLemons(in: baseline, id: "cm_tick")] in try await coordinator.submit(plan) }
        await request.waitUntilEntered(count: 2)
        let handOver = Task { await coordinator.saveChangesUnderWay() }
        await save.waitUntilEntered(count: 1)
        coordinator.resetScope()
        await handOver.value
        await #expect(throws: CancellationError.self) { try await tick.value }
        await save.resumeNext()
        await request.resumeNext()
        await request.resumeNext()
    }

    /// A change the server never got, and the one made after it that sending it late would undo.
    enum LostChange: CaseIterable, Sendable {
        case clearAll, clearCompleted, tick, recipe

        var isSavedAtOnce: Bool { self == .clearAll || self == .clearCompleted }

        /// The list once both have been made in order, with a star at what is ticked.
        var bothMade: [String] {
            switch self {
            case .clearAll: ["mint"]
            case .clearCompleted: ["parmesan", "spaghetti*"]
            case .tick: ["lemons", "parmesan", "spaghetti"]
            case .recipe: []
            }
        }
    }

    @MainActor
    @Test("Retry can't undo what was changed after a change whose answer was lost", arguments: LostChange.allCases)
    func lostChangeKeepsItsPlace(lost: LostChange) async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        let lemonsTicked = try #require(try checkLemons(in: baseline, id: "cm_before").updatedShoppingList)
        let start = lost == .clearCompleted ? lemonsTicked : baseline
        let server = ShoppingTestServer(list: start)
        var visible = start
        var sends = 0
        var saved: [NativeQueuedMutation] = []
        var feedback: ShoppingMutationFeedback?
        func make(_ plan: ShoppingSurfaceMutationPlan?) throws {
            let action = try #require(plan?.action)
            server.list = try #require(try viewModel(server.list).plan(action).updatedShoppingList)
        }
        func shown(_ list: ShoppingListState) -> [String] {
            list.receiptItems.map { $0.name + ($0.isEffectivelyChecked ? "*" : "") }.sorted()
        }
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyAppliedBatch: { saved += $0 },
            executeRemote: { request in
                sends += 1
                if sends == 1 { throw Self.cancelled }
                try make(server.plans.first { $0.remoteRequestBuilder == request })
            },
            fetchShoppingList: { server.list },
            recordShoppingList: { visible = $0 },
            recordFeedback: { feedback = $0 },
            sleep: ShoppingAddTestDeadline().sleep
        )
        let limit = endLongWaits(in: coordinator)
        defer { limit.cancel() }

        let first = switch lost {
        case .clearAll: try viewModel(visible).plan(.clearAll(clientMutationID: "cm_lost", confirmation: .confirmed))
        case .clearCompleted: try viewModel(visible).plan(.clearCompleted(clientMutationID: "cm_lost", confirmation: .confirmed))
        case .tick: try checkLemons(in: visible, id: "cm_lost")
        case .recipe: try recipePlan("lost", to: visible)
        }
        server.plans.append(first)
        #expect(try await coordinator.submit(first) == (lost.isSavedAtOnce ? .queuedForSync : .recovering))
        #expect(saved.map(\.clientMutationID) == (lost.isSavedAtOnce ? ["cm_lost"] : []))

        // The screen knows what is in the queue by now, as the app shows it there.
        let screen = viewModel(visible, queued: saved)
        let later = switch lost {
        case .clearAll: try screen.plan(.addItem(name: "mint", quantity: nil, unit: nil, categoryKey: nil, iconKey: nil, clientMutationID: "cm_later"))
        case .clearCompleted: try screen.plan(.setItemChecked(itemID: "item_spaghetti", checked: true, clientMutationID: "cm_later"))
        case .tick: try screen.plan(.setItemChecked(itemID: "item_lemons", checked: false, clientMutationID: "cm_later"))
        case .recipe: try screen.plan(.clearAll(clientMutationID: "cm_later", confirmation: .confirmed))
        }
        server.plans.append(later)
        _ = try await coordinator.submit(later)
        _ = try await coordinator.retryCurrentRecovery()
        for change in saved {
            try make(server.plans.first { $0.savedForLater?.clientMutationID == change.clientMutationID })
        }

        #expect(saved.map(\.clientMutationID) == ["cm_lost", "cm_later"])
        #expect(sends == 1)
        #expect(shown(server.list) == lost.bothMade)
        #expect(shown(visible) == lost.bothMade)
        #expect(feedback == nil)
    }

    @MainActor
    @Test("an add that failed answers at its deadline while the list is still being read, and is saved unless it was refused", arguments: [true, false])
    func failedAddAnswersWhileListIsRead(refused: Bool) async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        var visible = baseline
        var savedIDs: [String] = []
        var syncRequests = 0
        let sends = ShoppingMutationTestGate(firstResult: .failure(refused
            ? ShoppingMutationCoordinatorTestError.rejected
            : Self.cancelled))
        let reads = ShoppingMutationTestGate()
        let deadline = ShoppingAddTestDeadline()
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyApplied: { savedIDs.append($0.clientMutationID) },
            executeRemote: { _ in try await sends.wait() },
            fetchShoppingList: {
                try await reads.wait()
                return baseline
            },
            recordShoppingList: { visible = $0 },
            requestSync: { syncRequests += 1 },
            sleep: deadline.sleep
        )
        let add = Task { [plan = try addMint(to: visible, id: "cm_failed_add")] in try await coordinator.submit(plan) }
        await sends.waitUntilEntered(count: 1)
        let check = Task { [plan = try checkLemons(in: visible, id: "cm_later_check")] in try await coordinator.submit(plan) }
        await Task.yield()
        await sends.resumeNext()
        await reads.waitUntilEntered(count: 1)

        await deadline.pass()

        if refused {
            await #expect(throws: ShoppingMutationCoordinatorTestError.rejected) { try await add.value }
            coordinator.resetScope()
            await #expect(throws: CancellationError.self) { try await check.value }
            #expect(savedIDs.isEmpty)
        } else {
            #expect(try await add.value == .queuedForSync)
            #expect(try await check.value == .queuedForSync)
            #expect(savedIDs == ["cm_failed_add", "cm_later_check"])
            #expect(syncRequests == 1)
            #expect(visible.item(id: "item_local_cm_failed_add")?.name == "mint")
        }
        await reads.resumeNext()
    }

    @MainActor
    @Test("an add whose time runs out just as its send ends doesn't wait for the list", arguments: ["taken", "refused", "lost"])
    func addOutOfTimeAsItsSendEnds(ending: String) async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        var visible = baseline
        var savedIDs: [String] = []
        let reads = ShoppingMutationTestGate()
        let deadline = ShoppingAddTestDeadline()
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyApplied: { savedIDs.append($0.clientMutationID) },
            executeRemote: { _ in
                await deadline.pass()
                switch ending {
                case "refused": throw ShoppingMutationCoordinatorTestError.rejected
                case "lost": throw Self.cancelled
                default: break
                }
            },
            fetchShoppingList: {
                try await reads.wait()
                return baseline
            },
            recordShoppingList: { visible = $0 },
            sleep: deadline.sleep
        )
        let add = Task { [plan = try addMint(to: visible, id: "cm_edge_add")] in try await coordinator.submit(plan) }
        let check = Task { [plan = try checkLemons(in: visible, id: "cm_edge_check")] in try await coordinator.submit(plan) }

        // Which comes first is up to the scheduler: the add is saved, or it gets its send's own answer. It never waits.
        switch await add.result {
        case .success(.queuedForSync): #expect(savedIDs.contains("cm_edge_add"))
        case .success(let outcome): #expect(ending == "taken" && outcome == .synced)
        case .failure(let error): #expect(ending == "refused" && error is ShoppingMutationCoordinatorTestError)
        }
        coordinator.resetScope()
        _ = await check.result
        await reads.resumeNext()
    }

    @MainActor
    @Test("signing out while the list is read after a change shows nothing of it in the next account", arguments: ["taken", "refused", "lost"])
    func scopeResetWhileReading(ending: String) async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        var visible = baseline
        var messages: [ShoppingMutationFeedback?] = []
        let sendResult: Result<Void, Error> = switch ending {
        case "refused": .failure(ShoppingMutationCoordinatorTestError.rejected)
        case "lost": .failure(Self.cancelled)
        default: .success(())
        }
        let sends = ShoppingMutationTestGate(firstResult: sendResult)
        let reads = ShoppingMutationTestGate()
        let deadline = ShoppingAddTestDeadline()
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyApplied: { _ in },
            executeRemote: { _ in try await sends.wait() },
            fetchShoppingList: {
                try await reads.wait()
                return baseline
            },
            recordShoppingList: { visible = $0 },
            recordFeedback: { messages.append($0) },
            sleep: deadline.sleep
        )
        let add = Task { [plan = try addMint(to: visible, id: "cm_signed_out_add")] in try await coordinator.submit(plan) }
        await sends.waitUntilEntered(count: 1)
        let check = Task { [plan = try checkLemons(in: visible, id: "cm_signed_out_check")] in try await coordinator.submit(plan) }
        await Task.yield()
        await sends.resumeNext()
        await reads.waitUntilEntered(count: 1)

        coordinator.resetScope()
        visible = baseline
        messages = []
        _ = await add.result
        await #expect(throws: CancellationError.self) { try await check.value }
        await reads.resumeNext()
        for _ in 0..<20 { await Task.yield() }

        #expect(visible == baseline)
        #expect(messages.isEmpty)
    }

    @MainActor
    @Test("signing out while a late add is being saved shows nothing of it in the next account")
    func scopeResetWhileSaving() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        var visible = baseline
        let sends = ShoppingMutationTestGate()
        let saves = ShoppingMutationTestGate()
        let deadline = ShoppingAddTestDeadline()
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyApplied: { _ in try await saves.wait() },
            executeRemote: { _ in try await sends.wait() },
            fetchShoppingList: { baseline },
            recordShoppingList: { visible = $0 },
            sleep: deadline.sleep
        )
        let add = Task { [plan = try addMint(to: visible, id: "cm_signed_out_add")] in try await coordinator.submit(plan) }
        await sends.waitUntilEntered(count: 1)
        await deadline.pass()
        await saves.waitUntilEntered(count: 1)

        coordinator.resetScope()
        visible = baseline
        await saves.resumeNext()

        await #expect(throws: CancellationError.self) { try await add.value }
        for _ in 0..<20 { await Task.yield() }
        #expect(visible == baseline)
        await sends.resumeNext()
    }

    @MainActor
    @Test("a change sent now and its queued copy have the same body, so the server takes a repeat as the same change")
    func liveAndQueuedBodiesMatch() throws {
        let list = try ShoppingListState.decodeFromBundle()
        let actions: [ShoppingSurfaceAction] = [
            .addItem(name: "mint", quantity: nil, unit: nil, categoryKey: nil, iconKey: nil, clientMutationID: "cm_body"),
            .addItem(name: "mint", quantity: 2, unit: "bunch", categoryKey: "produce", iconKey: "leaf", clientMutationID: "cm_body"),
            .setItemChecked(itemID: "item_lemons", checked: true, clientMutationID: "cm_body"),
            .deleteItem(itemID: "item_lemons", clientMutationID: "cm_body", confirmation: .confirmed),
            .addRecipeIngredients(
                recipeID: "recipe_tea",
                scaleFactor: 2,
                recipeIngredients: [RecipeIngredient(id: "ingredient_mint", name: "mint", quantity: 1, unit: "bunch")],
                clientMutationID: "cm_body"
            ),
            .clearCompleted(clientMutationID: "cm_body", confirmation: .confirmed),
            .clearAll(clientMutationID: "cm_body", confirmation: .confirmed)
        ]
        let configuration = APIClientConfiguration(baseURL: APIClientConfiguration.spoonjoyProduction.baseURL, bearerToken: "sj_token")
        for action in actions {
            let plan = try viewModel(list).plan(action)
            let live = try #require(plan.remoteRequestBuilder).urlRequest(configuration: configuration)
            let queued = try #require(plan.offlineFallbackMutation).requestBuilder().urlRequest(configuration: configuration)
            #expect(live.method == queued.method)
            #expect(live.url == queued.url)
            #expect(live.headers["X-Client-Mutation-Id"] == queued.headers["X-Client-Mutation-Id"])
            let bodies = try [live, queued].map { request in try request.body.map { try JSONDecoder().decode(JSONValue.self, from: $0) } }
            #expect(bodies[0] == bodies[1])
        }
    }

    @MainActor
    @Test("a change made while Retry runs is saved after the ones Retry holds", arguments: [false, true])
    func savesKeepTheirOrder(signsOut: Bool) async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        let signedIn = SignedInCoordinator()
        var visible = baseline
        var saves = 0
        var saved: [String] = []
        var later: Task<ShoppingSurfaceMutationOutcome, Error>?
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyAppliedBatch: { batch in
                saves += 1
                if saves == 2 {
                    let uncheck = try self.viewModel(visible).plan(.setItemChecked(itemID: "item_lemons", checked: false, clientMutationID: "cm_uncheck"))
                    later = Task { try await signedIn.coordinator!.submit(uncheck) }
                    for _ in 0..<20 { await Task.yield() }
                    if signsOut { signedIn.coordinator?.resetScope() }
                }
                if saves <= 2 { throw ShoppingMutationCoordinatorTestError.persistenceFailed }
                saved += batch.map(\.clientMutationID)
            },
            executeRemote: { _ in throw Self.offline },
            fetchShoppingList: { baseline },
            recordShoppingList: { visible = $0 },
            sleep: neverRunsOut
        )
        let limit = endLongWaits(in: coordinator)
        defer { limit.cancel() }
        signedIn.coordinator = coordinator
        let check = try viewModel(baseline).plan(.setItemChecked(itemID: "item_lemons", checked: true, clientMutationID: "cm_check"))
        await #expect(throws: ShoppingMutationCoordinatorError.unsaved) { try await coordinator.submit(check) }
        await #expect(throws: ShoppingMutationCoordinatorTestError.persistenceFailed) { try await coordinator.retryCurrentRecovery() }
        if signsOut {
            // Nothing the last account left waiting reaches the next one's queue.
            await #expect(throws: CancellationError.self) { try await later?.value }
            for _ in 0..<20 { await Task.yield() }
            #expect(saves == 2)
        } else {
            #expect(try await later?.value == .queuedForSync)
            #expect(try await coordinator.retryCurrentRecovery() == .synced)
            #expect(saved == ["cm_check", "cm_uncheck"])
            #expect(visible.item(id: "item_lemons")?.isEffectivelyChecked == false)
        }
    }

    @MainActor
    @Test("a change made while an earlier one is being saved is saved behind it", arguments: [true, false])
    func changeMadeDuringASaveFollowsIt(clearsAll: Bool) async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        let gate = ShoppingMutationTestGate()
        var visible = baseline
        var writes = 0
        var saves: [[String]] = []
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyAppliedBatch: { batch in
                saves.append(batch.map(\.clientMutationID))
                if saves.count == 1 { try await gate.wait() }
            },
            executeRemote: { _ in
                writes += 1
                if writes == 1 { throw Self.offline }
            },
            fetchShoppingList: { baseline },
            recordShoppingList: { visible = $0 },
            sleep: ShoppingAddTestDeadline().sleep
        )
        let limit = endLongWaits(in: coordinator)
        defer { limit.cancel() }
        let add = Task { [plan = try addPlan("mint", to: baseline)] in try await coordinator.submit(plan) }
        await gate.waitUntilEntered(count: 1)
        let action: ShoppingSurfaceAction = clearsAll
            ? .clearAll(clientMutationID: "cm_later", confirmation: .confirmed)
            : .setItemChecked(itemID: "item_local_cm_mint", checked: true, clientMutationID: "cm_later")
        let later = Task { [plan = try viewModel(visible).plan(action)] in try await coordinator.submit(plan) }
        while !clearsAll && visible.item(id: "item_local_cm_mint")?.isEffectivelyChecked != true || clearsAll && !visible.receiptItems.isEmpty {
            await Task.yield()
        }
        await gate.resumeNext()

        #expect(try await add.value == .queuedForSync)
        #expect(try await later.value == .queuedForSync)
        // The queue was never overtaken: only the add was tried directly.
        #expect(writes == 1)
        #expect(saves == [["cm_mint"], ["cm_later"]])

        // Nothing is being saved any more, so the next change goes straight out.
        #expect(try await coordinator.submit(checkLemons(in: baseline, id: "cm_lemons")) == .synced)
        #expect(writes == 2)
    }

    @MainActor
    @Test("a change made after one that couldn't be saved is saved behind it", arguments: [true, false])
    func changeAfterAFailedSaveFollowsIt(clearsAll: Bool) async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        var visible = baseline
        var writes = 0
        var saves: [[String]] = []
        var feedback: ShoppingMutationFeedback?
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyAppliedBatch: { batch in
                saves.append(batch.map(\.clientMutationID))
                if saves.count == 1 { throw ShoppingMutationCoordinatorTestError.persistenceFailed }
            },
            executeRemote: { _ in
                writes += 1
                if writes == 1 { throw Self.offline }
            },
            fetchShoppingList: { baseline },
            recordShoppingList: { visible = $0 },
            recordFeedback: { feedback = $0 },
            sleep: ShoppingAddTestDeadline().sleep
        )
        let limit = endLongWaits(in: coordinator)
        defer { limit.cancel() }
        let first = try clearsAll ? addPlan("mint", to: baseline) : checkLemons(in: baseline, id: "cm_lemons")
        await #expect(throws: ShoppingMutationCoordinatorError.unsaved) { try await coordinator.submit(first) }
        #expect(feedback?.isUnsaved == true)

        let action: ShoppingSurfaceAction = clearsAll
            ? .clearAll(clientMutationID: "cm_later", confirmation: .confirmed)
            : .setItemChecked(itemID: "item_lemons", checked: false, clientMutationID: "cm_later")
        #expect(try await coordinator.submit(viewModel(visible).plan(action)) == .queuedForSync)

        #expect(writes == 1)
        let firstID = clearsAll ? "cm_mint" : "cm_lemons"
        #expect(saves == [[firstID], [firstID, "cm_later"]])
        #expect(feedback == nil)
        #expect(visible.receiptItems.isEmpty == clearsAll)
        #expect(clearsAll || visible.item(id: "item_lemons")?.isEffectivelyChecked == false)
    }

    @MainActor
    @Test("the next person's changes don't wait for a save of the last person's")
    func nextPersonDoesNotWait() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        let gate = ShoppingMutationTestGate()
        var saved: [String] = []
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyAppliedBatch: { batch in
                if saved.isEmpty {
                    saved = ["last"]
                    try await gate.wait()
                } else {
                    saved += batch.map(\.clientMutationID)
                }
            },
            executeRemote: { _ in throw Self.offline },
            fetchShoppingList: { baseline },
            recordShoppingList: { _ in },
            sleep: ShoppingAddTestDeadline().sleep
        )
        let limit = endLongWaits(in: coordinator)
        defer { limit.cancel() }
        let mint = try addPlan("mint", to: baseline)
        let last = Task { try await coordinator.submit(mint) }
        await gate.waitUntilEntered(count: 1)
        coordinator.resetScope()
        #expect(try await coordinator.submit(addPlan("sage", to: baseline)) == .queuedForSync)
        #expect(saved == ["last", "cm_sage"])
        await gate.resumeNext()
        await #expect(throws: CancellationError.self) { try await last.value }
    }

    /// Ends every change still waiting after 5 minutes. One that is never finished would otherwise hang the test run: its
    /// wait ignores cancellation, so a time limit on the test couldn't end it. The whole run shares the main actor, so a
    /// test that takes no time by itself can take a minute there.
    @MainActor
    private func endLongWaits(in coordinator: ShoppingMutationCoordinator, sourceLocation: SourceLocation = #_sourceLocation) -> Task<Void, Never> {
        Task {
            guard (try? await Task.sleep(for: .seconds(300))) != nil, !Task.isCancelled else { return }
            Issue.record("A change was still waiting after 5 minutes", sourceLocation: sourceLocation)
            coordinator.resetScope()
        }
    }

    private static let offline = APITransportError(kind: .offline, requestID: nil, statusCode: nil, apiError: nil, retryDecision: .retrySameRequest(afterSeconds: nil))
    private static let cancelled = APITransportError(kind: .cancelled, requestID: nil, statusCode: nil, apiError: nil, retryDecision: .doNotRetry)

    @MainActor
    private func addPlan(_ name: String, to list: ShoppingListState) throws -> ShoppingSurfaceMutationPlan {
        try viewModel(list).plan(.addItem(name: name, quantity: 1, unit: "bunch", categoryKey: "produce", iconKey: nil, clientMutationID: "cm_\(name)"))
    }

    @MainActor
    private func addItem(_ name: String, to list: ShoppingListState, id: String) throws -> ShoppingSurfaceMutationPlan {
        try viewModel(list).plan(.addItem(name: name, quantity: nil, unit: nil, categoryKey: nil, iconKey: nil, clientMutationID: id))
    }

    @MainActor
    private func checkLemons(in list: ShoppingListState, id: String) throws -> ShoppingSurfaceMutationPlan {
        try viewModel(list).plan(.setItemChecked(itemID: "item_lemons", checked: true, clientMutationID: id))
    }

    @MainActor
    private func addMint(to list: ShoppingListState, id: String) throws -> ShoppingSurfaceMutationPlan {
        try addItem("mint", to: list, id: id)
    }

    /// Plans that can't be saved to the queue. An add that can be saved is, so these keep an add in recovery while its
    /// bookkeeping is tested.
    private struct PlansWithoutSavedCopies {
        let viewModel: ShoppingSurfaceViewModel

        func plan(_ action: ShoppingSurfaceAction) throws -> ShoppingSurfaceMutationPlan {
            let plan = try viewModel.plan(action)
            return ShoppingSurfaceMutationPlan(
                identity: plan.identity,
                action: plan.action,
                remoteRequestBuilder: plan.remoteRequestBuilder,
                originalShoppingList: plan.originalShoppingList,
                updatedShoppingList: plan.updatedShoppingList
            )
        }
    }

    @MainActor
    private func withoutSavedCopies(_ shoppingList: ShoppingListState) -> PlansWithoutSavedCopies {
        PlansWithoutSavedCopies(viewModel: viewModel(shoppingList))
    }

    @MainActor
    @Test("a retry whose account signs out meanwhile says nothing to the next one")
    func retryOutlivedByItsChange() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        let cancelled = APITransportError(kind: .cancelled, requestID: nil, statusCode: nil, apiError: nil, retryDecision: .doNotRetry)
        for replayIsRefused in [false, true] {
            var writes = 0
            var feedback: ShoppingMutationFeedback?
            let signedIn = SignedInCoordinator()
            let coordinator = ShoppingMutationCoordinator(
                persistAlreadyApplied: { _ in },
                executeRemote: { _ in
                    writes += 1
                    if writes == 1 { throw cancelled }
                    signedIn.coordinator?.resetScope()
                    if replayIsRefused { throw Self.refusal(status: 400) }
                },
                fetchShoppingList: { baseline },
                recordShoppingList: { _ in },
                recordFeedback: { feedback = $0 },
                sleep: neverRunsOut
            )
            signedIn.coordinator = coordinator
            #expect(try await coordinator.submit(viewModel(baseline).plan(.setItemChecked(itemID: "item_lemons", checked: true, clientMutationID: "cm_outlived"))) == .recovering)
            if replayIsRefused {
                await #expect(throws: APITransportError.self) { try await coordinator.retryCurrentRecovery() }
            } else {
                await #expect(throws: CancellationError.self) { try await coordinator.retryCurrentRecovery() }
            }
            #expect(feedback == nil)
        }
    }

    /// Adds one ingredient from a recipe. Unlike an add Siri can make, it waits for Retry when its answer is lost.
    @MainActor
    private func recipePlan(_ name: String, to list: ShoppingListState) throws -> ShoppingSurfaceMutationPlan {
        let ingredient = RecipeIngredient(id: "ingredient_\(name)", name: name, quantity: 1, unit: "bunch")
        return try viewModel(list).plan(.addRecipeIngredients(recipeID: "recipe_\(name)", scaleFactor: 1, recipeIngredients: [ingredient], clientMutationID: "cm_\(name)"))
    }

    /// An add that can't be saved for later, so it waits for Retry when its answer is lost.
    @MainActor
    private func unsavedAddPlan(_ name: String, to list: ShoppingListState) throws -> ShoppingSurfaceMutationPlan {
        try withoutSavedCopies(list).plan(.addItem(name: name, quantity: 1, unit: "bunch", categoryKey: "produce", iconKey: nil, clientMutationID: "cm_\(name)"))
    }

    @MainActor
    @Test("a retry refused while it is saved with other changes ends only the change that waited on it", arguments: [ShoppingSurfaceConnectivity.online, .offline])
    func refusedRetryDuringSave(connectivity: ShoppingSurfaceConnectivity) async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        let signedIn = SignedInCoordinator()
        var visible = baseline
        var writes = 0
        var saved: [String] = []
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyAppliedBatch: { batch in
                saved += batch.map(\.clientMutationID)
                _ = try? await signedIn.coordinator?.retryCurrentRecovery()
            },
            executeRemote: { _ in
                writes += 1
                throw writes == 1 ? Self.cancelled : Self.refusal(status: 400)
            },
            fetchShoppingList: { baseline },
            recordShoppingList: { visible = $0 },
            sleep: neverRunsOut
        )
        let limit = endLongWaits(in: coordinator)
        defer { limit.cancel() }
        signedIn.coordinator = coordinator
        #expect(try await coordinator.submit(recipePlan("mint", to: baseline)) == .recovering)
        let now = viewModel(visible, connectivity: connectivity)
        let checkLemons = try now.plan(.setItemChecked(itemID: "item_lemons", checked: true, clientMutationID: "cm_lemons"))
        let checkMint = try now.plan(.setItemChecked(itemID: "item_local_cm_mint-ingredient-1", checked: true, clientMutationID: "cm_check_mint"))
        let lemons = Task { try await coordinator.submit(checkLemons) }
        let mint = Task { try await coordinator.submit(checkMint) }
        #expect(try await lemons.value == .queuedForSync)
        await #expect(throws: ShoppingMutationCoordinatorError.dependencyRejected(checkMint.identity)) { try await mint.value }
        #expect(saved == ["cm_mint", "cm_lemons", "cm_check_mint"])
        #expect(visible.item(id: "item_lemons")?.isEffectivelyChecked == true)
        #expect(visible.item(id: "item_local_cm_mint-ingredient-1") == nil)
    }

    @MainActor
    @Test("changes still unsaved are said after a failed retry, whatever was refused before")
    func failedRetryStaysSaid() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        var saves = 0
        var writes = 0
        var feedback: ShoppingMutationFeedback?
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyAppliedBatch: { _ in
                saves += 1
                if saves <= 2 { throw ShoppingMutationCoordinatorTestError.persistenceFailed }
            },
            executeRemote: { _ in
                writes += 1
                throw writes == 1 ? Self.refusal(status: 400) : Self.offline
            },
            fetchShoppingList: { baseline },
            recordShoppingList: { _ in },
            recordFeedback: { feedback = $0 },
            sleep: neverRunsOut
        )
        let limit = endLongWaits(in: coordinator)
        defer { limit.cancel() }
        await #expect(throws: APITransportError.self) { try await coordinator.submit(addPlan("sage", to: baseline)) }
        #expect(feedback?.title == "Couldn't add sage")
        await #expect(throws: ShoppingMutationCoordinatorError.unsaved) { try await coordinator.submit(addPlan("mint", to: baseline)) }
        await #expect(throws: ShoppingMutationCoordinatorTestError.persistenceFailed) { try await coordinator.retryCurrentRecovery() }
        #expect(writes == 2)
        #expect(feedback?.retryIntent == .persistAlreadyAppliedBatch(["cm_mint"]))
        #expect(feedback?.isUnsaved == true)
        #expect(try await coordinator.retryCurrentRecovery() == .queuedForSync)
        #expect(feedback?.title == "Couldn't add sage")
        #expect(feedback?.isUnsaved == false)
    }

    @MainActor
    @Test("going offline saves every change except those that must follow one waiting on Retry", arguments: ["add", "recipe", "clear"])
    func offlineSavesWhatItCan(held: String) async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        var visible = baseline
        var writes = 0
        var saved: [String] = []
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyAppliedBatch: { saved += $0.map(\.clientMutationID) },
            executeRemote: { _ in
                writes += 1
                if writes == 1 { throw Self.cancelled }
                for _ in 0..<20 { await Task.yield() }
                throw Self.offline
            },
            fetchShoppingList: { baseline },
            recordShoppingList: { visible = $0 },
            sleep: ShoppingAddTestDeadline().sleep
        )
        let limit = endLongWaits(in: coordinator)
        defer { limit.cancel() }
        #expect(try await coordinator.submit(unsavedAddPlan("mint", to: baseline)) == .recovering)
        let now = viewModel(visible)
        let holding: ShoppingSurfaceAction = switch held {
        case "add": .addItem(name: "mint", quantity: 1, unit: "bunch", categoryKey: "produce", iconKey: nil, clientMutationID: "cm_held")
        case "recipe": .addRecipeIngredients(
            recipeID: "recipe_tea",
            scaleFactor: 1,
            recipeIngredients: [
                RecipeIngredient(id: "ingredient_mint", name: "mint", quantity: 1, unit: "bunch"),
                RecipeIngredient(id: "ingredient_flour", name: "flour", quantity: 1, unit: "cup"),
            ],
            clientMutationID: "cm_held"
        )
        default: .clearCompleted(clientMutationID: "cm_held", confirmation: .confirmed)
        }
        let holdingPlan = try now.plan(holding)
        // The flour is only on the list once the recipe that adds it is; the other changes hold back any later one.
        let after = viewModel(try #require(holdingPlan.updatedShoppingList))
        let laterItemID = after.shoppingList?.activeItems.first { $0.name == "flour" }?.id ?? "item_lemons"
        let plans = try [
            now.plan(.setItemChecked(itemID: "item_lemons", checked: true, clientMutationID: "cm_lemons")),
            now.plan(.setItemChecked(itemID: "item_local_cm_mint", checked: true, clientMutationID: "cm_check_mint")),
            addPlan("sage", to: visible),
            holdingPlan,
            after.plan(.setItemChecked(itemID: laterItemID, checked: true, clientMutationID: "cm_later")),
        ]
        let changes = plans.map { plan in Task { try await coordinator.submit(plan) } }
        #expect(try await changes[0].value == .queuedForSync)
        #expect(try await changes[2].value == .queuedForSync)
        #expect(saved == ["cm_lemons", "cm_sage"])
        coordinator.resetScope()
        for index in [1, 3, 4] {
            await #expect(throws: CancellationError.self) { try await changes[index].value }
        }
    }

    @MainActor
    @Test("a retry that never reached the server leaves the change to be tried later")
    func inconclusiveRetryKeepsTheRecovery() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        var writes = 0
        var feedback: ShoppingMutationFeedback?
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyApplied: { _ in },
            executeRemote: { _ in
                writes += 1
                if writes == 1 { throw Self.cancelled }
                throw ShoppingMutationCoordinatorTestError.rejected
            },
            fetchShoppingList: { baseline },
            recordShoppingList: { _ in },
            recordFeedback: { feedback = $0 },
            sleep: neverRunsOut
        )
        #expect(try await coordinator.submit(unsavedAddPlan("mint", to: baseline)) == .recovering)
        await #expect(throws: ShoppingMutationCoordinatorTestError.rejected) { try await coordinator.retryCurrentRecovery() }
        #expect(feedback?.isFinishedByRecovery == true)
    }

    @MainActor
    @Test("signing out while a change is saved or its list is reread leaves the next account's list alone")
    func signOutWhileFinishing() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        // What the write throws, and which step signs out: the save, or the first, second or third reading of the list.
        let cases: [(write: APITransportError?, signOutAt: Int)] = [
            (Self.offline, 0), (nil, 1), (Self.refusal(status: 404), 1), (Self.cancelled, 1), (Self.cancelled, 2), (Self.cancelled, 3),
        ]
        for (index, step) in cases.enumerated() {
            let signedIn = SignedInCoordinator()
            var writes = 0
            var reads = 0
            var isSignedOut = false
            var reachedNextAccount = false
            func signOut() {
                signedIn.coordinator?.resetScope()
                isSignedOut = true
            }
            let coordinator = ShoppingMutationCoordinator(
                persistAlreadyAppliedBatch: { _ in signOut() },
                executeRemote: { _ in
                    writes += 1
                    if writes == 1, let error = step.write { throw error }
                },
                fetchShoppingList: {
                    reads += 1
                    if reads == step.signOutAt { signOut() }
                    return baseline
                },
                recordShoppingList: { _ in if isSignedOut { reachedNextAccount = true } },
                recordFeedback: { if isSignedOut, $0 != nil { reachedNextAccount = true } },
                sleep: ShoppingAddTestDeadline().sleep
            )
            let limit = endLongWaits(in: coordinator)
            defer { limit.cancel() }
            signedIn.coordinator = coordinator
            let plan = try step.signOutAt <= 1 ? addPlan("mint", to: baseline) : unsavedAddPlan("mint", to: baseline)
            if step.signOutAt <= 1 {
                await #expect(throws: CancellationError.self, "case \(index)") { try await coordinator.submit(plan) }
            } else {
                #expect(try await coordinator.submit(plan) == .recovering)
                await #expect(throws: CancellationError.self, "case \(index)") { try await coordinator.retryCurrentRecovery() }
            }
            await Task.yield()
            #expect(isSignedOut)
            #expect(!reachedNextAccount, "case \(index)")
        }
    }

    private static func refusal(status: Int) -> APITransportError {
        APITransportError(kind: .apiError, requestID: "req", statusCode: status, apiError: nil, retryDecision: .doNotRetry)
    }

    @MainActor
    @Test("a change to an item that is gone takes the item off the list")
    func goneItemLeavesTheList() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        let withoutLemons = try baseline.removingItem(id: "item_lemons", deletedAt: baseline.updatedAt)
        var visible = baseline
        var feedback: ShoppingMutationFeedback?
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyApplied: { _ in },
            executeRemote: { _ in throw Self.refusal(status: 404) },
            fetchShoppingList: { withoutLemons },
            recordShoppingList: { visible = $0 },
            recordFeedback: { feedback = $0 },
            sleep: neverRunsOut
        )
        await #expect(throws: APITransportError.self) {
            try await coordinator.submit(viewModel(baseline).plan(.setItemChecked(itemID: "item_lemons", checked: true, clientMutationID: "cm_gone")))
        }
        #expect(visible == withoutLemons)
        #expect(feedback?.title == "Couldn't move lemons to Basket")
        #expect(feedback?.message == "It's no longer on your list. Add it again if you still need it.")
    }

    @MainActor
    @Test("the newest refusal is the one said, and the next change that is made ends it")
    func newestRefusalIsSaidUntilAChangeIsMade() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        var writes = 0
        var feedback: ShoppingMutationFeedback?
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyApplied: { _ in },
            executeRemote: { _ in
                writes += 1
                if writes <= 2 { throw ShoppingMutationCoordinatorTestError.rejected }
            },
            fetchShoppingList: { baseline },
            recordShoppingList: { _ in },
            recordFeedback: { feedback = $0 },
            sleep: neverRunsOut
        )
        func add(_ name: String) throws -> ShoppingSurfaceMutationPlan {
            try viewModel(baseline).plan(.addItem(name: name, quantity: nil, unit: nil, categoryKey: nil, iconKey: nil, clientMutationID: "cm_newest_\(name)"))
        }
        for name in ["mint", "sage"] {
            await #expect(throws: ShoppingMutationCoordinatorTestError.rejected) { try await coordinator.submit(add(name)) }
            #expect(feedback?.title == "Couldn't add \(name)")
        }
        #expect(try await coordinator.submit(viewModel(baseline).plan(.setItemChecked(itemID: "item_lemons", checked: true, clientMutationID: "cm_newest_check"))) == .synced)
        #expect(feedback == nil)
    }

    @MainActor
    @Test("changes that couldn't be saved are kept, in order, until a save holds all of them")
    func unsavedChangesAreSavedTogether() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        var attempts: [[String]] = []
        var failures = 2
        var feedback: ShoppingMutationFeedback?
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyAppliedBatch: { batch in
                attempts.append(batch.map(\.clientMutationID))
                failures -= 1
                if failures >= 0 { throw ShoppingMutationCoordinatorTestError.persistenceFailed }
            },
            executeRemote: { _ in },
            fetchShoppingList: { baseline },
            recordShoppingList: { _ in },
            recordFeedback: { feedback = $0 },
            sleep: neverRunsOut
        )
        let offline = ShoppingSurfaceViewModel(shoppingList: baseline, queuedMutations: [], conflicts: [], connectivity: .offline, now: { "2026-08-21T20:00:00.000Z" })
        func submit(_ name: String) async throws -> ShoppingSurfaceMutationOutcome {
            try await coordinator.submit(offline.plan(.addItem(name: name, quantity: nil, unit: nil, categoryKey: nil, iconKey: nil, clientMutationID: name)))
        }
        for name in ["mint", "sage"] {
            await #expect(throws: ShoppingMutationCoordinatorError.unsaved) { try await submit(name) }
        }
        #expect(feedback?.retryIntent == .persistAlreadyAppliedBatch(["mint", "sage"]))
        #expect(try await submit("dill") == .queuedForSync)
        #expect(attempts == [["mint"], ["mint", "sage"], ["mint", "sage", "dill"]])
        #expect(feedback == nil)
    }

    @MainActor
    @Test("a retry the server turns down ends there, along with the changes that waited on it")
    func refusedReplayEndsTheRecovery() async throws {
        let baseline = try ShoppingListState.decodeFromBundle()
        let cancelled = APITransportError(kind: .cancelled, requestID: nil, statusCode: nil, apiError: nil, retryDecision: .doNotRetry)
        var visible = baseline
        var writes = 0
        var feedback: ShoppingMutationFeedback?
        let coordinator = ShoppingMutationCoordinator(
            persistAlreadyApplied: { _ in },
            executeRemote: { _ in
                writes += 1
                throw writes <= 2 ? cancelled : Self.refusal(status: 400)
            },
            fetchShoppingList: { baseline },
            recordShoppingList: { visible = $0 },
            recordFeedback: { feedback = $0 },
            sleep: neverRunsOut
        )
        let limit = endLongWaits(in: coordinator)
        defer { limit.cancel() }
        let add = try withoutSavedCopies(baseline).plan(.addItem(name: "mint", quantity: 1, unit: "bunch", categoryKey: "produce", iconKey: nil, clientMutationID: "cm_refused_replay"))
        #expect(try await coordinator.submit(add) == .recovering)
        #expect(feedback?.title == "Spoonjoy tried to add mint")
        let check = try viewModel(visible).plan(.setItemChecked(itemID: "item_local_cm_refused_replay", checked: true, clientMutationID: "cm_refused_replay_check"))
        let waiting = Task { try await coordinator.submit(check) }
        await Task.yield()

        // Still no answer: it stays, to be retried.
        await #expect(throws: APITransportError.self) { try await coordinator.retryCurrentRecovery() }
        #expect(feedback?.isFinishedByRecovery == true)

        await #expect(throws: APITransportError.self) { try await coordinator.retryCurrentRecovery() }
        await #expect(throws: ShoppingMutationCoordinatorError.dependencyRejected(check.identity)) { try await waiting.value }
        #expect(feedback?.title == "Couldn't add mint")
        #expect(feedback?.isFinishedByRecovery == false)
        #expect(visible == baseline)
        #expect(try await coordinator.retryCurrentRecovery() == .synced)
        #expect(writes == 3)
    }

    @MainActor
    private func viewModel(_ shoppingList: ShoppingListState, queued: [NativeQueuedMutation] = [], connectivity: ShoppingSurfaceConnectivity = .online) -> ShoppingSurfaceViewModel {
        ShoppingSurfaceViewModel(
            shoppingList: shoppingList,
            queuedMutations: queued,
            conflicts: [],
            connectivity: connectivity,
            now: { "2026-08-21T20:00:00.000Z" }
        )
    }
}

/// The list on the server, and the changes it can be sent.
@MainActor
private final class ShoppingTestServer {
    var list: ShoppingListState
    var plans: [ShoppingSurfaceMutationPlan] = []

    init(list: ShoppingListState) {
        self.list = list
    }
}

/// Lets a request in flight sign its own account out.
@MainActor
private final class SignedInCoordinator {
    weak var coordinator: ShoppingMutationCoordinator?
    /// What it hands over for its maker.
    var kept: [String] = []
}

private enum ShoppingMutationCoordinatorTestError: Error {
    case rejected
    case readFailed
    case persistenceFailed
}

/// An add's time limit for the tests that aren't about it. With the app's own five seconds, a busy machine saves the add
/// to the queue, and a test then waits forever for a request that never comes.
@MainActor
private func neverRunsOut(_: Duration) async {
    try? await Task.sleep(for: .seconds(86_400))
}

/// An add's time limit that passes when a test says so.
@MainActor
final class ShoppingAddTestDeadline {
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func sleep(_: Duration) async {
        await withCheckedContinuation { waiting.append($0) }
    }

    func pass() async {
        while waiting.isEmpty { await Task.yield() }
        waiting.removeFirst().resume()
    }
}

private actor ShoppingMutationTestGate {
    private var entered = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var operationContinuations: [CheckedContinuation<Void, Error>] = []
    private var results: [Result<Void, Error>]

    init(firstResult: Result<Void, Error> = .success(())) {
        results = [firstResult]
    }

    func wait() async throws {
        entered += 1
        let currentWaiters = waiters
        waiters.removeAll()
        currentWaiters.forEach { $0.resume() }
        try await withCheckedThrowingContinuation { continuation in
            operationContinuations.append(continuation)
        }
    }

    func waitUntilEntered(count: Int) async {
        while entered < count {
            await withCheckedContinuation { continuation in
                waiters.append(continuation)
            }
        }
    }

    func resumeNext() {
        guard !operationContinuations.isEmpty else { return }
        let continuation = operationContinuations.removeFirst()
        let result = results.isEmpty ? .success(()) : results.removeFirst()
        continuation.resume(with: result)
    }
}
