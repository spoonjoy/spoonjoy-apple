import SpoonjoyCore
import XCTest

/// Siri and Shortcuts against the real app. A simulator has no Siri to speak to, so AppIntentsTesting stands in for the
/// spoken request: it runs each App Shortcut's intent out of process, by bundle identifier, the way Siri does once it
/// has matched the phrase. Everything after the phrase is real: the recipe query Siri asks "Which Spoonjoy recipe?"
/// with, each intent's `perform()` in the app's process, cook mode on screen, the cook sync and QA's shopping list.
/// Matching the spoken phrase itself needs a device (spoonjoy/app-store-submission/siri in the desk has the checklist).
@MainActor
final class SiriJourney: JourneyTestCase {
    @available(iOS 27.0, *)
    func testSiriShortcutsDriveCookModeAndShoppingJourney() async throws {
        let account = try JourneyAccounts.account(1)
        let token = try JourneyAccounts.runToken()
        let title = "Journey \(token) Siri J3"
        let eggs = "Journey\(token)siri-eggs"
        let qa = try await JourneyQAClient.signIn(account)
        let recipeID = try await qa.createRecipe(
            title: title,
            steps: [
                RecipeStepDraft(
                    stepNum: 1,
                    stepTitle: "Brown the butter",
                    description: "Melt the butter and let it foam until it smells nutty.",
                    duration: 4,
                    ingredients: [RecipeIngredientDraft(quantity: 50, unit: "g", name: "Journey\(token)butter")],
                    outputStepNums: []
                ),
                RecipeStepDraft(stepNum: 2, stepTitle: "Add the sage", description: "Add the sage leaves and let them crisp.", duration: nil, ingredients: [], outputStepNums: []),
                RecipeStepDraft(stepNum: 3, stepTitle: "Toss the pasta", description: "Toss the pasta in the butter and serve.", duration: nil, ingredients: [], outputStepNums: [])
            ]
        )
        let journey = JourneyApp.launchFresh()
        journey.signIn(as: account.username, password: account.password)
        XCTAssertTrue(
            journey.element(JourneyID.kitchenRoot).waitForExistence(timeout: JourneyApp.networkTimeout),
            "Signing in did not open the kitchen."
        )
        // The job's simulator is an iPhone Duo, whose hinge may read closed on a later launch; cook mode then shows the
        // cover glance instead of the step page (run 43196335144). The cook talks to Siri with the phone open, so every
        // launch from here on reports it lying flat.
        journey.useForcedPostureOnNextLaunch("flat")
        journey.relaunch()
        let siri = JourneyIntents()
        try await siri.waitUntilRegistered()

        // A cook asks Siri for a recipe in their kitchen, so the journey waits until the kitchen shows it: the app has
        // synced it, and Siri must then find it by name (run 43099980913 asked before the sync and found nothing).
        XCTAssertTrue(
            journey.element(JourneyID.kitchenRecipe, labelContaining: title).waitForExistence(timeout: JourneyApp.networkTimeout),
            "The kitchen never showed the new recipe, so the app had not synced it. Screen: \(journey.screen)"
        )
        // "Start cooking in Spoonjoy" → "Which Spoonjoy recipe?" → the cook says the title. The recipe query must find
        // it by name, and Start Cooking must open it in cook mode.
        let recipe = try await siri.recipe(titled: title, recipeID: recipeID)
        try await siri.startCooking(recipe)
        // Start Cooking's perform() hands the system the cook link to open (`opensIntent: OpenURLIntent`, the link that
        // CookModeParityTests pins). Siri opens it; AppIntentsTesting only runs perform() and left the app on the kitchen
        // (run 43192397701), so the journey opens that same link the way the system would. That Siri itself follows the
        // link is on the device checklist. AppIntentsTesting returns only the intent's value, not its opensIntent, so here
        // the journey proves perform() succeeds for this recipe; the link itself is CookModeParityTests' to pin.
        journey.openLink(try XCTUnwrap(URL(string: "spoonjoy://recipes/\(recipeID)/cook")))
        XCTAssertTrue(
            stepMeta(journey, "Step 1 of 3").waitForExistence(timeout: JourneyApp.networkTimeout),
            "Start Cooking did not open the recipe in cook mode at step 1. Screen: \(journey.screen)"
        )
        journey.attachScreenshot(named: "siri-01-start-cooking", to: self)

        // "Next step in Spoonjoy" turns the page; "Previous step" turns it back; "Read the step" leaves it put.
        try await siri.nextStep()
        XCTAssertTrue(
            stepMeta(journey, "Step 2 of 3").waitForExistence(timeout: JourneyApp.interactionTimeout),
            "Next step did not move cook mode to step 2. Screen: \(journey.screen)"
        )
        journey.attachScreenshot(named: "siri-02-next-step", to: self)
        try await siri.previousStep()
        XCTAssertTrue(
            stepMeta(journey, "Step 1 of 3").waitForExistence(timeout: JourneyApp.interactionTimeout),
            "Previous step did not move cook mode back to step 1. Screen: \(journey.screen)"
        )
        try await siri.readStep()
        XCTAssertFalse(
            stepMeta(journey, "Step 2 of 3").waitForExistence(timeout: 2),
            "Read the step moved cook mode off step 1. Screen: \(journey.screen)"
        )
        XCTAssertTrue(stepMeta(journey, "Step 1 of 3").exists, "Read the step moved cook mode off step 1. Screen: \(journey.screen)")

        // "Start the step timer in Spoonjoy" on the timed step starts its timer.
        try await siri.startStepTimer()
        XCTAssertTrue(
            journey.element(JourneyID.cookTimerRunning).waitForExistence(timeout: JourneyApp.interactionTimeout),
            "Start the step timer did not start step 1's timer. Screen: \(journey.screen)"
        )
        journey.attachScreenshot(named: "siri-03-step-timer", to: self)

        try await siri.nextStep()
        XCTAssertTrue(
            stepMeta(journey, "Step 2 of 3").waitForExistence(timeout: JourneyApp.interactionTimeout),
            "The second Next step did not move cook mode to step 2. Screen: \(journey.screen)"
        )

        // "Add to my Spoonjoy shopping list" → "What should I add?" → the cook names it. It reaches QA's list.
        try await siri.addShoppingItem(named: eggs, quantity: 6)
        let list = try await qa.shoppingList(waitingForItemNamed: eggs)
        XCTAssertTrue(
            list.receiptItems.contains { $0.name.localizedCaseInsensitiveContains(eggs) },
            "Add Shopping Item did not put \(eggs) on QA's shopping list."
        )

        // Live: Siri's step reaches QA's cook session, so the relaunch below reads it back rather than racing the sync.
        let synced = try await qa.cookSession(recipeID: recipeID, waitingForStep: 1)
        XCTAssertEqual(synced.activeStepIndex, 1, "QA's cook session is not on step 2 after Siri moved it there.")

        // After a relaunch, cook mode reopens where Siri left it, and the list still holds the item.
        let cookLink = try XCTUnwrap(URL(string: "spoonjoy://recipes/\(recipeID)/cook"))
        verifyAfterRelaunch(journey) {
            journey.openLink(cookLink)
            XCTAssertTrue(
                stepMeta(journey, "Step 2 of 3").waitForExistence(timeout: JourneyApp.networkTimeout),
                "Cook mode did not reopen at the step Siri moved it to. Screen: \(journey.screen)"
            )
            journey.attachScreenshot(named: "siri-04-after-relaunch", to: self)
        }
        let afterRelaunch = try await qa.cookSession(recipeID: recipeID)
        XCTAssertGreaterThanOrEqual(afterRelaunch.revision, synced.revision, "A relaunch moved QA's cook session backwards.")
        let listAfterRelaunch = try await qa.shoppingList()
        XCTAssertTrue(
            listAfterRelaunch.receiptItems.contains { $0.name.localizedCaseInsensitiveContains(eggs) },
            "\(eggs) left QA's shopping list after a relaunch."
        )
    }

