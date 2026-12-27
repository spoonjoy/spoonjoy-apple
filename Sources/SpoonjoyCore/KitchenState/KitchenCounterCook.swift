import Foundation

/// The cook the Kitchen hero resumes: the recipe whose unfinished cook was touched last, and where it stands.
public struct KitchenCounterCook: Equatable, Sendable {
    public let recipeID: String
    /// 1-based position of the active step.
    public let stepNumber: Int
    public let stepCount: Int

    public init(recipeID: String, stepNumber: Int, stepCount: Int) {
        self.recipeID = recipeID
        self.stepNumber = stepNumber
        self.stepCount = stepCount
    }

    /// The hero's kicker, "On the counter · step 2 of 4".
    public var label: String {
        "\(Self.idleLabel) · step \(stepNumber) of \(stepCount)"
    }

    /// The hero's kicker when nothing is being cooked.
    public static let idleLabel = "On the counter"

    /// A cook resumes once it has started, by its progress or by a step timer (`CookingNowBoard.timedCooks`), and until
    /// it is finished. Two touched at the same moment keep the earlier recipe.
    public static func resolve(
        recipeIDs: [String],
        timedCooks: [String: Date] = [:],
        progress: (String) -> CookModeProgress?
    ) -> KitchenCounterCook? {
        var best: (cook: KitchenCounterCook, touchedAt: Date)?
        for recipeID in recipeIDs {
            guard let cook = progress(recipeID),
                  !cook.stepIDs.isEmpty,
                  cook.hasStarted || timedCooks[recipeID] != nil, !cook.isFinished,
                  cook.completedStepIDs.count < cook.stepIDs.count else {
                continue
            }
            let touchedAt = max(CookingNowBoard.date(cook.updatedAt) ?? .distantPast, timedCooks[recipeID] ?? .distantPast)
            if let best, best.touchedAt >= touchedAt {
                continue
            }
            let stepNumber = min(max(cook.activeStepIndex, 0), cook.stepIDs.count - 1) + 1
            best = (KitchenCounterCook(recipeID: recipeID, stepNumber: stepNumber, stepCount: cook.stepIDs.count), touchedAt)
        }
        return best?.cook
    }
}
