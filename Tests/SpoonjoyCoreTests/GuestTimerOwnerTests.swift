import Foundation
import Testing
@testable import SpoonjoyCore

/// A guest's running timer stays with someone who can stop it all the way through signing in.
@MainActor
@Suite("Guest timers through sign-in")
struct GuestTimerOwnerTests {
    private func content(session accountID: String?? = nil) throws -> NativeShellContentState {
        let auth: NativeAuthSessionState = if let accountID {
            .authenticated(try AuthSession(
                clientID: "cm_test",
                accessToken: "access",
                refreshToken: "refresh",
                tokenType: "Bearer",
                expiresAt: Date(timeIntervalSince1970: 2_000_000_000),
                scope: NativeAuthSession.defaultScope,
                accountID: accountID
            ))
        } else {
            .signedOut
        }
        return .empty(
            authSessionState: auth,
            environment: .production,
            configuration: .spoonjoyProduction,
            offlineIndicatorState: OfflineIndicatorState(display: .offline, dismissal: nil)
        )
    }

    @Test("a sign-in whose first sync fails leaves the timer stoppable, and the account takes it once it is known")
    func firstSyncFails() async throws {
        let step = { CookStepTimerRegistry.stepKey(owner: $0, recipeID: "soup", stepID: "simmer") }
        let guestStep = step(GuestRecipeStore.timerOwner)
        let alarm = UUID()
        let timers = CookStepTimerRegistry()
        _ = try await timers.start(step: guestStep) { alarm }
        let guest = GuestRecipeStore(directory: nil, server: URL(string: "https://spoonjoy.app")!)
        var cancelled: [UUID] = []
        var clock = CookTimerClock()

        // A new session carries no account id until the first sync asks the server whose it is.
        let states: [NativeAppBootstrapState] = [
            .signedOut(try content()),
            .restoringCache(try content(session: .some(nil))),
            .syncFailed(try content(session: .some(nil)), message: "No answer"),
            .offlineStale(try content(session: .some(nil))),
        ]
        for state in states {
            guest.follow(state, timers: timers, clock: clock, updateClock: { $0(&clock) }) { cancelled.append($0) }
            #expect(state.timerOwner.flatMap { timers.alarmIDsByStep[step($0)] } == alarm, "no one can stop the timer")
            #expect(!state.hasOpenedAccount)
            // With the guest's pages gone and no account's yet, the app shows the timers over whatever is on screen.
            #expect(state.isFindingAccount == !state.isGuest)
        }

        let known = NativeAppBootstrapState.offlineStale(try content(session: "chef"))
        guest.follow(known, timers: timers, clock: clock, updateClock: { $0(&clock) }) { cancelled.append($0) }
        #expect(known.timerOwner == "chef")
        #expect(!known.isFindingAccount, "the recipe's own page lists them again")
        #expect(timers.alarmIDsByStep == [step("chef"): alarm])
        #expect(cancelled.isEmpty)
    }

    @Test("the cooks a guest's timers started go to the account, except one whose timer the account already had")
    func cooksGoWithTheirTimers() async throws {
        let now = Date(timeIntervalSince1970: 1_900_000_000)
        let step = { CookStepTimerRegistry.stepKey(owner: $0, recipeID: $1, stepID: "simmer") }
        func start(_ owner: String, _ recipeID: String, rangAt: Date? = nil) -> CookTimerClock.CookStart {
            CookTimerClock.CookStart(owner: owner, recipeID: recipeID, cook: "c1", at: now, rangAt: rangAt)
        }
        let (theirs, second, taken, rang) = (UUID(), UUID(), UUID(), UUID())
        let timers = CookStepTimerRegistry()
        var clock = CookTimerClock()
        for (owner, recipe, alarm) in [("chef", "soup", theirs), (GuestRecipeStore.timerOwner, "soup", second), (GuestRecipeStore.timerOwner, "beans", taken)] {
            _ = try await timers.start(step: step(owner, recipe)) { alarm }
            clock.start(alarmID: alarm, duration: 600, now: now, startedIn: start(owner, recipe))
        }
        // This one ran to its end, so only its cook is left.
        clock.start(alarmID: rang, duration: 1, now: now, startedIn: start(GuestRecipeStore.timerOwner, "rice"))
        clock.end(alarmID: rang, now: now)

        let guest = GuestRecipeStore(directory: nil, server: URL(string: "https://spoonjoy.app")!, now: { now })
        guest.follow(.offlineStale(try content(session: "chef")), timers: timers, clock: clock, updateClock: { $0(&clock) }) { _ in }
        #expect(clock.cookStarts == [
            theirs.uuidString: start("chef", "soup"),
            taken.uuidString: start("chef", "beans"),
            rang.uuidString: start("chef", "rice", rangAt: now.addingTimeInterval(1)),
        ])
        #expect(Set(clock.records.keys) == [theirs.uuidString, taken.uuidString])
    }

    @Test("an account is not open until what it has on this device has been read")
    func restoringIsNotOpen() throws {
        #expect(!NativeAppBootstrapState.restoringCache(try content(session: "chef")).hasOpenedAccount)
        #expect(NativeAppBootstrapState.offlineStale(try content(session: "chef")).hasOpenedAccount)
        #expect(NativeAppBootstrapState.restoringCache(try content()).timerOwner == nil, "no one's while the app is finding out")
    }
}
