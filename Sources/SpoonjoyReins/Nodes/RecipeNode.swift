import Foundation
import OuroReins
import SpoonjoyCore

struct IngredientID: ReinsInput { let id: String }
struct TimerStep: ReinsInput { let step: String }
struct HeldChangeChoice: ReinsInput { let choice: String }

extension SpoonjoyReinsShell {
    /// Where the recipe page kept its scale and checks on this device before they became the cook's own
    /// (`CookModeProgress`). Nothing writes it now; journeys read it to show no chef's checks are left there.
    var recipePageProgress: RecipePageProgressStore {
        if let store = fixtures.recipePageProgress {
            return store
        }
        let url = kitchenDirectory?.appendingPathComponent("native-recipe-page-progress.json")
        func load() -> [String: Data] {
            guard let url, let data = try? Data(contentsOf: url) else { return [:] }
            return (try? JSONDecoder().decode([String: Data].self, from: data)) ?? [:]
        }
        return RecipePageProgressStore(read: { load()[$0] }, write: { data, key in
            guard let url else { return }
            var all = load()
            all[key] = data
            try? JSONEncoder().encode(all).write(to: url, options: .atomic)
        })
    }

    func recipeNode(_ recipe: Recipe) -> ReinsNode {
        // RecipeDetailView shows ModerationHiddenView in place of a reported recipe or a blocked chef's.
        if let hidden = moderation.ledger.hiddenNotice(recipeID: recipe.id, chefID: recipe.chef.id, chefUsername: recipe.chef.username) {
            return moderationHiddenNode(hidden)
        }
        let model = RecipeDetailViewModel(recipe: recipe)
        let screen = recipeDetailScreenViewModel(for: recipe)
        let progress = RecipePageChecks(cook: pageCook(recipe))
        let timers = cook.timers(recipe: recipe)
        let parts = recipeLayoutParts(recipe, scaleFactor: progress.scaleFactor)
        // With the steps' amounts off, the page has no rows to check and nothing to clear.
        let checkSections = parts.stepAmounts ? screen.stepSections : []
        let canClear = parts.stepAmounts && progress.hasProgress
        let serves = RecipeServes(servings: recipe.servings)
        let held = content.recipeEditorConflict(for: recipe.id)

        var state: [String: ReinsValue] = [
            "id": .string(model.id),
            "title": .string(model.title),
            "servings": recipe.servings.map(ReinsValue.string) ?? .null,
            "steps": .array(model.stepSections.map { section in
                [
                    "number": .number(Double(section.stepNumber)),
                    "title": section.step.stepTitle.map(ReinsValue.string) ?? .null,
                    "ingredients": .array(parts.stepAmounts ? section.step.ingredients.map { .string($0.name) } : []),
                ]
            }),
            // The meta row's Serves control and the amounts it scales (`RecipeServesPopover`, `RecipeStepChecklistRow`).
            "serves": .string(serves.label(scale: progress.scaleFactor)),
            "scale": .number(progress.scaleFactor),
            "units": unitsState,
            "recipeLayout": recipeLayoutState(parts),
            "ingredientRows": .array(checkSections.flatMap { section in
                CheckedIngredientOrder.ordered(section.ingredients, checkedIDs: progress.checkedIngredientIDs).map { row in
                    [
                        "id": .string(row.id),
                        "step": .number(Double(section.stepNumber)),
                        "name": .string(row.name),
                        "amount": .string(row.quantityText(scaleFactor: progress.scaleFactor, unitSystem: unitSystem)),
                        "value": .string(progress.checkedIngredientIDs.contains(row.id) ? "used" : "not used"),
                    ]
                }
            }),
            "status": remindersStatus(for: recipe),
            "canEdit": .bool(screen.ownerTools.editRoute != nil),
            "organizers": (screen.ownerTools.editRoute == nil ? nil : content.organizers?.line(on: recipe.id)).map(ReinsValue.string) ?? .null,
            "heldChange": held.map { held in
                [
                    "title": .string(NativeRecipeEditConflict.heldChangeTitle(held.recipeEdit)),
                    "message": .string(NativeRecipeEditConflict.heldChangeMessage(held.recipeEdit, serverMessage: held.message)),
                    "fields": .array((held.recipeEdit?.fields ?? []).map { field in
                        [
                            "field": .string(field.field.rawValue),
                            "mine": field.mine.map(ReinsValue.string) ?? .null,
                            "theirs": field.theirs.map(ReinsValue.string) ?? .null,
                        ]
                    }),
                    "choices": held.recipeEdit == nil ? ["Retry", "Discard Change"] : ["Keep My Edit", "Use Saved Version"],
                ]
            } ?? .null,
        ]
        // Each step's ingredients in the order the page draws them (`CheckedIngredientOrder`): checked ones sunk to the
        // bottom of their step. Clear progress has its room kept in the Steps heading and shows only with something to clear.
        state["checklist"] = .array(checkSections.map { section in
            .array(CheckedIngredientOrder.ordered(section.ingredients, checkedIDs: progress.checkedIngredientIDs).map {
                ["id": .string($0.id), "name": .string($0.name), "checked": .bool(progress.checkedIngredientIDs.contains($0.id))]
            })
        })
        state["clearProgress"] = .bool(canClear)
        // The step RecipeDetailView marks "You are here" (its number), as the web's recipe page marks the step the cook is
        // on once they have started (`CookModeProgress.pageCurrentStepID`).
        let currentStepID = pageCook(recipe).pageCurrentStepID
        state["currentStep"] = screen.stepSections.first { $0.id == currentStepID }.map { ReinsValue.number(Double($0.stepNumber)) } ?? .null
        // The page's running timers (`RecipePageTimerTray`), soonest first, each with a Cancel.
        state["timers"] = .array(timers.compactMap { timer -> ReinsValue? in
            guard let step = cook.step(of: timer, in: recipe) else {
                return nil
            }
            return ["step": .string(step.id), "label": .string(timer.label)]
        })
        let inSaved = content.inSaved(recipe)
        state["inSaved"] = inSaved.map(ReinsValue.bool) ?? .null
        state["x-unmodelled"] = "the Serves popover's open and closed states, cook log, cookbooks and shopping actions"

        state["offers"] = .array(screen.actions.availableActionIDs.map { .string($0.rawValue) })
        state["signInLine"] = isGuest ? .string(GuestCopy.signInLine) : .null

        let ingredientIDs = checkSections.flatMap { $0.ingredients.map(\.id) }
        var actions = [
            ReinsAction("startCooking", "Start cooking") { [unowned self] in self.startCooking(recipe.id) },
        ]
        if serves.canIncrement(progress.scaleFactor) {
            actions.append(ReinsAction("incrementServes", "Serve one more") { [unowned self] in
                self.editRecipePage(recipe) { $0.scaleFactor = serves.steppedUp($0.scaleFactor) }
            })
        }
        if serves.canDecrement(progress.scaleFactor) {
            actions.append(ReinsAction("decrementServes", "Serve one fewer") { [unowned self] in
                self.editRecipePage(recipe) { $0.scaleFactor = serves.steppedDown($0.scaleFactor) }
            })
        }
        if let planned = page.plannedServings, planned.recipeID == recipe.id, planned.scaleFactor != progress.scaleFactor {
            actions.append(ReinsAction("usePlannedServings", "Switch to the plan: \(serves.label(scale: planned.scaleFactor).lowercased())") { [unowned self] in
                self.page.plannedServings = nil
                self.editRecipePage(recipe) { $0.scaleFactor = planned.scaleFactor }
            })
        }
        actions.append(pickUnitsAction("pickUnits", "Pick the units amounts are written in, under Serves"))
        actions += recipeLayoutActions(parts)
        if !ingredientIDs.isEmpty {
            actions.append(ReinsAction("toggleIngredient", "Check or uncheck an ingredient", input: IngredientID.self) { [unowned self] input in
                self.editRecipePage(recipe) { $0.toggleIngredient(input.id) }
            }.narrowed(.object(properties: ["id": .oneOf(ingredientIDs)], required: ["id"])))
        }
        if canClear {
            actions.append(ReinsAction("clearProgress", "Clear progress") { [unowned self] in
                let cook = self.pageCook(recipe)
                self.cook.pageChanged(recipe, from: cook, to: cook.clearingProgress(at: self.timestamp()))
            })
        }
        let timedSteps = timers.compactMap { cook.step(of: $0, in: recipe) }
        if !timedSteps.isEmpty {
            actions.append(ReinsAction("cancelTimer", "Cancel a running timer", input: TimerStep.self) { [unowned self] input in
                guard let step = timedSteps.first(where: { $0.id == input.step }) else { return }
                try self.cook.cancelTimer(recipe: recipe, step: step)
            }.narrowed(.object(properties: ["step": .oneOf(timedSteps.map(\.id))], required: ["step"])))
        }
        if isGuest {
            actions.append(ReinsAction("signIn", GuestCopy.signInLine) { [unowned self] in self.guestPages.open(.kitchen) })
        }
        if let inSaved {
            actions.append(ReinsAction("setInSaved", inSaved ? "Take the recipe out of Saved" : "Keep the recipe in Saved") { [unowned self] in
                try await self.setInSaved(!inSaved, recipe: recipe, context: screen.actionContext)
            })
        }
        if let editRoute = screen.ownerTools.editRoute {
            actions.append(ReinsAction("edit", "Edit the recipe") { [unowned self] in self.navigate(to: editRoute) })
            if let organizers = content.organizers {
                actions.append(ReinsAction("organize", "Organize: set this recipe's tags, categories and tools") { [unowned self] in
                    self.sheet = .organize(RecipeOrganizeForm(recipeID: recipe.id, organizers: organizers))
                })
            }
        }
        if let held, held.recipeEdit != nil {
            // `HeldChangeBanner`'s Keep My Edit and Use Saved Version, through the shell's `resolveRecipeEditConflict`.
            actions.append(ReinsAction("resolveHeldChange", "Keep my edit, or use the version saved elsewhere", input: HeldChangeChoice.self) { [unowned self] input in
                try await self.store.resolveRecipeEditConflict(clientMutationID: held.localClientMutationID, keeping: input.choice == "mine" ? .mine : .theirs)
            }.narrowed(.object(properties: ["choice": .oneOf(["mine", "theirs"])], required: ["choice"])))
        }
        if let held, held.recipeEdit == nil {
            // `HeldChangeBanner`'s Discard Change on a change that isn't a recipe edit.
            actions.append(ReinsAction("discardHeldChange", "Discard Change") { [unowned self] in
                try await self.store.discardQueuedMutation(clientMutationID: held.localClientMutationID)
            })
        }
        actions += remindersActions(for: recipe) + moderationActions(for: recipe)
        return ReinsNode("recipe", state: .object(state), actions: actions, child: remindersListPicker(for: recipe.id))
    }

