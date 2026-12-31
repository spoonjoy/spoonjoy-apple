import Foundation
import OuroReins
import SpoonjoyCore

struct CookbookIDInput: ReinsInput {
    let id: String
}

extension SpoonjoyReinsShell {
    /// The cookbook view model PlatformNavigationView builds, over the saved shelf (`CookbookShelfSnapshot`): a
    /// headless launch has no live cookbook endpoint, so each page opens on its saved copy.
    var cookbookSurfaceViewModel: CookbookSurfaceViewModel {
        let source = CookbookShelfSnapshot.source(display: content.offlineIndicatorState.display, cookbooks: content.cookbooks, now: fixtures.now())
        let currentChefID = content.trustedAccountID
        let viewModel = CookbookSurfaceViewModel(
            repository: CookbookShelfSnapshot.repository(cookbooks: content.cookbooksWithKnownRecipes, recipes: content.recipes, source: source),
            context: CookbookSurfaceContext(
                currentChefID: currentChefID,
                currentChef: content.recipes.first?.chef ?? content.cookbooks.first?.chef ?? currentChefID.map { ChefSummary(id: $0, username: "Spoonjoy") },
                coverEvidence: CookbookCoverEvidence(recipes: content.recipes)
            ),
            queuedMutations: content.queuedMutations,
            conflicts: content.syncConflicts,
            connectivity: content.offlineIndicatorState.display == .offline ? .offline : .online,
            now: fixtures.now,
            timestamp: { [now = fixtures.now] in ISO8601DateFormatter().string(from: now()) }
        )
        viewModel.apply(page: CookbookShelfSnapshot.page(cookbooks: content.cookbooks, source: source))
        return viewModel
    }

    /// The Cookbooks shelf (CookbooksView): each row opens its cookbook page.
    var cookbooksNode: ReinsNode {
        let list = cookbookSurfaceViewModel.list
        let ids = list.rows.map(\.id)
        return ReinsNode("cookbooks", state: [
            "rows": .array(list.rows.map { row in
                [
                    "id": .string(row.id),
                    "title": .string(row.title),
                    "recipes": .string(row.recipeCountLabel),
                    "cover": row.cover.primaryImageURL.map { ReinsValue.string($0.absoluteString) } ?? .null,
                ]
            }),
            "empty": list.emptyState.map { .string(String(describing: $0)) } ?? .null,
        ], actions: [chooseScope] + (ids.isEmpty ? [] : [
            ReinsAction("openCookbook", "Open a cookbook", input: CookbookIDInput.self) { [unowned self] in
                self.page.cookbookQuery = ""
                self.openCookbook($0.id)
            }.narrowed(.object(properties: ["id": .oneOf(ids)], required: ["id"])),
        ]))
    }
}
