import Foundation

public enum RecipePresentation: Hashable, Sendable {
    case detail
    case cook
}

public enum SearchScope: String, Codable, CaseIterable, Hashable, Sendable {
    case all
    case recipes
    case cookbooks
    case chefs
    case shoppingList = "shopping-list"
}

public enum AppSection: Hashable, Sendable {
    case kitchen
    case recipes
    case savedRecipes
    case everyoneRecipes
    case cookbooks
    case plan
    case shoppingList
    case chefs
    case search
    case capture
    case settings
}

public enum AppRoute: Hashable, Sendable {
    case kitchen
    case recipes
    case savedRecipes
    case everyoneRecipes
    case recipeDetail(id: String, presentation: RecipePresentation)
    case recipeEditor(id: String?)
    case recipeCoverControls(id: String)
    case cookbooks
    case cookbookDetail(id: String)
    case chefs
    case profile(identifier: String)
    case profileGraph(identifier: String, direction: ProfileGraphDirection, page: Int)
    /// The meal plan, on the week that holds this day; nil is this week.
    case plan(week: MealPlanDay?)
    case shoppingList
    case search(query: String, scope: SearchScope)
    case capture
    case settings
    case unknownLink

    /// Whether someone who asks for `page` has it in front of them here. A recipe's page is also there while it is cooked
    /// or edited, since the editor may hold changes not saved yet; its cook mode is there only while it is cooked.
    public func shows(_ page: AppRoute) -> Bool {
        switch (self, page) {
        case (.recipeDetail(let shown, .cook), .recipeDetail(let asked, .detail)): shown == asked
        case (.recipeEditor(let shown), .recipeDetail(let asked, .detail)): shown == asked
        case (.recipeCoverControls(let shown), .recipeDetail(let asked, .detail)): shown == asked
        default: self == page
        }
    }

    public var section: AppSection? {
        switch self {
        case .kitchen:
            .kitchen
        case .recipes, .recipeDetail, .recipeEditor, .recipeCoverControls:
            .recipes
        case .savedRecipes:
            .savedRecipes
        case .everyoneRecipes:
            .everyoneRecipes
        case .cookbooks, .cookbookDetail:
            .cookbooks
        case .chefs, .profile, .profileGraph:
            .chefs
        case .plan:
            .plan
        case .shoppingList:
            .shoppingList
        case .search:
            .search
        case .capture:
            .capture
        case .settings:
            .settings
        case .unknownLink:
            nil
        }
    }

    public var selectedRecipeID: String? {
        switch self {
        case .recipeDetail(let id, _), .recipeEditor(.some(let id)), .recipeCoverControls(let id):
            id
        default:
            nil
        }
    }

    public var isCookModeActive: Bool {
        switch self {
        case .recipeDetail(_, .cook):
            true
        default:
            false
        }
    }

    public var stateIdentifier: String {
        switch self {
        case .kitchen:
            "kitchen"
        case .recipes:
            "recipes"
        case .savedRecipes:
            "saved-recipes"
        case .everyoneRecipes:
            "everyone-recipes"
        case .recipeDetail(let id, .detail):
            "recipe:\(id)"
        case .recipeDetail(let id, .cook):
            "recipe-cook:\(id)"
        case .recipeEditor(.some(let id)):
            "recipe-editor:\(id)"
        case .recipeEditor(nil):
            "recipe-editor:new"
        case .recipeCoverControls(let id):
            "recipe-covers:\(id)"
        case .cookbooks:
            "cookbooks"
        case .cookbookDetail(let id):
            "cookbook:\(id)"
        case .chefs:
            "chefs"
        case .profile(let identifier):
            "profile:\(Self.encodedProfileIdentifier(identifier))"
        case .profileGraph(let identifier, let direction, let page):
            "profile-graph:\(Self.encodedProfileIdentifier(identifier)):\(direction.rawValue):\(page)"
        case .plan(let week):
            week.map { "plan:\($0.text)" } ?? "plan"
        case .shoppingList:
            "shopping-list"
        case .search(let query, let scope):
            "search:\(scope.rawValue):\(query)"
        case .capture:
            "capture"
        case .settings:
            "settings"
        case .unknownLink:
            "unknown-link"
        }
    }

