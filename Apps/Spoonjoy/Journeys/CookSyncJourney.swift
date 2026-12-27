import SpoonjoyCore
import XCTest

/// Live journey: checking an ingredient in cook mode reaches QA's cook-session store. The test process reads the
/// session straight from QA with the account's own bearer token, so a pass proves the server holds the check and not
/// only this device, and a relaunch never moves QA's revision backwards. The cook-mode logic itself (ordering, timers,
/// page turns, saved progress) is proved headless in SpoonjoyReinsTests; this journey keeps only what needs QA or the
/// real UI and OS: the recipe page's step stays put when a check shows Clear progress, the cook session's Live Activity
/// on SpringBoard, and cook mode's layout at the largest accessibility text size.
@MainActor
final class CookSyncJourney: JourneyTestCase {
    func testCookModeCheckReachesTheServerJourney() async throws {
        let account = try JourneyAccounts.account(4)
        let token = try JourneyAccounts.runToken()
        let title = "Journey \(token) Cook Sync J4"
        let lemon = "Journey\(token)lemon"
        let qa = try await JourneyQAClient.signIn(account)
        let recipeID = try await qa.createRecipe(
            title: title,
            steps: [
                RecipeStepDraft(
                    stepNum: 1,
                    stepTitle: "Zest the lemon",
                    description: "Zest the lemon into a bowl.",
                    duration: 10,
                    ingredients: [
                        RecipeIngredientDraft(quantity: 1, unit: "whole", name: lemon),
                        RecipeIngredientDraft(quantity: 1, unit: "tsp", name: "Journey\(token)salt")
                    ],
                    outputStepNums: []
                ),
                RecipeStepDraft(
                    stepNum: 2,
                    stepTitle: "Serve",
                    description: "Spoon the zest over the dish.",
                    duration: nil,
                    ingredients: [],
                    outputStepNums: []
                )
            ]
        )
        let ingredientID = try await qa.ingredientID(named: lemon, inRecipe: recipeID)
        let journey = JourneyApp.launchFresh()

        journey.signIn(as: account.username, password: account.password)
        XCTAssertTrue(
            journey.element(JourneyID.kitchenRoot).waitForExistence(timeout: JourneyApp.networkTimeout),
            "Signing in did not open the kitchen."
        )
        journey.openTab(JourneyCopy.recipesTab)
        journey.openRecipe(titled: title, from: JourneyID.recipesRow)

        // UI: Clear progress has room kept for it in the Steps heading, so a check that shows it moves nothing above the
        // step, and clearing moves nothing back.
        let pageLemon = journey.element(JourneyID.recipeDetailIngredient, labelContainingIgnoringCase: lemon)
        let recipeTitle = journey.element(JourneyID.recipeDetailTitle)
        let stepOne = journey.element(JourneyID.recipeDetailStep(1))
        XCTAssertTrue(
            pageLemon.waitForExistence(timeout: JourneyApp.networkTimeout),
            "The recipe page does not list the lemon. Screen: \(journey.screen)"
        )
        let stepOffsetBeforeCheck = stepOne.frame.minY - recipeTitle.frame.minY
        journey.attachScreenshot(named: "00-recipe-before-check", to: self)
        JourneyTruncation.assertNone(journey, on: "The recipe page at the default text size")
        pageLemon.tap()
        XCTAssertTrue(
            journey.element(JourneyID.recipeDetailClearProgress).waitForExistence(timeout: JourneyApp.interactionTimeout),
            "Clear progress did not appear after a check. Screen: \(journey.screen)"
        )
        XCTAssertEqual(
            stepOne.frame.minY - recipeTitle.frame.minY,
            stepOffsetBeforeCheck,
            accuracy: 0.5,
            "Checking an ingredient moved the step down the page."
        )
        journey.attachScreenshot(named: "00a-recipe-ingredient-checked", to: self)
        journey.tap(JourneyID.recipeDetailClearProgress)
        XCTAssertTrue(
            journey.element(JourneyID.recipeDetailClearProgress).waitForNonExistence(timeout: JourneyApp.interactionTimeout),
            "Clear progress stayed after there was nothing left to clear."
        )
        XCTAssertEqual(
            stepOne.frame.minY - recipeTitle.frame.minY,
            stepOffsetBeforeCheck,
            accuracy: 0.5,
            "Clearing progress moved the step."
        )
        try await verifyAddToListStaysReachable(journey, row: pageLemon, ingredient: lemon, qa: qa)

        journey.tap(JourneyID.recipeDetailCook)
        let ingredient = journey.element(JourneyID.cookIngredient, labelContainingIgnoringCase: lemon)
        XCTAssertTrue(
            ingredient.waitForExistence(timeout: JourneyApp.networkTimeout),
            "Cook mode does not list the lemon. Screen: \(journey.screen)"
        )
        ingredient.tap()
        journey.attachScreenshot(named: "01-checked-in-cook-mode", to: self)
        JourneyTruncation.assertNone(journey, on: "The cook step at the default text size")

        // Live: the app sends after a short pause; the test process reads QA until the check arrives.
        let reading = try await qa.cookSession(recipeID: recipeID, waitingForChecked: ingredientID)
        XCTAssertGreaterThan(reading.revision, 0, "QA's cook session has not moved past revision 0.")
        XCTAssertTrue(reading.checkedIngredientIDs.contains(ingredientID), "QA's cook session does not hold the checked ingredient.")
        let attachment = XCTAttachment(string: reading.redactedBody)
        attachment.name = "qa-cook-session-response (bearer token redacted)"
        attachment.lifetime = .keepAlways
        add(attachment)

        // OS: the cook session's Live Activity on SpringBoard.
        verifyCookSessionLiveActivity(journey, returnTo: ingredient)

        // UI: after a relaunch at the largest accessibility text size, cook mode's step text, ring and card fit.
        let cookLink = try XCTUnwrap(URL(string: "spoonjoy://recipes/\(recipeID)/cook"))
        journey.useLargestAccessibilityTextOnNextLaunch()
        verifyAfterRelaunch(journey) {
            journey.openLink(cookLink)
            verifyLargestTextLayout(journey)
            journey.attachScreenshot(named: "06-after-relaunch-largest-text", to: self)
            JourneyTruncation.assertNone(journey, on: "The cook step at the largest text size")
        }

        // Live: the relaunch's own sync never moves QA's cook session backwards.
        let afterRelaunch = try await qa.cookSession(recipeID: recipeID, waitingForChecked: ingredientID)
        XCTAssertGreaterThanOrEqual(afterRelaunch.revision, reading.revision, "A relaunch moved QA's cook session backwards.")
    }

