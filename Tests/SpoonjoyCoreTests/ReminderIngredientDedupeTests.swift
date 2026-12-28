import Foundation
import Testing
@testable import SpoonjoyCore

@Suite("Reminder ingredient name keys")
struct ReminderIngredientKeyTests {
    @Test("plural, case, and spacing variants share one key", arguments: [
        ("Eggs", "egg"), ("egg", "egg"), ("  EGGS  ", "egg"),
        ("tomatoes", "tomato"), ("Tomato", "tomato"), ("potatoes", "potato"), ("mangoes", "mango"),
        ("cherries", "cherry"), ("berries", "berry"), ("blueberries", "blueberry"),
        ("peaches", "peach"), ("radishes", "radish"), ("sandwiches", "sandwich"),
        ("leaves", "leaf"), ("loaves", "loaf"), ("halves", "half"),
        ("cloves", "clove"), ("olives", "olive"), ("chives", "chive"), ("cheeses", "cheese"),
        ("chicken   thighs", "chicken thigh"), ("Chicken Thigh", "chicken thigh"),
        ("green onions", "green onion"), ("scallions", "green onion"), ("spring onions", "green onion"),
        ("asparagus", "asparagus"), ("hummus", "hummus"), ("couscous", "couscous"),
        ("molasses", "molasses"), ("swiss", "swiss"), ("watercress", "watercress"), ("lemongrass", "lemongrass"),
        ("chilies", "chili"), ("chiles", "chile"), ("jalapeños", "jalapeno"), ("Jalapeño", "jalapeno"),
        ("aubergine", "eggplant"), ("courgettes", "zucchini"), ("garbanzo beans", "chickpea"),
        ("cookies", "cookie"), ("pies", "pie"), ("brownies", "brownie"),
        ("large eggs", "egg"), ("fresh basil", "basil"), ("ripe tomatoes", "tomato"),
        ("onion, diced", "onion"), ("garlic cloves (minced)", "garlic clove"), ("flour; sifted", "flour"),
        ("extra-virgin olive oil", "extra virgin olive oil"), ("half-and-half", "half and half"),
        ("salt & pepper", "salt and pepper"), ("Crème fraîche", "creme fraiche"),
        ("peas", "pea"), ("oats", "oat"), ("lentils", "lentil"), ("bananas", "banana"),
        ("salt to taste", "salt"), ("Salt, to taste", "salt"), ("salt (to taste)", "salt"), ("to taste", "to taste"),
        ("Salt (kosher (Diamond)", "salt"), ("tomatoes (2 (14 oz can + 1 cup)", "tomato"), ("(fresh basil", "basil"),
        ("gas", "gas"), ("a", "a"), ("", ""), ("   ", "")
    ])
    func keys(raw: String, expected: String) {
        #expect(ReminderIngredientText.key(for: raw) == expected)
    }
}

@Suite("Reminder quantity parsing")
struct ReminderQuantityParsingTests {
    struct Case: Sendable {
        let text: String
        let value: Double?
        let unit: String?
        let name: String
    }

    static let cases: [Case] = [
        Case(text: "2 cups flour", value: 2, unit: "cup", name: "flour"),
        Case(text: "2 cups of flour", value: 2, unit: "cup", name: "flour"),
        Case(text: "1 1/2 cups sugar", value: 1.5, unit: "cup", name: "sugar"),
        Case(text: "1/2 tsp salt", value: 0.5, unit: "tsp", name: "salt"),
        Case(text: "½ cup milk", value: 0.5, unit: "cup", name: "milk"),
        Case(text: "1½ lb beef", value: 1.5, unit: "lb", name: "beef"),
        Case(text: "1.5 kg potatoes", value: 1.5, unit: "kg", name: "potatoes"),
        Case(text: "2-3 cloves garlic", value: 3, unit: "clove", name: "garlic"),
        Case(text: "12 eggs", value: 12, unit: nil, name: "eggs"),
        Case(text: "3x eggs", value: 3, unit: nil, name: "eggs"),
        Case(text: "2 Tbsp. olive oil", value: 2, unit: "tbsp", name: "olive oil"),
        Case(text: "2 tablespoons butter", value: 2, unit: "tbsp", name: "butter"),
        Case(text: "3 teaspoons sugar", value: 3, unit: "tsp", name: "sugar"),
        Case(text: "8 oz cream cheese", value: 8, unit: "oz", name: "cream cheese"),
        Case(text: "2 pounds chicken", value: 2, unit: "lb", name: "chicken"),
        Case(text: "2 lbs chicken", value: 2, unit: "lb", name: "chicken"),
        Case(text: "500 g pasta", value: 500, unit: "g", name: "pasta"),
        Case(text: "500g pasta", value: 500, unit: "g", name: "pasta"),
        Case(text: "250 ml cream", value: 250, unit: "ml", name: "cream"),
        Case(text: "1 can tomatoes", value: 1, unit: "can", name: "tomatoes"),
        Case(text: "2 cans black beans", value: 2, unit: "can", name: "black beans"),
        Case(text: "1 bunch cilantro", value: 1, unit: "bunch", name: "cilantro"),
        Case(text: "1 pinch salt", value: 1, unit: "pinch", name: "salt"),
        Case(text: "1 gallon milk", value: 1, unit: "gal", name: "milk"),
        Case(text: "1 liter water", value: 1, unit: "l", name: "water"),
        Case(text: "flour", value: nil, unit: nil, name: "flour"),
        Case(text: "Flour (2 cups)", value: 2, unit: "cup", name: "Flour"),
        Case(text: "Eggs (12)", value: 12, unit: nil, name: "Eggs"),
        Case(text: "Eggs x2", value: 2, unit: nil, name: "Eggs"),
        Case(text: "Flour - 2 cups", value: 2, unit: "cup", name: "Flour"),
        Case(text: "Flour — 2 cups", value: 2, unit: "cup", name: "Flour"),
        Case(text: "Salt (to taste)", value: nil, unit: "to taste", name: "Salt"),
        Case(text: "Salt (1 to taste)", value: nil, unit: "to taste", name: "Salt"),
        Case(text: "Salt (2 to tastes)", value: nil, unit: "to taste", name: "Salt"),
        Case(text: "Parsley (Optional)", value: nil, unit: "optional", name: "Parsley"),
        Case(text: "salt, to taste", value: nil, unit: nil, name: "salt, to taste"),
        Case(text: "Tomatoes (the ripe ones)", value: nil, unit: nil, name: "Tomatoes (the ripe ones)"),
        Case(text: "Ginger (1 1-inch piece)", value: 1, unit: "1-inch piece", name: "Ginger"),
        Case(text: "Butter (2-3 tbsp + 1 stick)", value: nil, unit: nil, name: "Butter (2-3 tbsp + 1 stick)"),
        Case(text: "Milk (1 jug, organic)", value: nil, unit: nil, name: "Milk (1 jug, organic)"),
        Case(text: "Milk (1 Oatly + 2 Lidl)", value: nil, unit: nil, name: "Milk (1 Oatly + 2 Lidl)"),
        Case(text: "2", value: 2, unit: nil, name: ""),
        Case(text: "2 cups", value: 2, unit: "cup", name: ""),
        Case(text: "", value: nil, unit: nil, name: "")
    ]

