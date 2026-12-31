import Combine
import Foundation
import SpoonjoyCore
import OuroHX
import SwiftUI
#if os(iOS)
import UIKit
#else
import AppKit
#endif
#if os(iOS) && canImport(AlarmKit)
import ActivityKit
import AlarmKit
import AppIntents
#endif

struct CookModeRouteView: View {
    let recipeID: String
    let repository: any RecipeCatalogRepository
    let initialRecipe: Recipe?
    let progress: (Recipe) -> CookModeProgress
    let progressDidChange: (CookModeProgress) -> Void
    let cookModeOpened: (String) -> Void
    /// Where the recipe's cooks load from, for the reader's own next-time notes. Without it (signed out) there are none.
    let spoonRepository: (any SpoonCookLogRepository)?
    /// The reader's next-time notes, given the cooks loaded here.
    let nextTimeNotes: (Recipe, [RecipeDetailRecentSpoon]) -> [String]
    let serverCooksDidLoad: @MainActor ([RecipeDetailRecentSpoon]) async -> [RecipeDetailRecentSpoon]
    let shoppingViewModel: ShoppingSurfaceViewModel
    let performShoppingAction: @MainActor @Sendable (ShoppingSurfaceMutationPlan) async throws -> ShoppingSurfaceMutationOutcome
    let close: () -> Void

    @OuroKeptState private var recipe: Recipe?
    @State private var errorMessage: String?
    @State private var guestFailure: GuestRecipeFailure?
    @OuroKeptState private var loadedCooks: [RecipeDetailRecentSpoon] = []
    @Environment(\.recipeLayoutSetting) private var layoutSetting
    @Environment(\.guestSignIn) private var guestSignIn
    @Environment(\.scenePhase) private var scenePhase

    init(
        recipeID: String,
        repository: any RecipeCatalogRepository,
        initialRecipe: Recipe?,
        progress: @escaping (Recipe) -> CookModeProgress,
        progressDidChange: @escaping (CookModeProgress) -> Void = { _ in },
        cookModeOpened: @escaping (String) -> Void = { _ in },
        spoonRepository: (any SpoonCookLogRepository)? = nil,
        nextTimeNotes: @escaping (Recipe, [RecipeDetailRecentSpoon]) -> [String] = { _, _ in [] },
        serverCooksDidLoad: @escaping @MainActor ([RecipeDetailRecentSpoon]) async -> [RecipeDetailRecentSpoon] = { $0 },
        shoppingViewModel: ShoppingSurfaceViewModel,
        performShoppingAction: @escaping @MainActor @Sendable (ShoppingSurfaceMutationPlan) async throws -> ShoppingSurfaceMutationOutcome = { _ in .synced },
        close: @escaping () -> Void = {}
    ) {
        self.recipeID = recipeID
        self.repository = repository
        self.initialRecipe = initialRecipe
        self.progress = progress
        self.progressDidChange = progressDidChange
        self.cookModeOpened = cookModeOpened
        self.spoonRepository = spoonRepository
        self.nextTimeNotes = nextTimeNotes
        self.serverCooksDidLoad = serverCooksDidLoad
        self.shoppingViewModel = shoppingViewModel
        self.performShoppingAction = performShoppingAction
        self.close = close
        _recipe = OuroKeptState(wrappedValue: initialRecipe)
    }

    var body: some View {
        Group {
            if let recipe {
                CookModeView(
                    viewModel: CookModeViewModel(recipe: recipe, progress: restoredProgress(for: recipe)),
                    incomingProgress: restoredProgress(for: recipe),
                    nextTimeNotes: nextTimeNotes(recipe, loadedCooks),
                    progressDidChange: progressDidChange,
                    shoppingViewModel: shoppingViewModel,
                    performShoppingAction: performShoppingAction,
                    close: close
                )
            } else if let guestSignIn, let guestFailure {
                KitchenTableRouteErrorView(guest: guestFailure, systemImage: "fork.knife", signIn: guestSignIn) {
                    self.guestFailure = nil
                    errorMessage = nil
                    Task { await loadRecipe() }
                }
            } else if let errorMessage {
                KitchenTableRouteErrorView(message: errorMessage, systemImage: "fork.knife")
            } else {
                KitchenTableLoadingStateView(title: "Loading cook mode", subtitle: "Setting up the current step.", systemImage: "fork.knife")
            }
        }
        .task(id: recipeID) {
            // Asks the store to read this recipe's progress from the server at its next sync; it does not wait.
            cookModeOpened(recipeID)
            await loadRecipe()
        }
        // On its own, so the step never waits for the notes, and only when the cook's layout shows them.
        .task(id: layoutSetting.layout.notes ? recipeID : nil) {
            await loadCooks()
        }
        .onChange(of: scenePhase) { oldPhase, newPhase in
            // Coming back to cook mode reads the session again, so a step another device turned meanwhile shows, as the
            // web page reads it again when its tab is visible.
            if NativeSceneSyncPolicy.shouldSync(wasActive: oldPhase == .active, isActive: newPhase == .active) {
                cookModeOpened(recipeID)
            }
        }
    }

    @MainActor private func loadRecipe() async {
        do {
            let result = try await repository.recipeDetail(id: recipeID)
            recipe = result.recipe
            errorMessage = nil
        } catch {
            if recipe == nil {
                errorMessage = "We couldn't load this recipe for cook mode."
                guestFailure = GuestRecipeFailure(error)
            }
        }
    }

    @MainActor private func loadCooks() async {
        guard layoutSetting.layout.notes, let cooks = try? await spoonRepository?.fullCookLog(recipeID: recipeID) else {
            return
        }
        loadedCooks = await serverCooksDidLoad(cooks)
    }

    private func restoredProgress(for recipe: Recipe) -> CookModeProgress {
        let rawProgress = progress(recipe)
        guard !recipe.steps.isEmpty else {
            return rawProgress
        }
        return (try? CookModeProgress.restore(from: rawProgress.snapshot(), recipe: recipe)) ?? rawProgress
    }
}

struct CookModeView: View {
    private let recipe: Recipe
#if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
#endif
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityVoiceOverEnabled) private var accessibilityVoiceOverEnabled
    @Environment(\.openURL) private var openURL
    @Environment(\.guestSignIn) private var guestSignIn
    @Environment(\.recipeLayoutSetting) private var layoutSetting
    /// The hands-free mic. It listens only while this screen is open and frontmost and the cook turned it on.
    @StateObject private var voice = CookVoiceController(engine: CookVoiceEngines.make())
    /// A short line under the toolbar: what the mic listens for, what it heard, or why it can't listen.
    @State private var voiceNotice: CookVoiceNotice?
    /// Where the spread's step page starts, so the voice line sits over the step page, clear of the fold; 0 off the spread.
    @State private var voiceNoticeStepPageMinX: CGFloat = 0
    /// The cover glance's step title: display type twice the size of the page's, read from across the kitchen.
    @ScaledMetric(relativeTo: .largeTitle) private var coverGlanceTitleSize: CGFloat = 56
    /// True when the cover is wider than tall (the Duo turned on its side), so the ring sits beside the title and
    /// clears the pinned Next instead of scrolling under it.
    @State private var coverGlanceIsWide = false
    @ObservedObject private var stepTimers: CookStepTimerRegistry
    @State private var progress: CookModeProgress
    /// The units the cook picked here, on a recipe page or on the shopping list, kept on the device.
    @AppStorage(UnitSystem.storageKey) private var unitSystem: UnitSystem = .original
    @State private var shoppingStatusMessage: String?
    @State private var shoppingErrorMessage: String?
    /// The fold and hinge of a foldable, read from the system (iOS 27.1 SDK); empty everywhere else.
    @State private var foldReading = FoldReading()
    /// The step pager's drag. It springs back to rest by itself when the drag ends or is cancelled.
    @GestureState(resetTransaction: Transaction(animation: KitchenSpring.pageTurn.animation))
    private var pageDrag = CookPageDrag()
    @State private var pageTurnTapGuard = CookPageTurnTapGuard()
    /// True while a finger is on the pager. It resets when the finger lifts and when a scroll view takes the touch,
    /// which is when the guard's grace starts.
    @GestureState private var isTouchingPager = false
    /// Counts checks made by a tap here, so the check haptic plays for a check, not an uncheck or another device.
    @State private var localCheckCount = 0
    /// An auto-started timer that failed to set, by step, shown on that step's ring.
    @State private var autoStartErrors: [String: String] = [:]
    /// True after a foldable is folded shut mid-cook: the cover shows the step as a kitchen timer until it opens
    /// again or the cook asks for the whole step.
    @State private var showsCoverGlance = false
    /// How far the open-flat spread's page turn has run, 0 to 1. At rest it is 1.
    @State private var spreadTurnPhase: Double = 1
    @State private var spreadTurnIsForward = true
    /// True while the open-flat spread is on screen, so a turn plays in two halves around the step change.
    @State private var isShowingSpread = false
    /// True from the start of a two-half spread turn until it settles.
    @State private var spreadTurnInFlight = false
    /// The running two-half turn, cancelled when Cook mode closes so it never writes progress afterwards.
    @State private var spreadTurnTask: Task<Void, Never>?
    /// Names this screen to the session center, so a screen rebuilt mid-cook keeps the session.
    @State private var sessionToken = UUID()
    /// The spread's step page: how tall its window is, and where the step's text ends in it, so the timer ring takes
    /// the room that is left instead of running under the controls.
    @State private var spreadStepRoom: CGFloat = 0
    @State private var spreadStepTextBottom: CGFloat = 0
    nonisolated private static let spreadStepSpace = "cookSpread.stepPage.scroll"
    private let incomingProgress: CookModeProgress?
    private let nextTimeNotes: [String]
    /// The scale the recipe page shows. Cook mode opens at it, and a scale picked here goes back to the page.
    private let recipePageScale: Double?
    private let progressDidChange: (CookModeProgress) -> Void
    private let scaleDidChange: (Double) -> Void
    private let shoppingViewModel: ShoppingSurfaceViewModel
    private let performShoppingAction: @MainActor @Sendable (ShoppingSurfaceMutationPlan) async throws -> ShoppingSurfaceMutationOutcome
    private let close: () -> Void

    /// How much of the next step's page shows at the right edge, so the cook can see there is more.
    private static let pagePeek: CGFloat = 12
    private static let pageGap: CGFloat = 8
    private static let pageInset: CGFloat = 12

    init(
        viewModel: CookModeViewModel,
        incomingProgress: CookModeProgress? = nil,
        nextTimeNotes: [String] = [],
        recipePageScale: Double? = nil,
        progressDidChange: @escaping (CookModeProgress) -> Void = { _ in },
        scaleDidChange: @escaping (Double) -> Void = { _ in },
        shoppingViewModel: ShoppingSurfaceViewModel,
        performShoppingAction: @escaping @MainActor @Sendable (ShoppingSurfaceMutationPlan) async throws -> ShoppingSurfaceMutationOutcome = { _ in .synced },
        close: @escaping () -> Void = {}
    ) {
        recipe = viewModel.recipe
        _progress = State(initialValue: viewModel.progress)
        _stepTimers = ObservedObject(wrappedValue: CookModeSessionCenter.shared.stepTimers)
        self.incomingProgress = incomingProgress
        self.nextTimeNotes = nextTimeNotes
        self.recipePageScale = recipePageScale
        self.progressDidChange = progressDidChange
        self.scaleDidChange = scaleDidChange
        self.shoppingViewModel = shoppingViewModel
        self.performShoppingAction = performShoppingAction
        self.close = close
    }

    var body: some View {
        cookModeBody
        // Above the page, not over it: the line pushes the page down while it shows, so it never covers the step.
        .safeAreaInset(edge: .top, spacing: 0) {
            voiceNoticePill
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(KitchenTableTheme.page)
        .toolbar {
            ToolbarItem(placement: .principal) {
                stepProgressRail
            }
            ToolbarItem(placement: .primaryAction) {
                voiceMicButton
            }
            ToolbarItem(placement: .primaryAction) {
                cookMoreMenu
            }
        }
        .onChange(of: incomingProgress) { _, incoming in
            // Progress from another device arrives through the store. The step, scale and checked
            // ingredients follow it; completed steps stay as they are on this device. A change made
            // here has already reached the store, so it matches and is ignored.
            guard let incoming, !incoming.syncProgress.isSame(as: progress.syncProgress) else {
                return
            }
            progress = progress.applyingSyncProgress(
                incoming.syncProgress,
                updatedAt: incoming.updatedAt,
                cleared: incoming.clearedStepID != nil
            )
        }
        .keepsScreenAwake()
        .onAppear {
            voice.onCommand = { perform(voiceCommand: $0) }
        }
        .task {
            await playVoiceDemo()
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                // A window that comes forward on its own takes the session (Siri, the Live Activity).
                CookModeSessionCenter.shared.sceneBecameActive(token: sessionToken)
                voice.send(.sceneActive)
            case .background:
                CookModeSessionCenter.shared.sceneLeftActive(token: sessionToken)
                voice.send(.sceneBackground)
            default:
                CookModeSessionCenter.shared.sceneLeftActive(token: sessionToken)
                voice.send(.sceneInactive)
            }
        }
        .stopsVoiceWhenTheAppLeaves(voice)
        .onChange(of: voice.state) { _, state in
            voiceStateChanged(state)
        }
        .onDisappear {
            CookModeSessionCenter.shared.unregister(token: sessionToken, voiceOn: voice.state.isToggledOn)
            voice.send(.cookModeClosed)
            spreadTurnTask?.cancel()
            spreadTurnTask = nil
        }
        .kitchenHaptic(.stepTurned, trigger: progress.currentStepID)
        .kitchenHaptic(.ingredientChecked, trigger: localCheckCount)
        .kitchenHaptic(.timerStarted, trigger: runningTimerCount) { before, after in after > before }
        .kitchenHaptic(.cookFinished, trigger: isFinished) { _, finished in finished }
        .onAppear(perform: normalizeProgressForCurrentRecipe)
        .onAppear(perform: startOverWhenFinished)
        .onAppear(perform: openAtRecipePageScale)
        .onChange(of: isTouchingPager) { _, touching in
            if !touching {
                pageTurnTapGuard.touchEnded()
            }
        }
        .onChange(of: progress.scaleFactor) { _, scale in
            scaleDidChange(scale)
        }
        .onAppear(perform: registerCookModeSession)
        .onChange(of: progress) { _, _ in
            CookModeSessionCenter.shared.publishSession()
        }
        .cookModeStepAnnotation(viewModel.onScreenStep)
        .onChange(of: recipe.cookModeIdentityKey) { _, _ in
            normalizeProgressForCurrentRecipe()
            registerCookModeSession()
        }
        .task(id: recipe.cookModeIdentityKey) {
            await ScreenshotAccessibilityProofWriter.writeIfNeeded(
                route: "cook-mode",
                source: "CookModeView",
                runtimeContext: screenshotAccessibilityRuntimeContext
            )
        }
    }

    /// Cook mode follows the hinge (see "Duo postures" in docs/native-design-language.md). Folded shut mid-cook, the
    /// cover becomes a kitchen timer. Stood half-open on the counter (or laid open tall), the step goes above the
    /// fold and the controls below it. Laid open wide, it is a spread whose page turns. Everywhere else, and on a
    /// phone with no hinge, cook mode is the single page. The step, the checks and running timers live in this view
    /// and the system, so they carry across every change of posture.
    private var cookModeBody: some View {
        GeometryReader { proxy in
            let reading = foldReading.applyingForcedHinge
            let tabletop = TabletopLayout.resolve(
                width: Double(proxy.size.width),
                height: Double(proxy.size.height),
                hinge: reading.tabletopHinge,
                band: reading.band
            )
            Group {
                if showsCoverGlance, currentStep != nil {
                    cookModeCoverGlance
                } else if tabletop.isSplit {
                    cookModeTabletop(tabletop)
                } else {
                    standardCookModeBody
                }
            }
            .kitchenTransition(.opacity)
            .ouroKeepsState(layout: [showsCoverGlance, tabletop.isSplit])
        }
        .readingFold($foldReading)
        .onChange(of: foldReading.applyingForcedHinge.posture, initial: true) { old, new in
            updateCoverGlance(from: old, to: new)
#if DEBUG
            CookTimerProbe.record(posture: new, timers: timerBoard.ordered)
#endif
        }
        .onChange(of: currentIndex) { old, new in
            // A step picked elsewhere (another device, a check that finishes the step) settles the page from edge-on.
            if !spreadTurnInFlight {
                playSpreadTurn(forward: new > old)
            }
        }
    }

    /// The cover glance starts when the hinge closes while cook mode is open, not when cook mode opens on a closed
    /// phone, where the full page is what the cook came for. A DEBUG launch forced closed shows it from the start.
    private func updateCoverGlance(from old: CookPosture, to new: CookPosture) {
        let foldedShut = new == .closedGlance && old != .closedGlance
        let launchedClosed = new == .closedGlance && old == new && FoldReading.forcedHinge == .closed
        let glance = new == .closedGlance && (foldedShut || launchedClosed || showsCoverGlance)
        guard glance != showsCoverGlance else {
            return
        }
        withAnimation(KitchenMotion.animation(.glide, reduceMotion: accessibilityReduceMotion)) {
            showsCoverGlance = glance
        }
    }

    /// Compact iPhone turns steps by swipe and has no dock. Regular width and Mac keep the dock (Back, Done, Next)
    /// under the same pages, and a wide regular screen opens as a cookbook spread.
    @ViewBuilder private var standardCookModeBody: some View {
        if usesEmbeddedSpoonDock {
#if os(macOS)
            cookPager
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    cookModeBottomActionRail
                }
#else
            SpreadLayoutReader(isRegularWidth: true) { layout in
                if layout.isSpread {
                    cookModeSpread(layout)
                        .onChange(of: layout.trailingPage?.minX, initial: true) { _, minX in
                            voiceNoticeStepPageMinX = CGFloat(minX ?? 0)
                        }
                        .onDisappear {
                            voiceNoticeStepPageMinX = 0
                        }
                } else {
                    cookPager
                        .safeAreaInset(edge: .bottom, spacing: 0) {
                            cookModeBottomActionRail
                        }
                        // Opened from a link, this page has no Back, so it carries Close, as the iPhone's toolbar and
                        // the spread's left page do.
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Close", systemImage: "xmark", action: close)
                                    .accessibilityLabel("Close cook mode")
                                    .accessibilityHint("Returns to where you started cooking.")
                                    .accessibilityIdentifier("cook.close")
                            }
                        }
                }
            }
