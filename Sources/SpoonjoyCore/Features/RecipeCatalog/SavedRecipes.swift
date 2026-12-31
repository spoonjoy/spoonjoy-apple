import Foundation

/// A recipe the cook saved: kept in Saved itself, in some of their cookbooks, or both.
public struct SavedRecipe: Codable, Equatable, Sendable {
    public let summary: RecipeSummary
    /// Kept in Saved itself, not only in a cookbook.
    public let inSaved: Bool
    public let cookbookIDs: [String]

    public init(summary: RecipeSummary, inSaved: Bool, cookbookIDs: [String] = []) {
        self.summary = summary
        self.inSaved = inSaved
        self.cookbookIDs = cookbookIDs
    }

    private struct CookbookReference: Codable {
        let id: String
    }

    private enum CodingKeys: String, CodingKey {
        case inSaved
        case cookbooks
    }

    /// The server sends each recipe's summary with `inSaved` and `cookbooks` beside its own fields.
    public init(from decoder: Decoder) throws {
        summary = try RecipeSummary(from: decoder)
        let container = try decoder.container(keyedBy: CodingKeys.self)
        inSaved = try container.decode(Bool.self, forKey: .inSaved)
        cookbookIDs = try container.decode([CookbookReference].self, forKey: .cookbooks).map(\.id)
    }

    public func encode(to encoder: Encoder) throws {
        try summary.encode(to: encoder)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(inSaved, forKey: .inSaved)
        try container.encode(cookbookIDs.map(CookbookReference.init(id:)), forKey: .cookbooks)
    }
}

/// The cook's Saved, last saved first, as the website's Saved page lists it.
public struct SavedRecipes: Codable, Equatable, Sendable {
    /// What the server called this list, sent back to ask whether anything changed. Nil once a change made here is in
    /// the list, so the next read brings the server's own.
    public let version: String?
    public let recipes: [SavedRecipe]

    public init(version: String?, recipes: [SavedRecipe]) {
        self.version = version
        self.recipes = recipes
    }

    public func recipe(id: String) -> SavedRecipe? {
        recipes.first { $0.summary.id == id }
    }

    /// The list as it will read once the server has these changes. `known` are the recipes on this device, which say
    /// what a recipe newly put in a cookbook looks like, and what one edited since the server sent the list looks like now.
    public func applying(_ changes: [NativeQueuedMutation], known: [Recipe]) -> SavedRecipes {
        let changed = changes.reduce(recipes) { $1.applying(toSaved: $0, known: known) }
        let summaries = Dictionary(known.map { ($0.id, RecipeSummary(recipe: $0)) }, uniquingKeysWith: { first, _ in first })
        return SavedRecipes(version: changed == recipes ? version : nil, recipes: changed.map { recipe in
            SavedRecipe(summary: summaries[recipe.summary.id] ?? recipe.summary, inSaved: recipe.inSaved, cookbookIDs: recipe.cookbookIDs)
        })
    }
}

/// What the server says when asked for Saved.
public enum SavedRecipesAnswer: Equatable, Sendable {
    case list(SavedRecipes)
    /// Nothing changed since the version asked about.
    case unchanged
    /// A self-hosted server from before Saved had an API.
    case unavailable
}

public typealias NativeSavedRecipesFetchOperation = @Sendable (
    _ configuration: APIClientConfiguration,
    _ knownVersion: String?
) async throws -> SavedRecipesAnswer

public enum SavedRecipesRequests {
    public static func list(knownVersion: String?) -> APIRequestBuilder {
        APIRequestSupport.privateRead(
            pathComponents: ["api", "v1", "saved-recipes"],
            queryItems: knownVersion.map { [URLQueryItem(name: "version", value: $0)] } ?? []
        )
    }

    public static func keep(recipeID: String, clientMutationID: String) throws -> APIRequestBuilder {
        try APIRequestSupport.privateJSON(
            method: .put,
            pathComponents: ["api", "v1", "saved-recipes", recipeID],
            body: ["clientMutationId": clientMutationID]
        )
    }

    public static func remove(recipeID: String, clientMutationID: String) throws -> APIRequestBuilder {
        try APIRequestSupport.privateJSONDelete(
            pathComponents: ["api", "v1", "saved-recipes", recipeID],
            clientMutationID: clientMutationID,
            idempotency: .body
        )
    }

