import SpoonjoyCore
import XCTest

/// What a change of layout keeps, whether a Duo folds (DuoFoldKeepsWorkJourney) or an iPad's window changes its width
/// (WindowWidthJourney).
@MainActor
extension JourneyApp {
    /// The new layout is drawn before it is scrolled back to its place.
    func comesIntoView(_ element: XCUIElement) -> Bool {
        element.wait(for: \.isHittable, toEqual: true, timeout: Self.networkTimeout)
    }

    /// Scrolls the recipe page to `step` and drags it near the top. What is kept is the top of the screen: lower down, a
    /// shorter screen leaves the step out. A step at the bottom is first brought higher: a drag that starts at the bottom edge
    /// goes to the Home Screen.
    func scrollRecipe(to step: XCUIElement, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(comesIntoView(element(JourneyID.recipeDetailCover)), "The recipe did not open at its photo. Screen: \(screen)", file: file, line: line)
        swipeUpUntilHittable(step, swipesLeft: 14)
        XCTAssertTrue(step.isHittable, "The step did not scroll into view. Screen: \(screen)", file: file, line: line)
        if step.frame.midY > app.frame.height * 0.75 {
            dragUpAThird()
        }
        step.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(
            forDuration: 0.1,
            thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)),
            withVelocity: .slow,
            thenHoldForDuration: 0.5
        )
        XCTAssertEqual(app.state, .runningForeground, "Dragging the step up left Spoonjoy. Screen: \(screen)", file: file, line: line)
    }

    /// Drags the page up a third of the screen, holding at the end so it doesn't fling.
    func dragUpAThird() {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7)).press(
            forDuration: 0.05,
            thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35)),
            withVelocity: .default,
            thenHoldForDuration: 0.2
        )
    }

    /// The editor is still the page, its step holds the typed text, the caret is still in that step, and the step is
    /// still in view.
    func assertEditorKept(step: String, after move: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(
            element(JourneyID.editorSave).waitForExistence(timeout: Self.interactionTimeout),
            "After \(move), the recipe editor is gone. Screen: \(screen)",
            file: file,
            line: line
        )
        assertFieldValue(JourneyID.editorStepDescription(1), equals: step, file: file, line: line)
        let focused = focusedField(JourneyID.editorStepDescription(1))
        XCTAssertTrue(
            focused.waitForExistence(timeout: Self.interactionTimeout),
            "After \(move), the step being written lost the caret. Screen: \(screen)",
            file: file,
            line: line
        )
        // Half under the bar, a box still counts as hittable.
        let save = element(JourneyID.editorSave)
        let isInView = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            focused.isHittable && focused.frame.minY >= save.frame.maxY
        }, object: nil)
        XCTAssertEqual(
            XCTWaiter().wait(for: [isInView], timeout: Self.interactionTimeout),
            .completed,
            "After \(move), the step being written, at \(focused.frame), is not in view below Save, at \(save.frame). Screen: \(screen)",
            file: file,
            line: line
        )
    }
}

extension JourneyRecipes {
    /// Twelve steps, long enough that no layout shows the ninth from the recipe's top.
    static let filoSteps = (1...12).map { number in
        RecipeStepDraft(
            stepNum: number,
            stepTitle: "Layer \(number)",
            description: "Butter a sheet of filo, lay it in the tin, scatter over a handful of the walnuts and press it flat before you start on the next one.",
            duration: nil,
            ingredients: [RecipeIngredientDraft(quantity: Double(number), unit: "tbsp", name: "butter for layer \(number)")],
            outputStepNums: []
        )
    }
}
