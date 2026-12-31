import OuroReins
import SpoonjoyCore

struct RecipesScope: ReinsInput { let scope: String }

extension SpoonjoyReinsShell {
    private static let scopes: [(name: String, route: AppRoute)] = [("mine", .recipes), ("saved", .savedRecipes), ("everyone", .everyoneRecipes), ("cookbooks", .cookbooks)]

    /// The picker over every page of the Recipes tab.
    var chooseScope: ReinsAction {
        ReinsAction("chooseScope", "Show my recipes, saved recipes, everyone's or my cookbooks", input: RecipesScope.self) { [unowned self] input in
            guard let next = Self.scopes.first(where: { $0.name == input.scope })?.route else { return }
            self.navigate(to: next)
            if next != .cookbooks {
                await self.loadRecipeCatalog(next)
            }
        }.narrowed(.object(properties: ["scope": .oneOf(Self.scopes.map(\.name))], required: ["scope"]))
    }

    /// The Recipes tab: Mine, Saved and Everyone (`RecipesView` over `RecipeCatalogViewModel`), with the picker above.
    func recipesNode(_ route: AppRoute) -> ReinsNode {
        let scope = Self.scopes.first { $0.route == route }?.name ?? "mine"
        // Saved follows its list while it is open, as `SavedRecipesView` does; the others keep what they loaded.
        let state = (route == .savedRecipes ? nil : page.recipeCatalogs[route.stateIdentifier]) ?? recipeCatalogViewModel(for: route).state
        let ids = state.rows.map(\.id)
        let filtering = route == .recipes ? content.myRecipesFiltering(page.recipesFilter) : nil
        var actions = [chooseScope]
        if !ids.isEmpty {
            actions.append(ReinsAction("openRecipe", "Open a recipe", input: RecipeID.self) { [unowned self] in
                self.navigate(to: .recipeDetail(id: $0.id, presentation: .detail))
            }.narrowed(.object(properties: ["id": .oneOf(ids)], required: ["id"])))
        }
        if route == .recipes {
            actions.append(ReinsAction("addRecipe", "Add a recipe") { [unowned self] in self.presentAddRecipe() })
        }
        if filtering != nil {
            actions.append(ReinsAction("filter", "Filter my recipes by tag, category or tool") { [unowned self] in self.sheet = .filterRecipes })
        }
        if filtering?.summary != nil, state.rows.isEmpty {
            actions.append(ReinsAction("clearFilters", "Clear filters") { [unowned self] in await self.setRecipesFilter(OrganizerFilter()) })
        }
        return ReinsNode("recipes", state: [
            "scope": .string(scope),
            "rows": .array(state.rows.map { row -> ReinsValue in
                let fields: [String: ReinsValue] = [
                    "id": .string(row.id),
                    "title": .string(row.title),
                    "line": row.line.map(ReinsValue.string) ?? .null,
                    "label": .string(row.accessibilityLabel),
                ]
                return .object(fields)
            }),
            "count": (filtering?.subtitle(countLabel: state.resultCountLabel) ?? state.resultCountLabel).map(ReinsValue.string) ?? .null,
            "loading": .bool(state.emptyState?.isLoading == true),
            "empty": ((state.rows.isEmpty ? filtering?.emptyState(query: state.query) : nil)
                ?? state.resolvedEmptyState(
                    overridingDefaultWith: route == .savedRecipes ? .noSavedRecipes : nil,
                    noMatches: route == .savedRecipes ? .noSavedMatches : route == .everyoneRecipes ? .noEveryoneMatches : nil
                ))
                .flatMap { $0.isLoading ? nil : .string($0.title) } ?? .null,
        ], actions: actions)
    }

    /// The list's view model, as `PlatformNavigationView` builds it: the page this device holds, over the repository
    /// the list reloads from.
    func recipeCatalogViewModel(for route: AppRoute) -> RecipeCatalogViewModel {
        let page: RecipeCatalogPage
        let repository: any RecipeCatalogRepository
        switch route {
        case .everyoneRecipes:
            page = content.everyoneRecipesCatalogBeforeAnswer
            let live = fixtures.catalogTransport.map { LiveRecipeCatalogRepository(transport: $0, configuration: content.configuration) }
                ?? LiveRecipeCatalogRepository(configuration: content.configuration)
            repository = content.everyoneRecipeCatalogRepository(live: live)
        case .savedRecipes:
            page = content.savedRecipesCatalog
            repository = content.savedRecipeCatalogRepository()
        default:
            page = content.myRecipesCatalog(filteredBy: self.page.recipesFilter)
            repository = content.personalRecipeCatalogRepository(page: page)
        }
        let viewModel = RecipeCatalogViewModel(repository: repository)
        viewModel.apply(page: page)
        return viewModel
    }

    /// `RecipesView`'s `.task` and `loadCatalog(query:)`: the list loads when it appears.
    func loadRecipeCatalog(_ route: AppRoute) async {
        let viewModel = recipeCatalogViewModel(for: route)
        try? await viewModel.load(query: viewModel.state.query)
        page.recipeCatalogs[route.stateIdentifier] = viewModel.state
    }
}
