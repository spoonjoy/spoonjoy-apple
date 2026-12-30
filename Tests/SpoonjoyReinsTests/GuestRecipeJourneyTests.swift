import Foundation
import OuroReins
import SpoonjoyCore
@testable import SpoonjoyReins
import Testing

/// Someone who is not signed in opens a link to a public recipe, reads it and cooks it on this device (#671).
@MainActor
@Suite("GuestRecipeJourney", .serialized)
struct GuestRecipeJourneyTests {
    static let recipe = "recipe_guest_soup"
    static let other = "recipe_guest_bread"
    static let kitchen = SpoonjoyJourneyKitchen(recipes: [
        .init(recipe, "Journey Guest Soup", chef: .init(id: "chef_far", username: "farchef"), steps: [
            .init("step_chop", title: "Chop", "Chop the onion.", minutes: 10, ingredients: [.init("ing_onion", "onion", 1), .init("ing_salt", "salt", 1, "tsp")]),
            .init("step_simmer", title: "Simmer", "Simmer the soup.", ingredients: [.init("ing_stock", "stock", 1, "l")]),
        ]),
        .init(other, "Journey Guest Bread", steps: [.init("step_mix", "Mix the dough.")]),
    ])
    static let link = URL(string: "https://spoonjoy.app/recipes/\(recipe)")!
    static let cookLink = URL(string: "https://spoonjoy.app/recipes/\(recipe)#cook")!
    static let page: ReinsValue = .string(AppRoute.recipeDetail(id: recipe, presentation: .detail).stateIdentifier)

    private struct Guest {
        let app: HeadlessApp
        let api: SpoonjoyFakeAPI
    }

    /// The app with nobody signed in. Signing in on the sign-in screen signs in to the fixture kitchen's account; its sync
    /// is off unless `syncs`, which Sign Out needs.
    private func launch(_ kitchen: SpoonjoyJourneyKitchen = kitchen, syncs: Bool = false) async throws -> Guest {
        let api = SpoonjoyFakeAPI(recipes: try kitchen.recipeValues())
        var fixtures = syncs ? SpoonjoyReinsFixtures.online(vault: .signedOut()) : SpoonjoyReinsFixtures(vault: .signedOut())
        fixtures.restoresPages = true
        fixtures.catalogTransport = URLSessionAPITransport(session: api)
        fixtures.cookSessionClient = { _ in SpoonjoyOffCookSessionClient() }
        fixtures.signInSession = try await FixtureTokenVault.signedIn().loadSession()
        return Guest(app: try await HeadlessApp.launch(kitchen, fixtures: fixtures), api: api)
    }

    private func openRecipe(_ app: HeadlessApp, _ url: URL = link) async throws {
        app.shell.openLink(url)
        try await app.journey.expect("recipe", describing: "the public recipe opened")
    }

    /// On step 2 with the onion checked and step 1's timer running, back on the recipe page.
    private func cookHalfway(_ app: HeadlessApp) async throws {
        try await app.journey.do("startCooking", until: { $0.focus == "cook" && $0.state["step"] == "Step 1 of 2" })
        try await app.journey.do("startTimer", until: { $0.state["ring"]?["running"] == true })
        try await app.journey.do("checkIngredient", ["id": "ing_onion", "checked": true])
        try await app.journey.do("nextStep", until: { $0.state["step"] == "Step 2 of 2" })
    }

    private func checked(_ screen: ReinsScreen) -> [String] {
        (screen.state["ingredientRows"]?.arrayValue ?? []).filter { $0["value"] == "used" }.compactMap { $0["id"]?.stringValue }
    }

