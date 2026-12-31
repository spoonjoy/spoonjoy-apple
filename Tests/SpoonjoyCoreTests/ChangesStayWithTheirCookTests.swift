import Foundation
import Testing
@testable import SpoonjoyCore

/// A change on its way to the server when another cook signs in on the same device. It may reach the account of the cook
/// who made it, or wait, but never the next cook's account. Everything goes out as the app sends it.
@MainActor
@Suite("A change reaches only the account of the cook who made it")
struct ChangesStayWithTheirCookTests {
    nonisolated private static let now = Date(timeIntervalSince1970: 1_780_400_000)

    /// Each way the store sends a change straight away.
    enum Send: CaseIterable, Sendable {
        case recipeChange, newRecipe, setting, recipeImport

        @MainActor func start(on store: NativeLiveAppStore) async throws {
            let request = try ChangesStayWithTheirCookTests.change.requestBuilder()
            switch self {
            case .recipeChange: try await store.executeRecipeEditorRequest(request)
            case .newRecipe: _ = try await store.executeRecipeCreateRequest(request)
            case .setting: _ = try await store.executeSettingsActionRequest(request, responseHandling: .refreshInBackground)
            case .recipeImport: _ = try await store.executeCaptureImportRequest(request)
            }
        }
    }

    nonisolated private static let change = NativeQueuedMutation.recipeDelete(
        recipeID: "ari_soup", clientMutationID: "cm_ari", createdAt: "2026-06-01T12:00:00.000Z"
    )

    /// Each cook's token names them: "ari" holds "sj_ari". A cook who has just signed in has no account on the session yet.
    nonisolated private static func session(_ cook: String, account: String? = nil, hasAccount: Bool = true, hasEnded: Bool = false, savedWorkID: String? = nil) throws -> AuthSession {
        try AuthSession(
            clientID: "client_live", accessToken: "sj_\(cook)", refreshToken: "refresh_\(cook)", tokenType: "Bearer",
            expiresAt: now.addingTimeInterval(hasEnded ? -1 : 600), scope: NativeAuthSession.defaultScope, accountID: hasAccount ? account ?? cook : nil,
            savedWorkID: savedWorkID ?? "sign-in-\(cook)"
        )
    }

    private struct Kitchen {
        let store: NativeLiveAppStore
        let engine: NativeSyncEngine
        let syncStore: InMemoryNativeSyncStore
        let server: HeldKitchenServer
        let cookServer: HeldCookServer
        let vault: NamesKeptVault
        let revoking: Gate
        let search: PurgedSearch
        let readingSettings: Gate
        let serverChoice: ServerChoice
        /// Where the app keeps its files.
        let directory: URL
        var cacheStore: NativeDurableCacheStore { NativeDurableCacheStore(fileURL: directory.appendingPathComponent("cache.json")) }
        var appStateStore: NativeAppStateStore { NativeAppStateStore(fileURL: directory.appendingPathComponent("state/native-app-state.json")) }
        var photos: NativeStagedMediaDirectory { NativeStagedMediaDirectory(directoryURL: directory.appendingPathComponent("photos")) }

        /// The session on this device is Bea's now, and Ari's token is worth nothing.
        func signInBea(hasAccount: Bool = true) async throws {
            await server.end("sj_ari")
            try await vault.saveSession(try ChangesStayWithTheirCookTests.session("bea", hasAccount: hasAccount))
        }

        /// Opens the app as Ari. Without a connection it can't learn his account.
        @MainActor func open(knowsAccount: Bool = true) async throws {
            if !knowsAccount { await server.goOffline() }
            await store.bootstrap()
            await server.comeBack()
            try #require((store.bootstrapState.contentState.sessionAccountID != nil) == knowsAccount)
        }

        /// Signs a cook in and waits for their kitchen.
        @MainActor func open(as cook: String) async throws {
            try await vault.saveSession(try ChangesStayWithTheirCookTests.session(cook))
            await store.bootstrap()
            await store.waitForSyncAndMealPlan()
        }

        /// Saves the cache file as one cook's, with other cooks who still get notifications on this device.
        func saveCache(for cook: String, notifying others: [String] = []) throws {
            try cacheStore.save(NativeDurableCacheSnapshot(
                schemaVersion: NativeDurableCacheSnapshot.currentSchemaVersion, accountID: cook, environment: .production,
                createdAt: ChangesStayWithTheirCookTests.now, records: [try ChangesStayWithTheirCookTests.notifications(for: cook)],
                dismissedIndicators: [], otherAccountsDeviceNotifications: try others.map(ChangesStayWithTheirCookTests.notifications)
            ))
        }

        func waitUntilSignedOut() async throws {
            let deadline = ContinuousClock.now + .seconds(60)
            while try await vault.loadSession() != nil {
                try #require(ContinuousClock.now < deadline, "nobody was signed out")
                try await Task.sleep(for: .milliseconds(5))
            }
        }

        /// Adds a change that waits to be sent to the queue of the cook using the app.
        func wait(_ clientMutationID: String, for cook: String) async throws {
            try await wait(.cookbookCreate(clientMutationID: clientMutationID, title: "Weeknights", createdAt: "2026-06-01T12:00:00.000Z"), for: cook)
        }

        func wait(_ waiting: NativeQueuedMutation, for cook: String) async throws {
            try waiting.saveStagedMedia(to: photos)
            try await syncStore.updateQueue(accountID: cook, environment: .production) {
                NativeQueueUpdate(queue: try NativeMutationQueue(mutations: $0.queue.mutations + [waiting]))
            }
        }

        func saveHouseholds(of cook: String) async throws {
            try await syncStore.updateQueue(accountID: cook, environment: .production) {
                NativeQueueUpdate(queue: $0.queue, upsertingCachedRecords: [
                    NativeSyncCachedRecord(kind: .households, resourceID: HouseholdSync.recordID, payload: try JSONValue.encoded(Households.unread), serverRevision: nil),
                ])
            }
        }

        /// Saves a cook's unfinished cook log, as when they are the one using the app.
        @discardableResult
        func saveDraft(of cook: String, photo: NativeStagedMediaUpload? = nil) throws -> NativeAppSnapshot {
            if let photo { try photos.save(photo) }
            let savedAt = "2026-06-01T12:00:00.000Z"
            let snapshot = NativeAppSnapshot.bootstrap(shoppingList: nil, accountID: cook, environment: .production, savedAt: savedAt)
                .updatingSpoonCookLogDraft(SpoonCookLogDraftState(
                    recipeID: "\(cook)_bread", note: "Needs salt", nextTime: nil, stagedPhoto: photo, useAsRecipeCover: false, updatedAt: savedAt
                ), forRecipeID: "\(cook)_bread", savedAt: savedAt)
            try appStateStore.save(snapshot)
            return snapshot
        }

        /// What the app state file holds for a cook, in use or set aside.
        func savedWork(of cook: String) throws -> NativeAppSnapshot? {
            let nothing = NativeAppSnapshot.bootstrap(shoppingList: nil, accountID: cook, environment: .production, savedAt: "x")
            let saved = try appStateStore.loadOwn(fallback: nothing)
            return saved == nothing ? nil : saved
        }

        /// What the app shows and keeps for the cook using it.
        @MainActor func kept() async throws -> Kept {
            let content = store.bootstrapState.contentState
            let saved = await syncStore.loadSnapshot()
            return Kept(
                recipes: content.recipes.map(\.id),
                signedIn: content.authSessionState,
                session: try await vault.loadSession(),
                savedFor: saved.accountID,
                waiting: saved.queue.mutations.map(\.clientMutationID),
                saved: saved.cachedRecords,
                cache: try cacheStore.loadOrRecover(fallback: NativeDurableCacheSnapshot(
                    schemaVersion: NativeDurableCacheSnapshot.currentSchemaVersion, accountID: "none", environment: .production,
                    createdAt: ChangesStayWithTheirCookTests.now, records: [], dismissedIndicators: []
                )).value,
                appState: try appStateStore.loadOrCreate(fallback: NativeAppSnapshot.bootstrap(shoppingList: nil, accountID: "none", savedAt: "x")).value
            )
        }

        @MainActor func sync(ariHasAccount: Bool = true, scope: NativeSyncExecutionScope) async throws -> NativeSyncReport {
            try await engine.bootstrapAndDrain(
                configuration: APIClientConfiguration(
                    baseURL: APIClientConfiguration.spoonjoyProduction.baseURL,
                    session: try ChangesStayWithTheirCookTests.session("ari", hasAccount: ariHasAccount)
                ),
                trigger: .foreground,
                scope: scope
            )
        }
    }

    private struct Kept: Equatable {
        let recipes: [String]
        let signedIn: NativeAuthSessionState
        let session: AuthSession?
        let savedFor: String?
        let waiting: [String]
        let saved: [NativeSyncCachedRecord]
        let cache: NativeDurableCacheSnapshot
        let appState: NativeAppSnapshot
    }

