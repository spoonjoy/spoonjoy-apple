import Foundation
import Testing
@testable import SpoonjoyCore

@Suite("Compact tab navigation")
struct CompactTabNavigationTests {
    private let pasta = AppRoute.recipeDetail(id: "pasta", presentation: .detail)
    private let pastaCook = AppRoute.recipeDetail(id: "pasta", presentation: .cook)

    @Test("tabs are Kitchen, Recipes, Plan, Shopping and the search tab, in that order")
    func tabOrder() {
        #expect(CompactTab.allCases == [.kitchen, .recipes, .plan, .shopping, .search])
    }

    // On a closed Duo held sideways, UIKit stacks the page's bar buttons and the dock in one 466 pt side column. A
    // pushed page's back, share and more buttons left no room: tabs slid under Search and off the screen.
    @Test("a pushed page hides the dock only on a closed foldable held in landscape")
    func pushedPageDockVisibility() {
        #expect(!CompactTab.showsDockOnPushedPage(hinge: .closed, isLandscape: true))
        #expect(CompactTab.showsDockOnPushedPage(hinge: .closed, isLandscape: false))
        for hinge in [HingePosture.unknown, .partiallyOpen, .fullyOpen] {
            #expect(CompactTab.showsDockOnPushedPage(hinge: hinge, isLandscape: true))
            #expect(CompactTab.showsDockOnPushedPage(hinge: hinge, isLandscape: false))
        }
    }

    @Test("every route has a place in the compact shell")
    func placements() {
        #expect(CompactTabNavigation.placement(for: .kitchen) == .root(.kitchen))
        #expect(CompactTabNavigation.placement(for: .recipes) == .root(.recipes))
        #expect(CompactTabNavigation.placement(for: .savedRecipes) == .root(.recipes))
        #expect(CompactTabNavigation.placement(for: .everyoneRecipes) == .root(.recipes))
        #expect(CompactTabNavigation.placement(for: .cookbooks) == .root(.recipes))
        #expect(CompactTabNavigation.placement(for: .plan(week: nil)) == .root(.plan))
        #expect(CompactTabNavigation.placement(for: .shoppingList) == .root(.shopping))
        #expect(CompactTabNavigation.placement(for: .search(query: "basil", scope: .recipes)) == .root(.search))
        #expect(CompactTabNavigation.placement(for: pastaCook) == .fullScreen)
        for route: AppRoute in [
            pasta,
            .recipeEditor(id: nil),
            .recipeEditor(id: "pasta"),
            .recipeCoverControls(id: "pasta"),
            .cookbookDetail(id: "weeknights"),
            .profile(identifier: "ari"),
            .profileGraph(identifier: "ari", direction: .fellowChefs, page: 1)
        ] {
            #expect(CompactTabNavigation.placement(for: route) == .pushedOnSelectedTab)
        }
        for route: AppRoute in [.household(id: "home"), .chefs, .capture, .settings, .unknownLink] {
            #expect(CompactTabNavigation.placement(for: route) == .pushed(onto: .kitchen))
        }
    }

    @Test("a fresh shell starts on the Kitchen root, or on the route it launches into")
    func initialState() {
        let fresh = CompactTabNavigation()
        #expect(fresh.selectedTab == .kitchen)
        #expect(fresh.route == .kitchen)
        #expect(fresh.recipesRoot == .recipes)
        #expect(fresh.searchRoot == .search(query: "", scope: .all))
        #expect(fresh.fullScreenRoute == nil)
        for tab in CompactTab.allCases {
            #expect(fresh.path(for: tab).isEmpty)
        }
        #expect(fresh.root(for: .kitchen) == .kitchen)
        #expect(fresh.root(for: .recipes) == .recipes)
        #expect(fresh.root(for: .plan) == .plan(week: nil))
        #expect(fresh.root(for: .shopping) == .shoppingList)
        #expect(fresh.root(for: .search) == .search(query: "", scope: .all))

        let deepLinked = CompactTabNavigation(route: .cookbookDetail(id: "weeknights"))
        #expect(deepLinked.selectedTab == .kitchen)
        #expect(deepLinked.path(for: .kitchen) == [.cookbookDetail(id: "weeknights")])
        #expect(deepLinked.route == .cookbookDetail(id: "weeknights"))
    }

    @Test("root routes select their tab and pop it to the root")
    func rootRoutes() {
        var tabs = CompactTabNavigation()
        tabs.apply(.cookbooks)
        tabs.apply(.cookbookDetail(id: "weeknights"))
        #expect(tabs.path(for: .recipes) == [.cookbookDetail(id: "weeknights")])

        tabs.apply(.cookbooks)
        #expect(tabs.selectedTab == .recipes)
        #expect(tabs.recipesRoot == .cookbooks)
        #expect(tabs.path(for: .recipes).isEmpty)
        #expect(tabs.route == .cookbooks)

        tabs.apply(.savedRecipes)
        #expect(tabs.selectedTab == .recipes)
        #expect(tabs.recipesRoot == .savedRecipes)
        #expect(tabs.route == .savedRecipes)
        tabs.apply(.recipes)
        #expect(tabs.recipesRoot == .recipes)

        tabs.apply(.search(query: "basil", scope: .recipes))
        #expect(tabs.selectedTab == .search)
        #expect(tabs.searchRoot == .search(query: "basil", scope: .recipes))
        #expect(tabs.route == .search(query: "basil", scope: .recipes))

        tabs.apply(.shoppingList)
        #expect(tabs.selectedTab == .shopping)
        #expect(tabs.route == .shoppingList)
        // Other tabs keep their roots.
        #expect(tabs.root(for: .recipes) == .recipes)
        #expect(tabs.root(for: .search) == .search(query: "basil", scope: .recipes))
    }

