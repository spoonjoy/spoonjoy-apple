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
    /// shorter screen leaves the step out.
    /// Laid open as two pages, the recipe scrolls by the page the step is on (`page`): a swipe down the middle of the
    /// window lands where the pages meet and moves neither.
    func scrollRecipe(to step: XCUIElement, on page: XCUIElement? = nil, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(comesIntoView(element(JourneyID.recipeDetailCover)), "The recipe did not open at its photo. Screen: \(screen)", file: file, line: line)
        swipeUpUntilHittable(step, on: page, swipesLeft: 14)
        XCTAssertTrue(step.isHittable, "The step did not scroll into view. Screen: \(screen)", file: file, line: line)
        step.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).press(
            forDuration: 0.1,
            thenDragTo: (page ?? app).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)),
            withVelocity: .slow,
            thenHoldForDuration: 0.5
        )
    }

    /// How far below `line`, the top of what the page shows, `step` starts, in heights of the step: steps wrap to other
    /// heights in another layout, and the place is kept as a part of the way from one step to the next.
    func place(of step: XCUIElement, below line: CGFloat) -> CGFloat {
        (step.frame.minY - line) / step.frame.height
    }

    /// The page is back where it was, not a step or more away with `step` still in view.
    func assertPlaceKept(_ step: XCUIElement, below line: @escaping @MainActor () -> CGFloat, at place: CGFloat, after move: String, file: StaticString = #filePath, line codeLine: UInt = #line) {
        let isBack = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            step.exists && abs(self.place(of: step, below: line()) - place) < 0.5
        }, object: nil)
        XCTAssertEqual(
            XCTWaiter().wait(for: [isBack], timeout: Self.interactionTimeout),
            .completed,
            "After \(move), the recipe is not at its place: the step at \(step.frame) starts \(self.place(of: step, below: line())) of its height below \(line()), and it was \(place). Screen: \(screen)",
            file: file,
            line: codeLine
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
