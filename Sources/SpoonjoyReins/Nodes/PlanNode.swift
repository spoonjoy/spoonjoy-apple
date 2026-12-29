import Foundation
import OuroReins
import SpoonjoyCore

struct PlanDayInput: ReinsInput { let day: String }
struct PlannedMealID: ReinsInput { let id: String }
struct PlanRecipeInput: ReinsInput { let recipe: String; let day: String; let meal: String }
struct PlanNoteInput: ReinsInput { let title: String; let note: String; let day: String; let meal: String }
struct MoveMealInput: ReinsInput { let day: String; let meal: String }

extension SpoonjoyReinsShell {
    var today: MealPlanDay { MealPlanDay(fixtures.now(), in: .current) }

    /// The Plan page (`MealPlanView`): the week, its meals and the button that shops for them.
    func planNode(_ showing: MealPlanDay?) -> ReinsNode {
        let week = content.mealPlanWeek(showing: showing, today: today, locale: Locale(identifier: "en_US"))
        let meals = week.schedule.flatMap(\.meals)
        func among(_ meals: [MealPlanWeek.Meal]) -> ReinsSchema {
            .object(properties: ["id": .oneOf(meals.map(\.id))], required: ["id"])
        }
        var actions = [
            ReinsAction("previousWeek", "Previous week") { [unowned self] in self.navigate(to: week.previousWeek) },
            ReinsAction("nextWeek", "Next week") { [unowned self] in self.navigate(to: week.nextWeek) },
            ReinsAction("planMeal", "Plan a meal for a day", input: PlanDayInput.self) { [unowned self] input in
                self.sheet = MealPlanDay(input.day).map(SpoonjoyReinsSheet.planMeal)
            }.narrowed(.object(properties: ["day": .oneOf(week.schedule.map(\.id))], required: ["day"])),
        ]
        if !week.isThisWeek {
            actions.append(ReinsAction("thisWeek", "This week") { [unowned self] in self.navigate(to: .plan(week: nil)) })
        }
        let recipes = meals.filter { $0.openRecipeID != nil }
        if !recipes.isEmpty {
            actions.append(ReinsAction("openMeal", "Open a planned recipe", input: PlannedMealID.self) { [unowned self] input in
                guard let meal = recipes.first(where: { $0.id == input.id }), let id = meal.openRecipeID else { return }
                self.page.plannedServings = PlannedServings(recipeID: id, scaleFactor: meal.entry.scaleFactor)
                self.openRecipe(id)
                self.usePlannedServings(for: id)
            }.narrowed(among(recipes)))
        }
        let movable = meals.filter { !$0.isRefused }
        if !movable.isEmpty {
            actions.append(ReinsAction("moveMeal", "Move a meal", input: PlannedMealID.self) { [unowned self] in
                self.sheet = .moveMeal($0.id)
            }.narrowed(among(movable)))
        }
        if !meals.isEmpty {
            actions.append(ReinsAction("removeMeal", "Remove a meal from the plan", input: PlannedMealID.self) { [unowned self] in
                try await self.store.removeFromMealPlan(entryID: $0.id, clientMutationID: self.planID("remove"))
            }.narrowed(among(meals)))
        }
        switch week.shopping {
        case .offer(let days, _):
            actions.append(ReinsAction("shop", week.shopping.label ?? "") { [unowned self] in
                try await self.queue(.planShop(for: days, clientMutationID: self.planID("shop"), createdAt: self.timestamp()))
            })
        case .queued, .done:
            actions.append(ReinsAction("openList", "Open the list") { [unowned self] in self.navigate(to: .shoppingList) })
        case .nothing:
            break
        }
        return ReinsNode("plan", state: [
            "title": .string(week.title),
            "read": .bool(week.isRead),
            "shopping": week.shopping.label.map(ReinsValue.string) ?? .null,
            "refusals": .array(week.refusals.map { .string($0.message) }),
            "days": .array(week.schedule.map { day in
                ["day": .string(day.id), "heading": .string(day.heading), "today": .bool(day.isToday), "meals": .array(day.meals.map(Self.meal))]
            }),
            "x-unmodelled": "the days gone by folding away, and the wide page's two columns",
        ], actions: actions)
    }

