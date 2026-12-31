import Foundation

public enum SpotlightIndexType: String, Equatable, Sendable {
    case recipe
    case cookbook
    case spoon
    case shoppingListItem = "shopping-list-item"
    case captureDraft = "capture-draft"
    case chefProfile = "chef-profile"
}

public struct SpotlightIndexDocument: Equatable, Sendable {
    public let type: SpotlightIndexType
    public let id: String
    public let uniqueIdentifier: String
    public let domainIdentifier: String
    public let title: String
    public let contentDescription: String
    public let keywords: [String]
    public let route: AppRoute

    public init(
        type: SpotlightIndexType,
        id: String,
        scope: SpotlightIndexScope,
        title: String,
        contentDescription: String,
        keywords: [String],
        route: AppRoute,
        uniqueIdentifierResourceID: String? = nil
    ) {
        self.type = type
        self.id = id
        uniqueIdentifier = "\(scope.identifierPrefix)|\(type.rawValue)|\(uniqueIdentifierResourceID ?? id)"
        domainIdentifier = "\(scope.domainPrefix).\(type.rawValue)"
        self.title = title
        self.contentDescription = contentDescription
        self.keywords = Self.keywords(type: type, title: title, keywords: keywords)
        self.route = route
    }

    private static func keywords(
        type: SpotlightIndexType,
        title: String,
        keywords: [String]
    ) -> [String] {
        var seen = Set<String>()
        return (["Spoonjoy", type.rawValue, title] + keywords).filter { keyword in
            seen.insert(keyword).inserted
        }
    }
}

public struct SpotlightIndexScope: Equatable, Sendable {
    public let accountID: String
    public let environment: NativeCacheEnvironment
    public let schemaVersion: Int

    public init(
        accountID: String,
        environment: NativeCacheEnvironment,
        schemaVersion: Int = NativeDurableCacheSnapshot.currentSchemaVersion
    ) {
        self.accountID = accountID
        self.environment = environment
        self.schemaVersion = schemaVersion
    }

    public var identifierPrefix: String {
        "\(environment.rawValue)|schema\(schemaVersion)|\(accountScopeComponent)"
    }

    public var domainPrefix: String {
        "\(SpotlightIndexPlan.rootDomainIdentifier).schema\(schemaVersion).\(environment.rawValue).\(accountScopeComponent)"
    }

    private var accountScopeComponent: String {
        "\(Self.safeComponent(accountID))-\(Self.stableFingerprint(accountID))"
    }

    private static func safeComponent(_ value: String) -> String {
        let filtered = value.map { character in
            character.isLetter || character.isNumber || character == "_" || character == "-" ? String(character) : "-"
        }.joined()
        return filtered.isEmpty ? "unbound" : filtered
    }

    private static func stableFingerprint(_ value: String) -> String {
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in value.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 1_099_511_628_211
        }

        let hex = String(hash, radix: 16)
        return String(repeating: "0", count: max(0, 16 - hex.count)) + hex
    }
}

public enum SpotlightIndexPlan {
    /// The domain every document sits under, whichever account, server or schema wrote it. Spotlight removes a domain
    /// together with everything beneath it, so removing this one leaves nothing.
    public static let rootDomainIdentifier = "app.spoonjoy"

    public static let searchableTypes: [SpotlightIndexType] = [
        .recipe,
        .cookbook,
        .shoppingListItem,
        .spoon,
        .captureDraft,
        .chefProfile
    ]

    /// A cookbook is found by the recipes this device knows are in it, which `recipes` and `savedRecipes` tell.
    public static func documents(
        recipes: [Recipe],
        cookbooks: [Cookbook],
        savedRecipes: SavedRecipes?,
        shoppingList: ShoppingListState,
        spoons: [SpoonEntityDescriptor] = [],
        captureDrafts: [CaptureDraftEntityDescriptor] = [],
        chefProfiles: [ChefProfileEntityDescriptor] = [],
        scope: SpotlightIndexScope
    ) -> [SpotlightIndexDocument] {
        recipes.map { document(recipe: $0, scope: scope) } +
            cookbooks.withKnownRecipes(from: recipes, saved: savedRecipes).map { document(cookbook: $0, scope: scope) } +
            shoppingList.activeItems.map { document(shoppingListItem: $0, scope: scope) } +
            spoons.map { document(spoon: $0, scope: scope) } +
            captureDrafts.map { document(captureDraft: $0, scope: scope) } +
            chefProfiles.map { document(chefProfile: $0, scope: scope) }
    }

