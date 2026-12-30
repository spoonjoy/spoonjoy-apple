import Foundation

public struct RecipeCookbookSaveOption: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String

    public init(id: String, title: String) {
        self.id = id
        self.title = title
    }
}

public struct RecipeDetailContext: Equatable, Sendable {
    public let currentChefID: String?
    public let availableCookbooks: [RecipeCookbookSaveOption]
    public let savedInCookbookIDs: Set<String>
    public let hasIngredientsInShoppingList: Bool
    public let now: Date
    /// Nobody is signed in: the page offers only what needs no account.
    public let isGuest: Bool

    public init(
        currentChefID: String?,
        availableCookbooks: [RecipeCookbookSaveOption],
        savedInCookbookIDs: Set<String>,
        hasIngredientsInShoppingList: Bool,
        now: Date,
        isGuest: Bool = false
    ) {
        self.isGuest = isGuest
        self.currentChefID = currentChefID
        self.availableCookbooks = availableCookbooks
        self.savedInCookbookIDs = savedInCookbookIDs
        self.hasIngredientsInShoppingList = hasIngredientsInShoppingList
        self.now = now
    }
}

public enum RecipeDetailReadSurface: Equatable, Hashable, Sendable {
    case identity
    case cover
    case chefAttribution
    case sourceAttribution
    case steps
    case recentSpoons
    case cookLogging
    case cookbookSave
    case shoppingList
    case ownerTools
    case share
    case startCooking
}

public struct RecipeDetailCoverViewModel: Equatable, Sendable {
    public let imageURL: URL?
    public let provenanceLabel: String?
    public let hasRealCover: Bool
    public let noPhotoLabel: String
    public let accessibilityLabel: String

    public init(imageURL: URL?, provenanceLabel: String?, title: String) {
        self.imageURL = imageURL
        self.provenanceLabel = provenanceLabel
        hasRealCover = imageURL != nil
        noPhotoLabel = "Photo not added"
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if imageURL != nil {
            accessibilityLabel = trimmedTitle.isEmpty ? "Recipe cover image" : "\(trimmedTitle) cover image"
        } else {
            accessibilityLabel = trimmedTitle.isEmpty ? noPhotoLabel : "\(trimmedTitle): \(noPhotoLabel)"
        }
    }
}

public struct RecipeDetailSourceAttribution: Equatable, Sendable {
    public let title: String
    public let host: String?
    public let canonicalURL: URL?
    public let chefUsername: String?
    /// The recipe it was forked from, to open; nil once that recipe is deleted.
    public let recipeID: String?

    /// Full credit line, such as "forked from chef · Lemon Herb Rice".
    public var creditLine: String {
        return host.map { "\(forkLine) · \($0)" } ?? forkLine
    }

    /// The fork credit alone, as web's recipe header sets it under "originally from": "forked from chef · Lemon Herb
    /// Rice". The site a recipe came from has its own line.
    public var forkLine: String {
        let source = chefUsername.map { "\(ChefDisplayName.forUsername($0)) · \(title)" } ?? title
        return "forked from \(source)"
    }
}

/// Where an imported recipe came from, as web's recipe header names it: "originally from www.example.com", linking to
/// the page it was imported from.
public struct RecipeDetailSourceLink: Equatable, Sendable {
    public let url: URL
    /// The site's host name, or the whole address when it has none.
    public let label: String

    public init(url: URL) {
        self.url = url
        label = url.host() ?? url.absoluteString
    }
}

public struct RecipeDetailIngredientRow: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let quantity: Double
    public let unit: String?

    public init(ingredient: RecipeIngredient) {
        id = ingredient.id
        name = ingredient.name
        quantity = ingredient.quantity
        unit = ingredient.unit
    }

    /// The amount at the page's scale, in the cook's units (`UnitSystem`): "1 ½ cups", or "355 ml" in metric, and
    /// "to taste" with no number.
    public func quantityText(scaleFactor: Double = 1, unitSystem: UnitSystem = .original) -> String {
        UnitConversion.amountText(in: unitSystem, quantity: quantity * scaleFactor, unit: unit, of: name)
    }

    /// Market aisle the ingredient belongs to, the same label the shopping list files it under.
    public var aisleLabel: String {
        ShoppingPresentationModel.aisleLabel(forIngredientNamed: name)
    }
}

public struct RecipeDetailStepSection: Identifiable, Equatable, Sendable {
    public let id: String
    public let stepNumber: Int
    public let title: String?
    public let body: String
    public let durationMinutes: Int?
    public let dependencies: [RecipeDetailStepDependency]
    public let ingredients: [RecipeDetailIngredientRow]

    public var durationLabel: String? {
        guard let durationMinutes, durationMinutes > 0 else {
            return nil
        }
        return "\(durationMinutes) min"
    }

    public init(step: RecipeStep) {
        id = step.id
        stepNumber = step.stepNum
        title = step.stepTitle
        body = step.description
        durationMinutes = step.duration
        dependencies = step.usingSteps.map(RecipeDetailStepDependency.init(use:))
        ingredients = step.ingredients.map(RecipeDetailIngredientRow.init(ingredient:))
    }
}

