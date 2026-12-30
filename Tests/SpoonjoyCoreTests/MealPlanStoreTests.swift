import Foundation
import Testing
@testable import SpoonjoyCore

/// The meal plan as the app's store holds it, against a `FakePlanServer`.
@MainActor
@Suite("Meal plan in the app's store")
struct MealPlanStoreTests {
    /// The day the store itself takes for today, in this machine's time zone.
    nonisolated private static let now = Date(timeIntervalSince1970: 1_780_400_000)
    private static let today = MealPlanDay(now, in: .current)
    private static let createdAt = "2026-06-02T09:00:00.000Z"

    private static func add(_ id: String) -> NativeQueuedMutation {
        .planAddEntry(cooking: MealPlanRecipe(id: "recipe_lemon", title: "Lemon Pasta"), id: "recipe_lemon", scaleFactor: 1, on: today, .dinner, clientMutationID: id, createdAt: createdAt)
    }

    private static func withStore(
        readsPlan: Bool = true,
        _ body: @MainActor (NativeLiveAppStore, FakePlanServer, CountingBootstraps) async throws -> Void
    ) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("spoonjoy-meal-plan-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let server = FakePlanServer()
        let transport = CountingBootstraps(server: server)
        let configuration = APIClientConfiguration.spoonjoyProduction
        let syncStore = InMemoryNativeSyncStore(checkpoint: nil, queue: NativeMutationQueue())
        let engine = NativeSyncEngine(store: syncStore, transport: transport, clock: { now })
        let vault = InMemoryTokenVault()
        try await vault.saveClientID("client_live")
        try await vault.saveSession(try AuthSession(
            clientID: "client_live", accessToken: "sj_access", refreshToken: "sj_refresh", tokenType: "Bearer",
            expiresAt: now.addingTimeInterval(600), scope: NativeAuthSession.defaultScope, accountID: "chef_ari"
        ))
        let tokens = OAuthTokenResponse(accessToken: "sj_access", refreshToken: "sj_refresh", tokenType: "Bearer", expiresIn: 3_600, scope: NativeAuthSession.defaultScope)
        let planTransport: @Sendable (any APIAuthenticationRefresher) -> any SpoonjoyAPITransport = { refresher in
            URLSessionAPITransport(session: server, authenticationRefresher: refresher)
        }
        let store = NativeLiveAppStore(dependencies: NativeLiveAppStoreDependencies(
            authSessionRepository: NativeAuthSessionRepository(
                vault: vault, clientName: "Spoonjoy Apple Tests", registerClient: { _, _ in "client_live" },
                exchangeCode: { _, _, _, _ in tokens }, refresh: { _, _ in tokens }, revoke: { _, _ in }, now: { now }
            ),
            cacheStore: NativeDurableCacheStore(fileURL: directory.appendingPathComponent("cache.json")),
            syncStore: syncStore,
            syncEngine: engine,
            syncTriggerCoordinator: NativeSyncTriggerCoordinator(runner: engine, configuration: configuration),
            appStateStoreProvider: { nil },
            configuration: configuration,
            cacheEnvironment: .production,
            cookSessionClient: { _ in OffCookSessionClient() },
            mealPlanTransport: readsPlan ? planTransport : nil,
            now: { now }
        ))
        try await body(store, server, transport)
    }

    /// A sync, and the reading of the plan that follows it.
    private static func sync(_ store: NativeLiveAppStore) async {
        await store.bootstrap()
        await store.waitForSyncAndMealPlan()
    }

    private static func plan(_ store: NativeLiveAppStore) -> MealPlan? {
        store.bootstrapState.contentState.mealPlan
    }

    @Test("a sync shows the plan, and a week further away when it is opened")
    func syncShowsPlan() async throws {
        try await Self.withStore { store, server, _ in
            await server.plan("curry", on: Self.today.text)
            await server.plan("far", on: Self.today.adding(days: 200).text)
            await Self.sync(store)
            #expect(Self.plan(store)?.entries.map(\.id) == ["curry"])

            let week = Self.today.adding(days: 200).week(startingOn: 1)
            try await store.refreshMealPlan(showing: week)
            #expect(Self.plan(store)?.isLoaded(week) == true)
            #expect(Self.plan(store)?.entry(id: "far") != nil)

            await server.setOnline(false)
            await #expect(throws: APITransportError.self) { try await store.refreshMealPlan() }
            #expect(Self.plan(store)?.entries.count == 2)
        }
    }

