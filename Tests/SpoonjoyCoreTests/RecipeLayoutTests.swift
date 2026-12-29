import Foundation
import Testing
@testable import SpoonjoyCore

/// The recipe page and cook mode show what the web's do for the same Print and layout choices.
///
/// `docs/source/spoonjoy-v2-recipe-layout.json` is what the web's own code wrote at the spoonjoy-v2 commit it names,
/// recorded by `scripts/record-v2-recipe-layout.mts`: its mise en place lists for its two full-length fixture recipes and
/// the cases of its `test/domains/cooking/recipe-page.test.tsx`, its judged amounts, and the parts each combination of
/// choices shows.
@Suite("Recipe layout, as the web lays it out")
struct RecipeLayoutTests {
    struct Recording: Decodable {
        struct Choice: Decodable {
            let name: String
            let label: String
            let on: Bool
        }

        struct Ingredient: Decodable {
            let quantity: Double?
            let unit: String
            let name: String
        }

        struct Step: Decodable {
            let ingredients: [Ingredient]
        }

        struct List: Decodable {
            let scale: Double
            let unitSystem: String
            let lines: [String]
        }

        struct Recipe: Decodable {
            let name: String
            let steps: [Step]
            let lists: [List]

            var ingredients: [MiseEnPlace.Ingredient] {
                steps.flatMap(\.ingredients).map { MiseEnPlace.Ingredient(quantity: $0.quantity, unit: $0.unit, name: $0.name) }
            }
        }

        struct Amount: Decodable {
            let unit: String?
            let name: String
            let amount: String
            let judged: String?
            let line: String
        }

        struct Parts: Decodable {
            struct Shown: Decodable {
                let stepAmounts: Bool
                let miseEnPlace: Bool
                let notes: Bool
                let largeText: Bool
                let ingredientsHidden: Bool
            }

            let view: [String: Bool]
            let hasIngredients: Bool
            let hasNotes: Bool
            let shown: Shown
        }

        let commit: String
        let choices: [Choice]
        let ingredientsHidden: String
        let maxNotes: Int
        let recipes: [Recipe]
        let amounts: [Amount]
        let parts: [Parts]
    }

    static let web: Recording = {
        let file = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("docs/source/spoonjoy-v2-recipe-layout.json")
        return try! JSONDecoder().decode(Recording.self, from: Data(contentsOf: file))
    }()

    static let chef = ChefSummary(id: "chef_me", username: "me")
    static let friend = ChefSummary(id: "chef_friend", username: "friend")

    /// The web's cook-view test recipe: a cup of rice in each of two steps.
    static let rice = recipe(steps: [
        RecipeStep(id: "s1", stepNum: 1, stepTitle: "Cook", description: "Cook it.", duration: nil, ingredients: [
            RecipeIngredient(id: "i1", name: "rice", quantity: 1, unit: "cup"),
        ]),
        RecipeStep(id: "s2", stepNum: 2, stepTitle: "Rest", description: "Rest it.", duration: nil, ingredients: [
            RecipeIngredient(id: "i2", name: "rice", quantity: 1, unit: "cup"),
        ]),
    ])
    static let bare = recipe(steps: [RecipeStep(id: "s1", stepNum: 1, stepTitle: nil, description: "Rest it.", duration: nil, ingredients: [])])

    static func recipe(steps: [RecipeStep]) -> Recipe {
        Recipe(
            id: "rice",
            title: "Garlic Rice",
            description: nil,
            servings: nil,
            chef: chef,
            coverImageURL: nil,
            coverProvenanceLabel: nil,
            coverSourceType: nil,
            coverVariant: nil,
            href: "/recipes/rice",
            canonicalURL: URL(string: "https://spoonjoy.app/recipes/rice")!,
            attribution: RecipeAttribution(creditText: "", canonicalURL: URL(string: "https://spoonjoy.app/recipes/rice")!, sourceURLRaw: nil, sourceHost: nil, sourceRecipe: nil),
            createdAt: "2026-06-01T00:00:00.000Z",
            updatedAt: "2026-06-01T00:00:00.000Z",
            steps: steps,
            cookbooks: []
        )
    }