public struct RecipeDetailStepDependency: Identifiable, Equatable, Sendable {
    public let id: String
    public let label: String
    public let outputStepNum: Int

    public init(use: RecipeStepOutputUse) {
        id = use.id
        outputStepNum = use.outputStepNum
        if let title = use.outputOfStep.stepTitle {
            label = "Step \(use.outputStepNum): \(title)"
        } else {
            label = "Step \(use.outputStepNum)"
        }
    }
}

public struct RecipeDetailSpoonSummary: Equatable, Sendable {
    public let rows: [RecipeDetailSpoonRow]
}

extension RecipeDetailSpoonSummary {
    init(recipe: Recipe) {
        rows = recipe.recentSpoons
            .filter { $0.deletedAt == nil }
            .map(RecipeDetailSpoonRow.init(spoon:))
    }
}

public struct RecipeDetailSpoonRow: Identifiable, Equatable, Sendable {
    public let id: String
    public let spoon: RecipeDetailRecentSpoon
    public let chefLine: String
    public let note: String?
    public let nextTime: String?
    public let photoURL: URL?

    public init(spoon: RecipeDetailRecentSpoon) {
        id = spoon.id
        self.spoon = spoon
        chefLine = "\(spoon.chef.username) cooked this"
        note = spoon.note
        nextTime = spoon.nextTime
        photoURL = spoon.photoURL
    }
}

public struct RecipeDetailCookbookSaveState: Equatable, Sendable {
    public let availableCookbooks: [RecipeCookbookSaveOption]
    public let savedCookbookIDs: Set<String>

    public init(availableCookbooks: [RecipeCookbookSaveOption], savedCookbookIDs: Set<String>) {
        self.availableCookbooks = availableCookbooks
        self.savedCookbookIDs = savedCookbookIDs
    }

    public func isSaved(in cookbookID: String) -> Bool {
        savedCookbookIDs.contains(cookbookID)
    }
}

public enum RecipeDetailActionID: String, Equatable, Sendable {
    case startCooking
    case logCook
    case saveToCookbook
    case addToShoppingList
    case share
    case fork
    case makeVariation
    case edit
    case manageCovers
    case deleteRecipe
}

public struct RecipeShoppingListActionMetadata: Equatable, Sendable {
    public let recipeID: String
    public let hasIngredientsInShoppingList: Bool

    public init(recipeID: String, hasIngredientsInShoppingList: Bool) {
        self.recipeID = recipeID
        self.hasIngredientsInShoppingList = hasIngredientsInShoppingList
    }
}

public struct RecipeForkActionMetadata: Equatable, Sendable {
    public let label: String
    public let titleOverride: String

    public init(label: String, titleOverride: String) {
        self.label = label
        self.titleOverride = titleOverride
    }
}

public struct RecipeDetailOwnerTools: Equatable, Sendable {
    public let isVisible: Bool
    public let editPath: String
    public let editRoute: AppRoute?
    public let coverControlsRoute: AppRoute?
    public let deleteConfirmation: RecipeActionConfirmationPrompt?
}

public struct RecipeDetailActions: Equatable, Sendable {
    public let availableActionIDs: [RecipeDetailActionID]
    public let startCookingRoute: AppRoute
    public let sharePayload: NativeSharePayload?
    public let chefProfilePath: String
    public let cookbookOptions: [RecipeCookbookSaveOption]
    public let savedCookbookIDs: Set<String>
    public let shoppingListMetadata: RecipeShoppingListActionMetadata
    public let fork: RecipeForkActionMetadata
}

public struct RecipeDetailScreenViewModel: Equatable, Sendable {
    public internal(set) var recipe: Recipe
    public let id: String
    public let title: String
    public let description: String?
    public let chefAttribution: String
    public let servingsLabel: String?
    public let cover: RecipeDetailCoverViewModel
    public let sourceAttribution: RecipeDetailSourceAttribution?
    public let sourceLink: RecipeDetailSourceLink?
    /// The site an imported recipe came from when its address can't be opened: "originally from example.com", as
    /// plain text.
    public let unlinkedSourceHost: String?
    public let stepSections: [RecipeDetailStepSection]
    public internal(set) var spoonSummary: RecipeDetailSpoonSummary
    public let cookbookSave: RecipeDetailCookbookSaveState
    public let hasIngredientsInShoppingList: Bool
    public let actionContext: RecipeDetailContext
    public let ownerTools: RecipeDetailOwnerTools
    public let actions: RecipeDetailActions
    public let offlineIndicator: OfflineIndicatorState
    public let supportedReadSurfaces: [RecipeDetailReadSurface]

