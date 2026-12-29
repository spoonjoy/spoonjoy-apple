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

    private nonisolated static let clash = NativeRecipeEditConflict(
        fields: [.init(field: .title, mine: "Better soup", theirs: "Their soup")],
        unconflicted: [NativeRecipeFieldChange(field: .servings, value: nil, base: NativeRecipeFieldBase("2"))],
        server: NativeRecipeServerVersion(fields: NativeRecipeFields(title: "Their soup", description: nil, servings: "2"), updatedAt: "2026-12-26T01:00:00.000Z")
    )

    private static func held(in store: NativeLiveAppStore) -> [NativeSyncConflict] {
        store.bootstrapState.contentState.syncConflicts
    }

    private nonisolated static func organize(_ id: String) throws -> NativeQueuedMutation {
        try .recipeOrganize(recipeID: "toast", clientMutationID: id, change: RecipeOrganizerChange(added: [KitchenOrganizersTests.weeknight], removed: []), createdAt: "2026-12-26T00:01:00.000Z")
    }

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

    @Test("an edit that clashes with one made elsewhere can still be settled, and its choice is what waits to be sent", arguments: [NativeRecipeEditChoice.mine, .theirs])
    func clashingEdit(choice: NativeRecipeEditChoice) async throws {
        let phone = try HeldChangePhone([Self.changes[0]])
        defer { phone.erase() }
        _ = try await phone.launch(HeldChangeTransport(Self.recipe, result: .conflict(
            kind: .recipeEdit(Self.clash), serverRevision: .updatedAt("2026-12-26T01:00:00.000Z"), message: NativeRecipeEditConflict.message
        )))

        let store = try await phone.launch(HeldChangeTransport(Self.recipe, result: nil))
        #expect(store.bootstrapState.contentState.recipeEditorConflict(for: "soup")?.recipeEdit == Self.clash)
        // A choice that couldn't be saved leaves the question as it was.
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: phone.directory.path)
        await #expect(throws: (any Error).self) { try await store.resolveRecipeEditConflict(clientMutationID: "cm_held", keeping: choice) }
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: phone.directory.path)
        await store.bootstrap()
        #expect(store.bootstrapState.contentState.recipeEditorConflict(for: "soup")?.recipeEdit == Self.clash)
        try await store.resolveRecipeEditConflict(clientMutationID: "cm_held", keeping: choice)
        await store.waitForSync()
        #expect(store.bootstrapState.contentState.syncConflicts.isEmpty)
        #expect(try await phone.saved().map(\.recipeEdit) == [Self.clash.resolved(keeping: choice)])
    }

    @Test("an edit put on top of a newer version says why the server turned that down")
    func turnedDownTheSecondTime() async throws {
        let phone = try HeldChangePhone([Self.changes[0]])
        defer { phone.erase() }
        let rebased = NativeRecipeEdit(changes: [NativeRecipeFieldChange(field: .title, value: "Better soup", base: NativeRecipeFieldBase("Soup"))], expectedUpdatedAt: "2026-12-26T01:00:00.000Z")
        let store = try await phone.launch(HeldChangeTransport(Self.recipe) { change in
            change.recipeEdit == rebased ? Self.refusal : .retry(afterSeconds: 5, message: NativeRecipeEditConflict.message, rebased: rebased)
        })
        #expect(Self.held(in: store) == [Self.turnedDown])
        #expect(try await phone.saved().map(\.recipeEdit) == [rebased])
    }

    @Test("a saved recipe the phone can't read doesn't stop the changes behind an edit the server already saved")
    func unreadableRecipe() async throws {
        let phone = try HeldChangePhone([Self.changes[0], Self.organize("cm_later")])
        defer { phone.erase() }
        var transport = HeldChangeTransport(Self.recipe, result: .success(serverRevision: nil, savedAt: "2026-12-26T01:00:00.000Z"))
        transport.payload = .object(["title": .string("Soup")])
        _ = try await phone.launch(transport)
        #expect(try await phone.saved().isEmpty)
    }

    @Test("once the server takes it, nothing says it was turned down")
    func acceptedLater() async throws {
        let phone = try HeldChangePhone([Self.changes[0]])
        defer { phone.erase() }
        _ = try await phone.launch(HeldChangeTransport(Self.recipe, result: Self.refusal))
        let store = try await phone.launch(HeldChangeTransport(Self.recipe, result: .success(serverRevision: nil)))
        #expect(store.bootstrapState.contentState.syncConflicts.isEmpty)
        #expect(try await phone.saved().isEmpty)
    }

    @Test("it is still held when the connection goes while it is sent again")
    func connectionLostWhileSending() async throws {
        let phone = try HeldChangePhone([Self.changes[0]])
        defer { phone.erase() }
        _ = try await phone.launch(HeldChangeTransport(Self.recipe, result: Self.refusal))
        // The sync's read got through, and then the app's own networking finds no connection.
        let lost = URLSessionNativeSyncTransport(apiTransport: URLSessionAPITransport(session: LostConnection()))
        let second = try await phone.launch(HeldChangeTransport(Self.recipe) { try await lost.send($0, configuration: .spoonjoyProduction) })
        #expect(second.bootstrapState.contentState.syncConflicts == [Self.turnedDown])
        let third = try await phone.launch(HeldChangeTransport(Self.recipe, result: nil))
        #expect(third.bootstrapState.contentState.syncConflicts == [Self.turnedDown])
    }

    @Test("the reason is saved as soon as the server answers, before the sync ends")
    func savedAtOnce() async throws {
        let phone = try HeldChangePhone([Self.changes[0], Self.organize("cm_later")])
        defer { phone.erase() }
        let whileSyncing = Seen<[NativeSyncConflict?]>()
        _ = try await phone.launch(HeldChangeTransport(Self.recipe) { change in
            guard change.clientMutationID == "cm_later" else { return Self.refusal }
            await whileSyncing.set(try await phone.saved().map(\.conflict))
            return .success(serverRevision: nil)
        })
        #expect(await whileSyncing.value == [Self.turnedDown, nil])
    }

    @Test("a choice made while a sync sends the old edit stands, and is what the server gets")
    func settledDuringASync() async throws {
        let phone = try HeldChangePhone([Self.changes[0]])
        defer { phone.erase() }
        let clashing = NativeSyncMutationResult.conflict(kind: .recipeEdit(Self.clash), serverRevision: nil, message: NativeRecipeEditConflict.message)
        let old = Self.changes[0].recipeEdit
        let kept = Self.clash.resolved(keeping: .theirs)
        let accepted = Seen<NativeRecipeEdit>()
        let app = Seen<NativeLiveAppStore>()
        let store = try await phone.launch(HeldChangeTransport(Self.recipe) { change in
            if change.recipeEdit == kept {
                await accepted.set(change.recipeEdit)
                return .success(serverRevision: nil)
            }
            if let store = await app.value {
                // Settling waits for this sync, so let it save the choice and carry on.
                Task { try? await store.resolveRecipeEditConflict(clientMutationID: "cm_held", keeping: .theirs) }
                for _ in 0..<2_000 {
                    guard try await phone.saved().first?.recipeEdit == old else { break }
                    try await Task.sleep(for: .milliseconds(5))
                }
            }
            return clashing
        })
        await app.set(store)
        await store.requestSync(trigger: .foreground).value
        await store.waitForSync()
        #expect(await accepted.value == kept)
        #expect(store.bootstrapState.contentState.syncConflicts.isEmpty)
        #expect(try await phone.saved().isEmpty)
    }

    @Test("discarding one during a sync doesn't bring back another that was just sent")
    func discardedAfterAnotherWasSent() async throws {
        let phone = try HeldChangePhone([Self.changes[0], Self.organize("cm_later")])
        defer { phone.erase() }
        let app = Seen<NativeLiveAppStore>()
        let afterDiscard = Seen<[NativeSyncConflict]>()
        let store = try await phone.launch(HeldChangeTransport(Self.recipe) { change in
            guard let store = await app.value else { return Self.refusal }
            if change.clientMutationID == "cm_later" {
                try await store.discardQueuedMutation(clientMutationID: "cm_later")
                await afterDiscard.set(await Self.held(in: store))
            }
            return .success(serverRevision: nil)
        })
        #expect(store.bootstrapState.contentState.syncConflicts.count == 2)
        await app.set(store)
        await store.requestSync(trigger: .foreground).value
        #expect(await afterDiscard.value == [])
    }

    @Test("a change this build can't read is held, but isn't saved as turned down")
    func unreadableIsNotARefusal() async throws {
        let phone = try HeldChangePhone([RecipeOrganizeSendTests.unreadable(Self.organize("cm_unreadable"))])
        defer { phone.erase() }
        let message = try #require(try await phone.saved().first?.unreadableConflict?.message)
        let store = try await phone.launch(HeldChangeTransport(Self.recipe, result: .conflict(kind: .validation, serverRevision: nil, message: message)))
        #expect(store.bootstrapState.contentState.syncConflicts.map(\.message) == [message])
        #expect(try await phone.saved().map(\.conflict) == [nil])
    }

    @Test("a reason a newer build saved in a way this one can't read leaves its change waiting, and the rest of the queue loads")
    func unreadableReason() throws {
        let queue = try NativeMutationQueue(mutations: [Self.changes[0].recording(Self.turnedDown), Self.organize("cm_later")])
        let saved = try JSONEncoder().encode(queue)
        #expect(try JSONDecoder().decode(NativeMutationQueue.self, from: saved) == queue)
        let newer = String(decoding: saved, as: UTF8.self).replacingOccurrences(of: "\"validation\"", with: "\"unheardOf\"")
        let read = try JSONDecoder().decode(NativeMutationQueue.self, from: Data(newer.utf8)).mutations
        #expect(read.map(\.clientMutationID) == ["cm_held", "cm_later"])
        #expect(read.map(\.conflict) == [nil, nil])
        #expect(read.first?.lastError == Self.turnedDown.message)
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

    /// Opens the app, `seconds` later than the first time, and waits for its first sync.
    func launch(_ transport: HeldChangeTransport, after seconds: TimeInterval = 0) async throws -> NativeLiveAppStore {
        let store = try await OrganizerStoreTests.store(directory, transport, FileBackedNativeSyncStore(fileURL: file), after: seconds)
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

/// Something a test noted while a sync ran.
actor Seen<Value: Sendable> {
    private(set) var value: Value?

    func set(_ value: Value?) {
        self.value = value
    }
}

/// No request gets through.
struct LostConnection: URLSessionPerforming {
    func data(for _: URLRequest) async throws -> (Data, URLResponse) {
        throw URLError(.notConnectedToInternet)
    }
}

/// Syncs `recipe` and answers every change with `answer`, or with `result`. With no result there is no connection.
struct HeldChangeTransport: NativeSyncTransport {
    let recipe: Recipe
    /// The recipe as the server has it now, when that changes during the test.
    var current: (@Sendable () async -> Recipe)?
    /// What the phone gets in place of the recipe.
    var payload: JSONValue?
    let answer: (@Sendable (NativeQueuedMutation) async throws -> NativeSyncMutationResult)?

    init(_ recipe: Recipe, answer: @escaping @Sendable (NativeQueuedMutation) async throws -> NativeSyncMutationResult) {
        self.recipe = recipe
        self.answer = answer
    }

    init(_ recipe: Recipe, result: NativeSyncMutationResult?) {
        self.recipe = recipe
        if let result {
            answer = { _ in result }
        } else {
            answer = nil
        }
    }

    private static let offline = APITransportError(kind: .offline, requestID: nil, statusCode: nil, apiError: nil, retryDecision: .doNotRetry)

    func bootstrap(request _: APIRequest, configuration _: APIClientConfiguration) async throws -> NativeSyncBootstrapResult {
        guard answer != nil else { throw Self.offline }
        let recipe = await current?() ?? recipe
        return .syncData(NativeSyncData(
            freshness: NativeSyncFreshness(
                accountID: "chef_ari", environment: .production, schemaVersion: 1, sourceEndpoint: "/api/v1/me/sync",
                generatedAt: "2026-12-26T00:00:00.000Z", lastValidatedAt: "2026-12-26T00:00:00.000Z"
            ),
            entries: [NativeSyncEntry(action: .upsert, kind: .recipe, resourceID: recipe.id, updatedAt: recipe.updatedAt, payload: try payload ?? JSONValue.encoded(recipe), tombstone: nil)],
            nextCursor: nil,
            hasMore: false
        ))
    }

    func send(_ mutation: NativeQueuedMutation, configuration _: APIClientConfiguration) async throws -> NativeSyncMutationResult {
        guard let answer else { throw Self.offline }
        return try await answer(mutation)
    }
}
