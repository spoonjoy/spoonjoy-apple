import Foundation
@testable import SpoonjoyCore
import Testing

/// The live store's part: the cook's names are read after a sync, a change shows at once and still shows once it is sent,
/// and My Recipes filters by them.
@MainActor
@Suite("The store's tags, categories and tools")
struct OrganizerStoreTests {
    private static let soup = Recipe.cookSyncFixture(id: "minestrone")
    private static let curry = Recipe.cookSyncFixture(id: "tom-yum")
    private nonisolated static let now = Date(timeIntervalSince1970: 1_793_000_000)

    @Test("names are read after a sync, a change shows at once and after it is sent, and My Recipes filters by them")
    func organizesAndFilters() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("spoonjoy-organizers-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let transport = try OrganizerSyncTransport(recipes: [Self.soup, Self.curry], answers: [.changed(KitchenOrganizersTests.kitchen)])
        let store = try await Self.store(directory, transport)
        #expect(store.bootstrapState.contentState.myRecipesFiltering(OrganizerFilter()) == nil, "nothing to filter before the kitchen is read")
        let unread = store.bootstrapState.contentState
        #expect(unread.myRecipesCatalog(filteredBy: OrganizerFilter()) == unread.myRecipesCatalog)

        await store.bootstrap()
        await store.waitForSync()
        #expect(store.bootstrapState.contentState.organizers == KitchenOrganizersTests.kitchen)

        var filter = OrganizerFilter()
        filter.toggle(.has, KitchenOrganizersTests.spicy.key)
        #expect(store.bootstrapState.contentState.myRecipesCatalog(filteredBy: filter).rows.map(\.id) == ["tom-yum"])
        #expect(store.bootstrapState.contentState.myRecipesFiltering(filter)?.filteredIDs == ["tom-yum"])

        let change = RecipeOrganizerChange(added: [KitchenOrganizersTests.spicy], removed: [KitchenOrganizersTests.weeknight])
        try await store.queueMutations([.recipeOrganize(recipeID: "minestrone", clientMutationID: "cm_organize", change: change, createdAt: "2026-12-26T00:00:00.000Z")])
        #expect(store.bootstrapState.contentState.organizers?.line(on: "minestrone") == "Spicy · Soup", "it shows before it is sent")
        #expect(await transport.sent.isEmpty)

        await store.requestSync(trigger: .foreground).value
        await store.waitForSync()
        #expect(await transport.sent == ["cm_organize"])
        #expect(store.bootstrapState.contentState.queuedMutations.isEmpty)
        #expect(store.bootstrapState.contentState.organizers?.line(on: "minestrone") == "Spicy · Soup", "it still shows once sent, before the next read")
        #expect(Set(store.bootstrapState.contentState.myRecipesCatalog(filteredBy: filter).rows.map(\.id)) == ["minestrone", "tom-yum"])
    }

    // MARK: A saved change this build can't read (docs/statecharts/sync-drain/UnreadableChange.tla)

    /// The saved queue of a phone whose newer build organized Tom yum, then toast, then Tom yum again, after any change
    /// `ahead` of them.
    private static func savedQueue(in directory: URL, ahead: [NativeQueuedMutation] = []) throws -> URL {
        let file = directory.appendingPathComponent("sync.json")
        func organize(_ recipeID: String, _ id: String) throws -> NativeQueuedMutation {
            try .recipeOrganize(recipeID: recipeID, clientMutationID: id, change: RecipeOrganizerChange(added: [KitchenOrganizersTests.weeknight], removed: []), createdAt: "2026-12-26T00:00:00.000Z")
        }
        try JSONFileStore<NativeSyncSnapshot>(fileURL: file).save(NativeSyncSnapshot(
            accountID: "chef_ari", environment: .production, checkpoint: nil,
            queue: try NativeMutationQueue(mutations: ahead + [
                RecipeOrganizeSendTests.unreadable(organize("tom-yum", "cm_unreadable")), organize("toast", "cm_toast"), organize("tom-yum", "cm_later"),
            ])
        ))
        return file
    }

    /// Opens the app on what is saved in `directory`, and waits for its first sync.
    private static func launch(_ directory: URL, _ file: URL, online: Bool = true, turningDown: String? = nil) async throws -> (NativeLiveAppStore, OrganizerSyncTransport) {
        let transport = try OrganizerSyncTransport(
            recipes: [curry, Recipe.cookSyncFixture(id: "toast")], answers: [], server: OrganizerServer(states: [KitchenOrganizersTests.kitchen]), online: online, turningDown: turningDown
        )
        let store = try await store(directory, transport, FileBackedNativeSyncStore(fileURL: file))
        await store.bootstrap()
        await store.waitForSync()
        return (store, transport)
    }

