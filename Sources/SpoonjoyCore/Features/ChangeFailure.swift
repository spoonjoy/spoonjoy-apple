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

    static func isGone(_ error: (any Error)?) -> Bool {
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
        let cookbookGone = "This cookbook is no longer there. Go back to see your cookbooks."
        let eitherGone = "The recipe or the cookbook is no longer there. Go back and open the cookbook again."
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
    public let clientMutationID: String
    /// What was to be done, such as "add Limes".
    let change: String

    /// `list` names the item. `recipeTitle` names the recipe whose ingredients were being added, where it is known.
    public init(
        _ action: ShoppingSurfaceAction,
        in list: ShoppingListState?,
        recipeTitle: String? = nil,
        reason: String? = nil,
        error: (any Error)? = nil
    ) {
        var gone: String? = "It's no longer on your list. Add it again if you still need it."
        switch action {
        case .addItem(let name, _, _, _, _, let mutationID):
            let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            (clientMutationID, itemID, change, gone) = (mutationID, nil, "add \(name.isEmpty ? "the item" : name)", nil)
        case .setItemChecked(let id, let checked, let mutationID):
            let name = list?.item(id: id)?.name ?? "the item"
            (clientMutationID, itemID, change) = (mutationID, id, checked ? "move \(name) to Basket" : "move \(name) back to Need")
        case .deleteItem(let id, let mutationID, _):
            (clientMutationID, itemID, change) = (mutationID, id, "remove \(list?.item(id: id)?.name ?? "the item")")
        case .addRecipeIngredients(_, _, _, let mutationID):
            (clientMutationID, itemID, change) = (mutationID, nil, "add \(recipeTitle ?? "the recipe") to your list")
            gone = "The recipe was deleted or is no longer shared with you. Choose another recipe."
        case .clearCompleted(let mutationID, _):
            (clientMutationID, itemID, change, gone) = (mutationID, nil, "clear the checked items", nil)
        case .clearAll(let mutationID, _):
            (clientMutationID, itemID, change, gone) = (mutationID, nil, "clear your list", nil)
        }
        var reason = reason
        if case .blocked(let blocked)? = error as? ShoppingMutationCoordinatorError { reason = blocked }
        let failure = ChangeFailure("Couldn't \(change)", reason: reason, error: error, gone: gone)
        (title, message, canRetry) = (failure.title, failure.message, failure.canRetry)
    }

    /// What another screen, or Siri, says about an add the list shows but couldn't save. True until it is saved.
    public static let unsavedAwayFromList = "It's on your shopping list but not saved yet. Open the list and choose Retry before you close Spoonjoy."

    /// What another screen says when something couldn't be added to the list.
    public static func awayFromList(_ action: ShoppingSurfaceAction, recipeTitle: String? = nil, error: any Error) -> String {
        if error as? ShoppingMutationCoordinatorError == .unsaved { return unsavedAwayFromList }
        let failure = ShoppingChangeFailure(action, in: nil, recipeTitle: recipeTitle, error: error)
        return "\(failure.title). \(failure.message)"
    }

    /// Whether starting `other` takes this failure's place: another change to the same item, or the same add or clear.
    public func isReplaced(by other: ShoppingChangeFailure) -> Bool {
        itemID == nil ? change == other.change : itemID == other.itemID
    }
}

/// A failure the shopping list shows, and what its Retry does.
public struct ShoppingFailureNotice: Equatable, Identifiable, Sendable {
    public enum Retry: Equatable, Sendable {
        case none
        /// Makes the change that failed again.
        case sameChange
        /// Finishes a change the list already shows: saves it, or checks that the server has it.
        case recovery
    }

    /// The change it is about.
    public let id: String
    /// The item it was for, or nil for an add or a clear.
    public let itemID: String?
    public let title: String
    public let message: String
    public let retry: Retry
    /// The change may have been made; nothing says it failed.
    public let isUnconfirmed: Bool

    /// Everything the list has to say. `failures` are changes made on this list; `feedback` may be about one of them, or
    /// about a change made elsewhere. A change waiting on Retry is always said, since nothing else finishes it. One
    /// turned down elsewhere waits until this list has nothing of its own to say or do.
    public static func notices(
        failures: [ShoppingChangeFailure],
        feedback: ShoppingMutationFeedback?,
        isChanging: Bool
    ) -> [ShoppingFailureNotice] {
        let own = failures.map(ShoppingFailureNotice.init)
        guard let feedback, feedback.isFinishedByRecovery || own.isEmpty && !isChanging else { return own }
        return [ShoppingFailureNotice(feedback)] + own
    }

    private init(_ failure: ShoppingChangeFailure) {
        (id, itemID, title, message) = (failure.clientMutationID, failure.itemID, failure.title, failure.message)
        retry = failure.canRetry ? .sameChange : .none
        isUnconfirmed = false
    }

    private init(_ feedback: ShoppingMutationFeedback) {
        (id, itemID) = (feedback.identity?.clientMutationID ?? "feedback", feedback.identity?.itemID)
        (title, message) = (feedback.title, feedback.message)
        retry = feedback.isFinishedByRecovery ? .recovery : .none
        isUnconfirmed = feedback.state == .recovering
    }
}
