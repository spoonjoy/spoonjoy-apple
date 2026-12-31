import SpoonjoyCore

/// User-visible copy that journeys assert. Anything else is found by `JourneyID`.
enum JourneyCopy {
    /// The confirmation dialog button that signs out.
    static let signOutConfirm = "Sign Out"
    /// The sign-in screen's welcome (`SignedOutSetupView`), which the Duo's fold check must read.
    static let signInWelcome = "Keep the good recipes close."
    /// The sign-in status after a rejected password (`SignedOutSetupView.passwordSignInFailureMessage`).
    static let wrongPasswordStatus = "Could not sign in. Check your username, password, and connection."
    /// The end of the server sheet's problem when an address answers but is not Spoonjoy (`SpoonjoyServerCheckError`).
    static let notSpoonjoyServer = "answered, but it isn't a Spoonjoy server."

    /// The Kitchen's own title (`KitchenMasthead`), and the line an empty one invites with (`KitchenEmptyHero`).
    static let kitchenTitle = "My Kitchen"
    static let kitchenEmptyTitle = "The table is set"
    /// The line over a chef's handle on their page (`ProfileHero`).
    static let chefEyebrow = "Chef profile"

    // Tab bar items cannot carry accessibility identifiers, so tabs are found by their titles.
    static let kitchenTab = "Kitchen"
    static let recipesTab = "Recipes"
    static let planTab = "Plan"
    static let moveMeal = "Move"
    /// On a planned meal once the server has put its ingredients on the shopping list.
    static let addedToYourList = "Added to your list"
    static let lunch = "Lunch"
    /// Under the week's name until the server's copy of it arrives.
    static let planReading = "Getting this week"
    static let shoppingTab = "Shopping"
    static let searchTab = "Search"
    /// Under Search's title while nothing is typed.
    static let searchEmptySubtitle = "Find something cookable."
    static let mineScope = "Mine"
    static let everyoneScope = "Everyone"
    static let cookbooksScope = "Cookbooks"
    /// Search's scopes, in order.
    static let searchScopes = ["All", "Recipes", "Books", "Chefs", "Shopping"]

    /// The not-found page's message for a recipe link that matches no recipe.
    static let recipeNotFound = "We couldn't find this recipe."
    /// The App Shortcut phrase the Add a recipe sheet teaches (`SpoonjoyAppShortcuts`, CaptureRecipeIntent).
    static let addRecipeSiriPhrase = AddRecipeCopy.siriPhrase
    /// The Kitchen lead's cook button (`RecipeLead`): it says which of the two the recipe is, cooking or not.
    static let startCooking = "Start cooking"
    static let keepCooking = "Keep cooking"
    /// The context menu item that opens a recipe in a window of its own (`OpenInNewWindowButton`).
    static let openInNewWindow = "Open in New Window"
    /// The editor's confirmation for leaving with unsaved changes.
    static let discardChanges = "Discard Changes"
    /// The recipe page's line for one cook (`SpoonCookLogRow.chefLine`).
    static func cooked(by username: String) -> String { "\(username) cooked this" }
}
