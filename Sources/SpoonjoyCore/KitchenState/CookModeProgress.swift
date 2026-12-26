import Foundation

public struct CookModeProgress: Codable, Equatable {
    public let recipeID: String
    public let stepIDs: [String]
    public let activeStepIndex: Int
    public let completedStepIDs: [String]
    public let ingredientIDs: [String]
    public let stepOutputUseIDs: [String]
    public let scaleFactor: Double
    public let checkedIngredientIDs: [String]
    public let checkedStepOutputUseIDs: [String]
    public let startedAt: String
    public let updatedAt: String
    /// The steps whose timers this cook's checks started, or found already started: checks never start them again in
    /// this cook, whatever became of the timer. It stays on this device, apart from the timers themselves and from the
    /// progress the server keeps.
    public let autoStartedStepIDs: [String]
    /// When the cook pressed Finish cooking; nil while they are cooking. It stays on this device: the server hears a
    /// finished cook as cleared progress.
    public let finishedAt: String?
    /// The step the cook was on when their checks were cleared, here or on another device; nil again once they check
    /// something, mark a step done or turn to another step. Until then the recipe is off Cooking now, as on the server.
    public let clearedStepID: String?

    public init(recipeID: String, stepIDs: [String], startedAt: String) {
        self.init(
            recipeID: recipeID,
            stepIDs: stepIDs,
            activeStepIndex: 0,
            completedStepIDs: [],
            ingredientIDs: [],
            stepOutputUseIDs: [],
            scaleFactor: 1,
            checkedIngredientIDs: [],
            checkedStepOutputUseIDs: [],
            startedAt: startedAt,
            updatedAt: startedAt
        )
    }

    public static func starting(recipe: Recipe, startedAt: String) -> CookModeProgress {
        CookModeProgress(
            recipeID: recipe.id,
            stepIDs: recipe.cookModeStepIDs,
            activeStepIndex: 0,
            completedStepIDs: [],
            ingredientIDs: recipe.cookModeIngredientIDs,
            stepOutputUseIDs: recipe.cookModeStepOutputUseIDs,
            scaleFactor: 1,
            checkedIngredientIDs: [],
            checkedStepOutputUseIDs: [],
            startedAt: startedAt,
            updatedAt: startedAt
        )
    }

    public init(recipeID: String, completedStepIDs: [String], currentStepID: String?) {
        var stepIDs = completedStepIDs
        if let currentStepID, !stepIDs.contains(currentStepID) {
            stepIDs.append(currentStepID)
        }
        let activeStepIndex = currentStepID.flatMap { stepIDs.firstIndex(of: $0) } ?? 0

        self.init(
            recipeID: recipeID,
            stepIDs: stepIDs,
            activeStepIndex: activeStepIndex,
            completedStepIDs: completedStepIDs,
            ingredientIDs: [],
            stepOutputUseIDs: [],
            scaleFactor: 1,
            checkedIngredientIDs: [],
            checkedStepOutputUseIDs: [],
            startedAt: "",
            updatedAt: ""
        )
    }

