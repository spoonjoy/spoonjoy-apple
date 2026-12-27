import Foundation
import Testing
@testable import SpoonjoyCore

@Suite("Recipe page progress")
struct RecipePageProgressTests {
    static func withStore(_ body: (RecipePageProgressStore, UserDefaults) throws -> Void) throws {
        let suite = "spoonjoy-recipe-page-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        try body(RecipePageProgressStore(defaults: defaults), defaults)
    }

    @Test("a recipe with nothing saved has no page scale")
    func nothingSaved() throws {
        try Self.withStore { store, _ in
            #expect(store.snapshot(recipeID: "r1") == nil)
            #expect(store.scaleFactor(recipeID: "r1") == nil)
        }
    }

    @Test("the page's saved progress reads back, under the key the page has always used")
    func roundTrip() throws {
        try Self.withStore { store, defaults in
            let snapshot = RecipePageProgressSnapshot(scaleFactor: 2, checkedIngredientIDs: ["a"], checkedStepDependencyIDs: ["d"], updatedAt: "t1")
            store.save(snapshot, recipeID: "r1")
            #expect(defaults.data(forKey: "spoonjoy-cook-progress:r1") != nil)
            #expect(store.snapshot(recipeID: "r1") == snapshot)
            #expect(store.scaleFactor(recipeID: "r1") == 2)
        }
    }

    @Test("progress saved by the page before this change still reads")
    func readsTheExistingFormat() throws {
        try Self.withStore { store, defaults in
            let json = #"{"version":1,"scaleFactor":1.5,"checkedIngredientIDs":["a"],"checkedStepDependencyIDs":[],"updatedAt":"t0"}"#
            defaults.set(Data(json.utf8), forKey: RecipePageProgressStore.key(recipeID: "r1"))
            #expect(store.scaleFactor(recipeID: "r1") == 1.5)
        }
    }

    @Test("another version or unreadable data is ignored")
    func ignoresUnknownData() throws {
        try Self.withStore { store, defaults in
            let json = #"{"version":2,"scaleFactor":3,"checkedIngredientIDs":[],"checkedStepDependencyIDs":[],"updatedAt":"t0"}"#
            defaults.set(Data(json.utf8), forKey: RecipePageProgressStore.key(recipeID: "r1"))
            defaults.set(Data("nope".utf8), forKey: RecipePageProgressStore.key(recipeID: "r2"))
            #expect(store.snapshot(recipeID: "r1") == nil)
            #expect(store.snapshot(recipeID: "r2") == nil)
        }
    }

    @Test("a scale set in cook mode keeps the page's checks")
    func settingTheScaleKeepsChecks() throws {
        try Self.withStore { store, _ in
            store.save(RecipePageProgressSnapshot(scaleFactor: 1, checkedIngredientIDs: ["a"], checkedStepDependencyIDs: ["d"], updatedAt: "t1"), recipeID: "r1")
            store.setScaleFactor(3, recipeID: "r1", updatedAt: "t2")
            #expect(store.snapshot(recipeID: "r1") == RecipePageProgressSnapshot(scaleFactor: 3, checkedIngredientIDs: ["a"], checkedStepDependencyIDs: ["d"], updatedAt: "t2"))
            store.setScaleFactor(0.5, recipeID: "fresh", updatedAt: "t3")
            #expect(store.snapshot(recipeID: "fresh") == RecipePageProgressSnapshot(scaleFactor: 0.5, checkedIngredientIDs: [], checkedStepDependencyIDs: [], updatedAt: "t3"))
        }
    }

    @Test("a scale set in cook mode tells the recipe page underneath")
    func settingTheScaleNotifiesThePage() throws {
        try Self.withStore { store, _ in
            let recipeID = "notify-\(UUID().uuidString)"
            let heard = HeardIDs()
            let observer = NotificationCenter.default.addObserver(forName: RecipePageProgressStore.scaleDidChange, object: nil, queue: nil) { note in
                if let id = note.object as? String, id == recipeID {
                    heard.append(id)
                }
            }
            defer { NotificationCenter.default.removeObserver(observer) }
            store.setScaleFactor(2, recipeID: recipeID, updatedAt: "t1")
            #expect(heard.ids == [recipeID])
        }
    }

    @Test("scales are clamped and rounded like the page's picker")
    func normalizesScale() {
        #expect(RecipePageProgressSnapshot.normalizedScaleFactor(.nan) == 1)
        #expect(RecipePageProgressSnapshot.normalizedScaleFactor(0.1) == 0.25)
        #expect(RecipePageProgressSnapshot.normalizedScaleFactor(99) == 50)
        #expect(RecipePageProgressSnapshot.normalizedScaleFactor(1.234) == 1.23)
        #expect(RecipePageProgressSnapshot(scaleFactor: 0.1, checkedIngredientIDs: [], checkedStepDependencyIDs: [], updatedAt: "t").scaleFactor == 0.25)
    }

    @Test("cook mode opens at the page's scale, and is unchanged when the page has none or the same")
    func cookModeOpensAtThePageScale() {
        let progress = CookModeProgress(recipeID: "r1", stepIDs: ["s1"], startedAt: "t0")
        #expect(progress.openingAtRecipePageScale(nil, updatedAt: "t1") == progress)
        #expect(progress.openingAtRecipePageScale(1, updatedAt: "t1") == progress)
        let scaled = progress.openingAtRecipePageScale(2, updatedAt: "t1")
        #expect(scaled.scaleFactor == 2)
        #expect(scaled.updatedAt == "t1")
    }
}

private final class HeardIDs: @unchecked Sendable {
    private let lock = NSLock()
    private var values: [String] = []

    var ids: [String] {
        lock.lock()
        defer { lock.unlock() }
        return values
    }

