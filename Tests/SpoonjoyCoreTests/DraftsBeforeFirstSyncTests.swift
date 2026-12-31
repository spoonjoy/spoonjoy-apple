import Foundation
import Testing
@testable import SpoonjoyCore

/// Work started after signing in, before a sync has told the app which account it is.
@Suite("Drafts and cooks started before the first sync", .timeLimit(.minutes(2)))
@MainActor
struct DraftsBeforeFirstSyncTests {
    private nonisolated static let now = Date(timeIntervalSince1970: 1_780_010_000)

    struct WaitedTooLong: Error {}

    /// Waits for something another task does. It gives up with a clear message, because the time limit alone can't end a
    /// wait inside the app's own sync, which outlives the test's cancellation.
    static func wait(
        for what: Comment, isolation: isolated (any Actor)? = #isolation, sourceLocation: SourceLocation = #_sourceLocation,
        until isDone: () async throws -> Bool
    ) async throws {
        let deadline = ContinuousClock.now + .seconds(20)
        while try await !isDone() {
            try Task.checkCancellation()
            guard ContinuousClock.now < deadline else {
                Issue.record("Waited too long for \(what)", sourceLocation: sourceLocation)
                throw WaitedTooLong()
            }
            await Task.yield()
        }
    }

    /// The server as this phone meets it: which account the session belongs to, or the error every sync gets.
    actor Server {
        var account = "chef_ari"
        var failure: (any Error)?
        /// How many more syncs work before the connection goes. Nil keeps it.
        var syncsLeft: Int?

        /// Every change taken, and the account it was taken as.
        private(set) var sent: [String] = []

        /// What happens while the server refuses the next request's token, before the app asks for a new one.
        private var duringRefusal: (@Sendable () async throws -> Void)?

        func record(_ mutation: NativeQueuedMutation, token: String?) {
            sent.append("\(Self.account(of: token)): \(mutation.clientMutationID)")
            if let request = try? mutation.requestBuilder() { make(request, token: token) }
            if mutation.queueableKind == .coverUpload, let recipeID = mutation.recipeID { photoRecipes.append(recipeID) }
        }

        /// Every change made, and the account it was made as. Asked for again under the same ID, it is made only once.
        private(set) var made: [String] = []
        /// Changes asked for again with a different request, which the server turns down.
        private(set) var clashes: [String] = []

        private struct Asked: Equatable {
            let method: APIRequestMethod
            let path: [String]
            let body: JSONValue
        }

        private var asked: [String: Asked] = [:]

        /// Takes a request that makes a change, however it was sent. Reads have no change ID.
        func make(_ request: APIRequestBuilder, token: String?) {
            guard let body = request.body.flatMap({ try? JSONDecoder().decode(JSONValue.self, from: $0) }),
                  case .object(let fields) = body, case .string(let id)? = fields["clientMutationId"]
            else {
                return
            }
            let change = "\(Self.account(of: token)): \(id)"
            let now = Asked(method: request.method, path: request.pathComponents, body: body)
            if let before = asked[change] {
                if before != now { clashes.append(change) }
            } else {
                asked[change] = now
                made.append(change)
            }
        }

        private var environment = NativeCacheEnvironment.production

        /// The app talks to another server from now on.
        func move(to environment: NativeCacheEnvironment) {
            self.environment = environment
        }

        /// The recipes whose cover photos were taken.
        private(set) var photoRecipes: [String] = []

        private var refresh: (@Sendable () async throws -> Void)?

        /// What happens while the server has the next request for a new token. It always fails.
        func whileRefreshing(_ action: @escaping @Sendable () async throws -> Void) {
            refresh = action
        }

        private(set) var isRefreshing = false

        func refreshToken() async throws -> OAuthTokenResponse {
            isRefreshing = true
            let action = refresh
            refresh = nil
            try await action?()
            if hasEndedTheSession { throw TokenRefreshError.sessionExpired }
            throw NativeAuthSessionError.missingAuthorizationCode
        }

        private var hasEndedTheSession = false

        /// From now on no request for a new token is granted, because the session has run out.
        func endTheSession() { hasEndedTheSession = true }

        private var deviceStop: (@Sendable () async throws -> Void)?
        private(set) var isStoppingDevice = false

        /// What happens while the server is told to send this device no more notifications, the first step of signing out.
        func whileStoppingDevice(_ action: @escaping @Sendable () async throws -> Void) {
            deviceStop = action
        }

        func stopDevice() async throws {
            isStoppingDevice = true
            try await deviceStop?()
        }

        private var revoke: (@Sendable () async throws -> Void)?
        private(set) var isRevoking = false

        /// What happens while the server ends the session of the next person who signs out.
        func whileRevoking(_ action: @escaping @Sendable () async throws -> Void) {
            revoke = action
        }

        func revokeToken() async throws {
            isRevoking = true
            let action = revoke
            revoke = nil
            try await action?()
        }

        /// Whether it waits for a change to be sent, or takes the sync's first read.
        private var refusesAChange = false

        func refuse(aChange: Bool, while action: @escaping @Sendable () async throws -> Void) {
            refusesAChange = aChange
            duringRefusal = action
        }

        func takeRefusal(ofAChange: Bool) -> (@Sendable () async throws -> Void)? {
            guard ofAChange == refusesAChange else {
                return nil
            }
            defer { duringRefusal = nil }
            return duringRefusal
        }

        /// Tokens the server takes no more, because their owner signed out.
        private var endedTokens = Set<String?>()

        func end(token: String?) {
            endedTokens.insert(token)
        }

        func refuses(_ token: String?) -> Bool {
            endedTokens.contains(token)
        }

        /// Every request the app sent by itself, outside a sync, and the account it was taken as.
        private(set) var sentDirectly: [String] = []

        private var directAnswer: Data?
        private var whileAnsweringDirectly: (@Sendable () async throws -> Void)?

        /// What happens while the server has the next request sent outside a sync. With no answer, it times out.
        func answerNextDirect(with answer: Data?, after action: @escaping @Sendable () async throws -> Void) {
            directAnswer = answer
            whileAnsweringDirectly = action
        }

        func answerDirect(token: String?) async throws -> Data {
            sentDirectly.append(Self.account(of: token))
            let answer = directAnswer
            let action = whileAnsweringDirectly
            directAnswer = nil
            whileAnsweringDirectly = nil
            try await action?()
            guard let answer else {
                throw APITransportError(kind: .offline, requestID: nil, statusCode: nil, apiError: nil, retryDecision: .retrySameRequest(afterSeconds: nil), urlErrorCode: URLError.Code.timedOut.rawValue)
            }
            return answer
        }

        private var afterNextAnswer: (@Sendable () async throws -> Void)?

        /// What happens once the next sync has its answer, before the app has used it.
        func afterNextAnswer(_ action: @escaping @Sendable () async throws -> Void) {
            afterNextAnswer = action
        }

        func takeAfterNextAnswer() -> (@Sendable () async throws -> Void)? {
            defer { afterNextAnswer = nil }
            return afterNextAnswer
        }

        private var afterNextChange: (@Sendable () async throws -> Void)?

        /// What happens once a sync has sent the next change, before the app has used the answer.
        func afterNextChange(_ action: @escaping @Sendable () async throws -> Void) {
            afterNextChange = action
        }

        func takeAfterNextChange() -> (@Sendable () async throws -> Void)? {
            defer { afterNextChange = nil }
            return afterNextChange
        }

        /// What the server says to every change a sync sends. Nil takes them.
        private(set) var answerToChanges: NativeSyncMutationResult?

        func answerChanges(with answer: NativeSyncMutationResult?) {
            answerToChanges = answer
        }

        private var signIns = 0

        /// The tokens of whoever signs in now. They name the account, as the server alone can tell.
        func tokens() -> OAuthTokenResponse {
            let account = account.trimmingCharacters(in: .whitespaces)
            signIns += 1
            return OAuthTokenResponse(accessToken: "sj_\(signIns)_\(account)", refreshToken: "refresh_\(signIns)_\(account)", tokenType: "Bearer", expiresIn: 3_600, scope: NativeAuthSession.defaultScope)
        }

        static func account(of token: String?) -> String {
            token?.split(separator: "_", maxSplits: 2).last.map(String.init) ?? "nobody"
        }

        func answer(for account: String, syncs: Int? = nil) {
            self.account = account
            failure = nil
            syncsLeft = syncs
        }

        /// Whether a sync has got through since the connection last went.
        private(set) var hasAnswered = false

        func fail(with error: any Error) {
            failure = error
            hasAnswered = false
        }

        func sync(token: String?) throws -> NativeSyncBootstrapResult {
            if let failure {
                throw failure
            }
            if let left = syncsLeft {
                guard left > 0 else {
                    throw APITransportError(kind: .offline, requestID: nil, statusCode: nil, apiError: nil, retryDecision: .doNotRetry)
                }
                syncsLeft = left - 1
            }
            hasAnswered = true
            return .syncData(NativeSyncData(
                freshness: NativeSyncFreshness(
                    accountID: Self.account(of: token),
                    environment: environment,
                    schemaVersion: 1,
                    sourceEndpoint: "/api/v1/me/sync",
                    generatedAt: "2026-06-16T12:00:00.000Z",
                    lastValidatedAt: "2026-06-16T12:00:00.000Z"
                ),
                entries: [],
                nextCursor: nil,
                hasMore: false
            ))
        }
    }