    fileprivate enum CodingKeys: String, CodingKey {
        case recipeID
        case stepIDs
        case activeStepIndex
        case completedStepIDs
        case ingredientIDs
        case stepOutputUseIDs
        case scaleFactor
        case checkedIngredientIDs
        case checkedStepOutputUseIDs
        case startedAt
        case updatedAt
        case autoStartedStepIDs
        case finishedAt
        case clearedStepID
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedStepIDs = try container.decodeIfPresent([String].self, forKey: .stepIDs) ?? []
        let decodedIngredientIDs = try container.decodeIfPresent([String].self, forKey: .ingredientIDs) ?? []
        let decodedStepOutputUseIDs = try container.decodeIfPresent([String].self, forKey: .stepOutputUseIDs) ?? []
        self.init(
            recipeID: try container.decode(String.self, forKey: .recipeID),
            stepIDs: decodedStepIDs,
            activeStepIndex: try container.decodeIfPresent(Int.self, forKey: .activeStepIndex) ?? 0,
            completedStepIDs: try container.decodeIfPresent([String].self, forKey: .completedStepIDs) ?? [],
            ingredientIDs: decodedIngredientIDs,
            stepOutputUseIDs: decodedStepOutputUseIDs,
            scaleFactor: container.decodeLossyDouble(forKey: .scaleFactor) ?? 1,
            checkedIngredientIDs: try container.decodeIfPresent([String].self, forKey: .checkedIngredientIDs) ?? [],
            checkedStepOutputUseIDs: try container.decodeIfPresent([String].self, forKey: .checkedStepOutputUseIDs) ?? [],
            startedAt: try container.decodeIfPresent(String.self, forKey: .startedAt) ?? "",
            updatedAt: try container.decodeIfPresent(String.self, forKey: .updatedAt) ?? "",
            autoStartedStepIDs: try container.decodeIfPresent([String].self, forKey: .autoStartedStepIDs) ?? [],
            finishedAt: try container.decodeIfPresent(String.self, forKey: .finishedAt),
            clearedStepID: try container.decodeIfPresent(String.self, forKey: .clearedStepID)
        )
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(recipeID, forKey: .recipeID)
        try container.encode(stepIDs, forKey: .stepIDs)
        try container.encode(activeStepIndex, forKey: .activeStepIndex)
        try container.encode(completedStepIDs, forKey: .completedStepIDs)
        try container.encode(ingredientIDs, forKey: .ingredientIDs)
        try container.encode(stepOutputUseIDs, forKey: .stepOutputUseIDs)
        try container.encode(scaleFactor, forKey: .scaleFactor)
        try container.encode(checkedIngredientIDs, forKey: .checkedIngredientIDs)
        try container.encode(checkedStepOutputUseIDs, forKey: .checkedStepOutputUseIDs)
        try container.encode(startedAt, forKey: .startedAt)
        try container.encode(updatedAt, forKey: .updatedAt)
        try container.encode(autoStartedStepIDs, forKey: .autoStartedStepIDs)
        try container.encodeIfPresent(finishedAt, forKey: .finishedAt)
        try container.encodeIfPresent(clearedStepID, forKey: .clearedStepID)
    }

    public var currentStepID: String? {
        guard stepIDs.indices.contains(activeStepIndex) else {
            return stepIDs.last
        }

        return stepIDs[activeStepIndex]
    }

    public var completionFraction: Double {
        guard !stepIDs.isEmpty else {
            return 0
        }

        return Double(completedStepIDs.count) / Double(stepIDs.count)
    }

    public func markingStepCompleted(_ stepID: String, updatedAt: String) throws -> CookModeProgress {
        guard stepIDs.contains(stepID) else {
            throw KitchenStateError.missingCookModeStep(stepID)
        }

        var nextCompleted = completedStepIDs
        if !nextCompleted.contains(stepID) {
            nextCompleted.append(stepID)
        }

        return copy(completedStepIDs: nextCompleted, updatedAt: updatedAt)
    }

    public func advancing() -> CookModeProgress {
        copy(activeStepIndex: min(activeStepIndex + 1, max(stepIDs.count - 1, 0)))
    }

    /// Turns to a step. A finished cook that turns to another step carries on, with its checks.
    public func selectingStep(id stepID: String, updatedAt: String) throws -> CookModeProgress {
        guard let nextIndex = stepIDs.firstIndex(of: stepID) else {
            throw KitchenStateError.missingCookModeStep(stepID)
        }

        let turned = copy(activeStepIndex: nextIndex, updatedAt: updatedAt)
        return nextIndex == activeStepIndex ? turned : turned.keepingCooking(updatedAt: updatedAt)
    }

    public func settingScaleFactor(_ scaleFactor: Double, updatedAt: String) -> CookModeProgress {
        copy(scaleFactor: Self.normalizedScaleFactor(scaleFactor), updatedAt: updatedAt)
    }

    public func togglingIngredient(id ingredientID: String, checked: Bool, updatedAt: String) throws -> CookModeProgress {
        guard ingredientIDs.contains(ingredientID) else {
            throw KitchenStateError.missingCookModeIngredient(ingredientID)
        }

        return copy(
            checkedIngredientIDs: Self.settingMembership(
                id: ingredientID,
                included: checked,
                in: checkedIngredientIDs
            ),
            updatedAt: updatedAt
        )
    }

    public func togglingStepOutputUse(id stepOutputUseID: String, checked: Bool, updatedAt: String) throws -> CookModeProgress {
        guard stepOutputUseIDs.contains(stepOutputUseID) else {
            throw KitchenStateError.missingCookModeStepOutputUse(stepOutputUseID)
        }

        return copy(
            checkedStepOutputUseIDs: Self.settingMembership(
                id: stepOutputUseID,
                included: checked,
                in: checkedStepOutputUseIDs
            ),
            updatedAt: updatedAt
        )
    }

