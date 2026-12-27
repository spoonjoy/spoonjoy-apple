import Foundation
import Testing
@testable import SpoonjoyCore

@Suite("What a change that failed says")
struct ChangeFailureTests {
    private static let gone = refusal(code: "not_found", status: 404, message: "Shopping list item has been removed; create or restore it with POST /api/v1/shopping-list/items")

    private static func refusal(code: String = "validation_error", status: Int = 400, message: String, field: String? = nil) -> APITransportError {
        APITransportError(
            kind: .apiError,
            requestID: "req",
            statusCode: status,
            apiError: APIError(requestID: "req", code: code, message: message, status: status, details: field.map { ["field": .string($0)] } ?? [:]),
            retryDecision: .doNotRetry
        )
    }

    private static func detail() throws -> CookbookDetailViewModel {
        let cookbook = try CookbookFixtureCatalog.decodeFromBundle().cookbooks[0]
        let base = try RecipeFixtureCatalog.decodeFromBundle().recipes[1]
        let other = Recipe(
            id: "recipe_outside",
            title: "Focaccia",
            description: nil,
            servings: nil,
            chef: base.chef,
            coverImageURL: nil,
            coverProvenanceLabel: nil,
            coverSourceType: nil,
            coverVariant: nil,
            href: "/recipes/recipe_outside",
            canonicalURL: base.canonicalURL,
            attribution: base.attribution,
            createdAt: base.createdAt,
            updatedAt: base.updatedAt,
            steps: [],
            cookbooks: [],
            recentSpoons: []
        )
        return CookbookDetailViewModel(
            result: CookbookSurfaceDetailResult(cookbook: cookbook, source: .live(requestID: "req", validatedAt: .now), availableRecipes: [RecipeSummary(recipe: other)]),
            context: CookbookSurfaceContext(currentChefID: cookbook.chef.id),
            queuedMutations: [],
            conflicts: [],
            connectivity: .online,
            now: { .now },
            timestamp: { "2026-06-26T00:00:00.000Z" }
        )
    }

    @Test("a cookbook change that fails names what it was for and is said where it was asked for")
    func cookbookChanges() throws {
        let detail = try Self.detail()
        let inside = try #require(detail.recipes.first)
        let outside = try #require(detail.ownerTools.availableRecipes.first)

        let rename = detail.failure(of: .rename(title: "New", clientMutationID: "a"))
        #expect(rename.place == .rename)
        #expect(rename.title == "Couldn't rename \(detail.title)")
        #expect(rename.message == "Try again in a moment.")

        let add = detail.failure(of: .addRecipe(recipeID: outside.id, clientMutationID: "b"), error: Self.gone)
        #expect(add.place == .addRecipe)
        #expect(add.title == "Couldn't add \(outside.title)")
        #expect(add.message == "The recipe or the cookbook is no longer there.")
        #expect(detail.failure(of: .addRecipe(recipeID: "missing", clientMutationID: "b")).title == "Couldn't add the recipe")

        let remove = detail.failure(of: .removeRecipe(recipeID: inside.id, clientMutationID: "c", confirmation: .confirmed), error: Self.gone)
        #expect(remove.place == .recipe(id: inside.id))
        #expect(remove.title == "Couldn't remove \(inside.title)")
        #expect(remove.message == "The recipe or the cookbook is no longer there.")
        #expect(detail.failure(of: .removeRecipe(recipeID: "missing", clientMutationID: "c", confirmation: .confirmed)).title == "Couldn't remove the recipe")

        let delete = detail.failure(of: .deleteCookbook(clientMutationID: "d", confirmation: .confirmed), error: Self.gone)
        #expect(delete.place == .delete)
        #expect(delete.title == "Couldn't delete \(detail.title)")
        #expect(delete.message == "This cookbook is no longer there.")

        #expect(detail.failure(of: .create(title: "Brunch", clientMutationID: "e")) == CookbookChangeFailure(creating: "Brunch"))
    }

    @Test("a new cookbook that can't be made says why, in words for a cook")
    func newCookbook() {
        let duplicate = Self.refusal(message: "You already have a cookbook with this title", field: "title")
        let taken = CookbookChangeFailure(creating: " Brunch ", error: duplicate)
        #expect(taken.place == .create)
        #expect(taken.title == "Couldn't create Brunch")
        #expect(taken.message == "You already have a cookbook with this title.")

        let blank = CookbookChangeFailure(creating: " ", reason: "Enter a cookbook title.")
        #expect(blank.title == "Couldn't create the cookbook")
        #expect(blank.message == "Enter a cookbook title.")
    }

    @Test("the server's words are shown only when they are about what the cook typed", arguments: [
        (refusal(message: "Already used.", field: "title"), "Already used."),
        (refusal(message: "title: Please remove language that breaks Spoonjoy's community rules (spoonjoy.app/terms)."), "Please remove language that breaks Spoonjoy's community rules (spoonjoy.app/terms)."),
        (refusal(message: "title must be at most 200 characters"), "The title must be at most 200 characters."),
        (refusal(message: "clientMutationId must be a nonblank string"), "Try again in a moment."),
        (refusal(code: "insufficient_scope", status: 403, message: "Missing required scope: kitchen:write"), "Try again in a moment."),
        (refusal(code: "internal_error", status: 500, message: "Internal error"), "Try again in a moment."),
    ])
    func serverWords(error: APITransportError, message: String) {
        #expect(CookbookChangeFailure(creating: "Brunch", error: error).message == message)
    }

