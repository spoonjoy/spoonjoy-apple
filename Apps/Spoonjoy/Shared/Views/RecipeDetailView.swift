import Foundation
import OuroHX
import SpoonjoyCore
import OuroHX
import SwiftUI

private enum RecipeDetailRouteState {
    case loading(snapshotTitle: String?)
    case loaded(RecipeDetailScreenViewModel)
    case missing(message: String)
    case failed(message: String)
}

/// The cook's progress the recipe page reads and writes: one set of checks for a cook, shared with cook mode, kept per
/// account by the store and synced like cook mode's.
struct RecipePageCookLink {
    /// The cook's saved progress for a recipe, as the store holds it now; nil before the cook has any.
    let saved: @MainActor (String) -> CookModeProgress?
    let record: @MainActor (CookModeProgress) -> Void
}

/// The recipe page's running timers, as the web's Running timers tray: pinned at the top, each with its time left and a
/// Cancel, so a timer that a check on the page started is in view, and can be stopped, where the cook is. It lists only
/// the signed-in account's timers.
struct RecipePageTimerTray: View {
    let recipe: Recipe
    /// Whose timers these are, asked each time the tray draws: timers move to the account at sign-in, and that change
    /// draws the tray again, but not the page around it.
    let owner: @MainActor () -> String?
    @ObservedObject private var stepTimers: CookStepTimerRegistry
    @State private var cancelError: String?

    init(recipe: Recipe, owner: @escaping @MainActor () -> String?) {
        self.recipe = recipe
        self.owner = owner
        _stepTimers = ObservedObject(wrappedValue: CookModeSessionCenter.shared.stepTimers)
    }

    var body: some View {
        let timers = CookModeSessionCenter.shared.timerClock.board(recipe: recipe, alarmIDsByStep: stepTimers.alarmIDsByStep, owner: owner()).ordered
        if !timers.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(timers) { timer in
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(timer.label)
                                .font(KitchenTableTheme.meta)
                                .foregroundStyle(KitchenTableTheme.ink2)
                            CookTimerDigits(timer: timer, font: KitchenTableTheme.control)
                                .foregroundStyle(KitchenTableTheme.ink)
                        }
                        Spacer(minLength: 8)
                        Button("Cancel") {
                            cancel(timer)
                        }
                        .font(KitchenTableTheme.control)
                        .foregroundStyle(KitchenTableTheme.ink)
                        .frame(minHeight: KitchenTableTheme.minimumTouchTarget)
                        .accessibilityLabel("Cancel \(timer.label) timer")
                    }
                    .accessibilityElement(children: .contain)
                }
                if let cancelError {
                    Text(cancelError)
                        .font(KitchenTableTheme.meta)
                        .foregroundStyle(KitchenTableTheme.tomato)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(KitchenTableTheme.page)
            .overlay(alignment: .bottom) {
                Divider()
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Running timers")
            .accessibilityIdentifier("recipeDetail.timers")
        }
    }

    private func cancel(_ timer: CookTimerEntry) {
        guard let owner = owner(), let step = recipe.steps.first(where: { CookStepTimerRegistry.stepKey(owner: owner, recipeID: recipe.id, stepID: $0.id) == timer.id }) else {
            return
        }
        do {
            try CookStepTimers.cancel(recipe: recipe, step: step, owner: owner, registry: CookModeSessionCenter.shared.stepTimers, alarms: CookModeSessionCenter.alarms, now: Date.init, updateClock: CookModeSessionCenter.shared.updateTimerClock)
            cancelError = nil
        } catch {
            cancelError = CookTimerRingText.cancelFailed
        }
    }
}

struct RecipeDetailRouteView: View {
    let recipeID: String
    let repository: any RecipeCatalogRepository
    let spoonRepository: any SpoonCookLogRepository
    let snapshotViewModel: RecipeDetailScreenViewModel?
    let loadingTitle: String?
    let actionConnectivity: RecipeActionConnectivity
    let shoppingViewModel: ShoppingSurfaceViewModel
    let context: (Recipe) -> RecipeDetailContext
    /// Whether a recipe is kept in Saved, read as the page draws so a change made anywhere shows here.
    let inSaved: (Recipe) -> Bool?
    let actionPlanner: @MainActor @Sendable (RecipeDetailScreenViewModel, RecipeDetailContext) -> RecipeActionsViewModel
    let spoonCookLogViewModel: @MainActor @Sendable (RecipeDetailScreenViewModel, RecipeDetailSpoonSummary) -> SpoonCookLogViewModel
    let spoonCookLogDraft: @MainActor @Sendable (RecipeDetailScreenViewModel) -> SpoonCookLogDraftState?
    let openRoute: (AppRoute) -> Void
    let performRecipeAction: @MainActor @Sendable (RecipeActionPlan) async throws -> Void
    let performSpoonCookLogAction: @MainActor @Sendable (SpoonCookLogMutationPlan) async throws -> Void
    /// Told every cook the server has for this recipe, so the saved copy can drop one deleted elsewhere.
    let serverCooksDidLoad: @MainActor ([RecipeDetailRecentSpoon]) async -> Void
    let recordSpoonCookLogDraft: @MainActor @Sendable (SpoonCookLogDraftState?, String) -> Void
    let finishSpoonCookLogDraft: @MainActor @Sendable (SpoonCookLogDraftState?, String) -> SpoonCookLogDraftState?
    let discardSpoonCookLogConflict: @MainActor @Sendable (String) async throws -> Void
    let performShoppingAction: @MainActor @Sendable (ShoppingSurfaceMutationPlan) async throws -> ShoppingSurfaceMutationOutcome
    let onDismissOfflineIndicator: @MainActor @Sendable () -> Void
    let shellOfflineIndicatorDisplay: OfflineIndicatorDisplay?
    let cookLink: RecipePageCookLink?
    /// Whether the Cooks sheet is up, held by the shell so the sheet outlasts a rebuilt page. Without it (a preview),
    /// the page holds it.
    let isCookLogSheetPresented: Binding<Bool>?

    @State private var ownCookLogSheetPresented = false
    @OuroKeptState private var routeState: RecipeDetailRouteState
    /// Every cook the server listed when this page last loaded. The app's saved copy of a recipe has none of them.
    @OuroKeptState private var loadedCooks: [RecipeDetailRecentSpoon] = []
    /// Counts loads, so a slow one can't replace what a later one showed.
    @OuroKeptState private var latestLoad = 0
    @State private var errorMessage: String?
    @Environment(\.moderation) private var moderation
    @Environment(\.guestSignIn) private var guestSignIn

    private var moderatedTarget: ContentReportTarget {
        ContentReportTarget(type: .recipe, id: recipeID)
    }

    init(
        recipeID: String,
        repository: any RecipeCatalogRepository,
        spoonRepository: any SpoonCookLogRepository,
        initialViewModel: RecipeDetailScreenViewModel?,
        loadingTitle: String? = nil,
        actionConnectivity: RecipeActionConnectivity,
        shoppingViewModel: ShoppingSurfaceViewModel,
        context: @escaping (Recipe) -> RecipeDetailContext,
        inSaved: @escaping (Recipe) -> Bool? = { _ in nil },
        actionPlanner: @escaping @MainActor @Sendable (RecipeDetailScreenViewModel, RecipeDetailContext) -> RecipeActionsViewModel,
        spoonCookLogViewModel: @escaping @MainActor @Sendable (RecipeDetailScreenViewModel, RecipeDetailSpoonSummary) -> SpoonCookLogViewModel,
        spoonCookLogDraft: @escaping @MainActor @Sendable (RecipeDetailScreenViewModel) -> SpoonCookLogDraftState?,
        openRoute: @escaping (AppRoute) -> Void,
        performRecipeAction: @escaping @MainActor @Sendable (RecipeActionPlan) async throws -> Void,
        performSpoonCookLogAction: @escaping @MainActor @Sendable (SpoonCookLogMutationPlan) async throws -> Void,
        serverCooksDidLoad: @escaping @MainActor ([RecipeDetailRecentSpoon]) async -> Void,
        recordSpoonCookLogDraft: @escaping @MainActor @Sendable (SpoonCookLogDraftState?, String) -> Void,
        finishSpoonCookLogDraft: @escaping @MainActor @Sendable (SpoonCookLogDraftState?, String) -> SpoonCookLogDraftState?,
        discardSpoonCookLogConflict: @escaping @MainActor @Sendable (String) async throws -> Void,
        performShoppingAction: @escaping @MainActor @Sendable (ShoppingSurfaceMutationPlan) async throws -> ShoppingSurfaceMutationOutcome,
        onDismissOfflineIndicator: @escaping @MainActor @Sendable () -> Void = {},
        shellOfflineIndicatorDisplay: OfflineIndicatorDisplay? = nil,
        cookLink: RecipePageCookLink? = nil,
        isCookLogSheetPresented: Binding<Bool>? = nil
    ) {
        self.recipeID = recipeID
        self.repository = repository
        self.spoonRepository = spoonRepository
        snapshotViewModel = initialViewModel
        self.loadingTitle = loadingTitle
        self.actionConnectivity = actionConnectivity
        self.shoppingViewModel = shoppingViewModel
        self.context = context
        self.inSaved = inSaved
        self.actionPlanner = actionPlanner
        self.spoonCookLogViewModel = spoonCookLogViewModel
        self.spoonCookLogDraft = spoonCookLogDraft
        self.openRoute = openRoute
        self.performRecipeAction = performRecipeAction
        self.performSpoonCookLogAction = performSpoonCookLogAction
        self.serverCooksDidLoad = serverCooksDidLoad
        self.recordSpoonCookLogDraft = recordSpoonCookLogDraft
        self.finishSpoonCookLogDraft = finishSpoonCookLogDraft
        self.discardSpoonCookLogConflict = discardSpoonCookLogConflict
        self.performShoppingAction = performShoppingAction
        self.onDismissOfflineIndicator = onDismissOfflineIndicator
        self.shellOfflineIndicatorDisplay = shellOfflineIndicatorDisplay
        self.cookLink = cookLink
        self.isCookLogSheetPresented = isCookLogSheetPresented
        _routeState = OuroKeptState(wrappedValue: initialViewModel.map(RecipeDetailRouteState.loaded) ?? .loading(snapshotTitle: loadingTitle))
    }

    var body: some View {
        Group {
            switch routeState {
            case .loaded(let viewModel):
                RecipeDetailView(
                    viewModel: viewModel,
                    inSaved: inSaved(viewModel.recipe),
                    actionConnectivity: actionConnectivity,
                    shoppingViewModel: shoppingViewModel,
                    actionPlanner: actionPlanner,
                    spoonCookLogViewModel: spoonCookLogViewModel,
                    spoonCookLogDraft: spoonCookLogDraft,
                    openRoute: openRoute,
                    performRecipeAction: performRecipeAction,
                    performSpoonCookLogAction: { plan in
                        try await performSpoonCookLogAction(plan)
                        // Account sync never brings cooks back, so the page asks for them again. Saving doesn't wait
                        // for that: on a poor connection the form would stay open with a cook that is already saved.
                        // A change saved for later has nothing to fetch yet; the page reloads once it's sent.
                        if plan.queuedMutation == nil {
                            Task { await loadRecipe() }
                        }
                    },
                    recordSpoonCookLogDraft: recordSpoonCookLogDraft,
                    finishSpoonCookLogDraft: finishSpoonCookLogDraft,
                    discardSpoonCookLogConflict: discardSpoonCookLogConflict,
                    performShoppingAction: performShoppingAction,
                    onDismissOfflineIndicator: onDismissOfflineIndicator,
                    shellOfflineIndicatorDisplay: shellOfflineIndicatorDisplay,
                    cookLink: cookLink,
                    isCookLogSheetPresented: isCookLogSheetPresented ?? $ownCookLogSheetPresented
                )
            case .loading(let snapshotTitle):
                let loadingTitle = snapshotTitle
                KitchenTableLoadingStateView(
                    title: loadingTitle ?? "Loading recipe",
                    subtitle: loadingTitle == nil ? nil : "Loading recipe",
                    systemImage: "text.book.closed"
                )
            case .missing(let errorMessage), .failed(let errorMessage):
                // The server answers 404 for a recipe the person reported or whose chef they blocked.
                if let guestSignIn {
                    KitchenTableRouteErrorView(guest: routeState.guestFailure, systemImage: "text.book.closed", signIn: guestSignIn) {
                        Task { await loadRecipe() }
                    }
                } else if let chef = moderation.ledger.blockedChef(hiding: moderatedTarget) {
                    ModerationHiddenView(message: "You blocked \(chef.name), so their recipes are hidden.", unblockChef: chef)
                } else if moderation.ledger.isHidden(moderatedTarget) {
                    ModerationHiddenView(message: "You reported this recipe, so it's hidden for you.", unblockChef: nil)
                } else {
                    KitchenTableRouteErrorView(message: errorMessage, systemImage: "text.book.closed")
                }
            }
        }
        .reloadsOnPull { await loadRecipe() }
        .task(id: recipeID) {
            await loadRecipe()
        }
        .onChange(of: moderation.ledger.blockedChefs) {
            Task { await loadRecipe() }
        }
        .onChange(of: waitingCookChanges) { before, after in
            if !before.isSubset(of: after) {
                Task { await loadRecipe() }
            }
        }
        .onChange(of: snapshotViewModel) { _, nextViewModel in
            guard let nextViewModel = nextViewModel?.keepingCooks(loadedCooks), nextViewModel != routeState.currentViewModel else {
                return
            }
            routeState = .loaded(nextViewModel)
        }
    }