    /// The cook's progress as the recipe now stands, which the recipe page and cook mode share: saved progress keeps its
    /// checks, step, scale, cook and what its checks started, read against the recipe's own steps and ingredients as cook
    /// mode does when it opens; with nothing saved, or once the saved cook is finished, a new cook.
    public static func current(for recipe: Recipe, saved: CookModeProgress?, startedAt: String) -> CookModeProgress {
        guard let saved else {
            return .starting(recipe: recipe, startedAt: startedAt)
        }
        guard !recipe.steps.isEmpty, let restored = try? restore(from: saved.snapshot(), recipe: recipe) else {
            return saved
        }
        return restored.isFinished ? restored.startingOver(at: startedAt) : restored
    }

    /// The cook pressed Finish cooking. A step marked done never finishes a cook by itself, whichever step it is.
    public var isFinished: Bool {
        finishedAt != nil
    }

    /// Finish cooking: the last step is done and the cook is over, on this device and, once it syncs, on every other.
    public func finishing(at finishedAt: String) -> CookModeProgress {
        copy(
            completedStepIDs: completedStepIDs + stepIDs.suffix(1),
            updatedAt: finishedAt,
            finishedAt: .some(finishedAt)
        )
    }

    /// One cook out of this one and a later one of the same recipe: everything either checked or did, at the later one's
    /// step and scale unless it never left the start. When either is finished they are two cooks, and the later one counts.
    /// One that was cleared, or never started, has only its servings to add: nobody is cooking at the step it was left on.
    func continued(by later: CookModeProgress) -> CookModeProgress {
        guard !isFinished, !later.isFinished else {
            return later
        }
        let scaleFactor = later.scaleFactor == 1 ? scaleFactor : later.scaleFactor
        guard hasStarted, later.hasStarted else {
            return (hasStarted ? self : later).settingScaleFactor(scaleFactor, updatedAt: later.updatedAt)
                .rememberingAutoStarted(autoStartedStepIDs + later.autoStartedStepIDs)
        }
        return CookModeProgress(
            recipeID: recipeID,
            stepIDs: later.stepIDs,
            activeStepIndex: later.activeStepIndex == 0 ? currentStepID.flatMap(later.stepIDs.firstIndex(of:)) ?? 0 : later.activeStepIndex,
            completedStepIDs: completedStepIDs + later.completedStepIDs,
            ingredientIDs: later.ingredientIDs,
            stepOutputUseIDs: later.stepOutputUseIDs,
            scaleFactor: scaleFactor,
            checkedIngredientIDs: checkedIngredientIDs + later.checkedIngredientIDs,
            checkedStepOutputUseIDs: checkedStepOutputUseIDs + later.checkedStepOutputUseIDs,
            startedAt: startedAt,
            updatedAt: later.updatedAt,
            autoStartedStepIDs: autoStartedStepIDs + later.autoStartedStepIDs
        )
    }

    /// This cook, open on screen, with progress that reached the store another way: from another device, or from a cook
    /// saved earlier that the first sync joined to it. A change made here is already in the store, so it is no news.
    public func following(_ incoming: CookModeProgress) -> CookModeProgress {
        // A cook finished in another window starts over here, so what it had done isn't this cook's.
        guard !incoming.isFinished else {
            return isFinished ? self : startingOver(at: incoming.updatedAt)
        }
        let moved = incoming.syncProgress.isSame(as: syncProgress) ? self : applyingSyncProgress(
            incoming.syncProgress,
            updatedAt: incoming.updatedAt,
            cleared: incoming.clearedStepID != nil
        )
        return moved.copy(
            completedStepIDs: moved.completedStepIDs + incoming.completedStepIDs,
            autoStartedStepIDs: moved.autoStartedStepIDs + incoming.autoStartedStepIDs
        )
    }

    /// Finish cooking was a mistake: the cook carries on where it was, with its checks.
    public func keepingCooking(updatedAt: String) -> CookModeProgress {
        copy(updatedAt: updatedAt, finishedAt: .some(nil))
    }

    /// A new cook of the same recipe at the same scale: the first step, with nothing checked, done or started.
    public func startingOver(at startedAt: String) -> CookModeProgress {
        startingFresh(onStep: 0, at: startedAt)
    }

