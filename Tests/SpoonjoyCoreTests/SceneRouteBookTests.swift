import Foundation
import Testing
@testable import SpoonjoyCore

@Suite("Each window reopens on its own page")
struct SceneRouteBookTests {
    static let start = Date(timeIntervalSince1970: 1_793_000_000)

    @Test("a window value carries a route and reads it back")
    func windowRoute() {
        let cook = WindowRoute(.recipeDetail(id: "recipe_pasta", presentation: .cook))
        #expect(cook.stateIdentifier == "recipe-cook:recipe_pasta")
        #expect(cook.route == .recipeDetail(id: "recipe_pasta", presentation: .cook))
        let decoded = try? JSONDecoder().decode(WindowRoute.self, from: JSONEncoder().encode(cook))
        #expect(decoded == cook)
    }

    @Test("two windows keep separate pages, and closing a window forgets its page")
    func twoWindows() {
        var book = SceneRouteBook()
        book.record(.recipeDetail(id: "recipe_pasta", presentation: .cook), scene: "left", at: Self.start)
        book.record(.recipeDetail(id: "recipe_tart", presentation: .detail), scene: "right", at: Self.start)
        #expect(book.route(forScene: "left") == .recipeDetail(id: "recipe_pasta", presentation: .cook))
        #expect(book.route(forScene: "right") == .recipeDetail(id: "recipe_tart", presentation: .detail))
        #expect(book.route(forScene: "missing") == nil)
        book.record(.kitchen, scene: "left", at: Self.start.addingTimeInterval(5))
        #expect(book.route(forScene: "left") == .kitchen)
        book.forget(scenes: ["left", "never-seen"])
        #expect(book.route(forScene: "left") == nil)
        #expect(book.pages.keys.sorted() == ["right"])
    }

    static let pastaCook = AppRoute.recipeDetail(id: "recipe_pasta", presentation: .cook)

