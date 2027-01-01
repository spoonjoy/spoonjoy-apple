import Foundation
import Testing
@testable import SpoonjoyCore

@Suite("Recipe catalog and detail native parity")
struct RecipeCatalogDetailTests {
    private static let now = Date(timeIntervalSince1970: 1_780_020_000)
    private static let staleValidatedAt = Date(timeIntervalSince1970: 1_779_900_000)

    @Test("public recipe detail decodes dependencies recent spoons and provenance")
    func publicRecipeDetailDecodesDependenciesRecentSpoonsAndProvenance() throws {
        let envelope = try APIEnvelope<RecipeDetailData>.decode(Self.recipeDetailEnvelopeData)
        let recipe = envelope.data.recipe

        #expect(envelope.requestID == "req_recipe_detail")
        #expect(recipe.title == "Lemon Pantry Pasta")
        #expect(recipe.servings == "4")
        #expect(recipe.coverProvenanceLabel == "Chef photo")
        #expect(recipe.attribution.sourceHost == "example.com")
        #expect(recipe.attribution.sourceRecipe?.title == "Original Lemon Pasta")
        #expect(recipe.attribution.sourceRecipe?.safeCanonicalURL?.absoluteString == "https://spoonjoy.app/recipes/recipe_source_pasta")
        #expect(recipe.steps.map(\.stepNum) == [1, 2])
        #expect(recipe.steps[0].usingSteps.isEmpty)
        #expect(recipe.steps[1].usingSteps.map(\.id) == ["use_sauce_base"])
        #expect(recipe.steps[1].usingSteps.first?.outputOfStep.stepTitle == "Boil Pasta")
        #expect(recipe.steps[1].ingredients.map(\.name) == ["garlic", "lemon"])
        #expect(recipe.cookbooks.map(\.id) == ["cookbook_weeknights"])
        #expect(recipe.recentSpoons.map(\.id) == ["spoon_jules_lemon"])
        #expect(recipe.recentSpoons.first?.chef.username == "jules")
        #expect(recipe.recentSpoons.first?.chef.photoURL?.absoluteString == "https://spoonjoy.app/photos/users/jules.jpg")
        #expect(recipe.recentSpoons.first?.note == "More lemon next time.")
        #expect(recipe.recentSpoons.first?.nextTime == "Add parsley.")
    }