    /// Clear progress: nothing checked, done or started, at the same scale and on the same step, as the web clears it.
    public func clearingProgress(at startedAt: String) -> CookModeProgress {
        startingFresh(onStep: activeStepIndex, at: startedAt, clearedStepID: currentStepID)
    }

    private func startingFresh(onStep stepIndex: Int, at startedAt: String, clearedStepID: String? = nil) -> CookModeProgress {
        CookModeProgress(
            recipeID: recipeID,
            stepIDs: stepIDs,
            activeStepIndex: stepIndex,
            completedStepIDs: [],
            ingredientIDs: ingredientIDs,
            stepOutputUseIDs: stepOutputUseIDs,
            scaleFactor: scaleFactor,
            checkedIngredientIDs: [],
            checkedStepOutputUseIDs: [],
            startedAt: startedAt,
            updatedAt: startedAt,
            clearedStepID: clearedStepID
        )
    }

    /// The step the recipe page marks "You are here", as the web's does (`RecipeCookView.tsx`): the step this cook is on,
    /// once it has started with a check or a turn past the first step. Nil before then; a scale alone starts nothing.
    public var pageCurrentStepID: String? {
        let started = !checkedIngredientIDs.isEmpty || !checkedStepOutputUseIDs.isEmpty || activeStepIndex > 0
        guard started, stepIDs.indices.contains(activeStepIndex) else {
            return nil
        }
        return stepIDs[activeStepIndex]
    }

    /// This cook with the recipe page's scale and checks: a check or a scale on the page is the cook's own, as in cook
    /// mode. The step, the cook and what its checks started stay as they are; with nothing changed, so does the progress.
    public func applyingPageChecks(_ checks: RecipePageChecks, updatedAt: String) -> CookModeProgress {
        guard RecipePageChecks(cook: self) != checks else {
            return self
        }
        return copy(
            scaleFactor: checks.scaleFactor,
            checkedIngredientIDs: checkedIngredientIDs.filter(checks.checkedIngredientIDs.contains)
                + checks.checkedIngredientIDs.subtracting(checkedIngredientIDs).sorted(),
            checkedStepOutputUseIDs: checkedStepOutputUseIDs.filter(checks.checkedStepDependencyIDs.contains)
                + checks.checkedStepDependencyIDs.subtracting(checkedStepOutputUseIDs).sorted(),
            updatedAt: updatedAt
        )
    }

    /// This cook remembering that checks started, or found started, these steps' timers. When it was last changed stays
    /// as it was: remembering a start is not the cook changing their progress.
    public func rememberingAutoStarted(_ stepIDs: [String]) -> CookModeProgress {
        copy(autoStartedStepIDs: autoStartedStepIDs + stepIDs)
    }

    /// The part of this progress the server keeps. Completed steps stay on the device. A finished cook goes as the first
    /// step with nothing checked, which takes the recipe off Cooking now on the web, the cook's other devices and for
    /// agents.
    public var syncProgress: CookSyncProgress {
        guard !isFinished else {
            return startingOver(at: startedAt).syncProgress
        }
        return CookSyncProgress(
            activeStepIndex: activeStepIndex,
            activeStepID: currentStepID,
            scaleFactor: scaleFactor,
            checkedIngredientIDs: checkedIngredientIDs,
            checkedStepOutputIDs: checkedStepOutputUseIDs
        )
    }

    /// What the recipe as loaded allows the server to hold.
    public var syncBounds: CookSyncBounds {
        CookSyncBounds(
            stepIDs: stepIDs,
            ingredientIDs: Set(ingredientIDs),
            stepOutputIDs: Set(stepOutputUseIDs)
        )
    }

    /// This progress with the server's step, scale and checked ids. Completed steps are kept as they are. The step is
    /// found by its id in this recipe when it has one here, since the server's index is in the recipe as it holds it.
    /// A new cook starts here when this one was finished, or when the server's goes back to the first step with nothing
    /// checked: another device finished it, and what was done in that cook says nothing about the next. One whose checks
    /// all went was cleared there, and is cleared here too; if it also turned to another step, it has carried on since.
    /// The server can't tell a clear from the last check coming off, so `cleared` says which it was where that is known.
    public func applyingSyncProgress(_ progress: CookSyncProgress, updatedAt: String, cleared: Bool? = nil) -> CookModeProgress {
        let cook = isFinished ? startingOver(at: updatedAt) : self
        let applied = cook.copy(
            activeStepIndex: progress.activeStepID.flatMap { stepIDs.firstIndex(of: $0) } ?? progress.activeStepIndex,
            scaleFactor: progress.scaleFactor,
            checkedIngredientIDs: progress.checkedIngredientIDs,
            checkedStepOutputUseIDs: progress.checkedStepOutputIDs,
            updatedAt: updatedAt
        )
        if cook.syncProgress.holdsACook, !applied.syncProgress.holdsACook {
            return applied.startingOver(at: updatedAt)
        }
        let lostItsChecks = RecipePageChecks(cook: cook).hasProgress && !RecipePageChecks(cook: applied).hasProgress
        guard cleared ?? lostItsChecks else {
            return applied
        }
        return cleared == true || applied.activeStepIndex == cook.activeStepIndex
            ? applied.clearingProgress(at: updatedAt)
            : applied.startingFresh(onStep: applied.activeStepIndex, at: updatedAt)
    }

