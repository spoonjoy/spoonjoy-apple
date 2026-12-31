import Combine
import Foundation
import Testing
@testable import SpoonjoyCore

@MainActor
@Suite("Every window starts over when somebody signs out")
struct WindowPagesOwnerTests {
    private final class Pages {
        var book = SceneRouteBook()
    }

    private func state(_ account: String?, signedIn: Bool = true) throws -> NativeShellContentState {
        .empty(
            authSessionState: signedIn ? .authenticated(try AuthSession(
                clientID: "cm_test",
                accessToken: "access",
                refreshToken: "refresh",
                tokenType: "Bearer",
                expiresAt: Date(timeIntervalSince1970: 2_000_000_000),
                scope: NativeAuthSession.defaultScope,
                accountID: account
            )) : .signedOut,
            environment: .production,
            configuration: .spoonjoyProduction,
            offlineIndicatorState: OfflineIndicatorState(display: .offline, dismissal: nil)
        )
    }

    @Test("each sign-out counts once, even when the same person comes straight back, and a sync doesn't")
    func signOuts() throws {
        let states = PassthroughSubject<NativeAppBootstrapState, Never>()
        let pages = Pages()
        let owner = WindowPagesOwner(following: states) { pages.book.belong(to: $0, at: Date()) }
        states.send(.restoringCache(try state(nil, signedIn: false)))
        #expect(pages.book == SceneRouteBook())
        states.send(.offlineStale(try state("ari")))
        states.send(.liveSynced(try state("ari")))
        #expect(owner.freshStarts == 0)

        states.send(.signedOut(try state(nil, signedIn: false)))
        states.send(.liveSynced(try state(nil)))
        states.send(.liveSynced(try state("ari")))
        #expect(owner.freshStarts == 1)

        states.send(.liveSynced(try state("sam")))
        #expect(owner.freshStarts == 2)
    }

    @Test("a launch that finds nobody signed in clears the saved pages, not a page a link has just opened")
    func signedOutLaunch() throws {
        let states = PassthroughSubject<NativeAppBootstrapState, Never>()
        let pages = Pages()
        pages.book.belong(to: "ari", at: Date())
        pages.book.record(.recipes, scene: "left", at: Date())
        let owner = WindowPagesOwner(following: states) { pages.book.belong(to: $0, at: Date()) }
        states.send(.signedOut(try state(nil, signedIn: false)))
        #expect(pages.book.route(forScene: "left") == .kitchen)
        states.send(.liveSynced(try state("sam")))
        #expect(owner.freshStarts == 0)
    }
}
