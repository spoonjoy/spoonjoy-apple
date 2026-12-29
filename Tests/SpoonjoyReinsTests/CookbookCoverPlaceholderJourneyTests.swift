import Foundation
import OuroReins
import SpoonjoyCore
@testable import SpoonjoyReins
import Testing

/// A cookbook's cover never shows an AI placeholder as a photo, the rule each recipe row already follows. The kitchen
/// sends each cookbook's cover as the server does: the first images of its recipes, AI placeholders included. The
/// shelf and the cookbook's page show the next image instead, or the cookbook's initial when none is left, and an AI
/// image a chef made stays.
@MainActor
@Suite("CookbookCoverPlaceholderJourney", .serialized)
struct CookbookCoverPlaceholderJourney {
    static let placeholderURL = "https://example.test/covers/cc-placeholder.jpg"
    static let photoURL = "https://example.test/covers/cc-photo.jpg"
    static let generatedURL = "https://example.test/covers/cc-generated.jpg"

    static let rice = SpoonjoyJourneyKitchen.RecipeSpec(
        "recipe_cc_rice", "Journey Placeholder Rice CC",
        cover: .init(placeholderURL, sourceType: "ai-placeholder", provenanceLabel: "AI generated"),
        steps: [.init("step_cc_rice", title: "Steam", "Steam it.")]
    )
    static let soup = SpoonjoyJourneyKitchen.RecipeSpec(
        "recipe_cc_soup", "Journey Photo Soup CC",
        cover: .init(photoURL, sourceType: "chef-upload", provenanceLabel: "Chef photo"),
        steps: [.init("step_cc_soup", title: "Simmer", "Simmer it.")]
    )
    static let stew = SpoonjoyJourneyKitchen.RecipeSpec(
        "recipe_cc_stew", "Journey Generated Stew CC",
        cover: .init(generatedURL, sourceType: "ai-generated", provenanceLabel: nil),
        steps: [.init("step_cc_stew", title: "Braise", "Braise it.")]
    )

    static let mixed = SpoonjoyJourneyKitchen.CookbookSpec("cookbook_cc_mixed", "Journey Mixed Covers CC", recipeIDs: [rice.id, soup.id, stew.id])
    static let placeholderOnly = SpoonjoyJourneyKitchen.CookbookSpec(
        "cookbook_cc_placeholder", "Journey Placeholder Cover CC", recipeIDs: [rice.id], sentWithRecipes: false
    )
    static let generatedOnly = SpoonjoyJourneyKitchen.CookbookSpec(
        "cookbook_cc_generated", "Journey Generated Cover CC", recipeIDs: [stew.id], sentWithRecipes: false
    )

    static var kitchen: SpoonjoyJourneyKitchen {
        SpoonjoyJourneyKitchen(recipes: [rice, soup, stew], cookbooks: [mixed, placeholderOnly, generatedOnly])
    }

    static let expectedCovers: [String: ReinsValue] = [
        mixed.id: .string(photoURL),
        placeholderOnly.id: .null,
        generatedOnly.id: .string(generatedURL),
    ]

    @Test("testCookbookCoverPlaceholderJourney")
    func testCookbookCoverPlaceholderJourney() async throws {
        try await headless {
            let app = try await HeadlessApp.launch(Self.kitchen)

            try await app.journey.do("selectTab", ["tab": "recipes"], until: { $0.focus == "recipes" })
            try await app.journey.do("chooseScope", ["scope": "cookbooks"], until: { screen in
                let listed = Set((screen.state["rows"]?.arrayValue ?? []).compactMap { $0["id"]?.stringValue })
                return screen.focus == "cookbooks" && listed.isSuperset(of: Self.expectedCovers.keys)
            })
            let rows = try #require(app.screen.state["rows"]?.arrayValue)
            for (id, expected) in Self.expectedCovers {
                let row = try #require(rows.first { $0["id"]?.stringValue == id }, "the shelf lists \(id)")
                #expect(row["cover"] == expected, "shelf cover of \(id)")
            }

            try await app.journey.do("openCookbook", ["id": .string(Self.mixed.id)], until: { $0.focus == "cookbook" })
            #expect(app.screen.state["cover"] == Self.expectedCovers[Self.mixed.id], "the mixed cookbook's page cover")
        }
    }
}