    private struct Transport: NativeSyncTransport {
        let server: Server
        let refresher: NativeAuthSessionAPIRefresher

        func bootstrap(request _: APIRequest, configuration: APIClientConfiguration) async throws -> NativeSyncBootstrapResult {
            let answer = try await server.sync(token: tokenTaken(from: configuration, ofAChange: false))
            try await server.takeAfterNextAnswer()?()
            return answer
        }

        /// The token the request ends up with: a refused one is replaced once, as `URLSessionAPITransport` does.
        private func tokenTaken(from configuration: APIClientConfiguration, ofAChange: Bool) async throws -> String? {
            if let duringRefusal = await server.takeRefusal(ofAChange: ofAChange) {
                await server.end(token: configuration.bearerToken)
                try await duringRefusal()
            }
            guard await server.refuses(configuration.bearerToken) else {
                return configuration.bearerToken
            }
            let refusal = APIError(requestID: "req", code: "invalid_token", message: "Refused", status: 401)
            return try await refresher.refreshedConfiguration(after: refusal, configuration: configuration).bearerToken
        }

        func send(_ mutation: NativeQueuedMutation, configuration: APIClientConfiguration) async throws -> NativeSyncMutationResult {
            await server.record(mutation, token: try await tokenTaken(from: configuration, ofAChange: true))
            try await server.takeAfterNextChange()?()
            return await server.answerToChanges ?? .success(serverRevision: .updatedAt(mutation.createdAt))
        }
    }

    /// Takes every request the app sends outside a sync.
    private struct DirectTransport: SpoonjoyAPITransport {
        let server: Server

        func send<Value: Decodable & Equatable>(_ request: APIRequestBuilder, configuration: APIClientConfiguration, decode _: Value.Type) async throws -> APIEnvelope<Value> {
            if request.pathComponents.contains("apns-devices") {
                if request.method == .delete { try await server.stopDevice() }
                return APIEnvelope(requestID: "req", data: try JSONDecoder().decode(Value.self, from: Data("{}".utf8)))
            }
            // Reads the app makes by itself, such as Settings, are not what these tests send.
            guard request.pathComponents.last == "blocks" || request.pathComponents.contains("shopping-list") else {
                throw URLError(.badServerResponse)
            }
            await server.make(request, token: configuration.bearerToken)
            let answer = try await server.answerDirect(token: configuration.bearerToken)
            return APIEnvelope(requestID: "req", data: try JSONDecoder().decode(Value.self, from: answer))
        }
    }

    /// The phone's Keychain, which can refuse to forget who is signed in.
    actor Keychain: TokenVault {
        struct Refusal: Error {}

        private let saved = InMemoryTokenVault()
        private var forgets = true

        func refuseToForget() { forgets = false }

        func loadClientID() async throws -> String? { try await saved.loadClientID() }
        func saveClientID(_ clientID: String) async throws { try await saved.saveClientID(clientID) }
        func clearClientID() async throws { try await saved.clearClientID() }
        private var afterNextRead: (@Sendable () async throws -> Void)?

        /// What happens once the next read of who is signed in has its answer, before the app has used it.
        func afterNextRead(_ action: @escaping @Sendable () async throws -> Void) { afterNextRead = action }

        private var beforeNextClear: (@Sendable () async -> Void)?

        /// What happens the next time the session is about to go, while it is still there.
        func beforeNextClear(_ action: @escaping @Sendable () async -> Void) { beforeNextClear = action }

        func loadSession() async throws -> AuthSession? {
            let session = try await saved.loadSession()
            let action = afterNextRead
            afterNextRead = nil
            try await action?()
            return session
        }
        func saveSession(_ session: AuthSession) async throws { try await saved.saveSession(session) }
        func replaceSession(withRefreshToken refreshToken: String, by session: AuthSession) async throws -> Bool {
            try await saved.replaceSession(withRefreshToken: refreshToken, by: session)
        }
        func clearSession() async throws {
            guard forgets else { throw Refusal() }
            let action = beforeNextClear
            beforeNextClear = nil
            await action?()
            try await saved.clearSession()
        }
        func clearSession(withRefreshToken refreshToken: String) async throws -> Bool {
            guard forgets else { throw Refusal() }
            let action = beforeNextClear
            beforeNextClear = nil
            await action?()
            return try await saved.clearSession(withRefreshToken: refreshToken)
        }
    }

    /// One phone: its files, its Keychain, and the app running on it.
    @MainActor
    final class Phone {
        let directory: URL
        let vault = Keychain()
        let server = Server()
        /// How long the app waits before it saves an add the server hasn't answered. It never runs out by itself, so a slow
        /// machine can't end a request that a test is holding.
        let shoppingAddLimit = ShoppingAddTestDeadline()
        /// The server's cook progress, for each account it takes any from.
        var cookServers: [String: FakeCookServer] = [:]
        private(set) var app: NativeLiveAppStore!
        /// What the person does while the first sync is still finishing, as Spotlight drops the drafts it knew before it.
        var duringFirstSync: (@MainActor () async -> Void)?
        /// The sync file as it was each time the app cleared an account's drafts out of Spotlight, which it does while it
        /// forgets the account. Nil when it couldn't be read.
        var syncFilesWhileForgetting: [String?] = []
        /// What the person does the next time that happens, while they are still on screen but their session is gone.
        var whileForgetting: (@MainActor () async throws -> Void)?