    /// Live, on both surfaces: Finish cooking on the phone against an ordinary Close. Each recipe gets a check, so QA's
    /// Cooking now lists both. The closed cook must stay listed, or this run cannot tell the two apart. The finished one
    /// should leave the list the web Kitchen and agents read, since the shared kitchen-counter contract says a finished
    /// cook is over. The steps have no durations, so no timer starts.
    func testFinishingACookEndsItOnTheOtherSurfaceJourney() async throws {
        let account = try JourneyAccounts.account(4)
        let token = try JourneyAccounts.runToken()
        let qa = try await JourneyQAClient.signIn(account)
        let closed = try await twoStepRecipe(qa, title: "Journey \(token) Cook Closed J4", ingredient: "Journey\(token)basil")
        let finished = try await twoStepRecipe(qa, title: "Journey \(token) Cook Finished J4", ingredient: "Journey\(token)thyme")
        let journey = JourneyApp.launchFresh()
        journey.signIn(as: account.username, password: account.password)
        XCTAssertTrue(
            journey.element(JourneyID.kitchenRoot).waitForExistence(timeout: JourneyApp.networkTimeout),
            "Signing in did not open the kitchen."
        )

        // Control: a check, then Close.
        try checkFirstIngredient(journey, of: closed)
        _ = try await qa.cookSession(recipeID: closed.id, waitingForChecked: closed.ingredientID)
        journey.tap(JourneyID.cookClose)

        // Finish: a check, a turn to the last step, Finish cooking, then Done.
        try checkFirstIngredient(journey, of: finished)
        _ = try await qa.cookSession(recipeID: finished.id, waitingForChecked: finished.ingredientID)
        journey.element(JourneyID.cookPage).swipeLeft()
        _ = try await qa.cookSession(recipeID: finished.id, waitingForStep: 1)
        let finish = journey.element(JourneyID.cookFinish)
        XCTAssertTrue(
            finish.waitForExistence(timeout: JourneyApp.interactionTimeout),
            "The last step has no Finish cooking. Screen: \(journey.screen)"
        )
        journey.swipeUpUntilHittable(finish)
        finish.tap()
        journey.tap(JourneyID.cookFinishDone)
        journey.attachScreenshot(named: "finish-01-after-done", to: self)

        let kitchenLink = try XCTUnwrap(URL(string: "spoonjoy://kitchen"))
        verifyAfterRelaunch(journey) {
            journey.openLink(kitchenLink)
            XCTAssertTrue(
                journey.element(JourneyID.kitchenRoot).waitForExistence(timeout: JourneyApp.networkTimeout),
                "The kitchen did not open after a relaunch. Screen: \(journey.screen)"
            )
            journey.attachScreenshot(named: "finish-02-kitchen-after-relaunch", to: self)
        }

        let closedID = closed.id
        let finishedID = finished.id
        let listed = try await qa.cookingNowRecipeIDs(until: { $0.contains(closedID) && !$0.contains(finishedID) })
        XCTAssertTrue(
            listed.contains(closed.id),
            "The closed cook left QA's Cooking now, so this run cannot tell Finish cooking from Close. Listed: \(listed)"
        )
        XCTAssertFalse(
            listed.contains(finished.id),
            "Finish cooking on the phone left the recipe in QA's Cooking now, which the web Kitchen and agents read. Listed: \(listed)"
        )
    }