#endif
        } else {
            cookPager
        }
    }

    private var viewModel: CookModeViewModel {
        viewModel(showsStepAmounts: layoutSetting.layout.stepAmounts)
    }

    private func viewModel(showsStepAmounts: Bool) -> CookModeViewModel {
        CookModeViewModel(recipe: recipe, progress: progress, unitSystem: unitSystem, showsStepAmounts: showsStepAmounts)
    }

    /// What the cook's layout shows beside a step.
    private func layoutParts(for step: RecipeStep?) -> RecipeLayoutParts {
        RecipeLayoutParts(
            recipe: recipe,
            layout: layoutSetting.layout,
            nextTimeNotes: nextTimeNotes,
            scaleFactor: progress.scaleFactor,
            unitSystem: unitSystem
        )
        .onCookStep(recipe.steps.firstIndex { $0.id == step?.id } ?? 0)
    }

    private var screenshotAccessibilityRuntimeContext: ScreenshotAccessibilityRuntimeContext {
        ScreenshotAccessibilityRuntimeContext(
            dynamicTypeSize: String(describing: dynamicTypeSize),
            reduceMotionEnabled: accessibilityReduceMotion
        )
    }

    /// The same spring the recipe page and the web use when a checked ingredient moves to the bottom.
    private var ingredientChecklistAnimation: Animation? {
        KitchenTableTheme.Checklist.reorder(reduceMotion: accessibilityReduceMotion)
    }

    private var ingredientChecklistTransaction: Transaction {
        var transaction = Transaction(animation: ingredientChecklistAnimation)
        if accessibilityReduceMotion {
            transaction.disablesAnimations = true
        }
        return transaction
    }

    private var currentStep: RecipeStep? {
        guard let currentStepID = viewModel.currentStepID else {
            return recipe.steps.first
        }

        return recipe.steps.first { $0.id == currentStepID } ?? recipe.steps.first
    }

    private var currentIndex: Int {
        guard let currentStep, let index = recipe.steps.firstIndex(where: { $0.id == currentStep.id }) else {
            return 0
        }
        return index
    }

    private var canAdvance: Bool {
        progress.currentStepID != recipe.steps.last?.id
    }

    private var isLastStep: Bool {
        currentIndex == recipe.steps.count - 1
    }

    private var isFinished: Bool {
        CookSessionSnapshot.isFinished(recipe: recipe, progress: progress)
    }

    /// False on compact iPhone, where a swipe turns the step; the dock stays on regular width and Mac.
    private var usesEmbeddedSpoonDock: Bool {
#if os(iOS)
        horizontalSizeClass != .compact
#else
        true
#endif
    }

    private var completedStepIndexes: Set<Int> {
        let completed = Set(progress.completedStepIDs)
        return Set(recipe.steps.indices.filter { completed.contains(recipe.steps[$0].id) })
    }

    /// The signed-in cook's running timers for this recipe, read from the end dates recorded when each alarm was set.
    private var timerBoard: CookTimerBoard {
        CookModeSessionCenter.shared.timerClock.board(recipe: recipe, alarmIDsByStep: stepTimers.alarmIDsByStep, owner: CookModeSessionCenter.shared.owner)
    }

    private var runningTimerCount: Int {
        stepTimers.runningStepIDs(forRecipe: recipe.id, owner: CookModeSessionCenter.shared.owner).count
    }

    /// The other steps' running timers, for the stack above the step card.
    private var otherRunningTimers: [CookTimerEntry] {
        currentStep.map(runningTimers(besides:)) ?? timerBoard.ordered
    }

    /// The running timers other than `step`'s own, which that step's ring already shows.
    private func runningTimers(besides step: RecipeStep) -> [CookTimerEntry] {
        let key = stepTimerKey(step)
        return timerBoard.ordered.filter { $0.id != key }
    }

    private func pageViewModel(for step: RecipeStep) -> CookModeViewModel {
        guard step.id != currentStep?.id else {
            return viewModel
        }
        let shown = (try? progress.selectingStep(id: step.id, updatedAt: progress.updatedAt)) ?? progress
        return CookModeViewModel(recipe: recipe, progress: shown, unitSystem: unitSystem, showsStepAmounts: layoutSetting.layout.stepAmounts)
    }

    // MARK: Header

    private var compactTaskHeader: some View {
        taskHeader(viewModel)
    }

    /// The recipe's name and "Step N of M" as one quiet line above the step. On Mac it also carries Close, which the
    /// window has no toolbar button for.
    private func taskHeader(_ model: CookModeViewModel) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text("\(recipe.title) · \(model.stepProgressLabel)")
                .font(KitchenTableTheme.meta)
                .foregroundStyle(KitchenTableTheme.ink2)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("cook.step.meta")

#if os(macOS)
            Spacer(minLength: 12)
            macOSCookModeCloseButton
#endif
        }
    }

#if os(macOS)
    private var macOSCookModeCloseButton: some View {
        Button(action: close) {
            Label("Close", systemImage: "xmark")
        }
        .buttonStyle(.bordered)
        .controlSize(.large)
        .accessibilityLabel("Close cook mode")
        .accessibilityHint("Returns to where you started cooking.")
    }
