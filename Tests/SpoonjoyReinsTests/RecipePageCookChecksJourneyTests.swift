import Foundation
import OuroReins
import SpoonjoyCore
@testable import SpoonjoyReins
import Testing

/// The recipe page and cook mode, headless: one cook of a recipe has one set of checks, as on the web, where the page
/// and cook mode share them. What the page checks, cook mode shows; what cook mode changes, the page shows; Clear
/// progress clears both; a relaunch keeps them; another account on the same device starts with none of them. A check the
/// cook makes counts the same on either: one that completes a timed step starts its timer, which the page shows and can
/// stop, at most once in a cook. Opening or restoring either view never starts a timer.
@MainActor
@Suite("RecipePageCookChecksJourney", .serialized)
struct RecipePageCookChecksJourneyTests {
    static let recipe = "recipe_page_cook"
    static let lemon = "ing_lemon"
    static let salt = "ing_salt"
    static let oil = "ing_oil"

    static let kitchen = SpoonjoyJourneyKitchen(recipes: [
        .init(recipe, "Journey Page And Cook", steps: [
            .init("step_zest", title: "Zest the lemon", "Zest the lemon into a bowl.", minutes: 10, ingredients: [
                .init(lemon, "lemon", 1, "whole"),
                .init(salt, "salt", 1, "tsp"),
                .init(oil, "oil", 2, "tbsp"),
            ]),
            .init("step_serve", title: "Serve", "Spoon the zest over the dish."),
        ]),
    ])

    private func pageChecked(_ screen: ReinsScreen, _ id: String) -> Bool {
        screen.state["checklist"]?[0]?.arrayValue?.first { $0["id"] == .string(id) }?["checked"] == true
    }

    private func cookChecked(_ screen: ReinsScreen, _ id: String) -> Bool {
        screen.state["ingredients"]?.arrayValue?.first { $0["id"] == .string(id) }?["checked"] == true
    }

    /// Another chef signed in on the same device, as after a sign-out and a different sign-in.
    private static func anotherChef() throws -> FixtureTokenVault {
        FixtureTokenVault(session: try anotherChefSession())
    }

    private static func anotherChefSession() throws -> AuthSession {
        try AuthSession(
            clientID: "cm_screenshot_validation",
            accessToken: "another_access_token",
            refreshToken: "another_refresh_token",
            tokenType: "Bearer",
            expiresAt: Date(timeIntervalSince1970: 2_000_000_000),
            scope: NativeAuthSession.defaultScope,
            accountID: "chef_another_cook"
        )
    }

    /// Opens the recipe page with `checked` checked on it.
    private func openRecipe(_ app: HeadlessApp, checking checked: [String]) async throws {
        try await app.journey.do("openRecipe", ["id": .string(Self.recipe)], until: { $0.focus == "recipe" })
        for id in checked {
            try await app.journey.do("toggleIngredient", ["id": .string(id)], until: { pageChecked($0, id) })
        }
    }

    private func startCooking(_ app: HeadlessApp, opensOn step: String = "Step 1 of 2") async throws {
        try await app.journey.do("startCooking", until: { $0.focus == "cook" && $0.state["step"] == .string(step) })
    }

