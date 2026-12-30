import Foundation
import Testing
@testable import SpoonjoyCore

/// Public recipes read and cooked with no account: the pages open, what this device keeps, and what a page with no
/// recipe says.
@MainActor
@Suite("Guest recipes")
struct GuestRecipeTests {
    private static let server = URL(string: "https://spoonjoy.app")!
    private static let stamp = "2026-06-01T00:00:00Z"

    /// Each read of the clock is a second later, so the recipe used last is known.
    private final class Clock: @unchecked Sendable {
        private var seconds = 1_793_000_000.0
        func now() -> Date {
            seconds += 1
            return Date(timeIntervalSince1970: seconds)
        }
    }

    private static func recipe(_ id: String) -> Recipe {
        let url = server.appendingPathComponent("recipes/\(id)")
        return Recipe(
            id: id,
            title: "Soup \(id)",
            description: nil,
            servings: "2",
            chef: ChefSummary(id: "chef_far", username: "farchef"),
            coverImageURL: nil,
            coverProvenanceLabel: nil,
            coverSourceType: nil,
            coverVariant: nil,
            href: "/recipes/\(id)",
            canonicalURL: url,
            attribution: RecipeAttribution(creditText: "By farchef", canonicalURL: url, sourceURLRaw: nil, sourceHost: nil, sourceRecipe: nil),
            createdAt: stamp,
            updatedAt: stamp,
            steps: [
                RecipeStep(id: "chop", stepNum: 1, stepTitle: "Chop", description: "Chop.", duration: 5, ingredients: [
                    RecipeIngredient(id: "onion", name: "onion", quantity: 1, unit: "each"),
                ]),
            ],
            cookbooks: [],
            recentSpoons: []
        )
    }

    private static func cook(_ id: String) throws -> CookModeProgress {
        try CookModeProgress.starting(recipe: recipe(id), startedAt: stamp).togglingIngredient(id: "onion", checked: true, updatedAt: stamp)
    }

    private func store(_ directory: URL? = nil, server: URL = server) -> GuestRecipeStore {
        let clock = Clock()
        return GuestRecipeStore(directory: directory, server: server, now: { clock.now() })
    }

