import Foundation
import os
import Testing
@testable import SpoonjoyCore

@Suite("Siri request account binding")
struct NativeIntentAccountContextTests {
    private static let now = Date(timeIntervalSince1970: 1_800_000_000)
    private static let baseURL = URL(string: "https://spoonjoy.app")!

    private static func session(
        accountID: String,
        access: String,
        refresh: String
    ) throws -> AuthSession {
        try AuthSession(
            clientID: "cm_intent_test",
            accessToken: access,
            refreshToken: refresh,
            tokenType: "Bearer",
            expiresAt: now.addingTimeInterval(3_600),
            scope: NativeAuthSession.defaultScope,
            accountID: accountID
        )
    }

    private static func profileMutation(_ id: String) -> NativeQueuedMutation {
        .profileDisplayUpdate(
            email: "\(id)@example.com",
            username: id,
            clientMutationID: "cm_\(id)",
            createdAt: "2026-12-30T10:00:00Z"
        )
    }

    private static func notificationMutation(_ id: String) -> NativeQueuedMutation {
        .notificationPreferenceUpdate(
            notifySpoonOnMyRecipe: true,
            notifyForkOfMyRecipe: false,
            notifyCookbookSaveOfMine: true,
            notifyFellowChefOriginCook: false,
            clientMutationID: "cm_\(id)",
            createdAt: "2026-12-30T10:00:00Z"
        )
    }

    private static func request(for kind: String) throws -> APIRequestBuilder {
        if kind == "profile" {
            return try PrivateAccountRequests.updateProfile(
                email: "cook@example.com",
                username: "cook",
                clientMutationID: "cm_intent_request"
            )
        }
        return APIRequestBuilder(
            method: .patch,
            pathComponents: ["api", "v1", "me", "notification-preferences"],
            queryItems: [],
            body: Data("{}".utf8),
            defaultAuthorization: .includeBearerToken
        )
    }

    /// Renews a refused request the way the intents do: from whichever session the vault holds by then.
    private struct VaultRefresher: APIAuthenticationRefresher {
        let coordinator: RefreshCoordinator

        func refreshedConfiguration(after _: APIError, configuration: APIClientConfiguration) async throws -> APIClientConfiguration {
            try configuration.renewed(by: await coordinator.sessionAfterRejecting(accessToken: configuration.bearerToken, at: now))
        }
    }

    private static func coordinator(_ vault: any TokenVault) -> RefreshCoordinator {
        RefreshCoordinator(vault: vault, refresh: { _, _ in throw URLError(.badServerResponse) })
    }

    private static func store(for context: NativeIntentAccountContext) -> InMemoryNativeSyncStore {
        InMemoryNativeSyncStore(
            accountID: context.accountID,
            environment: context.environment,
            checkpoint: nil,
            queue: NativeMutationQueue()
        )
    }

    private static func tokens(_ requests: [URLRequest]) -> [String] {
        requests.compactMap { $0.value(forHTTPHeaderField: "Authorization") }
            .compactMap { $0.split(separator: " ").last.map(String.init) }
    }

