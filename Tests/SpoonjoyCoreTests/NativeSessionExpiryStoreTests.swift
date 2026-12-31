import Foundation
import Testing
@testable import SpoonjoyCore

/// When someone else signs in while a revoked session is being wiped.
enum WipeMoment: CaseIterable, Sendable {
    case beforeTheSessionIsCleared
    case duringThePurge
}

@Suite("Native live store session expiry")
struct NativeSessionExpiryStoreTests {
    private static let now = Date(timeIntervalSince1970: 1_780_010_000)

    private enum RefreshOutcome: Sendable {
        case invalidGrant
        case revoked
        case htmlForbidden
        case notFound
        case payloadTooLarge
        case offline
        case serverError
        case success
    }

    private actor RefreshScript {
        private var outcomes: [RefreshOutcome]
        private(set) var clientIDs: [String] = []

        init(_ outcomes: [RefreshOutcome]) {
            self.outcomes = outcomes
        }

        /// What the app builds from a JSON RFC 6749 body.
        static func oauthRefusal(status: Int, code: String, reason: String?) -> APITransportError {
            OAuthErrorResponse.transportError(
                statusCode: status,
                isJSON: true,
                data: Data(
                    ("{\"error\":\"\(code)\",\"error_description\":\"refused\""
                        + (reason.map { ",\"reason\":\"\($0)\"" } ?? "") + "}").utf8
                ),
                requestID: "req_refusal",
                retryAfterSeconds: nil
            )!
        }

        /// What the app builds from a proxy's HTML or an empty error page.
        static func genericRefusal(status: Int) -> APITransportError {
            APITransportError(
                kind: .nonJSONResponse,
                requestID: "req_generic",
                statusCode: status,
                apiError: APIError(
                    requestID: "req_generic",
                    code: "oauth_http_status_\(status)",
                    message: "OAuth request failed with HTTP \(status).",
                    status: status
                ),
                retryDecision: .doNotRetry
            )
        }

        func next(clientID: String) throws -> OAuthTokenResponse {
            clientIDs.append(clientID)
            let outcome = outcomes.count > 1 ? outcomes.removeFirst() : (outcomes.first ?? .success)
            switch outcome {
            case .invalidGrant:
                throw Self.oauthRefusal(status: 400, code: "invalid_grant", reason: nil)
            case .revoked:
                throw Self.oauthRefusal(status: 400, code: "invalid_grant", reason: OAuthErrorResponse.userRevokedReason)
            case .htmlForbidden:
                throw Self.genericRefusal(status: 403)
            case .notFound:
                throw Self.genericRefusal(status: 404)
            case .payloadTooLarge:
                throw Self.genericRefusal(status: 413)
            case .offline:
                throw APITransportError(kind: .offline, requestID: nil, statusCode: nil, apiError: nil, retryDecision: .doNotRetry)
            case .serverError:
                throw APITransportError(
                    kind: .apiError,
                    requestID: "req_503",
                    statusCode: 503,
                    apiError: APIError(requestID: "req_503", code: "unavailable", message: "Try later", status: 503),
                    retryDecision: .doNotRetry
                )
            case .success:
                return OAuthTokenResponse(
                    accessToken: "sj_access_refreshed",
                    refreshToken: "sj_refresh_refreshed",
                    tokenType: "Bearer",
                    expiresIn: 3_600,
                    scope: NativeAuthSession.defaultScope
                )
            }
        }
    }

    /// Lets a test make the sync itself fail the way the API refresher does when the session dies mid-sync.
    private final class FailureSwitch: @unchecked Sendable {
        private let lock = NSLock()
        private var error: Error?

        func set(_ error: Error?) {
            lock.lock()
            defer { lock.unlock() }
            self.error = error
        }

        func current() -> Error? {
            lock.lock()
            defer { lock.unlock() }
            return error
        }
    }

    private struct EmptyTransport: NativeSyncTransport {
        let failure: FailureSwitch
        /// The account the server names in its reply, for a session that hasn't learned its own yet.
        var namesAccount: String? = nil

