import Foundation

/// Why a change to a household wasn't sent, or its answer wasn't kept.
public enum HouseholdChangeError: Error, Equatable {
    /// Nobody the server has named is signed in, or someone else is by now.
    case notSignedIn
    /// The server made invites without saying their links. Each was turned off.
    case noInviteLink
}

/// Keeps this device's copy of the cook's households (`Households`), one record in the sync store. What is on their
/// lists changes through the queue; this reads the households back, and sends the changes that need a connection.
///
/// The copy is saved under the signed-in account, so another account never sees it.
public struct HouseholdSync: Sendable {
    static let recordID = "mine"

    let store: any NativeSyncStore
    let transport: any SpoonjoyAPITransport
    let configuration: APIClientConfiguration
    let accountID: String
    let environment: NativeCacheEnvironment
    /// Whether the cook this was made for is still the one signed in.
    var isSignedIn: @Sendable () async -> Bool = { true }

    /// Reads every household again if anything changed. A household the cook is no longer in leaves this device;
    /// the queue's next drain asks the server what became of a change still waiting for it.
    ///
    /// Only looking at the copy and saving it take a turn with the queue's drains, so a slow answer holds up nothing.
    /// When the server took a change meanwhile, the answer may be from before it, so the households are read again.
    func refresh() async throws {
        var isSettled = false
        while !isSettled {
            let before = try await NativeSyncDrainTurns.run(on: store) { try await store.loadSnapshot() }
            guard await isOurs(before) else {
                return
            }
            let answer = try await transport.send(
                HouseholdRequests.read(knowing: Self.saved(in: before)?.version),
                configuration: configuration,
                decode: HouseholdsReadData.self
            ).data
            isSettled = try await NativeSyncDrainTurns.run(on: store) {
                let now = try await store.loadSnapshot()
                // They may have signed out while the server answered.
                guard await isOurs(now) else {
                    return true
                }
                guard Self.saved(in: now) == Self.saved(in: before) else {
                    return false
                }
                try await save(over: now, dropping: { _ in false }) { households, isUnanswered in
                    households.reading(answer, isUnanswered: isUnanswered)
                }
                return true
            }
        }
    }

    /// Sends a change that needs a connection, and saves the household as the server has it afterwards. Sent again with
    /// the same `clientMutationID`, it is made once.
    func send(_ change: HouseholdChange, clientMutationID: String) async throws -> HouseholdAnswer {
        let before = try await store.loadSnapshot()
        guard await isOurs(before) else {
            throw HouseholdChangeError.notSignedIn
        }
        let answer = try await transport.send(
            try change.request(clientMutationID: clientMutationID),
            configuration: configuration,
            decode: HouseholdAnswer.self
        ).data
        let isOvertaken = try await NativeSyncDrainTurns.run(on: store) {
            let now = try await store.loadSnapshot()
            guard await isOurs(now) else {
                throw HouseholdChangeError.notSignedIn
            }
            // The answer may be from before a change the server took meanwhile, so it doesn't replace that.
            let isOvertaken = answer.household != nil && Self.saved(in: now) != Self.saved(in: before)
            if let householdID = change.householdID ?? answer.household?.id {
                try await save(over: now, dropping: { change.abandons($0, for: accountID) }) { households, isUnanswered in
                    isOvertaken ? households.changed() : households.replacing(householdID, with: answer.household, isUnanswered: isUnanswered)
                }
            }
            return isOvertaken
        }
        if isOvertaken {
            // The change itself is made, so a failed read here isn't its failure. The next one brings it.
            try? await refresh()
        }
        return answer
    }

    /// Makes an invite and returns its link. When the answer that had the link was lost, the server won't say it again,
    /// so that invite is turned off and another made.
    func invite(to householdID: String, as role: HouseholdRole, clientMutationID: String) async throws -> URL {
        var id = clientMutationID
        // Several can be lost in a row, but a server that never says a link isn't asked for ever.
        for _ in 1...10 {
            let answer = try await send(.invite(householdID: householdID, role: role), clientMutationID: id)
            if let url = answer.invite?.url {
                return url
            }
            if let lost = answer.invite?.id {
                _ = try await send(.turnOffInvite(householdID: householdID, inviteID: lost), clientMutationID: "\(id)-off")
            }
            id += "-again"
        }
        throw HouseholdChangeError.noInviteLink
    }

