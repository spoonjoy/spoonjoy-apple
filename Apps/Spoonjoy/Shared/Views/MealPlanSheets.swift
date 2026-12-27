import OuroHX
import SpoonjoyCore
import SwiftUI

/// The planning a window has under way: the sheet that is open, and the servings a recipe was opened from the plan at.
@MainActor @Observable
final class MealPlanner {
    enum Sheet: Identifiable {
        /// Plan something for this day.
        case add(MealPlanDay)
        /// Plan this recipe, at the scale its page shows.
        case recipe(MealPlanRecipeChoice, scaleFactor: Double)
        case move(MealPlanWeek.Meal)

        var id: String {
            switch self {
            case .add(let day): "add-\(day.text)"
            case .recipe(let recipe, _): "recipe-\(recipe.id)"
            case .move(let meal): "move-\(meal.id)"
            }
        }
    }

    var sheet: Sheet?
    private var plannedServings: PlannedServings?

    func opened(_ recipeID: String, scaleFactor: Double) {
        plannedServings = PlannedServings(recipeID: recipeID, scaleFactor: scaleFactor)
    }

    /// The servings the plan opened this recipe at, once: its page uses them, and any other way in opens as it was left.
    func takeServings(for recipeID: String) -> PlannedServings? {
        defer { plannedServings = nil }
        return plannedServings?.recipeID == recipeID ? plannedServings : nil
    }
}

extension EnvironmentValues {
    /// False once the server has said it has no meal planner: then nothing offers to plan a meal.
    @Entry var serverHasMealPlanner = true
}

extension View {
    /// Plans and moves meals over this view, for the Plan page and a recipe's own page.
    func mealPlanSheets(
        _ planner: MealPlanner,
        contentState: NativeShellContentState,
        route: AppRoute,
        notice: Binding<RecipeListAddNotice?>,
        actions: MealPlanActions,
        addRecipe: @escaping () -> Void
    ) -> some View {
        modifier(MealPlanSheets(
            planner: planner, contentState: contentState, route: route, notice: notice, actions: actions, addRecipe: addRecipe
        ))
    }
}

private struct MealPlanSheets: ViewModifier {
    @Bindable var planner: MealPlanner
    let contentState: NativeShellContentState
    let route: AppRoute
    @Binding var notice: RecipeListAddNotice?
    let actions: MealPlanActions
    let addRecipe: () -> Void

    func body(content: Content) -> some View {
        content
            .environment(planner)
            .ouroFoldSheet(item: $planner.sheet, closeLabel: nil) { sheet in
                switch sheet {
                case .add(let day):
                    MealPlanAddSheet(day: day, recipes: contentState.recipesToPlan, save: plan) {
                        planner.sheet = nil
                        addRecipe()
                    }
                case .recipe(let recipe, let scaleFactor):
                    NavigationStack {
                        MealPlanForm(draft: MealPlanDraft(.recipe(recipe), on: .current, scaleFactor: scaleFactor), hasClose: true, save: plan)
                    }
                case .move(let meal):
                    MealPlanMoveSheet(meal: meal) { day, mealType in try await move(meal, to: day, mealType) }
                }
            }
            .onChange(of: route) { planner.sheet = nil }
    }