    @Test("a shopping change that fails names the item, and offers a retry only when one could work")
    func shoppingChanges() throws {
        let list = try ShoppingListState.decodeFromBundle()
        let check = ShoppingChangeFailure(.setItemChecked(itemID: "item_lemons", checked: true, clientMutationID: "a"), in: list)
        #expect(check.itemID == "item_lemons")
        #expect(check.title == "Couldn't move lemons to Basket")
        #expect(check.message == "Try again in a moment.")
        #expect(check.canRetry)

        let uncheck = ShoppingChangeFailure(.setItemChecked(itemID: "item_lemons", checked: false, clientMutationID: "a"), in: list, error: Self.gone)
        #expect(uncheck.title == "Couldn't move lemons back to Need")
        #expect(uncheck.message == "It's no longer on your list.")
        #expect(!uncheck.canRetry)
        let missing = ShoppingChangeFailure(.setItemChecked(itemID: "x", checked: true, clientMutationID: "a"), in: list, error: KitchenStateError.itemNotFound("x"))
        #expect(missing.title == "Couldn't move the item to Basket")
        #expect(missing.message == "It's no longer on your list.")

        let delete = ShoppingChangeFailure(.deleteItem(itemID: "item_lemons", clientMutationID: "b", confirmation: .confirmed), in: list)
        #expect(delete.itemID == "item_lemons")
        #expect(delete.title == "Couldn't remove lemons")
        #expect(ShoppingChangeFailure(.deleteItem(itemID: "x", clientMutationID: "b", confirmation: .confirmed), in: nil).title == "Couldn't remove the item")

        let recipe = ShoppingSurfaceAction.addRecipeIngredients(recipeID: "r", scaleFactor: 1, recipeIngredients: [], clientMutationID: "c")
        #expect(ShoppingChangeFailure(recipe, in: list, recipeTitle: "Lemon Pasta").title == "Couldn't add Lemon Pasta to your list")
        let deletedRecipe = ShoppingChangeFailure(recipe, in: list, error: Self.gone)
        #expect(deletedRecipe.itemID == nil)
        #expect(deletedRecipe.title == "Couldn't add the recipe to your list")
        #expect(deletedRecipe.message == "The recipe was deleted or is no longer shared with you.")

        #expect(ShoppingChangeFailure(.clearCompleted(clientMutationID: "d", confirmation: .confirmed), in: list).title == "Couldn't clear the checked items")
        let clear = ShoppingChangeFailure(.clearAll(clientMutationID: "e", confirmation: .confirmed), in: list, error: Self.gone)
        #expect(clear.title == "Couldn't clear your list")
        #expect(clear.message == "Try again in a moment.")

        let blocked = ShoppingChangeFailure(
            .addItem(name: "Limes", quantity: nil, unit: nil, categoryKey: nil, iconKey: nil, clientMutationID: "f"),
            in: list,
            error: ShoppingMutationCoordinatorError.blocked("Sign in to change your list.")
        )
        #expect(blocked.title == "Couldn't add Limes")
        #expect(blocked.message == "Sign in to change your list.")
        #expect(!blocked.canRetry)
    }

    private static func feedback(_ retryIntent: ShoppingMutationRetryIntent, state: ShoppingMutationFeedbackState = .failed) -> ShoppingMutationFeedback {
        ShoppingMutationFeedback(
            identity: ShoppingSurfaceMutationIdentity(kind: .setItemChecked, clientMutationID: "a", itemID: "item_lemons"),
            state: state,
            title: "Feedback",
            message: "Why.",
            retryIntent: retryIntent
        )
    }

    @Test("the shopping list shows the newest failure, and Retry only does what that failure needs")
    func shoppingNotice() throws {
        let failure = ShoppingChangeFailure(.clearAll(clientMutationID: "b", confirmation: .confirmed), in: nil)
        let blocked = ShoppingChangeFailure(.clearAll(clientMutationID: "b", confirmation: .confirmed), in: nil, reason: "No.")
        let refused = Self.feedback(.resubmitWithNewID(nil))
        let unsaved = Self.feedback(.persistAlreadyAppliedBatch(["a"]))

        #expect(ShoppingFailureNotice(failure: nil, feedback: nil, isChanging: false) == nil)
        let own = try #require(ShoppingFailureNotice(failure: failure, feedback: refused, isChanging: true))
        #expect(own.title == "Couldn't clear your list")
        #expect(own.message == "Try again in a moment.")
        #expect(own.itemID == nil)
        #expect(own.retry == .sameChange)
        #expect(!own.isUnconfirmed)
        #expect(ShoppingFailureNotice(failure: blocked, feedback: nil, isChanging: false)?.retry == ShoppingFailureNotice.Retry.none)

        // Refused while another screen, or Siri, made the change: this list has nothing to make again.
        let elsewhere = try #require(ShoppingFailureNotice(failure: nil, feedback: refused, isChanging: false))
        #expect(elsewhere.title == "Feedback")
        #expect(elsewhere.message == "Why.")
        #expect(elsewhere.itemID == "item_lemons")
        #expect(elsewhere.retry == .none)

        // Changes already on the list but not saved: making the last one again would add it twice.
        #expect(ShoppingFailureNotice(failure: failure, feedback: unsaved, isChanging: false)?.retry == .recovery)
        #expect(ShoppingFailureNotice(failure: failure, feedback: unsaved, isChanging: true)?.retry == .recovery)
        #expect(ShoppingFailureNotice(failure: blocked, feedback: unsaved, isChanging: false)?.message == "No.")
        #expect(ShoppingFailureNotice(failure: nil, feedback: unsaved, isChanging: true) == nil)
        #expect(ShoppingFailureNotice(failure: nil, feedback: Self.feedback(.reconcileOnly(nil), state: .recovering), isChanging: false)?.isUnconfirmed == true)
    }
}
