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

    static let seedAsked = "step 1 (Cook the rice)"

    static func mismatch(_ answer: JSONValue) -> String? {
        SeededRecipeReadback.mismatch(of: steps[2], among: steps, in: answer)
    }

    @Test("a step that uses what the seed asked for passes")
    func matching() {
        let answer = Self.answer(uses: .array([Self.use(1, "Cook the rice")]))
        #expect(SeededRecipeReadback.sources(ofStep: 3, in: answer) == .sources([SeededRecipeReadback.Source(stepNum: 1, title: "Cook the rice")]))
        #expect(Self.mismatch(answer) == nil)
        // A step that asks for nothing and uses nothing passes too.
        #expect(SeededRecipeReadback.mismatch(of: Self.steps[0], among: Self.steps, in: answer) == nil)
        // A whole number written as 1.0 is step 1.
        #expect(Self.mismatch(Self.answer(uses: .array([Self.use(1.0, "Cook the rice")]))) == nil)
    }

    @Test("a step that uses no earlier step, or the wrong one, is refused and named")
    func missingOrWrongSource() {
        #expect(Self.mismatch(Self.answer(uses: .array([]))) == "QA's step 3 uses no earlier step, where the seed asked for \(Self.seedAsked).")
        #expect(Self.mismatch(Self.answer(uses: nil)) == "QA's step 3 uses no earlier step, where the seed asked for \(Self.seedAsked).")
        #expect(Self.mismatch(Self.answer(uses: .array([Self.use(2, "Make the dressing")])))
            == "QA's step 3 uses step 2 (Make the dressing), where the seed asked for \(Self.seedAsked).")
        // A source with the right number and no title, or another one, is a different step.
        #expect(Self.mismatch(Self.answer(uses: .array([Self.use(1, nil)])))
            == "QA's step 3 uses step 1, where the seed asked for \(Self.seedAsked).")
        var nullTitle: [String: JSONValue] = ["stepNum": .number(1)]
        nullTitle["stepTitle"] = .null
        #expect(Self.mismatch(Self.answer(uses: .array([.object(["outputOfStep": .object(nullTitle)])])))
            == "QA's step 3 uses step 1, where the seed asked for \(Self.seedAsked).")
        // The right source and another one besides is not what the seed asked for either.
        #expect(Self.mismatch(Self.answer(uses: .array([Self.use(1, "Cook the rice"), Self.use(2, "Make the dressing")])))
            == "QA's step 3 uses step 1 (Cook the rice), step 2 (Make the dressing), where the seed asked for \(Self.seedAsked).")
        // A step that asked for nothing but uses something is refused as well.
        let unasked = Self.draft(3, "Combine", outputs: [])
        #expect(SeededRecipeReadback.mismatch(of: unasked, among: Self.steps, in: Self.answer(uses: .array([Self.use(1, "Cook the rice")])))
            == "QA's step 3 uses step 1 (Cook the rice), where the seed asked for no earlier step.")
    }

    @Test("one unreadable use beside the right one makes the whole answer unreadable")
    func mixedReadableAndUnreadableUses() {
        let right = Self.use(1, "Cook the rice")
        let unreadableUses: [JSONValue] = [
            .string("use"),
            .object([:]),
            .object(["outputOfStep": .string("step 1")]),
            .object(["outputOfStep": .object(["stepTitle": .string("Cook the rice")])]),
            Self.use(1.5, "Cook the rice"),
            Self.use(Double(Int.max) * 2, "Cook the rice"),
            .object(["outputOfStep": .object(["stepNum": .number(1), "stepTitle": .number(1)])])
        ]
        #expect(unreadableUses.map { Self.mismatch(Self.answer(uses: .array([right, $0]))) } == Array(
            repeating: "QA's copy of the recipe can't be read in full: step 3's use 2 has no whole step number or readable title.",
            count: unreadableUses.count
        ))
        #expect(SeededRecipeReadback.sources(ofStep: 3, in: Self.answer(uses: .array([.string("use"), right])))
            == .unreadable("step 3's use 1 has no whole step number or readable title"))
        #expect(Self.mismatch(Self.answer(uses: .string("step 1")))
            == "QA's copy of the recipe can't be read in full: step 3's usingSteps is not a list.")
    }

    @Test("an answer without the step, with a step it can't read, or with two of it, is not taken as a match")
    func unreadableSteps() {
        #expect(Self.mismatch(.object([:])) == "QA's copy of the recipe can't be read in full: the answer has no list of steps.")
        #expect(SeededRecipeReadback.sources(ofStep: 3, in: .array([])) == .unreadable("the answer has no list of steps"))
        #expect(SeededRecipeReadback.sources(ofStep: 4, in: Self.answer(uses: nil)) == .noStep)
        #expect(Self.mismatch(.object(["recipe": .object(["steps": .array([])])])) == "QA's copy of the recipe has no step 3.")
        let steps: ([JSONValue]) -> JSONValue = { .object(["recipe": .object(["steps": .array($0)])]) }
        let combine = JSONValue.object(["stepNum": .number(3), "usingSteps": .array([Self.use(1, "Cook the rice")])])
        #expect(SeededRecipeReadback.sources(ofStep: 3, in: steps([combine, .string("step")]))
            == .unreadable("step entry 2 has no whole step number"))
        #expect(SeededRecipeReadback.sources(ofStep: 3, in: steps([.object(["stepNum": .number(2.5)]), combine]))
            == .unreadable("step entry 1 has no whole step number"))
        #expect(SeededRecipeReadback.sources(ofStep: 3, in: steps([combine, combine])) == .unreadable("2 steps are numbered 3"))
    }

    @Test("a step's id is the one QA gave it, from an answer read in full")
    func stepIDs() {
        let answer = Self.answer(uses: nil)
        #expect(SeededRecipeReadback.stepID(numbered: 3, in: answer) == "qa-step-3")
        #expect(SeededRecipeReadback.stepID(numbered: 2, in: answer) == nil)
        let steps: ([JSONValue]) -> JSONValue = { .object(["recipe": .object(["steps": .array($0)])]) }
        #expect(SeededRecipeReadback.stepID(numbered: 3, in: steps([.object(["stepNum": .number(3)])])) == nil)
        #expect(SeededRecipeReadback.stepID(numbered: 3, in: steps([.object(["id": .string("a"), "stepNum": .number(3)]), .number(1)])) == nil)
    }

    @Test("a source reads as its step and title")
    func sourceDescription() {
        #expect(SeededRecipeReadback.Source(stepNum: 1, title: "Cook the rice").description == "step 1 (Cook the rice)")
        #expect(SeededRecipeReadback.Source(stepNum: 2, title: nil).description == "step 2")
    }
}