    public func snapshot() throws -> Data {
        try JSONEncoder().encode(self)
    }

    public static func restore(from snapshot: Data) throws -> CookModeProgress {
        let decoded = try JSONDecoder().decode(CookModeProgress.self, from: snapshot)
        let validCompleted = decoded.completedStepIDs.filter { decoded.stepIDs.contains($0) }
        let clampedIndex = min(max(decoded.activeStepIndex, 0), max(decoded.stepIDs.count - 1, 0))

        return CookModeProgress(
            recipeID: decoded.recipeID,
            stepIDs: decoded.stepIDs,
            activeStepIndex: clampedIndex,
            completedStepIDs: validCompleted,
            ingredientIDs: decoded.ingredientIDs,
            stepOutputUseIDs: decoded.stepOutputUseIDs,
            scaleFactor: decoded.scaleFactor,
            checkedIngredientIDs: decoded.checkedIngredientIDs,
            checkedStepOutputUseIDs: decoded.checkedStepOutputUseIDs,
            startedAt: decoded.startedAt,
            updatedAt: decoded.updatedAt,
            autoStartedStepIDs: decoded.autoStartedStepIDs,
            finishedAt: decoded.finishedAt,
            clearedStepID: decoded.clearedStepID
        )
    }

    public static func restore(from snapshot: Data, recipe: Recipe) throws -> CookModeProgress {
        let decoded = try JSONDecoder().decode(CookModeProgress.self, from: snapshot)
        let recipeStepIDs = recipe.cookModeStepIDs
        let activeStepIndex = decoded.currentStepID
            .flatMap { recipeStepIDs.firstIndex(of: $0) } ?? decoded.activeStepIndex
        return CookModeProgress(
            recipeID: recipe.id,
            stepIDs: recipeStepIDs,
            activeStepIndex: activeStepIndex,
            completedStepIDs: decoded.completedStepIDs,
            ingredientIDs: recipe.cookModeIngredientIDs,
            stepOutputUseIDs: recipe.cookModeStepOutputUseIDs,
            scaleFactor: decoded.scaleFactor,
            checkedIngredientIDs: decoded.checkedIngredientIDs,
            checkedStepOutputUseIDs: decoded.checkedStepOutputUseIDs,
            startedAt: decoded.startedAt,
            updatedAt: decoded.updatedAt,
            autoStartedStepIDs: decoded.autoStartedStepIDs,
            finishedAt: decoded.finishedAt,
            clearedStepID: decoded.clearedStepID
        )
    }