    /// Takes the households off this device when their cook signs out. What they hadn't sent stays in the queue.
    ///
    /// `isSignedOut` is asked once no read is saving, so someone who has signed in by then keeps theirs.
    public static func forget(on store: any NativeSyncStore, if isSignedOut: @Sendable () async throws -> Bool = { true }) async throws {
        try await NativeSyncDrainTurns.run(on: store) {
            let snapshot = try await store.loadSnapshot()
            guard snapshot.cachedRecords.contains(where: { $0.kind == .households }), try await isSignedOut() else {
                return
            }
            try await store.updateQueue(accountID: snapshot.accountID, environment: snapshot.environment) { snapshot in
                NativeQueueUpdate(queue: snapshot.queue, deletingCachedRecordKeys: ["\(NativeSyncEntryKind.households.rawValue):\(recordID)"])
            }
        }
    }

    /// Saves the copy with `change` made, if that changes anything. Queued changes that `isAbandoned` says the cook gave up
    /// go, and so do refused checks and removals: the list as it is says all there is to say about them.
    private func save(
        over now: NativeSyncSnapshot,
        dropping isAbandoned: @escaping @Sendable (HouseholdItemChange) -> Bool,
        _ change: @escaping @Sendable (Households, Bool) -> Households
    ) async throws {
        let outcome: @Sendable (NativeSyncSnapshot) throws -> (households: Households, queue: NativeMutationQueue) = { snapshot in
            // An item sent without an answer may be on the server under an id this device doesn't know.
            let isUnanswered = snapshot.queue.mutations.contains { $0.queueableKind == .householdAddItem && $0.mayBeOnServer }
            let households = change(Self.saved(in: snapshot) ?? .unread, isUnanswered)
            return (households, try NativeMutationQueue(mutations: snapshot.queue.mutations.filter { mutation in
                guard let waiting = mutation.householdChange else {
                    return true
                }
                let isSettled = mutation.refusal != nil && !mutation.makesThingHere
                return !isSettled && !isAbandoned(waiting)
            }))
        }
        let (households, queue) = try outcome(now)
        guard households != Self.saved(in: now) || queue != now.queue else {
            return
        }
        try await store.updateQueue(accountID: accountID, environment: environment) { snapshot in
            let (households, queue) = try outcome(snapshot)
            return NativeQueueUpdate(queue: queue, upsertingCachedRecords: [try Self.record(of: households)])
        }
    }

    private func isOurs(_ snapshot: NativeSyncSnapshot) async -> Bool {
        guard snapshot.accountID == accountID, snapshot.environment == environment else {
            return false
        }
        return await isSignedIn()
    }

    /// The saved copy, before the changes still queued.
    static func saved(in snapshot: NativeSyncSnapshot) -> Households? {
        snapshot.cachedRecords.first { $0.kind == .households }.flatMap { try? $0.payload.decoded(Households.self) }
    }

    /// The households to show: the saved copy with the changes still queued made to it, apart from any the server refused.
    /// An item that may be on the server under an id nobody told this device shows once, as the one still queued. Nil when
    /// nothing was ever read.
    static func shown(in snapshot: NativeSyncSnapshot) -> Households? {
        guard let saved = saved(in: snapshot) else {
            return nil
        }
        let waiting = snapshot.queue.mutations.filter { $0.refusal == nil }.map { $0.replacingResourceIDs(saved.serverIDs) }
        let known = waiting.filter(\.mayBeOnServer).compactMap(\.householdChange).reduce(saved) { $0.recognizing($1) }
        return waiting.compactMap(\.householdChange).reduce(known) { $0.applying($1) }
    }

    /// The saved copy with the change the server just took, or nil when it wasn't about a shared list. An item that was
    /// answered without an id has been taken off since, so it is left out.
    static func cachedRecord(applyingSent mutation: NativeQueuedMutation, in snapshot: NativeSyncSnapshot) throws -> NativeSyncCachedRecord? {
        guard let change = mutation.householdChange, let saved = saved(in: snapshot) else {
            return nil
        }
        let localID = NativeQueuedMutation.localHouseholdItemID(addedBy: mutation.clientMutationID)
        guard change.itemID != localID else {
            return try record(of: saved.changed())
        }
        let changed = saved.changed().applying(change)
        return try record(of: mutation.queueableKind == .householdAddItem ? changed.naming(localID, change.itemID) : changed)
    }

    private static func record(of households: Households) throws -> NativeSyncCachedRecord {
        NativeSyncCachedRecord(kind: .households, resourceID: recordID, payload: try JSONValue.encoded(households), serverRevision: nil)
    }
}