    private var waitingCookChanges: Set<String> {
        routeState.currentViewModel.map { spoonCookLogViewModel($0, $0.spoonSummary).waitingChangeIDs } ?? []
    }

    @MainActor private func loadRecipe() async {
        latestLoad += 1
        let load = latestLoad
        errorMessage = nil
        let hasVisibleCurrentRecipe = routeState.currentViewModel?.id == recipeID
        if !hasVisibleCurrentRecipe {
            routeState = .loading(snapshotTitle: loadingTitle)
        }
        do {
            let result = try await repository.recipeDetail(id: recipeID)
            let cooks = try? await fullCookLog(recipeID: result.recipe.id).spoons
            guard load == latestLoad else {
                return
            }
            if let cooks {
                loadedCooks = cooks
            }
            let detailResult = RecipeCatalogDetailResult(
                recipe: cooks.map(result.recipe.replacingRecentSpoons) ?? result.recipe.keepingCooks(loadedCooks),
                source: result.source
            )
            routeState = .loaded(RecipeDetailScreenViewModel(result: detailResult, context: context(detailResult.recipe)))
            errorMessage = nil
            if let cooks {
                await serverCooksDidLoad(cooks)
            }
        } catch {
            // `RecipePageFailure` (SpoonjoyCore) names the failure, as Ouro Reins' not-found page does.
            // Someone signed out loses a saved copy the server no longer shows them.
            let failure = RecipePageFailure.message(for: error)
            if !hasVisibleCurrentRecipe || (guestSignIn != nil && failure.isMissing), load == latestLoad {
                errorMessage = failure.message
                routeState = failure.isMissing ? .missing(message: failure.message) : .failed(message: failure.message)
            }
        }
    }

    private func fullCookLog(recipeID: String) async throws -> SpoonCookLogData {
        var cursor: PaginationCursor?
        var seenCursors = Set<String>()
        var spoons: [RecipeDetailRecentSpoon] = []

        while true {
            let page = try await spoonRepository.fetchCookLog(recipeID: recipeID, cursor: cursor, limit: 50)
            spoons.append(contentsOf: page.spoons)

            guard page.hasMore else {
                return SpoonCookLogData(spoons: spoons, nextCursor: page.nextCursor, hasMore: false)
            }
            guard let nextCursor = page.nextCursor else {
                throw RecipeDetailCookLogPaginationError.missingNextCursor
            }
            guard seenCursors.insert(nextCursor.rawValue).inserted else {
                throw RecipeDetailCookLogPaginationError.repeatedCursor(nextCursor.rawValue)
            }
            cursor = nextCursor
        }
    }
}

private extension RecipeDetailRouteState {
    var guestFailure: GuestRecipeFailure {
        if case .missing = self { .missing } else { .unavailable }
    }

    var currentViewModel: RecipeDetailScreenViewModel? {
        switch self {
        case .loaded(let viewModel):
            viewModel
        case .loading, .missing, .failed:
            nil
        }
    }
}

private enum RecipeDetailCookLogPaginationError: Error {
    case missingNextCursor
    case repeatedCursor(String)
}

struct RecipeDetailView: View {
    private static let screenshotCookLogFocusEnvironmentKey = "SPOONJOY_SCREENSHOT_RECIPE_DETAIL_FOCUS"
    private static let provenanceIconName = "link"

    let viewModel: RecipeDetailScreenViewModel
    /// Whether the recipe is kept in Saved itself, or nil when it can't be (`NativeShellContentState.inSaved`).
    var inSaved: Bool? = nil
    let actionConnectivity: RecipeActionConnectivity
    let shoppingViewModel: ShoppingSurfaceViewModel
    let actionPlanner: @MainActor @Sendable (RecipeDetailScreenViewModel, RecipeDetailContext) -> RecipeActionsViewModel
    let spoonCookLogViewModel: @MainActor @Sendable (RecipeDetailScreenViewModel, RecipeDetailSpoonSummary) -> SpoonCookLogViewModel
    let spoonCookLogDraft: @MainActor @Sendable (RecipeDetailScreenViewModel) -> SpoonCookLogDraftState?
    let openRoute: (AppRoute) -> Void
    let performRecipeAction: @MainActor @Sendable (RecipeActionPlan) async throws -> Void
    let performSpoonCookLogAction: @MainActor @Sendable (SpoonCookLogMutationPlan) async throws -> Void
    let recordSpoonCookLogDraft: @MainActor @Sendable (SpoonCookLogDraftState?, String) -> Void
    let finishSpoonCookLogDraft: @MainActor @Sendable (SpoonCookLogDraftState?, String) -> SpoonCookLogDraftState?
    let discardSpoonCookLogConflict: @MainActor @Sendable (String) async throws -> Void
    let performShoppingAction: @MainActor @Sendable (ShoppingSurfaceMutationPlan) async throws -> ShoppingSurfaceMutationOutcome
    let onDismissOfflineIndicator: @MainActor @Sendable () -> Void
    /// The app's offline status, so this page's own status hides once the chef dismisses it.
    var shellOfflineIndicatorDisplay: OfflineIndicatorDisplay? = nil
    /// The cook's progress this page reads and writes, shared with cook mode. Without it (a preview), the page keeps its
    /// checks for as long as it shows.
    var cookLink: RecipePageCookLink? = nil
    /// Whether the Cooks sheet is up. The shell holds it, so the sheet outlasts a page rebuilt by a fold or a resize.
    @Binding var isCookLogSheetPresented: Bool

    @OuroKeptState private var actionErrorMessage: String? = nil
    @OuroKeptState private var actionStatusMessage: String? = nil
    @OuroKeptState private var activeConfirmationDialog: RecipeActionConfirmationDialog? = nil
    @OuroKeptState private var isCookbookSaveSheetPresented = false
    @OuroKeptState private var isOrganizeSheetPresented = false
    @OuroKeptState private var saveFailure: RecipeSaveFailure? = nil
    @State private var didPresentCookLogForScreenshot = false
    @OuroKeptState private var localSavedCookbookIDs: Set<String>? = nil
    @OuroKeptState private var localHasIngredientsInShoppingList: Bool? = nil
    @OuroKeptState private var checkedRecipeIngredientIDs: Set<String> = []
    @OuroKeptState private var checkedRecipeStepDependencyIDs: Set<String> = []
    @OuroKeptState private var shoppingScaleFactor: Double = 1
    /// The servings it was planned at, offered while a cook under way keeps its own.
    @OuroKeptState private var offeredServings: PlannedServings? = nil
    /// Absent in a preview, which plans nothing.
    @Environment(MealPlanner.self) private var planner: MealPlanner?
    @Environment(\.serverHasMealPlanner) private var serverHasMealPlanner
    /// The units the cook picked under Serves, kept on the device for every recipe, cook mode and the shopping list
    /// (web keeps the same choice in its `sj_units` cookie).
    @AppStorage(UnitSystem.storageKey) private var unitSystem: UnitSystem = .original
    @OuroKeptState private var remindersSender = SpoonjoyRemindersSender()
    @OuroKeptState private var spreadSelection = RecipeSpreadSelection()
    /// Where each page of the spread is scrolled to. The two pages scroll on their own.
    @State private var spreadIngredientScrollPosition = ScrollPosition()
    @State private var spreadMethodScrollPosition = ScrollPosition()
    /// Where each ingredient group and step starts on its page, measured in the page's content coordinates.
    @State private var spreadOffsets: [String: CGFloat] = [:]
    /// How far the page is pulled down past its top; the photo stretches by this much.
    @State private var heroPull: CGFloat = 0
    /// How far the page has scrolled; paper covers the status bar once the photo has gone under it.
    @State private var heroScrollOffset: CGFloat = 0
    /// The hero page's height, which caps the photo on a short screen (`KitchenHeroStretch.heroHeight`).
    @State private var heroViewportHeight: CGFloat = 0
    @OuroKeptState private var isServesPopoverPresented = false
    /// The fold and hinge of a foldable, read from the system (iOS 27.1 SDK); empty everywhere else.
    @State private var foldReading = FoldReading()
#if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
#endif
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion
    @Environment(\.moderation) private var moderation
    @Environment(\.guestSignIn) private var guestSignIn
    @Environment(\.hasUnsavedShoppingChanges) private var hasUnsavedShoppingChanges
    @ScaledMetric(relativeTo: .title3) private var scaledUtilityButtonSize = RecipeHeroMetrics.utilityButtonSize
    @ScaledMetric(relativeTo: .body) private var scaledBylineAvatarSize = RecipeHeroMetrics.bylineAvatarSize
    @Environment(\.dismiss) private var dismiss
    @Environment(\.recipeOrganizing) private var organizing
    @OuroKeptState private var moderationPrompt: ModerationPrompt? = nil