    /// A signed-out phone holds none of the account's recipes or shopping in the system's real Spotlight: after Sign Out
    /// (issue #770), and when the app opens signed out though an earlier Sign Out never cleared it (issue #776). For the
    /// second, the journey reset removes the session and the cache but leaves Spotlight, as quitting right after Sign Out
    /// can. A sync that finishes during Sign Out can't be timed against QA; NativeLiveStoreTests covers that.
    @available(iOS 27.0, *)
    func testSignedOutPhoneLeavesNothingInSpotlightJourney() async throws {
        executionTimeAllowance = 900
        let account = try JourneyAccounts.account(1)
        let token = try JourneyAccounts.runToken()
        let title = "Journey \(token) Spotlight supper"
        let item = "Journey\(token)spotlight-leeks"
        let qa = try await JourneyQAClient.signIn(account)
        _ = try await qa.createRecipe(
            title: title,
            steps: [RecipeStepDraft(stepNum: 1, stepTitle: "Cook", description: "Cook the leeks.", duration: nil, ingredients: [], outputStepNums: [])]
        )
        try await qa.addShoppingItem(name: item, quantity: 2, unit: "each")
        let siri = JourneyIntents()

        let journey = JourneyApp.launchFresh(environment: JourneyApp.readsSpotlight)
        try await siri.waitUntilRegistered()
        signInToKitchen(journey, as: account)
        try await assertSpotlightHolds(title, item, "after signing in", journey, siri)

        journey.openSettings()
        journey.signOut()
        try await assertSpotlightEmpty(title, item, "after signing out", journey, siri)
        verifyAfterRelaunch(journey) {
            XCTAssertTrue(
                journey.element(JourneyID.passwordSignIn).waitForExistence(timeout: JourneyApp.launchTimeout),
                "The app was signed in again after a relaunch."
            )
        }
        try await assertSpotlightEmpty(title, item, "after a relaunch", journey, siri)

        signInToKitchen(journey, as: account)
        try await assertSpotlightHolds(title, item, "after signing in again", journey, siri)
        let signedOut = JourneyApp.launchFresh(environment: JourneyApp.readsSpotlight)
        try await assertSpotlightEmpty(title, item, "after opening signed out with no cache", signedOut, siri)
    }