#endif

    /// One segment per step, brass for the steps done, in the slim top bar.
    private var stepProgressRail: some View {
        CookStepSegments(count: recipe.steps.count, currentIndex: currentIndex, completedIndexes: completedStepIndexes)
            // The count is of checks, which the layout can turn off.
            .accessibilityValue(viewModel.showsStepAmounts ? viewModel.recipeProgressLabel : viewModel.stepProgressLabel)
    }

    /// Where you are in the recipe, for the tabletop step half and the spread: the step count, the recipe's name and
    /// the step segments.
    private var cookContextHeader: some View {
        VStack(alignment: .leading, spacing: 10) {
            compactTaskHeader
            stepProgressRail
            shoppingStatus
        }
    }

    /// Scale, Units, Layout and the shopping action live here, off the cooking surface.
    private var cookMoreMenu: some View {
        Menu {
            if isFinished {
                Button {
                    updateProgress(progress.keepingCooking(updatedAt: timestamp()))
                } label: {
                    Label("Keep cooking", systemImage: "arrow.uturn.backward")
                }
                .accessibilityIdentifier("cook.keepCooking")
            }

            Picker(selection: scaleBinding) {
                ForEach(scaleChoices, id: \.self) { factor in
                    Text("\(factor.formatted(.number.precision(.fractionLength(0...2))))×").tag(factor)
                }
            } label: {
                Label("Scale", systemImage: "person.2")
            }
            .pickerStyle(.menu)

            // Web's Units control under Scale in cook mode's panel; one choice for every recipe and the list.
            Picker(selection: $unitSystem) {
                ForEach(UnitSystem.allCases) { system in
                    Text(system.label).tag(system)
                }
            } label: {
                Label("Units", systemImage: "ruler")
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("cook.units")

            RecipeLayoutMenu()

            if guestSignIn == nil {
                Button {
                    addRecipeIngredients(scaleFactor: progress.scaleFactor)
                } label: {
                    Label("Add to list", systemImage: "cart.badge.plus")
                }
            }
        } label: {
            Label("More", systemImage: "ellipsis")
        }
        .accessibilityLabel("More cook options")
        .accessibilityIdentifier("cook.more")
    }

    private var scaleChoices: [Double] {
        Array(Set([0.5, 1, 1.5, 2, 3, 4, progress.scaleFactor])).sorted()
    }

    private var scaleBinding: Binding<Double> {
        Binding(
            get: { progress.scaleFactor },
            set: { updateProgress(progress.settingScaleFactor($0, updatedAt: timestamp())) }
        )
    }

    @ViewBuilder private var shoppingStatus: some View {
        if let shoppingStatusMessage {
            Label(shoppingStatusMessage, systemImage: "checkmark.circle")
                .font(KitchenTableTheme.uiLabel)
                .foregroundStyle(KitchenTableTheme.herb)
        } else if let shoppingErrorMessage {
            Label(shoppingErrorMessage, systemImage: "exclamationmark.triangle")
                .font(KitchenTableTheme.uiLabel)
                .foregroundStyle(KitchenTableTheme.tomato)
        }
        RecipeLayoutRefusal()
    }

    // MARK: Pager

    /// The steps as pages side by side. A drag tracks the finger 1:1, and on release `CookPageTurn` picks the page from
    /// how far and how fast it went, one step at most. Past the first or last step the page resists like a rubber
    /// band. Under Reduce Motion the step crossfades in place and swipes still turn it.
    private var cookPager: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            let height = proxy.size.height
            let pageWidth = max(width - Self.pageInset - Self.pageGap - Self.pagePeek, 1)
            Group {
                if accessibilityReduceMotion || recipe.steps.count < 2 {
                    if let currentStep {
                        cookPage(currentStep, isCurrent: true, height: height, width: max(width - Self.pageInset * 2, 1))
                            .frame(width: max(width - Self.pageInset * 2, 1), height: height)
                            .id(currentStep.id)
                            .kitchenTransition(.opacity)
                            .frame(width: width, height: height)
                    }
                } else {
                    HStack(alignment: .top, spacing: Self.pageGap) {
                        ForEach(Array(recipe.steps.enumerated()), id: \.element.id) { index, step in
                            Group {
                                if abs(index - currentIndex) <= 1 {
                                    cookPage(step, isCurrent: index == currentIndex, height: height, width: pageWidth)
                                } else {
                                    Color.clear
                                }
                            }
                            .frame(width: pageWidth, height: height)
                        }
                    }
                    .fixedSize()
                    .offset(x: Self.pageInset - CGFloat(currentIndex) * (pageWidth + Self.pageGap) + pageDrag.offset)
                    .frame(width: width, height: height, alignment: .topLeading)
                }
            }
            .clipped()
            .contentShape(Rectangle())
            .simultaneousGesture(pageTurnGesture(pageWidth: pageWidth))
            .simultaneousGesture(touchTrackingGesture)
        }
        .accessibilityElement(children: .contain)
        .accessibilityAction(named: "Next step") {
            turnPage(to: currentIndex + 1)
        }
        .accessibilityAction(named: "Previous step") {
            turnPage(to: currentIndex - 1)
        }
    }

    private func pageTurnGesture(pageWidth: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 16)
            .updating($pageDrag) { value, drag, _ in
                if drag.isHorizontal == nil {
                    drag.isHorizontal = abs(value.translation.width) > abs(value.translation.height)
                }
                guard drag.isHorizontal == true, !accessibilityReduceMotion else {
                    return
                }
                drag.offset = trackedPageOffset(value.translation.width, pageWidth: pageWidth)
            }
            .onEnded { value in
                guard abs(value.translation.width) > abs(value.translation.height) else {
                    return
                }
                let target = CookPageTurn.target(
                    from: currentIndex,
                    count: recipe.steps.count,
                    dragFraction: Double(value.translation.width / pageWidth),
                    velocity: Double(value.velocity.width)
                )
                turnPage(to: target)
            }
    }

    /// Follows every touch on the pager from finger down, so a control on a page can tell a tap from the end of a
    /// drag. The global space keeps a touch's start fixed while the page moves under it.
    private var touchTrackingGesture: some Gesture {
        DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .updating($isTouchingPager) { _, touching, _ in touching = true }
            .onChanged { pageTurnTapGuard.touchMoved($0) }
    }

    /// 1:1 between the pages; a rubber band before the first and after the last.
    private func trackedPageOffset(_ translation: CGFloat, pageWidth: CGFloat) -> CGFloat {
        let pastFirst = currentIndex == 0 && translation > 0
        let pastLast = currentIndex == recipe.steps.count - 1 && translation < 0
        guard pastFirst || pastLast else {
            return translation
        }
        return CGFloat(CookPageTurn.rubberBand(offset: Double(translation), limit: Double(pageWidth)))
    }

    private func turnPage(to index: Int) {
        guard recipe.steps.indices.contains(index), index != currentIndex else {
            return
        }
        if isShowingSpread && !accessibilityReduceMotion {
            turnSpread(toStepID: recipe.steps[index].id, forward: index > currentIndex)
            return
        }
        let next = (try? progress.selectingStep(id: recipe.steps[index].id, updatedAt: timestamp())) ?? progress
        withAnimation(pageTurnAnimation) {
            updateProgress(next)
        }
    }

    /// The open-flat turn in two halves: the right page swings up to edge-on, the step changes while none of the
    /// page shows, then the new page swings down. No frame shows two steps at once, and the page never passes 90°,
    /// so its back never shows. A turn asked for mid-turn is dropped.
    private func turnSpread(toStepID stepID: String, forward: Bool) {
        guard !spreadTurnInFlight else {
            return
        }
        let half = (Self.demoPageTurnDuration ?? KitchenSpring.pageTurn.response) / 2
        var reset = Transaction()
        reset.disablesAnimations = true
        withTransaction(reset) {
            spreadTurnInFlight = true
            spreadTurnIsForward = forward
            spreadTurnPhase = 0
        }
        spreadTurnTask = Task { @MainActor in
            defer {
                spreadTurnInFlight = false
                spreadTurnTask = nil
            }
            withAnimation(Self.demoPageTurnDuration == nil ? .easeIn(duration: half) : .linear(duration: half)) {
                spreadTurnPhase = 0.5
            }
            guard (try? await Task.sleep(for: .seconds(half))) != nil else {
                withTransaction(reset) {
                    spreadTurnPhase = 0
                }
                return
            }
            let next = (try? progress.selectingStep(id: stepID, updatedAt: timestamp())) ?? progress
            withTransaction(reset) {
                updateProgress(next)
            }
            withAnimation(Self.demoPageTurnDuration == nil ? .easeOut(duration: half) : .linear(duration: half)) {
                spreadTurnPhase = 1
            }
            try? await Task.sleep(for: .seconds(half))
        }
    }

    /// The page turn's spring, or its crossfade under Reduce Motion. A DEBUG demo turn plays it slowly enough to
    /// photograph halfway.
    private var pageTurnAnimation: Animation {
        if let duration = Self.demoPageTurnDuration {
            return .easeInOut(duration: duration)
        }
        return KitchenMotion.animation(.pageTurn, reduceMotion: accessibilityReduceMotion)
    }

    /// `-SpoonjoyDemoPageTurn <seconds>` (DEBUG): ten seconds after the spread opens it turns one page by itself, over
    /// that many seconds, so the Duo tour can photograph the turn, or its crossfade under Reduce Motion, halfway.
    private static let demoPageTurnDuration: Double? = {
#if DEBUG
        let seconds = UserDefaults.standard.double(forKey: "SpoonjoyDemoPageTurn")
        return seconds > 0 ? seconds : nil
#else
        nil
#endif
    }()

    private func playDemoPageTurn() async {
        guard Self.demoPageTurnDuration != nil else {
            return
        }
        try? await Task.sleep(for: .seconds(10))
        turnPage(to: currentIndex + 1 < recipe.steps.count ? currentIndex + 1 : currentIndex - 1)
    }

    /// One step's page, top to bottom: where you are, the step title in ink, the step in large serif, its timer
    /// ring, then the step's checks in the thumb zone. A neighbouring page is a dimmed, inert preview. On a big page
    /// (an iPad's, `CookCanvas`) the step is set larger, and on a wide one its checklist stands beside it.
    private func cookPage(_ step: RecipeStep, isCurrent: Bool, height: CGFloat, width: CGFloat) -> some View {
        let model = pageViewModel(for: step)
        let canvas = CookCanvas.page(
            width: Double(width),
            height: Double(height),
            isPad: Self.isPad,
            isMac: Self.isNativeMac,
            isAccessibilityTextSize: dynamicTypeSize.isAccessibilitySize
        )
        // A neighbouring page is laid out exactly as it will be once current, only dimmed and inert, so nothing is
        // inserted, recoloured or moved on it while it turns into view, as a page in Books is whole before it turns.
        return ScrollView {
            Group {
                if canvas.setsChecklistBesideStep {
                    wideCookPageContent(step, model: model, isCurrent: isCurrent, canvas: canvas, width: width)
                } else {
                    VStack(alignment: .leading, spacing: 18) {
                        VStack(alignment: .leading, spacing: 10) {
                            taskHeader(model)
                            shoppingStatus
                            stepInstruction(step, isCurrent: isCurrent, canvas: canvas)
                        }

                        if let timer = model.systemTimer {
                            stepTimer(timer, step: step, model: model, isCurrent: isCurrent)
                                .dynamicTypeSize(dynamicTypeSize.stepped(up: canvas.typeSteps))
                        }

                        Spacer(minLength: 8)

                        stepChecks(step, model: model, isCurrent: isCurrent)
                            .dynamicTypeSize(dynamicTypeSize.stepped(up: canvas.typeSteps))
                    }
                }
            }
            .padding(canvas.interpolate(20, 40))
            .frame(maxWidth: .infinity, minHeight: height, alignment: .topLeading)
        }
        .ouroKeepsScroll("cook.step.\(step.id)")
        .scrollBounceBehavior(.basedOnSize)
        // At large text sizes a step runs below the fold; the indicator, flashed on arrival, says there is more.
        .scrollIndicators(.visible)
        .scrollIndicatorsFlash(onAppear: true)
        .background(KitchenTableTheme.raised, in: RoundedRectangle(cornerRadius: KitchenTableTheme.Radius.panel * 2, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: KitchenTableTheme.Radius.panel * 2, style: .continuous)
                .stroke(KitchenTableTheme.hairline, lineWidth: KitchenTableTheme.hairlineWidth)
        )
        .scaleEffect(isCurrent ? 1 : 0.965)
        .opacity(isCurrent ? 1 : 0.55)
        .allowsHitTesting(isCurrent)
        .accessibilityHidden(!isCurrent)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(isCurrent ? "cook.page" : "cook.page.preview")
    }

    /// A wide page: where you are along the top, then the step and its timer on the left and what it needs on the
    /// right, the pair centred down the page so it holds the whole canvas, not just its top.
    private func wideCookPageContent(
        _ step: RecipeStep,
        model: CookModeViewModel,
        isCurrent: Bool,
        canvas: CookCanvas,
        width: CGFloat
    ) -> some View {
        let steppedType = dynamicTypeSize.stepped(up: canvas.typeSteps)
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                taskHeader(model)
                shoppingStatus
            }
            Spacer(minLength: 32)
            HStack(alignment: .top, spacing: 48) {
                VStack(alignment: .leading, spacing: 32) {
                    stepInstruction(step, isCurrent: isCurrent, canvas: canvas)
                    if let timer = model.systemTimer {
                        stepTimer(timer, step: step, model: model, isCurrent: isCurrent)
                            .dynamicTypeSize(steppedType)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                VStack(alignment: .leading, spacing: 18) {
                    stepChecks(step, model: model, isCurrent: isCurrent)
                }
                .dynamicTypeSize(steppedType)
                .frame(width: CGFloat(CookCanvas.checklistWidth(pageWidth: Double(width))))
            }
            Spacer(minLength: 32)
        }
    }

    /// Only an iPad's cook page grows with its canvas; every iPhone, the Duo included, and the native Mac app keep their
    /// type. The iPad app running on a Mac reports the iPad idiom, so its windows grow as an iPad's would.
    private static var isPad: Bool {
#if os(iOS)
        UIDevice.current.userInterfaceIdiom == .pad
#else
        false
#endif
    }

    /// The native Mac app: its type stays put, but a wide window sets the checklist beside the step, as the website's
    /// desktop cook mode does.
    private static var isNativeMac: Bool {
#if os(macOS)
        true
#else
        false
#endif
    }

    /// The step's title in ink and the step itself in large serif, both set `canvas.scale` times larger on a big page.
    private func stepInstruction(_ step: RecipeStep, isCurrent: Bool, canvas: CookCanvas) -> some View {
        VStack(alignment: .leading, spacing: canvas.interpolate(10, 16)) {
            stepHeading(step, scale: canvas.scale)
            Text(step.description)
                .font(KitchenTypeRole.cookStep.font(scaledBy: canvas.scale * layoutSetting.typeScale))
                .foregroundStyle(KitchenTableTheme.ink)
                .lineSpacing(4 * canvas.scale)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(isCurrent ? "cook.step.text" : "")
        }
    }

    /// Other steps' running timers, the step's checks and, on the last step, Finish.
    @ViewBuilder private func stepChecks(_ step: RecipeStep, model: CookModeViewModel, isCurrent: Bool) -> some View {
        CookTimerStack(timers: runningTimers(besides: step))
        stepCard(model, isCurrent: isCurrent)
        layoutPartsCard(for: step)
        if step.id == recipe.steps.last?.id {
            finishControl
        }
    }

    private func stepHeading(_ step: RecipeStep, scale: Double = 1) -> some View {
        Text(step.stepTitle ?? "Step \(step.stepNum)")
            .font(KitchenTypeRole.stepTitle.font(scaledBy: scale * layoutSetting.typeScale))
            // Ink, as web's cook mode sets the step name (`--sj-ink`); brass stays for the step count above it.
            .foregroundStyle(KitchenTableTheme.ink)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
            .accessibilityLabel("Current cooking step \(step.stepNum), \(step.stepTitle ?? "Step")")
    }

    private func stepTimer(_ timer: CookModeSystemTimerViewModel, step: RecipeStep, model: CookModeViewModel, isCurrent: Bool) -> some View {
        CookModeSystemTimer(
            timer: timer,
            stepTimers: stepTimers,
            stepKey: stepTimerKey(step),
            entry: { timerBoard.ordered.first { $0.id == stepTimerKey(step) } },
            hint: Self.startHint(ingredientCount: model.showsStepAmounts ? step.ingredients.count : 0),
            isInteractive: isCurrent,
            tapGuard: pageTurnTapGuard,
            autoStartError: autoStartErrors[step.id]
        ) {
            autoStartErrors[step.id] = nil
            return try await scheduleSystemTimer(timer, step: step).message(startedMessage: CookTimerRingText.started(timer))
        } cancel: {
            try cancelSystemTimer(step: step)
        }
        .id(timer.stepID)
    }

    static func startHint(ingredientCount: Int) -> String {
#if os(macOS)
        let start = "Click to start"
#else
        let start = "Tap to start"
#endif
        return switch ingredientCount {
        case 0: start
        case 1: "\(start) or check it off"
        case 2: "\(start) or check both"
        default: "\(start) or check all \(ingredientCount)"
        }
    }

    /// The tabletop's standing half. It is about half a phone tall, so the ring stands beside the step at its smallest,
    /// where it stays whole above the fold; at accessibility sizes the step needs the full width and the ring goes under it.
    @ViewBuilder private var currentStepCard: some View {
        if let currentStep {
            let instruction = VStack(alignment: .leading, spacing: 14) {
                stepHeading(currentStep)
                Text(currentStep.description)
                    .font(KitchenTypeRole.cookInstruction.font(scaledBy: layoutSetting.typeScale))
                    .foregroundStyle(KitchenTableTheme.ink)
                    .lineSpacing(5)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Group {
                if let timer = viewModel.systemTimer, !dynamicTypeSize.isAccessibilitySize {
                    HStack(alignment: .center, spacing: 24) {
                        instruction
                            .frame(maxWidth: .infinity, alignment: .leading)
                        stepTimer(timer, step: currentStep, model: viewModel, isCurrent: true)
                            .environment(\.cookTimerRingLimit, CookTimerRingFace<EmptyView>.minimumDiameter)
                            .frame(width: CookTimerRingFace<EmptyView>.minimumDiameter + 24)
                    }
                } else {
                    VStack(alignment: .leading, spacing: 14) {
                        instruction
                        if let timer = viewModel.systemTimer {
                            stepTimer(timer, step: currentStep, model: viewModel, isCurrent: true)
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .contain)
        }
    }

    // MARK: Step card

    /// "For this step": the step's checks, where the thumb reaches. Checking every ingredient starts the step's timer.
    /// A neighbouring page draws the same rows as the page on screen, inert, so a page that turns into view keeps its
    /// rows: swapping in a second set of rows mid-turn drew both sets at once, a few points apart.
    @ViewBuilder private func stepCard(_ model: CookModeViewModel, isCurrent: Bool) -> some View {
        // With the steps' amounts off, a step has no rows to check and counts none.
        let rows = model.showsStepAmounts ? model.stepOutputChecklistRows + model.ingredientChecklistRows : []
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                Text("For this step · \(rows.filter(\.isChecked).count) of \(rows.count)")
                    .font(KitchenTableTheme.meta.weight(.semibold))
                    .foregroundStyle(KitchenTableTheme.ink2)
                    .contentTransition(.numericText())
                    .kitchenAnimation(.snappy, value: rows.filter(\.isChecked).count)
                    .padding(.bottom, 4)
                    .accessibilityIdentifier(isCurrent ? "cook.step.card.count" : "")
                dependencyChecklist(model, isCurrent: isCurrent)
                ingredientChecklist(model, isCurrent: isCurrent)
            }
            .padding(16)
            .background(KitchenTableTheme.page, in: RoundedRectangle(cornerRadius: KitchenTableTheme.Radius.panel * 2, style: .continuous))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(isCurrent ? "cook.step.card" : "")
        }
    }

    /// Beside "For this step", what else the cook's layout shows here: mise en place, or that the ingredients are hidden,
    /// and on the first step their next-time notes.
    @ViewBuilder private func layoutPartsCard(for step: RecipeStep?) -> some View {
        let parts = layoutParts(for: step)
        if parts.ingredientsHidden || !parts.miseEnPlace.isEmpty || !parts.nextTimeNotes.isEmpty {
            VStack(alignment: .leading, spacing: 20) {
                RecipeLayoutPartsView(parts: parts, part: .ingredients, place: .cook, allowsTap: { pageTurnTapGuard.allowsTap() })
                RecipeLayoutPartsView(parts: parts, part: .nextTime, place: .cook)
            }
            .padding(16)
            .background(KitchenTableTheme.page, in: RoundedRectangle(cornerRadius: KitchenTableTheme.Radius.panel * 2, style: .continuous))
        }
    }

    @ViewBuilder private func dependencyChecklist(_ model: CookModeViewModel, isCurrent: Bool) -> some View {
        if !model.stepOutputChecklistRows.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(model.stepOutputChecklistRows, id: \.id) { row in
                    Toggle(isOn: isCurrent ? stepOutputBinding(for: row) : .constant(row.isChecked)) {
                        KitchenIngredientText(name: row.title, note: "Step output")
                            .padding(.vertical, 4)
                    }
                    .toggleStyle(.cookIngredient)
                    .ouroScrollMark(row.id)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
            .animation(ingredientChecklistAnimation, value: model.stepOutputChecklistRows)
        }
    }

    @ViewBuilder private func ingredientChecklist(_ model: CookModeViewModel, isCurrent: Bool) -> some View {
        if !model.ingredientChecklistRows.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(model.ingredientChecklistRows, id: \.id) { row in
                    Toggle(isOn: isCurrent ? ingredientBinding(for: row) : .constant(row.isChecked)) {
                        CookModeIngredientChecklistLabel(row: row)
                    }
                    .toggleStyle(.cookIngredient)
                    .accessibilityIdentifier(isCurrent ? "cookMode.ingredient" : "")
                    .ouroScrollMark(row.id)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
            .animation(ingredientChecklistAnimation, value: model.ingredientChecklistRows)
        }
    }

    /// The last page ends the cook: Finish marks the last step done, which ends the cook on every device, and Done goes
    /// back to the recipe. Turning back a step, or Keep cooking in More, carries on with it instead.
    @ViewBuilder private var finishControl: some View {
        if isFinished {
            Button(action: close) {
                Label("Done", systemImage: "checkmark")
            }
            .buttonStyle(.ouro(.solid, fullWidth: true))
            .accessibilityHint("Returns to where you started cooking.")
            .accessibilityIdentifier("cook.finish.done")
        } else {
            Button(action: finishCooking) {
                Label("Finish cooking", systemImage: "checkmark.circle")
            }
            .buttonStyle(.ouro(.solid, fullWidth: true))
            .accessibilityHint(guestSignIn == nil ? "Marks the last step done and ends this cook on all your devices." : "Marks the last step done and ends this cook.")
            .accessibilityIdentifier("cook.finish")
        }
    }

    // MARK: Dock and actions

    private var cookModeBottomActionRail: some View {
        SpoonDock(context: SpoonDockContext.cookMode(
            previous: previous,
            markComplete: markCurrentStepComplete,
            next: advance,
            canGoBack: canGoBack,
            canAdvance: canAdvance,
            stepTitle: viewModel.stepProgressLabel
        ))
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(KitchenTableTheme.page)
        .overlay(alignment: .top) {
            Divider()
        }
    }

    private var canGoBack: Bool {
        currentIndex > 0
    }

    private func markCurrentStepComplete() {
        guard let currentStep else {
            return
        }

        updateProgress(
            (try? progress.markingStepCompleted(currentStep.id, updatedAt: timestamp())) ?? progress
        )
    }

    private func finishCooking() {
        updateProgress(progress.finishing(at: timestamp()))
    }

    private func advance() {
        withAnimation(KitchenMotion.animation(.pageTurn, reduceMotion: accessibilityReduceMotion)) {
            updateProgress(SpoonjoyShell.turnCookPage(viewModel, forward: true, updatedAt: timestamp()))
        }
    }

    private func previous() {
        withAnimation(KitchenMotion.animation(.pageTurn, reduceMotion: accessibilityReduceMotion)) {
            updateProgress(SpoonjoyShell.turnCookPage(viewModel, forward: false, updatedAt: timestamp()))
        }
    }

    private func ingredientBinding(for row: CookModeChecklistRow) -> Binding<Bool> {
        Binding(
            get: { currentIngredientCheckedState(for: row) },
            set: { checked in
                guard pageTurnTapGuard.allowsTap() else { return }
                if checked { localCheckCount += 1 }
                progressAfterTogglingIngredient(id: row.id, checked: checked)
            }
        )
    }

    private func stepOutputBinding(for row: CookModeChecklistRow) -> Binding<Bool> {
        Binding(
            get: { currentStepOutputCheckedState(for: row) },
            set: { checked in
                guard pageTurnTapGuard.allowsTap() else { return }
                if checked { localCheckCount += 1 }
                progressAfterTogglingStepOutputUse(id: row.id, checked: checked)
            }
        )
    }

    private func currentIngredientCheckedState(for row: CookModeChecklistRow) -> Bool {
        viewModel.ingredientChecklistRows.first { $0.id == row.id }?.isChecked ?? row.isChecked
    }

    private func currentStepOutputCheckedState(for row: CookModeChecklistRow) -> Bool {
        viewModel.stepOutputChecklistRows.first { $0.id == row.id }?.isChecked ?? row.isChecked
    }

    private func progressAfterTogglingIngredient(id: String, checked: Bool) {
        guard let nextProgress = try? SpoonjoyShell.checkIngredient(viewModel, id: id, checked: checked, updatedAt: timestamp()) else {
            return
        }

        withTransaction(ingredientChecklistTransaction) {
            updateProgress(nextProgress)
        }
    }

    private func progressAfterTogglingStepOutputUse(id: String, checked: Bool) {
        guard let nextProgress = try? viewModel.progressAfterTogglingStepOutputUse(
            id: id,
            checked: checked,
            updatedAt: timestamp()
        ) else {
            return
        }

        updateProgress(nextProgress)
    }

    /// Every change made on this device (a tap, a swipe, Siri, the Live Activity) comes through here, so the checks
    /// that complete a step start its timer whichever way they were made.
    private func updateProgress(_ nextProgress: CookModeProgress) {
        let previousProgress = progress
        progress = nextProgress
        progressDidChange(nextProgress)
        CookModeSessionCenter.shared.use(token: sessionToken)
        CookModeSessionCenter.shared.checksChanged(token: sessionToken, from: previousProgress, to: nextProgress)
    }

    private func addRecipeIngredients(scaleFactor: Double) {
        let createdAt = timestamp()
        let action = ShoppingSurfaceAction.addRecipeIngredients(
            recipeID: recipe.id,
            scaleFactor: scaleFactor,
            recipeIngredients: recipe.steps.flatMap(\.ingredients),
            clientMutationID: clientMutationID(prefix: "cook-shopping")
        )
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
                shoppingStatusMessage = outcome == .queuedForSync ? "Ingredients saved for sync" : "Ingredients added to shopping"
                shoppingErrorMessage = nil
            } catch {
                shoppingStatusMessage = nil
                shoppingErrorMessage = "Could not update shopping list."
            }
        }
    }

    private func normalizeProgressForCurrentRecipe() {
        guard !recipe.steps.isEmpty,
              let normalizedProgress = try? CookModeProgress.restore(from: progress.snapshot(), recipe: recipe),
              normalizedProgress != progress else {
            return
        }

        updateProgress(normalizedProgress)
    }

    /// Opening a finished cook starts the next one: the finished one is over, here and on the cook's other devices.
    private func startOverWhenFinished() {
        if progress.isFinished {
            updateProgress(progress.startingOver(at: timestamp()))
        }
    }

    private func openAtRecipePageScale() {
        let opened = progress.openingAtRecipePageScale(recipePageScale, updatedAt: timestamp())
        if opened != progress {
            updateProgress(opened)
        }
    }

    private func timestamp() -> String {
        ISO8601DateFormatter().string(from: Date())
    }

    private func clientMutationID(prefix: String) -> String {
        "\(prefix)-\(UUID().uuidString)"
    }

    /// The signed-in cook's timer key for the step; nil with no one signed in, when no timer is theirs.
    private func stepTimerKey(_ step: RecipeStep) -> String? {
        CookModeSessionCenter.shared.owner.map { CookStepTimerRegistry.stepKey(owner: $0, recipeID: recipe.id, stepID: step.id) }
    }

    /// Sets the step's system alarm unless one already runs for it, so a second tap or a Siri request never sets a second alarm.
    @MainActor private func scheduleSystemTimer(_ timer: CookModeSystemTimerViewModel, step: RecipeStep) async throws -> CookStepTimerStartOutcome {
        let owner = CookModeSessionCenter.shared.owner
        let cook = progress.startedAt
        let outcome = try await CookStepTimers.start(
            timer,
            recipe: recipe,
            step: step,
            owner: CookModeSessionCenter.shared.owner,
            cook: cook,
            registry: CookModeSessionCenter.shared.stepTimers,
            alarms: CookModeSessionCenter.alarms,
            now: Date.init,
            updateClock: CookModeSessionCenter.shared.updateTimerClock
        )
        // The timer may be the cook's first touch, so the cook it was started in is saved with it.
        if case .started = outcome, CookModeSessionCenter.shared.owner == owner, progress.startedAt == cook {
            progressDidChange(progress)
        }
        return outcome
    }

    @MainActor private func cancelSystemTimer(step: RecipeStep) throws {
        try CookStepTimers.cancel(recipe: recipe, step: step, owner: CookModeSessionCenter.shared.owner, registry: CookModeSessionCenter.shared.stepTimers, alarms: CookModeSessionCenter.alarms, now: Date.init, updateClock: CookModeSessionCenter.shared.updateTimerClock)
    }

    /// Lets Siri, Shortcuts and the Live Activity drive this screen while it is open.
    private func registerCookModeSession() {
        CookModeSessionCenter.shared.register(
            token: sessionToken,
            isActive: scenePhase == .active,
            CookModeSessionCenter.Registration(
                // Asked long after this view was drawn, so the layout comes from the center, which follows it.
                viewModel: { viewModel(showsStepAmounts: CookModeSessionCenter.shared.showsStepAmounts) },
                apply: { updateProgress($0) },
                startTimer: { timer in
                    // An auto-start can be for a step other than the one on screen, so the timer names its step.
                    guard let step = recipe.steps.first(where: { $0.id == timer.stepID }) ?? viewModel.activeStep else {
                        throw CookModeSessionError.notCooking
                    }
                    return try await scheduleSystemTimer(timer, step: step)
                },
                timerStartFailed: { stepID, message in
                    autoStartErrors[stepID] = message
                },
                resumeVoice: { voice.resumeAfterRebuild() },
                stopVoice: { voice.send(.userToggledOff) }
            )
        )
    }
}