    var body: some View {
        Group {
            if let hidden = moderationHiddenNotice {
                ModerationHiddenView(message: hidden.message, unblockChef: hidden.unblockChef)
            } else {
                recipeLayout
                    .toolbar { recipeToolbar }
            }
        }
        .moderationPrompts($moderationPrompt) { dismiss() }
        .spoonjoyRemindersSend(remindersSender)
        .onChange(of: remindersSender.statusMessage) { _, message in
            if let message {
                actionErrorMessage = nil
                actionStatusMessage = message
            }
        }
        .onChange(of: remindersSender.errorMessage) { _, message in
            if let message {
                actionStatusMessage = nil
                actionErrorMessage = message
            }
        }
        .onChange(of: hasUnsavedShoppingChanges, initial: true) { _, isUnsaved in
            if !isUnsaved, actionErrorMessage == ShoppingChangeFailure.unsavedAwayFromList {
                actionErrorMessage = nil
            }
        }
        .ouroFoldSheet(isPresented: $isCookbookSaveSheetPresented, closeLabel: nil) {
            NavigationStack {
                KitchenTablePage {
                    if let inSaved {
                        savedRow(inSaved: inSaved)
                    }
                    cookbookSave
                }
                .navigationTitle(inSaved == nil ? "Save to Cookbook" : "Save Recipe")
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") {
                            isCookbookSaveSheetPresented = false
                        }
                    }
                }
            }
        }
        .ouroFoldSheet(isPresented: $isOrganizeSheetPresented, closeLabel: nil) {
            if let organizing {
                OrganizeRecipeSheet(recipeID: viewModel.id, recipeTitle: viewModel.title, organizers: organizing.organizers) { change in
                    try await organizing.save(viewModel.id, change)
                }
#if os(macOS)
                    .frame(minWidth: 460, idealWidth: 520, minHeight: 480, idealHeight: 600)
#endif
            }
        }
        .ouroFoldSheet(isPresented: $isCookLogSheetPresented, closeLabel: nil) {
#if os(iOS)
            cookLogSheet
#else
            cookLogSheet
                .frame(minWidth: 560, idealWidth: 620, maxWidth: 700, minHeight: 400, idealHeight: 440, maxHeight: 480)
#endif
        }
        .confirmationDialog(
            activeConfirmationDialog?.prompt.title ?? "",
            isPresented: Binding(
                get: { activeConfirmationDialog != nil },
                set: { isPresented in
                    if !isPresented {
                        activeConfirmationDialog = nil
                    }
                }
            ),
            titleVisibility: .visible
        ) {
            if let dialog = activeConfirmationDialog {
                Button(dialog.prompt.confirmButtonTitle, role: dialog.prompt.isDestructive ? .destructive : nil) {
                    runAction(.deleteRecipe(clientMutationID: dialog.clientMutationID, confirmation: .confirmed))
                    activeConfirmationDialog = nil
                }
                Button("Cancel", role: .cancel) {
                    activeConfirmationDialog = nil
                }
            }
        } message: {
            if let message = activeConfirmationDialog?.prompt.message {
                Text(message)
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            // A timer a check on this page started shows here, in view and with its Cancel, wherever the cook has
            // scrolled. Cook mode, which covers the page, shows its own.
            RecipePageTimerTray(recipe: viewModel.recipe) { CookModeSessionCenter.shared.owner }
        }
        .onAppear {
            syncSavedCookbookStateIfNeeded()
            syncShoppingStateIfNeeded()
            loadRecipeProgress()
            usePlannedServings()
            presentCookLogForScreenshotIfNeeded()
        }
        .onChange(of: viewModel.id) { _, _ in
            didPresentCookLogForScreenshot = false
            localSavedCookbookIDs = viewModel.cookbookSave.savedCookbookIDs
            localHasIngredientsInShoppingList = viewModel.hasIngredientsInShoppingList
            loadRecipeProgress()
            offeredServings = nil
            usePlannedServings()
            presentCookLogForScreenshotIfNeeded()
        }
        .onChange(of: viewModel.cookbookSave.savedCookbookIDs) { _, nextIDs in
            localSavedCookbookIDs = nextIDs
        }
        .onChange(of: viewModel.hasIngredientsInShoppingList) { _, hasIngredients in
            localHasIngredientsInShoppingList = hasIngredients
        }
        .onChange(of: shoppingScaleFactor) { _, scaleFactor in
            // Set to the plan's servings by hand, there is nothing left to offer.
            if scaleFactor == offeredServings?.scaleFactor { offeredServings = nil }
            persistRecipeProgress()
        }
        .onChange(of: cookLink?.saved(viewModel.id)) { _, _ in
            // Cook mode, which covers this page on iPhone, and the cook's other devices change the same progress.
            loadRecipeProgress()
        }
        .onChange(of: checkedRecipeIngredientIDs) { _, _ in
            persistRecipeProgress()
        }
        .onChange(of: checkedRecipeStepDependencyIDs) { _, _ in
            persistRecipeProgress()
        }
        .task(id: viewModel.id) {
            await ScreenshotAccessibilityProofWriter.writeIfNeeded(
                route: "recipe-detail",
                source: "RecipeDetailView",
                runtimeContext: screenshotAccessibilityRuntimeContext
            )
        }
    }

    /// Compact width keeps the single scrolling page. Regular width opens into a two-page spread when the
    /// screen is wide and landscape, such as the inner screen of the iPhone Duo, or when an iPad held upright is wide
    /// enough for two pages, and reads as one page otherwise.
    @ViewBuilder private var recipeLayout: some View {
#if os(iOS)
        // Stood half-open on the counter, the method faces the cook above the fold and the step's ingredients lie
        // below it; see "Duo postures" in docs/native-design-language.md.
        GeometryReader { proxy in
            let reading = foldReading.applyingForcedHinge
            let tabletop = TabletopLayout.resolve(
                width: Double(proxy.size.width),
                height: Double(proxy.size.height),
                hinge: reading.posture == .tabletop ? .partiallyOpen : .unknown,
                band: reading.band
            )
            Group {
                if tabletop.isSplit {
                    recipeTabletop(tabletop)
                } else {
                    widthLayout
                }
            }
            .ouroKeepsState(layout: tabletop.isSplit)
        }
        .readingFold($foldReading)
#else
        widthLayout
#endif
    }

    @ViewBuilder private var widthLayout: some View {
        if usesCompactRecipeDock {
            singlePageLayout
        } else {
            // The upright iPad opens the recipe across two pages too: ingredients beside the method, rather than one
            // narrow column centred on a wide screen.
            SpreadLayoutReader(isRegularWidth: true, allowsTallSpread: Self.allowsTallSpread) { layout in
                if layout.isSpread {
                    recipeSpread(layout)
                } else {
                    singlePageLayout
                }
            }
        }
    }

    /// The upright iPad opens a spread; a Mac window keeps the landscape rule.
    private static var allowsTallSpread: Bool {
#if os(iOS)
        true
#else
        false
#endif
    }

    /// The cover runs edge to edge under the status bar and the recipe sits on a sheet of paper over its foot, as web
    /// opens a recipe. A recipe with no photo opens on its initial tile at hero size, so every recipe page leads with
    /// a cover; adding a photo stays under More.
    private var singlePageLayout: some View {
        heroPage(coverImageURL: realCoverURL)
    }

    /// The cover as one image element: the photo, or the recipe's initial tile.
    private var coverAccessibilityLabel: String {
        realCoverURL == nil ? "\(viewModel.title) cover" : "\(viewModel.title) cover image"
    }

    /// The recipe's photo, or nil when it has none (or only a placeholder) and the initial tile stands in.
    private var realCoverURL: URL? {
        viewModel.cover.hasRealCover ? viewModel.cover.imageURL : nil
    }

    private func heroPage(coverImageURL: URL?) -> some View {
        ScrollView {
            VStack(spacing: 0) {
                recipeHeroMedia(coverImageURL: coverImageURL)
                VStack(alignment: .leading, spacing: KitchenTableTheme.pageSpacing) {
                    offlineIndicator
                    recipeMasthead
                    stepsSection
                    cookLogView(showsHeader: true)
                        .ouroScrollMark(Self.cooksMark)
                }
                .padding(.horizontal, KitchenTableTheme.pagePadding)
                .padding(.top, 26)
                .padding(.bottom, KitchenTableTheme.compactDockReserve)
                .frame(maxWidth: 720, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .center)
                .background(
                    KitchenTableTheme.page,
                    in: UnevenRoundedRectangle(
                        topLeadingRadius: RecipeHeroMetrics.sheetRadius,
                        topTrailingRadius: RecipeHeroMetrics.sheetRadius,
                        style: .continuous
                    )
                )
                .padding(.top, -RecipeHeroMetrics.sheetOverlap)
            }
        }
        .ouroKeepsScroll(Self.methodPlace)
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            geometry.contentOffset.y + geometry.contentInsets.top
        } action: { _, offset in
            heroScrollOffset = offset
            heroPull = CGFloat(KitchenHeroStretch.pull(contentOffsetY: Double(offset), topInset: 0))
        }
        .onScrollGeometryChange(for: CGFloat.self) { geometry in
            geometry.containerSize.height
        } action: { _, height in
            heroViewportHeight = height
        }
        .background(KitchenTableTheme.page.ignoresSafeArea())
#if os(iOS)
        .ignoresSafeArea(edges: .top)
        // As on the Kitchen: nothing over the photo at rest, a hard edge behind the bar buttons once it scrolls.
        .scrollEdgeEffectHidden(!KitchenHeroStretch.showsTopEdgeEffect(scrollOffset: Double(heroScrollOffset)), for: .top)
        .scrollEdgeEffectStyle(.hard, for: .top)
        // The dish is the title; Back, Share and More float over it as glass.
        .toolbar(removing: .title)
        .toolbarBackground(Color.clear, for: .navigationBar)
        .overlay(alignment: .top) {
            // Once the photo has scrolled away, paper covers the status bar so text never runs under the clock.
            Color.clear
                .frame(height: 0)
                .background(KitchenTableTheme.page.ignoresSafeArea(edges: .top))
                .opacity(heroScrollOffset > heroHeight - RecipeHeroMetrics.sheetOverlap ? 1 : 0)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
#else
        .scrollEdgeEffectStyle(.hard, for: .top)
#endif
    }

    private var screenshotAccessibilityRuntimeContext: ScreenshotAccessibilityRuntimeContext {
        ScreenshotAccessibilityRuntimeContext(
            dynamicTypeSize: String(describing: dynamicTypeSize),
            reduceMotionEnabled: accessibilityReduceMotion
        )
    }

    @MainActor private func presentCookLogForScreenshotIfNeeded() {
#if DEBUG
        guard !didPresentCookLogForScreenshot else {
            return
        }
        let focus = ProcessInfo.processInfo.environment[Self.screenshotCookLogFocusEnvironmentKey]?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard focus == "cook-log" else {
            return
        }
        didPresentCookLogForScreenshot = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 150_000_000)
            guard !Task.isCancelled else {
                return
            }
            isCookLogSheetPresented = true
        }
