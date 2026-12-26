import Foundation
import Testing
@testable import SpoonjoyCore

@Suite("Kitchen page layout: the hero, Cooking now and the index never name a recipe twice")
struct KitchenPageLayoutTests {
    private let pasta = CookingNowTests.recipe("pasta", title: "Pasta", cover: nil)
    private let soup = CookingNowTests.recipe("soup", title: "Soup", cover: nil)
    private let bread = CookingNowTests.recipe("bread", title: "Bread", cover: nil)

    private func cook(_ recipeID: String, at updatedAt: String) throws -> CookModeProgress {
        try CookingNowTests.progress(recipeID: recipeID, steps: ["\(recipeID)-1", "\(recipeID)-2"], active: 1, ingredients: [], checked: [], updatedAt: updatedAt)
    }

    @Test("the cook on the counter leads the hero, and Cooking now and the index leave it out")
    func counterCookLeads() throws {
        let progress = ["soup": try cook("soup", at: "2026-10-25T09:00:00Z"), "bread": try cook("bread", at: "2026-10-25T08:00:00Z")]
        let entries = [
            CookingNowTests.entry("soup", stepIndex: 1, stepCount: 2, touched: 0),
            CookingNowTests.entry("bread", stepIndex: 1, stepCount: 2, touched: -60),
        ]
        let layout = KitchenPageLayout(recipes: [pasta, soup, bread], cookProgress: { progress[$0] }, cookingNow: entries)

        #expect(layout.counterCook?.recipeID == "soup")
        #expect(layout.leadRecipe?.id == "soup")
        #expect(layout.cookingNow.map(\.recipeID) == ["bread"])
        #expect(layout.indexedRecipes.map(\.id) == ["pasta", "bread"])

        // Another device finished the soup: the server's list dropped it, so it leaves the counter here too.
        let ended = KitchenPageLayout(recipes: [pasta, soup, bread], cookProgress: { progress[$0] }, cookingNow: [entries[1]])
        #expect(ended.counterCook?.recipeID == "bread")
        #expect(ended.cookingNow.isEmpty)
    }

    @Test("with nothing cooking the kitchen's first recipe leads, and a row another device put on the stove for it stays off Cooking now")
    func firstRecipeLeads() {
        // These recipes were all saved at the same moment, so the highest id comes first.
        let led = KitchenPageLayout(recipes: [pasta, soup], cookProgress: { _ in nil }, cookingNow: [CookingNowTests.entry("soup", stepIndex: 1, stepCount: 2, touched: 0)])
        #expect(led.counterCook == nil)
        #expect(led.leadRecipe?.id == "soup")
        #expect(led.indexedRecipes.map(\.id) == ["pasta"])
        #expect(led.cookingNow.isEmpty)

        let empty = KitchenPageLayout(recipes: [], cookProgress: { _ in nil }, cookingNow: [])
        #expect(empty.leadRecipe == nil)
        #expect(empty.indexedRecipes.isEmpty)
    }

    @Test("recipes go newest update first, comparing times as moments whatever their precision, with a time that is no date last")
    func recipeOrderComparesMoments() {
        let recipe = { (id: String, updatedAt: String) in
            KitchenCounterContractTests.recipe(.init(id: id, createdAt: "2026-10-01T00:00:00Z", updatedAt: updatedAt))
        }
        let ordered = KitchenRecipeOrder.sorted([
            recipe("whole-second", "2026-10-01T12:00:00Z"),
            recipe("undated", "not a date"),
            recipe("half-past", "2026-10-01T12:00:00.500Z"),
            recipe("same-moment", "2026-10-01T12:00:00.000Z"),
        ])
        #expect(ordered.map(\.id) == ["half-past", "whole-second", "same-moment", "undated"])
    }

    @Test("the board merges and shows the kitchen's covers, and the switcher leads with the newest row")
    func boardAndSwitcher() throws {
        let cover = URL(string: "https://spoonjoy.app/covers/soup.jpg")!
        let local = [
            CookingNowTests.entry("soup", stepIndex: 1, stepCount: 2, touched: 0, cover: URL(string: "https://spoonjoy.app/stand-in.jpg")),
            CookingNowTests.entry("bread", stepIndex: 1, stepCount: 2, touched: -60),
        ]
        let board = CookingNowBoard.board(
            server: [],
            serverFetchedAt: nil,
            local: local,
            recipes: [CookingNowTests.recipe("soup", title: "Soup", cover: cover)],
            now: CookingNowTests.now
        )
        #expect(board.map(\.recipeID) == ["soup", "bread"])
        #expect(board.first?.coverURL == cover)
        #expect(CookingNowBoard.switcherLead(board)?.recipeID == "soup")
        #expect(CookingNowBoard.switcherLead([]) == nil)
    }
}