/// The pager's drag in progress: whether it is a horizontal turn (decided on its first move) and how far it is.
private struct CookPageDrag {
    var isHorizontal: Bool?
    var offset: CGFloat = 0
}

/// Holds the pager's current touch (`CookPageTouch`) for the controls on its pages. It is a reference so a control's
/// action reads the touch as it is now, not as it was when the control's view was built, and so following the finger
/// does not redraw the screen.
@MainActor
final class CookPageTurnTapGuard {
    private var touch = CookPageTouch()

    func touchMoved(_ value: DragGesture.Value) {
        touch.moved(
            startX: Double(value.startLocation.x),
            startY: Double(value.startLocation.y),
            dx: Double(value.translation.width),
            dy: Double(value.translation.height)
        )
    }

    func touchEnded() {
        touch.ended(at: Date())
    }

    func allowsTap() -> Bool {
        touch.allowsTap(at: Date())
    }
}

// MARK: - Cookbook spread

extension CookModeView {
    /// Folded shut on the counter, the cover is a kitchen timer: the step's title in type you can read from the stove,
    /// its timer ring when the step has one, and Next. "Show step" brings back the whole page.
    @ViewBuilder private var cookModeCoverGlance: some View {
        if let currentStep {
            // The controls sit under the scroll view, not in a bottom inset over it: at the largest text sizes the
            // timer ring scrolled under an inset Next step and Show step, so their frames crossed.
            VStack(spacing: 0) {
                ScrollView {
                    Group {
                        if coverGlanceIsWide {
                            HStack(alignment: .center, spacing: 24) {
                                coverGlanceHeading(currentStep)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                coverGlanceRing(currentStep)
                            }
                        } else {
                            VStack(alignment: .leading, spacing: 20) {
                                coverGlanceHeading(currentStep)
                                coverGlanceRing(currentStep)
                                    .frame(maxWidth: .infinity)
                            }
                        }
                    }
                    .padding(.horizontal, KitchenTableTheme.pagePadding + 4)
                    .padding(.vertical, 24)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                coverGlanceControls
            }
            .onGeometryChange(for: Bool.self) { proxy in
                proxy.size.width > proxy.size.height
            } action: { isWide in
                coverGlanceIsWide = isWide
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("cookMode.coverGlance")
        }
    }

    private func coverGlanceHeading(_ step: RecipeStep) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("\(recipe.title) · \(currentIndex + 1) of \(recipe.steps.count)")
                .spreadRunningHead()
                // At accessibility sizes the whole head shows, so a long title can't cut off the step count.
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 2)
            Text(step.stepTitle ?? "Step \(step.stepNum)")
                .font(KitchenTypeRole.displayTitle.fixedFont(size: min(coverGlanceTitleSize, 88) * layoutSetting.typeScale))
                .foregroundStyle(KitchenTableTheme.ink)
                .lineLimit(4)
                // A long word shrinks rather than breaking across lines on the narrow cover, as far with Larger text as without.
                .minimumScaleFactor(0.5 / layoutSetting.typeScale)
                .accessibilityAddTraits(.isHeader)
                .accessibilityLabel("Current cooking step \(step.stepNum), \(step.stepTitle ?? "Step")")
                .accessibilityIdentifier("cookMode.coverGlance.title")
        }
    }

    @ViewBuilder private func coverGlanceRing(_ step: RecipeStep) -> some View {
        if let timer = viewModel.systemTimer {
            stepTimer(timer, step: step, model: viewModel, isCurrent: true)
        }
    }

    /// Next fills the cover's width under the thumb; Show step sits under it.
    private var coverGlanceControls: some View {
        VStack(spacing: 10) {
            coverGlanceNext
            coverGlanceShowStep
        }
        .controlSize(.extraLarge)
        // The cover is narrow: past AX3 the extra-large buttons would cut their labels short. They stay thumb-sized,
        // and the step above still grows to the largest size.
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
        .padding(.horizontal, KitchenTableTheme.pagePadding + 4)
        .padding(.top, 12)
        .padding(.bottom, 16)
        .background(KitchenTableTheme.page)
    }

    private var coverGlanceShowStep: some View {
        Button {
            withAnimation(KitchenMotion.animation(.glide, reduceMotion: accessibilityReduceMotion)) {
                showsCoverGlance = false
            }
        } label: {
            Label("Show step", systemImage: "text.alignleft")
        }
        .buttonStyle(.ouro(.plain, tone: .secondary, fullWidth: true))
        .accessibilityHint("Shows the whole step and its checklist.")
        .accessibilityIdentifier("cookMode.coverGlance.showStep")
    }

    @ViewBuilder private var coverGlanceNext: some View {
        if isLastStep {
            finishControl
        } else {
            nextStepButton(identifier: "cookMode.coverGlance.next")
        }
    }

    // MARK: Step controls

    private func nextStepButton(identifier: String) -> some View {
        Button(action: advance) {
            Label("Next step", systemImage: "arrow.forward.circle.fill")
        }
        .buttonStyle(.ouro(.solid, fullWidth: true))
        .disabled(!canAdvance)
        .accessibilityLabel("Move to the next step")
        .accessibilityIdentifier(identifier)
    }

    private func markDoneButton(identifier: String) -> some View {
        Button(action: markCurrentStepComplete) {
            Label("Mark done", systemImage: "checkmark.circle.fill")
        }
        .buttonStyle(.ouro(.outline, tone: .secondary, fullWidth: true))
        .accessibilityLabel("Mark the current step done")
        .accessibilityIdentifier(identifier)
    }

    private func backStepButton(identifier: String, fullWidth: Bool = true) -> some View {
        Button(action: previous) {
            Label("Back step", systemImage: "chevron.backward.circle")
        }
        .buttonStyle(.ouro(.plain, tone: .secondary, fullWidth: fullWidth))
        .disabled(!canGoBack)
        .accessibilityIdentifier(identifier)
    }

    /// Tabletop cook mode: the step on the half above the fold, angled toward the cook, and the checklist and step
    /// controls on the half below it, flat on the counter. Nothing sits on the fold. A swipe on the step turns it.
    private func cookModeTabletop(_ layout: TabletopLayout) -> some View {
        let topHeight = CGFloat(layout.top?.height ?? 0)
        let foldHeight = CGFloat(layout.fold?.height ?? 0)
        let bottomHeight = CGFloat(layout.bottom?.height ?? 0)
        return VStack(spacing: 0) {
            ViewThatFits(in: .vertical) {
                tabletopStepPage
                    .frame(maxHeight: .infinity, alignment: .center)
                ScrollView {
                    tabletopStepPage
                }
                .keepsScroll("cook.text", ofStep: currentStep?.id)
            }
            .frame(height: topHeight)
            .contentShape(Rectangle())
            .simultaneousGesture(pageTurnGesture(pageWidth: 320))
            .simultaneousGesture(touchTrackingGesture)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("cookMode.tabletopStep")

            tabletopFoldRule
                .frame(height: foldHeight)

            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if dynamicTypeSize.isAccessibilitySize {
                            tabletopStackedControls
                        }
                        CookTimerStack(timers: otherRunningTimers)
                        stepCard(viewModel, isCurrent: true)
                        layoutPartsCard(for: currentStep)
                        if isLastStep && !dynamicTypeSize.isAccessibilitySize {
                            finishControl
                        }
                    }
                    .padding(.horizontal, KitchenTableTheme.pagePadding + 4)
                    .padding(.top, 8)
                    .padding(.bottom, 16)
                }
                .keepsScroll("cook.step", ofStep: currentStep?.id)
                // The dock: the half on the counter wants the few large controls the dock carries. At accessibility
                // sizes its three buttons would cut their labels short, so the controls stack above the checklist.
                if !dynamicTypeSize.isAccessibilitySize {
                    cookModeBottomActionRail
                }
            }
            .frame(height: bottomHeight)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("cookMode.tabletopControls")
        }
    }

    /// The tabletop controls at accessibility sizes, one to a row with whole labels: Next (or Finish cooking on the
    /// last step), Mark done, then Back.
    private var tabletopStackedControls: some View {
        VStack(spacing: 10) {
            ForEach(CookModeControlPlan.tabletop(isLastStep: isLastStep, accessibilityText: true).stacked, id: \.self) { control in
                switch control {
                case .finish: finishControl
                case .next: nextStepButton(identifier: "cookMode.tabletop.next")
                case .markDone: markDoneButton(identifier: "cookMode.tabletop.markDone")
                case .back, .close: backStepButton(identifier: "cookMode.tabletop.back")
                }
            }
        }
        .controlSize(.large)
    }

    private var tabletopStepPage: some View {
        VStack(alignment: .leading, spacing: 18) {
            cookContextHeader
            currentStepCard
                .id(currentStep?.id)
                .kitchenTransition(.opacity.combined(with: .move(edge: .trailing)))
        }
        .padding(.horizontal, KitchenTableTheme.pagePadding + 4)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("cook.page")
    }

    /// The hairline that marks the fold, like the gutter of an open spread.
    private var tabletopFoldRule: some View {
        ZStack {
            Color.clear
            Rectangle()
                .fill(KitchenTableTheme.spreadGutterRule)
                .frame(height: 1)
        }
        .accessibilityHidden(true)
    }

    /// Cook mode laid open across a wide landscape screen. The left page gathers what this step needs, as a
    /// checklist; the right page is the step itself in large type with its timer. Back sits at the outer corner
    /// of the left page and Next at the outer corner of the right page, like turning a page, so every control
    /// stays well away from the fold in the middle.
    fileprivate func cookModeSpread(_ layout: BookSpreadLayout) -> some View {
        let canvas = spreadCanvas(layout)
        return KitchenTableSpread(layout: layout) {
            VStack(alignment: .leading, spacing: 0) {
                ScrollView {
                    cookSpreadGatherPage(canvas)
                        .spreadPagePadding(.leading, bottom: 24)
                }
                .keepsScroll("cook.step", ofStep: currentStep?.id)
                cookSpreadLeadingControls
                    .spreadPagePadding(.leading, top: 12, bottom: 16)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("cookSpread.gatherPage")
        } trailing: {
            VStack(alignment: .leading, spacing: 0) {
                // Only the page turns. The glass controls stay flat below it, so they never swing with the leaf.
                ScrollView {
                    cookSpreadStepPage(canvas)
                        .spreadPagePadding(.trailing, bottom: 24)
                        .coordinateSpace(.named(Self.spreadStepSpace))
                }
                .keepsScroll("cook.text", ofStep: currentStep?.id)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { spreadStepRoom = $0 }
                .background(KitchenTableTheme.page)
                .modifier(PageCurlSweep(
                    phase: spreadCurlPhase(pageWidth: CGFloat(layout.trailingPage?.width ?? 1)),
                    isForward: spreadCurlIsForward
                ))
                cookSpreadTrailingControls
                    .spreadPagePadding(.trailing, top: 12, bottom: 16)
            }
            .background(KitchenTableTheme.page)
            .contentShape(Rectangle())
            .simultaneousGesture(pageTurnGesture(pageWidth: CGFloat(layout.trailingPage?.width ?? 1)))
            .simultaneousGesture(touchTrackingGesture)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("cookSpread.stepPage")
            .accessibilityAction(named: "Next step") {
                turnPage(to: currentIndex + 1)
            }
            .accessibilityAction(named: "Previous step") {
                turnPage(to: currentIndex - 1)
            }
            .task {
                await playDemoPageTurn()
            }
        }
        .onAppear { isShowingSpread = true }
        .onDisappear { isShowingSpread = false }
    }

    /// A spread page's canvas: one page of the open Duo is the reference, and a page of the iPad's landscape spread
    /// sets the step and what it needs larger. Measured from the step page, the one that scrolls.
    private func spreadCanvas(_ layout: BookSpreadLayout) -> CookCanvas {
        CookCanvas.page(
            width: layout.trailingPage?.width ?? 0,
            height: Double(spreadStepRoom),
            isPad: Self.isPad,
            isMac: Self.isNativeMac,
            isAccessibilityTextSize: dynamicTypeSize.isAccessibilitySize
        )
    }

    /// The ring's largest diameter on the spread's step page: what is left under the step, less the space between
    /// and the page's foot, and the start hint while the ring can keep it. A step that leaves less than the ring's usual
    /// smallest size (the Duo held as a book) gets the compact ring, without the hint, so the ring stays whole above the
    /// controls instead of running under them. Nil until the page has been measured.
    /// On an iPad's larger page the gap above the ring and the hint under it grow with the page (`canvas`).
    private func spreadRingLimit(_ canvas: CookCanvas) -> CGFloat? {
        guard spreadStepRoom > 0, spreadStepTextBottom > 0 else {
            return nil
        }
        let gap = 18 * canvas.scale
        let withHint = spreadStepRoom - spreadStepTextBottom - (gap + 56 * canvas.scale + 24)
        if withHint >= CookTimerRingFace<EmptyView>.minimumDiameter {
            return withHint
        }
        return max(CookTimerRingFace<EmptyView>.compactDiameter, spreadStepRoom - spreadStepTextBottom - (gap + 24))
    }

    private func spreadRingShowsHint(_ canvas: CookCanvas) -> Bool {
        (spreadRingLimit(canvas) ?? .infinity) >= CookTimerRingFace<EmptyView>.minimumDiameter
    }

    /// While a finger drags the right page it lifts, short of edge-on; a turned step then plays the turn.
    private func spreadCurlPhase(pageWidth: CGFloat) -> Double {
        guard !accessibilityReduceMotion else {
            return 1
        }
        if spreadTurnPhase < 1 {
            return spreadTurnPhase
        }
        let dragged = min(1, abs(pageDrag.offset) / max(pageWidth, 1))
        return dragged > 0 ? Double(dragged) * 0.4 : 1
    }

    private var spreadCurlIsForward: Bool {
        spreadTurnPhase < 1 ? spreadTurnIsForward : pageDrag.offset <= 0
    }

    /// Settles the right page from edge-on when the step changed without a turn here, the second half of a turn.
    /// Under Reduce Motion nothing swings: the step page itself crossfades (`cookSpreadStepPage`'s transition,
    /// driven by the turn's crossfade animation).
    private func playSpreadTurn(forward: Bool) {
        guard !accessibilityReduceMotion, isShowingSpread else {
            return
        }
        var reset = Transaction()
        reset.disablesAnimations = true
        withTransaction(reset) {
            spreadTurnIsForward = forward
            spreadTurnPhase = 0.5
        }
        Task { @MainActor in
            withAnimation(.easeOut(duration: (Self.demoPageTurnDuration ?? KitchenSpring.pageTurn.response) / 2)) {
                spreadTurnPhase = 1
            }
        }
    }

    private func cookSpreadGatherPage(_ canvas: CookCanvas) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 8) {
                // A running head is one line, except at accessibility sizes, where the whole title matters more.
                Text(recipe.title)
                    .spreadRunningHead()
                    .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text("Gather")
                        .font(KitchenTypeRole.displayTitle.font(scaledBy: canvas.scale))
                        .foregroundStyle(KitchenTableTheme.ink)
                        .accessibilityAddTraits(.isHeader)
                }
                stepProgressRail
                shoppingStatus
            }

            if viewModel.showsStepAmounts, viewModel.stepOutputChecklistRows.isEmpty, viewModel.ingredientChecklistRows.isEmpty,
               layoutParts(for: currentStep).miseEnPlace.isEmpty {
                Text("Nothing new to gather for this step.")
                    .font(KitchenTableTheme.instructionBody)
                    .foregroundStyle(KitchenTableTheme.ink2)
            }
            Group {
                CookTimerStack(timers: otherRunningTimers)
                stepCard(viewModel, isCurrent: true)
                layoutPartsCard(for: currentStep)
            }
            .dynamicTypeSize(dynamicTypeSize.stepped(up: canvas.typeSteps))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func cookSpreadStepPage(_ canvas: CookCanvas) -> some View {
        if let currentStep {
            VStack(alignment: .leading, spacing: 18 * canvas.scale) {
                Text(viewModel.stepProgressLabel)
                    .spreadRunningHead()
                    .accessibilityIdentifier("cook.step.meta")
                HStack(alignment: .firstTextBaseline, spacing: 14) {
                    Text("\(currentStep.stepNum)")
                        .font(KitchenTypeRole.displayTitle.font(scaledBy: canvas.scale))
                        .foregroundStyle(KitchenTableTheme.brass)
                        .accessibilityHidden(true)
                    Text(currentStep.stepTitle ?? "Step \(currentStep.stepNum)")
                        .font(KitchenTypeRole.sectionTitle.font(scaledBy: canvas.scale * layoutSetting.typeScale))
                        .foregroundStyle(KitchenTableTheme.ink)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityLabel("Current cooking step \(currentStep.stepNum), \(currentStep.stepTitle ?? "Step")")
                }
                Text(currentStep.description)
                    .font(KitchenTypeRole.cookInstruction.font(scaledBy: canvas.scale * layoutSetting.typeScale))
                    .foregroundStyle(KitchenTableTheme.ink)
                    .lineSpacing(6 * canvas.scale)
                    .fixedSize(horizontal: false, vertical: true)
                    .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named(Self.spreadStepSpace)).maxY } action: {
                        spreadStepTextBottom = $0
                    }
                if let timer = viewModel.systemTimer {
                    CookModeSystemTimer(
                        timer: timer,
                        stepTimers: stepTimers,
                        stepKey: stepTimerKey(currentStep),
                        entry: { timerBoard.ordered.first { $0.id == stepTimerKey(currentStep) } },
                        hint: Self.startHint(ingredientCount: viewModel.showsStepAmounts ? currentStep.ingredients.count : 0),
                        isInteractive: true,
                        tapGuard: pageTurnTapGuard,
                        autoStartError: autoStartErrors[currentStep.id]
                    ) {
                        autoStartErrors[currentStep.id] = nil
                        return try await scheduleSystemTimer(timer, step: currentStep).message(startedMessage: CookTimerRingText.started(timer))
                    } cancel: {
                        try cancelSystemTimer(step: currentStep)
                    }
                    .id(timer.stepID)
                    .environment(\.cookTimerRingLimit, spreadRingLimit(canvas))
                    .environment(\.cookTimerShowsHint, spreadRingShowsHint(canvas))
                    .dynamicTypeSize(dynamicTypeSize.stepped(up: canvas.typeSteps))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .id(currentStep.id)
            // The page itself swings on the spine (PageCurlSweep) and the step changes while it is edge-on, with no
            // animation, so a turn never shows two steps. Under Reduce Motion the step crossfades instead.
            .kitchenTransition(.opacity)
        }
    }

    /// Back and Close at the outer corner of the left page, side by side when they fit and stacked when the text is
    /// too large, so they never push the page past its edge or into the gutter.
    private var cookSpreadLeadingControls: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 20) {
                backStepButton(identifier: "cookSpread.back", fullWidth: false)
                    .fixedSize()
                cookSpreadCloseButton
                    .fixedSize()
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: 10) {
                backStepButton(identifier: "cookSpread.back", fullWidth: false)
                cookSpreadCloseButton
            }
        }
        .controlSize(.large)
        // Past AX3 a page is too narrow for "Finish cooking" on one line, and the button style never wraps: at AX5 the
        // button needs about 434 pt, and a page of the open Duo leaves about 407 pt between its margins (475 pt less
        // 28 pt outer and 40 pt gutter-side). The controls stop growing there, as on the cover glance; the step text
        // keeps growing.
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
    }

    private var cookSpreadCloseButton: some View {
        Button(action: close) {
            Label("Close", systemImage: "text.book.closed")
        }
        .buttonStyle(.ouro(.plain, tone: .secondary))
        .accessibilityLabel("Return to recipe detail")
        .accessibilityIdentifier("cookSpread.close")
    }

    /// Mark done and Next at the outer corner of the right page, stacked when the text is too large. On the last step
    /// Finish cooking takes Next's place, so it stays on screen however long the step's text runs.
    private var cookSpreadTrailingControls: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                Spacer(minLength: 0)
                markDoneButton(identifier: "cookSpread.markDone")
                    .fixedSize()
                cookSpreadForwardControl
                    .fixedSize()
            }
            VStack(alignment: .trailing, spacing: 10) {
                cookSpreadForwardControl
                markDoneButton(identifier: "cookSpread.markDone")
            }
        }
        .controlSize(.large)
        .dynamicTypeSize(...DynamicTypeSize.accessibility3)
    }

    @ViewBuilder private var cookSpreadForwardControl: some View {
        if CookModeControlPlan.forward(isLastStep: isLastStep) == .finish {
            finishControl
        } else {
            nextStepButton(identifier: "cookSpread.next")
        }
    }
}

