import Foundation
import Testing
@testable import SpoonjoyCore

@Suite("Seeded recipe readback: the steps a capture seeded, as QA holds them")
struct SeededRecipeReadbackTests {
    /// The parity capture's rice: its last step folds in step 1's cooked rice, as spoonjoy-v2's QA seed has it.
    static let steps = [
        draft(1, "Cook the rice", outputs: []),
        draft(2, "Make the dressing", outputs: []),
        draft(3, "Combine", outputs: [1])
    ]

    static func draft(_ number: Int, _ title: String?, outputs: [Int]) -> RecipeStepDraft {
        RecipeStepDraft(stepNum: number, stepTitle: title, description: "", duration: nil, ingredients: [], outputStepNums: outputs)
    }

    /// A recipe-detail answer whose step 3 has the given `usingSteps`, or none when `uses` is nil.
    static func answer(uses: JSONValue?) -> JSONValue {
        var combine: [String: JSONValue] = ["id": .string("qa-step-3"), "stepNum": .number(3), "stepTitle": .string("Combine")]
        combine["usingSteps"] = uses
        return .object(["recipe": .object(["steps": .array([
            .object(["id": .string("qa-step-1"), "stepNum": .number(1), "stepTitle": .string("Cook the rice")]),
            .object(combine)
        ])])])
    }

    static func use(_ number: Double, _ title: String?) -> JSONValue {
        var source: [String: JSONValue] = ["stepNum": .number(number)]
        source["stepTitle"] = title.map(JSONValue.string)
        return .object(["id": .string("use"), "outputOfStep": .object(source)])
    }

    @Test("a step that uses what the seed asked for passes")
    func matching() {
        let answer = Self.answer(uses: .array([Self.use(1, "Cook the rice")]))
        #expect(SeededRecipeReadback.sources(ofStep: 3, in: answer) == [SeededRecipeReadback.Source(stepNum: 1, title: "Cook the rice")])
        #expect(SeededRecipeReadback.mismatch(of: Self.steps[2], among: Self.steps, in: answer) == nil)
        // A step that asks for nothing and uses nothing passes too.
        #expect(SeededRecipeReadback.mismatch(of: Self.steps[0], among: Self.steps, in: answer) == nil)
    }

    @Test("a step that uses no earlier step, or the wrong one, is refused and named")
    func missingOrWrongSource() {
        #expect(SeededRecipeReadback.mismatch(of: Self.steps[2], among: Self.steps, in: Self.answer(uses: .array([])))
            == "QA's step 3 uses no earlier step, where the seed asked for step 1 (Cook the rice).")
        #expect(SeededRecipeReadback.mismatch(of: Self.steps[2], among: Self.steps, in: Self.answer(uses: nil))
            == "QA's step 3 uses no earlier step, where the seed asked for step 1 (Cook the rice).")
        #expect(SeededRecipeReadback.mismatch(of: Self.steps[2], among: Self.steps, in: Self.answer(uses: .array([Self.use(2, "Make the dressing")])))
            == "QA's step 3 uses step 2 (Make the dressing), where the seed asked for step 1 (Cook the rice).")
        // A source with the right number and another title is a different step.
        #expect(SeededRecipeReadback.mismatch(of: Self.steps[2], among: Self.steps, in: Self.answer(uses: .array([Self.use(1, nil)])))
            == "QA's step 3 uses step 1, where the seed asked for step 1 (Cook the rice).")
        // A step that asked for nothing but uses something is refused as well.
        let unasked = Self.draft(3, "Combine", outputs: [])
        #expect(SeededRecipeReadback.mismatch(of: unasked, among: Self.steps, in: Self.answer(uses: .array([Self.use(1, "Cook the rice")])))
            == "QA's step 3 uses step 1 (Cook the rice), where the seed asked for no earlier step.")
    }

    @Test("an answer without the step, or with entries it cannot read, is not taken as a match")
    func unreadableAnswers() {
        #expect(SeededRecipeReadback.mismatch(of: Self.steps[2], among: Self.steps, in: .object([:]))
            == "QA's copy of the recipe has no step 3.")
        #expect(SeededRecipeReadback.sources(ofStep: 4, in: Self.answer(uses: nil)) == nil)
        #expect(SeededRecipeReadback.sources(ofStep: 3, in: .array([])) == nil)
        let unreadable = Self.answer(uses: .array([
            .string("use"),
            .object(["outputOfStep": .string("step 1")]),
            .object(["outputOfStep": .object(["stepTitle": .string("Cook the rice")])]),
            .object([:])
        ]))
        #expect(SeededRecipeReadback.sources(ofStep: 3, in: unreadable) == [])
    }

    @Test("a step's id is the one QA gave it")
    func stepIDs() {
        let answer = Self.answer(uses: nil)
        #expect(SeededRecipeReadback.stepID(numbered: 3, in: answer) == "qa-step-3")
        #expect(SeededRecipeReadback.stepID(numbered: 2, in: answer) == nil)
        let noID = JSONValue.object(["recipe": .object(["steps": .array([.object(["stepNum": .number(3)])])])])
        #expect(SeededRecipeReadback.stepID(numbered: 3, in: noID) == nil)
    }

    @Test("a source reads as its step and title")
    func sourceDescription() {
        #expect(SeededRecipeReadback.Source(stepNum: 1, title: "Cook the rice").description == "step 1 (Cook the rice)")
        #expect(SeededRecipeReadback.Source(stepNum: 2, title: nil).description == "step 2")
    }
}
