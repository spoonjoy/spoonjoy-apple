import Foundation
import Testing
@testable import SpoonjoyCore

@Suite("Native auth behavior contract")
struct NativeAuthBehaviorContract {
    private let now = Date(timeIntervalSince1970: 1_781_612_800)

    @Test("repository starts sign in restores sessions refreshes rotates revokes and logs out")
    func repositoryStartsSignInRestoresRefreshesRotatesRevokesAndLogsOut() async throws {
        let vault = InMemoryTokenVault()
        let network = AuthNetworkSpy(
            clientID: "cm_native_spoonjoy",
            exchangeResponse: tokenResponse(accessToken: "sj_access_initial", refreshToken: "ort_refresh_initial", expiresIn: 300),
            refreshResponse: tokenResponse(accessToken: "sj_access_rotated", refreshToken: "ort_refresh_rotated", expiresIn: 600)
        )
        let repository = NativeAuthSessionRepository(
            vault: vault,
            clientName: "Spoonjoy Apple",
            redirectURI: URL(string: "https://spoonjoy.app/oauth/callback")!,
            scope: NativeAuthSession.defaultScope,
            registerClient: network.registerClient,
            exchangeCode: network.exchangeCode,
            refresh: network.refresh,
            revoke: network.revoke,
            now: { now }
        )

        #expect(try await repository.restoreState() == .signedOut)

        let state = try #require(OAuthState(rawValue: "state_123"))
        let randomVerifierA = OAuthPKCE.randomVerifier()
        let randomVerifierB = OAuthPKCE.randomVerifier()
        #expect(OAuthPKCE.isValidVerifier(randomVerifierA))
        #expect(OAuthPKCE.isValidVerifier(randomVerifierB))
        #expect(randomVerifierA != randomVerifierB)
        let start = try await repository.startSignIn(state: state, codeChallenge: "code_challenge_123")
        #expect(start.clientID == "cm_native_spoonjoy")
        #expect(start.redirectURI == URL(string: "https://spoonjoy.app/oauth/callback")!)
        #expect(start.authorizationURL.path == "/oauth/authorize")
        #expect(start.authorizationURL.query?.contains("client_id=cm_native_spoonjoy") == true)
        #expect(try await vault.loadClientID() == "cm_native_spoonjoy")

        let session = try await repository.handleOAuthCallback(
            URL(string: "https://spoonjoy.app/oauth/callback?code=oac_code&state=state_123")!,
            expectedState: state,
            codeVerifier: "pkce_verifier"
        )
        #expect(session.accessToken == "sj_access_initial")
        #expect(session.refreshToken == "ort_refresh_initial")
        #expect(try await vault.loadSession() == session)
        #expect(try await repository.restoreState() == .authenticated(session))
        #expect(await network.exchangeRequests == [
            CodeExchangeRequest(clientID: "cm_native_spoonjoy", redirectURI: "https://spoonjoy.app/oauth/callback", code: "oac_code", codeVerifier: "pkce_verifier")
        ])

        let expired = try AuthSession(
            clientID: "cm_native_spoonjoy",
            accessToken: "sj_access_expired",
            refreshToken: "ort_refresh_initial",
            tokenType: "Bearer",
            expiresAt: now.addingTimeInterval(-1),
            scope: NativeAuthSession.defaultScope
        )
        try await vault.saveSession(expired)
        #expect(try await repository.restoreState() == .refreshRequired(expired))

        let valid = try await repository.validSession()
        #expect(valid.accessToken == "sj_access_rotated")
        #expect(valid.refreshToken == "ort_refresh_rotated")
        #expect(try await vault.loadSession() == valid)
        #expect(await network.refreshRequests == [
            RefreshRequest(clientID: "cm_native_spoonjoy", refreshToken: "ort_refresh_initial")
        ])

        try await repository.revokeAndLogout()
        #expect(try await repository.restoreState() == .signedOut)
        #expect(try await vault.loadSession() == nil)
        #expect(try await vault.loadClientID() == nil)
        #expect(await network.revokeRequests == [
            RevokeRequest(refreshToken: "ort_refresh_rotated", clientID: "cm_native_spoonjoy")
        ])
    }

    @Test("repository rejects callback state mismatch missing code and wrong callback route")
    func repositoryRejectsCallbackStateMismatchMissingCodeAndWrongCallbackRoute() async throws {
        let vault = InMemoryTokenVault()
        try await vault.saveClientID("cm_native_spoonjoy")
        let network = AuthNetworkSpy(
            clientID: "cm_native_spoonjoy",
            exchangeResponse: tokenResponse(accessToken: "sj_access", refreshToken: "ort_refresh", expiresIn: 300),
            refreshResponse: tokenResponse(accessToken: "sj_access_rotated", refreshToken: "ort_refresh_rotated", expiresIn: 600)
        )
        let repository = NativeAuthSessionRepository(
            vault: vault,
            clientName: "Spoonjoy Apple",
            redirectURI: URL(string: "https://spoonjoy.app/oauth/callback")!,
            scope: NativeAuthSession.defaultScope,
            registerClient: network.registerClient,
            exchangeCode: network.exchangeCode,
            refresh: network.refresh,
            revoke: network.revoke,
            now: { now }
        )
        let expected = try #require(OAuthState(rawValue: "state_123"))

        #expect(
            try await throwsNativeAuthSessionError {
                _ = try await repository.handleOAuthCallback(
                URL(string: "https://spoonjoy.app/oauth/callback?code=oac_code&state=state_other")!,
                expectedState: expected,
                codeVerifier: "pkce_verifier"
                )
            }
        )
        #expect(
            try await throwsNativeAuthSessionError {
                _ = try await repository.handleOAuthCallback(
                URL(string: "https://spoonjoy.app/oauth/callback?state=state_123")!,
                expectedState: expected,
                codeVerifier: "pkce_verifier"
                )
            }
        )
        #expect(
            try await throwsOAuthRedirectValidationError {
                _ = try await repository.handleOAuthCallback(
                URL(string: "spoonjoy://oauth/callback?code=oac_code&state=state_123")!,
                expectedState: expected,
                codeVerifier: "pkce_verifier"
                )
            }
        )
        #expect(
            try await throwsOAuthRedirectValidationError {
                _ = try await repository.handleOAuthCallback(
                URL(string: "https://spoonjoy.app/not-oauth?code=oac_code&state=state_123")!,
                expectedState: expected,
                codeVerifier: "pkce_verifier"
                )
            }
        )
        #expect(
            try await throwsNativeAuthSessionError {
                _ = try await repository.handleOAuthCallback(
                URL(string: "http://localhost/oauth/callback?code=oac_code&state=state_123")!,
                expectedState: expected,
                codeVerifier: "pkce_verifier"
                )
            }
        )
        #expect(
            try await throwsNativeAuthSessionError {
                _ = try await repository.handleOAuthCallback(
                URL(string: "https://spoonjoy.app:444/oauth/callback?code=oac_code&state=state_123")!,
                expectedState: expected,
                codeVerifier: "pkce_verifier"
                )
            }
        )
        #expect(await network.exchangeRequests.isEmpty)
    }
}