    private init(
        recipeID: String,
        stepIDs: [String],
        activeStepIndex: Int,
        completedStepIDs: [String],
        ingredientIDs: [String],
        stepOutputUseIDs: [String],
        scaleFactor: Double,
        checkedIngredientIDs: [String],
        checkedStepOutputUseIDs: [String],
        startedAt: String,
        updatedAt: String,
        autoStartedStepIDs: [String] = [],
        finishedAt: String? = nil,
        clearedStepID: String? = nil
    ) {
        let uniqueStepIDs = Self.uniquing(stepIDs)
        let uniqueIngredientIDs = Self.uniquing(ingredientIDs)
        let uniqueStepOutputUseIDs = Self.uniquing(stepOutputUseIDs)
        let uniqueCheckedIngredientIDs = Self.uniquing(checkedIngredientIDs)
        let uniqueCheckedStepOutputUseIDs = Self.uniquing(checkedStepOutputUseIDs)
        self.recipeID = recipeID
        self.stepIDs = uniqueStepIDs
        self.activeStepIndex = Self.clampedStepIndex(activeStepIndex, stepCount: uniqueStepIDs.count)
        self.completedStepIDs = Self.uniquing(completedStepIDs).filter { uniqueStepIDs.contains($0) }
        self.ingredientIDs = uniqueIngredientIDs
        self.stepOutputUseIDs = uniqueStepOutputUseIDs
        self.scaleFactor = Self.normalizedScaleFactor(scaleFactor)
        self.checkedIngredientIDs = uniqueIngredientIDs.isEmpty
            ? uniqueCheckedIngredientIDs
            : uniqueCheckedIngredientIDs.filter { uniqueIngredientIDs.contains($0) }
        self.checkedStepOutputUseIDs = uniqueStepOutputUseIDs.isEmpty
            ? uniqueCheckedStepOutputUseIDs
            : uniqueCheckedStepOutputUseIDs.filter { uniqueStepOutputUseIDs.contains($0) }
        self.startedAt = startedAt
        self.updatedAt = updatedAt
        self.autoStartedStepIDs = Self.uniquing(autoStartedStepIDs).filter { uniqueStepIDs.contains($0) }
        self.finishedAt = finishedAt
        let hasMarks = !self.completedStepIDs.isEmpty || !self.checkedIngredientIDs.isEmpty || !self.checkedStepOutputUseIDs.isEmpty
        let isOnClearedStep = uniqueStepIDs.indices.contains(self.activeStepIndex) && uniqueStepIDs[self.activeStepIndex] == clearedStepID
        self.clearedStepID = isOnClearedStep && !hasMarks ? clearedStepID : nil
    }

    private func copy(
        activeStepIndex: Int? = nil,
        completedStepIDs: [String]? = nil,
        scaleFactor: Double? = nil,
        checkedIngredientIDs: [String]? = nil,
        checkedStepOutputUseIDs: [String]? = nil,
        updatedAt: String? = nil,
        autoStartedStepIDs: [String]? = nil,
        finishedAt: String?? = nil
    ) -> CookModeProgress {
        CookModeProgress(
            recipeID: recipeID,
            stepIDs: stepIDs,
            activeStepIndex: activeStepIndex ?? self.activeStepIndex,
            completedStepIDs: completedStepIDs ?? self.completedStepIDs,
            ingredientIDs: ingredientIDs,
            stepOutputUseIDs: stepOutputUseIDs,
            scaleFactor: scaleFactor ?? self.scaleFactor,
            checkedIngredientIDs: checkedIngredientIDs ?? self.checkedIngredientIDs,
            checkedStepOutputUseIDs: checkedStepOutputUseIDs ?? self.checkedStepOutputUseIDs,
            startedAt: startedAt,
            updatedAt: updatedAt ?? self.updatedAt,
            autoStartedStepIDs: autoStartedStepIDs ?? self.autoStartedStepIDs,
            finishedAt: finishedAt ?? self.finishedAt,
            clearedStepID: clearedStepID
        )
    }

    static func normalizedScaleFactor(_ value: Double) -> Double {
        guard value.isFinite else {
            return 1
        }

        let clamped = min(max(value, 0.25), 50)
        return (clamped * 100).rounded() / 100
    }

    private static func clampedStepIndex(_ index: Int, stepCount: Int) -> Int {
        min(max(index, 0), max(stepCount - 1, 0))
    }

    private static func settingMembership(id: String, included: Bool, in ids: [String]) -> [String] {
        var nextIDs = ids.filter { $0 != id }
        if included {
            nextIDs.append(id)
        }
        return nextIDs
    }

    private static func uniquing(_ ids: [String]) -> [String] {
        var seen = Set<String>()
        return ids.filter { seen.insert($0).inserted }
    }
}

private extension KeyedDecodingContainer where Key == CookModeProgress.CodingKeys {
    func decodeLossyDouble(forKey key: Key) -> Double? {
        if let value = try? decodeIfPresent(Double.self, forKey: key) {
            return value
        }
        if let value = try? decodeIfPresent(String.self, forKey: key) {
            return Double(value)
        }
        return nil
    }
}

private extension Recipe {
    var cookModeStepIDs: [String] {
        steps.map(\.id)
    }

    var cookModeIngredientIDs: [String] {
        steps.flatMap { $0.ingredients.map(\.id) }
    }

    var cookModeStepOutputUseIDs: [String] {
        steps.flatMap { $0.usingSteps.map(\.id) }
    }
}