    private static func meal(_ meal: MealPlanWeek.Meal) -> ReinsValue {
        [
            "id": .string(meal.id),
            "meal": .string(meal.entry.mealType.name),
            "title": .string(meal.title),
            "amount": meal.amount.map(ReinsValue.string) ?? .null,
            "onList": .string(String(describing: meal.onList)),
            "problem": meal.problem.map(ReinsValue.string) ?? .null,
        ]
    }

    /// `MealPlanAddSheet`: one of the cook's recipes, or a note.
    func planMealNode(_ day: MealPlanDay) -> ReinsNode {
        let recipes = MealPlanRecipeChoice.matching("", in: content.recipesToPlan)
        var actions = [
            ReinsAction("close", "Close") { [unowned self] in self.sheet = nil },
            ReinsAction("planNote", "Plan a note", input: PlanNoteInput.self) { [unowned self] input in
                var draft = MealPlanDraft(.note, on: MealPlanDay(input.day) ?? day)
                (draft.title, draft.note) = (input.title, input.note)
                try await self.plan(draft, input.meal)
            }.narrowed(.object(properties: ["title": .string, "note": .string, "day": .string, "meal": Self.mealTypes], required: ["title", "note", "day", "meal"])),
        ]
        if !recipes.isEmpty {
            actions.append(ReinsAction("planRecipe", "Plan a recipe", input: PlanRecipeInput.self) { [unowned self] input in
                guard let recipe = recipes.first(where: { $0.id == input.recipe }) else { return }
                try await self.plan(MealPlanDraft(.recipe(recipe), on: MealPlanDay(input.day) ?? day), input.meal)
            }.narrowed(.object(properties: ["recipe": .oneOf(recipes.map(\.id)), "day": .string, "meal": Self.mealTypes], required: ["recipe", "day", "meal"])))
        }
        return ReinsNode("planMeal", state: [
            "day": .string(day.text),
            "recipes": .array(recipes.map { ["id": .string($0.id), "title": .string($0.title)] }),
            "x-unmodelled": "the sheet's search field and serves stepper",
        ], actions: actions)
    }

    /// `MealPlanMoveSheet`.
    func moveMealNode(_ id: String) -> ReinsNode {
        ReinsNode("moveMeal", state: ["id": .string(id)], actions: [
            ReinsAction("close", "Close") { [unowned self] in self.sheet = nil },
            ReinsAction("move", "Move the meal", input: MoveMealInput.self) { [unowned self] input in
                guard let day = MealPlanDay(input.day), let mealType = MealType(rawValue: input.meal) else { return }
                try await self.queue(.planMoveEntry(id: id, to: day, mealType, clientMutationID: self.planID("move"), createdAt: self.timestamp()))
                self.sheet = nil
            }.narrowed(.object(properties: ["day": .string, "meal": Self.mealTypes], required: ["day", "meal"])),
        ])
    }

    private static var mealTypes: ReinsSchema { .oneOf(MealType.allCases.map(\.rawValue)) }

    private func plan(_ draft: MealPlanDraft, _ meal: String) async throws {
        var draft = draft
        draft.mealType = MealType(rawValue: meal) ?? .dinner
        guard draft.canPlan else { return }
        try await queue(draft.mutation(clientMutationID: planID("add"), createdAt: timestamp()))
        sheet = nil
    }

    private func queue(_ mutation: NativeQueuedMutation) async throws {
        _ = try await store.queueMutations([mutation])
    }

    private func planID(_ change: String) -> String {
        "plan-\(change)-\(UUID().uuidString.lowercased())"
    }
}