// MARK: Voice

/// A line the voice pill shows. Each one has its own identity, so the same words heard twice show twice.
struct CookVoiceNotice: Equatable {
    let id = UUID()
    let text: String
    /// Shown until the state changes, rather than for a few seconds.
    var persists = false
    /// Offers a way to allow the microphone in Settings.
    var offersSettings = false
}

extension CookModeView {
    /// The mic beside More. Off it is `mic`; listening it fills and wears a brass live dot; refused, it is slashed.
    var voiceMicButton: some View {
        Button {
            voice.toggle()
        } label: {
            // A drawn label, not a `Label`: the toolbar turns a plain symbol into a bar button image and drops the dot.
            ZStack(alignment: .topTrailing) {
                Image(systemName: voiceMicSymbol)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 28, height: 28)
                if voice.state.isMicLive {
                    Circle()
                        .fill(KitchenTableTheme.brass)
                        .frame(width: 8, height: 8)
                        .offset(x: 1, y: 1)
                        .transition(accessibilityReduceMotion ? .opacity : .scale.combined(with: .opacity))
                }
            }
            .animation(KitchenMotion.animation(.snappy, reduceMotion: accessibilityReduceMotion), value: voice.state)
            .accessibilityHidden(true)
        }
        .accessibilityLabel(voiceMicTitle)
        .accessibilityIdentifier("cookMode.voice")
    }

    private var voiceMicSymbol: String {
        switch voice.state {
        case .off: "mic"
        case .requestingPermission, .listening: "mic.fill"
        case .unavailable: "mic.slash"
        }
    }

    private var voiceMicTitle: String {
        CookVoiceNoticeText.micLabel(for: voice.state, preparing: voice.isPreparing)
    }

    @ViewBuilder var voiceNoticePill: some View {
        let notice = voice.isPreparing ? CookVoiceNotice(text: CookVoiceNoticeText.preparing, persists: true) : voiceNotice
        HStack(spacing: 0) {
            Color.clear.frame(width: showsCoverGlance ? 0 : voiceNoticeStepPageMinX, height: 0)
            ZStack {
                if let notice {
                    voiceNoticeContent(notice)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 6)
                        // Under Reduce Motion the line only fades.
                        .transition(accessibilityReduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                        .id(notice.id)
                        .task(id: notice.id) {
                            guard !notice.persists else { return }
                            try? await Task.sleep(for: .seconds(4))
                            guard !Task.isCancelled, voiceNotice?.id == notice.id else { return }
                            withAnimation(KitchenMotion.animation(.glide, reduceMotion: accessibilityReduceMotion)) {
                                voiceNotice = nil
                            }
                        }
                }
            }
            .frame(maxWidth: .infinity)
        }
        .clipped()
        .animation(KitchenMotion.animation(.glide, reduceMotion: accessibilityReduceMotion), value: notice?.id)
    }

    private func voiceNoticeContent(_ notice: CookVoiceNotice) -> some View {
        HStack(spacing: 10) {
            Text(notice.text)
                .accessibilityIdentifier("cookMode.voice.notice")
            if notice.offersSettings {
                Button("Settings") {
                    openURL(Self.microphoneSettingsURL)
                }
                .fontWeight(.semibold)
                .foregroundStyle(KitchenTableTheme.brass)
                .accessibilityLabel("Open Settings")
                .accessibilityIdentifier("cookMode.voice.settings")
            }
        }
        .font(KitchenTableTheme.uiLabel)
        // A passing line: past AX2 it would push the step too far down.
        .dynamicTypeSize(...DynamicTypeSize.accessibility2)
        .foregroundStyle(KitchenTableTheme.ink)
        .multilineTextAlignment(.center)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(KitchenTableTheme.page, in: Capsule(style: .continuous))
        .glassEffect(.regular, in: Capsule(style: .continuous))
    }

    private static var microphoneSettingsURL: URL {
#if os(iOS)
        URL(string: UIApplication.openSettingsURLString)!
#else
        URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Microphone")!
#endif
    }

    func voiceStateChanged(_ state: CookVoiceListenerState) {
        if state == .listening {
            // One live mic: in Split View both windows hear the cook, so only one may act on what it hears.
            CookModeSessionCenter.shared.voiceTurnedOn(token: sessionToken)
        }
        switch CookVoiceNoticeChange.on(state) {
        case .clear:
            voiceNotice = nil
        case .keep:
            break
        case .show(let text, let persists, let offersSettings):
            showVoiceNotice(text, persists: persists, offersSettings: offersSettings)
        }
    }

    /// `-SpoonjoyVoiceDemo YES` (DEBUG): three seconds after cook mode opens the mic turns on by itself, and every
    /// voice line stays up, so the Duo tour can photograph them. Always false in release builds.
    private static let voiceDemo: Bool = {
#if DEBUG
        UserDefaults.standard.bool(forKey: "SpoonjoyVoiceDemo")
#else
        false
#endif
    }()

    func playVoiceDemo() async {
        guard Self.voiceDemo else {
            return
        }
        // SwiftUI can cancel and restart this task while the screen settles, so a cancelled wait must not turn the mic
        // on, and a restarted one must not turn it back off.
        do {
            try await Task.sleep(for: .seconds(3))
        } catch {
            return
        }
        guard !voice.state.isToggledOn else {
            return
        }
        voice.toggle()
    }

    /// Shows a line and has VoiceOver read it. The mic is told, so VoiceOver's voice is never taken for the cook's.
    private func showVoiceNotice(_ text: String, persists: Bool = false, offersSettings: Bool = false) {
        voiceNotice = CookVoiceNotice(text: text, persists: persists || Self.voiceDemo, offersSettings: offersSettings)
        voice.announced(text, spokenAloud: accessibilityVoiceOverEnabled)
        AccessibilityNotification.Announcement(text).post()
    }

    /// A heard command runs the same action as its button, so the page turns (or crossfades under Reduce Motion)
    /// exactly as a tap would.
    func perform(voiceCommand command: CookVoiceCommand) {
        switch CookVoiceAction.resolve(command, viewModel: viewModel) {
        case .turn(let forward, let notice):
            forward ? advance() : previous()
            showVoiceNotice(notice)
        case .notice(let notice):
            showVoiceNotice(notice)
        case .read(let text, let notice):
            voice.read(text)
            showVoiceNotice(notice)
        case .session(let sessionCommand):
            runVoiceSessionCommand(sessionCommand)
        }
    }

    /// Timer and check-all go through the session center, the path Siri and the Live Activity take, so a running
    /// timer is never set twice. They act on this screen's recipe, whichever window owns the session.
    private func runVoiceSessionCommand(_ command: CookModeSessionCommand) {
        Task { @MainActor in
            do {
                showVoiceNotice(try await CookModeSessionCenter.shared.perform(command, token: sessionToken))
            } catch {
                showVoiceNotice(CookVoiceAction.failureNotice(for: error))
            }
        }
    }
}

