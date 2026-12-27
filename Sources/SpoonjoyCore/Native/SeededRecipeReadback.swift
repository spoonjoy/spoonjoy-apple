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

    /// What the answer says step `number` uses. Anything it can't read in full makes the whole answer unreadable,
    /// rather than leaving out the part it couldn't read: one right source beside an unreadable one is no match.
    public enum Reading: Equatable, Sendable {
        case sources([Source])
        case noStep
        case unreadable(String)
    }

    /// The id QA gave step `number`, or nil when the answer has no such step or can't be read in full.
    public static func stepID(numbered number: Int, in answer: JSONValue) -> String? {
        guard case .found(let step) = Self.step(numbered: number, in: answer), case .string(let id)? = step["id"] else {
            return nil
        }
        return id
    }

    /// The earlier steps whose outputs step `number` uses, as the answer lists them.
    public static func sources(ofStep number: Int, in answer: JSONValue) -> Reading {
        let step: [String: JSONValue]
        switch Self.step(numbered: number, in: answer) {
        case .found(let found):
            step = found
        case .missing:
            return .noStep
        case .unreadable(let reason):
            return .unreadable(reason)
        }
        guard let usingSteps = step["usingSteps"] else {
            return .sources([])
        }
        guard case .array(let uses) = usingSteps else {
            return .unreadable("step \(number)'s usingSteps is not a list")
        }
        let read = uses.map { Self.source($0) }
        guard let unreadable = read.firstIndex(of: nil) else {
            return .sources(read.compactMap { $0 })
        }
        return .unreadable("step \(number)'s use \(unreadable + 1) has no whole step number or readable title")
    }

    /// Why the answer's copy of `step` doesn't use the outputs the seed asked for (`step.outputStepNums`, titled from
    /// `steps`), or nil when it does.
    public static func mismatch(of step: RecipeStepDraft, among steps: [RecipeStepDraft], in answer: JSONValue) -> String? {
        let expected = step.outputStepNums.map { number in
            Source(stepNum: number, title: steps.first { $0.stepNum == number }?.stepTitle)
        }
        switch sources(ofStep: step.stepNum, in: answer) {
        case .noStep:
            return "QA's copy of the recipe has no step \(step.stepNum)."
        case .unreadable(let reason):
            return "QA's copy of the recipe can't be read in full: \(reason)."
        case .sources(let found):
            return found == expected ? nil : "QA's step \(step.stepNum) uses \(list(found)), where the seed asked for \(list(expected))."
        }
    }

    private enum StepLookup {
        case found([String: JSONValue])
        case missing
        case unreadable(String)
    }

    private static func list(_ sources: [Source]) -> String {
        sources.isEmpty ? "no earlier step" : sources.map(\.description).joined(separator: ", ")
    }

    private static func step(numbered number: Int, in answer: JSONValue) -> StepLookup {
        guard case .object(let fields) = answer, case .object(let recipe)? = fields["recipe"],
              case .array(let steps)? = recipe["steps"] else {
            return .unreadable("the answer has no list of steps")
        }
        let numbered = steps.map { value -> (Int, [String: JSONValue])? in
            guard case .object(let step) = value, let found = stepNumber(of: step) else {
                return nil
            }
            return (found, step)
        }
        guard let unreadable = numbered.firstIndex(where: { $0 == nil }) else {
            let matches = numbered.compactMap { $0 }.filter { $0.0 == number }
            guard matches.count < 2 else {
                return .unreadable("\(matches.count) steps are numbered \(number)")
            }
            return matches.first.map { StepLookup.found($0.1) } ?? .missing
        }
        return .unreadable("step entry \(unreadable + 1) has no whole step number")
    }

    /// A use's source step, or nil when its number isn't a whole number or its title is neither text nor null.
    private static func source(_ use: JSONValue) -> Source? {
        guard case .object(let use) = use, case .object(let source)? = use["outputOfStep"],
              let number = stepNumber(of: source) else {
            return nil
        }
        switch source["stepTitle"] {
        case nil, .null?:
            return Source(stepNum: number, title: nil)
        case .string(let title)?:
            return Source(stepNum: number, title: title)
        default:
            return nil
        }
    }

    /// A whole step number, exactly: 3 or 3.0, never 3.5, and nothing too large for an Int.
    private static func stepNumber(of fields: [String: JSONValue]) -> Int? {
        guard case .number(let found)? = fields["stepNum"] else {
            return nil
        }
        return Int(exactly: found)
    }
}