    private func plan(_ draft: MealPlanDraft) async throws {
        try await actions.save(draft.mutation(clientMutationID: MealPlanActions.newID("add"), createdAt: Date.now.ISO8601Format()))
        planner.sheet = nil
        let title = switch draft.contents {
        case .recipe(let recipe): recipe.title
        case .note: draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        say(MealPlanNotice.planned(title, on: draft.day, draft.mealType, today: .current), about: draft.day)
    }

    private func move(_ meal: MealPlanWeek.Meal, to day: MealPlanDay, _ mealType: MealType) async throws {
        guard day != meal.entry.date || mealType != meal.entry.mealType else {
            planner.sheet = nil
            return
        }
        try await actions.save(.planMoveEntry(
            id: meal.id, to: day, mealType, clientMutationID: MealPlanActions.newID("move"), createdAt: Date.now.ISO8601Format()
        ))
        planner.sheet = nil
        say(MealPlanNotice.moved(meal.title, to: day, mealType, today: .current), about: day)
    }

    /// Shown only when the meal landed somewhere other than the week on screen; VoiceOver always says it.
    private func say(_ message: String, about day: MealPlanDay) {
        var isOnScreen = false
        if case .plan(let week) = route {
            isOnScreen = contentState.mealPlanWeek(showing: week, today: .current).days.contains(day)
        }
        if !isOnScreen {
            notice = RecipeListAddNotice(message: message, isFailure: false)
        }
        AccessibilityNotification.Announcement(message).post()
    }
}

/// Plan a meal: one of the cook's recipes, or a note such as "Leftovers".
private struct MealPlanAddSheet: View {
    private enum Kind: Hashable {
        case recipe
        case note
    }

    let day: MealPlanDay
    let recipes: [MealPlanRecipeChoice]
    let save: (MealPlanDraft) async throws -> Void
    let addRecipe: () -> Void

    @State private var kind = Kind.recipe
    @State private var picked: [MealPlanDraft] = []

    var body: some View {
        NavigationStack(path: $picked) {
            Group {
                switch kind {
                case .recipe:
                    RecipePickList(
                        rows: { MealPlanRecipeChoice.matching($0, in: recipes).map(row) },
                        hint: "Then choose the day and meal.",
                        rowIdentifier: "plan.pickRecipe",
                        addRecipe: recipes.isEmpty ? addRecipe : nil
                    ) { row in
                        if let recipe = recipes.first(where: { $0.id == row.id }) {
                            picked = [MealPlanDraft(.recipe(recipe), on: day)]
                        }
                    }
                case .note:
                    MealPlanForm(draft: MealPlanDraft(.note, on: day), save: save)
                }
            }
            .safeAreaInset(edge: .top, spacing: 0) {
                OuroSegmentedControl("What to plan", selection: $kind, hideLabel: true, fullWidth: true,
                                     items: [OuroSegment("Recipe", value: .recipe), OuroSegment("Note", value: .note)])
                    .padding(.horizontal, KitchenTableTheme.pagePadding)
                    .padding(.vertical, 8)
                    .background(KitchenTableTheme.page)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("plan.kind")
            }
            .navigationTitle("Plan a meal")
#if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
#endif
            .toolbar { SheetCloseButton() }
            .navigationDestination(for: MealPlanDraft.self) { draft in
                MealPlanForm(draft: draft, save: save)
            }
        }
#if os(macOS)
        .frame(minWidth: 460, minHeight: 520)
#endif
    }

    private func row(_ recipe: MealPlanRecipeChoice) -> RecipePickRow {
        let serves = RecipeServes(servings: recipe.servings)
        return RecipePickRow(
            id: recipe.id,
            title: recipe.title,
            subtitle: serves.statedServings == nil ? nil : serves.label(scale: 1),
            coverImageURL: recipe.coverImageURL
        )
    }
}

private struct SheetCloseButton: ToolbarContent {
    @Environment(\.dismiss) private var dismiss

    var body: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) {
            Button("Close", systemImage: "xmark") { dismiss() }
        }
    }
}

/// The day, the meal and how many it is for, or a note's words.
private struct MealPlanForm: View {
    @State var draft: MealPlanDraft
    var hasClose = false
    let save: (MealPlanDraft) async throws -> Void

    @State private var isSaving = false
    @State private var failure: String?