    @Test("detail pages push onto the tab they were opened from")
    func detailPagesPushOntoSelectedTab() {
        var tabs = CompactTabNavigation()
        tabs.apply(pasta)
        #expect(tabs.selectedTab == .kitchen)
        #expect(tabs.path(for: .kitchen) == [pasta])

        tabs.apply(.search(query: "pasta", scope: .all))
        tabs.apply(pasta)
        #expect(tabs.selectedTab == .search)
        #expect(tabs.path(for: .search) == [pasta])
        tabs.apply(.profile(identifier: "ari"))
        #expect(tabs.path(for: .search) == [pasta, .profile(identifier: "ari")])
        // The Kitchen keeps its own stack.
        #expect(tabs.path(for: .kitchen) == [pasta])
    }

    @Test("opening a page already on the stack pops back to it")
    func reopeningPopsBack() {
        var tabs = CompactTabNavigation()
        tabs.apply(.recipes)
        tabs.apply(pasta)
        tabs.apply(.profile(identifier: "ari"))
        tabs.apply(.cookbookDetail(id: "weeknights"))
        tabs.apply(pasta)
        #expect(tabs.path(for: .recipes) == [pasta])
        #expect(tabs.route == pasta)
    }

    @Test("Settings, Chefs, imports and unknown links push onto the Kitchen")
    func kitchenPages() {
        var tabs = CompactTabNavigation(route: .shoppingList)
        tabs.apply(.settings)
        #expect(tabs.selectedTab == .kitchen)
        #expect(tabs.path(for: .kitchen) == [.settings])

        tabs.apply(.chefs)
        tabs.apply(.profile(identifier: "ari"))
        #expect(tabs.path(for: .kitchen) == [.settings, .chefs, .profile(identifier: "ari")])

        tabs.apply(.capture)
        tabs.apply(.unknownLink)
        #expect(tabs.path(for: .kitchen) == [.settings, .chefs, .profile(identifier: "ari"), .capture, .unknownLink])
    }

    @Test("cook mode covers the tabs and closing it returns to the recipe")
    func cookModeCoversTabs() {
        var tabs = CompactTabNavigation()
        tabs.apply(.recipes)
        tabs.apply(pasta)
        tabs.apply(pastaCook)
        #expect(tabs.fullScreenRoute == pastaCook)
        #expect(tabs.route == pastaCook)
        #expect(tabs.visibleRoute == pasta)
        #expect(tabs.path(for: .recipes) == [pasta])

        // Cook mode's close button opens the recipe, which is already underneath.
        tabs.apply(pasta)
        #expect(tabs.fullScreenRoute == nil)
        #expect(tabs.path(for: .recipes) == [pasta])

        // Cooking straight from the Kitchen leaves the recipe underneath once cook mode closes.
        tabs.apply(.kitchen)
        tabs.apply(pastaCook)
        #expect(tabs.path(for: .kitchen).isEmpty)
        tabs.apply(pasta)
        #expect(tabs.fullScreenRoute == nil)
        #expect(tabs.path(for: .kitchen) == [pasta])

        tabs.apply(pastaCook)
        #expect(tabs.dismissFullScreen() == pasta)
        #expect(tabs.fullScreenRoute == nil)
    }

    @Test("an editor the app navigates away from leaves the stack")
    func editorsLeaveTheStack() {
        var tabs = CompactTabNavigation(route: .shoppingList)
        tabs.apply(.recipeEditor(id: nil))
        #expect(tabs.path(for: .shopping) == [.recipeEditor(id: nil)])

        // Saving a new recipe opens My Recipes; Shopping must not keep the finished editor.
        tabs.apply(.recipes)
        #expect(tabs.selectedTab == .recipes)
        #expect(tabs.path(for: .shopping).isEmpty)

        // Saving an existing recipe returns to it.
        tabs.apply(pasta)
        tabs.apply(.recipeEditor(id: "pasta"))
        tabs.apply(.recipeCoverControls(id: "pasta"))
        #expect(tabs.path(for: .recipes) == [pasta, .recipeCoverControls(id: "pasta")])
        tabs.apply(pasta)
        #expect(tabs.path(for: .recipes) == [pasta])

        // Cook mode over an editor leaves the editor in place.
        tabs.apply(.recipeEditor(id: "pasta"))
        tabs.apply(pastaCook)
        tabs.apply(.recipeEditor(id: "pasta"))
        #expect(tabs.fullScreenRoute == nil)
        #expect(tabs.path(for: .recipes) == [pasta, .recipeEditor(id: "pasta")])
    }

