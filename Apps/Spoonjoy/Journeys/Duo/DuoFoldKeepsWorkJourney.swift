import SpoonjoyCore
import XCTest

/// Opening or shutting the iPhone Duo keeps what the cook was doing: the recipe editor with its unsaved text, the
/// Cooks sheet with a half-written note, and cook mode on its step. Each starts on the closed Duo, opens it and shuts
/// it again, and checks after each move. The fold swaps the app between its phone layout and its wide layout, which is
/// what an iPad window does when its width changes. The recipe page keeps its scroll place the same way.
///
/// XCTest runs the target's classes in name order, so this runs after the parity capture and before DuoJourney, which
/// turns the Duo. All four tests share one account; each makes a recipe of its own.
@MainActor
final class DuoFoldKeepsWorkJourney: JourneyTestCase {
    /// Probe only: where a test stops, both displays as the Mac sees them and the screen's element tree.
    private var stopped = false
    nonisolated override func record(_ issue: XCTIssue) {
        super.record(issue)
        guard issue.severity == .error, Thread.isMainThread else { return }
        nonisolated(unsafe) let test = self
        MainActor.assumeIsolated { test.keepWhereItStopped() }
    }

    private func keepWhereItStopped() {
        guard !stopped else { return }
        stopped = true
        let place = "stopped-" + name.filter(\.isLetter)
        attachText(place + "-tree", XCUIApplication().debugDescription)
        try? DuoHinge.shot(place)
    }

    override func setUpWithError() throws {
        try super.setUpWithError()
        executionTimeAllowance = 900
    }

    /// The editor holds a new title and a rewritten step, neither saved, with the caret in the step.
    func testFoldKeepsTheRecipeEditorJourney() async throws {
        let account = try JourneyAccounts.account(3)
        let token = try JourneyAccounts.runToken()
        let typedTitle = "Journey \(token) Fold Kept Title"
        let typedStep = "Tear the basil after the fold."
        let qa = try await JourneyQAClient.signIn(account)
        let recipeID = try await qa.createRecipe(
            title: "Journey \(token) Fold Editor",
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
        assertEditorKept(journey, step: typedStep, after: "opening the Duo")

        // UI: shut again, the same.
        try DuoHinge.set(.closed)
        try capture("fold-editor-3-closed-again")
        assertEditorKept(journey, step: typedStep, after: "shutting the Duo")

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
        let recipeID = try await qa.createRecipe(title: "Journey \(token) Fold Scroll", steps: (1...12).map { number in
            RecipeStepDraft(
                stepNum: number,
                stepTitle: "Layer \(number)",
                description: "Butter a sheet of filo, lay it in the tin, scatter over a handful of the walnuts and press it flat before you start on the next one.",
                duration: nil,
                ingredients: [RecipeIngredientDraft(quantity: Double(number), unit: "tbsp", name: "butter for layer \(number)")],
                outputStepNums: []
            )
        })
        let journey = try await signedInOnTheClosedDuo(account)

        let recipeLink = try XCTUnwrap(URL(string: "spoonjoy://recipes/\(recipeID)"))
        journey.openLink(recipeLink)
        let phoneStep = journey.element(JourneyID.recipeDetailStep(9))
        XCTAssertTrue(comesIntoView(journey.element(JourneyID.recipeDetailCover)), "The recipe did not open at its photo. Screen: \(journey.screen)")
        journey.swipeUpUntilHittable(phoneStep, swipesLeft: 14)
        XCTAssertTrue(phoneStep.isHittable, "Step 9 did not scroll into view. Screen: \(journey.screen)")
        // What is kept is the top of the screen, so the step goes there: lower down, a shorter screen leaves it out.
        phoneStep.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(
            forDuration: 0.1,
            thenDragTo: journey.app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)),
            withVelocity: .slow,
            thenHoldForDuration: 0.5
        )
        try capture("fold-scroll-1-closed")