private extension View {
    /// The scene phase can lag when the window shares the screen; the app-wide notifications stop the mic the moment
    /// the app leaves the foreground or the screen locks.
    func stopsVoiceWhenTheAppLeaves(_ voice: CookVoiceController) -> some View {
#if os(iOS)
        let events: [Notification.Name: CookVoiceEvent] = [
            UIApplication.willResignActiveNotification: .sceneInactive,
            UIApplication.didBecomeActiveNotification: .sceneActive,
            UIApplication.didEnterBackgroundNotification: .sceneBackground,
            UIApplication.protectedDataWillBecomeUnavailableNotification: .sceneBackground
        ]
#else
        let events: [Notification.Name: CookVoiceEvent] = [
            NSApplication.didResignActiveNotification: .sceneInactive,
            NSApplication.didBecomeActiveNotification: .sceneActive,
            NSApplication.didHideNotification: .sceneBackground
        ]
#endif
        return onReceive(Publishers.MergeMany(events.keys.map { NotificationCenter.default.publisher(for: $0) })) { note in
            voice.send(events[note.name] ?? .sceneBackground)
        }
    }
}

#if DEBUG
/// Appends each posture cook mode takes, with every running timer's end date, to `tmp/spoonjoy-cook-timer.log` in the
/// app's data container. The Duo tour folds the phone with a timer running and fails if an end date moves.
enum CookTimerProbe {
    static func record(posture: CookPosture, timers: [CookTimerEntry]) {
        let ends = timers
            .map { "\($0.id)=\(String(format: "%.3f", $0.endsAt.timeIntervalSince1970))" }
            .joined(separator: ",")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("spoonjoy-cook-timer.log")
        let line = Data("posture=\(posture) timers=\(ends)\n".utf8)
        if let handle = try? FileHandle(forWritingTo: url) {
            handle.seekToEndOfFile()
            handle.write(line)
            try? handle.close()
        } else {
            try? line.write(to: url)
        }
    }
}
#endif