    private static func withKitchen(
        ariHasAccount: Bool = true, queued: [NativeQueuedMutation] = [], readsSettings: Bool = false, _ body: @MainActor (Kitchen) async throws -> Void
    ) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("spoonjoy-own-cook-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let server = HeldKitchenServer()
        let cookServer = HeldCookServer()
        let configuration = APIClientConfiguration.spoonjoyProduction
        let vault = NamesKeptVault()
        let revoking = Gate()
        let readingSettings = Gate()
        let search = PurgedSearch()
        let serverChoice = ServerChoice()
        try await vault.saveClientID("client_live")
        try await vault.saveSession(try session("ari", hasAccount: ariHasAccount))
        let tokens = OAuthTokenResponse(accessToken: "sj_ari-renewed", refreshToken: "refresh_new", tokenType: "Bearer", expiresIn: 3_600, scope: NativeAuthSession.defaultScope)
        let repository = NativeAuthSessionRepository(
            vault: vault, clientName: "Spoonjoy Apple Tests", registerClient: { _, _ in "client_live" },
            exchangeCode: { _, _, _, _ in tokens }, refresh: { _, _ in
                try await server.renew()
                return tokens
            }, revoke: { _, _ in await revoking.pass() }, serverBaseURL: configuration.baseURL,
            isChosenServer: { serverChoice.isThisServer }, now: { now }
        )
        let syncStore = InMemoryNativeSyncStore(
            accountID: ariHasAccount ? "ari" : nil, environment: ariHasAccount ? .production : nil,
            checkpoint: nil, queue: try NativeMutationQueue(mutations: queued)
        )
        let engine = NativeSyncEngine(
            store: syncStore,
            transport: URLSessionNativeSyncTransport.refreshing(repository, baseURL: configuration.baseURL, session: server),
            clock: { now }
        )
        let stateFile = directory.appendingPathComponent("state/native-app-state.json")
        let fetchSettings: NativeSettingsSurfaceFetchOperation = { _, _, _, _, _ in
            await readingSettings.pass()
            return SettingsSurfaceResult(data: SettingsSurfaceData(
                account: nil, notifications: nil, apiTokens: [], oauthConnections: [], environment: .production,
                offline: .available(snapshotCount: 1, lastRestoredAt: nil), source: .live(requestID: "req", validatedAt: now)
            ), persistedRecords: [])
        }
        let store = NativeLiveAppStore(dependencies: NativeLiveAppStoreDependencies(
            authSessionRepository: repository,
            cacheStore: NativeDurableCacheStore(fileURL: directory.appendingPathComponent("cache.json")),
            syncStore: syncStore,
            syncEngine: engine,
            syncTriggerCoordinator: NativeSyncTriggerCoordinator(runner: engine, configuration: configuration),
            appStateStoreProvider: { NativeAppStateStore(fileURL: stateFile) },
            configuration: configuration,
            cacheEnvironment: .production,
            recipeEditorAPITransport: { URLSessionAPITransport(session: server, authenticationRefresher: $0) },
            settingsSurfaceFetch: readsSettings ? fetchSettings : nil,
            stagedMediaDirectory: NativeStagedMediaDirectory(directoryURL: directory.appendingPathComponent("photos")),
            chefProfileEntityIndexPurge: { await search.purged(of: $0.accountID) },
            cookSessionClient: { CookClient(server: cookServer, token: $0.bearerToken ?? "") },
            now: { now }
        ))
        try await body(Kitchen(
            store: store, engine: engine, syncStore: syncStore, server: server, cookServer: cookServer, vault: vault,
            revoking: revoking, search: search, readingSettings: readingSettings, serverChoice: serverChoice, directory: directory
        ))
    }

    // MARK: Sent straight away

    @Test("a change refused after its cook signed out isn't sent as the next cook", arguments: Send.allCases, [true, false])
    func anotherCookSignsInWhileSending(_ send: Send, beaHasAccount: Bool) async throws {
        try await Self.withKitchen { kitchen in
            await kitchen.store.bootstrap()
            await kitchen.server.hold(.changes)
            let sending = Task { @MainActor in try await send.start(on: kitchen.store) }
            try await kitchen.server.waitUntilHeld()

            try await kitchen.store.performSettingsSessionOperation(.signOutLocally)
            try await kitchen.signInBea(hasAccount: beaHasAccount)
            await kitchen.server.answer()

            await #expect(throws: (any Error).self) { try await sending.value }
            #expect(await kitchen.server.changes == ["sj_ari"], "nothing was sent as the next cook")
        }
    }

    @Test("a change that finds no connection after its cook signed out isn't one to save for later", arguments: Send.allCases)
    func connectionLostAfterSigningOut(_ send: Send) async throws {
        try await Self.withKitchen { kitchen in
            await kitchen.store.bootstrap()
            await kitchen.server.hold(.changes)
            let sending = Task { @MainActor in try await send.start(on: kitchen.store) }
            try await kitchen.server.waitUntilHeld()

            try await kitchen.store.performSettingsSessionOperation(.signOutLocally)
            try await kitchen.signInBea()
            await kitchen.server.goOffline()
            await kitchen.server.answer()

            // The screens save an offline change in the queue of whoever is signed in by then.
            let failure = await #expect(throws: (any Error).self) { try await sending.value }
            #expect((failure as? APITransportError)?.isOffline != true)
        }
    }

    @Test("a change isn't sent at all when the session is already another cook's", arguments: Send.allCases, [
        (ari: true, bea: true), (ari: true, bea: false), (ari: false, bea: true), (ari: false, bea: false),
    ])
    func anotherCookSignsInBeforeSending(_ send: Send, hasAccount: (ari: Bool, bea: Bool)) async throws {
        try await Self.withKitchen(ariHasAccount: hasAccount.ari) { kitchen in
            try await kitchen.open(knowsAccount: hasAccount.ari)
            try await kitchen.signInBea(hasAccount: hasAccount.bea)

            await #expect(throws: (any Error).self) { try await send.start(on: kitchen.store) }
            #expect(await kitchen.server.changes == [])
        }
    }

    @Test("a cook whose own token was renewed meanwhile still has the change made", arguments: Send.allCases, [true, false])
    func ownRenewedToken(_ send: Send, hasAccount: Bool) async throws {
        try await Self.withKitchen(ariHasAccount: hasAccount) { kitchen in
            try await kitchen.open(knowsAccount: hasAccount)
            await kitchen.server.end("sj_ari")

            try await send.start(on: kitchen.store)
            #expect(await kitchen.server.changes == ["sj_ari", "sj_ari-renewed"])
        }
    }

    @Test("a change that finds no connection after another window signed someone in isn't one to save for later", arguments: Send.allCases)
    func connectionLostAfterAnotherWindowSignedIn(_ send: Send) async throws {
        try await Self.withKitchen { kitchen in
            await kitchen.store.bootstrap()
            await kitchen.server.hold(.changes)
            let sending = Task { @MainActor in try await send.start(on: kitchen.store) }
            try await kitchen.server.waitUntilHeld()

            try await kitchen.signInBea()
            await kitchen.store.bootstrap()
            await kitchen.server.goOffline()
            await kitchen.server.answer()

            let failure = await #expect(throws: (any Error).self) { try await sending.value }
            #expect((failure as? APITransportError)?.isOffline != true)
        }
    }

    @Test("a cook who signed out and in again can still save a change that finds no connection", arguments: Send.allCases)
    func connectionLostAfterSigningBackIn(_ send: Send) async throws {
        try await Self.withKitchen { kitchen in
            await kitchen.store.bootstrap()
            await kitchen.server.hold(.changes)
            let sending = Task { @MainActor in try await send.start(on: kitchen.store) }
            try await kitchen.server.waitUntilHeld()

            try await kitchen.store.performSettingsSessionOperation(.signOutLocally)
            try await kitchen.vault.saveSession(try Self.session("ari-back", account: "ari"))
            await kitchen.store.bootstrap()
            await kitchen.server.goOffline()
            await kitchen.server.answer()

            let failure = await #expect(throws: APITransportError.self) { try await sending.value }
            #expect(failure?.isOffline == true)
        }
    }

    @Test("a change whose token couldn't be renewed without a connection is saved for later only for its own cook", arguments: Send.allCases, [
        (appHasLoaded: true, beaSignsIn: true), (appHasLoaded: true, beaSignsIn: false),
        (appHasLoaded: false, beaSignsIn: true), (appHasLoaded: false, beaSignsIn: false),
    ])
    func connectionLostWhileRenewing(_ send: Send, when: (appHasLoaded: Bool, beaSignsIn: Bool)) async throws {
        try await Self.withKitchen { kitchen in
            if when.appHasLoaded { await kitchen.store.bootstrap() }
            try await kitchen.vault.saveSession(try Self.session("ari", hasEnded: true))
            await kitchen.server.hold(.renewals)
            let sending = Task { @MainActor in try await send.start(on: kitchen.store) }
            try await kitchen.server.waitUntilHeld()

            if when.beaSignsIn {
                try await kitchen.signInBea()
                await kitchen.store.bootstrap()
            }
            await kitchen.server.goOffline()
            await kitchen.server.answer()

            let failure = await #expect(throws: (any Error).self) { try await sending.value }
            #expect(((failure as? APITransportError)?.isOffline == true) == !when.beaSignsIn)
            #expect(await kitchen.server.changes == [])
        }
    }

    @Test("a change made before the app has loaded its cook isn't sent as someone who signs in at that moment", arguments: Send.allCases)
    func anotherCookSignsInBeforeLoading(_ send: Send) async throws {
        try await Self.withKitchen { kitchen in
            await kitchen.vault.saveAfterNextRead(try Self.session("bea"))

            await #expect(throws: (any Error).self) { try await send.start(on: kitchen.store) }
            #expect(await kitchen.server.changes == [])
        }
    }

