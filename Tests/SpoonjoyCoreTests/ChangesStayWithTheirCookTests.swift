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
    nonisolated private static func session(_ cook: String, account: String? = nil, hasAccount: Bool = true, hasEnded: Bool = false) throws -> AuthSession {
        try AuthSession(
            clientID: "client_live", accessToken: "sj_\(cook)", refreshToken: "refresh_\(cook)", tokenType: "Bearer",
            expiresAt: now.addingTimeInterval(hasEnded ? -1 : 600), scope: NativeAuthSession.defaultScope, accountID: hasAccount ? account ?? cook : nil
        )
    }

    private struct Kitchen {
        let store: NativeLiveAppStore
        let engine: NativeSyncEngine
        let syncStore: InMemoryNativeSyncStore
        let server: HeldKitchenServer
        let cookServer: HeldCookServer
        let vault: NamesKeptVault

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

    private static func withKitchen(
        ariHasAccount: Bool = true, queued: [NativeQueuedMutation] = [], _ body: @MainActor (Kitchen) async throws -> Void
    ) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("spoonjoy-own-cook-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let server = HeldKitchenServer()
        let cookServer = HeldCookServer()
        let configuration = APIClientConfiguration.spoonjoyProduction
        let vault = NamesKeptVault()
        try await vault.saveClientID("client_live")
        try await vault.saveSession(try session("ari", hasAccount: ariHasAccount))
        let tokens = OAuthTokenResponse(accessToken: "sj_ari-renewed", refreshToken: "refresh_new", tokenType: "Bearer", expiresIn: 3_600, scope: NativeAuthSession.defaultScope)
        let repository = NativeAuthSessionRepository(
            vault: vault, clientName: "Spoonjoy Apple Tests", registerClient: { _, _ in "client_live" },
            exchangeCode: { _, _, _, _ in tokens }, refresh: { _, _ in
                try await server.renew()
                return tokens
            }, revoke: { _, _ in }, now: { now }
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
            cookSessionClient: { CookClient(server: cookServer, token: $0.bearerToken ?? "") },
            now: { now }
        ))
        try await body(Kitchen(store: store, engine: engine, syncStore: syncStore, server: server, cookServer: cookServer, vault: vault))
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
    private var held: Kind?
    private var waiting: [CheckedContinuation<Void, Never>] = []

    /// The token is worth nothing any more, as after a sign-out.
    func end(_ token: String) { ended.insert(token) }
    func goOffline() { isOffline = true }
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
        let kind: Kind = request.httpMethod == "GET" ? .reads : .changes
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
            body = #"{"ok":true,"requestId":"req","data":{"freshness":{"accountId":"\#(cook)","environment":"production","schemaVersion":1,"sourceEndpoint":"/api/v1/me/sync","generatedAt":"2026-06-01T12:00:00.000Z","lastValidatedAt":"2026-06-01T12:00:00.000Z"},"entries":[],"nextCursor":null,"hasMore":false}}"#
        } else if request.url?.lastPathComponent == "recipes" {
            body = #"{"ok":true,"requestId":"req","data":{"recipe":{"id":"ari_stew"}}}"#
        } else {
            body = #"{"ok":true,"requestId":"req","data":{}}"#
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