    private struct SeededRecipe {
        let id: String
        let ingredient: String
        let ingredientID: String
    }

    private func twoStepRecipe(_ qa: JourneyQAClient, title: String, ingredient: String) async throws -> SeededRecipe {
        let id = try await qa.createRecipe(
            title: title,
            steps: [
                RecipeStepDraft(
                    stepNum: 1,
                    stepTitle: "Pick",
                    description: "Pick the leaves.",
                    duration: nil,
                    ingredients: [RecipeIngredientDraft(quantity: 1, unit: "bunch", name: ingredient)],
                    outputStepNums: []
                ),
                RecipeStepDraft(
                    stepNum: 2,
                    stepTitle: "Serve",
                    description: "Scatter the leaves over the dish.",
                    duration: nil,
                    ingredients: [],
                    outputStepNums: []
                )
            ]
        )
        return SeededRecipe(id: id, ingredient: ingredient, ingredientID: try await qa.ingredientID(named: ingredient, inRecipe: id))
    }

    /// Opens the recipe's cook mode by its link and checks its one ingredient.
    private func checkFirstIngredient(_ journey: JourneyApp, of recipe: SeededRecipe) throws {
        journey.openLink(try XCTUnwrap(URL(string: "spoonjoy://recipes/\(recipe.id)/cook")))
        let ingredient = journey.element(JourneyID.cookIngredient, labelContainingIgnoringCase: recipe.ingredient)
        XCTAssertTrue(
            ingredient.waitForExistence(timeout: JourneyApp.networkTimeout),
            "Cook mode does not list \(recipe.ingredient). Screen: \(journey.screen)"
        )
        journey.swipeUpUntilHittable(ingredient)
        ingredient.tap()
    }

    /// UI and live: the recipe page's ingredient rows draw no cart, so Add to list lives in each row's context menu.
    /// A long press opens it, and choosing it puts that one ingredient on QA's shopping list.
    private func verifyAddToListStaysReachable(
        _ journey: JourneyApp,
        row: XCUIElement,
        ingredient: String,
        qa: JourneyQAClient
    ) async throws {
        row.press(forDuration: 1.2)
        let addToList = journey.element(JourneyID.ingredientAddToList)
        XCTAssertTrue(
            addToList.waitForExistence(timeout: JourneyApp.interactionTimeout),
            "The ingredient row's context menu has no Add to list. Screen: \(journey.screen)"
        )
        journey.attachScreenshot(named: "00b-recipe-ingredient-add-to-list", to: self)
        addToList.tap()
        let list = try await qa.shoppingList(waitingForItemNamed: ingredient)
        XCTAssertTrue(
            list.receiptItems.contains { $0.name.localizedCaseInsensitiveContains(ingredient) },
            "Add to list on the lemon's row did not put it on QA's shopping list."
        )
    }
}