private struct CookModeIngredientChecklistLabel: View {
    let row: CookModeChecklistRow
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.recipeLayoutSetting) private var layoutSetting

    /// At accessibility sizes the amount goes above the name, so neither breaks mid-word beside the other.
    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    quantity
                    title
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    title
                        .layoutPriority(1)
                    Spacer(minLength: 8)
                    quantity
                        .fixedSize(horizontal: true, vertical: false)
                }
            }
        }
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// The name in serif with its aisle under it, as on the recipe page. The check style strikes it through.
    private var title: some View {
        KitchenIngredientText(
            name: row.title,
            note: ShoppingPresentationModel.aisleLabel(forIngredientNamed: row.title),
            nameLineLimit: 3
        )
    }

    @ViewBuilder private var quantity: some View {
        if !row.quantityText.isEmpty {
            Text(row.quantityText)
                .font(KitchenTypeRole.uiLabel.font(scaledBy: layoutSetting.typeScale))
                .foregroundStyle(KitchenTableTheme.ink2)
                .monospacedDigit()
                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                .minimumScaleFactor(dynamicTypeSize.isAccessibilitySize ? 1 : 0.82)
        }
    }
}

private extension Recipe {
    var cookModeIdentityKey: String {
        (
            [id] +
            steps.map(\.id) +
            steps.map { step in "duration:\(step.id):\(step.duration.map(String.init) ?? "none")" } +
            steps.flatMap { $0.ingredients.map(\.id) } +
            steps.flatMap { $0.usingSteps.map(\.id) }
        ).joined(separator: "|")
    }
}

/// The timer ring gives under the finger, a little, and springs back, as Clock's Start button does. The style only
/// reports the press; the ring scales as a whole, arc and all, so the faces never part from it.
private struct CookTimerRingPressStyle: ButtonStyle {
    @Binding var isPressed: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .onChange(of: configuration.isPressed) { _, pressed in
                isPressed = pressed
            }
    }
}

/// The step's one timer, as a ring. Tapping the ring sets the step's system alarm; checking every ingredient sets it
/// too. While it runs the digits count down and roll, the arc shrinks, and Cancel ends the alarm.
private struct CookModeSystemTimer: View {
    let timer: CookModeSystemTimerViewModel
    @ObservedObject var stepTimers: CookStepTimerRegistry
    /// The signed-in cook's key for this step's timer; nil with no one signed in.
    let stepKey: String?
    /// The running timer's end date and length, read when the ring redraws.
    let entry: () -> CookTimerEntry?
    let hint: String
    let isInteractive: Bool
    var tapGuard = CookPageTurnTapGuard()
    /// Why this step's timer did not start by itself, until the ring is tapped.
    var autoStartError: String?
    let schedule: () async throws -> String
    let cancel: () throws -> Void

    /// False on a page with room only for the compact ring.
    @Environment(\.cookTimerShowsHint) private var showsHint
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isScheduling = false
    @State private var ringPressed = false
    @State private var statusMessage: String?
    @State private var errorMessage: String?

    var body: some View {
        VStack(spacing: 10) {
            timerAction
                .frame(maxWidth: .infinity)

            // While the step's alarm runs, the ring is the status, so the message from setting it is not repeated.
            switch CookTimerRingLine.resolve(status: statusMessage, error: errorMessage, autoStartError: autoStartError, alarmIsSet: stepTimerIsSet) {
            case .status(let statusMessage):
                Label(statusMessage, systemImage: "checkmark.circle")
                    .font(KitchenTableTheme.uiLabel)
                    .foregroundStyle(KitchenTableTheme.herb)
                    .accessibilityIdentifier("cookMode.timer.status")
                    .transition(handOver())
            case .error(let errorMessage):
                Label(errorMessage, systemImage: "exclamationmark.triangle")
                    .font(KitchenTableTheme.uiLabel)
                    .foregroundStyle(KitchenTableTheme.tomato)
                    .accessibilityIdentifier("cookMode.timer.error")
                    .transition(handOver())
            case nil:
                EmptyView()
            }
        }
        .animation(KitchenMotion.animation(.glide, reduceMotion: reduceMotion), value: statusMessage)
        .animation(KitchenMotion.animation(.glide, reduceMotion: reduceMotion), value: errorMessage)
        .frame(maxWidth: .infinity)
        // Inert, not disabled: a neighbouring page's ring keeps its colours, so nothing changes on it as it turns in.
        .allowsHitTesting(isInteractive)
    }

    private var stepTimerIsSet: Bool {
        stepKey.flatMap { stepTimers.alarmID(forStep: $0) } != nil
    }

    private var durationClock: String {
        CookTimerDigits.clock(TimeInterval(timer.durationSeconds))
    }

    private func scheduleTimer() {
        // VoiceOver and Switch Control can activate the ring while hit testing is off.
        guard !isScheduling, tapGuard.allowsTap() else { return }
        isScheduling = true
        statusMessage = nil
        errorMessage = nil
        Task {
            do {
                let message = try await schedule()
                await MainActor.run {
                    statusMessage = message
                    isScheduling = false
                }
            } catch {
                await MainActor.run {
                    errorMessage = CookTimerRingText.startFailed(error, timer: timer)
                    isScheduling = false
                }
            }
        }
    }

    /// Cancelling ends the system alarm, which also removes its Lock Screen and Dynamic Island countdown.
    private func cancelTimer() {
        guard tapGuard.allowsTap() else { return }
        statusMessage = nil
        errorMessage = nil
        do {
            try cancel()
            statusMessage = CookTimerRingText.cancelled(timer)
        } catch {
            errorMessage = CookTimerRingText.cancelFailed
        }
    }

    /// Words that change in place hand over in turn, never on top of each other: the old words lift and go in 70 ms,
    /// then the new settle in. `delay` lets a third line wait its turn. The same under Reduce Motion, which keeps the
    /// fades and drops only the 3 pt drift.
    private func handOver(after delay: Double = 0.07) -> AnyTransition {
        let drift: CGFloat = reduceMotion ? 0 : 3
        return .asymmetric(
            insertion: .opacity.combined(with: .offset(y: drift))
                .animation(KitchenMotion.slowedForMotionChecks(.easeOut(duration: 0.14).delay(delay))),
            removal: .opacity.combined(with: .offset(y: -drift))
                .animation(KitchenMotion.slowedForMotionChecks(.easeIn(duration: 0.07)))
        )
    }

    @ViewBuilder private var timerAction: some View {
#if os(iOS)
        if #available(iOS 26.1, *) {
            ringControl
        } else {
            unavailableCue
        }
#elseif os(macOS)
        // The Mac has no system alarms; the ring runs an in-app countdown (`CookModeInAppTimers`) instead.
        ringControl
#else
        unavailableCue
#endif
    }

