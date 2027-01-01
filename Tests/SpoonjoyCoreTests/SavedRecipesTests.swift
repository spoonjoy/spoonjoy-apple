import Foundation
import Testing
@testable import SpoonjoyCore

/// The rules of the cook's Saved: how a change made here reads in the list, and what stays in the cache once it is sent.
@Suite("Saved recipes")
struct SavedRecipesTests {
    static let at = "2026-12-26T09:00:00.000Z"

    static func summary(_ id: String, title: String? = nil) throws -> RecipeSummary {
        let sent = JSONValue.object([
            "id": .string(id), "title": .string(title ?? id), "href": .string("/recipes/\(id)"),
            "canonicalUrl": .string("https://spoonjoy.app/recipes/\(id)"),
            "chef": .object(["id": .string("chef_jules"), "username": .string("jules")]),
            "attribution": .object(["creditText": .string("jules"), "canonicalUrl": .string("https://spoonjoy.app/recipes/\(id)")]),
            "createdAt": .string(at), "updatedAt": .string(at),
        ])
        return try JSONDecoder().decode(RecipeSummary.self, from: JSONEncoder().encode(sent))
    }

    /// A recipe on this device, naming the cookbooks it is in as account sync does.
    static func recipe(_ id: String, title: String? = nil, in cookbooks: String...) throws -> Recipe {
        Recipe(
            id: id, title: title ?? id, description: nil, servings: nil,
            chef: ChefSummary(id: "chef_ari", username: "ari"), coverImageURL: nil, coverProvenanceLabel: nil, coverSourceType: nil, coverVariant: nil,
            href: "/recipes/\(id)", canonicalURL: URL(string: "https://spoonjoy.app/recipes/\(id)")!,
            attribution: try summary(id).attribution, createdAt: at, updatedAt: at, steps: [],
            cookbooks: cookbooks.map { CookbookLink(id: $0, title: $0, href: "/cookbooks/\($0)", canonicalURL: URL(string: "https://spoonjoy.app/cookbooks/\($0)")!) }
        )
    }

    static func saved(_ recipes: [(id: String, inSaved: Bool, cookbooks: [String])]) throws -> SavedRecipes {
        SavedRecipes(version: "v1", recipes: try recipes.map { SavedRecipe(summary: try summary($0.id), inSaved: $0.inSaved, cookbookIDs: $0.cookbooks) })
    }

    private static func list(_ saved: SavedRecipes) -> [String] {
        saved.recipes.map { "\($0.summary.id) \($0.inSaved) \($0.cookbookIDs.joined(separator: "+"))" }
    }