    /// Asks the server over `transport`.
    public static func fetch(over transport: any SpoonjoyAPITransport = URLSessionAPITransport()) -> NativeSavedRecipesFetchOperation {
        { configuration, knownVersion in
            do {
                let answer = try await transport.send(list(knownVersion: knownVersion), configuration: configuration, decode: Response.self).data
                guard answer.changed else {
                    return .unchanged
                }
                return .list(SavedRecipes(version: answer.version, recipes: answer.recipes))
            } catch let error as APITransportError where error.statusCode == 404 {
                return .unavailable
            }
        }
    }

    private struct Response: Decodable, Equatable {
        let changed: Bool
        let version: String
        let recipes: [SavedRecipe]

        private enum CodingKeys: CodingKey {
            case changed, version, recipes
        }

        /// A changed list without its recipes is an error: read as an empty one, it would clear the cook's Saved.
        init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            changed = try container.decode(Bool.self, forKey: .changed)
            version = try container.decode(String.self, forKey: .version)
            recipes = try changed ? container.decode([SavedRecipe].self, forKey: .recipes) : []
        }
    }
}

private extension NativeQueuedMutation {
    func applying(toSaved saved: [SavedRecipe], known: [Recipe]) -> [SavedRecipe] {
        switch queueableKind {
        case .savedRecipeKeep:
            changing(saved, known) { SavedRecipe(summary: $0.summary, inSaved: true, cookbookIDs: $0.cookbookIDs) }
        case .savedRecipeRemove:
            changing(saved, known) { SavedRecipe(summary: $0.summary, inSaved: false, cookbookIDs: $0.cookbookIDs) }
        case .cookbookAddRecipe:
            changing(saved, known) { recipe in
                guard let cookbookID, !recipe.cookbookIDs.contains(cookbookID) else {
                    return recipe
                }
                return SavedRecipe(summary: recipe.summary, inSaved: recipe.inSaved, cookbookIDs: recipe.cookbookIDs + [cookbookID])
            }
        case .cookbookRemoveRecipe:
            changing(saved, known, removingCookbook)
        case .cookbookDelete:
            saved.map(removingCookbook).filter(\.isKeptSomewhere)
        case .recipeDelete:
            saved.filter { $0.summary.id != recipeID }
        default:
            saved
        }
    }

    /// Changes this mutation's recipe. One newly kept somewhere goes first, as the last saved; one kept nowhere goes.
    func changing(_ saved: [SavedRecipe], _ known: [Recipe], _ change: (SavedRecipe) -> SavedRecipe) -> [SavedRecipe] {
        let index = saved.firstIndex { $0.summary.id == recipeID }
        // This device's own copy comes first: it has the changes made since this one was queued.
        let summary = known.first { $0.id == recipeID }.map(RecipeSummary.init(recipe:)) ?? savedRecipeSummary
        guard let before = index.map({ saved[$0] }) ?? summary.map({ SavedRecipe(summary: $0, inSaved: false) }) else {
            return saved
        }
        let after = change(before)
        guard after != before else {
            return saved
        }
        var others = saved
        if let index {
            others.remove(at: index)
        }
        if !after.isKeptSomewhere {
            return others
        }
        let isNewlyKept = (after.inSaved && !before.inSaved) || after.cookbookIDs.count > before.cookbookIDs.count
        if let index, !isNewlyKept {
            others.insert(after, at: index)
        } else {
            others.insert(after, at: 0)
        }
        return others
    }

    func removingCookbook(_ recipe: SavedRecipe) -> SavedRecipe {
        SavedRecipe(summary: recipe.summary, inSaved: recipe.inSaved, cookbookIDs: recipe.cookbookIDs.filter { $0 != cookbookID })
    }
}

private extension SavedRecipe {
    var isKeptSomewhere: Bool {
        inSaved || !cookbookIDs.isEmpty
    }
}

public extension NativeShellContentState {
    /// Whether this recipe is kept in Saved itself, or nil when it can't be: the cook's own recipes are already in their
    /// kitchen, and an older self-hosted server has no Saved.
    func inSaved(_ recipe: Recipe) -> Bool? {
        guard let savedRecipes, let sessionAccountID, recipe.chef.id != sessionAccountID else {
            return nil
        }
        return savedRecipes.recipe(id: recipe.id)?.inSaved ?? false
    }
}