    @Test("a change made before the app has loaded its cook isn't sent as whoever signs in after they sign out", arguments: Send.allCases)
    func signedOutBeforeLoading(_ send: Send) async throws {
        try await Self.withKitchen { kitchen in
            await kitchen.vault.holdNextRead()
            let sending = Task { @MainActor in try await send.start(on: kitchen.store) }
            try await kitchen.vault.waitUntilHeld()

            try await kitchen.store.performSettingsSessionOperation(.signOutLocally)
            try await kitchen.signInBea()
            await kitchen.vault.answer()

            await #expect(throws: (any Error).self) { try await sending.value }
            #expect(await kitchen.server.changes == [])
        }
    }

    @Test("a change is still sent when the app loads its cook while the change is finding out who they are", arguments: Send.allCases)
    func loadedWhileReading(_ send: Send) async throws {
        try await Self.withKitchen { kitchen in
            await kitchen.vault.holdNextRead()
            let sending = Task { @MainActor in try await send.start(on: kitchen.store) }
            try await kitchen.vault.waitUntilHeld()

            await kitchen.store.bootstrap()
            await kitchen.vault.answer()

            try await sending.value
            #expect(await kitchen.server.changes == ["sj_ari"])
        }
    }

    @Test("a change saved for later before the app has loaded its cook is still theirs once it has")
    func savedBeforeLoading() async throws {
        try await Self.withKitchen { kitchen in
            await kitchen.server.goOffline()
            let failure = await #expect(throws: APITransportError.self) { try await Send.recipeChange.start(on: kitchen.store) }
            #expect(failure?.isOffline == true)
            try await kitchen.store.queueMutations([Self.change])
            await kitchen.server.comeBack()
            await kitchen.store.bootstrap()

            let isWaiting = try await kitchen.syncStore.loadQueue().mutations.map(\.clientMutationID) == ["cm_ari"]
            let sent = await kitchen.server.changes
            #expect(isWaiting || sent.count > 1, "Ari's change is gone")
            #expect(Set(sent) == ["sj_ari"])
        }
    }

    @Test("a change saved straight to the queue before the app has loaded its cook is sent as them")
    func queuedBeforeLoading() async throws {
        try await Self.withKitchen { kitchen in
            await kitchen.server.goOffline()
            try await kitchen.store.queueMutations([Self.change])
            await kitchen.server.comeBack()
            await kitchen.store.bootstrap()

            let isWaiting = try await kitchen.syncStore.loadQueue().mutations.map(\.clientMutationID) == ["cm_ari"]
            let sent = await kitchen.server.changes
            #expect(isWaiting || !sent.isEmpty, "Ari's change is gone")
            #expect(sent.allSatisfy { $0 == "sj_ari" })
        }
    }

    @Test("a change made before the app has loaded its cook isn't sent as the next one when their session has ended", arguments: Send.allCases)
    func renewalRefusedBeforeLoading(_ send: Send) async throws {
        try await Self.withKitchen { kitchen in
            try await kitchen.vault.saveSession(try Self.session("ari", hasEnded: true))
            await kitchen.server.hold(.renewals)
            let sending = Task { @MainActor in try await send.start(on: kitchen.store) }
            try await kitchen.server.waitUntilHeld()

            try await kitchen.signInBea()
            await kitchen.server.refuseRenewals()
            await kitchen.server.answer()

            await #expect(throws: (any Error).self) { try await sending.value }
            #expect(await kitchen.server.changes == [])
        }
    }

    @Test("a cook the app loads while their change is being sent can still save it when there's no connection", arguments: Send.allCases)
    func connectionLostWhileLoading(_ send: Send) async throws {
        try await Self.withKitchen { kitchen in
            await kitchen.server.hold(.changes)
            let sending = Task { @MainActor in try await send.start(on: kitchen.store) }
            try await kitchen.server.waitUntilHeld()

            await kitchen.store.bootstrap()
            await kitchen.server.goOffline()
            await kitchen.server.answer()

            let failure = await #expect(throws: APITransportError.self) { try await sending.value }
            #expect(failure?.isOffline == true)
        }
    }

