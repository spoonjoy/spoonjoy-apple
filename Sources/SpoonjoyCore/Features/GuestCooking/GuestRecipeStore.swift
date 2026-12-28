import Foundation
import Observation

/// The public recipes someone read while signed out, and where they are in cooking them. It is this device's alone: no
/// account owns it and nothing here is ever sent. One recipe's cook moves into an account only when its cook signs in
/// from that recipe's page or its cook mode (`handOver`), and an explicit sign-out clears it, as the web does.
@MainActor
@Observable
public final class GuestRecipeStore {
    /// Whose step timers a signed-out cook's are. Accounts' ids come from the server and never look like this.
    nonisolated public static let timerOwner = "guest on this device"
    nonisolated public static let fileName = "native-guest-recipes.json"
    /// How many recipes are kept; the one used longest ago goes first.
    nonisolated static let capacity = 20

    struct Entry: Codable, Equatable {
        /// The recipe as the server last sent it, so it opens with no connection.
        var recipe: Recipe?
        var readAt: Date?
        var progress: CookModeProgress?
        var usedAt: Date
    }

    private struct Saved: Codable, Equatable {
        /// The server the recipes are from. Another server's ids mean other recipes.
        var server: String
        var entries: [String: Entry] = [:]
        var lastPage: String?
        /// The recipe whose page someone is signing in from, until their account is known and its cook has gone with them.
        var signingInFrom: String?
    }

    private var saved: Saved
    @ObservationIgnored private let file: JSONFileStore<Saved>?
    @ObservationIgnored private var signedInAccount: String?
    @ObservationIgnored private let now: @Sendable () -> Date

    /// - Parameter directory: The app's state folder; nil keeps everything in memory.
    public init(directory: URL?, server: URL, now: @escaping @Sendable () -> Date = Date.init) {
        file = directory.map { JSONFileStore(fileURL: $0.appendingPathComponent(Self.fileName)) }
        self.now = now
        let empty = Saved(server: server.absoluteString)
        let onDisk = (try? file?.load())?.value
        saved = if let onDisk, onDisk.server == empty.server { onDisk } else { empty }
    }

    public func recipe(_ id: String) -> Recipe? {
        saved.entries[id]?.recipe
    }

    /// Every recipe kept here, the last used first.
    public var recipes: [Recipe] {
        saved.entries.values.sorted { $0.usedAt > $1.usedAt }.compactMap(\.recipe)
    }

    /// The saved copy as a page's result, with when the server last sent it.
    public func savedResult(_ id: String) -> RecipeCatalogDetailResult? {
        guard let entry = saved.entries[id], let recipe = entry.recipe, let readAt = entry.readAt else {
            return nil
        }
        return RecipeCatalogDetailResult(recipe: recipe, source: .cache(serverRevision: nil, lastValidatedAt: readAt))
    }

    public func progress(for recipeID: String) -> CookModeProgress? {
        saved.entries[recipeID]?.progress
    }

    /// The cook left part-way through most recently, for the sign-in screen's way back to it.
    public var unfinishedCook: (recipe: Recipe, progress: CookModeProgress)? {
        saved.entries.values
            .sorted { $0.usedAt > $1.usedAt }
            .lazy
            .compactMap { entry in
                guard let recipe = entry.recipe, let progress = entry.progress, !progress.isFinished, progress.hasStarted else {
                    return nil
                }
                return (recipe, progress)
            }
            .first
    }

    /// The recipe or cook page to reopen on; only a recipe still kept here.
    public var lastPage: AppRoute? {
        guard let route = saved.lastPage.flatMap(AppRoute.init(stateIdentifier:)), let id = route.selectedRecipeID, saved.entries[id] != nil else {
            return nil
        }
        return route
    }

    public func read(_ recipe: Recipe) {
        update(recipe.id) {
            $0.recipe = recipe
            $0.readAt = now()
        }
    }

    public func record(_ progress: CookModeProgress) {
        update(progress.recipeID) { $0.progress = progress }
    }

    /// The server no longer shows this recipe to someone signed out, so its copy goes too. A cook under way keeps its
    /// place, so cook mode, which already has the recipe on screen, isn't sent back to the first step.
    public func forget(_ recipeID: String) {
        var next = saved
        if next.entries[recipeID]?.progress == nil {
            next.entries[recipeID] = nil
        } else {
            next.entries[recipeID]?.recipe = nil
        }
        save(next)
    }

    public func showing(_ route: AppRoute?) {
        var next = saved
        next.lastPage = route?.stateIdentifier
        save(next)
    }

    /// Closes `route` as the page to reopen on, unless another window has shown a later one.
    public func closed(_ route: AppRoute?) {
        if saved.lastPage == route?.stateIdentifier {
            showing(nil)
        }
    }

    public func clear() {
        save(Saved(server: saved.server))
    }

    /// Someone is signing in: from a recipe's page or cook mode, which brings that recipe's cook along, or from the sign-in screen
    /// (nil), which brings nothing.
    public func signingIn(from recipeID: String?) {
        var next = saved
        next.signingInFrom = recipeID
        save(next)
    }