        func bootstrap(request _: APIRequest, configuration _: APIClientConfiguration) async throws -> NativeSyncBootstrapResult {
            if let error = failure.current() {
                throw error
            }
            if let namesAccount {
                return .syncData(NativeSyncData(
                    freshness: NativeSyncFreshness(
                        accountID: namesAccount,
                        environment: .production,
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
            return .success(cursor: nil, tombstones: [])
        }

        func send(_ mutation: NativeQueuedMutation, configuration _: APIClientConfiguration) async throws -> NativeSyncMutationResult {
            .success(serverRevision: .updatedAt(mutation.createdAt))
        }
    }

    private static func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("spoonjoy-session-expiry-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private static func recipe(id: String) -> Recipe {
        let url = URL(string: "https://spoonjoy.app/recipes/\(id)")!
        let stamp = ISO8601DateFormatter().string(from: now)
        return Recipe(
            id: id,
            title: "Cached \(id)",
            description: "Cached for the test.",
            servings: "2",
            chef: ChefSummary(id: "chef_ari", username: "ari"),
            coverImageURL: nil,
            coverProvenanceLabel: nil,
            coverSourceType: nil,
            coverVariant: nil,
            href: "/recipes/\(id)",
            canonicalURL: url,
            attribution: RecipeAttribution(
                creditText: "By ari",
                canonicalURL: url,
                sourceURLRaw: nil,
                sourceHost: nil,
                sourceRecipe: nil
            ),
            createdAt: stamp,
            updatedAt: stamp,
            steps: [RecipeStep(id: "step_\(id)", stepNum: 1, stepTitle: "Cook", description: "Cook.", duration: 5, ingredients: [])],
            cookbooks: [],
            recentSpoons: []
        )
    }

    private struct Fixture {
        let directory: URL
        let vault: InMemoryTokenVault
        let script: RefreshScript
        let store: NativeLiveAppStore
        let appStateStore: NativeAppStateStore
        let syncStore: any NativeSyncStore
        let failure: FailureSwitch
        let cacheStore: NativeDurableCacheStore
        let meanwhile: Meanwhile
    }

    /// Runs a test's step at a moment while the store forgets an account, and keeps the accounts it purged.
    private actor Meanwhile {
        private var step: (moment: WipeMoment, run: @Sendable () async throws -> Void)?
        private(set) var purgedAccountIDs: Set<String> = []

        func at(_ moment: WipeMoment, run: @escaping @Sendable () async throws -> Void) {
            step = (moment, run)
        }

        func reached(_ moment: WipeMoment) async throws {
            guard let step, step.moment == moment else {
                return
            }
            self.step = nil
            try await step.run()
        }

        func purge(accountID: String) async {
            purgedAccountIDs.insert(accountID)
            do {
                try await reached(.duringThePurge)
            } catch {
                Issue.record(error)
            }
        }
    }

    private struct MeanwhileVault: TokenVault {
        let vault: InMemoryTokenVault
        let meanwhile: Meanwhile

        func loadClientID() async throws -> String? { try await vault.loadClientID() }
        func saveClientID(_ clientID: String) async throws { try await vault.saveClientID(clientID) }
        func clearClientID() async throws { try await vault.clearClientID() }
        func loadSession() async throws -> AuthSession? { try await vault.loadSession() }
        func saveSession(_ session: AuthSession) async throws { try await vault.saveSession(session) }
        func replaceSession(withRefreshToken refreshToken: String, by session: AuthSession) async throws -> Bool {
            try await vault.replaceSession(withRefreshToken: refreshToken, by: session)
        }
        func clearSession() async throws {
            try await meanwhile.reached(.beforeTheSessionIsCleared)
            try await vault.clearSession()
        }
        func clearSession(withRefreshToken refreshToken: String) async throws -> Bool {
            try await meanwhile.reached(.beforeTheSessionIsCleared)
            return try await vault.clearSession(withRefreshToken: refreshToken)
        }
    }

    @MainActor
    private static func fixture(
        outcomes: [RefreshOutcome],
        cachedRecipeIDs: [String] = ["recipe_cached"],
        lastOpenedRoute: AppRoute? = nil,
        checkpointUpdatedAt: String? = nil,
        bootstrapMode: NativeLiveAppBootstrapMode = .liveFirst,
        queuedMutations: [NativeQueuedMutation] = [],
        fileBackedSync: Bool = false,
        unreadableCache: Bool = false,
        unreadableSync: Bool = false,
        lockedSyncFile: Bool = false,
        deviceNotifications: NativeDeviceNotifications? = nil
    ) async throws -> Fixture {
        let directory = try directory()
        let vault = InMemoryTokenVault()
        try await vault.saveClientID(NativeAuthSession.nativeAppClientID)
        try await vault.saveSession(try AuthSession(
            clientID: NativeAuthSession.nativeAppClientID,
            accessToken: "sj_access_expired",
            refreshToken: "sj_refresh_dead",
            tokenType: "Bearer",
            expiresAt: now.addingTimeInterval(-60),
            scope: NativeAuthSession.defaultScope,
            accountID: "chef_ari"
        ))
        let script = RefreshScript(outcomes)
        let meanwhile = Meanwhile()
        let fixedNow = Self.now
        let clock: @Sendable () -> Date = { fixedNow }
        let repository = NativeAuthSessionRepository(
            vault: MeanwhileVault(vault: vault, meanwhile: meanwhile),
            clientName: "Spoonjoy Apple Tests",
            registerClient: { _, _ in "client_live" },
            exchangeCode: { _, _, _, _ in throw NativeAuthSessionError.missingAuthorizationCode },
            refresh: { clientID, _ in try await script.next(clientID: clientID) },
            revoke: { _, _ in },
            now: clock
        )
        let appStateStore = NativeAppStateStore(fileURL: directory.appendingPathComponent("native-app-state.json"))
        if let lastOpenedRoute {
            try appStateStore.save(
                NativeAppSnapshot.bootstrap(
                    shoppingList: nil,
                    accountID: "chef_ari",
                    environment: .production,
                    savedAt: ISO8601DateFormatter().string(from: now)
                ).recordingOpenedRoute(lastOpenedRoute, savedAt: ISO8601DateFormatter().string(from: now))
            )
        }
        let checkpoint = try checkpointUpdatedAt.map {
            try NativeSyncCheckpoint(globalCursor: nil, shoppingCursor: nil, updatedAt: $0)
        }
        let seededRecords = try cachedRecipeIDs.map { id in
            let recipe = recipe(id: id)
            return NativeSyncCachedRecord(
                kind: .recipe,
                resourceID: id,
                payload: try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(recipe)),
                serverRevision: .updatedAt(recipe.updatedAt)
            )
        }
        let seededQueue = try NativeMutationQueue(mutations: queuedMutations)
        var syncStore: any NativeSyncStore
        if fileBackedSync {
            syncStore = try FileBackedNativeSyncStore(
                fileURL: directory.appendingPathComponent("sync.json"),
                fallback: NativeSyncSnapshot(
                    accountID: "chef_ari",
                    environment: .production,
                    checkpoint: checkpoint,
                    queue: seededQueue,
                    cachedRecords: seededRecords
                )
            )
        } else {
            syncStore = InMemoryNativeSyncStore(
                accountID: "chef_ari",
                environment: .production,
                checkpoint: checkpoint,
                queue: seededQueue,
                cachedRecords: seededRecords
            )
        }
        if unreadableSync {
            syncStore = UnreadableSnapshotSyncStore()
        }
        if lockedSyncFile {
            // The file is there, but this launch can't open it.
            let fileURL = directory.appendingPathComponent("sync.json")
            try await FileBackedNativeSyncStore(fileURL: fileURL).saveQueue(seededQueue, accountID: "chef_ari", environment: .production)
            try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: fileURL.path)
            #expect(throws: (any Error).self) { _ = try FileBackedNativeSyncStore(fileURL: fileURL) }
            syncStore = FileBackedNativeSyncStore(openingOnUse: fileURL)
        }
        let failure = FailureSwitch()
        let engine = NativeSyncEngine(store: syncStore, transport: EmptyTransport(failure: failure), clock: clock)
        let configuration = APIClientConfiguration.spoonjoyProduction
        // An unreadable cache sits under a regular file, so every read and write of it fails.
        let cacheDirectory: URL
        if unreadableCache {
            cacheDirectory = directory.appendingPathComponent("not-a-directory")
            try Data("blocked".utf8).write(to: cacheDirectory)
        } else {
            cacheDirectory = directory
        }
        let cacheStore = NativeDurableCacheStore(fileURL: cacheDirectory.appendingPathComponent("cache.json"))
        let store = NativeLiveAppStore(dependencies: NativeLiveAppStoreDependencies(
            authSessionRepository: repository,
            cacheStore: cacheStore,
            syncStore: syncStore,
            syncEngine: engine,
            syncTriggerCoordinator: NativeSyncTriggerCoordinator(runner: engine, configuration: configuration),
            appStateStoreProvider: { appStateStore },
            configuration: configuration,
            cacheEnvironment: .production,
            shoppingEntityIndexPurge: { await meanwhile.purge(accountID: $0.accountID ?? "none") },
            bootstrapMode: bootstrapMode,
            // Cook sessions stay off: these tests are about the session expiring, and a real client would call the
            // production server from a unit test.
            cookSessionClient: { _ in OffCookSessionClient() },
            deviceNotifications: deviceNotifications,
            now: clock
        ))
        return Fixture(
            directory: directory,
            vault: vault,
            script: script,
            store: store,
            appStateStore: appStateStore,
            syncStore: syncStore,
            failure: failure,
            cacheStore: cacheStore,
            meanwhile: meanwhile
        )
    }

    /// A second app process over the same files and Keychain: new store objects, nothing shared in memory.
    @MainActor
    private static func relaunched(from fixture: Fixture) async throws -> (store: NativeLiveAppStore, syncStore: FileBackedNativeSyncStore) {
        let fixedNow = Self.now
        let clock: @Sendable () -> Date = { fixedNow }
        let script = RefreshScript([.success])
        let repository = NativeAuthSessionRepository(
            vault: fixture.vault,
            clientName: "Spoonjoy Apple Tests",
            registerClient: { _, _ in "client_live" },
            exchangeCode: { _, _, _, _ in throw NativeAuthSessionError.missingAuthorizationCode },
            refresh: { clientID, _ in try await script.next(clientID: clientID) },
            revoke: { _, _ in },
            now: clock
        )
        let syncStore = try FileBackedNativeSyncStore(fileURL: fixture.directory.appendingPathComponent("sync.json"))
        let appStateStore = NativeAppStateStore(fileURL: fixture.directory.appendingPathComponent("native-app-state.json"))
        let engine = NativeSyncEngine(store: syncStore, transport: EmptyTransport(failure: FailureSwitch(), namesAccount: "chef_ari"), clock: clock)
        let configuration = APIClientConfiguration.spoonjoyProduction
        let store = NativeLiveAppStore(dependencies: NativeLiveAppStoreDependencies(
            authSessionRepository: repository,
            cacheStore: NativeDurableCacheStore(fileURL: fixture.directory.appendingPathComponent("cache.json")),
            syncStore: syncStore,
            syncEngine: engine,
            syncTriggerCoordinator: NativeSyncTriggerCoordinator(runner: engine, configuration: configuration),
            appStateStoreProvider: { appStateStore },
            configuration: configuration,
            cacheEnvironment: .production,
            cookSessionClient: { _ in OffCookSessionClient() },
            now: clock
        ))
        return (store, syncStore)
    }

    // MARK: Permanent failure

    private static func assertKeepsAccountScope(_ content: NativeShellContentState) {
        guard case .refreshRequired(let session) = content.authSessionState else {
            Issue.record("Expected the stored session to keep its scope, got \(content.authSessionState)")
            return
        }
        #expect(session.accountID == "chef_ari")
        #expect(content.isSessionExpired)
        #expect(content.configuration.bearerToken == nil)
    }

    @MainActor
    @Test("invalid_grant shows the cached kitchen under the stored account and offers sign-in")
    func invalidGrantShowsCachedKitchenUnderStoredAccount() async throws {
        let fixture = try await Self.fixture(outcomes: [.invalidGrant])
        defer { try? FileManager.default.removeItem(at: fixture.directory) }

        await fixture.store.bootstrap()

        guard case .offlineStale(let content) = fixture.store.bootstrapState else {
            Issue.record("Expected the cached kitchen, got \(fixture.store.bootstrapState)")
            return
        }
        #expect(content.recipes.map(\.id) == ["recipe_cached"])
        Self.assertKeepsAccountScope(content)
        #expect(content.offlineIndicatorState.display == .stale(domain: .accountBootstrap))
        // The expired session stays stored, so nothing the chef cached is orphaned.
        #expect(try await fixture.vault.loadSession()?.accountID == "chef_ari")

        // A second launch does not hit the network again for the same dead token.
        await fixture.store.bootstrap()
        #expect(await fixture.script.clientIDs.count == 1)
        guard case .offlineStale(let again) = fixture.store.bootstrapState else {
            Issue.record("Expected the cached kitchen on the second launch")
            return
        }
        Self.assertKeepsAccountScope(again)
    }

    @MainActor
    @Test("invalid_grant with nothing cached falls back to the sign-in screen, not an error")
    func invalidGrantWithoutCacheShowsSignIn() async throws {
        let fixture = try await Self.fixture(outcomes: [.invalidGrant], cachedRecipeIDs: [])
        defer { try? FileManager.default.removeItem(at: fixture.directory) }

        await fixture.store.bootstrap()

        guard case .signedOut(let content) = fixture.store.bootstrapState else {
            Issue.record("Expected the sign-in state, got \(fixture.store.bootstrapState)")
            return
        }
        Self.assertKeepsAccountScope(content)
        #expect(content.recipes.isEmpty)
        // Still the chef's: nothing cooked now may land with a guest, nor their timers with whoever comes next.
        #expect(!fixture.store.bootstrapState.isGuest)
        #expect(fixture.store.bootstrapState.timerOwner == content.trustedAccountID)
    }

    /// With the account's details saved, the sign-in screen's Settings used to list all of its actions, and none ran.
    @Test("an ended session's Settings offers none of the account's own actions, even with the account's details saved")
    @MainActor
    func endedSessionSettingsOffersOnlySignOut() async throws {
        let fixture = try await Self.fixture(outcomes: [.invalidGrant], cachedRecipeIDs: [])
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        await fixture.store.bootstrap()
        guard case .signedOut(let content) = fixture.store.bootstrapState else {
            Issue.record("Expected the sign-in screen; got \(fixture.store.bootstrapState)")
            return
        }
        let saved = SettingsSurfaceData(
            account: SettingsAccountProfile(id: "chef_ari", email: "ari@example.com", username: "ari", photoURL: nil, hasPassword: true, linkedProviders: [], passkeys: []),
            notifications: .disabled,
            apiTokens: [],
            oauthConnections: [],
            environment: .production,
            offline: .unavailable,
            source: .cache(lastValidatedAt: Self.now)
        )
        let settings = NativeAppBootstrapState.signedOut(content.copy(settingsSurfaceData: .some(saved))).settingsSurfaceViewModel
        #expect(settings.accountStatus == .sessionEnded)
        #expect(settings.accountStatus.offersSignOut)
        #expect(settings.accountStatus.needsSignIn)
        #expect(settings.data.account == nil)
        #expect(settings.profileDraft == nil)
        #expect(settings.accountDeletionForm() == nil)

        var opened: [URL] = []
        _ = try await fixture.store.performSettingsAction(try settings.actionPlanner.plan(.logout)) { opened.append($0) }
        #expect(opened.map(\.lastPathComponent) == ["logout"])
        #expect(try await fixture.vault.loadSession() == nil)
        let after = fixture.store.bootstrapState
        #expect(after.settingsSurfaceViewModel.accountStatus == .signedOut)
        #expect(!after.contentState.isSessionExpired)
    }

    @MainActor
    @Test("invalid_grant with an unreadable cache still lands on sign-in under the stored account")
    func invalidGrantWithUnreadableCacheShowsSignIn() async throws {
        // Launch also shows recipes saved in the sync store, so that store is unreadable too: this launch can
        // find no saved kitchen anywhere.
        let fixture = try await Self.fixture(outcomes: [.invalidGrant], cachedRecipeIDs: [], unreadableCache: true, unreadableSync: true)
        defer { try? FileManager.default.removeItem(at: fixture.directory) }

        await fixture.store.bootstrap()

        guard case .signedOut(let content) = fixture.store.bootstrapState else {
            Issue.record("Expected the sign-in state, got \(fixture.store.bootstrapState)")
            return
        }
        Self.assertKeepsAccountScope(content)
        #expect(content.recipes.isEmpty)
    }

    @MainActor
    @Test("a refresh that fails with an unreadable cache leaves the account signed in, with Sign Out in Settings")
    func failedRefreshWithUnreadableCacheOffersSignOut() async throws {
        for outcome in [RefreshOutcome.serverError, .offline] {
            let fixture = try await Self.fixture(outcomes: [outcome], cachedRecipeIDs: [], unreadableCache: true, unreadableSync: true)
            defer { try? FileManager.default.removeItem(at: fixture.directory) }

            await fixture.store.bootstrap()

            let settings = fixture.store.bootstrapState.settingsSurfaceViewModel
            #expect(settings.accountStatus == .notLoaded, "after \(outcome)")
            #expect(!settings.accountStatus.needsSignIn)
        }
    }

    /// A session as sign-in saves it: which account it is for is only known after the first sync.
    @MainActor
    private static func signInAgain(_ fixture: Fixture) async throws {
        try await fixture.vault.saveSession(try AuthSession(
            clientID: NativeAuthSession.nativeAppClientID,
            accessToken: "sj_access_new_sign_in",
            refreshToken: "sj_refresh_new_sign_in",
            tokenType: "Bearer",
            expiresAt: now.addingTimeInterval(3_600),
            scope: NativeAuthSession.defaultScope,
            accountID: nil
        ))
        await fixture.store.bootstrap()
    }

    @MainActor
    @Test("signing out while the saved changes can't be opened shows sign-in, which works, and keeps those changes")
    func signingOutWithUnreadableSyncStoreShowsSignIn() async throws {
        let unsent = NativeQueuedMutation.shoppingAddItem(
            name: "limes",
            quantity: 1,
            unit: "each",
            categoryKey: nil,
            iconKey: nil,
            clientMutationID: "cm_unsent",
            createdAt: "2026-06-16T11:00:00.000Z"
        )
        let fixture = try await Self.fixture(outcomes: [.serverError], cachedRecipeIDs: [], queuedMutations: [unsent], lockedSyncFile: true)
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        await fixture.store.bootstrap()
        let settings = fixture.store.bootstrapState.settingsSurfaceViewModel
        #expect(settings.accountStatus.offersSignOut)

        _ = try await fixture.store.performSettingsAction(try settings.actionPlanner.plan(.logout)) { _ in }

        #expect(try await fixture.vault.loadSession() == nil)
        let signedOut = fixture.store.bootstrapState
        #expect(signedOut.settingsSurfaceViewModel.accountStatus == .signedOut)
        #expect(signedOut.shellPresentation(isShowingSettings: false) == .signedOut, "Sign In in Settings closes onto this screen")

        try await Self.signInAgain(fixture)
        let signedIn = fixture.store.bootstrapState
        #expect(signedIn.settingsSurfaceViewModel.accountStatus == .notLoaded, "signed in, with the saved kitchen still closed")

        // The file opens again, and the next launch sends what was in it.
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fixture.directory.appendingPathComponent("sync.json").path)
        let relaunch = try await Self.relaunched(from: fixture)
        #expect(try await relaunch.syncStore.loadQueue().mutations.map(\.clientMutationID) == ["cm_unsent"])
        await relaunch.store.bootstrap()
        #expect(relaunch.store.bootstrapState.shellPresentation(isShowingSettings: false) == .kitchen)
        #expect(try await relaunch.syncStore.loadQueue().mutations.isEmpty, "the change was sent once the file could be read")
    }

