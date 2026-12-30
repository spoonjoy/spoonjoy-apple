import SpoonjoyCore
import XCTest

/// Live journey: a cook's recipe layout follows their account. A choice made on the website shows on the app's recipe
/// page, one made in the app's More menu reaches QA, and cook mode shows both after a relaunch. With ingredients hidden,
/// a swipe that starts on Show ingredients turns the step and leaves them hidden. Offline choices, refusals and another
/// cook's account are proved in SpoonjoyCoreTests and SpoonjoyReinsTests.
@MainActor
final class RecipeLayoutJourney: JourneyTestCase {
    func testLayoutFollowsTheAccountJourney() async throws {
        let account = try JourneyAccounts.account(4)
        let token = try JourneyAccounts.runToken()
        let title = "Journey \(token) Layout"
        let butter = "Journey\(token)butter"
        let note = "Journey \(token) less salt"
        let qa = try await JourneyQAClient.signIn(account)
        // The layout is the whole account's, so later journeys on it start from the standard one again.
        addTeardownBlock { try await qa.chooseRecipeLayout(.standard) }
        let recipeID = try await qa.createRecipe(
            title: title,
            steps: [
                RecipeStepDraft(
                    stepNum: 1,
                    stepTitle: "Melt",
                    description: "Melt the butter.",
                    duration: nil,
                    ingredients: [RecipeIngredientDraft(quantity: 2, unit: "tbsp", name: butter)],
                    outputStepNums: []
                ),
                RecipeStepDraft(
                    stepNum: 2,
                    stepTitle: "Stir",
                    description: "Stir in the flour.",
                    duration: nil,
                    ingredients: [RecipeIngredientDraft(quantity: 1, unit: "cup", name: "Journey\(token)flour")],
                    outputStepNums: []
                )
            ]
        )
        try await qa.logCook(of: recipeID, nextTime: note)
        // On the website: every ingredient at the top, and none in the steps.
        try await qa.chooseRecipeLayout(RecipeLayout(miseEnPlace: true, stepAmounts: false, notes: true, largeText: false))

        let journey = JourneyApp.launchFresh()
        journey.signIn(as: account.username, password: account.password)
        XCTAssertTrue(
            journey.element(JourneyID.kitchenRoot).waitForExistence(timeout: JourneyApp.networkTimeout),
            "Signing in did not open the kitchen."
        )
        journey.openTab(JourneyCopy.recipesTab)
        journey.openRecipe(titled: title, from: JourneyID.recipesRow)

        // The website's choice, in the app.
        let ingredient = journey.element(JourneyID.recipeDetailIngredient, labelContainingIgnoringCase: butter)
        XCTAssertTrue(
            ingredient.waitForNonExistence(timeout: JourneyApp.networkTimeout),
            "The step still lists its amounts after the website turned them off. Screen: \(journey.screen)"
        )
        XCTAssertTrue(
            journey.element(JourneyID.layoutMiseEnPlace, descendantLabelContaining: butter).waitForExistence(timeout: JourneyApp.networkTimeout),
            "Mise en place does not list the butter. Screen: \(journey.screen)"
        )
        XCTAssertTrue(
            journey.element(JourneyID.layoutNextTime, descendantLabelContaining: note).waitForExistence(timeout: JourneyApp.networkTimeout),
            "The recipe page does not show the cook's next-time note. Screen: \(journey.screen)"
        )
        journey.attachScreenshot(named: "01-website-choice-on-the-recipe-page", to: self)

        // The app's choices, on the account. The menu stays open between them.
        journey.tap(JourneyID.recipeDetailActions)
        journey.app.buttons[JourneyCopy.layoutMenu].firstMatch.tap()
        journey.app.buttons[RecipeLayoutChoice.stepAmounts.label].firstMatch.tap()
        journey.attachScreenshot(named: "02-layout-menu", to: self)
        journey.app.buttons[RecipeLayoutChoice.largeText.label].firstMatch.tap()
        let chosen = RecipeLayout(miseEnPlace: true, stepAmounts: true, notes: true, largeText: true)
        let kept = try await qa.recipeLayout(waitingFor: chosen)
        XCTAssertEqual(kept, chosen, "QA's account does not hold the layout chosen in the app.")

        // Cook mode after a relaunch: the step's own rows are back, beside mise en place and the note.
        let cookLink = try XCTUnwrap(URL(string: "spoonjoy://recipes/\(recipeID)/cook"))
        verifyAfterRelaunch(journey) {
            journey.openLink(cookLink)
            XCTAssertTrue(
                journey.element(JourneyID.cookIngredient, labelContainingIgnoringCase: butter)
                    .waitForExistence(timeout: JourneyApp.networkTimeout),
                "Cook mode does not list the step's butter. Screen: \(journey.screen)"
            )
            XCTAssertTrue(
                journey.element(JourneyID.layoutMiseEnPlace, descendantLabelContaining: butter)
                    .waitForExistence(timeout: JourneyApp.interactionTimeout),
                "Cook mode's first step has no mise en place. Screen: \(journey.screen)"
            )
            XCTAssertTrue(
                journey.element(JourneyID.layoutNextTime, descendantLabelContaining: note)
                    .waitForExistence(timeout: JourneyApp.networkTimeout),
                "Cook mode's first step has no next-time note. Screen: \(journey.screen)"
            )
            journey.attachScreenshot(named: "03-cook-mode-larger-text", to: self)
            JourneyTruncation.assertNone(journey, on: "The first cook step with larger text")
        }

        // With both amounts off, a swipe that starts on Show ingredients only turns the step. The button is on the left,
        // so the finger has room to turn back from the second step.
        let hidden = RecipeLayout(miseEnPlace: false, stepAmounts: false, notes: true, largeText: false)
        try await qa.chooseRecipeLayout(hidden)
        journey.relaunch()
        journey.openLink(cookLink)
        let show = journey.element(JourneyID.layoutShowIngredients)
        XCTAssertTrue(
            show.waitForExistence(timeout: JourneyApp.networkTimeout),
            "Cook mode does not say the ingredients are hidden. Screen: \(journey.screen)"
        )
        journey.element(JourneyID.cookPage).swipeLeft()
        _ = try await qa.cookSession(recipeID: recipeID, waitingForStep: 1)
        journey.swipeUpUntilHittable(show)
        let finger = show.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        finger.press(forDuration: 0.05, thenDragTo: finger.withOffset(CGVector(dx: 220, dy: 0)))
        _ = try await qa.cookSession(recipeID: recipeID, waitingForStep: 0)
        XCTAssertTrue(
            show.waitForExistence(timeout: JourneyApp.interactionTimeout),
            "A swipe that started on Show ingredients showed them. Screen: \(journey.screen)"
        )
        XCTAssertFalse(
            journey.element(JourneyID.cookIngredient, labelContainingIgnoringCase: butter).exists,
            "The first step lists its butter after a swipe. Screen: \(journey.screen)"
        )
        journey.attachScreenshot(named: "04-ingredients-still-hidden-after-a-swipe", to: self)
        let layoutAfterSwipe = try await qa.recipeLayout(waitingFor: hidden)
        XCTAssertEqual(layoutAfterSwipe, hidden, "A swipe changed the account's layout.")
    }
}