        var appStateFile: URL { directory.appendingPathComponent("native-app-state.json") }
        var syncFile: URL { directory.appendingPathComponent(NativeProcessSyncStore.syncStoreFileName) }
        var content: NativeShellContentState { app.bootstrapState.contentState }
        var showsSignedOut: Bool {
            if case .signedOut = app.bootstrapState { true } else { false }
        }

        private let hasPhotoFolder: Bool
        private(set) var syncStore: (any NativeSyncStore)!
        private var forgottenPeople = NativeForgottenPeople()
        /// Where photos wait to be sent, on a phone that `hasPhotoFolder`.
        private var photoFolder: URL { directory.appendingPathComponent(NativeProcessSyncStore.stagedMediaDirectoryName) }
        var savedPhotos: [String] { (try? FileManager.default.contentsOfDirectory(atPath: photoFolder.path)) ?? [] }

        init(hasPhotoFolder: Bool = false) throws {
            self.hasPhotoFolder = hasPhotoFolder
            directory = FileManager.default.temporaryDirectory.appendingPathComponent("spoonjoy-first-sync-\(UUID().uuidString)", isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try launch()
        }

        /// A new app process over the same files and Keychain.
        func launch(syncStore: (any NativeSyncStore)? = nil) throws {
            self.syncStore = try syncStore ?? FileBackedNativeSyncStore(fileURL: syncFile, mediaResolver: hasPhotoFolder ? NativeStagedMediaDirectory(directoryURL: photoFolder) : nil)
            forgottenPeople = NativeForgottenPeople()
            app = openWindow()
        }

        /// A window of the app. Each has its own store, and they share the files and who was forgotten.
        func openWindow() -> NativeLiveAppStore {
            let clock: @Sendable () -> Date = { DraftsBeforeFirstSyncTests.now }
            let syncStore: any NativeSyncStore = syncStore
            let configuration = APIClientConfiguration.spoonjoyProduction
            let refresher = NativeAuthSessionAPIRefresher(authSessionRepository: repository(), baseURL: configuration.baseURL)
            let engine = NativeSyncEngine(store: syncStore, transport: Transport(server: server, refresher: refresher), clock: clock)
            let cookServers = cookServers
            let server = server
            let appStateStore = NativeAppStateStore(fileURL: appStateFile)
            return NativeLiveAppStore(dependencies: NativeLiveAppStoreDependencies(
                authSessionRepository: repository(),
                cacheStore: NativeDurableCacheStore(fileURL: directory.appendingPathComponent("cache.json")),
                syncStore: syncStore,
                syncEngine: engine,
                syncTriggerCoordinator: NativeSyncTriggerCoordinator(runner: engine, configuration: configuration),
                appStateStoreProvider: { appStateStore },
                configuration: configuration,
                cacheEnvironment: .production,
                recipeEditorAPITransport: { _ in DirectTransport(server: server) },
                stagedMediaDirectory: hasPhotoFolder ? NativeStagedMediaDirectory(directoryURL: photoFolder) : nil,
                captureDraftEntityIndexPurge: { [weak self] request in
                    // One draft leaving Spotlight names no domain. A sync that learns the account clears the whole one.
                    guard !request.domainIdentifiers.isEmpty else { return }
                    await self?.noteSyncFile()
                    await self?.actWhileForgetting()
                    await self?.actDuringFirstSync()
                },
                cookSessionClient: { cookServers[Server.account(of: $0.bearerToken)]?.client(token: $0.bearerToken) ?? OffCookSessionClient() },
                shoppingAddLimit: shoppingAddLimit.sleep,
                forgottenPeople: forgottenPeople,
                now: clock
            ))
        }

        private func noteSyncFile() {
            syncFilesWhileForgetting.append(try? String(contentsOf: syncFile, encoding: .utf8))
        }

        private func actWhileForgetting() async {
            let action = whileForgetting
            whileForgetting = nil
            await Self.recordingFailure(of: action)
        }

        /// What the person does the next time the app is about to drop their session, once their saved work is gone.
        func beforeTheSessionGoes(_ action: @escaping @MainActor () async throws -> Void) async {
            await vault.beforeNextClear { await Self.recordingFailure(of: action) }
        }

        private static func recordingFailure(of action: (@MainActor () async throws -> Void)?) async {
            do {
                try await action?()
            } catch {
                Issue.record(error)
            }
        }

        private func actDuringFirstSync() async {
            guard await server.hasAnswered else {
                return
            }
            await duringFirstSync?()
        }

        private func repository() -> NativeAuthSessionRepository {
            let server = server
            return NativeAuthSessionRepository(
                vault: vault,
                clientName: "Spoonjoy Apple Tests",
                registerClient: { _, _ in "client_live" },
                exchangeCode: { _, _, _, _ in await server.tokens() },
                exchangePasswordCredential: { _ in await server.tokens() },
                refresh: { _, _ in try await server.refreshToken() },
                revoke: { _, _ in try await server.revokeToken() },
                now: { DraftsBeforeFirstSyncTests.now }
            )
        }

        /// Signs in while online, and syncs, unless the connection goes before the first sync. Someone who deleted their
        /// account gets a new one, `newAccount`, when they sign in the same way again.
        func signIn(as account: String, inBrowser: Bool = false, thenOffline: Bool = false, newAccount: String? = nil) async throws {
            await server.answer(for: newAccount ?? account)
            if thenOffline {
                await server.fail(with: URLError(.badServerResponse))
            }
            if inBrowser {
                try await enterInBrowser()
            } else {
                try await enterPassword(of: account)
            }
            await app.bootstrap()
        }

        /// What happens when the app next reads who is signed in with the signed-out screen up, once that read has its answer.
        func duringTheCheckAfterSignedOutIsShown(_ action: @escaping @Sendable () async throws -> Void) async {
            await vault.afterNextRead { [weak self] in
                guard await self?.showsSignedOut == true else {
                    await self?.duringTheCheckAfterSignedOutIsShown(action)
                    return
                }
                try await action()
            }
        }

        /// Signs in as whoever the server answers for. Nothing on this device says who that is until a sync does.
        func enterInBrowser() async throws {
            let state = try #require(OAuthState(rawValue: "state"))
            _ = try await repository().startSignIn(state: state, codeChallenge: "challenge")
            let callback = try #require(URL(string: "\(NativeAuthSession.redirectURI.absoluteString)?code=code&state=state"))
            _ = try await repository().handleOAuthCallback(callback, expectedState: state, codeVerifier: "verifier")
        }

        func enterPassword(of account: String) async throws {
            _ = try await repository().handlePasswordSignInCredential(NativePasswordSignInCredential(emailOrUsername: account, password: "pw"))
        }

        /// Someone else takes over in another window while a request of this one is still out. Signing out waits for that
        /// request's sync to end, so the task is handed back to be waited for afterwards.
        func changeHands(to account: String) async throws -> Task<Void, any Error> {
            let signingOut = Task { try await signOut() }
            try await DraftsBeforeFirstSyncTests.wait(for: "signing out to end the session") { try await vault.loadSession() == nil }
            await server.answer(for: account)
            try await enterPassword(of: account)
            return signingOut
        }

        /// Someone else signs in from another window of the same app. This one doesn't hear of it until its next sync.
        func signInInAnotherWindow(as account: String) async throws {
            try await repository().clearLocalSession()
            await server.answer(for: account)
            try await enterPassword(of: account)
        }

        /// The stored access token runs out, so the next request asks for a new one first.
        func expireToken() async throws {
            let session = try #require(try await vault.loadSession())
            try await vault.saveSession(AuthSession(
                clientID: session.clientID, accessToken: session.accessToken, refreshToken: session.refreshToken, tokenType: session.tokenType,
                expiresAt: DraftsBeforeFirstSyncTests.now.addingTimeInterval(-60), scope: session.scope, accountID: session.accountID,
                serverOrigin: session.serverOrigin, savedWorkID: session.savedWorkID
            ))
        }

        /// The connection returns, and the next sync succeeds, unless the connection goes again after `syncs` of them.
        func reconnect(as account: String, syncs: Int? = nil) async {
            await server.answer(for: account, syncs: syncs)
            await app.bootstrap()
        }

        func signOut() async throws {
            try await app.performSettingsSessionOperation(.logout)
        }

        /// With notifications on, signing out tells the server about this device before anything else.
        func turnOnNotifications() async throws {
            try await app.changeDeviceNotifications(NotificationAPNsActionPlanner(connectivity: .online).plan(.registerDevice(
                deviceID: "phone_1", platform: .ios, environment: .production, token: "token_1",
                deviceName: "Phone", appVersion: "1.4.0", clientMutationID: "cm_turn_on"
            )))
        }

        private(set) var signingOut: Task<Void, any Error>?
        /// The account being deleted, while something else is still going on.
        var deleting: Task<Void, any Error>?
        /// Whether a change its maker couldn't send is saved by now. The test says so.
        var hasKeptAChange = false

        /// Taps Sign Out, while something else is still going on.
        func startSigningOut() {
            signingOut = Task { try await signOut() }
        }

        func erase() {
            try? FileManager.default.removeItem(at: directory)
        }
    }

