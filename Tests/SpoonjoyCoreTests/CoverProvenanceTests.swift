import Foundation
import SpoonjoyCore
import Testing

/// The cover label as the web's badge words it (spoonjoy-v2 CoverProvenanceBadge), and the row line it ends.
@Suite("Cover provenance")
struct CoverProvenanceTests {
    @Test("a cover label reads as the web reads it, and an empty one is no label")
    func displayLabel() {
        #expect(CoverProvenance.displayLabel(nil) == nil)
        #expect(CoverProvenance.displayLabel("  ") == nil)
        #expect(CoverProvenance.displayLabel("Chef photo") == "Original photo")
        #expect(CoverProvenance.displayLabel("Editorialized chef photo") == "Editorial photo")
        #expect(CoverProvenance.displayLabel("Spoonjoy cookbook") == "Saved cover")
        #expect(CoverProvenance.displayLabel("on the counter") == "Saved cover")
        #expect(CoverProvenance.displayLabel(" Imported cover ") == "Imported cover")
    }

    @Test("a row line joins what it has with a middle dot, and VoiceOver hears the title first")
    func rowLine() {
        #expect(RecipeRowLine.join([nil, "  "]) == nil)
        #expect(RecipeRowLine.join(["Serves 4", nil, " Original photo "]) == "Serves 4 \u{00B7} Original photo")
        #expect(RecipeRowLine.spoken(title: "Soup", line: nil) == "Soup")
        #expect(RecipeRowLine.spoken(title: "Soup", line: "Serves 4") == "Soup, Serves 4")
    }

    @Test("a chef's recipe row ends with its shown cover's label, and says nothing of a cover it does not show")
    func chefRecipeRowLine() {
        let canonical = URL(string: "https://spoonjoy.app/recipes/r")!
        let photo = ProfileRecipeSummary(
            id: "r", title: "Soup", description: "Bright", servings: "4",
            coverImageURL: URL(string: "https://example.test/photo.jpg"), coverProvenanceLabel: "Chef photo",
            href: "/recipes/r", canonicalURL: canonical
        )
        let bare = ProfileRecipeSummary(
            id: "r", title: "Soup", description: nil, servings: "4",
            coverImageURL: nil, coverProvenanceLabel: "Chef photo",
            href: "/recipes/r", canonicalURL: canonical
        )
        #expect(photo.rowLine == "Bright \u{00B7} Serves 4 \u{00B7} Original photo")
        #expect(bare.rowLine == "Serves 4")
    }
}