    /// The route to reopen on relaunch, or nil to stay on the kitchen. Only places the chef can land on
    /// safely come back: editors, cover controls and unknown links are in-progress or one-shot
    /// surfaces, and a recipe or cookbook that is no longer in the saved kitchen would open an empty page.
    public func restorable(recipeIDs: Set<String>, cookbookIDs: Set<String>) -> AppRoute? {
        switch self {
        case .recipeDetail(let id, _):
            recipeIDs.contains(id) ? self : nil
        case .cookbookDetail(let id):
            cookbookIDs.contains(id) ? self : nil
        case .recipeEditor, .recipeCoverControls, .unknownLink:
            nil
        case .kitchen, .recipes, .savedRecipes, .everyoneRecipes, .cookbooks, .chefs, .profile, .profileGraph,
             .plan, .shoppingList, .search, .capture, .settings:
            self
        }
    }

    public init?(stateIdentifier: String) {
        let parts = stateIdentifier.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        if parts == ["kitchen"] {
            self = .kitchen
        } else if parts == ["recipes"] {
            self = .recipes
        } else if parts == ["saved-recipes"] {
            self = .savedRecipes
        } else if parts == ["everyone-recipes"] {
            self = .everyoneRecipes
        } else if parts.count == 2, parts[0] == "recipe", Self.isSafeID(parts[1]) {
            self = .recipeDetail(id: parts[1], presentation: .detail)
        } else if parts.count == 2, parts[0] == "recipe-cook", Self.isSafeID(parts[1]) {
            self = .recipeDetail(id: parts[1], presentation: .cook)
        } else if parts.count == 2, parts[0] == "recipe-editor", parts[1] == "new" {
            self = .recipeEditor(id: nil)
        } else if parts.count == 2, parts[0] == "recipe-editor", Self.isSafeID(parts[1]) {
            self = .recipeEditor(id: parts[1])
        } else if parts.count == 2, parts[0] == "recipe-covers", Self.isSafeID(parts[1]) {
            self = .recipeCoverControls(id: parts[1])
        } else if parts == ["cookbooks"] {
            self = .cookbooks
        } else if parts.count == 2, parts[0] == "cookbook", Self.isSafeID(parts[1]) {
            self = .cookbookDetail(id: parts[1])
        } else if parts == ["chefs"] {
            self = .chefs
        } else if parts.count == 2, parts[0] == "profile",
                  let identifier = Self.decodedProfileIdentifier(parts[1]) {
            self = .profile(identifier: identifier)
        } else if parts.count == 4,
                  parts[0] == "profile-graph",
                  let identifier = Self.decodedProfileIdentifier(parts[1]),
                  let direction = ProfileGraphDirection(rawValue: parts[2]),
                  let page = Int(parts[3]),
                  page > 0 {
            self = .profileGraph(identifier: identifier, direction: direction, page: page)
        } else if parts == ["plan"] {
            self = .plan(week: nil)
        } else if parts.count == 2, parts[0] == "plan", let week = MealPlanDay(parts[1]) {
            self = .plan(week: week)
        } else if parts == ["shopping-list"] {
            self = .shoppingList
        } else if parts.count >= 3, parts[0] == "search" {
            let rawScope = parts[1]
            let query = parts.dropFirst(2).joined(separator: ":")
            guard query.isEmpty || !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                return nil
            }
            guard let scope = SearchScope(rawValue: rawScope) else {
                return nil
            }
            self = .search(query: query, scope: scope)
        } else if parts == ["capture"] {
            self = .capture
        } else if parts == ["settings"] {
            self = .settings
        } else if parts == ["unknown-link"] {
            self = .unknownLink
        } else {
            return nil
        }
    }

    private static func isSafeID(_ id: String) -> Bool {
        guard id.trimmingCharacters(in: .whitespacesAndNewlines) == id, !id.isEmpty else {
            return false
        }
        guard !id.contains("/"), !id.contains("\\"), !id.contains(".."), id != ".", id != ".." else {
            return false
        }
        return id.range(of: #"^[A-Za-z0-9_-]+$"#, options: .regularExpression) != nil
    }

    public static func encodedProfileIdentifier(_ identifier: String) -> String {
        identifier.addingPercentEncoding(withAllowedCharacters: profileIdentifierAllowedCharacters)!
    }

    public static func decodedProfileIdentifier(_ encodedIdentifier: String) -> String? {
        guard let identifier = encodedIdentifier.removingPercentEncoding,
              isSafeProfileIdentifier(identifier) else {
            return nil
        }
        return identifier
    }

    public static func isSafeProfileIdentifier(_ identifier: String) -> Bool {
        guard identifier.trimmingCharacters(in: .whitespacesAndNewlines) == identifier, !identifier.isEmpty else {
            return false
        }
        guard !identifier.contains("\\"), !identifier.contains(".."), identifier != ".", identifier != ".." else {
            return false
        }
        return true
    }

    private static let profileIdentifierAllowedCharacters = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_.~"))
}