    private func signInToKitchen(_ journey: JourneyApp, as account: JourneyAccount) {
        journey.signIn(as: account.username, password: account.password)
        XCTAssertTrue(
            journey.element(JourneyID.kitchenRoot).waitForExistence(timeout: JourneyApp.networkTimeout),
            "Signing in did not open the kitchen. Screen: \(journey.screen)"
        )
    }

    /// What Spotlight holds: the app's own reading, which covers every kind of entry, and another process's.
    private struct SpotlightReading {
        let entries: String
        let recipes: [String]
        let items: [String]

        var isEmpty: Bool { entries == "empty" && recipes.isEmpty && items.isEmpty }

        fileprivate func holds(_ title: String, _ item: String) -> Bool {
            entries.localizedCaseInsensitiveContains(title) && entries.localizedCaseInsensitiveContains(item)
                && !recipes.isEmpty && !items.isEmpty
        }
    }

    @available(iOS 27.0, *)
    private func assertSpotlightHolds(_ title: String, _ item: String, _ moment: String, _ journey: JourneyApp, _ siri: JourneyIntents) async throws {
        let reading = try await spotlight(title, item, journey, siri) { $0.holds(title, item) }
        XCTAssertTrue(reading.holds(title, item), "Spotlight lacks the account's entries \(moment): \(reading)")
    }

    /// Entries can come back after a deletion, so an empty Spotlight must still be empty ten seconds later.
    @available(iOS 27.0, *)
    private func assertSpotlightEmpty(_ title: String, _ item: String, _ moment: String, _ journey: JourneyApp, _ siri: JourneyIntents) async throws {
        let first = try await spotlight(title, item, journey, siri) { $0.isEmpty }
        XCTAssertTrue(first.isEmpty, "Spotlight still holds entries \(moment): \(first)")
        try await Task.sleep(for: .seconds(10))
        let later = try await spotlight(title, item, journey, siri) { _ in true }
        XCTAssertTrue(later.isEmpty, "Entries came back to Spotlight \(moment): \(later)")
    }

    /// Spotlight adds and removes entries on its own time, so this reads for about a minute, then returns the last reading.
    @available(iOS 27.0, *)
    private func spotlight(
        _ title: String,
        _ item: String,
        _ journey: JourneyApp,
        _ siri: JourneyIntents,
        attempts: Int = 30,
        until settled: (SpotlightReading) -> Bool
    ) async throws -> SpotlightReading {
        let reading = SpotlightReading(
            entries: journey.spotlightEntries,
            recipes: try await siri.spotlight(.recipe, matching: title),
            items: try await siri.spotlight(.shoppingItem, matching: item)
        )
        guard !settled(reading), attempts > 1 else {
            return reading
        }
        try await Task.sleep(for: .seconds(2))
        return try await spotlight(title, item, journey, siri, attempts: attempts - 1, until: settled)
    }

    private func stepMeta(_ journey: JourneyApp, _ text: String) -> XCUIElement {
        journey.element(JourneyID.cookStepMeta, labelContaining: text)
    }
}
