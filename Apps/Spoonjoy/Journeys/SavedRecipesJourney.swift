import SpoonjoyCore
import XCTest

/// Someone else's recipe, kept in Saved from its page: the Save sheet's Saved row, the page's filled bookmark, and the
/// Saved list after a relaunch, then taken out again. The rules of the list, the offline queue and an older server are
/// proved headless in SpoonjoyReinsTests; this proves the sheet and the real server agree.
@MainActor
final class SavedRecipesJourney: JourneyTestCase {
    func testSavedRecipesJourney() async throws {
        let cook = try JourneyAccounts.account(2)
        let title = "Journey \(try JourneyAccounts.runToken()) Soup J672"
        let chef = try await JourneyQAClient.signIn(try JourneyAccounts.account(3))
        let recipeID = try await chef.createRecipe(title: title, steps: [
            RecipeStepDraft(stepNum: 1, stepTitle: "Simmer", description: "Simmer it.", duration: nil, ingredients: [], outputStepNums: []),
        ])
        let link = try XCTUnwrap(URL(string: "spoonjoy://recipes/\(recipeID)"))

        let journey = JourneyApp.launchFresh()
        let capture = ParityCapture(journey: journey, device: ParityCapture.deviceName) { [self] name in
            journey.attachScreenshot(named: name, to: self)
        }
        journey.signIn(as: cook.username, password: cook.password)
        XCTAssertTrue(
            journey.element(JourneyID.kitchenRoot).waitForExistence(timeout: JourneyApp.networkTimeout),
            "Signing in did not open the kitchen."
        )

        journey.openLink(link)
        journey.tap(JourneyID.recipeDetailSave)
        let saved = journey.element(JourneyID.recipeDetailSaveInSaved)
        XCTAssertTrue(saved.waitForExistence(timeout: JourneyApp.interactionTimeout), "The Save sheet has no Saved row. Screen: \(journey.screen)")
        try capture.shootPortraitSchemes("save-sheet")
        saved.tap()
        wait(for: saved, toSay: "Remove", in: journey)
        try capture.shootPortraitSchemes("save-sheet-saved")

        try verifyAfterRelaunch(journey) {
            openSaved(journey)
            XCTAssertTrue(
                journey.element(JourneyID.recipesRow, labelContaining: title).waitForExistence(timeout: JourneyApp.networkTimeout),
                "Saved does not list the recipe. Screen: \(journey.screen)"
            )
            try capture.shootPortraitSchemes("saved-recipes")

            journey.openLink(link)
            wait(for: journey.element(JourneyID.recipeDetailSave), toSay: "Saved", in: journey)
            try capture.shootPortraitSchemes("recipe-saved")
            journey.tap(JourneyID.recipeDetailSave)
            wait(for: saved, toSay: "Remove", in: journey)
            saved.tap()
            wait(for: saved, toSay: "Save to", in: journey)
        }

        journey.relaunch()
        openSaved(journey)
        XCTAssertTrue(
            journey.element(JourneyID.recipesRow, labelContaining: title).waitForNonExistence(timeout: JourneyApp.networkTimeout),
            "Saved still lists the recipe that was taken out. Screen: \(journey.screen)"
        )

        // Its cook deletes it while the Save sheet is open, so the server turns the next save down.
        journey.openLink(link)
        journey.tap(JourneyID.recipeDetailSave)
        wait(for: saved, toSay: "Save to", in: journey)
        try await chef.deleteRecipe(recipeID)
        saved.tap()
        XCTAssertTrue(
            journey.element(JourneyID.recipeDetailSaveFailure).waitForExistence(timeout: JourneyApp.networkTimeout),
            "The Save sheet does not say that the save failed. Screen: \(journey.screen)"
        )
        XCTAssertTrue(saved.isHittable && saved.label.hasPrefix("Save to"), "The save can't be tried again. Screen: \(journey.screen)")
        try capture.shootPortraitSchemes("save-sheet-failed")
    }

    private func openSaved(_ journey: JourneyApp) {
        journey.openTab("Recipes")
        journey.chooseRecipesScope("Saved")
    }

    private func wait(for button: XCUIElement, toSay label: String, in journey: JourneyApp, file: StaticString = #filePath, line: UInt = #line) {
        let says = expectation(for: NSPredicate(format: "label BEGINSWITH %@", label), evaluatedWith: button)
        XCTAssertEqual(
            XCTWaiter().wait(for: [says], timeout: JourneyApp.networkTimeout), .completed,
            "The button does not say \(label). Screen: \(journey.screen)", file: file, line: line
        )
    }
}
