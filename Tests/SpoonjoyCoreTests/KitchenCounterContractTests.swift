import Foundation
import Testing
@testable import SpoonjoyCore

/// The Kitchen puts the recipe the web does On the counter, and lists the kitchen's other recipes in the web's order.
///
/// spoonjoy-v2 states the rule as scenarios in `test/fixtures/native-contracts/kitchen-counter.json` and runs them through
/// its kitchen page; `docs/source/spoonjoy-v2-kitchen-counter.json` is a copy of it, which
/// `scripts/check-v2-kitchen-counter.rb` holds to the v2 commit it was taken from in CI. Each scenario runs through the
/// kitchen layout as the app builds it: from a kitchen restored from the sync cache (a cold launch, and every sync,
/// restores the same way), after a live edit reorders the recipes in memory, and from the recipes in the contract's own
/// order. The app's Kitchen is always its signed-in owner's: a visitor meets a chef on their profile, which has no
/// counter, so the visitor scenarios are the web's alone.
@Suite("spoonjoy-v2 kitchen counter")
struct KitchenCounterContractTests {
    struct Contract: Decodable {
        let now: String
        let scenarios: [Scenario]
    }

    struct Scenario: Decodable, Sendable, CustomTestStringConvertible {
        struct Dish: Decodable, Sendable {
            let id: String
            let createdAt: String
            let updatedAt: String
        }

        struct Cook: Decodable, Sendable {
            let recipe: String
            let touchedAt: String
            let finished: Bool
        }

        struct Expected: Decodable, Sendable {
            let order: [String]
            let counter: String?
            let index: [String]
        }

        let name: String
        let viewer: String
        let recipes: [Dish]
        let cooks: [Cook]
        let expected: Expected

        var testDescription: String { name }
    }

    static let file = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("docs/source/spoonjoy-v2-kitchen-counter.json")

    static func contract() throws -> Contract {
        try JSONDecoder().decode(Contract.self, from: Data(contentsOf: file))
    }

    static let ownerScenarios = ((try? contract().scenarios) ?? []).filter { $0.viewer == "owner" }

    static let chef = ChefSummary(id: "chef_counter", username: "counter_cook")

    @Test("the copy decodes, with owner scenarios for the app to run")
    func copyDecodes() throws {
        let scenarios = try Self.contract().scenarios
        #expect(!Self.ownerScenarios.isEmpty)
        #expect(Self.ownerScenarios.count == scenarios.filter { $0.viewer == "owner" }.count)
    }

    @Test("the counter, the index and Cooking now match the web", arguments: ownerScenarios)
    func scenario(_ scenario: Scenario) throws {
        let contract = try Self.contract()
        let now = try #require(CookingNowBoard.date(contract.now))
        let recipes = scenario.recipes.map(Self.recipe)
        let progress = try Self.progress(scenario)
        let restored = try Self.restored(recipes: recipes, progress: progress, now: now)
        let expected = scenario.expected

        // The kitchen's own lead, before any cook counts: the first recipe in the web's order.
        let lead = expected.order.first.map { KitchenLeadObject.recipe(id: $0, title: $0) } ?? .recipe(id: "live-empty", title: "Spoonjoy")
        #expect(restored.kitchen.leadObject == lead, "the restored kitchen's lead")
        // Only the Kitchen takes the web's order: the app's recipe list, which other screens read, keeps its title order.
        #expect(restored.recipes.map(\.id) == recipes.map(\.id).sorted(), "the restored recipe list's own order")

        let layouts = [
            ("restored from the sync cache", Self.page(restored, now: now)),
            ("after a live edit reorders the recipes", Self.page(restored.copy(recipes: Array(restored.recipes.reversed())), now: now)),
            ("from the contract's own order", Self.page(recipes: recipes, progress: progress, now: now)),
        ]
        for (path, layout) in layouts {
            #expect(layout.leadRecipe?.id == expected.counter, "\(path): the recipe on the counter")
            #expect(layout.indexedRecipes.map(\.id) == expected.index, "\(path): the recipe index")
            #expect(!layout.cookingNow.map(\.recipeID).contains { $0 == expected.counter }, "\(path): Cooking now repeats the counter")
        }
    }