    private static func capture(_ id: String, minutesIn: Int = 0) -> CaptureDraft {
        CaptureDraft(id: id, source: .text, rawText: "text of \(id)", imageAssetIdentifier: nil, createdAt: stamp(minutesIn))
    }

    private static func stamp(_ minutesIn: Int) -> String {
        ISO8601DateFormatter().string(from: now.addingTimeInterval(TimeInterval(minutesIn * 60)))
    }

    private static func cook(_ recipeID: String, minutesIn: Int = 0, done: String? = nil, step: String? = nil) throws -> CookModeProgress {
        var cook = CookModeProgress(recipeID: recipeID, stepIDs: ["step_1", "step_2"], startedAt: stamp(minutesIn))
        if let done { cook = try cook.markingStepCompleted(done, updatedAt: stamp(minutesIn)) }
        if let step { cook = try cook.selectingStep(id: step, updatedAt: stamp(minutesIn)) }
        return cook
    }

    private static func cookLog(_ recipeID: String, note: String, photo: String? = nil) -> SpoonCookLogDraftState {
        let photo = photo.map { NativeStagedMediaUpload(localStageID: $0, fileName: "\($0).jpg", contentType: "image/jpeg", data: Data($0.utf8)) }
        return SpoonCookLogDraftState(recipeID: recipeID, note: note, nextTime: nil, stagedPhoto: photo, useAsRecipeCover: false, updatedAt: stamp(0))
    }

    @Test("work from before signing out and work started before the first sync are both there once the sync works")
    func keepsOldAndNewWork() async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari")
        phone.app.recordCaptureDraft(Self.capture("old"))
        phone.app.recordCookProgress(try Self.cook("soup"))
        phone.app.recordSpoonCookLogDraft(Self.cookLog("soup", note: "more salt"), forRecipeID: "soup")
        try await phone.signOut()

        try await phone.signIn(as: "chef_ari", thenOffline: true)
        #expect(phone.content.trustedAccountID == nil)
        phone.app.recordCaptureDraft(Self.capture("new", minutesIn: 5))
        phone.app.recordCookProgress(try Self.cook("bread", minutesIn: 5))
        phone.app.recordSpoonCookLogDraft(Self.cookLog("bread", note: "longer proof"), forRecipeID: "bread")
        await phone.reconnect(as: "chef_ari")

        #expect(phone.content.trustedAccountID == "chef_ari")
        #expect(Set(phone.content.cookProgressByRecipeID.keys) == ["soup", "bread"])
        #expect(phone.content.spoonCookLogDraftsByRecipeID.mapValues(\.note) == ["soup": "more salt", "bread": "longer proof"])
        #expect(phone.content.captureDraft?.id == "new")

        // Capture shows one at a time. It is the same after a relaunch, and the older one follows the newer.
        try phone.launch()
        await phone.app.bootstrap()
        #expect(phone.content.captureDraft?.id == "new")
        phone.app.discardCaptureDraft(id: "new")
        #expect(phone.content.captureDraft?.id == "old")
        try phone.launch()
        await phone.app.bootstrap()
        #expect(phone.content.captureDraft?.id == "old")
    }

    @Test("someone else signing in sees none of it, and what they start doesn't replace it")
    func anotherAccountSeesNothing() async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari")
        phone.app.recordCaptureDraft(Self.capture("aris"))
        phone.app.recordCookProgress(try Self.cook("soup"))
        try await phone.signOut()

        try await phone.signIn(as: "chef_bo", thenOffline: true)
        #expect(phone.content.captureDraft == nil)
        phone.app.recordCaptureDraft(Self.capture("bos"))
        await phone.reconnect(as: "chef_bo")
        #expect(phone.content.trustedAccountID == "chef_bo")
        #expect(phone.content.captureDraft?.id == "bos")
        #expect(phone.content.cookProgressByRecipeID.isEmpty)
        phone.app.discardCaptureDraft(id: "bos")
        #expect(phone.content.captureDraft == nil)
        phone.app.recordCookProgress(try Self.cook("bread"))
        try await phone.signOut()