    @Test func testReadsAndCooksAPublicRecipeAndReopensWhereTheyWere() async throws {
        try await headless {
            let guest = try await launch()
            let app = guest.app
            try await app.journey.expect("signIn")
            try await openRecipe(app)
            #expect(app.screen.state["title"] == "Journey Guest Soup")
            #expect(app.screen.state["offers"] == ["startCooking", "share"], "a guest is offered only what needs no account")
            #expect(app.screen.actionNames.contains("signIn"))
            #expect(!app.screen.actionNames.contains("report"))

            try await cookHalfway(app)
            #expect(app.screen.state["more"] == ["Scale", "Units", "Layout"])

            // The app is killed mid-cook and opened again: the same step, the same check, the same timer.
            try await app.relaunch()
            try await app.journey.expect("cook", describing: "cook mode reopened")
            #expect(app.screen.state["step"] == "Step 2 of 2")
            #expect(app.screen.state["runningTimers"] == 1)
            try await app.journey.do("goBack", until: { $0.focus == "recipe" })
            #expect(checked(app.screen) == ["ing_onion"])

            // Back at the sign-in screen, the cook is one tap away.
            try await app.journey.do("goBack", until: { $0.focus == "signIn" })
            #expect(app.screen.state["continueCooking"] == "Journey Guest Soup")
            try await app.journey.do("continueCooking", until: { $0.focus == "cook" && $0.state["step"] == "Step 2 of 2" })

            // Nothing left the device but reads of the public recipe, with no account on them.
            let requests = await guest.api.requests
            #expect(!requests.isEmpty)
            #expect(requests.allSatisfy { $0.method == "GET" && $0.path == "/api/v1/recipes/\(Self.recipe)" && !$0.isAuthorized })
        }
    }

    @Test func testCookLinkOpensOverItsRecipe() async throws {
        try await headless {
            let app = try await launch().app
            app.shell.openLink(Self.cookLink)
            try await app.journey.expect("cook", describing: "cook mode opened from the link")
            try await app.journey.do("goBack", until: { $0.focus == "recipe" })
            try await app.journey.do("goBack", until: { $0.focus == "signIn" })
        }
    }

    @Test func testASecondLinkKeepsTheFirstCook() async throws {
        try await headless {
            let app = try await launch().app
            try await openRecipe(app)
            try await cookHalfway(app)
            app.shell.openLink(URL(string: "https://spoonjoy.app/recipes/\(Self.other)")!)
            try await app.journey.expect("recipe", describing: "the second recipe opened", until: { $0.state["title"] == "Journey Guest Bread" })
            app.shell.openLink(Self.cookLink)
            try await app.journey.expect("cook", describing: "the first cook, where it was", until: { $0.state["step"] == "Step 2 of 2" })
            try await app.journey.do("goBack", until: { $0.focus == "recipe" })
            #expect(checked(app.screen) == ["ing_onion"])
        }
    }

    @Test func testSigningInFromTheRecipeKeepsTheCook() async throws {
        try await headless {
            let app = try await launch().app
            try await openRecipe(app)
            try await cookHalfway(app)
            try await app.journey.do("goBack", until: { $0.focus == "recipe" })

            // Back from sign-in returns to the recipe; signing in lands on it, in the account, with the cook as it was.
            try await app.journey.do("signIn", until: { $0.focus == "signIn" })
            try await app.journey.do("goBack", until: { $0.focus == "recipe" })
            try await app.journey.do("signIn", until: { $0.focus == "signIn" })
            try await app.journey.do("signIn", until: { $0.focus == "recipe" && !$0.actionNames.contains("signIn") })
            #expect(app.shell.content.trustedAccountID == SpoonjoyFixtureKitchen.accountID)
            #expect(checked(app.screen) == ["ing_onion"])
            #expect(app.screen.state["timers"]?.arrayValue?.count == 1, "the running timer went with the cook")
            try await app.journey.do("startCooking", until: { $0.focus == "cook" && $0.state["step"] == "Step 2 of 2" })
        }
    }

    /// Settings' Sign In opens sign-in, whatever Settings was opened over, and a sign-in there keeps the page and its cook.
    /// The Mac's Command-comma opens Settings from any page.
    @Test func testSettingsSignsInFromTheSignInPageARecipeOpened() async throws {
        try await headless {
            let app = try await launch().app
            try await openRecipe(app)
            try await app.journey.do("signIn", until: { $0.focus == "signIn" })
            try await app.journey.do("openSettings", until: { $0.focus == "settings" })
            try await app.journey.do("signIn", until: { $0.focus == "signIn" })
            try await app.journey.do("signIn", until: { $0.focus == "recipe" && !$0.actionNames.contains("signIn") })
        }
    }

