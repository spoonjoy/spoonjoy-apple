import Foundation
import Testing
@testable import SpoonjoyCore

/// Every spoonjoy.app page the web hands to this app has a screen of its own here. The web once handed over a recipe's
/// fork, two step pages and `/cookbooks/new`, and the app had no screen for them (#851). The copy in
/// `docs/source/spoonjoy-v2-universal-links.json` comes from spoonjoy-v2's
/// `test/fixtures/native-contracts/universal-links.json`, which spoonjoy-v2 keeps equal to what it publishes to Apple.
@Suite("spoonjoy-v2 universal links contract")
struct UniversalLinksContractTests {
    struct Contract: Decodable {
        let pages: [String]
    }

    /// The screen each page opens, for the addresses `address(for:)` makes. A page missing here fails the test: give it a
    /// screen, or have spoonjoy-v2 keep it in the browser.
    static let screens: [String: AppRoute] = [
        "/": .kitchen,
        "/account/settings": .settings,
        "/chefs": .chefs,
        "/cookbooks": .cookbooks,
        "/cookbooks/:id": .cookbookDetail(id: "sample"),
        "/my-recipes": .recipes,
        "/recipes": .everyoneRecipes,
        "/recipes/:id": .recipeDetail(id: "sample", presentation: .detail),
        "/recipes/:id/edit": .recipeEditor(id: "sample"),
        "/recipes/new": .capture,
        "/saved-recipes": .savedRecipes,
        "/search": .search(query: "", scope: .all),
        "/shopping-list": .shoppingList,
        "/users/:identifier": .profile(identifier: "sample"),
        "/users/:identifier/fellow-chefs": .profileGraph(identifier: "sample", direction: .fellowChefs, page: 1),
        "/users/:identifier/kitchen-visitors": .profileGraph(identifier: "sample", direction: .kitchenVisitors, page: 1)
    ]

    /// Where sign-in returns to, not a page: the system's sign-in sheet catches it, so it has no screen and the router
    /// doesn't know it.
    static let signInReturn = "/oauth/callback"

    static let file = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("docs/source/spoonjoy-v2-universal-links.json")

    static func address(for page: String) -> String {
        let parts = page.split(separator: "/").map { $0.hasPrefix(":") ? "sample" : String($0) }
        return "https://spoonjoy.app/" + parts.joined(separator: "/")
    }

    /// What is wrong with how the app opens these pages, one line for each.
    static func problems(with pages: [String]) throws -> [String] {
        try pages.filter { $0 != signInReturn }.compactMap { page in
            guard let screen = screens[page] else {
                return "\(page) opens in the app, and no screen is named for it"
            }
            let route = DeepLinkRouter.spoonjoy.route(for: try #require(URL(string: address(for: page))))
            return route == screen ? nil : "\(page) opens \(route), expected \(screen)"
        }
    }

    @Test("every page the web hands to the app opens its own screen")
    func everyPageHasAScreen() throws {
        let pages = try JSONDecoder().decode(Contract.self, from: Data(contentsOf: Self.file)).pages
        #expect(pages.contains("/recipes/:id"))
        #expect(try Self.problems(with: pages) == [])
    }

    @Test("a page without a screen of its own is a problem, even one the router takes for a cookbook")
    func pagesWithoutAScreenAreProblems() throws {
        let pages = ["/recipes/:id/fork", "/recipes/:id/steps/new", "/recipes/:id/steps/:stepId/edit", "/cookbooks/new"]
        #expect(try Self.problems(with: pages).count == pages.count)
    }
}