    /// The Save sheet's Saved row, sent as `PlatformNavigationView.perform` sends it.
    private func setInSaved(_ keep: Bool, recipe: Recipe, context: RecipeDetailContext) async throws {
        let now = timestamp()
        let plan = try RecipeActionsViewModel(
            recipe: recipe,
            context: context,
            connectivity: store.offlineIndicatorState.display == .offline ? .offline : .online,
            now: { now }
        ).plan(.setInSaved(keep, clientMutationID: "saved-\(UUID().uuidString.lowercased())"))
        try await RecipeEditorPlanRunner.perform(
            RecipeEditorMutationPlan(
                remoteRequestBuilder: plan.remoteRequestBuilder,
                queuedMutation: plan.queuedMutation,
                offlineFallbackMutation: plan.offlineFallbackMutation
            ),
            queuedMutations: content.queuedMutations,
            queueMutation: { try await self.store.queueMutation($0) },
            queueMutations: { try await self.store.queueMutations($0, drainImmediately: $1) },
            execute: { try await self.store.executeRecipeEditorRequest($0, making: plan.offlineFallbackMutation) }
        )
    }

    /// `PlatformNavigationView.recipeDetailScreenViewModel(for:)`.
    func recipeDetailScreenViewModel(for recipe: Recipe) -> RecipeDetailScreenViewModel {
        RecipeDetailScreenViewModel(
            result: RecipeCatalogDetailResult(recipe: recipe, source: content.recipeCatalog.source),
            context: RecipeDetailContext(
                currentChefID: content.sessionAccountID,
                availableCookbooks: content.cookbooks.map { RecipeCookbookSaveOption(id: $0.id, title: $0.title) },
                savedInCookbookIDs: Set(recipe.cookbooks.map(\.id)),
                hasIngredientsInShoppingList: false,
                now: fixtures.now(),
                isGuest: isGuest
            )
        )
    }

