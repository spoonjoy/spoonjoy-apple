import SpoonjoyCore
import XCTest

/// Two recipes in two cookbooks, and Saved is the first page opened on a cold start: it lists both, though account sync
/// sends the cookbooks without their recipes. Then someone else's recipe, kept in Saved from its page and taken out again.
/// The rules of the list, what it says before it is known, the offline queue and an older server are proved headless in
/// SpoonjoyReinsTests; this proves the app and the real server agree.
@MainActor
final class SavedRecipesJourney: JourneyTestCase {
    func testSavedRecipesJourney() async throws {
        let cook = try JourneyAccounts.account(2)
        let token = try JourneyAccounts.runToken()
        let soup = "Journey \(token) Soup J672"
        let tart = "Journey \(token) Tart J672"
        let qa = try await JourneyQAClient.signIn(cook)
        try await file(soup, inNewCookbook: "Journey \(token) Winter J672", using: qa)
        try await file(tart, inNewCookbook: "Journey \(token) Party J672", using: qa)
        let savedLink = try XCTUnwrap(URL(string: "spoonjoy://saved-recipes"))

        let journey = JourneyApp.launchFresh()
        journey.signIn(as: cook.username, password: cook.password)
        XCTAssertTrue(
            journey.element(JourneyID.kitchenRoot).waitForExistence(timeout: JourneyApp.networkTimeout),
            "Signing in did not open the kitchen."
        )

        verifyAfterRelaunch(journey) {
            journey.openLink(savedLink)
            XCTAssertTrue(
                journey.element(JourneyID.recipesRow, labelContaining: tart).waitForExistence(timeout: JourneyApp.networkTimeout),
                "Saved does not list the tart from the second cookbook. Screen: \(journey.screen)"
            )
            XCTAssertTrue(
                journey.element(JourneyID.recipesRow, labelContaining: soup).waitForExistence(timeout: JourneyApp.interactionTimeout),
                "Saved does not list the soup from the first cookbook. Screen: \(journey.screen)"
            )
            journey.attachScreenshot(named: "saved-recipes", to: self)
        }
    }

    func testSaveAndRemoveJourney() async throws {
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

    private func file(_ title: String, inNewCookbook cookbook: String, using qa: JourneyQAClient) async throws {
        let recipeID = try await qa.createRecipe(title: title, steps: [
            RecipeStepDraft(stepNum: 1, stepTitle: "Cook", description: "Cook it.", duration: nil, ingredients: [], outputStepNums: []),
        ])
        let cookbookID = try await qa.createCookbook(title: cookbook)
        try await qa.addRecipe(recipeID, toCookbook: cookbookID)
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
