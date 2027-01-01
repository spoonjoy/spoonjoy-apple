import Foundation

public struct RecipeCatalogEmptyState: Equatable, Sendable, ExpressibleByStringLiteral {
    public let title: String
    public let message: String
    public let systemImage: String

    public init(title: String, message: String, systemImage: String) {
        self.title = title
        self.message = message
        self.systemImage = systemImage
    }

    public init(stringLiteral value: String) {
        self = Self.state(forTitle: value)
    }

    public static let noRecipes = RecipeCatalogEmptyState(
        title: "No recipes yet",
        message: "Start your recipe box with the dishes you actually cook.",
        systemImage: "book"
    )

    /// My Recipes found nothing: it searches the title, description, servings, cook and ingredients.
    public static let noMatches = RecipeCatalogEmptyState(
        title: "No matching recipes",
        message: "Try another title, ingredient, serving size, or description.",
        systemImage: "magnifyingglass"
    )

    /// Saved found nothing: it searches the recipes' own fields, their cooks and the cook's cookbooks they are in.
    public static let noSavedMatches = RecipeCatalogEmptyState(
        title: "No matching saved recipes",
        message: "Try a different cookbook, chef, or recipe term.",
        systemImage: "magnifyingglass"
    )

    /// Everyone's Recipes found nothing: the server's public list matches only titles and descriptions.
    public static let noEveryoneMatches = RecipeCatalogEmptyState(
        title: "No matching recipes yet",
        message: "Try another word from a recipe's title or description.",
        systemImage: "magnifyingglass"
    )

    public static let noSavedRecipes = RecipeCatalogEmptyState(
        title: "No saved recipes yet",
        message: "Recipes you save will appear here.",
        systemImage: "bookmark"
    )

    /// The cook's cookbooks hold recipes this device doesn't know of: the server's list can't be reached, or an older
    /// self-hosted server has none to send.
    public static let savedNotLoaded = RecipeCatalogEmptyState(
        title: "Your saved list hasn't loaded",
        message: "The recipes you saved to your cookbooks are still there.",
        systemImage: "bookmark"
    )

    /// The server's list can't be reached and no cookbook holds a recipe, so whether anything is saved isn't known.
    public static let savedNotLoadedAndCookbooksEmpty = RecipeCatalogEmptyState(
        title: savedNotLoaded.title,
        message: "",
        systemImage: "bookmark"
    )

    /// A sync is on its way to the server's list.
    public static let loadingSaved = RecipeCatalogEmptyState(
        title: "Loading saved recipes",
        message: "Opening the recipes you saved.",
        systemImage: "book"
    )

    /// Everyone's Recipes is on its way from the server.
    public static let loadingEveryone = RecipeCatalogEmptyState(
        title: "Loading recipes",
        message: "Opening every kitchen's recipes.",
        systemImage: "book"
    )

    /// Everyone's Recipes couldn't be had from the server, and this device has nothing to show instead.
    public static let everyoneNotLoaded = RecipeCatalogEmptyState(
        title: "Everyone's recipes haven't loaded",
        message: "Spoonjoy couldn't get them from the server.",
        systemImage: "globe"
    )

    /// The list is still on its way, so nothing is known about what is in it.
    public var isLoading: Bool {
        self == .loadingSaved || self == .loadingEveryone
    }

    private static func state(forTitle title: String) -> RecipeCatalogEmptyState {
        switch title {
        case noRecipes.title:
            noRecipes
        case noMatches.title:
            noMatches
        case noSavedMatches.title:
            noSavedMatches
        case noEveryoneMatches.title:
            noEveryoneMatches
        case noSavedRecipes.title:
            noSavedRecipes
        case savedNotLoaded.title:
            savedNotLoaded
        default:
            RecipeCatalogEmptyState(title: title, message: "", systemImage: "book")
        }
    }
}

public struct RecipeCatalogRowViewModel: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String?
    public let chefLine: String
    /// "In" and the cook's cookbooks the recipe is in, on a Saved row; nil elsewhere.
    public let cookbooksLine: String?
    public let servingsLabel: String?
    public let coverImageURL: URL?
    public let coverProvenanceLabel: String?
    public let openRoute: AppRoute
    /// The recipe's public page, for Share.
    public let shareURL: URL

    public init(summary: RecipeSummary, cookbooks: [String] = []) {
        id = summary.id
        title = summary.title
        subtitle = summary.description
        chefLine = "By \(summary.chef.displayName)"
        cookbooksLine = cookbooks.isEmpty ? nil : "In \(cookbooks.joined(separator: ", "))"
        servingsLabel = Self.servingsLabel(summary.servings)
        coverImageURL = summary.displayCoverImageURL
        coverProvenanceLabel = summary.displayCoverProvenanceLabel
        openRoute = .recipeDetail(id: summary.id, presentation: .detail)
        shareURL = summary.attribution.canonicalURL
    }

    /// The row's line: its description, who wrote it, the cook's cookbooks it is in, its servings, then where its
    /// shown cover came from.
    public var line: String? {
        RecipeRowLine.join([subtitle, chefLine, cookbooksLine, servingsLabel, CoverProvenance.displayLabel(coverProvenanceLabel)])
    }

    /// What VoiceOver reads for the row.
    public var accessibilityLabel: String {
        RecipeRowLine.spoken(title: title, line: line)
    }

    private static func servingsLabel(_ servings: String?) -> String? {
        RecipeServingsLabel.label(servings)
    }
}

