import Foundation
@testable import SpoonjoyCore
import Testing

/// A change the server turned down stays on the phone until the cook settles it, so what it says, and the way to settle
/// it, stay too: closing the app or losing the connection doesn't hide them.
@MainActor
@Suite("A change the server turned down is still held when the app opens without a connection")
struct HeldChangeRelaunchTests {
    private nonisolated static let at = "2026-12-26T00:00:00.000Z"
    private static let recipe = Recipe.cookSyncFixture(id: "soup")
    private nonisolated static let turnedDown = NativeSyncConflict(clientMutationID: "cm_held", kind: .validation, serverRevision: nil, message: "The server said no.")

    private nonisolated static let refusal = NativeSyncMutationResult.conflict(kind: .validation, serverRevision: nil, message: turnedDown.message)

    nonisolated static let changes: [NativeQueuedMutation] = [
        .recipeUpdate(recipeID: "soup", clientMutationID: "cm_held", title: "Better soup", description: nil, servings: nil, createdAt: at),
        .shoppingCheckItem(itemID: "item_1", checked: true, clientMutationID: "cm_held", createdAt: at),
        .cookbookUpdate(cookbookID: "cookbook_1", title: "Soups", clientMutationID: "cm_held", createdAt: at),
    ]

    @Test("it keeps its message, and Discard clears it", arguments: changes)
    func turnedDownChange(change: NativeQueuedMutation) async throws {
        let phone = try HeldChangePhone([change])
        defer { phone.erase() }
        let first = try await phone.launch(HeldChangeTransport(Self.recipe, result: Self.refusal))
        #expect(first.bootstrapState.contentState.syncConflicts == [Self.turnedDown])

        let second = try await phone.launch(HeldChangeTransport(Self.recipe, result: nil))
        #expect(second.bootstrapState.contentState.syncConflicts == [Self.turnedDown])
        try await second.discardQueuedMutation(clientMutationID: "cm_held")
        #expect(second.bootstrapState.contentState.syncConflicts.isEmpty)
        #expect(second.bootstrapState.contentState.queuedMutations.isEmpty)
    }

    @Test("a meal the server refused keeps its reason, until it is taken off the plan")
    func refusedMeal() async throws {
        let phone = try HeldChangePhone([.planAddEntry(
            noting: "Toast", note: "", on: try #require(MealPlanDay("2026-12-28")), .dinner, clientMutationID: "cm_held", createdAt: Self.at
        )])
        defer { phone.erase() }
        _ = try await phone.launch(HeldChangeTransport(Self.recipe, result: .refused(message: Self.turnedDown.message)))
        let store = try await phone.launch(HeldChangeTransport(Self.recipe, result: nil))
        #expect(store.bootstrapState.contentState.syncConflicts == [Self.turnedDown])

        let meal = NativeQueuedMutation.localPlanEntryID(addedBy: "cm_held")
        let removal = NativeQueuedMutation.planRemoveEntry(id: meal, clientMutationID: "cm_remove", createdAt: Self.at)
        let saved = try await phone.saved()
        #expect(try NativeMutationQueue(mutations: saved + [removal]).heldConflicts.isEmpty)
        try await store.removeFromMealPlan(entryID: meal, clientMutationID: "cm_remove")
        #expect(store.bootstrapState.contentState.syncConflicts.isEmpty)
    }

    @Test("an edit that clashes with one made elsewhere can still be settled, and its choice is what waits to be sent", arguments: [true, false])
    func clashingEdit(keepsMine: Bool) async throws {
        let clash = NativeRecipeEditConflict(
            fields: [.init(field: .title, mine: "Better soup", theirs: "Their soup")],
            unconflicted: [NativeRecipeFieldChange(field: .servings, value: nil, base: NativeRecipeFieldBase("2"))],
            server: NativeRecipeServerVersion(fields: NativeRecipeFields(title: "Their soup", description: nil, servings: "2"), updatedAt: "2026-12-26T01:00:00.000Z")
        )
        let phone = try HeldChangePhone([Self.changes[0]])
        defer { phone.erase() }
        _ = try await phone.launch(HeldChangeTransport(Self.recipe, result: .conflict(
            kind: .recipeEdit(clash), serverRevision: .updatedAt("2026-12-26T01:00:00.000Z"), message: NativeRecipeEditConflict.message
        )))

        let store = try await phone.launch(HeldChangeTransport(Self.recipe, result: nil))
        #expect(store.bootstrapState.contentState.recipeEditorConflict(for: "soup")?.recipeEdit == clash)
        try await store.resolveRecipeEditConflict(clientMutationID: "cm_held", keeping: keepsMine ? .mine : .theirs)
        await store.waitForSync()
        #expect(store.bootstrapState.contentState.syncConflicts.isEmpty)
        #expect(try await phone.saved().first?.recipeEdit?.changes.map(\.field) == (keepsMine ? [.title, .servings] : [.servings]))
    }