    @MainActor
    @Test("opening pages signed out, and signed in before a sync succeeds, leaves the account's draft for its return")
    func openingPagesBeforeTheAccountIsKnownKeepsTheDraft() async throws {
        let fixture = try await Self.fixture(outcomes: [.success], fileBackedSync: true)
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        await fixture.store.bootstrap()
        fixture.store.recordCaptureDraft(CaptureDraft(id: "draft_1", source: .text, rawText: "two eggs", imageAssetIdentifier: nil, createdAt: "2026-06-16T12:01:00.000Z"))

        try await fixture.store.performSettingsSessionOperation(.logout)
        #expect(fixture.store.bootstrapState.contentState.captureDraft == nil)
        fixture.store.recordingOpenedRoute(.kitchen)

        fixture.failure.set(URLError(.badServerResponse))
        try await Self.signInAgain(fixture)
        #expect(fixture.store.bootstrapState.contentState.trustedAccountID == nil)
        fixture.store.recordingOpenedRoute(.kitchen)

        let relaunch = try await Self.relaunched(from: fixture)
        await relaunch.store.bootstrap()
        #expect(relaunch.store.bootstrapState.contentState.trustedAccountID == "chef_ari")
        #expect(relaunch.store.bootstrapState.contentState.captureDraft?.id == "draft_1")
    }

    @MainActor
    @Test("a revocation with an unreadable cache still signs out with an empty kitchen")
    func revocationWithUnreadableCacheSignsOut() async throws {
        let fixture = try await Self.fixture(outcomes: [.revoked], unreadableCache: true, unreadableSync: true)
        defer { try? FileManager.default.removeItem(at: fixture.directory) }

        await fixture.store.bootstrap()

        guard case .signedOut(let content) = fixture.store.bootstrapState else {
            Issue.record("Expected the sign-in state, got \(fixture.store.bootstrapState)")
            return
        }
        guard case .signedOut = content.authSessionState else {
            Issue.record("Expected a revoked session to leave no account scope, got \(content.authSessionState)")
            return
        }
        #expect(!content.isSessionExpired)
        #expect(content.recipes.isEmpty)
    }