    @Test func testSettingsOpenedOverARecipeOrItsCookSignsIn() async throws {
        try await headless {
            let app = try await launch().app
            try await openRecipe(app)
            app.shell.navigate(to: .settings)
            try await app.journey.expect("settings")
            try await app.journey.do("signIn", until: { $0.focus == "signIn" })
            try await app.journey.do("goBack", until: { $0.focus == "recipe" })

            try await cookHalfway(app)
            app.shell.navigate(to: .settings)
            try await app.journey.expect("settings")
            try await app.journey.do("closeSettings", until: { $0.focus == "cook" })
            app.shell.navigate(to: .settings)
            try await app.journey.expect("settings")
            try await app.journey.do("signIn", until: { $0.focus == "signIn" })
            try await app.journey.do("signIn", until: { $0.focus == "cook" && $0.state["step"] == "Step 2 of 2" })
            #expect(app.shell.content.trustedAccountID == SpoonjoyFixtureKitchen.accountID)
            #expect(app.shell.content.cookProgress(for: Self.recipe)?.checkedIngredientIDs == ["ing_onion"])
        }
    }

    /// The first sync after signing in can fail, and the app can close, before the account is known.
    @Test func testACookWaitsForTheAccountItIsGoingTo() async throws {
        try await headless {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            let server = URL(string: "https://spoonjoy.app")!
            let soup = try #require(try Self.kitchen.recipeValues().first)
            let cook = try CookModeProgress.starting(recipe: soup, startedAt: "2026-06-01T00:00:00Z")
                .togglingIngredient(id: "ing_onion", checked: true, updatedAt: "2026-06-01T00:00:00Z")
            let guest = GuestRecipeStore(directory: directory, server: server)
            guest.read(soup)
            guest.record(cook)
            guest.signingIn(from: soup.id)
            guest.handOver(to: try await launch().app.shell.store, clock: CookTimerClock())
            #expect(guest.progress(for: soup.id) == cook, "the cook left with no account to take it")

            let account = try await HeadlessApp.launch(Self.kitchen).shell.store
            GuestRecipeStore(directory: directory, server: server).handOver(to: account, clock: CookTimerClock())
            #expect(account.bootstrapState.contentState.cookProgress(for: soup.id)?.checkedIngredientIDs == cook.checkedIngredientIDs)
        }
    }

    /// The cook stays behind, as whoever signs in here need not be the one cooking. The timer is ringing in their hands all
    /// the same, so they can see it and stop it.
    @Test func testSigningInFromTheSignInScreenTakesTheTimerButNotTheCook() async throws {
        try await headless {
            let app = try await launch().app
            try await openRecipe(app)
            try await cookHalfway(app)
            try await app.journey.do("goBack", until: { $0.focus == "recipe" })
            try await app.journey.do("goBack", until: { $0.focus == "signIn" })
            try await app.journey.do("signIn", until: { $0.focus == "kitchen" })
            #expect(app.shell.content.cookProgress(for: Self.recipe) == nil, "a guest's cook landed in the next person's account")
            app.shell.openLink(Self.link)
            try await app.journey.expect("recipe")
            #expect(checked(app.screen).isEmpty)
            #expect(app.screen.state["timers"]?.arrayValue?.count == 1, "a timer kept running where no one can stop it")
            try await app.journey.do("cancelTimer", ["step": "step_chop"], until: { $0.state["timers"] == [] })
            #expect(app.shell.cook.registry.alarmIDsByStep.isEmpty)
        }
    }

    /// A new session, whose account the server names only in a first sync, and that sync fails.
    private func launchWithAFailingFirstSync() async throws -> Guest {
        let api = SpoonjoyFakeAPI(recipes: try Self.kitchen.recipeValues())
        await api.setSyncFailing(true)
        var fixtures = SpoonjoyReinsFixtures.online(api, base: SpoonjoyReinsFixtures(vault: .signedOut(), restoresPages: true))
        fixtures.signInSession = try AuthSession(
            clientID: "cm_new",
            accessToken: "new_access",
            refreshToken: "new_refresh",
            tokenType: "Bearer",
            expiresAt: Date(timeIntervalSince1970: 2_000_000_000),
            scope: NativeAuthSession.defaultScope,
            accountID: nil
        )
        return Guest(app: try await HeadlessApp.launch(Self.kitchen, fixtures: fixtures), api: api)
    }