    @Test func testCookModeOpensOnThePagesChecksJourney() async throws {
        try await headless {
            let app = try await HeadlessApp.launch(Self.kitchen)
            try await openRecipe(app, checking: [Self.lemon, Self.salt])
            try await startCooking(app)
            #expect(
                cookChecked(app.screen, Self.lemon) && cookChecked(app.screen, Self.salt) && !cookChecked(app.screen, Self.oil),
                "cook mode opened without the checks the page made"
            )
        }
    }

    @Test func testAPageCheckStartsTheStepsTimerWhichThePageShowsAndStopsJourney() async throws {
        try await headless {
            let app = try await HeadlessApp.launch(Self.kitchen)
            try await openRecipe(app, checking: [Self.lemon, Self.salt, Self.oil])
            await app.shell.cook.settle()
            #expect(app.shell.cook.registry.runningStepIDs(forRecipe: Self.recipe, owner: app.shell.cook.owner) == ["step_zest"], "the page's check left the step's timer unstarted")
            try await app.journey.expect("recipe", describing: "the page shows the step's running timer with a way to stop it") {
                $0.state["timers"]?.arrayValue?.contains { $0["step"] == "step_zest" } == true && $0.actionNames.contains("cancelTimer")
            }

            // Stopping it on the page, then unchecking and rechecking there, starts nothing: checks start it once a cook.
            try await app.journey.do("cancelTimer", ["step": "step_zest"], until: { $0.state["timers"]?.arrayValue?.isEmpty ?? true })
            try await app.journey.do("toggleIngredient", ["id": .string(Self.oil)], until: { !pageChecked($0, Self.oil) })
            try await app.journey.do("toggleIngredient", ["id": .string(Self.oil)], until: { pageChecked($0, Self.oil) })
            await app.shell.cook.settle()
            #expect(app.shell.cook.registry.runningStepIDs(forRecipe: Self.recipe, owner: app.shell.cook.owner).isEmpty, "rechecking on the page started the timer a second time")

            // Opening cook mode on the completed step starts nothing either.
            try await startCooking(app)
            await app.shell.cook.settle()
            #expect(app.shell.cook.registry.runningStepIDs(forRecipe: Self.recipe, owner: app.shell.cook.owner).isEmpty, "opening cook mode started the step's timer")
        }
    }

    /// As on the web, the page marks the step the cook is on, "You are here", once they have started: a check, or a
    /// turn past the first step in cook mode. Before that, and after Clear progress, it marks none.
    @Test func testThePageMarksTheStepTheCookIsOnOnceTheyStartJourney() async throws {
        try await headless {
            let app = try await HeadlessApp.launch(Self.kitchen)
            try await openRecipe(app, checking: [])
            #expect(app.screen.state["currentStep"] == .null, "the page marked a step before the cook started")
            try await app.journey.do("toggleIngredient", ["id": .string(Self.lemon)], until: { pageChecked($0, Self.lemon) })
            #expect(app.screen.state["currentStep"] == .number(1), "a check on the page left its step unmarked")
            try await app.journey.do("clearProgress", until: { $0.state["clearProgress"] == false })
            #expect(app.screen.state["currentStep"] == .null, "the page still marked a step after Clear progress")
        }
    }

    @Test func testThePageMarksTheStepCookModeTurnedToJourney() async throws {
        try await headless {
            let app = try await HeadlessApp.launch(Self.kitchen)
            try await openRecipe(app, checking: [])
            try await startCooking(app)
            try await app.journey.do("nextStep", until: { $0.state["step"] == "Step 2 of 2" })
            try await app.journey.do("goBack", until: { $0.focus == "recipe" })
            #expect(app.screen.state["currentStep"] == .number(2), "the page didn't mark the step cook mode turned to")
            // Clear progress keeps the cook's place (step 2), but nothing is started there, so nothing is marked.
            try await app.journey.do("toggleIngredient", ["id": .string(Self.lemon)], until: { pageChecked($0, Self.lemon) })
            try await app.journey.do("clearProgress", until: { $0.state["clearProgress"] == false })
            #expect(app.screen.state["currentStep"] == .null, "the page still marked step 2 after Clear progress")
        }
    }

    @Test func testThePageShowsCookModesChecksJourney() async throws {
        try await headless {
            let app = try await HeadlessApp.launch(Self.kitchen)
            try await openRecipe(app, checking: [Self.salt])
            try await startCooking(app)
            try await app.journey.do("checkIngredient", ["id": .string(Self.lemon), "checked": true], until: { cookChecked($0, Self.lemon) })
            try await app.journey.do("checkIngredient", ["id": .string(Self.salt), "checked": false], until: { !cookChecked($0, Self.salt) })
            try await app.journey.do("goBack", until: { $0.focus == "recipe" })
            #expect(pageChecked(app.screen, Self.lemon), "the page left out the lemon cook mode checked")
            #expect(!pageChecked(app.screen, Self.salt), "the page kept the salt cook mode unchecked")
        }
    }

    @Test func testClearProgressClearsCookModeJourney() async throws {
        try await headless {
            let app = try await HeadlessApp.launch(Self.kitchen)
            try await openRecipe(app, checking: [])
            try await startCooking(app)
            try await app.journey.do("checkIngredient", ["id": .string(Self.lemon), "checked": true], until: { cookChecked($0, Self.lemon) })
            try await app.journey.do("goBack", until: { $0.focus == "recipe" })
            try await app.journey.do("toggleIngredient", ["id": .string(Self.salt)], until: { pageChecked($0, Self.salt) })
            try await app.journey.do("clearProgress", until: { $0.state["clearProgress"] == false })
            try await startCooking(app)
            #expect(
                !cookChecked(app.screen, Self.lemon) && !cookChecked(app.screen, Self.salt) && !cookChecked(app.screen, Self.oil),
                "cook mode kept checks the page cleared"
            )
        }
    }

    /// As on the web: the checks go, the servings and the step stay, on the page, in cook mode and after a relaunch.
    @Test func testClearProgressKeepsTheScaleAndTheStepJourney() async throws {
        try await headless {
            let app = try await HeadlessApp.launch(Self.kitchen)
            try await openRecipe(app, checking: [Self.lemon])
            try await app.journey.do("incrementServes", until: { _ in app.shell.content.cookProgress(for: Self.recipe)?.scaleFactor != 1 })
            let scale = try #require(app.shell.content.cookProgress(for: Self.recipe)?.scaleFactor)
            try await startCooking(app)
            try await app.journey.do("swipe", ["direction": "next"], until: { $0.state["step"] == "Step 2 of 2" })
            try await app.journey.do("goBack", until: { $0.focus == "recipe" })
            try await app.journey.do("clearProgress", until: { $0.state["clearProgress"] == false && !$0.actionNames.contains("clearProgress") })
            #expect(!pageChecked(app.screen, Self.lemon))
            #expect(app.shell.content.cookProgress(for: Self.recipe)?.scaleFactor == scale, "Clear progress reset the servings")

            try await app.relaunch()
            try await app.journey.do("openRecipe", ["id": .string(Self.recipe)], until: { $0.focus == "recipe" })
            #expect(app.shell.content.cookProgress(for: Self.recipe)?.scaleFactor == scale, "the servings did not survive a relaunch")
            // Clear progress leaves the cook on the step it was on, not the first.
            try await startCooking(app, opensOn: "Step 2 of 2")
        }
    }

    @Test func testARelaunchKeepsCookModesChecksOnThePageJourney() async throws {
        try await headless {
            let app = try await HeadlessApp.launch(Self.kitchen)
            try await openRecipe(app, checking: [])
            try await startCooking(app)
            try await app.journey.do("checkIngredient", ["id": .string(Self.oil), "checked": true], until: { cookChecked($0, Self.oil) })
            try await app.relaunch()
            try await app.journey.do("openRecipe", ["id": .string(Self.recipe)], until: { $0.focus == "recipe" })
            #expect(pageChecked(app.screen, Self.oil), "after a relaunch the page left out the oil checked in cook mode")
        }
    }

    @Test func testAnotherChefStartsWithNoneOfTheChecksJourney() async throws {
        try await headless {
            let app = try await HeadlessApp.launch(Self.kitchen)
            try await openRecipe(app, checking: [Self.lemon])
            #expect(app.shell.content.cookProgress(for: Self.recipe)?.checkedIngredientIDs == [Self.lemon], "the page's check is the first chef's cook")
            var another = app.fixtures
            another.vault = try Self.anotherChef()
            try await app.relaunch(fixtures: another)
            #expect(app.shell.content.cookProgress(for: Self.recipe) == nil, "another chef inherited the first chef's cook")
            #expect(
                app.shell.recipePageProgress.snapshot(recipeID: Self.recipe)?.checkedIngredientIDs.isEmpty ?? true,
                "another chef's recipe page would open on the first chef's checks"
            )
        }
    }

    private func alarms(_ app: HeadlessApp) -> Set<UUID> {
        Set(app.shell.cook.registry.alarmIDsByStep.values)
    }

    /// The second chef's own cook of the recipe, with the whole timed step checked on the page.
    private func checkTheWholeStep(_ app: HeadlessApp, _ recipe: Recipe) throws {
        let start = CookModeProgress.starting(recipe: recipe, startedAt: app.shell.timestamp())
        let checked = try [Self.lemon, Self.salt, Self.oil].reduce(start) { try $0.togglingIngredient(id: $1, checked: true, updatedAt: app.shell.timestamp()) }
        app.shell.cook.pageChanged(recipe, from: start, to: checked)
    }

    /// A step timer the first chef's check started is theirs: another chef signed in on the same device neither sees it
    /// on the page nor can stop it, and is not held back by it. Their own check starts a timer of their own, under its
    /// own alarm, which their Cancel stops alone, and the first chef finds theirs again, under its first alarm, when they
    /// sign back in. Their kitchen is their own, so the second chef's page is driven as the page drives it.
    @Test func testAnotherChefNeitherSeesNorStopsTheFirstChefsTimerJourney() async throws {
        try await headless {
            var fixtures = SpoonjoyReinsFixtures()
            fixtures.vault = try FixtureTokenVault.signedIn()
            let app = try await HeadlessApp.launch(Self.kitchen, fixtures: fixtures)
            try await openRecipe(app, checking: [Self.lemon, Self.salt, Self.oil])
            await app.shell.cook.settle()
            let recipe = try #require(app.shell.content.recipe(id: Self.recipe))
            let step = try #require(recipe.steps.first)
            #expect(app.shell.cook.timers(recipe: recipe).count == 1)
            let first = try #require(app.shell.cook.registry.alarmIDsByStep.values.first)

            var another = fixtures
            another.vault = try Self.anotherChef()
            try await app.relaunch(fixtures: another)
            #expect(app.shell.content.trustedAccountID == "chef_another_cook")
            #expect(app.shell.cook.timers(recipe: recipe).isEmpty, "the second chef's page lists the first chef's running timer")

            // The page's Cancel, tried before they start anything, leaves the first chef's alarm running.
            try app.shell.cook.cancelTimer(recipe: recipe, step: step)
            #expect(alarms(app) == [first], "the second chef's Cancel stopped the first chef's timer")

            // Checking the whole step on the page starts a timer of their own, beside the first chef's.
            try checkTheWholeStep(app, recipe)
            await app.shell.cook.settle()
            #expect(app.shell.cook.scheduledAlarms.count == 1, "the first chef's running timer stopped the second chef's own from starting")
            let both = alarms(app)
            #expect(both.count == 2 && both.contains(first), "the second chef's timer is not an alarm of its own")
            #expect(app.shell.cook.timers(recipe: recipe).count == 1, "the second chef's page does not list exactly their own timer")

            // Their Cancel stops only theirs.
            try app.shell.cook.cancelTimer(recipe: recipe, step: step)
            #expect(alarms(app) == [first], "the second chef's Cancel did not stop exactly their own timer")
            #expect(app.shell.cook.timers(recipe: recipe).isEmpty)

            // The first chef signs back in: their page lists their timer, still under the alarm it started with.
            try await app.relaunch(fixtures: fixtures)
            try await app.journey.do("openRecipe", ["id": .string(Self.recipe)], until: { $0.focus == "recipe" })
            #expect(app.screen.state["timers"]?.arrayValue?.compactMap { $0["step"]?.stringValue } == ["step_zest"], "the first chef's page lost their running timer")
            #expect(app.screen.actionNames.contains("cancelTimer"), "the first chef cannot stop their own timer on the page")
            #expect(alarms(app) == [first], "the first chef's timer runs under another alarm than the one it started with")
        }
    }

    /// The first chef's last check on the page chooses the step's timer; another chef signs in on the device during the
    /// pause. The start does not happen, and nothing is remembered on the second chef's cook.
    @Test func testAPageStartChosenBeforeAnotherChefSignedInDoesNotHappenJourney() async throws {
        try await headless {
            let vault = try FixtureTokenVault.signedIn()
            var fixtures = SpoonjoyReinsFixtures()
            fixtures.vault = vault
            let app = try await HeadlessApp.launch(Self.kitchen, fixtures: fixtures)
            let hold = SpoonjoyReinsVoicePacer()
            app.shell.cook.autoStartHold = hold
            try await openRecipe(app, checking: [Self.lemon, Self.salt, Self.oil])

            try await vault.saveSession(try Self.anotherChefSession())
            await app.shell.store.bootstrap()
            #expect(app.shell.content.trustedAccountID == "chef_another_cook")
            hold.release()
            await app.shell.cook.settle()

            #expect(app.shell.cook.scheduledAlarms.isEmpty, "the first chef's page check started a timer after another chef signed in")
            #expect(alarms(app).isEmpty)
            #expect(
                app.shell.content.cookProgress(for: Self.recipe)?.autoStartedStepIDs.isEmpty ?? true,
                "the first chef's start was remembered on the second chef's cook"
            )
        }
    }

    /// A timer saved before timers had owners is no one's: the page never lists it or offers its Cancel, and a check
    /// starts the chef's own timer beside it. Its alarm keeps running.
    @Test func testATimerSavedBeforeTimersHadOwnersIsNotOnThePageJourney() async throws {
        try await headless {
            let app = try await HeadlessApp.launch(Self.kitchen)
            let unownedAlarm = UUID()
            let unownedKey = "\(Self.recipe)#step_zest"
            var clock = CookTimerClock()
            clock.start(alarmID: unownedAlarm, duration: 600, now: app.fixtures.now())
            try JSONEncoder().encode(SavedTimers(alarms: [unownedKey: unownedAlarm.uuidString], clock: clock))
                .write(to: app.directory.appendingPathComponent("native-cook-timers.json"), options: .atomic)
            try await app.relaunch()

            try await openRecipe(app, checking: [])
            #expect(app.screen.state["timers"]?.arrayValue?.isEmpty ?? true, "the page lists a timer no chef owns")
            #expect(!app.screen.actionNames.contains("cancelTimer"), "the page offers Cancel on a timer no chef owns")
            for id in [Self.lemon, Self.salt, Self.oil] {
                try await app.journey.do("toggleIngredient", ["id": .string(id)], until: { pageChecked($0, id) })
            }
            await app.shell.cook.settle()
            #expect(app.shell.cook.scheduledAlarms.count == 1, "the timer no chef owns kept the chef's own from starting")
            #expect(app.shell.cook.registry.alarmIDsByStep[unownedKey] == unownedAlarm)
        }
    }

    /// The timers file as the app keeps it in the kitchen folder.
    private struct SavedTimers: Encodable {
        let alarms: [String: String]
        let clock: CookTimerClock
    }
}

