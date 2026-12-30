import Foundation
import OuroReins
import SpoonjoyCore
@testable import SpoonjoyReins
import Testing

/// Recipe rows say where a shown cover came from, in the web's words (CoverProvenanceBadge in spoonjoy-v2): a cookbook's
/// contents and the Recipes tab put the label in each row's line, a legacy label reads as the web reads it, and a row
/// with no cover, or an AI placeholder this app does not show, says nothing about one.
@MainActor
@Suite("CoverProvenanceRowsJourney", .serialized)
struct CoverProvenanceRowsJourney {
    static let photo = SpoonjoyJourneyKitchen.RecipeSpec(
        "recipe_cp_photo", "Journey Photo Soup CP",
        cover: .init("https://example.test/covers/photo.jpg", sourceType: "chef-upload", provenanceLabel: "Chef photo"),
        steps: [.init("step_cp_photo", title: "Simmer", "Simmer it.")]
    )
    static let placeholder = SpoonjoyJourneyKitchen.RecipeSpec(
        "recipe_cp_placeholder", "Journey Placeholder Rice CP",
        cover: .init("https://example.test/covers/placeholder.jpg", sourceType: "ai-placeholder", provenanceLabel: "AI generated"),
        steps: [.init("step_cp_placeholder", title: "Steam", "Steam it.")]
    )
    static let bare = SpoonjoyJourneyKitchen.RecipeSpec(
        "recipe_cp_bare", "Journey Bare Toast CP",
        steps: [.init("step_cp_bare", title: "Toast", "Toast it.")]
    )

    static var kitchen: SpoonjoyJourneyKitchen {
        SpoonjoyJourneyKitchen(
            recipes: [photo, placeholder, bare],
            cookbooks: [.init("cookbook_cp_shelf", "Journey Covers CP", recipeIDs: [photo.id, placeholder.id, bare.id])]
        )
    }

    static let expectedLines: [String: ReinsValue] = [
        photo.id: "Serves 4 \u{00B7} Original photo",
        placeholder.id: "Serves 4",
        bare.id: "Serves 4",
    ]

    @Test("testCoverProvenanceRowsJourney")
    func testCoverProvenanceRowsJourney() async throws {
        try await headless {
            let app = try await HeadlessApp.launch(Self.kitchen)

            try await app.journey.do("selectTab", ["tab": "recipes"], until: { $0.focus == "recipes" })
            try await app.journey.do("chooseScope", ["scope": "cookbooks"], until: { screen in
                screen.focus == "cookbooks" && screen.state["rows"]?.arrayValue?.contains { $0["title"] == "Journey Covers CP" } == true
            })
            try await app.journey.do("openCookbook", ["id": "cookbook_cp_shelf"], until: { $0.focus == "cookbook" })
            let contents = try #require(app.screen.state["recipes"]?.arrayValue)
            for row in contents {
                let id = try #require(row["id"]?.stringValue)
                #expect(row["line"] == Self.expectedLines[id], "cookbook row \(id)")
                // VoiceOver reads the row's ordinal, title and line, so the cover's origin is heard where it is shown.
                let label = row["label"]?.stringValue ?? ""
                #expect(label.contains("Original photo") == (id == Self.photo.id), "cookbook row \(id) reads \"\(label)\"")
                #expect(!label.contains("AI generated"), "cookbook row \(id) reads \"\(label)\"")
            }

            // The tab still holds the cookbook page: back to the shelf, then to the cook's own recipes.
            try await app.journey.do("goBack", until: { $0.focus == "cookbooks" })
            try await app.journey.do("chooseScope", ["scope": "mine"], until: { screen in
                let listed = Set((screen.state["rows"]?.arrayValue ?? []).compactMap { $0["id"]?.stringValue })
                return screen.context["tabs"]?["selected"] == "recipes" && listed.isSuperset(of: Self.expectedLines.keys)
            })
            let rows = try #require(app.screen.state["rows"]?.arrayValue)
            for id in Self.expectedLines.keys {
                let row = try #require(rows.first { $0["id"]?.stringValue == id }, "Recipes tab lists \(id)")
                let line = row["line"]?.stringValue ?? ""
                let label = row["label"]?.stringValue ?? ""
                if id == Self.photo.id {
                    #expect(line.hasSuffix("\u{00B7} Original photo"), "Recipes tab row \(id): \(line)")
                    #expect(label.contains("Original photo"), "Recipes tab row \(id) reads \"\(label)\"")
                } else {
                    #expect(!line.contains("photo") && !line.contains("AI generated"), "Recipes tab row \(id): \(line)")
                    #expect(!line.isEmpty, "Recipes tab row \(id) has a line")
                    #expect(!label.contains("photo") && !label.contains("AI generated"), "Recipes tab row \(id) reads \"\(label)\"")
                }
            }
        }
    }
}
