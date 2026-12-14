import Foundation
import Testing
@testable import SpoonjoyCore

/// The native app puts each ingredient in the aisle the web does.
///
/// spoonjoy-v2 publishes its aisle rules and what they answer for each case in
/// `test/fixtures/native-contracts/ingredient-aisles.json` (its `test/contracts/ingredient-aisles.test.ts`). The copy in
/// `docs/source/spoonjoy-v2-ingredient-aisles.json` must match v2's main branch; `scripts/check-v2-ingredient-aisles.rb`
/// checks that in CI, and `ruby scripts/check-v2-ingredient-aisles.rb --update` refreshes it.
@Suite("spoonjoy-v2 ingredient aisles")
struct IngredientAisleContractTests {
    struct Contract: Decodable {
        struct Case: Decodable {
            let name: String
            let categoryKey: String
            let iconKey: String
        }

        let categories: [String: String]
        let cases: [Case]
    }

    static let file = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("docs/source/spoonjoy-v2-ingredient-aisles.json")

    static func contract() throws -> Contract {
        try JSONDecoder().decode(Contract.self, from: Data(contentsOf: file))
    }

    @Test("every case gets the web's aisle and icon")
    func everyCaseMatchesTheWeb() throws {
        let contract = try Self.contract()
        let mismatches = contract.cases.compactMap { expected -> String? in
            let inferred = ShoppingPresentationModel.inferredAffordance(for: expected.name)
            guard inferred.categoryKey != expected.categoryKey || inferred.iconKey != expected.iconKey else { return nil }
            return "\"\(expected.name)\": web \(expected.categoryKey)/\(expected.iconKey), app \(inferred.categoryKey)/\(inferred.iconKey)"
        }

        #expect(contract.cases.count > 100)
        #expect(mismatches.isEmpty, "\(mismatches.count) of \(contract.cases.count) ingredients get another aisle or icon than on the web:\n\(mismatches.joined(separator: "\n"))")
    }

    @Test("aisle labels are the web's")
    func labelsMatchTheWeb() throws {
        let contract = try Self.contract()
        for (key, label) in contract.categories {
            #expect(ShoppingPresentationModel.categoryLabel(forKey: key) == label)
        }
    }

    @Test("chicken stock is in the pantry, as on the web")
    func chickenStockIsPantry() {
        #expect(ShoppingPresentationModel.aisleLabel(forIngredientNamed: "chicken stock") == "Pantry")
    }

    @Test("a note in parentheses and anything after the first comma are left out, and an unclosed parenthesis stays")
    func tokensDropNotesAsTheWebDoes() {
        #expect(IngredientAisleMatch.tokens("Lemon (zested), large") == ["lemon"])
        #expect(IngredientAisleMatch.tokens("Chicken stock (low sodium") == ["chicken", "stock", "low", "sodium"])
    }
}