    @Test("a held change is never sent as, or queued for, whoever signed in meanwhile", arguments: ["profile", "notification-preferences"])
    func heldChangesStayWithTheirCook(kind: String) async throws {
        let cookA = try Self.session(accountID: "cook_a", access: "access_a", refresh: "refresh_a")
        let cookB = try Self.session(accountID: "cook_b", access: "access_b", refresh: "refresh_b")
        let context = try #require(NativeIntentAccountContext(accountID: cookA.accountID, environment: .production))
        let fallback = kind == "profile" ? Self.profileMutation("cook_a") : Self.notificationMutation("cook_a")
        let cookBMutation = Self.profileMutation("cook_b")

        for failure in [HeldIntentResponse.unauthorized, .offline] {
            for next in [cookB, nil] {
                let vault = InMemoryTokenVault()
                try await vault.saveSession(cookA)
                let store = Self.store(for: context)
                let gate = HeldIntentURLSession(responses: [failure])
                let transport = URLSessionAPITransport(session: gate, authenticationRefresher: VaultRefresher(coordinator: Self.coordinator(vault)))
                let task = Task {
                    try await context.send(
                        try Self.request(for: kind),
                        using: transport,
                        configuration: { try context.configuration(baseURL: Self.baseURL, for: cookA) },
                        decode: JSONValue.self,
                        to: store,
                        signedInTo: vault,
                        offlineFallbackMutation: fallback
                    ) == nil
                }

                await gate.waitUntilStarted()
                if let next {
                    try await vault.saveSession(next)
                    try await store.appendMutations([cookBMutation], accountID: next.accountID, environment: context.environment)
                } else {
                    try await vault.clearSession()
                }
                await gate.release()

                // A 401 proves the server did nothing. A lost connection leaves that open.
                if failure == .unauthorized {
                    await #expect(throws: TokenRefreshError.missingSession) { try await task.value }
                } else {
                    await #expect(throws: NativeIntentAccountError.accountChangedAfterSending) { try await task.value }
                }
                #expect(Self.tokens(await gate.requests()) == ["access_a"])
                // Still serving the next cook: switching back would clear what the store holds for them.
                let snapshot = await store.loadSnapshot()
                #expect(snapshot.accountID == (next ?? cookA).accountID)
                #expect(snapshot.queue.mutations == (next == nil ? [] : [cookBMutation]))
                #expect(snapshot.parkedQueues.flatMap(\.queue.mutations).isEmpty)
            }
        }
    }

    @Test("with no connection, a cook who is still signed in has the change queued")
    func offlineChangeWaitsForItsCook() async throws {
        let cook = try Self.session(accountID: "cook_a", access: "access_a", refresh: "refresh_a")
        let context = try #require(NativeIntentAccountContext(accountID: cook.accountID, environment: .production))
        let vault = InMemoryTokenVault()
        try await vault.saveSession(cook)
        let store = Self.store(for: context)
        let gate = HeldIntentURLSession(responses: [.offline])
        await gate.release()

        let answer = try await context.send(
            try Self.request(for: "profile"),
            using: URLSessionAPITransport(session: gate, authenticationRefresher: VaultRefresher(coordinator: Self.coordinator(vault))),
            configuration: { try context.configuration(baseURL: Self.baseURL, for: cook) },
            decode: JSONValue.self,
            to: store,
            signedInTo: vault,
            offlineFallbackMutation: Self.profileMutation("cook_a")
        )

        #expect(answer == nil)
        #expect(try await store.loadQueue().mutations == [Self.profileMutation("cook_a")])
    }

    @Test("a change waits for its cook when renewing the sign-in is what finds no connection")
    func offlineRenewalQueuesTheChange() async throws {
        let cook = try Self.session(accountID: "cook_a", access: "access_a", refresh: "refresh_a")
        let cookB = try Self.session(accountID: "cook_b", access: "access_b", refresh: "refresh_b")
        let context = try #require(NativeIntentAccountContext(accountID: cook.accountID, environment: .production))
        let offline = APITransportError(
            kind: .offline, requestID: nil, statusCode: nil, apiError: nil, retryDecision: .retrySameRequest(afterSeconds: 1)
        )
        for next in [cook, cookB] {
            let vault = InMemoryTokenVault()
            try await vault.saveSession(cook)
            let store = Self.store(for: context)
            let gate = HeldIntentURLSession(responses: [])
            await gate.release()
            func wasQueued() async throws -> Bool {
                try await context.send(
                    try Self.request(for: "profile"),
                    using: URLSessionAPITransport(session: gate),
                    configuration: {
                        try await vault.saveSession(next)
                        throw offline
                    },
                    decode: JSONValue.self,
                    to: store,
                    signedInTo: vault,
                    offlineFallbackMutation: Self.profileMutation("cook_a")
                ) == nil
            }

            if next == cook {
                #expect(try await wasQueued())
                #expect(try await store.loadQueue().mutations == [Self.profileMutation("cook_a")])
            } else {
                // Nothing was sent, so it is certain that nothing was done.
                await #expect(throws: TokenRefreshError.missingSession) { try await wasQueued() }
                #expect(try await store.loadQueue().mutations.isEmpty)
            }
            #expect(await gate.requests().isEmpty)
        }
    }

