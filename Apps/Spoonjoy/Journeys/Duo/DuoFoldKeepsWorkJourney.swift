import SpoonjoyCore
import XCTest

/// Opening or shutting the iPhone Duo keeps what the cook was doing: the recipe editor with its unsaved text, the
/// Cooks sheet with a half-written note, and cook mode on its step. Each starts on the closed Duo, opens it and shuts
/// it again, and checks after each move. The fold swaps the app between its phone layout and its wide layout, which is
/// what an iPad window does when its width changes. The recipe page keeps its scroll place the same way, and Search its words.
///
/// XCTest runs the target's classes in name order, so this runs after the parity capture and before DuoJourney, which
/// turns the Duo. All these tests share one account; each makes a recipe of its own.
@MainActor
final class DuoFoldKeepsWorkJourney: JourneyTestCase {
    override func setUpWithError() throws {
        try super.setUpWithError()
        executionTimeAllowance = 900
    }

    /// The editor holds a new title and a rewritten step, neither saved, with the caret in the step.
    func testFoldKeepsTheRecipeEditorJourney() async throws {
        let account = try JourneyAccounts.account(3)
        let token = try JourneyAccounts.runToken()
        // An account can't have two recipes with one title, and a run can take this test twice, keyboard hidden and shown.
        let pass = Int.random(in: 1000...9999)
        let typedTitle = "Journey \(token) Fold Kept Title \(pass)"
        let typedStep = "Tear the basil after the fold."
        let qa = try await JourneyQAClient.signIn(account)
        let recipeID = try await qa.createRecipe(
            title: "Journey \(token) Fold Editor \(pass)",
            steps: [
                RecipeStepDraft(
                    stepNum: 1,
                    stepTitle: "Tear the basil",
                    description: "Tear the basil.",
                    duration: nil,
                    ingredients: [RecipeIngredientDraft(quantity: 1, unit: "cup", name: "basil")],
                    outputStepNums: []
                )
            ]
        )
        let recipeLink = try XCTUnwrap(URL(string: "spoonjoy://recipes/\(recipeID)"))
        let journey = try await signedInOnTheClosedDuo(account)

        journey.openLink(recipeLink)
        journey.tap(JourneyID.recipeDetailActions)
        journey.tap(JourneyID.recipeDetailEdit)
        journey.replaceText(in: JourneyID.editorTitle, with: typedTitle)
        journey.replaceText(in: JourneyID.editorStepDescription(1), with: typedStep)
        try capture("fold-editor-1-closed")

        // UI: opened, the editor is still up, on the step being written.
        try DuoHinge.set(.open)
        try capture("fold-editor-2-opened")
        journey.assertEditorKept(step: typedStep, after: "opening the Duo")

        // UI: shut again, the same.
        try DuoHinge.set(.closed)
        try capture("fold-editor-3-closed-again")
        journey.assertEditorKept(step: typedStep, after: "shutting the Duo")

        // Live: the title typed before the first fold is what Save sends.
        journey.saveOpenRecipeEditor()
        let saved = try await qa.recipeTitle(recipeID, waitingFor: typedTitle)
        XCTAssertEqual(saved, typedTitle, "QA does not hold the title typed before the Duo was folded.")

        verifyAfterRelaunch(journey) {
            journey.openLink(recipeLink)
            XCTAssertTrue(
                journey.element(JourneyID.recipeDetailTitle, labelContaining: typedTitle)
                    .waitForExistence(timeout: JourneyApp.networkTimeout),
                "The recipe does not show the title typed before the Duo was folded. Screen: \(journey.screen)"
            )
        }
    }