private actor AuthNetworkSpy {
    let clientID: String
    let exchangeResponse: OAuthTokenResponse
    let refreshResponse: OAuthTokenResponse
    private(set) var exchangeRequests: [CodeExchangeRequest] = []
    private(set) var refreshRequests: [RefreshRequest] = []
    private(set) var revokeRequests: [RevokeRequest] = []

    init(clientID: String, exchangeResponse: OAuthTokenResponse, refreshResponse: OAuthTokenResponse) {
        self.clientID = clientID
        self.exchangeResponse = exchangeResponse
        self.refreshResponse = refreshResponse
    }

    func registerClient(clientName: String, redirectURI: URL) async throws -> String {
        #expect(clientName == "Spoonjoy Apple")
        #expect(redirectURI.absoluteString == "https://spoonjoy.app/oauth/callback")
        return clientID
    }

    func exchangeCode(clientID: String, redirectURI: URL, code: String, codeVerifier: String) async throws -> OAuthTokenResponse {
        exchangeRequests.append(
            CodeExchangeRequest(
                clientID: clientID,
                redirectURI: redirectURI.absoluteString,
                code: code,
                codeVerifier: codeVerifier
            )
        )
        return exchangeResponse
    }

    func refresh(clientID: String, refreshToken: String) async throws -> OAuthTokenResponse {
        refreshRequests.append(RefreshRequest(clientID: clientID, refreshToken: refreshToken))
        return refreshResponse
    }

    func revoke(refreshToken: String, clientID: String) async throws {
        revokeRequests.append(RevokeRequest(refreshToken: refreshToken, clientID: clientID))
    }
}

private struct CodeExchangeRequest: Equatable {
    let clientID: String
    let redirectURI: String
    let code: String
    let codeVerifier: String
}

private struct RefreshRequest: Equatable {
    let clientID: String
    let refreshToken: String
}

private struct RevokeRequest: Equatable {
    let refreshToken: String
    let clientID: String
}

private func tokenResponse(accessToken: String, refreshToken: String, expiresIn: Int) -> OAuthTokenResponse {
    let data = Data(
        #"""
        {
          "access_token": "\#(accessToken)",
          "refresh_token": "\#(refreshToken)",
          "token_type": "Bearer",
          "expires_in": \#(expiresIn),
          "scope": "\#(NativeAuthSession.defaultScope)"
        }
        """#.utf8
    )
    return try! JSONDecoder().decode(OAuthTokenResponse.self, from: data)
}

private func throwsNativeAuthSessionError(_ operation: () async throws -> Void) async throws -> Bool {
    do {
        try await operation()
        return false
    } catch is NativeAuthSessionError {
        return true
    }
}

private func throwsOAuthRedirectValidationError(_ operation: () async throws -> Void) async throws -> Bool {
    do {
        try await operation()
        return false
    } catch is OAuthRedirectValidationError {
        return true
    }
}
