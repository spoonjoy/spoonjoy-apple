import Foundation
import OuroReins
import SpoonjoyCore
@testable import SpoonjoyReins
import Testing

/// Settings outside the kitchen: after a first sync that failed, and over the sign-in screen when the server has ended
/// the session. In both the account is still on this device, so Sign Out has to be there and has to work.
@MainActor
@Suite("SettingsOutsideTheKitchenJourney", .serialized)
struct SettingsOutsideTheKitchenJourneyTests {
    /// The server can't finish a sync, or refuses the session.
    struct FailingSync: NativeSyncTransport {
        let error: any Error & Sendable

        func bootstrap(request _: APIRequest, configuration _: APIClientConfiguration) async throws -> NativeSyncBootstrapResult {
            throw error
        }

        func send(_: NativeQueuedMutation, configuration _: APIClientConfiguration) async throws -> NativeSyncMutationResult {
            throw error
        }
    }

    static let serverDown = APITransportError(
        kind: .apiError,
        requestID: "req_503",
        statusCode: 503,
        apiError: APIError(requestID: "req_503", code: "unavailable", message: "Try later", status: 503),
        retryDecision: .doNotRetry
    )

    /// Nothing saved on this device, and every sync ends in `error`.
    private func launch(_ error: any Error & Sendable, vault: FixtureTokenVault) async throws -> HeadlessApp {
        var fixtures = SpoonjoyReinsFixtures.online(vault: vault)
        fixtures.syncTransport = FailingSync(error: error)
        fixtures.cookSessionClient = { _ in SpoonjoyOffCookSessionClient() }
        return try await HeadlessApp.launch(SpoonjoyJourneyKitchen(), fixtures: fixtures)
    }

    private func signOut(_ app: HeadlessApp, vault: FixtureTokenVault) async throws {
        try await app.journey.do("signOut", until: { $0.focus == "confirmSignOut" })
        try await app.journey.do("confirm", until: { $0.focus == "settings" && $0.state["accountStatus"] == "signedOut" })
        #expect(try await vault.loadSession() == nil, "the account has left this device")
        #expect(app.screen.state["rows"] == ["Sign In"], "there is nothing left to sign out of")
        try await app.journey.do("signIn", until: { $0.focus == "signIn" && $0.state["title"] == "Sign in" })
        #expect(app.shell.page.openedURLs.map(\.lastPathComponent) == ["logout"], "Sign In opens no website")

        try await app.relaunch()
        try await app.journey.expect("signIn", describing: "the app stayed signed out after the relaunch")
        try await app.journey.do("openSettings", until: { $0.focus == "settings" })
        try await app.journey.do("signIn", until: { $0.focus == "signIn" })
    }

    @Test("after a first sync that failed, Settings signs the account out")
    func signsOutAfterAFailedFirstSync() async throws {
        let vault = try FixtureTokenVault.signedIn()
        try await headless {
            let app = try await launch(Self.serverDown, vault: vault)
            try await app.journey.expect("syncFailed", describing: "the first sync failed with nothing saved")
            try await app.journey.do("openSettings", until: { $0.focus == "settings" })
            #expect(app.screen.state["rows"] == ["Try Sync Again", "Sign Out"], "no action that needs the account's details")
            try await signOut(app, vault: vault)
        }
    }

    @Test("a new session whose first sync failed is signed in, not asked to sign in")
    func signsOutBeforeTheAccountIsKnown() async throws {
        let vault = FixtureTokenVault(session: try AuthSession(
            clientID: "cm_new",
            accessToken: "new_access",
            refreshToken: "new_refresh",
            tokenType: "Bearer",
            expiresAt: Date(timeIntervalSince1970: 2_000_000_000),
            scope: NativeAuthSession.defaultScope,
            accountID: nil
        ))
        try await headless {
            let app = try await launch(Self.serverDown, vault: vault)
            try await app.journey.do("openSettings", until: { $0.focus == "settings" })
            #expect(app.screen.state["accountStatus"] == "notLoaded")
            #expect(!app.screen.actionNames.contains("signIn"))
            try await signOut(app, vault: vault)
        }
    }

    @Test("after a first sync that failed with no connection, Settings says why Sign Out is off")
    func saysWhySignOutIsOffWithNoConnection() async throws {
        let offline = APITransportError(kind: .offline, requestID: nil, statusCode: nil, apiError: nil, retryDecision: .doNotRetry)
        try await headless {
            let app = try await launch(offline, vault: try FixtureTokenVault.signedIn())
            try await app.journey.do("openSettings", until: { $0.focus == "settings" })
            #expect(app.screen.state["disabled"] == ["Sign Out"])
            #expect(app.screen.state["signOutOffReason"] == "Connect to the internet to sign out securely.")
        }
    }

    @Test("over the sign-in screen, a session the server ended can be signed in again or signed out")
    func signsOutOfAnEndedSession() async throws {
        let vault = try FixtureTokenVault.signedIn()
        try await headless {
            let app = try await launch(TokenRefreshError.sessionExpired, vault: vault)
            try await app.journey.expect("signIn", describing: "the session ended with nothing saved")
            #expect(try await vault.loadSession() != nil, "the ended session is still on this device")
            try await app.journey.do("openSettings", until: { $0.focus == "settings" })
            #expect(app.screen.state["accountStatus"] == "sessionEnded")
            #expect(app.screen.state["rows"] == ["Sign In", "Sign Out"])
            try await signOut(app, vault: vault)
            #expect(!app.shell.content.isSessionExpired)
        }
    }
}