    @Test("a new recipe's photo isn't uploaded as the cook who signed in while the recipe was being made")
    func photoAfterNewRecipe() async throws {
        try await Self.withKitchen { kitchen in
            await kitchen.store.bootstrap()
            await kitchen.server.hold(.changes)
            let create = try RecipeWriteRequests.createRecipe(clientMutationID: "cm_ari", title: "Soup", description: nil, servings: nil, steps: [])
            let photo = NativeStagedMediaUpload(localStageID: "stage_ari", fileName: "cover.jpg", contentType: "image/jpeg", data: Data([0xFF, 0xD8]))
            let making = Task { @MainActor in
                try await RecipeCreateWithPhoto.run(
                    photo: photo,
                    clientMutationID: { $0 },
                    create: { try await kitchen.store.executeRecipeCreateRequest(create) },
                    upload: { try await kitchen.store.executeRecipeEditorRequest(try #require($0.remoteRequestBuilder)) }
                )
            }
            try await kitchen.server.waitUntilHeld()

            // Ari's request is already accepted, so it succeeds after he has gone.
            try await kitchen.store.performSettingsSessionOperation(.signOutLocally)
            try await kitchen.vault.saveSession(try Self.session("bea"))
            await kitchen.server.answer()

            #expect(try await making.value == .createdWithoutID)
            #expect(await kitchen.server.changes == ["sj_ari"], "no photo was sent as the next cook")
        }
    }

    @Test("a new recipe's photo isn't uploaded as the cook who signs in when the app couldn't load who made it")
    func photoWithoutLoading() async throws {
        try await Self.withKitchen { kitchen in
            await kitchen.server.hold(.changes)
            let create = try RecipeWriteRequests.createRecipe(clientMutationID: "cm_ari", title: "Soup", description: nil, servings: nil, steps: [])
            let making = Task { @MainActor in
                let id = try await kitchen.store.executeRecipeCreateRequest(create)
                try await kitchen.signInBea()
                if id != nil { try await Send.recipeChange.start(on: kitchen.store) }
            }
            try await kitchen.server.waitUntilHeld()
            await kitchen.vault.failNextRead()
            await kitchen.server.answer()

            _ = try? await making.value
            #expect(await kitchen.server.changes == ["sj_ari"], "nothing was sent as the next cook")
        }
    }

    private static func checkLemons(in list: ShoppingListState? = nil) throws -> ShoppingSurfaceMutationPlan {
        ShoppingSurfaceMutationPlan(
            identity: ShoppingSurfaceMutationIdentity(kind: .setItemChecked, clientMutationID: "cm_ari", itemID: "item_lemons"),
            action: .setItemChecked(itemID: "item_lemons", checked: true, clientMutationID: "cm_ari"),
            remoteRequestBuilder: try ShoppingListRequests.setItemChecked(id: "item_lemons", checked: true, clientMutationID: "cm_ari"),
            offlineFallbackMutation: .shoppingCheckItem(itemID: "item_lemons", checked: true, clientMutationID: "cm_ari", createdAt: "2026-06-01T12:00:00.000Z"),
            originalShoppingList: list
        )
    }

    @Test("a cook's shopping list isn't shown to the next one when a change is answered after they came in", arguments: [true, false])
    func shoppingAnsweredForTheNextCook(isAccepted: Bool) async throws {
        try await Self.withKitchen { kitchen in
            await kitchen.store.bootstrap()
            await kitchen.server.hold(.changes)
            let lemons = ShoppingListItem(
                id: "item_lemons", name: "lemons", quantity: 2, unit: nil, checked: false, checkedAt: nil, deletedAt: nil,
                categoryKey: nil, iconKey: nil, sortIndex: 0, updatedAt: "2026-06-01T12:00:00.000Z"
            )
            let list = ShoppingListState(
                id: "list_ari", chef: ChefSummary(id: "ari", username: "ari"), items: [lemons], nextCursor: "", updatedAt: "2026-06-01T12:00:00.000Z"
            )
            let plan = try Self.checkLemons(in: list)
            let sending = Task { @MainActor in try await kitchen.store.performShoppingMutation(plan) }
            try await kitchen.server.waitUntilHeld()
            #expect(kitchen.store.bootstrapState.contentState.shoppingList?.items.map(\.id) == ["item_lemons"])

            if isAccepted {
                try await kitchen.vault.saveSession(try Self.session("bea"))
            } else {
                try await kitchen.signInBea()
            }
            await kitchen.store.bootstrap()
            #expect(kitchen.store.bootstrapState.contentState.sessionAccountID == "bea")
            await kitchen.server.answer()

            _ = await sending.result
            #expect(kitchen.store.bootstrapState.contentState.shoppingList?.items.isEmpty ?? true, "Ari's lemons aren't on Bea's list")
            #expect(kitchen.store.shoppingMutationFeedback == nil)
        }
    }

    @Test("a cook the app loads while their shopping change is being sent keeps it when there's no connection")
    func shoppingConnectionLostWhileLoading() async throws {
        try await Self.withKitchen { kitchen in
            await kitchen.server.hold(.changes)
            let plan = try Self.checkLemons()
            let sending = Task { @MainActor in try await kitchen.store.performShoppingMutation(plan) }
            try await kitchen.server.waitUntilHeld()

            await kitchen.store.bootstrap()
            await kitchen.server.goOffline()
            await kitchen.server.answer()

            #expect(try await sending.value == .queuedForSync)
            #expect(try await kitchen.syncStore.loadQueue().mutations.map(\.clientMutationID) == ["cm_ari"])
        }
    }

    @Test("a shopping change still being confirmed isn't made again in the next cook's list", arguments: [
        (appHasLoaded: true, beaIsIn: true), (appHasLoaded: true, beaIsIn: false),
        (appHasLoaded: false, beaIsIn: true), (appHasLoaded: false, beaIsIn: false),
    ])
    func shoppingChangeBeingConfirmed(when: (appHasLoaded: Bool, beaIsIn: Bool)) async throws {
        try await Self.withKitchen { kitchen in
            if when.appHasLoaded { await kitchen.store.bootstrap() }
            await kitchen.server.breakDown()
            #expect(try await kitchen.store.performShoppingMutation(try Self.checkLemons()) == .recovering)
            await kitchen.server.comeBack()

            try await kitchen.signInBea()
            #expect(kitchen.store.shoppingMutationFeedback != nil)
            if when.beaIsIn {
                await kitchen.store.bootstrap()
                #expect(kitchen.store.shoppingMutationFeedback == nil, "the next cook isn't told about it")
            }
            _ = try? await kitchen.store.retryShoppingMutationRecovery()
            #expect(await kitchen.server.changes == ["sj_ari"], "nothing was sent as the next cook")
        }
    }

    @Test("a cook who signs in again after their session ended still has their unconfirmed shopping change made")
    func shoppingChangeConfirmedAfterSigningInAgain() async throws {
        try await Self.withKitchen { kitchen in
            await kitchen.store.bootstrap()
            await kitchen.server.breakDown()
            #expect(try await kitchen.store.performShoppingMutation(try Self.checkLemons()) == .recovering)
            await kitchen.server.comeBack()

            // A new sign-in names no account until the server has answered once.
            await kitchen.server.goOffline()
            try await kitchen.vault.saveSession(try Self.session("ari-again", hasAccount: false))
            await kitchen.store.bootstrap()
            #expect(kitchen.store.shoppingMutationFeedback == nil, "nobody knows yet that this is Ari")

            await kitchen.server.comeBack()
            await kitchen.store.bootstrap()
            #expect(kitchen.store.bootstrapState.contentState.sessionAccountID == "ari")
            // It was kept for him when the new sign-in took his place, and goes out with his next sync.
            await kitchen.store.bootstrap()
            try await DraftsBeforeFirstSyncTests.wait(for: "his change to be made again") { await kitchen.server.changes.count > 1 }
            #expect(await kitchen.server.changes == ["sj_ari", "sj_ari-again"])
        }
    }

    @Test("a shopping change refused after the session became another cook's isn't sent as them")
    func shoppingChange() async throws {
        try await Self.withKitchen { kitchen in
            await kitchen.store.bootstrap()
            await kitchen.server.hold(.changes)
            let plan = try Self.checkLemons()
            let sending = Task { @MainActor in try await kitchen.store.performShoppingMutation(plan) }
            try await kitchen.server.waitUntilHeld()

            try await kitchen.signInBea()
            await kitchen.server.answer()

            _ = await sending.result
            #expect(await kitchen.server.changes == ["sj_ari"], "nothing was sent as the next cook")
        }
    }

    // MARK: Answered after another cook signed in

    /// Each thing a cook asks for whose answer changes the app or goes back to the screen that asked.
    enum Asked: CaseIterable, Sendable {
        case deletingTheAccount, importingARecipe, newRecipe, recipeChange, changingASetting, makingAToken, exportingTheData, listingBlockedCooks

        var answer: String {
            get throws {
                switch self {
                case .deletingTheAccount: #"{"deleted":true,"reassignedRecipes":0,"deletedRecipes":1}"#
                case .importingARecipe: #"{"recipe":\#(try ChangesStayWithTheirCookTests.json("ari_import"))}"#
                case .newRecipe: #"{"recipe":{"id":"ari_stew"}}"#
                case .recipeChange, .changingASetting, .exportingTheData: "{}"
                case .listingBlockedCooks: #"{"blocks":[]}"#
                case .makingAToken: #"{"token":"sj_secret","credential":{"id":"cred","name":"Pan","tokenPrefix":"sj_s","scopes":["kitchen:read"],"createdAt":"2026-06-01T12:00:00.000Z","updatedAt":"2026-06-01T12:00:00.000Z"}}"#
                }
            }
        }

        /// Asks as the app does. True when the screen that asked got something back.
        @MainActor func ask(_ store: NativeLiveAppStore) async -> Bool {
            let change = ChangesStayWithTheirCookTests.change
            do {
                switch self {
                case .deletingTheAccount:
                    return try await store.executeSettingsActionRequest(
                        PrivateAccountRequests.deleteAccount(confirmUsername: "ari", proof: .password("pw")),
                        responseHandling: .deleteAccountThenSignOutLocally
                    ) != nil
                case .importingARecipe: return try await store.executeCaptureImportRequest(change.requestBuilder()).recipe != nil
                case .newRecipe: return try await store.executeRecipeCreateRequest(change.requestBuilder()) != nil
                case .recipeChange:
                    try await store.executeRecipeEditorRequest(change.requestBuilder(), making: .spoonDelete(
                        recipeID: "ari_soup", spoonID: "spoon", clientMutationID: "cm_ari", createdAt: change.createdAt
                    ))
                    return false
                case .changingASetting:
                    return try await store.executeSettingsActionRequest(change.requestBuilder(), responseHandling: .refreshOnly) != nil
                case .listingBlockedCooks:
                    return try await store.executeSettingsActionRequest(ModerationRequests.blocks(), responseHandling: .captureChefBlocks) != nil
                case .makingAToken:
                    return try await store.executeSettingsActionRequest(
                        TokenCredentialRequests.createToken(name: "Pan", scopes: ["kitchen:read"]), responseHandling: .captureCreatedAPIToken
                    ) != nil
                case .exportingTheData:
                    return try await store.executeSettingsActionRequest(
                        PrivateAccountRequests.exportAccount(), responseHandling: .captureAccountExport(username: "ari")
                    ) != nil
                }
            } catch {
                return false
            }
        }
    }

    nonisolated private static func json(_ recipeID: String) throws -> String {
        String(decoding: try JSONEncoder().encode(CookingNowTests.recipe(recipeID, title: recipeID, cover: nil)), as: UTF8.self)
    }

    /// Ari has asked, and the server has not answered yet.
    private static func whileAriWaits(
        for asked: Asked, knowsAccount: Bool = true, _ body: @MainActor (_ kitchen: Kitchen, _ asking: Task<Bool, Never>) async throws -> Void
    ) async throws {
        try await withKitchen(ariHasAccount: knowsAccount) { kitchen in
            await kitchen.server.keep("ari_soup", try json("ari_soup"), for: "ari")
            await kitchen.server.keep("bea_bread", try json("bea_bread"), for: "bea")
            await kitchen.server.answer(changesWith: try asked.answer)
            try await kitchen.open(knowsAccount: knowsAccount)
            await kitchen.store.waitForSyncAndMealPlan()
            #expect(kitchen.store.bootstrapState.contentState.recipes.map(\.id) == (knowsAccount ? ["ari_soup"] : []))
            await kitchen.server.hold(.changes)
            let asking = Task { @MainActor in await asked.ask(kitchen.store) }
            try await kitchen.server.waitUntilHeld()
            try await body(kitchen, asking)
        }
    }

    @Test("an answer for a cook who left changes nothing for the next one", arguments: Asked.allCases, [true, false])
    func answeredAfterAnotherCookSignedIn(_ asked: Asked, ariSignsOut: Bool) async throws {
        try await Self.whileAriWaits(for: asked) { kitchen, asking in
            // After an expired session the next cook can sign in without a sign-out.
            if ariSignsOut { try await kitchen.store.performSettingsSessionOperation(.signOutLocally) }
            try await kitchen.open(as: "bea")
            try await kitchen.wait("cm_bea", for: "bea")
            try kitchen.saveCache(for: "bea")
            let before = try await kitchen.kept()
            #expect(before.recipes == ["bea_bread"])

            await kitchen.server.answer()
            #expect(await asking.value == false, "Ari's answer went to Bea's screen")
            await kitchen.store.waitForSyncAndMealPlan()
            #expect(try await kitchen.kept() == before)
        }
    }

    @Test("an answer for a cook who signed out and in again still counts", arguments: Asked.allCases)
    func answeredAfterSigningBackIn(_ asked: Asked) async throws {
        try await Self.whileAriWaits(for: asked) { kitchen, asking in
            try await kitchen.store.performSettingsSessionOperation(.signOutLocally)
            try await kitchen.open(as: "ari")
            await kitchen.server.answer()

            #expect(await asking.value == (![.recipeChange, .changingASetting].contains(asked)))
            await kitchen.store.waitForSyncAndMealPlan()
            let after = try await kitchen.kept()
            switch asked {
            case .deletingTheAccount:
                #expect(after.signedIn == .signedOut)
                #expect(after.session == nil)
                #expect(after.recipes == [])
            case .importingARecipe: #expect(after.recipes == ["ari_import", "ari_soup"])
            case .newRecipe, .recipeChange, .changingASetting, .makingAToken, .exportingTheData, .listingBlockedCooks:
                #expect(after.recipes == ["ari_soup"])
            }
        }
    }

    @Test("a recipe whose import was answered while another cook used the app is there when its cook signs in again")
    func importedWhileAnotherCookUsedTheApp() async throws {
        try await Self.whileAriWaits(for: .importingARecipe) { kitchen, asking in
            try await kitchen.store.performSettingsSessionOperation(.signOutLocally)
            try await kitchen.open(as: "bea")
            await kitchen.server.keep("ari_import", try Self.json("ari_import"), for: "ari")
            await kitchen.server.answer()
            #expect(await asking.value == false)
            await kitchen.store.waitForSyncAndMealPlan()
            #expect(try await kitchen.kept().recipes == ["bea_bread"])

            try await kitchen.store.performSettingsSessionOperation(.signOutLocally)
            try await kitchen.open(as: "ari")
            #expect(try await kitchen.kept().recipes == ["ari_import"])
        }
    }

    @Test("deleting an account never signs out a cook whose session is stored but not on screen yet", arguments: [true, false], [true, false])
    func deletedAsAnotherCookSignsIn(ariHasAccount: Bool, beaHasAccount: Bool) async throws {
        try await Self.whileAriWaits(for: .deletingTheAccount, knowsAccount: ariHasAccount) { kitchen, asking in
            let bea = try Self.session("bea", hasAccount: beaHasAccount)
            let ariSavesAs = ariHasAccount ? "ari" : "unbound:sign-in-ari"
            let photos = kitchen.directory.appendingPathComponent("photos").path
            kitchen.store.recordSpoonCookLogDraft(SpoonCookLogDraftState(
                recipeID: "ari_soup", note: nil, nextTime: nil, stagedPhoto: Self.photo("ari-draft"), useAsRecipeCover: false, updatedAt: "2026-06-01T12:00:00.000Z"
            ), forRecipeID: "ari_soup")
            #expect(try kitchen.savedWork(of: ariSavesAs) != nil)
            #expect(try FileManager.default.contentsOfDirectory(atPath: photos).count == 1)
            try await kitchen.vault.saveSession(bea)
            await kitchen.server.answer()

            #expect(await asking.value == false)
            await kitchen.store.waitForSyncAndMealPlan()
            #expect(try await kitchen.vault.loadSession()?.accessToken == "sj_bea")
            #expect(try await kitchen.kept().recipes == ["bea_bread"])
            if ariHasAccount { #expect(await kitchen.search.accounts.contains("ari"), "Ari's kitchen is gone from search") }
            #expect(try kitchen.savedWork(of: ariSavesAs) == nil, "Ari's draft is gone")
            #expect(try FileManager.default.contentsOfDirectory(atPath: photos) == [])
        }
    }

    @Test("a cook who signs in the same way again before their deletion is answered keeps the drafts of the new account")
    func deletedAfterSigningInTheSameWay() async throws {
        try await Self.whileAriWaits(for: .deletingTheAccount, knowsAccount: false) { kitchen, asking in
            try await kitchen.vault.saveSession(try Self.session("ari2", hasAccount: false, savedWorkID: "sign-in-ari"))
            try kitchen.saveDraft(of: "unbound:sign-in-ari", photo: Self.photo("new-draft"))
            await kitchen.server.answer()

            #expect(await asking.value == false)
            await kitchen.store.waitForSyncAndMealPlan()
            #expect(try await kitchen.vault.loadSession()?.accessToken == "sj_ari2")
            let named = try kitchen.savedWork(of: "ari2")
            let unnamed = try kitchen.savedWork(of: "unbound:sign-in-ari")
            #expect([named, unnamed].compactMap(\.self).contains { !$0.spoonCookLogDraftsByRecipeID.isEmpty }, "the new account's draft stays")
            #expect(try FileManager.default.contentsOfDirectory(atPath: kitchen.directory.appendingPathComponent("photos").path).count == 1)
            kitchen.store.recordSpoonCookLogDraft(SpoonCookLogDraftState(
                recipeID: "later_soup", note: "Needs salt", nextTime: nil, stagedPhoto: nil, useAsRecipeCover: false, updatedAt: "2026-06-01T12:00:00.000Z"
            ), forRecipeID: "later_soup")
            let later = [try kitchen.savedWork(of: "ari2"), try kitchen.savedWork(of: "unbound:sign-in-ari")].compactMap(\.self)
            #expect(later.contains { $0.spoonCookLogDraftsByRecipeID["later_soup"] != nil }, "what they write from then on is saved")
        }
    }

    @Test("a recipe still being sent when its maker's account is deleted leaves no photo on the device", arguments: [true, false])
    func photoStillOutAtTheDeletion(knowsAccount: Bool) async throws {
        try await Self.withKitchen(ariHasAccount: knowsAccount) { kitchen in
            await kitchen.server.answer(changesWith: try Asked.deletingTheAccount.answer)
            try await kitchen.open(knowsAccount: knowsAccount)
            await kitchen.server.hold(.changes)
            let create = try RecipeWriteRequests.createRecipe(clientMutationID: "cm_ari", title: "Soup", description: nil, servings: nil, steps: [])
            let upload = NativeQueuedMutation.coverUpload(
                recipeID: "recipe_local_cm_ari", image: Self.photo("cover"), clientMutationID: "cm_photo", activate: true,
                generateEditorial: false, createdAt: "2026-06-01T12:00:00.000Z"
            )
            let making = Task { @MainActor in try await kitchen.store.executeRecipeCreateRequest(create, making: [upload]) }
            try await kitchen.server.waitUntilHeld()
            // Only what is sent already stays held, so the deletion is answered first.
            await kitchen.server.hold(.renewals)
            #expect(await Asked.deletingTheAccount.ask(kitchen.store))
            await kitchen.server.goOffline()
            await kitchen.server.answer()

            await #expect(throws: TokenRefreshError.missingSession) { try await making.value }
            let photos = kitchen.directory.appendingPathComponent("photos").path
            #expect((try? FileManager.default.contentsOfDirectory(atPath: photos)) ?? [] == [])
            #expect(await kitchen.syncStore.loadSnapshot().queue.mutations.isEmpty)
        }
    }

    @Test("someone who signs in while a deleted account is cleared away stays signed in")
    func signedInWhileTheAccountIsClearedAway() async throws {
        try await Self.whileAriWaits(for: .deletingTheAccount) { kitchen, asking in
            // The session is still Ari's when the answer looks at it, and Bea's right after.
            await kitchen.vault.saveAfterNextRead(try Self.session("bea"))
            // Hers are read before the clearing away is over.
            await kitchen.search.duringNextPurge { try? await kitchen.saveHouseholds(of: "bea") }
            await kitchen.server.answer()

            #expect(await asking.value == false)
            await kitchen.store.waitForSyncAndMealPlan()
            let kept = try await kitchen.kept()
            #expect(kept.session?.accessToken == "sj_bea")
            #expect(kept.recipes == ["bea_bread"])
            #expect(kept.saved.contains { $0.kind == .households }, "Bea's households stay")
            #expect(await kitchen.search.accounts.contains("ari"), "Ari's kitchen is gone from search")
        }
    }

    @Test("a deleted account's households go with it", arguments: [true, false])
    func deletedAccountsHouseholds(isExpired: Bool) async throws {
        try await Self.whileAriWaits(for: .deletingTheAccount) { kitchen, asking in
            try await kitchen.saveHouseholds(of: "ari")
            // With no session left there is nothing to sign out of.
            if isExpired { try await kitchen.vault.clearSession() }
            await kitchen.server.answer()
            _ = await asking.value
            await kitchen.store.waitForSyncAndMealPlan()
            #expect(try await kitchen.kept().saved.contains { $0.kind == .households } == false)
        }
    }

    nonisolated private static func notifications(for cook: String) throws -> NativeCacheRecord {
        try NativeCacheRecord(
            id: NativeCacheDomain.apnsStatus.stableRecordID,
            metadata: NativeCacheRecordMetadata(
                accountID: cook, environment: .production, schemaVersion: NativeDurableCacheSnapshot.currentSchemaVersion, domain: .apnsStatus,
                fetchedAt: now, lastValidatedAt: now, sourceEndpoint: "/api/v1/me/apns-devices", serverRevision: nil
            ),
            payload: .apnsStatus(deviceID: "phone_\(cook)", registrationState: .registered)
        )
    }

    @Test("a deleted account's notifications setting goes with it, and other cooks keep theirs")
    func deletedAccountsNotifications() async throws {
        try await Self.whileAriWaits(for: .deletingTheAccount) { kitchen, asking in
            try await kitchen.store.performSettingsSessionOperation(.signOutLocally)
            try await kitchen.open(as: "bea")
            // Ari and Cat both signed out without a connection, so the server still notifies this device for them.
            try kitchen.saveCache(for: "bea", notifying: ["ari", "cat"])
            await kitchen.server.answer()
            _ = await asking.value

            let cache = try await kitchen.kept().cache
            #expect(cache.accountID == "bea")
            #expect(cache.records.map(\.metadata.accountID) == ["bea"])
            #expect(cache.otherAccountsDeviceNotifications.map(\.metadata.accountID) == ["cat"])
        }
    }

    @Test("a deleted account still on screen leaves nothing in the files of the cook whose session is stored already")
    func deletedAccountsFilesAsAnotherCookSignsIn() async throws {
        try await Self.whileAriWaits(for: .deletingTheAccount) { kitchen, asking in
            try kitchen.saveCache(for: "ari", notifying: ["cat"])
            let cats = try kitchen.saveDraft(of: "cat")
            kitchen.store.recordSpoonCookLogDraft(SpoonCookLogDraftState(
                recipeID: "ari_soup", note: nil, nextTime: nil, stagedPhoto: Self.photo("ari-draft"), useAsRecipeCover: false, updatedAt: "2026-06-01T12:00:00.000Z"
            ), forRecipeID: "ari_soup")
            #expect(try await kitchen.kept().appState.accountID == "ari")
            try await kitchen.vault.saveSession(try Self.session("bea"))
            await kitchen.server.answer()
            #expect(await asking.value == false)
            await kitchen.store.waitForSyncAndMealPlan()

            let after = try await kitchen.kept()
            #expect(after.session?.accessToken == "sj_bea")
            #expect(after.cache.accountID != "ari")
            #expect((after.cache.records + after.cache.otherAccountsDeviceNotifications).map(\.metadata.accountID) == ["cat"])
            #expect(after.appState.accountID != "ari")
            #expect(try kitchen.savedWork(of: "ari") == nil)
            #expect(try kitchen.savedWork(of: "cat") == cats, "Cat's draft waits for Cat")
            #expect(try FileManager.default.contentsOfDirectory(atPath: kitchen.directory.appendingPathComponent("photos").path) == [])
        }
    }

    @Test("an account deleted after someone signed in on another server takes nothing of theirs")
    func deletedAfterMovingToAnotherServer() async throws {
        try await Self.whileAriWaits(for: .deletingTheAccount) { kitchen, asking in
            // Another window chose the server and signed Bea in there. Both windows keep their files in the same place.
            kitchen.serverChoice.moveAway()
            try await kitchen.vault.saveSession(try AuthSession(
                clientID: "client_other", accessToken: "sj_bea", refreshToken: "refresh_bea", tokenType: "Bearer",
                expiresAt: Self.now.addingTimeInterval(600), scope: NativeAuthSession.defaultScope, accountID: "bea", serverOrigin: "https://other.example"
            ))
            try kitchen.saveCache(for: "bea", notifying: ["ari", "cat"])
            // Ari's draft is set aside when Bea's is saved.
            try kitchen.saveDraft(of: "ari", photo: Self.photo("ari-draft"))
            try kitchen.saveDraft(of: "bea", photo: Self.photo("bea-draft"))
            let saved = try await kitchen.kept().appState
            #expect(saved.accountID == "bea")
            await kitchen.server.answer()
            _ = await asking.value
            await kitchen.store.waitForSyncAndMealPlan()

            let after = try await kitchen.kept()
            #expect(after.session?.accessToken == "sj_bea")
            #expect(after.cache.records.map(\.metadata.accountID) == ["bea"])
            #expect(after.cache.otherAccountsDeviceNotifications.map(\.metadata.accountID) == ["cat"])
            #expect(after.appState == saved)
            #expect(try kitchen.savedWork(of: "ari") == nil)
            #expect(try FileManager.default.contentsOfDirectory(atPath: kitchen.directory.appendingPathComponent("photos").path).count == 1)
        }
    }

    @Test("a deleted account leaves no saved drafts in a file that can't be read")
    func deletedWithADamagedFile() async throws {
        try await Self.whileAriWaits(for: .deletingTheAccount) { kitchen, asking in
            try await kitchen.vault.saveSession(try Self.session("bea"))
            try kitchen.saveDraft(of: "ari")
            let file = kitchen.directory.appendingPathComponent("state/native-app-state.json")
            try (Data(contentsOf: file) + Data("damaged".utf8)).write(to: file)
            await kitchen.server.answer()
            #expect(await asking.value == false)
            await kitchen.store.waitForSyncAndMealPlan()
            #expect(String(decoding: try Data(contentsOf: file), as: UTF8.self).contains("ari_bread") == false)
            #expect(try await kitchen.kept().session?.accessToken == "sj_bea")
        }
    }

    @Test("deleting an account ends when another server was chosen meanwhile", .timeLimit(.minutes(2)))
    func deletedAfterChoosingAnotherServer() async throws {
        try await Self.whileAriWaits(for: .deletingTheAccount) { kitchen, asking in
            kitchen.serverChoice.moveAway()
            await kitchen.server.answer()
            _ = await asking.value
            // The window with the chosen server clears it.
            let session = try await kitchen.vault.loadSession()
            #expect(session?.refreshToken == "refresh_ari")
        }
    }

    @Test("deleting an account keeps the changes another cook left waiting on the device")
    func deletedWithSomeoneElsesChangesWaiting() async throws {
        try await Self.whileAriWaits(for: .deletingTheAccount) { kitchen, asking in
            // The store still serves Bea, as it does until Ari's first sync moves it.
            try await kitchen.wait("cm_bea", for: "bea")
            await kitchen.server.answer()
            #expect(await asking.value)

            let saved = await kitchen.syncStore.loadSnapshot()
            #expect((saved.parkedQueues.flatMap(\.queue.mutations) + saved.queue.mutations).map(\.clientMutationID) == ["cm_bea"])
            #expect(try await kitchen.kept().signedIn == .signedOut)
        }
    }

    @Test("a sync that ends after its account was deleted doesn't bring the account back")
    func syncAfterDeletion() async throws {
        try await Self.withKitchen { kitchen in
            await kitchen.server.keep("ari_soup", try Self.json("ari_soup"), for: "ari")
            await kitchen.server.answer(changesWith: try Asked.deletingTheAccount.answer)
            try await kitchen.open()
            await kitchen.store.waitForSyncAndMealPlan()
            await kitchen.server.hold(.reads)
            let syncing = Task { @MainActor in await kitchen.store.bootstrap() }
            try await kitchen.server.waitUntilHeld()
            let deleting = Task { @MainActor in await Asked.deletingTheAccount.ask(kitchen.store) }
            try await kitchen.waitUntilSignedOut()
            await kitchen.server.answer()
            await syncing.value
            #expect(await deleting.value)

            let after = try await kitchen.kept()
            #expect(after.savedFor != "ari")
            #expect(after.saved == [])
            #expect(after.signedIn == .signedOut)
            #expect(after.recipes == [])
        }
    }

    @Test("settings that arrive after an account was deleted don't bring its saved data back")
    func settingsAfterDeletion() async throws {
        try await Self.withKitchen(readsSettings: true) { kitchen in
            await kitchen.server.answer(changesWith: try Asked.deletingTheAccount.answer)
            await kitchen.readingSettings.close()
            let syncing = Task { @MainActor in await kitchen.store.bootstrap() }
            try await kitchen.readingSettings.waitUntilHeld()
            let deleting = Task { @MainActor in await Asked.deletingTheAccount.ask(kitchen.store) }
            try await kitchen.waitUntilSignedOut()
            await kitchen.readingSettings.open()
            await syncing.value
            #expect(await deleting.value)
            #expect(try await kitchen.kept().cache.accountID != "ari")
        }
    }

    @Test("a deleted account's waiting changes go with it, and the next cook's stay", arguments: [true, false])
    func deletedAccountsWaitingChanges(beaSignsIn: Bool) async throws {
        try await Self.whileAriWaits(for: .deletingTheAccount) { kitchen, asking in
            try await kitchen.wait("cm_ari", for: "ari")
            try await kitchen.store.performSettingsSessionOperation(.signOutLocally)
            if beaSignsIn {
                try await kitchen.open(as: "bea")
                try await kitchen.wait("cm_bea", for: "bea")
            }
            await kitchen.server.answer()
            _ = await asking.value

            let saved = await kitchen.syncStore.loadSnapshot()
            #expect(saved.queue.mutations.map(\.clientMutationID) == (beaSignsIn ? ["cm_bea"] : []))
            #expect(saved.parkedQueues.flatMap(\.queue.mutations).map(\.clientMutationID) == [])
            let after = try await kitchen.kept()
            #expect(!saved.cachedRecords.contains { $0.resourceID == "ari_soup" })
            #expect(after.cache.accountID != "ari")
            #expect(after.appState.accountID != "ari")
        }
    }

    private static func photo(_ name: String) -> NativeStagedMediaUpload {
        NativeStagedMediaUpload(localStageID: name, fileName: "photo.jpg", contentType: "image/jpeg", data: Data("photo".utf8))
    }

    private static func cookLog(_ clientMutationID: String, photo name: String) -> NativeQueuedMutation {
        .spoonCreatePhoto(
            recipeID: "soup", photo: photo(name), clientMutationID: clientMutationID, note: nil, nextTime: nil, cookedAt: nil,
            useAsRecipeCover: false, createdAt: "2026-06-01T12:00:00.000Z"
        )
    }

    enum PhotosAre: CaseIterable, Sendable { case waiting, parked, leftBehind }

    @Test("a deleted account's photos go with it, and a photo another cook's change needs stays", arguments: PhotosAre.allCases)
    func deletedAccountsPhotos(_ photosAre: PhotosAre) async throws {
        try await Self.whileAriWaits(for: .deletingTheAccount) { kitchen, asking in
            try await kitchen.wait(Self.cookLog("cm_ari", photo: "ari-waiting"), for: "ari")
            try await kitchen.wait(Self.cookLog("cm_ari_shared", photo: "same-name"), for: "ari")
            if photosAre != .leftBehind {
                kitchen.store.recordSpoonCookLogDraft(SpoonCookLogDraftState(
                    recipeID: "ari_soup", note: nil, nextTime: nil, stagedPhoto: Self.photo("ari-draft"), useAsRecipeCover: false, updatedAt: "2026-06-01T12:00:00.000Z"
                ), forRecipeID: "ari_soup")
                #expect(throws: Never.self) { try kitchen.photos.data(for: Self.photo("ari-draft")) }
            } else {
                try await kitchen.store.performSettingsSessionOperation(.signOutLocally)
                try await kitchen.open(as: "bea")
            }
            if photosAre != .waiting { try await kitchen.wait(Self.cookLog("cm_bea", photo: "same-name"), for: "bea") }
            await kitchen.server.answer()
            _ = await asking.value

            let left = try FileManager.default.contentsOfDirectory(atPath: kitchen.directory.appendingPathComponent("photos").path)
            #expect(left.count == (photosAre == .waiting ? 0 : 1))
            if photosAre != .waiting { #expect(throws: Never.self) { try kitchen.photos.data(for: Self.photo("same-name")) } }
        }
    }

    @Test("an account deleted while its cook is signing out leaves the sign-in screen to the sign-out")
    func deletedWhileSigningOut() async throws {
        try await Self.whileAriWaits(for: .deletingTheAccount) { kitchen, asking in
            await kitchen.revoking.close()
            let signingOut = Task { @MainActor in try await kitchen.store.performSettingsSessionOperation(.revokeAndLogout) }
            try await kitchen.revoking.waitUntilHeld()
            await kitchen.server.answer()
            _ = await asking.value

            // Somebody who signed in now would be signed out again when the first sign-out ends.
            #expect(kitchen.store.bootstrapState.contentState.authSessionState == .authenticated(try Self.session("ari")))
            await kitchen.revoking.open()
            try await signingOut.value
            #expect(kitchen.store.bootstrapState.contentState.authSessionState == .signedOut)
        }
    }

    // MARK: Cook progress

    private static func cooking(_ recipeID: String, scale: Double) throws -> CookModeProgress {
        try CookModeProgress(recipeID: recipeID, stepIDs: ["step_1", "step_2"], startedAt: "2026-06-01T12:00:00.000Z")
            .selectingStep(id: "step_2", updatedAt: "2026-06-01T12:00:00.000Z")
            .settingScaleFactor(scale, updatedAt: "2026-06-01T12:00:00.000Z")
    }

    @Test("cook progress being sent when another cook signs in neither takes theirs along nor lands in it", arguments: [true, false])
    func cookProgressBeingSent(ariSignsOutHere: Bool) async throws {
        try await Self.withKitchen { kitchen in
            await kitchen.store.bootstrap()
            // Ari's other device made both at triple size.
            for recipe in ["beans", "rice"] {
                kitchen.store.recordCookProgress(try Self.cooking(recipe, scale: 1))
                await kitchen.cookServer.keep(try Self.cooking(recipe, scale: 3).syncProgress, recipeID: recipe)
            }
            await kitchen.cookServer.hold()
            let sending = kitchen.store.requestCookSync()
            try await kitchen.cookServer.waitUntilHeld()

            if ariSignsOutHere { try await kitchen.store.performSettingsSessionOperation(.signOutLocally) }
            try await kitchen.signInBea()
            let signedIn = NativeAuthSessionState.authenticated(try Self.session("bea"))
            let signingIn = Task { @MainActor in await kitchen.store.bootstrap() }
            let deadline = ContinuousClock.now + .seconds(60)
            while kitchen.store.bootstrapState.contentState.authSessionState != signedIn {
                try #require(ContinuousClock.now < deadline, "Bea never got in")
                try await Task.sleep(for: .milliseconds(5))
            }
            for recipe in ["beans", "rice"] {
                kitchen.store.recordCookProgress(try Self.cooking(recipe, scale: 1))
            }
            await kitchen.cookServer.answer()
            await sending.value
            await signingIn.value

            #expect(await kitchen.cookServer.asked.filter { $0.hasPrefix("sj_ari") } == ["sj_ari beans"])
            #expect(kitchen.store.bootstrapState.contentState.cookProgress(for: "beans")?.scaleFactor == 1, "Bea's beans are as she left them")
        }
    }

    @Test("cook progress isn't sent when the session is already another cook's", arguments: [true, false])
    func cookProgressWithAnotherSession(beaHasAccount: Bool) async throws {
        try await Self.withKitchen { kitchen in
            await kitchen.store.bootstrap()
            kitchen.store.recordCookProgress(try Self.cooking("beans", scale: 1))
            try await kitchen.signInBea(hasAccount: beaHasAccount)

            await kitchen.store.requestCookSync().value
            #expect(await kitchen.cookServer.asked == [])
        }
    }

    // MARK: Sent by a sync

    @Test("a waiting change refused after another cook signed in stays in the queue", arguments: [
        NativeSyncExecutionScope(expectedAccountID: "ari", environment: .production), .unbound,
    ], [true, false])
    func waitingChange(scope: NativeSyncExecutionScope, beaHasAccount: Bool) async throws {
        try await Self.withKitchen(queued: [Self.change]) { kitchen in
            await kitchen.server.hold(.changes)
            let syncing = Task { @MainActor in try await kitchen.sync(scope: scope) }
            try await kitchen.server.waitUntilHeld()
            try await kitchen.signInBea(hasAccount: beaHasAccount)
            await kitchen.server.answer()

            await #expect(throws: (any Error).self) { try await syncing.value }
            #expect(await kitchen.server.changes == ["sj_ari"], "nothing was sent as the next cook")
            #expect(try await kitchen.syncStore.loadQueue().mutations.map(\.clientMutationID) == ["cm_ari"])
        }
    }

    @Test("a sync refused after another cook signed in reads nothing as them")
    func syncPage() async throws {
        try await Self.withKitchen(queued: [Self.change]) { kitchen in
            await kitchen.server.hold(.reads)
            let syncing = Task { @MainActor in
                try await kitchen.sync(scope: NativeSyncExecutionScope(expectedAccountID: "ari", environment: .production))
            }
            try await kitchen.server.waitUntilHeld()
            try await kitchen.signInBea()
            await kitchen.server.answer()

            await #expect(throws: (any Error).self) { try await syncing.value }
            #expect(await kitchen.server.reads == ["sj_ari"])
            #expect(await kitchen.server.changes == [])
            #expect(try await kitchen.syncStore.loadQueue().mutations.map(\.clientMutationID) == ["cm_ari"])
        }
    }

    @Test("a sync goes on with the cook's own renewed token")
    func syncWithOwnRenewedToken() async throws {
        try await Self.withKitchen(queued: [Self.change]) { kitchen in
            await kitchen.server.end("sj_ari")
            let report = try await kitchen.sync(scope: NativeSyncExecutionScope(expectedAccountID: "ari", environment: .production))
            #expect(report.drainedClientMutationIDs == ["cm_ari"])
            #expect(await kitchen.server.changes.last == "sj_ari-renewed")
        }
    }

    @Test("a first sync, before the account is known, goes on only with the cook's own renewed token", arguments: [true, false])
    func firstSync(beaSignsIn: Bool) async throws {
        try await Self.withKitchen(ariHasAccount: false) { kitchen in
            await kitchen.server.hold(.reads)
            let syncing = Task { @MainActor in try await kitchen.sync(ariHasAccount: false, scope: .unbound) }
            try await kitchen.server.waitUntilHeld()
            if beaSignsIn { try await kitchen.signInBea() } else { await kitchen.server.end("sj_ari") }
            await kitchen.server.answer()

            let report = try? await syncing.value
            #expect(report?.accountID == (beaSignsIn ? nil : "ari"))
            #expect(await kitchen.server.reads == (beaSignsIn ? ["sj_ari"] : ["sj_ari", "sj_ari-renewed"]))
        }
    }

    @Test("a first sync that ends after its cook signed out doesn't put their name on the next cook's session")
    func lateFirstSync() async throws {
        try await Self.withKitchen(ariHasAccount: false) { kitchen in
            await kitchen.server.hold(.reads)
            let syncing = Task { @MainActor in await kitchen.store.bootstrap() }
            try await kitchen.server.waitUntilHeld()

            // Signing out ends with the running sync, so Bea signs in as soon as Ari's session is gone.
            let signingOut = Task { @MainActor in try await kitchen.store.performSettingsSessionOperation(.signOutLocally) }
            let deadline = ContinuousClock.now + .seconds(60)
            while try await kitchen.vault.loadSession() != nil {
                try #require(ContinuousClock.now < deadline, "Ari never got out")
                try await Task.sleep(for: .milliseconds(5))
            }
            try await kitchen.vault.saveSession(try Self.session("bea", hasAccount: false))
            await kitchen.server.answer()
            try await signingOut.value
            await syncing.value
            await kitchen.store.bootstrap()

            #expect(try await kitchen.vault.loadSession()?.accountID == "bea")
            #expect(await kitchen.vault.accounts(of: "sj_bea") == [nil, "bea"], "her session never carried another name")
        }
    }

    @Test("a first sync that ends after another window signed someone in doesn't put its cook's name on their session")
    func firstSyncAfterAnotherWindowSignedIn() async throws {
        try await Self.withKitchen(ariHasAccount: false) { kitchen in
            await kitchen.server.hold(.reads)
            let syncing = Task { @MainActor in await kitchen.store.bootstrap() }
            try await kitchen.server.waitUntilHeld()

            try await kitchen.vault.saveSession(try Self.session("bea", hasAccount: false))
            await kitchen.server.answer()
            await syncing.value
            #expect(await kitchen.vault.accounts(of: "sj_bea") == [nil], "her session never carried another name")

            await kitchen.store.bootstrap()
            #expect(try await kitchen.vault.loadSession()?.accountID == "bea")
        }
    }
}

/// Whether the person still uses the kitchen's server, or chose another in a different window.
private final class ServerChoice: @unchecked Sendable {
    private let lock = NSLock()
    private var isKept = true

    var isThisServer: Bool { lock.withLock { isKept } }
    func moveAway() { lock.withLock { isKept = false } }
}

/// The Keychain in memory, remembering which account each session it was given belonged to.
private actor NamesKeptVault: TokenVault {
    private let stored = InMemoryTokenVault()
    private var saved: [AuthSession] = []
    private var savedAfterNextRead: AuthSession?
    private var isHolding = false
    private var failsNextRead = false
    private var waiting: CheckedContinuation<Void, Never>?

    /// The accounts sessions with this token were saved under, in order.
    func accounts(of token: String) -> [String?] { saved.filter { $0.accessToken == token }.map(\.accountID) }

    func loadClientID() async throws -> String? { try await stored.loadClientID() }
    func saveClientID(_ clientID: String) async throws { try await stored.saveClientID(clientID) }
    func clearClientID() async throws { try await stored.clearClientID() }
    /// Someone signs in from another window right after the session is read.
    func saveAfterNextRead(_ session: AuthSession) { savedAfterNextRead = session }
    /// The Keychain is slow to answer once.
    func holdNextRead() { isHolding = true }
    func answer() {
        waiting?.resume()
        waiting = nil
    }
    func waitUntilHeld() async throws {
        let deadline = ContinuousClock.now + .seconds(60)
        while waiting == nil {
            try #require(ContinuousClock.now < deadline, "the session was never read")
            try await Task.sleep(for: .milliseconds(5))
        }
    }
    func failNextRead() { failsNextRead = true }
    func loadSession() async throws -> AuthSession? {
        if isHolding {
            isHolding = false
            await withCheckedContinuation { waiting = $0 }
        }
        if failsNextRead {
            failsNextRead = false
            throw CocoaError(.fileReadUnknown)
        }
        let session = try await stored.loadSession()
        if let next = savedAfterNextRead {
            savedAfterNextRead = nil
            try await saveSession(next)
        }
        return session
    }
    func saveSession(_ session: AuthSession) async throws {
        saved.append(session)
        try await stored.saveSession(session)
    }
    func replaceSession(withRefreshToken refreshToken: String, by session: AuthSession) async throws -> Bool {
        guard try await stored.replaceSession(withRefreshToken: refreshToken, by: session) else { return false }
        saved.append(session)
        return true
    }
    func clearSession() async throws { try await stored.clearSession() }
    func clearSession(withRefreshToken refreshToken: String) async throws -> Bool {
        try await stored.clearSession(withRefreshToken: refreshToken)
    }
}

/// The accounts whose cooks were taken out of the system search.
private actor PurgedSearch {
    private(set) var accounts: [String?] = []
    private var meanwhile: (@Sendable () async -> Void)?
    func duringNextPurge(_ meanwhile: @escaping @Sendable () async -> Void) { self.meanwhile = meanwhile }
    func purged(of account: String?) async {
        accounts.append(account)
        let happening = meanwhile
        meanwhile = nil
        await happening?()
    }
}

/// Holds whoever passes while it is closed.
private actor Gate {
    private var isClosed = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func close() { isClosed = true }
    func open() {
        isClosed = false
        waiting.forEach { $0.resume() }
        waiting = []
    }
    func pass() async {
        if isClosed { await withCheckedContinuation { waiting.append($0) } }
    }
    func waitUntilHeld() async throws {
        let deadline = ContinuousClock.now + .seconds(60)
        while waiting.isEmpty {
            try #require(ContinuousClock.now < deadline, "nobody came")
            try await Task.sleep(for: .milliseconds(5))
        }
    }
}

/// Spoonjoy's sync page and an accepted change, for requests as the app sends them. It can hold its answers.
private actor HeldKitchenServer: URLSessionPerforming {
    enum Kind { case reads, changes, renewals }

    /// The token each request carried.
    private(set) var reads: [String] = []
    private(set) var changes: [String] = []
    private var ended = Set<String>()
    private var isOffline = false
    private var isBroken = false
    private var refusesRenewals = false
    /// Each cook's one recipe, and the answer to a change, as JSON.
    private var recipes: [String: (id: String, json: String)] = [:]
    private var changeAnswer: String?
    private var held: Kind?
    private var waiting: [CheckedContinuation<Void, Never>] = []

    /// The token is worth nothing any more, as after a sign-out.
    func end(_ token: String) { ended.insert(token) }
    func goOffline() { isOffline = true }
    func keep(_ recipeID: String, _ recipe: String, for cook: String) { recipes[cook] = (recipeID, recipe) }
    func answer(changesWith body: String) { changeAnswer = body }
    /// Answers never arrive, so nobody can tell what became of a change.
    func breakDown() { isBroken = true }
    func comeBack() {
        isOffline = false
        isBroken = false
    }
    /// The sign-in has ended for good.
    func refuseRenewals() { refusesRenewals = true }
    func hold(_ kind: Kind) { held = kind }
    func answer() {
        held = nil
        waiting.forEach { $0.resume() }
        waiting = []
    }
    func waitUntilHeld() async throws {
        let deadline = ContinuousClock.now + .seconds(60)
        while waiting.isEmpty {
            try #require(ContinuousClock.now < deadline, "nothing was sent")
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    /// Asks for a new token.
    func renew() async throws {
        if held == .renewals {
            await withCheckedContinuation { waiting.append($0) }
        }
        if isOffline {
            throw APITransportError(kind: .offline, requestID: nil, statusCode: nil, apiError: nil, retryDecision: .doNotRetry)
        }
        if refusesRenewals {
            throw try #require(OAuthErrorResponse.transportError(
                statusCode: 400, isJSON: true, data: Data(#"{"error":"invalid_grant"}"#.utf8), requestID: "req", retryAfterSeconds: nil
            ))
        }
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        let token = String((request.value(forHTTPHeaderField: "Authorization") ?? "").dropFirst("Bearer ".count))
        // An export and the list of blocked cooks are asked for by hand, like a change.
        let isAskedByHand = ["export", "blocks"].contains(request.url?.lastPathComponent)
        let kind: Kind = request.httpMethod == "GET" && !isAskedByHand ? .reads : .changes
        if kind == .reads { reads.append(token) } else { changes.append(token) }
        if kind == held {
            await withCheckedContinuation { waiting.append($0) }
        }
        if isOffline { throw URLError(.notConnectedToInternet) }
        if isBroken { throw URLError(.badServerResponse) }
        let status = ended.contains(token) ? 401 : 200
        let body: String
        if status == 401 {
            body = #"{"ok":false,"requestId":"req","error":{"code":"invalid_token","message":"Sign in again.","status":401}}"#
        } else if kind == .reads {
            let cook = token.dropFirst("sj_".count).split(separator: "-")[0]
            let entries = recipes[String(cook)].map {
                #"{"action":"upsert","kind":"recipe","resourceId":"\#($0.id)","updatedAt":"2026-06-01T12:00:00.000Z","payload":\#($0.json),"tombstone":null}"#
            } ?? ""
            body = #"{"ok":true,"requestId":"req","data":{"freshness":{"accountId":"\#(cook)","environment":"production","schemaVersion":1,"sourceEndpoint":"/api/v1/me/sync","generatedAt":"2026-06-01T12:00:00.000Z","lastValidatedAt":"2026-06-01T12:00:00.000Z"},"entries":[\#(entries)],"nextCursor":null,"hasMore":false}}"#
        } else {
            let isNewRecipe = request.url?.lastPathComponent == "recipes"
            body = #"{"ok":true,"requestId":"req","data":\#(changeAnswer ?? (isNewRecipe ? #"{"recipe":{"id":"ari_stew"}}"# : "{}"))}"#
        }
        return (
            Data(body.utf8),
            HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": "application/json"])!
        )
    }
}

/// Spoonjoy's cook progress for Ari. It remembers who asked for which recipe, and can hold its first answer.
private actor HeldCookServer {
    private(set) var asked: [String] = []
    private var kept: [String: CookSyncProgress] = [:]
    private var isHolding = false
    private var waiting: CheckedContinuation<Void, Never>?

    func keep(_ progress: CookSyncProgress, recipeID: String) { kept[recipeID] = progress }
    func hold() { isHolding = true }
    func answer() {
        waiting?.resume()
        waiting = nil
    }
    func waitUntilHeld() async throws {
        let deadline = ContinuousClock.now + .seconds(60)
        while waiting == nil {
            try #require(ContinuousClock.now < deadline, "nothing was sent")
            try await Task.sleep(for: .milliseconds(5))
        }
    }

    func read(recipeID: String, token: String) async -> CookSyncResult {
        asked.append("\(token) \(recipeID)")
        if isHolding {
            isHolding = false
            await withCheckedContinuation { waiting = $0 }
        }
        guard token == "sj_ari", let progress = kept[recipeID] else { return .stopped }
        return .state(CookServerSnapshot(attemptID: "attempt", revision: 1, progress: progress))
    }
}

private struct CookClient: CookSessionClient {
    let server: HeldCookServer
    let token: String

    func read(recipeID: String) async -> CookSyncResult { await server.read(recipeID: recipeID, token: token) }
    func start(recipeID _: String) async -> CookSyncResult { .stopped }
    func patch(recipeID _: String, server _: CookServerSnapshot, changes _: CookSyncChanges, mutationID _: String) async -> CookSyncResult { .stopped }
}