    /// `RecipeDetailView`'s cook: the progress the page and cook mode share, read against the recipe as it is now.
    private func pageCook(_ recipe: Recipe) -> CookModeProgress {
        CookModeProgress.current(for: recipe, saved: savedCook(recipe.id), startedAt: timestamp())
    }

    /// `RecipeDetailView.usePlannedServings()`.
    func usePlannedServings(for id: String) {
        guard let planned = page.plannedServings, let recipe = content.recipe(id: id) else { return }
        switch planned.use(in: pageCook(recipe)) {
        case .apply:
            page.plannedServings = nil
            editRecipePage(recipe) { $0.scaleFactor = planned.scaleFactor }
        case .offer: break
        case .nothing: page.plannedServings = nil
        }
    }

    /// `RecipeDetailView`'s checks and scale: the cook's own, as in cook mode, so a check that completes a timed step
    /// starts its timer after the pause (`SpoonjoyReinsCook.pageChanged`).
    private func editRecipePage(_ recipe: Recipe, _ change: (inout RecipePageChecks) -> Void) {
        let previous = pageCook(recipe)
        var checks = RecipePageChecks(cook: previous)
        change(&checks)
        let next = previous.applyingPageChecks(checks, updatedAt: timestamp())
        guard next != previous else { return }
        cook.pageChanged(recipe, from: previous, to: next)
    }
}
