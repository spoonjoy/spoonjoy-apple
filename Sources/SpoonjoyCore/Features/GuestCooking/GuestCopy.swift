/// What a page says to someone who is not signed in.
public enum GuestCopy {
    public static let signInLine = "Sign in to save or fork this recipe, log your cook, or add the ingredients to your list."
}

/// Why a guest's recipe page has no recipe to show, and the one thing to do about it.
public enum GuestRecipeFailure: Equatable, Sendable {
    /// The server answers the same for a private recipe as for one that is gone.
    case missing
    case unavailable

    public init(_ error: Error) {
        self = RecipePageFailure.message(for: error).isMissing ? .missing : .unavailable
    }

    public var message: String {
        switch self {
        case .missing: RecipePageFailure.notFound
        case .unavailable: RecipePageFailure.unavailable
        }
    }

    public var guidance: String {
        switch self {
        case .missing: "It may be private, or it may have been removed. If it's yours, sign in to open it."
        case .unavailable: "Check your connection, then try again."
        }
    }

    public var actionTitle: String {
        switch self {
        case .missing: "Sign in"
        case .unavailable: "Try again"
        }
    }
}