    /// Words are typed in Search and the caret is still in its field. UIKit quit the app here as the tab bar went.
    func testFoldKeepsATypedSearchJourney() async throws {
        let account = try JourneyAccounts.account(3)
        let token = try JourneyAccounts.runToken()
        let title = "Journey \(token) Fold Search \(Int.random(in: 1000...9999))"
        let qa = try await JourneyQAClient.signIn(account)
        _ = try await qa.createRecipe(
            title: title,
            steps: [
                RecipeStepDraft(
                    stepNum: 1,
                    stepTitle: "Toast",
                    description: "Toast the bread.",
                    duration: nil,
                    ingredients: [RecipeIngredientDraft(quantity: 1, unit: "slice", name: "bread")],
                    outputStepNums: []
                )
            ]
        )
        let journey = try await signedInOnTheClosedDuo(account)

        journey.openSearch()
        journey.search(for: token)
        let result = journey.element(JourneyID.searchResult, labelContaining: title)
        XCTAssertTrue(
            result.waitForExistence(timeout: JourneyApp.networkTimeout),
            "Searching for \(token) does not list \(title). Screen: \(journey.screen)"
        )
        assertSearchHasTheCaret(journey)
        try capture("fold-typedsearch-1-closed")

        // UI: opened, the search's results are listed.
        try DuoHinge.set(.open)
        try capture("fold-typedsearch-2-opened")
        assertStillRunning(journey, after: "opening the Duo")
        XCTAssertTrue(
            journey.app.tabBars.firstMatch.waitForNonExistence(timeout: JourneyApp.interactionTimeout),
            "The open Duo still has the closed one's tab bar. Screen: \(journey.screen)"
        )
        XCTAssertTrue(
            result.waitForExistence(timeout: JourneyApp.networkTimeout),
            "After opening the Duo, the search's results are gone. Screen: \(journey.screen)"
        )

        // UI: shut again, the same.
        try DuoHinge.set(.closed)
        try capture("fold-typedsearch-3-closed-again")
        assertStillRunning(journey, after: "shutting the Duo")
        XCTAssertTrue(
            result.waitForExistence(timeout: JourneyApp.networkTimeout),
            "After shutting the Duo, the search's results are gone. Screen: \(journey.screen)"
        )

        // The recipe is still found after a cold start.
        verifyAfterRelaunch(journey) {
            journey.openSearch()
            journey.search(for: token)
            XCTAssertTrue(
                result.waitForExistence(timeout: JourneyApp.networkTimeout),
                "After a relaunch, searching for \(token) does not list \(title). Screen: \(journey.screen)"
            )
        }
    }

    /// Search has the caret in its field and nothing typed.
    func testFoldKeepsAnEmptySearchJourney() async throws {
        let journey = try await signedInOnTheClosedDuo(try JourneyAccounts.account(3))

        journey.openSearch()
        journey.app.searchFields.firstMatch.tap()
        assertSearchHasTheCaret(journey)
        try capture("fold-emptysearch-1-closed")

        // UI: opened, the app is still on Search.
        try DuoHinge.set(.open)
        try capture("fold-emptysearch-2-opened")
        assertStillRunning(journey, after: "opening the Duo")
        XCTAssertTrue(
            journey.app.tabBars.firstMatch.waitForNonExistence(timeout: JourneyApp.interactionTimeout),
            "The open Duo still has the closed one's tab bar. Screen: \(journey.screen)"
        )
        XCTAssertTrue(
            journey.copy(JourneyCopy.searchEmptySubtitle).waitForExistence(timeout: JourneyApp.interactionTimeout),
            "After opening the Duo, Search is gone. Screen: \(journey.screen)"
        )

        // UI: shut again, the same.
        try DuoHinge.set(.closed)
        try capture("fold-emptysearch-3-closed-again")
        assertStillRunning(journey, after: "shutting the Duo")
        XCTAssertTrue(
            journey.copy(JourneyCopy.searchEmptySubtitle).waitForExistence(timeout: JourneyApp.interactionTimeout),
            "After shutting the Duo, Search is gone. Screen: \(journey.screen)"
        )

        verifyAfterRelaunch(journey) {
            journey.openSearch()
        }
    }

