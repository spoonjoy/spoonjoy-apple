import Foundation
@testable import SpoonjoyCore
import Testing

/// What the server ends up with when a recipe edit is held because the recipe changed elsewhere too. These go through the
/// app's own networking to a server that keeps the recipe, its versions and the answers it has given.
@MainActor
@Suite("A recipe edit held because the recipe changed elsewhere ends the way the cook chose")
struct RecipeEditServerTests {
    private static let opened = NativeRecipeFields(title: "Soup", description: nil, servings: "2")

    /// The app holds a new title, and new servings too when `servings` says so, against `Their soup` on the server.
    private static func holding(servings: String? = nil, on server: RecipeEditServer, then later: [NativeQueuedMutation] = []) async throws -> HeldChangePhone {
        let edit = NativeRecipeEdit(
            from: opened,
            to: NativeRecipeFields(title: "Better soup", description: nil, servings: servings ?? opened.servings),
            expectedUpdatedAt: await server.updatedAt
        )
        let phone = try HeldChangePhone([.recipeUpdate(recipeID: "soup", clientMutationID: "cm_held", edit: edit, createdAt: "2026-12-26T00:00:00.000Z")] + later)
        await server.changeElsewhere(title: "Their soup")
        return phone
    }

    @Test("a choice made just as the server takes the old edit still decides what is saved", arguments: [
        (NativeRecipeEditChoice.theirs, nil, "Their soup"), (.theirs, "4", "Their soup"), (.mine, nil, "Better soup"), (.mine, "4", "Better soup"),
    ] as [(NativeRecipeEditChoice, String?, String)])
    func settledAsTheOldEditIsTaken(choice: NativeRecipeEditChoice, servings: String?, title: String) async throws {
        let server = RecipeEditServer(Self.opened)
        let phone = try await Self.holding(servings: servings, on: server)
        defer { phone.erase() }
        let store = try await phone.launch(server.transport)
        #expect(store.bootstrapState.contentState.recipeEditorConflict(for: "soup")?.recipeEdit != nil)

        // The title is put back elsewhere, so the held edit now goes through, and the cook chooses while it does.
        await server.changeElsewhere(title: "Soup")
        await server.beforeNextAcceptedEditIsAnswered { try await store.settle(choice) }
        await store.requestSync().value
        await store.waitForSync()

        #expect(await server.fields == NativeRecipeFields(title: title, description: nil, servings: servings ?? "2"))
        #expect(store.bootstrapState.contentState.syncConflicts.isEmpty)
        #expect(try await phone.saved().isEmpty)
    }

    @Test("a choice made after the server took the old edit and its answer was lost decides too", arguments: [
        (NativeRecipeEditChoice.theirs, "Their soup"), (.mine, "Better soup"),
    ])
    func settledAfterTheAnswerWasLost(choice: NativeRecipeEditChoice, title: String) async throws {
        let server = RecipeEditServer(Self.opened)
        let phone = try await Self.holding(servings: "4", on: server)
        defer { phone.erase() }
        let store = try await phone.launch(server.transport)
        await server.changeElsewhere(title: "Soup")
        await server.beforeNextAcceptedEditIsAnswered { throw URLError(.networkConnectionLost) }
        await store.requestSync().value

        try await store.resolveRecipeEditConflict(clientMutationID: "cm_held", keeping: choice)
        #expect(await server.fields == NativeRecipeFields(title: title, description: nil, servings: "4"))
        #expect(store.bootstrapState.contentState.syncConflicts.isEmpty)
        #expect(try await phone.saved().isEmpty)
    }

    @Test("an edit made after the held one goes after the choice, so it stands", arguments: [
        (NativeRecipeEditChoice.theirs, true, "Their soup"), (.mine, true, "Better soup"), (.theirs, false, "Their soup"), (.mine, false, "Better soup"),
    ])
    func laterEditStands(choice: NativeRecipeEditChoice, whileItIsAnswered: Bool, title: String) async throws {
        let server = RecipeEditServer(Self.opened)
        let later = NativeRecipeEdit(
            from: NativeRecipeFields(title: "Better soup", description: nil, servings: "4"),
            to: NativeRecipeFields(title: "Better soup", description: nil, servings: "2"),
            expectedUpdatedAt: await server.updatedAt
        )
        let phone = try await Self.holding(servings: "4", on: server, then: [
            .recipeUpdate(recipeID: "soup", clientMutationID: "cm_later", edit: later, createdAt: "2026-12-26T00:01:00.000Z"),
        ])
        defer { phone.erase() }
        let app = Seen<NativeLiveAppStore>()
        let transport = HeldChangeTransport(Recipe.cookSyncFixture(id: "soup")) { change in
            let answer = try await server.transport.send(change, configuration: .spoonjoyProduction)
            // The held edit is off the queue by the time the later one is sent.
            if !whileItIsAnswered, change.clientMutationID == "cm_later" { try await app.value?.settle(choice) }
            return answer
        }
        let store = try await phone.launch(transport)
        await app.set(store)
        await server.changeElsewhere(title: "Soup")
        if whileItIsAnswered { await server.beforeNextAcceptedEditIsAnswered { try await store.settle(choice) } }
        await store.requestSync().value
        await store.waitForSync()
        #expect(await server.fields == NativeRecipeFields(title: title, description: nil, servings: "2"))
        #expect(store.bootstrapState.contentState.syncConflicts.isEmpty)
        #expect(try await phone.saved().isEmpty)
    }