        try await phone.signIn(as: "chef_ari")
        #expect(phone.content.captureDraft?.id == "aris")
        #expect(Set(phone.content.cookProgressByRecipeID.keys) == ["soup"])
    }

    @Test("work started by someone who signed out before any sync named them is kept, and never shown to the next person")
    func unnamedWorkIsNeverShownToTheNextPerson() async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari", thenOffline: true)
        phone.app.recordCaptureDraft(Self.capture("unnamed"))
        try await phone.signOut()

        try await phone.signIn(as: "chef_bo", thenOffline: true)
        #expect(phone.content.captureDraft == nil)
        phone.app.recordCookProgress(try Self.cook("bread"))
        await phone.reconnect(as: "chef_bo")
        #expect(phone.content.captureDraft == nil)
        #expect(Set(phone.content.cookProgressByRecipeID.keys) == ["bread"])
        #expect(try String(contentsOf: phone.appStateFile, encoding: .utf8).contains("text of unnamed"))
    }

    @Test("two unfinished cooks of one recipe become one, and two cook logs for it become one")
    func workOnOneRecipeIsCombined() async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari")
        phone.app.recordCookProgress(try Self.cook("soup", done: "step_1", step: "step_2"))
        phone.app.recordCookProgress(try Self.cook("stew", minutesIn: 9))
        phone.app.recordCookProgress(try Self.cook("cake", done: "step_1"))
        phone.app.recordSpoonCookLogDraft(Self.cookLog("soup", note: "more salt"), forRecipeID: "soup")
        try await phone.signOut()
        try await phone.signIn(as: "chef_ari", thenOffline: true)
        phone.app.recordCookProgress(try Self.cook("soup", minutesIn: 5, done: "step_2", step: "step_1"))
        phone.app.recordCookProgress(try Self.cook("stew", minutesIn: 5))
        phone.app.recordCookProgress(try Self.cook("cake", minutesIn: 5).finishing(at: Self.stamp(6)))
        phone.app.recordSpoonCookLogDraft(Self.cookLog("soup", note: "less water"), forRecipeID: "soup")
        await phone.reconnect(as: "chef_ari")

        // The soup is one cook: it is where it was left, with what was done since.
        let soup = phone.content.cookProgressByRecipeID["soup"]
        #expect(soup?.startedAt == Self.stamp(0))
        #expect(soup?.activeStepIndex == 1)
        #expect(soup?.completedStepIDs == ["step_1", "step_2"])
        #expect(phone.content.cookProgressByRecipeID["stew"]?.updatedAt == Self.stamp(9))
        #expect(phone.content.cookProgressByRecipeID["cake"]?.isFinished == true)
        #expect(phone.content.spoonCookLogDraftsByRecipeID["soup"]?.note == "more salt\nless water")
    }

    @Test("a cook that was cleared, or never started, brings only its servings to the other one", arguments: [true, false])
    func aClearedCookJoinsWithItsServings(clearedFirst: Bool) throws {
        let live = { (minutes: Int) in try Self.cook("soup", minutesIn: minutes, done: "step_1") }
        let cleared = { (minutes: Int) in
            try Self.cook("soup", minutesIn: minutes, done: "step_1", step: "step_2")
                .clearingProgress(at: Self.stamp(minutes)).settingScaleFactor(3, updatedAt: Self.stamp(minutes))
        }
        let joined = try clearedFirst ? cleared(0).continued(by: live(5)) : live(0).continued(by: cleared(5))
        // Not the step the cleared cook was left on: nobody is cooking there.
        #expect(joined.currentStepID == "step_1")
        #expect(joined.completedStepIDs == ["step_1"])
        #expect(joined.scaleFactor == 3)

        // Two cooks with nothing under way stay that way, so neither shows as a cook to go back to.
        let neither = try cleared(0).continued(by: clearedFirst ? cleared(5) : Self.cook("soup", minutesIn: 5))
        #expect(!neither.hasStarted)
        #expect(neither.scaleFactor == 3)
        // A timer that a check started, though the check came off again, doesn't start by itself a second time.
        let unchecked = try Self.cook("soup").rememberingAutoStarted(["step_1"])
        #expect(try (clearedFirst ? unchecked.continued(by: live(5)) : live(0).continued(by: unchecked)).autoStartedStepIDs == ["step_1"])
        let step = try Self.cook("soup", step: "step_2").continued(by: cleared(5).settingScaleFactor(1, updatedAt: Self.stamp(5)))
        #expect(step.currentStepID == "step_2")
        #expect(step.hasStarted)
        #expect(step.scaleFactor == 1)
    }

    @Test("a guest's cook goes into the account whose earlier and unnamed cooks were joined", arguments: [true, false])
    func pairWithGuests(guestCleared: Bool) async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari")
        phone.app.recordCookProgress(try Self.cook("soup", step: "step_2").clearingProgress(at: Self.stamp(0)))
        try await phone.signOut()
        let guest = GuestRecipeStore(directory: nil, server: phone.content.configuration.baseURL, now: { Self.now })
        var cook = try Self.cook("soup", minutesIn: 5, done: "step_1")
        if guestCleared { cook = cook.clearingProgress(at: Self.stamp(5)).settingScaleFactor(3, updatedAt: Self.stamp(5)) }
        guest.record(cook)
        guest.signingIn(from: "soup")
        try await phone.signIn(as: "chef_ari", thenOffline: true)
        // Before the first sync there is no account to take it.
        guest.handOver(to: phone.app, clock: CookTimerClock())
        phone.app.recordCookProgress(try Self.cook("soup", minutesIn: 3, step: "step_2").clearingProgress(at: Self.stamp(3)))
        await phone.reconnect(as: "chef_ari")
        guest.handOver(to: phone.app, clock: CookTimerClock())
        let soup = try #require(phone.content.cookProgressByRecipeID["soup"])
        #expect(soup.completedStepIDs == (guestCleared ? [] : ["step_1"]))
        #expect(soup.scaleFactor == (guestCleared ? 3 : 1))
        #expect(soup.hasStarted == !guestCleared)
        #expect(guest.progress(for: "soup") == nil)
        try phone.launch()
        await phone.app.bootstrap()
        #expect(phone.content.cookProgressByRecipeID["soup"] == soup)
    }

    @Test("two cook logs with a photo each both stay: the older one comes back once the newer is done with")
    func bothPhotosAreKept() async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari")
        phone.app.recordSpoonCookLogDraft(Self.cookLog("soup", note: "first", photo: "stage_first"), forRecipeID: "soup")
        try await phone.signOut()
        try await phone.signIn(as: "chef_ari", thenOffline: true)
        phone.app.recordSpoonCookLogDraft(Self.cookLog("soup", note: "second", photo: "stage_second"), forRecipeID: "soup")
        await phone.reconnect(as: "chef_ari")
        #expect(phone.content.spoonCookLogDraftsByRecipeID["soup"]?.note == "second")

        try phone.launch()
        await phone.app.bootstrap()
        phone.app.recordSpoonCookLogDraft(nil, forRecipeID: "soup")
        // An emptied form stays empty while it is being rewritten; what waited returns at the next sync.
        #expect(phone.content.spoonCookLogDraftsByRecipeID["soup"] == nil)
        await phone.app.bootstrap()
        #expect(phone.content.spoonCookLogDraftsByRecipeID["soup"]?.note == "first")
        #expect(phone.content.spoonCookLogDraftsByRecipeID["soup"]?.stagedPhoto?.localStageID == "stage_first")
        phone.app.recordSpoonCookLogDraft(nil, forRecipeID: "soup")
        #expect(phone.content.spoonCookLogDraftsByRecipeID["soup"] == nil)
    }

    @Test("logging a cook takes away only what was logged, not the older log the sync joined to it")
    func loggingKeepsTheOlderLog() async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari")
        phone.app.recordSpoonCookLogDraft(Self.cookLog("soup", note: "more salt", photo: "stage_soup"), forRecipeID: "soup")
        try await phone.signOut()
        try await phone.signIn(as: "chef_ari", thenOffline: true)
        let logged = Self.cookLog("soup", note: "less water")
        phone.app.recordSpoonCookLogDraft(logged, forRecipeID: "soup")
        await phone.reconnect(as: "chef_ari")

        let rest = phone.app.finishSpoonCookLogDraft(logged, forRecipeID: "soup")
        #expect(rest?.note == "more salt")
        #expect(rest?.stagedPhoto?.localStageID == "stage_soup")
        try phone.launch()
        await phone.app.bootstrap()
        #expect(phone.content.spoonCookLogDraftsByRecipeID["soup"]?.note == "more salt")
        #expect(phone.app.finishSpoonCookLogDraft(rest, forRecipeID: "soup") == nil)
        #expect(phone.content.spoonCookLogDraftsByRecipeID["soup"] == nil)
        // Nothing written, nothing taken away.
        phone.app.recordSpoonCookLogDraft(logged, forRecipeID: "soup")
        #expect(phone.app.finishSpoonCookLogDraft(nil, forRecipeID: "soup")?.note == "less water")
    }

    @Test("what is written while the first sync finishes is kept once, as it was last written")
    func writingDuringTheFirstSync() async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari", thenOffline: true)
        phone.app.recordSpoonCookLogDraft(Self.cookLog("soup", note: "less water"), forRecipeID: "soup")
        phone.app.recordCaptureDraft(Self.capture("new"))
        // The sync may stop to clear Spotlight more than once; each time, the person has typed one more letter.
        var note = "less water"
        phone.duringFirstSync = {
            note += "!"
            phone.app.recordSpoonCookLogDraft(Self.cookLog("soup", note: note), forRecipeID: "soup")
        }
        await phone.reconnect(as: "chef_ari")
        #expect(note != "less water")
        #expect(phone.content.trustedAccountID == "chef_ari")
        #expect(phone.content.spoonCookLogDraftsByRecipeID["soup"]?.note == note)
    }

    @Test("old and new work stay on screen when the connection goes again during the first sync")
    func offlineAgainDuringTheFirstSync() async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari")
        phone.app.recordSpoonCookLogDraft(Self.cookLog("soup", note: "more salt"), forRecipeID: "soup")
        try await phone.signOut()
        try await phone.signIn(as: "chef_ari", thenOffline: true)
        phone.app.recordSpoonCookLogDraft(Self.cookLog("bread", note: "longer proof"), forRecipeID: "bread")
        // Once the planned week is on the shopping list, the same sync asks for the list again.
        let day = MealPlanDay(number: 20_606)
        try await phone.app.queueMutation(.planShop(for: MealPlanDays(from: day, to: day), clientMutationID: "cm_shop", createdAt: Self.stamp(0)))
        await phone.reconnect(as: "chef_ari", syncs: 1)

        guard case .offlineStale = phone.app.bootstrapState else {
            Issue.record("The second read should have found no connection, not \(phone.app.bootstrapState).")
            return
        }
        #expect(phone.content.trustedAccountID == "chef_ari")
        #expect(phone.content.spoonCookLogDraftsByRecipeID.mapValues(\.note) == ["soup": "more salt", "bread": "longer proof"])
    }

    @Test("old and new work are shown and kept together when the first sync can't read the saved kitchen")
    func unreadableKitchenDuringTheFirstSync() async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari")
        phone.app.recordCaptureDraft(Self.capture("old"))
        phone.app.recordSpoonCookLogDraft(Self.cookLog("soup", note: "more salt"), forRecipeID: "soup")
        phone.app.recordCookProgress(try Self.cook("soup"))
        try await phone.signOut()
        try await phone.signIn(as: "chef_ari", thenOffline: true)
        phone.app.recordCaptureDraft(Self.capture("new", minutesIn: 5))
        phone.app.recordSpoonCookLogDraft(Self.cookLog("bread", note: "longer proof"), forRecipeID: "bread")

        let kitchenFile = phone.directory.appendingPathComponent("cache.json"), kitchen = kitchenFile.path
        try NativeDurableCacheStore(fileURL: kitchenFile).save(NativeDurableCacheSnapshot(
            schemaVersion: NativeDurableCacheSnapshot.currentSchemaVersion, accountID: "chef_ari", environment: .production,
            createdAt: Self.now, records: [], dismissedIndicators: []
        ))
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: kitchen)
        await phone.reconnect(as: "chef_ari")
        #expect(phone.content.trustedAccountID == "chef_ari")
        #expect(phone.content.captureDraft?.id == "new")
        #expect(phone.content.waitingCaptureCount == 1)
        #expect(Set(phone.content.cookProgressByRecipeID.keys) == ["soup"])
        #expect(phone.content.spoonCookLogDraftsByRecipeID.mapValues(\.note) == ["soup": "more salt", "bread": "longer proof"])
        phone.app.recordSpoonCookLogDraft(Self.cookLog("bread", note: "longer proof, less water"), forRecipeID: "bread")

        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: kitchen)
        try phone.launch()
        await phone.app.bootstrap()
        #expect(phone.content.captureDraft?.id == "new")
        #expect(phone.content.waitingCaptureCount == 1)
        #expect(phone.content.spoonCookLogDraftsByRecipeID.mapValues(\.note) == ["soup": "more salt", "bread": "longer proof, less water"])
    }

    @Test("a cook log waiting behind another is kept when the person signs out before it comes back")
    func waitingCookLogSurvivesSigningOut() async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari")
        phone.app.recordSpoonCookLogDraft(Self.cookLog("soup", note: "first", photo: "stage_first"), forRecipeID: "soup")
        try await phone.signOut()
        try await phone.signIn(as: "chef_ari", thenOffline: true)
        phone.app.recordSpoonCookLogDraft(Self.cookLog("soup", note: "second", photo: "stage_second"), forRecipeID: "soup")
        await phone.reconnect(as: "chef_ari")
        phone.app.recordSpoonCookLogDraft(nil, forRecipeID: "soup")
        try await phone.signOut()

        try await phone.signIn(as: "chef_bo")
        phone.app.recordCookProgress(try Self.cook("bread"))
        try await phone.signOut()
        try await phone.signIn(as: "chef_ari")
        #expect(phone.content.spoonCookLogDraftsByRecipeID["soup"]?.note == "first")
    }

    @Test("an open cook log form shows what was saved elsewhere, and never its own letters again")
    func openFormFollowsTheSavedLog() {
        let log = { (note: String) in Self.cookLog("soup", note: note) }
        var form = SpoonCookLogFormDraft(saved: nil)
        // Its own typing comes back as it is saved, one letter late.
        let typed = [form.isNew(log("l")), form.isNew(log("le")), form.isNew(log("le"))]
        #expect(typed == [true, true, false])
        let echoes = [form.shouldShow(log("l")), form.shouldShow(log("le"))]
        #expect(echoes == [false, false])

        // The first sync joins an older log, or brings one to a form that was emptied, or another form logs the cook.
        let elsewhere = [form.shouldShow(log("more salt\nle")), form.isNew(log("more salt\nle"))]
        #expect(elsewhere == [true, false])
        let emptied = [form.isNew(nil), form.shouldShow(nil), form.shouldShow(log("more salt")), form.shouldShow(nil)]
        #expect(emptied == [true, false, true, true])
    }

    @Test("open cook mode takes the finished steps of the older cook the sync joined to it")
    func openCookTakesFinishedSteps() throws {
        let older = try Self.cook("soup", done: "step_1", step: "step_2").rememberingAutoStarted(["step_1"])
        let open = try Self.cook("soup", minutesIn: 5)
        let shown = open.following(older.continued(by: open))
        #expect(shown.completedStepIDs == ["step_1"])
        #expect(shown.autoStartedStepIDs == ["step_1"])
        #expect(shown.activeStepIndex == 1)
        #expect(shown.following(shown) == shown)

        // Steps done are news even when the step, scale and checks are the same.
        let sameStep = try Self.cook("soup", minutesIn: 5, done: "step_1")
        #expect(open.following(sameStep).completedStepIDs == ["step_1"])

        // Finished in another window: the cook here starts over with nothing done.
        let cooking = try Self.cook("soup", done: "step_1", step: "step_2")
        let over = cooking.following(cooking.finishing(at: Self.stamp(6)))
        #expect(over.completedStepIDs.isEmpty)
        #expect(over.activeStepIndex == 0)
        let firstStepDone = try Self.cook("soup", done: "step_1")
        #expect(firstStepDone.following(firstStepDone.finishing(at: Self.stamp(6))).completedStepIDs.isEmpty)
        // Cleared on another step, it isn't under way here either.
        let clearedLater = try Self.cook("soup", step: "step_2").clearingProgress(at: Self.stamp(6))
        let stillCleared = open.following(clearedLater)
        #expect(stillCleared.currentStepID == "step_2")
        #expect(!stillCleared.hasStarted)
        // Finished here, the cook stays finished on screen.
        let finished = cooking.finishing(at: Self.stamp(6))
        #expect(finished.following(finished) == finished)

        // The recipe gained a step at the front since the older cook, which stays on the step it was at.
        let longer = try CookModeProgress(recipeID: "soup", stepIDs: ["step_0", "step_1", "step_2"], startedAt: Self.stamp(5))
            .markingStepCompleted("step_0", updatedAt: Self.stamp(5))
        #expect(older.continued(by: longer).currentStepID == "step_2")
        // The step it was at has left the recipe, so the joined cook is at the start.
        let rewritten = try CookModeProgress(recipeID: "soup", stepIDs: ["step_a", "step_b"], startedAt: Self.stamp(5))
            .markingStepCompleted("step_a", updatedAt: Self.stamp(5))
        #expect(older.continued(by: rewritten).currentStepID == "step_a")
    }

    @Test("when an account is signed out everywhere, its work leaves this phone and nobody else's does")
    func revokingForgetsOnlyThatAccount() async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari")
        phone.app.recordCaptureDraft(Self.capture("aris"))
        try await phone.signOut()
        try await phone.signIn(as: "chef_bo")
        phone.app.recordCaptureDraft(Self.capture("bos"))

        await phone.server.fail(with: TokenRefreshError.sessionRevoked)
        await phone.app.bootstrap()
        #expect(try !String(contentsOf: phone.appStateFile, encoding: .utf8).contains("text of bos"))

        try await phone.signIn(as: "chef_ari")
        #expect(phone.content.captureDraft?.id == "aris")
    }

    /// What someone can still do in the moment before the sign-in screen, and what it would leave in the app-state file.
    enum LateWork: CaseIterable, Sendable {
        case captureDraft, discardedDraft, importToRetry, importBlocker, cookProgress, cookLog, openedPage, shoppingList

        @MainActor
        func record(in app: NativeLiveAppStore) throws {
            switch self {
            case .captureDraft: app.recordCaptureDraft(DraftsBeforeFirstSyncTests.capture("late"))
            case .discardedDraft: app.discardCaptureDraft(id: "old")
            case .importToRetry:
                app.recordCaptureImportRetry(.recipeImportSubmit(
                    source: try DraftsBeforeFirstSyncTests.capture("late").importSource(), clientMutationID: "cm_late", createdAt: DraftsBeforeFirstSyncTests.stamp(0)
                ))
            case .importBlocker: app.recordCaptureImportBlocker(.providerSecret(retryAfterSeconds: nil))
            case .cookProgress: app.recordCookProgress(try DraftsBeforeFirstSyncTests.cook("late_soup", done: "step_1"))
            case .cookLog: app.recordSpoonCookLogDraft(DraftsBeforeFirstSyncTests.cookLog("soup", note: "late note"), forRecipeID: "soup")
            case .openedPage: app.recordingOpenedRoute(.recipeDetail(id: "late_page", presentation: .detail))
            case .shoppingList:
                let list = try ShoppingListState.decodeFromBundle()
                app.recordShoppingList(ShoppingListState(id: "late_list", chef: list.chef, items: [], nextCursor: list.nextCursor, updatedAt: list.updatedAt))
            }
        }

        var trace: String {
            switch self {
            case .captureDraft: "text of late"
            case .discardedDraft: "chef_ari"
            case .importToRetry: "cm_late"
            case .importBlocker: "recipe-import"
            case .cookProgress: "late_soup"
            case .cookLog: "late note"
            case .openedPage: "late_page"
            case .shoppingList: "late_list"
            }
        }
    }

    /// The person deletes their account, or it is signed out everywhere, which the next sync finds out.
    private static func endAccount(_ phone: Phone, isDeleted: Bool) async throws {
        if isDeleted {
            await phone.server.answerNextDirect(with: Data(#"{"deleted": true, "reassignedRecipes": 0, "deletedRecipes": 0}"#.utf8)) {}
            _ = try await phone.app.executeSettingsActionRequest(ModerationRequests.blocks(), responseHandling: .deleteAccountThenSignOutLocally)
        } else {
            await phone.server.fail(with: TokenRefreshError.sessionRevoked)
            await phone.app.bootstrap()
        }
    }

    private static func appState(_ phone: Phone) throws -> String {
        try String(contentsOf: phone.appStateFile, encoding: .utf8)
    }

    @Test("what someone does while the app is removing their account isn't saved, and what they do after signing in again is", arguments: LateWork.allCases, [true, false])
    func lateWorkGoesWithTheAccount(work: LateWork, isDeleted: Bool) async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari")
        phone.app.recordCaptureDraft(Self.capture("old"))
        var hasActed = false
        phone.whileForgetting = { [weak phone] in
            guard let phone else { return }
            let before = try Self.appState(phone)
            try work.record(in: phone.app)
            #expect(try Self.appState(phone) == before)
            hasActed = true
        }
        try await Self.endAccount(phone, isDeleted: isDeleted)
        #expect(hasActed)
        #expect(phone.content.authSessionState.session == nil)
        let left = try Self.appState(phone)
        #expect(!left.contains(work.trace) && !left.contains("chef_ari") && !left.contains("text of old"))

        // A deleted account doesn't come back: they get a new one.
        try await phone.signIn(as: "chef_ari", newAccount: isDeleted ? "chef_ari2" : nil)
        #expect(phone.content.captureDraft == nil)
        #expect(phone.content.cookProgressByRecipeID.isEmpty)
        #expect(phone.content.spoonCookLogDraftsByRecipeID.isEmpty)
        phone.app.recordCaptureDraft(Self.capture("old"))
        try work.record(in: phone.app)
        #expect(try Self.appState(phone).contains(work.trace))
    }

    @Test("cook progress the server sends while the app is removing the account isn't saved", arguments: [true, false])
    func lateCookProgressGoesWithTheAccount(isDeleted: Bool) async throws {
        let phone = try Phone()
        defer { phone.erase() }
        let cookServer = FakeCookServer()
        phone.cookServers = ["chef_ari": cookServer]
        try phone.launch()
        try await phone.signIn(as: "chef_ari")
        phone.app.recordCookProgress(try Self.cook("soup"))
        await phone.app.requestCookSync().value
        // Another device has started the soup again and is a step further.
        await cookServer.seed(recipeID: "soup", progress: CookSyncProgress(activeStepIndex: 1, scaleFactor: 1, checkedIngredientIDs: [], checkedStepOutputIDs: []), revision: 4)
        await cookServer.holdNextRead()
        phone.app.cookModeOpened(recipeID: "soup")
        await cookServer.waitUntilReadIsHeld()
        let exchange = phone.app.requestCookSync()
        var hasActed = false
        phone.whileForgetting = { [weak phone] in
            guard let phone else { return }
            let before = try Self.appState(phone)
            await cookServer.releaseRead()
            await exchange.value
            #expect(try Self.appState(phone) == before)
            hasActed = true
        }
        try await Self.endAccount(phone, isDeleted: isDeleted)
        #expect(hasActed)
        #expect(try !Self.appState(phone).contains("soup"))
        try await phone.signIn(as: "chef_ari", newAccount: isDeleted ? "chef_ari2" : nil)
        #expect(phone.content.cookProgressByRecipeID.isEmpty)
    }

    @Test("a sync that sent an import as its maker deleted their account leaves nothing of theirs")
    func lateImportGoesWithTheAccount() async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari")
        await phone.server.fail(with: URLError(.badServerResponse))
        let page = Self.capture("late")
        phone.app.recordCaptureDraft(page)
        let importing = NativeQueuedMutation.recipeImportSubmit(source: try page.importSource(), clientMutationID: "cm_late", createdAt: Self.stamp(0))
        phone.app.recordCaptureImportRetry(importing)
        try await phone.app.queueMutation(importing)
        await phone.app.waitForSync()

        // The deletion ends with a sync of its own, which waits for this one, so it can only be waited for afterwards.
        await phone.server.afterNextChange { @MainActor [weak phone] in
            guard let phone else { return }
            phone.deleting = Task { try await Self.endAccount(phone, isDeleted: true) }
            try await Self.wait(for: "the deleted account's session to go") { try await phone.vault.loadSession() == nil }
        }
        await phone.reconnect(as: "chef_ari")
        try await #require(phone.deleting).value
        #expect(await phone.server.sent == ["chef_ari: cm_late"])
        #expect(phone.content.authSessionState.session == nil)
        #expect(try !Self.appState(phone).contains("chef_ari"))
    }

    @Test("a cook opened before a launch knew whose kitchen it was goes too when that account turns out to be signed out everywhere")
    func cookFromBeforeTheLaunchGoesWithTheAccount() async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari")
        phone.app.recordCaptureDraft(Self.capture("old"))
        try phone.launch()
        phone.app.recordCookProgress(try Self.cook("late_soup", done: "step_1"))
        let waiting = NativeAppStateStore(fileURL: phone.appStateFile)
        #expect(waiting.loadPendingLaunchRecords().cookProgress.map(\.recipeID) == ["late_soup"])

        try await Self.endAccount(phone, isDeleted: false)
        #expect(phone.content.authSessionState.session == nil)
        #expect(waiting.loadPendingLaunchRecords() == NativeLaunchPendingRecords())
        #expect(try !Self.appState(phone).contains("late_soup"))
        try await phone.signIn(as: "chef_ari")
        #expect(phone.content.cookProgressByRecipeID.isEmpty)
    }

    @Test("a capture submitted before the first sync is gone once that sync has imported it")
    func firstSyncClearsTheCaptureItImports() async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari")
        phone.app.recordCaptureDraft(Self.capture("old"))
        try await phone.signOut()
        try await phone.signIn(as: "chef_ari", thenOffline: true)
        let new = Self.capture("new")
        phone.app.recordCaptureDraft(new)
        let importing = NativeQueuedMutation.recipeImportSubmit(source: try new.importSource(), clientMutationID: "cm_new", createdAt: Self.stamp(0))
        phone.app.recordCaptureImportRetry(importing)
        try await phone.app.queueMutation(importing)
        await phone.reconnect(as: "chef_ari")

        #expect(phone.content.queuedMutations.isEmpty)
        #expect(phone.content.captureDraft?.id == "old")
        #expect(phone.content.waitingCaptureCount == 0)
    }

    @Test("someone who signs out before any sync finds their work again by signing in the same way")
    func signingBackInFindsUnnamedWork() async throws {
        let phone = try Phone()
        defer { phone.erase() }
        try await phone.signIn(as: "chef_ari", thenOffline: true)
        phone.app.recordCaptureDraft(Self.capture("aris"))
        try await phone.signOut()
        try await phone.signIn(as: "chef_bo")
        #expect(phone.content.captureDraft == nil)
        try await phone.signOut()

        try await phone.signIn(as: "Chef_Ari", thenOffline: true)
        // The server tells usernames that differ only by case apart, so the phone does too.
        #expect(phone.content.captureDraft == nil)
        try await phone.signOut()

        try await phone.signIn(as: " chef_ari", thenOffline: true)
        #expect(phone.content.captureDraft?.id == "aris")
        await phone.reconnect(as: "chef_ari")
        #expect(phone.content.captureDraft?.id == "aris")
    }

    @Test("Apple's sign-in tells people apart by the person in its token")
    func appleSignInsAreTheSamePerson() {
        let token = { (sub: String, nonce: String) in
            let claims = Data("{\"sub\":\"\(sub)\",\"nonce\":\"\(nonce)\"}".utf8).base64EncodedString()
                .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
            return "head.\(claims).signature"
        }
        let ari = NativeAuthSession.savedWorkID(appleIdentityToken: token("001.ari", "1"))
        #expect(ari == NativeAuthSession.savedWorkID(appleIdentityToken: token("001.ari", "22")))
        #expect(ari != NativeAuthSession.savedWorkID(appleIdentityToken: token("002.bo", "1")))
        #expect(NativeAuthSession.savedWorkID(appleIdentityToken: "unreadable") != NativeAuthSession.savedWorkID(appleIdentityToken: "unreadable"))
    }

    @Test("an import that was waiting for a connection takes its own capture away when it goes through, not the one on screen")
    func importedCaptureLeavesTheOthers() throws {
        let importing = NativeQueuedMutation.recipeImportSubmit(source: try Self.capture("old").importSource(), clientMutationID: "cm_import", createdAt: Self.stamp(0))
        let empty = NativeAppSnapshot.bootstrap(shoppingList: nil, accountID: "chef_ari", environment: .production, savedAt: Self.stamp(0))
        let account = empty
            .recordingCaptureDraft(Self.capture("old"), savedAt: Self.stamp(0))
            .recordingCaptureImportRetry(importing, savedAt: Self.stamp(0))
        let both = account.addingWork(from: empty.recordingCaptureDraft(Self.capture("new"), savedAt: Self.stamp(5)))
        #expect(both.waitingCaptures.map(\.draft.id) == ["old"])

        let drained = both.clearingDrainedCaptureImport(clientMutationIDs: ["cm_import"], savedAt: Self.stamp(6))
        #expect(drained.captureDraft?.id == "new")
        #expect(drained.waitingCaptures.isEmpty)

        // Done with the newer one first: the older comes back still waiting for its import, which then clears it.
        let older = both.discardingCaptureDraft(id: "new", savedAt: Self.stamp(6))
        #expect(older.captureDraft?.id == "old")
        #expect(older.pendingCaptureImport?.clientMutationID == "cm_import")
        #expect(older.clearingDrainedCaptureImport(clientMutationIDs: ["cm_import"], savedAt: Self.stamp(7)).captureDraft == nil)
    }
}