    @MainActor
    @Test("editing while the session is expired keeps the chef's snapshot, queue and drafts")
    func editingWhileExpiredKeepsTheChefsData() async throws {
        let existing = NativeQueuedMutation.shoppingAddItem(
            name: "limes",
            quantity: 1,
            unit: "each",
            categoryKey: nil,
            iconKey: nil,
            clientMutationID: "cm_before_expiry",
            createdAt: "2026-06-16T11:00:00.000Z"
        )
        let fixture = try await Self.fixture(
            outcomes: [.invalidGrant],
            queuedMutations: [existing]
        )
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        await fixture.store.bootstrap()
        Self.assertKeepsAccountScope(fixture.store.bootstrapState.contentState)

        // Edits made after the session expired: a queued shopping edit, an opened route, a draft.
        let added = NativeQueuedMutation.shoppingAddItem(
            name: "lemons",
            quantity: 2,
            unit: "each",
            categoryKey: nil,
            iconKey: nil,
            clientMutationID: "cm_after_expiry",
            createdAt: "2026-06-16T12:00:00.000Z"
        )
        try await fixture.store.queueMutation(added)
        fixture.store.recordingOpenedRoute(.recipeDetail(id: "recipe_cached", presentation: .detail))
        let draft = CaptureDraft(
            id: "draft_while_expired",
            source: .text,
            rawText: "two eggs, a cup of flour",
            imageAssetIdentifier: nil,
            createdAt: "2026-06-16T12:01:00.000Z"
        )
        fixture.store.recordCaptureDraft(draft)

        // The chef's snapshot is still the chef's, and the queue holds both edits.
        let snapshot = try await fixture.syncStore.loadSnapshot()
        #expect(snapshot.accountID == "chef_ari")
        let queue = try await fixture.syncStore.loadQueue()
        #expect(queue.mutations.map(\.clientMutationID) == ["cm_before_expiry", "cm_after_expiry"])
        let appSnapshot = try fixture.appStateStore.loadOrCreate(fallback: NativeAppSnapshot.bootstrap(
            shoppingList: nil,
            accountID: "signed-out",
            environment: .production,
            savedAt: "2026-06-16T12:02:00.000Z"
        )).value
        #expect(appSnapshot.accountID == "chef_ari")
        #expect(appSnapshot.captureDraft?.id == "draft_while_expired")
        #expect(appSnapshot.lastOpenedRoute != nil)

        // Nothing was saved under the signed-out scope, and the screen still shows the chef's work.
        let content = fixture.store.bootstrapState.contentState
        Self.assertKeepsAccountScope(content)
        #expect(content.recipes.map(\.id) == ["recipe_cached"])
        #expect(content.queuedMutations.map(\.clientMutationID).contains("cm_after_expiry"))
        #expect(content.captureDraft?.id == "draft_while_expired")

        // A relaunch while still expired restores the same work.
        await fixture.store.bootstrap()
        let relaunched = fixture.store.bootstrapState.contentState
        Self.assertKeepsAccountScope(relaunched)
        #expect(relaunched.queuedMutations.count == 2)
        #expect(relaunched.captureDraft?.id == "draft_while_expired")
        #expect(try await fixture.syncStore.loadQueue().mutations.count == 2)
    }

    @MainActor
    @Test("an expiry raised by the sync itself, after the refresh, is handled the same way")
    func expiryRaisedDuringSyncKeepsTheKitchen() async throws {
        let fixture = try await Self.fixture(outcomes: [.success])
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        fixture.failure.set(TokenRefreshError.sessionExpired)

        await fixture.store.bootstrap()

        guard case .offlineStale(let content) = fixture.store.bootstrapState else {
            Issue.record("Expected the cached kitchen with the sign-in banner, got \(fixture.store.bootstrapState)")
            return
        }
        Self.assertKeepsAccountScope(content)
        #expect(content.recipes.map(\.id) == ["recipe_cached"])
    }

    @MainActor
    @Test("an expiry found while switching environment shows the sign-in banner")
    func expiryDuringEnvironmentSwitchShowsTheBanner() async throws {
        let fixture = try await Self.fixture(outcomes: [.success])
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        await fixture.store.bootstrap()
        guard case .liveSynced(let synced) = fixture.store.bootstrapState else {
            Issue.record("Expected the first sync to work, got \(fixture.store.bootstrapState)")
            return
        }
        #expect(!synced.isSessionExpired)

        fixture.failure.set(TokenRefreshError.sessionExpired)
        await fixture.store.switchEnvironment(.production)

        let content = fixture.store.bootstrapState.contentState
        #expect(content.isSessionExpired)
        guard case .refreshRequired(let session) = content.authSessionState else {
            Issue.record("Expected the stored scope, got \(content.authSessionState)")
            return
        }
        #expect(session.accountID == "chef_ari")
    }

    @MainActor
    @Test("a revocation found while switching environment wipes the device")
    func revocationDuringEnvironmentSwitchWipesTheDevice() async throws {
        let fixture = try await Self.fixture(outcomes: [.success])
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        await fixture.store.bootstrap()

        fixture.failure.set(TokenRefreshError.sessionRevoked)
        await fixture.store.switchEnvironment(.production)

        guard case .signedOut(let content) = fixture.store.bootstrapState else {
            Issue.record("Expected the sign-in screen, got \(fixture.store.bootstrapState)")
            return
        }
        #expect(content.recipes.isEmpty)
        #expect(try await fixture.vault.loadSession() == nil)
    }

    @MainActor
    @Test("a sign-in after an expiry clears the banner")
    func signInAfterExpiryClearsTheBanner() async throws {
        let fixture = try await Self.fixture(outcomes: [.invalidGrant, .success])
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        await fixture.store.bootstrap()
        #expect(fixture.store.bootstrapState.contentState.isSessionExpired)

        // A new sign-in is a new refresh token in the vault.
        try await fixture.vault.saveSession(try AuthSession(
            clientID: NativeAuthSession.nativeAppClientID,
            accessToken: "sj_access_signed_in",
            refreshToken: "sj_refresh_signed_in",
            tokenType: "Bearer",
            expiresAt: Self.now.addingTimeInterval(3_600),
            scope: NativeAuthSession.defaultScope,
            accountID: "chef_ari"
        ))
        await fixture.store.bootstrap()

        guard case .liveSynced(let content) = fixture.store.bootstrapState else {
            Issue.record("Expected a live sync after signing in, got \(fixture.store.bootstrapState)")
            return
        }
        #expect(!content.isSessionExpired)
    }

    // MARK: Revoked on purpose

    @MainActor
    @Test("a session the chef revoked on purpose empties every store on the device, and a relaunch finds nothing")
    func revokedSessionWipesTheDevice() async throws {
        let queued = NativeQueuedMutation.shoppingAddItem(
            name: "limes",
            quantity: 1,
            unit: "each",
            categoryKey: nil,
            iconKey: nil,
            clientMutationID: "cm_revoked",
            createdAt: "2026-06-16T11:00:00.000Z"
        )
        let fixture = try await Self.fixture(outcomes: [.success], queuedMutations: [queued], fileBackedSync: true)
        defer { try? FileManager.default.removeItem(at: fixture.directory) }

        // A signed-in chef with a synced kitchen, a queued edit, a draft and a restored route on disk.
        try fixture.cacheStore.save(try NativeDurableCacheSnapshot(
            schemaVersion: NativeDurableCacheSnapshot.currentSchemaVersion,
            accountID: "chef_ari",
            environment: .production,
            createdAt: Self.now,
            records: [],
            dismissedIndicators: []
        ))
        await fixture.store.bootstrap()
        fixture.store.recordCaptureDraft(CaptureDraft(
            id: "draft_before_revoke",
            source: .text,
            rawText: "two eggs",
            imageAssetIdentifier: nil,
            createdAt: "2026-06-16T12:01:00.000Z"
        ))
        fixture.store.recordingOpenedRoute(.recipeDetail(id: "recipe_cached", presentation: .detail))
        let cacheFile = fixture.directory.appendingPathComponent("cache.json")
        let appStateFile = fixture.directory.appendingPathComponent("native-app-state.json")
        let syncFile = fixture.directory.appendingPathComponent("sync.json")
        #expect(try String(contentsOf: cacheFile, encoding: .utf8).contains("chef_ari"))
        #expect(try String(contentsOf: appStateFile, encoding: .utf8).contains("draft_before_revoke"))
        #expect(try String(contentsOf: syncFile, encoding: .utf8).contains("cm_revoked"))

        // The server now says the chef revoked this session on purpose.
        fixture.failure.set(TokenRefreshError.sessionRevoked)
        await fixture.store.bootstrap()

        guard case .signedOut(let content) = fixture.store.bootstrapState else {
            Issue.record("Expected the sign-in screen, got \(fixture.store.bootstrapState)")
            return
        }
        #expect(content.authSessionState == .signedOut)
        #expect(!content.isSessionExpired)
        #expect(content.recipes.isEmpty)
        #expect(content.queuedMutations.isEmpty)
        #expect(content.captureDraft == nil)
        #expect(try await fixture.vault.loadSession() == nil)
        #expect(try await fixture.vault.loadClientID() == nil)

        // The stores themselves are empty, not just filtered from view.
        #expect(try await fixture.syncStore.loadQueue().mutations.isEmpty)
        let snapshot = try await fixture.syncStore.loadSnapshot()
        #expect(snapshot.accountID == nil)
        #expect(snapshot.cachedRecords.isEmpty)
        #expect(snapshot.checkpoint == nil)
        let files = try [cacheFile, appStateFile, syncFile].map { try String(contentsOf: $0, encoding: .utf8) }
        for text in files {
            #expect(!text.contains("recipe_cached"))
            #expect(!text.contains("chef_ari"))
            #expect(!text.contains("cm_revoked"))
            #expect(!text.contains("draft_before_revoke"))
        }

        // A fresh app process over the same files has nothing to restore.
        let relaunch = try await Self.relaunched(from: fixture)
        await relaunch.store.bootstrap()
        guard case .signedOut(let again) = relaunch.store.bootstrapState else {
            Issue.record("Expected the sign-in screen on relaunch, got \(relaunch.store.bootstrapState)")
            return
        }
        #expect(again.recipes.isEmpty)
        #expect(again.queuedMutations.isEmpty)
        #expect(again.captureDraft == nil)
        #expect(try await relaunch.syncStore.loadQueue().mutations.isEmpty)

        // The same chef signing back in does not get the old edits back, and nothing drains to the server.
        try await fixture.vault.saveSession(try AuthSession(
            clientID: NativeAuthSession.nativeAppClientID,
            accessToken: "sj_access_new_sign_in",
            refreshToken: "sj_refresh_new_sign_in",
            tokenType: "Bearer",
            expiresAt: Self.now.addingTimeInterval(3_600),
            scope: NativeAuthSession.defaultScope,
            accountID: "chef_ari"
        ))
        let signedBackIn = try await Self.relaunched(from: fixture)
        await signedBackIn.store.bootstrap()
        let restored = signedBackIn.store.bootstrapState.contentState
        #expect(restored.queuedMutations.isEmpty)
        #expect(!restored.recipes.map(\.id).contains("recipe_cached"))
        #expect(try await signedBackIn.syncStore.loadQueue().mutations.isEmpty)
    }