    static func cook(_ id: String, by chef: ChefSummary = chef, at cookedAt: String?, nextTime: String?, createdAt: String = "2026-01-01T00:00:00.000Z") -> SpoonCookLogRow {
        SpoonCookLogRow(spoon: RecipeDetailRecentSpoon(
            id: id, chefID: chef.id, recipeID: "rice", cookedAt: cookedAt, photoURL: nil, note: nil, nextTime: nextTime,
            deletedAt: nil, createdAt: createdAt, updatedAt: createdAt, chef: chef
        ), currentChefID: Self.chef.id)
    }

    // MARK: The choices

    @Test func hasTheWebsFourChoicesInItsOrderWithItsNamesLabelsAndDefaults() {
        #expect(RecipeLayoutChoice.allCases.map(\.rawValue) == Self.web.choices.map(\.name))
        #expect(RecipeLayoutChoice.allCases.map(\.label) == Self.web.choices.map(\.label))
        #expect(RecipeLayoutChoice.allCases.map { RecipeLayout.standard[$0] } == Self.web.choices.map(\.on))
        #expect(RecipeLayoutChoice.allCases.map(\.id) == RecipeLayoutChoice.allCases.map(\.rawValue))
    }

    @Test(arguments: RecipeLayoutChoice.allCases)
    func changesOneChoiceAndLeavesTheOthers(_ choice: RecipeLayoutChoice) {
        var layout = RecipeLayout.standard
        layout[choice].toggle()
        for other in RecipeLayoutChoice.allCases {
            #expect(layout[other] == (other == choice ? !RecipeLayout.standard[other] : RecipeLayout.standard[other]))
        }
    }

    // MARK: Judged amounts

    @Test func writesAnAmountTheCookJudgesWithoutANumberAsTheWebDoes() {
        #expect(Self.web.amounts.count > 100)
        for expected in Self.web.amounts {
            let label = Comment(rawValue: "\(expected.unit ?? "no unit") of \(expected.name)")
            #expect(RecipeQuantityFormatter.judgedAmount(unit: expected.unit, name: expected.name) == expected.judged, label)
            let amount = RecipeQuantityFormatter.amountText(quantity: 1, unit: expected.unit)
            #expect(amount == expected.amount, label)
            #expect(RecipeQuantityFormatter.ingredientLine(amount: amount, unit: expected.unit, name: expected.name) == expected.line, label)
        }
        #expect(RecipeQuantityFormatter.ingredientLine(amount: "", unit: nil, name: "rice") == "rice")
    }

    /// The web's `formatScaledAmount`, beside an ingredient's name in a step.
    @Test func theRecipePageAndCookModeWriteAJudgedAmountWithoutANumberAtAnyScale() {
        let judged = RecipeIngredient(id: "salt", name: "salt", quantity: 1, unit: "to taste")
        let named = RecipeIngredient(id: "oil", name: "olive oil, as needed", quantity: 1, unit: nil)
        let measured = RecipeIngredient(id: "rice", name: "rice", quantity: 1, unit: "cup")
        let rows = [judged, named, measured].map(RecipeDetailIngredientRow.init(ingredient:))
        #expect(rows.map { $0.quantityText(scaleFactor: 2) } == ["to taste", "", "2 cups"])
        #expect(rows.map { $0.quantityText(scaleFactor: 2, unitSystem: .metric) } == ["to taste", "", "475 ml"])

        let recipe = Self.recipe(steps: [RecipeStep(id: "s1", stepNum: 1, stepTitle: nil, description: "Season.", duration: nil, ingredients: [judged, named, measured])])
        let progress = CookModeProgress.starting(recipe: recipe, startedAt: "2026-06-01T00:00:00.000Z").settingScaleFactor(2, updatedAt: "2026-06-01T00:00:00.000Z")
        #expect(CookModeViewModel(recipe: recipe, progress: progress).ingredientChecklistRows.map(\.quantityText) == ["to taste", "", "2 cups"])
    }