    private static func temporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("spoonjoy-organizers-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private static let unreadableMessage = "This change can't be read. Discard it, then organize the recipe again."

    @Test("it is held on its recipe, still held after a relaunch, and gone for good once discarded, while other recipes' changes go")
    func unreadableChangeSurvivesARelaunchUntilDiscarded() async throws {
        let directory = try Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = try Self.savedQueue(in: directory)

        let (first, sending) = try await Self.launch(directory, file)
        #expect(first.bootstrapState.contentState.recipeEditorConflict(for: "tom-yum")?.message == Self.unreadableMessage)
        #expect(first.bootstrapState.contentState.recipeEditorConflict(for: "toast") == nil)
        #expect(await sending.sent == ["cm_toast"], "the other recipe's change goes, and Tom yum's later one waits")

        let (second, afterRelaunch) = try await Self.launch(directory, file)
        #expect(second.bootstrapState.contentState.recipeEditorConflict(for: "tom-yum")?.message == Self.unreadableMessage)
        #expect(await afterRelaunch.sent.isEmpty)
        try await second.discardQueuedMutation(clientMutationID: "cm_unreadable")
        #expect(second.bootstrapState.contentState.recipeEditorConflict(for: "tom-yum") == nil)
        #expect(second.bootstrapState.contentState.queuedMutations.map(\.clientMutationID) == ["cm_later"], "Discard takes only that change")

        let (third, afterDiscard) = try await Self.launch(directory, file)
        #expect(await afterDiscard.sent == ["cm_later"])
        #expect(third.bootstrapState.contentState.queuedMutations.isEmpty)
        #expect(third.bootstrapState.contentState.syncConflicts.isEmpty)
    }

    @Test("opened again without a connection, its recipe still says so and still offers Discard")
    func unreadableChangeIsHeldOffline() async throws {
        let directory = try Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = try Self.savedQueue(in: directory)
        _ = try await Self.launch(directory, file)

        let (store, _) = try await Self.launch(directory, file, online: false)
        #expect(store.bootstrapState.contentState.recipeEditorConflict(for: "tom-yum")?.message == Self.unreadableMessage)
        try await store.discardQueuedMutation(clientMutationID: "cm_unreadable")
        #expect(store.bootstrapState.contentState.recipeEditorConflict(for: "tom-yum") == nil)
        #expect(try await FileBackedNativeSyncStore(fileURL: file).loadQueue().mutations.map(\.clientMutationID) == ["cm_later"])
    }

    @Test("behind another held change to its recipe, it still offers Discard once that one is discarded")
    func unreadableChangeBehindAnotherHeldChange() async throws {
        let directory = try Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = try Self.savedQueue(in: directory, ahead: [.recipeUpdate(
            recipeID: "tom-yum", clientMutationID: "cm_ahead", title: "Tom yum goong", description: nil, servings: nil, createdAt: "2026-12-25T00:00:00.000Z"
        )])

        // The sync never reaches the unreadable change: the one ahead of it on the same recipe is held first.
        let (store, _) = try await Self.launch(directory, file, turningDown: "cm_ahead")
        #expect(store.bootstrapState.contentState.syncConflicts.map(\.clientMutationID) == ["cm_ahead", "cm_unreadable"])
        #expect(store.bootstrapState.contentState.recipeEditorConflict(for: "tom-yum")?.message == "The server said no.")
        try await store.discardQueuedMutation(clientMutationID: "cm_ahead")
        #expect(store.bootstrapState.contentState.recipeEditorConflict(for: "tom-yum")?.message == Self.unreadableMessage)
        try await store.discardQueuedMutation(clientMutationID: "cm_unreadable")
        #expect(store.bootstrapState.contentState.syncConflicts.isEmpty)
    }

    @Test("discarded while a sync runs, it isn't something to review when that sync ends")
    func unreadableChangeDiscardedDuringASync() async throws {
        let directory = try Self.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = try Self.savedQueue(in: directory)
        let (store, transport) = try await Self.launch(directory, file)
        try await store.queueMutations([.recipeOrganize(
            recipeID: "toast", clientMutationID: "cm_second", change: RecipeOrganizerChange(added: [KitchenOrganizersTests.soup], removed: []), createdAt: "2026-12-26T00:01:00.000Z"
        )])

        // The sync has already held the unreadable change when it reaches toast's.
        await transport.beforeSending("cm_second") { try? await store.discardQueuedMutation(clientMutationID: "cm_unreadable") }
        await store.requestSync(trigger: .foreground).value
        await store.waitForSync()
        #expect(await transport.sent == ["cm_toast", "cm_second"])
        #expect(store.bootstrapState.contentState.queuedMutations.map(\.clientMutationID) == ["cm_later"])
        #expect(store.bootstrapState.contentState.syncConflicts.isEmpty)
        if case .conflict = store.bootstrapState.contentState.offlineIndicatorState.display {
            Issue.record("The status still says changes need review")
        }
    }

    static func store(_ directory: URL, _ transport: any NativeSyncTransport, _ saved: (any NativeSyncStore)? = nil, after seconds: TimeInterval = 0) async throws -> NativeLiveAppStore {
        let vault = InMemoryTokenVault()
        try await vault.saveClientID("client_live")
        try await vault.saveSession(try AuthSession(
            clientID: "client_live", accessToken: "sj_access", refreshToken: "sj_refresh", tokenType: "Bearer",
            expiresAt: now.addingTimeInterval(600), scope: NativeAuthSession.defaultScope, accountID: "chef_ari"
        ))
        let syncStore = saved ?? InMemoryNativeSyncStore(accountID: "chef_ari", environment: .production, checkpoint: nil, queue: NativeMutationQueue())
        let engine = NativeSyncEngine(store: syncStore, transport: transport, clock: { now.addingTimeInterval(seconds) })
        return NativeLiveAppStore(dependencies: NativeLiveAppStoreDependencies(
            authSessionRepository: NativeAuthSessionRepository(
                vault: vault,
                clientName: "Spoonjoy Organizer Tests",
                registerClient: { _, _ in throw URLError(.unsupportedURL) },
                exchangeCode: { _, _, _, _ in throw URLError(.unsupportedURL) },
                refresh: { _, _ in throw URLError(.unsupportedURL) },
                revoke: { _, _ in },
                now: { now }
            ),
            cacheStore: NativeDurableCacheStore(fileURL: directory.appendingPathComponent("cache.json")),
            syncStore: syncStore,
            syncEngine: engine,
            syncTriggerCoordinator: NativeSyncTriggerCoordinator(runner: engine, configuration: .spoonjoyProduction),
            appStateStoreProvider: { nil },
            configuration: .spoonjoyProduction,
            cacheEnvironment: .production,
            bootstrapMode: .liveFirst,
            cookSessionClient: { _ in OffCookSessionClient() },
            cookSessionPushDelay: .seconds(3_600),
            now: { now }
        ))
    }
}

/// Syncs `recipes`, and answers a read of the names with each of `answers` in turn, then with nothing new. It takes every
/// change but `turningDown`, or sends it to `server` the way the app does. Not `online`, nothing gets through.
private actor OrganizerSyncTransport: NativeSyncTransport {
    private let data: NativeSyncData
    private var answers: [KitchenOrganizersAnswer]
    private let sender: URLSessionNativeSyncTransport?
    private let online: Bool
    private let turningDown: String?
    private var before: [String: @Sendable () async -> Void] = [:]
    private(set) var sent: [String] = []

    init(recipes: [Recipe], answers: [KitchenOrganizersAnswer], server: OrganizerServer? = nil, online: Bool = true, turningDown: String? = nil) throws {
        self.answers = answers
        self.online = online
        self.turningDown = turningDown
        sender = server.map { URLSessionNativeSyncTransport(apiTransport: URLSessionAPITransport(session: $0)) }
        data = NativeSyncData(
            freshness: NativeSyncFreshness(
                accountID: "chef_ari", environment: .production, schemaVersion: 1, sourceEndpoint: "/api/v1/me/sync",
                generatedAt: "2026-12-26T00:00:00.000Z", lastValidatedAt: "2026-12-26T00:00:00.000Z"
            ),
            entries: try recipes.map {
                NativeSyncEntry(action: .upsert, kind: .recipe, resourceID: $0.id, updatedAt: $0.updatedAt, payload: try JSONValue.encoded($0), tombstone: nil)
            },
            nextCursor: nil,
            hasMore: false
        )
    }

    func bootstrap(request _: APIRequest, configuration _: APIClientConfiguration) async throws -> NativeSyncBootstrapResult {
        guard online else {
            throw APITransportError(kind: .offline, requestID: nil, statusCode: nil, apiError: nil, retryDecision: .doNotRetry)
        }
        return .syncData(data)
    }

    func beforeSending(_ clientMutationID: String, _ action: @escaping @Sendable () async -> Void) {
        before[clientMutationID] = action
    }

    func send(_ mutation: NativeQueuedMutation, configuration: APIClientConfiguration) async throws -> NativeSyncMutationResult {
        await before[mutation.clientMutationID]?()
        guard mutation.clientMutationID != turningDown else {
            return .conflict(kind: .validation, serverRevision: nil, message: "The server said no.")
        }
        let result = try await sender?.send(mutation, configuration: configuration) ?? .success(serverRevision: nil)
        if case .success = result {
            sent.append(mutation.clientMutationID)
        }
        return result
    }

    func readOrganizers(knownVersion _: String?, configuration _: APIClientConfiguration) async throws -> KitchenOrganizersAnswer {
        answers.isEmpty ? .unchanged : answers.removeFirst()
    }
}