    @MainActor
    @Test("a session the server refuses to refresh as revoked is cleared, and the sign-in screen shows")
    func refusedRefreshAsRevokedClearsTheSession() async throws {
        let fixture = try await Self.fixture(outcomes: [.revoked])
        defer { try? FileManager.default.removeItem(at: fixture.directory) }

        await fixture.store.bootstrap()

        guard case .signedOut(let content) = fixture.store.bootstrapState else {
            Issue.record("Expected the sign-in screen, got \(fixture.store.bootstrapState)")
            return
        }
        #expect(content.recipes.isEmpty)
        #expect(try await fixture.vault.loadSession() == nil)
        #expect(try await fixture.vault.loadClientID() == nil)
        #expect(await fixture.meanwhile.purgedAccountIDs == ["chef_ari"])
    }

    private static func nextSignIn(accountID: String = "chef_sam") throws -> AuthSession {
        try AuthSession(
            clientID: NativeAuthSession.nativeAppClientID,
            accessToken: "sj_access_next",
            refreshToken: "sj_refresh_next",
            tokenType: "Bearer",
            expiresAt: now.addingTimeInterval(3_600),
            scope: NativeAuthSession.defaultScope,
            accountID: accountID
        )
    }

    @MainActor
    private static func expectSignedIn(_ next: AuthSession, in fixture: Fixture) async throws {
        #expect(try await fixture.vault.loadSession() == next)
        guard case .liveSynced(let content) = fixture.store.bootstrapState else {
            Issue.record("Expected the new sign-in to sync, got \(fixture.store.bootstrapState)")
            return
        }
        #expect(content.authSessionState == .authenticated(next))
        #expect(content.recipes.isEmpty)
        // The emptied cache is saved for nobody, so the new account's first restore purges that placeholder too.
        let purged = await fixture.meanwhile.purgedAccountIDs.subtracting(["signed-out"])
        #expect(purged == ["chef_ari"])
    }

    @MainActor
    @Test("someone who signs in while a revoked session is wiped stays signed in and syncs", arguments: WipeMoment.allCases)
    func signInDuringTheWipeStays(moment: WipeMoment) async throws {
        let fixture = try await Self.fixture(outcomes: [.revoked])
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let next = try Self.nextSignIn()
        let (vault, store) = (fixture.vault, fixture.store)
        await fixture.meanwhile.at(moment) {
            // As the sign-in screen does: save the session, then ask for a sync, which joins the one that is wiping.
            try await vault.saveClientID(next.clientID)
            try await vault.saveSession(next)
            await store.requestSync(trigger: .launch)
        }

        await store.bootstrap()

        try await Self.expectSignedIn(next, in: fixture)
        #expect(try await vault.loadClientID() == next.clientID)
    }

    @MainActor
    private final class StopCounter {
        var count = 0
    }

    /// The wipe removes the saved setting, so Settings shows notifications off. The device has to stop taking them too.
    @MainActor
    @Test("signing back in as the same person while the session is wiped sets the device's notifications up again")
    func sameSignInDuringTheWipeSetsNotificationsUpAgain() async throws {
        let stops = StopCounter()
        let device = NativeDeviceNotifications(
            register: { throw NotificationAPNsNativeBridgeError.deviceTokenUnavailable }, stopAccepting: { stops.count += 1 }
        )
        let fixture = try await Self.fixture(outcomes: [.revoked], deviceNotifications: device)
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        device.markUpToDate(for: "chef_ari")
        let next = try Self.nextSignIn(accountID: "chef_ari")
        let vault = fixture.vault
        await fixture.meanwhile.at(.beforeTheSessionIsCleared) { try await vault.saveSession(next) }

        await fixture.store.bootstrap()
        await fixture.store.deviceRenewal?.value

        try await Self.expectSignedIn(next, in: fixture)
        #expect(stops.count == 1)
        #expect(device.isUpToDate(for: "chef_ari"))
    }

    @MainActor
    @Test("what someone makes after signing back in while their old session is wiped is saved")
    func sameSignInDuringTheWipeKeepsWhatTheyMakeNext() async throws {
        let fixture = try await Self.fixture(outcomes: [.revoked])
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let next = try Self.nextSignIn(accountID: "chef_ari")
        let vault = fixture.vault
        await fixture.meanwhile.at(.beforeTheSessionIsCleared) { try await vault.saveSession(next) }
        await fixture.store.bootstrap()
        try await Self.expectSignedIn(next, in: fixture)

        let stamp = ISO8601DateFormatter().string(from: Self.now)
        let progress = CookModeProgress(recipeID: "recipe_cached", stepIDs: ["step_recipe_cached"], startedAt: stamp)
        fixture.store.recordCookProgress(progress)

        #expect(fixture.store.bootstrapState.contentState.cookProgress(for: "recipe_cached") == progress)
        let saved = try fixture.appStateStore.loadOrCreate(fallback: NativeAppSnapshot.bootstrap(
            shoppingList: nil, accountID: "chef_ari", environment: .production, savedAt: stamp
        )).value
        #expect(saved.cookProgress(for: "recipe_cached") == progress)
    }

    @MainActor
    @Test("a layout chosen while a revoked session is wiped shows, and is not saved for the account that left")
    func layoutChosenDuringTheWipeIsNotSaved() async throws {
        let fixture = try await Self.fixture(outcomes: [.success])
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let store = fixture.store
        await store.bootstrap()
        #expect(store.bootstrapState.contentState.trustedAccountID == "chef_ari")
        let chosen = RecipeLayout(miseEnPlace: false, stepAmounts: true, notes: true, largeText: true)
        await fixture.meanwhile.at(.beforeTheSessionIsCleared) {
            await store.chooseRecipeLayout(chosen)
            let shown = await store.recipeLayout
            #expect(shown == chosen)
        }

        fixture.failure.set(TokenRefreshError.sessionRevoked)
        await store.bootstrap()

        #expect(store.bootstrapState.isGuest)
        #expect(store.recipeLayout != chosen)
        let nothingSaved = NativeAppSnapshot.bootstrap(
            shoppingList: nil, accountID: "chef_ari", environment: .production, savedAt: ISO8601DateFormatter().string(from: Self.now)
        )
        #expect(try fixture.appStateStore.loadOwn(fallback: nothingSaved) == nothingSaved)
    }