    @Test func testARunningTimerCanBeStoppedAfterARelaunchBeforeTheAccountIsKnown() async throws {
        try await headless {
            let app = try await launchWithAFailingFirstSync().app
            try await openRecipe(app)
            try await cookHalfway(app)
            try await app.journey.do("goBack", until: { $0.focus == "recipe" })
            try await app.journey.do("goBack", until: { $0.focus == "signIn" })
            try await app.journey.do("signIn", until: { $0.focus == "syncFailed" })
            #expect(app.shell.reinsNode.state["timers"] == ["step_chop"])

            try await app.relaunch()
            try await app.journey.expect("syncFailed", describing: "the account is still not known")
            #expect(app.shell.reinsNode.state["timers"] == ["step_chop"], "a timer kept running where no one can stop it")
            try await app.journey.do("cancelTimer", ["step": "step_chop"], until: { !$0.actionNames.contains("cancelTimer") })
            #expect(app.shell.cook.registry.alarmIDsByStep.isEmpty)
        }
    }

    @Test func testThePageTheySignedInFromIsTheirsAfterARetry() async throws {
        try await headless {
            let guest = try await launchWithAFailingFirstSync()
            let app = guest.app
            try await openRecipe(app)
            try await app.journey.do("signIn", until: { $0.focus == "signIn" })
            try await app.journey.do("signIn", until: { $0.focus == "syncFailed" })
            await guest.api.setSyncFailing(false)
            try await app.journey.do("trySyncAgain", until: { $0.focus == "recipe" && !$0.actionNames.contains("signIn") })
            #expect(app.shell.content.trustedAccountID == SpoonjoyFixtureKitchen.accountID)

            try await app.relaunch()
            try await app.journey.expect("recipe", describing: "the account reopens on the recipe they signed in from")
        }
    }

