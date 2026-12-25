import Foundation
import Testing
@testable import SpoonjoyCore

@Suite("Shopping recipe sources")
struct ShoppingRecipeSourcesTests {
    private static func item(_ id: String, _ name: String, checked: Bool = false, deleted: Bool = false, sortIndex: Int = 0) throws -> ShoppingListItem {
        let json: [String: Any] = [
            "id": id,
            "name": name,
            "quantity": 1,
            "unit": NSNull(),
            "checked": checked,
            "checkedAt": checked ? "2026-09-20T18:05:00.000Z" : NSNull(),
            "deletedAt": deleted ? "2026-09-20T18:06:00.000Z" : NSNull(),
            "categoryKey": "from-recipe",
            "iconKey": NSNull(),
            "sortIndex": sortIndex,
            "updatedAt": "2026-09-20T18:00:00.000Z"
        ]
        return try JSONDecoder().decode(ShoppingListItem.self, from: JSONSerialization.data(withJSONObject: json))
    }

    private static func recipes() throws -> [Recipe] {
        try RecipeFixtureCatalog.decodeFromBundle().recipes
    }

    @Test("names match regardless of case, accents, punctuation, spacing and simple plurals")
    func normalization() {
        #expect(ShoppingRecipeSources.normalizedName("  Lemons ") == "lemon")
        #expect(ShoppingRecipeSources.normalizedName("Crème Fraîche") == "creme fraiche")
        #expect(ShoppingRecipeSources.normalizedName("Parmigiano-Reggiano, grated") == "parmigiano reggiano grated")
        #expect(ShoppingRecipeSources.normalizedName("cherry   tomatoes") == "cherry tomato")
        #expect(ShoppingRecipeSources.normalizedName("berries") == "berry")
        #expect(ShoppingRecipeSources.normalizedName("glass") == "glass")
        #expect(ShoppingRecipeSources.normalizedName("gas") == "gas")
        #expect(ShoppingRecipeSources.normalizedName("!!") == "")
    }

    @Test("the list and its recipes part at the fold, so it never runs through the amounts")
    func partsAtTheFold() throws {
        // The Duo open wide (#492): 951 x 669 points, folding down the middle.
        let fold = SpreadDivision(minX: 463.5, width: 24)
        let open = ShoppingRecipeSources.layout(width: 951, height: 669, division: fold)
        #expect(open.gutter == SpreadColumn(minX: 463.5, width: 24))
        #expect(open.leadingPage?.maxX == 463.5)
        #expect(open.trailingPage?.minX == 487.5)
        // Too little room on one side of the fold for a page: the list alone, not a split beside the fold.
        #expect(ShoppingRecipeSources.layout(width: 760, height: 669, division: SpreadDivision(minX: 272, width: 24)) == .singlePage)
    }

    @Test("with no fold the list keeps the wider side, and a narrow window shows the list alone")
    func partsWithoutAFold() {
        let wide = ShoppingRecipeSources.layout(width: 1032, height: 1376, division: nil)
        #expect(wide.leadingPage?.width == 672)
        #expect(wide.trailingPage?.width == 360)
        #expect(ShoppingRecipeSources.layout(width: 740, height: 1000, division: nil).trailingPage?.width == 296)
        #expect(ShoppingRecipeSources.layout(width: 739, height: 1000, division: nil) == .singlePage)
    }

    @Test("Add from recipe lists the cook's recipes by title, narrowed to what they type")
    func matching() throws {
        let recipes = try Self.recipes()
        let all = ShoppingRecipeSources.matching("  ", in: recipes.reversed())
        #expect(all.count == recipes.count)
        #expect(all.map(\.title) == all.map(\.title).sorted { $0.localizedStandardCompare($1) == .orderedAscending })
        let title = try #require(all.first?.title)
        #expect(ShoppingRecipeSources.matching(title.uppercased(), in: recipes).contains { $0.title == title })
        #expect(ShoppingRecipeSources.matching("no such recipe", in: recipes).isEmpty)
    }

    @Test("finds the recipes the list's items came from, most items first")
    func findsSources() throws {
        let items = [
            try Self.item("a", "lemons"),
            try Self.item("b", "Spaghetti", sortIndex: 1),
            try Self.item("c", "parmesan", checked: true, sortIndex: 2),
            try Self.item("d", "tomatoes", sortIndex: 3),
            try Self.item("e", "paper towels", sortIndex: 4),
            try Self.item("f", "garlic", deleted: true, sortIndex: 5)
        ]
        let sources = ShoppingRecipeSources.sources(for: items, recipes: try Self.recipes())
        #expect(sources.map(\.id) == ["recipe_lemon_pantry_pasta", "recipe_tomato_toast"])

        let pasta = sources[0]
        #expect(pasta.title == "Lemon Pantry Pasta")
        #expect(pasta.matchedItemIDs == ["a", "b", "c"])
        #expect(pasta.remainingItemIDs == ["a", "b"])
        #expect(pasta.ingredientCount == 6)
        #expect(pasta.summary == "2 to buy · 1 in the basket")

        let toast = sources[1]
        #expect(toast.matchedItemIDs == ["d"])
        #expect(toast.summary == "1 to buy")
    }

    @Test("a recipe whose items are all in the basket says so")
    func allInBasket() throws {
        let sources = ShoppingRecipeSources.sources(for: [try Self.item("c", "parmesan", checked: true)], recipes: try Self.recipes())
        #expect(sources.map(\.id) == ["recipe_lemon_pantry_pasta"])
        #expect(sources[0].summary == "All in the basket")
    }

    @Test("ties keep recipes in title order, and nothing matches when the list has nothing from a recipe")
    func tiesAndEmpty() throws {
        let tie = ShoppingRecipeSources.sources(for: [try Self.item("t", "tomato"), try Self.item("l", "lemon")], recipes: try Self.recipes())
        #expect(tie.map(\.title) == ["Lemon Pantry Pasta", "Tomato Toast"])
        #expect(ShoppingRecipeSources.sources(for: [try Self.item("x", "paper towels")], recipes: try Self.recipes()).isEmpty)
        #expect(ShoppingRecipeSources.sources(for: [], recipes: try Self.recipes()).isEmpty)
    }

    @Test("an item can belong to more than one recipe")
    func sharedItem() throws {
        let recipes = try Self.recipes()
        let sources = ShoppingRecipeSources.sources(for: [try Self.item("s", "kosher salt")], recipes: recipes)
        #expect(sources.map(\.id) == ["recipe_lemon_pantry_pasta"])
        #expect(ShoppingRecipeSources.recipeTitles(forItemID: "s", in: sources) == ["Lemon Pantry Pasta"])
        #expect(ShoppingRecipeSources.recipeTitles(forItemID: "missing", in: sources).isEmpty)
    }
}
