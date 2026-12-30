import Foundation
import Testing
@testable import SpoonjoyCore

@Suite("Ingredient text parser")
struct IngredientTextParserTests {
    private func parsed(_ line: String) -> ParsedIngredientLine? {
        IngredientTextParser.parseLine(line)
    }

    @Test("pasted block becomes one row per line")
    func pastedBlockBecomesRows() {
        let rows = IngredientTextParser.parse("2 cups rice\n3 large eggs\n\n  \n1 tbsp soy sauce\r\n")
        #expect(rows == [
            ParsedIngredientLine(quantity: 2, unit: "cup", name: "rice", hadExplicitQuantity: true),
            ParsedIngredientLine(quantity: 3, unit: "large", name: "eggs", hadExplicitQuantity: true),
            ParsedIngredientLine(quantity: 1, unit: "tbsp", name: "soy sauce", hadExplicitQuantity: true),
        ])
        #expect(IngredientTextParser.parse("   \n").isEmpty)
    }

    @Test("fractions, mixed numbers, unicode fractions and decimals")
    func quantities() {
        #expect(parsed("1/2 cup milk")?.quantity == 0.5)
        #expect(parsed("3/4 cup milk")?.quantity == 0.75)
        #expect(parsed("1 1/2 cups flour")?.quantity == 1.5)
        #expect(parsed("1½ cups flour")?.quantity == 1.5)
        #expect(parsed("1 ½ cups flour")?.quantity == 1.5)
        #expect(parsed("½ tsp salt")?.quantity == 0.5)
        #expect(parsed("¼ tsp salt")?.quantity == 0.25)
        #expect(parsed("2.5 lb potatoes")?.quantity == 2.5)
        #expect(parsed("4/2 cup milk")?.quantity == 2)
        #expect(parsed("1/0 cup milk")?.hadExplicitQuantity == false)
        #expect(parsed("1.2.3 cup milk")?.hadExplicitQuantity == false)
        #expect(parsed("2 1 cup milk")?.quantity == 2)
    }

    @Test("ranges use the lower number")
    func ranges() {
        #expect(parsed("2-3 cups rice")?.quantity == 2)
        #expect(parsed("2 – 3 cups rice")?.quantity == 2)
        #expect(parsed("2 to 3 cups rice")?.quantity == 2)
        #expect(parsed("2 to 3 cups rice")?.unit == "cup")
        #expect(parsed("2 - cups rice")?.name == "- cups rice")
    }

    @Test("approximate words, bullets and checkbox-free markers are ignored")
    func noise() {
        #expect(parsed("about 2 cups rice")?.quantity == 2)
        #expect(parsed("Approximately about 2 cups rice")?.name == "rice")
        #expect(parsed("approx. 2 cups rice")?.quantity == 2)
        #expect(parsed("~2 cups rice")?.quantity == 2)
        #expect(parsed("- 2 cups rice")?.name == "rice")
        #expect(parsed("• 2 cups rice")?.name == "rice")
        #expect(parsed("* - 2 cups rice")?.name == "rice")
        #expect(parsed("-rice")?.name == "-rice")
    }

    @Test("units normalize to singular standard forms")
    func units() {
        let cases: [(String, String)] = [
            ("1 cups a", "cup"), ("1 Tablespoons a", "tbsp"), ("1 tbsp. a", "tbsp"), ("1 teaspoon a", "tsp"),
            ("1 ounces a", "oz"), ("1 lbs a", "lb"), ("1 pounds a", "lb"), ("1 grams a", "g"),
            ("1 kilograms a", "kg"), ("1 millilitres a", "ml"), ("1 liters a", "l"), ("1 cloves a", "clove"),
            ("1 pinches a", "pinch"), ("1 dashes a", "dash"), ("1 cans a", "can"), ("1 slices a", "slice"),
            ("1 pieces a", "piece"), ("1 sticks a", "stick"), ("1 bunches a", "bunch"), ("1 sprigs a", "sprig"),
            ("1 heads a", "head"), ("1 pkg a", "package"), ("1 Small a", "small"), ("1 medium a", "medium"), ("1 large a", "large"),
        ]
        for (line, unit) in cases {
            #expect(parsed(line)?.unit == unit, "\(line)")
        }
    }

    // Web's "reads every unit in the unit table" (test/lib/ingredient-text-parser.test.ts), case for case.
    @Test("every name in the unit table is read, and written in a form the table reads back", arguments: UnitConversion.unitNames.sorted { $0.key < $1.key })
    func everyUnitName(name: String, slug: String) throws {
        let unit = try #require(IngredientTextParser.measuredUnitWritten[slug])
        #expect(UnitConversion.resolveUnit(unit)?.slug == slug)
        func line(_ quantity: Double, _ name: String) -> ParsedIngredientLine {
            ParsedIngredientLine(quantity: quantity, unit: unit, name: name, hadExplicitQuantity: true)
        }
        #expect(parsed("2 \(name) chicken stock") == line(2, "chicken stock"))
        #expect(parsed("1 1/2 \(name) of milk") == line(1.5, "milk"))
        #expect(parsed("½ \(name.uppercased()) flour, sifted") == line(0.5, "flour, sifted"))
        #expect(parsed("- about 3 \(name). water") == line(3, "water"))
    }

    @Test("the lines cooks write", arguments: [
        ("1 quart chicken stock", 1.0, "qt", "chicken stock"), ("8 fl. oz. cream", 8, "fl oz", "cream"),
        ("1 UK pint ale", 1, "imperial pint", "ale"), ("500 mg saffron", 500, "mg", "saffron"),
        ("1 kilo potatoes", 1, "kg", "potatoes"), ("2 T butter", 2, "tbsp", "butter"), ("2 t butter", 2, "whole", "t butter"),
    ])
    func linesCooksWrite(line: String, quantity: Double, unit: String, name: String) {
        #expect(parsed(line) == ParsedIngredientLine(quantity: quantity, unit: unit, name: name, hadExplicitQuantity: true))
    }

    @Test("countable items use whole, and of after a unit is dropped")
    func countableAndOf() {
        #expect(parsed("2 eggs") == ParsedIngredientLine(quantity: 2, unit: "whole", name: "eggs", hadExplicitQuantity: true))
        #expect(parsed("3 cloves of garlic") == ParsedIngredientLine(quantity: 3, unit: "clove", name: "garlic", hadExplicitQuantity: true))
        #expect(parsed("pinch of salt") == ParsedIngredientLine(quantity: 1, unit: "pinch", name: "salt", hadExplicitQuantity: false))
        #expect(parsed("2 cups Of rice")?.name == "rice")
        #expect(parsed("3 large eggs") == ParsedIngredientLine(quantity: 3, unit: "large", name: "eggs", hadExplicitQuantity: true))
        #expect(parsed("salt") == ParsedIngredientLine(quantity: 1, unit: "whole", name: "salt", hadExplicitQuantity: false))
    }

    // The next three are web's "whole" cases (test/lib/ingredient-text-parser.test.ts), case for case.
    @Test("saves whole once when the line already counts with it", arguments: [
        ("6 whole granny smith apples", 6.0, "whole", "granny smith apples"), ("1 whole egg", 1, "whole", "egg"),
        ("1 Whole chicken, about 4 lb", 1, "whole", "chicken, about 4 lb"), ("2-3 whole, peeled shallots", 2, "whole", "peeled shallots"),
        ("½ whole nutmeg", 0.5, "whole", "nutmeg"),
        // A unit after "whole" is still the unit.
        ("1 whole head of garlic", 1, "head", "garlic"), ("3 whole large eggs", 3, "large", "eggs"),
        ("2 whole cloves garlic", 2, "clove", "garlic"), ("2 whole cloves of garlic, crushed", 2, "clove", "garlic, crushed"),
    ])
    func countingWhole(line: String, quantity: Double, unit: String, name: String) {
        #expect(parsed(line) == ParsedIngredientLine(quantity: quantity, unit: unit, name: name, hadExplicitQuantity: true))
    }

    @Test("keeps whole where it is part of the food, and a recipe says it once", arguments: [
        "whole wheat tortillas", "Whole Grains rolls", "whole bean coffee", "whole fat yogurts", "whole milk ricotta",
        "whole peeled tomato", "whole peeled San Marzano tomatoes", "whole cranberry sauce", "whole cloves", "whole cloves, crushed",
    ])
    func wholeInTheFood(food: String) throws {
        let read = try #require(parsed("5 \(food)"))
        #expect(read == ParsedIngredientLine(quantity: 5, unit: "whole", name: food, hadExplicitQuantity: true))
        let amount = RecipeQuantityFormatter.amountText(quantity: read.quantity, unit: read.unit)
        #expect(RecipeQuantityFormatter.ingredientLine(amount: amount, unit: read.unit, name: read.name) == "5 \(food)")
    }

    @Test("keeps whole after another unit, and where no amount makes it a count")
    func wholeThatDoesNotCount() {
        #expect(parsed("1 cup whole milk") == ParsedIngredientLine(quantity: 1, unit: "cup", name: "whole milk", hadExplicitQuantity: true))
        #expect(parsed("1 tsp whole peppercorns") == ParsedIngredientLine(quantity: 1, unit: "tsp", name: "whole peppercorns", hadExplicitQuantity: true))
        #expect(parsed("whole peppercorns") == ParsedIngredientLine(quantity: 1, unit: "whole", name: "whole peppercorns", hadExplicitQuantity: false))
        #expect(parsed("2 whole") == nil)
    }

    @Test("prep notes and modifiers stay with the name")
    func prepNotes() {
        #expect(parsed("1 cup flour, sifted")?.name == "flour, sifted")
        #expect(parsed("2 tbsp extra virgin olive oil")?.name == "extra virgin olive oil")
    }

    @Test("lines without a name return nil")
    func emptyNames() {
        #expect(parsed("") == nil)
        #expect(parsed("   ") == nil)
        #expect(parsed("2 cups") == nil)
        #expect(parsed("2") == nil)
        #expect(parsed("- ") == nil)
    }

    @Test("draft rows build from parsed lines and fill from a typed line")
    func draftRows() {
        let line = ParsedIngredientLine(quantity: 2, unit: "cup", name: "rice", hadExplicitQuantity: true)
        let built = RecipeEditorIngredientDraft(id: "local_1", parsed: line)
        #expect(built == RecipeEditorIngredientDraft(id: "local_1", name: "rice", quantity: 2, unit: "cup"))

        var typed = RecipeEditorIngredientDraft(id: "local_2", name: "2 cups rice", quantity: 1, unit: nil)
        let typedApplied = typed.applyTypedLine()
        #expect(typedApplied)
        #expect(typed == RecipeEditorIngredientDraft(id: "local_2", name: "rice", quantity: 2, unit: "cup"))

        var plain = RecipeEditorIngredientDraft(id: "local_3", name: "rice", quantity: 1, unit: nil)
        let plainApplied = plain.applyTypedLine()
        #expect(!plainApplied)
        #expect(plain.name == "rice")
        var empty = RecipeEditorIngredientDraft(id: "local_4", name: "", quantity: 1, unit: nil)
        let emptyApplied = empty.applyTypedLine()
        #expect(!emptyApplied)
    }
}