#if os(iOS) || os(macOS)
    private var ringControl: some View {
        // The two faces carry the ring's controls and what VoiceOver reads, and swap in place. What the eye sees
        // is drawn once over both: the arc, which sweeps in and unwinds, the digits, which roll, and the label
        // under them, which crossfades. Below the ring, Cancel and the hint crossfade the same way.
        VStack(spacing: 10) {
            // A ZStack, not a Group: a Group would hand the overlay to each face, and it would leave with it.
            ZStack {
                if stepTimerIsSet {
                    runningRing
                        .transition(.identity)
                } else {
                    startButton
                        .transition(.identity)
                }
            }
            .overlay {
                ringDrawing
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .scaleEffect(ringPressed && !reduceMotion ? 0.95 : 1)
            .opacity(ringPressed && reduceMotion ? 0.7 : 1)
            .animation(KitchenMotion.animation(.snappy, reduceMotion: reduceMotion), value: ringPressed)
            // A face that goes while a finger is on it (the timer set from elsewhere) never reports the lift.
            .onChange(of: stepTimerIsSet) { _, _ in
                ringPressed = false
            }

            ZStack(alignment: .top) {
                if stepTimerIsSet {
                    cancelButton
                        .transition(handOver())
                } else if showsHint {
                    Text(hint)
                        .font(KitchenTableTheme.meta)
                        .foregroundStyle(KitchenTableTheme.ink2)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("cook.timer.hint")
                        // After Cancel has gone and the status line has begun, so no two lines share a moment.
                        .transition(handOver(after: 0.14))
                }
            }
            .animation(KitchenMotion.animation(.glide, reduceMotion: reduceMotion), value: stepTimerIsSet)
        }
    }

    /// The step already has a system alarm, so the ring counts it down and offers Cancel; a second alarm cannot be set.
    private var runningRing: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let running = entry()
            CookTimerRingFace(fraction: nil) {
                VStack(spacing: 4) {
                    Group {
                        if let running {
                            CookTimerDigits(timer: running, font: KitchenTableTheme.timer)
                        } else {
                            Text(durationClock)
                                .font(KitchenTableTheme.timer)
                        }
                    }
                    // Clear: `ringDrawing` draws the digits and label the eye sees; these give VoiceOver and the layout.
                    .foregroundStyle(.clear)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .accessibilityIdentifier("cook.timer.running")

                    Text(running?.isPaused == true ? "Paused" : "\(timer.durationLabel) timer")
                        .font(KitchenTableTheme.meta)
                        .foregroundStyle(.clear)
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                        .minimumScaleFactor(0.7)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("cook.timer.ring")
    }

    /// The ring as the eye sees it, over both faces: the arc, the digits and the label under them.
    private var ringDrawing: some View {
        let running = stepTimerIsSet ? entry() : nil
        // Ticks fall on the alarm's whole seconds, so the digits change when the system countdown does. An idle ring
        // has nothing to count.
        let ticks = running.map { $0.endsAt.addingTimeInterval(-(max(0, ceil($0.endsAt.timeIntervalSinceNow)) + 1)) } ?? .now
        return TimelineView(.periodic(from: ticks, by: stepTimerIsSet ? 1 : 3_600)) { context in
            CookTimerRingFace(fraction: runningFraction(at: context.date), drawsTrack: false) {
                VStack(spacing: 4) {
                    // Two clocks. Starting changes nothing the eye can read (the countdown begins at the step's
                    // length), so they swap in place and the first second rolls in with the system's own numeric
                    // transition. Stopping hands the clock over whole, as Clock resets: it never rolls back.
                    ZStack {
                        if stepTimerIsSet {
                            let clock = ringClock(running, at: context.date)
                            ringDigits(clock)
                                .contentTransition(.numericText(countsDown: true))
                                .animation(reduceMotion ? nil : .default, value: clock)
                                .transition(.asymmetric(insertion: .identity, removal: handOver()))
                        } else {
                            ringDigits(durationClock)
                                .transition(.asymmetric(insertion: handOver(after: 0.04), removal: .identity))
                        }
                    }

                    ZStack {
                        if stepTimerIsSet {
                            Text(running?.isPaused == true ? "Paused" : "\(timer.durationLabel) timer")
                                .font(KitchenTableTheme.meta)
                                .foregroundStyle(KitchenTableTheme.ink2)
                                .lineLimit(2)
                                .multilineTextAlignment(.center)
                                .minimumScaleFactor(0.7)
                                .transition(handOver())
                        } else {
                            // While the alarm is being set, Start dims rather than changing its words.
                            Label("Start", systemImage: "play.fill")
                                .font(KitchenTableTheme.meta.weight(.semibold))
                                .foregroundStyle(KitchenTableTheme.brass)
                                .opacity(isScheduling ? 0.4 : 1)
                                .transition(handOver())
                        }
                    }
                    .animation(KitchenMotion.animation(.snappy, reduceMotion: reduceMotion), value: isScheduling)
                }
                .animation(KitchenMotion.animation(.glide, reduceMotion: reduceMotion), value: stepTimerIsSet)
            }
        }
    }

    private func ringDigits(_ clock: String) -> some View {
        Text(clock)
            .font(KitchenTableTheme.timer)
            .monospacedDigit()
            .foregroundStyle(KitchenTableTheme.ink)
            .lineLimit(1)
            .minimumScaleFactor(0.5)
    }

    /// The time left on the step's alarm, or the step's length while it is not set.
    private func ringClock(_ running: CookTimerEntry?, at date: Date) -> String {
        guard let running else { return durationClock }
        return CookTimerDigits.clock(running.pausedRemaining ?? max(0, running.endsAt.timeIntervalSince(date)))
    }

    /// The share of the step's alarm still to run, or nil while it is not set.
    private func runningFraction(at date: Date) -> Double? {
        guard stepTimerIsSet else { return nil }
        return entry().map { Self.remainingFraction($0, now: date) } ?? 1
    }

    private static func remainingFraction(_ entry: CookTimerEntry, now: Date) -> Double {
        guard entry.duration > 0 else {
            return 1
        }
        let remaining = entry.pausedRemaining ?? max(0, entry.endsAt.timeIntervalSince(now))
        return remaining / entry.duration
    }

    /// "Cancel timer", "Cancel" where that does not fit (the largest text on a narrow screen), and the icon alone where
    /// even that does not (AX5 in a cook card, where "Cancel" ran its icon past the card's edge). A button wider than
    /// the page would widen the whole page and clip it.
    private var cancelButton: some View {
        ViewThatFits(in: .horizontal) {
            cancelButton(title: "Cancel timer")
            cancelButton(title: "Cancel")
            cancelButton(title: "Cancel", iconOnly: true)
        }
    }

    private func cancelButton(title: String, iconOnly: Bool = false) -> some View {
        Button(role: .cancel) {
            cancelTimer()
        } label: {
            if iconOnly {
                Label(title, systemImage: "xmark.circle")
                    .labelStyle(.iconOnly)
            } else {
                Label(title, systemImage: "xmark.circle")
            }
        }
        .buttonStyle(.ouro(.plain, tone: .secondary, fullWidth: true))
        .fixedSize()
        .accessibilityLabel("Cancel the \(timer.durationLabel) timer")
        .accessibilityIdentifier("cookMode.timer.cancel")
    }

    /// The ring before the timer runs: the step's length in a faint track. The whole ring is the button.
    private var startButton: some View {
        Button {
            scheduleTimer()
        } label: {
            CookTimerRingFace(fraction: nil) {
                VStack(spacing: 4) {
                    // Clear: `ringDrawing` draws what the eye sees; these give the layout.
                    Text(durationClock)
                        .font(KitchenTableTheme.timer)
                        .foregroundStyle(.clear)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                    Label("Start", systemImage: "play.fill")
                        .font(KitchenTableTheme.meta.weight(.semibold))
                        .foregroundStyle(.clear)
                }
            }
            .contentShape(Circle())
        }
        .buttonStyle(CookTimerRingPressStyle(isPressed: $ringPressed))
        .allowsHitTesting(!isScheduling)
        .accessibilityLabel(timer.startButtonTitle)
        .accessibilityValue(isScheduling ? "Setting system timer" : "")
        .accessibilityIdentifier("cook.timer.ring")
    }
#endif

    /// Without system alarms (Mac, older iOS) the ring still shows the step's length, and says why it cannot start.
    private var unavailableCue: some View {
        VStack(spacing: 10) {
            CookTimerRingFace(fraction: nil) {
                Text(durationClock)
                    .font(KitchenTableTheme.timer)
                    .foregroundStyle(KitchenTableTheme.ink2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
            }
            .accessibilityHidden(true)
            Label(timer.systemUnavailableMessage, systemImage: "iphone")
                .font(KitchenTableTheme.uiLabel)
                .foregroundStyle(KitchenTableTheme.ink2)
                .lineLimit(3)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}


enum CookModeAlarmKitTimerScheduler {
    @MainActor static var alarms: CookStepAlarms {
        CookStepAlarms(schedule: { timer, recipe, step in try await schedule(timer: timer, recipe: recipe, step: step) }, cancel: { try cancel(alarmID: $0) })
    }

    @MainActor static func schedule(timer: CookModeSystemTimerViewModel, recipe: Recipe, step: RecipeStep) async throws -> UUID {
#if os(iOS) && canImport(AlarmKit)
        if #available(iOS 26.1, *) {
            var alarmID: UUID?
            let client = CookModeSystemTimerSchedulingClient(
                authorizationState: {
                    authorizationState(from: AlarmManager.shared.authorizationState)
                },
                requestAuthorization: {
                    authorizationState(from: try await AlarmManager.shared.requestAuthorization())
                },
                schedule: {
                    alarmID = try await scheduleAlarm(timer: timer, recipe: recipe, step: step)
                }
            )
            try await CookModeSystemTimerScheduler.schedule(using: client)
            guard let alarmID else {
                throw CookModeSystemTimerSchedulingError.schedulingFailed
            }
            return alarmID
        }
#endif
        throw CookModeSystemTimerSchedulingError.unsupportedPlatform
    }

    @MainActor static func cancel(alarmID: UUID) throws {
#if os(iOS) && canImport(AlarmKit)
        if #available(iOS 26.1, *) {
            try AlarmManager.shared.cancel(id: alarmID)
            return
        }
#endif
        throw CookModeSystemTimerSchedulingError.unsupportedPlatform
    }

#if os(iOS) && canImport(AlarmKit)
    @available(iOS 26.1, *)
    @MainActor private static func authorizationState(
        from state: AlarmManager.AuthorizationState
    ) -> CookModeSystemTimerAuthorizationState {
        switch state {
        case .authorized:
            return .authorized
        case .notDetermined:
            return .notDetermined
        case .denied:
            return .denied
        @unknown default:
            return .denied
        }
    }

    @available(iOS 26.1, *)
    @MainActor private static func scheduleAlarm(
        timer: CookModeSystemTimerViewModel,
        recipe: Recipe,
        step: RecipeStep
    ) async throws -> UUID {
        let presentation = AlarmPresentation(
            alert: AlarmPresentation.Alert(
                title: LocalizedStringResource("\(step.stepTitle ?? recipe.title) is ready")
            ),
            countdown: AlarmPresentation.Countdown(
                title: LocalizedStringResource("\(step.stepTitle ?? "Step \(step.stepNum)") timer"),
                pauseButton: AlarmButton(
                    text: "Pause",
                    textColor: .white,
                    systemImageName: "pause.fill"
                )
            ),
            paused: AlarmPresentation.Paused(
                title: LocalizedStringResource("\(step.stepTitle ?? "Step \(step.stepNum)") timer paused"),
                resumeButton: AlarmButton(
                    text: "Resume",
                    textColor: .white,
                    systemImageName: "play.fill"
                )
            )
        )
        let metadata = SpoonjoyCookTimerMetadata(
            recipeID: recipe.id,
            recipeTitle: recipe.title,
            stepID: step.id,
            stepNumber: step.stepNum,
            stepTitle: step.stepTitle ?? "Step \(step.stepNum)",
            durationMinutes: timer.durationMinutes,
            deepLink: DeepLinkURLBuilder.url(for: .recipeDetail(id: recipe.id, presentation: .cook)).absoluteString
        )
        let attributes = AlarmAttributes(
            presentation: presentation,
            metadata: metadata,
            tintColor: KitchenTableTheme.herb
        )
        let configuration = AlarmManager.AlarmConfiguration.timer(duration: TimeInterval(timer.durationSeconds),
            attributes: attributes
        )
        let alarmID = UUID()
        _ = try await AlarmManager.shared.schedule(id: alarmID, configuration: configuration)
        return alarmID
    }
#endif
}

/// The page turn on the open-flat spread. SwiftUI has no page curl, so the right page swings on its spine like a
/// leaf: at the middle of a turn it stands edge-on, foreshortened toward the fold and shaded as it leaves the light,
/// while a soft shadow sweeps across it, from the outer edge to the fold on a forward turn and back again on a turn
/// back. At 0 and 1 the page lies flat with no shadow. Reduce Motion never drives it.
private struct PageCurlSweep: ViewModifier, Animatable {
    nonisolated var phase: Double
    nonisolated let isForward: Bool

    nonisolated var animatableData: Double {
        get { phase }
        set { phase = newValue }
    }

    /// How far the page swings off the spine at the middle of a turn: edge-on, where the step changes unseen.
    private static let liftDegrees = 90.0
    /// How dark the page gets at the middle of a turn, as a multiple of the fold's shadow.
    private static let leafShade = 3.0

    func body(content: Content) -> some View {
        let lift = sin(.pi * min(max(phase, 0), 1))
        let degrees = Self.liftDegrees * lift
        // The shade and the sweep sit on the page before it swings, so they turn with it.
        return content
            .overlay {
                KitchenTableTheme.foldShadow
                    .opacity(Self.leafShade * lift)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .overlay {
                GeometryReader { proxy in
                    let width = proxy.size.width
                    let band = min(120, width * 0.35)
                    let travel = isForward ? 1 - phase : phase
                    LinearGradient(
                        stops: [
                            .init(color: KitchenTableTheme.foldShadow.opacity(0), location: 0),
                            .init(color: KitchenTableTheme.foldShadow, location: 0.6),
                            .init(color: KitchenTableTheme.foldShadow.opacity(0), location: 1)
                        ],
                        startPoint: isForward ? .trailing : .leading,
                        endPoint: isForward ? .leading : .trailing
                    )
                    .frame(width: band)
                    .offset(x: width * travel - band / 2)
                    .opacity(lift)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            // At edge-on and past it the page's back would face the cook, so the page hides.
            .opacity(degrees < 89.5 ? 1 : 0)
            .rotation3DEffect(
                .degrees((isForward ? -1 : 1) * degrees),
                axis: (x: 0, y: 1, z: 0),
                anchor: .leading,
                perspective: 0.45
            )
    }
}