    @Test("a saved version changed again before the choice is sent stands, and nothing more is asked")
    func changedAgainBeforeTheChoiceIsSent() async throws {
        let server = RecipeEditServer(Self.opened)
        let phone = try await Self.holding(on: server)
        defer { phone.erase() }
        let store = try await phone.launch(server.transport)
        await server.changeElsewhere(title: "Newer soup")
        try await store.resolveRecipeEditConflict(clientMutationID: "cm_held", keeping: .theirs)
        #expect(await server.fields.title == "Newer soup")
        #expect(store.bootstrapState.contentState.recipe(id: "soup")?.title == "Newer soup", "the phone shows what the server has")
        #expect(store.bootstrapState.contentState.syncConflicts.isEmpty)
        #expect(try await phone.saved().isEmpty)
    }

    @Test("the phone shows a newer title that stands, also when the servings are changed elsewhere to the cook's own just then")
    func changedAgainAsTheChoiceIsSent() async throws {
        let server = RecipeEditServer(Self.opened)
        let phone = try await Self.holding(servings: "4", on: server)
        defer { phone.erase() }
        let store = try await phone.launch(server.transport)
        await server.changeElsewhere(title: "Newer soup")
        await server.beforeNextRefusal { await server.changeElsewhere(servings: "4") }
        try await store.resolveRecipeEditConflict(clientMutationID: "cm_held", keeping: .theirs)
        #expect(await server.fields == NativeRecipeFields(title: "Newer soup", description: nil, servings: "4"))
        #expect(store.bootstrapState.contentState.recipe(id: "soup")?.title == "Newer soup")
        #expect(try await phone.saved().isEmpty)
    }

    @Test("the phone shows a newer title that stands while it asks about the servings")
    func changedAgainInBothFields() async throws {
        let server = RecipeEditServer(Self.opened)
        let phone = try await Self.holding(servings: "4", on: server)
        defer { phone.erase() }
        let store = try await phone.launch(server.transport)
        await server.changeElsewhere(title: "Newer soup", servings: "8")
        try await store.resolveRecipeEditConflict(clientMutationID: "cm_held", keeping: .theirs)
        let content = store.bootstrapState.contentState
        #expect(content.recipeEditorConflict(for: "soup")?.recipeEdit?.fields.map(\.field) == [.servings])
        #expect(content.recipe(id: "soup")?.title == "Newer soup")
    }

    @Test("a choice made after the server took the old edit, while the sync still sends other changes, decides too", arguments: [
        (NativeRecipeEditChoice.theirs, "Their soup"), (.mine, "Better soup"),
    ])
    func settledBeforeTheSyncEnds(choice: NativeRecipeEditChoice, title: String) async throws {
        let server = RecipeEditServer(Self.opened)
        let phone = try await Self.holding(on: server, then: [
            .shoppingCheckItem(itemID: "item_1", checked: true, clientMutationID: "cm_later", createdAt: "2026-12-26T00:01:00.000Z"),
        ])
        defer { phone.erase() }
        let app = Seen<NativeLiveAppStore>()
        let store = try await phone.launch(HeldChangeTransport(Recipe.cookSyncFixture(id: "soup")) { change in
            guard change.clientMutationID == "cm_later" else { return try await server.transport.send(change, configuration: .spoonjoyProduction) }
            guard let store = await app.value else { return .retry(afterSeconds: 0, message: "Later.") }
            try await store.settle(choice)
            return .success(serverRevision: nil)
        })
        await app.set(store)
        await server.changeElsewhere(title: "Soup")
        await store.requestSync().value
        await store.waitForSync()

        #expect(await server.fields.title == title)
        #expect(store.bootstrapState.contentState.syncConflicts.isEmpty)
        #expect(try await phone.saved().isEmpty)
    }
}