    // MARK: Mise en place

    @Test func listsEverythingToGetOutLineForLineAsTheWebDoes() throws {
        #expect(Self.web.recipes.count == 7)
        for recipe in Self.web.recipes {
            #expect(recipe.lists.count == 20)
            for list in recipe.lists {
                let lines = MiseEnPlace.lines(recipe.ingredients, scaleFactor: list.scale, unitSystem: try #require(UnitSystem(rawValue: list.unitSystem)))
                #expect(lines == list.lines, "\(recipe.name) at \(list.scale) in \(list.unitSystem)")
            }
        }
    }

    /// The recording holds the cases the web's own tests name, so a recording that went wrong can't pass unseen.
    @Test func theRecordingSaysWhatTheWebsTestsSay() throws {
        func lines(_ recipe: Int, _ scale: Double, _ system: String) throws -> [String] {
            try #require(Self.web.recipes[recipe].lists.first { $0.scale == scale && $0.unitSystem == system }).lines
        }
        #expect(Self.web.commit.count == 40)
        #expect(try Set(lines(0, 1, "original")).isSuperset(of: ["115 g butter", "1150 ml whole milk", "2 bay leaves"]))
        #expect(try lines(1, 1, "original").contains("1 lime"))
        #expect(try lines(1, 2, "metric").first == "600 g basmati rice")
        #expect(try lines(1, 2, "metric").contains("60 ml vegetable oil"))
        #expect(try lines(2, 1, "original") == ["2 cups Flour", "100 g flour", "salt"])
        #expect(try lines(3, 1, "original") == ["salt, to taste", "pepper, to taste", "parmesan cheese, to taste", "50 g parmesan cheese", "olive oil, as needed"])
        #expect(try lines(3, 2, "us")[3] == "3 ½ oz parmesan cheese")
        #expect(try lines(4, 1, "original") == ["1 tsp salt", "salt, to taste"])
        #expect(try lines(6, 0.5, "original").first == "⅝ cup flour")
    }

    // MARK: What each combination shows

    @Test func showsTheWebsPartsForEveryCombination() {
        #expect(Self.web.parts.count == 64)
        for expected in Self.web.parts {
            var layout = RecipeLayout.standard
            for choice in RecipeLayoutChoice.allCases { layout[choice] = expected.view[choice.rawValue]! }
            let page = RecipeLayoutParts(
                recipe: expected.hasIngredients ? Self.rice : Self.bare,
                layout: layout,
                nextTimeNotes: expected.hasNotes ? ["Less salt."] : []
            )
            let label = Comment(rawValue: "\(expected.view), ingredients \(expected.hasIngredients), notes \(expected.hasNotes)")
            #expect(page.miseEnPlace == (expected.shown.miseEnPlace ? ["2 cups rice"] : []), label)
            #expect(page.stepAmounts == expected.shown.stepAmounts, label)
            #expect(page.nextTimeNotes == (expected.shown.notes ? ["Less salt."] : []), label)
            #expect(page.largeText == expected.shown.largeText, label)
            #expect(page.ingredientsHidden == expected.shown.ingredientsHidden, label)

            // Cook mode, by the two rules in the web's `RecipeCookView`: notes on the first step only, and the list
            // there too, or on every step when the steps list no amounts.
            #expect(page.onCookStep(0) == page, label)
            let later = page.onCookStep(1)
            #expect(later.miseEnPlace == (expected.shown.miseEnPlace && !expected.shown.stepAmounts ? ["2 cups rice"] : []), label)
            #expect(later.nextTimeNotes.isEmpty, label)
            #expect(later.stepAmounts == expected.shown.stepAmounts, label)
            #expect(later.largeText == expected.shown.largeText, label)
            #expect(later.ingredientsHidden == expected.shown.ingredientsHidden, label)
        }
        #expect(RecipeLayoutParts.ingredientsHiddenMessage == Self.web.ingredientsHidden)
    }

    /// "lists everything to get out above the steps, scaled and combined, and the newest notes after them".
    @Test func scalesTheListAndKeepsTheThreeNewestNotes() {
        let page = RecipeLayoutParts(recipe: Self.rice, layout: .standard, nextTimeNotes: ["d", "c", "c", "a"], scaleFactor: 2, unitSystem: .original)
        #expect(page.miseEnPlace == ["4 cups rice"])
        #expect(page.nextTimeNotes == ["d", "c", "c"])
        #expect(page.nextTimeNotes.count == Self.web.maxNotes)
        #expect(RecipeLayoutParts(recipe: Self.rice, layout: .standard, nextTimeNotes: [], unitSystem: .metric).miseEnPlace == ["475 ml rice"])
    }

    /// "shows mise en place and notes on cook mode's first step, then only each step's own amounts".
    @Test func cookModeOpensOnTheListAndTheNotesThenShowsEachStepsOwn() {
        let page = RecipeLayoutParts(recipe: Self.rice, layout: .standard, nextTimeNotes: ["Less salt."])
        #expect(page.onCookStep(0) == page)
        let second = page.onCookStep(1)
        #expect(second.miseEnPlace.isEmpty)
        #expect(second.nextTimeNotes.isEmpty)
        #expect(second.stepAmounts)
        #expect(!second.ingredientsHidden)
    }

    /// "keeps mise en place on every cook mode step when the steps list no amounts".
    @Test func cookModeKeepsTheListOnEveryStepWhenTheStepsListNoAmounts() {
        var layout = RecipeLayout.standard
        layout.stepAmounts = false
        layout.largeText = true
        let second = RecipeLayoutParts(recipe: Self.rice, layout: layout, nextTimeNotes: ["Less salt."]).onCookStep(1)
        #expect(second.miseEnPlace == ["2 cups rice"])
        #expect(second.nextTimeNotes.isEmpty)
        #expect(!second.stepAmounts)
        #expect(second.largeText)
    }

    /// "says the ingredients are hidden when the layout lists them nowhere, and brings them back".
    @Test func saysTheIngredientsAreHiddenOnThePageAndEveryStepAndBringsThemBack() {
        let layout = RecipeLayout(miseEnPlace: false, stepAmounts: false, notes: false, largeText: true)
        let page = RecipeLayoutParts(recipe: Self.rice, layout: layout, nextTimeNotes: [])
        #expect(page.ingredientsHidden)
        #expect(page.onCookStep(0).ingredientsHidden)
        #expect(page.onCookStep(1).ingredientsHidden)
        #expect(layout.showingIngredients == RecipeLayout(miseEnPlace: true, stepAmounts: true, notes: false, largeText: true))
    }

    // MARK: Notes

    /// The web's notes: from the reader's own cooks, newest first, blank ones left out.
    @Test func takesTheNotesFromTheReadersOwnCooksNewestFirst() {
        let cooks = [
            Self.cook("old", at: "2026-02-01T00:00:00.000Z", nextTime: "Less salt."),
            Self.cook("friend", by: Self.friend, at: "2026-05-01T00:00:00.000Z", nextTime: "Not mine."),
            Self.cook("undated", at: nil, nextTime: "Undated.", createdAt: "2026-03-01T00:00:00.000Z"),
            Self.cook("new", at: "2026-04-01T00:00:00.000Z", nextTime: "  More lime. "),
            Self.cook("same-a", at: "2026-01-02T00:00:00.000Z", nextTime: "A"),
            Self.cook("same-b", at: "2026-01-02T00:00:00.000Z", nextTime: "B"),
            Self.cook("blank", at: "2026-06-01T00:00:00.000Z", nextTime: "  "),
            Self.cook("none", at: "2026-06-02T00:00:00.000Z", nextTime: nil),
        ]
        #expect(RecipeLayoutParts.nextTimeNotes(from: cooks) == ["More lime.", "Undated.", "Less salt.", "B", "A"])
    }
}
