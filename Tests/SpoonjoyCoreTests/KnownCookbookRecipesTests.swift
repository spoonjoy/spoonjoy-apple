import Foundation
import Testing
@testable import SpoonjoyCore

/// A cookbook page opened from the account sync's copy, which says how many recipes the cookbook holds and lists none.
@Suite("Known cookbook recipes")
struct KnownCookbookRecipesTests {
    /// The saved copy of the "winter" cookbook's page.
    private static func page(
        _ content: NativeShellContentState, chefID: String = "chef_ari",
        source: CookbookSurfaceDataSource = .cache(serverRevision: nil, lastValidatedAt: .distantPast)
    ) throws -> CookbookDetailViewModel {
        let repository = CookbookShelfSnapshot.repository(cookbooks: content.cookbooksWithKnownRecipes, recipes: content.recipes, source: source)
        return page(try #require(repository.cachedCookbookDetail(id: "winter")), chefID: chefID)
    }

    private static func page(_ result: CookbookSurfaceDetailResult, chefID: String = "chef_ari") -> CookbookDetailViewModel {
        CookbookDetailViewModel(
            result: result, context: CookbookSurfaceContext(currentChefID: chefID), queuedMutations: [], conflicts: [], connectivity: .offline,
            now: { Date(timeIntervalSince1970: 1_793_000_000) }, timestamp: { SavedRecipesTests.at }
        )
    }

    /// The page as the app reads it when the live copy can't be reached, just after a sync.
    private static func readWithoutConnection(_ content: NativeShellContentState) async throws -> CookbookDetailViewModel {
        struct NoConnection: CookbookSurfaceRepository {
            func listCookbooks(request _: CookbookSurfaceListRequest) async throws -> CookbookSurfacePage {
                throw URLError(.notConnectedToInternet)
            }

            func cookbookDetail(id _: String) async throws -> CookbookSurfaceDetailResult {
                throw URLError(.notConnectedToInternet)
            }
        }
        let source = CookbookShelfSnapshot.source(display: .synced, cookbooks: content.cookbooks, now: .distantPast)
        let saved = CookbookShelfSnapshot.repository(cookbooks: content.cookbooksWithKnownRecipes, recipes: content.recipes, source: source)
        return page(try await FallbackCookbookSurfaceRepository(primary: NoConnection(), fallback: saved).cookbookDetail(id: "winter"))
    }

    private static let recipes = [
        try! SavedRecipesTests.recipe("toast"), try! SavedRecipesTests.recipe("tart", in: "winter", "party"), try! SavedRecipesTests.recipe("stew", in: "winter"),
    ]

    @Test("the page lists the recipes that name the cookbook, and Add a recipe offers only the others")
    func listsLinkedRecipes() throws {
        let page = try Self.page(try SavedRecipesTests.kitchen(counts: [2, 1], recipes: Self.recipes))
        #expect(page.recipes.map(\.id) == ["tart", "stew"])
        #expect(page.recipeCountLabel == "2 recipes")
        #expect(page.contentsNote() == nil)
        #expect(page.ownerTools.availableRecipes.map(\.id) == ["toast"])
    }

    @Test("where the cook's Saved is known, it says what each cookbook holds, and out-of-date recipes don't")
    func listsSavedRecipes() throws {
        let saved = try SavedRecipesTests.saved([("soup", true, []), ("toast", false, ["winter"]), ("cake", false, ["party", "winter"])])
        let page = try Self.page(try SavedRecipesTests.kitchen(counts: [2, 1], recipes: Self.recipes, saved: saved))
        #expect(page.recipes.map(\.id) == ["toast", "cake"])
        #expect(page.ownerTools.availableRecipes.map(\.id) == ["tart", "stew"])
    }

    @Test("a cookbook with recipes this device doesn't have says so, and only an empty one says it has none")
    func saysWhatIsMissing() throws {
        func note(_ count: Int, _ recipes: [Recipe], chefID: String = "chef_ari", whileReading: Bool = false) throws -> CookbookContentsNote? {
            try Self.page(try SavedRecipesTests.kitchen(counts: [count], recipes: recipes), chefID: chefID).contentsNote(whileReading: whileReading)
        }
        let again = "Open this cookbook again to try once more."

        let none = try #require(try note(2, []))
        #expect([none.title, none.message] == ["These recipes haven't loaded", again])
        let one = try #require(try note(3, Self.recipes))
        #expect([one.title, one.message] == ["1 more recipe hasn't loaded", again])
        #expect(try note(4, Self.recipes)?.title == "2 more recipes haven't loaded")

        let reading = try #require(try note(2, [], whileReading: true))
        #expect([reading.title, reading.message] == ["Loading recipes", "Opening the cookbook."])
        #expect(try note(3, Self.recipes, whileReading: true) == nil)

        for whileReading in [false, true] {
            let own = try #require(try note(0, [], whileReading: whileReading))
            #expect([own.title, own.message] == ["No recipes yet", "Add the first recipe from your kitchen."])
            let theirs = try #require(try note(0, [], chefID: "chef_jules", whileReading: whileReading))
            #expect([theirs.title, theirs.message] == ["No recipes yet", "This cookbook is empty."])
        }
    }

    @Test("renaming, adding and taking out keep counting the recipes this device doesn't have")
    func changesKeepTheCount() throws {
        let page = try Self.page(try SavedRecipesTests.kitchen(counts: [5], recipes: Self.recipes))
        func after(_ action: CookbookSurfaceAction) throws -> CookbookDetailViewModel {
            page.applying(updatedCookbook: try #require(try page.plan(action).updatedCookbook))
        }
        let renamed = try after(.rename(title: "Cold nights", clientMutationID: "a"))
        #expect(renamed.recipeCountLabel == "5 recipes")
        #expect(renamed.contentsNote() == .moreNotLoaded(3))
        #expect(try after(.addRecipe(recipeID: "toast", clientMutationID: "b")).recipeCountLabel == "6 recipes")
        #expect(try after(.removeRecipe(recipeID: "tart", clientMutationID: "c", confirmation: .confirmed)).recipeCountLabel == "4 recipes")
    }

    @Test("a page that lists everything keeps its recipes when read again without a connection, unless the cookbook changed")
    func rereadKeepsRecipes() async throws {
        let whole = try Self.page(try SavedRecipesTests.kitchen(counts: [2], recipes: Self.recipes))
        let reread = try await Self.readWithoutConnection(try SavedRecipesTests.kitchen(counts: [2])).replacing(whole)
        #expect(reread.recipes.map(\.id) == ["tart", "stew"])
        #expect(reread.recipeCountLabel == "2 recipes")
        #expect(reread.ownerTools.availableRecipes.isEmpty)
        #expect(try await Self.readWithoutConnection(try SavedRecipesTests.kitchen(counts: [2])).replacing(nil).recipes.isEmpty)
        #expect(try await Self.readWithoutConnection(try SavedRecipesTests.kitchen(counts: [1])).replacing(whole).recipes.isEmpty)

        let renamed = [NativeQueuedMutation.recipeUpdate(
            recipeID: "tart", clientMutationID: "a", title: "Pear tart", description: nil, servings: nil, createdAt: SavedRecipesTests.at
        )].applyingOptimistically(toRecipes: [try SavedRecipesTests.recipe("tart", in: "winter")], cookbooks: [], fallbackChef: ChefSummary(id: "chef_ari", username: "ari")).recipes
        let afterRename = try await Self.readWithoutConnection(try SavedRecipesTests.kitchen(counts: [2], recipes: renamed)).replacing(whole)
        #expect(afterRename.recipes.map(\.title) == ["Pear tart", "stew"])

        let swapped = try SavedRecipesTests.kitchen(counts: [2], recipes: [try SavedRecipesTests.recipe("toast", in: "winter")])
        let afterSwap = try await Self.readWithoutConnection(swapped).replacing(whole)
        #expect(afterSwap.recipes.map(\.id) == ["toast"], "the toast took another recipe's place elsewhere, so the open page is out of date")
        #expect(afterSwap.contentsNote() == .moreNotLoaded(1))
    }

    @Test("the live copy takes the place of a page that listed a recipe the cookbook no longer has")
    func liveCopyStands() throws {
        let stale = try Self.page(try SavedRecipesTests.kitchen(counts: [1], recipes: Self.recipes))
        #expect(stale.recipes.map(\.id) == ["tart", "stew"], "the tart was taken out on the website, and still names the cookbook")
        let live = try Self.page(
            try SavedRecipesTests.kitchen(counts: [1], recipes: [try SavedRecipesTests.recipe("stew", in: "winter")]),
            source: .live(requestID: "r1", validatedAt: .distantPast)
        )
        #expect(live.replacing(stale).recipes.map(\.id) == ["stew"])
    }

    @Test("a recipe just put in the cookbook joins the ones already known")
    func addedRecipeJoins() throws {
        let content = try SavedRecipesTests.kitchen(counts: [2], recipes: Self.recipes)
        let changed = [NativeQueuedMutation.cookbookAddRecipe(cookbookID: "winter", recipeID: "toast", clientMutationID: "a", createdAt: SavedRecipesTests.at)]
            .applyingOptimistically(toRecipes: content.recipes, cookbooks: content.cookbooks, fallbackChef: ChefSummary(id: "chef_ari", username: "ari"))
        let page = try Self.page(content.copy(recipes: changed.recipes, cookbooks: changed.cookbooks))
        #expect(page.recipes.map(\.id) == ["tart", "stew", "toast"])
        #expect(page.recipeCountLabel == "3 recipes")
    }

    @Test("an empty cookbook doesn't say it has no recipes once another cook's recipe is put in it")
    func anotherCooksRecipe() throws {
        let content = try SavedRecipesTests.kitchen(counts: [0])
        let changed = [NativeQueuedMutation.cookbookAddRecipe(cookbookID: "winter", recipeID: "cake", clientMutationID: "a", createdAt: SavedRecipesTests.at)]
            .applyingOptimistically(toRecipes: [], cookbooks: content.cookbooks, fallbackChef: ChefSummary(id: "chef_ari", username: "ari"))
        let page = try Self.page(content.copy(cookbooks: changed.cookbooks))
        #expect(page.contentsNote() == .notLoaded)
        #expect(page.recipeCountLabel == "1 recipe")
    }

    @Test("a cookbook with a recipe the app knows of lists it and isn't called empty, however low its count is")
    func countTooLow() throws {
        let before = try SavedRecipesTests.kitchen(counts: [1], saved: try SavedRecipesTests.saved([("tart", false, ["winter"]), ("stew", false, ["winter"])]))
        // The server took the tart out and its answer was lost. The sync since brought the count without it, and the
        // change still waits to be sent again.
        let remove = [NativeQueuedMutation.cookbookRemoveRecipe(cookbookID: "winter", recipeID: "tart", clientMutationID: "a", createdAt: SavedRecipesTests.at)]
        let changed = remove.applyingOptimistically(
            toRecipes: [], cookbooks: before.cookbooks, saved: before.savedRecipes, fallbackChef: ChefSummary(id: "chef_ari", username: "ari")
        )
        let page = try Self.page(before.copy(cookbooks: changed.cookbooks, savedRecipes: .some(before.savedRecipes?.applying(remove, known: []))))
        #expect(page.recipes.map(\.id) == ["stew"])
        #expect(page.recipeCountLabel == "1 recipe")
        #expect(page.contentsNote() == nil)

        #expect(try Self.page(try SavedRecipesTests.kitchen(counts: [0], recipes: Self.recipes)).recipes.map(\.id) == ["tart", "stew"])
        let emptied = try Self.page(try SavedRecipesTests.kitchen(counts: [0], recipes: Self.recipes, saved: try SavedRecipesTests.saved([("tart", true, [])])))
        #expect(emptied.contentsNote() == .empty(canAddRecipes: true), "Saved knows the recipes that still name it were taken out")
        #expect(emptied.recipeCountLabel == "0 recipes")
    }

    // MARK: Siri, Shortcuts and Spotlight

    /// The cookbooks found by a recipe's name, for Siri and Shortcuts.
    private static func cookbooks(named query: String, in content: NativeShellContentState) async throws -> [String] {
        let recipes = try content.recipes.map { NativeSyncCachedRecord(kind: .recipe, resourceID: $0.id, payload: try JSONValue.encoded($0), serverRevision: nil) }
        let cookbooks = try content.cookbooks.map { NativeSyncCachedRecord(kind: .cookbook, resourceID: $0.id, payload: try JSONValue.encoded($0), serverRevision: nil) }
        let saved = try content.savedRecipes.map { [try NativeSyncCachedRecord.savedRecipes($0)] } ?? []
        let catalog = RecipeCookbookEntityCatalog(
            syncSnapshot: NativeSyncSnapshot(
                accountID: "chef_ari", environment: .production, checkpoint: nil, queue: NativeMutationQueue(), cachedRecords: recipes + cookbooks + saved
            ),
            currentAccountID: "chef_ari", environment: .production
        )
        return try await catalog.cookbookEntities(matching: query).map(\.title)
    }

    /// Each cookbook's Spotlight keywords after "Spoonjoy", its type, its title and its chef.
    private static func keywords(_ content: NativeShellContentState) throws -> [[String]] {
        SpotlightIndexPlan.documents(
            recipes: content.recipes, cookbooks: content.cookbooks, savedRecipes: content.savedRecipes,
            shoppingList: ShoppingListState(id: "list", chef: ChefSummary(id: "chef_ari", username: "ari"), items: [], nextCursor: "", updatedAt: SavedRecipesTests.at),
            scope: SpotlightIndexScope(accountID: "chef_ari", environment: .production)
        ).filter { $0.type == .cookbook }.map { Array($0.keywords.dropFirst(4)) }
    }

    @Test("Siri and Spotlight find a cookbook by the recipes that name it")
    func foundByLinkedRecipe() async throws {
        let content = try SavedRecipesTests.kitchen(counts: [2, 1], recipes: Self.recipes)
        #expect(try await Self.cookbooks(named: "tart", in: content) == ["winter", "party"])
        #expect(try await Self.cookbooks(named: "stew", in: content) == ["winter"])
        #expect(try await Self.cookbooks(named: "toast", in: content) == [])
        #expect(try Self.keywords(content) == [["tart", "stew"], ["tart"]])
    }

    @Test("where the cook's Saved is known, Siri and Spotlight find a cookbook by the recipes Saved puts in it")
    func foundBySavedRecipe() async throws {
        let saved = try SavedRecipesTests.saved([("toast", false, ["winter"]), ("stew", false, ["party", "winter"])])
        let content = try SavedRecipesTests.kitchen(counts: [2, 1], recipes: Self.recipes, saved: saved)
        #expect(try await Self.cookbooks(named: "toast", in: content) == ["winter"])
        #expect(try await Self.cookbooks(named: "tart", in: content) == [])
        #expect(try Self.keywords(content) == [["toast", "stew"], ["stew"]])

        let renamed = [NativeQueuedMutation.recipeUpdate(
            recipeID: "toast", clientMutationID: "a", title: "Rarebit", description: nil, servings: nil, createdAt: SavedRecipesTests.at
        )].applyingOptimistically(toRecipes: content.recipes, cookbooks: [], fallbackChef: ChefSummary(id: "chef_ari", username: "ari")).recipes
        #expect(try await Self.cookbooks(named: "rarebit", in: content.copy(recipes: renamed)) == ["winter"], "renamed since Saved was read")
    }
}