    @Test("catalog view model trims query loads live rows and exposes route actions")
    @MainActor
    func catalogViewModelTrimsQueryLoadsLiveRowsAndExposesRouteActions() async throws {
        let recipe = try Self.recipeDetail()
        let repository = RecordingRecipeCatalogRepository(
            page: RecipeCatalogPage(
                query: "lemon",
                limit: 20,
                cursor: nil,
                nextCursor: PaginationCursor(rawValue: "v1.next"),
                hasMore: true,
                rows: [RecipeSummary(recipe: recipe)],
                source: .live(requestID: "req_recipe_list", validatedAt: Self.now)
            ),
            detail: RecipeCatalogDetailResult(
                recipe: recipe,
                source: .live(requestID: "req_recipe_detail", validatedAt: Self.now)
            )
        )
        let viewModel = RecipeCatalogViewModel(repository: repository)

        try await viewModel.load(query: "  lemon  ", limit: 20)
        let state = viewModel.state

        #expect(state.query == "lemon")
        #expect(state.limit == 20)
        #expect(state.hasMore)
        #expect(state.nextCursor == PaginationCursor(rawValue: "v1.next"))
        #expect(state.resultCountLabel == "1 recipe")
        #expect(state.leadRow?.id == "recipe_lemon_pantry_pasta")
        #expect(state.indexRows.isEmpty)
        #expect(state.emptyState == nil)
        #expect(state.rows.map(\.id) == ["recipe_lemon_pantry_pasta"])
        #expect(state.rows.first?.title == "Lemon Pantry Pasta")
        #expect(state.rows.first?.subtitle == "Bright pantry pasta with lemon, garlic, and parmesan.")
        #expect(state.rows.first?.chefLine == "By ari")
        #expect(state.rows.first?.servingsLabel == "Serves 4")
        #expect(state.rows.first?.coverProvenanceLabel == "Chef photo")
        #expect(state.rows.first?.openRoute == .recipeDetail(id: "recipe_lemon_pantry_pasta", presentation: .detail))
        #expect(state.resolvedEmptyState(overridingDefaultWith: .noSavedRecipes) == nil)
        #expect(state.offlineIndicator.display == .synced)
        #expect(viewModel.openRecipeRoute(id: "recipe_lemon_pantry_pasta") == .recipeDetail(id: "recipe_lemon_pantry_pasta", presentation: .detail))
        #expect(await repository.listRequests == [
            RecipeCatalogListRequest(query: "lemon", limit: 20, cursor: nil)
        ])

        let noRecipes: RecipeCatalogEmptyState = "No recipes yet"
        let noMatches: RecipeCatalogEmptyState = "No matching recipes"
        let noSavedRecipes: RecipeCatalogEmptyState = "No saved recipes yet"
        let custom: RecipeCatalogEmptyState = "No saved dinner party recipes"
        #expect(noRecipes == .noRecipes)
        #expect(noMatches == .noMatches)
        #expect(noSavedRecipes == .noSavedRecipes)
        #expect(RecipeCatalogState.empty().resolvedEmptyState(overridingDefaultWith: .noSavedRecipes) == .noSavedRecipes)
        let savedNotLoaded: RecipeCatalogEmptyState = "Your saved list hasn't loaded"
        #expect(savedNotLoaded == .savedNotLoaded)
        #expect(RecipeCatalogState.empty().resolvedEmptyState(overridingDefaultWith: nil) == .noRecipes)
        #expect(RecipeCatalogState.empty(query: "lemon").resolvedEmptyState(overridingDefaultWith: .noSavedRecipes) == .noMatches)
        #expect(RecipeCatalogState.empty(query: "lemon").resolvedEmptyState(overridingDefaultWith: nil) == .noMatches)
        #expect(custom == RecipeCatalogEmptyState(
            title: "No saved dinner party recipes",
            message: "",
            systemImage: "book"
        ))
    }

    @Test("a search that finds nothing says what that list searches, in the web's words where the app's search matches them")
    func noMatchesSayWhatEachListSearches() {
        let searched = RecipeCatalogState.empty(query: "lemon")
        #expect(searched.resolvedEmptyState(overridingDefaultWith: .noSavedRecipes, noMatches: .noSavedMatches) == .noSavedMatches)
        #expect(searched.resolvedEmptyState(overridingDefaultWith: nil, noMatches: .noEveryoneMatches) == .noEveryoneMatches)
        #expect(searched.resolvedEmptyState(overridingDefaultWith: nil) == .noMatches)
        #expect(RecipeCatalogState.empty().resolvedEmptyState(overridingDefaultWith: .noSavedRecipes, noMatches: .noSavedMatches) == .noSavedRecipes)
        // My Recipes searches the title, description, servings, cook and ingredients; Saved its cookbooks, cook and
        // recipe fields; Everyone's, on the server, only titles and descriptions (#999).
        #expect([RecipeCatalogEmptyState.noMatches, .noSavedMatches, .noEveryoneMatches].map(\.message) == [
            "Try another title, ingredient, serving size, or description.",
            "Try a different cookbook, chef, or recipe term.",
            "Try another word from a recipe's title or description.",
        ])
        let savedMatches: RecipeCatalogEmptyState = "No matching saved recipes"
        let everyoneMatches: RecipeCatalogEmptyState = "No matching recipes yet"
        #expect(savedMatches == .noSavedMatches)
        #expect(everyoneMatches == .noEveryoneMatches)
    }

    @Test("a saved copy of a recipe keeps the cooks the page loaded")
    func savedCopyKeepsTheCooksThePageLoaded() throws {
        let recipe = try Self.recipeDetail()
        let loaded = recipe.recentSpoons
        let synced = RecipeDetailScreenViewModel(recipe: recipe.replacingRecentSpoons([]))

        #expect(synced.spoonSummary.rows.isEmpty)
        #expect(synced.keepingCooks(loaded).spoonSummary.rows.map(\.id) == loaded.map(\.id))
        #expect(synced.keepingCooks(loaded).recipe.recentSpoons == loaded)
    }

    @Test("the loaded version of a cook wins, a cook only the saved copy has stays, and other recipes' cooks stay out")
    func loadedVersionOfACookWins() throws {
        let recipe = try Self.recipeDetail()
        let cook = try #require(recipe.recentSpoons.first)
        let older = Self.cook(like: cook, recipeID: recipe.id, note: "An older note.")
        let local = Self.cook(like: cook, id: "spoon_local", recipeID: recipe.id, cookedAt: "2099-01-01T00:00:00.000Z")
        let elsewhere = Self.cook(like: cook, id: "spoon_elsewhere", recipeID: "recipe_other")

        let kept = recipe.replacingRecentSpoons([older, local]).keepingCooks([cook, elsewhere])

        #expect(kept.recentSpoons == [local, cook])
        #expect(recipe.keepingCooks([elsewhere]) == recipe)
        #expect(recipe.keepingCooks([]) == recipe)
    }

    @Test("a cook deleted elsewhere is a missed deletion, and one waiting to be sent or already deleted isn't")
    func missedCookDeletions() throws {
        let recipe = try Self.recipeDetail()
        let kept = try #require(recipe.recentSpoons.first)
        let gone = Self.cook(like: kept, id: "spoon_gone", recipeID: recipe.id)
        let waiting = NativeQueuedMutation.spoonCreate(
            recipeID: recipe.id, clientMutationID: "cm_waiting", note: "Later.", nextTime: nil,
            cookedAt: nil, photoURL: nil, useAsRecipeCover: false, createdAt: "2026-06-27T15:00:00.000Z"
        )
        let waitingID = try #require(waiting.optimisticSpoonID)
        let unsent = Self.cook(like: kept, id: waitingID, recipeID: recipe.id)

        let missed = recipe.replacingRecentSpoons([kept, gone, unsent])
            .missedCookDeletions(serverCooks: [kept], queuedMutations: [waiting], at: "2026-06-28T15:00:00.000Z")

        #expect(missed.map(\.optimisticSpoonID) == ["spoon_gone"])
        #expect(missed.map(\.queueableKind) == [.spoonDelete])
    }

    @Test("cooks without a cooked date sort by when they were logged, and ties keep one order")
    func keptCooksSortNewestFirst() throws {
        let recipe = try Self.recipeDetail()
        let cook = try #require(recipe.recentSpoons.first)
        let undated = ["spoon_a", "spoon_c", "spoon_b"].map { id in
            RecipeDetailRecentSpoon(
                id: id,
                chefID: cook.chefID,
                recipeID: recipe.id,
                cookedAt: nil,
                photoURL: nil,
                note: nil,
                nextTime: nil,
                deletedAt: nil,
                createdAt: "2026-06-27T15:00:00.000Z",
                updatedAt: "2026-06-27T15:00:00.000Z",
                chef: cook.chef
            )
        }
        let newer = Self.cook(like: cook, id: "spoon_newer", recipeID: recipe.id, cookedAt: "2099-01-01T00:00:00.000Z")

        let kept = recipe.replacingRecentSpoons([undated[0], newer]).keepingCooks([undated[1], undated[2]])

        #expect(kept.recentSpoons.map(\.id) == ["spoon_newer", "spoon_c", "spoon_b", "spoon_a"])
    }

    private static func cook(
        like cook: RecipeDetailRecentSpoon,
        id: String? = nil,
        recipeID: String,
        cookedAt: String? = nil,
        note: String? = nil
    ) -> RecipeDetailRecentSpoon {
        RecipeDetailRecentSpoon(
            id: id ?? cook.id,
            chefID: cook.chefID,
            recipeID: recipeID,
            cookedAt: cookedAt ?? cook.cookedAt,
            photoURL: cook.photoURL,
            note: note ?? cook.note,
            nextTime: cook.nextTime,
            deletedAt: cook.deletedAt,
            createdAt: cook.createdAt,
            updatedAt: cook.updatedAt,
            chef: cook.chef
        )
    }

    @Test("detail screen view model exposes current web read parity without inventing comments")
    func detailScreenViewModelExposesCurrentWebReadParityWithoutInventingComments() throws {
        let recipe = try Self.recipeDetail()
        let result = RecipeCatalogDetailResult(
            recipe: recipe,
            source: .cache(
                serverRevision: .updatedAt(recipe.updatedAt),
                lastValidatedAt: Self.staleValidatedAt
            )
        )
        let viewModel = RecipeDetailScreenViewModel(
            result: result,
            context: RecipeDetailContext(
                currentChefID: "chef_ari",
                availableCookbooks: [
                    RecipeCookbookSaveOption(id: "cookbook_weeknights", title: "Weeknights"),
                    RecipeCookbookSaveOption(id: "cookbook_pantry", title: "Pantry")
                ],
                savedInCookbookIDs: ["cookbook_weeknights"],
                hasIngredientsInShoppingList: true,
                now: Self.now
            )
        )

        #expect(viewModel.id == "recipe_lemon_pantry_pasta")
        #expect(viewModel.title == "Lemon Pantry Pasta")
        #expect(viewModel.description == "Bright pantry pasta with lemon, garlic, and parmesan.")
        #expect(viewModel.chefAttribution == "By ari")
        #expect(viewModel.servingsLabel == "Serves 4")
        #expect(viewModel.cover.imageURL?.absoluteString == "https://spoonjoy.app/photos/recipes/recipe_lemon_pantry_pasta/cover.jpg")
        #expect(viewModel.cover.provenanceLabel == "Chef photo")
        #expect(viewModel.cover.hasRealCover)
        #expect(viewModel.cover.noPhotoLabel == "Photo not added")
        #expect(viewModel.cover.accessibilityLabel == "Lemon Pantry Pasta cover image")
        #expect(viewModel.sourceAttribution?.title == "Original Lemon Pasta")
        #expect(viewModel.sourceAttribution?.host == "example.com")
        #expect(viewModel.sourceAttribution?.recipeID == "recipe_source_pasta")
        #expect(viewModel.sourceAttribution?.forkLine == "forked from jules · Original Lemon Pasta")
        #expect(viewModel.sourceLink?.url.absoluteString == "https://example.com/original-lemon-pasta")
        #expect(viewModel.sourceLink?.label == "example.com")
        #expect(viewModel.stepSections.map(\.stepNumber) == [1, 2])
        #expect(viewModel.stepSections[0].title == "Boil Pasta")
        #expect(viewModel.stepSections[0].durationMinutes == 10)
        #expect(viewModel.stepSections[0].durationLabel == "10 min")
        #expect(viewModel.stepSections[1].durationMinutes == 5)
        #expect(viewModel.stepSections[1].durationLabel == "5 min")
        let untimedStep = RecipeDetailStepSection(step: RecipeStep(
            id: "step_untimed",
            stepNum: 3,
            stepTitle: "Serve",
            description: "Serve immediately.",
            duration: nil,
            ingredients: []
        ))
        let zeroDurationStep = RecipeDetailStepSection(step: RecipeStep(
            id: "step_zero_duration",
            stepNum: 4,
            stepTitle: "Taste",
            description: "Taste and adjust.",
            duration: 0,
            ingredients: []
        ))
        #expect(untimedStep.durationMinutes == nil)
        #expect(untimedStep.durationLabel == nil)
        #expect(zeroDurationStep.durationMinutes == 0)
        #expect(zeroDurationStep.durationLabel == nil)
        #expect(viewModel.stepSections[0].ingredients.map(\.name) == ["kosher salt", "spaghetti"])
        #expect(viewModel.stepSections[1].ingredients.map(\.name) == ["garlic", "lemon"])
        #expect(viewModel.stepSections[1].dependencies.map(\.label) == ["Step 1: Boil Pasta"])
        #expect(viewModel.spoonSummary.rows.map(\.chefLine) == ["jules cooked this"])
        #expect(viewModel.spoonSummary.rows.first?.note == "More lemon next time.")
        #expect(viewModel.cookbookSave.availableCookbooks.map(\.title) == ["Weeknights", "Pantry"])
        #expect(viewModel.cookbookSave.savedCookbookIDs == ["cookbook_weeknights"])
        #expect(viewModel.cookbookSave.isSaved(in: "cookbook_weeknights"))
        #expect(viewModel.hasIngredientsInShoppingList)
        #expect(viewModel.ownerTools.isVisible)
        #expect(viewModel.ownerTools.editPath == "/recipes/recipe_lemon_pantry_pasta/edit")
        #expect(viewModel.actions.startCookingRoute == .recipeDetail(id: "recipe_lemon_pantry_pasta", presentation: .cook))
        #expect(viewModel.actions.availableActionIDs.contains(.logCook))
        #expect(viewModel.actions.sharePayload?.publicURL?.absoluteString == "https://spoonjoy.app/recipes/recipe_lemon_pantry_pasta")
        #expect(viewModel.actions.chefProfilePath == "/users/ari")
        #expect(viewModel.offlineIndicator.display == .stale(domain: .recipeDetail(id: "recipe_lemon_pantry_pasta")))
        #expect(viewModel.offlineIndicator.display.informationalOnly)
        #expect(Set(viewModel.supportedReadSurfaces) == Set([
            .identity,
            .cover,
            .chefAttribution,
            .sourceAttribution,
            .steps,
            .recentSpoons,
            .cookLogging,
            .cookbookSave,
            .shoppingList,
            .ownerTools,
            .share,
            .startCooking
        ]))
    }

    @Test("cover view model keeps accessible fallback labels when titles trim away")
    func coverViewModelKeepsAccessibleFallbackLabelsWhenTitlesTrimAway() {
        let imageCover = RecipeDetailCoverViewModel(
            imageURL: URL(string: "https://spoonjoy.app/photos/recipes/manual/cover.jpg"),
            provenanceLabel: "Chef photo",
            title: "  \n  "
        )
        #expect(imageCover.hasRealCover)
        #expect(imageCover.accessibilityLabel == "Recipe cover image")

        let emptyCover = RecipeDetailCoverViewModel(
            imageURL: nil,
            provenanceLabel: nil,
            title: "\t"
        )
        #expect(emptyCover.hasRealCover == false)
        #expect(emptyCover.accessibilityLabel == "Photo not added")
    }

    @Test("detail cache restore keeps full recipe payload instead of placeholder shell")
    func detailCacheRestoreKeepsFullRecipePayloadInsteadOfPlaceholderShell() throws {
        let recipe = try Self.recipeDetail()
        let cached = RecipeCatalogDetailResult(
            recipe: recipe,
            source: .cache(
                serverRevision: .updatedAt(recipe.updatedAt),
                lastValidatedAt: Self.staleValidatedAt
            )
        )

        #expect(cached.recipe.id == "recipe_lemon_pantry_pasta")
        #expect(cached.recipe.attribution.creditText == "Lemon Pantry Pasta by ari on Spoonjoy")
        #expect(cached.recipe.steps.flatMap(\.ingredients).map(\.name) == ["kosher salt", "spaghetti", "garlic", "lemon"])
        #expect(cached.recipe.steps[1].usingSteps.map(\.outputStepNum) == [1])
        #expect(cached.recipe.recentSpoons.map(\.id) == ["spoon_jules_lemon"])
        #expect(cached.offlineIndicator(now: Self.now, freshnessPolicy: .offlineProductContract).display == .stale(domain: .recipeDetail(id: "recipe_lemon_pantry_pasta")))
    }

    @Test("recipe detail ingredient quantity text stays compact without placeholder units")
    func recipeDetailIngredientQuantityTextStaysCompactWithoutPlaceholderUnits() {
        let unitless = RecipeDetailIngredientRow(ingredient: RecipeIngredient(
            id: "ingredient_oil",
            name: "olive oil",
            quantity: 1.25,
            unit: nil
        ))
        let measured = RecipeDetailIngredientRow(ingredient: RecipeIngredient(
            id: "ingredient_garlic",
            name: "garlic",
            quantity: 2,
            unit: "clove"
        ))

        #expect(unitless.quantityText() == "1 ¼")
        #expect(unitless.quantityText(scaleFactor: 2) == "2 ½")
        #expect(measured.quantityText(scaleFactor: 0.5) == "1 clove")
    }

    @Test("catalog and detail view models cover blank empty and deleted-spoon states")
    @MainActor
    func catalogAndDetailViewModelsCoverBlankEmptyAndDeletedSpoonStates() async throws {
        let recipe = try Self.recipeDetail()
        let blankRequest = RecipeCatalogListRequest(
            query: " \n ",
            limit: 2,
            cursor: PaginationCursor(rawValue: "v1.blank")
        )
        #expect(blankRequest.query == nil)
        #expect(blankRequest.cursor == PaginationCursor(rawValue: "v1.blank"))

        let page = RecipeCatalogPage(
            query: " \t ",
            limit: 2,
            cursor: PaginationCursor(rawValue: "v1.page"),
            nextCursor: nil,
            hasMore: false,
            rows: [RecipeSummary(recipe: recipe)],
            source: .cache(serverRevision: .updatedAt(recipe.updatedAt), lastValidatedAt: Self.now)
        )
        let viewModel = RecipeCatalogViewModel(page: page, now: { Self.now })
        _ = RecipeCatalogViewModel(page: page)
        #expect(viewModel.state.query == "")
        #expect(viewModel.state.offlineIndicator.display == .synced)
        #expect(viewModel.state.resultCountLabel == "1 recipe")
        #expect(
            RecipeCatalogPage.offlineIndicator(
                domain: .settings,
                payload: .empty,
                serverRevision: nil,
                lastValidatedAt: Self.now,
                now: Self.now,
                freshnessPolicy: .offlineProductContract
            ).display == .synced
        )
        #expect(
            RecipeCatalogPage.offlineIndicator(
                domain: .settings,
                payload: .recipeCatalog(recipeIDs: ["recipe_lemon_pantry_pasta"]),
                serverRevision: nil,
                lastValidatedAt: Self.now,
                now: Self.now,
                freshnessPolicy: .offlineProductContract
            ).display == .stale(domain: .settings)
        )

        let emptyPage = RecipeCatalogPage(
            query: nil,
            limit: 2,
            cursor: nil,
            nextCursor: nil,
            hasMore: false,
            rows: [],
            source: .cache(serverRevision: nil, lastValidatedAt: Self.staleValidatedAt)
        )
        viewModel.apply(page: emptyPage)
        #expect(viewModel.state.emptyState == "No recipes yet")
        #expect(viewModel.state.resultCountLabel == "0 recipes")

        let emptySearchPage = RecipeCatalogPage(
            query: "tomato",
            limit: 2,
            cursor: nil,
            nextCursor: nil,
            hasMore: false,
            rows: [],
            source: .cache(serverRevision: nil, lastValidatedAt: Self.staleValidatedAt)
        )
        viewModel.apply(page: emptySearchPage)
        #expect(viewModel.state.emptyState == "No matching recipes")

        let sparseRecipe = Self.manualRecipe(
            servings: " ",
            stepTitle: nil,
            dependencyTitle: nil,
            recentSpoons: [
                Self.manualSpoon(id: "spoon_visible", deletedAt: nil),
                Self.manualSpoon(id: "spoon_deleted", deletedAt: "2026-06-03T00:00:00.000Z")
            ]
        )
        let sparseRow = RecipeCatalogRowViewModel(summary: RecipeSummary(recipe: sparseRecipe))
        #expect(sparseRow.servingsLabel == nil)
        let sparseViewModel = RecipeDetailScreenViewModel(
            result: RecipeCatalogDetailResult(
                recipe: sparseRecipe,
                source: .live(requestID: "req_sparse", validatedAt: Self.now)
            ),
            context: RecipeDetailContext(
                currentChefID: "chef_other",
                availableCookbooks: [],
                savedInCookbookIDs: [],
                hasIngredientsInShoppingList: false,
                now: Self.now
            )
        )
        #expect(sparseViewModel.servingsLabel == nil)
        #expect(sparseViewModel.cover.hasRealCover == false)
        #expect(sparseViewModel.cover.noPhotoLabel == "Photo not added")
        #expect(sparseViewModel.cover.accessibilityLabel == "Manual Recipe: Photo not added")
        #expect(sparseViewModel.stepSections.map(\.title) == [nil, "Finish"])
        #expect(sparseViewModel.stepSections[1].dependencies.map(\.label) == ["Step 1"])
        #expect(sparseViewModel.spoonSummary.rows.map(\.id) == ["spoon_visible"])
        #expect(sparseViewModel.ownerTools.isVisible == false)
        #expect(sparseViewModel.offlineIndicator.display == .synced)

        let fallbackSourceRecipe = Self.manualRecipe(
            servings: "2",
            stepTitle: "Prep",
            dependencyTitle: "Prep",
            recentSpoons: [],
            attribution: RecipeAttribution(
                creditText: "Manual Recipe by ari on Spoonjoy",
                canonicalURL: URL(string: "https://spoonjoy.app/recipes/recipe_manual")!,
                sourceURLRaw: "https://example.com/manual",
                sourceHost: "example.com",
                sourceRecipe: SourceRecipeAttribution(
                    id: "recipe_source_manual",
                    title: nil,
                    chef: nil,
                    href: nil,
                    canonicalURL: URL(string: "https://spoonjoy.app/recipes/recipe_source_manual"),
                    deleted: false
                )
            )
        )
        let fallbackSourceViewModel = RecipeDetailScreenViewModel(recipe: fallbackSourceRecipe)
        #expect(fallbackSourceViewModel.sourceAttribution?.title == "Original recipe")
        #expect(fallbackSourceViewModel.sourceAttribution?.creditLine == "forked from Original recipe · example.com")
    }

    @Test("fork credit names the source chef and recipe, and quantities and aisles match cook mode")
    func forkCreditAndIngredientPresentation() throws {
        let attribution = RecipeAttribution(
            creditText: "Manual Recipe by ari on Spoonjoy",
            canonicalURL: URL(string: "https://spoonjoy.app/recipes/recipe_manual")!,
            sourceURLRaw: nil,
            sourceHost: nil,
            sourceRecipe: SourceRecipeAttribution(
                id: "recipe_source",
                title: "Lemon Herb Rice",
                chef: ChefSummary(id: "chef_qa", username: "qa_kitchen_chef"),
                href: nil,
                canonicalURL: nil,
                deleted: false
            )
        )
        let forked = RecipeDetailScreenViewModel(recipe: Self.manualRecipe(
            servings: nil, stepTitle: nil, dependencyTitle: nil, recentSpoons: [], attribution: attribution
        ))
        #expect(forked.sourceAttribution?.creditLine == "forked from qa_kitchen_chef · Lemon Herb Rice")
        #expect(forked.sourceLink == nil)
        #expect(forked.unlinkedSourceHost == nil)

        let parsley = RecipeDetailIngredientRow(ingredient: RecipeIngredient(id: "i1", name: "parsley", quantity: 0.25, unit: "cup"))
        #expect(parsley.quantityText() == "¼ cup")
        #expect(parsley.aisleLabel == "Produce")
        let rice = RecipeDetailIngredientRow(ingredient: RecipeIngredient(id: "i2", name: "jasmine rice", quantity: 1, unit: "cup"))
        #expect(rice.aisleLabel == "Pantry")
    }

    @Test("an imported recipe names the site it came from, and a deleted fork source opens nothing")
    func importedSourceLinkAndDeletedForkSource() {
        let attribution = RecipeAttribution(
            creditText: "Aglio e Olio by ari on Spoonjoy",
            canonicalURL: URL(string: "https://spoonjoy.app/recipes/recipe_manual")!,
            sourceURLRaw: "  https://www.joshuaweissman.com/recipes/aglio-e-olio  ",
            sourceHost: nil,
            sourceRecipe: SourceRecipeAttribution(
                id: "recipe_gone",
                title: "Old Aglio",
                chef: nil,
                href: nil,
                canonicalURL: nil,
                deleted: true
            )
        )
        let imported = RecipeDetailScreenViewModel(recipe: Self.manualRecipe(
            servings: nil, stepTitle: nil, dependencyTitle: nil, recentSpoons: [], attribution: attribution
        ))
        #expect(imported.sourceLink?.label == "www.joshuaweissman.com")
        #expect(imported.sourceLink?.url.absoluteString == "https://www.joshuaweissman.com/recipes/aglio-e-olio")
        #expect(imported.sourceAttribution?.recipeID == nil)
        #expect(imported.sourceAttribution?.forkLine == "forked from Old Aglio")

        #expect(imported.unlinkedSourceHost == nil)

        let unsafe = RecipeDetailScreenViewModel(recipe: Self.manualRecipe(
            servings: nil, stepTitle: nil, dependencyTitle: nil, recentSpoons: [],
            attribution: RecipeAttribution(
                creditText: "Aglio e Olio by ari on Spoonjoy",
                canonicalURL: URL(string: "https://spoonjoy.app/recipes/recipe_manual")!,
                sourceURLRaw: "javascript:alert(1)",
                sourceHost: " example.com ",
                sourceRecipe: nil
            )
        ))
        #expect(unsafe.sourceLink == nil)
        #expect(unsafe.unlinkedSourceHost == "example.com")

        let hostless = RecipeDetailSourceLink(url: URL(string: "urn:spoonjoy:recipe")!)
        #expect(hostless.label == "urn:spoonjoy:recipe")
    }

    @Test("share falls back to the recipe's web address when the server canonical URL is on another host")
    func shareFallsBackToWebAddress() throws {
        let qaRecipe = Self.manualRecipe(
            servings: nil, stepTitle: nil, dependencyTitle: nil, recentSpoons: [],
            canonicalURL: URL(string: "https://qa.spoonjoy.example/recipes/recipe_manual")!
        )
        let viewModel = RecipeDetailScreenViewModel(recipe: qaRecipe)
        #expect(viewModel.actions.sharePayload?.publicURL?.absoluteString == "https://spoonjoy.app/recipes/recipe_manual")
        #expect(viewModel.actions.availableActionIDs.contains(.share))
    }

    @Test("recipe quantity formatter writes glyph fractions and trims other decimals")
    func recipeQuantityFormatter() {
        #expect(RecipeQuantityFormatter.quantityText(quantity: 0.25, unit: "cup") == "¼ cup")
        #expect(RecipeQuantityFormatter.quantityText(quantity: 1.5, unit: nil) == "1 ½")
        #expect(RecipeQuantityFormatter.quantityText(quantity: 2, unit: "") == "2")
        // Web rounds to the nearest common cooking fraction, so 0.4 tsp reads as an eighth-spoon measure.
        #expect(RecipeQuantityFormatter.quantityText(quantity: 0.4, unit: "tsp") == "⅜ tsp")
        #expect(RecipeQuantityFormatter.quantityText(quantity: -0.5, unit: nil) == "-½")
        #expect(RecipeQuantityFormatter.quantityText(quantity: .nan, unit: "pinch") == "pinch")
    }

    // The cases spoonjoy-apple#271 names, each as web's app/lib/quantity.ts writes it.
    @Test("amounts read as web writes them: glyph fractions and plural units")
    func amountsMatchWeb() {
        // Shopping showed "0.25 cup" where the recipe showed "¼ cup".
        #expect(RecipeQuantityFormatter.amountText(quantity: 0.25, unit: "cup", roundCountsUp: true) == "¼ cup")
        // Native wrote "2 cup" where web writes "2 cups".
        #expect(RecipeQuantityFormatter.quantityText(quantity: 2, unit: "cup") == "2 cups")
        #expect(RecipeQuantityFormatter.quantityText(quantity: 1, unit: "cup") == "1 cup")
        #expect(RecipeQuantityFormatter.quantityText(quantity: 2.5, unit: "cup") == "2 ½ cups")
        #expect(RecipeQuantityFormatter.quantityText(quantity: 0.5, unit: "cup") == "½ cup")
        #expect(RecipeQuantityFormatter.quantityText(quantity: 0.3125, unit: "cup") == "⅓ cup")
        #expect(RecipeQuantityFormatter.quantityText(quantity: 2, unit: "Cup") == "2 Cups")
        #expect(RecipeQuantityFormatter.quantityText(quantity: 3, unit: "clove") == "3 cloves")
        #expect(RecipeQuantityFormatter.quantityText(quantity: 2, unit: "leaf") == "2 leaves")
        // Abbreviations and units already plural stay as written.
        #expect(RecipeQuantityFormatter.quantityText(quantity: 2, unit: "tbsp") == "2 tbsp")
        #expect(RecipeQuantityFormatter.quantityText(quantity: 2, unit: "cups") == "2 cups")
        // "whole" is how a counted ingredient is stored, not a word a cook writes.
        #expect(RecipeQuantityFormatter.quantityText(quantity: 2, unit: "whole") == "2")
        // The shopping list rounds counted things up: a shopper buys 2 lemons, not 1 ¼.
        #expect(RecipeQuantityFormatter.amountText(quantity: 1.25, unit: "whole", roundCountsUp: true) == "2")
        #expect(RecipeQuantityFormatter.amountText(quantity: 1.25, unit: "cloves", roundCountsUp: true) == "2 cloves")
        #expect(RecipeQuantityFormatter.amountText(quantity: 1.25, unit: "cup", roundCountsUp: true) == "1 ¼ cups")
        #expect(RecipeQuantityFormatter.amountText(quantity: nil, unit: "pinch") == "pinch")
        #expect(RecipeQuantityFormatter.amountText(quantity: 0, unit: "cup") == "0 cup")
        #expect(RecipeQuantityFormatter.quantityText(quantity: 4.0 / 3.0, unit: nil) == "1 ⅓")
        #expect(RecipeQuantityFormatter.quantityText(quantity: 5.0 / 6.0, unit: nil) == "⅚")
        #expect(RecipeQuantityFormatter.formattedQuantity(.infinity) == "")
        #expect(RecipeQuantityFormatter.fractionText(3, 4) == "¾")
        #expect(RecipeQuantityFormatter.fractionText(1, 7) == "1/7")
        // The fiddly rows of web's own table (app/lib/quantity.test.ts).
        #expect(RecipeQuantityFormatter.quantityText(quantity: 1.01, unit: "cup") == "1 cup")
        #expect(RecipeQuantityFormatter.amountText(quantity: 2.0000000001, unit: "clove", roundCountsUp: true) == "2 cloves")
        #expect(RecipeQuantityFormatter.amountText(quantity: 0, unit: "whole", roundCountsUp: true) == "0")
        #expect(RecipeQuantityFormatter.quantityText(quantity: 2, unit: "  cup  ") == "2 cups")
        #expect(RecipeQuantityFormatter.quantityText(quantity: 2, unit: "Whole") == "2")
        #expect(RecipeQuantityFormatter.quantityText(quantity: 1.25, unit: "whole") == "1 ¼")
        #expect(RecipeQuantityFormatter.amountText(quantity: nil, unit: "whole") == "")
        #expect(RecipeQuantityFormatter.quantityText(quantity: 0.333, unit: nil) == "⅓")
        #expect(RecipeQuantityFormatter.quantityText(quantity: 8.0 / 3.0, unit: nil) == "2 ⅔")
        #expect(RecipeQuantityFormatter.quantityText(quantity: 0.01, unit: nil) == "0")
        #expect(RecipeQuantityFormatter.quantityText(quantity: 1e18, unit: nil) == "1000000000000000000")
        #expect(RecipeQuantityFormatter.isCountUnit("Cloves") && RecipeQuantityFormatter.isCountUnit("whole"))
        #expect(!RecipeQuantityFormatter.isCountUnit("cup"))
    }

    @Test("a shopping item's amount reads as web's shopping list writes it")
    func shoppingAmountMatchesWeb() {
        func item(_ quantity: Double?, _ unit: String?) -> ShoppingListItem {
            ShoppingListItem(
                id: "item", name: "parsley", quantity: quantity, unit: unit, checked: false, checkedAt: nil,
                deletedAt: nil, categoryKey: nil, iconKey: nil, sortIndex: 0, updatedAt: "2026-11-15T00:00:00.000Z"
            )
        }
        #expect(item(0.25, "cup").displayQuantity == "¼ cup")
        #expect(item(2, "cup").displayQuantity == "2 cups")
        #expect(item(1, "whole").displayQuantity == "1")
        #expect(item(nil, nil).displayQuantity == "")
    }

    // Chef recipe rows showed a bare "4" (spoonjoy-apple#271); web's formatServingsLabel writes "Serves 4".
    @Test("servings labels read as web writes them")
    func servingsLabelsMatchWeb() {
        #expect(RecipeServingsLabel.label("4") == "Serves 4")
        #expect(RecipeServingsLabel.label(" 4-6 ") == "Serves 4-6")
        #expect(RecipeServingsLabel.label("4 servings") == "4 servings")
        #expect(RecipeServingsLabel.label("Serves 4") == "Serves 4")
        #expect(RecipeServingsLabel.label("Makes 12 cookies") == "Makes 12 cookies")
        #expect(RecipeServingsLabel.label("") == nil)
        #expect(RecipeServingsLabel.label(nil) == nil)
    }

    @Test("live repository builds public catalog requests and maps response envelopes")
    func liveRepositoryBuildsPublicCatalogRequestsAndMapsResponseEnvelopes() async throws {
        let recipe = try Self.recipeDetail()
        let transport = RecordingSpoonjoyAPITransport(
            listEnvelope: APIEnvelope(
                requestID: "req_live_list",
                data: RecipeListData(
                    query: nil,
                    limit: 12,
                    cursor: nil,
                    nextCursor: PaginationCursor(rawValue: "v1.live.next"),
                    hasMore: true,
                    recipes: [RecipeSummary(recipe: recipe)]
                )
            ),
            detailEnvelope: APIEnvelope(
                requestID: "req_live_detail",
                data: RecipeDetailData(recipe: recipe)
            )
        )
        let repository = LiveRecipeCatalogRepository(
            transport: transport,
            configuration: .spoonjoyProduction,
            now: { Self.now }
        )

        let page = try await repository.listRecipes(
            request: RecipeCatalogListRequest(query: " lemon ", limit: 12)
        )
        let detail = try await repository.recipeDetail(id: "recipe/with spaces")
        let requests = transport.requests

        #expect(page.query == "lemon")
        #expect(page.limit == 12)
        #expect(page.nextCursor == PaginationCursor(rawValue: "v1.live.next"))
        #expect(page.hasMore)
        #expect(page.source == .live(requestID: "req_live_list", validatedAt: Self.now))
        #expect(page.offlineIndicator(now: Self.now).display == .synced)
        #expect(detail.source == .live(requestID: "req_live_detail", validatedAt: Self.now))
        #expect(requests.map(\.method) == [.get, .get])
        #expect(requests[0].url.path == "/api/v1/recipes")
        #expect(requests[0].queryItems == [
            URLQueryItem(name: "query", value: "lemon"),
            URLQueryItem(name: "limit", value: "12")
        ])
        #expect(requests[0].headers["Authorization"] == nil)
        #expect(requests[1].url.path == "/api/v1/recipes/recipe%2Fwith%20spaces")
        #expect(requests[1].queryItems.isEmpty)

        let defaultClockTransport = RecordingSpoonjoyAPITransport(
            listEnvelope: APIEnvelope(
                requestID: "req_default_clock",
                data: RecipeListData(
                    query: "default",
                    limit: 1,
                    cursor: nil,
                    nextCursor: nil,
                    hasMore: false,
                    recipes: []
                )
            ),
            detailEnvelope: APIEnvelope(
                requestID: "req_unused_detail",
                data: RecipeDetailData(recipe: recipe)
            )
        )
        let defaultClockRepository = LiveRecipeCatalogRepository(
            transport: defaultClockTransport,
            configuration: .spoonjoyProduction
        )
        let defaultClockPage = try await defaultClockRepository.listRecipes(
            request: RecipeCatalogListRequest(query: "default", limit: 1)
        )
        if case .live(let requestID, let validatedAt) = defaultClockPage.source {
            #expect(requestID == "req_default_clock")
            #expect(validatedAt.timeIntervalSince1970 > 0)
        } else {
            Issue.record("Expected default-clock repository to produce a live source; got \(defaultClockPage.source)")
        }
    }

    @Test("visible repository path uses live first cached q filtering and stale detail fallback")
    func visibleRepositoryPathUsesLiveFirstCachedQFilteringAndStaleDetailFallback() async throws {
        let recipe = try Self.recipeDetail()
        let secondCachedRecipe = Self.manualRecipe(
            servings: nil,
            stepTitle: "Prep",
            dependencyTitle: "Prep",
            recentSpoons: []
        )
        let liveRepository = RecordingRecipeCatalogRepository(
            page: RecipeCatalogPage(
                query: "lemon",
                limit: 20,
                cursor: nil,
                nextCursor: nil,
                hasMore: false,
                rows: [RecipeSummary(recipe: recipe)],
                source: .live(requestID: "req_live", validatedAt: Self.now)
            ),
            detail: RecipeCatalogDetailResult(
                recipe: recipe,
                source: .live(requestID: "req_detail", validatedAt: Self.now)
            )
        )
        let cachedRepository = SnapshotRecipeCatalogRepository(
            page: RecipeCatalogPage(
                query: nil,
                limit: 48,
                cursor: nil,
                nextCursor: nil,
                hasMore: false,
                rows: [RecipeSummary(recipe: recipe), RecipeSummary(recipe: secondCachedRecipe)],
                source: .cache(serverRevision: .updatedAt(recipe.updatedAt), lastValidatedAt: Self.staleValidatedAt)
            ),
            details: [
                RecipeCatalogDetailResult(
                    recipe: recipe,
                    source: .cache(serverRevision: .updatedAt(recipe.updatedAt), lastValidatedAt: Self.staleValidatedAt)
                )
            ]
        )
        let liveFirst = FallbackRecipeCatalogRepository(primary: liveRepository, fallback: cachedRepository)

        let livePage = try await liveFirst.listRecipes(request: RecipeCatalogListRequest(query: "  lemon  ", limit: 20, cursor: nil))
        let liveDetail = try await liveFirst.recipeDetail(id: recipe.id)

        #expect(livePage.source == .live(requestID: "req_live", validatedAt: Self.now))
        #expect(liveDetail.source == .live(requestID: "req_detail", validatedAt: Self.now))
        #expect(await liveRepository.listRequests == [
            RecipeCatalogListRequest(query: "lemon", limit: 20, cursor: nil)
        ])
        #expect(await liveRepository.detailRequests == [recipe.id])

        let offlineFallback = FallbackRecipeCatalogRepository(primary: FailingRecipeCatalogRepository(), fallback: cachedRepository)
        let cachedAllRows = try await offlineFallback.listRecipes(request: RecipeCatalogListRequest(query: nil, limit: 1, cursor: nil))
        let cachedMatch = try await offlineFallback.listRecipes(request: RecipeCatalogListRequest(query: "garlic", limit: 20, cursor: nil))
        let cachedMiss = try await offlineFallback.listRecipes(request: RecipeCatalogListRequest(query: "not present", limit: 20, cursor: nil))
        let cachedDetail = try await offlineFallback.recipeDetail(id: recipe.id)
        let convenienceDetail = RecipeDetailScreenViewModel(recipe: recipe)
        do {
            _ = try await offlineFallback.recipeDetail(id: "recipe_missing")
            Issue.record("Expected missing recipe detail to throw recipeNotFound.")
        } catch {
            #expect(error as? RecipeCatalogRepositoryError == .recipeNotFound("recipe_missing"))
        }

        #expect(cachedAllRows.rows.map(\.id) == [recipe.id])
        #expect(cachedAllRows.hasMore)
        #expect(cachedMatch.rows.map(\.id) == [recipe.id])
        #expect(cachedMiss.rows.isEmpty)
        #expect(cachedDetail.recipe.steps[1].usingSteps.map(\.outputStepNum) == [1])
        #expect(cachedDetail.offlineIndicator(now: Self.now).display == .stale(domain: .recipeDetail(id: recipe.id)))
        #expect(convenienceDetail.offlineIndicator.display == .stale(domain: .recipeDetail(id: recipe.id)))
    }

    @Test("recipe surfaces require feature layer wiring rather than raw fixture arrays")
    func recipeSurfacesRequireFeatureLayerWiringRatherThanRawFixtureArrays() throws {
        let requiredFiles = [
            "Sources/SpoonjoyCore/Features/RecipeCatalog/RecipeCatalogRepository.swift",
            "Sources/SpoonjoyCore/Features/RecipeCatalog/RecipeCatalogViewModel.swift",
            "Sources/SpoonjoyCore/Features/RecipeCatalog/RecipeDetailScreenViewModel.swift"
        ]
        for path in requiredFiles {
            #expect(
                FileManager.default.fileExists(atPath: repoURL.appendingPathComponent(path).path),
                Comment(rawValue: "\(path) should exist before native recipe parity can pass.")
            )
        }

        let navigation = uncommentedSwift(try readRepoFile("Apps/Spoonjoy/Shared/AppShell/PlatformNavigationView.swift"))
        // Everyone's live catalog falls back to the one this device saw; the shell builds it through Core.
        expectContent(
            uncommentedSwift(try readRepoFile("Sources/SpoonjoyCore/Features/RecipeCatalog/ShellRecipeCatalogs.swift")),
            in: "Sources/SpoonjoyCore/Features/RecipeCatalog/ShellRecipeCatalogs.swift",
            contains: ["FallbackRecipeCatalogRepository(primary: live, fallback: snapshotRepository)"]
        )
        let recipesView = uncommentedSwift(try readRepoFile("Apps/Spoonjoy/Shared/Views/RecipesView.swift"))
        let detailView = uncommentedSwift(try readRepoFile("Apps/Spoonjoy/Shared/Views/RecipeDetailView.swift"))
        let cookModeView = uncommentedSwift(try readRepoFile("Apps/Spoonjoy/Shared/Views/CookModeView.swift"))

        expectContent(
            navigation,
            in: "Apps/Spoonjoy/Shared/AppShell/PlatformNavigationView.swift",
            contains: [
                "RecipeCatalogViewModel",
                "RecipeDetailScreenViewModel",
                "RecipeCatalogRepository",
                "LiveRecipeCatalogRepository",
                "everyoneRecipeCatalogRepository(live:",
                "RecipeDetailRouteView",
                "CookModeRouteView",
                "contentState.recipeCatalog"
            ],
            forbids: [
                "RecipesView(recipes: contentState.recipes",
                "RecipeDetailView(viewModel: RecipeDetailViewModel(recipe: recipe)",
                "comments",
                "socialFeed",
                "RecipeComments",
                "SocialFeed"
            ]
        )
        expectContent(
            cookModeView,
            in: "Apps/Spoonjoy/Shared/Views/CookModeView.swift",
            contains: [
                "CookModeRouteView",
                "repository.recipeDetail",
                "initialRecipe",
                "CookModeViewModel"
            ]
        )
        expectContent(
            recipesView,
            in: "Apps/Spoonjoy/Shared/Views/RecipesView.swift",
            contains: [
                "RecipeCatalogViewModel",
                "state.rows",
                "openRoute",
                "viewModel.load"
            ]
        )
        expectContent(
            detailView,
            in: "Apps/Spoonjoy/Shared/Views/RecipeDetailView.swift",
            contains: [
                "RecipeDetailRouteView",
                "RecipeDetailScreenViewModel",
                "repository.recipeDetail",
                "spoonSummary",
                "cookbookSave",
                "ownerTools",
                "offlineIndicator"
            ],
            forbids: [
                "comments",
                "socialFeed",
                "RecipeComments",
                "SocialFeed"
            ]
        )
    }

    private static func recipeDetail() throws -> Recipe {
        try APIEnvelope<RecipeDetailData>.decode(recipeDetailEnvelopeData).data.recipe
    }

    private static func manualRecipe(
        servings: String?,
        stepTitle: String?,
        dependencyTitle: String?,
        recentSpoons: [RecipeDetailRecentSpoon],
        attribution: RecipeAttribution? = nil,
        canonicalURL: URL = URL(string: "https://spoonjoy.app/recipes/recipe_manual")!
    ) -> Recipe {
        return Recipe(
            id: "recipe_manual",
            title: "Manual Recipe",
            description: nil,
            servings: servings,
            chef: ChefSummary(id: "chef_ari", username: "ari"),
            coverImageURL: nil,
            coverProvenanceLabel: nil,
            coverSourceType: nil,
            coverVariant: nil,
            href: "/recipes/recipe_manual",
            canonicalURL: canonicalURL,
            attribution: attribution ?? RecipeAttribution(
                creditText: "Manual Recipe by ari on Spoonjoy",
                canonicalURL: canonicalURL,
                sourceURLRaw: nil,
                sourceHost: nil,
                sourceRecipe: nil
            ),
            createdAt: "2026-06-01T00:00:00.000Z",
            updatedAt: "2026-06-01T00:10:00.000Z",
            steps: [
                RecipeStep(
                    id: "step_manual_base",
                    stepNum: 1,
                    stepTitle: stepTitle,
                    description: "Start.",
                    duration: nil,
                    ingredients: []
                ),
                RecipeStep(
                    id: "step_manual_finish",
                    stepNum: 2,
                    stepTitle: "Finish",
                    description: "Finish.",
                    duration: nil,
                    ingredients: [],
                    usingSteps: [
                        RecipeStepOutputUse(
                            id: "use_manual_base",
                            inputStepNum: 2,
                            outputStepNum: 1,
                            outputOfStep: RecipeStepOutputReference(stepNum: 1, stepTitle: dependencyTitle)
                        )
                    ]
                )
            ],
            cookbooks: [],
            recentSpoons: recentSpoons
        )
    }

    private static func manualSpoon(id: String, deletedAt: String?) -> RecipeDetailRecentSpoon {
        RecipeDetailRecentSpoon(
            id: id,
            chefID: "chef_jules",
            recipeID: "recipe_manual",
            cookedAt: "2026-06-02T18:30:00.000Z",
            photoURL: nil,
            note: nil,
            nextTime: nil,
            deletedAt: deletedAt,
            createdAt: "2026-06-02T18:30:00.000Z",
            updatedAt: "2026-06-02T18:31:00.000Z",
            chef: ChefSummary(id: "chef_jules", username: "jules")
        )
    }

    private static let recipeDetailEnvelopeData = Data(
        """
        {
          "ok": true,
          "requestId": "req_recipe_detail",
          "data": {
            "recipe": {
              "id": "recipe_lemon_pantry_pasta",
              "title": "Lemon Pantry Pasta",
              "description": "Bright pantry pasta with lemon, garlic, and parmesan.",
              "servings": "4",
              "chef": { "id": "chef_ari", "username": "ari" },
              "coverImageUrl": "https://spoonjoy.app/photos/recipes/recipe_lemon_pantry_pasta/cover.jpg",
              "coverProvenanceLabel": "Chef photo",
              "coverSourceType": "chef-upload",
              "coverVariant": "image",
              "href": "/recipes/recipe_lemon_pantry_pasta",
              "canonicalUrl": "https://spoonjoy.app/recipes/recipe_lemon_pantry_pasta",
              "attribution": {
                "creditText": "Lemon Pantry Pasta by ari on Spoonjoy",
                "canonicalUrl": "https://spoonjoy.app/recipes/recipe_lemon_pantry_pasta",
                "sourceUrl": "https://example.com/original-lemon-pasta",
                "sourceHost": "example.com",
                "sourceRecipe": {
                  "id": "recipe_source_pasta",
                  "title": "Original Lemon Pasta",
                  "chef": { "id": "chef_jules", "username": "jules" },
                  "href": "/recipes/recipe_source_pasta",
                  "canonicalUrl": "https://spoonjoy.app/recipes/recipe_source_pasta",
                  "deleted": false
                }
              },
              "createdAt": "2026-06-01T00:00:00.000Z",
              "updatedAt": "2026-06-01T00:10:00.000Z",
              "steps": [
                {
                  "id": "step_boil",
                  "stepNum": 1,
                  "stepTitle": "Boil Pasta",
                  "description": "Boil the pasta until just shy of al dente.",
                  "duration": 10,
                  "ingredients": [
                    { "id": "ingredient_salt", "name": "kosher salt", "quantity": 1, "unit": "tbsp" },
                    { "id": "ingredient_spaghetti", "name": "spaghetti", "quantity": 12, "unit": "oz" }
                  ],
                  "usingSteps": []
                },
                {
                  "id": "step_sauce",
                  "stepNum": 2,
                  "stepTitle": "Build Sauce",
                  "description": "Warm the aromatics and lemon until glossy.",
                  "duration": 5,
                  "ingredients": [
                    { "id": "ingredient_garlic", "name": "garlic", "quantity": 2, "unit": "clove" },
                    { "id": "ingredient_lemon", "name": "lemon", "quantity": 1, "unit": "each" }
                  ],
                  "usingSteps": [
                    {
                      "id": "use_sauce_base",
                      "inputStepNum": 2,
                      "outputStepNum": 1,
                      "outputOfStep": { "stepNum": 1, "stepTitle": "Boil Pasta" }
                    }
                  ]
                }
              ],
              "cookbooks": [
                {
                  "id": "cookbook_weeknights",
                  "title": "Weeknights",
                  "href": "/cookbooks/cookbook_weeknights",
                  "canonicalUrl": "https://spoonjoy.app/cookbooks/cookbook_weeknights"
                }
              ],
              "recentSpoons": [
                {
                  "id": "spoon_jules_lemon",
                  "chefId": "chef_jules",
                  "recipeId": "recipe_lemon_pantry_pasta",
                  "cookedAt": "2026-06-02T18:30:00.000Z",
                  "photoUrl": "https://spoonjoy.app/photos/spoons/chef_jules/lemon.jpg",
                  "note": "More lemon next time.",
                  "nextTime": "Add parsley.",
                  "deletedAt": null,
                  "createdAt": "2026-06-02T18:30:00.000Z",
                  "updatedAt": "2026-06-02T18:31:00.000Z",
                  "chef": {
                    "id": "chef_jules",
                    "username": "jules",
                    "photoUrl": "https://spoonjoy.app/photos/users/jules.jpg"
                  }
                }
              ]
            }
          }
        }
        """.utf8
    )
}

