import Foundation

extension NativeShellContentState {
    /// Everyone's Recipes before the server answers: nothing this device holds is what every kitchen made.
    public var everyoneRecipesCatalogBeforeAnswer: RecipeCatalogPage {
        everyoneRecipesPage(rows: [], whileIncomplete: .loadingEveryone)
    }

    private func everyoneRecipesPage(rows: [RecipeSummary], whileIncomplete: RecipeCatalogEmptyState?) -> RecipeCatalogPage {
        RecipeCatalogPage(
            query: nil,
            limit: recipeCatalog.limit,
            cursor: nil,
            nextCursor: nil,
            hasMore: false,
            whileIncomplete: whileIncomplete,
            rows: rows,
            source: .cache(serverRevision: nil, lastValidatedAt: lastSyncedAt ?? .distantPast)
        )
    }

    /// Everyone's Recipes: the server's public catalog, and the recipes on this device when the server can't be reached.
    public func everyoneRecipeCatalogRepository(live: any RecipeCatalogRepository) -> any RecipeCatalogRepository {
        let catalog = recipeCatalog
        let snapshotRepository = SnapshotRecipeCatalogRepository(
            page: everyoneRecipesPage(rows: catalog.rows, whileIncomplete: catalog.rows.isEmpty ? .everyoneNotLoaded : nil),
            details: recipes.map { RecipeCatalogDetailResult(recipe: $0, source: catalog.source) }
        )
        return FallbackRecipeCatalogRepository(primary: live, fallback: snapshotRepository)
    }

    /// My Recipes or Saved Recipes: the page this device holds, with the loaded recipes it lists.
    public func personalRecipeCatalogRepository(page: RecipeCatalogPage) -> any RecipeCatalogRepository {
        let listedIDs = Set(page.rows.map(\.id))
        return SnapshotRecipeCatalogRepository(
            page: page,
            details: recipes
                .filter { listedIDs.contains($0.id) }
                .map { RecipeCatalogDetailResult(recipe: $0, source: page.source) }
        )
    }

    /// Saved, which also finds a recipe by the name of one of the cook's cookbooks it is in, as Saved on the web does.
    public func savedRecipeCatalogRepository() -> any RecipeCatalogRepository {
        personalRecipeCatalogRepository(page: savedRecipesCatalog)
    }
}