    public static func document(recipe: Recipe, scope: SpotlightIndexScope) -> SpotlightIndexDocument {
        SpotlightIndexDocument(
            type: .recipe,
            id: recipe.id,
            scope: scope,
            title: recipe.title,
            contentDescription: "Recipe by \(recipe.chef.username). \(recipe.description ?? RecipeServingsLabel.label(recipe.servings) ?? "Ready to cook in Spoonjoy.")",
            keywords: [recipe.chef.username] + recipe.steps.flatMap { step in
                step.ingredients.map(\.name)
            },
            route: .recipeDetail(id: recipe.id, presentation: .detail)
        )
    }

    public static func document(cookbook: Cookbook, scope: SpotlightIndexScope) -> SpotlightIndexDocument {
        SpotlightIndexDocument(
            type: .cookbook,
            id: cookbook.id,
            scope: scope,
            title: cookbook.title,
            contentDescription: "Cookbook by \(cookbook.chef.username) with \(cookbook.recipeCount) \(recipeCountLabel(cookbook.recipeCount)).",
            keywords: [cookbook.chef.username] + cookbook.recipes.map(\.title),
            route: .cookbookDetail(id: cookbook.id)
        )
    }

    public static func document(shoppingListItem item: ShoppingListItem, scope: SpotlightIndexScope) -> SpotlightIndexDocument {
        SpotlightIndexDocument(
            type: .shoppingListItem,
            id: item.id,
            scope: scope,
            title: item.name,
            contentDescription: "Shopping list item in Spoonjoy. \(item.displayQuantity)",
            keywords: [item.name, item.categoryKey ?? "shopping"],
            route: .shoppingList
        )
    }

    public static func document(spoon: SpoonEntityDescriptor, scope: SpotlightIndexScope) -> SpotlightIndexDocument {
        SpotlightIndexDocument(
            type: .spoon,
            id: spoon.spoonID,
            scope: scope,
            title: spoon.title,
            contentDescription: spoon.transferValue.userVisibleSummary,
            keywords: [spoon.recipeTitle, spoon.chefUsername, spoon.subtitle],
            route: spoon.route,
            uniqueIdentifierResourceID: spoonUniqueIdentifierResourceID(spoonID: spoon.spoonID, recipeID: spoon.recipeID)
        )
    }

    public static func document(captureDraft: CaptureDraftEntityDescriptor, scope: SpotlightIndexScope) -> SpotlightIndexDocument {
        SpotlightIndexDocument(
            type: .captureDraft,
            id: captureDraft.captureDraftID,
            scope: scope,
            title: captureDraft.title,
            contentDescription: captureDraft.transferValue.userVisibleSummary,
            keywords: [captureDraft.subtitle, captureDraft.importReadiness.rawValue],
            route: captureDraft.route
        )
    }

    public static func document(chefProfile: ChefProfileEntityDescriptor, scope: SpotlightIndexScope) -> SpotlightIndexDocument {
        SpotlightIndexDocument(
            type: .chefProfile,
            id: chefProfile.profileID,
            scope: scope,
            title: chefProfile.title,
            contentDescription: chefProfile.transferValue.userVisibleSummary,
            keywords: [
                chefProfile.username,
                chefProfile.subtitle,
                chefProfile.interactionSummary ?? ""
            ].filter { !$0.isEmpty },
            route: chefProfile.route
        )
    }

    public static func shoppingListItemUniqueIdentifier(itemID: String, scope: SpotlightIndexScope) -> String {
        "\(scope.identifierPrefix)|\(SpotlightIndexType.shoppingListItem.rawValue)|\(itemID)"
    }

    public static func recipeUniqueIdentifier(recipeID: String, scope: SpotlightIndexScope) -> String {
        "\(scope.identifierPrefix)|\(SpotlightIndexType.recipe.rawValue)|\(recipeID)"
    }

    public static func recipeDomainIdentifier(scope: SpotlightIndexScope) -> String {
        "\(scope.domainPrefix).\(SpotlightIndexType.recipe.rawValue)"
    }

