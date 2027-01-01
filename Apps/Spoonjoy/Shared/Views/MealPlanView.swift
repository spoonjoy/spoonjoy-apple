import OuroHX
import SpoonjoyCore
import SwiftUI

/// What the Plan page and its sheets ask of the live store.
struct MealPlanActions {
    /// Reads a week this device hasn't read yet, and any changes to the ones it has.
    let refresh: @MainActor (MealPlanDays) async throws -> Void
    let queue: @MainActor ([NativeQueuedMutation], Bool) async throws -> NativeQueuedMutationBatchResult
    /// Takes a meal off the plan, by its entry's ID and a new `clientMutationID`.
    let remove: @MainActor (String, String) async throws -> Void
    let discard: @MainActor (String) async throws -> Void
    let sync: @MainActor () async -> Void

    /// Saves a change and sends it, without holding the cook up while it goes.
    @MainActor func save(_ mutation: NativeQueuedMutation) async throws {
        _ = try await queue([mutation], false)
        send()
    }

    @MainActor func send() {
        Task { await sync() }
    }

    static func newID(_ change: String) -> String {
        "plan-\(change)-\(UUID().uuidString.lowercased())"
    }
}

/// The Plan tab: a week's meals by day, planned, moved and taken off here, with the week's ingredients one button away
/// from the shopping list.
struct MealPlanView: View {
    let showing: MealPlanDay?
    let contentState: NativeShellContentState
    let planner: MealPlanner
    let actions: MealPlanActions
    let openRoute: (AppRoute) -> Void
    let openRecipe: (String) -> Void

    @State private var today = MealPlanDay.current
    @State private var readFailure: MealPlanReadFailure?
    /// The last trip to the shopping list: being sent, or what it came to until something else is planned.
    @State private var shopTrip: MealPlanShopTrip?
    @State private var changeFailure: String?
    @State private var removing: MealPlanWeek.Meal?
    @OuroKeptState private var showsDaysGoneBy = false
    @State private var width: CGFloat = 0
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion
    @Environment(\.spoonjoyCompactNavigation) private var usesCompactNavigation
    @Environment(\.serverHasMealPlanner) private var serverHasMealPlanner