    @Test("adding to a cookbook, taking out of one and deleting one change Saved too")
    func cookbooks() throws {
        let start = try Self.saved([("soup", true, []), ("stew", false, ["winter"]), ("tart", true, ["winter"])])

        let added = start.applying([
            .cookbookAddRecipe(cookbookID: "party", recipeID: "cake", clientMutationID: "a", createdAt: Self.at),
            .cookbookAddRecipe(cookbookID: "party", recipeID: "tart", clientMutationID: "b", createdAt: Self.at),
        ], known: [try Self.recipe("cake")])
        #expect(Self.list(added) == ["tart true winter+party", "cake false party", "soup true ", "stew false winter"], "the last one added goes first")
        #expect(added.version == nil, "a changed list asks the server for its own again")
        #expect(Self.list(start.applying([
            .cookbookRemoveRecipe(cookbookID: "winter", recipeID: "stew", clientMutationID: "c", createdAt: Self.at),
        ], known: [])) == ["soup true ", "tart true winter"])
        #expect(Self.list(start.applying([
            .cookbookRemoveRecipe(cookbookID: "winter", recipeID: "tart", clientMutationID: "e", createdAt: Self.at),
        ], known: [])) == ["soup true ", "stew false winter", "tart true "], "the tart is still in Saved and keeps its place")
        #expect(Self.list(start.applying([
            .cookbookDelete(cookbookID: "winter", clientMutationID: "d", createdAt: Self.at),
        ], known: [])) == ["soup true ", "tart true "])
    }

    @Test("a change that changes nothing keeps the list and its version")
    func unchanged() throws {
        let start = try Self.saved([("soup", true, []), ("stew", false, ["winter"])])
        let same = start.applying([
            .cookbookRemoveRecipe(cookbookID: "winter", recipeID: "soup", clientMutationID: "a", createdAt: Self.at),
            .cookbookRemoveRecipe(cookbookID: "winter", recipeID: "gone", clientMutationID: "b", createdAt: Self.at),
            .cookbookAddRecipe(cookbookID: "winter", recipeID: "stew", clientMutationID: "c", createdAt: Self.at),
            .cookbookAddRecipe(cookbookID: "winter", recipeID: "unknown", clientMutationID: "d", createdAt: Self.at),
            .cookbookCreate(clientMutationID: "e", title: "Party", createdAt: Self.at),
        ], known: [])
        #expect(same == start)
    }

    @Test("a sent cookbook change is in the cached list, and only when the server has sent one")
    func drainedPatch() throws {
        let add = NativeQueuedMutation.cookbookAddRecipe(cookbookID: "winter", recipeID: "cake", clientMutationID: "a", createdAt: Self.at)
        func cached(_ records: [NativeSyncCachedRecord], after change: NativeQueuedMutation) throws -> SavedRecipes? {
            let cake = NativeSyncCachedRecord(kind: .recipe, resourceID: "cake", payload: try JSONValue.encoded(try Self.recipe("cake")), serverRevision: nil)
            let patch = try NativeSyncEngine.drainedCachePatch(
                drainedMutations: [change],
                snapshot: NativeSyncSnapshot(checkpoint: nil, queue: NativeMutationQueue(), cachedRecords: records + [cake]),
                accountID: "chef_ari"
            )
            return NativeSyncSnapshot(checkpoint: nil, queue: NativeMutationQueue(), cachedRecords: patch.upserting).savedRecipes
        }
        let soup = try NativeSyncCachedRecord.savedRecipes(try Self.saved([("soup", true, [])]))
        #expect(try cached([soup], after: add).map(Self.list) == ["cake false winter", "soup true "])
        #expect(try cached([soup], after: .cookbookDelete(cookbookID: "party", clientMutationID: "b", createdAt: Self.at)) == nil, "nothing changed, so nothing is written")
        #expect(try cached([], after: add) == nil)

        let cake = try NativeSyncCachedRecord.savedRecipes(try Self.saved([("cake", true, [])]))
        let rename = NativeQueuedMutation.recipeUpdate(recipeID: "cake", clientMutationID: "c", title: "Plum cake", description: nil, servings: nil, createdAt: Self.at)
        #expect(try cached([cake], after: rename)?.recipes.map(\.summary.title) == ["Plum cake"])
    }

    @Test("deleting a recipe takes it out of a cookbook that lists its recipes, and out of its count")
    func deletedRecipeLeavesItsCookbook() throws {
        let empty = try #require(try Self.kitchen(counts: [0]).cookbooks.first)
        let kitchen = [try Self.recipe("tart", in: "winter"), try Self.recipe("stew", in: "winter")]
        let after = [
            NativeQueuedMutation.cookbookAddRecipe(cookbookID: "winter", recipeID: "tart", clientMutationID: "a", createdAt: Self.at),
            .cookbookAddRecipe(cookbookID: "winter", recipeID: "stew", clientMutationID: "b", createdAt: Self.at),
            .recipeDelete(recipeID: "tart", clientMutationID: "c", createdAt: Self.at),
        ].applyingOptimistically(toRecipes: kitchen, cookbooks: [empty], fallbackChef: empty.chef)
        #expect(after.cookbooks.map { $0.recipes.map(\.id) } == [["stew"]])
        #expect(after.cookbooks.map(\.recipeCount) == [1])
    }

    @Test("a recipe created, put in a cookbook and renamed before anything was sent is in the cached list by its new name")
    func drainedPatchKnowsTheNewRecipe() throws {
        let create = try NativeQueuedMutation.recipeCreate(
            clientMutationID: "a", title: "Cake", description: nil, servings: nil,
            steps: [RecipeStepDraft(stepNum: 1, stepTitle: nil, description: "Bake it.", duration: nil, ingredients: [], outputStepNums: [])],
            createdAt: Self.at
        ).recordingIDRemaps([NativeSyncIDRemap(localID: "recipe_local_a", serverID: "cake")])
        let patch = try NativeSyncEngine.drainedCachePatch(
            drainedMutations: [
                create,
                .cookbookAddRecipe(cookbookID: "winter", recipeID: "cake", clientMutationID: "b", createdAt: Self.at),
                .recipeUpdate(recipeID: "cake", clientMutationID: "c", title: "Plum cake", description: nil, servings: nil, createdAt: Self.at),
            ],
            snapshot: NativeSyncSnapshot(
                checkpoint: nil, queue: NativeMutationQueue(), cachedRecords: [try .savedRecipes(try Self.saved([("soup", true, [])]))]
            ),
            accountID: "chef_ari"
        )
        let saved = try #require(NativeSyncSnapshot(checkpoint: nil, queue: NativeMutationQueue(), cachedRecords: patch.upserting).savedRecipes)
        #expect(saved.recipes.map(\.summary.title) == ["Plum cake", "soup"])
        #expect(saved.recipes.first?.cookbookIDs == ["winter"])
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
        ], known: [])) == ["soup true "])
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

    // MARK: What Saved lists

    /// Two cookbooks as account sync sends them: how many recipes each holds, and none of the recipes.
    static func kitchen(counts: [Int], recipes: [Recipe] = [], saved: SavedRecipes? = nil, serverHasNoSaved: Bool = false, isReading: Bool = false, accountID: String? = "chef_ari") throws -> NativeShellContentState {
        let shelves = zip(["winter", "party"], counts).map { id, count in
            Cookbook(
                id: id, title: id, chef: ChefSummary(id: "chef_ari", username: "ari"), recipeCount: count, cover: CookbookCover(imageURLs: []),
                href: "/cookbooks/\(id)", canonicalURL: URL(string: "https://spoonjoy.app/cookbooks/\(id)")!,
                attribution: CookbookAttribution(creditText: "ari", canonicalURL: URL(string: "https://spoonjoy.app/cookbooks/\(id)")!),
                createdAt: at, updatedAt: at, recipes: []
            )
        }
        return NativeShellContentState.empty(
            authSessionState: .authenticated(try AuthSession(
                clientID: NativeAuthSession.nativeAppClientID,
                accessToken: "sj_access",
                refreshToken: "sj_refresh",
                tokenType: "Bearer",
                expiresAt: Date(timeIntervalSince1970: 2_000_000_000),
                scope: NativeAuthSession.defaultScope,
                accountID: accountID
            )),
            environment: .production,
            configuration: .spoonjoyProduction,
            offlineIndicatorState: OfflineIndicatorState(display: .synced, dismissal: nil)
        ).copy(recipes: recipes, cookbooks: shelves, savedRecipes: .some(saved), serverHasNoSavedRecipes: serverHasNoSaved, isReadingSavedRecipes: isReading)
    }

    /// What the page says: its recipes, the count under its title, and its message when it is empty.
    @MainActor
    private static func page(_ content: NativeShellContentState, searching query: String? = nil) async throws -> (rows: [String], count: String?, empty: RecipeCatalogEmptyState?) {
        let viewModel = RecipeCatalogViewModel(page: content.savedRecipesCatalog)
        try await viewModel.load(query: query)
        let state = viewModel.state
        return (state.rows.map(\.id), state.resultCountLabel, state.resolvedEmptyState(overridingDefaultWith: .noSavedRecipes))
    }

    /// A cookbook whose ID says nothing of its title.
    static func shelf(_ id: String, title: String, chef: ChefSummary, recipes: [RecipeSummary] = []) -> Cookbook {
        Cookbook(
            id: id, title: title, chef: chef, recipeCount: recipes.count, cover: CookbookCover(imageURLs: []),
            href: "/cookbooks/\(id)", canonicalURL: URL(string: "https://spoonjoy.app/cookbooks/\(id)")!,
            attribution: CookbookAttribution(creditText: chef.username, canonicalURL: URL(string: "https://spoonjoy.app/cookbooks/\(id)")!),
            createdAt: at, updatedAt: at, recipes: recipes
        )
    }

    /// The recipes Saved finds for `query`.
    @MainActor
    private static func savedSearch(_ content: NativeShellContentState, _ query: String) async throws -> [String] {
        let viewModel = RecipeCatalogViewModel(repository: content.savedRecipeCatalogRepository())
        try await viewModel.load(query: query)
        return viewModel.state.rows.map(\.id)
    }

    /// Saved with r_9c2e in the signed-in cook's "Sunday Braises" (cb_4471), while Jules's "Picnic Basket" (cb_7730) holds
    /// the same recipe: from the server's list, and from the cookbooks the synced recipe names when that list isn't here.
    static func braisesKitchens() throws -> (fromServer: NativeShellContentState, fromCookbooks: NativeShellContentState) {
        let jules = ChefSummary(id: "chef_jules", username: "jules")
        let beans = try summary("r_9c2e", title: "Smoky Bean Pot")
        let mine = shelf("cb_4471", title: "Sunday Braises", chef: ChefSummary(id: "chef_ari", username: "ari"))
        let saved = SavedRecipes(version: "v1", recipes: [
            SavedRecipe(summary: beans, inSaved: false, cookbookIDs: ["cb_4471"]),
            SavedRecipe(summary: try summary("r_51ad", title: "Lemon Tart"), inSaved: true),
        ])
        let fromServer = try kitchen(counts: [], saved: saved)
            .copy(cookbooks: [mine, shelf("cb_7730", title: "Picnic Basket", chef: jules, recipes: [beans])])
        let fromCookbooks = try kitchen(counts: [], recipes: [try recipe("r_9c2e", title: "Smoky Bean Pot", in: "cb_4471", "cb_7730")])
            .copy(cookbooks: [mine, shelf("cb_7730", title: "Picnic Basket", chef: jules)])
        return (fromServer, fromCookbooks)
    }

    @MainActor
    @Test("Saved finds a recipe by the title of the signed-in cook's cookbook it is in, never by its ID or by another cook's cookbook, with or without the server's list, as Saved on the web does")
    func findsByCookbook() async throws {
        let (fromServer, fromCookbooks) = try Self.braisesKitchens()

        let serverByTitle = try await Self.savedSearch(fromServer, "Braises")
        let serverByOtherCook = try await Self.savedSearch(fromServer, "picnic")
        let serverByID = try await Self.savedSearch(fromServer, "cb_4471")
        #expect(serverByTitle == ["r_9c2e"])
        #expect(serverByOtherCook.isEmpty)
        #expect(serverByID.isEmpty)

        let cachedByTitle = try await Self.savedSearch(fromCookbooks, "Braises")
        let cachedByOtherCook = try await Self.savedSearch(fromCookbooks, "picnic")
        let cachedByID = try await Self.savedSearch(fromCookbooks, "cb_4471")
        #expect(cachedByTitle == ["r_9c2e"])
        #expect(cachedByOtherCook.isEmpty)
        #expect(cachedByID.isEmpty)
    }

    @MainActor
    @Test("each Saved row names the signed-in cook's cookbooks it is in, never another cook's, with or without the server's list and after a search, as Saved on the web does")
    func rowsNameTheirCookbooks() async throws {
        let (fromServer, fromCookbooks) = try Self.braisesKitchens()
        for content in [fromServer, fromCookbooks] {
            let viewModel = RecipeCatalogViewModel(repository: content.savedRecipeCatalogRepository())
            viewModel.apply(page: content.savedRecipesCatalog)
            let shown = Dictionary(uniqueKeysWithValues: viewModel.state.rows.map { ($0.id, $0.line ?? "") })
            #expect(shown["r_9c2e"]?.contains("In Sunday Braises") == true)
            #expect(shown["r_9c2e"]?.contains("Picnic") == false)
            #expect(shown["r_51ad"].map { !$0.contains("In ") } ?? true)
            try await viewModel.load(query: "bean")
            #expect(viewModel.state.rows.map(\.id) == ["r_9c2e"])
            #expect(viewModel.state.rows.first?.line?.contains("In Sunday Braises") == true)
        }
    }

    @MainActor
    @Test("Saved lists the server's recipes once each when the cookbooks came without theirs")
    func listsTheServersRecipes() async throws {
        let saved = try Self.saved([("stew", false, ["winter"]), ("tart", false, ["winter", "party"])])
        let page = try await Self.page(try Self.kitchen(counts: [2, 1], recipes: [try Self.recipe("tart", in: "winter", "party")], saved: saved))
        #expect(page.rows == ["stew", "tart"])
        #expect(page.count == "2 recipes")
        #expect(page.empty == nil)
    }

    @MainActor
    @Test("without the server's list, a cookbook that says it has recipes keeps Saved from calling itself empty")
    func unknownListIsNotEmpty() async throws {
        let content = try Self.kitchen(counts: [2, 0])
        for page in [try await Self.page(content), try await Self.page(content, searching: "stew")] {
            #expect(page.rows == [])
            #expect(page.count == nil)
            #expect(page.empty == RecipeCatalogEmptyState(
                title: "Your saved list hasn't loaded",
                message: "The recipes you saved to your cookbooks are still there.",
                systemImage: "bookmark"
            ))
        }
    }

    @MainActor
    @Test("without the server's list, Saved lists the recipes that name a cookbook, and never counts them")
    func partlyKnownList() async throws {
        let recipes = [try Self.recipe("toast"), try Self.recipe("tart", in: "winter", "party"), try Self.recipe("pie", in: "someone_elses")]
        for counts in [[2, 1], [1, 1]] {
            let page = try await Self.page(try Self.kitchen(counts: counts, recipes: recipes))
            #expect(page.rows == ["tart"])
            #expect(page.count == nil, "more can be kept in Saved and in no cookbook")
            #expect(page.empty == nil)
        }
    }

    @MainActor
    @Test("on a server without Saved, the cookbooks are the whole list, counted once every recipe in them is known")
    func serverWithoutSaved() async throws {
        let tart = try Self.recipe("tart", in: "winter", "party")
        let whole = try Self.kitchen(counts: [1, 1], recipes: [tart], serverHasNoSaved: true)
        #expect(try await Self.page(whole).count == "1 recipe")
        #expect(try await Self.page(whole, searching: "stew").empty == .noMatches)

        let part = try await Self.page(try Self.kitchen(counts: [2, 1], recipes: [tart], serverHasNoSaved: true))
        #expect(part.rows == ["tart"])
        #expect(part.count == nil)
        #expect(try await Self.page(try Self.kitchen(counts: [2, 0], serverHasNoSaved: true)).empty == .savedNotLoaded)
    }

    @MainActor
    @Test("Saved says it is empty only when the server's list is, or on a server without Saved when the cookbooks are")
    func trulyEmpty() async throws {
        for content in [
            try Self.kitchen(counts: [], serverHasNoSaved: true),
            try Self.kitchen(counts: [0, 0], serverHasNoSaved: true),
            try Self.kitchen(counts: [0], saved: SavedRecipes(version: "v1", recipes: [])),
        ] {
            let page = try await Self.page(content)
            #expect(page.count == "0 recipes")
            #expect(page.empty == .noSavedRecipes)
        }
    }

    @MainActor
    @Test("with empty cookbooks and no list from the server, Saved doesn't say nothing is saved, or that cookbooks hold it")
    func unknownListWithEmptyCookbooks() async throws {
        for counts in [[], [0, 0]] {
            let page = try await Self.page(try Self.kitchen(counts: counts))
            #expect(page.count == nil)
            #expect(page.empty == RecipeCatalogEmptyState(title: "Your saved list hasn't loaded", message: "", systemImage: "bookmark"))
        }
    }

    @MainActor
    @Test("while the first list is on its way, Saved says it is loading")
    func firstListOnItsWay() async throws {
        for counts in [[], [2, 0]] {
            let page = try await Self.page(try Self.kitchen(counts: counts, isReading: true))
            #expect(page.count == nil)
            #expect(page.empty == RecipeCatalogEmptyState(title: "Loading saved recipes", message: "Opening the recipes you saved.", systemImage: "book"))
        }
    }

    @MainActor
    @Test("before the first sync says whose account this is, Saved doesn't say nothing is saved")
    func accountNotKnownYet() async throws {
        let offline = try await Self.page(try Self.kitchen(counts: [], accountID: nil))
        #expect(offline.count == nil)
        #expect(offline.empty == .savedNotLoadedAndCookbooksEmpty)
        let reading = try await Self.page(try Self.kitchen(counts: [], isReading: true, accountID: nil))
        #expect(reading.count == nil)
        #expect(reading.empty == .loadingSaved)
    }

    // MARK: Which cookbooks a recipe is in

    /// The recipes and cookbooks after `changes`, each recipe with its cookbooks and each cookbook with its count and rows.
    private static func after(
        _ changes: [NativeQueuedMutation], counts: [Int], recipes: [Recipe], saved: SavedRecipes? = nil, waiting: [NativeQueuedMutation] = []
    ) throws -> (recipes: [String], cookbooks: [String]) {
        let after = changes.applyingOptimistically(
            toRecipes: recipes, cookbooks: try kitchen(counts: counts).cookbooks, saved: saved, after: waiting,
            fallbackChef: ChefSummary(id: "chef_ari", username: "ari")
        )
        return (
            after.recipes.map { "\($0.id) \($0.cookbooks.map(\.title).joined(separator: "+"))" },
            after.cookbooks.map { "\($0.title) \($0.recipeCount) \($0.recipes.map(\.title).joined(separator: "+"))" }
        )
    }

    @Test("filing a recipe, taking it out and deleting a cookbook change the cookbooks the recipe names")
    func recipeNamesItsCookbooks() throws {
        let add = NativeQueuedMutation.cookbookAddRecipe(cookbookID: "party", recipeID: "tart", clientMutationID: "a", createdAt: Self.at)
        let kitchen = [try Self.recipe("tart", in: "winter"), try Self.recipe("stew", in: "winter")]
        let filed = try Self.after([add, add], counts: [2, 0], recipes: kitchen)
        #expect(filed.recipes == ["tart winter+party", "stew winter"])
        #expect(filed.cookbooks == ["winter 2 ", "party 1 tart"])

        let takenOut = try Self.after([
            .cookbookRemoveRecipe(cookbookID: "winter", recipeID: "tart", clientMutationID: "b", createdAt: Self.at),
        ], counts: [2, 0], recipes: kitchen)
        #expect(takenOut.recipes == ["tart ", "stew winter"])
        #expect(takenOut.cookbooks == ["winter 1 ", "party 0 "])

        let deleted = try Self.after([.cookbookDelete(cookbookID: "winter", clientMutationID: "c", createdAt: Self.at)], counts: [2, 0], recipes: kitchen)
        #expect(deleted.recipes == ["tart ", "stew "])
        #expect(deleted.cookbooks == ["party 0 "])
    }

    private static func add(_ recipeID: String) -> NativeQueuedMutation {
        .cookbookAddRecipe(cookbookID: "winter", recipeID: recipeID, clientMutationID: "add", createdAt: at)
    }

    private static func remove(_ recipeID: String) -> NativeQueuedMutation {
        .cookbookRemoveRecipe(cookbookID: "winter", recipeID: recipeID, clientMutationID: "remove", createdAt: at)
    }

    @Test("a recipe the app knows is in the cookbook isn't counted again when it is added again")
    func addedAgain() throws {
        let kitchen = [try Self.recipe("tart", in: "winter")]
        #expect(try Self.after([Self.add("tart")], counts: [2], recipes: kitchen).cookbooks == ["winter 2 tart"])

        let saved = try Self.saved([("soup", false, ["winter"]), ("tart", true, [])])
        #expect(try Self.after([Self.add("soup")], counts: [1], recipes: kitchen, saved: saved).cookbooks == ["winter 1 "])
        #expect(try Self.after([Self.add("tart")], counts: [1], recipes: kitchen, saved: saved).cookbooks == ["winter 2 tart"], "Saved knows the tart was taken out since the recipe was synced")
    }

    @Test("deleting a recipe lowers the count of the cookbooks Saved says it is in, whatever cookbooks it names")
    func deletedWhereSavedSays() throws {
        let delete = NativeQueuedMutation.recipeDelete(recipeID: "tart", clientMutationID: "delete", createdAt: Self.at)
        let kitchen = [try Self.recipe("tart", in: "winter"), try Self.recipe("stew", in: "winter")]
        #expect(try Self.after([delete], counts: [2, 1], recipes: kitchen).cookbooks == ["winter 1 ", "party 1 "])

        let takenOut = try Self.saved([("tart", true, []), ("stew", false, ["winter"])])
        #expect(try Self.after([delete], counts: [1, 0], recipes: kitchen, saved: takenOut).cookbooks == ["winter 1 ", "party 0 "])
        let moved = try Self.saved([("tart", false, ["party"]), ("stew", false, ["winter"])])
        #expect(try Self.after([delete], counts: [1, 2], recipes: kitchen, saved: moved).cookbooks == ["winter 1 ", "party 1 "])
        #expect(try Self.after([Self.add("tart"), delete, delete], counts: [1, 0], recipes: kitchen, saved: takenOut).cookbooks == ["winter 1 ", "party 0 "])
    }

    @Test("another cook's recipe counts in the cookbook it is added to, once, and taking it out takes only it back")
    func anotherCooksRecipe() throws {
        let empty = [0]
        #expect(try Self.after([Self.add("cake")], counts: empty, recipes: []).cookbooks == ["winter 1 "])
        #expect(try Self.after([Self.add("cake"), Self.add("cake")], counts: empty, recipes: []).cookbooks == ["winter 1 "])
        #expect(try Self.after([Self.add("cake")], counts: [1], recipes: [], waiting: [Self.add("cake")]).cookbooks == ["winter 1 "])
        #expect(try Self.after([Self.add("cake"), Self.remove("cake")], counts: [2], recipes: []).cookbooks == ["winter 2 "])
        #expect(try Self.after([Self.remove("cake"), Self.remove("cake")], counts: [2], recipes: []).cookbooks == ["winter 1 "])
    }

    @Test("once a change is sent the cookbook has the count the server answered, unless a sync brought a newer one")
    func countTheServerAnswered() throws {
        let winter = try #require(try Self.kitchen(counts: [3]).cookbooks.first)
        let records = [
            NativeSyncCachedRecord(kind: .cookbook, resourceID: "winter", payload: try JSONValue.encoded(winter), serverRevision: nil),
            NativeSyncCachedRecord(kind: .recipe, resourceID: "cake", payload: try JSONValue.encoded(try Self.recipe("cake")), serverRevision: nil),
        ]
        func count(after change: NativeQueuedMutation, answered answer: NativeSyncAnsweredCookbook?) throws -> Int {
            let patch = try NativeSyncEngine.drainedCachePatch(
                drainedMutations: [change.recordingAnsweredCookbook(answer)],
                snapshot: NativeSyncSnapshot(checkpoint: nil, queue: NativeMutationQueue(), cachedRecords: records),
                accountID: "chef_ari"
            )
            let sent = try patch.upserting.first { $0.kind == .cookbook }.map { try $0.payload.decoded(Cookbook.self) }
            return (sent ?? winter).recipeCount
        }
        let before = "2026-12-26T08:59:00.000Z", later = "2026-12-26T09:00:05.000Z"
        for (change, unanswered) in [(Self.add("cake"), 4), (Self.remove("cake"), 2)] {
            #expect(try count(after: change, answered: nil) == unanswered)
            #expect(try count(after: change, answered: NativeSyncAnsweredCookbook(recipeCount: 6, updatedAt: later, isRepeat: false)) == 6)
            #expect(try count(after: change, answered: NativeSyncAnsweredCookbook(recipeCount: 6, updatedAt: before, isRepeat: false)) == 6, "a first answer is the newest there is, whatever this device's clock wrote")
            // The first answer was lost, so the change was sent again.
            #expect(try count(after: change, answered: NativeSyncAnsweredCookbook(recipeCount: 3, updatedAt: Self.at, isRepeat: true)) == 3)
            #expect(try count(after: change, answered: NativeSyncAnsweredCookbook(recipeCount: 6, updatedAt: before, isRepeat: true)) == 3)
            #expect(try count(after: change, answered: NativeSyncAnsweredCookbook(recipeCount: 6, updatedAt: later, isRepeat: true)) == 6)
        }
    }

    @Test("changes made one after another each start from the one before")
    func changesTogether() throws {
        let kitchen = [try Self.recipe("tart", in: "winter"), try Self.recipe("stew", in: "winter")]
        let takenOutThenDeleted = try Self.after([
            .cookbookRemoveRecipe(cookbookID: "winter", recipeID: "tart", clientMutationID: "a", createdAt: Self.at),
            .recipeDelete(recipeID: "tart", clientMutationID: "b", createdAt: Self.at),
        ], counts: [2, 0], recipes: kitchen)
        #expect(takenOutThenDeleted.cookbooks == ["winter 1 ", "party 0 "], "the tart was already out, so deleting it takes nothing more")

        let filedThenRenamed = try Self.after([
            .cookbookAddRecipe(cookbookID: "party", recipeID: "tart", clientMutationID: "c", createdAt: Self.at),
            .recipeUpdate(recipeID: "tart", clientMutationID: "d", title: "Pear tart", description: nil, servings: nil, createdAt: Self.at),
        ], counts: [2, 0], recipes: kitchen)
        #expect(filedThenRenamed.cookbooks == ["winter 2 ", "party 1 Pear tart"])
    }

    @Test("a change to which recipes a synced cookbook holds keeps the cover the server sent")
    func changesKeepTheCover() throws {
        let sent = try #require(try Self.kitchen(counts: [2]).cookbooks.first)
        let photo = try #require(URL(string: "https://spoonjoy.app/photos/stew.jpg"))
        let winter = Cookbook(
            id: sent.id, title: sent.title, chef: sent.chef, recipeCount: 2, cover: CookbookCover(imageURLs: [photo]), href: sent.href,
            canonicalURL: sent.canonicalURL, attribution: sent.attribution, createdAt: Self.at, updatedAt: Self.at, recipes: []
        )
        let kitchen = [try Self.recipe("tart", in: "winter"), try Self.recipe("cake")]
        for change in [
            NativeQueuedMutation.recipeDelete(recipeID: "tart", clientMutationID: "a", createdAt: Self.at),
            .cookbookRemoveRecipe(cookbookID: "winter", recipeID: "tart", clientMutationID: "b", createdAt: Self.at),
            .cookbookAddRecipe(cookbookID: "winter", recipeID: "cake", clientMutationID: "c", createdAt: Self.at),
        ] {
            let after = [change].applyingOptimistically(toRecipes: kitchen, cookbooks: [winter], fallbackChef: sent.chef)
            #expect(after.cookbooks.map(\.cover) == [winter.cover])
        }
    }

    @Test("a synced cookbook emptied on this device has no cover left")
    func emptiedCookbookHasNoCover() throws {
        let sent = try #require(try Self.kitchen(counts: [1]).cookbooks.first)
        let photo = try #require(URL(string: "https://spoonjoy.app/photos/tart.jpg"))
        let winter = Cookbook(
            id: sent.id, title: sent.title, chef: sent.chef, recipeCount: 1, cover: CookbookCover(imageURLs: [photo]), href: sent.href,
            canonicalURL: sent.canonicalURL, attribution: sent.attribution, createdAt: Self.at, updatedAt: Self.at, recipes: []
        )
        let after = [NativeQueuedMutation.cookbookRemoveRecipe(cookbookID: "winter", recipeID: "tart", clientMutationID: "a", createdAt: Self.at)]
            .applyingOptimistically(toRecipes: [try Self.recipe("tart", in: "winter")], cookbooks: [winter], fallbackChef: sent.chef)
        #expect(after.cookbooks.map(\.recipeCount) == [0])
        #expect(after.cookbooks.map(\.cover.primaryImageURL) == [nil])
    }

    @Test("a recipe renamed on this device has its new name in Saved, and Saved needs no new list for it")
    func renamedRecipe() throws {
        let rename = NativeQueuedMutation.recipeUpdate(recipeID: "tart", clientMutationID: "a", title: "Pear tart", description: nil, servings: nil, createdAt: Self.at)
        let known = [rename].applyingOptimistically(
            toRecipes: [try Self.recipe("tart")], cookbooks: [], fallbackChef: ChefSummary(id: "chef_ari", username: "ari")
        ).recipes
        let saved = try Self.saved([("soup", true, []), ("tart", false, ["winter"])]).applying([rename], known: known)
        #expect(saved.recipes.map(\.summary.title) == ["soup", "Pear tart"])
        #expect(saved.version == "v1")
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
