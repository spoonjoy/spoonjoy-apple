import Testing
@testable import SpoonjoyCore

@Suite("Amounts the cook judges")
struct JudgedAmountTests {
    /// Web's `judgedAmount` (spoonjoy-v2 commit 6bb72807, `app/domains/food-knowledge/model/quantity.ts`).
    @Test(arguments: [
        ("to taste", "salt", "to taste"), (" To-Taste ", "salt", "To-Taste"), ("for garnish", "parsley", "for garnish"),
        ("optional", "chilli", "optional"), (nil, "salt, to taste", ""), ("whole", "salt (as needed)", ""), ("", "oil as required.", ""),
        ("tsp", "salt, to taste", nil), ("pinch to taste", "salt", nil), (nil, "salt", nil), ("", "potato taste", nil),
        (nil, "salt to taste and pepper", nil),
    ] as [(String?, String, String?)])
    func isTheWordsWithoutTheNumber(unit: String?, name: String, expected: String?) {
        #expect(RecipeQuantityFormatter.judgedAmount(unit: unit, name: name) == expected)
    }
}