    /// The Cooks sheet holds a note that has not been logged, with the caret in it.
    func testFoldKeepsTheCookLogSheetJourney() async throws {
        let account = try JourneyAccounts.account(3)
        let token = try JourneyAccounts.runToken()
        var note = "Fold note \(token): more lemon"
        let qa = try await JourneyQAClient.signIn(account)
        let recipeID = try await qa.createRecipe(
            title: "Journey \(token) Fold Cook Log",
            steps: [
                RecipeStepDraft(
                    stepNum: 1,
                    stepTitle: "Simmer",
                    description: "Simmer the stock.",
                    duration: nil,
                    ingredients: [RecipeIngredientDraft(quantity: 1, unit: "l", name: "stock")],
                    outputStepNums: []
                )
            ]
        )
        let recipeLink = try XCTUnwrap(URL(string: "spoonjoy://recipes/\(recipeID)"))
        let journey = try await signedInOnTheClosedDuo(account)

        journey.openLink(recipeLink)
        journey.tap(JourneyID.recipeDetailActions)
        journey.tap(JourneyID.recipeDetailLogCook)
        journey.tap(JourneyID.cookLogStart)
        journey.enterText(note, into: JourneyID.cookLogNote)
        // The caret goes to the note's start by a tap (a closed Duo ignores XCUITest's arrow keys), then behind the "#",
        // and what is typed after each move has to land right there.
        let field = journey.focusedField(JourneyID.cookLogNote)
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.25)).tap()
        field.typeText("#")
        note = "#" + note
        journey.assertFieldValue(JourneyID.cookLogNote, equals: note)
        try capture("fold-cooklog-1-closed")

        // UI: opened, the sheet is still up with the note in it, and once the Duo has settled it is on screen once, not twice.
        let opening = SheetWatch()
        try DuoHinge.set(.open, sampling: { opening.record(journey.count(JourneyID.cookLogDone)) })
        try capture("fold-cooklog-2-opened")
        // The hinge has settled and the screenshot is taken: seconds after the move, one sheet, not two.
        opening.record(journey.count(JourneyID.cookLogDone))
        attachText("fold-cooklog-2-sheets-while-opening", opening.summary)
        XCTAssertLessThanOrEqual(
            opening.settled, 1,
            "After the Duo opened and settled, the Cooks sheet is on screen more than once. \(opening.summary)"
        )
        assertCookLogSheetKept(journey, note: note, after: "opening the Duo")
        field.typeText("*")
        note = note.replacingOccurrences(of: "#", with: "#*")
        journey.assertFieldValue(JourneyID.cookLogNote, equals: note)

        // UI: shut again, the same.
        let shutting = SheetWatch()
        try DuoHinge.set(.closed, sampling: { shutting.record(journey.count(JourneyID.cookLogDone)) })
        try capture("fold-cooklog-3-closed-again")
        // The hinge has settled and the screenshot is taken: seconds after the move, one sheet, not two.
        shutting.record(journey.count(JourneyID.cookLogDone))
        attachText("fold-cooklog-3-sheets-while-shutting", shutting.summary)
        XCTAssertLessThanOrEqual(
            shutting.settled, 1,
            "After the Duo shut and settled, the Cooks sheet is on screen more than once. \(shutting.summary)"
        )
        assertCookLogSheetKept(journey, note: note, after: "shutting the Duo")
        field.typeText("+")
        note = note.replacingOccurrences(of: "#*", with: "#*+")
        journey.assertFieldValue(JourneyID.cookLogNote, equals: note)

        // The half-written cook is there after a cold start too.
        verifyAfterRelaunch(journey) {
            journey.openLink(recipeLink)
            journey.tap(JourneyID.recipeDetailActions)
            journey.tap(JourneyID.recipeDetailLogCook)
            XCTAssertTrue(
                journey.element(JourneyID.cookLogDone).waitForExistence(timeout: JourneyApp.interactionTimeout),
                "Log did not open the Cooks sheet after a relaunch. Screen: \(journey.screen)"
            )
            journey.assertFieldValue(JourneyID.cookLogNote, equals: note)
        }
    }

    /// Cook mode is on its second step of five.
    func testFoldKeepsCookModeOnItsStepJourney() async throws {
        let account = try JourneyAccounts.account(3)
        let token = try JourneyAccounts.runToken()
        let qa = try await JourneyQAClient.signIn(account)
        let recipeID = try await qa.createRecipe(
            title: "Journey \(token) Fold Cook",
            description: JourneyRecipes.pastaDescription,
            servings: "4",
            steps: JourneyRecipes.pastaSteps
        )
        let recipeLink = try XCTUnwrap(URL(string: "spoonjoy://recipes/\(recipeID)"))
        let stepTwo = "Step 2 of \(JourneyRecipes.pastaStepCount)"
        let journey = try await signedInOnTheClosedDuo(account)

        journey.openLink(recipeLink)
        journey.tap(JourneyID.recipeDetailCook)
        journey.tap(JourneyID.cookCoverGlanceNext)
        let cookOnStepTwo = self.cookOnStepTwo(journey, stepLabel: stepTwo)
        XCTAssertTrue(
            cookOnStepTwo.waitForExistence(timeout: JourneyApp.interactionTimeout),
            "Next did not turn cook mode to \(stepTwo). Screen: \(journey.screen)"
        )
        try capture("fold-cook-1-closed")

        // UI: opened, cook mode is still up on step 2.
        try DuoHinge.set(.open)
        try capture("fold-cook-2-opened")
        XCTAssertTrue(
            cookOnStepTwo.waitForExistence(timeout: JourneyApp.interactionTimeout),
            "After opening the Duo, cook mode is not on \(stepTwo). Screen: \(journey.screen)"
        )

        // UI: shut again, the same.
        try DuoHinge.set(.closed)
        try capture("fold-cook-3-closed-again")
        XCTAssertTrue(
            cookOnStepTwo.waitForExistence(timeout: JourneyApp.interactionTimeout),
            "After shutting the Duo, cook mode is not on \(stepTwo). Screen: \(journey.screen)"
        )

        verifyAfterRelaunch(journey) {
            XCTAssertTrue(
                cookOnStepTwo.waitForExistence(timeout: JourneyApp.networkTimeout),
                "Cook mode did not come back on \(stepTwo) after a relaunch. Screen: \(journey.screen)"
            )
        }
    }

    /// A long recipe is scrolled to its ninth step of twelve, which neither layout shows from its top.
    func testFoldKeepsTheRecipesScrollPlaceJourney() async throws {
        let account = try JourneyAccounts.account(3)
        let token = try JourneyAccounts.runToken()
        let qa = try await JourneyQAClient.signIn(account)
        let recipeID = try await qa.createRecipe(title: "Journey \(token) Fold Scroll", steps: JourneyRecipes.filoSteps)
        let journey = try await signedInOnTheClosedDuo(account)

        let recipeLink = try XCTUnwrap(URL(string: "spoonjoy://recipes/\(recipeID)"))
        journey.openLink(recipeLink)
        let phoneStep = journey.element(JourneyID.recipeDetailStep(9))
        journey.scrollRecipe(to: phoneStep)
        try capture("fold-scroll-1-closed")

        // UI: opened, the spread's method page shows that step.
        try DuoHinge.set(.open)
        try capture("fold-scroll-2-opened")
        XCTAssertTrue(
            journey.comesIntoView(journey.element(JourneyID.recipeSpreadStep(9))),
            "After opening the Duo, step 9 is not in view. Screen: \(journey.screen)"
        )

        // UI: shut again, the phone's page is on that step, not back at the photo.
        try DuoHinge.set(.closed)
        try capture("fold-scroll-3-closed-again")
        XCTAssertTrue(
            journey.comesIntoView(phoneStep),
            "After shutting the Duo, step 9 is not in view. Screen: \(journey.screen)"
        )
        XCTAssertFalse(
            journey.element(JourneyID.recipeDetailCover).isHittable,
            "After shutting the Duo, the recipe is back at its photo. Screen: \(journey.screen)"
        )

        // A cold start is a new visit: the recipe opens at its photo.
        verifyAfterRelaunch(journey) {
            journey.openLink(recipeLink)
            XCTAssertTrue(
                journey.comesIntoView(journey.element(JourneyID.recipeDetailCover)),
                "After a relaunch, the recipe does not open at its photo. Screen: \(journey.screen)"
            )
        }
    }

    /// Cook mode is on a step with thirty ingredients, scrolled past the first dozen. The next step, as long, opens at
    /// its own top.
    func testFoldKeepsCookModesScrollPlaceJourney() async throws {
        let account = try JourneyAccounts.account(3)
        let token = try JourneyAccounts.runToken()
        let qa = try await JourneyQAClient.signIn(account)
        let recipeID = try await qa.createRecipe(title: "Journey \(token) Fold Spice \(Int.random(in: 1000...9999))", steps: [
            longStep(1, title: "Toast the spices", ingredient: "spice"),
            longStep(2, title: "Chop the herbs", ingredient: "herb"),
        ])
        let journey = try await signedInOnTheClosedDuo(account)
        let spice = { (number: Int) in
            journey.element(JourneyID.cookIngredient, labelContainingIgnoringCase: "spice no. \(number) of the mix")
        }
        let firstHerb = journey.element(JourneyID.cookIngredient, labelContainingIgnoringCase: "herb no. 1 of the mix")

        journey.openLink(try XCTUnwrap(URL(string: "spoonjoy://recipes/\(recipeID)")))
        journey.tap(JourneyID.recipeDetailCook)
        journey.tap(JourneyID.cookCoverGlanceShowStep)
        XCTAssertTrue(spice(1).waitForExistence(timeout: JourneyApp.networkTimeout), "Cook mode did not open the step. Screen: \(journey.screen)")
        journey.swipeUpUntilHittable(spice(20), swipesLeft: 8)
        // The second row under the bar: the row at the very top can be cut off.
        let kept = spice(try XCTUnwrap((1...30).first { spice($0).frame.minY > 140 }, "No ingredient is in view. Screen: \(journey.screen)"))
        XCTAssertLessThan(spice(1).frame.maxY, 0, "The step did not scroll. Screen: \(journey.screen)")
        try capture("fold-cookscroll-1-closed")

        try DuoHinge.set(.open)
        try capture("fold-cookscroll-2-opened")
        XCTAssertTrue(journey.comesIntoView(kept), "After opening the Duo, \(kept.label) is not in view. Screen: \(journey.screen)")
        XCTAssertLessThan(spice(1).frame.maxY, 0, "After opening the Duo, the ingredients are back at the first. Screen: \(journey.screen)")

        // Shut mid-cook, the cover is the kitchen timer until Show step.
        try DuoHinge.set(.closed)
        journey.tap(JourneyID.cookCoverGlanceShowStep)
        try capture("fold-cookscroll-3-closed-again")
        XCTAssertTrue(journey.comesIntoView(kept), "After shutting the Duo, \(kept.label) is not in view. Screen: \(journey.screen)")
        XCTAssertLessThan(spice(1).frame.maxY, 0, "After shutting the Duo, the ingredients are back at the first. Screen: \(journey.screen)")

        // UI: open again, still scrolled, the next step starts at its first ingredient, and stays there when shut.
        try DuoHinge.set(.open)
        XCTAssertTrue(journey.comesIntoView(kept), "Opened a second time, \(kept.label) is not in view. Screen: \(journey.screen)")
        journey.tap(JourneyID.cookSpreadNext)
        XCTAssertTrue(journey.comesIntoView(firstHerb), "The next step opened partway down. Screen: \(journey.screen)")
        try DuoHinge.set(.closed)
        journey.tap(JourneyID.cookCoverGlanceShowStep)
        XCTAssertTrue(journey.comesIntoView(firstHerb), "After shutting the Duo, the next step is partway down. Screen: \(journey.screen)")

        // A cold start is a new visit: cook mode is back, at the step's top.
        verifyAfterRelaunch(journey) {
            journey.tap(JourneyID.cookCoverGlanceShowStep)
            XCTAssertTrue(journey.comesIntoView(firstHerb), "After a relaunch, cook mode is not at the step's first ingredient. Screen: \(journey.screen)")
        }
    }

    /// Cook mode is partway through instructions longer than either screen. The next step opens at its own top.
    func testFoldKeepsTheLineInLongInstructionsJourney() async throws {
        let account = try JourneyAccounts.account(3)
        let token = try JourneyAccounts.runToken()
        let qa = try await JourneyQAClient.signIn(account)
        let recipeID = try await qa.createRecipe(title: "Journey \(token) Fold Words \(Int.random(in: 1000...9999))", steps: [
            wordyStep(1, title: "Laminate the dough", word: "Fold"),
            wordyStep(2, title: "Shape the loaves", word: "Shape"),
        ])
        let journey = try await signedInOnTheClosedDuo(account)
        // The instructions on the shut Duo's page and on the open one's.
        let shut = { (word: String) in StepWords(journey, page: JourneyID.cookPage, word: word) }
        let opened = { (word: String) in StepWords(journey, page: JourneyID.cookSpreadStepPage, word: word) }

        journey.openLink(try XCTUnwrap(URL(string: "spoonjoy://recipes/\(recipeID)")))
        journey.tap(JourneyID.recipeDetailCook)
        journey.tap(JourneyID.cookCoverGlanceShowStep)
        XCTAssertTrue(shut("Fold").text.waitForExistence(timeout: JourneyApp.networkTimeout), "Cook mode did not open the step. Screen: \(journey.screen)")
        shut("Fold").readOn(past: 0.15)
        try capture("fold-cookwords-1-closed")
        let read = shut("Fold").read
        XCTAssertGreaterThan(read, 0.15, "The instructions did not scroll. Screen: \(journey.screen)")
        XCTAssertLessThan(read, 0.5, "The instructions scrolled too far for the open Duo to reach. Screen: \(journey.screen)")

        try DuoHinge.set(.open)
        opened("Fold").assertComes(to: read, "After opening the Duo")
        try capture("fold-cookwords-2-opened")

        // Shut mid-cook, the cover is the kitchen timer until Show step.
        try DuoHinge.set(.closed)
        journey.tap(JourneyID.cookCoverGlanceShowStep)
        shut("Fold").assertComes(to: read, "After shutting the Duo")
        try capture("fold-cookwords-3-closed-again")

        // UI: read on with the Duo open, and the shut one follows.
        try DuoHinge.set(.open)
        opened("Fold").assertComes(to: read, "Opened a second time")
        opened("Fold").readOn(past: read + 0.1)
        let readOn = opened("Fold").read
        XCTAssertGreaterThan(readOn, read + 0.1, "The open Duo's instructions did not scroll. Screen: \(journey.screen)")
        try DuoHinge.set(.closed)
        journey.tap(JourneyID.cookCoverGlanceShowStep)
        shut("Fold").assertComes(to: readOn, "Shut after reading on")
        try capture("fold-cookwords-4-read-on")

        // UI: open again, still partway, the next step starts at its first words, and stays there when shut and opened.
        try DuoHinge.set(.open)
        opened("Fold").assertComes(to: readOn, "Opened a third time")
        journey.tap(JourneyID.cookSpreadNext)
        opened("Shape").assertComes(to: 0, "On the next step")
        try DuoHinge.set(.closed)
        journey.tap(JourneyID.cookCoverGlanceShowStep)
        shut("Shape").assertComes(to: 0, "After shutting the Duo on the next step")
        try DuoHinge.set(.open)
        opened("Shape").assertComes(to: 0, "Opened again on the next step")
        try DuoHinge.set(.closed)

        // A cold start is a new visit: cook mode is back, at the step's top.
        verifyAfterRelaunch(journey) {
            journey.tap(JourneyID.cookCoverGlanceShowStep)
            shut("Shape").assertComes(to: 0, "After a relaunch")
        }
    }

    /// A step whose instructions are forty sentences: "Fold no. 1 of the forty, ..." and on.
    private func wordyStep(_ number: Int, title: String, word: String) -> RecipeStepDraft {
        RecipeStepDraft(
            stepNum: number,
            stepTitle: title,
            description: (1...40).map { "\(word) no. \($0) of the forty, then let the dough rest under a damp towel." }.joined(separator: " "),
            duration: nil,
            ingredients: [RecipeIngredientDraft(quantity: 1, unit: "kg", name: "\(word) flour")],
            outputStepNums: []
        )
    }

    /// A step with thirty ingredients: "spice no. 1 of the mix" and on.
    private func longStep(_ number: Int, title: String, ingredient: String) -> RecipeStepDraft {
        RecipeStepDraft(
            stepNum: number,
            stepTitle: title,
            description: "\(title), a little at a time.",
            duration: nil,
            ingredients: (1...30).map { RecipeIngredientDraft(quantity: Double($0), unit: "tsp", name: "\(ingredient) no. \($0) of the mix") },
            outputStepNums: []
        )
    }

    /// Shuts the Duo and launches the app signed in. The Mac installs the session, as in DuoJourney: the sign-in
    /// form's paste fails on the Duo simulator.
    private func signedInOnTheClosedDuo(_ account: JourneyAccount) async throws -> JourneyApp {
        try DuoHinge.set(.closed)
        XCUIDevice.shared.orientation = .portrait
        let journey = JourneyApp.launchFresh()
        try DuoHinge.installSession(try await JourneyQAClient.nativeSession(account))
        journey.relaunch()
        XCTAssertTrue(
            journey.element(JourneyID.kitchenRoot).waitForExistence(timeout: JourneyApp.networkTimeout),
            "The installed session did not open the kitchen. Screen: \(journey.screen)"
        )
        return journey
    }

    private func assertSearchHasTheCaret(_ journey: JourneyApp, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(
            journey.app.searchFields.matching(NSPredicate(format: "hasKeyboardFocus == true")).firstMatch
                .waitForExistence(timeout: JourneyApp.interactionTimeout),
            "The closed Duo's search field has no caret. Screen: \(journey.screen)",
            file: file,
            line: line
        )
    }

    private func assertStillRunning(_ journey: JourneyApp, after move: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertFalse(journey.app.wait(for: .notRunning, timeout: 5), "Spoonjoy quit after \(move).", file: file, line: line)
    }

    /// The Cooks sheet is still up (only the sheet has Done), its note holds the typed text and the caret is still in it.
    private func assertCookLogSheetKept(
        _ journey: JourneyApp,
        note: String,
        after move: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertTrue(
            journey.element(JourneyID.cookLogDone).waitForExistence(timeout: JourneyApp.interactionTimeout),
            "After \(move), the Cooks sheet is gone. Screen: \(journey.screen)",
            file: file,
            line: line
        )
        journey.assertFieldValue(JourneyID.cookLogNote, equals: note, file: file, line: line)
        XCTAssertTrue(
            journey.focusedField(JourneyID.cookLogNote).waitForExistence(timeout: JourneyApp.interactionTimeout),
            "After \(move), the note lost the caret. Screen: \(journey.screen)",
            file: file,
            line: line
        )
    }

    /// Cook mode on its second step, in whichever form the posture gives it: the page's step line ("Step 2 of 5"),
    /// or the closed Duo's cover glance ("Current cooking step 2, ...").
    private func cookOnStepTwo(_ journey: JourneyApp, stepLabel: String) -> XCUIElement {
        journey.app.descendants(matching: .any).matching(NSPredicate(
            format: "(identifier == %@ AND label CONTAINS %@) OR (identifier == %@ AND label BEGINSWITH %@)",
            JourneyID.cookStepMeta,
            stepLabel,
            JourneyID.cookCoverGlanceTitle,
            "Current cooking step 2,"
        )).firstMatch
    }

    /// Keeps the Mac's screenshots of both Duo displays in the result bundle; the app's own are black once it is open.
    private func capture(_ name: String) throws {
        try DuoHinge.shot(name)
        try DuoHinge.attachShot(name, to: self)
    }

    private func attachText(_ name: String, _ text: String) {
        let attachment = XCTAttachment(string: text)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }
}

