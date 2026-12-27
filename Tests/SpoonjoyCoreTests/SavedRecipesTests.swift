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
}