    private func withDirectory(_ body: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("guest-recipes-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(directory)
    }

    // MARK: Pages

    @Test("a cook link opens over its recipe, and Back walks to the recipe, then the sign-in screen")
    func linksAndBack() {
        var pages = GuestPages()
        #expect(pages.route == nil)
        pages.show(.recipeDetail(id: "soup", presentation: .cook))
        #expect(pages.route == .recipeDetail(id: "soup", presentation: .cook))
        pages.goBack()
        #expect(pages.route == .recipeDetail(id: "soup", presentation: .detail))
        pages.goBack()
        #expect(pages.route == nil)
        pages.goBack()
        #expect(pages.path.isEmpty)

        pages.show(.recipeDetail(id: "bread", presentation: .detail))
        #expect(pages.path == [.recipe("bread")])
        pages.show(.shoppingList)
        #expect(pages.path.isEmpty, "a page that needs an account leaves the sign-in screen")
    }

    @Test("a page opens public recipes and cook mode over itself once, and anything else as sign-in")
    func opening() {
        var pages = GuestPages(path: [.recipe("soup")])
        pages.open(.recipeDetail(id: "soup", presentation: .detail))
        pages.open(.recipeDetail(id: "soup", presentation: .cook))
        pages.open(.recipeDetail(id: "soup", presentation: .cook))
        #expect(pages.path == [.recipe("soup"), .cook("soup")])
        pages.open(.recipeDetail(id: "bread", presentation: .cook))
        #expect(pages.path.suffix(2) == [.recipe("bread"), .cook("bread")])
        pages.open(.recipeDetail(id: "stock", presentation: .detail))
        pages.open(.shoppingList)
        pages.open(.kitchen)
        #expect(pages.path.suffix(2) == [.recipe("stock"), .signIn])
        #expect(pages.route == .recipeDetail(id: "stock", presentation: .detail), "the recipe is still the page they are on")
    }

    @Test("signing in over a recipe or its cook is for that recipe; from the sign-in screen it is for none")
    func signingInFrom() {
        #expect(GuestPages().recipeSigningInFrom == nil)
        #expect(GuestPages(path: [.signIn]).recipeSigningInFrom == nil)
        #expect(GuestPages(path: [.recipe("soup")]).recipeSigningInFrom == nil)
        #expect(GuestPages(path: [.recipe("soup"), .signIn]).recipeSigningInFrom == "soup")
        #expect(GuestPages(path: [.recipe("soup"), .cook("soup"), .signIn]).recipeSigningInFrom == "soup")
    }

    @Test("closing the last page leaves the sign-in screen, and leaves Settings alone")
    func shellRoute() {
        let soup = AppRoute.recipeDetail(id: "soup", presentation: .detail)
        let open = GuestPages(path: [.recipe("soup")])
        #expect(open.shellRoute(replacing: GuestPages(), on: .kitchen) == soup)
        #expect(GuestPages().shellRoute(replacing: open, on: soup) == .kitchen)
        #expect(GuestPages().shellRoute(replacing: open, on: .settings) == .settings)
    }

    // MARK: What this device keeps

    @Test("a recipe, its cook and the page on show are there after a relaunch, and only for the same server")
    func relaunch() throws {
        try withDirectory { directory in
            let first = store(directory)
            let cook = try Self.cook("soup")
            first.read(Self.recipe("soup"))
            first.record(cook)
            first.showing(.recipeDetail(id: "soup", presentation: .cook))

            let next = store(directory)
            #expect(next.recipe("soup") == Self.recipe("soup"))
            #expect(next.progress(for: "soup") == cook)
            #expect(next.lastPage == .recipeDetail(id: "soup", presentation: .cook))
            #expect(next.savedResult("soup")?.recipe.id == "soup")
            #expect(next.savedResult("bread") == nil)

            let elsewhere = store(directory, server: URL(string: "http://localhost:8080")!)
            #expect(elsewhere.recipes.isEmpty, "another server's ids mean other recipes")
        }
    }

    @Test("the cook to go back to is the last one left part-way through")
    func unfinishedCook() throws {
        let guest = store()
        #expect(guest.unfinishedCook == nil)
        guest.read(Self.recipe("soup"))
        guest.record(try Self.cook("soup"))
        guest.read(Self.recipe("bread"))
        guest.record(CookModeProgress.starting(recipe: Self.recipe("bread"), startedAt: Self.stamp))
        #expect(guest.unfinishedCook?.recipe.id == "soup", "opening cook mode and touching nothing isn't a cook")
        guest.record(try Self.cook("bread"))
        #expect(guest.unfinishedCook?.recipe.id == "bread")
        guest.record(try Self.cook("bread").finishing(at: Self.stamp))
        guest.record(try Self.cook("soup").finishing(at: Self.stamp))
        #expect(guest.unfinishedCook == nil)
    }

    @Test("a cook whose checks were cleared isn't one to go back to, though its step stays")
    func clearedCook() throws {
        let guest = store()
        guest.read(Self.recipe("soup"))
        let cook = try CookModeProgress(recipeID: "soup", stepIDs: ["chop", "boil"], startedAt: Self.stamp)
            .selectingStep(id: "boil", updatedAt: Self.stamp)
        guest.record(cook)
        #expect(guest.unfinishedCook?.recipe.id == "soup")
        guest.record(cook.clearingProgress(at: Self.stamp))
        #expect(guest.unfinishedCook == nil)
        #expect(guest.progress(for: "soup")?.currentStepID == "boil")
    }

    @Test("only the recipes used last are kept")
    func capacity() {
        let guest = store()
        for number in 0...GuestRecipeStore.capacity {
            guest.read(Self.recipe("r\(number)"))
        }
        #expect(guest.recipes.count == GuestRecipeStore.capacity)
        #expect(guest.recipes.first?.id == "r\(GuestRecipeStore.capacity)")
        #expect(guest.recipe("r0") == nil)
    }

    @Test("a recipe that is no longer public goes, but a cook under way keeps its place")
    func forgetting() throws {
        let guest = store()
        guest.read(Self.recipe("soup"))
        guest.read(Self.recipe("bread"))
        guest.record(try Self.cook("bread"))
        guest.showing(.recipeDetail(id: "soup", presentation: .detail))
        guest.forget("soup")
        guest.forget("bread")
        #expect(guest.recipes.isEmpty)
        #expect(guest.lastPage == nil)
        #expect(guest.savedResult("bread") == nil)
        #expect(guest.progress(for: "bread") == (try Self.cook("bread")))
    }

    @Test("closing a page another window has moved on from keeps the later page")
    func closing() {
        let guest = store()
        let soup = AppRoute.recipeDetail(id: "soup", presentation: .detail)
        let bread = AppRoute.recipeDetail(id: "bread", presentation: .detail)
        guest.read(Self.recipe("soup"))
        guest.read(Self.recipe("bread"))
        guest.showing(bread)
        guest.closed(soup)
        #expect(guest.lastPage == bread)
        guest.closed(bread)
        #expect(guest.lastPage == nil)
    }

    private func state(account: String?) throws -> NativeShellContentState {
        .empty(
            authSessionState: try account.map {
                .authenticated(try AuthSession(
                    clientID: "cm_test",
                    accessToken: "access",
                    refreshToken: "refresh",
                    tokenType: "Bearer",
                    expiresAt: Date(timeIntervalSince1970: 2_000_000_000),
                    scope: NativeAuthSession.defaultScope,
                    accountID: $0
                ))
            } ?? .signedOut,
            environment: .production,
            configuration: .spoonjoyProduction,
            offlineIndicatorState: OfflineIndicatorState(display: .offline, dismissal: nil)
        )
    }

    @Test("signing out of an account leaves nothing of a guest's; opening the app signed out keeps it")
    func signingOutClears() throws {
        let guest = store()
        let timers = CookStepTimerRegistry()
        guest.read(Self.recipe("soup"))
        let signedOut = NativeAppBootstrapState.signedOut(try state(account: nil))
        guest.follow(signedOut, timers: timers, clock: CookTimerClock(), updateClock: { _ in }) { _ in }
        #expect(guest.recipe("soup") != nil)
        guest.follow(.offlineStale(try state(account: "chef")), timers: timers, clock: CookTimerClock(), updateClock: { _ in }) { _ in }
        guest.follow(signedOut, timers: timers, clock: CookTimerClock(), updateClock: { _ in }) { _ in }
        #expect(guest.recipes.isEmpty)
        #expect(signedOut.whoIsHere == .init(timerOwner: GuestRecipeStore.timerOwner, isGuest: true, hasOpenedAccount: false))
    }

    @Test("the page they signed in to is saved once, when the account opens, and not after a sign-in that came to nothing")
    func pageAfterSignIn() throws {
        let known = NativeAppBootstrapState.offlineStale(try state(account: "chef"))
        let signedOut = NativeAppBootstrapState.signedOut(try state(account: nil))
        let restoring = NativeAppBootstrapState.restoringCache(try state(account: "chef"))
        var page = PageAfterSignIn()
        func ready(_ state: NativeAppBootstrapState) -> Bool { page.isReady(for: state) }
        #expect(!ready(known), "nobody has just signed in")
        page.signedIn()
        #expect(!ready(restoring))
        #expect(ready(known))
        #expect(!ready(known))
        page.signedIn()
        #expect(!ready(signedOut))
        #expect(!ready(known))
    }

    // MARK: Reading from the server

    private final class Server: SpoonjoyAPITransport, @unchecked Sendable {
        var answer: Result<Recipe, APITransportError>
        private(set) var tokens: [String?] = []

        init(_ answer: Result<Recipe, APITransportError>) {
            self.answer = answer
        }

        func send<Value: Decodable & Equatable>(_: APIRequestBuilder, configuration: APIClientConfiguration, decode _: Value.Type) async throws -> APIEnvelope<Value> {
            tokens.append(configuration.bearerToken)
            let recipe = try answer.get()
            let data: Any = Value.self == RecipeDetailData.self
                ? RecipeDetailData(recipe: recipe)
                : RecipeListData(query: nil, limit: 1, cursor: nil, nextCursor: nil, hasMore: false, recipes: [RecipeSummary(recipe: recipe)])
            return APIEnvelope(requestID: "req_guest", data: try #require(data as? Value))
        }
    }

    private static func failure(_ kind: APITransportErrorKind, status: Int?) -> APITransportError {
        APITransportError(kind: kind, requestID: nil, statusCode: status, apiError: nil, retryDecision: .doNotRetry)
    }

    @Test("a public recipe is read with no account, opens again offline, and goes once the server hides it")
    func reading() async throws {
        let server = Server(.success(Self.recipe("soup")))
        let guest = store()
        let repository = GuestRecipeRepository(server: Self.server, transport: server, store: guest)
        #expect(try await repository.recipeDetail(id: "soup").recipe.id == "soup")
        #expect(try await repository.listRecipes(request: RecipeCatalogListRequest(query: nil, limit: 1)).rows.map(\.id) == ["soup"])
        #expect(server.tokens == [nil, nil])

        let offline = Self.failure(.offline, status: nil)
        server.answer = .failure(offline)
        #expect(try await repository.recipeDetail(id: "soup").recipe == Self.recipe("soup"))
        await #expect(throws: offline) { try await repository.recipeDetail(id: "bread") }

        server.answer = .failure(Self.failure(.apiError, status: 404))
        await #expect(throws: RecipeCatalogRepositoryError.recipeNotFound("soup")) { try await repository.recipeDetail(id: "soup") }
        #expect(guest.recipe("soup") == nil)
    }

    @Test("a missing recipe says it may be private and offers sign-in; one that didn't load offers another try")
    func failures() {
        let missing = GuestRecipeFailure(RecipeCatalogRepositoryError.recipeNotFound("soup"))
        #expect(missing == .missing)
        #expect(missing.message == "We couldn't find this recipe.")
        #expect(missing.guidance == "It may be private, or it may have been removed. If it's yours, sign in to open it.")
        #expect(missing.actionTitle == "Sign in")
        let unavailable = GuestRecipeFailure(Self.failure(.offline, status: nil))
        #expect(unavailable == .unavailable)
        #expect(unavailable.message == "We couldn't load this recipe.")
        #expect(unavailable.guidance == "Check your connection, then try again.")
        #expect(unavailable.actionTitle == "Try again")
    }

    @Test("a guest's recipe page offers only cooking and sharing")
    func actions() {
        func offered(isGuest: Bool) -> [RecipeDetailActionID] {
            RecipeDetailScreenViewModel(
                result: RecipeCatalogDetailResult(recipe: Self.recipe("soup"), source: .live(requestID: "req", validatedAt: Date(timeIntervalSince1970: 0))),
                context: RecipeDetailContext(
                    currentChefID: nil,
                    availableCookbooks: [],
                    savedInCookbookIDs: [],
                    hasIngredientsInShoppingList: false,
                    now: Date(timeIntervalSince1970: 0),
                    isGuest: isGuest
                )
            ).actions.availableActionIDs
        }
        #expect(offered(isGuest: true) == [.startCooking, .share])
        #expect(offered(isGuest: false).contains(.logCook))
    }
}