private actor RecordingRecipeCatalogRepository: RecipeCatalogRepository {
    private let page: RecipeCatalogPage
    private let detail: RecipeCatalogDetailResult
    private var requests: [RecipeCatalogListRequest] = []
    private var detailIDs: [String] = []

    init(page: RecipeCatalogPage, detail: RecipeCatalogDetailResult) {
        self.page = page
        self.detail = detail
    }

    var listRequests: [RecipeCatalogListRequest] {
        requests
    }

    var detailRequests: [String] {
        detailIDs
    }

    func listRecipes(request: RecipeCatalogListRequest) async throws -> RecipeCatalogPage {
        requests.append(request)
        return page
    }

    func recipeDetail(id: String) async throws -> RecipeCatalogDetailResult {
        detailIDs.append(id)
        return detail
    }
}

private struct FailingRecipeCatalogRepository: RecipeCatalogRepository {
    func listRecipes(request _: RecipeCatalogListRequest) async throws -> RecipeCatalogPage {
        throw RecipeCatalogRepositoryError.recipeNotFound("offline")
    }

    func recipeDetail(id: String) async throws -> RecipeCatalogDetailResult {
        throw RecipeCatalogRepositoryError.recipeNotFound(id)
    }
}

private enum RecordingSpoonjoyAPITransportError: Error, Equatable {
    case unsupportedValueType(String)
}