    func append(_ id: String) {
        lock.lock()
        defer { lock.unlock() }
        values.append(id)
    }

    // MARK: One set of checks for a cook, shared with cook mode

    static let pageRecipe = CookSessionSnapshotTests.recipe(steps: [
        RecipeStep(id: "s1", stepNum: 1, stepTitle: "Chop", description: "Chop.", duration: nil,
                   ingredients: [RecipeIngredient(id: "i1", name: "Onion", quantity: 1, unit: nil)]),
        RecipeStep(id: "s2", stepNum: 2, stepTitle: "Simmer", description: "Simmer.", duration: 10,
                   ingredients: [RecipeIngredient(id: "i2", name: "Stock", quantity: 1, unit: "l"), RecipeIngredient(id: "i3", name: "Salt", quantity: 1, unit: nil)],
                   usingSteps: [RecipeStepOutputUse(id: "u1", inputStepNum: 2, outputStepNum: 1, outputOfStep: RecipeStepOutputReference(stepNum: 1, stepTitle: "Chop"))]),
    ])

    @Test("the page reads a cook's scale, checked ingredients and checked step outputs")
    func pageReadsTheCook() throws {
        let cook = try CookModeProgress.starting(recipe: Self.pageRecipe, startedAt: "t0")
            .togglingIngredient(id: "i2", checked: true, updatedAt: "t1")
            .togglingStepOutputUse(id: "u1", checked: true, updatedAt: "t1")
            .settingScaleFactor(2, updatedAt: "t1")
        #expect(RecipePageChecks(cook: cook) == RecipePageChecks(scaleFactor: 2, checkedIngredientIDs: ["i2"], checkedStepDependencyIDs: ["u1"]))
    }

    @Test("the page's checks and scale become the cook's, and nothing else about the cook changes")
    func pageWritesTheCook() throws {
        let cook = try CookModeProgress.starting(recipe: Self.pageRecipe, startedAt: "t0")
            .selectingStep(id: "s2", updatedAt: "t0")
            .togglingIngredient(id: "i3", checked: true, updatedAt: "t0")
            .rememberingAutoStarted(["s2"])
        let checks = RecipePageChecks(scaleFactor: 1.5, checkedIngredientIDs: ["i3", "i2", "i1"], checkedStepDependencyIDs: ["u1"])
        let next = cook.applyingPageChecks(checks, updatedAt: "t1")
        #expect(next.checkedIngredientIDs == ["i3", "i1", "i2"], "a check already made keeps its place; new ones follow")
        #expect(next.checkedStepOutputUseIDs == ["u1"])
        #expect(next.scaleFactor == 1.5)
        #expect(next.updatedAt == "t1")
        #expect(next.startedAt == "t0" && next.activeStepIndex == 1 && next.autoStartedStepIDs == ["s2"])
        #expect(cook.applyingPageChecks(RecipePageChecks(cook: cook), updatedAt: "t2") == cook, "no change leaves the cook as it was")
        let unchecked = next.applyingPageChecks(RecipePageChecks(scaleFactor: 1.5, checkedIngredientIDs: ["i1"], checkedStepDependencyIDs: []), updatedAt: "t3")
        #expect(unchecked.checkedIngredientIDs == ["i1"] && unchecked.checkedStepOutputUseIDs.isEmpty)
    }

    @Test("Clear progress takes every check, done step and started timer off, and keeps the scale and the step")
    func clearingKeepsScaleAndStep() throws {
        let cook = try CookModeProgress.starting(recipe: Self.pageRecipe, startedAt: "t0")
            .settingScaleFactor(2, updatedAt: "t1")
            .markingStepCompleted("s1", updatedAt: "t1")
            .selectingStep(id: "s2", updatedAt: "t1")
            .togglingIngredient(id: "i2", checked: true, updatedAt: "t1")
            .togglingStepOutputUse(id: "u1", checked: true, updatedAt: "t1")
            .rememberingAutoStarted(["s2"])
        let cleared = cook.clearingProgress(at: "t2")
        #expect(cleared.scaleFactor == 2 && cleared.currentStepID == "s2")
        #expect(cleared.checkedIngredientIDs.isEmpty && cleared.checkedStepOutputUseIDs.isEmpty && cleared.completedStepIDs.isEmpty)
        #expect(cleared.autoStartedStepIDs.isEmpty, "checks can start each step's timer once again")
        #expect(cleared.startedAt == "t2", "a timer waiting on the old checks belongs to the old cook")
        #expect(!RecipePageChecks(cook: cleared).hasProgress)
    }

    @Test("a cook saved before the recipe changed is read against the recipe as it is now; with none saved, a new cook")
    func currentCook() throws {
        let fresh = CookModeProgress.current(for: Self.pageRecipe, saved: nil, startedAt: "t9")
        #expect(fresh == .starting(recipe: Self.pageRecipe, startedAt: "t9"))

        let older = CookSessionSnapshotTests.recipe(steps: [Self.pageRecipe.steps[0]])
        let saved = try CookModeProgress.starting(recipe: older, startedAt: "t0")
            .togglingIngredient(id: "i1", checked: true, updatedAt: "t1")
            .rememberingAutoStarted(["s1"])
        let current = CookModeProgress.current(for: Self.pageRecipe, saved: saved, startedAt: "t9")
        #expect(current.ingredientIDs == ["i1", "i2", "i3"], "the recipe's new ingredients can be checked")
        #expect(current.checkedIngredientIDs == ["i1"] && current.startedAt == "t0" && current.autoStartedStepIDs == ["s1"])

        let noSteps = CookSessionSnapshotTests.recipe(steps: [])
        #expect(CookModeProgress.current(for: noSteps, saved: saved, startedAt: "t9") == saved)
    }
}