#endif
    }

    /// As web's recipe header reads: the title, the chef's byline, where the recipe came from, the story on its brass
    /// rule, then the one meta row and the actions (Cook filled, Save and Add to list as glass).
    private var recipeMasthead: some View {
        VStack(alignment: .leading, spacing: 18) {
            recipeIdentityAndProvenance
            recipeMastheadActions
        }
    }

    /// The hero's height for the page as measured now; it changes continuously with the page's height. The initial
    /// tile is shorter than a photo, as web's placeholder is: it marks the recipe without pushing the title down.
    private var heroHeight: CGFloat {
        let isRegular = !usesCompactRecipeDock
        let preferred = realCoverURL == nil
            ? RecipeHeroMetrics.tileHeight(isRegular: isRegular)
            : RecipeHeroMetrics.height(isRegular: isRegular)
        return CGFloat(KitchenHeroStretch.heroHeight(
            preferred: Double(preferred),
            viewportHeight: Double(heroViewportHeight)
        ))
    }

    /// The cover, stretched from its top edge while the page is pulled down, as the Kitchen's hero is.
    private func recipeHeroMedia(coverImageURL: URL?) -> some View {
        GeometryReader { proxy in
            let scale = KitchenHeroStretch.scale(
                pull: Double(heroPull),
                heroHeight: Double(proxy.size.height),
                reduceMotion: accessibilityReduceMotion
            )
            recipeHeroCover(coverImageURL: coverImageURL)
                .frame(width: proxy.size.width, height: proxy.size.height)
                .clipped()
                .overlay {
                    if coverImageURL != nil {
                        photoTopFade
                    }
                }
                .scaleEffect(scale, anchor: .top)
                // Pulled down, the page moves; the cover stays pinned to the top of the screen and grows instead.
                .offset(y: accessibilityReduceMotion ? 0 : -heroPull)
                .background(alignment: .top) {
                    // Under Reduce Motion the cover moves down with the page; its ground fills the space above it.
                    let fill = CGFloat(KitchenHeroStretch.stillPhotoFill(pull: Double(heroPull), reduceMotion: accessibilityReduceMotion))
                    (coverImageURL == nil ? KitchenTableTheme.vellum : KitchenTableTheme.photoTopFade)
                        .frame(height: fill + 1)
                        .offset(y: -fill)
                }
        }
        .frame(height: heroHeight)
        // One labelled image element, so VoiceOver and the journeys can find the cover.
        .accessibilityElement(children: .ignore)
        .accessibilityAddTraits(.isImage)
        .accessibilityLabel(coverAccessibilityLabel)
        .accessibilityIdentifier("recipeDetail.cover")
    }

    /// iOS draws a black clock in light mode and a white one in dark mode, whatever the photo. So the top of the hero's
    /// photo fades to paper by day and to charcoal at night, and the clock and the glass buttons read over any photo. It
    /// is drawn on the hero's own frame, because a tall photo's top is cropped away, and holds its full weight past the
    /// clock, on phones with a Dynamic Island too.
    private var photoTopFade: some View {
        LinearGradient(
            stops: [
                .init(color: KitchenTableTheme.photoTopFade.opacity(0.5), location: 0),
                .init(color: KitchenTableTheme.photoTopFade.opacity(0.5), location: 0.14),
                .init(color: KitchenTableTheme.photoTopFade.opacity(0.3), location: 0.26),
                .init(color: KitchenTableTheme.photoTopFade.opacity(0), location: 0.42)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    /// The photo or the initial tile.
    @ViewBuilder private func recipeHeroCover(coverImageURL: URL?) -> some View {
        if let coverImageURL {
            RecipeCoverImage(
                url: coverImageURL,
                title: viewModel.title,
                subtitle: "Cover",
                showsFallbackLabel: false
            )
            .scaledToFill()
        } else {
            // The same vellum-to-brass tile and serif initial every recipe row shows, at hero size.
            RecipeInitialTile(title: viewModel.title)
        }
    }

    private var recipeIdentityAndProvenance: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(viewModel.title)
                .font(KitchenTableTheme.displayTitle)
                .foregroundStyle(KitchenTableTheme.ink)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("recipeDetail.title")
            recipeByline
            recipeProvenance
            if let story = viewModel.recipe.displaySubtitle {
                // The story on web's brass rule.
                Text(story)
                    .font(KitchenTableTheme.story)
                    .foregroundStyle(KitchenTableTheme.ink2)
                    .lineSpacing(5)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.leading, RecipeHeroMetrics.storyRuleInset)
                    .overlay(alignment: .leading) {
                        Rectangle()
                            .fill(KitchenTableTheme.brass)
                            .frame(width: RecipeHeroMetrics.storyRuleWidth)
                            .accessibilityHidden(true)
                    }
                    .padding(.vertical, 4)
                    .accessibilityIdentifier("recipeDetail.story")
            }
            recipeMetaRow
            recipeOrganizersLine
        }
    }

    /// What the cook filed their own recipe under, which only they see: "weeknight · Soup · Dutch oven".
    @ViewBuilder private var recipeOrganizersLine: some View {
        if viewModel.ownerTools.editRoute != nil, let organizers = organizing?.organizers, let line = organizers.line(on: viewModel.id) {
            Text(line)
                .font(KitchenTableTheme.meta)
                .foregroundStyle(KitchenTableTheme.ink2)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityLabel(organizers.spokenLine(on: viewModel.id))
                .accessibilityIdentifier("recipeDetail.organizers")
        }
    }

    /// The chef's photo and "By ari", as web's byline; it opens the chef's page, which needs an account here.
    @ViewBuilder private var recipeByline: some View {
        let chef = viewModel.recipe.chef
        if guestSignIn != nil {
            recipeBylineLabel
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("By \(chef.displayName)")
                .accessibilityIdentifier("recipeDetail.byline")
        } else {
            Button {
                openRoute(.profile(identifier: chef.username))
            } label: {
                recipeBylineLabel
            }
            .buttonStyle(.plain)
            // A deleted chef has no page to open.
            .disabled(chef.displayName == ChefDisplayName.deletedChef)
            .accessibilityLabel("By \(chef.displayName)")
            .accessibilityHint(bylineHint)
            .accessibilityIdentifier("recipeDetail.byline")
        }
    }

    private var recipeBylineLabel: some View {
        let chef = viewModel.recipe.chef
        return HStack(spacing: 10) {
            ChefAvatar(url: chef.photoURL, name: chef.displayName)
                .frame(width: bylineAvatarSize, height: bylineAvatarSize)
            // A long handle wraps after its separators instead of ending in an ellipsis, never inside a word.
            WholeWordText(line: chef.displayName, lead: "By", leadColor: KitchenTableTheme.ink2)
                .font(KitchenTableTheme.uiLabel.weight(.semibold))
                .foregroundStyle(KitchenTableTheme.ink)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(minHeight: KitchenTableTheme.minimumTouchTarget, alignment: .leading)
        .contentShape(Rectangle())
    }

    /// A deleted chef's byline opens nothing, so it offers nothing.
    private var bylineHint: String {
        viewModel.recipe.chef.displayName == ChefDisplayName.deletedChef ? "" : "Opens the chef's page."
    }

    private var bylineAvatarSize: CGFloat {
        min(scaledBylineAvatarSize, RecipeHeroMetrics.maximumBylineAvatarSize)
    }

    /// "23 min · Serves 4": every fact once; the chef is the byline above. "Serves 4" is the recipe's one scale
    /// control; it opens a stepper in place. The time is the timed steps added up and is left out when no step is
    /// timed.
    private var recipeMetaRow: some View {
        // One layout, so "Serves" has one popover owner: a line, or a stack at accessibility sizes.
        let stacked = dynamicTypeSize.isAccessibilitySize
        let layout = stacked
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
            // On a baseline, so the time sits on the Serves pill's label line.
            : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 8))
        return layout {
            recipeMetaFacts(separated: !stacked)
        }
        .font(KitchenTableTheme.meta)
        .foregroundStyle(KitchenTableTheme.ink2)
    }

    @ViewBuilder private func recipeMetaFacts(separated: Bool) -> some View {
        if let cookTime {
            Text(cookTime)
                .monospacedDigit()
                .accessibilityLabel("Takes \(cookTime)")
            if separated {
                metaDot
            }
        }
        VStack(alignment: .leading, spacing: 0) {
            recipeServesControl
            if let offeredServings {
                Button("Switch to the plan: \(serves.label(scale: offeredServings.scaleFactor).lowercased())") {
                    shoppingScaleFactor = offeredServings.scaleFactor
                    self.offeredServings = nil
                }
                .font(KitchenTableTheme.control)
                .foregroundStyle(KitchenTableTheme.brass)
                .buttonStyle(.plain)
                .frame(minHeight: KitchenTableTheme.minimumTouchTarget)
                .accessibilityIdentifier("recipe.usePlannedServings")
            }
        }
    }

    private var metaDot: some View {
        Text("·")
            .accessibilityHidden(true)
    }

    private var cookTime: String? {
        RecipeCookTime.label(stepDurations: viewModel.stepSections.map(\.durationMinutes))
    }

    private var serves: RecipeServes {
        RecipeServes(servings: viewModel.recipe.servings)
    }

    private var recipeServesControl: some View {
        Button {
            isServesPopoverPresented = true
        } label: {
            HStack(spacing: 4) {
                Text(serves.label(scale: shoppingScaleFactor))
                    .monospacedDigit()
                    .contentTransition(.numericText(value: shoppingScaleFactor))
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.bold))
                    .accessibilityHidden(true)
            }
            .font(KitchenTableTheme.meta.weight(.semibold))
            .foregroundStyle(KitchenTableTheme.ink)
            .padding(.horizontal, 11)
            .padding(.vertical, 7)
            .background(KitchenTableTheme.vellum, in: Capsule(style: .continuous))
            .frame(minHeight: KitchenTableTheme.minimumTouchTarget)
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(serves.label(scale: shoppingScaleFactor))
        .accessibilityHint("Changes how many the recipe serves; every amount scales with it.")
        .accessibilityIdentifier("recipe.serves")
        .popover(isPresented: $isServesPopoverPresented, arrowEdge: .top) {
            RecipeServesPopover(
                serves: serves,
                scaleFactor: Binding(
                    get: { shoppingScaleFactor },
                    set: { shoppingScaleFactor = RecipeServes.normalizedScale($0) }
                ),
                unitSystem: $unitSystem
            )
        }
        .kitchenAnimation(.snappy, value: shoppingScaleFactor)
    }

    /// Where the recipe came from, under a hairline as web sets it: "originally from <site>" linking out, and
    /// "forked from <chef> · <recipe>" opening the recipe it was forked from.
    @ViewBuilder private var recipeProvenance: some View {
        if viewModel.sourceLink != nil || viewModel.unlinkedSourceHost != nil || viewModel.sourceAttribution != nil {
            VStack(alignment: .leading, spacing: 6) {
                if let sourceLink = viewModel.sourceLink {
                    Link(destination: sourceLink.url) {
                        Text("\(Text("originally from ").foregroundStyle(KitchenTableTheme.ink2))\(Text(sourceLink.label).underline(color: KitchenTableTheme.brass.opacity(0.45))) \(Image(systemName: "arrow.up.right"))")
                            .foregroundStyle(KitchenTableTheme.brass)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(minHeight: KitchenTableTheme.minimumTouchTarget, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .accessibilityLabel("Originally from \(sourceLink.label)")
                    .accessibilityHint("Opens the page this recipe was imported from.")
                    .accessibilityIdentifier("recipeDetail.originallyFrom")
                } else if let host = viewModel.unlinkedSourceHost {
                    Text("originally from \(host)")
                        .foregroundStyle(KitchenTableTheme.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("recipeDetail.originallyFrom")
                }
                if let sourceAttribution = viewModel.sourceAttribution {
                    recipeForkLine(sourceAttribution)
                }
            }
            .font(KitchenTableTheme.story)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 14)
            .overlay(alignment: .top) {
                Rectangle()
                    .fill(KitchenTableTheme.hairline)
                    .frame(height: 1)
                    .accessibilityHidden(true)
            }
        }
    }

    @ViewBuilder private func recipeForkLine(_ sourceAttribution: RecipeDetailSourceAttribution) -> some View {
        if let sourceRecipeID = sourceAttribution.recipeID {
            Button {
                openRoute(.recipeDetail(id: sourceRecipeID, presentation: .detail))
            } label: {
                Label(sourceAttribution.forkLine, systemImage: Self.provenanceIconName)
                    .foregroundStyle(KitchenTableTheme.ink2)
                    .multilineTextAlignment(.leading)
                    .frame(minHeight: KitchenTableTheme.minimumTouchTarget, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens the recipe this one was forked from.")
        } else {
            Label(sourceAttribution.forkLine, systemImage: Self.provenanceIconName)
                .foregroundStyle(KitchenTableTheme.ink2)
        }
    }

    private var clearProgressButton: some View {
        Button {
            withAnimation(KitchenTableTheme.Checklist.reorder(reduceMotion: accessibilityReduceMotion)) {
                clearRecipeProgress()
            }
        } label: {
            Label("Clear progress", systemImage: "arrow.counterclockwise")
                .frame(minHeight: KitchenTableTheme.minimumTouchTarget)
                .contentShape(Rectangle())
        }
        .font(KitchenTableTheme.uiLabel)
        .foregroundStyle(KitchenTableTheme.ink2)
        .buttonStyle(.plain)
        .accessibilityHint("Unchecks everything on the recipe. Your servings and step stay.")
        .accessibilityIdentifier("recipeDetail.clearProgress")
    }

    /// The Steps heading's Clear progress. Its room is always kept, so the button fades in with the first check
    /// and nothing on the page moves; while there is nothing to clear it is hidden from VoiceOver and taps.
    private var stepsClearProgress: some View {
        clearProgressButton
            .opacity(hasRecipeProgress ? 1 : 0)
            .disabled(!hasRecipeProgress)
            .accessibilityHidden(!hasRecipeProgress)
            .animation(accessibilityReduceMotion ? nil : .easeOut(duration: 0.2), value: hasRecipeProgress)
    }

    /// Cook is the page's one filled button. Save and Add to list are glass circles beside it; everything else is
    /// under More in the bar.
    /// At the accessibility text sizes Cook takes the full width and the circles move to the row under it.
    private var recipeMastheadActions: some View {
        let layout = dynamicTypeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 12))
            : AnyLayout(HStackLayout(spacing: 10))
        return VStack(alignment: .leading, spacing: 10) {
            layout {
                if hasAction(.startCooking) {
                    startCookingButton
                }
                HStack(spacing: 10) {
                    recipeUtilityButtons
                }
            }
            .frame(maxWidth: 520, alignment: .leading)
            if let guestSignIn {
                Button(action: guestSignIn) {
                    Text(GuestCopy.signInLine)
                        .font(KitchenTableTheme.bodyNote)
                        .foregroundStyle(KitchenTableTheme.ink2)
                        .underline(color: KitchenTableTheme.brass.opacity(0.45))
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(minHeight: KitchenTableTheme.minimumTouchTarget, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("recipeDetail.guestSignIn")
            }
            actionStatus
        }
    }

    /// Grows with the text size, capped so two circles still sit beside each other at AX5.
    private var utilityButtonSize: CGFloat {
        min(scaledUtilityButtonSize, RecipeHeroMetrics.maximumUtilityButtonSize)
    }

    private var utilityButtonFont: Font {
        .system(size: utilityButtonSize * 0.4, weight: .semibold)
    }

    @ViewBuilder private var recipeUtilityButtons: some View {
        if hasAction(.saveToCookbook) {
            Button {
                saveFailure = nil
                isCookbookSaveSheetPresented = true
            } label: {
                Label(isKept ? "Saved" : "Save", systemImage: isKept ? "bookmark.fill" : "bookmark")
                    .labelStyle(.iconOnly)
                    .font(utilityButtonFont)
                    .frame(width: utilityButtonSize, height: utilityButtonSize)
            }
            .recipeGlassCircle()
            .accessibilityLabel(isKept ? "Saved" : "Save")
            .accessibilityHint(inSaved == nil ? "Saves this recipe to a cookbook." : "Keeps this recipe in Saved or in a cookbook.")
            .accessibilityIdentifier("recipeDetail.save")
        }
        if hasAction(.addToShoppingList) {
            Button {
                addRecipeIngredients()
            } label: {
                Label(
                    hasIngredientsInShoppingList ? "In list" : "Add to list",
                    systemImage: hasIngredientsInShoppingList ? "checkmark" : "cart.badge.plus"
                )
                .labelStyle(.iconOnly)
                .font(utilityButtonFont)
                .frame(width: utilityButtonSize, height: utilityButtonSize)
            }
            .disabled(hasIngredientsInShoppingList)
            .recipeGlassCircle()
            .accessibilityLabel(hasIngredientsInShoppingList ? "In list" : "Add to list")
        }
    }

    private var recipeMastheadLogCookAction: some View {
        Button {
            isCookLogSheetPresented = true
        } label: {
            Label("Log", systemImage: "fork.knife.circle")
        }
        .accessibilityIdentifier("recipeDetail.logCook")
    }

    private var cookLogSheet: some View {
        NavigationStack {
            KitchenTablePage(maxContentWidth: 620, bottomReserve: 28) {
                cookLogView(showsHeader: false)
            }
            .navigationTitle("Cooks")
#if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
#endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        isCookLogSheetPresented = false
                    }
                    .accessibilityIdentifier("cookLog.done")
                }
            }
        }
    }

    private var usesCompactRecipeDock: Bool {
#if os(iOS)
        horizontalSizeClass == .compact
#else
        false
#endif
    }

    private var startCookingButton: some View {
        Button {
            openRoute(viewModel.actions.startCookingRoute)
        } label: {
            Label("Cook", systemImage: "play.fill")
        }
        .buttonStyle(.ouro(.solid, fullWidth: true))
        .accessibilityHint("Opens cook mode at this recipe's servings.")
        .accessibilityIdentifier("recipeDetail.cook")
#if os(iOS)
        .cookLaunchSource(recipeID: viewModel.id)
#endif
    }

    /// Back, Share and More, as glass in the bar over the photo.
    @ToolbarContentBuilder private var recipeToolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            if hasAction(.share), let shareURL = viewModel.actions.sharePayload?.publicURL {
                ShareLink(item: shareURL) {
                    Label("Share", systemImage: "square.and.arrow.up")
                }
                .accessibilityIdentifier("recipeDetail.share")
            }
            if hasMoreRecipeActions || showsSearchAllInMore {
                Menu {
                    recipeMoreMenuItems
                } label: {
                    Label("More", systemImage: "ellipsis")
                }
                .accessibilityLabel("More")
                .accessibilityIdentifier("recipeDetail.actions")
            }
        }
    }

    /// Everything that is not Cook, Save, Add to list or Share: logging a cook, variations, Reminders, owner tools
    /// and moderation.
    @ViewBuilder private var recipeMoreMenuItems: some View {
        if hasAction(.logCook) {
            recipeMastheadLogCookAction
        }
        if let planner, serverHasMealPlanner {
            Button("Plan this meal", systemImage: "calendar") {
                planner.sheet = .recipe(MealPlanRecipeChoice(viewModel.recipe), scaleFactor: shoppingScaleFactor)
            }
            .accessibilityIdentifier("recipeDetail.plan")
        }
        if hasAction(.fork) || hasAction(.makeVariation) {
            Button {
                runAction(.fork(
                    clientMutationID: clientMutationID(prefix: "fork"),
                    titleOverride: viewModel.actions.fork.titleOverride
                ))
            } label: {
                Label(viewModel.actions.fork.label, systemImage: "arrow.branch")
            }
        }
        remindersMenuItems
        ownerToolsMenuItems
        if showsSearchAllInMore {
            Button {
                openRoute(.search(query: "", scope: .all))
            } label: {
                Label("Search All", systemImage: "magnifyingglass")
            }
        }
        if canModerate {
            ModerationMenuItems(
                reportTarget: ContentReportTarget(type: .recipe, id: viewModel.recipe.id),
                reportSubject: "this recipe",
                chef: BlockedChef(id: viewModel.recipe.chef.id, username: viewModel.recipe.chef.username),
                prompt: $moderationPrompt
            )
        }
    }

    /// Report and block appear on other chefs' recipes once someone is signed in (App Review guideline 1.2).
    private var canModerate: Bool {
        moderation.canModerate(chefID: viewModel.recipe.chef.id, isOwner: viewModel.ownerTools.isVisible)
    }

    private var moderationHiddenNotice: ModerationHiddenNotice? {
        moderation.ledger.hiddenNotice(recipeID: viewModel.recipe.id, chefID: viewModel.recipe.chef.id, chefUsername: viewModel.recipe.chef.username)
    }

    @ViewBuilder private var remindersMenuItems: some View {
        if hasIngredientsToSendToReminders {
            Button {
                sendIngredientsToReminders()
            } label: {
                Label("Send to Reminders", systemImage: "checklist")
            }
            .accessibilityIdentifier("recipeDetail.remindersSend")
            Button {
                remindersSender.chooseList()
            } label: {
                Label(remindersListMenuTitle, systemImage: "list.bullet")
            }
        }
    }

    private var hasIngredientsToSendToReminders: Bool {
        viewModel.recipe.steps.contains { !$0.ingredients.isEmpty }
    }

    private var remindersListMenuTitle: String {
        remindersSender.currentListTitle.map { "Reminders list: \($0)" } ?? "Choose Reminders list"
    }

    private func sendIngredientsToReminders() {
        remindersSender.send(
            ingredients: ReminderIncomingIngredient.fromRecipe(
                viewModel.recipe.steps.flatMap(\.ingredients),
                scaleFactor: shoppingScaleFactor
            ),
            source: ReminderSource(id: viewModel.recipe.id, label: viewModel.recipe.title)
        )
    }

    /// The shell's Actions menu steps aside on the recipe page, so its Search All moves here. Phones have the
    /// Search tab instead.
    private var showsSearchAllInMore: Bool {
#if os(iOS)
        guestSignIn == nil && horizontalSizeClass == .regular
#else
        guestSignIn == nil
#endif
    }

    private var hasMoreRecipeActions: Bool {
        hasAction(.logCook) || hasAction(.fork) || hasAction(.makeVariation) || hasIngredientsToSendToReminders
            || viewModel.ownerTools.isVisible || canModerate || (planner != nil && serverHasMealPlanner)
    }

    private var stepsSection: some View {
        KitchenTableSection(eyebrow: "Cook mode", title: "Steps", meta: "Tap ingredients as you go") {
            if viewModel.stepSections.isEmpty {
                Text("No steps added yet")
                    .font(KitchenTableTheme.bodyNote)
                    .foregroundStyle(KitchenTableTheme.ink2)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 18)
            } else {
                let currentStepID = pageCook.pageCurrentStepID
                ForEach(viewModel.stepSections) { section in
                    recipeStepSection(section, isLast: section.id == viewModel.stepSections.last?.id, isCurrent: section.id == currentStepID)
                        .ouroScrollMark(section.id)
                }
            }
        } accessory: {
            stepsClearProgress
        }
        // Scaling rolls every amount to its new value.
        .kitchenAnimation(.snappy, value: shoppingScaleFactor)
    }
    /// The step's ingredients as the web shows them: unchecked first, checked ones sunk to the bottom, each
    /// group in the step's own order.
    private func orderedIngredients(_ ingredients: [RecipeDetailIngredientRow]) -> [RecipeDetailIngredientRow] {
        CheckedIngredientOrder.ordered(ingredients, checkedIDs: checkedRecipeIngredientIDs)
    }

    private func recipeStepSection(_ section: RecipeDetailStepSection, isLast: Bool, isCurrent: Bool) -> some View {
        VStack(alignment: .leading, spacing: KitchenTableTheme.stepBlockSpacing) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    stepEyebrow(section, isCurrent: isCurrent)
                    if let title = section.title, !title.isEmpty {
                        Text(title)
                            .font(KitchenTableTheme.stepTitle)
                            .foregroundStyle(KitchenTableTheme.ink)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                // Web sets "You are here" beside the step's time (`StepCard.tsx`); the step's name keeps its own line here.
                // At the accessibility sizes the cues stack, as Clear progress drops under its heading below.
                if section.durationLabel != nil || isCurrent {
                    if dynamicTypeSize.isAccessibilitySize {
                        VStack(alignment: .leading, spacing: 8) {
                            stepCues(section, isCurrent: isCurrent)
                        }
                    } else {
                        HStack(alignment: .center, spacing: 10) {
                            stepCues(section, isCurrent: isCurrent)
                        }
                    }
                }
            }

            if !section.dependencies.isEmpty || !section.ingredients.isEmpty {
                let ingredients = orderedIngredients(section.ingredients)
                VStack(alignment: .leading, spacing: 0) {
                    Text("Ingredients")
                        .kitchenEyebrow(KitchenTableTheme.ink2)
                        .padding(.bottom, KitchenTableTheme.Checklist.headingGap)

                    // Step outputs stay above the ingredients in their own order, as on the web.
                    ForEach(section.dependencies) { dependency in
                        RecipeStepChecklistRow(
                            title: dependency.label,
                            note: "Step output",
                            amount: "",
                            isChecked: dependencyIsChecked(dependency.id),
                            showsSeparator: !(ingredients.isEmpty && dependency.id == section.dependencies.last?.id),
                            accessibilityID: "recipeDetail.stepOutput",
                            toggle: { toggleDependency(id: dependency.id) }
                        )
                    }

                    ForEach(ingredients) { ingredient in
                        RecipeStepChecklistRow(
                            title: ingredient.name,
                            note: ingredient.aisleLabel,
                            amount: ingredient.quantityText(scaleFactor: shoppingScaleFactor, unitSystem: unitSystem),
                            isChecked: ingredientIsChecked(ingredient.id),
                            showsSeparator: ingredient.id != ingredients.last?.id,
                            accessibilityID: "recipeDetail.ingredient",
                            toggle: { toggleIngredient(id: ingredient.id) }
                        )
                        .kitchenIngredientAddToList(isAvailable: hasAction(.addToShoppingList)) {
                            addIngredientToList(ingredient)
                        }
                    }
                }
                .accessibilityElement(children: .contain)
            }

            Text(section.body)
                .font(KitchenTableTheme.bodyNote)
                .foregroundStyle(KitchenTableTheme.ink)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, KitchenTableTheme.stepSpacing)
        .overlay(alignment: .bottom) {
            if !isLast {
                Rectangle()
                    .fill(KitchenTableTheme.hairline.opacity(0.35))
                    .frame(height: 1)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("recipeDetail.step.\(section.stepNumber)")
    }

    private func stepEyebrow(_ section: RecipeDetailStepSection, isCurrent: Bool) -> some View {
        // Web's recipe page sets "STEP 1" in `--sj-ink-soft`, and in brass on the step the cook is on (`StepCard.tsx`).
        Text("Step \(section.stepNumber)")
            .kitchenEyebrow(isCurrent ? KitchenTableTheme.brass : KitchenTableTheme.ink2)
            .accessibilityLabel("Step \(section.stepNumber)")
    }

    @ViewBuilder private func stepCues(_ section: RecipeDetailStepSection, isCurrent: Bool) -> some View {
        if let durationLabel = section.durationLabel {
            RecipeStepDurationCue(durationLabel: durationLabel)
        }
        if isCurrent {
            youAreHere
        }
    }

    /// Web's "You are here" (`StepCard.tsx`): the step the cook is on, once they have started
    /// (`CookModeProgress.pageCurrentStepID`).
    private var youAreHere: some View {
        Text("You are here")
            .kitchenEyebrow(KitchenTableTheme.brass)
            .accessibilityIdentifier("recipeDetail.youAreHere")
    }

    /// Saved, over the cookbooks, as on the website. A recipe can be in both.
    private func savedRow(inSaved: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            saveRow(title: "Saved recipes", isSaved: inSaved, id: "recipeDetail.save.saved") {
                runAction(.setInSaved(!inSaved, clientMutationID: clientMutationID(prefix: inSaved ? "remove-saved" : "keep-saved")))
            }
            saveFailureBanner(under: .saved)
            Text("Only you see this. Add it to a cookbook too, if you like.")
                .font(KitchenTableTheme.uiLabel)
                .foregroundStyle(KitchenTableTheme.ink2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Says a save failed where it was tried; the row's own button tries again.
    @ViewBuilder private func saveFailureBanner(under row: RecipeSaveFailure.Row) -> some View {
        if let saveFailure, saveFailure.row == row {
            OuroBanner(saveFailure.title, description: saveFailure.message, tone: .destructive)
                .accessibilityIdentifier("recipeDetail.save.failure")
        }
    }

    private func saveRow(title: String, isSaved: Bool, id: String, change: @escaping () -> Void) -> some View {
        HStack {
            Label(title, systemImage: isSaved ? "checkmark.circle.fill" : "circle")
                .font(KitchenTableTheme.bodyNote)
                .foregroundStyle(isSaved ? KitchenTableTheme.herb : .secondary)

            Spacer()

            Button(action: change) {
                Label(isSaved ? "Remove" : "Save", systemImage: isSaved ? "minus.circle" : "plus.circle")
            }
            .buttonStyle(.bordered)
            .accessibilityLabel(isSaved ? "Remove from \(title)" : "Save to \(title)")
            .accessibilityIdentifier(id)
        }
        .padding(.vertical, 6)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(KitchenTableTheme.hairline.opacity(0.35))
                .frame(height: 1)
        }
    }

    /// Kept in Saved or in one of the cook's cookbooks.
    private var isKept: Bool {
        inSaved == true || viewModel.cookbookSave.availableCookbooks.contains { isCookbookSaved($0.id) }
    }

    private var cookbookSave: some View {
        KitchenTableSection(title: "Save to Cookbook") {
            ForEach(viewModel.cookbookSave.availableCookbooks) { cookbook in
                let isSaved = isCookbookSaved(cookbook.id)
                saveRow(title: cookbook.title, isSaved: isSaved, id: "recipeDetail.save.cookbook") {
                    if isSaved {
                        runAction(.removeFromCookbook(
                            cookbookID: cookbook.id,
                            clientMutationID: clientMutationID(prefix: "remove-cookbook")
                        ))
                    } else {
                        runAction(.saveToCookbook(
                            cookbookID: cookbook.id,
                            clientMutationID: clientMutationID(prefix: "save-cookbook")
                        ))
                    }
                }
                saveFailureBanner(under: .cookbook(id: cookbook.id))
            }

            if hasIngredientsInShoppingList {
                Label("Ingredients are on your shopping list", systemImage: "checklist")
                    .font(KitchenTableTheme.uiLabel)
                    .foregroundStyle(KitchenTableTheme.herb)
            }
        }
    }

    @ViewBuilder private func cookLogView(showsHeader: Bool) -> some View {
        // With no account there is nothing to log here, so with no cooks there is no section.
        if guestSignIn == nil || !viewModel.spoonSummary.rows.isEmpty {
            loggedCooks(showsHeader: showsHeader)
        }
    }

    private func loggedCooks(showsHeader: Bool) -> some View {
        SpoonCookLogView(
            viewModel: spoonCookLogViewModel(viewModel, viewModel.spoonSummary),
            showsHeader: showsHeader,
            draft: spoonCookLogDraft(viewModel),
            actionDidPlan: performSpoonCookLogAction,
            draftDidChange: { draft in
                recordSpoonCookLogDraft(draft, viewModel.id)
            },
            logDidFinish: { logged in
                finishSpoonCookLogDraft(logged, viewModel.id)
            },
            conflictDidRequestReview: discardSpoonCookLogConflict,
            onDismissOfflineIndicator: onDismissOfflineIndicator
        )
        .id(viewModel.id)
    }

    @ViewBuilder private var ownerToolsMenuItems: some View {
        if let editRoute = viewModel.ownerTools.editRoute {
            Button {
                openRoute(editRoute)
            } label: {
                Label("Edit recipe", systemImage: "pencil")
            }
            .accessibilityIdentifier("recipeDetail.edit")
            if organizing != nil {
                Button {
                    isOrganizeSheetPresented = true
                } label: {
                    Label("Organize", systemImage: "tag")
                }
                .accessibilityIdentifier("recipeDetail.organize")
            }
        }

        if let coverControlsRoute = viewModel.ownerTools.coverControlsRoute {
            Button {
                openRoute(coverControlsRoute)
            } label: {
                Label("Manage covers", systemImage: "photo.on.rectangle")
            }
        }

        if let deleteConfirmation = viewModel.ownerTools.deleteConfirmation {
            Button(role: .destructive) {
                activeConfirmationDialog = RecipeActionConfirmationDialog(
                    prompt: deleteConfirmation,
                    clientMutationID: clientMutationID(prefix: "delete-recipe")
                )
            } label: {
                Label("Delete", systemImage: "trash")
            }
        }
    }

    @ViewBuilder private var offlineIndicator: some View {
        let display = viewModel.offlineIndicator.display.honoringShellDismissal(shellOfflineIndicatorDisplay)
        if display != .synced {
            OfflineStatusView(display: display, onDismiss: onDismissOfflineIndicator)
        }
    }

    @ViewBuilder private var actionStatus: some View {
        if let actionStatusMessage {
            Label(actionStatusMessage, systemImage: "checkmark.circle")
                .font(KitchenTableTheme.uiLabel)
                .foregroundStyle(KitchenTableTheme.herb)
                .accessibilityIdentifier("recipeDetail.status")
        } else if let actionErrorMessage {
            Label(actionErrorMessage, systemImage: "exclamationmark.triangle")
                .font(KitchenTableTheme.uiLabel)
                .foregroundStyle(KitchenTableTheme.tomato)
                .accessibilityIdentifier("recipeDetail.status")
        }
    }

    private func hasAction(_ id: RecipeDetailActionID) -> Bool {
        viewModel.actions.availableActionIDs.contains(id)
    }

    private func cookbookTitle(for action: RecipeAction) -> String? {
        switch action {
        case .saveToCookbook(let id, _), .removeFromCookbook(let id, _):
            viewModel.cookbookSave.availableCookbooks.first { $0.id == id }?.title
        case .fork, .setInSaved, .deleteRecipe:
            nil
        }
    }

    /// Under its row while the Save sheet is open, and otherwise on the page, which the sheet would cover.
    private func showFailure(of action: RecipeAction, reason: String? = nil, error: (any Error)? = nil) {
        if isCookbookSaveSheetPresented,
           let failure = RecipeSaveFailure(action, cookbookTitle: cookbookTitle(for: action), reason: reason, error: error) {
            withOuroAnimation(.layout, reduceMotion: accessibilityReduceMotion) { saveFailure = failure }
        } else {
            actionStatusMessage = nil
            actionErrorMessage = reason ?? "Could not update recipe."
        }
    }

    private func runAction(_ action: RecipeAction) {
        Task {
            withOuroAnimation(.layout, reduceMotion: accessibilityReduceMotion) { saveFailure = nil }
            do {
                let plan = try actionPlanner(viewModel, currentActionContext).plan(action)
                if let prompt = plan.confirmationPrompt {
                    activeConfirmationDialog = RecipeActionConfirmationDialog(
                        prompt: prompt,
                        clientMutationID: action.clientMutationID
                    )
                    return
                }
                if let blockedReason = plan.blockedReason {
                    showFailure(of: action, reason: blockedReason)
                    return
                }
                try await performRecipeAction(plan)
                applyLocalSuccess(for: action)
                actionErrorMessage = nil
                actionStatusMessage = successMessage(for: action)
                if shouldNavigateAfterSuccess(for: action), let successRoute = plan.successRoute {
                    openRoute(successRoute)
                }
            } catch {
                showFailure(of: action, error: error)
            }
        }
    }

    private func addRecipeIngredients() {
        let shoppingListMetadata = viewModel.actions.shoppingListMetadata
        let action: ShoppingSurfaceAction = .addRecipeIngredients(
            recipeID: shoppingListMetadata.recipeID,
            scaleFactor: shoppingScaleFactor,
            recipeIngredients: viewModel.recipe.steps.flatMap(\.ingredients),
            clientMutationID: clientMutationID(prefix: "shopping-recipe")
        )
        runShoppingAction(action)
    }

    /// One ingredient onto the shopping list at the page's scale, from its row's context menu or accessibility action.
    private func addIngredientToList(_ ingredient: RecipeDetailIngredientRow) {
        runShoppingAction(.addItem(
            name: ingredient.name,
            quantity: ingredient.quantity * shoppingScaleFactor,
            unit: ingredient.unit,
            categoryKey: nil,
            iconKey: nil,
            clientMutationID: clientMutationID(prefix: "shopping-ingredient")
        ), oneItemNamed: ingredient.name)
    }

    /// `oneItemNamed` is set when a single ingredient is added from its row; the status then names it.
    private func runShoppingAction(_ action: ShoppingSurfaceAction, oneItemNamed: String? = nil) {
        let createdAt = timestamp()
        Task {
            do {
                let plan = try ShoppingSurfaceViewModel(
                    shoppingList: shoppingViewModel.shoppingList,
                    queuedMutations: shoppingViewModel.queuedMutations,
                    conflicts: shoppingViewModel.conflicts,
                    connectivity: shoppingViewModel.connectivity,
                    now: { createdAt }
                ).plan(action)
                let outcome = try await performShoppingAction(plan)
                actionErrorMessage = nil
                // One ingredient on the list doesn't make the whole recipe "In list".
                if let oneItemNamed {
                    actionStatusMessage = IngredientAddedCopy.status(name: oneItemNamed, queuedForSync: outcome == .queuedForSync)
                } else {
                    localHasIngredientsInShoppingList = true
                    actionStatusMessage = IngredientAddedCopy.recipeStatus(
                        ingredientCount: stepIngredientCount,
                        scale: shoppingScaleFactor,
                        queuedForSync: outcome == .queuedForSync
                    )
                }
            } catch {
                actionStatusMessage = nil
                actionErrorMessage = ShoppingChangeFailure.awayFromList(action, recipeTitle: viewModel.recipe.title, error: error)
            }
        }
    }

    private func clientMutationID(prefix: String) -> String {
        "native-\(prefix)-\(safeIdentifier(timestamp()))-\(UUID().uuidString.lowercased())"
    }

    private func timestamp() -> String {
        ISO8601DateFormatter().string(from: Date())
    }

    private func safeIdentifier(_ value: String) -> String {
        value.map { character in
            character.isLetter || character.isNumber ? String(character) : "-"
        }.joined()
    }

    private var currentSavedCookbookIDs: Set<String> {
        localSavedCookbookIDs ?? viewModel.cookbookSave.savedCookbookIDs
    }

    private var currentActionContext: RecipeDetailContext {
        RecipeDetailContext(
            currentChefID: viewModel.actionContext.currentChefID,
            availableCookbooks: viewModel.actionContext.availableCookbooks,
            savedInCookbookIDs: currentSavedCookbookIDs,
            hasIngredientsInShoppingList: hasIngredientsInShoppingList,
            now: viewModel.actionContext.now,
            isGuest: viewModel.actionContext.isGuest
        )
    }

    private var hasIngredientsInShoppingList: Bool {
        localHasIngredientsInShoppingList ?? viewModel.hasIngredientsInShoppingList
    }

    private func isCookbookSaved(_ cookbookID: String) -> Bool {
        currentSavedCookbookIDs.contains(cookbookID)
    }

    private func syncSavedCookbookStateIfNeeded() {
        if localSavedCookbookIDs == nil {
            localSavedCookbookIDs = viewModel.cookbookSave.savedCookbookIDs
        }
    }

    private func syncShoppingStateIfNeeded() {
        if localHasIngredientsInShoppingList == nil {
            localHasIngredientsInShoppingList = viewModel.hasIngredientsInShoppingList
        }
    }

    private var stepIngredientCount: Int {
        viewModel.stepSections.reduce(0) { total, section in
            total + section.ingredients.count
        }
    }

    private func ingredientIsChecked(_ id: String) -> Bool {
        checkedRecipeIngredientIDs.contains(id)
    }

    private func dependencyIsChecked(_ id: String) -> Bool {
        checkedRecipeStepDependencyIDs.contains(id)
    }

    /// A checked ingredient moves to the bottom of its step with the web's spring, or at once with Reduce Motion.
    private func toggleIngredient(id: String) {
        let previous = pageCook
        withAnimation(KitchenTableTheme.Checklist.reorder(reduceMotion: accessibilityReduceMotion)) {
            var checks = recipePageChecks
            checks.toggleIngredient(id)
            checkedRecipeIngredientIDs = checks.checkedIngredientIDs
        }
        recordCheck(from: previous)
    }

    private func toggleDependency(id: String) {
        let previous = pageCook
        var checks = recipePageChecks
        checks.toggleDependency(id)
        checkedRecipeStepDependencyIDs = checks.checkedStepDependencyIDs
        recordCheck(from: previous)
    }

    /// A check the cook makes on this page is the cook's own, as in cook mode: the progress records it, and one that
    /// completes a timed step starts its timer after the pause (`CookModeSessionCenter.pageChecksChanged`).
    private func recordCheck(from previous: CookModeProgress) {
        guard let cookLink else {
            return
        }
        let next = previous.applyingPageChecks(recipePageChecks, updatedAt: timestamp())
        guard next != previous else {
            return
        }
        cookLink.record(next)
        let recipe = viewModel.recipe
        CookModeSessionCenter.shared.pageChecksChanged(
            recipe: recipe,
            from: previous,
            to: next,
            progress: { cookLink.saved(recipe.id).map { CookModeProgress.current(for: recipe, saved: $0, startedAt: $0.startedAt) } },
            record: cookLink.record,
            failed: { actionErrorMessage = $0 }
        )
    }

    /// The cook's progress as the recipe now stands: what cook mode and this page share.
    private var pageCook: CookModeProgress {
        CookModeProgress.current(for: viewModel.recipe, saved: cookLink?.saved(viewModel.id), startedAt: timestamp())
    }

    /// The page's checks and scale as Core reads them (`RecipePageChecks`), so Reins and the page share one rule.
    private var recipePageChecks: RecipePageChecks {
        RecipePageChecks(scaleFactor: shoppingScaleFactor, checkedIngredientIDs: checkedRecipeIngredientIDs, checkedStepDependencyIDs: checkedRecipeStepDependencyIDs)
    }

    private var hasRecipeProgress: Bool {
        recipePageChecks.hasProgress
    }

    /// Clear progress takes every check off, so checks can start each step's timer once again. The scale and the step
    /// stay as they are, here and on the cook's other devices.
    private func clearRecipeProgress() {
        checkedRecipeIngredientIDs = []
        checkedRecipeStepDependencyIDs = []
        cookLink?.record(pageCook.clearingProgress(at: timestamp()))
    }

    /// The cook's checks and scale, as cook mode left them. Loading them is not the cook checking anything, so it starts
    /// no timer.
    private func loadRecipeProgress() {
        guard cookLink != nil else {
            return
        }
        let progress = RecipePageChecks(cook: pageCook)
        shoppingScaleFactor = progress.scaleFactor
        checkedRecipeIngredientIDs = progress.checkedIngredientIDs
        checkedRecipeStepDependencyIDs = progress.checkedStepDependencyIDs
    }

    /// Opened from the plan, the recipe shows what was planned, unless a cook of it is under way. The page also appears
    /// again on coming back to its tab or closing a page over it: then the plan has nothing new to say, and an offer made
    /// earlier stays until the cook takes it or leaves the recipe (`ouroKeptPage` forgets it).
    private func usePlannedServings() {
        guard let planned = planner?.takeServings(for: viewModel.id) else {
            return
        }
        offeredServings = nil
        switch planned.use(in: pageCook) {
        case .apply: shoppingScaleFactor = planned.scaleFactor
        case .offer: offeredServings = planned
        case .nothing: break
        }
    }

    private func persistRecipeProgress() {
        persistRecipeProgress(
            scaleFactor: shoppingScaleFactor,
            checkedIngredientIDs: checkedRecipeIngredientIDs,
            checkedStepDependencyIDs: checkedRecipeStepDependencyIDs
        )
    }

    /// The page's scale and checks into the cook's progress, which keeps them for cook mode, the next visit, a relaunch
    /// and the cook's other devices.
    private func persistRecipeProgress(
        scaleFactor: Double,
        checkedIngredientIDs: Set<String>,
        checkedStepDependencyIDs: Set<String>
    ) {
        guard let cookLink else {
            return
        }
        let cook = pageCook
        let next = cook.applyingPageChecks(
            RecipePageChecks(
                scaleFactor: scaleFactor,
                checkedIngredientIDs: checkedIngredientIDs,
                checkedStepDependencyIDs: checkedStepDependencyIDs
            ),
            updatedAt: timestamp()
        )
        if next != cook {
            cookLink.record(next)
        }
    }

    private func normalizedScaleFactor(_ value: Double) -> Double {
        RecipePageProgressSnapshot.normalizedScaleFactor(value)
    }

    private func applyLocalSuccess(for action: RecipeAction) {
        var nextIDs = currentSavedCookbookIDs
        switch action {
        case .saveToCookbook(let cookbookID, _):
            nextIDs.insert(cookbookID)
        case .removeFromCookbook(let cookbookID, _):
            nextIDs.remove(cookbookID)
        case .fork, .deleteRecipe, .setInSaved:
            break
        }
        localSavedCookbookIDs = nextIDs
    }

    private func successMessage(for action: RecipeAction) -> String {
        switch action {
        case .setInSaved(true, _):
            "Saved"
        case .setInSaved(false, _):
            "Removed from Saved"
        case .saveToCookbook:
            "Saved to cookbook"
        case .removeFromCookbook:
            "Removed from cookbook"
        case .fork:
            "Variation started"
        case .deleteRecipe:
            "Recipe deleted"
        }
    }

    private func shouldNavigateAfterSuccess(for action: RecipeAction) -> Bool {
        switch action {
        case .fork, .deleteRecipe:
            true
        case .setInSaved, .saveToCookbook, .removeFromCookbook:
            false
        }
    }
}

// MARK: - Cookbook spread

extension RecipeDetailView {
    /// The recipe stood half-open on the counter: the method on the half above the fold, facing the cook, and the
    /// selected step's ingredients on the half below it (every step's, grouped, until one is picked). Nothing sits
    /// on the fold.
    fileprivate func recipeTabletop(_ layout: TabletopLayout) -> some View {
        let index = RecipeSpreadIngredientIndex(stepSections: viewModel.stepSections)
        let selected = spreadSelection.selectedStepID.flatMap { index.group(forStepID: $0) }
        return VStack(spacing: 0) {
            ScrollView {
                spreadMethodPage(index: index)
                    .padding(.horizontal, KitchenTableTheme.pagePadding + 4)
                    .padding(.vertical, 16)
            }
            .ouroKeepsScroll(Self.methodPlace, position: $spreadMethodScrollPosition)
            .frame(height: CGFloat(layout.top?.height ?? 0))
            .accessibilityIdentifier("recipeTabletop.method")

            Color.clear
                .frame(height: CGFloat(layout.fold?.height ?? 0))
                .accessibilityHidden(true)

            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if let selected {
                        spreadIngredientGroup(selected, isHighlighted: true)
                    } else if index.isEmpty {
                        Text("No ingredients added yet")
                            .font(KitchenTableTheme.uiLabel)
                            .foregroundStyle(KitchenTableTheme.ink2)
                    } else {
                        Text("Tap a step to see what it needs")
                            .font(KitchenTableTheme.uiLabel)
                            .foregroundStyle(KitchenTableTheme.ink2)
                        ForEach(index.groups) { group in
                            spreadIngredientGroup(group, isHighlighted: false)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, KitchenTableTheme.pagePadding + 4)
                .padding(.vertical, 16)
            }
            // Its own place: this half can show one step's ingredients, the spread's page always shows them all.
            .keepsScroll("recipe.tabletopIngredients", ofStep: selected == nil ? nil : spreadSelection.selectedStepID)
            .frame(height: CGFloat(layout.bottom?.height ?? 0))
            .background(KitchenTableTheme.raised)
            .accessibilityIdentifier("recipeTabletop.ingredients")
        }
        .background(KitchenTableTheme.page.ignoresSafeArea())
    }

    /// The recipe laid open like a cookbook. The left page holds the title, cover, yield and every ingredient
    /// grouped under the step that uses it; the right page holds the method. The pages scroll on their own.
    /// Tapping a step highlights its ingredients on the left page and brings them into view; tapping an
    /// ingredient group's heading selects its step on the right.
    fileprivate func recipeSpread(_ layout: BookSpreadLayout) -> some View {
        let index = RecipeSpreadIngredientIndex(stepSections: viewModel.stepSections)
        return KitchenTableSpread(layout: layout) {
            ScrollView {
                spreadIngredientPage(index: index, pageWidth: CGFloat(layout.leadingPage?.width ?? 0))
                    .spreadPagePadding(.leading)
            }
            .ouroKeepsScroll("recipe.ingredients", position: $spreadIngredientScrollPosition)
            .accessibilityIdentifier("recipeSpread.ingredientsPage")
        } trailing: {
            ScrollView {
                spreadMethodPage(index: index)
                    .spreadPagePadding(.trailing)
            }
            .ouroKeepsScroll(Self.methodPlace, position: $spreadMethodScrollPosition)
            .accessibilityIdentifier("recipeSpread.methodPage")
        }
#if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
#endif
        .onChange(of: viewModel.id) { _, _ in
            spreadSelection.clear()
        }
    }

    private func spreadIngredientPage(index: RecipeSpreadIngredientIndex, pageWidth: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 22) {
            offlineIndicator
            // The left page opens on the cover too: the photo, or the initial tile when there is none.
            recipeHeroCover(coverImageURL: realCoverURL)
                .frame(maxWidth: .infinity)
                .frame(height: CGFloat(BookSpreadLayout.coverHeight(pageWidth: Double(pageWidth))))
                .clipShape(RoundedRectangle(cornerRadius: KitchenTableTheme.Radius.photo, style: .continuous))
                .accessibilityElement(children: .ignore)
                .accessibilityAddTraits(.isImage)
                .accessibilityLabel(coverAccessibilityLabel)
                .accessibilityIdentifier("recipeDetail.cover")
            recipeMasthead
            spreadIngredientList(index: index)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .coordinateSpace(name: Self.spreadContentSpace)
    }

    private var spreadIngredientHeading: some View {
        Text("Ingredients")
            .font(KitchenTableTheme.sectionTitle)
            .foregroundStyle(KitchenTableTheme.ink)
            .lineLimit(1)
            .minimumScaleFactor(0.4)
            .accessibilityAddTraits(.isHeader)
    }

    @ViewBuilder private func spreadIngredientList(index: RecipeSpreadIngredientIndex) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            // The heading and Clear progress share a line; at the accessibility sizes, in the narrow ingredient
            // column, Clear progress drops under the heading, which as one word scales down on its line rather than
            // breaking into "Ingredie / nts".
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    spreadIngredientHeading
                    if hasRecipeProgress {
                        stepsClearProgress
                    }
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    spreadIngredientHeading
                    Spacer(minLength: 0)
                    stepsClearProgress
                }
            }
            Text(index.isEmpty ? "No ingredients added yet" : "Grouped by the step that uses them")
                .font(KitchenTableTheme.uiLabel)
                .foregroundStyle(KitchenTableTheme.ink2)
        }
        .padding(.top, 6)

        ForEach(index.groups) { group in
            spreadIngredientGroup(group, isHighlighted: spreadSelection.isHighlighted(groupID: group.id, in: index))
                .ouroScrollMark(group.id)
                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(Self.spreadContentSpace)).minY } action: {
                    spreadOffsets[Self.spreadIngredientAnchor(group.id)] = $0
                }
        }
    }

    private func spreadIngredientGroup(_ group: RecipeSpreadIngredientGroup, isHighlighted: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                selectSpreadStep(group.id, scrollIngredients: false)
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(group.stepLabel)
                        .spreadRunningHead()
                    if let title = group.title {
                        Text(title)
                            .font(KitchenTableTheme.instructionBody.italic())
                            .foregroundStyle(KitchenTableTheme.ink)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                    Spacer(minLength: 0)
                }
                .frame(minHeight: KitchenTableTheme.minimumTouchTarget)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(group.accessibilityHeading)
            .accessibilityHint("Shows this step in the method.")
            .accessibilityAddTraits(.isHeader)

            ForEach(group.dependencies) { dependency in
                RecipeSpreadIngredientRow(
                    name: dependency.label,
                    amount: "",
                    note: "Step output",
                    isChecked: dependencyIsChecked(dependency.id),
                    toggle: { toggleDependency(id: dependency.id) }
                )
            }
            ForEach(orderedIngredients(group.ingredients)) { ingredient in
                RecipeSpreadIngredientRow(
                    name: ingredient.name,
                    amount: ingredient.quantityText(scaleFactor: shoppingScaleFactor, unitSystem: unitSystem),
                    note: ingredient.aisleLabel,
                    isChecked: ingredientIsChecked(ingredient.id),
                    toggle: { toggleIngredient(id: ingredient.id) }
                )
                .kitchenIngredientAddToList(isAvailable: hasAction(.addToShoppingList)) {
                    addIngredientToList(ingredient)
                }
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 4)
        .padding(.vertical, 4)
        .background(isHighlighted ? KitchenTableTheme.selectionWash : Color.clear)
        .overlay(alignment: .leading) {
            Rectangle()
                .fill(isHighlighted ? KitchenTableTheme.brass : KitchenTableTheme.hairline)
                .frame(width: isHighlighted ? 3 : 1)
        }
        .animation(accessibilityReduceMotion ? nil : .easeOut(duration: 0.2), value: isHighlighted)
        .accessibilityElement(children: .contain)
        .accessibilityValue(isHighlighted ? "Ingredients for the selected step" : "")
    }

    private func spreadMethodPage(index: RecipeSpreadIngredientIndex) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                // A running head is one line, except at accessibility sizes, where the whole title matters more.
                Text(viewModel.title)
                    .spreadRunningHead()
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                Text("Method")
                    .font(KitchenTableTheme.displayTitle)
                    .foregroundStyle(KitchenTableTheme.ink)
                    .accessibilityAddTraits(.isHeader)
                Text(spreadMethodSummary)
                    .font(KitchenTableTheme.uiLabel)
                    .foregroundStyle(KitchenTableTheme.ink2)
            }
            .padding(.bottom, 12)

            if viewModel.stepSections.isEmpty {
                Text("No steps added yet")
                    .font(KitchenTableTheme.bodyNote)
                    .foregroundStyle(KitchenTableTheme.ink2)
                    .padding(.vertical, 18)
            } else {
                let currentStepID = pageCook.pageCurrentStepID
                ForEach(viewModel.stepSections) { section in
                    spreadMethodStep(section, index: index, isCurrent: section.id == currentStepID)
                        .ouroScrollMark(section.id)
                        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(Self.spreadContentSpace)).minY } action: {
                            spreadOffsets[Self.spreadMethodAnchor(section.id)] = $0
                        }
                }
            }

            cookLogView(showsHeader: true)
                .ouroScrollMark(Self.cooksMark)
                .padding(.top, 28)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .coordinateSpace(name: Self.spreadContentSpace)
    }

    private var spreadMethodSummary: String {
        let count = viewModel.stepSections.count
        let steps = count == 1 ? "1 step" : "\(count) steps"
        let minutes = viewModel.stepSections.compactMap(\.durationMinutes).reduce(0, +)
        return minutes > 0 ? "\(steps) · about \(minutes) min" : steps
    }

    private func spreadMethodStep(_ section: RecipeDetailStepSection, index: RecipeSpreadIngredientIndex, isCurrent: Bool) -> some View {
        let isSelected = spreadSelection.isSelected(stepID: section.id)
        let gathers = index.group(forStepID: section.id) != nil
        return Button {
            selectSpreadStep(section.id, scrollIngredients: true)
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 16) {
                Text("\(section.stepNumber)")
                    .font(KitchenTableTheme.stepNumeral)
                    .foregroundStyle(isSelected ? KitchenTableTheme.brass : KitchenTableTheme.brass.opacity(0.62))
                    .frame(minWidth: 30, alignment: .trailing)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 8) {
                    if isCurrent {
                        youAreHere
                    }
                    if let title = section.title, !title.isEmpty {
                        // The step's name in Fraunces, as the recipe page and web set it.
                        Text(title)
                            .font(KitchenTableTheme.stepTitle)
                            .foregroundStyle(KitchenTableTheme.ink)
                    }
                    Text(section.body)
                        .font(KitchenTableTheme.instructionBody)
                        .foregroundStyle(KitchenTableTheme.ink)
                        .lineSpacing(3)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                    if let durationLabel = section.durationLabel {
                        RecipeStepDurationCue(durationLabel: durationLabel)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.vertical, 16)
            .padding(.horizontal, 12)
            .background(isSelected ? KitchenTableTheme.selectionWash : Color.clear)
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(KitchenTableTheme.hairline.opacity(0.35))
                    .frame(height: 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(accessibilityReduceMotion ? nil : .easeOut(duration: 0.2), value: isSelected)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(spreadStepAccessibilityLabel(section, isCurrent: isCurrent))
        .accessibilityHint(gathers ? "Highlights this step's ingredients." : "Selects this step.")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("recipeSpread.step.\(section.stepNumber)")
    }

    private func spreadStepAccessibilityLabel(_ section: RecipeDetailStepSection, isCurrent: Bool) -> String {
        var parts = ["Step \(section.stepNumber)"]
        if isCurrent {
            parts.append("you are here")
        }
        if let title = section.title, !title.isEmpty {
            parts.append(title)
        }
        parts.append(section.body)
        if let durationLabel = section.durationLabel {
            parts.append(durationLabel)
        }
        return parts.joined(separator: ", ")
    }

    private func selectSpreadStep(_ stepID: String, scrollIngredients: Bool) {
        let index = RecipeSpreadIngredientIndex(stepSections: viewModel.stepSections)
        spreadSelection.toggle(stepID: stepID)
        let target: String?
        if scrollIngredients {
            target = spreadSelection.highlightedGroupID(in: index).map(Self.spreadIngredientAnchor)
        } else {
            target = spreadSelection.isSelected(stepID: stepID) ? Self.spreadMethodAnchor(stepID) : nil
        }
        guard let target else {
            return
        }
        // Scroll the facing page once the highlight has rendered, so the two updates do not cancel each other.
        Task { @MainActor in
            await Task.yield()
            withAnimation(accessibilityReduceMotion ? nil : .easeInOut(duration: 0.3)) {
                // By measured offset, so the target sits just under the top of the page: scrolling to an ID left the
                // page where it was.
                guard let minY = spreadOffsets[target] else { return }
                let y = max(0, minY + Self.spreadPageTopPadding - 12)
                if scrollIngredients {
                    spreadIngredientScrollPosition.scrollTo(y: y)
                } else {
                    spreadMethodScrollPosition.scrollTo(y: y)
                }
            }
        }
    }

    private nonisolated static let spreadContentSpace = "spread.content"

    /// The steps are read on the phone's page, on the right of the spread and above a tabletop's fold: one place in the
    /// recipe, whichever shows it.
    private static let methodPlace = "recipe.method"
    private static let cooksMark = "recipe.cooks"

    private static var spreadPageTopPadding: CGFloat { 24 }

    private static func spreadIngredientAnchor(_ id: String) -> String {
        "spread.ingredients.\(id)"
    }

    private static func spreadMethodAnchor(_ id: String) -> String {
        "spread.method.\(id)"
    }
}

/// An ingredient on the left page of a recipe spread, set like a printed cookbook: the amount in its own
/// column, then the ingredient in serif. Tapping it checks it off, the same progress the single page keeps.
/// The column grows with the text size; when the amount's longest word would not fit it (and at every accessibility
/// size), the amount sits above the name instead, so a unit such as "tablespoons" never splits mid-word.
private struct RecipeSpreadIngredientRow: View {
    let name: String
    let amount: String
    let note: String?
    let isChecked: Bool
    let toggle: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .caption) private var amountColumnWidth: CGFloat = 72
    @State private var longestAmountWordWidth: CGFloat = 0

    private var amountPlacement: SpreadAmountColumn.Placement {
        SpreadAmountColumn.placement(
            longestWordWidth: longestAmountWordWidth,
            columnWidth: amountColumnWidth,
            isAccessibilitySize: dynamicTypeSize.isAccessibilitySize
        )
    }

    var body: some View {
        Button(action: toggle) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                KitchenCheckMark(isChecked: isChecked)
                    .frame(width: 24)
                if amountPlacement == .column {
                    amountText
                        .frame(width: amountColumnWidth, alignment: .leading)
                }
                VStack(alignment: .leading, spacing: 2) {
                    if amountPlacement == .aboveName, !amount.isEmpty {
                        amountText
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    KitchenIngredientText(name: name, note: note, isChecked: isChecked)
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: KitchenTableTheme.minimumTouchTarget)
            .contentShape(Rectangle())
            .background(alignment: .topLeading) { amountWordProbe }
        }
        .buttonStyle(OuroCheckboxPressStyle())
        .kitchenHaptic(.ingredientChecked, trigger: isChecked)
        .accessibilityLabel([name, amount, note ?? ""].filter { !$0.isEmpty }.joined(separator: ", "))
        .accessibilityValue(isChecked ? "used" : "not used")
        // The same identifier as the single page's rows, so a journey finds an ingredient in either layout.
        .accessibilityIdentifier("recipeDetail.ingredient")
    }

    /// Measures the amount's widest word at the current text size, unwrapped and out of sight.
    private var amountWordProbe: some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(SpreadAmountColumn.words(in: amount).enumerated()), id: \.offset) { _, word in
                Text(word)
                    .font(KitchenTableTheme.uiLabel)
                    .monospacedDigit()
                    .fixedSize()
            }
        }
        .hidden()
        .accessibilityHidden(true)
        .onGeometryChange(for: CGFloat.self, of: \.size.width) { longestAmountWordWidth = $0 }
    }

    private var amountText: some View {
        Text(amount)
            .font(KitchenTableTheme.uiLabel)
            .monospacedDigit()
            .foregroundStyle(KitchenTableTheme.ink2)
    }
}

