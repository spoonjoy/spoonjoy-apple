import Foundation

/// Reads back a recipe a capture seeded through QA, from a `GET /api/v1/recipes/{id}` answer (spoonjoy-v2's
/// recipeDetail): which id QA gave a step, and which earlier steps' outputs the step uses. The parity capture checks its
/// seeded recipe with it before any shot, so a recipe QA holds differently from the web's seed never reaches the sheet.
public enum SeededRecipeReadback {
    /// An earlier step whose output a step uses: its number and title.
    public struct Source: Equatable, Sendable, CustomStringConvertible {
        public let stepNum: Int
        public let title: String?

        public init(stepNum: Int, title: String?) {
            self.stepNum = stepNum
            self.title = title
        }

        public var description: String {
            "step \(stepNum)" + (title.map { " (\($0))" } ?? "")
        }
    }

    /// The id QA gave step `number`, or nil when the answer has no such step.
    public static func stepID(numbered number: Int, in answer: JSONValue) -> String? {
        guard case .string(let id)? = step(numbered: number, in: answer)?["id"] else {
            return nil
        }
        return id
    }

    /// The earlier steps whose outputs step `number` uses, as the answer lists them; nil when it has no such step.
    public static func sources(ofStep number: Int, in answer: JSONValue) -> [Source]? {
        guard let step = step(numbered: number, in: answer) else {
            return nil
        }
        guard case .array(let uses)? = step["usingSteps"] else {
            return []
        }
        return uses.compactMap { use -> Source? in
            guard case .object(let use) = use, case .object(let source)? = use["outputOfStep"],
                  let sourceNumber = stepNumber(of: source) else {
                return nil
            }
            return Source(stepNum: sourceNumber, title: stepTitle(of: source))
        }
    }

    /// Why the answer's copy of `step` doesn't use the outputs the seed asked for (`step.outputStepNums`, titled from
    /// `steps`), or nil when it does.
    public static func mismatch(of step: RecipeStepDraft, among steps: [RecipeStepDraft], in answer: JSONValue) -> String? {
        let expected = step.outputStepNums.map { number in
            Source(stepNum: number, title: steps.first { $0.stepNum == number }?.stepTitle)
        }
        guard let found = sources(ofStep: step.stepNum, in: answer) else {
            return "QA's copy of the recipe has no step \(step.stepNum)."
        }
        guard found != expected else {
            return nil
        }
        return "QA's step \(step.stepNum) uses \(list(found)), where the seed asked for \(list(expected))."
    }

    private static func list(_ sources: [Source]) -> String {
        sources.isEmpty ? "no earlier step" : sources.map(\.description).joined(separator: ", ")
    }

    private static func step(numbered number: Int, in answer: JSONValue) -> [String: JSONValue]? {
        guard case .object(let fields) = answer, case .object(let recipe)? = fields["recipe"],
              case .array(let steps)? = recipe["steps"] else {
            return nil
        }
        return steps.compactMap { value -> [String: JSONValue]? in
            guard case .object(let step) = value, stepNumber(of: step) == number else {
                return nil
            }
            return step
        }.first
    }

    private static func stepNumber(of fields: [String: JSONValue]) -> Int? {
        guard case .number(let found)? = fields["stepNum"] else {
            return nil
        }
        return Int(found)
    }

    private static func stepTitle(of fields: [String: JSONValue]) -> String? {
        guard case .string(let title)? = fields["stepTitle"] else {
            return nil
        }
        return title
    }
}
