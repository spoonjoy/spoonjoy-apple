import Testing
@testable import SpoonjoyCore

@Suite("Kitchen counter cook")
struct KitchenCounterCookTests {
    private func cook(_ recipeID: String, steps: Int, at updatedAt: String) -> CookModeProgress {
        CookModeProgress(recipeID: recipeID, stepIDs: (1...steps).map { "\(recipeID)-s\($0)" }, startedAt: "2026-10-25T08:00:00Z")
            .settingScaleFactor(1, updatedAt: updatedAt)
    }

    @Test("the hero resumes the active step of an unfinished cook")
    func resumesActiveStep() throws {
        let progress = try cook("pasta", steps: 4, at: "2026-10-25T09:00:00Z")
            .markingStepCompleted("pasta-s1", updatedAt: "2026-10-25T09:01:00Z")
            .selectingStep(id: "pasta-s2", updatedAt: "2026-10-25T09:02:00Z")
        let counter = KitchenCounterCook.resolve(recipeIDs: ["pasta"]) { $0 == "pasta" ? progress : nil }

        #expect(counter == KitchenCounterCook(recipeID: "pasta", stepNumber: 2, stepCount: 4))
        #expect(counter?.label == "On the counter · step 2 of 4")
        #expect(KitchenCounterCook.idleLabel == "On the counter")
    }

    @Test("the most recently touched unfinished cook wins, and a tie keeps the first recipe")
    func latestCookWins() throws {
        let byRecipe = [
            "soup": try cook("soup", steps: 2, at: "").selectingStep(id: "soup-s2", updatedAt: "2026-10-25T09:00:00Z"),
            "bread": try cook("bread", steps: 3, at: "").selectingStep(id: "bread-s2", updatedAt: "2026-10-25T10:00:00Z"),
            "salad": try cook("salad", steps: 3, at: "").selectingStep(id: "salad-s2", updatedAt: "2026-10-25T10:00:00Z")
        ]
        let counter = KitchenCounterCook.resolve(recipeIDs: ["soup", "bread", "salad"]) { byRecipe[$0] }

        #expect(counter == KitchenCounterCook(recipeID: "bread", stepNumber: 2, stepCount: 3))
    }

    @Test("finished cooks, cooks not started, cooks with no steps and recipes never cooked leave the counter empty")
    func nothingToResume() throws {
        let finished = try cook("pie", steps: 1, at: "2026-10-25T09:00:00Z")
            .markingStepCompleted("pie-s1", updatedAt: "2026-10-25T09:05:00Z")
        let empty = CookModeProgress(recipeID: "toast", stepIDs: [], startedAt: "2026-10-25T09:00:00Z")
        // Finish cooking ends the cook even when the steps before the last were never marked done.
        let pressedFinish = try cook("stew", steps: 3, at: "2026-10-25T09:00:00Z")
            .selectingStep(id: "stew-s3", updatedAt: "2026-10-25T09:05:00Z")
            .finishing(at: "2026-10-25T09:06:00Z")
        let byRecipe = ["pie": finished, "toast": empty, "stew": pressedFinish, "next": pressedFinish.startingOver(at: "2026-10-25T09:07:00Z")]

        #expect(KitchenCounterCook.resolve(recipeIDs: ["pie", "toast", "stew", "next", "never"]) { byRecipe[$0] } == nil)
        #expect(KitchenCounterCook.resolve(recipeIDs: []) { _ in nil } == nil)
    }
}