    @MainActor
    @Test("households saved by a read that ends while a revoked session is wiped don't stay on the device")
    func householdsReadDuringTheWipeDoNotStay() async throws {
        let fixture = try await Self.fixture(outcomes: [.revoked])
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let (syncStore, vault) = (fixture.syncStore, fixture.vault)
        let server = FakeHouseholdServer()
        await server.start("home", items: ["eggs"])
        let (saving, isSaving) = AsyncStream.makeStream(of: Void.self)
        let (wiped, isWiped) = AsyncStream.makeStream(of: Void.self)
        let sync = HouseholdSync(
            store: syncStore, transport: URLSessionAPITransport(session: server), configuration: .spoonjoyProduction,
            accountID: "chef_ari", environment: .production,
            isSignedIn: {
                // Asked before the read, and again about to save what it brought.
                if await !server.requests.isEmpty {
                    isSaving.finish()
                    for await _ in wiped {}
                }
                return (try? await vault.loadSession()) != nil
            }
        )
        let reading = Task {
            defer { isSaving.finish() }
            try await sync.refresh()
        }
        for await _ in saving {}
        await fixture.meanwhile.at(.beforeTheSessionIsCleared) {
            isWiped.finish()
            try await reading.value
            let saved = HouseholdSync.saved(in: try await syncStore.loadSnapshot())
            #expect(saved?.household(id: "home") != nil, "the read saved them after the wipe")
        }

        await fixture.store.bootstrap()
        // The read must end whether or not the wipe came, or the test never would.
        isWiped.finish()
        try await reading.value

        #expect(fixture.store.bootstrapState.isGuest)
        let left = try await syncStore.loadSnapshot()
        #expect(HouseholdSync.saved(in: left) == nil)
    }

    @MainActor
    @Test("a cook and a page waiting for the first sync go with a revoked session, whether or not someone signs in during the wipe", arguments: [true, false])
    func pendingLaunchRecordsGoWithTheRevokedSession(someoneSignsIn: Bool) async throws {
        let fixture = try await Self.fixture(outcomes: [.revoked], lastOpenedRoute: .kitchen)
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let next = try Self.nextSignIn()
        let vault = fixture.vault
        if someoneSignsIn {
            await fixture.meanwhile.at(.beforeTheSessionIsCleared) { try await vault.saveSession(next) }
        }
        let stamp = ISO8601DateFormatter().string(from: Self.now)
        fixture.store.recordCookProgress(CookModeProgress(recipeID: "recipe_cached", stepIDs: ["step_recipe_cached"], startedAt: stamp))
        let cookRoute = AppRoute.recipeDetail(id: "recipe_cached", presentation: .cook)
        fixture.store.recordingOpenedRoute(cookRoute)
        #expect(fixture.appStateStore.loadPendingLaunchRecords().cookProgress.count == 1)

        await fixture.store.bootstrap()

        if someoneSignsIn {
            try await Self.expectSignedIn(next, in: fixture)
        } else {
            #expect(fixture.store.bootstrapState.isGuest)
        }
        #expect(fixture.store.bootstrapState.contentState.cookProgress(for: "recipe_cached") == nil)
        let saved = try Self.appSnapshot(fixture)
        #expect(saved.cookProgress(for: "recipe_cached") == nil)
        #expect(saved.lastOpenedRoute != cookRoute.stateIdentifier)
        #expect(fixture.appStateStore.loadPendingLaunchRecords() == NativeLaunchPendingRecords())
    }

    @MainActor
    @Test("someone who signs in while an environment switch wipes a revoked session stays signed in and syncs", arguments: WipeMoment.allCases)
    func signInDuringAnEnvironmentSwitchWipeStays(moment: WipeMoment) async throws {
        let fixture = try await Self.fixture(outcomes: [.success])
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let next = try Self.nextSignIn()
        let (vault, store, failure) = (fixture.vault, fixture.store, fixture.failure)
        await store.bootstrap()
        await fixture.meanwhile.at(moment) {
            failure.set(nil)
            try await vault.saveSession(next)
            // No sync is running, so theirs finishes before the wipe does.
            await store.bootstrap()
        }

        failure.set(TokenRefreshError.sessionRevoked)
        await store.switchEnvironment(.production)
        await store.waitForSync()

        try await Self.expectSignedIn(next, in: fixture)
    }

    @MainActor
    @Test("an expired chef with queued edits but no cached recipes keeps the kitchen, not the sign-in screen")
    func expiredChefWithOnlyQueuedWorkKeepsTheWork() async throws {
        let queued = NativeQueuedMutation.shoppingAddItem(
            name: "limes",
            quantity: 1,
            unit: "each",
            categoryKey: nil,
            iconKey: nil,
            clientMutationID: "cm_only_queued",
            createdAt: "2026-06-16T11:00:00.000Z"
        )
        let fixture = try await Self.fixture(outcomes: [.invalidGrant], cachedRecipeIDs: [], queuedMutations: [queued])
        defer { try? FileManager.default.removeItem(at: fixture.directory) }

        await fixture.store.bootstrap()

        guard case .offlineStale(let content) = fixture.store.bootstrapState else {
            Issue.record("Expected the kitchen with the sign-in banner, got \(fixture.store.bootstrapState)")
            return
        }
        Self.assertKeepsAccountScope(content)
        #expect(content.queuedMutations.map(\.clientMutationID) == ["cm_only_queued"])
    }

    @MainActor
    @Test("an expired chef with only a capture draft keeps the kitchen, not the sign-in screen")
    func expiredChefWithOnlyADraftKeepsTheWork() async throws {
        let fixture = try await Self.fixture(outcomes: [.invalidGrant], cachedRecipeIDs: [])
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        try fixture.appStateStore.save(
            NativeAppSnapshot.bootstrap(
                shoppingList: nil,
                accountID: "chef_ari",
                environment: .production,
                savedAt: "2026-06-16T11:00:00.000Z"
            ).recordingCaptureDraft(
                CaptureDraft(id: "draft_only", source: .text, rawText: "a cup of flour", imageAssetIdentifier: nil, createdAt: "2026-06-16T11:00:00.000Z"),
                savedAt: "2026-06-16T11:00:00.000Z"
            )
        )

        await fixture.store.bootstrap()

        guard case .offlineStale(let content) = fixture.store.bootstrapState else {
            Issue.record("Expected the kitchen with the sign-in banner, got \(fixture.store.bootstrapState)")
            return
        }
        #expect(content.captureDraft?.id == "draft_only")
    }

    // MARK: Refusals that are not the token's

    @MainActor
    @Test("an HTML 403, a 404 and a 413 are transient: the session and the cached kitchen stay")
    func nonOAuthFourHundredsDoNotSignTheChefOut() async throws {
        for outcome in [RefreshOutcome.htmlForbidden, .notFound, .payloadTooLarge] {
            let fixture = try await Self.fixture(outcomes: [outcome, .success])
            defer { try? FileManager.default.removeItem(at: fixture.directory) }

            await fixture.store.bootstrap()

            guard case .syncFailed(let content, _) = fixture.store.bootstrapState else {
                Issue.record("Expected a retryable failure for \(outcome), got \(fixture.store.bootstrapState)")
                return
            }
            #expect(!content.isSessionExpired)
            #expect(content.recipes.map(\.id) == ["recipe_cached"])
            #expect(try await fixture.vault.loadSession()?.refreshToken == "sj_refresh_dead")

            await fixture.store.bootstrap()
            guard case .liveSynced = fixture.store.bootstrapState else {
                Issue.record("Expected the retry to sync for \(outcome), got \(fixture.store.bootstrapState)")
                return
            }
        }
    }

    // MARK: Transient failure

    @MainActor
    @Test("a server error keeps the session and the cached kitchen, and a retry recovers")
    func serverErrorKeepsSessionAndRetries() async throws {
        let fixture = try await Self.fixture(outcomes: [.serverError, .success])
        defer { try? FileManager.default.removeItem(at: fixture.directory) }

        await fixture.store.bootstrap()

        guard case .syncFailed(let content, _) = fixture.store.bootstrapState else {
            Issue.record("Expected a retryable failure, got \(fixture.store.bootstrapState)")
            return
        }
        #expect(content.recipes.map(\.id) == ["recipe_cached"])
        #expect(content.authSessionState != .signedOut)
        #expect(try await fixture.vault.loadSession()?.refreshToken == "sj_refresh_dead")

        await fixture.store.bootstrap()
        guard case .liveSynced(let synced) = fixture.store.bootstrapState else {
            Issue.record("Expected the retry to sync, got \(fixture.store.bootstrapState)")
            return
        }
        #expect(synced.authSessionState != .signedOut)
        #expect(try await fixture.vault.loadSession()?.refreshToken == "sj_refresh_refreshed")
    }

