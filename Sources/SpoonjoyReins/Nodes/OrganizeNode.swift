import Foundation
import OuroReins
import SpoonjoyCore

struct OrganizerChoice: ReinsInput {
    let kind: String
    let name: String
}

extension SpoonjoyReinsShell {
    private static let kindSchema = ReinsSchema.oneOf(OrganizerKind.allCases.map(\.rawValue))

    /// `OrganizeRecipeSheet`: a checkbox a name, a field a kind, Save and Cancel.
    func organizeNode(_ form: RecipeOrganizeForm) -> ReinsNode {
        func edit(_ change: (inout RecipeOrganizeForm) -> Void) {
            var next = form
            change(&next)
            sheet = .organize(next)
        }
        var actions = [
            ReinsAction("type", "Type into Add a tag, Add a category or Add a tool; commas between names", input: OrganizerChoice.self) { input in
                guard let kind = OrganizerKind(rawValue: input.kind) else { return }
                edit { $0.typed[kind] = input.name }
            }.narrowed(.object(properties: ["kind": Self.kindSchema, "name": .string], required: ["kind", "name"])),
            ReinsAction("cancel", "Cancel") { [unowned self] in self.sheet = nil },
        ]
        let choices = OrganizerKind.allCases.flatMap { form.choices[$0] ?? [] }
        if !choices.isEmpty {
            actions.append(ReinsAction("toggle", "Check or uncheck a name", input: OrganizerChoice.self) { input in
                guard let organizer = choices.first(where: { $0.kind.rawValue == input.kind && $0.name == input.name }) else { return }
                edit { $0.toggle(organizer) }
            }.narrowed(.object(properties: ["kind": Self.kindSchema, "name": .oneOf(Array(Set(choices.map(\.name))).sorted())], required: ["kind", "name"])))
        }
        if let change = form.change() {
            actions.append(ReinsAction("save", "Save") { [unowned self] in
                if !change.isEmpty {
                    do {
                        _ = try await self.store.queueMutations([.recipeOrganize(
                            recipeID: form.recipeID,
                            clientMutationID: "organize-\(UUID().uuidString)",
                            change: change,
                            createdAt: self.timestamp()
                        )])
                    } catch {
                        let title = self.content.recipes.first { $0.id == form.recipeID }?.title ?? ""
                        return edit { $0.saveFailed(recipeTitle: title) }
                    }
                }
                self.sheet = nil
                if self.fixtures.bootstrapMode == .liveFirst {
                    await self.store.requestSync().value
                }
            })
        }
        var state: [String: ReinsValue] = [:]
        for kind in OrganizerKind.allCases {
            let names: [ReinsValue] = (form.choices[kind] ?? []).map { ["name": .string($0.name), "checked": .bool(form.isChosen($0))] }
            state[kind.pluralTitle] = [
                "names": .array(names),
                "typed": .string(form.typed[kind] ?? ""),
                "problem": form.problem(kind).map(ReinsValue.string) ?? .null,
            ]
        }
        if let failure = form.saveFailure {
            state["failure"] = .string("\(failure.title). \(failure.message)")
        }
        return ReinsNode("organize", state: .object(state), actions: actions)
    }

    /// `RecipesFilterSheet`: a row a name, each with its own Leave out.
    var filterRecipesNode: ReinsNode {
        guard let filtering = content.myRecipesFiltering(page.recipesFilter) else {
            return unmodelled("filterRecipes")
        }
        let query = page.recipeCatalogs[AppRoute.recipes.stateIdentifier]?.query ?? ""
        let sections = filtering.sections
        let rows = sections.flatMap(\.rows)
        var actions = [ReinsAction("close", filtering.showLabel(query: query)) { [unowned self] in self.sheet = nil }]
        if !rows.isEmpty {
            let input = ReinsSchema.object(properties: ["kind": Self.kindSchema, "name": .oneOf(Array(Set(rows.map(\.organizer.name))).sorted())], required: ["kind", "name"])
            for (action, title, choice) in [("has", "Only recipes with this", OrganizerFilter.Choice.has), ("leaveOut", "Leave out recipes with this", .leavesOut)] {
                actions.append(ReinsAction(action, title, input: OrganizerChoice.self) { [unowned self] input in
                    guard let row = rows.first(where: { $0.organizer.kind.rawValue == input.kind && $0.organizer.name == input.name }) else { return }
                    var filter = self.page.recipesFilter
                    filter.toggle(choice, row.id)
                    await self.setRecipesFilter(filter)
                }.narrowed(input))
            }
        }
        if filtering.summary != nil {
            actions.append(ReinsAction("clear", "Clear") { [unowned self] in await self.setRecipesFilter(OrganizerFilter()) })
        }
        return ReinsNode("filterRecipes", state: [
            "rows": .array(rows.map { row in
                [
                    "kind": .string(row.organizer.kind.rawValue),
                    "name": .string(row.organizer.name),
                    "count": .string(row.countLabel),
                    "choice": .string(row.choice.map { $0 == .has ? "has" : "left out" } ?? "off"),
                ]
            }),
            "empty": rows.isEmpty ? .string(MyRecipesFiltering.nothingOrganized.message) : .null,
            "show": .string(filtering.showLabel(query: query)),
        ], actions: actions)
    }

    /// Changes the filter; the list under the sheet reloads, as `RecipesView`'s `onChange` does.
    func setRecipesFilter(_ filter: OrganizerFilter) async {
        page.recipesFilter = filter
        await loadRecipeCatalog(.recipes)
    }
}