    @Test("tab switches and pops report the route to write back, which then changes nothing")
    func userChangesRoundTrip() {
        var tabs = CompactTabNavigation()
        tabs.apply(pasta)
        tabs.apply(.cookbooks)
        tabs.apply(.cookbookDetail(id: "weeknights"))

        #expect(tabs.select(.kitchen) == pasta)
        #expect(tabs.selectedTab == .kitchen)
        let afterSelect = tabs
        tabs.apply(pasta)
        #expect(tabs == afterSelect)

        #expect(tabs.select(.recipes) == .cookbookDetail(id: "weeknights"))
        #expect(tabs.setPath([], for: .recipes) == .cookbooks)
        let afterPop = tabs
        tabs.apply(.cookbooks)
        #expect(tabs == afterPop)

        // A pop on a tab that is not selected leaves the shown route alone.
        #expect(tabs.setPath([], for: .kitchen) == .cookbooks)
        #expect(tabs.path(for: .kitchen).isEmpty)

        tabs.apply(pastaCook)
        #expect(tabs.select(.shopping) == .shoppingList)
        #expect(tabs.fullScreenRoute == nil)
    }

    @Test("Plan keeps the week it shows while other tabs are looked at")
    func planWeek() {
        let week = AppRoute.plan(week: MealPlanDay("2026-06-08"))
        var tabs = CompactTabNavigation()
        tabs.apply(week)
        tabs.apply(pasta)
        #expect(tabs.path(for: .plan) == [pasta], "a planned recipe opens over the week")
        tabs.select(.shopping)
        #expect(tabs.select(.plan) == pasta)
        #expect(tabs.setPath([], for: .plan) == week)
        tabs.apply(.plan(week: nil))
        #expect(tabs.root(for: .plan) == .plan(week: nil))
    }

    @Test("only a page picked on the Recipes tab is remembered: See all and links to Cookbooks show it and pick nothing")
    func onlyPicksAreRemembered() {
        var tabs = CompactTabNavigation()
        tabs.apply(.cookbooks)
        #expect(tabs.route == .cookbooks)
        #expect(tabs.pickedRecipesPage == .recipes)
        tabs.showSidebarCookbook("weeknights")
        #expect(tabs.pickedRecipesPage == .recipes)

        #expect(tabs.pickRecipesPage(.savedRecipes) == .savedRecipes)
        #expect(tabs.pickedRecipesPage == .savedRecipes)
        // Relaunched on the Cookbooks page a link had opened: that page is back, and the pick still stands.
        let relaunched = CompactTabNavigation(route: .cookbooks, recipesRoot: tabs.pickedRecipesPage)
        #expect(relaunched.route == .cookbooks)
        #expect(relaunched.pickedRecipesPage == .savedRecipes)
    }

    @Test("the Recipes tab opens on the page picked last time, Cookbooks included, and on Mine for anything it can't show")
    func recipesRootKept() {
        var relaunched = CompactTabNavigation(recipesRoot: .cookbooks)
        #expect(relaunched.select(.recipes) == .cookbooks)
        #expect(CompactTabNavigation(recipesRoot: .savedRecipes).recipesRoot == .savedRecipes)
        #expect(CompactTabNavigation(recipesRoot: .settings).recipesRoot == .recipes)
        #expect(CompactTabNavigation(route: .everyoneRecipes, recipesRoot: .cookbooks).recipesRoot == .everyoneRecipes)
    }

    // Cookbooks was a tab until Plan took its place. Everything that led there still does, with a way back.
    @Test("a link, Siri, a widget, Spotlight or a page kept from before the update still opens Cookbooks and its books", arguments: [
        ("https://spoonjoy.app/cookbooks", AppRoute.cookbooks), ("spoonjoy://cookbooks", .cookbooks),
        ("https://spoonjoy.app/cookbooks/weeknights", .cookbookDetail(id: "weeknights")),
        ("spoonjoy://cookbooks/weeknights", .cookbookDetail(id: "weeknights"))
    ])
    func oldWaysIntoCookbooks(link: String, route: AppRoute) throws {
        #expect(DeepLinkRouter.spoonjoy.route(for: try #require(URL(string: link))) == route)
        #expect(AppRoute(stateIdentifier: route.stateIdentifier) == route)
        #expect(SceneRestoration.remembers(route))

        // Opened as the app starts, and while another page shows.
        var later = SpoonjoyShell(route: .shoppingList)
        later.navigate(to: route)
        for start in [SpoonjoyShell(route: route), later] {
            var shell = start
            #expect(shell.compactTabs.visibleRoute == route)
            if route == .cookbooks {
                #expect(shell.compactTabs.selectedTab == .recipes)
                shell.openCookbook("weeknights")
                shell.goBack()
                #expect(shell.route == .cookbooks)
            } else {
                let tab = shell.compactTabs.selectedTab
                shell.goBack()
                #expect(shell.route == shell.compactTabs.root(for: tab))
            }
        }
    }
}