    @Test("leading and trailing quantities split from the name", arguments: cases)
    func parse(testCase: Case) {
        let parsed = ReminderIngredientText.parse(testCase.text)
        #expect(parsed.quantities.first?.value == testCase.value, "value for \(testCase.text)")
        #expect(parsed.quantities.first?.unit == testCase.unit, "unit for \(testCase.text)")
        #expect(parsed.name == testCase.name, "name for \(testCase.text)")
    }

    @Test("a title with several amounts splits into each of them and the name", arguments: [
        "Butter (2 tbsp + 1 stick)", "Butter (2 tbsp + 1 stick) (2 tbsp + 1 stick)", "Butter (1 tbsp + 1 stick) (4 tbsp + 2 sticks) (2 tbsp + 1 stick)"
    ])
    func parseSeveral(text: String) {
        let parsed = ReminderIngredientText.parse(text)
        #expect(parsed.name == "Butter")
        #expect(parsed.quantities == [ReminderQuantity(value: 2, unit: "tbsp"), ReminderQuantity(value: 1, unit: "stick")])
    }

    @Test("a bracket someone wrote themselves stays in the name, before several amounts from Spoonjoy")
    func parseSeveralAfterOwnBracket() {
        let parsed = ReminderIngredientText.parse("Butter (salted) (2 tbsp + 1 stick)")
        #expect(parsed.name == "Butter (salted)")
        #expect(parsed.quantities == [ReminderQuantity(value: 2, unit: "tbsp"), ReminderQuantity(value: 1, unit: "stick")])
    }

    @Test("a typed amount in a bracket is read with a capital or the unit spelled out", arguments: ["Flour (2 Cups)", "Flour (2 tablespoons)"])
    func parseTypedBracket(title: String) {
        let parsed = ReminderIngredientText.parse(title)
        #expect(parsed.name == "Flour")
        #expect(parsed.quantities == [ReminderQuantity(value: 2, unit: title.contains("Cups") ? "cup" : "tbsp")])
    }

    @Test("an amount the cook judges is its words, with no number", arguments: [
        "to taste", " To Taste. ", "to-taste", "to tastes", "as needed", "for garnish", "for garnishes", "optional"
    ])
    func judgedAmounts(unit: String) {
        let quantity = ReminderQuantity(value: 2, unit: unit)
        #expect(quantity.value == nil)
        #expect(quantity == ReminderQuantity(value: nil, unit: unit))
        #expect(ReminderQuantity.parse("2 \(unit)") == quantity)
        #expect(["to taste", "as needed", "for garnish", "optional"].contains(quantity.displayText))
    }

    @Test("quantities format with kitchen fractions", arguments: [
        (2.0, "cup", "2 cups"), (1.0, "cup", "1 cup"), (0.5, "cup", "1/2 cup"), (1.5, "cup", "1 1/2 cups"),
        (0.25, "tsp", "1/4 tsp"), (0.75, "tbsp", "3/4 tbsp"), (1.0 / 3.0, "cup", "1/3 cup"), (2.0 / 3.0, "cup", "2/3 cup"),
        (0.125, "tsp", "1/8 tsp"), (2.3, "lb", "2.3 lb"), (12.0, "", "12"), (3.0, "clove", "3 cloves"), (2.0, "bunch", "2 bunches"),
        (1.0, "pinch", "1 pinch"), (2.0, "pinch", "2 pinches"), (2.0, "oz", "2 oz"), (1.0, "can", "1 can"), (3.0, "can", "3 cans"),
        (2.0, "gal", "2 gal"), (2.0, "whole", "2"), (0.5, "Whole", "1/2"), (3.0, "each", "3 each"), (2.0, "large", "2 large"),
        (2.0, "leaf", "2 leaves"), (2.0, "leaves", "2 leaves"), (2.0, "dl", "2 dl"), (2.0, "toes", "2 toes"), (3.0, "rashers", "3 rashers"), (3.0, "Cartons", "3 cartons"), (3.0, "pcs", "3 pcs"), (3.0, "tranches", "3 tranches"), (2.0, "(14 oz) can", "2 (14 oz) can"),
        (0.999, "cup", "1 cup"), (1.005, "cup", "1 cup"), (1.998, "", "2")
    ])
    func format(value: Double, unit: String, expected: String) {
        let quantity = ReminderQuantity(value: value, unit: unit.isEmpty ? nil : unit)
        #expect(quantity.displayText == expected)
    }

    @Test("a quantity with no number and no words the cook judges formats as nothing")
    func emptyQuantity() {
        #expect(ReminderQuantity(value: nil, unit: nil).displayText == "")
        #expect(ReminderQuantity(value: nil, unit: "cup").displayText == "")
    }

    @Test("units normalize through the same table")
    func unitNormalization() {
        #expect(ReminderQuantity(value: 2, unit: "Cups").unit == "cup")
        #expect(ReminderQuantity(value: 2, unit: " ").unit == nil)
        #expect(ReminderQuantity(value: 2, unit: "handfuls").unit == "handful")
        #expect(ReminderQuantity(value: 2, unit: "hanks").unit == "hank")
        #expect(ReminderQuantity(value: 2, unit: "hank").unit == "hank")
    }
}

@Suite("Reminder sync planner")
struct ReminderSyncPlannerTests {
    let recipe = ReminderSource(id: "recipe-1", label: "Carbonara")
    let otherRecipe = ReminderSource(id: "recipe-2", label: "Pancakes")

    func ingredient(_ name: String, _ quantity: Double? = nil, _ unit: String? = nil) -> ReminderIncomingIngredient {
        ReminderIncomingIngredient(name: name, quantity: quantity, unit: unit)
    }

    func existing(_ id: String, _ title: String, notes: String? = nil, done: Bool = false) -> ReminderExisting {
        ReminderExisting(id: id, title: title, notes: notes, isCompleted: done)
    }

    /// Applies a plan to an in-memory list the way the EventKit adapter does, so tests can run sends twice.
    func apply(_ plan: ReminderSyncPlan, to list: [ReminderExisting]) -> [ReminderExisting] {
        var result = list
        var nextID = 100 + list.count
        for operation in plan.operations {
            switch operation {
            case .create(let title, let notes):
                result.append(ReminderExisting(id: "new-\(nextID)", title: title, notes: notes, isCompleted: false))
                nextID += 1
            case .update(let id, let title, let notes, _):
                if let index = result.firstIndex(where: { $0.id == id }) {
                    result[index] = ReminderExisting(id: id, title: title, notes: notes, isCompleted: false)
                }
            case .unchanged:
                break
            }
        }
        return result
    }