    var body: some View {
        let week = contentState.mealPlanWeek(showing: showing, today: today)
        let shopOutcome = shopTrip?.outcome(on: week.days)
        KitchenTablePage(maxContentWidth: isWide ? 1040 : 720, topPadding: usesCompactNavigation ? 4 : 20) {
            if !usesCompactNavigation || dynamicTypeSize.isAccessibilitySize {
                KitchenTableHeader(title: "Plan", hidesTitleInCompactNavigation: true) { EmptyView() }
            }
            // With no planner on the server there is no week to show, only meals that were planned here before it was known.
            let showsWeek = serverHasMealPlanner || week.schedule.contains { !$0.meals.isEmpty }
            if showsWeek {
                weekBar(week)
            }
            VStack(alignment: .leading, spacing: 12) {
                refusals(week)
                if let changeFailure {
                    problem(changeFailure)
                }
                if case .failed(let message) = shopOutcome {
                    problem(message)
                }
                if !week.isRead || !serverHasMealPlanner {
                    readState(week)
                }
                if serverHasMealPlanner {
                    shopping(week)
                }
            }
            if showsWeek {
                schedule(week)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("plan.root")
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .task(id: week.days) {
            changeFailure = nil
            // One that ended while the cook was on another week still says so when they come back.
            if let trip = shopTrip, trip.week != week.days, trip.outcome != nil { shopTrip = nil }
            await read(week.days)
        }
        .task(id: week.days) {
            await ScreenshotAccessibilityProofWriter.writeIfNeeded(
                route: "plan",
                source: "MealPlanView",
                runtimeContext: ScreenshotAccessibilityRuntimeContext(
                    dynamicTypeSize: String(describing: dynamicTypeSize),
                    reduceMotionEnabled: accessibilityReduceMotion
                )
            )
        }
        .onChange(of: week.shopping) { _, shopping in
            // The result stands for as long as it is the last thing that happened.
            if case .offer = shopping, case .sent = shopTrip?.outcome { shopTrip = nil }
        }
        .onChange(of: serverHasMealPlanner) { _, hasPlanner in
            // A sync found that the server has a planner now; the week on screen may still be unread.
            if hasPlanner { Task { await read(week.days) } }
        }
        .onChange(of: shopOutcome) { _, outcome in
            switch outcome {
            case .sent(let message), .failed(let message): announce(message)
            case nil: break
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { today = .current }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: RunLoop.main)) { _ in
            today = .current
        }
        .reloadsOnPull { await read(week.days) }
#if os(macOS)
        .toolbar {
            ToolbarItem {
                Button("Refresh", systemImage: "arrow.clockwise") {
                    Task {
                        await actions.sync()
                        await read(week.days)
                    }
                }
                .keyboardShortcut("r")
            }
        }
#endif
        .confirmationDialog(
            removing.map { "Remove \($0.title) from your plan?" } ?? "",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            titleVisibility: .visible,
            presenting: removing
        ) { meal in
            Button("Remove", role: .destructive) { remove(meal) }
            Button("Cancel", role: .cancel) {}
        } message: { meal in
            Text(meal.removalQuestion ?? "")
        }
    }

    private var isWide: Bool {
        width >= 760 && !dynamicTypeSize.isAccessibilitySize
    }

    // MARK: The week

    private func weekBar(_ week: MealPlanWeek) -> some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            Text(week.title)
                .font(KitchenTableTheme.sectionTitle)
                .foregroundStyle(KitchenTableTheme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("plan.week")
            if !dynamicTypeSize.isAccessibilitySize {
                Spacer(minLength: 0)
            }
            HStack(spacing: 4) {
                if !week.isThisWeek {
                    Button("This week") { openRoute(.plan(week: nil)) }
                        .font(KitchenTableTheme.control)
                        .foregroundStyle(KitchenTableTheme.brass)
                        .buttonStyle(.plain)
                        .frame(minHeight: KitchenTableTheme.minimumTouchTarget)
                        .accessibilityIdentifier("plan.thisWeek")
                }
                chevron("chevron.backward", "Previous week", to: week.previousWeek, id: "plan.previousWeek")
                chevron("chevron.forward", "Next week", to: week.nextWeek, id: "plan.nextWeek")
            }
        }
    }

    private func chevron(_ symbol: String, _ name: String, to route: AppRoute, id: String) -> some View {
        Button { openRoute(route) } label: {
            Image(systemName: symbol)
                .font(KitchenTableTheme.control)
                .foregroundStyle(KitchenTableTheme.ink)
                .frame(width: KitchenTableTheme.minimumTouchTarget, height: KitchenTableTheme.minimumTouchTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityIdentifier(id)
    }

    @ViewBuilder private func readState(_ week: MealPlanWeek) -> some View {
        switch readFailure {
        case _ where !serverHasMealPlanner:
            quietLine(MealPlanReadFailure.noPlanner.message, systemImage: "calendar")
                .accessibilityIdentifier("plan.noPlanner")
        case .offline:
            quietLine("Connect to see this week", systemImage: "wifi.slash")
        case .failed, .signedOut:
            VStack(alignment: .leading, spacing: 4) {
                problem("Couldn't get this week.")
                Button("Try again") { Task { await read(week.days) } }
                    .buttonStyle(.ouro(.outline, tone: .secondary))
            }
        case .noPlanner, nil:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Getting this week")
                    .font(KitchenTableTheme.uiLabel)
                    .foregroundStyle(KitchenTableTheme.ink2)
            }
        }
    }

    // MARK: Shopping

    @ViewBuilder private func shopping(_ week: MealPlanWeek) -> some View {
        let adding = shopTrip?.adding(on: week.days)
        if let label = week.shopping.buttonLabel(adding: adding) {
            OuroButton(label, systemImage: "cart", fullWidth: !isWide, loading: adding != nil) {
                if adding == nil, case .offer(let days, _) = week.shopping {
                    shop(for: days, in: week, label)
                }
            }
            .accessibilityIdentifier("plan.shop")
        } else if let line = shopResult(week) ?? week.shopping.label {
            let layout = dynamicTypeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                : AnyLayout(HStackLayout(spacing: 12))
            layout {
                quietLine(line, systemImage: week.shopping == .queued ? "clock" : "checkmark")
                    .accessibilityIdentifier(week.shopping == .queued ? "plan.shopWaiting" : "plan.shopped")
                if !dynamicTypeSize.isAccessibilitySize {
                    Spacer(minLength: 0)
                }
                Button("Open the list") { openRoute(.shoppingList) }
                    .font(KitchenTableTheme.control)
                    .foregroundStyle(KitchenTableTheme.brass)
                    .buttonStyle(.plain)
                    .fixedSize()
                    .frame(minHeight: KitchenTableTheme.minimumTouchTarget)
                    .accessibilityIdentifier("plan.openList")
            }
        }
    }

    private func shopResult(_ week: MealPlanWeek) -> String? {
        guard case .sent(let message) = shopTrip?.outcome(on: week.days) else {
            return nil
        }
        return message
    }

    private func shop(for days: MealPlanDays, in week: MealPlanWeek, _ label: String) {
        let trip = MealPlanShopTrip(id: MealPlanActions.newID("shop"), week: week.days, label: label)
        shopTrip = trip
        changeFailure = nil
        Task {
            var outcome: MealPlanShopTrip.Outcome?
            do {
                let result = try await actions.queue(
                    [.planShop(for: days, clientMutationID: trip.id, createdAt: Date.now.ISO8601Format())], true
                )
                outcome = result.planShopAnswers[trip.id].map { .sent($0.message(gone: week.goneRecipes(in: days))) }
            } catch {
                outcome = .failed("Couldn't add these meals to your list. Try again.")
            }
            // The cook may have shopped for another week since.
            guard shopTrip?.id == trip.id else {
                return
            }
            if outcome == nil {
                shopTrip = nil
            } else {
                shopTrip?.outcome = outcome
            }
        }
    }

    // MARK: Days

    @ViewBuilder private func schedule(_ week: MealPlanWeek) -> some View {
        if isWide {
            HStack(alignment: .top, spacing: 40) {
                column(Array(week.schedule.prefix(4)))
                column(Array(week.schedule.dropFirst(4)))
            }
        } else {
            VStack(alignment: .leading, spacing: KitchenTableTheme.pageSpacing) {
                if !week.daysGoneBy.isEmpty {
                    daysGoneBy(week.daysGoneBy, isRead: week.isRead)
                }
                column(week.daysToCome)
            }
        }
    }

    private func column(_ days: [MealPlanWeek.Day]) -> some View {
        VStack(alignment: .leading, spacing: KitchenTableTheme.pageSpacing) {
            ForEach(days) { day in
                section(day)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    /// On a phone the days already over fold away, so the page opens on today.
    @ViewBuilder private func daysGoneBy(_ days: [MealPlanWeek.Day], isRead: Bool) -> some View {
        let meals = days.map(\.meals.count).reduce(0, +)
        Button { showsDaysGoneBy.toggle() } label: {
            HStack(spacing: 8) {
                Text("Earlier this week")
                    .foregroundStyle(KitchenTableTheme.ink)
                // Until the week is here, how many meals it had isn't known.
                if isRead {
                    Text("\(meals) \(meals == 1 ? "meal" : "meals")")
                        .foregroundStyle(KitchenTableTheme.ink2)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.down")
                    .rotationEffect(.degrees(showsDaysGoneBy ? 180 : 0))
                    .foregroundStyle(KitchenTableTheme.ink2)
                    .accessibilityHidden(true)
            }
            .font(KitchenTableTheme.uiLabel)
            .frame(minHeight: KitchenTableTheme.minimumTouchTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityValue(showsDaysGoneBy ? "Showing" : "Hidden")
        .accessibilityIdentifier("plan.earlier")
        if showsDaysGoneBy {
            column(days)
        }
    }

    private func section(_ day: MealPlanWeek.Day) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            KitchenSectionHeader(title: day.heading) {
                if day.isToday {
                    Text("Today")
                        .font(KitchenTableTheme.control)
                        .foregroundStyle(KitchenTableTheme.brass)
                }
            }
            ForEach(day.meals) { meal in
                row(meal)
            }
            if serverHasMealPlanner {
                Button { planner.sheet = .add(day.day) } label: {
                    Label("Plan a meal", systemImage: "plus")
                        .font(KitchenTableTheme.control)
                        .foregroundStyle(KitchenTableTheme.brass)
                        .frame(minHeight: KitchenTableTheme.minimumTouchTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Plan a meal for \(day.name)")
                .accessibilityIdentifier("plan.add.\(day.id)")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("plan.day.\(day.id)")
    }

    // MARK: Meals

    private func row(_ meal: MealPlanWeek.Meal) -> some View {
        HStack(alignment: .top, spacing: 4) {
            if let recipeID = meal.openRecipeID {
                Button {
                    planner.opened(recipeID, scaleFactor: meal.entry.scaleFactor)
                    openRecipe(recipeID)
                } label: {
                    mealLabel(meal)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Opens the recipe.")
            } else {
                mealLabel(meal)
            }
            Menu { mealActions(meal) } label: {
                Image(systemName: "ellipsis")
                    .foregroundStyle(KitchenTableTheme.ink2)
                    .frame(width: KitchenTableTheme.minimumTouchTarget, height: KitchenTableTheme.minimumTouchTarget)
                    .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityLabel(meal.menuLabel)
            .accessibilityIdentifier("plan.meal.more")
        }
        .contextMenu { mealActions(meal) }
    }

    @ViewBuilder private func mealActions(_ meal: MealPlanWeek.Meal) -> some View {
        if !meal.isRefused {
            Button("Move", systemImage: "calendar") { planner.sheet = .move(meal) }
        }
        Button("Remove", systemImage: "trash", role: .destructive) {
            if meal.removalQuestion == nil {
                remove(meal)
            } else {
                removing = meal
            }
        }
    }

    private func mealLabel(_ meal: MealPlanWeek.Meal) -> some View {
        HStack(alignment: .top, spacing: 12) {
            // At the accessibility sizes the words need the whole width.
            if !dynamicTypeSize.isAccessibilitySize {
                thumbnail(meal)
                    .frame(width: 56, height: 56)
                    .clipShape(RoundedRectangle(cornerRadius: KitchenTableTheme.Radius.cover, style: .continuous))
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text(meal.entry.mealType.name)
                    .foregroundStyle(KitchenTableTheme.ink2)
                Text(meal.title)
                    .font(KitchenTableTheme.indexTitle)
                    .foregroundStyle(KitchenTableTheme.ink)
                if !meal.entry.note.isEmpty {
                    Text(meal.entry.note)
                        .foregroundStyle(KitchenTableTheme.ink2)
                }
                if let amount = meal.amount {
                    Text(amount)
                        .monospacedDigit()
                        .foregroundStyle(KitchenTableTheme.ink2)
                }
                switch meal.onList {
                case .no: EmptyView()
                case .queued: Text("Waiting to go on your list").foregroundStyle(KitchenTableTheme.ink2)
                case .yes: Label("Added to your list", systemImage: "checkmark").foregroundStyle(KitchenTableTheme.herb)
                }
                if let problem = meal.problem {
                    Text(problem).foregroundStyle(meal.isRefused ? KitchenTableTheme.tomato : KitchenTableTheme.ink2)
                }
            }
            .font(KitchenTableTheme.uiLabel)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.vertical, 8)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("plan.meal")
    }

    @ViewBuilder private func thumbnail(_ meal: MealPlanWeek.Meal) -> some View {
        if meal.entry.kind == .note {
            Image(systemName: "note.text")
                .foregroundStyle(KitchenTableTheme.coverInk)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(KitchenTableTheme.vellum)
        } else if let url = meal.entry.recipe?.coverImageURL {
            RecipeCoverImage(url: url, title: meal.title, showsFallbackLabel: false)
        } else {
            RecipeInitialTile(title: meal.title)
        }
    }

    private func remove(_ meal: MealPlanWeek.Meal) {
        changeFailure = nil
        if case .failed = shopTrip?.outcome { shopTrip = nil }
        Task {
            do {
                try await actions.remove(meal.id, MealPlanActions.newID("remove"))
                actions.send()
                announce(MealPlanNotice.removed(meal.title))
            } catch {
                fail("Couldn't remove \(meal.title). Try again.")
            }
        }
    }

    // MARK: What went wrong

    @ViewBuilder private func refusals(_ week: MealPlanWeek) -> some View {
        ForEach(week.refusals) { refusal in
            HStack(alignment: .top, spacing: 8) {
                problem(refusal.message)
                Spacer(minLength: 0)
                Button("Dismiss", systemImage: "xmark") {
                    Task { try? await actions.discard(refusal.clientMutationID) }
                }
                .labelStyle(.iconOnly)
                .buttonStyle(.plain)
                .foregroundStyle(KitchenTableTheme.ink2)
                .frame(width: KitchenTableTheme.minimumTouchTarget, height: KitchenTableTheme.minimumTouchTarget)
            }
        }
    }

    private func problem(_ message: String) -> some View {
        Label(message, systemImage: "exclamationmark.triangle")
            .font(KitchenTableTheme.uiLabel)
            .foregroundStyle(KitchenTableTheme.tomato)
            .fixedSize(horizontal: false, vertical: true)
            .frame(minHeight: KitchenTableTheme.minimumTouchTarget, alignment: .leading)
    }

    private func quietLine(_ text: String, systemImage: String) -> some View {
        Label(text, systemImage: systemImage)
            .font(KitchenTableTheme.uiLabel)
            .foregroundStyle(KitchenTableTheme.ink2)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func fail(_ message: String) {
        changeFailure = message
        announce(message)
    }

    private func announce(_ message: String) {
        AccessibilityNotification.Announcement(message).post()
    }

    private func read(_ days: MealPlanDays) async {
        readFailure = nil
        do {
            try await actions.refresh(days)
        } catch {
            guard !Task.isCancelled else {
                return
            }
            readFailure = MealPlanReadFailure(error)
        }
    }
}