private struct RecipeActionConfirmationDialog {
    let prompt: RecipeActionConfirmationPrompt
    let clientMutationID: String
}

/// What "Serves 4" opens: a stepper that scales every amount on the page, in place, and the units they are written
/// in, as web's scale popover sets Units under Scale.
private struct RecipeServesPopover: View {
    let serves: RecipeServes
    @Binding var scaleFactor: Double
    @Binding var unitSystem: UnitSystem

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Stepper {
                servesLabel
            } onIncrement: {
                increment()
            } onDecrement: {
                decrement()
            }
            .accessibilityIdentifier("recipe.serves.stepper")

            Text("Every amount on the page scales with it, and cook mode opens at it.")
                .font(KitchenTableTheme.meta)
                .foregroundStyle(KitchenTableTheme.ink2)
                .fixedSize(horizontal: false, vertical: true)

            if scaleFactor != 1 {
                Button("Back to the recipe's amounts") {
                    scaleFactor = 1
                }
                .font(KitchenTableTheme.control)
                .foregroundStyle(KitchenTableTheme.brass)
                .buttonStyle(.plain)
                .frame(minHeight: KitchenTableTheme.minimumTouchTarget)
                .kitchenTransition(.opacity)
            }

            // Web's Units control under Scale; the choice holds for every recipe, cook mode and the list. A menu, as
            // in cook mode and on the list: four segments ("Original", "Imperial") don't fit a phone's popover.
            LabeledContent {
                Picker("Units", selection: $unitSystem) {
                    ForEach(UnitSystem.allCases) { system in
                        Text(system.label).tag(system)
                    }
                }
                .pickerStyle(.menu)
                .labelsHidden()
                .tint(KitchenTableTheme.brass)
            } label: {
                Label("Units", systemImage: "ruler")
                    .font(KitchenTableTheme.control)
                    .foregroundStyle(KitchenTableTheme.ink)
            }
            .frame(minHeight: KitchenTableTheme.minimumTouchTarget)
            .accessibilityIdentifier("recipe.units")
        }
        .padding(20)
        .frame(minWidth: 280, idealWidth: 320, maxWidth: 360, alignment: .leading)
        .kitchenAnimation(.snappy, value: scaleFactor)
        .kitchenHaptic(.servingsStepped, trigger: scaleFactor)
        // Paper, so the page under the popover never shows through its words.
        .presentationBackground(KitchenTableTheme.page)
        .presentationCompactAdaptation(.popover)
    }

    private var servesLabel: some View {
        Text(serves.label(scale: scaleFactor))
            .font(KitchenTableTheme.sectionTitle)
            .foregroundStyle(KitchenTableTheme.ink)
            .monospacedDigit()
            .contentTransition(.numericText(value: scaleFactor))
            .fixedSize(horizontal: false, vertical: true)
    }

    // At the ends of the range the stepper's button does nothing; the label already shows the limit.
    private func increment() {
        scaleFactor = serves.steppedUp(scaleFactor)
    }

    private func decrement() {
        scaleFactor = serves.steppedDown(scaleFactor)
    }
}