    @Test("a new ingredient creates a reminder with the quantity in the title and the source in notes")
    func createsNew() {
        let plan = ReminderSyncPlanner.plan(incoming: [ingredient("Flour", 2, "cups")], existing: [], source: recipe)
        #expect(plan.operations == [.create(title: "Flour (2 cups)", notes: "2 cups · Carbonara [sj:recipe-1]")])
        #expect(plan.summary == ReminderSyncSummary(added: 1, updated: 0, reopened: 0, unchanged: 0))
    }

    @Test("a new ingredient without a quantity is a plain title")
    func createsWithoutQuantity() {
        let plan = ReminderSyncPlanner.plan(incoming: [ingredient("Salt")], existing: [], source: recipe)
        #expect(plan.operations == [.create(title: "Salt", notes: "some · Carbonara [sj:recipe-1]")])
    }

    @Test("blank ingredient names are skipped")
    func skipsBlank() {
        let plan = ReminderSyncPlanner.plan(incoming: [ingredient("  "), ingredient("")], existing: [], source: recipe)
        #expect(plan.operations.isEmpty)
        #expect(plan.summary == ReminderSyncSummary(added: 0, updated: 0, reopened: 0, unchanged: 0))
    }

    @Test("ingredients that normalize to the same name combine inside one send")
    func combinesWithinBatch() {
        let plan = ReminderSyncPlanner.plan(
            incoming: [ingredient("egg", 2), ingredient("Eggs", 3), ingredient("flour", 1, "cup"), ingredient("Flour", 0.5, "cups")],
            existing: [],
            source: recipe
        )
        #expect(plan.operations == [
            .create(title: "egg (5)", notes: "5 · Carbonara [sj:recipe-1]"),
            .create(title: "flour (1 1/2 cups)", notes: "1 1/2 cups · Carbonara [sj:recipe-1]")
        ])
    }

    @Test("different units in one send are listed together without conversion")
    func mixedUnits() {
        let plan = ReminderSyncPlanner.plan(
            incoming: [ingredient("butter", 2, "tbsp"), ingredient("butter", 1, "stick"), ingredient("butter")],
            existing: [],
            source: recipe
        )
        #expect(plan.operations == [.create(title: "butter (2 tbsp + 1 stick)", notes: "2 tbsp + 1 stick · Carbonara [sj:recipe-1]")])
    }

    @Test("an incomplete match updates the quantity instead of adding a duplicate")
    func updatesIncomplete() {
        let list = [existing("a", "Eggs (6)", notes: "6 · Pancakes [sj:recipe-2]")]
        let plan = ReminderSyncPlanner.plan(incoming: [ingredient("egg", 2)], existing: list, source: recipe)
        #expect(plan.operations == [
            .update(id: "a", title: "Eggs (8)", notes: "6 · Pancakes [sj:recipe-2]\n2 · Carbonara [sj:recipe-1]", reopen: false)
        ])
        #expect(plan.summary == ReminderSyncSummary(added: 0, updated: 1, reopened: 0, unchanged: 0))
    }

    @Test("a plural reminder matches a singular ingredient and keeps the user's name")
    func keepsUserName() {
        let list = [existing("a", "Tomatoes")]
        let plan = ReminderSyncPlanner.plan(incoming: [ingredient("tomato", 3)], existing: list, source: recipe)
        #expect(plan.operations == [
            .update(id: "a", title: "Tomatoes (3)", notes: "3 · Carbonara [sj:recipe-1]", reopen: false)
        ])
    }

    @Test("a hand-typed quantity on the list is kept and combined", arguments: [
        ("2 cups flour", "flour (3 cups)"), ("flour (2 cups)", "flour (3 cups)"), ("Flour - 2 cups", "Flour (3 cups)")
    ])
    func combinesWithHandTypedQuantity(title: String, expectedTitle: String) {
        let plan = ReminderSyncPlanner.plan(incoming: [ingredient("Flour", 1, "cup")], existing: [existing("a", title)], source: recipe)
        guard case .update(let id, let newTitle, let notes, let reopen) = plan.operations.first else {
            Issue.record("expected an update")
            return
        }
        #expect(id == "a")
        #expect(newTitle.lowercased() == expectedTitle.lowercased())
        #expect(notes == "2 cups · on your list [sj:existing]\n1 cup · Carbonara [sj:recipe-1]")
        #expect(!reopen)
    }

    @Test("a hand-typed quantity with a different unit is listed beside the new one")
    func handTypedDifferentUnit() {
        let plan = ReminderSyncPlanner.plan(incoming: [ingredient("flour", 100, "g")], existing: [existing("a", "2 cups flour")], source: recipe)
        #expect(plan.operations == [
            .update(id: "a", title: "flour (2 cups + 100 g)", notes: "2 cups · on your list [sj:existing]\n100 g · Carbonara [sj:recipe-1]", reopen: false)
        ])
    }

    @Test("a reminder whose title is only a quantity takes the incoming name")
    func quantityOnlyTitleTakesIncomingName() {
        let list = [existing("a", "2 cups flour"), existing("b", "2 cups")]
        let plan = ReminderSyncPlanner.plan(incoming: [ingredient("Rice", 1, "cup")], existing: list, source: recipe)
        #expect(plan.operations == [.create(title: "Rice (1 cup)", notes: "1 cup · Carbonara [sj:recipe-1]")])
        let reopened = ReminderSyncPlanner.plan(incoming: [ingredient("", 1)], existing: list, source: recipe)
        #expect(reopened.operations.isEmpty)
    }

    @Test("a long number on another reminder in the list does not stop the send")
    func longNumberOnAnotherReminder() {
        let list = [existing("a", "Return parcel (9400111899223197428490)", done: true)]
        let plan = ReminderSyncPlanner.plan(incoming: [ingredient("Rice", 1, "cup")], existing: list, source: recipe)
        #expect(plan.operations == [.create(title: "Rice (1 cup)", notes: "1 cup · Carbonara [sj:recipe-1]")])
    }

    @Test("a typed quantity and the same recipe quantity add together")
    func typedQuantityAddsToRecipeQuantity() {
        let plan = ReminderSyncPlanner.plan(incoming: [ingredient("eggs", 2)], existing: [existing("a", "Eggs (2)")], source: recipe)
        #expect(plan.operations == [.update(id: "a", title: "Eggs (4)", notes: "2 · on your list [sj:existing]\n2 · Carbonara [sj:recipe-1]", reopen: false)])
    }

    @Test("a match with no incoming quantity leaves an incomplete reminder alone")
    func noQuantityNoWrite() {
        let plan = ReminderSyncPlanner.plan(incoming: [ingredient("salt")], existing: [existing("a", "Salt")], source: recipe)
        #expect(plan.operations == [.unchanged(id: "a")])
        #expect(plan.summary == ReminderSyncSummary(added: 0, updated: 0, reopened: 0, unchanged: 1))
    }

    @Test("a completed match is reopened with only the new quantity")
    func reopensCompleted() {
        let list = [existing("a", "Milk (1 gal)", notes: "1 gal · Pancakes [sj:recipe-2]", done: true)]
        let plan = ReminderSyncPlanner.plan(incoming: [ingredient("milk", 2, "cups")], existing: list, source: recipe)
        #expect(plan.operations == [
            .update(id: "a", title: "Milk (2 cups)", notes: "2 cups · Carbonara [sj:recipe-1]", reopen: true)
        ])
        #expect(plan.summary == ReminderSyncSummary(added: 0, updated: 0, reopened: 1, unchanged: 0))
    }

    @Test("a completed hand-typed reminder reopens and drops the old quantity")
    func reopensCompletedHandTyped() {
        let plan = ReminderSyncPlanner.plan(incoming: [ingredient("flour", 1, "cup")], existing: [existing("a", "2 cups flour", done: true)], source: recipe)
        #expect(plan.operations == [
            .update(id: "a", title: "flour (1 cup)", notes: "1 cup · Carbonara [sj:recipe-1]", reopen: true)
        ])
    }

    @Test("a completed match with no quantity reopens with a plain title")
    func reopensCompletedWithoutQuantity() {
        let plan = ReminderSyncPlanner.plan(incoming: [ingredient("salt")], existing: [existing("a", "Salt (2 tbsp)", done: true)], source: recipe)
        #expect(plan.operations == [
            .update(id: "a", title: "Salt", notes: "some · Carbonara [sj:recipe-1]", reopen: true)
        ])
    }

    @Test("an incomplete match wins over a completed one")
    func prefersIncomplete() {
        let list = [existing("done", "Eggs", done: true), existing("open", "Eggs (2)", notes: "2 · Pancakes [sj:recipe-2]")]
        let plan = ReminderSyncPlanner.plan(incoming: [ingredient("eggs", 1)], existing: list, source: recipe)
        guard case .update(let id, _, _, let reopen) = plan.operations.first else {
            Issue.record("expected an update")
            return
        }
        #expect(id == "open")
        #expect(!reopen)
    }

    @Test("with several incomplete matches the first one on the list is used")
    func firstIncompleteWins() {
        let list = [existing("one", "Eggs"), existing("two", "Egg")]
        let plan = ReminderSyncPlanner.plan(incoming: [ingredient("eggs", 1)], existing: list, source: recipe)
        guard case .update(let id, _, _, _) = plan.operations.first else {
            Issue.record("expected an update")
            return
        }
        #expect(id == "one")
    }

    @Test("with only completed matches the first one is reopened")
    func firstCompletedWins() {
        let list = [existing("one", "Eggs", done: true), existing("two", "Egg", done: true)]
        let plan = ReminderSyncPlanner.plan(incoming: [ingredient("eggs", 1)], existing: list, source: recipe)
        guard case .update(let id, _, _, let reopen) = plan.operations.first else {
            Issue.record("expected an update")
            return
        }
        #expect(id == "one")
        #expect(reopen)
    }

    @Test("two matched ingredients never claim the same reminder twice")
    func noDoubleClaim() {
        let plan = ReminderSyncPlanner.plan(incoming: [ingredient("egg", 1), ingredient("eggs", 2)], existing: [existing("a", "Eggs")], source: recipe)
        #expect(plan.operations.count == 1)
        #expect(plan.operations == [.update(id: "a", title: "Eggs (3)", notes: "3 · Carbonara [sj:recipe-1]", reopen: false)])
    }

    @Test("sending the same recipe twice is a no-op the second time", arguments: [0, 1, 2, 3])
    func idempotent(scenario: Int) {
        let ingredients = [ingredient("flour", 2, "cups"), ingredient("Eggs", 3), ingredient("salt"), ingredient("tomatoes", 4)]
        let lists: [[ReminderExisting]] = [
            [],
            [existing("a", "Flour"), existing("b", "egg (6)", notes: "6 · Pancakes [sj:recipe-2]")],
            [existing("a", "2 cups flour"), existing("b", "Eggs", done: true), existing("c", "Tomato", done: true)],
            [existing("a", "Salt", done: true), existing("b", "Milk"), existing("c", "flour (1 cup)", notes: "1 cup · Carbonara [sj:recipe-1]")]
        ]
        let first = ReminderSyncPlanner.plan(incoming: ingredients, existing: lists[scenario], source: recipe)
        let afterFirst = apply(first, to: lists[scenario])
        let second = ReminderSyncPlanner.plan(incoming: ingredients, existing: afterFirst, source: recipe)
        #expect(second.isNoOp, "second send must change nothing: \(second.operations)")
        #expect(second.summary.added == 0 && second.summary.updated == 0 && second.summary.reopened == 0)
        let afterSecond = apply(second, to: afterFirst)
        #expect(afterSecond == afterFirst)
    }

    @Test("a second recipe adds to the first recipe's quantity and stays a no-op when repeated")
    func twoRecipes() {
        var list: [ReminderExisting] = []
        list = apply(ReminderSyncPlanner.plan(incoming: [ingredient("eggs", 2)], existing: list, source: recipe), to: list)
        list = apply(ReminderSyncPlanner.plan(incoming: [ingredient("egg", 3)], existing: list, source: otherRecipe), to: list)
        #expect(list.count == 1)
        #expect(list[0].title == "eggs (5)")
        let again = ReminderSyncPlanner.plan(incoming: [ingredient("egg", 3)], existing: list, source: otherRecipe)
        #expect(again.isNoOp)
        let firstAgain = ReminderSyncPlanner.plan(incoming: [ingredient("eggs", 2)], existing: list, source: recipe)
        #expect(firstAgain.isNoOp)
    }

    private func sendAll(_ sends: [([ReminderIncomingIngredient], ReminderSource)]) -> [ReminderExisting] {
        var list: [ReminderExisting] = []
        for (ingredients, source) in sends {
            list = apply(ReminderSyncPlanner.plan(incoming: ingredients, existing: list, source: source), to: list)
        }
        return list
    }

    @Test("recipe then shopping list does not count the same lemons twice")
    func recipeThenShoppingList() {
        let list = sendAll([([ingredient("lemons", 2)], recipe), ([ingredient("Lemon", 2)], .shoppingList)])
        #expect(list.count == 1)
        #expect(list[0].title == "lemons (2)")
        #expect(list[0].notes == "2 · Carbonara [sj:recipe-1]\n2 · Shopping list [sj:shopping-list]")
    }

    @Test("shopping list then recipe does not count the same lemons twice")
    func shoppingListThenRecipe() {
        let list = sendAll([([ingredient("lemons", 2)], .shoppingList), ([ingredient("lemons", 2)], recipe)])
        #expect(list.count == 1)
        #expect(list[0].title == "lemons (2)")
    }

    @Test("a shopping list quantity larger than the recipe's wins")
    func listLargerThanRecipe() {
        let list = sendAll([([ingredient("lemons", 2)], recipe), ([ingredient("lemons", 5)], .shoppingList)])
        #expect(list[0].title == "lemons (5)")
    }

    @Test("two different recipes plus the list use the larger of the list and the recipes' sum")
    func twoRecipesAndList() {
        let belowSum = sendAll([([ingredient("lemons", 2)], recipe), ([ingredient("lemons", 3)], otherRecipe), ([ingredient("lemons", 4)], .shoppingList)])
        #expect(belowSum[0].title == "lemons (5)")
        let aboveSum = sendAll([([ingredient("lemons", 2)], recipe), ([ingredient("lemons", 3)], otherRecipe), ([ingredient("lemons", 9)], .shoppingList)])
        #expect(aboveSum[0].title == "lemons (9)")
    }

    @Test("different units stay separate under the max rule")
    func unitsStaySeparate() {
        let list = sendAll([
            ([ingredient("flour", 2, "cups")], recipe),
            ([ingredient("flour", 1, "cup")], otherRecipe),
            ([ingredient("flour", 500, "g"), ingredient("flour", 1, "cup")], .shoppingList)
        ])
        #expect(list[0].title == "flour (500 g + 3 cups)")
    }

    @Test("a hand-typed quantity is added on top of the aggregate")
    func typedQuantityStacks() {
        let start = [existing("a", "Lemons (1)")]
        var list = apply(ReminderSyncPlanner.plan(incoming: [ingredient("lemons", 2)], existing: start, source: recipe), to: start)
        list = apply(ReminderSyncPlanner.plan(incoming: [ingredient("lemons", 2)], existing: list, source: .shoppingList), to: list)
        #expect(list[0].title == "Lemons (3)")
    }

    @Test("resending either path after both were sent is a no-op")
    func resendIsNoOp() {
        let list = sendAll([([ingredient("lemons", 2)], recipe), ([ingredient("lemons", 2)], .shoppingList)])
        #expect(ReminderSyncPlanner.plan(incoming: [ingredient("lemons", 2)], existing: list, source: recipe).isNoOp)
        #expect(ReminderSyncPlanner.plan(incoming: [ingredient("lemons", 2)], existing: list, source: .shoppingList).isNoOp)
    }

    @Test("re-sending a recipe with a changed quantity replaces its own share")
    func changedQuantityReplacesShare() {
        var list: [ReminderExisting] = []
        list = apply(ReminderSyncPlanner.plan(incoming: [ingredient("eggs", 2)], existing: list, source: recipe), to: list)
        list = apply(ReminderSyncPlanner.plan(incoming: [ingredient("eggs", 3)], existing: list, source: otherRecipe), to: list)
        let scaled = ReminderSyncPlanner.plan(incoming: [ingredient("eggs", 4)], existing: list, source: recipe)
        list = apply(scaled, to: list)
        #expect(list[0].title == "eggs (7)")
    }

    @Test("a reminder with unreadable notes still dedupes by name")
    func garbledNotes() {
        let plan = ReminderSyncPlanner.plan(
            incoming: [ingredient("eggs", 2)],
            existing: [existing("a", "Eggs", notes: "buy the brown ones\n[sj:broken")],
            source: recipe
        )
        #expect(plan.operations == [
            .update(id: "a", title: "Eggs (2)", notes: "buy the brown ones\n[sj:broken\n2 · Carbonara [sj:recipe-1]", reopen: false)
        ])
    }

    @Test("lines the user wrote in notes survive an update")
    func keepsUserNotes() {
        let list = [existing("a", "Eggs (2)", notes: "brown ones\n2 · Pancakes [sj:recipe-2]")]
        let plan = ReminderSyncPlanner.plan(incoming: [ingredient("eggs", 1)], existing: list, source: recipe)
        #expect(plan.operations == [
            .update(id: "a", title: "Eggs (3)", notes: "brown ones\n2 · Pancakes [sj:recipe-2]\n1 · Carbonara [sj:recipe-1]", reopen: false)
        ])
    }

    @Test("lines the user wrote in notes survive a reopen")
    func keepsUserNotesOnReopen() {
        let list = [existing("a", "Eggs (2)", notes: "brown ones\n2 · Pancakes [sj:recipe-2]", done: true)]
        let plan = ReminderSyncPlanner.plan(incoming: [ingredient("eggs", 1)], existing: list, source: recipe)
        #expect(plan.operations == [
            .update(id: "a", title: "Eggs (1)", notes: "brown ones\n1 · Carbonara [sj:recipe-1]", reopen: true)
        ])
    }

    @Test("one ingredient mixed with no match and a match reports both")
    func summaryCounts() {
        let list = [existing("a", "Milk", done: true), existing("b", "Salt"), existing("c", "Eggs (1)", notes: "1 · Pancakes [sj:recipe-2]")]
        let plan = ReminderSyncPlanner.plan(incoming: [ingredient("butter", 1), ingredient("milk", 1), ingredient("salt"), ingredient("eggs", 1)], existing: list, source: recipe)
        #expect(plan.summary == ReminderSyncSummary(added: 1, updated: 1, reopened: 1, unchanged: 1))
        #expect(!plan.isNoOp)
        #expect(plan.summary.totalChanged == 3)
    }

    @Test("an incoming quantity-less ingredient does not erase a counted share")
    func quantitylessIncomingKeepsShare() {
        let list = [existing("a", "Eggs (2)", notes: "2 · Carbonara [sj:recipe-1]")]
        let plan = ReminderSyncPlanner.plan(incoming: [ingredient("eggs")], existing: list, source: recipe)
        #expect(plan.operations == [.update(id: "a", title: "Eggs", notes: "some · Carbonara [sj:recipe-1]", reopen: false)])
    }

    // MARK: Amounts the cook judges

    @Test("salt to taste in two steps is one reminder with no number")
    func judgedAmountHasNoNumber() {
        let ingredients = [("i1", "salt", "to taste"), ("i2", "Salt", "to taste"), ("i3", "parsley", "for garnish")]
            .map { RecipeIngredient(id: $0.0, name: $0.1, quantity: 1, unit: $0.2) }
        for scale in [0.5, 1, 2] {
            let plan = ReminderSyncPlanner.plan(incoming: ReminderIncomingIngredient.fromRecipe(ingredients, scaleFactor: scale), existing: [], source: recipe)
            #expect(plan.operations == [
                .create(title: "salt (to taste)", notes: "to taste · Carbonara [sj:recipe-1]"),
                .create(title: "parsley (for garnish)", notes: "for garnish · Carbonara [sj:recipe-1]")
            ])
        }
    }

    @Test("a measured amount keeps its number beside the one the cook judges, whichever comes first")
    func measuredAndJudged() {
        for incoming in [[ingredient("salt", 2, "tsp"), ingredient("salt", 1, "to taste")], [ingredient("salt", 1, "to taste"), ingredient("salt", 2, "tsp")]] {
            let plan = ReminderSyncPlanner.plan(incoming: incoming, existing: [], source: recipe)
            #expect(plan.operations == [.create(title: "salt (2 tsp + to taste)", notes: "2 tsp + to taste · Carbonara [sj:recipe-1]")])
        }
    }

    @Test("words in the name count as the amount, in any spelling and either order", arguments: ["salt, to taste", "salt (to taste)", "Salt to taste."])
    func judgedInTheName(name: String) {
        let word = String(name.prefix(4))
        for unit in [nil, "whole"] {
            let salt = [ingredient(name, 2, unit)]
            for sends in 1...3 {
                #expect(sendAll(Array(repeating: (salt, recipe), count: sends)).map(\.title) == ["\(word) (to taste)"], "after \(sends)")
            }
        }
        let measured = ingredient("salt", 2, "tsp")
        #expect(sendAll([([measured, ingredient(name, 1)], recipe)]).map(\.title) == ["salt (2 tsp + to taste)"])
        #expect(sendAll([([ingredient(name, 1), measured], recipe)]).map(\.title) == ["\(word) (2 tsp + to taste)"])
    }

    @Test("a name that is only the words, or holds them inside longer brackets, stays whole", arguments: ["to taste", "parsley (chopped, to taste)"])
    func judgedWordsThatCantLeaveTheName(name: String) {
        let sent = [ingredient(name, 1)]
        for sends in 1...3 {
            #expect(sendAll(Array(repeating: (sent, recipe), count: sends)).map(\.title) == [name], "after \(sends)")
        }
    }

    @Test("words in brackets that no recipe's amount put there stay, however often it is sent")
    func keepsWordsTheNotesDontAccountFor() {
        func thirdSend(_ sent: [ReminderIncomingIngredient], _ list: [ReminderExisting]) -> [String] {
            (1...3).reduce(list) { list, _ in apply(ReminderSyncPlanner.plan(incoming: sent, existing: list, source: recipe), to: list) }.map(\.title)
        }
        #expect(thirdSend([ingredient("parsley (optional)")], []) == ["parsley (optional)"])
        #expect(thirdSend([ingredient("salt")], [existing("a", "Salt (to taste)", notes: "some · Carbonara [sj:recipe-1]")]) == ["Salt (to taste)"])
        #expect(thirdSend([ingredient("eggs", 2)], [existing("a", "eggs (2) (optional)", notes: "2 · Carbonara [sj:recipe-1]")]) == ["eggs (2 + optional)"])
        #expect(thirdSend([ingredient("eggs", 1)], [existing("a", "Eggs (2) (optional)")]) == ["Eggs (3 + optional)"])
        #expect(thirdSend([ingredient("salt", 1, "tsp")], [existing("a", "Salt, to taste")]) == ["Salt, to taste (1 tsp)"])
    }

    @Test("a recipe that no longer says to taste takes the words off")
    func dropsWordsTheRecipeDropped() {
        let list = sendAll([([ingredient("salt", 1, "to taste")], recipe), ([ingredient("salt", 2, "tsp")], recipe)])
        #expect(list.map(\.title) == ["salt (2 tsp)"])
    }

    @Test("brackets Spoonjoy wouldn't have written stay as a person typed them", arguments: [
        "Butter (2-3 tbsp + 1 stick)", "Butter (2 for tonight + 1 for Freezer)", "Butter (1 Oatly + 2 Lidl)",
        "Butter (1 tub, salted)"
    ])
    func keepsTypedBrackets(title: String) {
        let plan = ReminderSyncPlanner.plan(incoming: [ingredient("butter", 1, "cup")], existing: [existing("a", title)], source: recipe)
        #expect(plan.operations == [.update(id: "a", title: "\(title) (1 cup)", notes: "1 cup · Carbonara [sj:recipe-1]", reopen: false)])
        let noted = ReminderSyncPlanner.plan(incoming: [ingredient("butter", 1, "cup")], existing: [existing("a", title, notes: "2 tsp · Carbonara [sj:recipe-1]")], source: recipe)
        #expect(noted.operations == plan.operations)
    }

    @Test("two recipes and the shopping list all wanting salt to taste say so once")
    func judgedAcrossSources() {
        let salt = [ingredient("salt", 1, "to taste")]
        let list = sendAll([(salt, recipe), (salt, otherRecipe), (salt + [ingredient("salt", 1, "tsp")], .shoppingList)])
        #expect(list.map(\.title) == ["salt (1 tsp + to taste)"])
    }

    /// Reminders sent before Spoonjoy knew these words: "1 to taste", and "2 to tastes" from two steps.
    @Test("sending again corrects a reminder that says 1 to taste, and never adds a second", arguments: [
        ("salt (1 to taste)", "1 to taste · Carbonara [sj:recipe-1]"),
        ("salt (2 to tastes)", "2 to tastes · Carbonara [sj:recipe-1]"),
        ("salt (2 to tastes)", "1 to taste · Pancakes [sj:recipe-2]\n1 to taste · Carbonara [sj:recipe-1]")
    ])
    func correctsOldWording(title: String, notes: String) {
        let salt = [ingredient("salt", 1, "to taste")]
        let before = [existing("a", title, notes: notes)]
        let plan = ReminderSyncPlanner.plan(incoming: salt, existing: before, source: recipe)
        let after = apply(plan, to: before)
        let corrected = notes.replacingOccurrences(of: "2 to tastes", with: "to taste").replacingOccurrences(of: "1 to taste", with: "to taste")
        #expect(after == [existing("a", "salt (to taste)", notes: corrected)])
        #expect(plan.summary == ReminderSyncSummary(added: 0, updated: 1, reopened: 0, unchanged: 0))
        #expect(ReminderSyncPlanner.plan(incoming: salt, existing: after, source: recipe).isNoOp)
    }

    @Test("an old reminder with a number after the name's own words loses it, and gains no second", arguments: ["salt, to taste", "salt to taste"])
    func correctsOldNumberAfterTheName(name: String) {
        let before = [existing("a", "\(name) (1)", notes: "1 · Carbonara [sj:recipe-1]")]
        let plan = ReminderSyncPlanner.plan(incoming: [ingredient(name, 1)], existing: before, source: recipe)
        #expect(plan.operations == [.update(id: "a", title: name, notes: "to taste · Carbonara [sj:recipe-1]", reopen: false)])
        #expect(ReminderSyncPlanner.plan(incoming: [ingredient(name, 1)], existing: apply(plan, to: before), source: recipe).isNoOp)
    }

    @Test("what a person typed is kept: their own to taste, and several amounts")
    func keepsTypedJudgedAmounts() {
        let salt = ReminderSyncPlanner.plan(incoming: [ingredient("salt", 2, "tsp")], existing: [existing("a", "Salt (to taste)")], source: recipe)
        #expect(salt.operations == [.update(id: "a", title: "Salt (2 tsp + to taste)", notes: "to taste · on your list [sj:existing]\n2 tsp · Carbonara [sj:recipe-1]", reopen: false)])
        let butter = ReminderSyncPlanner.plan(incoming: [ingredient("butter", 1, "tbsp")], existing: [existing("a", "Butter (2 tbsp + 1 stick)")], source: recipe)
        #expect(butter.operations == [.update(id: "a", title: "Butter (3 tbsp + 1 stick)", notes: "2 tbsp + 1 stick · on your list [sj:existing]\n1 tbsp · Carbonara [sj:recipe-1]", reopen: false)])
    }

    @Test("several amounts of one food read the same however often they are sent", arguments: [("stick", "1 stick"), ("to taste", "to taste")])
    func resendsSeveralAmounts(unit: String, words: String) {
        let butter = [ingredient("butter", 2, "tbsp"), ingredient("butter", 1, unit)]
        for sends in 1...3 {
            let list = sendAll(Array(repeating: (butter, recipe), count: sends))
            #expect(list.map(\.title) == ["butter (2 tbsp + \(words))"], "after \(sends)")
            #expect(list.map(\.notes) == ["2 tbsp + \(words) · Carbonara [sj:recipe-1]"], "after \(sends)")
        }
    }

    @Test("sending again puts right a reminder whose amounts were already written more than once")
    func correctsRepeatedAmounts() {
        let butter = [ingredient("butter", 2, "tbsp"), ingredient("butter", 1, "stick")]
        let amounts = "(2 tbsp + 1 stick)"
        let before = [existing("a", "butter \(amounts) \(amounts) \(amounts)", notes: "2 tbsp + 1 stick · Carbonara [sj:recipe-1]")]
        let after = apply(ReminderSyncPlanner.plan(incoming: butter, existing: before, source: recipe), to: before)
        #expect(after.map(\.title) == ["butter \(amounts)"])
        #expect(ReminderSyncPlanner.plan(incoming: butter, existing: after, source: recipe).isNoOp)
    }

    /// What the old app left when a second recipe, or more servings, changed the amounts between sends.
    @Test("sending again puts right a reminder that repeats different amounts")
    func correctsRepeatedDifferentAmounts() {
        let butter = [ingredient("butter", 2, "tbsp"), ingredient("butter", 1, "stick")]
        let before = [existing("a", "butter (2 tbsp + 1 stick) (3 tbsp + 1 stick)", notes: "2 tbsp + 1 stick · Carbonara [sj:recipe-1]\n1 tbsp · Pancakes [sj:recipe-2]")]
        let after = apply(ReminderSyncPlanner.plan(incoming: butter, existing: before, source: recipe), to: before)
        #expect(after.map(\.title) == ["butter (3 tbsp + 1 stick)"])
    }

    @Test("amounts near one, short units and units with a number are written once too", arguments: [
        ("flour (1 cup + 2 tbsp)", 0.999, "cup"), ("flour (1 cup + 2 tbsp)", 1.005, "cup"),
        ("flour (2 dl + 2 tbsp)", 2, "dl"), ("flour (1 1-inch piece + 2 tbsp)", 1, "1-inch piece"), ("flour (1 1-inch piece)", 1, "1-inch piece"),
        ("flour (1 1/2-inch piece)", 1, "1/2-inch piece"), ("flour (1 cup, packed)", 1, "cup, packed"),
        ("flour (1 + 2 tbsp)", 0.999, ""), ("flour (2 + 2 tbsp)", 1.998, ""),
        ("flour (2 (14 oz) can + 2 tbsp)", 2, "(14 oz) can"), ("flour (2 (14 oz) can)", 2, "(14 oz) can")
    ] as [(String, Double, String)])
    func resendsAwkwardAmounts(title: String, quantity: Double, unit: String) {
        let second = title.contains("+") ? [ingredient("flour", 2, "tbsp")] : []
        let sent = ([ingredient("flour", quantity, unit)] + second, recipe)
        for sends in 1...3 {
            #expect(sendAll(Array(repeating: sent, count: sends)).map(\.title) == [title], "after \(sends)")
        }
    }

    /// What Spoonjoy wrote when it put an s on any unit: the title and notes it left, and what the next send makes of them.
    @Test("sending again puts right the units an older send wrote oddly", arguments: [
        ("lemon (2 wholes)", "2 wholes", 2, "whole", "lemon (2)", "2"),
        ("lemon (3 eaches)", "3 eaches", 3, "each", "lemon (3 each)", "3 each"),
        ("lemon (2 larges)", "2 larges", 2, "large", "lemon (2 large)", "2 large"),
        ("lemon (1.0 cup)", "1.0 cup", 0.999, "cup", "lemon (1 cup)", "1 cup"),
        ("lemon (2 dls)", "2 dls", 2, "dl", "lemon (2 dl)", "2 dl"),
        ("lemon (2 (14 oz) cans)", "2 (14 oz) cans", 2, "(14 oz) can", "lemon (2 (14 oz) can)", "2 (14 oz) can")
    ] as [(String, String, Double, String, String, String)])
    func correctsOldUnits(title: String, note: String, quantity: Double, unit: String, corrected: String, correctedNote: String) {
        let lemon = [ingredient("lemon", quantity, unit)]
        let before = [existing("a", title, notes: "\(note) · Carbonara [sj:recipe-1]")]
        let after = apply(ReminderSyncPlanner.plan(incoming: lemon, existing: before, source: recipe), to: before)
        #expect(after == [existing("a", corrected, notes: "\(correctedNote) · Carbonara [sj:recipe-1]")])
        #expect(ReminderSyncPlanner.plan(incoming: lemon, existing: after, source: recipe).isNoOp)
    }

    @Test("two recipes that share an unusual unit add up in one reminder, however often they are sent", arguments: [("toe", "2 toe"), ("tranche", "2 tranche"), ("(14 oz) can", "2 (14 oz) can"), ("whole", "2")])
    func addsUnusualUnits(unit: String, total: String) {
        let garlic = [ingredient("garlic", 1, unit), ingredient("garlic", 1, "tbsp")]
        for rounds in 1...3 {
            let list = sendAll(Array(repeating: [(garlic, recipe), (garlic, otherRecipe)], count: rounds).flatMap { $0 })
            #expect(list.map(\.title) == ["garlic (\(total) + 2 tbsp)"], "after \(rounds)")
        }
    }

    @Test("a person's own words for a unit are kept beside a recipe's amount", arguments: ["3 packs", "2 cartons", "1 for the kids + 1 for work", "1 - 2 cups"])
    func keepsTypedUnits(typed: String) {
        let sent = ([ingredient("eggs", 1, "lb")], recipe)
        var list = [existing("a", "Eggs (\(typed))")]
        for sends in 1...3 {
            list = apply(ReminderSyncPlanner.plan(incoming: sent.0, existing: list, source: sent.1), to: list)
            #expect(list.map(\.title) == ["Eggs (\(typed) + 1 lb)"], "after \(sends)")
        }
    }

    @Test("amounts a person typed over Spoonjoy's own title stay when a recipe adds several", arguments: ["1 for the kids + 1 for work", "2 for the kids + 1 for work"])
    func keepsTypedAmountsOverSeveral(typed: String) {
        let milk = [ingredient("milk", 1, "cup"), ingredient("milk", 2, "tbsp")]
        for notes in ["1 cup · Carbonara [sj:recipe-1]", nil] {
            var list = [existing("a", "Milk (\(typed)) (1 cup + 2 tbsp)", notes: notes)]
            for sends in 1...3 {
                list = apply(ReminderSyncPlanner.plan(incoming: milk, existing: list, source: recipe), to: list)
                #expect(list.count == 1 && list[0].title.contains("(\(typed))"), "after \(sends): \(list.map(\.title))")
            }
        }
    }

    @Test("an ingredient whose name starts with an unclosed bracket is still sent")
    func sendsNameWithUnclosedBracket() {
        #expect(sendAll([([ingredient("(fresh basil", 1, "cup")], recipe)]).map(\.title) == ["(fresh basil (1 cup)"])
    }

    @Test("recipes that spell a unit differently add up, under the shorter spelling, whichever is sent first")
    func addsDifferentSpellings() {
        let one = ([ingredient("milk", 1, "carton")], recipe)
        let three = ([ingredient("milk", 3, "cartons"), ingredient("milk", 1, "cup")], otherRecipe)
        #expect(sendAll([one, three, one, three]).map(\.title) == ["milk (4 carton + 1 cup)"])
        #expect(sendAll([three, one, three, one]).map(\.title) == ["milk (4 carton + 1 cup)"])
    }

    @Test("a whole lemon and one with no unit are the same count")
    func wholeAddsToACount() {
        let list = sendAll([([ingredient("lemon", 2, "whole"), ingredient("lemon", 1)], recipe)])
        #expect(list.map(\.title) == ["lemon (3)"])
    }

    @Test("a name with two sets of these words is one reminder, however often it is sent")
    func twoSetsOfWordsInTheName() {
        let sent = ([ingredient("salt to taste as needed", 1)], recipe)
        #expect(sendAll([sent, sent, sent]).map(\.title) == ["salt to taste (as needed)"])
    }

    @Test("a completed to-taste reminder reopens under the same name")
    func reopensJudged() {
        let plan = ReminderSyncPlanner.plan(incoming: [ingredient("salt", 1, "to taste")], existing: [existing("a", "Salt (1 to taste)", done: true)], source: recipe)
        #expect(plan.operations == [.update(id: "a", title: "Salt (to taste)", notes: "to taste · Carbonara [sj:recipe-1]", reopen: true)])
    }

    @Test("the message summarizes what changed")
    func messages() {
        #expect(ReminderSyncSummary(added: 2, updated: 1, reopened: 1, unchanged: 3).message(listName: "Groceries")
            == "Added 2, updated 1, reopened 1 in Groceries. 3 were already there.")
        #expect(ReminderSyncSummary(added: 1, updated: 0, reopened: 0, unchanged: 0).message(listName: "Groceries")
            == "Added 1 in Groceries.")
        #expect(ReminderSyncSummary(added: 1, updated: 0, reopened: 0, unchanged: 1).message(listName: "Groceries")
            == "Added 1 in Groceries. 1 was already there.")
        #expect(ReminderSyncSummary(added: 0, updated: 0, reopened: 0, unchanged: 4).message(listName: "Groceries")
            == "Everything was already in Groceries. Nothing changed.")
        #expect(ReminderSyncSummary(added: 0, updated: 0, reopened: 0, unchanged: 0).message(listName: "Groceries")
            == "No ingredients to send.")
    }

    @Test("shopping items convert to incoming ingredients for the shopping list source")
    func shoppingItems() {
        let items = [
            ShoppingListItem(id: "1", name: "eggs", quantity: 6, unit: nil, checked: false, checkedAt: nil, deletedAt: nil, categoryKey: nil, iconKey: nil, sortIndex: 0, updatedAt: "t"),
            ShoppingListItem(id: "2", name: "flour", quantity: nil, unit: "cup", checked: false, checkedAt: nil, deletedAt: nil, categoryKey: nil, iconKey: nil, sortIndex: 1, updatedAt: "t"),
            ShoppingListItem(id: "3", name: "milk", quantity: 1, unit: "gal", checked: true, checkedAt: "t", deletedAt: nil, categoryKey: nil, iconKey: nil, sortIndex: 2, updatedAt: "t"),
            ShoppingListItem(id: "5", name: "zero", quantity: 0, unit: nil, checked: false, checkedAt: nil, deletedAt: nil, categoryKey: nil, iconKey: nil, sortIndex: 4, updatedAt: "t"),
            ShoppingListItem(id: "4", name: "gone", quantity: 1, unit: nil, checked: false, checkedAt: nil, deletedAt: "t", categoryKey: nil, iconKey: nil, sortIndex: 3, updatedAt: "t")
        ]
        let incoming = ReminderIncomingIngredient.fromShoppingItems(items)
        #expect(incoming == [
            ReminderIncomingIngredient(name: "eggs", quantity: 6, unit: nil),
            ReminderIncomingIngredient(name: "flour", quantity: nil, unit: "cup"),
            ReminderIncomingIngredient(name: "zero", quantity: nil, unit: nil)
        ])
        #expect(ReminderSource.shoppingList == ReminderSource(id: "shopping-list", label: "Shopping list"))
    }

    @Test("recipe ingredients convert and scale")
    func recipeIngredients() {
        let ingredients = [RecipeIngredient(id: "i1", name: "Eggs", quantity: 2, unit: nil), RecipeIngredient(id: "i2", name: "Flour", quantity: 1.5, unit: "cups")]
        let incoming = ReminderIncomingIngredient.fromRecipe(ingredients, scaleFactor: 2)
        #expect(incoming == [
            ReminderIncomingIngredient(name: "Eggs", quantity: 4, unit: nil),
            ReminderIncomingIngredient(name: "Flour", quantity: 3, unit: "cups")
        ])
        #expect(ReminderIncomingIngredient.fromRecipe(ingredients, scaleFactor: 0).first?.quantity == 2)
        #expect(ReminderIncomingIngredient.fromRecipe([RecipeIngredient(id: "z", name: "Salt", quantity: 0, unit: nil)], scaleFactor: 1).first?.quantity == nil)
    }

    @Test("the default list prefers a Groceries-named list")
    func defaultList() {
        let lists = [ReminderListSummary(id: "1", title: "Reminders"), ReminderListSummary(id: "2", title: "Weekend Grocery Run"), ReminderListSummary(id: "3", title: "Groceries")]
        #expect(ReminderListSummary.preferredDefault(in: lists)?.id == "3")
        #expect(ReminderListSummary.preferredDefault(in: Array(lists.prefix(2)))?.id == "2")
        #expect(ReminderListSummary.preferredDefault(in: [lists[0]]) == nil)
        #expect(ReminderListSummary.preferredDefault(in: [ReminderListSummary(id: "9", title: "grocery")])?.id == "9")
        #expect(ReminderListSummary.preferredDefault(in: []) == nil)
    }
}
