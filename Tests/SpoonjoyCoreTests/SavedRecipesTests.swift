import Foundation
import Testing
@testable import SpoonjoyCore

/// The rules of the cook's Saved: how a change made here reads in the list, and what stays in the cache once it is sent.
@Suite("Saved recipes")
struct SavedRecipesTests {
    static let at = "2026-12-26T09:00:00.000Z"

    static func summary(_ id: String) throws -> RecipeSummary {
        let sent = JSONValue.object([
            "id": .string(id), "title": .string(id), "href": .string("/recipes/\(id)"),
            "canonicalUrl": .string("https://spoonjoy.app/recipes/\(id)"),
            "chef": .object(["id": .string("chef_jules"), "username": .string("jules")]),
            "attribution": .object(["creditText": .string("jules"), "canonicalUrl": .string("https://spoonjoy.app/recipes/\(id)")]),
            "createdAt": .string(at), "updatedAt": .string(at),
        ])
        return try JSONDecoder().decode(RecipeSummary.self, from: JSONEncoder().encode(sent))
    }

    private static func saved(_ recipes: [(id: String, inSaved: Bool, cookbooks: [String])]) throws -> SavedRecipes {
        SavedRecipes(version: "v1", recipes: try recipes.map { SavedRecipe(summary: try summary($0.id), inSaved: $0.inSaved, cookbookIDs: $0.cookbooks) })
    }

    private static func list(_ saved: SavedRecipes) -> [String] {
        saved.recipes.map { "\($0.summary.id) \($0.inSaved) \($0.cookbookIDs.joined(separator: "+"))" }
    }

    @Test("the last recipe saved goes first, and one kept nowhere leaves")
    func order() throws {
        let start = try Self.saved([("soup", true, []), ("stew", false, ["winter"]), ("tart", true, ["winter", "party"])])

        let kept = start.applying([
            .savedRecipeKeep(recipe: try Self.summary("cake"), clientMutationID: "a", createdAt: Self.at),
            .savedRecipeKeep(recipe: try Self.summary("stew"), clientMutationID: "b", createdAt: Self.at),
        ])
        #expect(Self.list(kept) == ["stew true winter", "cake true ", "soup true ", "tart true winter+party"])
        #expect(kept.version == nil, "a changed list asks the server for its own again")

        let taken = start.applying([
            .savedRecipeRemove(recipeID: "soup", clientMutationID: "c", createdAt: Self.at),
            .savedRecipeRemove(recipeID: "tart", clientMutationID: "d", createdAt: Self.at),
        ])
        #expect(Self.list(taken) == ["stew false winter", "tart false winter+party"], "the tart is still in cookbooks and keeps its place")
    }