private final class RecordingSpoonjoyAPITransport: SpoonjoyAPITransport, @unchecked Sendable {
    private let listEnvelope: APIEnvelope<RecipeListData>
    private let detailEnvelope: APIEnvelope<RecipeDetailData>
    private var sentRequests: [APIRequest] = []

    init(
        listEnvelope: APIEnvelope<RecipeListData>,
        detailEnvelope: APIEnvelope<RecipeDetailData>
    ) {
        self.listEnvelope = listEnvelope
        self.detailEnvelope = detailEnvelope
    }

    var requests: [APIRequest] {
        sentRequests
    }

    func send<Value: Decodable & Equatable>(
        _ request: APIRequestBuilder,
        configuration: APIClientConfiguration,
        decode valueType: Value.Type
    ) async throws -> APIEnvelope<Value> {
        let builtRequest = try request.urlRequest(configuration: configuration)
        sentRequests.append(builtRequest)

        if valueType == RecipeListData.self {
            return listEnvelope as! APIEnvelope<Value>
        }
        if valueType == RecipeDetailData.self {
            return detailEnvelope as! APIEnvelope<Value>
        }
        throw RecordingSpoonjoyAPITransportError.unsupportedValueType(String(describing: valueType))
    }
}

private let repoURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)

private func readRepoFile(_ relativePath: String) throws -> String {
    try String(contentsOf: repoURL.appendingPathComponent(relativePath), encoding: .utf8)
}

private func uncommentedSwift(_ content: String) -> String {
    content
        .replacingOccurrences(of: #"/\*.*?\*/"#, with: "", options: .regularExpression)
        .replacingOccurrences(of: #"(?m)//.*$"#, with: "", options: .regularExpression)
}

private func expectContent(
    _ content: String,
    in relativePath: String,
    contains requiredTokens: [String] = [],
    forbids forbiddenTokens: [String] = []
) {
    let missing = requiredTokens.filter { !content.contains($0) }
    let forbidden = forbiddenTokens.filter { content.contains($0) }
    #expect(missing.isEmpty, Comment(rawValue: "\(relativePath) missing tokens: \(missing.joined(separator: ", "))"))
    #expect(forbidden.isEmpty, Comment(rawValue: "\(relativePath) contains forbidden tokens: \(forbidden.joined(separator: ", "))"))
}