    /// A book as the version before visits saved it.
    static func olderBook(account: String?) throws -> SceneRouteBook {
        let owner = account.map { #","account":"\#($0)""# } ?? ""
        return try JSONDecoder().decode(
            SceneRouteBook.self, from: Data(#"{"pages":{"left":{"route":"recipes","savedAt":0}}\#(owner)}"#.utf8)
        )
    }

    @Test("signing out turns every window's page to the kitchen, for the next account and the same one")
    func signOut() {
        var book = SceneRouteBook()
        let startedOver1 = book.belong(to: "ari", at: Self.start)
        #expect(!startedOver1)
        book.record(Self.pastaCook, scene: "left", at: Self.start)
        book.record(.shoppingList, scene: "right", at: Self.start)
        let startedOver2 = book.belong(to: "ari", at: Self.start)
        #expect(!startedOver2)
        #expect(book.route(forScene: "left") == Self.pastaCook)

        let startedOver3 = book.belong(to: nil, at: Self.start)
        #expect(startedOver3)
        let startedOver4 = book.belong(to: "ari", at: Self.start)
        #expect(!startedOver4)
        #expect(book.route(forScene: "left") == .kitchen)
        #expect(book.route(forScene: "right") == .kitchen)

        book.record(.recipes, scene: "left", at: Self.start)
        let startedOver5 = book.belong(to: "sam", at: Self.start)
        #expect(startedOver5, "nobody saw the sign-out between these two")
        #expect(book.route(forScene: "left") == .kitchen)
        #expect(book.route(forScene: "missing") == nil)
    }

    @Test("after the update, whoever stayed signed in keeps their pages, and nobody gets those of someone who had left")
    func olderBooks() throws {
        var unnamed = try Self.olderBook(account: nil)
        let startedOver6 = unnamed.belong(to: "ari", at: Self.start)
        #expect(!startedOver6)
        #expect(unnamed.route(forScene: "left") == .recipes)
        #expect(unnamed.openingPage(of: WindowRoute(Self.pastaCook)) == Self.pastaCook)

        var named = try Self.olderBook(account: "ari")
        let startedOver7 = named.belong(to: "ari", at: Self.start)
        #expect(!startedOver7)
        #expect(named.route(forScene: "left") == .recipes)

        var signedOut = try Self.olderBook(account: nil)
        let startedOver8 = signedOut.belong(to: nil, at: Self.start)
        #expect(startedOver8)
        let startedOver9 = signedOut.belong(to: nil, at: Self.start)
        #expect(!startedOver9)
        let startedOver10 = signedOut.belong(to: "sam", at: Self.start)
        #expect(!startedOver10)
        #expect(signedOut.route(forScene: "left") == .kitchen)
        #expect(signedOut.openingPage(of: WindowRoute(Self.pastaCook)) == nil)
    }

    @Test("a window the book has no room for opens on its recipe, until somebody signs out")
    func openingPage() throws {
        var book = SceneRouteBook()
        book.belong(to: nil, at: Self.start)
        book.belong(to: "ari", at: Self.start)
        let value = WindowRoute(Self.pastaCook, visit: book.visit)
        (0...SceneRouteBook.capacity).forEach { index in
            book.record(Self.pastaCook, scene: "scene-\(index)", at: Self.start.addingTimeInterval(TimeInterval(index)))
        }
        #expect(book.route(forScene: "scene-0") == nil)
        #expect(book.openingPage(of: value) == Self.pastaCook)
        #expect(book.openingPage(of: nil) == nil)

        book.belong(to: nil, at: Self.start)
        book.belong(to: "sam", at: Self.start)
        #expect(book.openingPage(of: value) == nil)
        #expect(book.openingPage(of: WindowRoute(Self.pastaCook, visit: book.visit)) == Self.pastaCook)
        #expect(try JSONDecoder().decode(SceneRouteBook.self, from: JSONEncoder().encode(book)) == book)
    }

    @Test("a window already on the recipe, cooking it or editing it stays as it is when the recipe is asked for")
    func showsPage() {
        let recipe = AppRoute.recipeDetail(id: "r", presentation: .detail)
        let cook = AppRoute.recipeDetail(id: "r", presentation: .cook)
        #expect([recipe, cook, .recipeEditor(id: "r"), .recipeCoverControls(id: "r")].allSatisfy { $0.shows(recipe) })
        #expect(cook.shows(cook))
        #expect(![recipe, .recipeEditor(id: "r"), .recipeCoverControls(id: "r")].contains { $0.shows(cook) })
        #expect(![AppRoute.kitchen, .recipeEditor(id: nil), .recipeDetail(id: "other", presentation: .cook)].contains { $0.shows(recipe) })
    }

    @Test("past capacity the oldest page goes first, oldest by time then by name")
    func capacity() {
        var book = SceneRouteBook()
        (0..<SceneRouteBook.capacity).forEach { index in
            book.record(.kitchen, scene: String(format: "scene-%02d", index), at: Self.start.addingTimeInterval(TimeInterval(index / 2)))
        }
        #expect(book.pages.count == SceneRouteBook.capacity)
        book.record(.recipes, scene: "newest", at: Self.start.addingTimeInterval(100))
        #expect(book.pages.count == SceneRouteBook.capacity)
        #expect(book.pages["scene-00"] == nil)
        #expect(book.pages["scene-01"] != nil)
        #expect(book.route(forScene: "newest") == .recipes)
    }

    @Test("the window's own page wins, then its opening value, and only a lone window takes the app's last page")
    func restorationOrder() {
        let own = AppRoute.recipeDetail(id: "own", presentation: .cook)
        let value = AppRoute.recipeDetail(id: "value", presentation: .detail)
        let last = AppRoute.recipes
        #expect(SceneRestoration.route(scenePage: own, windowValue: value, appLastRoute: last, isOnlyWindow: true) == own)
        #expect(SceneRestoration.route(scenePage: nil, windowValue: value, appLastRoute: last, isOnlyWindow: false) == value)
        #expect(SceneRestoration.route(scenePage: nil, windowValue: nil, appLastRoute: last, isOnlyWindow: true) == last)
        #expect(SceneRestoration.route(scenePage: nil, windowValue: nil, appLastRoute: last, isOnlyWindow: false) == nil)
    }

    @Test("a launch asked to open on the kitchen reopens no page; any other launch restores as usual")
    func launchOnKitchen() {
        #expect(SceneRestoration.isSkipped(environment: ["SPOONJOY_LAUNCH_ON_KITCHEN": "1"]))
        #expect(SceneRestoration.isSkipped(environment: ["SPOONJOY_LAUNCH_ON_KITCHEN": " True "]))
        #expect(!SceneRestoration.isSkipped(environment: ["SPOONJOY_LAUNCH_ON_KITCHEN": "0"]))
        #expect(!SceneRestoration.isSkipped(environment: [:]))
    }

    @Test("pages to read or cook are remembered; searches, editors, capture and settings are not")
    func remembered() {
        let remembered: [AppRoute] = [
            .kitchen, .recipes, .savedRecipes, .everyoneRecipes, .recipeDetail(id: "r", presentation: .cook),
            .recipeDetail(id: "r", presentation: .detail), .cookbooks, .cookbookDetail(id: "c"), .chefs,
            .profile(identifier: "ari"), .plan(week: nil), .shoppingList
        ]
        let forgotten: [AppRoute] = [
            .recipeEditor(id: nil), .recipeEditor(id: "r"), .recipeCoverControls(id: "r"),
            .profileGraph(identifier: "ari", direction: .fellowChefs, page: 1),
            .search(query: "basil", scope: .all), .capture, .settings, .unknownLink,
            .plan(week: MealPlanDay(number: 20_000))
        ]
        #expect(remembered.allSatisfy(SceneRestoration.remembers))
        #expect(!forgotten.contains(where: SceneRestoration.remembers))
    }

    @Test("the book survives the app being killed, and an unreadable file reads as empty")
    func store() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("scene-routes-\(UUID().uuidString)", isDirectory: true)
        let store = SceneRouteBookStore(directory: directory)
        #expect(store.load() == SceneRouteBook())
        store.update { $0.record(.recipeDetail(id: "recipe_pasta", presentation: .cook), scene: "left", at: Self.start) }
        store.update { $0.record(.shoppingList, scene: "right", at: Self.start) }
        let reopened = SceneRouteBookStore(directory: directory).load()
        #expect(reopened.route(forScene: "left") == .recipeDetail(id: "recipe_pasta", presentation: .cook))
        #expect(reopened.route(forScene: "right") == .shoppingList)
        try Data("not json".utf8).write(to: directory.appendingPathComponent(SceneRouteBookStore.fileName))
        #expect(store.load() == SceneRouteBook())
    }

    @Test("asking for a recipe brings its window forward only while that window has it; any other keeps its page")
    func recipeWindow() {
        let recipe = AppRoute.recipeDetail(id: "recipe_pasta", presentation: .detail)
        var book = SceneRouteBook()
        let new = WindowRoute(recipe, window: "new")
        func asked(_ pagesNow: [String: AppRoute] = [:]) -> WindowRoute {
            book.value(toOpen: recipe, pagesNow: pagesNow, window: "new")
        }
        book.record(recipe, scene: "main", at: Self.start)
        #expect(asked() == new, "the app's own window can't be asked for")

        let value = WindowRoute(recipe, window: "1")
        book.record(Self.pastaCook, scene: "recipe", openedFor: value, at: Self.start)
        #expect(asked() == value)
        #expect(asked(["recipe": .recipeEditor(id: "recipe_pasta")]) == value)
        #expect(asked(["recipe": .recipeEditor(id: "other")]) == new)
        #expect(asked(["recipe": .kitchen]) == new)
        #expect(book.value(toOpen: Self.pastaCook, pagesNow: ["recipe": .recipeEditor(id: "recipe_pasta")], window: "2") == WindowRoute(Self.pastaCook, window: "2"))

        // Not in the saved kitchen, another chef's recipe can't reopen there: the window would show the one it was opened for.
        let other = AppRoute.recipeDetail(id: "other", presentation: .detail)
        book.record(other, scene: "recipe", openedFor: value, at: Self.start)
        #expect(book.value(toOpen: other, pagesNow: [:], window: "2") == WindowRoute(other, window: "2"))
        #expect(book.value(toOpen: other, pagesNow: ["recipe": other]) == value)

        book.record(.shoppingList, scene: "recipe", openedFor: value, at: Self.start)
        #expect(asked() == new)

        #expect(book.value(toOpen: recipe, pagesNow: [:]) != book.value(toOpen: recipe, pagesNow: [:]))
    }

    @Test("a recipe asked for after a sign-out never brings forward a window from before it")
    func recipeWindowAfterSignOut() {
        let recipe = AppRoute.recipeDetail(id: "recipe_pasta", presentation: .detail)
        let value = WindowRoute(recipe, window: "1")
        var book = SceneRouteBook()
        book.belong(to: "ari", at: Self.start)
        book.record(recipe, scene: "recipe", openedFor: value, at: Self.start)
        book.belong(to: nil, at: Self.start)
        #expect(book.value(toOpen: recipe, pagesNow: [:], window: "new") == WindowRoute(recipe, visit: book.visit, window: "new"))
    }
}