extension CookSyncJourney {
    /// At the largest accessibility text size the step text wraps inside the window, the ring stays at least 120 pt,
    /// and the step text, ring and step card do not overlap.
    private func verifyLargestTextLayout(_ journey: JourneyApp) {
        let window = journey.app.windows.firstMatch.frame
        let text = journey.element(JourneyID.cookStepText)
        let ring = journey.element(JourneyID.cookTimerRing)
        let card = journey.element(JourneyID.cookStepCard)
        XCTAssertTrue(text.waitForExistence(timeout: JourneyApp.interactionTimeout), "Step 1 has no step text. Screen: \(journey.screen)")
        XCTAssertTrue(ring.exists, "Step 1 has no timer ring at the largest text size. Screen: \(journey.screen)")
        XCTAssertTrue(card.exists, "Step 1 has no step card at the largest text size. Screen: \(journey.screen)")
        XCTAssertGreaterThanOrEqual(text.frame.minX, window.minX, "The step text starts outside the window.")
        XCTAssertLessThanOrEqual(text.frame.maxX, window.maxX, "The step text runs past the window instead of wrapping.")
        XCTAssertGreaterThanOrEqual(min(ring.frame.width, ring.frame.height), 120, "The timer ring is smaller than 120 pt.")
        XCTAssertLessThanOrEqual(text.frame.maxY, ring.frame.minY + 0.5, "The step text overlaps the timer ring.")
        XCTAssertLessThanOrEqual(ring.frame.maxY, card.frame.minY + 0.5, "The timer ring overlaps the step card.")
    }

    /// Leaving cook mode open and going home shows the cook session in the Dynamic Island (or the Lock Screen
    /// banner on a phone without one), read through SpringBoard. Cook mode is still registered, so it says Step 1.
    private func verifyCookSessionLiveActivity(_ journey: JourneyApp, returnTo cookModeElement: XCUIElement) {
        XCUIDevice.shared.press(.home)
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        // Only Spoonjoy's own island or Lock Screen elements count, and "Step 1 of" never matches Step 10.
        let step = springboard.descendants(matching: .any)
            .matching(NSPredicate(
                format: "identifier IN %@ AND label BEGINSWITH %@",
                ["cookSession.liveActivity.step", "cookSession.liveActivity.ring"],
                "Step 1 of "
            ))
            .firstMatch
        XCTAssertTrue(
            step.waitForExistence(timeout: JourneyApp.networkTimeout),
            "The cook session Live Activity does not show Step 1 outside the app. SpringBoard: \(springboard.debugDescription)"
        )
        let island = XCTAttachment(screenshot: XCUIScreen.main.screenshot())
        island.name = "04-cook-session-live-activity"
        island.lifetime = .keepAlways
        add(island)

        journey.app.activate()
        XCTAssertTrue(
            cookModeElement.waitForExistence(timeout: JourneyApp.interactionTimeout),
            "Returning to the app did not bring cook mode back. Screen: \(journey.screen)"
        )
    }
}