    @Test("once the server takes it, or only asks for it later, nothing says it was turned down", arguments: [
        NativeSyncMutationResult.success(serverRevision: nil), .retry(afterSeconds: 60, message: "Busy."),
    ])
    func answeredLater(answer: NativeSyncMutationResult) async throws {
        let phone = try HeldChangePhone([Self.changes[0]])
        defer { phone.erase() }
        _ = try await phone.launch(HeldChangeTransport(Self.recipe, result: Self.refusal))
        let second = try await phone.launch(HeldChangeTransport(Self.recipe, result: answer))
        #expect(second.bootstrapState.contentState.syncConflicts.isEmpty)
        let third = try await phone.launch(HeldChangeTransport(Self.recipe, result: nil))
        #expect(third.bootstrapState.contentState.syncConflicts.isEmpty)
    }

    @Test("it is still held when the connection goes before the sync ends")
    func connectionLostMidSync() async throws {
        let later = try NativeQueuedMutation.recipeOrganize(
            recipeID: "toast", clientMutationID: "cm_later", change: RecipeOrganizerChange(added: [KitchenOrganizersTests.soup], removed: []), createdAt: "2026-12-26T00:01:00.000Z"
        )
        let phone = try HeldChangePhone([Self.changes[0], later])
        defer { phone.erase() }
        let store = try await phone.launch(HeldChangeTransport(Self.recipe, result: Self.refusal, losingConnectionAt: "cm_later"))
        #expect(store.bootstrapState.contentState.syncConflicts == [Self.turnedDown])
        #expect(try await phone.saved().map(\.conflict) == [Self.turnedDown, nil])
    }

    @Test("a reason a newer build saved in a way this one can't read leaves the change waiting, and the rest of the queue loads")
    func unreadableReason() throws {
        let saved = try JSONEncoder().encode(Self.changes[0].recording(Self.turnedDown))
        #expect(try JSONDecoder().decode(NativeQueuedMutation.self, from: saved).conflict == Self.turnedDown)
        let newer = String(decoding: saved, as: UTF8.self).replacingOccurrences(of: "\"validation\"", with: "\"unheardOf\"")
        let read = try JSONDecoder().decode(NativeQueuedMutation.self, from: Data(newer.utf8))
        #expect(read.conflict == nil)
        #expect(read.lastError == Self.turnedDown.message)
    }
}

/// One phone's saved files, starting with `changes` waiting to be sent.
@MainActor
struct HeldChangePhone {
    let directory: URL
    var file: URL { directory.appendingPathComponent("sync.json") }

    init(_ changes: [NativeQueuedMutation]) throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("spoonjoy-held-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONFileStore<NativeSyncSnapshot>(fileURL: file).save(NativeSyncSnapshot(
            accountID: "chef_ari", environment: .production, checkpoint: nil, queue: try NativeMutationQueue(mutations: changes)
        ))
    }

    /// Opens the app, and waits for its first sync.
    func launch(_ transport: HeldChangeTransport) async throws -> NativeLiveAppStore {
        let store = try await OrganizerStoreTests.store(directory, transport, FileBackedNativeSyncStore(fileURL: file))
        await store.bootstrap()
        await store.waitForSync()
        return store
    }

    func saved() async throws -> [NativeQueuedMutation] {
        try await FileBackedNativeSyncStore(fileURL: file).loadQueue().mutations
    }

    func erase() {
        try? FileManager.default.removeItem(at: directory)
    }
}

/// Syncs `recipe` and answers every change with `result`. With no result there is no connection,
/// and none is left when it gets to `losingConnectionAt`.
struct HeldChangeTransport: NativeSyncTransport {
    let recipe: Recipe
    let result: NativeSyncMutationResult?
    let losingConnectionAt: String?

    init(_ recipe: Recipe, result: NativeSyncMutationResult?, losingConnectionAt: String? = nil) {
        self.recipe = recipe
        self.result = result
        self.losingConnectionAt = losingConnectionAt
    }

    private static let offline = APITransportError(kind: .offline, requestID: nil, statusCode: nil, apiError: nil, retryDecision: .doNotRetry)

    func bootstrap(request _: APIRequest, configuration _: APIClientConfiguration) async throws -> NativeSyncBootstrapResult {
        guard result != nil else { throw Self.offline }
        return .syncData(NativeSyncData(
            freshness: NativeSyncFreshness(
                accountID: "chef_ari", environment: .production, schemaVersion: 1, sourceEndpoint: "/api/v1/me/sync",
                generatedAt: "2026-12-26T00:00:00.000Z", lastValidatedAt: "2026-12-26T00:00:00.000Z"
            ),
            entries: [NativeSyncEntry(action: .upsert, kind: .recipe, resourceID: recipe.id, updatedAt: recipe.updatedAt, payload: try JSONValue.encoded(recipe), tombstone: nil)],
            nextCursor: nil,
            hasMore: false
        ))
    }

    func send(_ mutation: NativeQueuedMutation, configuration _: APIClientConfiguration) async throws -> NativeSyncMutationResult {
        guard let result, mutation.clientMutationID != losingConnectionAt else { throw Self.offline }
        return result
    }
}
