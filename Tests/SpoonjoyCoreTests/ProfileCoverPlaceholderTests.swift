import Foundation
import SpoonjoyCore
import Testing

/// A chef's page draws the covers its profile summaries carry. The profile API sends no cover source type, only the
/// label, and the server labels exactly one kind "AI generated": an AI placeholder, which this app never draws as food
/// photography. So these summaries drop a cover labelled exactly that, and keep every other cover as sent: one with no
/// label, or a label this build does not know, is drawn.
@Suite("Profile cover placeholders")
struct ProfileCoverPlaceholderTests {
    static let placeholder = "https://example.test/covers/placeholder.jpg"
    static let photo = "https://example.test/covers/photo.jpg"
    static let spoonPhoto = "https://example.test/spoons/cooked.jpg"

    static func recipe(_ id: String, cover: String?, label: String?) -> [String: Any] {
        [
            "id": id, "title": id, "description": NSNull(), "servings": "4",
            "coverImageUrl": cover as Any? ?? NSNull(), "coverProvenanceLabel": label as Any? ?? NSNull(),
            "href": "/recipes/\(id)", "canonicalUrl": "https://spoonjoy.app/recipes/\(id)",
        ]
    }

    static func spoon(_ id: String, photo: String?, cover: String?, label: String?) -> [String: Any] {
        [
            "id": id, "cookedAt": NSNull(), "photoUrl": photo as Any? ?? NSNull(), "note": NSNull(), "nextTime": NSNull(),
            "chef": ["id": "chef_cp", "username": "cp", "photoUrl": NSNull()],
            "recipe": ["id": "recipe_\(id)", "title": "Recipe \(id)", "chefId": "chef_cp"],
            "coverImageUrl": cover as Any? ?? NSNull(), "coverProvenanceLabel": label as Any? ?? NSNull(),
        ]
    }

    static func decode<T: Decodable>(_ type: T.Type, _ object: Any) throws -> T {
        try JSONDecoder().decode(type, from: JSONSerialization.data(withJSONObject: object))
    }

    @Test("a chef's recipe rows draw no AI placeholder, and every other cover as sent")
    func recipeRows() throws {
        let rows = try Self.decode([ProfileRecipeSummary].self, [
            Self.recipe("placeholder", cover: Self.placeholder, label: "AI generated"),
            Self.recipe("photo", cover: Self.photo, label: "Chef photo"),
            Self.recipe("unlabelled", cover: Self.photo, label: nil),
            Self.recipe("unknown", cover: Self.photo, label: "Garden photo"),
        ])
        #expect(rows[0].coverImageURL == nil)
        #expect(rows[0].coverProvenanceLabel == nil)
        #expect(rows[1].coverImageURL == URL(string: Self.photo))
        #expect(rows[2].coverImageURL == URL(string: Self.photo))
        #expect(rows[3].coverImageURL == URL(string: Self.photo))
    }

    @Test("a chef's cookbook shows its first recipe photo, passing over an AI placeholder")
    func cookbookPreviewSkipsPlaceholder() throws {
        let cookbook = try Self.decode(ProfileCookbookSummary.self, [
            "id": "cookbook_cp", "title": "Covers", "recipeCount": 2,
            "recipes": [
                [
                    "id": "placeholder", "title": "placeholder", "coverImageUrl": Self.placeholder, "coverProvenanceLabel": "AI generated",
                    "href": "/recipes/placeholder", "canonicalUrl": "https://spoonjoy.app/recipes/placeholder",
                ],
                [
                    "id": "photo", "title": "photo", "coverImageUrl": Self.photo, "coverProvenanceLabel": "Original photo",
                    "href": "/recipes/photo", "canonicalUrl": "https://spoonjoy.app/recipes/photo",
                ],
            ],
            "href": "/cookbooks/cookbook_cp", "canonicalUrl": "https://spoonjoy.app/cookbooks/cookbook_cp",
        ])
        #expect(cookbook.coverImageURL == URL(string: Self.photo))
    }

    @Test("a cook keeps its own photo, and never falls back to an AI placeholder or takes its label")
    func cookedRows() throws {
        let spoons = try Self.decode([ProfileRecentSpoon].self, [
            Self.spoon("with_photo", photo: Self.spoonPhoto, cover: Self.placeholder, label: "AI generated"),
            Self.spoon("placeholder_only", photo: nil, cover: Self.placeholder, label: "AI generated"),
            Self.spoon("cover_only", photo: nil, cover: Self.photo, label: "Original photo"),
        ])
        #expect(spoons[0].photoURL == URL(string: Self.spoonPhoto))
        #expect(spoons[0].coverImageURL == nil)
        #expect(spoons[0].coverProvenanceLabel == nil)
        #expect(spoons[1].photoURL == nil)
        #expect(spoons[1].coverImageURL == nil)
        #expect(spoons[2].coverImageURL == URL(string: Self.photo))
    }
}