/// The recipe page's photo and the paper sheet that rides up over its foot, matching the Kitchen's hero.
private enum RecipeHeroMetrics {
    static let sheetOverlap: CGFloat = 28
    static let sheetRadius: CGFloat = 28
    /// Save and Add to list at the default text size: a full touch target with room for the glass rim. It scales
    /// with Dynamic Type up to `maximumUtilityButtonSize`.
    static let utilityButtonSize: CGFloat = 52
    static let maximumUtilityButtonSize: CGFloat = 80
    /// The byline's chef photo, as web's medium avatar; it grows with the text up to the maximum.
    static let bylineAvatarSize: CGFloat = 40
    static let maximumBylineAvatarSize: CGFloat = 64
    /// The story's brass rule and the gap to its text, as web's 3 px left border and 1.25 rem padding.
    static let storyRuleWidth: CGFloat = 3
    static let storyRuleInset: CGFloat = 20

    /// A recipe with no photo opens on its initial tile, shorter than a photo as web's 20 rem placeholder is.
    static func tileHeight(isRegular: Bool) -> CGFloat {
#if os(macOS)
        280
#else
        isRegular ? 340 : 300
#endif
    }

    /// About half a phone's height, so the dish leads and the title still shows on the first screen.
    static func height(isRegular: Bool) -> CGFloat {
#if os(macOS)
        360
#else
        isRegular ? 480 : 420
#endif
    }
}

