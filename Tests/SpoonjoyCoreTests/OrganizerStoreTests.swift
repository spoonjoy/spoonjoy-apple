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

    private static func store(_ directory: URL, _ transport: OrganizerSyncTransport) async throws -> NativeLiveAppStore {
        let vault = InMemoryTokenVault()
        try await vault.saveClientID("client_live")
        try await vault.saveSession(try AuthSession(
            clientID: "client_live", accessToken: "sj_access", refreshToken: "sj_refresh", tokenType: "Bearer",
            expiresAt: now.addingTimeInterval(600), scope: NativeAuthSession.defaultScope, accountID: "chef_ari"
        ))
        let syncStore = InMemoryNativeSyncStore(accountID: "chef_ari", environment: .production, checkpoint: nil, queue: NativeMutationQueue())
        let engine = NativeSyncEngine(store: syncStore, transport: transport, clock: { now })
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

/// Syncs `recipes`, takes every change, and answers a read of the names with each of `answers` in turn, then with nothing new.
private actor OrganizerSyncTransport: NativeSyncTransport {
    private let data: NativeSyncData
    private var answers: [KitchenOrganizersAnswer]
    private(set) var sent: [String] = []

    init(recipes: [Recipe], answers: [KitchenOrganizersAnswer]) throws {
        self.answers = answers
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
        .syncData(data)
    }

    func send(_ mutation: NativeQueuedMutation, configuration _: APIClientConfiguration) async throws -> NativeSyncMutationResult {
        sent.append(mutation.clientMutationID)
        return .success(serverRevision: nil)
    }

    func readOrganizers(knownVersion _: String?, configuration _: APIClientConfiguration) async throws -> KitchenOrganizersAnswer {
        answers.isEmpty ? .unchanged : answers.removeFirst()
    }
}
