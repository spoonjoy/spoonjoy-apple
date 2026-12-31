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

    @Test("a choice made as the server takes the old edit decides too when its answer is then lost", arguments: [
        (NativeRecipeEditChoice.theirs, "Their soup"), (.mine, "Better soup"),
    ])
    func settledAsTheAnswerIsLost(choice: NativeRecipeEditChoice, title: String) async throws {
        let server = RecipeEditServer(Self.opened)
        let phone = try await Self.holding(servings: "4", on: server)
        defer { phone.erase() }
        let store = try await phone.launch(server.transport)
        await server.changeElsewhere(title: "Soup")
        await server.beforeNextAcceptedEditIsAnswered {
            try await store.settle(choice)
            throw URLError(.networkConnectionLost)
        }
        await store.requestSync().value
        await store.waitForSync()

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

    @Test("an edit whose answer was lost still asks which version to keep, and the choice decides", arguments: [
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
        await store.waitForSync()
        #expect(store.bootstrapState.contentState.recipeEditorConflict(for: "soup")?.recipeEdit != nil)

        try await store.resolveRecipeEditConflict(clientMutationID: "cm_held", keeping: choice)
        #expect(await server.fields == NativeRecipeFields(title: title, description: nil, servings: "4"))
        #expect(store.bootstrapState.contentState.syncConflicts.isEmpty)
        #expect(try await phone.saved().isEmpty)
    }

    @Test("Keep My Edit between the two times the old edit is sent asks again when the saved title is another one by then")
    func keptBeforeItIsSentAgain() async throws {
        let server = RecipeEditServer(Self.opened)
        let phone = try await Self.holding(on: server)
        defer { phone.erase() }
        let store = try await phone.launch(server.transport)
        await server.changeElsewhere(title: "Soup")
        await server.beforeNextRefusal { try await store.settle(.mine) }
        await store.requestSync().value
        await store.waitForSync()
        #expect(await server.accepted == 0)
        let asked = store.bootstrapState.contentState.recipeEditorConflict(for: "soup")?.recipeEdit?.fields
        #expect(asked == [.init(field: .title, mine: "Better soup", theirs: "Soup")])
    }

    @Test("a newer title stays on the phone when the lost answer to an older edit arrives")
    func renamedAfterTheAnswerWasLost() async throws {
        let server = RecipeEditServer(Self.opened)
        let edit = NativeRecipeEdit(from: Self.opened, to: NativeRecipeFields(title: "Better soup", description: nil, servings: "2"), expectedUpdatedAt: await server.updatedAt)
        let phone = try HeldChangePhone([.recipeUpdate(recipeID: "soup", clientMutationID: "cm_edit", edit: edit, createdAt: "2026-12-26T00:00:00.000Z")])
        defer { phone.erase() }
        await server.beforeNextAcceptedEditIsAnswered { throw URLError(.networkConnectionLost) }
        _ = try await phone.launch(server.transport)
        await server.changeElsewhere(title: "Newer soup")
        let store = try await phone.launch(server.transport, after: 60)
        #expect(try await phone.saved().isEmpty)
        #expect(await server.fields.title == "Newer soup")
        #expect(store.bootstrapState.contentState.recipe(id: "soup")?.title == "Newer soup")
        #expect(store.bootstrapState.contentState.recipe(id: "soup")?.updatedAt == (await server.updatedAt), "the next edit starts from the version the server has")
    }

    @Test("an edit the server finishes saving just after the phone downloads the recipe stays on the phone")
    func savedAfterTheDownload() async throws {
        let server = RecipeEditServer(Self.opened)
        let edit = NativeRecipeEdit(from: Self.opened, to: NativeRecipeFields(title: "Better soup", description: nil, servings: "2"), expectedUpdatedAt: await server.updatedAt)
        let change = NativeQueuedMutation.recipeUpdate(recipeID: "soup", clientMutationID: "cm_edit", edit: edit, createdAt: "2026-12-26T00:00:00.000Z")
        let phone = try HeldChangePhone([change])
        defer { phone.erase() }
        _ = try await phone.launch(HeldChangeTransport(Recipe.cookSyncFixture(id: "soup")) { _ in throw URLError(.networkConnectionLost) })
        var transport = server.transport
        transport.current = {
            let downloaded = await server.recipe
            if await server.accepted == 0 { _ = try? await server.transport.send(change, configuration: .spoonjoyProduction) }
            return downloaded
        }
        let store = try await phone.launch(transport, after: 60)
        #expect(await server.accepted == 1)
        #expect(try await phone.saved().isEmpty)
        #expect(store.bootstrapState.contentState.recipe(id: "soup")?.title == "Better soup")
    }

    @Test("the phone keeps servings that somebody else set to the same as the cook just then")
    func sameServingsElsewhere() async throws {
        let server = RecipeEditServer(Self.opened)
        let edit = NativeRecipeEdit(from: Self.opened, to: NativeRecipeFields(title: "Better soup", description: nil, servings: "4"), expectedUpdatedAt: await server.updatedAt)
        let phone = try HeldChangePhone([.recipeUpdate(recipeID: "soup", clientMutationID: "cm_edit", edit: edit, createdAt: "2026-12-26T00:00:00.000Z")])
        defer { phone.erase() }
        var transport = server.transport
        // The recipe changes just after the phone downloads it.
        transport.current = {
            let downloaded = await server.recipe
            if await server.fields.servings != "4" { await server.changeElsewhere(servings: "4") }
            return downloaded
        }
        let store = try await phone.launch(transport)
        #expect(try await phone.saved().isEmpty)
        #expect(store.bootstrapState.contentState.recipe(id: "soup")?.title == "Better soup")
        #expect(store.bootstrapState.contentState.recipe(id: "soup")?.servings == "4")
    }

    @Test("Use Saved Version between the two times the old edit is sent leaves the saved title alone")
    func settledBeforeItIsSentAgain() async throws {
        let server = RecipeEditServer(Self.opened)
        let phone = try await Self.holding(on: server)
        defer { phone.erase() }
        let store = try await phone.launch(server.transport)
        await server.changeElsewhere(title: "Soup")
        await server.beforeNextRefusal { try await store.settle(.theirs) }
        await store.requestSync().value
        await store.waitForSync()
        #expect(await server.fields.title == "Soup", "the old edit was never saved, so nothing had to be put back")
        #expect(await server.accepted == 0)
        #expect(try await phone.saved().isEmpty)
    }

    @Test("a recipe that changes again before the edit is sent again is compared again, never overwritten", arguments: [
        (nil, "Better soup"), ("Their soup", "Their soup"),
    ] as [(String?, String)])
    func changedAgainInBetween(newTitle: String?, title: String) async throws {
        let server = RecipeEditServer(Self.opened)
        let edit = NativeRecipeEdit(from: Self.opened, to: NativeRecipeFields(title: "Better soup", description: nil, servings: "2"), expectedUpdatedAt: await server.updatedAt)
        let phone = try HeldChangePhone([.recipeUpdate(recipeID: "soup", clientMutationID: "cm_edit", edit: edit, createdAt: "2026-12-26T00:00:00.000Z")])
        defer { phone.erase() }
        await server.changeElsewhere(servings: "6")
        await server.beforeNextRefusal { await server.changeElsewhere(title: newTitle, servings: "8") }
        let first = try await phone.launch(server.transport)
        #expect(await server.accepted == 0)
        #expect((first.bootstrapState.contentState.recipeEditorConflict(for: "soup")?.recipeEdit != nil) == (newTitle != nil))
        _ = try await phone.launch(server.transport, after: 60)
        #expect(await server.fields == NativeRecipeFields(title: title, description: nil, servings: "8"))
    }

    @Test("an edit the server took is done, even when its answer was lost")
    func answerLost() async throws {
        let server = RecipeEditServer(Self.opened)
        let edit = NativeRecipeEdit(from: Self.opened, to: NativeRecipeFields(title: "Better soup", description: nil, servings: "2"), expectedUpdatedAt: await server.updatedAt)
        let phone = try HeldChangePhone([.recipeUpdate(recipeID: "soup", clientMutationID: "cm_edit", edit: edit, createdAt: "2026-12-26T00:00:00.000Z")])
        defer { phone.erase() }
        // Something else about the recipe changed elsewhere, so the edit is turned down once and sent again on top of that.
        await server.changeElsewhere(servings: "6")
        await server.beforeNextAcceptedEditIsAnswered { throw URLError(.networkConnectionLost) }
        _ = try await phone.launch(server.transport)
        #expect(await server.fields == NativeRecipeFields(title: "Better soup", description: nil, servings: "6"))
        #expect(try await phone.saved().count == 1)

        let store = try await phone.launch(server.transport, after: 60)
        #expect(store.bootstrapState.contentState.syncConflicts.map(\.message) == [])
        #expect(try await phone.saved().isEmpty)
        #expect(await server.fields == NativeRecipeFields(title: "Better soup", description: nil, servings: "6"))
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
    private var savedAt: [String: String] = [:]
    private var beforeAnswering: (@Sendable () async throws -> Void)?
    private var beforeRefusing: (@Sendable () async throws -> Void)?
    var accepted: Int { taken.count }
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
            return first == sent ? try answer(200, ["ok": true, "requestId": "req", "data": [
                "recipe": ["id": "soup", "updatedAt": savedAt[id] ?? ""], "mutation": ["clientMutationId": id, "replayed": true] as [String: Any],
            ] as [String: Any]]) : try refusal("idempotency_conflict")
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
        savedAt[id] = updatedAt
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