        // UI: opened, the spread's method page shows that step.
        try DuoHinge.set(.open)
        try capture("fold-scroll-2-opened")
        XCTAssertTrue(
            comesIntoView(journey.element(JourneyID.recipeSpreadStep(9))),
            "After opening the Duo, step 9 is not in view. Screen: \(journey.screen)"
        )

        // UI: shut again, the phone's page is on that step, not back at the photo.
        try DuoHinge.set(.closed)
        try capture("fold-scroll-3-closed-again")
        XCTAssertTrue(
            comesIntoView(phoneStep),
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
                comesIntoView(journey.element(JourneyID.recipeDetailCover)),
                "After a relaunch, the recipe does not open at its photo. Screen: \(journey.screen)"
            )
        }
    }

    /// Cook mode is on a step with thirty ingredients, scrolled past the first dozen.
    func testFoldKeepsCookModesScrollPlaceJourney() async throws {
        let account = try JourneyAccounts.account(3)
        let token = try JourneyAccounts.runToken()
        let qa = try await JourneyQAClient.signIn(account)
        let recipeID = try await qa.createRecipe(title: "Journey \(token) Fold Spice", steps: [RecipeStepDraft(
            stepNum: 1,
            stepTitle: "Toast the spices",
            description: "Toast everything in a dry pan until it smells sweet, then grind it.",
            duration: nil,
            ingredients: (1...30).map { RecipeIngredientDraft(quantity: Double($0), unit: "tsp", name: "spice no. \($0) of the mix") },
            outputStepNums: []
        )])
        let journey = try await signedInOnTheClosedDuo(account)
        let spice = { (number: Int) in
            journey.element(JourneyID.cookIngredient, labelContainingIgnoringCase: "spice no. \(number) of the mix")
        }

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
        XCTAssertTrue(comesIntoView(kept), "After opening the Duo, \(kept.label) is not in view. Screen: \(journey.screen)")
        XCTAssertLessThan(spice(1).frame.maxY, 0, "After opening the Duo, the ingredients are back at the first. Screen: \(journey.screen)")

        // Shut mid-cook, the cover is the kitchen timer until Show step.
        try DuoHinge.set(.closed)
        journey.tap(JourneyID.cookCoverGlanceShowStep)
        try capture("fold-cookscroll-3-closed-again")
        XCTAssertTrue(comesIntoView(kept), "After shutting the Duo, \(kept.label) is not in view. Screen: \(journey.screen)")
        XCTAssertLessThan(spice(1).frame.maxY, 0, "After shutting the Duo, the ingredients are back at the first. Screen: \(journey.screen)")

        // A cold start is a new visit: cook mode is back, at the step's top.
        verifyAfterRelaunch(journey) {
            journey.tap(JourneyID.cookCoverGlanceShowStep)
            XCTAssertTrue(comesIntoView(spice(1)), "After a relaunch, cook mode is not at the step's first ingredient. Screen: \(journey.screen)")
        }
    }

    /// The new layout is drawn before it is scrolled back to its place.
    private func comesIntoView(_ element: XCUIElement) -> Bool {
        element.wait(for: \.isHittable, toEqual: true, timeout: JourneyApp.networkTimeout)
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

    /// The editor is still the page, its step holds the typed text, the caret is still in that step, and the step is
    /// still in view.
    private func assertEditorKept(
        _ journey: JourneyApp,
        step: String,
        after move: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertTrue(
            journey.element(JourneyID.editorSave).waitForExistence(timeout: JourneyApp.interactionTimeout),
            "After \(move), the recipe editor is gone. Screen: \(journey.screen)",
            file: file,
            line: line
        )
        journey.assertFieldValue(JourneyID.editorStepDescription(1), equals: step, file: file, line: line)
        let focused = journey.focusedField(JourneyID.editorStepDescription(1))
        XCTAssertTrue(
            focused.waitForExistence(timeout: JourneyApp.interactionTimeout),
            "After \(move), the step being written lost the caret. Screen: \(journey.screen)",
            file: file,
            line: line
        )
        XCTAssertTrue(
            focused.isHittable,
            "After \(move), the step being written is no longer in view. Screen: \(journey.screen)",
            file: file,
            line: line
        )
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
