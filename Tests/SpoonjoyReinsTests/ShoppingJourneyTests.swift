import Foundation
import OuroReins
import SpoonjoyCore
@testable import SpoonjoyReins
import Testing

/// Headless journey for the Shopping List's Add from recipe: it opens over the list, and closing it or picking a recipe
/// comes back to the list (#226: it left for the Search tab, with no way back).
@MainActor
@Suite("ShoppingJourney", .serialized)
struct ShoppingJourneyTests {
    private func names(_ screen: ReinsScreen) -> [String] {
        screen.state["items"]?.arrayValue?.compactMap { $0["name"]?.stringValue } ?? []
    }

    @Test func testAddFromRecipeStaysOnTheListAndAddsItsIngredients() async throws {
        try await headless {
            // No signal, as in a shop: the ingredients wait on the device.
            var fixtures = SpoonjoyReinsFixtures()
            let noSignal = APITransportError(kind: .offline, requestID: nil, statusCode: nil, apiError: nil, retryDecision: .doNotRetry)
            fixtures.apiTransport = { _ in SpoonjoyScriptedAPITransport { _, _ in throw noSignal } }
            let app = try await HeadlessApp.launch(UnitsJourneyTests.kitchen, fixtures: fixtures)
            try await app.journey.do("selectTab", ["tab": "shopping"], until: { $0.focus == "shopping" })
            #expect(!names(app.screen).contains("flour"))

            try await app.journey.do("addFromRecipe", until: { $0.focus == "shoppingRecipePicker" })
            try await app.journey.do("close", until: { $0.focus == "shopping" })
            #expect(!names(app.screen).contains("flour"))

            try await app.journey.do("addFromRecipe", until: { $0.focus == "shoppingRecipePicker" })
            try await app.journey.do("addIngredients", ["id": .string(UnitsJourneyTests.recipe)], until: { $0.focus == "shopping" })
            #expect(names(app.screen).contains("flour"))
            #expect(names(app.screen).contains("garlic"))

            try await app.relaunch()
            try await app.journey.do("selectTab", ["tab": "shopping"], until: { $0.focus == "shopping" })
            #expect(names(app.screen).contains("flour"))
        }
    }
}