private extension NativeLiveAppStore {
    /// Settles the held edit while a sync runs. Settling waits for that sync, so this waits only until the choice is made.
    func settle(_ choice: NativeRecipeEditChoice) async throws {
        Task { try? await resolveRecipeEditConflict(clientMutationID: "cm_held", keeping: choice) }
        for _ in 0..<2_000 {
            guard !bootstrapState.contentState.syncConflicts.isEmpty else { break }
            try await Task.sleep(for: .milliseconds(5))
        }
    }
}

/// One recipe as `PATCH /api/v1/recipes/{id}` keeps it: an edit based on an older version is turned down with the recipe as
/// it is, and a change ID that already went through answers the same request again and refuses a different one.
actor RecipeEditServer: URLSessionPerforming {
    private(set) var fields: NativeRecipeFields
    private var version = 0
    private var taken: [String: NSDictionary] = [:]
    private var beforeAnswering: (@Sendable () async throws -> Void)?
    private var beforeRefusing: (@Sendable () async throws -> Void)?
    var updatedAt: String { "2026-12-26T01:00:0\(version).000Z" }

    init(_ fields: NativeRecipeFields) {
        self.fields = fields
    }

    nonisolated var transport: HeldChangeTransport {
        let real = URLSessionNativeSyncTransport(apiTransport: URLSessionAPITransport(session: self))
        var transport = HeldChangeTransport(Recipe.cookSyncFixture(id: "soup")) { try await real.send($0, configuration: .spoonjoyProduction) }
        transport.current = { await self.recipe }
        return transport
    }

    var recipe: Recipe {
        let fixture = Recipe.cookSyncFixture(id: "soup")
        let current = NativeQueuedMutation.recipeUpdate(recipeID: "soup", clientMutationID: "server", title: fields.title, description: fields.description, servings: fields.servings, createdAt: updatedAt)
        return current.applyingOptimisticRecipeMutation(to: [fixture], fallbackChef: fixture.chef, now: updatedAt)[0]
    }

    func changeElsewhere(title: String? = nil, servings: String? = nil) {
        fields = NativeRecipeFields(title: title ?? fields.title, description: fields.description, servings: servings ?? fields.servings)
        version += 1
    }

    /// Runs `action` once, after an edit is saved and before the phone hears about it.
    func beforeNextAcceptedEditIsAnswered(_ action: @escaping @Sendable () async throws -> Void) {
        beforeAnswering = action
    }

    /// Runs `action` once, after an edit is turned down because the recipe changed and before the phone hears about it.
    func beforeNextRefusal(_ action: @escaping @Sendable () async throws -> Void) {
        beforeRefusing = action
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        let body = try #require(request.httpBody)
        let sent = try #require(try JSONSerialization.jsonObject(with: body) as? NSDictionary)
        let id = try #require(sent["clientMutationId"] as? String)
        if let first = taken[id] {
            return first == sent ? try answer(200, ["ok": true, "requestId": "req", "data": ["updated": true]]) : try refusal("idempotency_conflict")
        }
        if let expected = sent["expectedUpdatedAt"] as? String, expected != updatedAt {
            let refused = try refusal("edit_conflict", ["currentUpdatedAt": updatedAt, "recipe": [
                "title": fields.title, "description": fields.description ?? NSNull(), "servings": fields.servings ?? NSNull(), "updatedAt": updatedAt,
            ] as [String: Any]])
            let action = beforeRefusing
            beforeRefusing = nil
            try await action?()
            return refused
        }
        func value(_ field: NativeRecipeEditField) -> String? {
            sent[field.rawValue].map { $0 as? String } ?? fields[field]
        }
        fields = NativeRecipeFields(title: value(.title) ?? fields.title, description: value(.description), servings: value(.servings))
        version += 1
        taken[id] = sent
        let action = beforeAnswering
        beforeAnswering = nil
        try await action?()
        return try answer(200, ["ok": true, "requestId": "req", "data": ["updated": true]])
    }

    private func refusal(_ code: String, _ details: [String: Any] = [:]) throws -> (Data, URLResponse) {
        try answer(409, ["ok": false, "requestId": "req", "error": ["code": code, "message": "The server said \(code).", "status": 409, "details": details] as [String: Any]])
    }

    private func answer(_ status: Int, _ body: [String: Any]) throws -> (Data, URLResponse) {
        let response = HTTPURLResponse(url: URL(string: "https://spoonjoy.app/api/v1/recipes/soup")!, statusCode: status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        return (try JSONSerialization.data(withJSONObject: body), response)
    }
}
