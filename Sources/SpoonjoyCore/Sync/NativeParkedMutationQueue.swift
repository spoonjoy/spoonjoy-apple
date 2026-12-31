import Foundation

/// Pending edits that belong to an account other than the one the sync store is serving now.
///
/// The store keeps one active queue, for the account whose kitchen it caches. When another account signs in, the
/// previous account's edits are parked here instead of being dropped, and come back when that account signs in again.
/// A fresh sign-in has no account until its first sync names it. Edits made in between are filed under that sign-in
/// (`AuthSession.savedWorkOwner`), and only the account a sync names for the same sign-in gets them.
/// An entry with no account at all was saved by a build from before #733, which didn't note whose edits it held. Those
/// are kept, and never sent.
public struct NativeParkedMutationQueue: Codable, Equatable, Sendable {
    public let accountID: String?
    public let environment: NativeCacheEnvironment?
    public let queue: NativeMutationQueue

    public init(accountID: String?, environment: NativeCacheEnvironment?, queue: NativeMutationQueue) {
        self.accountID = accountID
        self.environment = environment
        self.queue = queue
    }
}

enum NativeMutationQueueParking {
    /// Parks `activeQueue` under the scope the store is leaving and returns the queue that belongs to the scope it is
    /// entering: that account's parked edits.
    static func entering(
        accountID: String?,
        environment: NativeCacheEnvironment?,
        leavingAccountID: String?,
        leavingEnvironment: NativeCacheEnvironment?,
        activeQueue: NativeMutationQueue,
        parked: [NativeParkedMutationQueue]
    ) -> (queue: NativeMutationQueue, parked: [NativeParkedMutationQueue]) {
        let parked = parking(activeQueue, accountID: leavingAccountID, environment: leavingEnvironment, in: parked)
        return taking(accountID: accountID, environment: environment, from: parked)
    }

    /// Adds `queue` to the parked edits for its scope.
    static func parking(
        _ queue: NativeMutationQueue,
        accountID: String?,
        environment: NativeCacheEnvironment?,
        in parked: [NativeParkedMutationQueue]
    ) -> [NativeParkedMutationQueue] {
        // A queue stored with neither an account nor an environment predates account scoping; nobody can say whose
        // edits it holds, so it is not kept for anyone.
        guard accountID != nil || environment != nil else {
            return parked
        }
        let existing = parked.first { $0.accountID == accountID && $0.environment == environment }?.queue ?? NativeMutationQueue()
        return replacing(
            accountID: accountID,
            environment: environment,
            with: merged([existing, queue]),
            in: parked
        )
    }

    /// True for what isn't an account's: edits filed under a sign-in, or under nothing. The store never serves these as
    /// its own account; they are read and changed where they are parked.
    static func isUnnamed(_ accountID: String?) -> Bool {
        accountID?.hasPrefix(AuthSession.unnamedOwnerPrefix) ?? true
    }

    /// The edits filed under exactly this sign-in, or under nothing.
    static func unnamedQueue(of owner: String?, environment: NativeCacheEnvironment?, in parked: [NativeParkedMutationQueue]) -> NativeMutationQueue {
        taking(accountID: owner, environment: environment, from: parked).queue
    }

    static func replacingUnnamedQueue(
        of owner: String?,
        environment: NativeCacheEnvironment?,
        with queue: NativeMutationQueue,
        in parked: [NativeParkedMutationQueue]
    ) -> [NativeParkedMutationQueue] {
        // With no environment either, nobody can say whose edits these are, so they are not kept for anyone (see `parking`).
        guard environment != nil else {
            return parked
        }
        return replacing(accountID: owner, environment: environment, with: queue, in: parked)
    }

    /// Drops the entry of a sign-in whose edits an account has just taken over.
    static func emptying(_ owner: String?, environment: NativeCacheEnvironment?, in parked: [NativeParkedMutationQueue]) -> [NativeParkedMutationQueue] {
        owner.map { replacing(accountID: $0, environment: environment, with: NativeMutationQueue(), in: parked) } ?? parked
    }

    /// Takes the edits parked for exactly this account and environment out of `parked`.
    static func taking(
        accountID: String?,
        environment: NativeCacheEnvironment?,
        from parked: [NativeParkedMutationQueue]
    ) -> (queue: NativeMutationQueue, parked: [NativeParkedMutationQueue]) {
        let taken = parked.filter { $0.accountID == accountID && $0.environment == environment }
        return (merged(taken.map(\.queue)), parked.filter { !($0.accountID == accountID && $0.environment == environment) })
    }

    /// A queue saved into a scope the store just entered: the edits brought back for that scope, then the saved queue.
    /// An edit in both keeps the saved copy.
    static func saving(_ queue: NativeMutationQueue, after restored: NativeMutationQueue) -> NativeMutationQueue {
        let savedIDs = Set(queue.mutations.map(\.clientMutationID))
        return NativeMutationQueue(validatedMutations: restored.mutations.filter { !savedIDs.contains($0.clientMutationID) } + queue.mutations)
    }

    /// Joins queues in order, keeping the first copy of any edit that appears twice.
    static func merged(_ queues: [NativeMutationQueue]) -> NativeMutationQueue {
        var seen = Set<String>()
        return NativeMutationQueue(validatedMutations: queues.flatMap(\.mutations).filter { seen.insert($0.clientMutationID).inserted })
    }

