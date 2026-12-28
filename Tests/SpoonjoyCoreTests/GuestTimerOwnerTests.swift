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

        // A new session carries no account id until the first sync asks the server whose it is.
        let states: [NativeAppBootstrapState] = [
            .signedOut(try content()),
            .restoringCache(try content(session: .some(nil))),
            .syncFailed(try content(session: .some(nil)), message: "No answer"),
            .offlineStale(try content(session: .some(nil))),
        ]
        for state in states {
            guest.follow(state, timers: timers) { cancelled.append($0) }
            #expect(state.timerOwner.flatMap { timers.alarmIDsByStep[step($0)] } == alarm, "no one can stop the timer")
            #expect(!state.hasOpenedAccount)
            // With the guest's pages gone and no account's yet, the app shows the timers over whatever is on screen.
            #expect(state.isFindingAccount == !state.isGuest)
        }

        let known = NativeAppBootstrapState.offlineStale(try content(session: "chef"))
        guest.follow(known, timers: timers) { cancelled.append($0) }
        #expect(known.timerOwner == "chef")
        #expect(!known.isFindingAccount, "the recipe's own page lists them again")
        #expect(timers.alarmIDsByStep == [step("chef"): alarm])
        #expect(cancelled.isEmpty)
    }

    @Test("an account is not open until what it has on this device has been read")
    func restoringIsNotOpen() throws {
        #expect(!NativeAppBootstrapState.restoringCache(try content(session: "chef")).hasOpenedAccount)
        #expect(NativeAppBootstrapState.offlineStale(try content(session: "chef")).hasOpenedAccount)
        #expect(NativeAppBootstrapState.restoringCache(try content()).timerOwner == nil, "no one's while the app is finding out")
    }
}