    var body: some View {
        Form {
            switch draft.contents {
            case .recipe(let recipe):
                Text(recipe.title)
                    .font(KitchenTableTheme.indexTitle)
                    .foregroundStyle(KitchenTableTheme.ink)
            case .note:
                Section {
                    TextField("Title", text: $draft.title)
                        .ouroKeepsFocus()
                        .accessibilityIdentifier("plan.note.title")
                    TextField("Note (optional)", text: $draft.note, axis: .vertical)
                        .lineLimit(2...8)
                        .accessibilityIdentifier("plan.note.text")
                    if let problem = draft.problem {
                        FormProblem(message: problem)
                    }
                }
            }
            Section {
                MealPlanWhen(day: $draft.day, mealType: $draft.mealType)
                if case .recipe(let recipe) = draft.contents {
                    let serves = RecipeServes(servings: recipe.servings)
                    Stepper {
                        Text(serves.label(scale: draft.scaleFactor)).monospacedDigit()
                    } onIncrement: {
                        draft.scaleFactor = serves.steppedUp(draft.scaleFactor)
                    } onDecrement: {
                        draft.scaleFactor = serves.steppedDown(draft.scaleFactor)
                    }
                    .accessibilityIdentifier("plan.serves")
                }
            }
            if let failure {
                FormProblem(message: failure)
            }
        }
        .planForm()
        .navigationTitle("Plan a meal")
#if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
#endif
        .toolbar {
            if hasClose {
                SheetCloseButton()
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Plan it", action: submit)
                    .disabled(!draft.canPlan || isSaving)
                    .accessibilityIdentifier("plan.save")
            }
        }
    }

    private func submit() {
        isSaving = true
        failure = nil
        Task {
            defer { isSaving = false }
            do {
                try await save(draft)
            } catch {
                failure = "Couldn't plan this. Try again."
            }
        }
    }
}

private struct MealPlanMoveSheet: View {
    let meal: MealPlanWeek.Meal
    let move: (MealPlanDay, MealType) async throws -> Void

    @State private var day: MealPlanDay
    @State private var mealType: MealType
    @State private var isSaving = false
    @State private var failure: String?

    init(meal: MealPlanWeek.Meal, move: @escaping (MealPlanDay, MealType) async throws -> Void) {
        self.meal = meal
        self.move = move
        _day = State(initialValue: meal.entry.date)
        _mealType = State(initialValue: meal.entry.mealType)
    }

    var body: some View {
        NavigationStack {
            Form {
                MealPlanWhen(day: $day, mealType: $mealType)
                if let failure {
                    FormProblem(message: failure)
                }
            }
            .planForm()
            .navigationTitle("Move \(meal.title)")
#if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
#endif
            .toolbar {
                SheetCloseButton()
                ToolbarItem(placement: .confirmationAction) {
                    Button("Move", action: submit)
                        .disabled(isSaving)
                        .accessibilityIdentifier("plan.move")
                }
            }
        }
    }

    private func submit() {
        isSaving = true
        failure = nil
        Task {
            defer { isSaving = false }
            do {
                try await move(day, mealType)
            } catch {
                failure = "Couldn't move this. Try again."
            }
        }
    }
}

private struct MealPlanWhen: View {
    @Binding var day: MealPlanDay
    @Binding var mealType: MealType

    var body: some View {
        DatePicker(
            "Day",
            selection: Binding(get: { day.noon(in: .current) }, set: { day = MealPlanDay($0, in: .current) }),
            displayedComponents: .date
        )
        .accessibilityIdentifier("plan.day")
        Picker("Meal", selection: $mealType) {
            ForEach(MealType.allCases, id: \.self) { mealType in
                Text(mealType.name).tag(mealType)
            }
        }
        .accessibilityIdentifier("plan.mealType")
    }
}

private struct FormProblem: View {
    let message: String

    var body: some View {
        Label(message, systemImage: "exclamationmark.triangle")
            .foregroundStyle(KitchenTableTheme.tomato)
    }
}

private extension View {
    func planForm() -> some View {
        formStyle(.grouped)
            .scrollContentBackground(.hidden)
            .background(KitchenTableTheme.page.ignoresSafeArea())
            .tint(KitchenTableTheme.action)
    }
}
