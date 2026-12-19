import Foundation
import Testing
@testable import SpoonjoyCore

/// A cookbook's cover follows the app's rule that an AI placeholder never shows as a photo. The server sends a cookbook's
/// cover as bare image addresses, AI placeholders included, so the kitchen's own synced recipes say which address is
/// one. Only an exact, unambiguous match is left out; everything else shows in its order, and the cookbook as synced
/// keeps every address.
@MainActor
@Suite("Cookbook cover placeholders")
struct CookbookCoverPlaceholderTests {
    private static let chef = ChefSummary(id: "chef_ari", username: "ari")
    private static let placeholder = URL(string: "https://example.test/covers/placeholder.jpg")!
    private static let photo = URL(string: "https://example.test/covers/photo.jpg")!
    private static let generated = URL(string: "https://example.test/covers/generated.jpg")!
    private static let shared = URL(string: "https://example.test/covers/shared.jpg")!
    private static let untyped = URL(string: "https://example.test/covers/untyped.jpg")!
    private static let unknown = URL(string: "https://example.test/covers/unknown.jpg")!

    private static let rice = recipe("recipe_rice", cover: placeholder, type: .aiPlaceholder)
    private static let soup = recipe("recipe_soup", cover: photo, type: .chefUpload)

    @Test("a synced cookbook with no recipes shows its next photo instead of a kitchen recipe's AI placeholder")
    func syncedCookbookSkipsAKitchenPlaceholder() throws {
        let synced = Self.cookbook("cookbook_synced", cover: [Self.placeholder, Self.photo], recipes: [])

        let row = try #require(CookbookShelfSnapshot.rows(cookbooks: [synced], recipes: [Self.rice, Self.soup]).first)
        #expect(row.cover.imageURLs == [Self.photo])
        #expect(row.cover.primaryImageURL == Self.photo)

        let viewModel = Self.viewModel(cookbooks: [synced], kitchen: [Self.rice, Self.soup])
        #expect(viewModel.list.rows.first?.cover.primaryImageURL == Self.photo)

        // The cookbook as synced still holds every address, so a later sync can say otherwise.
        #expect(CookbookSummary(cookbook: synced).cover.imageURLs == [Self.placeholder, Self.photo])
        let encoded = String(decoding: try JSONEncoder().encode(synced), as: UTF8.self)
        #expect(encoded.contains("placeholder.jpg"))
    }

    @Test("a cookbook whose only images are AI placeholders shows its initial")
    func placeholderOnlyCookbookShowsItsInitial() throws {
        let synced = Self.cookbook("cookbook_placeholder", cover: [Self.placeholder], recipes: [])

        let row = try #require(CookbookShelfSnapshot.rows(cookbooks: [synced], recipes: [Self.rice]).first)
        #expect(row.cover.primaryImageURL == nil)
        #expect(row.cover.presentation == .textOnly)
    }

    @Test("only an exact, unambiguous AI placeholder is left out")
    func onlyAnUnambiguousPlaceholderIsLeftOut() throws {
        let kitchen = [
            Self.rice,
            Self.soup,
            Self.recipe("recipe_stew", cover: Self.generated, type: .aiGenerated),
            Self.recipe("recipe_shared_placeholder", cover: Self.shared, type: .aiPlaceholder),
            Self.recipe("recipe_shared_photo", cover: Self.shared, type: .chefUpload),
            Self.recipe("recipe_untyped", cover: Self.untyped, type: nil),
        ]
        let synced = Self.cookbook(
            "cookbook_mixed",
            cover: [Self.unknown, Self.placeholder, Self.generated, Self.shared, Self.untyped, Self.photo],
            recipes: []
        )

        let row = try #require(CookbookShelfSnapshot.rows(cookbooks: [synced], recipes: kitchen).first)
        #expect(row.cover.imageURLs == [Self.unknown, Self.generated, Self.shared, Self.untyped, Self.photo])
        #expect(row.cover.primaryImageURL == Self.unknown)
    }

    @Test("a cookbook page also reads its own recipes, and a conflict keeps the image")
    func cookbookPageReadsItsOwnRecipes() throws {
        let pageOnly = Self.recipe("recipe_page_only", cover: Self.shared, type: .aiPlaceholder)
        let opened = Self.cookbook(
            "cookbook_page",
            cover: [Self.placeholder, Self.photo],
            recipes: [RecipeSummary(recipe: Self.rice), RecipeSummary(recipe: Self.soup)]
        )
        let conflicting = Self.cookbook(
            "cookbook_conflict",
            cover: [Self.shared, Self.photo],
            recipes: [RecipeSummary(recipe: pageOnly)]
        )
        let kitchenSaysPhoto = Self.recipe("recipe_kitchen_photo", cover: Self.shared, type: .chefUpload)
        let viewModel = Self.viewModel(cookbooks: [opened, conflicting], kitchen: [kitchenSaysPhoto])

        #expect(viewModel.showCachedDetail(id: opened.id))
        #expect(viewModel.detail?.cover.imageURLs == [Self.photo])

        #expect(viewModel.showCachedDetail(id: conflicting.id))
        #expect(viewModel.detail?.cover.imageURLs == [Self.shared, Self.photo])
    }