/// One step's instructions on a cook mode page.
@MainActor
private struct StepWords {
    let journey: JourneyApp
    let page: XCUIElement
    let text: XCUIElement

    init(_ journey: JourneyApp, page: String, word: String) {
        self.journey = journey
        self.page = journey.element(page)
        text = journey.element(page, descendantLabelContaining: "\(word) no. 1 of")
    }

    /// How much of the text is above the top of its page, 0 to 1: the same for the same line, whatever width it wraps to.
    var read: CGFloat {
        guard text.exists, text.frame.height > 0 else { return -1 }
        return max(0, (page.frame.minY - text.frame.minY) / text.frame.height)
    }

    /// Scrolls until more than this much is read. The shut Duo's text is some twenty screens long.
    func readOn(past place: CGFloat, swipesLeft: Int = 14) {
        guard read <= place, swipesLeft > 0 else { return }
        page.swipeUp(velocity: .slow)
        readOn(past: place, swipesLeft: swipesLeft - 1)
    }

    /// Within two of the forty sentences: the text wraps anew, and a bar can cover the top of its page. It must also stay
    /// there: a late return to an old place would move it.
    func assertComes(to place: CGFloat, _ when: String, file: StaticString = #filePath, line: UInt = #line) {
        let comes = NSPredicate { _, _ in MainActor.assumeIsolated { abs(read - place) < 0.05 } }
        XCTAssertEqual(
            XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: comes, object: nil)], timeout: JourneyApp.networkTimeout),
            .completed,
            "\(when), \(read) of the instructions is above the page's top, not \(place). Screen: \(journey.screen)",
            file: file, line: line
        )
        let leaves = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in MainActor.assumeIsolated { abs(read - place) >= 0.05 } },
            object: nil
        )
        leaves.isInverted = true
        XCTAssertEqual(
            XCTWaiter().wait(for: [leaves], timeout: 3),
            .completed,
            "\(when), the instructions moved off \(place) to \(read). Screen: \(journey.screen)",
            file: file, line: line
        )
    }
}