    public static func cookbookUniqueIdentifier(cookbookID: String, scope: SpotlightIndexScope) -> String {
        "\(scope.identifierPrefix)|\(SpotlightIndexType.cookbook.rawValue)|\(cookbookID)"
    }

    public static func cookbookDomainIdentifier(scope: SpotlightIndexScope) -> String {
        "\(scope.domainPrefix).\(SpotlightIndexType.cookbook.rawValue)"
    }

    public static func shoppingListItemDomainIdentifier(scope: SpotlightIndexScope) -> String {
        "\(scope.domainPrefix).\(SpotlightIndexType.shoppingListItem.rawValue)"
    }

    public static func spoonUniqueIdentifier(spoonID: String, scope: SpotlightIndexScope) -> String {
        "\(scope.identifierPrefix)|\(SpotlightIndexType.spoon.rawValue)|\(spoonID)"
    }

    public static func spoonUniqueIdentifier(spoonID: String, recipeID: String, scope: SpotlightIndexScope) -> String {
        "\(scope.identifierPrefix)|\(SpotlightIndexType.spoon.rawValue)|\(spoonUniqueIdentifierResourceID(spoonID: spoonID, recipeID: recipeID))"
    }

    public static func spoonDomainIdentifier(scope: SpotlightIndexScope) -> String {
        "\(scope.domainPrefix).\(SpotlightIndexType.spoon.rawValue)"
    }

    public static func captureDraftUniqueIdentifier(draftID: String, scope: SpotlightIndexScope) -> String {
        "\(scope.identifierPrefix)|\(SpotlightIndexType.captureDraft.rawValue)|\(draftID)"
    }

    public static func captureDraftDomainIdentifier(scope: SpotlightIndexScope) -> String {
        "\(scope.domainPrefix).\(SpotlightIndexType.captureDraft.rawValue)"
    }

    public static func chefProfileUniqueIdentifier(profileID: String, scope: SpotlightIndexScope) -> String {
        "\(scope.identifierPrefix)|\(SpotlightIndexType.chefProfile.rawValue)|\(profileID)"
    }

    public static func chefProfileDomainIdentifier(scope: SpotlightIndexScope) -> String {
        "\(scope.domainPrefix).\(SpotlightIndexType.chefProfile.rawValue)"
    }

    public static func domainIdentifiers(scope: SpotlightIndexScope) -> [String] {
        searchableTypes.map { type in
            "\(scope.domainPrefix).\(type.rawValue)"
        }
    }

    public static func route(uniqueIdentifier: String, scope: SpotlightIndexScope) -> AppRoute {
        let parts = uniqueIdentifier.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 5,
              "\(parts[0])|\(parts[1])|\(parts[2])" == scope.identifierPrefix,
              let type = SpotlightIndexType(rawValue: parts[3]) else {
            return .unknownLink
        }

        let id = parts[4]
        switch type {
        case .recipe:
            guard isSafeObjectID(id) else { return .unknownLink }
            return .recipeDetail(id: id, presentation: .detail)
        case .cookbook:
            guard isSafeObjectID(id) else { return .unknownLink }
            return .cookbookDetail(id: id)
        case .spoon:
            let routeParts = id.split(separator: "~", omittingEmptySubsequences: false).map(String.init)
            guard routeParts.count == 2,
                  isSafeObjectID(routeParts[0]),
                  isSafeObjectID(routeParts[1]) else {
                return .unknownLink
            }
            return .recipeDetail(id: routeParts[1], presentation: .detail)
        case .shoppingListItem:
            guard isSafeObjectID(id) else { return .unknownLink }
            return .shoppingList
        case .captureDraft:
            guard isSafeObjectID(id) else { return .unknownLink }
            return .capture
        case .chefProfile:
            guard AppRoute.isSafeProfileIdentifier(id) else { return .unknownLink }
            return AppRoute.profile(identifier: id)
        }
    }

    private static func recipeCountLabel(_ recipeCount: Int) -> String {
        recipeCount == 1 ? "recipe" : "recipes"
    }

    private static func spoonUniqueIdentifierResourceID(spoonID: String, recipeID: String) -> String {
        "\(spoonID)~\(recipeID)"
    }

    private static func isSafeObjectID(_ id: String) -> Bool {
        !id.isEmpty && id.allSatisfy { character in
            character.isLetter || character.isNumber || character == "_" || character == "-"
        }
    }
}