    @MainActor
    @Test("a relaunch with no network shows the cached kitchen under the stored account")
    func offlineRelaunchShowsCachedKitchen() async throws {
        let fixture = try await Self.fixture(outcomes: [.offline])
        defer { try? FileManager.default.removeItem(at: fixture.directory) }

        await fixture.store.bootstrap()

        guard case .offlineStale(let content) = fixture.store.bootstrapState else {
            Issue.record("Expected the offline kitchen, got \(fixture.store.bootstrapState)")
            return
        }
        #expect(content.recipes.map(\.id) == ["recipe_cached"])
        #expect(content.authSessionState != .signedOut)
        #expect(try await fixture.vault.loadSession() != nil)
    }

    // MARK: Restored routes

    @MainActor
    @Test("a restored editor route is dropped, and a restored recipe that is cached is kept")
    func restoredRoutesAreValidated() async throws {
        let editor = try await Self.fixture(outcomes: [.success], lastOpenedRoute: .recipeEditor(id: nil))
        defer { try? FileManager.default.removeItem(at: editor.directory) }
        await editor.store.bootstrap()
        #expect(editor.store.restoredRoute == nil)

        let detail = try await Self.fixture(
            outcomes: [.success],
            lastOpenedRoute: .recipeDetail(id: "recipe_cached", presentation: .detail)
        )
        defer { try? FileManager.default.removeItem(at: detail.directory) }
        await detail.store.bootstrap()
        #expect(detail.store.restoredRoute == .recipeDetail(id: "recipe_cached", presentation: .detail))

        let missing = try await Self.fixture(
            outcomes: [.success],
            lastOpenedRoute: .recipeDetail(id: "recipe_deleted", presentation: .detail)
        )
        defer { try? FileManager.default.removeItem(at: missing.directory) }
        await missing.store.bootstrap()
        #expect(missing.store.restoredRoute == nil)
    }

    /// A guest's cook goes only into the account they signed in to from that recipe, and never over a cook it has.
    @MainActor
    @Test("signing in from a recipe takes its unfinished cook into the account, unless the account has its own")
    func guestCookGoesWithTheAccount() async throws {
        let fixture = try await Self.fixture(outcomes: [.success])
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let stamp = ISO8601DateFormatter().string(from: Self.now)
        func cook(_ id: String, on step: String) throws -> CookModeProgress {
            try CookModeProgress(recipeID: id, stepIDs: ["one", "two", "three"], startedAt: stamp).selectingStep(id: step, updatedAt: stamp)
        }
        let guest = GuestRecipeStore(directory: nil, server: URL(string: "https://spoonjoy.app")!)
        let soup = try cook("soup", on: "two")
        guest.record(soup)
        guest.signingIn(from: "soup")
        guest.handOver(to: fixture.store, clock: CookTimerClock())
        #expect(guest.progress(for: "soup") == soup, "it waits until the account is open")

        await fixture.store.bootstrap()
        func theirs(_ id: String) -> CookModeProgress? {
            fixture.store.bootstrapState.contentState.cookProgress(for: id)
        }
        guest.handOver(to: fixture.store, clock: CookTimerClock())
        #expect(theirs("soup") == soup)
        #expect(guest.progress(for: "soup") == nil)

        // Signed in from the sign-in screen, nothing goes.
        guest.record(try cook("bread", on: "two"))
        guest.signingIn(from: nil)
        guest.handOver(to: fixture.store, clock: CookTimerClock())
        #expect(theirs("bread") == nil)

        // The account is already cooking the soup.
        guest.record(try cook("soup", on: "three"))
        guest.signingIn(from: "soup")
        guest.handOver(to: fixture.store, clock: CookTimerClock())
        #expect(theirs("soup") == soup)

        // The account cleared its cook of the soup, so there is none to keep.
        fixture.store.recordCookProgress(soup.clearingProgress(at: stamp))
        let later = try cook("soup", on: "three")
        guest.record(later)
        guest.signingIn(from: "soup")
        guest.handOver(to: fixture.store, clock: CookTimerClock())
        #expect(theirs("soup") == later)

        // A cook the guest cleared is none to go on with. Only its servings go: a step would be a cook under way to the
        // server, and a cook replaced now would hide one the account has on another device.
        let cleared = try cook("beans", on: "two").clearingProgress(at: stamp)
        guest.record(cleared)
        guest.signingIn(from: "beans")
        guest.handOver(to: fixture.store, clock: CookTimerClock())
        #expect(theirs("beans") == nil)
        guest.record(cleared.settingScaleFactor(3, updatedAt: stamp))
        guest.signingIn(from: "beans")
        guest.handOver(to: fixture.store, clock: CookTimerClock())
        let beans = try #require(theirs("beans"))
        #expect(beans.scaleFactor == 3)
        #expect(!beans.syncProgress.holdsACook)
        #expect(CookingNowBoard.endedCooks(progress: ["beans": beans]).isEmpty)

        // The account's own step stays where its cook left it.
        fixture.store.recordCookProgress(cleared)
        guest.record(CookModeProgress(recipeID: "beans", stepIDs: ["one", "two", "three"], startedAt: stamp).settingScaleFactor(2, updatedAt: stamp))
        guest.signingIn(from: "beans")
        guest.handOver(to: fixture.store, clock: CookTimerClock())
        #expect(theirs("beans")?.currentStepID == "two")
        #expect(theirs("beans")?.scaleFactor == 2)

        // A finished cook is over, so there is nothing to take.
        guest.record(try cook("stock", on: "two").finishing(at: stamp))
        guest.signingIn(from: "stock")
        guest.handOver(to: fixture.store, clock: CookTimerClock())
        #expect(theirs("stock") == nil)
    }

    /// A step timer starts a cook with nothing checked and no page turned (#728).
    @MainActor
    @Test("a cook with only its timer started goes with the account too, and is kept when it is the account's")
    func timedCookGoesWithTheAccount() async throws {
        let fixture = try await Self.fixture(outcomes: [.success])
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        await fixture.store.bootstrap()
        let account = try #require(fixture.store.bootstrapState.contentState.trustedAccountID)
        func cook(_ id: String, startedAt: String) -> CookModeProgress {
            CookModeProgress(recipeID: id, stepIDs: ["one", "two"], startedAt: startedAt)
        }
        func theirs(_ id: String) -> CookModeProgress? {
            fixture.store.bootstrapState.contentState.cookProgress(for: id)
        }
        let guest = GuestRecipeStore(directory: nil, server: URL(string: "https://spoonjoy.app")!)
        var clock = CookTimerClock()
        func time(_ cook: CookModeProgress, for owner: String) {
            clock.start(alarmID: UUID(), duration: 600, now: Self.now, startedIn: .init(owner: owner, recipeID: cook.recipeID, cook: cook.startedAt, at: Self.now))
        }

        // Whether the timers have gone to the account yet or not.
        for (id, owner) in [("soup", GuestRecipeStore.timerOwner), ("beans", account)] {
            let timed = cook(id, startedAt: "2026-06-02T00:00:00Z")
            time(timed, for: owner)
            guest.record(timed)
            guest.signingIn(from: id)
            guest.handOver(to: fixture.store, clock: clock)
            #expect(theirs(id) == timed)
            #expect(guest.progress(for: id) == nil)
        }

        let kept = cook("rice", startedAt: "2026-06-01T00:00:00Z")
        fixture.store.recordCookProgress(kept)
        time(kept, for: account)
        guest.record(try cook("rice", startedAt: "2026-06-02T00:00:00Z").selectingStep(id: "two", updatedAt: "2026-06-02T00:00:00Z"))
        guest.signingIn(from: "rice")
        guest.handOver(to: fixture.store, clock: clock)
        #expect(theirs("rice") == kept)
    }

    // A link that cold-launches the app (a Live Activity tap, a Siri result, a universal link) records its route
    // before the launch has read the stored session. That write used to replace the chef's saved state with an
    // empty signed-out snapshot, so cook mode reopened on step 1 with nothing checked.
    @MainActor
    @Test("a route or cook progress recorded before the launch restore keeps the chef's saved state")
    func recordingBeforeLaunchRestoreKeepsTheChefsSavedState() async throws {
        let fixture = try await Self.fixture(outcomes: [.invalidGrant], lastOpenedRoute: .kitchen)
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let stamp = ISO8601DateFormatter().string(from: Self.now)
        let saved = CookModeProgress(recipeID: "recipe_cached", completedStepIDs: ["step_recipe_cached"], currentStepID: "step_recipe_cached")
        try fixture.appStateStore.save(Self.appSnapshot(fixture).updatingCookProgress(saved, savedAt: stamp))

        let cookRoute = AppRoute.recipeDetail(id: "recipe_cached", presentation: .cook)
        fixture.store.recordingOpenedRoute(cookRoute)
        // Pending progress carries the time it was made; launch replay drops a record without one.
        let other = CookModeProgress(recipeID: "recipe_other", stepIDs: ["step_recipe_other"], startedAt: stamp)
        fixture.store.recordCookProgress(other)

        let beforeRestore = try Self.appSnapshot(fixture)
        #expect(beforeRestore.accountID == "chef_ari")
        #expect(beforeRestore.cookProgress(for: "recipe_cached") == saved)
        #expect(beforeRestore.cookProgress(for: "recipe_other") == nil)
        #expect(beforeRestore.lastOpenedRoute == AppRoute.kitchen.stateIdentifier)

        await fixture.store.bootstrap()

        let afterRestore = try Self.appSnapshot(fixture)
        #expect(afterRestore.accountID == "chef_ari")
        #expect(afterRestore.cookProgress(for: "recipe_cached") == saved)
        #expect(afterRestore.cookProgress(for: "recipe_other") == other)
        #expect(afterRestore.lastOpenedRoute == cookRoute.stateIdentifier)
    }