public struct RecipeCatalogState: Equatable, Sendable {
    public let query: String
    public let limit: Int
    public let cursor: PaginationCursor?
    public let nextCursor: PaginationCursor?
    public let hasMore: Bool
    /// False when this device may not know every recipe in the list (`RecipeCatalogPage.whileIncomplete`).
    public let isComplete: Bool
    public let rows: [RecipeCatalogRowViewModel]
    public let source: RecipeCatalogDataSource?
    public let offlineIndicator: OfflineIndicatorState
    public let emptyState: RecipeCatalogEmptyState?

    public var leadRow: RecipeCatalogRowViewModel? {
        rows.first
    }

    public var indexRows: [RecipeCatalogRowViewModel] {
        Array(rows.dropFirst())
    }

    /// Nil when this device may not know every recipe in the list.
    public var resultCountLabel: String? {
        guard isComplete else {
            return nil
        }
        return "\(rows.count) \(rows.count == 1 ? "recipe" : "recipes")"
    }

    /// What Everyone's Recipes says under its title. The server sends its most recent recipes, not every recipe, so no total is
    /// claimed, and this device's own recipes, shown when the server can't be reached, aren't said to be everyone's.
    public var everyoneSubtitle: String? {
        switch source {
        case .live: "Recent recipes from every kitchen"
        case .cache: rows.isEmpty ? nil : "Recipes on this device"
        case nil: nil
        }
    }

    /// The empty page's message: `override` for a list with nothing in it, `noMatches` for a search that found nothing.
    public func resolvedEmptyState(
        overridingDefaultWith override: RecipeCatalogEmptyState?,
        noMatches: RecipeCatalogEmptyState? = nil
    ) -> RecipeCatalogEmptyState? {
        guard rows.isEmpty, let emptyState else {
            return nil
        }
        if emptyState == .noRecipes {
            return override ?? emptyState
        }
        if emptyState == .noMatches {
            return noMatches ?? emptyState
        }
        return emptyState
    }

    public init(
        query: String,
        limit: Int,
        cursor: PaginationCursor?,
        nextCursor: PaginationCursor?,
        hasMore: Bool,
        isComplete: Bool = true,
        rows: [RecipeCatalogRowViewModel],
        source: RecipeCatalogDataSource?,
        offlineIndicator: OfflineIndicatorState,
        emptyState: RecipeCatalogEmptyState?
    ) {
        self.query = query
        self.limit = limit
        self.cursor = cursor
        self.nextCursor = nextCursor
        self.hasMore = hasMore
        self.isComplete = isComplete
        self.rows = rows
        self.source = source
        self.offlineIndicator = offlineIndicator
        self.emptyState = emptyState
    }

    public static func empty(query: String = "", limit: Int = 48) -> RecipeCatalogState {
        RecipeCatalogState(
            query: query,
            limit: limit,
            cursor: nil,
            nextCursor: nil,
            hasMore: false,
            rows: [],
            source: nil,
            offlineIndicator: OfflineIndicatorState(display: .synced, dismissal: nil),
            emptyState: query.isEmpty ? .noRecipes : .noMatches
        )
    }
}

@MainActor public final class RecipeCatalogViewModel {
    private let repository: any RecipeCatalogRepository
    private let now: @Sendable () -> Date

    public private(set) var state: RecipeCatalogState

    public init(
        repository: any RecipeCatalogRepository,
        initialState: RecipeCatalogState = .empty(),
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.repository = repository
        self.state = initialState
        self.now = now
    }

    public convenience init(page: RecipeCatalogPage, now: @escaping @Sendable () -> Date = Date.init) {
        let repository = SnapshotRecipeCatalogRepository(page: page, details: [])
        self.init(repository: repository, initialState: Self.state(from: page, now: now()), now: now)
    }

    /// Loads as many recipes as the list now has room for, unless told otherwise.
    public func load(query: String?, limit: Int? = nil, cursor: PaginationCursor? = nil) async throws {
        let request = RecipeCatalogListRequest(query: query, limit: limit ?? state.limit, cursor: cursor)
        let page = try await repository.listRecipes(request: request)
        state = Self.state(from: page, now: now())
    }

    public func apply(page: RecipeCatalogPage) {
        state = Self.state(from: page, now: now())
    }

    public func openRecipeRoute(id: String) -> AppRoute {
        .recipeDetail(id: id, presentation: .detail)
    }

    private static func state(from page: RecipeCatalogPage, now: Date) -> RecipeCatalogState {
        let query = page.query ?? ""
        let rows = page.rows.map { RecipeCatalogRowViewModel(summary: $0, cookbooks: page.cookbooksByRecipeID[$0.id, default: []]) }
        return RecipeCatalogState(
            query: query,
            limit: page.limit,
            cursor: page.cursor,
            nextCursor: page.nextCursor,
            hasMore: page.hasMore,
            isComplete: page.whileIncomplete == nil,
            rows: rows,
            source: page.source,
            offlineIndicator: page.offlineIndicator(now: now),
            emptyState: rows.isEmpty ? (page.whileIncomplete ?? emptyState(for: query)) : nil
        )
    }

    private static func emptyState(for query: String) -> RecipeCatalogEmptyState {
        query.isEmpty ? .noRecipes : .noMatches
    }
}