/// A cook that is only a started timer (#728), through the app's own wiring: the kitchen shows the recipe as cooking,
/// and logging the cook on the recipe page takes it off again, for good. QA is never told of timers, so its Cooking now
/// list can't do either. Cancelled, rung and finished timers, and other chefs', are proved headless in
/// SpoonjoyReinsTests.
@MainActor
final class CookTimerJourney: JourneyTestCase {
    /// Account 2 cooks nothing else in this target, so its newest recipe leads the kitchen, cooking or not.
    func testLoggingACookEndsAStartedTimersCookJourney() async throws {
        let account = try JourneyAccounts.account(2)
        let token = try JourneyAccounts.runToken()
        // An account can't have two recipes with one title, and a local rerun can use the same account and token.
        let title = "Journey \(token) Baked Beans \(Int.random(in: 1000...9999)) J2"
        let qa = try await JourneyQAClient.signIn(account)
        let recipeID = try await qa.createRecipe(
            title: title,
            steps: [
                RecipeStepDraft(
                    stepNum: 1,
                    stepTitle: "Simmer the beans",
                    description: "Simmer the beans until tender.",
                    duration: 45,
                    ingredients: [RecipeIngredientDraft(quantity: 1, unit: "cup", name: "Journey\(token)beans")],
                    outputStepNums: []
                ),
                RecipeStepDraft(
                    stepNum: 2,
                    stepTitle: "Serve",
                    description: "Spoon the beans into bowls.",
                    duration: nil,
                    ingredients: [],
                    outputStepNums: []
                )
            ]
        )
        let journey = JourneyApp.launchFresh()
        journey.signIn(as: account.username, password: account.password)
        assertLead(journey, title, offers: JourneyCopy.startCooking, "Before its timer starts, the recipe does not lead the kitchen idle.")

        // UI: the step's timer, and nothing else in the cook.
        tapOnTheKitchen(journey, JourneyID.kitchenRecipeCook)
        let ring = journey.element(JourneyID.cookTimerRing)
        XCTAssertTrue(ring.waitForExistence(timeout: JourneyApp.networkTimeout), "Step 1 has no timer ring. Screen: \(journey.screen)")
        journey.swipeUpUntilHittable(ring)
        ring.tap()
        XCTAssertTrue(
            journey.element(JourneyID.cookTimerRunning).waitForExistence(timeout: JourneyApp.interactionTimeout),
            "Tapping the ring did not start the step's timer. Screen: \(journey.screen)"
        )
        journey.tap(JourneyID.cookClose)
        assertLead(journey, title, offers: JourneyCopy.keepCooking, "The kitchen does not show the recipe whose timer runs as cooking.")
        journey.attachScreenshot(named: "timer-01-kitchen-cooking", to: self)

        // Live: the cook is logged on the recipe page, and QA holds it.
        tapOnTheKitchen(journey, JourneyID.kitchenRecipeOpen)
        let start = journey.element(JourneyID.cookLogStart)
        XCTAssertTrue(start.waitForExistence(timeout: JourneyApp.networkTimeout), "The recipe has no way to log a cook. Screen: \(journey.screen)")
        journey.scrollClearOfBars(start)
        start.tap()
        journey.enterText("More salt next time.", into: JourneyID.cookLogNote)
        let save = journey.element(JourneyID.cookLogSave)
        journey.scrollClearOfBars(save)
        save.tap()
        let chefs = try await qa.cooks(of: recipeID, waitingFor: account.username)
        XCTAssertEqual(chefs, [account.username], "QA should hold one cook of the recipe.")
        journey.goBack()
        assertLead(journey, title, offers: JourneyCopy.startCooking, "The recipe is still cooking in the kitchen after its cook was logged.")
        journey.attachScreenshot(named: "timer-02-kitchen-after-logging", to: self)

        verifyAfterRelaunch(journey) {
            journey.openTab(JourneyCopy.kitchenTab)
            // The list is built from the saved timers and QA's answer, so wait for both before reading the kitchen.
            journey.waitForCookingNowFromServer()
            assertLead(journey, title, offers: JourneyCopy.startCooking, "The logged cook came back to the kitchen after a relaunch.")
            // The page never lists its lead under Cooking now, so read the list itself.
            XCTAssertTrue(
                journey.cookingNowLog.hasSuffix("shown []"),
                "Something is still cooking after a relaunch. Screen: \(journey.screen)"
            )
            journey.attachScreenshot(named: "timer-03-kitchen-after-relaunch", to: self)
        }
    }

    /// The kitchen leads with the recipe, and its cook button says `button`: Keep cooking while the recipe is on the
    /// stove, Start cooking otherwise.
    private func assertLead(
        _ journey: JourneyApp,
        _ title: String,
        offers button: String,
        _ message: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertTrue(
            journey.kitchenLead(titled: title, offering: button).waitForExistence(timeout: JourneyApp.networkTimeout),
            "\(message) Screen: \(journey.screen)",
            file: file,
            line: line
        )
    }

    private func tapOnTheKitchen(_ journey: JourneyApp, _ id: String) {
        let button = journey.element(id)
        journey.scrollClearOfBars(button)
        button.tap()
    }
}