    /// Joins two queues the cook filled side by side, oldest edit first, so clearing the list never takes away what was
    /// added after it. Each queue keeps its own order. An edit whose time can't be read goes ahead of the other queue's.
    static func interleaved(_ first: NativeMutationQueue, _ second: NativeMutationQueue) -> NativeMutationQueue {
        let madeAt = { (edit: NativeQueuedMutation) in NativeSyncClockFormatting.date(from: edit.createdAt) ?? .distantPast }
        var left = ArraySlice(first.mutations)
        var right = ArraySlice(second.mutations)
        var ordered: [NativeQueuedMutation] = []
        while let leftEdit = left.first, let rightEdit = right.first {
            ordered.append(madeAt(rightEdit) < madeAt(leftEdit) ? right.removeFirst() : left.removeFirst())
        }
        return merged([NativeMutationQueue(validatedMutations: ordered + left + right)])
    }

    private static func replacing(
        accountID: String?,
        environment: NativeCacheEnvironment?,
        with queue: NativeMutationQueue,
        in parked: [NativeParkedMutationQueue]
    ) -> [NativeParkedMutationQueue] {
        let others = parked.filter { !($0.accountID == accountID && $0.environment == environment) }
        guard !queue.mutations.isEmpty else {
            return others
        }
        return others + [NativeParkedMutationQueue(accountID: accountID, environment: environment, queue: queue)]
    }
}

extension NativeSyncSnapshot {
    /// The pending edits for a scope: the active queue when the scope is the one the store serves, the edits filed
    /// under a sign-in when `accountID` is one, and nothing otherwise.
    public func queue(accountID: String?, environment: NativeCacheEnvironment?) -> NativeMutationQueue {
        if self.accountID == accountID && self.environment == environment {
            return queue
        }
        guard NativeMutationQueueParking.isUnnamed(accountID) else {
            return NativeMutationQueue()
        }
        return NativeMutationQueueParking.unnamedQueue(of: accountID, environment: environment, in: parkedQueues)
    }

    /// Whoever has edits waiting for the app to know if they have signed in again (`AuthSession.returningOwner(of:)`).
    func returningOwners(in environment: NativeCacheEnvironment) -> Set<String> {
        Set(parkedQueues.filter { $0.environment == environment && AuthSession.isReturningOwner($0.accountID) }.compactMap(\.accountID))
    }

    func returningChangeCount(in environment: NativeCacheEnvironment) -> Int {
        parkedQueues.filter { $0.environment == environment && AuthSession.isReturningOwner($0.accountID) }.reduce(0) { $0 + $1.queue.mutations.count }
    }

    /// How many edits on this device were made before a sync named the account, by someone who isn't `session`'s person
    /// as far as the app can tell.
    func unclaimedChanges(besides session: AuthSession?, environment: NativeCacheEnvironment) -> NativeUnclaimedChanges {
        let unclaimed = parkedQueues.filter { entry in
            entry.environment == environment && NativeMutationQueueParking.isUnnamed(entry.accountID) &&
                !AuthSession.isReturningOwner(entry.accountID) &&
                (entry.accountID == nil || entry.accountID != session?.unnamedQueueOwner)
        }
        let count = { (canReturn: Bool) in
            unclaimed.filter { AuthSession.canSignInAgain(asOwner: $0.accountID) == canReturn }.reduce(0) { $0 + $1.queue.mutations.count }
        }
        return NativeUnclaimedChanges(waitingForSignIn: count(true), ofUnknownPerson: count(false))
    }
}

/// Edits kept on this device for someone other than the person signed in, counted so Settings can say they are here
/// without showing what they say.
public struct NativeUnclaimedChanges: Equatable, Sendable {
    /// Sent once the person who made them signs in the same way again.
    public let waitingForSignIn: Int
    /// Nothing on this device tells whose these are, so they are never sent.
    public let ofUnknownPerson: Int
    /// Made by someone who was signed out everywhere, and deleted if whoever is signed in signs out before a sync has told
    /// whether it is them.
    var lostBySigningOut = 0
    /// Whether there are drafts like that too.
    var losesDraftsBySigningOut = false

    public static let none = NativeUnclaimedChanges(waitingForSignIn: 0, ofUnknownPerson: 0)

    public init(waitingForSignIn: Int, ofUnknownPerson: Int) {
        self.waitingForSignIn = waitingForSignIn
        self.ofUnknownPerson = ofUnknownPerson
    }

    /// What Settings says, a line for each kind there is.
    public var notes: [String] {
        var notes: [String] = []
        if waitingForSignIn > 0 {
            notes.append(waitingForSignIn == 1
                ? "1 change on this device was made before Spoonjoy knew whose account it was. It will be sent when the person who made it signs in the same way again."
                : "\(waitingForSignIn) changes on this device were made before Spoonjoy knew whose account it was. They will be sent when the person who made them signs in the same way again.")
        }
        if ofUnknownPerson > 0 {
            notes.append(ofUnknownPerson == 1
                ? "1 change on this device can't be sent, because Spoonjoy can't tell who made it. It is still saved here."
                : "\(ofUnknownPerson) changes on this device can't be sent, because Spoonjoy can't tell who made them. They are still saved here.")
        }
        return notes
    }
}

extension NativeSyncStore {
    /// Gives an account the edits filed under the sign-in a sync has named it for, in one save, oldest first.
    func giveEdits(of owner: String, to accountID: String, environment: NativeCacheEnvironment?) throws {
        guard try !loadSnapshot().queue(accountID: owner, environment: environment).mutations.isEmpty else {
            return
        }
        try updateQueue(accountID: accountID, environment: environment) { snapshot in
            let edits = snapshot.queue(accountID: owner, environment: environment)
            return NativeQueueUpdate(queue: NativeMutationQueueParking.interleaved(snapshot.queue, edits), takingOverFrom: owner)
        }
    }
}
