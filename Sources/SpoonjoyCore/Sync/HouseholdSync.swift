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
struct HouseholdSync {
    static let recordID = "mine"

    let store: any NativeSyncStore
    let transport: any SpoonjoyAPITransport
    let configuration: APIClientConfiguration
    let accountID: String
    let environment: NativeCacheEnvironment

    /// Reads every household again if anything changed. A household the cook is no longer in leaves this device;
    /// the queue's next drain asks the server what became of a change still waiting for it.
    ///
    /// Only looking at the copy and saving it take a turn with the queue's drains, so a slow answer holds up nothing.
    /// When the server took a change meanwhile, the answer may be from before it, so the households are read again.
    func refresh() async throws {
        var isSettled = false
        while !isSettled {
            let before = try await NativeSyncDrainTurns.run(on: store) { try await store.loadSnapshot() }
            guard isOurs(before) else {
                return
            }
            let answer = try await transport.send(
                HouseholdRequests.read(knowing: Self.saved(in: before)?.version),
                configuration: configuration,
                decode: HouseholdsReadData.self
            ).data
            isSettled = try await NativeSyncDrainTurns.run(on: store) {
                let now = try await store.loadSnapshot()
                // Someone else may have signed in while the server answered.
                guard isOurs(now) else {
                    return true
                }
                guard Self.saved(in: now) == Self.saved(in: before) else {
                    return false
                }
                try await save(dropping: { _ in false }) { households, isUnanswered in
                    households.reading(answer, isUnanswered: isUnanswered)
                }
                return true
            }
        }
    }

    /// Sends a change that needs a connection, and saves the household as the server has it afterwards. Sent again with
    /// the same `clientMutationID`, it is made once.
    func send(_ change: HouseholdChange, clientMutationID: String) async throws -> HouseholdAnswer {
        guard isOurs(try await store.loadSnapshot()) else {
            throw HouseholdChangeError.notSignedIn
        }
        let answer = try await transport.send(
            try change.request(clientMutationID: clientMutationID),
            configuration: configuration,
            decode: HouseholdAnswer.self
        ).data
        try await NativeSyncDrainTurns.run(on: store) {
            guard isOurs(try await store.loadSnapshot()) else {
                throw HouseholdChangeError.notSignedIn
            }
            if let householdID = change.householdID ?? answer.household?.id {
                try await save(dropping: { change.abandons($0, for: accountID) }) { households, isUnanswered in
                    households.replacing(householdID, with: answer.household, isUnanswered: isUnanswered)
                }
            }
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
            guard let invite = answer.invite else {
                break
            }
            if let url = invite.url {
                return url
            }
            _ = try await send(.turnOffInvite(householdID: householdID, inviteID: invite.id), clientMutationID: "\(id)-off")
            id += "-again"
        }
        throw HouseholdChangeError.noInviteLink
    }

    /// Saves the copy with `change` made, without the queued changes that `isAbandoned` says the cook gave up.
    private func save(
        dropping isAbandoned: @Sendable (HouseholdItemChange) -> Bool,
        _ change: @Sendable (Households, Bool) -> Households
    ) async throws {
        try await store.updateQueue(accountID: accountID, environment: environment) { snapshot in
            // An item sent without an answer may be on the server under an id this device doesn't know.
            let isUnanswered = snapshot.queue.mutations.contains { $0.queueableKind == .householdAddItem && $0.mayBeOnServer }
            let households = change(Self.saved(in: snapshot) ?? .unread, isUnanswered)
            return NativeQueueUpdate(
                queue: try NativeMutationQueue(mutations: snapshot.queue.mutations.filter { $0.householdChange.map(isAbandoned) != true }),
                upsertingCachedRecords: [try Self.record(of: households)]
            )
        }
    }

    private func isOurs(_ snapshot: NativeSyncSnapshot) -> Bool {
        snapshot.accountID == accountID && snapshot.environment == environment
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
        let known = waiting.filter(\.mayBeOnServer).compactMap(\.householdChange).reduce(saved) { $0.hidingServerCopy(of: $1) }
        return waiting.compactMap(\.householdChange).reduce(known) { $0.applying($1) }
    }

    /// The saved copy with the changes the server just took, or nil when none of them was about a shared list. An item
    /// that was answered without an id has been taken off since, so it is left out.
    static func cachedRecord(applyingSent mutations: [NativeQueuedMutation], in snapshot: NativeSyncSnapshot) throws -> NativeSyncCachedRecord? {
        let sent = mutations.filter { $0.householdChange != nil }
        guard !sent.isEmpty, let saved = saved(in: snapshot) else {
            return nil
        }
        return try record(of: sent.reduce(saved.changed()) { households, mutation in
            let localID = NativeQueuedMutation.localHouseholdItemID(addedBy: mutation.clientMutationID)
            guard let change = mutation.householdChange, change.itemID != localID else {
                return households
            }
            let changed = households.applying(change)
            return mutation.queueableKind == .householdAddItem ? changed.naming(localID, change.itemID) : changed
        })
    }

    private static func record(of households: Households) throws -> NativeSyncCachedRecord {
        NativeSyncCachedRecord(kind: .households, resourceID: recordID, payload: try JSONValue.encoded(households), serverRevision: nil)
    }
}