private extension View {
    /// A quiet glass circle for the page's secondary actions; Cook is the only filled button.
    func recipeGlassCircle() -> some View {
        buttonStyle(.plain)
            .font(.title3.weight(.semibold))
            .foregroundStyle(KitchenTableTheme.ink)
            .contentShape(Circle())
            .glassEffect(.regular.interactive(), in: Circle())
    }
}

/// An ingredient, or an earlier step's output, in a step's checklist, as web sets it: the check, the name in serif
/// with its aisle in muted serif under it, and the amount on the right. The separator starts under the text, not the
/// check. At accessibility text sizes the amount moves above the name.
private struct RecipeStepChecklistRow: View {
    let title: String
    let note: String?
    let amount: String
    let isChecked: Bool
    let showsSeparator: Bool
    let accessibilityID: String
    let toggle: () -> Void

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .title3) private var checkColumn = KitchenTableTheme.Checklist.checkColumn
    @ScaledMetric(relativeTo: .body) private var rowPadding = KitchenTableTheme.Checklist.rowVerticalPadding

    var body: some View {
        Button(action: toggle) {
            HStack(alignment: .firstTextBaseline, spacing: KitchenTableTheme.Checklist.columnGap) {
                KitchenCheckMark(isChecked: isChecked)
                    .frame(width: checkColumn, alignment: .center)

                rowText
                    .padding(.vertical, rowPadding)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .overlay(alignment: .bottom) {
                        if showsSeparator {
                            Rectangle()
                                .fill(KitchenTableTheme.ruleSoft)
                                .frame(height: KitchenTableTheme.hairlineWidth)
                        }
                    }
            }
            .frame(minHeight: KitchenTableTheme.minimumTouchTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(OuroCheckboxPressStyle())
        .kitchenHaptic(.ingredientChecked, trigger: isChecked)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(isChecked ? "used" : "not used")
        .accessibilityIdentifier(accessibilityID)
    }

    @ViewBuilder private var rowText: some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 4) {
                amountText
                nameAndNote
            }
        } else {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                nameAndNote
                Spacer(minLength: 0)
                amountText
                    .multilineTextAlignment(.trailing)
            }
        }
    }

    private var nameAndNote: some View {
        KitchenIngredientText(name: title, note: note, isChecked: isChecked, nameLineLimit: 2)
    }

    @ViewBuilder private var amountText: some View {
        if !amount.isEmpty {
            Text(amount)
                .font(KitchenTableTheme.uiLabel)
                .monospacedDigit()
                .contentTransition(.numericText())
                .foregroundStyle(KitchenTableTheme.ink2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var accessibilityLabel: String {
        [title, amount, note].compactMap { value in
            guard let value, !value.isEmpty else {
                return nil
            }
            return value
        }.joined(separator: ", ")
    }
}

struct RecipeStepDurationCue: View {
    let durationLabel: String

    var body: some View {
        Label("\(durationLabel) timer", systemImage: "timer")
            .font(KitchenTableTheme.uiLabel)
            .foregroundStyle(KitchenTableTheme.herb)
            .monospacedDigit()
            .lineLimit(1)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(KitchenTableTheme.vellum.opacity(0.58))
            .clipShape(Capsule(style: .continuous))
            .accessibilityLabel("\(durationLabel) timer")
    }
}

struct MobileActionFlow: View {
    private let primaryActions: AnyView
    private let secondaryActions: AnyView

    init<PrimaryActions: View, SecondaryActions: View>(
        @ViewBuilder primaryActions: () -> PrimaryActions,
        @ViewBuilder secondaryActions: () -> SecondaryActions
    ) {
        self.primaryActions = AnyView(primaryActions())
        self.secondaryActions = AnyView(secondaryActions())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            primaryActions
            secondaryActions
        }
    }
}

private extension RecipeAction {
    var clientMutationID: String {
        switch self {
        case .fork(let clientMutationID, _),
             .saveToCookbook(_, let clientMutationID),
             .removeFromCookbook(_, let clientMutationID),
             .setInSaved(_, let clientMutationID),
             .deleteRecipe(let clientMutationID, _):
            clientMutationID
        }
    }
}