    @Test("a request is never sent with another cook's sign-in")
    func anotherCooksSignInSendsNothing() async throws {
        let cookB = try Self.session(accountID: "cook_b", access: "access_b", refresh: "refresh_b")
        let context = try #require(NativeIntentAccountContext(accountID: "cook_a", environment: .production))
        let vault = InMemoryTokenVault()
        try await vault.saveSession(cookB)
        let store = Self.store(for: context)
        let gate = HeldIntentURLSession(responses: [.success])
        await gate.release()

        await #expect(throws: TokenRefreshError.missingSession) {
            _ = try await context.send(
                try Self.request(for: "profile"),
                using: URLSessionAPITransport(session: gate),
                configuration: { APIClientConfiguration(baseURL: Self.baseURL, session: cookB) },
                decode: JSONValue.self,
                to: store,
                signedInTo: vault,
                offlineFallbackMutation: Self.profileMutation("cook_a")
            )
        }
        #expect(await gate.requests().isEmpty)
        #expect(try await store.loadQueue().mutations.isEmpty)
    }

    @Test("with no connection, a request that can't wait fails as offline and queues nothing")
    func offlineRequestThatCannotWaitFails() async throws {
        let cook = try Self.session(accountID: "cook_a", access: "access_a", refresh: "refresh_a")
        let context = try #require(NativeIntentAccountContext(accountID: cook.accountID, environment: .production))
        let vault = InMemoryTokenVault()
        try await vault.saveSession(cook)
        let store = Self.store(for: context)
        let gate = HeldIntentURLSession(responses: [.offline])
        await gate.release()

        let error = await #expect(throws: APITransportError.self) {
            _ = try await context.send(
                try Self.request(for: "profile"),
                using: URLSessionAPITransport(session: gate),
                configuration: { try context.configuration(baseURL: Self.baseURL, for: cook) },
                decode: JSONValue.self,
                to: store,
                signedInTo: vault
            )
        }
        #expect(error?.isOffline == true)
        #expect(Self.tokens(await gate.requests()) == ["access_a"])
        #expect(try await store.loadQueue().mutations.isEmpty)
    }

    @Test("a sign-in landing between the check and the queue keeps the store with the next cook")
    func queueingNeverSwitchesTheStoreBack() async throws {
        let cook = try Self.session(accountID: "cook_a", access: "access_a", refresh: "refresh_a")
        let context = try #require(NativeIntentAccountContext(accountID: cook.accountID, environment: .production))
        let theirs = Self.profileMutation("cook_b")
        let store = Self.store(for: context)
        let vault = SignInAfterReadVault(session: cook) {
            _ = try? await store.appendMutations([theirs], accountID: "cook_b", environment: .production)
        }

        await #expect(throws: TokenRefreshError.missingSession) {
            try await context.append(Self.profileMutation("cook_a"), to: store, signedInTo: vault)
        }
        let snapshot = await store.loadSnapshot()
        #expect(snapshot.accountID == "cook_b")
        #expect(snapshot.queue.mutations == [theirs])
        #expect(snapshot.parkedQueues.isEmpty)
    }

    @Test("a cook who has just signed in can queue before the store serves them")
    func firstChangeAfterSignInIsQueued() async throws {
        let cook = try Self.session(accountID: "cook_a", access: "access_a", refresh: "refresh_a")
        let context = try #require(NativeIntentAccountContext(accountID: cook.accountID, environment: .production))
        let vault = InMemoryTokenVault()
        try await vault.saveSession(cook)
        let store = InMemoryNativeSyncStore(
            accountID: "cook_b", environment: .production, checkpoint: nil, queue: NativeMutationQueue()
        )

        try await context.append(Self.profileMutation("cook_a"), to: store, signedInTo: vault)

        let snapshot = await store.loadSnapshot()
        #expect(snapshot.accountID == "cook_a")
        #expect(snapshot.queue.mutations == [Self.profileMutation("cook_a")])
    }

    @Test("the same cook's renewed session retries the held request")
    func renewedTokenStaysWithCook() async throws {
        let original = try Self.session(accountID: "cook_a", access: "access_a", refresh: "refresh_a")
        let context = try #require(NativeIntentAccountContext(accountID: original.accountID, environment: .production))
        let vault = InMemoryTokenVault()
        try await vault.saveSession(original)
        let gate = HeldIntentURLSession(responses: [.unauthorized, .success])
        let transport = URLSessionAPITransport(session: gate, authenticationRefresher: VaultRefresher(coordinator: Self.coordinator(vault)))
        let store = Self.store(for: context)
        let task = Task {
            try await context.send(
                try Self.request(for: "profile"),
                using: transport,
                configuration: { try context.configuration(baseURL: Self.baseURL, for: original) },
                decode: JSONValue.self,
                to: store,
                signedInTo: vault
            ) != nil
        }
        await gate.waitUntilStarted()
        try await vault.saveSession(try Self.session(accountID: "cook_a", access: "access_a_renewed", refresh: "refresh_a_renewed"))
        await gate.release()

        #expect(try await task.value)
        #expect(Self.tokens(await gate.requests()) == ["access_a", "access_a_renewed"])
    }

    @Test("only the cook who asked can start the request")
    func contextRejectsMissingAndDifferentCook() async throws {
        let context = try #require(NativeIntentAccountContext(accountID: "cook_a", environment: .production))
        let cookB = try Self.session(accountID: "cook_b", access: "access_b", refresh: "refresh_b")
        let vault = InMemoryTokenVault()

        #expect(NativeIntentAccountContext(accountID: nil, environment: .production) == nil)
        #expect(throws: TokenRefreshError.missingSession) {
            try context.configuration(baseURL: Self.baseURL, for: cookB)
        }
        await #expect(throws: TokenRefreshError.missingSession) { try await context.requireSignedIn(in: vault) }
        try await vault.saveSession(cookB)
        await #expect(throws: TokenRefreshError.missingSession) { try await context.requireSignedIn(in: vault) }
        #expect(await context.isSignedIn(in: vault) == false)
    }

    @Test("a refresh finishing after sign-out or another sign-in cannot restore the old session")
    func refreshCannotReplaceSignedOutOrChangedCook() async throws {
        for replacement in [try Self.session(accountID: "cook_b", access: "access_b", refresh: "refresh_b"), nil] {
            let vault = InMemoryTokenVault()
            let original = try Self.session(accountID: "cook_a", access: "access_a", refresh: "refresh_a")
            try await vault.saveSession(original)
            let held = HeldIntentRefresh(response: OAuthTokenResponse(
                accessToken: "access_a_new",
                refreshToken: "refresh_a_new",
                tokenType: "Bearer",
                expiresIn: 3_600,
                scope: NativeAuthSession.defaultScope
            ))
            let refresher = VaultRefresher(coordinator: RefreshCoordinator(vault: vault, refresh: { clientID, refreshToken in
                try await held.refresh(clientID: clientID, refreshToken: refreshToken)
            }, refreshLock: RefreshLock()))
            let task = Task {
                try await refresher.refreshedConfiguration(
                    after: APIError(requestID: "req_401", code: "unauthorized", message: "Sign in again.", status: 401),
                    configuration: APIClientConfiguration(baseURL: Self.baseURL, session: original)
                )
            }

            await held.waitUntilStarted()
            if let replacement {
                try await vault.saveSession(replacement)
            } else {
                try await vault.clearSession()
            }
            await held.release()

            await #expect(throws: TokenRefreshError.missingSession) { try await task.value }
            #expect(try await vault.loadSession() == replacement)
            #expect(await held.refreshTokens == ["refresh_a"])
        }
    }

    @Test("signing out through Siri ends a session renewed meanwhile, and leaves the next cook signed in")
    func signOutEndsOnlyItsCook() async throws {
        let context = try #require(NativeIntentAccountContext(accountID: "cook_a", environment: .production))
        let original = try Self.session(accountID: "cook_a", access: "access_a", refresh: "refresh_a")
        let renewed = try Self.session(accountID: "cook_a", access: "access_a_renewed", refresh: "refresh_a_renewed")
        let cookB = try Self.session(accountID: "cook_b", access: "access_b", refresh: "refresh_b")
        let vault = InMemoryTokenVault()

        let coordinator = Self.signOutCoordinator(vault)
        try await vault.saveSession(original)
        try await vault.saveClientID("client_a")
        let revoked = OSAllocatedUnfairLock(initialState: [String]())
        try await context.signOut(using: coordinator) { session in
            revoked.withLock { $0.append(session.refreshToken) }
            if session == original {
                try? await vault.saveSession(renewed)
            }
        }
        #expect(revoked.withLock { $0 } == ["refresh_a", "refresh_a_renewed"])
        #expect(try await vault.loadSession() == nil)
        #expect(try await vault.loadClientID() == nil)

        try await vault.saveSession(original)
        await #expect(throws: NativeIntentAccountError.accountChangedAfterSending) {
            try await context.signOut(using: coordinator) { _ in try? await vault.saveSession(cookB) }
        }
        #expect(try await vault.loadSession() == cookB)
        await #expect(throws: TokenRefreshError.missingSession) {
            try await context.signOut(using: coordinator) { _ in Issue.record("revoked the next cook's session") }
        }
        #expect(try await vault.loadSession() == cookB)
    }

    @Test("signing out through Siri is done when the app signs the cook out meanwhile")
    func signOutEndsWhenTheSessionIsAlreadyGone() async throws {
        let context = try #require(NativeIntentAccountContext(accountID: "cook_a", environment: .production))
        let vault = InMemoryTokenVault()
        try await vault.saveSession(try Self.session(accountID: "cook_a", access: "access_a", refresh: "refresh_a"))
        let revoked = OSAllocatedUnfairLock(initialState: [String]())

        try await context.signOut(using: Self.signOutCoordinator(vault)) { session in
            revoked.withLock { $0.append(session.refreshToken) }
            try? await vault.clearSession()
        }

        #expect(revoked.withLock { $0 } == ["refresh_a"])
        #expect(try await vault.loadSession() == nil)
    }

    @Test("signing out through Siri stops, and leaves what is stored, once another server is chosen")
    func signOutLeavesAnotherServerAlone() async throws {
        let context = try #require(NativeIntentAccountContext(accountID: "cook_a", environment: .production))
        let session = try Self.session(accountID: "cook_a", access: "access_a", refresh: "refresh_a")
        let vault = InMemoryTokenVault()
        try await vault.saveSession(session)
        try await vault.saveClientID("client_new_server")
        let isChosen = OSAllocatedUnfairLock(initialState: true)
        let revokes = OSAllocatedUnfairLock(initialState: 0)

        try await context.signOut(using: Self.signOutCoordinator(vault, isChosenServer: { isChosen.withLock { $0 } })) { _ in
            revokes.withLock { $0 += 1 }
            isChosen.withLock { $0 = false }
        }

        #expect(revokes.withLock { $0 } == 1)
        #expect(try await vault.loadSession() == session)
        #expect(try await vault.loadClientID() == "client_new_server")
    }

    private static func signOutCoordinator(
        _ vault: any TokenVault,
        isChosenServer: @escaping @Sendable () -> Bool = { true }
    ) -> RefreshCoordinator {
        RefreshCoordinator(
            vault: vault,
            refresh: { _, _ in throw TokenRefreshError.missingSession },
            isChosenServer: isChosenServer
        )
    }
}

