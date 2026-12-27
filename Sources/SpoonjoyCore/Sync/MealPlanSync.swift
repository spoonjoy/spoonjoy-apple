import Foundation

/// Keeps this device's copy of the meal plan (`MealPlan`), one record in the sync store. The changes the cook makes go
/// through the queue like every other edit; this reads the plan back.
///
/// The copy is saved under the signed-in account, so another account never sees it.
struct MealPlanSync {
    static let recordID = "mine"
    private static let weeksBehind = 4
    private static let weeksAhead = 8

    let store: any NativeSyncStore
    let transport: any SpoonjoyAPITransport
    let configuration: APIClientConfiguration
    let accountID: String
    let environment: NativeCacheEnvironment

    /// The days every sync keeps on the device, so the plan is there in a shop with no signal.
    static func standingDays(around today: MealPlanDay) -> MealPlanDays {
        MealPlanDays(from: today.adding(days: -7 * weeksBehind), to: today.adding(days: 7 * weeksAhead))
    }

    /// Asks for what changed since the last sync, then reads the days this copy still lacks: the standing days, and the
    /// week on screen when it lies outside them. Takes its turn with the queue's drains, so it never saves over a
    /// change one of them just had accepted.
    ///
    /// While the server may have made a change whose answer never came, the cursor stays where it was. That answer can
    /// come up to a day late and say how the meal was then, so once it is in, the next sync must ask again from before
    /// the change. The plan is still read meanwhile.
    func refresh(today: MealPlanDay, showing shown: MealPlanDays? = nil) async throws {
        try await NativeSyncDrainTurns.run(on: store) {
            let snapshot = try await store.loadSnapshot()
            guard isOurs(snapshot) else {
                return
            }
            let saved = Self.savedPlan(in: snapshot)
            var plan = saved?.forgettingDays() ?? .unread
            var changes: Set<String>?
            if let saved, let cursor = saved.cursor {
                do {
                    let answer = try await changed(saved, since: cursor)
                    plan = answer.plan
                    changes = answer.ids
                } catch let error as APITransportError where error.apiError?.code == "invalid_cursor" {
                    // The server can't say what changed since then, so read the days again.
                }
            }
            for days in [Self.standingDays(around: today), shown].compactMap({ $0 }) {
                for missing in plan.missingDays(in: days).flatMap({ $0.pieces(of: MealPlanRequests.longestRead) }) {
                    plan = plan.reading(missing, from: try await send(MealPlanRequests.read(missing), decode: MealPlanReadData.self))
                }
            }
            if snapshot.queue.mutations.contains(where: { $0.mutatesMealPlan && $0.mayBeOnServer }) {
                // Without a cursor, any meal may have changed.
                plan = plan.unanswered(
                    since: saved,
                    from: changes == nil ? nil : saved?.cursor,
                    changed: changes ?? Set(plan.entries.map(\.id))
                )
            } else {
                plan = plan.answered()
            }
            // Someone else may have signed in while the server answered.
            guard plan != saved, isOurs(try await store.loadSnapshot()) else {
                return
            }
            let record = try Self.record(of: plan)
            try await store.updateQueue(accountID: accountID, environment: environment) { snapshot in
                NativeQueueUpdate(queue: snapshot.queue, upsertingCachedRecords: [record])
            }
        }
    }

    private func isOurs(_ snapshot: NativeSyncSnapshot) -> Bool {
        snapshot.accountID == accountID && snapshot.environment == environment
    }

    private func changed(_ plan: MealPlan, since cursor: MealPlanCursor) async throws -> (plan: MealPlan, ids: Set<String>) {
        var plan = plan
        var ids = Set<String>()
        var cursor = cursor
        var hasMore = true
        while hasMore {
            let page = try await send(MealPlanRequests.sync(since: cursor), decode: MealPlanSyncData.self)
            plan = plan.applying(page)
            ids.formUnion(page.changes.map(\.id))
            cursor = page.nextCursor
            hasMore = page.hasMore && !page.changes.isEmpty
        }
        return (plan, ids)
    }

    private func send<Value: Decodable & Equatable>(_ request: APIRequestBuilder, decode type: Value.Type) async throws -> Value {
        try await transport.send(request, configuration: configuration, decode: type).data
    }

    /// The saved copy, before the changes still queued.
    static func savedPlan(in snapshot: NativeSyncSnapshot) -> MealPlan? {
        snapshot.cachedRecords.first { $0.kind == .mealPlan }.flatMap { try? $0.payload.decoded(MealPlan.self) }
    }

    /// The plan to show: the saved copy with the changes still queued made to it. Nil when nothing was ever read or
    /// planned here.
    ///
    /// A move, removal or shopping the server refused changes nothing here; a meal it refused shows, to say why. A meal
    /// that may be on the server under an id nobody told this device shows once, as the one still queued.
    static func shownPlan(in snapshot: NativeSyncSnapshot) -> MealPlan? {
        let saved = savedPlan(in: snapshot)
        let changes = snapshot.queue.mutations
            .filter { $0.refusal == nil || $0.queueableKind == .planAddEntry }
            .map { $0.replacingResourceIDs(saved?.serverIDs ?? [:]) }
        let plan = changes.filter(\.mayBeOnServer).reduce(saved) { plan, mutation in
            mutation.addedMeal.map { plan?.hidingServerCopy(of: $0) } ?? plan
        }
        return changes.reduce(plan) { plan, mutation in mutation.applying(to: plan) }
    }

    /// The saved copy with the changes the server just took, or nil when none of them was about the plan. An add whose
    /// meal has no server id was answered as removed since, so it is left out.
    static func cachedRecord(applyingSent mutations: [NativeQueuedMutation], in snapshot: NativeSyncSnapshot) throws -> NativeSyncCachedRecord? {
        let sent = mutations.filter { mutation in
            mutation.mutatesMealPlan && mutation.plannedEntryID != NativeQueuedMutation.localPlanEntryID(addedBy: mutation.clientMutationID)
        }
        guard !sent.isEmpty else {
            return nil
        }
        return try sent.reduce(savedPlan(in: snapshot)) { plan, mutation in
            let changed = mutation.applying(to: plan, isAnswered: true)
            guard mutation.queueableKind == .planAddEntry, let serverID = mutation.plannedEntryID else {
                return changed
            }
            return changed?.naming(NativeQueuedMutation.localPlanEntryID(addedBy: mutation.clientMutationID), serverID)
        }.map(record(of:))
    }

    static func record(of plan: MealPlan) throws -> NativeSyncCachedRecord {
        NativeSyncCachedRecord(kind: .mealPlan, resourceID: recordID, payload: try JSONValue.encoded(plan), serverRevision: nil)
    }
}