    @Test("adding to a cookbook, taking out of one and deleting one change Saved too")
    func cookbooks() throws {
        let start = try Self.saved([("soup", true, []), ("stew", false, ["winter"]), ("tart", true, ["winter"])])

        let added = start.applying([
            .cookbookAddRecipe(cookbookID: "party", recipeID: "cake", recipe: try Self.summary("cake"), clientMutationID: "a", createdAt: Self.at),
        ])
        #expect(Self.list(added).first == "cake false party")
        #expect(Self.list(start.applying([
            .cookbookRemoveRecipe(cookbookID: "winter", recipeID: "stew", clientMutationID: "b", createdAt: Self.at),
        ])) == ["soup true ", "tart true winter"])
        #expect(Self.list(start.applying([
            .cookbookDelete(cookbookID: "winter", clientMutationID: "c", createdAt: Self.at),
        ])) == ["soup true ", "tart true "])
    }

    @Test("a change that changes nothing keeps the list and its version")
    func unchanged() throws {
        let start = try Self.saved([("soup", true, []), ("stew", false, ["winter"])])
        let same = start.applying([
            .savedRecipeKeep(recipe: try Self.summary("soup"), clientMutationID: "a", createdAt: Self.at),
            .savedRecipeRemove(recipeID: "gone", clientMutationID: "b", createdAt: Self.at),
            .cookbookAddRecipe(cookbookID: "winter", recipeID: "stew", clientMutationID: "c", createdAt: Self.at),
            .cookbookAddRecipe(cookbookID: "winter", recipeID: "unknown", clientMutationID: "d", createdAt: Self.at),
            .cookbookCreate(clientMutationID: "e", title: "Party", createdAt: Self.at),
        ])
        #expect(same == start)
    }

    @Test("a sent save is in the cached list, and only when the server has a Saved")
    func drainedPatch() throws {
        let keep = NativeQueuedMutation.savedRecipeKeep(recipe: try Self.summary("cake"), clientMutationID: "a", createdAt: Self.at)
        func patch(_ cached: [NativeSyncCachedRecord]) throws -> [NativeSyncCachedRecord] {
            try NativeSyncEngine.drainedCachePatch(
                drainedMutations: [keep],
                snapshot: NativeSyncSnapshot(checkpoint: nil, queue: NativeMutationQueue(), cachedRecords: cached),
                accountID: "chef_ari"
            ).upserting
        }
        let record = try #require(try patch([.savedRecipes(try Self.saved([("soup", true, [])]))]).first)
        #expect(Self.list(try #require(NativeSyncSnapshot(checkpoint: nil, queue: NativeMutationQueue(), cachedRecords: [record]).savedRecipes)) == ["cake true ", "soup true "])
        #expect(try patch([]).isEmpty)
    }

    @Test("the waiting save keeps the recipe through a restart")
    func queuedSummary() throws {
        let queue = try NativeMutationQueue(mutations: [
            .savedRecipeKeep(recipe: try Self.summary("cake"), clientMutationID: "a", createdAt: Self.at),
        ])
        let restored = try JSONDecoder().decode(NativeMutationQueue.self, from: JSONEncoder().encode(queue))
        #expect(Self.list(try Self.saved([]).applying(restored.mutations)) == ["cake true "])
    }

    @Test("a cookbook add that doesn't carry its recipe finds it on the device")
    func knownRecipe() throws {
        let toast = Recipe(
            id: "toast", title: "Toast", description: nil, servings: nil,
            chef: ChefSummary(id: "chef_ari", username: "ari"), coverImageURL: nil, coverProvenanceLabel: nil, coverSourceType: nil, coverVariant: nil,
            href: "/recipes/toast", canonicalURL: URL(string: "https://spoonjoy.app/recipes/toast")!,
            attribution: try Self.summary("toast").attribution, createdAt: Self.at, updatedAt: Self.at, steps: [], cookbooks: []
        )
        let add = NativeQueuedMutation.cookbookAddRecipe(cookbookID: "winter", recipeID: "toast", clientMutationID: "a", createdAt: Self.at)
        #expect(Self.list(try Self.saved([("soup", true, [])]).applying([add], known: [toast])) == ["toast false winter", "soup true "])
    }

    @MainActor
    @Test("a list that has grown past its first page reloads whole")
    func reloadsEveryRecipe() async throws {
        let rows = try (1...60).map { try Self.summary("recipe\($0)") }
        let page = RecipeCatalogPage(query: nil, limit: 60, cursor: nil, nextCursor: nil, hasMore: false, rows: rows, source: .cache(serverRevision: nil, lastValidatedAt: Date()))
        let viewModel = RecipeCatalogViewModel(page: page)
        try await viewModel.load(query: nil)
        #expect(viewModel.state.rows.count == 60)
    }

    @Test("deleting a recipe takes it out of Saved")
    func deletedRecipe() throws {
        let start = try Self.saved([("soup", true, []), ("tart", true, ["winter"])])
        #expect(Self.list(start.applying([
            .recipeDelete(recipeID: "tart", clientMutationID: "a", createdAt: Self.at),
        ])) == ["soup true "])
    }

    @Test("asking for Saved sends the version this device has, and reads each kind of answer")
    func asksTheServer() async throws {
        let soup = try JSONEncoder().encode(SavedRecipe(summary: try Self.summary("soup"), inSaved: true, cookbookIDs: ["winter"]))
        let server = SavedRecipesServer([
            (200, #"{"ok":true,"requestId":"r1","data":{"changed":true,"version":"v2","recipes":[\#(String(decoding: soup, as: UTF8.self))]}}"#),
            (200, #"{"ok":true,"requestId":"r2","data":{"changed":false,"version":"v2"}}"#),
            (404, #"{"ok":false,"requestId":"r3","error":{"code":"not_found","message":"No such route","status":404}}"#),
            (403, #"{"ok":false,"requestId":"r4","error":{"code":"forbidden","message":"No","status":403}}"#),
        ])
        let fetch = SavedRecipesRequests.fetch(over: URLSessionAPITransport(session: server))

        guard case .list(let saved) = try await fetch(Self.configuration, nil) else {
            Issue.record("Expected the list")
            return
        }
        #expect(saved.version == "v2")
        #expect(Self.list(saved) == ["soup true winter"])
        #expect(try await fetch(Self.configuration, "v2") == .unchanged)
        #expect(try await fetch(Self.configuration, "v2") == .unavailable, "a server from before Saved had an API")
        await #expect(throws: APITransportError.self) { try await fetch(Self.configuration, "v2") }

        let asked = await server.requests.compactMap(\.url)
        #expect(asked.first?.path == "/api/v1/saved-recipes")
        #expect(asked.map(\.query) == [nil, "version=v2", "version=v2", "version=v2"])
    }

    @Test("an answer that says Saved changed but leaves out the recipes is an error, never an empty list")
    func changedWithoutRecipes() async throws {
        let server = SavedRecipesServer([(200, #"{"ok":true,"requestId":"r1","data":{"changed":true,"version":"v3"}}"#)])
        let fetch = SavedRecipesRequests.fetch(over: URLSessionAPITransport(session: server))
        let error = await #expect(throws: APITransportError.self) { try await fetch(Self.configuration, "v2") }
        #expect(error?.kind == .malformedJSONResponse)
    }

    @Test("a waiting save of a recipe that is gone finishes, and one an older server can't take is held")
    func waitingSaveTurnedDown() async throws {
        let server = SavedRecipesServer([
            (404, #"{"ok":false,"requestId":"r1","error":{"code":"not_found","message":"Recipe not found","status":404,"details":{"resource":"recipe"}}}"#),
            (404, #"{"ok":false,"requestId":"r2","error":{"code":"not_found","message":"No such route","status":404}}"#),
        ])
        let transport = URLSessionNativeSyncTransport(apiTransport: URLSessionAPITransport(session: server))
        let keep = NativeQueuedMutation.savedRecipeKeep(recipe: try Self.summary("cake"), clientMutationID: "a", createdAt: Self.at)

        #expect(try await transport.send(keep, configuration: Self.configuration) == .success(serverRevision: nil))
        #expect(try await transport.send(keep, configuration: Self.configuration) == .conflict(kind: .validation, serverRevision: nil, message: "No such route"))
    }

    private static let configuration = APIClientConfiguration(baseURL: URL(string: "https://spoonjoy.app")!, bearerToken: "sj_access")
}

/// Answers each request with the next of the given statuses and bodies.
private actor SavedRecipesServer: URLSessionPerforming {
    private var answers: [(status: Int, body: String)]
    private(set) var requests: [URLRequest] = []

    init(_ answers: [(status: Int, body: String)]) {
        self.answers = answers
    }

    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        requests.append(request)
        let answer = answers.removeFirst()
        let response = HTTPURLResponse(url: request.url!, statusCode: answer.status, httpVersion: "HTTP/1.1", headerFields: ["Content-Type": "application/json"])!
        return (Data(answer.body.utf8), response)
    }
}