    public init(
        result: RecipeCatalogDetailResult,
        context: RecipeDetailContext,
        freshnessPolicy: NativeCacheFreshnessPolicy = .offlineProductContract
    ) {
        let recipe = result.recipe
        self.recipe = recipe
        id = recipe.id
        title = recipe.title
        description = recipe.description
        chefAttribution = "By \(recipe.chef.displayName)"
        servingsLabel = Self.servingsLabel(recipe.servings)
        cover = RecipeDetailCoverViewModel(
            imageURL: recipe.displayCoverImageURL,
            provenanceLabel: recipe.displayCoverProvenanceLabel,
            title: recipe.title
        )
        sourceAttribution = recipe.attribution.sourceRecipe.map { sourceRecipe in
            RecipeDetailSourceAttribution(
                title: sourceRecipe.title ?? "Original recipe",
                host: recipe.attribution.sourceHost,
                canonicalURL: sourceRecipe.safeCanonicalURL,
                chefUsername: sourceRecipe.chef?.username,
                recipeID: sourceRecipe.deleted ? nil : sourceRecipe.id
            )
        }
        sourceLink = recipe.attribution.sourceURL.map(RecipeDetailSourceLink.init(url:))
        let host = recipe.attribution.sourceHost?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        unlinkedSourceHost = sourceLink == nil && !host.isEmpty ? host : nil
        stepSections = recipe.steps.map(RecipeDetailStepSection.init(step:))
        spoonSummary = RecipeDetailSpoonSummary(recipe: recipe)
        cookbookSave = RecipeDetailCookbookSaveState(
            availableCookbooks: context.availableCookbooks,
            savedCookbookIDs: context.savedInCookbookIDs
        )
        hasIngredientsInShoppingList = context.hasIngredientsInShoppingList
        actionContext = context
        let isOwner = context.currentChefID == recipe.chef.id
        // The server's canonical URL can point at another host (QA); fall back to the recipe's web address
        // so Share is always offered.
        let sharePayload = (try? NativeSharePayload.publicRecipe(recipe))
            ?? NativeSharePayload.publicRoute(.recipeDetail(id: recipe.id, presentation: .detail))
        let deleteConfirmation = RecipeActionConfirmationPrompt(
            title: "Delete \(recipe.title)?",
            message: "This removes the recipe from your kitchen and syncs the deletion across your devices.",
            confirmButtonTitle: "Delete Recipe",
            isDestructive: true
        )
        ownerTools = RecipeDetailOwnerTools(
            isVisible: isOwner,
            editPath: "/recipes/\(recipe.id)/edit",
            editRoute: isOwner ? .recipeEditor(id: recipe.id) : nil,
            coverControlsRoute: isOwner ? .recipeCoverControls(id: recipe.id) : nil,
            deleteConfirmation: isOwner ? deleteConfirmation : nil
        )
        actions = RecipeDetailActions(
            availableActionIDs: Self.actionIDs(isOwner: isOwner, isGuest: context.isGuest, canShare: sharePayload != nil),
            startCookingRoute: .recipeDetail(id: recipe.id, presentation: .cook),
            sharePayload: sharePayload,
            chefProfilePath: "/users/\(recipe.chef.username)",
            cookbookOptions: context.availableCookbooks,
            savedCookbookIDs: context.savedInCookbookIDs,
            shoppingListMetadata: RecipeShoppingListActionMetadata(
                recipeID: recipe.id,
                hasIngredientsInShoppingList: context.hasIngredientsInShoppingList
            ),
            fork: RecipeForkActionMetadata(
                label: isOwner ? "Make a variation" : "Fork",
                titleOverride: isOwner ? "\(recipe.title), my version" : recipe.title
            )
        )
        offlineIndicator = result.offlineIndicator(now: context.now, freshnessPolicy: freshnessPolicy)
        supportedReadSurfaces = [
            .identity,
            .cover,
            .chefAttribution,
            .sourceAttribution,
            .steps,
            .recentSpoons,
            .cookLogging,
            .cookbookSave,
            .shoppingList,
            .ownerTools,
            .share,
            .startCooking
        ]
    }

    public init(recipe: Recipe) {
        self.init(
            result: RecipeCatalogDetailResult(
                recipe: recipe,
                source: .cache(serverRevision: .updatedAt(recipe.updatedAt), lastValidatedAt: .distantPast)
            ),
            context: RecipeDetailContext(
                currentChefID: nil,
                availableCookbooks: recipe.cookbooks.map { RecipeCookbookSaveOption(id: $0.id, title: $0.title) },
                savedInCookbookIDs: Set(recipe.cookbooks.map(\.id)),
                hasIngredientsInShoppingList: false,
                now: Date()
            )
        )
    }

    private static func servingsLabel(_ servings: String?) -> String? {
        RecipeServingsLabel.label(servings)
    }

    private static func actionIDs(isOwner: Bool, isGuest: Bool, canShare: Bool) -> [RecipeDetailActionID] {
        if isGuest {
            return canShare ? [.startCooking, .share] : [.startCooking]
        }
        var actions: [RecipeDetailActionID] = [
            .startCooking,
            .logCook,
            .saveToCookbook,
            .addToShoppingList
        ]
        if canShare {
            actions.append(.share)
        }

        if isOwner {
            actions.append(contentsOf: [
                .makeVariation,
                .edit,
                .manageCovers,
                .deleteRecipe
            ])
            return actions
        }

        actions.append(.fork)
        return actions
    }
}
