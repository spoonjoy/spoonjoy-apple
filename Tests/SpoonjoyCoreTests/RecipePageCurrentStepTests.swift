import Testing
@testable import SpoonjoyCore

@Suite("Recipe page current step")
struct RecipePageCurrentStepTests {
    static var fresh: CookModeProgress { CookModeProgress(recipeID: "r", stepIDs: ["a", "b"], startedAt: "t0") }

    static func checking(_ checks: RecipePageChecks, on progress: CookModeProgress = fresh) -> CookModeProgress {
        progress.applyingPageChecks(checks, updatedAt: "t1")
    }

    @Test("a cook that hasn't started marks no step, with a new scale too")
    func notStarted() {
        #expect(Self.fresh.pageCurrentStepID == nil)
        #expect(Self.checking(RecipePageChecks(scaleFactor: 2)).pageCurrentStepID == nil)
    }

    @Test("a check marks the step the cook is on")
    func aCheck() {
        #expect(Self.checking(RecipePageChecks(checkedIngredientIDs: ["lemon"])).pageCurrentStepID == "a")
        #expect(Self.checking(RecipePageChecks(checkedStepDependencyIDs: ["use"])).pageCurrentStepID == "a")
    }

    @Test("a turn past the first step marks the step turned to, with nothing checked")
    func aTurn() {
        #expect(CookModeProgress(recipeID: "r", completedStepIDs: ["a"], currentStepID: "b").pageCurrentStepID == "b")
    }

    @Test("clearing on a later step takes the mark away, and the next check there brings it back")
    func clearedOnALaterStep() {
        let cleared = CookModeProgress(recipeID: "r", completedStepIDs: ["a"], currentStepID: "b").clearingProgress(at: "t1")
        #expect(cleared.currentStepID == "b")
        #expect(cleared.pageCurrentStepID == nil)
        #expect(Self.checking(RecipePageChecks(checkedIngredientIDs: ["lemon"]), on: cleared).pageCurrentStepID == "b")
    }

    @Test("a recipe with no steps marks none")
    func noSteps() {
        let empty = CookModeProgress(recipeID: "r", stepIDs: [], startedAt: "t0")
        #expect(Self.checking(RecipePageChecks(checkedIngredientIDs: ["lemon"]), on: empty).pageCurrentStepID == nil)
    }
}