    /// Follows who is signed in: signing out of an account leaves nothing of a guest's behind for the next person. A guest's
    /// running timers go to the account, by whichever door they signed in: an alarm must never ring with no one able to
    /// stop it. The cooks they were started in go along on the `clock`, so the kitchen still counts them as cooking.
    public func follow(
        _ state: NativeAppBootstrapState,
        timers: CookStepTimerRegistry,
        clock: CookTimerClock,
        now: () -> Date = Date.init,
        updateClock: (_ change: (inout CookTimerClock) -> Void) -> Void,
        cancelAlarm: (UUID) throws -> Void
    ) {
        if let account = state.contentState.trustedAccountID {
            signedInAccount = account
            timers.takeOver(from: Self.timerOwner, to: account, cancelAlarm: cancelAlarm)
            if clock.cookStarts.values.contains(where: { $0.owner == Self.timerOwner }) {
                let takenAt = now()
                let running = Set(timers.alarmIDsByStep.values)
                updateClock { $0.takeOver(from: Self.timerOwner, to: account, runningAlarmIDs: running, now: takenAt) }
            }
        } else if state.isGuest, signedInAccount != nil {
            signedInAccount = nil
            clear()
        }
    }

    /// Whoever signed in from a recipe's page or cook mode takes the cook they were part-way through. A cook of it the account
    /// already has on this device is kept instead; one on another of its devices joins it, as any two devices of one
    /// account do. A step timer starts a cook too: `clock` says which had one, whether or not `follow` has given the guest's
    /// to the account yet. A cook that hasn't started, or was cleared, brings only its servings. Before the account's first
    /// sync there is no account to take it, and while its own cooks are still being read there is no telling what it has, so
    /// it waits here: call this again once there is.
    public func handOver(to store: NativeLiveAppStore, clock: CookTimerClock) {
        let content = store.bootstrapState.contentState
        guard let recipeID = saved.signingInFrom, store.bootstrapState.hasOpenedAccount else {
            return
        }
        signingIn(from: nil)
        guard let progress = progress(for: recipeID), !progress.isFinished else {
            return
        }
        let theirs = content.cookProgress(for: recipeID).flatMap { $0.isFinished ? nil : $0 }
        func isUnderWay(_ cook: CookModeProgress, of owner: String?) -> Bool {
            cook.hasStarted || !CookingNowBoard.timedCooks(clock: clock, owner: owner, progress: [recipeID: cook]).isEmpty
        }
        if let theirs, isUnderWay(theirs, of: content.trustedAccountID) {
            return
        }
        if [Self.timerOwner, content.trustedAccountID].contains(where: { isUnderWay(progress, of: $0) }) {
            store.recordCookProgress(progress)
        } else if progress.scaleFactor != 1 {
            // Nothing is under way, so only the servings go. The account's step, here or on another device, stays its own.
            let cook = theirs ?? progress.startingOver(at: progress.startedAt)
            store.recordCookProgress(cook.settingScaleFactor(progress.scaleFactor, updatedAt: NativeLiveAppStoreClock.isoString(now())))
        }
        var next = saved
        next.entries[recipeID] = nil
        save(next)
    }

    private func update(_ id: String, _ change: (inout Entry) -> Void) {
        var next = saved
        var entry = next.entries[id] ?? Entry(usedAt: now())
        entry.usedAt = now()
        change(&entry)
        next.entries[id] = entry
        while next.entries.count > Self.capacity,
              let oldest = next.entries.filter({ $0.key != id }).min(by: { ($0.value.usedAt, $0.key) < ($1.value.usedAt, $1.key) }) {
            next.entries[oldest.key] = nil
        }
        save(next)
    }

    private func save(_ next: Saved) {
        guard next != saved else {
            return
        }
        saved = next
        try? file?.save(next)
    }
}

extension NativeAppBootstrapState {
    /// Nobody is signed in: what is read and cooked now is a guest's. An account whose session ran out is still that
    /// account's, though the sign-in screen may be up.
    public var isGuest: Bool {
        if case .signedOut = self {
            return contentState.trustedAccountID == nil
        }
        return false
    }

    /// An account is known and what it has on this device has been read.
    public var hasOpenedAccount: Bool {
        if case .restoringCache = self {
            return false
        }
        return contentState.trustedAccountID != nil
    }

    /// Whose step timers cook mode shows and starts: a guest's, the signed-in account's, or no one's while the app is
    /// still finding out. Someone who has just signed in stops their guest timers as before until their account is known,
    /// which takes a first sync, and that can fail.
    public var timerOwner: String? {
        if let account = contentState.trustedAccountID {
            return account
        }
        switch contentState.authSessionState {
        case .authenticated, .refreshRequired:
            return GuestRecipeStore.timerOwner
        case .signedOut:
            return isGuest ? GuestRecipeStore.timerOwner : nil
        }
    }

    /// Someone has signed in, and the server hasn't said yet which account it is: none of their recipe pages can open, so
    /// the timers they started as a guest need a place of their own.
    public var isFindingAccount: Bool {
        !isGuest && timerOwner == GuestRecipeStore.timerOwner
    }

    /// What the app follows to keep a guest's pages, cooks and timers with the right person.
    public struct WhoIsHere: Equatable, Sendable {
        public let timerOwner: String?
        public let isGuest: Bool
        public let hasOpenedAccount: Bool
    }

    public var whoIsHere: WhoIsHere {
        WhoIsHere(timerOwner: timerOwner, isGuest: isGuest, hasOpenedAccount: hasOpenedAccount)
    }
}

/// Whether the page someone signed in to still has to be saved as the one to reopen on. Until their account is known,
/// which takes a first sync and can take a retry, the saved page may be an earlier account's, so it is left alone.
public struct PageAfterSignIn: Equatable, Sendable {
    private var isDue = false

    public init() {}

    public mutating func signedIn() {
        isDue = true
    }

    /// Call when who is here changes. True once, when the account has opened: go back to its saved page first, or the
    /// kitchen would be saved over it, then save the page on show.
    public mutating func isReady(for state: NativeAppBootstrapState) -> Bool {
        if state.isGuest {
            // The sign-in came to nothing.
            isDue = false
        }
        guard isDue, state.hasOpenedAccount else {
            return false
        }
        isDue = false
        return true
    }
}