    @Test("an edit builds the cookbook's cover from images the app shows")
    func editedCoverUsesShownImages() {
        let cookbook = Self.cookbook("cookbook_edit", cover: [Self.photo], recipes: [RecipeSummary(recipe: Self.soup)])
        let add = NativeQueuedMutation.cookbookAddRecipe(
            cookbookID: cookbook.id,
            recipeID: Self.rice.id,
            clientMutationID: "cm_add_rice",
            createdAt: "2026-12-19T19:00:00.000Z"
        )
        let added = add.applyingOptimisticCookbookMutation(to: [cookbook], fallbackChef: Self.chef, recipes: [Self.rice, Self.soup], now: "2026-12-19T19:00:01.000Z")
        #expect(added.first?.cover.imageURLs.compactMap { $0 } == [Self.photo])

        let both = Self.cookbook("cookbook_edit", cover: [Self.photo, Self.placeholder], recipes: [RecipeSummary(recipe: Self.soup), RecipeSummary(recipe: Self.rice)])
        let remove = NativeQueuedMutation.cookbookRemoveRecipe(
            cookbookID: both.id,
            recipeID: Self.soup.id,
            clientMutationID: "cm_remove_soup",
            createdAt: "2026-12-19T19:00:02.000Z"
        )
        let removed = remove.applyingOptimisticCookbookMutation(to: [both], fallbackChef: Self.chef, recipes: [Self.rice, Self.soup], now: "2026-12-19T19:00:03.000Z")
        #expect(removed.first?.cover.primaryImageURL == nil)
    }

    private static func viewModel(cookbooks: [Cookbook], kitchen: [Recipe]) -> CookbookSurfaceViewModel {
        let source = CookbookSurfaceDataSource.live(requestID: "cookbook-cover-test", validatedAt: Date(timeIntervalSince1970: 1_780_010_000))
        let viewModel = CookbookSurfaceViewModel(
            repository: CookbookShelfSnapshot.repository(cookbooks: cookbooks, recipes: kitchen, source: source),
            context: CookbookSurfaceContext(currentChefID: chef.id, currentChef: chef, coverEvidence: CookbookCoverEvidence(recipes: kitchen)),
            queuedMutations: [],
            conflicts: [],
            connectivity: .online,
            now: { Date(timeIntervalSince1970: 1_780_010_000) },
            timestamp: { "2026-12-19T19:00:00.000Z" }
        )
        viewModel.apply(page: CookbookShelfSnapshot.page(cookbooks: cookbooks, source: source))
        return viewModel
    }

    private static func recipe(_ id: String, cover: URL?, type: RecipeCoverSourceType?) -> Recipe {
        let canonicalURL = URL(string: "https://spoonjoy.app/recipes/\(id)")!
        return Recipe(
            id: id,
            title: "Recipe \(id)",
            description: nil,
            servings: "4",
            chef: chef,
            coverImageURL: cover,
            coverProvenanceLabel: nil,
            coverSourceType: type,
            coverVariant: nil,
            href: "/recipes/\(id)",
            canonicalURL: canonicalURL,
            attribution: RecipeAttribution(creditText: "Recipe by ari", canonicalURL: canonicalURL, sourceURLRaw: nil, sourceHost: nil, sourceRecipe: nil),
            createdAt: "2026-12-19T18:00:00.000Z",
            updatedAt: "2026-12-19T18:00:00.000Z",
            steps: [],
            cookbooks: []
        )
    }

    private static func cookbook(_ id: String, cover: [URL?], recipes: [RecipeSummary]) -> Cookbook {
        let canonicalURL = URL(string: "https://spoonjoy.app/cookbooks/\(id)")!
        return Cookbook(
            id: id,
            title: "Cookbook \(id)",
            chef: chef,
            recipeCount: max(recipes.count, 1),
            cover: CookbookCover(imageURLs: cover),
            href: "/cookbooks/\(id)",
            canonicalURL: canonicalURL,
            attribution: CookbookAttribution(creditText: "Cookbook by ari", canonicalURL: canonicalURL),
            createdAt: "2026-12-19T18:00:00.000Z",
            updatedAt: "2026-12-19T18:00:00.000Z",
            recipes: recipes
        )
    }
}