    /// Signing in from the sign-in screen, the account goes back to the page it was on. The kitchen, on show until the
    /// retry finds the account, must not be saved over it.
    @Test func testTheAccountsSavedPageSurvivesARetry() async throws {
        try await headless {
            let guest = try await launchWithAFailingFirstSync()
            let app = guest.app
            let state = app.directory.appendingPathComponent("native-app-state.json")
            var saved = try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: state)) as? [String: Any])
            saved["accountID"] = SpoonjoyFixtureKitchen.accountID
            saved["lastOpenedRoute"] = AppRoute.recipeDetail(id: Self.other, presentation: .detail).stateIdentifier
            try JSONSerialization.data(withJSONObject: saved).write(to: state)
            try await app.relaunch()

            try await app.journey.do("signIn", until: { $0.focus == "syncFailed" })
            await guest.api.setSyncFailing(false)
            // The app's own retry, as when the network comes back: no button that would go back to the page by itself.
            await app.shell.store.bootstrap()
            try await app.journey.expect("recipe", describing: "back on the account's page", until: { $0.state["title"] == "Journey Guest Bread" })
            try await app.relaunch()
            try await app.journey.expect("recipe", describing: "the kitchen was saved over the page", until: { $0.state["title"] == "Journey Guest Bread" })
        }
    }

    @Test func testSigningInKeepsACookTheAccountAlreadyHas() async throws {
        try await headless {
            var kitchen = Self.kitchen
            let soup = try #require(try kitchen.recipeValues().first)
            let theirs = try CookModeProgress.starting(recipe: soup, startedAt: "2026-06-01T00:00:00Z")
                .togglingIngredient(id: "ing_salt", checked: true, updatedAt: "2026-06-01T00:00:00Z")
            kitchen.cookProgress = [Self.recipe: theirs]
            let app = try await launch(kitchen).app
            try await openRecipe(app)
            try await cookHalfway(app)
            try await app.journey.do("goBack", until: { $0.focus == "recipe" })
            try await app.journey.do("signIn", until: { $0.focus == "signIn" })
            try await app.journey.do("signIn", until: { $0.focus == "recipe" && !$0.actionNames.contains("signIn") })
            #expect(checked(app.screen) == ["ing_salt"], "the account's own cook was replaced")
            #expect(app.screen.state["timers"]?.arrayValue?.count == 1, "a running timer must stay where its cook can stop it")
        }
    }

    /// The account set a timer on the step and signed out, so its alarm still runs; then a guest timed the same step.
    @Test func testAStepTheAccountAlreadyTimesKeepsThatOneTimer() async throws {
        try await headless {
            let app = try await launch(syncs: true).app
            try await app.journey.expect("signIn")
            try await app.journey.do("signIn", until: { $0.focus == "kitchen" })
            app.shell.openLink(Self.cookLink)
            try await app.journey.expect("cook")
            try await app.journey.do("startTimer", until: { $0.state["ring"]?["running"] == true })
            let theirs = Set(app.shell.cook.registry.alarmIDsByStep.values)
            try await app.journey.do("goBack", until: { $0.focus != "cook" })
            app.shell.navigate(to: .kitchen)
            try await app.journey.expect("kitchen")
            try await signOut(app)

            try await openRecipe(app)
            try await cookHalfway(app)
            #expect(app.shell.cook.registry.alarmIDsByStep.count == 2)
            try await app.journey.do("goBack", until: { $0.focus == "recipe" })
            try await app.journey.do("signIn", until: { $0.focus == "signIn" })
            try await app.journey.do("signIn", until: { $0.focus == "recipe" && !$0.actionNames.contains("signIn") })
            #expect(Set(app.shell.cook.registry.alarmIDsByStep.values) == theirs, "the guest's second alarm kept running")
            try await app.journey.do("cancelTimer", ["step": "step_chop"], until: { $0.state["timers"] == [] })
            #expect(app.shell.cook.registry.alarmIDsByStep.isEmpty)
        }
    }

    private func signOut(_ app: HeadlessApp) async throws {
        try await app.journey.do("openSettings", until: { $0.focus == "settings" })
        try await app.journey.do("signOut", until: { $0.focus == "confirmSignOut" })
        try await app.journey.do("confirm", until: { $0.actionNames.contains("closeSettings") })
        try await app.journey.do("closeSettings", until: { $0.focus == "signIn" })
    }

    @Test func testSigningOutClearsAGuestsCooks() async throws {
        try await headless {
            let app = try await launch(syncs: true).app
            try await openRecipe(app)
            try await cookHalfway(app)
            try await app.journey.do("goBack", until: { $0.focus == "recipe" })
            try await app.journey.do("goBack", until: { $0.focus == "signIn" })
            try await app.journey.do("signIn", until: { $0.focus == "kitchen" })
            try await signOut(app)
            #expect(app.screen.state["continueCooking"] == nil)
            try await openRecipe(app)
            #expect(checked(app.screen).isEmpty)
            #expect(app.screen.state["timers"] == [], "the next guest sees an earlier guest's timer")
        }
    }

    @Test func testAMissingOrPrivateRecipeSaysSo() async throws {
        try await headless {
            let guest = try await launch()
            let app = guest.app
            // Read once, then made private: the saved copy goes too.
            try await openRecipe(app)
            await guest.api.hide(Self.recipe)
            try await app.journey.do("goBack", until: { $0.focus == "signIn" })
            app.shell.openLink(Self.link)
            try await app.journey.expect("notFound", describing: "the recipe is no longer public")
            #expect(app.screen.state["message"] == "We couldn't find this recipe.")
            #expect(app.screen.state["guidance"]?.stringValue?.contains("private") == true)
            try await app.journey.do("signIn", until: { $0.focus == "signIn" })
            try await app.journey.do("goBack", until: { $0.focus == "notFound" })
        }
    }

    @Test func testOffline() async throws {
        try await headless {
            let guest = try await launch()
            let app = guest.app
            await guest.api.setOffline(true)
            app.shell.openLink(Self.link)
            try await app.journey.expect("notFound", describing: "no copy to show", until: { $0.state["message"] == "We couldn't load this recipe." })
            await guest.api.setOffline(false)
            try await app.journey.do("tryAgain", until: { $0.focus == "recipe" })

            // Read once, it opens and cooks with no connection.
            await guest.api.setOffline(true)
            try await app.relaunch()
            try await app.journey.expect("recipe", describing: "the saved copy opened")
            try await app.journey.do("startCooking", until: { $0.focus == "cook" })
        }
    }

    @Test func testOtherLinksStillAskForSignIn() async throws {
        try await headless {
            let app = try await launch().app
            app.shell.openLink(URL(string: "https://spoonjoy.app/shopping-list")!)
            try await app.journey.expect("signIn")
            #expect(app.screen.state["pendingRoute"] == .string(AppRoute.shoppingList.stateIdentifier))
        }
    }
}