    /// The Kitchen as `KitchenView` and Ouro Reins lay it out, with this device's cooks as the Cooking now rows.
    static func page(_ content: NativeShellContentState, now: Date) -> KitchenPageLayout {
        page(recipes: content.recipes, progress: content.cookProgressByRecipeID, now: now)
    }

    static func page(recipes: [Recipe], progress: [String: CookModeProgress], now: Date) -> KitchenPageLayout {
        KitchenPageLayout(
            recipes: recipes,
            cookProgress: { progress[$0] },
            cookingNow: CookingNowBoard.board(
                server: [],
                serverFetchedAt: nil,
                local: CookingNowBoard.localEntries(progress: progress, recipes: recipes),
                recipes: recipes,
                now: now
            )
        )
    }

    /// The kitchen a launch restores: the scenario's recipes in the sync cache, and its cooks in the app's saved state.
    static func restored(recipes: [Recipe], progress: [String: CookModeProgress], now: Date) throws -> NativeShellContentState {
        let cacheSnapshot = try NativeDurableCacheSnapshot(
            schemaVersion: NativeDurableCacheSnapshot.currentSchemaVersion,
            accountID: chef.id,
            environment: .production,
            createdAt: now,
            records: [],
            dismissedIndicators: []
        )
        let syncSnapshot = NativeSyncSnapshot(
            accountID: chef.id,
            environment: .production,
            checkpoint: nil,
            queue: NativeMutationQueue(),
            cachedRecords: try recipes.map { recipe in
                NativeSyncCachedRecord(
                    kind: .recipe,
                    resourceID: recipe.id,
                    payload: try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(recipe)),
                    serverRevision: .updatedAt(recipe.updatedAt)
                )
            }
        )
        let appSnapshot = NativeAppSnapshot(
            schemaVersion: 1,
            accountID: chef.id,
            environment: .production,
            hasCompletedFirstRun: true,
            cookProgressByRecipeID: progress,
            shoppingList: nil,
            captureDraft: nil,
            pendingMutations: MutationQueue(),
            lastOpenedRoute: "kitchen",
            savedAt: NativeLiveAppStoreClock.isoString(now)
        )
        return NativeShellContentState.restored(
            cacheSnapshot: cacheSnapshot,
            syncSnapshot: syncSnapshot,
            appSnapshot: appSnapshot,
            authSessionState: .signedOut,
            configuration: .spoonjoyProduction,
            offlineIndicatorState: OfflineIndicatorState(display: .synced, dismissal: nil)
        )
    }

    static func recipe(_ dish: Scenario.Dish) -> Recipe {
        let url = URL(string: "https://spoonjoy.app/recipes/\(dish.id)")!
        return Recipe(
            id: dish.id,
            title: dish.id,
            description: nil,
            servings: nil,
            chef: chef,
            coverImageURL: nil,
            coverProvenanceLabel: nil,
            coverSourceType: nil,
            coverVariant: nil,
            href: "/recipes/\(dish.id)",
            canonicalURL: url,
            attribution: RecipeAttribution(creditText: "By counter_cook", canonicalURL: url, sourceURLRaw: nil, sourceHost: nil, sourceRecipe: nil),
            createdAt: dish.createdAt,
            updatedAt: dish.updatedAt,
            steps: [],
            cookbooks: []
        )
    }

    /// Each cook as this device keeps it: three steps, on the second with the first done, or all three done once finished.
    static func progress(_ scenario: Scenario) throws -> [String: CookModeProgress] {
        try Dictionary(uniqueKeysWithValues: scenario.cooks.map { cook in
            let steps = (1...3).map { "\(cook.recipe)-step-\($0)" }
            let progress = try CookingNowTests.progress(
                recipeID: cook.recipe,
                steps: steps,
                active: cook.finished ? 2 : 1,
                ingredients: [],
                checked: [],
                completed: cook.finished ? steps : [steps[0]],
                updatedAt: cook.touchedAt,
                startedAt: cook.touchedAt
            )
            return (cook.recipe, progress)
        })
    }
}
