import Foundation

/// A change that wasn't made, in the cook's words: what didn't happen, then why, or what to do about it.
struct ChangeFailure: Equatable, Sendable {
    static let tryAgain = "Try again in a moment."

    let title: String
    let message: String
    /// Whether making the same change again could work.
    let canRetry: Bool

    /// `reason` is why it can't be done, when the app knows. Otherwise `error` says why: `gone` when what the change
    /// was for no longer exists, or the server's words about what the cook typed.
    init(_ title: String, reason: String? = nil, error: (any Error)? = nil, gone: String? = nil) {
        self.title = title
        let known = reason ?? (Self.isGone(error) ? gone : Self.wordsAboutTyping(in: error))
        message = known ?? Self.tryAgain
        canRetry = known == nil
    }

    private static func isGone(_ error: (any Error)?) -> Bool {
        if case .itemNotFound? = error as? KitchenStateError { return true }
        return (error as? APITransportError)?.statusCode == 404
    }

    /// What the server says is wrong with a title, name, quantity or unit. Its other refusals are written for
    /// developers, so they aren't shown.
    private static func wordsAboutTyping(in error: (any Error)?) -> String? {
        guard let refusal = (error as? APITransportError)?.apiError, refusal.code == "validation_error" else { return nil }
        let words = refusal.message
        guard refusal.details["field"] == nil else { return words.hasSuffix(".") ? words : words + "." }
        for field in ["title", "name", "quantity", "unit"] where words.hasPrefix(field) {
            let rest = words.dropFirst(field.count)
            return rest.hasPrefix(": ") ? String(rest.dropFirst(2)) : "The \(words)."
        }
        return nil
    }
}

/// A cookbook change that wasn't made, and where on the cookbook's page it was asked for, so it is said there.
public struct CookbookChangeFailure: Equatable, Sendable {
    public enum Place: Equatable, Sendable {
        case create
        case rename
        case addRecipe
        /// The row of the recipe that couldn't be removed.
        case recipe(id: String)
        case delete
    }

    public let place: Place
    public let title: String
    public let message: String

    /// A new cookbook that couldn't be made.
    public init(creating cookbookTitle: String, reason: String? = nil, error: (any Error)? = nil) {
        let name = cookbookTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        self.init(.create, ChangeFailure("Couldn't create \(name.isEmpty ? "the cookbook" : name)", reason: reason, error: error))
    }

    init(_ place: Place, _ failure: ChangeFailure) {
        self.place = place
        title = failure.title
        message = failure.message
    }
}

extension CookbookDetailViewModel {
    /// Why a change to this cookbook wasn't made. `reason` is why the plan was turned down; `error` is what came back.
    public func failure(of action: CookbookSurfaceAction, reason: String? = nil, error: (any Error)? = nil) -> CookbookChangeFailure {
        let cookbookGone = "This cookbook is no longer there."
        let eitherGone = "The recipe or the cookbook is no longer there."
        switch action {
        case .create(let newTitle, _):
            return CookbookChangeFailure(creating: newTitle, reason: reason, error: error)
        case .rename:
            return CookbookChangeFailure(.rename, ChangeFailure("Couldn't rename \(title)", reason: reason, error: error, gone: cookbookGone))
        case .deleteCookbook:
            return CookbookChangeFailure(.delete, ChangeFailure("Couldn't delete \(title)", reason: reason, error: error, gone: cookbookGone))
        case .addRecipe(let recipeID, _):
            let name = (ownerTools.availableRecipes + cookbook.recipes).first { $0.id == recipeID }?.title ?? "the recipe"
            return CookbookChangeFailure(.addRecipe, ChangeFailure("Couldn't add \(name)", reason: reason, error: error, gone: eitherGone))
        case .removeRecipe(let recipeID, _, _):
            let name = cookbook.recipes.first { $0.id == recipeID }?.title ?? "the recipe"
            return CookbookChangeFailure(.recipe(id: recipeID), ChangeFailure("Couldn't remove \(name)", reason: reason, error: error, gone: eitherGone))
        }
    }
}

/// A shopping list change that wasn't made.
public struct ShoppingChangeFailure: Equatable, Sendable {
    /// The item it was for, so it is said at the item's row. Nil for an add or a clear.
    public let itemID: String?
    public let title: String
    public let message: String
    /// Whether making the same change again could work.
    public let canRetry: Bool

    /// `list` names the item. `recipeTitle` names the recipe whose ingredients were being added, where it is known.
    public init(
        _ action: ShoppingSurfaceAction,
        in list: ShoppingListState?,
        recipeTitle: String? = nil,
        reason: String? = nil,
        error: (any Error)? = nil
    ) {
        let what: String
        var gone: String? = "It's no longer on your list."
        switch action {
        case .addItem(let name, _, _, _, _, _):
            let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            (itemID, what, gone) = (nil, "add \(name.isEmpty ? "the item" : name)", nil)
        case .setItemChecked(let id, let checked, _):
            let name = list?.item(id: id)?.name ?? "the item"
            (itemID, what) = (id, checked ? "move \(name) to Basket" : "move \(name) back to Need")
        case .deleteItem(let id, _, _):
            (itemID, what) = (id, "remove \(list?.item(id: id)?.name ?? "the item")")
        case .addRecipeIngredients:
            (itemID, what) = (nil, "add \(recipeTitle ?? "the recipe") to your list")
            gone = "The recipe was deleted or is no longer shared with you."
        case .clearCompleted:
            (itemID, what, gone) = (nil, "clear the checked items", nil)
        case .clearAll:
            (itemID, what, gone) = (nil, "clear your list", nil)
        }
        var reason = reason
        if case .blocked(let blocked)? = error as? ShoppingMutationCoordinatorError { reason = blocked }
        let failure = ChangeFailure("Couldn't \(what)", reason: reason, error: error, gone: gone)
        (title, message, canRetry) = (failure.title, failure.message, failure.canRetry)
    }
}

/// The one failure the shopping list shows, and what its Retry does.
public struct ShoppingFailureNotice: Equatable, Sendable {
    public enum Retry: Equatable, Sendable {
        case none
        /// Makes the change that failed again.
        case sameChange
        /// Finishes a change the list already shows: saves it, or checks that the server has it.
        case recovery
    }

    public let itemID: String?
    public let title: String
    public let message: String
    public let retry: Retry
    /// The change may have been made; nothing says it failed.
    public let isUnconfirmed: Bool

    /// `failure` is this list's own last change. `feedback` can be older, or about a change made elsewhere, so it waits
    /// while a change is under way; but changes that are shown and not saved come before a failure retrying would
    /// make twice.
    public init?(failure: ShoppingChangeFailure?, feedback: ShoppingMutationFeedback?, isChanging: Bool) {
        let isUnsaved = feedback?.state == .failed && feedback?.isFinishedByRecovery == true
        if let failure, !(isUnsaved && failure.canRetry) {
            (itemID, title, message) = (failure.itemID, failure.title, failure.message)
            retry = failure.canRetry ? .sameChange : .none
            isUnconfirmed = false
        } else if let feedback, failure != nil || !isChanging {
            (itemID, title, message) = (feedback.identity?.itemID, feedback.title, feedback.message)
            retry = feedback.isFinishedByRecovery ? .recovery : .none
            isUnconfirmed = feedback.state == .recovering
        } else {
            return nil
        }
    }
}