/// Answers who is signed in, then lets someone else in before the caller acts on it.
private actor SignInAfterReadVault: TokenVault {
    private let session: AuthSession
    private let afterRead: @Sendable () async -> Void

    init(session: AuthSession, afterRead: @escaping @Sendable () async -> Void) {
        self.session = session
        self.afterRead = afterRead
    }

    func loadSession() async throws -> AuthSession? {
        await afterRead()
        return session
    }

    func loadClientID() async throws -> String? { nil }
    func saveClientID(_: String) async throws {}
    func clearClientID() async throws {}
    func saveSession(_: AuthSession) async throws {}
    func replaceSession(withRefreshToken _: String, by _: AuthSession) async throws -> Bool { false }
    func clearSession() async throws {}
    func clearSession(withRefreshToken _: String) async throws -> Bool { false }
}

private enum HeldIntentResponse: Equatable {
    case unauthorized
    case offline
    case success
}

private actor HeldIntentURLSession: URLSessionPerforming {
    private var responses: [HeldIntentResponse]
    private var recordedRequests: [URLRequest] = []
    private var hasStarted = false
    private var isReleased = false
    private var startWaiters: [CheckedContinuation<Void, Never>] = []
    private var releaseWaiters: [CheckedContinuation<Void, Never>] = []

    init(responses: [HeldIntentResponse]) {
        self.responses = responses
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        recordedRequests.append(request)
        hasStarted = true
        startWaiters.forEach { $0.resume() }
        startWaiters = []
        if !isReleased {
            await withCheckedContinuation { releaseWaiters.append($0) }
        }
        guard !responses.isEmpty else {
            throw URLError(.badServerResponse)
        }
        switch responses.removeFirst() {
        case .unauthorized:
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 401,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"]
            )!
            let body = Data("""
            {"ok":false,"requestId":"req_intent_401","error":{"code":"unauthorized","message":"Sign in again.","status":401}}
            """.utf8)
            return (body, response)
        case .offline:
            throw URLError(.networkConnectionLost)
        case .success:
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: 200,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"]
            )!
            return (Data(#"{"ok":true,"requestId":"req_intent_ok","data":null}"#.utf8), response)
        }
    }

    func waitUntilStarted() async {
        if hasStarted {
            return
        }
        await withCheckedContinuation { startWaiters.append($0) }
    }

    func release() {
        isReleased = true
        releaseWaiters.forEach { $0.resume() }
        releaseWaiters = []
    }

    func requests() -> [URLRequest] {
        recordedRequests
    }
}

private actor HeldIntentRefresh {
    let response: OAuthTokenResponse
    private(set) var refreshTokens: [String] = []
    private var hasStarted = false
    private var isReleased = false
    private var startWaiters: [CheckedContinuation<Void, Never>] = []
    private var releaseWaiters: [CheckedContinuation<Void, Never>] = []

    init(response: OAuthTokenResponse) {
        self.response = response
    }

    func refresh(clientID _: String, refreshToken: String) async throws -> OAuthTokenResponse {
        refreshTokens.append(refreshToken)
        hasStarted = true
        startWaiters.forEach { $0.resume() }
        startWaiters = []
        if !isReleased {
            await withCheckedContinuation { releaseWaiters.append($0) }
        }
        return response
    }

    func waitUntilStarted() async {
        if hasStarted {
            return
        }
        await withCheckedContinuation { startWaiters.append($0) }
    }

    func release() {
        isReleased = true
        releaseWaiters.forEach { $0.resume() }
        releaseWaiters = []
    }
}