    // Cook progress recorded before the launch restore waited only in memory, so an app killed before the
    // restore finished (a cold launch from the Live Activity, then a swipe-away) lost the step the chef reached.
    @MainActor
    @Test("cook progress recorded before the launch restore survives the app being killed")
    func cookProgressBeforeLaunchRestoreSurvivesAKill() async throws {
        let fixture = try await Self.fixture(outcomes: [.success], lastOpenedRoute: .kitchen, fileBackedSync: true)
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let stamp = ISO8601DateFormatter().string(from: Self.now)
        let stepOne = CookModeProgress(recipeID: "recipe_cached", completedStepIDs: [], currentStepID: "step_recipe_cached")
        try fixture.appStateStore.save(Self.appSnapshot(fixture).updatingCookProgress(stepOne, savedAt: stamp))

        let stepTwo = try CookModeProgress(recipeID: "recipe_cached", stepIDs: ["step_recipe_cached"], startedAt: stamp)
            .markingStepCompleted("step_recipe_cached", updatedAt: stamp)
        fixture.store.recordCookProgress(stepTwo)
        let cookRoute = AppRoute.recipeDetail(id: "recipe_cached", presentation: .cook)
        fixture.store.recordingOpenedRoute(cookRoute)
        #expect(try Self.appSnapshot(fixture).cookProgress(for: "recipe_cached") == stepOne)

        // Killed here: the first store never restores. A new process over the same files does.
        let relaunched = try await Self.relaunched(from: fixture)
        await relaunched.store.bootstrap()

        let afterRestore = try Self.appSnapshot(fixture)
        #expect(afterRestore.accountID == "chef_ari")
        #expect(afterRestore.cookProgress(for: "recipe_cached") == stepTwo)
        #expect(afterRestore.lastOpenedRoute == cookRoute.stateIdentifier)
        #expect(fixture.appStateStore.loadPendingLaunchRecords() == NativeLaunchPendingRecords())

        // A third launch has nothing left to replay, so it keeps what the second one saved.
        let third = try await Self.relaunched(from: fixture)
        await third.store.bootstrap()
        #expect(try Self.appSnapshot(fixture).cookProgress(for: "recipe_cached") == stepTwo)
    }

    // A clear that failed left an earlier launch's record behind; replaying it every launch rewound the cook.
    @MainActor
    @Test("a leftover pending record older than the saved progress does not rewind the cook")
    func leftoverPendingRecordDoesNotRewind() async throws {
        let fixture = try await Self.fixture(outcomes: [.success], lastOpenedRoute: .kitchen, fileBackedSync: true)
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let formatter = ISO8601DateFormatter()
        let stepOne = try CookModeProgress(recipeID: "recipe_cached", stepIDs: ["s1", "s2"], startedAt: formatter.string(from: Self.now.addingTimeInterval(-600)))
            .selectingStep(id: "s1", updatedAt: formatter.string(from: Self.now.addingTimeInterval(-300)))
        let stepTwo = try stepOne.selectingStep(id: "s2", updatedAt: formatter.string(from: Self.now.addingTimeInterval(-60)))
        try fixture.appStateStore.save(Self.appSnapshot(fixture).updatingCookProgress(stepTwo, savedAt: formatter.string(from: Self.now)))
        try fixture.appStateStore.savePendingLaunchRecords(NativeLaunchPendingRecords(cookProgress: [stepOne]))

        let relaunched = try await Self.relaunched(from: fixture)
        await relaunched.store.bootstrap()

        #expect(try Self.appSnapshot(fixture).cookProgress(for: "recipe_cached") == stepTwo)
    }

    @MainActor
    private static func appSnapshot(_ fixture: Fixture) throws -> NativeAppSnapshot {
        try fixture.appStateStore.loadOrCreate(fallback: NativeAppSnapshot.bootstrap(
            shoppingList: nil,
            accountID: "signed-out",
            environment: .production,
            savedAt: ISO8601DateFormatter().string(from: now)
        )).value
    }

    // MARK: Sync age

    @MainActor
    @Test("Settings is not called out of date right after a live sync")
    func settingsFreshAfterLiveSync() async throws {
        let fixture = try await Self.fixture(outcomes: [.success])
        defer { try? FileManager.default.removeItem(at: fixture.directory) }

        await fixture.store.bootstrap()

        guard case .liveSynced(let content) = fixture.store.bootstrapState else {
            Issue.record("Expected a live sync, got \(fixture.store.bootstrapState)")
            return
        }
        #expect(content.lastSyncedAt != nil)
        #expect(content.settingsSurfaceViewModel(now: { Self.now }).offlineIndicator.display == .synced)
    }

    @MainActor
    @Test("a saved kitchen is out of date only by its real sync age")
    func savedKitchenAgeComesFromTheCheckpoint() async throws {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        // Both launches are online (the server answers, with an error), so Settings judges the saved
        // kitchen by the age of its last sync alone. Ages are measured on the fixture's fixed clock, so a
        // slow runner between building the fixture and bootstrapping cannot add to them (#253).
        let recent = try await Self.fixture(
            outcomes: [.serverError],
            checkpointUpdatedAt: formatter.string(from: Self.now.addingTimeInterval(-60))
        )
        defer { try? FileManager.default.removeItem(at: recent.directory) }
        await recent.store.bootstrap()
        let recentContent = recent.store.bootstrapState.contentState
        #expect(recentContent.lastSyncedAt != nil)
        #expect(recentContent.settingsSurfaceViewModel(now: { Self.now }).offlineIndicator.display == .synced)

        let old = try await Self.fixture(
            outcomes: [.serverError],
            checkpointUpdatedAt: formatter.string(from: Self.now.addingTimeInterval(-3_600))
        )
        defer { try? FileManager.default.removeItem(at: old.directory) }
        await old.store.bootstrap()
        #expect(old.store.bootstrapState.contentState.settingsSurfaceViewModel(now: { Self.now }).offlineIndicator.display == .stale(domain: .settings))
    }
}

/// A sync store whose saved snapshot cannot be read, as when its file is damaged. It holds no queue or
/// checkpoint, and writes go nowhere.
private actor UnreadableSnapshotSyncStore: NativeSyncStore {
    func loadSnapshot() throws -> NativeSyncSnapshot {
        throw NativeSyncStoreError.unavailable("saved sync snapshot unreadable")
    }

    func loadQueue() throws -> NativeMutationQueue {
        NativeMutationQueue()
    }

    func saveQueue(_: NativeMutationQueue) throws {}

    func saveQueue(_: NativeMutationQueue, accountID _: String?, environment _: NativeCacheEnvironment?) throws {}

    func saveQueue(
        _: NativeMutationQueue,
        accountID _: String?,
        environment _: NativeCacheEnvironment?,
        upsertingCachedRecords _: [NativeSyncCachedRecord],
        deletingCachedRecordKeys _: Set<String>
    ) throws {}

    func loadCheckpoint() throws -> NativeSyncCheckpoint {
        throw NativeSyncStoreError.missingCheckpoint
    }

    func saveCheckpoint(_: NativeSyncCheckpoint) throws {}

    func clearCheckpoint() throws {}

    func appendTombstone(_: NativeSyncTombstone) throws {}

    func cachedRecord(kind _: NativeSyncEntryKind, resourceID _: String) throws -> NativeSyncCachedRecord? {
        nil
    }

    func apply(syncData _: NativeSyncData, validatedAt _: Date) throws -> NativeSyncApplyResult {
        NativeSyncApplyResult(upsertedCacheKeys: [], removedCacheKeys: [], tombstones: [])
    }

    func updateQueue(
        accountID _: String?,
        environment _: NativeCacheEnvironment?,
        _ transform: @Sendable (NativeSyncSnapshot) throws -> NativeQueueUpdate
    ) throws -> NativeQueueUpdate {
        try transform(.empty)
    }

    func queuedMutations(accountID _: String?, environment _: NativeCacheEnvironment?) throws -> [NativeQueuedMutation] {
        []
    }

    func forgetAccount(_: String, environment _: NativeCacheEnvironment) throws -> NativeMutationQueue {
        NativeMutationQueue()
    }
}