    @Test("a server without a meal planner is told from one that couldn't answer, so the page can say so")
    func noPlanner() async throws {
        try await Self.withStore { store, server, _ in
            await Self.sync(store)
            await server.dropPlanner()
            let error = try #require(await #expect(throws: APITransportError.self) { try await store.refreshMealPlan() })
            #expect(MealPlanReadFailure(error) == .noPlanner)
            #expect(MealPlanReadFailure.noPlanner.message == "This server has no meal planner.")
        }
    }

    @Test("the app offers planning until its server says it has no planner, and again once it has one or the server is another")
    func offersPlanning() async throws {
        try await Self.withStore { store, server, _ in
            await server.setOnline(false)
            await Self.sync(store)
            #expect(store.serverHasMealPlanner, "nothing is known yet")

            // An ordinary sync finds out, with no visit to the Plan page.
            await server.setOnline(true)
            await server.dropPlanner()
            await Self.sync(store)
            #expect(!store.serverHasMealPlanner)

            await server.setOnline(false)
            await #expect(throws: APITransportError.self) { try await store.refreshMealPlan() }
            #expect(!store.serverHasMealPlanner, "no answer changes nothing")

            await server.setOnline(true)
            await server.gainPlanner()
            // What the app runs when it comes back to the front.
            store.requestSync(trigger: .foreground)
            await store.waitForSyncAndMealPlan()
            #expect(store.serverHasMealPlanner)
            await server.dropPlanner()
            await Self.sync(store)
            #expect(!store.serverHasMealPlanner)
        }
        // Choosing another server makes a new store (`SpoonjoyServerScopedStore`), which starts out not knowing.
        try await Self.withStore { store, _, _ in #expect(store.serverHasMealPlanner) }
    }

    @Test("why the plan couldn't be read is worked out from the error, and a reading called off is no failure")
    func readFailures() {
        func transport(_ kind: APITransportErrorKind) -> APITransportError {
            APITransportError(kind: kind, requestID: nil, statusCode: nil, apiError: nil, retryDecision: .doNotRetry)
        }
        #expect(MealPlanReadFailure(transport(.offline)) == .offline)
        #expect(MealPlanReadFailure(transport(.networkFailure)) == .failed)
        #expect(MealPlanReadFailure(transport(.cancelled)) == nil)
        #expect(MealPlanReadFailure(CancellationError()) == nil)
        #expect(MealPlanReadFailure(NativeIntentActionError.authRequired) == .signedOut)
        #expect(MealPlanReadFailure(TokenRefreshError.missingSession) == .signedOut)
        #expect(MealPlanReadFailure(TokenRefreshError.refreshInconclusive) == .failed)
        #expect(MealPlanReadFailure(MealPlanReadFailure.noPlanner) == .noPlanner)
        #expect(MealPlanReadFailure.signedOut.message == "Sign in to Spoonjoy to use your meal plan.")
        #expect(MealPlanReadFailure.offline.message == "You're offline, and that part of your plan isn't on this device yet. Connect and try again.")
        #expect(MealPlanReadFailure.failed.message == "Spoonjoy couldn't get your plan. Try again in a moment.")
    }

    @Test("someone else signing in from another window doesn't get their plan saved as this person's")
    func planOfTheNextPerson() async throws {
        try await Self.withStore { store, server, _ in
            await Self.sync(store)
            await server.plan("theirs", on: Self.today.text)
            let asked = await server.requests.count
            let state = try #require(OAuthState(rawValue: "state"))
            _ = try await store.authSessionRepository.startSignIn(state: state, codeChallenge: "challenge")
            let callback = try #require(URL(string: "\(NativeAuthSession.redirectURI.absoluteString)?code=code&state=state"))
            _ = try await store.authSessionRepository.handleOAuthCallback(callback, expectedState: state, codeVerifier: "verifier")
            await #expect(throws: TokenRefreshError.missingSession) { try await store.refreshMealPlan() }
            #expect(await server.requests.count == asked)
            #expect(Self.plan(store)?.entry(id: "theirs") == nil)
        }
    }

    @Test("a store that isn't given a way to read the plan asks the server nothing")
    func planNotRead() async throws {
        try await Self.withStore(readsPlan: false) { store, server, _ in
            await Self.sync(store)
            try await store.refreshMealPlan()
            #expect(await server.requests.isEmpty)
            #expect(Self.plan(store) == nil)
        }
    }

    @Test("a meal planned here shows at once, and after a sync under the server's id")
    func planShowsAtOnce() async throws {
        try await Self.withStore { store, server, _ in
            await Self.sync(store)
            try await store.queueMutation(Self.add("cm_add"))
            #expect(Self.plan(store)?.entries.map(\.id) == [NativeQueuedMutation.localPlanEntryID(addedBy: "cm_add")])
            await Self.sync(store)
            #expect(Self.plan(store)?.entries.map(\.id) == ["entry_cm_add"])
            #expect(await server.ids() == ["entry_cm_add"])
        }
    }

    @Test("a meal planned before the plan was ever read hides no meal that was there, when it never arrives")
    func addBeforeFirstRead() async throws {
        try await Self.withStore { store, server, _ in
            await server.setOnline(false)
            await Self.sync(store)
            try await store.queueMutation(Self.add("cm_add"))
            await server.planAgain("old", recipe: "recipe_lemon", scaleFactor: 1, on: Self.today.text)
            await server.refuse("cm_add", .init(status: 503, code: "unavailable"))
            await server.setOnline(true)
            await Self.sync(store)
            #expect(Self.plan(store)?.entries.map(\.id).sorted() == ["old", NativeQueuedMutation.localPlanEntryID(addedBy: "cm_add")])
        }
    }

    @Test("a meal planned while a sync runs, before the plan was ever read, waits for the plan to be read too")
    func addDuringSyncBeforeFirstRead() async throws {
        try await Self.withStore { store, server, transport in
            await server.planAgain("old", recipe: "recipe_lemon", scaleFactor: 1, on: Self.today.text)
            await server.setOnline(false)
            await Self.sync(store)
            await server.holdReads()
            await server.setOnline(true)
            let meal = Self.add("cm_add")
            await transport.beforeNextAnswer { try await store.queueMutation(meal) }
            await store.bootstrap()
            await server.waitForHeldRead()
            #expect(await server.bodies["cm_add"] == nil)

            await server.answerReads()
            await store.waitForSyncAndMealPlan()
            #expect(await server.ids() == ["entry_cm_add", "old"])
            #expect(Self.plan(store)?.entries.map(\.id).sorted() == ["entry_cm_add", "old"])
        }
    }

    @Test("while the server is slow to read the plan, every other change is still sent, and so are the next ones")
    func slowPlanReadHoldsUpNothing() async throws {
        let clear = { (id: String) in NativeQueuedMutation.shoppingClearCompleted(clientMutationID: id, createdAt: Self.createdAt) }
        try await Self.withStore { store, server, _ in
            await server.setOnline(false)
            await Self.sync(store)
            try await store.queueMutation(Self.add("cm_add"))
            try await store.queueMutation(clear("cm_clear"))
            await server.holdReads()
            await server.setOnline(true)

            await store.bootstrap()
            await server.waitForHeldRead()
            #expect(await server.bodies["cm_clear"] != nil)
            #expect(await server.bodies["cm_add"] == nil)
            #expect(store.bootstrapState.contentState.queuedMutations.map(\.clientMutationID) == ["cm_add"])

            try await store.queueMutation(clear("cm_clear_again"))
            await store.bootstrap()
            #expect(await server.bodies["cm_clear_again"] != nil)

            // The meal waited for one try at reading the plan, and goes as soon as that is over.
            await server.answerReads()
            await store.waitForSyncAndMealPlan()
            #expect(await server.ids() == ["entry_cm_add"])
            #expect(Self.plan(store)?.entries.map(\.id) == ["entry_cm_add"])
        }
    }

    @Test("a refresh on another page ends though the plan is never answered, and Plan's own waits for it")
    func otherPagesDoNotWaitForPlan() async throws {
        try await Self.withStore { store, server, transport in
            await Self.sync(store)
            await server.plan("curry", on: Self.today.text)
            await server.holdReads()
            let before = await transport.count

            // Pulling on Recipes: the account syncs, and the plan is still waiting for its answer.
            store.requestSync(trigger: .foreground)
            await store.waitForSync()
            #expect(await transport.count == before + 1)
            await server.waitForHeldRead()
            #expect(Self.plan(store)?.entries.isEmpty == true)

            // Pulling on Plan reads the plan too, and is over only once it has it.
            async let pulled: Void = store.refreshMealPlan()
            await server.answerReads()
            try await pulled
            #expect(Self.plan(store)?.entries.map(\.id) == ["curry"])
            await store.waitForSyncAndMealPlan()
        }
    }

    @Test("after the week goes on the shopping list, the list is read again")
    func shoppingReadsTheList() async throws {
        try await Self.withStore { store, server, transport in
            await server.plan("curry", on: Self.today.text)
            await Self.sync(store)
            let before = await transport.count
            try await store.queueMutation(.planShop(for: MealPlanDays(from: Self.today, to: Self.today), clientMutationID: "cm_shop", createdAt: Self.createdAt))
            #expect(Self.plan(store)?.entry(id: "curry")?.onShoppingList == false)
            await Self.sync(store)
            #expect(await transport.count == before + 2)
            #expect(Self.plan(store)?.entry(id: "curry")?.onShoppingList == true)
        }
    }

    @Test("shopping for the week says how many meals went on the list, and one still waiting says nothing yet")
    func shopAnswer() async throws {
        try await Self.withStore { store, server, _ in
            await server.plan("curry", on: Self.today.text)
            await Self.sync(store)
            let days = MealPlanDays(from: Self.today, to: Self.today)
            let result = try await store.queueMutations(
                [.planShop(for: days, clientMutationID: "cm_shop", createdAt: Self.createdAt)], drainImmediately: true
            )
            #expect(result.planShopAnswers == ["cm_shop": MealPlanShopAnswer(added: 1, missing: 0)])

            await server.setOnline(false)
            let waiting = try await store.queueMutations(
                [.planShop(for: days, clientMutationID: "cm_later", createdAt: Self.createdAt)], drainImmediately: true
            )
            #expect(waiting.planShopAnswers.isEmpty)
            #expect(waiting.remainingSubmittedClientMutationIDs == ["cm_later"])
        }
    }

    @Test("the sync other parts of the app start sends a waiting change to the plan")
    func outsideSync() async throws {
        try await Self.withStore { store, server, _ in
            await server.plan("curry", on: Self.today.text)
            await Self.sync(store)
            let removal = NativeQueuedMutation.planRemoveEntry(id: "curry", clientMutationID: "cm_remove", createdAt: Self.createdAt)
            _ = try await store.queueMutations([removal], drainImmediately: false)
            #expect(await server.ids() == ["curry"])

            _ = try await store.syncTriggerCoordinator.handle(.foreground)
            #expect(await server.ids().isEmpty)
        }
    }

    @Test("taking off a refused meal discards it, and any other meal is removed on the server")
    func removing() async throws {
        try await Self.withStore { store, server, _ in
            await server.plan("curry", on: Self.today.text)
            await server.refuse("cm_gone", .init(status: 409, code: "recipe_unavailable"))
            await Self.sync(store)
            try await store.queueMutation(Self.add("cm_gone"))
            await Self.sync(store)
            let local = NativeQueuedMutation.localPlanEntryID(addedBy: "cm_gone")
            #expect(Self.plan(store)?.entry(id: local) != nil)
            #expect(store.bootstrapState.contentState.syncConflicts.count == 1)

            try await store.removeFromMealPlan(entryID: local, clientMutationID: "cm_remove_gone")
            #expect(Self.plan(store)?.entries.map(\.id) == ["curry"])
            #expect(store.bootstrapState.contentState.queuedMutations.isEmpty)
            #expect(store.bootstrapState.contentState.syncConflicts.isEmpty)

            try await store.removeFromMealPlan(entryID: "curry", clientMutationID: "cm_remove")
            #expect(Self.plan(store)?.entries.isEmpty == true)
            await Self.sync(store)
            #expect(await server.ids().isEmpty)
        }
    }

    @Test("a meal planned on a server that turns out to have no planner can be taken off")
    func removingWithoutPlanner() async throws {
        try await Self.withStore { store, server, _ in
            await server.setOnline(false)
            await Self.sync(store)
            try await store.queueMutation(Self.add("cm_add"))
            await server.dropPlanner()
            await server.setOnline(true)
            await Self.sync(store)
            let local = NativeQueuedMutation.localPlanEntryID(addedBy: "cm_add")
            #expect(Self.plan(store)?.entry(id: local) != nil)

            try await store.removeFromMealPlan(entryID: local, clientMutationID: "cm_remove")
            #expect(Self.plan(store)?.entry(id: local) == nil)
            #expect(store.bootstrapState.contentState.queuedMutations.isEmpty)
        }
    }
}

/// `FakePlanSyncTransport`, counting the account syncs.
private actor CountingBootstraps: NativeSyncTransport {
    private(set) var count = 0
    private var beforeAnswer: (@Sendable () async throws -> Void)?
    private let transport: FakePlanSyncTransport

    init(server: FakePlanServer) {
        transport = FakePlanSyncTransport(server: server)
    }

    /// Does this once, while the next account sync waits for its answer.
    func beforeNextAnswer(_ action: @escaping @Sendable () async throws -> Void) {
        beforeAnswer = action
    }

    func bootstrap(request: APIRequest, configuration: APIClientConfiguration) async throws -> NativeSyncBootstrapResult {
        count += 1
        let action = beforeAnswer
        beforeAnswer = nil
        try await action?()
        return try await transport.bootstrap(request: request, configuration: configuration)
    }

    func send(_ mutation: NativeQueuedMutation, configuration: APIClientConfiguration) async throws -> NativeSyncMutationResult {
        try await transport.send(mutation, configuration: configuration)
    }
}
