import SpoonjoyCore
import Foundation
import OuroHX
import SwiftUI
#if os(iOS)
import UIKit
#endif

#if canImport(AppIntents)
import AppIntents
#endif

struct PlatformNavigationView: View {
    private static let screenshotDisableSearchFocusEnvironmentKey = "SPOONJOY_SCREENSHOT_DISABLE_SEARCH_FOCUS"

    @Binding var navigation: AppNavigationState
    @Binding var search: SearchState

    @Environment(\.openURL) private var openURL
#if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
#endif
    @FocusState private var isSearchFieldFocused: Bool
    @State private var compactTabs: CompactTabNavigation
    // One cover-zoom namespace per tab stack: a cover tapped in a tab zooms into the recipe that tab pushes.
    @Namespace private var kitchenRecipeZoom
    @Namespace private var recipesRecipeZoom
    @Namespace private var planRecipeZoom
    @Namespace private var shoppingRecipeZoom
    @Namespace private var searchRecipeZoom
    @State private var activeSearch: ActiveSearchSurfaceState?
    @State private var liveSearchRequestMarker: LiveSearchRequestMarker?
    @State private var splitColumnVisibility: NavigationSplitViewVisibility = .automatic
    /// The split view's detail stack: the sidebar destination at the root and the pages opened from it pushed on top.
    @State private var splitDetail = SplitDetailNavigation()
    @State private var isSidebarCookbookContentsExpanded = true
    /// Photos chosen on create whose upload failed, by recipe ID. The recipe page shows a retry for each.
    @Environment(\.scenePhase) private var scenePhase
    /// What the chef is part-way through, for the tab bar's switcher; absent in previews and fixtures.
    @Environment(CookingNowCenter.self) private var cookingNow: CookingNowCenter?
#if os(iOS)
    /// Where the tab bar's Cooking now accessory sits on screen, while it shows.
    @State private var cookingNowAccessoryFrame: CGRect?
    /// Whether the Search tab held a query when it was selected, kept until another tab is, so typing (which changes the
    /// tab's query) never changes how its field activates under the keyboard. Nil while another tab is selected.
    @State private var searchTabSelectedHoldingQuery: Bool?
    /// Cook mode on the phone, kept while it closes, and where its Cook buttons are and how far open it is.
    @State private var cookSheet: CookSheet?
    @State private var cookLaunchSources = CookLaunchSources()
    /// When a Cook or Keep cooking tap last asked for cook mode. Only those grow from their button; a session restored
    /// at launch or brought back by a link is simply there.
    @State private var cookOpenRequestedAt: Date?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
#endif
    /// At the accessibility sizes a large bar title ends in "…" ("Cookbo…"), so the bar's title goes inline and the
    /// page's own heading, which wraps, carries the title. A shared list's name wraps in the sidebar at those sizes too.
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var pendingCoverUploads: [String: PendingRecipeCoverUpload] = [:]
    @State private var isRetryingCoverUpload = false
    /// Add a recipe replaces the old New Recipe form: every create entry, ⌘N and `/recipes/new` open this sheet.
    @State private var isAddRecipePresented = false
    /// My Recipes' filter, kept while the app runs.
    @State private var recipesFilter = OrganizerFilter()
    /// Where the Cooks sheet is up. The shell holds it, so that going back or switching tabs closes it.
    @State private var cookLogSheet: CookLogSheetPlace?
    /// What happened after a recipe row's Add to list, shown briefly over the page.
    @State private var listAddNotice: RecipeListAddNotice?
    @State private var mealPlanner = MealPlanner()
    /// Shopping's Add from recipe is open.
    @State private var isPickingShoppingRecipe = false
    /// The recipe picked there, until the list adds it.
    @State private var pickedShoppingRecipe: Recipe?
    /// The shared list this window's Shopping shows, or nil for the cook's own.
    @Binding private var chosenSharedList: SharedShoppingList.ID?
#if os(iOS)
    @State private var shellWindowSize: CGSize = .zero
    @State private var shellHingeDivision: SpreadDivision?
    /// The sidebar as it was before a page took the whole window, to put back when that page is left.
    @State private var sidebarBeforePage: NavigationSplitViewVisibility?
    @State private var sidebarHiddenAt: Date?
#endif
    /// Closes the Search tab's search; nil while none is open.
    @State private var closeTabSearch: DismissSearchAction?
    /// The window grew too wide for the tabs in mid-search, and that search is being closed. The tab bar then clears its
    /// words and goes back to the tab before, so what the tabs report is ignored.
    @State private var isClosingTabSearch = false

    private let contentState: NativeShellContentState
    private let offlineIndicatorState: OfflineIndicatorState
    private let dismissOfflineIndicator: @MainActor @Sendable () -> Void
    private let queueMutation: @Sendable (NativeQueuedMutation) async throws -> Void
    private let queueMutations: @Sendable ([NativeQueuedMutation], Bool) async throws -> NativeQueuedMutationBatchResult
    private let discardQueuedMutation: @Sendable (String) async throws -> Void
    private let serverHasMealPlanner: Bool
    private let refreshMealPlan: @MainActor @Sendable (MealPlanDays) async throws -> Void
    private let removeFromMealPlan: @MainActor @Sendable (String, String) async throws -> Void
    private let retryHeldChanges: @Sendable () async -> Void
    private let resolveRecipeEditConflict: @Sendable (String, NativeRecipeEditChoice) async throws -> Void
    /// Asks the live store to sync. The store owns the sync task, so this view going away cannot cancel it.
    /// Nil only for the hermetic fixture, which supplies its own coordinator.
    private let requestSync: (@MainActor @Sendable () async -> Void)?
    private let executeRecipeEditorRequest: @MainActor @Sendable (APIRequestBuilder, NativeQueuedMutation?) async throws -> Void
    private let recordSentChanges: @MainActor @Sendable ([NativeQueuedMutation]) async throws -> Void
    private let executeRecipeCreateRequest: @MainActor @Sendable (APIRequestBuilder, [NativeQueuedMutation]) async throws -> String?
    private let executeSettingsActionRequest: @MainActor @Sendable (APIRequestBuilder, SettingsActionResponseHandling, NativeQueuedMutation?) async throws -> SettingsActionOutcome?
    private let executeCaptureImportRequest: @MainActor @Sendable (APIRequestBuilder) async throws -> RecipeImportResponse
    private let performShoppingMutationHandler: @MainActor @Sendable (ShoppingSurfaceMutationPlan) async throws -> ShoppingSurfaceMutationOutcome
    private let refreshSharedLists: @MainActor @Sendable () async throws -> Void
    private let householdActions: HouseholdActions
    private let shoppingMutationFeedback: ShoppingMutationFeedback?
    private let retryShoppingMutationRecovery: @MainActor @Sendable () async throws -> ShoppingSurfaceMutationOutcome
    private let performSettingsSessionOperation: @MainActor @Sendable (SettingsSessionOperation) async throws -> Void
    private let retrySync: @MainActor @Sendable () async -> Void
    private let checkNotificationPermission: @MainActor @Sendable () async -> APNsPermissionState
    private let requestNotificationPermission: @MainActor @Sendable () async throws -> APNsPermissionState
    private let requestDeviceRegistrationAction: @MainActor @Sendable (String) async throws -> NotificationAPNsAction
    private let openNotificationSettings: @MainActor @Sendable () -> Void
    private let changeDeviceNotifications: @MainActor @Sendable (NotificationAPNsActionPlan) async throws -> Void
    private let recordNotificationAPNsBlockerHandler: @MainActor @Sendable (AppleDeveloperProgramBlocker) -> Void
    private let recordShoppingList: @MainActor @Sendable (ShoppingListState) -> Void
    private let recordCookProgress: @MainActor @Sendable (CookModeProgress) -> Void
    /// The cook's saved progress as the store holds it now, so the recipe page never reads a cook it has just replaced.
    private let savedCookProgress: @MainActor @Sendable (String) -> CookModeProgress?
    private let cookModeOpened: @MainActor @Sendable (String) -> Void
    private let appLeavingForeground: @MainActor @Sendable () -> Void
    private let recordCaptureDraftHandler: @MainActor @Sendable (CaptureDraft) -> Void
    private let discardCaptureDraftHandler: @MainActor @Sendable (String) -> Void
    private let recordCaptureImportRetryHandler: @MainActor @Sendable (NativeQueuedMutation) -> Void
    private let recordCaptureImportBlockerHandler: @MainActor @Sendable (CaptureImportBlocker) -> Void
    private let recordSpoonCookLogDraftHandler: @MainActor @Sendable (SpoonCookLogDraftState?, String) -> Void
    private let finishSpoonCookLogDraft: @MainActor @Sendable (SpoonCookLogDraftState?, String) -> SpoonCookLogDraftState?
    private let recordSearchSurfacePageHandler: @MainActor @Sendable (SearchSurfacePage, String) async throws -> Void
    private let searchSurfaceRepositoryHandler: @MainActor @Sendable (SearchSurfaceContext) -> any SearchSurfaceRepository
    private let syncTriggerCoordinator: NativeSyncTriggerCoordinator
    private let isSignedIn: @Sendable (String) async -> Bool
    private let purgeShoppingEntityIndexesHandler: @Sendable (NativeShoppingEntityIndexPurgeRequest) async -> Void
    private let purgeSpoonEntityIndexesHandler: @Sendable (NativeSpoonEntityIndexPurgeRequest) async -> Void
    private let purgeCaptureDraftEntityIndexesHandler: @Sendable (NativeCaptureDraftEntityIndexPurgeRequest) async -> Void
    private let purgeChefProfileEntityIndexesHandler: @Sendable (NativeChefProfileEntityIndexPurgeRequest) async -> Void
    private let purgeRecipeCookbookEntityIndexesHandler: @Sendable (NativeRecipeCookbookEntityIndexPurgeRequest) async -> Void

    init(
        navigation: Binding<AppNavigationState>,
        search: Binding<SearchState>,
        chosenSharedList: Binding<SharedShoppingList.ID?>,
        contentState: NativeShellContentState,
        offlineIndicatorState: OfflineIndicatorState,
        dismissOfflineIndicator: @escaping @MainActor @Sendable () -> Void,
        queueMutation: @escaping @Sendable (NativeQueuedMutation) async throws -> Void,
        queueMutations: @escaping @Sendable ([NativeQueuedMutation], Bool) async throws -> NativeQueuedMutationBatchResult,
        discardQueuedMutation: @escaping @Sendable (String) async throws -> Void,
        serverHasMealPlanner: Bool = true,
        refreshMealPlan: @escaping @MainActor @Sendable (MealPlanDays) async throws -> Void = { _ in },
        removeFromMealPlan: @escaping @MainActor @Sendable (String, String) async throws -> Void = { _, _ in },
        retryHeldChanges: @escaping @Sendable () async -> Void = {},
        resolveRecipeEditConflict: @escaping @Sendable (String, NativeRecipeEditChoice) async throws -> Void = { _, _ in },
        requestSync: (@MainActor @Sendable () async -> Void)? = nil,
        executeRecipeEditorRequest: @escaping @MainActor @Sendable (APIRequestBuilder, NativeQueuedMutation?) async throws -> Void,
        recordSentChanges: @escaping @MainActor @Sendable ([NativeQueuedMutation]) async throws -> Void,
        executeRecipeCreateRequest: @escaping @MainActor @Sendable (APIRequestBuilder, [NativeQueuedMutation]) async throws -> String?,
        executeSettingsActionRequest: @escaping @MainActor @Sendable (APIRequestBuilder, SettingsActionResponseHandling, NativeQueuedMutation?) async throws -> SettingsActionOutcome?,
        executeCaptureImportRequest: @escaping @MainActor @Sendable (APIRequestBuilder) async throws -> RecipeImportResponse,
        performShoppingMutation: @escaping @MainActor @Sendable (ShoppingSurfaceMutationPlan) async throws -> ShoppingSurfaceMutationOutcome,
        refreshSharedLists: @escaping @MainActor @Sendable () async throws -> Void = {},
        householdActions: HouseholdActions = HouseholdActions(),
        shoppingMutationFeedback: ShoppingMutationFeedback?,
        retryShoppingMutationRecovery: @escaping @MainActor @Sendable () async throws -> ShoppingSurfaceMutationOutcome,
        performSettingsSessionOperation: @escaping @MainActor @Sendable (SettingsSessionOperation) async throws -> Void,
        retrySync: @escaping @MainActor @Sendable () async -> Void,
        checkNotificationPermission: @escaping @MainActor @Sendable () async -> APNsPermissionState,
        requestNotificationPermission: @escaping @MainActor @Sendable () async throws -> APNsPermissionState,
        requestDeviceRegistrationAction: @escaping @MainActor @Sendable (String) async throws -> NotificationAPNsAction,
        openNotificationSettings: @escaping @MainActor @Sendable () -> Void,
        changeDeviceNotifications: @escaping @MainActor @Sendable (NotificationAPNsActionPlan) async throws -> Void,
        recordNotificationAPNsBlocker: @escaping @MainActor @Sendable (AppleDeveloperProgramBlocker) -> Void,
        recordShoppingList: @escaping @MainActor @Sendable (ShoppingListState) -> Void,
        recordCookProgress: @escaping @MainActor @Sendable (CookModeProgress) -> Void,
        savedCookProgress: @escaping @MainActor @Sendable (String) -> CookModeProgress?,
        cookModeOpened: @escaping @MainActor @Sendable (String) -> Void = { _ in },
        appLeavingForeground: @escaping @MainActor @Sendable () -> Void = {},
        recordCaptureDraft: @escaping @MainActor @Sendable (CaptureDraft) -> Void,
        discardCaptureDraft: @escaping @MainActor @Sendable (String) -> Void,
        recordCaptureImportRetry: @escaping @MainActor @Sendable (NativeQueuedMutation) -> Void,
        recordCaptureImportBlocker: @escaping @MainActor @Sendable (CaptureImportBlocker) -> Void,
        recordSpoonCookLogDraft: @escaping @MainActor @Sendable (SpoonCookLogDraftState?, String) -> Void,
        finishSpoonCookLogDraft: @escaping @MainActor @Sendable (SpoonCookLogDraftState?, String) -> SpoonCookLogDraftState?,
        recordSearchSurfacePage: @escaping @MainActor @Sendable (SearchSurfacePage, String) async throws -> Void,
        searchSurfaceRepository: @escaping @MainActor @Sendable (SearchSurfaceContext) -> any SearchSurfaceRepository,
        syncTriggerCoordinator: NativeSyncTriggerCoordinator,
        isSignedIn: @escaping @Sendable (String) async -> Bool,
        purgeShoppingEntityIndexes: @escaping @Sendable (NativeShoppingEntityIndexPurgeRequest) async -> Void,
        purgeSpoonEntityIndexes: @escaping @Sendable (NativeSpoonEntityIndexPurgeRequest) async -> Void,
        purgeCaptureDraftEntityIndexes: @escaping @Sendable (NativeCaptureDraftEntityIndexPurgeRequest) async -> Void,
        purgeChefProfileEntityIndexes: @escaping @Sendable (NativeChefProfileEntityIndexPurgeRequest) async -> Void,
        purgeRecipeCookbookEntityIndexes: @escaping @Sendable (NativeRecipeCookbookEntityIndexPurgeRequest) async -> Void
    ) {
        _navigation = navigation
        _search = search
        _chosenSharedList = chosenSharedList
        _compactTabs = State(initialValue: CompactTabNavigation(route: navigation.wrappedValue.route, recipesRoot: Self.savedRecipesPage))
        self.contentState = contentState
        self.offlineIndicatorState = offlineIndicatorState
        self.dismissOfflineIndicator = dismissOfflineIndicator
        self.queueMutation = queueMutation
        self.queueMutations = queueMutations
        self.discardQueuedMutation = discardQueuedMutation
        self.serverHasMealPlanner = serverHasMealPlanner
        self.refreshMealPlan = refreshMealPlan
        self.removeFromMealPlan = removeFromMealPlan
        self.retryHeldChanges = retryHeldChanges
        self.resolveRecipeEditConflict = resolveRecipeEditConflict
        self.requestSync = requestSync
        self.executeRecipeEditorRequest = executeRecipeEditorRequest
        self.recordSentChanges = recordSentChanges
        self.executeRecipeCreateRequest = executeRecipeCreateRequest
        self.executeSettingsActionRequest = executeSettingsActionRequest
        self.executeCaptureImportRequest = executeCaptureImportRequest
        self.performShoppingMutationHandler = performShoppingMutation
        self.refreshSharedLists = refreshSharedLists
        self.householdActions = householdActions
        self.shoppingMutationFeedback = shoppingMutationFeedback
        self.retryShoppingMutationRecovery = retryShoppingMutationRecovery
        self.performSettingsSessionOperation = performSettingsSessionOperation
        self.retrySync = retrySync
        self.checkNotificationPermission = checkNotificationPermission
        self.requestNotificationPermission = requestNotificationPermission
        self.requestDeviceRegistrationAction = requestDeviceRegistrationAction
        self.openNotificationSettings = openNotificationSettings
        self.changeDeviceNotifications = changeDeviceNotifications
        self.recordNotificationAPNsBlockerHandler = recordNotificationAPNsBlocker
        self.recordShoppingList = recordShoppingList
        self.recordCookProgress = recordCookProgress
        self.savedCookProgress = savedCookProgress
        self.cookModeOpened = cookModeOpened
        self.appLeavingForeground = appLeavingForeground
        self.recordCaptureDraftHandler = recordCaptureDraft
        self.discardCaptureDraftHandler = discardCaptureDraft
        self.recordCaptureImportRetryHandler = recordCaptureImportRetry
        self.recordCaptureImportBlockerHandler = recordCaptureImportBlocker
        self.recordSpoonCookLogDraftHandler = recordSpoonCookLogDraft
        self.finishSpoonCookLogDraft = finishSpoonCookLogDraft
        self.recordSearchSurfacePageHandler = recordSearchSurfacePage
        self.searchSurfaceRepositoryHandler = searchSurfaceRepository
        self.syncTriggerCoordinator = syncTriggerCoordinator
        self.isSignedIn = isSignedIn
        self.purgeShoppingEntityIndexesHandler = purgeShoppingEntityIndexes
        self.purgeSpoonEntityIndexesHandler = purgeSpoonEntityIndexes
        self.purgeCaptureDraftEntityIndexesHandler = purgeCaptureDraftEntityIndexes
        self.purgeChefProfileEntityIndexesHandler = purgeChefProfileEntityIndexes
        self.purgeRecipeCookbookEntityIndexesHandler = purgeRecipeCookbookEntityIndexes
    }

    var body: some View {
        let spotlightPayload = spotlightIndexPayload
        Group {
            if navigation.route.isCookModeActive && !usesCompactMobileShell {
                focusedCookModeShell(spotlightPayload: spotlightPayload)
            } else if usesCompactMobileShell {
                compactMobileShell(spotlightPayload: spotlightPayload)
            } else {
                desktopClassShell(spotlightPayload: spotlightPayload)
            }
        }
        .ouroKeepsState()
        .environment(\.hasUnsavedShoppingChanges, shoppingMutationFeedback?.isUnsaved == true)
        .environment(\.sharedShoppingRefusals, sharedShoppingRefusals)
#if os(iOS)
        .onChange(of: horizontalSizeClass) { _, width in
            guard width != .compact, !isClosingTabSearch, let closeTabSearch else { return }
            isClosingTabSearch = true
            // A search that selecting the tab opened goes back to the tab before when it closes; one opened by hand stays.
            searchTabSelectedHoldingQuery = true
            Task { await finishTabSearch(closeTabSearch) }
        }
        .onChange(of: isClosingTabSearch) { _, isClosing in
            // A search that would not close holds the tabs no longer. Shut again by then, the Duo keeps them, and the way
            // to close that search for the next opening.
            if !isClosing, horizontalSizeClass != .compact {
                closeTabSearch = nil
            }
        }
#endif
        .sheet(isPresented: $isAddRecipePresented) {
            AddRecipeSheet(onPasteLink: importPastedLink)
        }
        // Here rather than on the list, which is rebuilt when a Duo folds or a window narrows.
        .sheet(isPresented: $isPickingShoppingRecipe) {
            ShoppingRecipePicker(recipes: contentState.recipes) { pickedShoppingRecipe = $0 }
        }
        .mealPlanSheets(
            mealPlanner, contentState: contentState, route: navigation.route, notice: $listAddNotice,
            actions: mealPlanActions, addRecipe: createRecipe
        )
        .environment(\.serverHasMealPlanner, serverHasMealPlanner)
        .onChange(of: compactTabs.pickedRecipesPage) { _, page in Self.savedRecipesPage = page }
        .onChange(of: navigation.route) { _, route in
            if route != .shoppingList {
                (isPickingShoppingRecipe, pickedShoppingRecipe) = (false, nil)
            }
        }
        // A blank editor route (a `/recipes/new` link, a restored page, or anything else that still names it)
        // opens Add a recipe over the page the chef was on instead of a form.
        .onChange(of: navigation.route, initial: true) { previous, route in
            guard route == .recipeEditor(id: nil) else {
                return
            }
            // At launch (no previous page) the route was not a tap, so it lands on the Kitchen without a sheet.
            let isLaunch = previous == route
            navigation.navigate(to: isLaunch ? .kitchen : previous, restoring: true)
            if !isLaunch {
                isAddRecipePresented = true
            }
        }
        // Every route change, from a tap, a deep link, Spotlight or an App Intent, moves the tabs. Changes the tabs made
        // themselves come back here as the route they already show, which changes nothing. The wide layout moves them
        // too, so its page is on the same tab when a fold or a narrower window brings the tab bar back.
        .onChange(of: navigation.route, initial: true) { updateShell { $0.followRoute(inSidebar: !usesCompactMobileShell) } }
        // The Cooks sheet belongs to the recipe page on screen, so going back or switching tabs closes it.
        .onChange(of: cookLogSheet.map(currentShell.keeps) ?? true) { _, keeps in
            if !keeps {
                cookLogSheet = nil
            }
        }
        .overlay(alignment: .bottom) {
            if let listAddNotice {
                RecipeListAddNoticeView(notice: listAddNotice)
                    .padding(.horizontal, 16)
                    .padding(.bottom, usesCompactMobileShell ? 96 : 24)
                    .transition(.opacity)
                    .task(id: listAddNotice) {
                        // A failure also says what to do, which takes longer to read.
                        try? await Task.sleep(for: .seconds(listAddNotice.isFailure ? 10 : 4))
                        if self.listAddNotice == listAddNotice {
                            self.listAddNotice = nil
                        }
                    }
            }
        }
        .animation(.easeOut(duration: 0.2), value: listAddNotice)
        .sensoryFeedback(trigger: listAddNotice) { _, notice in
            guard let notice else {
                return nil
            }
            return notice.isFailure ? .error : .success
        }
        // ⌘N on the Mac opens Add a recipe in the focused window only.
        .focusedSceneValue(\.spoonjoyAddRecipe, createRecipe)
    }

    /// UIKit crashes if the tab bar goes while the Search tab's search is open, as it did when a Duo was opened in
    /// mid-search, so the tabs stay until that search is closed.
    private var usesCompactMobileShell: Bool {
#if os(iOS)
        horizontalSizeClass == .compact || closeTabSearch != nil || isClosingTabSearch
#else
        false
#endif
    }

    /// Closes the Search tab's search and waits for its field to have gone, for two seconds at most.
    @MainActor
    private func finishTabSearch(_ close: DismissSearchAction) async {
        // First the tab bar has to hear how its search was opened (SearchTabActivation).
        try? await Task.sleep(for: .milliseconds(50))
        var waitsSinceClosed = 0
        // Short waits, so that a device busy opening gets on with it between them.
        for wait in 0..<40 where waitsSinceClosed < 7 {
            if wait.isMultiple(of: 20) { close() }
            try? await Task.sleep(for: .milliseconds(50))
            waitsSinceClosed = closeTabSearch == nil ? waitsSinceClosed + 1 : 0
        }
        // The tab's page takes its request with it, so the wide page has to ask again.
        liveSearchRequestMarker = nil
        isClosingTabSearch = false
    }

    private func compactMobileShell(spotlightPayload: SpotlightIndexPayload) -> some View {
        shellLifecycle(compactTabShellContent, spotlightPayload: spotlightPayload)
#if os(iOS)
            .environment(\.cookLaunchSources, cookLaunchSources)
            // Cook mode grows out of the Cook button it was opened from and shrinks back into it, as Music's player
            // does from its mini player. It lies over the tabs rather than replacing them, so the page and its tab bar
            // stay put underneath and are there the moment it starts to close.
            .accessibilityHidden(cookSheet != nil)
            .overlay {
                if let cookSheet {
                    CookSheetLayer(
                        sheet: cookSheet,
                        sources: cookLaunchSources,
                        reduceMotion: reduceMotion,
                        onDrag: dragCookSheet,
                        onDragEnd: endCookSheetDrag
                    ) {
                        compactFullScreenContent(for: cookSheet.route)
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityAddTraits(.isModal)
                    .accessibilityAction(.escape) { closeCookSheet() }
                }
            }
            .onChange(of: compactTabs.fullScreenRoute, initial: true) { old, route in
                // Cook mode grows only from a tap that asked for it; restored as the app opens, it is simply there.
                let tapped = cookOpenRequestedAt.map { Date.now.timeIntervalSince($0) < 2 } ?? false
                if route != nil { cookOpenRequestedAt = nil }
                presentCookSheet(route, animated: old != route && tapped)
            }
            .onChange(of: scenePhase) { _, phase in
                // Leaving the app never strands cook mode part-way: a close in flight finishes now, so a Live Activity
                // or link that brings the app back can reopen it, and an open part-way through lands open.
                if phase != .active {
                    settleCookSheet()
                }
            }
            .onDisappear {
                // The wider shell shows cook mode in place; a card left over from the phone layout must not replay.
                cookSheet = nil
                cookLaunchSources.hiddenRecipeID = nil
                cookLaunchSources.closing = false
                cookLaunchSources.progress = 0
            }
#endif
            .onChange(of: navigation.route, initial: true) { _, route in
                // The shell turns a blank editor route into the Add a recipe sheet, so no tab pushes a form.
                guard route != .recipeEditor(id: nil) else {
                    return
                }
                if liveSearchRequestMarker?.routeIdentifier != route.stateIdentifier {
                    liveSearchRequestMarker = nil
                }
            }
#if os(iOS)
            // The tabs keep their narrow layout while they wait for a search to close in a window grown wide.
            .environment(\.horizontalSizeClass, .compact)
#endif
    }

    private func shellLifecycle<Content: View>(_ content: Content, spotlightPayload: SpotlightIndexPayload) -> some View {
        content
            .task(id: spotlightIndexIdentity) {
                await Self.indexSpotlightIfAvailable(payload: spotlightPayload, isSignedIn: isSignedIn)
            }
#if canImport(AppIntents)
            .spoonjoyEntityActivity(routeEntityIdentifier)
#endif
            .task(id: contentState.environment.rawValue) {
                // With a live store, launch and environment changes already sync through the store, so a
                // second sync here would only republish the same content under a screen the person is using.
                guard requestSync == nil else { return }
                await runForegroundSync()
            }
            .onChange(of: scenePhase) { oldPhase, newPhase in
                if oldPhase != .active, newPhase == .active {
                    // At most once every 15 minutes; a feature switched off stops from its next start.
                    SpoonjoyKillSwitches.center.refreshInBackgroundIfDue()
                }
                if NativeSceneSyncPolicy.shouldSync(wasActive: oldPhase == .active, isActive: newPhase == .active) {
                    Task { @MainActor in
                        await runForegroundSync()
                    }
                }
                if NativeSceneSyncPolicy.sendsCookChanges(wasActive: oldPhase == .active, isActive: newPhase == .active) {
                    appLeavingForeground()
                }
            }
    }

    /// Runs the foreground sync and purges any entity indexes it reports. Also backs pull-to-refresh.
    @MainActor private func runForegroundSync() async {
        if let requestSync {
            await requestSync()
            return
        }
        if let report = try? await syncTriggerCoordinator.handle(.foreground) {
            for request in report.shoppingEntityPurgeRequests {
                await purgeShoppingEntityIndexesHandler(request)
            }
            for request in report.spoonEntityPurgeRequests {
                await purgeSpoonEntityIndexesHandler(request)
            }
            for request in report.captureDraftEntityPurgeRequests {
                await purgeCaptureDraftEntityIndexesHandler(request)
            }
            for request in report.chefProfileEntityPurgeRequests {
                await purgeChefProfileEntityIndexesHandler(request)
            }
            for request in report.recipeCookbookEntityPurgeRequests {
                await purgeRecipeCookbookEntityIndexesHandler(request)
            }
        }
    }

    @ViewBuilder private func desktopClassShell(spotlightPayload: SpotlightIndexPayload) -> some View {
        NavigationSplitView(columnVisibility: $splitColumnVisibility) {
            sidebar.navigationSplitViewColumnWidth(min: 280, ideal: 320, max: 380)
                .navigationTitle("Spoonjoy")
        } detail: {
            routeNavigationStack(spotlightPayload: spotlightPayload, showsToolbar: true, showsSearchChrome: true, pushes: true)
        }
        .onChange(of: navigation.route, initial: true) { previous, route in
            // The shell turns a blank editor route into the Add a recipe sheet, so the column never pushes a form.
            guard route != .recipeEditor(id: nil) else {
                return
            }
            if previous == route {
                // The split view has just appeared (at launch, or back from a compact window): start from the route
                // rather than from wherever the column was last left, so back never leads to pages the person did
                // not come from. One handler, so the order against a separate onAppear cannot matter.
                splitDetail = splitDetail.resumed(at: route)
            } else {
                splitDetail.apply(route)
            }
            // A new page, from the sidebar or anywhere else, puts away a sidebar squeezing the old one.
            dismissSidebarIfCovering()
        }
        // ⌘[ goes back a page, as the toolbar's back button does.
        .focusedSceneValue(\.spoonjoyGoBack, splitGoBackAction)
#if os(iOS)
        // A page opened from another gets the whole window: the screen's left edge is then its own, so a swipe there goes
        // back (beside an open sidebar it did nothing, #625), and an open recipe's two-page spread has its gutter in the
        // middle, where the iPhone Duo folds. The sidebar button brings the library back; so does leaving the page.
        .onGeometryChange(for: CGSize.self) { proxy in
            proxy.size
        } action: { size in
            // A sidebar put away in a narrow window comes back beside the page when the window grows wide.
            let growsWide = shellWindowSize.width < Self.sidebarBesidePageMinimumWidth && size.width >= Self.sidebarBesidePageMinimumWidth
            shellWindowSize = size
            guard growsWide else { return }
            if pageTakesWholeWindow {
                sidebarBeforePage = .automatic
            } else if splitColumnVisibility == .detailOnly {
                splitColumnVisibility = .automatic
            }
        }
        .readingHingeDivision($shellHingeDivision)
        // Each page, not only the first: the sidebar may have been brought back beside the page this one opened from.
        .onChange(of: wholeWindowPage, initial: true) { _, page in
            sidebarHiddenAt = page == nil ? nil : Date()
            if page != nil {
                // Kept while cook mode, which has a shell of its own, covers the page.
                sidebarBeforePage = sidebarBeforePage ?? splitColumnVisibility
                // Rewriting a hidden one resets the page stack mid-push.
                if splitColumnVisibility != .detailOnly {
                    splitColumnVisibility = .detailOnly
                }
            } else {
                // Somebody who had put the sidebar away finds it still away. One squeezing the page never comes back.
                if let before = sidebarBeforePage, before != .detailOnly, splitColumnVisibility == .detailOnly {
                    splitColumnVisibility = sidebarSqueezesPage ? .automatic : before
                }
                sidebarBeforePage = nil
            }
        }
        .onChange(of: splitColumnVisibility) { _, visibility in
            // The split view settles its own columns on first layout and can show the sidebar again right after
            // we hide it. Hold the page for that settling moment only; after it, the sidebar button wins.
            guard visibility != .detailOnly, let hiddenAt = sidebarHiddenAt,
                  Date().timeIntervalSince(hiddenAt) < Self.sidebarSettleInterval else {
                return
            }
            splitColumnVisibility = .detailOnly
        }
#endif
    }

#if os(iOS)
    private static var sidebarSettleInterval: TimeInterval { 1 }

    private var wholeWindowPage: AppRoute? {
        pageTakesWholeWindow ? splitDetail.route : nil
    }

    /// A pushed page, and a recipe opened as a spread wherever it sits: on an upright iPad too (`allowsTallSpread`),
    /// where a sidebar beside it would leave it too narrow for two pages.
    private var pageTakesWholeWindow: Bool {
        let windowLayout = BookSpreadLayout.resolve(
            width: shellWindowSize.width,
            height: shellWindowSize.height,
            isRegularWidth: horizontalSizeClass == .regular,
            division: shellHingeDivision,
            allowsTallSpread: true
        )
        return splitDetail.canGoBack || BookSpreadLayout.hidesLibrarySidebar(route: navigation.route, windowLayout: windowLayout)
    }
#endif

    private func focusedCookModeShell(spotlightPayload: SpotlightIndexPayload) -> some View {
        routeNavigationStack(
            spotlightPayload: spotlightPayload,
            showsToolbar: false,
            showsSearchChrome: false
        )
    }

    @ViewBuilder private func routeNavigationStack(
        spotlightPayload: SpotlightIndexPayload,
        showsToolbar: Bool,
        showsSearchChrome: Bool,
        pushes: Bool = false
    ) -> some View {
        if showsToolbar {
            searchableRouteNavigationStack(spotlightPayload: spotlightPayload, showsSearchChrome: showsSearchChrome, hidesNavigationBar: false, pushes: pushes)
                .spoonjoyToolbar(navigation: $navigation, search: $search, addRecipe: createRecipe)
        } else {
            searchableRouteNavigationStack(spotlightPayload: spotlightPayload, showsSearchChrome: showsSearchChrome, hidesNavigationBar: usesCompactMobileShell, pushes: pushes)
        }
    }

    @ViewBuilder private func searchableRouteNavigationStack(
        spotlightPayload: SpotlightIndexPayload,
        showsSearchChrome: Bool,
        hidesNavigationBar: Bool,
        pushes: Bool
    ) -> some View {
        if showsSearchChrome {
            baseRouteNavigationStack(spotlightPayload: spotlightPayload, hidesNavigationBar: hidesNavigationBar, pushes: pushes)
                .searchable(text: searchText, prompt: "Search Spoonjoy")
                .searchFocused($isSearchFieldFocused)
#if !os(iOS)
                // On iOS the Search page carries its scopes in a bar of its own (SearchView.scopePicker).
                .searchScopes(searchScope) {
                    ForEach(availableSearchScopes, id: \.rawValue) { scope in
                        Text(label(for: scope)).tag(scope)
                    }
                }
#endif
                .onSubmit(of: .search) {
                    Task {
                        await performSearch(search)
                    }
                }
        } else {
            baseRouteNavigationStack(spotlightPayload: spotlightPayload, hidesNavigationBar: hidesNavigationBar, pushes: pushes)
        }
    }

    @ViewBuilder private func baseRouteNavigationStack(spotlightPayload: SpotlightIndexPayload, hidesNavigationBar: Bool, pushes: Bool) -> some View {
        if pushes {
            splitDetailNavigationStack(spotlightPayload: spotlightPayload)
        } else {
            swappingRouteNavigationStack(spotlightPayload: spotlightPayload, hidesNavigationBar: hidesNavigationBar)
        }
    }

    /// The split view's detail column. A page opened from another is pushed, so it has the back button, the edge
    /// swipe and the Mac's toolbar back button; the column used to swap pages and left no way back.
    private func splitDetailNavigationStack(spotlightPayload: SpotlightIndexPayload) -> some View {
        shellLifecycle(
            NavigationStack(path: splitDetailPath) {
                splitDetailPage(for: splitDetail.root, isHidden: splitDetail.hidesRoot)
                    // Must stay inside this NavigationStack's closure (see swappingRouteNavigationStack).
                    .navigationDestination(for: AppRoute.self) { route in
                        PushedPage { splitDetailPage(for: route) }
                    }
            },
            spotlightPayload: spotlightPayload
        )
        .onChange(of: navigation.route) { _, route in
            if !routeKeepsSearchFocus(route) {
                isSearchFieldFocused = false
            }
            if liveSearchRequestMarker?.routeIdentifier != route.stateIdentifier {
                liveSearchRequestMarker = nil
            }
        }
    }

    private func splitDetailPage(for route: AppRoute, isHidden: Bool = false) -> some View {
        VStack(spacing: 0) {
            Group {
                if isHidden {
                    Color.clear
                } else {
                    destinationContent(for: route)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            if shouldShowShellOfflineStatus && route == navigation.route {
                shellOfflineStatusBar
            }
        }
        .navigationTitle(regularBarTitle(for: route))
#if os(iOS)
        .navigationBarTitleDisplayMode(barShowsLargeTitle(for: route) ? .large : .inline)
        // Only where the bar shows the title large does the page's own heading step aside; the Kitchen's inline
        // "Kitchen" and a masthead page's quiet bar leave the heading in place.
        .environment(\.spoonjoyBarShowsPageTitle, barShowsLargeTitle(for: route))
#endif
    }

    private var splitDetailPath: Binding<[AppRoute]> {
        Binding(
            get: { splitDetail.path },
            set: { path in
                let route = splitDetail.setPath(path)
                if route != navigation.route {
                    navigation.navigate(to: route, restoring: true)
                }
            }
        )
    }

    private var splitGoBackAction: (() -> Void)? {
        // An editor leaves only through its Cancel or Save, which ask before dropping a draft.
        guard splitDetail.canGoBack, !splitDetail.showsEditor, !navigation.route.isCookModeActive else {
            return nil
        }
        return goBackInSplitDetail
    }

    private func goBackInSplitDetail() {
        let route = splitDetail.goBack()
        if route != navigation.route {
            navigation.navigate(to: route, restoring: true)
        }
    }

#if os(iOS)
    private var sidebarSqueezesPage: Bool {
        // Before the first layout reports a size, the window scene's width stands in, so a restored or linked page
        // that lands first still puts away a sidebar squeezing it.
        let width = shellWindowSize.width > 0 ? shellWindowSize.width : Self.windowSceneWidth
        return width > 0 && width < Self.sidebarBesidePageMinimumWidth
    }

    @MainActor private static var windowSceneWidth: CGFloat {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }?
            .effectiveGeometry.coordinateSpace.bounds.width ?? 0
    }

    /// Below this window width, a sidebar beside the page squeezes it into a narrow column, so it steps aside once
    /// something is chosen; a wider window keeps it beside the page.
    private static var sidebarBesidePageMinimumWidth: CGFloat { 1000 }
#endif

    /// A sidebar that squeezes the page (an upright iPad, the open Duo, a split-screen half) steps aside once
    /// something is chosen, so the page gets the window back. In a wide window it stays beside the page.
    private func dismissSidebarIfCovering() {
#if os(iOS)
        // The split view writes a shown sidebar into the binding, so hiding it is one write. Only a shown sidebar is
        // touched: rewriting a hidden one resets the page stack mid-push.
        if sidebarSqueezesPage && (splitColumnVisibility == .all || splitColumnVisibility == .doubleColumn) {
            splitColumnVisibility = .detailOnly
        }
#endif
    }

    /// Cook mode on iPad, the open Duo and the Mac fills the window with one page, swapped in place.
    private func swappingRouteNavigationStack(spotlightPayload: SpotlightIndexPayload, hidesNavigationBar: Bool) -> some View {
        shellLifecycle(
            NavigationStack {
                regularDetailPage
                    .navigationTitle(regularBarTitle(for: navigation.route))
#if os(iOS)
                    // The Kitchen's own header and a recipe's photo lead their pages, so their bar stays inline and quiet.
                    // Cook mode opens with its own step header, as on the phone.
                    .navigationBarTitleDisplayMode(routeLeadsWithPhoto(navigation.route) || routeIsCookMode(navigation.route) || dynamicTypeSize.isAccessibilitySize ? .inline : .large)
                    .toolbar(hidesNavigationBar ? .hidden : .automatic, for: .navigationBar)
#endif
                    // Must stay inside this NavigationStack's closure: chained onto the NavigationStack value itself,
                    // SwiftUI cannot associate it with any stack and logs "navigationDestination modifier only works
                    // inside a NavigationStack" at runtime (evidence: CI run 36349596485).
                    .navigationDestination(for: AppRoute.self) { route in
                        PushedPage { destinationContent(for: route) }
                    }
            },
            spotlightPayload: spotlightPayload
        )
        .onChange(of: navigation.route) { _, route in
            if !routeKeepsSearchFocus(route) {
                isSearchFieldFocused = false
            }
            if liveSearchRequestMarker?.routeIdentifier != route.stateIdentifier {
                liveSearchRequestMarker = nil
            }
        }
    }

    private var compactTabShellContent: some View {
        TabView(selection: compactTabSelection) {
            Tab("Kitchen", systemImage: "house", value: CompactTab.kitchen) {
                compactTabStack(for: .kitchen).modifier(clearsCookingNowAccessory)
            }
            Tab("Recipes", systemImage: "book", value: CompactTab.recipes) {
                compactTabStack(for: .recipes).modifier(clearsCookingNowAccessory)
            }
            Tab("Plan", systemImage: "calendar", value: CompactTab.plan) {
                compactTabStack(for: .plan).modifier(clearsCookingNowAccessory)
            }
            Tab("Shopping", systemImage: "cart", value: CompactTab.shopping) {
                compactTabStack(for: .shopping).modifier(clearsCookingNowAccessory)
            }
            Tab("Search", systemImage: "magnifyingglass", value: CompactTab.search, role: .search) {
                compactTabStack(for: .search).modifier(clearsCookingNowAccessory)
            }
        }
#if os(iOS)
        .tabBarMinimizeBehavior(.onScrollDown)
        // While a recipe is part-way cooked, the tab bar carries it: one tap back to its step from any tab, and a
        // menu to switch between recipes on the go. The Kitchen's own page leaves it off: its Cooking now strip is
        // already the switcher, and on the closed Duo the accessory would float over the strip's first plate.
        .modifier(CookingNowTabAccessory(isEnabled: showsCookingNowAccessory) {
            CookingNowAccessory(entries: cookingNow?.entries ?? [], resume: startCooking)
                .onGeometryChange(for: CGRect.self) { proxy in
                    proxy.frame(in: .global)
                } action: { frame in
                    cookingNowAccessoryFrame = frame
                }
        })
        .modifier(SearchTabActivation(focusesOnSelection: shouldAutoFocusSearchField && !(searchTabSelectedHoldingQuery ?? searchTabHoldsQuery)))
        .onChange(of: compactTabs.selectedTab, initial: true) { _, tab in
            searchTabSelectedHoldingQuery = tab == .search ? searchTabHoldsQuery : nil
        }
#endif
        // iOS draws unselected tabs in near-black, the same as the charcoal action color, so a charcoal
        // tint made the selected tab look like every other one. Brass (4.5:1 on bone) marks the
        // selected tab, matching the web dock's brass primary button. Pages set their own action tint.
        .tint(KitchenTableTheme.brass)
        .background(KitchenTableTheme.page.ignoresSafeArea())
        // ⌘[ goes back a page in a narrow window with a keyboard too.
        .focusedSceneValue(\.spoonjoyGoBack, compactGoBackAction)
    }

    private var compactGoBackAction: (() -> Void)? {
        // An editor leaves only through its Cancel or Save, which ask before dropping a draft (SpoonjoyShell.canGoBack).
        guard currentShell.canGoBack else {
            return nil
        }
        return { updateShell { $0.goBack() } }
    }

    /// The tab bar carries Cooking now on every page but the Kitchen's own, where the strip does the same job.
    private var showsCookingNowAccessory: Bool {
        currentShell.showsCookingNowSwitcher(hasCooks: !(cookingNow?.entries.isEmpty ?? true))
    }

    /// Each tab owns its stack, so switching tabs keeps every tab where the user left it.
    private var clearsCookingNowAccessory: ClearsBottomAccessory {
#if os(iOS)
        ClearsBottomAccessory(accessory: showsCookingNowAccessory ? cookingNowAccessoryFrame : nil)
#else
        ClearsBottomAccessory(accessory: nil)
#endif
    }

    @ViewBuilder private func compactTabStack(for tab: CompactTab) -> some View {
        let zoom = recipeZoomNamespace(for: tab)
        let stack = NavigationStack(path: compactPath(for: tab)) {
            compactTabRoot(for: tab)
                // Must stay inside this NavigationStack's closure (see swappingRouteNavigationStack).
                .navigationDestination(for: AppRoute.self) { route in
                    PushedPage { compactPushedPage(for: route, tab: tab, recipeZoom: zoom) }
                }
        }
        .environment(\.recipeZoomNamespace, zoom)
        if tab == .search {
            // Only the Search tab owns the search field. Attached to the TabView, iOS also drew a
            // "Search Spoonjoy" field in the navigation bar of every other tab (it showed on a pull-down
            // of the shopping list, where it does not belong).
            // The scopes are the Search page's own picker (SearchView.scopePicker): the system's scope bar floated over
            // the page and hid "Results for …".
            stack
                .searchable(text: searchText, prompt: "Search Spoonjoy")
                .onSubmit(of: .search) {
                    Task {
                        await performSearch(search)
                    }
                }
        } else {
            stack
        }
    }

    @ViewBuilder private func compactTabRoot(for tab: CompactTab) -> some View {
        let root = compactPage(for: compactTabs.root(for: tab), tab: tab)
            .navigationTitle(compactTabTitle(for: tab))
#if os(iOS)
            // Every root but the Kitchen opens on its large display title, as web's pages do; it collapses inline as
            // the list scrolls. The kitchen sets its own "My Kitchen" header, so the bar's title stays out of the way.
            // At the accessibility sizes a large title can't fit ("Cookbo…"), so every root's bar goes quiet and the
            // page's own heading, which wraps between words, carries the title.
            // With shared lists, Shopping's title is where you choose a list, which only an inline title can offer.
            .navigationBarTitleDisplayMode(tab == .kitchen || dynamicTypeSize.isAccessibilitySize || (tab == .shopping && !sharedShoppingLists.all.isEmpty) ? .inline : .large)
            .toolbar(removing: tab != .kitchen && dynamicTypeSize.isAccessibilitySize ? .title : nil)
#endif
        switch tab {
        case .kitchen:
#if os(iOS)
            root.toolbar {
                compactKitchenToolbar
            }
#else
            root
#endif
        case .recipes:
            root.safeAreaBar(edge: .top) {
                compactRecipesPicker
            }
#if os(iOS)
            .toolbar {
                // Cookbooks has its own button, for a new cookbook.
                if compactTabs.recipesRoot != .cookbooks {
                    ToolbarItem(placement: .topBarTrailing) {
                        addRecipeButton
                    }
                }
            }
#endif
        case .search:
#if os(iOS)
            root.modifier(TabSearchReporter(close: $closeTabSearch))
#else
            root
#endif
        case .shopping:
#if os(iOS)
            if sharedShoppingLists.all.isEmpty, chosenSharedList == nil {
                root
            } else {
                root
                    .toolbarTitleMenu { shoppingListChoices }
                    .toolbar {
                        // The bar has no title at the accessibility sizes, so the lists get a button of their own.
                        if dynamicTypeSize.isAccessibilitySize {
                            ToolbarItem(placement: .topBarLeading) {
                                Menu("Shopping lists", systemImage: "list.bullet") { shoppingListChoices }
                            }
                        }
                    }
            }
#else
            root
#endif
        case .plan:
            root
        }
    }

    @ViewBuilder private func compactPushedPage(for route: AppRoute, tab: CompactTab, recipeZoom: Namespace.ID) -> some View {
        let page = compactPage(for: route, tab: tab)
            .navigationTitle(compactPushedTitle(for: route))
#if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            .dockFittingClosedCover()
#endif
        if case .recipeDetail(let id, .detail) = route {
            // The recipe grows out of the cover that was tapped, and shrinks back into it on the way out.
            page.recipeZoomDestination(recipeID: id, in: recipeZoom)
        } else {
            page
        }
    }

    /// The split view's detail column swaps its page rather than pushing one, so the system zoom has no push to
    /// run on. A recipe fades in over the page it was opened from, growing slightly from it, and fades back out;
    /// under Reduce Motion it is a plain crossfade. Other route changes swap in place as before.
    private var regularDetailPage: some View {
        ZStack {
            detailContentWithShellStatus
                .id(regularDetailPageIdentity)
                .kitchenTransition(.opacity.combined(with: .scale(scale: 0.97)))
        }
        .kitchenAnimation(.zoom, value: regularDetailPageIdentity)
    }

    private var regularDetailPageIdentity: String {
        if case .recipeDetail(let id, .detail) = navigation.route {
            return "recipe:\(id)"
        }
        return "page"
    }

    private func routeIsCookMode(_ route: AppRoute) -> Bool {
        if case .recipeDetail(_, .cook) = route {
            return true
        }
        return false
    }

    /// The split view's bar title. Cook mode's bar stays quiet on iPad and the open Duo, as it does on a phone: a large
    /// "Cook" title showed on a cold open but not after a relaunch restored cook mode, and the step header already
    /// names the page. The Mac keeps it as the window title.
    private func regularBarTitle(for route: AppRoute) -> String {
#if os(iOS)
        if routeIsCookMode(route) {
            return ""
        }
        // The same titles as the phone: pages that open with their own masthead or heading (a recipe, a cookbook, a
        // chef, Chefs, Imports, Settings) keep the bar quiet rather than repeat it, and editors say what they edit.
        return compactPushedTitle(for: route)
#else
        return title(for: route)
#endif
    }

#if os(iOS)
    /// Whether the iPad's bar shows the page's title large, which then stands in for the page's own heading.
    private func barShowsLargeTitle(for route: AppRoute) -> Bool {
        !routeLeadsWithPhoto(route) && !routeIsCookMode(route) && !regularBarTitle(for: route).isEmpty
            && !dynamicTypeSize.isAccessibilitySize
    }
#endif

    /// Pages that set their own lead (the kitchen's identity header, a recipe's cover), so the bar's title stays quiet.
    private func routeLeadsWithPhoto(_ route: AppRoute) -> Bool {
        switch route {
        case .kitchen, .recipeDetail(_, .detail):
            true
        default:
            false
        }
    }

    private func recipeZoomNamespace(for tab: CompactTab) -> Namespace.ID {
        switch tab {
        case .kitchen: kitchenRecipeZoom
        case .recipes: recipesRecipeZoom
        case .plan: planRecipeZoom
        case .shopping: shoppingRecipeZoom
        case .search: searchRecipeZoom
        }
    }

    private func compactPage(for route: AppRoute, tab: CompactTab) -> some View {
        destinationContent(for: route, tab: tab)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .safeAreaInset(edge: .top, spacing: 0) {
                if route == navigation.route && shouldShowShellOfflineStatus {
                    // The Kitchen's quiet line sits on a paper capsule, so it reads as a status over the identity header.
                    compactOfflineStatusBar(onPhoto: route == .kitchen)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                }
            }
            .environment(\.spoonjoyCompactNavigation, true)
            // Screens keep the charcoal action tint; only the tab bar uses brass.
            .tint(KitchenTableTheme.action)
            .background(KitchenTableTheme.page.ignoresSafeArea())
    }

    /// Which of its pages the Recipes tab opens on: the one the cook picked last, so one who works from Cookbooks
    /// finds them there again after a relaunch.
    private static var savedRecipesPage: AppRoute? {
        get { UserDefaults.standard.string(forKey: "spoonjoy.recipesPage").flatMap(AppRoute.init(stateIdentifier:)) }
        set { UserDefaults.standard.set(newValue?.stateIdentifier, forKey: "spoonjoy.recipesPage") }
    }

    private var mealPlanActions: MealPlanActions {
        MealPlanActions(
            refresh: refreshMealPlan,
            queue: { try await queueMutations($0, $1) },
            remove: removeFromMealPlan,
            discard: { try await discardQueuedMutation($0) },
            sync: { await runForegroundSync() }
        )
    }

    /// Mine, Saved, Everyone and Cookbooks share the Recipes tab.
    private var compactRecipesPicker: some View {
        Picker("Recipes", selection: compactRecipesSelection) {
            Text("Mine").tag(AppRoute.recipes)
            Text("Saved").tag(AppRoute.savedRecipes)
            Text("Everyone").tag(AppRoute.everyoneRecipes)
            Text("Cookbooks").tag(AppRoute.cookbooks)
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("recipes.picker")
        .padding(.horizontal, KitchenTableTheme.pagePadding)
        .padding(.bottom, 8)
    }

    /// The persistent create entry. It opens Add a recipe, whatever page the chef is on.
    private var addRecipeButton: some View {
        Button("Add a recipe", systemImage: "plus") {
            createRecipe()
        }
        .accessibilityIdentifier("kitchen.addRecipe")
    }

    private func createRecipe() {
        isSearchFieldFocused = false
        isAddRecipePresented = true
    }

    /// A pasted link becomes a capture draft, the same draft Siri's Capture Recipe makes, and Imports opens on it.
    private func importPastedLink(_ url: URL) {
        guard let draft = CaptureDraft.pastedLink(url, createdAt: Date()) else {
            return
        }
        recordCaptureDraft(draft)
        openRoute(.capture)
    }

    private var compactRecipesSelection: Binding<AppRoute> {
        Binding(
            get: { compactTabs.recipesRoot },
            set: { route in
                compactTabs.pickRecipesPage(route)
                openRoute(route)
            }
        )
    }

#if os(iOS)
    @ToolbarContentBuilder private var compactKitchenToolbar: some ToolbarContent {
        ToolbarItemGroup(placement: .topBarTrailing) {
            addRecipeButton
            Button("Import queue", systemImage: "tray.and.arrow.down") {
                openRoute(.capture)
            }
            .accessibilityIdentifier("kitchen.imports")
            Button("Chefs", systemImage: "person.2") {
                openRoute(.chefs)
            }
            .accessibilityIdentifier("kitchen.chefs")
        }
        ToolbarSpacer(.fixed, placement: .topBarTrailing)
        ToolbarItem(placement: .topBarTrailing) {
            Button("Settings", systemImage: "person.crop.circle") {
                openRoute(.settings)
            }
            .accessibilityLabel("Account and settings")
            .accessibilityIdentifier("kitchen.account")
        }
    }

    /// Cook mode covers the tabs, like a full-screen player, so the tab bar never sits over its controls.
    private func compactFullScreenContent(for route: AppRoute) -> some View {
        NavigationStack {
            compactImmersiveRouteContent(for: route)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    if case .recipeDetail(let id, .cook) = route {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Close", systemImage: "xmark") {
                                closeCookMode(id)
                            }
                            .accessibilityLabel("Close cook mode")
                            .accessibilityHint("Returns to where you started cooking.")
                            .accessibilityIdentifier("cook.close")
                        }
                    }
                }
        }
        .tint(KitchenTableTheme.action)
    }
#endif

    /// Cook mode's own Close: on the phone it shrinks back into its button; elsewhere it returns to the page under cook
    /// mode (the recipe when nothing was under it).
    private func closeCookMode(_ id: String) {
#if os(iOS)
        if cookSheet != nil, usesCompactMobileShell {
            closeCookSheet()
            return
        }
#endif
        isSearchFieldFocused = false
        updateShell { $0.closeCook(id) }
    }

#if os(iOS)
    private var cookSheetAnimation: Animation {
        KitchenMotion.animation(.zoom, reduceMotion: reduceMotion)
    }

    /// Opens, swaps or closes cook mode to match the route. Closing keeps the page on screen until it has shrunk away.
    /// How far open it is lives on `cookLaunchSources`, not here, so the shell's body is not re-evaluated as it moves.
    private func presentCookSheet(_ route: AppRoute?, animated: Bool) {
        guard let route else {
            // Closed from elsewhere (a link, Spotlight, a shortcut): shrink away from wherever it is.
            guard cookSheet != nil, !cookLaunchSources.closing else { return }
            shrinkCookSheet { token in
                guard token == cookLaunchSources.closeToken, compactTabs.fullScreenRoute == nil else { return }
                finishCookSheetClose()
            }
            return
        }
        cookLaunchSources.closeToken += 1
        cookLaunchSources.closing = false
        let recipeID: String? = if case .recipeDetail(let id, _) = route { id } else { nil }
        if cookSheet?.route.stateIdentifier != route.stateIdentifier {
            // Another recipe's cook mode while one is open swaps in place; only a closed one grows from its button.
            if cookSheet == nil {
                cookLaunchSources.progress = 0
                cookLaunchSources.paper = 0
                cookLaunchSources.words = 0
            }
            cookSheet = CookSheet(route: route, recipeID: recipeID, fallbackSource: cookSheetFallbackSource)
        }
        if let recipeID, cookLaunchSources.frames[recipeID] != nil, !reduceMotion {
            cookLaunchSources.hiddenRecipeID = recipeID
        }
        guard animated else {
            cookLaunchSources.progress = 1
            cookLaunchSources.paper = 1
            cookLaunchSources.words = 1
            // Restored or opened by a link, it is simply there, and VoiceOver moves into it once it is on screen.
            DispatchQueue.main.async {
                AccessibilityNotification.ScreenChanged().post()
            }
            return
        }
        guard cookLaunchSources.progress == 0 else {
            withAnimation(cookSheetAnimation) {
                cookLaunchSources.progress = 1
            }
            return
        }
        // A layer that has just been added has no earlier frame to animate from, so it is put on screen at its button
        // first and grows on the next turn of the run loop.
        let token = cookLaunchSources.closeToken
        Task { @MainActor in
            guard token == cookLaunchSources.closeToken, cookSheet != nil else { return }
            withAnimation(cookSheetAnimation) {
                cookLaunchSources.progress = 1
            }
            // The ink turns to paper, then the words come in on it, so no half-lit words sit on a grey card.
            let slow = KitchenMotion.slowMotionFactor
            withAnimation(.easeInOut(duration: 0.1 * slow)) {
                cookLaunchSources.paper = 1
            }
            withAnimation(.easeOut(duration: 0.12 * slow).delay(0.04 * slow)) {
                cookLaunchSources.words = 1
            }
            // As the cover did: VoiceOver moves into cook mode.
            AccessibilityNotification.ScreenChanged().post()
        }
    }

    /// Where cook mode grows from when its recipe has no Cook button on screen: the tab bar's Cooking now switcher,
    /// else (nil) a pill just above the tab bar.
    private var cookSheetFallbackSource: CGRect? {
        guard showsCookingNowAccessory, let accessory = cookingNowAccessoryFrame, accessory.width > 0 else {
            return nil
        }
        return accessory
    }

    /// Closes cook mode by shrinking it back into its button first and only then going back to the recipe. Leaving the
    /// cook route rebuilds the page under it, which holds the main thread for about a third of a second; done first,
    /// that froze the card mid-flight, done after, it happens while the card already looks exactly like the button.
    private func closeCookSheet() {
        guard let sheet = cookSheet, let id = sheet.recipeID, !cookLaunchSources.closing else { return }
        shrinkCookSheet { token in
            guard token == cookLaunchSources.closeToken else { return }
            // The button takes over from the card that now looks exactly like it; the heavy part waits a beat so the
            // card's last frames reach the screen first.
            cookLaunchSources.hiddenRecipeID = nil
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(120))
                guard token == cookLaunchSources.closeToken else { return }
                // A tab or link that left cook mode meanwhile has already chosen where to go; only the card is left.
                let stillCooking = compactTabs.fullScreenRoute?.stateIdentifier == sheet.route.stateIdentifier
                guard stillCooking || compactTabs.fullScreenRoute == nil else { return }
                finishCookSheetClose()
                if stillCooking {
                    isSearchFieldFocused = false
                    updateShell { $0.closeCook(id) }
                }
            }
        }
    }

    /// Takes the card away once it has landed, and VoiceOver back to the page.
    private func finishCookSheetClose() {
        cookSheet = nil
        cookLaunchSources.hiddenRecipeID = nil
        cookLaunchSources.closing = false
        AccessibilityNotification.ScreenChanged().post()
    }

    /// Ends any motion at once: a close lands, anything else is fully open.
    private func settleCookSheet() {
        guard let sheet = cookSheet else { return }
        var instant = Transaction()
        instant.disablesAnimations = true
        if cookLaunchSources.closing {
            cookLaunchSources.closeToken += 1
            withTransaction(instant) {
                cookLaunchSources.progress = 0
                finishCookSheetClose()
            }
            // The same close as Close itself: back to the page under cook mode (#215).
            if compactTabs.fullScreenRoute != nil, let id = sheet.recipeID {
                updateShell { $0.closeCook(id) }
            }
        } else if cookLaunchSources.progress < 1 || cookLaunchSources.words < 1 {
            withTransaction(instant) {
                cookLaunchSources.progress = 1
                cookLaunchSources.paper = 1
                cookLaunchSources.words = 1
            }
        }
    }

    /// Animates cook mode down to its button. The completion waits for the spring to come fully to rest, so the card is
    /// never swapped for the button a few points short of it.
    private func shrinkCookSheet(then finish: @escaping (Int) -> Void) {
        cookLaunchSources.closeToken += 1
        cookLaunchSources.closing = true
        let token = cookLaunchSources.closeToken
        withAnimation(cookSheetAnimation, completionCriteria: .removed) {
            cookLaunchSources.progress = 0
        } completion: {
            finish(token)
        }
    }

    /// A drag down from the top of cook mode shrinks it towards its button under the finger. Puts cook mode where the
    /// finger has it, stopping any spring in flight, so it can be caught while it moves.
    private func dragCookSheet(_ progress: CGFloat) {
        if cookLaunchSources.closing {
            // Caught on its way down: the close is called off, unless something else closed cook mode.
            guard compactTabs.fullScreenRoute != nil else { return }
            cookLaunchSources.closeToken += 1
            cookLaunchSources.closing = false
            // A close caught in its last pause has already shown the button; the card stands in for it again.
            if let recipeID = cookSheet?.recipeID, cookLaunchSources.frames[recipeID] != nil, !reduceMotion {
                cookLaunchSources.hiddenRecipeID = recipeID
            }
        }
        var instant = Transaction()
        instant.disablesAnimations = true
        withTransaction(instant) {
            cookLaunchSources.progress = min(max(progress, 0), 1)
        }
    }

    /// Lets go: closes when pulled past halfway or flicked down, otherwise springs back open.
    private func endCookSheetDrag(_ progress: CGFloat, _ predictedProgress: CGFloat) {
        guard cookSheet != nil, !cookLaunchSources.closing else { return }
        if predictedProgress < 0.65 || progress < 0.5 {
            closeCookSheet()
        } else {
            withAnimation(cookSheetAnimation) {
                cookLaunchSources.progress = 1
            }
        }
    }
#endif

    private var compactTabSelection: Binding<CompactTab> {
        Binding(
            get: { compactTabs.selectedTab },
            set: { tab in
                guard !isClosingTabSearch else { return }
                selectCompactTab(tab)
            }
        )
    }

    /// Whether the Search tab holds a query, so selecting it shows that query's results with the keyboard down.
    private var searchTabHoldsQuery: Bool {
        guard case .search(let query, _) = compactTabs.root(for: .search) else { return false }
        return !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func selectCompactTab(_ tab: CompactTab) {
        var runsSearch = false
        updateShell { runsSearch = $0.select(tab) }
        if runsSearch {
            Task {
                await performSearch(search)
            }
        }
    }

    /// The user's back taps, swipes and tab re-taps change a tab's stack; the route follows.
    private func compactPath(for tab: CompactTab) -> Binding<[AppRoute]> {
        Binding(
            get: { compactTabs.path(for: tab) },
            set: { path in
                guard !isClosingTabSearch else { return }
                updateShell { $0.setPath(path, for: tab) }
            }
        )
    }

    /// The route and the tab stacks as SpoonjoyShell, the model Ouro Reins drives too.
    private var currentShell: SpoonjoyShell {
        SpoonjoyShell(navigation: navigation, compactTabs: compactTabs)
    }

    /// Runs one SpoonjoyShell move and stores what changed. The tabs are stored first, so the route's onChange finds
    /// them already following it.
    private func updateShell(_ change: (inout SpoonjoyShell) -> Void) {
        var shell = currentShell
        change(&shell)
        if shell.compactTabs != compactTabs {
            compactTabs = shell.compactTabs
        }
        if shell.navigation != navigation {
            navigation = shell.navigation
        }
    }

    private func compactTabTitle(for tab: CompactTab) -> String {
        switch tab {
        case .kitchen:
            "Kitchen"
        case .recipes:
            compactTabs.recipesRoot == .cookbooks ? "Cookbooks" : "Recipes"
        case .plan:
            "Plan"
        case .shopping:
            shoppingPageTitle
        case .search:
            "Search"
        }
    }

    private func compactPushedTitle(for route: AppRoute) -> String {
        switch route {
        // These pages open with their own masthead, so the bar stays quiet.
        case .recipeDetail, .cookbookDetail, .profile, .household, .chefs, .capture, .settings:
            ""
        case .recipeEditor(nil):
            "Add a recipe"
        case .recipeEditor(.some):
            "Edit Recipe"
        case .recipeCoverControls:
            "Cover"
        default:
            title(for: route)
        }
    }

    private var shouldShowShellOfflineStatus: Bool {
        guard !routeOwnsOfflineStatus(navigation.route) else {
            return false
        }
        switch offlineIndicatorState.display {
        case .synced, .dismissed:
            return false
        case .offline, .stale, .queuedWork, .syncFailure, .conflict, .blocker, .destructiveConfirmation:
            return true
        }
    }

    private func routeOwnsOfflineStatus(_ route: AppRoute) -> Bool {
        switch route {
        case .recipeDetail(_, .detail),
             .recipeDetail(_, .cook),
             .recipeEditor,
             .recipeCoverControls,
             .cookbooks,
             .cookbookDetail,
             .profile,
             .profileGraph,
             .capture,
             .settings,
             .shoppingList,
             .search:
            true
        case .kitchen,
             .household,
             .recipes,
             .savedRecipes,
             .everyoneRecipes,
             .plan,
             .chefs,
             .unknownLink:
            false
        }
    }

    @ViewBuilder private var detailContentWithShellStatus: some View {
        VStack(spacing: 0) {
            detailContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            if shouldShowShellOfflineStatus && !usesCompactMobileShell {
                shellOfflineStatusBar
            }
        }
    }

    @ViewBuilder private func compactOfflineStatusBar(onPhoto: Bool = false) -> some View {
        if offlineIndicatorState.display.informationalOnly && onPhoto {
            OfflineStatusView(display: offlineIndicatorState.display, prominence: .quiet, onDismiss: dismissOfflineIndicator)
                .frame(minHeight: 28, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 2)
                .background(KitchenTableTheme.raised, in: Capsule(style: .continuous))
                .frame(maxWidth: .infinity, alignment: .leading)
        } else if offlineIndicatorState.display.informationalOnly {
            OfflineStatusView(display: offlineIndicatorState.display, prominence: .quiet, onDismiss: dismissOfflineIndicator)
                .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                .padding(.horizontal, 4)
        } else {
            OfflineStatusView(display: offlineIndicatorState.display, onDismiss: dismissOfflineIndicator)
                .frame(maxWidth: 372, minHeight: KitchenTableTheme.minimumTouchTarget, alignment: .center)
                .padding(.horizontal, 12)
                .background(KitchenTableTheme.raised.opacity(0.94), in: Capsule(style: .continuous))
                .overlay {
                    Capsule(style: .continuous)
                        .strokeBorder(KitchenTableTheme.hairline.opacity(0.7), lineWidth: 1)
                }
        }
    }

    private var shellOfflineStatusBar: some View {
        OfflineStatusView(
            display: offlineIndicatorState.display,
            prominence: offlineIndicatorState.display.informationalOnly ? .quiet : .standard,
            onDismiss: dismissOfflineIndicator
        )
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal)
            .padding(.vertical, 6)
            .background(KitchenTableTheme.page.opacity(0.98))
            .overlay(alignment: .top) {
                Divider()
            }
    }

    private var sidebar: some View {
        List(selection: librarySidebarSelection) {
            Section {
                sidebarLink(section: .kitchen, title: "Kitchen", systemImage: "house")
                // Add sits with the recipe drawers, always one tap away, and never takes the selection. It is brass,
                // the app's accent; tomato is kept for warnings.
                Button(action: createRecipe) {
                    Label("Add a recipe", systemImage: "plus.circle.fill")
                        .foregroundStyle(KitchenTableTheme.brass)
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("sidebar.addRecipe")
                sidebarLink(section: .recipes, title: "My Recipes", systemImage: "book")
                sidebarLink(section: .savedRecipes, title: "Saved Recipes", systemImage: "bookmark")
                sidebarLink(section: .everyoneRecipes, title: "Everyone's Recipes", systemImage: "globe")
                // The chef's own cookbooks sit under Cookbooks like a table of contents, so a book is one tap away.
                DisclosureGroup(isExpanded: $isSidebarCookbookContentsExpanded) {
                    ForEach(sidebarCookbookEntries) { entry in
                        sidebarCookbookLink(entry)
                    }
                } label: {
                    // A disclosure group's label takes no part in the list's selection, so a tap on Cookbooks only
                    // showed or hid the books. The label chooses Cookbooks itself, and opens the books beneath it
                    // as the tap used to.
                    Button {
                        librarySidebarSelection.wrappedValue = .section(.cookbooks)
                        isSidebarCookbookContentsExpanded = true
                    } label: {
                        sidebarLink(section: .cookbooks, title: "Cookbooks", systemImage: "books.vertical")
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                sidebarLink(section: .plan, title: "Plan", systemImage: "calendar")
                sidebarLink(section: .shoppingList, title: "Shopping List", systemImage: "checklist")
                ForEach(sharedShoppingLists.all) { list in
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(list.name)
                                .lineLimit(dynamicTypeSize.isAccessibilitySize ? nil : 1)
                            Text(list.householdName)
                                .font(KitchenTableTheme.uiLabel)
                                .foregroundStyle(KitchenTableTheme.ink2)
                        }
                    } icon: {
                        Image(systemName: "person.2")
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("sidebar.sharedList")
                    .tag(LibrarySidebarDestination.sharedList(id: list.id))
                }
                sidebarLink(section: .search, title: "Kitchen Search", systemImage: "magnifyingglass")
            }
            Section("More") {
                sidebarLink(section: .chefs, title: "Chefs", systemImage: "person.2")
                sidebarLink(section: .capture, title: "Imports", systemImage: "tray.and.arrow.down")
                sidebarLink(section: .settings, title: "Settings", systemImage: "gearshape")
            }
        }
        // The selected row is brass, the Spoonjoy selection color, not the system blue. `.tint` covers iPad; the Mac
        // draws sidebar selection in the app accent, which the Mac target sets to the brass `AccentColor`.
        .tint(KitchenTableTheme.brass)
    }

    private var sidebarCookbookEntries: [LibrarySidebarCookbookEntry] {
        LibrarySidebar.cookbookEntries(cookbooks: contentState.cookbooks, currentChefID: contentState.currentChefID)
    }

    private func sidebarCookbookLink(_ entry: LibrarySidebarCookbookEntry) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title)
                    .lineLimit(1)
                Text(entry.recipeCountLabel)
                    .font(KitchenTableTheme.uiLabel)
                    .foregroundStyle(KitchenTableTheme.ink2)
            }
        } icon: {
            Image(systemName: "book.closed.fill")
                .foregroundStyle(KitchenTableTheme.brass)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(entry.title), \(entry.recipeCountLabel)")
        .tag(LibrarySidebarDestination.cookbook(id: entry.id))
    }

    @ViewBuilder private var detailContent: some View {
        destinationContent(for: navigation.route)
    }

    @ViewBuilder private func compactImmersiveRouteContent(for route: AppRoute) -> some View {
        VStack(spacing: 0) {
            if shouldShowShellOfflineStatus {
                compactOfflineStatusBar()
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
            }

            destinationContent(for: route)
                .shellRefreshable(for: route) { await runForegroundSync() }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(KitchenTableTheme.page.ignoresSafeArea())
    }

    /// `tab` is the tab whose stack holds the page, or nil for the wide layout's only page.
    private func recipeDetailRoute(id: String, tab: CompactTab?) -> some View {
        RecipeDetailRouteView(
            recipeID: id,
            repository: recipeCatalogRepository,
            spoonRepository: spoonCookLogRepository,
            initialViewModel: recipe(id: id).map(recipeDetailScreenViewModel(for:)),
            loadingTitle: recipeLoadingTitle(id: id),
            actionConnectivity: recipeActionConnectivity,
            shoppingViewModel: shoppingViewModel,
            context: recipeDetailContext(for:),
            inSaved: contentState.inSaved,
            actionPlanner: { viewModel, context in
                recipeActionsViewModel(for: viewModel, context: context)
            },
            spoonCookLogViewModel: spoonCookLogViewModel(for:summary:),
            spoonCookLogDraft: spoonCookLogDraft(for:),
            openRoute: openRoute,
            performRecipeAction: performRecipeAction,
            performSpoonCookLogAction: performSpoonCookLogAction,
            serverCooksDidLoad: { cooks in
                // `contentState` here is from before the load began, so a cook saved meanwhile isn't mistaken for a deleted one.
                guard let saved = recipe(id: id) else { return }
                try? await recordSentChanges(saved.missedCookDeletions(
                    serverCooks: cooks,
                    queuedMutations: contentState.queuedMutations,
                    at: Date().ISO8601Format()
                ))
            },
            recordSpoonCookLogDraft: recordSpoonCookLogDraft(_:forRecipeID:),
            finishSpoonCookLogDraft: finishSpoonCookLogDraft,
            discardSpoonCookLogConflict: discardSpoonCookLogConflict(clientMutationID:),
            performShoppingAction: performShoppingAction,
            onDismissOfflineIndicator: dismissOfflineIndicator,
            shellOfflineIndicatorDisplay: offlineIndicatorState.display,
            cookLink: RecipePageCookLink(saved: savedCookProgress, record: recordCookProgress),
            isCookLogSheetPresented: Binding(
                get: { currentShell.presents(cookLogSheet, onPageFor: id, tab: tab) },
                set: { isPresented in
                    if isPresented {
                        cookLogSheet = currentShell.cookLogSheetPlace(for: id)
                    } else if currentShell.presents(cookLogSheet, onPageFor: id, tab: tab) {
                        // Only the page showing the sheet closes it.
                        cookLogSheet = nil
                    }
                }
            )
        )
    }

    private func destinationContent(for route: AppRoute, tab: CompactTab? = nil) -> some View {
        // Type-erased on purpose. Unerased, every page's view type nests inside every tab's, and decoding that one
        // type name at launch overflowed an iPhone's 1 MB main-thread stack (1.2 to 1.3; the simulator's 8 MB hid it).
        // Erasing here keeps the shell's type shallow whatever the pages grow into.
        AnyView(destinationRoute(for: route, tab: tab))
            // A missing page offers the way back to the recipes.
            .environment(\.spoonjoyBackToRecipes) { openRoute(.recipes) }
            // A recipe row's long-press menu adds its ingredients to the shopping list.
            .environment(\.spoonjoyAddRecipeToList, addRecipeToList)
            .environment(\.recipeOrganizing, contentState.organizers.map { RecipeOrganizing(organizers: $0, save: organizeRecipe) })
            // Folding an iPhone Duo or resizing an iPad window swaps the shell and builds the page again: what the
            // cook had open and typed on it is kept until they leave it. The same page on another tab is another page.
            .ouroKeptPage("\((tab ?? currentShell.compactTabs.selectedTab).rawValue).\(pageIdentity(for: route))")
    }

    /// An editor's page is one visit to it; any other page is its route.
    private func pageIdentity(for route: AppRoute) -> String {
        if case .recipeEditor = route { navigation.editorIdentity(for: route) } else { route.stateIdentifier }
    }

    @ViewBuilder private func destinationRoute(for route: AppRoute, tab: CompactTab?) -> some View {
        switch route {
        case .kitchen:
            KitchenView(
                kitchen: contentState.kitchen,
                recipes: contentState.recipes,
                cookbooks: contentState.cookbooks,
                chef: kitchenChef,
                cookProgress: { contentState.cookProgress(for: $0) },
                openRecipe: openRecipe,
                startCooking: startCooking,
                openCookbook: openCookbook,
                createRecipe: createRecipe,
                importRecipe: { openRoute(.capture) },
                seeAllRecipes: { openRoute(.recipes) },
                seeAllCookbooks: { openRoute(.cookbooks) },
                households: contentState.households,
                householdActions: householdActions,
                openHousehold: { id in updateShell { $0.openHouseholdFromKitchen(id) } }
            )
        case .household(let id):
            HouseholdView(
                id: id,
                households: contentState.households,
                accountID: contentState.trustedAccountID,
                isOnScreen: navigation.route == route,
                actions: householdActions,
                openList: { list in
                    let highlighted = sharedShoppingPage.list?.id
                    chosenSharedList = list
                    if !usesCompactMobileShell {
                        // Before the route changes, so the column finds the list already on top of this page.
                        splitDetail.pushSharedList(highlighted: highlighted)
                    }
                    openRoute(.shoppingList)
                },
                close: {
                    if navigation.route == route {
                        openRoute(.kitchen)
                    }
                }
            )
            .id(id)
        case .recipes:
            RecipesView(
                viewModel: myRecipesCatalogViewModel,
                openRoute: openRoute,
                emptyAction: RecipesEmptyAction(title: "Add a recipe", systemImage: "plus", perform: createRecipe),
                filtering: contentState.myRecipesFiltering(recipesFilter).map { filtering in
                    Binding(get: { filtering }, set: { recipesFilter = $0.filter })
                }
            )
        case .savedRecipes:
            SavedRecipesView(viewModel: savedRecipesCatalogViewModel, openRoute: openRoute)
        case .everyoneRecipes:
            EveryoneRecipesView(viewModel: recipeCatalogViewModel, openRoute: openRoute)
        case .recipeDetail(let id, .detail):
            VStack(spacing: 0) {
                if let held = recipeEditorConflict(for: id) {
                    HeldChangeBanner(
                        message: held.message,
                        editConflict: held.recipeEdit,
                        retry: { await retryHeldChanges() },
                        discard: { try? await discardRecipeEditorLocalChange(held) },
                        resolve: { choice in try? await resolveRecipeEditConflict(held.localClientMutationID, choice) }
                    )
                }
                if let pending = pendingCoverUploads[id] {
                    PendingCoverUploadBanner(
                        message: pending.message,
                        isRetrying: isRetryingCoverUpload,
                        retry: { await retryCoverUpload(pending) },
                        dismiss: { pendingCoverUploads[id] = nil }
                    )
                }
                recipeDetailRoute(id: id, tab: tab)
            }
        case .recipeDetail(let id, .cook):
            CookModeRouteView(
                recipeID: id,
                repository: recipeCatalogRepository,
                initialRecipe: recipe(id: id),
                progress: cookProgress(for:),
                progressDidChange: recordCookProgress,
                cookModeOpened: cookModeOpened,
                shoppingViewModel: shoppingViewModel,
                performShoppingAction: performShoppingAction,
                close: {
                    closeCookMode(id)
                }
            )
        case .recipeEditor(let id):
            if let editorViewModel = recipeEditorViewModel(id: id) {
                RecipeEditorView(
                    viewModel: editorViewModel,
                    mutationDidPlan: handleRecipeEditorPlan,
                    mutationsDidQueue: queueMutations,
                    conflictDidDiscardLocalChange: discardRecipeEditorLocalChange,
                    createRecipeWithPhoto: createRecipeWithPhoto,
                    close: openRoute,
                    shellOfflineIndicatorState: offlineIndicatorState,
                    onDismissOfflineIndicator: dismissOfflineIndicator
                )
                // A new identity per visit, so opening New Recipe never reuses the draft of the editor before it.
                .id(navigation.editorIdentity(for: route))
            } else {
                ShellPlaceholderView(title: "Recipe Editor", systemImage: "pencil", detail: "We couldn't open this recipe editor.")
            }
        case .recipeCoverControls(let id):
            RecipeCoverControlsRouteView(
                recipeID: id,
                initialRecipe: recipe(id: id),
                recipeRepository: recipeCatalogRepository,
                configuration: contentState.configuration,
                connectivity: recipeCoverControlsConnectivity,
                stagedMediaUsage: RecipeCoverPhotoStagedMediaUsage(queuedMutations: contentState.queuedMutations),
                performCoverAction: performCoverAction,
                close: {
                    openRecipe(id)
                },
                onDismissOfflineIndicator: dismissOfflineIndicator
            )
        case .cookbooks:
            CookbooksView(
                viewModel: cookbookSurfaceViewModel,
                openRoute: openRoute,
                performCookbookAction: performCookbookAction,
                onDismissOfflineIndicator: dismissOfflineIndicator
            )
        case .cookbookDetail(let id):
            CookbookDetailRouteView(
                cookbookID: id,
                viewModel: cookbookSurfaceViewModel,
                openRoute: openRoute,
                performCookbookAction: performCookbookAction,
                onDismissOfflineIndicator: dismissOfflineIndicator
            )
        case AppRoute.profile(let identifier):
            ProfileRouteView(
                identifier: identifier,
                viewModel: profileSurfaceViewModel(identifier: identifier),
                openRoute: openRoute,
                onDismissOfflineIndicator: dismissOfflineIndicator
            )
        case AppRoute.profileGraph(let identifier, let direction, let page):
            ProfileGraphRouteView(
                identifier: identifier,
                direction: direction,
                page: page,
                viewModel: profileSurfaceViewModel(identifier: identifier),
                openRoute: openRoute,
                onDismissOfflineIndicator: dismissOfflineIndicator
            )
        case .chefs:
            ChefsView(
                repository: contentState.configuration.bearerToken != nil ? LiveChefsSurfaceRepository(configuration: contentState.configuration) : nil,
                fallbackChefs: chefProfiles.map {
                    NativeChefRef(id: $0.profile.id, username: $0.profile.username, photoURL: $0.profile.photoURL)
                },
                openRoute: openRoute
            )
        case .plan(let week):
            MealPlanView(
                showing: week, contentState: contentState, planner: mealPlanner, actions: mealPlanActions,
                openRoute: { route in
                    // The plan puts what it needs on the cook's own list, so that is the one it opens.
                    if route == .shoppingList {
                        chosenSharedList = nil
                    }
                    openRoute(route)
                },
                openRecipe: openRecipe
            )
        case .shoppingList where sharedShoppingPage != .own:
            sharedShoppingPageView
        case .shoppingList:
            ShoppingWithRecipeSources(
                sources: ShoppingRecipeSources.sources(
                    for: contentState.shoppingList?.items ?? [],
                    recipes: contentState.recipes
                ),
                openRecipe: openRecipe
            ) {
                ShoppingListView(
                    viewModel: shoppingViewModel,
                    actionDidPlan: performShoppingAction,
                    shoppingMutationFeedback: shoppingMutationFeedback,
                    retryShoppingMutationRecovery: retryShoppingMutationRecovery,
                    hasRecipes: !contentState.recipes.isEmpty,
                    pickRecipe: { isPickingShoppingRecipe = true },
                    pickedRecipe: $pickedShoppingRecipe,
                    createRecipe: createRecipe,
                    onDismissOfflineIndicator: dismissOfflineIndicator
                )
            }
        case .search(let query, let scope):
            let routeSearch = normalizedSearch(SearchState(query: query, scope: scope))
            SearchView(
                search: $search,
                viewModel: searchViewModel(for: routeSearch),
                openRoute: openRoute,
                recipeCovers: searchRecipeCovers,
                cookbookCovers: contentState.cookbooks.reduce(into: [:]) { covers, cookbook in
                    covers[cookbook.id] = cookbook.cover.primaryImageURL
                },
                focusesFieldOnOpen: !routeSearch.hasQuery,
                searchTask: performSearch,
                onDismissOfflineIndicator: dismissOfflineIndicator
            )
            .onAppear {
                search.apply(route: routeSearch.route)
                if routeSearch.route != navigation.route {
                    navigation.navigate(to: routeSearch.route)
                }
                // A search that opens with its words already in shows its results; the keyboard would cover them.
                if shouldAutoFocusSearchField && !routeSearch.hasQuery {
                    isSearchFieldFocused = true
                }
            }
            .task(id: liveSearchTaskIdentity(for: routeSearch)) {
                await refreshRouteSearchIfNeeded(routeSearch)
            }
        case .capture:
            CaptureDraftView(
                viewModel: captureViewModel,
                waitingCount: contentState.waitingCaptureCount,
                importViewModel: captureImportViewModel,
                shellOfflineIndicatorState: offlineIndicatorState,
                draftDidChange: recordCaptureDraft(_:),
                draftDidDiscard: discardCaptureDraft(_:),
                importDidSubmit: performCaptureImport(draft:),
                onDismissOfflineIndicator: dismissOfflineIndicator
            )
        case .settings:
            SettingsView(
                viewModel: contentState.settingsViewModel,
                settingsSurfaceViewModel: contentState.settingsSurfaceViewModel,
                notificationAPNsSurfaceViewModel: contentState.notificationAPNsSurfaceViewModel,
                performSettingsAction: performSettingsAction,
                notificationAPNsSettingsContent: { AnyView(notificationAPNsSettingsView($0)) },
                openSignIn: nil,
                shellOfflineIndicatorState: offlineIndicatorState,
                onRetrySync: retrySync,
                onDismissOfflineIndicator: dismissOfflineIndicator
            )
        case .unknownLink:
            ShellPlaceholderView(title: "Link Not Found", systemImage: "link.badge.plus", detail: "Open Spoonjoy from a supported recipe, cookbook, shopping, search, capture, or settings link.")
        }
    }

    private var searchText: Binding<String> {
        Binding(
            get: { search.text },
            set: { value in
                guard !isClosingTabSearch else { return }
                let nextSearch = normalizedSearch(SearchState(query: value, scope: search.scope))
                search.update(query: value, scope: nextSearch.scope)
                if value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Task {
                        await performSearch(nextSearch)
                    }
                }
            }
        )
    }

    private var searchScope: Binding<SearchScope> {
        Binding(
            get: {
                normalizedSearch(search).scope
            },
            set: { scope in
                let nextSearch = normalizedSearch(SearchState(query: search.text, scope: scope))
                search.update(query: search.text, scope: nextSearch.scope)
                if !nextSearch.hasQuery {
                    Task {
                        await performSearch(nextSearch)
                    }
                }
            }
        )
    }

    private var availableSearchScopes: [SearchScope] {
        contentState.searchSurfaceViewModel.searchableScopes
    }

    private var shouldAutoFocusSearchField: Bool {
#if DEBUG
        guard let rawValue = ProcessInfo.processInfo.environment[Self.screenshotDisableSearchFocusEnvironmentKey]?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawValue.isEmpty else {
            return true
        }
        return !["1", "true", "yes"].contains(rawValue.lowercased())
#else
        return true
#endif
    }

    private var librarySidebarSelection: Binding<LibrarySidebarDestination?> {
        Binding(
            get: {
                // The column's root, not the page on top: a selection that followed each pushed page made the split
                // view reset the column, popping the page as it landed.
                LibrarySidebar.selection(
                    route: splitDetail.sidebarRoute,
                    sidebarSection: splitDetail.sidebarRoute.section ?? navigation.sidebarSelection,
                    cookbookEntries: sidebarCookbookEntries,
                    sharedList: splitDetail.sidebarList(shown: sharedShoppingPage.list?.id)
                )
            },
            set: { destination in
                switch destination {
                case .section(let section):
                    if section == .shoppingList {
                        chosenSharedList = nil
                    }
                    navigateToSidebar(section)
                case .sharedList(let id):
                    chosenSharedList = id
                    navigateToSidebar(.shoppingList)
                case .cookbook(let id):
                    isSearchFieldFocused = false
                    // A book chosen in the sidebar is a sidebar destination like the sections, so it is the root.
                    splitDetail.showRoot(.cookbookDetail(id: id))
                    compactTabs.showSidebarCookbook(id)
                    navigation.navigate(to: .cookbookDetail(id: id))
                case nil:
                    break
                }
                // Choosing the page already showing changes no route, and still puts the sidebar away.
                dismissSidebarIfCovering()

            }
        )
    }

    private func sidebarLink(section: AppSection, title: String, systemImage: String) -> some View {
        Label(title, systemImage: systemImage)
            .tag(LibrarySidebarDestination.section(section))
    }

    private func navigateToSidebar(_ section: AppSection) {
        if section != .search {
            isSearchFieldFocused = false
        }
        switch section {
        case .kitchen:
            navigation.navigate(to: .kitchen)
        case .recipes:
            navigation.navigate(to: .recipes)
        case .savedRecipes:
            navigation.navigate(to: .savedRecipes)
        case .everyoneRecipes:
            navigation.navigate(to: .everyoneRecipes)
        case .cookbooks:
            navigation.navigate(to: .cookbooks)
        case .plan:
            navigation.navigate(to: .plan(week: nil))
        case .shoppingList:
            // A household's list may be the page on top, and then the route doesn't change.
            splitDetail.showRoot(.shoppingList)
            navigation.navigate(to: .shoppingList)
        case .chefs:
            navigation.navigate(to: .chefs)
        case .search:
            Task {
                await performSearch(search)
            }
        case .capture:
            navigation.navigate(to: .capture)
        case .settings:
            navigation.navigate(to: .settings)
        }
    }

    private func title(for route: AppRoute) -> String {
        switch route {
        case .kitchen:
            "Kitchen"
        case .recipeDetail(_, .cook):
            "Cook"
        case .recipes:
            "My Recipes"
        case .savedRecipes:
            "Saved Recipes"
        case .everyoneRecipes:
            "Everyone's Recipes"
        case .recipeDetail(_, .detail), .recipeEditor, .recipeCoverControls:
            "Recipes"
        case .cookbooks, .cookbookDetail:
            "Cookbooks"
        case .chefs:
            "Chefs"
        case .profile:
            "Profile"
        case .profileGraph(_, let direction, _):
            direction == .fellowChefs ? "Fellow Chefs" : "Kitchen Visitors"
        case .plan:
            "Plan"
        case .household:
            "Household"
        case .shoppingList:
            shoppingPageTitle
        case .search:
            "Kitchen Search"
        case .capture:
            "Import queue"
        case .settings:
            "Settings"
        case .unknownLink:
            "Unknown Link"
        }
    }

    private func label(for scope: SearchScope) -> String {
        switch scope {
        case .all:
            "All"
        case .recipes:
            "Recipes"
        case .cookbooks:
            "Cookbooks"
        case .chefs:
            "Chefs"
        case .shoppingList:
            "Shopping"
        }
    }

    private func recipe(id: String) -> Recipe? {
        contentState.recipes.first { $0.id == id }
    }

    private func recipeLoadingTitle(id: String) -> String? {
        if let recipe = recipe(id: id) {
            return recipe.title
        }
        let routeSearch = normalizedSearch(search)
        return searchViewModel(for: routeSearch)
            .sections
            .flatMap(\.rows)
            .first { row in
                if case .recipeDetail(let rowID, .detail) = row.openRoute {
                    rowID == id
                } else {
                    false
                }
            }?
            .title
    }

    private func cookbook(id: String) -> Cookbook? {
        contentState.cookbooks.first { $0.id == id }
    }

    private func cookProgress(for recipe: Recipe) -> CookModeProgress {
        SpoonjoyShell.cookProgress(for: recipe, saved: contentState.cookProgress(for: recipe.id), startedAt: timestamp())
    }

    private func openRecipe(_ id: String) {
        isSearchFieldFocused = false
        updateShell { $0.openRecipe(id) }
    }

    private func openRoute(_ route: AppRoute) {
        if !routeKeepsSearchFocus(route) {
            isSearchFieldFocused = false
        }
#if os(iOS)
        if case .recipeDetail(_, .cook) = route {
            cookOpenRequestedAt = .now
        }
#endif
        navigation.navigate(to: route)
    }

    @MainActor
    private func performSearch(_ nextSearch: SearchState) async {
        let nextSearch = normalizedSearch(nextSearch)
        let identity = contentState.searchSurfaceIdentity
        search.apply(route: .search(query: nextSearch.query, scope: nextSearch.scope))
        navigation.navigate(to: search.route)
        let requestMarker = LiveSearchRequestMarker(identity: identity, routeIdentifier: nextSearch.route.stateIdentifier)

        guard nextSearch.hasQuery else {
            liveSearchRequestMarker = nil
            activeSearch = ActiveSearchSurfaceState(
                identity: identity,
                viewModel: contentState.performSearch(nextSearch)
            )
            return
        }
        guard liveSearchRequestMarker != requestMarker else {
            return
        }
        liveSearchRequestMarker = requestMarker
        defer {
            clearLiveSearchRequestMarker(requestMarker)
        }

        let cachedPage = contentState.searchSurfacePage(for: nextSearch)
        let context = contentState.searchSurfaceContext
        let repository = searchSurfaceRepositoryHandler(context)
        let run = await SearchSurfaceRun.run(nextSearch, in: repository)
        guard run != .cancelled, canApplySearchResult(identity: identity, state: nextSearch) else {
            clearLiveSearchRequestMarker(requestMarker)
            return
        }
        if case .page(let page) = run {
            try? await recordSearchSurfacePageHandler(page, identity)
        }
        if let viewModel = contentState.searchSurfaceViewModel(after: run, state: nextSearch, cachedPage: cachedPage) {
            activeSearch = ActiveSearchSurfaceState(identity: identity, viewModel: viewModel)
        }
    }

    private func liveSearchRequestMarker(for state: SearchState) -> LiveSearchRequestMarker {
        LiveSearchRequestMarker(identity: contentState.searchSurfaceIdentity, routeIdentifier: state.route.stateIdentifier)
    }

    private func liveSearchTaskIdentity(for state: SearchState) -> String {
        "\(contentState.searchSurfaceIdentity)|\(state.route.stateIdentifier)"
    }

    @MainActor
    private func refreshRouteSearchIfNeeded(_ routeSearch: SearchState) async {
        guard routeSearch.hasQuery,
              !hasActiveSearch(for: routeSearch),
              liveSearchRequestMarker != liveSearchRequestMarker(for: routeSearch) else {
            return
        }
        await performSearch(routeSearch)
    }

    private func clearLiveSearchRequestMarker(_ marker: LiveSearchRequestMarker) {
        if liveSearchRequestMarker == marker {
            liveSearchRequestMarker = nil
        }
    }

    private func hasActiveSearch(for routeSearch: SearchState) -> Bool {
        guard let activeSearch else {
            return false
        }
        return activeSearch.identity == contentState.searchSurfaceIdentity &&
            activeSearch.viewModel.state == routeSearch
    }

    private func searchViewModel(for routeSearch: SearchState) -> SearchSurfaceViewModel {
        if hasActiveSearch(for: routeSearch), let activeSearch {
            return activeSearch.viewModel
        }
        if routeSearch.query.isEmpty && routeSearch.scope == .all {
            return contentState.searchSurfaceViewModel
        }
        return contentState.performSearch(routeSearch)
    }

    /// The search a request or route runs: the trimmed query, in a scope this surface offers.
    private func normalizedSearch(_ candidate: SearchState) -> SearchState {
        SearchState(
            query: candidate.query,
            scope: availableSearchScopes.contains(candidate.scope) ? candidate.scope : .all
        )
    }

    private func canApplySearchResult(identity: String, state: SearchState) -> Bool {
        contentState.searchSurfaceIdentity == identity &&
            search.route == state.route &&
            navigation.route == state.route &&
            !Task.isCancelled
    }

    private func routeKeepsSearchFocus(_ route: AppRoute) -> Bool {
        if case .search = route {
            return true
        }
        return false
    }

    private func openProfileRoute(_ route: AppRoute) {
        navigation.navigate(to: route)
    }

    private func startCooking(_ id: String) {
        isSearchFieldFocused = false
#if os(iOS)
        cookOpenRequestedAt = .now
#endif
        updateShell { $0.startCooking(id) }
    }

    private func openCookbook(_ id: String) {
        isSearchFieldFocused = false
        updateShell { $0.openCookbook(id) }
    }

    private var sharedShoppingLists: SharedShoppingLists {
        SharedShoppingLists(households: contentState.households, queue: contentState.queuedMutations)
    }

    private var sharedShoppingPage: SharedShoppingLists.Page {
        sharedShoppingLists.page(showing: chosenSharedList)
    }

    /// The list Shopping shows, by name.
    private var shoppingPageTitle: String {
        switch sharedShoppingPage {
        case .own: "Shopping List"
        case .shared(let list): list.name
        case .gone: "Shopping"
        }
    }

    private var shoppingListChoices: some View {
        ShoppingListChoices(
            lists: sharedShoppingLists.all,
            chosen: $chosenSharedList
        )
    }

    private var sharedShoppingRefusals: SharedShoppingRefusalList {
        SharedShoppingRefusalList(all: sharedShoppingLists.refusals) { refusal in
            Task {
                for id in refusal.clientMutationIDs {
                    try? await discardQueuedMutation(id)
                }
            }
        }
    }

    @ViewBuilder private var sharedShoppingPageView: some View {
        if let list = sharedShoppingPage.list {
            SharedShoppingListView(
                list: list,
                cookName: currentChefSummary?.username,
                waitingCount: sharedShoppingLists.waitingCount,
                hasRecipes: !contentState.recipes.isEmpty,
                isOnScreen: navigation.route == .shoppingList,
                pickedRecipe: $pickedShoppingRecipe,
                actions: SharedShoppingListActions(
                    queue: { _ = try await queueMutations($0, true) },
                    refresh: refreshSharedLists,
                    pickRecipe: { isPickingShoppingRecipe = true }
                )
            )
            // Each list keeps its own draft and question.
            .id(list.id)
        } else {
            SharedShoppingListGoneView { chosenSharedList = nil }
        }
    }

    private var shoppingViewModel: ShoppingSurfaceViewModel {
        ShoppingSurfaceViewModel(
            shoppingList: contentState.shoppingList,
            queuedMutations: contentState.queuedMutations,
            conflicts: contentState.syncConflicts,
            connectivity: shoppingSurfaceConnectivity,
            now: { ISO8601DateFormatter().string(from: Date()) }
        )
    }

    private var recipeCatalogRepository: any RecipeCatalogRepository {
        contentState.everyoneRecipeCatalogRepository(live: LiveRecipeCatalogRepository(configuration: contentState.configuration))
    }

    private var spoonCookLogRepository: any SpoonCookLogRepository {
        LiveSpoonCookLogRepository(configuration: contentState.configuration)
    }

    private var recipeCatalogViewModel: RecipeCatalogViewModel {
        let viewModel = RecipeCatalogViewModel(repository: recipeCatalogRepository)
        viewModel.apply(page: contentState.recipeCatalog)
        return viewModel
    }

    private var myRecipesCatalogRepository: any RecipeCatalogRepository {
        personalRecipeCatalogRepository(page: contentState.myRecipesCatalog(filteredBy: recipesFilter))
    }

    /// Every recipe cover the app already holds, so a search result shows the photo the Recipes list shows. The
    /// catalogs carry the lists' covers; a loaded recipe's own cover wins when both are present.
    private var searchRecipeCovers: [String: URL] {
        var covers: [String: URL] = [:]
        for page in [contentState.recipeCatalog, contentState.savedRecipesCatalog, contentState.myRecipesCatalog] {
            for summary in page.rows {
                covers[summary.id] = summary.displayCoverImageURL ?? covers[summary.id]
            }
        }
        for recipe in contentState.recipes {
            covers[recipe.id] = recipe.displayCoverImageURL ?? covers[recipe.id]
        }
        return covers
    }

    private var myRecipesCatalogViewModel: RecipeCatalogViewModel {
        let viewModel = RecipeCatalogViewModel(repository: myRecipesCatalogRepository)
        viewModel.apply(page: contentState.myRecipesCatalog(filteredBy: recipesFilter))
        return viewModel
    }

    private var savedRecipesCatalogRepository: any RecipeCatalogRepository {
        personalRecipeCatalogRepository(page: contentState.savedRecipesCatalog)
    }

    private var savedRecipesCatalogViewModel: RecipeCatalogViewModel {
        let viewModel = RecipeCatalogViewModel(repository: savedRecipesCatalogRepository)
        viewModel.apply(page: contentState.savedRecipesCatalog)
        return viewModel
    }

    private func personalRecipeCatalogRepository(page: RecipeCatalogPage) -> any RecipeCatalogRepository {
        contentState.personalRecipeCatalogRepository(page: page)
    }

    private var chefProfiles: [NativeCachedProfile] {
        var profilesByID: [String: NativeCachedProfile] = [:]
        var orderedIDs: [String] = []

        func append(_ profile: NativeCachedProfile) {
            guard profile.profile.id != currentChefID,
                  profilesByID[profile.profile.id] == nil else {
                return
            }
            profilesByID[profile.profile.id] = profile
            orderedIDs.append(profile.profile.id)
        }

        for profile in contentState.cachedProfiles {
            append(profile)
        }

        for chef in contentState.recipes.map(\.chef) + contentState.cookbooks.map(\.chef) {
            append(profileCandidate(chef: chef))
        }

        return orderedIDs.compactMap { profilesByID[$0] }
    }

    private func profileCandidate(chef: ChefSummary) -> NativeCachedProfile {
        let encodedUsername = AppRoute.encodedProfileIdentifier(chef.username)
        let href = "/users/\(encodedUsername)"
        return NativeCachedProfile(
            profile: ProfileSummary(
                id: chef.id,
                username: chef.username,
                photoURL: chef.photoURL,
                joinedLabel: "Joined Spoonjoy",
                href: href,
                canonicalURL: URL(string: "https://spoonjoy.app\(href)")!
            ),
            source: .cache(serverRevision: latestRecipeRevision, lastValidatedAt: .distantPast)
        )
    }

    private var cookbookSurfaceRepository: any CookbookSurfaceRepository {
        let snapshotRepository = CookbookShelfSnapshot.repository(
            cookbooks: contentState.cookbooksWithKnownRecipes,
            recipes: contentState.recipes,
            source: cookbookSurfaceDataSource
        )
        let liveRepository = LiveCookbookSurfaceRepository(
            configuration: contentState.configuration,
            availableRecipes: contentState.recipes.map(RecipeSummary.init(recipe:))
        )
        // The shelf lists only the chef's own cookbooks from the account sync; the live list endpoint
        // returns every cookbook on Spoonjoy. A single cookbook still opens live, with the cache as fallback.
        return OwnCookbookSurfaceRepository(
            ownCookbooks: snapshotRepository,
            detail: FallbackCookbookSurfaceRepository(primary: liveRepository, fallback: snapshotRepository)
        )
    }

    private var cookbookSurfaceViewModel: CookbookSurfaceViewModel {
        let viewModel = CookbookSurfaceViewModel(
            repository: cookbookSurfaceRepository,
            context: CookbookSurfaceContext(
                currentChefID: currentChefID,
                currentChef: currentChefSummary,
                coverEvidence: CookbookCoverEvidence(recipes: contentState.recipes)
            ),
            queuedMutations: contentState.queuedMutations,
            conflicts: contentState.syncConflicts,
            connectivity: cookbookSurfaceConnectivity,
            now: Date.init,
            timestamp: { ISO8601DateFormatter().string(from: Date()) }
        )
        viewModel.apply(page: CookbookShelfSnapshot.page(cookbooks: contentState.cookbooks, source: cookbookSurfaceDataSource))
        return viewModel
    }

    private func profileGraphRepository(identifier: String) -> any ProfileChefGraphSurfaceRepository {
        let liveRepository = LiveProfileChefGraphSurfaceRepository(configuration: contentState.configuration)
        guard let profileResult = contentState.profileSurfaceResult(identifier: identifier) else {
            return FallbackProfileChefGraphSurfaceRepository(
                primary: liveRepository,
                fallback: UnavailableProfileChefGraphSurfaceRepository()
            )
        }
        let snapshotRepository = SnapshotProfileChefGraphSurfaceRepository(
            profileResult: profileResult,
            graphPages: contentState.profileGraphPages(profileResult: profileResult)
        )
        return FallbackProfileChefGraphSurfaceRepository(primary: liveRepository, fallback: snapshotRepository)
    }

    private func profileSurfaceViewModel(identifier: String) -> ProfileChefGraphSurfaceViewModel {
        ProfileChefGraphSurfaceViewModel(
            repository: profileGraphRepository(identifier: identifier),
            context: ProfileSurfaceContext(currentChefID: currentChefID),
            queuedMutations: contentState.queuedMutations,
            conflicts: contentState.syncConflicts,
            connectivity: profileSurfaceConnectivity,
            now: Date.init
        )
    }

    private var cookbookSurfaceDataSource: CookbookSurfaceDataSource {
        CookbookShelfSnapshot.source(display: offlineIndicatorState.display, cookbooks: contentState.cookbooks, now: Date())
    }

    private var latestRecipeRevision: NativeCacheServerRevision? {
        contentState.recipes
            .map(\.updatedAt)
            .max()
            .map(NativeCacheServerRevision.updatedAt)
    }

    private func recipeDetailScreenViewModel(for recipe: Recipe) -> RecipeDetailScreenViewModel {
        RecipeDetailScreenViewModel(
            result: RecipeCatalogDetailResult(recipe: recipe, source: contentState.recipeCatalog.source),
            context: recipeDetailContext(for: recipe)
        )
    }

    private func recipeActionsViewModel(for viewModel: RecipeDetailScreenViewModel, context: RecipeDetailContext) -> RecipeActionsViewModel {
        let plannedAt = timestamp()
        return RecipeActionsViewModel(
            recipe: viewModel.recipe,
            context: context,
            connectivity: recipeActionConnectivity,
            now: { plannedAt }
        )
    }

    private func spoonCookLogViewModel(
        for viewModel: RecipeDetailScreenViewModel,
        summary: RecipeDetailSpoonSummary
    ) -> SpoonCookLogViewModel {
        SpoonCookLogViewModel(
            recipeID: viewModel.id,
            data: SpoonCookLogData(summary: summary),
            currentChefID: currentChefID,
            queuedMutations: contentState.queuedMutations,
            conflicts: contentState.syncConflicts,
            connectivity: spoonCookLogConnectivity,
            draftMediaUsage: SpoonCookLogStagedMediaUsage(drafts: Array(contentState.spoonCookLogDraftsByRecipeID.values)),
            now: { ISO8601DateFormatter().string(from: Date()) }
        )
    }

    private func spoonCookLogDraft(for viewModel: RecipeDetailScreenViewModel) -> SpoonCookLogDraftState? {
        contentState.spoonCookLogDraft(recipeID: viewModel.id)
    }

    private func recordSpoonCookLogDraft(_ draft: SpoonCookLogDraftState?, forRecipeID recipeID: String) {
        recordSpoonCookLogDraftHandler(draft, recipeID)
    }

    private func recipeDetailContext(for recipe: Recipe) -> RecipeDetailContext {
        RecipeDetailContext(
            currentChefID: currentChefID,
            availableCookbooks: contentState.cookbooks.map { cookbook in
                RecipeCookbookSaveOption(id: cookbook.id, title: cookbook.title)
            },
            savedInCookbookIDs: Set(recipe.cookbooks.map(\.id)),
            hasIngredientsInShoppingList: hasShoppingListIngredient(for: recipe),
            now: Date()
        )
    }

    private var currentChefID: String? {
        contentState.sessionAccountID
    }

    /// The signed-in chef: the account's own name and photo once Settings has loaded them, else the chef on one of
    /// their own recipes or cookbooks.
    private var currentChefSummary: ChefSummary? {
        if let account = contentState.settingsSurfaceData?.account {
            return ChefSummary(id: account.id, username: account.username, photoURL: account.photoURL)
        }
        guard let currentChefID else {
            return contentState.recipes.first?.chef ?? contentState.cookbooks.first?.chef
        }
        return contentState.recipes.first { $0.chef.id == currentChefID }?.chef
            ?? contentState.cookbooks.first { $0.chef.id == currentChefID }?.chef
            ?? ChefSummary(id: currentChefID, username: "Spoonjoy")
    }

    /// The kitchen's identity header names only the signed-in chef: never someone else's handle from a saved recipe.
    private var kitchenChef: ChefSummary? {
        guard let chef = currentChefSummary, chef.username != "Spoonjoy" else { return nil }
        return chef
    }

    private func recipeEditorViewModel(id: String?) -> RecipeEditorViewModel? {
        contentState.recipeEditorViewModel(id: id, connectivity: recipeEditorConnectivity, now: timestamp)
    }

    private var recipeEditorConnectivity: RecipeEditorConnectivity {
        RecipeEditorConnectivity(display: offlineIndicatorState.display)
    }

    private var recipeActionConnectivity: RecipeActionConnectivity {
        if offlineIndicatorState.display == .offline {
            return .offline
        }

        return .online
    }

    private var recipeCoverControlsConnectivity: RecipeCoverControlsConnectivity {
        if offlineIndicatorState.display == .offline {
            return .offline
        }

        return .online
    }

    private var cookbookSurfaceConnectivity: CookbookSurfaceConnectivity {
        if offlineIndicatorState.display == .offline {
            return .offline
        }

        return .online
    }

    private var profileSurfaceConnectivity: ProfileSurfaceConnectivity {
        if offlineIndicatorState.display == .offline {
            return .offline
        }

        return .online
    }

    private var settingsSurfaceConnectivity: SettingsSurfaceConnectivity {
        if offlineIndicatorState.display == .offline {
            return .offline
        }

        return .online
    }

    private var spoonCookLogConnectivity: SpoonCookLogConnectivity {
        if offlineIndicatorState.display == .offline {
            return .offline
        }

        return .online
    }

    private var shoppingSurfaceConnectivity: ShoppingSurfaceConnectivity {
        if offlineIndicatorState.display == .offline {
            return .offline
        }

        return .online
    }

    private var captureImportConnectivity: CaptureImportConnectivity {
        if offlineIndicatorState.display == .offline {
            return .offline
        }

        return .online
    }

    private var pendingCaptureImportMutation: NativeQueuedMutation? {
        guard let draft = contentState.captureDraft,
              let draftImportSource = try? draft.importSource() else {
            return nil
        }

        return contentState.queuedMutations.first {
            $0.queueableKind == .recipeImportSubmit &&
                $0.recipeImportSource == draftImportSource
        }
    }

    private func recipeEditorConflict(for recipeID: String) -> RecipeEditorConflict? {
        contentState.recipeEditorConflict(for: recipeID)
    }

    private func createRecipeWithPhoto(_ plan: RecipeEditorMutationPlan, photo: NativeStagedMediaUpload) async throws -> AppRoute {
        guard let request = plan.remoteRequestBuilder else {
            // Offline from the start: queue the create with its photo.
            guard let queued = plan.queuedMutation else {
                throw RecipeEditorPlanningError.missingQueuedMutation
            }
            _ = try await queueMutations(changesCreating(queued, photo: photo), false)
            return plan.successRoute ?? .recipes
        }
        let offlineChanges = plan.offlineFallbackMutation.map { changesCreating($0, photo: photo) } ?? []
        let result: RecipeCreateWithPhotoResult
        do {
            result = try await RecipeCreateWithPhoto.run(
                photo: photo,
                clientMutationID: Self.coverUploadMutationID,
                create: { try await executeRecipeCreateRequest(request, offlineChanges) },
                upload: performCoverAction
            )
        } catch let error as APITransportError where error.isOffline {
            // The create never reached the server: queue it with its photo. The photo uploads after the
            // create syncs.
            if !offlineChanges.isEmpty {
                _ = try await queueMutations(offlineChanges, false)
                return plan.successRoute ?? .recipes
            }
            throw error
        }
        if case .photoPending(let pending) = result {
            pendingCoverUploads[pending.recipeID] = pending
        }
        return result.route
    }

    private func changesCreating(_ create: NativeQueuedMutation, photo: NativeStagedMediaUpload) -> [NativeQueuedMutation] {
        RecipeCreateOfflineQueue.mutations(
            create: create,
            photo: photo,
            clientMutationID: Self.coverUploadMutationID("cover-upload"),
            createdAt: ISO8601DateFormatter().string(from: Date())
        )
    }

    @MainActor private func retryCoverUpload(_ pending: PendingRecipeCoverUpload) async {
        guard !isRetryingCoverUpload else {
            return
        }
        isRetryingCoverUpload = true
        defer { isRetryingCoverUpload = false }
        let result = await RecipeCreateWithPhoto.retry(
            pending,
            clientMutationID: Self.coverUploadMutationID,
            upload: performCoverAction
        )
        switch result {
        case .uploaded(let recipeID):
            pendingCoverUploads[recipeID] = nil
        case .photoPending(let stillPending):
            pendingCoverUploads[stillPending.recipeID] = stillPending
        case .createdWithoutID:
            break
        }
    }

    private nonisolated static func coverUploadMutationID(_ prefix: String) -> String {
        "\(prefix)-\(Date().timeIntervalSince1970.formatted(.number.precision(.fractionLength(0))))-\(UUID().uuidString.prefix(8).lowercased())"
    }

    private func handleRecipeEditorPlan(_ plan: RecipeEditorMutationPlan) async throws {
        try await RecipeEditorPlanRunner.perform(
            plan,
            queuedMutations: contentState.queuedMutations,
            queueMutation: queueMutation,
            queueMutations: queueMutations,
            execute: { try await executeRecipeEditorRequest($0, plan.offlineFallbackMutation) }
        )
    }

    private func performRecipeAction(_ plan: RecipeActionPlan) async throws {
        _ = try await perform(plan.remoteRequestBuilder, queued: plan.queuedMutation, offlineFallback: plan.offlineFallbackMutation)
    }

    private func organizeRecipe(id: String, change: RecipeOrganizerChange) async throws {
        _ = try await queueMutations([.recipeOrganize(
            recipeID: id,
            clientMutationID: "organize-\(UUID().uuidString)",
            change: change,
            createdAt: Date().ISO8601Format()
        )], false)
        // Saved here, so the sheet can close; sending it doesn't hold the sheet open.
        Task { await runForegroundSync() }
    }

    private func performCookbookAction(_ plan: CookbookSurfaceActionPlan) async throws -> NativeQueuedMutation? {
        try await perform(plan.remoteRequestBuilder, queued: plan.queuedMutation, offlineFallback: plan.offlineFallbackMutation)
    }

    /// Makes a change now, or saves it for later when it was planned offline, waits behind a queued change, or finds no
    /// connection. Returns the change if it was saved for later.
    private func perform(
        _ request: APIRequestBuilder?,
        queued: NativeQueuedMutation?,
        offlineFallback: NativeQueuedMutation?
    ) async throws -> NativeQueuedMutation? {
        if let queued {
            try await queueMutation(queued)
            return queued
        }
        if let offlineFallback, hasQueuedMutation(withDependencyKey: offlineFallback.dependencyKey) {
            _ = try await queueMutations([offlineFallback], true)
            return offlineFallback
        }
        guard let request else {
            return nil
        }
        do {
            try await executeRecipeEditorRequest(request, offlineFallback)
            return nil
        } catch let error as APITransportError where error.isOffline {
            guard let offlineFallback else {
                throw error
            }
            try await queueMutation(offlineFallback)
            return offlineFallback
        }
    }

    private func performCoverAction(_ plan: RecipeCoverControlsMutationPlan) async throws {
        _ = try await perform(plan.remoteRequestBuilder, queued: plan.queuedMutation, offlineFallback: plan.offlineFallbackMutation)
    }

    private func performSpoonCookLogAction(_ plan: SpoonCookLogMutationPlan) async throws {
        let owner = contentState.trustedAccountID
        _ = try await perform(plan.remoteRequestBuilder, queued: plan.queuedMutation, offlineFallback: plan.offlineFallbackMutation)
        CookModeSessionCenter.shared.changeMade(plan.queuedMutation ?? plan.offlineFallbackMutation, by: owner)
    }

    /// Runs a settings plan through `SettingsActionPlan.perform` (SpoonjoyCore), the path Ouro Reins drives too.
    private func performSettingsAction(_ plan: SettingsActionPlan) async throws -> SettingsActionOutcome? {
        try await plan.perform(
            queuedMutations: contentState.queuedMutations,
            queueMutation: queueSettingsMutationIfNeeded,
            queueMutations: { _ = try await queueMutations($0, $1) },
            execute: { try await executeSettingsActionRequest($0, $1, plan.offlineFallbackMutation) },
            sessionOperation: performSettingsSessionOperation,
            openURL: { openURL($0) }
        )
    }

    private func queueSettingsMutationIfNeeded(_ mutation: NativeQueuedMutation) async throws {
        try await queueMutation(mutation)
    }

    private func notificationAPNsSettingsView(_ viewModel: NotificationAPNsSurfaceViewModel) -> some View {
        NotificationAPNsSettingsView(
            viewModel: viewModel,
            performNotificationAPNsAction: performNotificationAPNsAction,
            checkNotificationPermission: checkNotificationPermission,
            requestNotificationPermission: requestNotificationPermission,
            requestDeviceRegistrationAction: requestDeviceRegistrationAction,
            openNotificationSettings: openNotificationSettings,
            onDismissOfflineIndicator: dismissOfflineIndicator
        )
    }

    private func performNotificationAPNsAction(_ plan: NotificationAPNsActionPlan) async throws {
        if let blocker = plan.deliveryBlocker {
            recordNotificationAPNsBlocker(blocker)
            return
        }

        if plan.deviceChange != nil {
            try await changeDeviceNotifications(plan)
            return
        }

        if let preflight = plan.queuePreflightDecision(queuedMutations: contentState.queuedMutations) {
            switch preflight {
            case .queueMutation(let mutation, drainImmediately: false):
                try await queueNotificationAPNsMutationIfNeeded(mutation)
            case .queueMutation(let mutation, drainImmediately: true):
                _ = try await queueMutations([mutation], true)
            }
            return
        }

        if let requestBuilder = plan.remoteRequestBuilder {
            do {
                _ = try await executeSettingsActionRequest(requestBuilder, .refreshOnly, plan.offlineFallbackMutation)
            } catch let error as APITransportError where error.isOffline {
                if let offlineFallbackMutation = plan.offlineFallbackMutation {
                    try await queueNotificationAPNsMutationIfNeeded(offlineFallbackMutation)
                    return
                }
                throw error
            }
        }
    }

    private func queueNotificationAPNsMutationIfNeeded(_ mutation: NativeQueuedMutation) async throws {
        try await queueMutation(mutation)
    }

    private func recordNotificationAPNsBlocker(_ blocker: AppleDeveloperProgramBlocker) {
        recordNotificationAPNsBlockerHandler(blocker)
    }

    @MainActor private func discardSpoonCookLogConflict(clientMutationID: String) async throws {
        try await discardQueuedMutation(clientMutationID)
    }

    private func hasQueuedMutation(withDependencyKey dependencyKey: String) -> Bool {
        contentState.queuedMutations.contains { mutation in
            mutation.blocksDependencyKey(dependencyKey)
        }
    }

    private func performShoppingAction(_ plan: ShoppingSurfaceMutationPlan) async throws -> ShoppingSurfaceMutationOutcome {
        try await performShoppingMutationHandler(plan)
    }

    /// Adds every ingredient of a recipe, at its own yield, to the shopping list, as the recipe page's Add to list does.
    private func addRecipeToList(_ recipe: Recipe) {
        let action: ShoppingSurfaceAction = .addRecipeIngredients(
            recipeID: recipe.id,
            scaleFactor: 1,
            recipeIngredients: recipe.steps.flatMap(\.ingredients),
            clientMutationID: "shopping-recipe-\(UUID().uuidString.lowercased())"
        )
        Task {
            let notice: RecipeListAddNotice
            do {
                let plan = try shoppingViewModel.plan(action)
                let outcome = try await performShoppingAction(plan)
                notice = .added(recipeTitle: recipe.title, outcome: outcome, besideSharedLists: !sharedShoppingLists.all.isEmpty)
            } catch {
                notice = .failed(action, recipeTitle: recipe.title, error: error)
            }
            listAddNotice = notice
            AccessibilityNotification.Announcement(notice.message).post()
        }
    }

    private func discardRecipeEditorLocalChange(_ conflict: RecipeEditorConflict) async throws {
        try await discardQueuedMutation(conflict.localClientMutationID)
    }

    private func hasShoppingListIngredient(for recipe: Recipe) -> Bool {
        RecipeShoppingListCoverage.hasAllRecipeIngredients(recipe, in: contentState.shoppingList)
    }

    private var spotlightIndexIdentity: String {
        let payload = spotlightIndexPayload
        return Self.spotlightIdentityComponent(
            [contentState.spotlightIndexScope?.identifierPrefix ?? "signed-out"] +
                payload.documents.map { document in
                    Self.spotlightIdentityComponent([
                        document.uniqueIdentifier,
                        document.domainIdentifier,
                        document.title,
                        document.contentDescription,
                        document.keywords.joined(separator: ","),
                        document.route.stateIdentifier
                    ])
                }
        )
    }

    private var spotlightIndexDocuments: [SpotlightIndexDocument] {
        spotlightIndexPayload.documents
    }

    private var spotlightIndexPayload: SpotlightIndexPayload {
        guard let shoppingList = contentState.shoppingList,
              let scope = contentState.spotlightIndexScope else {
            return .empty
        }

        let spoonScope = SpoonEntityScope(accountID: scope.accountID, environment: scope.environment)
        let recentSpoons = contentState.recipes.flatMap { recipe in
            recipe.recentSpoons.compactMap { spoon -> SpoonEntityDescriptor? in
                guard spoon.deletedAt == nil else {
                    return nil
                }
                return SpoonEntityDescriptor(spoon: spoon, recipe: recipe, scope: spoonScope)
            }
        }
        let captureDrafts = contentState.captureDraft.map { draft in
            [
                CaptureDraftEntityDescriptor(
                    draft: draft,
                    scope: CaptureDraftEntityScope(accountID: scope.accountID, environment: scope.environment),
                    hasPendingImport: pendingCaptureImportMutation != nil,
                    pendingImport: pendingCaptureImportMutation
                )
            ]
        } ?? []
        let chefProfiles = contentState.cachedProfiles.map { cachedProfile in
            let profile = cachedProfile.profile
            let route = AppRoute.profile(identifier: profile.username)
            let summary = "\(profile.username) on Spoonjoy"
            return ChefProfileEntityDescriptor(
                id: profile.id,
                profileID: profile.id,
                username: profile.username,
                title: profile.username,
                subtitle: profile.joinedLabel,
                disambiguationLabel: summary,
                route: route,
                canonicalURL: profile.canonicalURL,
                photoURL: profile.photoURL,
                fellowChefsCount: 0,
                kitchenVisitorsCount: 0,
                interactionSummary: nil,
                transferValue: ChefProfileEntityTransferValue(
                    kind: .chefProfile,
                    profileID: profile.id,
                    username: profile.username,
                    title: profile.username,
                    routeIdentifier: route.stateIdentifier,
                    canonicalURL: profile.canonicalURL,
                    photoURL: profile.photoURL,
                    userVisibleSummary: summary
                )
            )
        }
        let shoppingScope = ShoppingEntityScope(accountID: scope.accountID, environment: scope.environment)
        let shoppingListEntity = ShoppingListEntityDescriptor(scope: shoppingScope, activeItems: shoppingList.activeItems)
        let shoppingItems = shoppingList.activeItems.map { item in
            ShoppingItemEntityDescriptor(item: item, scope: shoppingScope)
        }
        let documents = SpotlightIndexPlan.documents(
            recipes: contentState.recipes,
            cookbooks: contentState.cookbooks,
            savedRecipes: contentState.savedRecipes,
            shoppingList: shoppingList,
            spoons: recentSpoons,
            captureDrafts: captureDrafts,
            chefProfiles: chefProfiles,
            scope: scope
        )

        let recipeCookbookScope = RecipeCookbookEntityScope(accountID: scope.accountID, environment: scope.environment)
        return SpotlightIndexPayload(
            accountID: scope.accountID,
            scope: scope,
            documents: documents,
            recipes: contentState.recipes.compactMap { try? RecipeEntityDescriptor(recipe: $0, scope: recipeCookbookScope) },
            cookbooks: contentState.cookbooks.compactMap { try? CookbookEntityDescriptor(cookbook: $0, scope: recipeCookbookScope) },
            shoppingLists: [shoppingListEntity],
            shoppingItems: shoppingItems,
            spoons: recentSpoons,
            captureDrafts: captureDrafts,
            chefProfiles: chefProfiles
        )
    }

#if canImport(AppIntents)
    private var routeEntityIdentifier: EntityIdentifier? {
        guard #available(iOS 27.0, macOS 27.0, *) else {
            return nil
        }

        switch navigation.route {
        case .recipeDetail(let id, _):
            guard let scope = contentState.spotlightIndexScope else {
                return nil
            }
            return EntityIdentifier(
                for: SpoonjoyRecipeEntity.self,
                identifier: RecipeCookbookEntityCatalog.recipeEntityIdentifier(
                    recipeID: id,
                    accountID: scope.accountID,
                    environment: scope.environment
                )
            )
        case .cookbookDetail(let id):
            guard let scope = contentState.spotlightIndexScope else {
                return nil
            }
            return EntityIdentifier(
                for: SpoonjoyCookbookEntity.self,
                identifier: RecipeCookbookEntityCatalog.cookbookEntityIdentifier(
                    cookbookID: id,
                    accountID: scope.accountID,
                    environment: scope.environment
                )
            )
        case .profile(let identifier), .profileGraph(let identifier, _, _):
            guard let profileID = chefProfileEntityIdentifier(for: identifier) else {
                return nil
            }
            return EntityIdentifier(for: SpoonjoyChefProfileEntity.self, identifier: profileID)
        case .shoppingList:
            guard let scope = contentState.spotlightIndexScope else {
                return nil
            }
            return EntityIdentifier(
                for: SpoonjoyShoppingListEntity.self,
                identifier: ShoppingEntityCatalog.shoppingListEntityIdentifier(
                    accountID: scope.accountID,
                    environment: scope.environment
                )
            )
        case .capture:
            guard let scope = contentState.spotlightIndexScope,
                  let draft = contentState.captureDraft else {
                return nil
            }
            return EntityIdentifier(
                for: SpoonjoyCaptureDraftEntity.self,
                identifier: CaptureDraftEntityCatalog.captureDraftEntityIdentifier(
                    draftID: draft.id,
                    accountID: scope.accountID,
                    environment: scope.environment
                )
            )
        case .kitchen,
             .household,
             .recipes,
             .savedRecipes,
             .everyoneRecipes,
             .chefs,
             .cookbooks,
             .plan,
             .recipeEditor,
             .recipeCoverControls,
             .search,
             .settings,
             .unknownLink:
            return nil
        }
    }

    private func chefProfileEntityIdentifier(for routeIdentifier: String) -> String? {
        contentState.cachedProfiles.first { cachedProfile in
            cachedProfile.profile.id == routeIdentifier || cachedProfile.profile.username == routeIdentifier
        }?.profile.id
    }
#endif

    private var captureViewModel: CaptureDraftViewModel? {
        contentState.captureDraft.map(CaptureDraftViewModel.init(draft:))
    }

    private var captureImportViewModel: CaptureImportViewModel? {
        contentState.captureDraft.map {
            CaptureImportViewModel(
                draft: $0,
                connectivity: captureImportConnectivity,
                pendingRetryMutation: pendingCaptureImportMutation
            )
        }
    }

    private func recordCaptureDraft(_ draft: CaptureDraft) {
        recordCaptureDraftHandler(draft)
    }

    private func discardCaptureDraft(_ draft: CaptureDraft) async throws {
        let draftImportSource = try? draft.importSource()
        let pendingImportClientMutationIDs = contentState.queuedMutations
            .filter {
                $0.queueableKind == .recipeImportSubmit &&
                    draftImportSource != nil &&
                    $0.recipeImportSource == draftImportSource
            }
            .map(\.clientMutationID)

        for pendingImportClientMutationID in pendingImportClientMutationIDs {
            try await discardQueuedMutation(pendingImportClientMutationID)
        }

        discardCaptureDraftHandler(draft.id)
    }

    private func performCaptureImport(draft: CaptureDraft) async throws -> CaptureImportPlan {
        let clientMutationID = pendingCaptureImportMutation?.clientMutationID ?? "cm_capture_import_\(UUID().uuidString)"
        let plannedAt = timestamp()
        let viewModel = CaptureImportViewModel(
            draft: draft,
            connectivity: captureImportConnectivity,
            pendingRetryMutation: pendingCaptureImportMutation
        )
        let submitPlan = try viewModel.planSubmit(clientMutationID: clientMutationID, createdAt: plannedAt)

        if let mutation = submitPlan.offlineRetryMutation {
            try await queueCaptureImportRetryIfNeeded(mutation)
            recordCaptureImportRetryHandler(mutation)
            return submitPlan
        }

        guard let request = submitPlan.requestBuilder else {
            return submitPlan
        }

        do {
            let response = try await executeCaptureImportRequest(request)
            let completionPlan = try viewModel.planImportResult(
                response,
                clientMutationID: clientMutationID,
                createdAt: timestamp()
            )
            if let blocker = completionPlan.blocker {
                recordCaptureImportBlockerHandler(blocker)
            }
            if let drainedClientMutationID = completionPlan.drainedClientMutationID,
               pendingCaptureImportMutation?.clientMutationID == drainedClientMutationID {
                try? await discardQueuedMutation(drainedClientMutationID)
            }
            if completionPlan.captureDraftAfterCompletion == nil {
                discardCaptureDraftHandler(draft.id)
            }
            if let route = completionPlan.importedRecipeRoute {
                openRoute(route)
            }
            return completionPlan
        } catch let error as APITransportError where error.isOffline {
            let offlinePlan = try CaptureImportViewModel(draft: draft, connectivity: .offline)
                .planSubmit(clientMutationID: clientMutationID, createdAt: timestamp())
            if let mutation = offlinePlan.offlineRetryMutation {
                try await queueCaptureImportRetryIfNeeded(mutation)
                recordCaptureImportRetryHandler(mutation)
            }
            return offlinePlan
        }
    }

    private func queueCaptureImportRetryIfNeeded(_ mutation: NativeQueuedMutation) async throws {
        guard pendingCaptureImportMutation?.clientMutationID != mutation.clientMutationID else {
            return
        }
        try await queueMutation(mutation)
    }

    private static func indexSpotlightIfAvailable(
        payload: SpotlightIndexPayload,
        isSignedIn: @escaping @Sendable (String) async -> Bool
    ) async {
#if canImport(CoreSpotlight)
        // Switched off by the server (NativeFeature.spotlightIndexing): the index keeps what it already holds.
        guard SpoonjoyKillSwitches.center.current.allows(.spotlightIndexing) else {
            return
        }
        await SpotlightMaintenanceQueue.shared.enqueueWrite(for: payload.accountID, isSignedIn: isSignedIn) {
            if #available(iOS 27.0, macOS 27.0, *) {
                let indexer = SpoonjoySpotlightIndexer()
                try? await indexer.replaceAll(payload.documents, scope: payload.scope)
                try? await indexer.replaceAllAppEntities(
                    recipes: payload.recipes.map(SpoonjoyRecipeEntity.init),
                    cookbooks: payload.cookbooks.map(SpoonjoyCookbookEntity.init),
                    shoppingLists: payload.shoppingLists.map(SpoonjoyShoppingListEntity.init),
                    shoppingItems: payload.shoppingItems.map(SpoonjoyShoppingItemEntity.init),
                    spoons: payload.spoons.map(SpoonjoySpoonEntity.init),
                    captureDrafts: payload.captureDrafts.map(SpoonjoyCaptureDraftEntity.init),
                    chefProfiles: payload.chefProfiles.map(SpoonjoyChefProfileEntity.init)
                )
                // "Cook <recipe> with Spoonjoy" names the recipes the query suggests; Siri learns new ones only when asked.
                SpoonjoyAppShortcuts.updateAppShortcutParameters()
            }
        }
#endif
    }

    private static func spotlightIdentityComponent(_ values: [String]) -> String {
        values.map { "\($0.count):\($0)" }.joined(separator: "")
    }

    private func timestamp() -> String {
        ISO8601DateFormatter().string(from: Date())
    }

    private static func safeIdentifier(_ value: String) -> String {
        value.map { character in
            character.isLetter || character.isNumber ? String(character) : "-"
        }.joined()
    }
}

#if os(iOS)
/// Selecting the Search tab focuses its field when the tab has no query yet. A Search tab holding a query (opened from a
/// link or Siri's Search Spoonjoy, or come back to) shows its results with the keyboard down, and a capture run that
/// asks for an unfocused search page (`SPOONJOY_SCREENSHOT_DISABLE_SEARCH_FOCUS`) does too: both keep the system
/// default.
private struct SearchTabActivation: ViewModifier {
    let focusesOnSelection: Bool

    // One modifier whose value changes, never an if/else: switching branches would rebuild the whole TabView, dropping
    // the keyboard and every tab's state.
    func body(content: Content) -> some View {
        content.tabViewSearchActivation(focusesOnSelection ? .searchTabSelection : .automatic)
    }
}

/// Hands the shell the way to close the Search tab's search while one is open. Goes inside the tab's stack, where SwiftUI
/// says whether its field is in use.
private struct TabSearchReporter: ViewModifier {
    @Binding var close: DismissSearchAction?
    @Environment(\.isSearching) private var isSearching
    @Environment(\.dismissSearch) private var dismissSearch

    func body(content: Content) -> some View {
        content.onChange(of: isSearching, initial: true) { _, isSearching in
            close = isSearching ? dismissSearch : nil
        }
    }
}
#endif

private struct SpotlightIndexPayload: Sendable {
    /// Whose entries these are; nil when the payload is empty and only takes things out.
    let accountID: String?
    let scope: SpotlightIndexScope
    let documents: [SpotlightIndexDocument]
    let recipes: [RecipeEntityDescriptor]
    let cookbooks: [CookbookEntityDescriptor]
    let shoppingLists: [ShoppingListEntityDescriptor]
    let shoppingItems: [ShoppingItemEntityDescriptor]
    let spoons: [SpoonEntityDescriptor]
    let captureDrafts: [CaptureDraftEntityDescriptor]
    let chefProfiles: [ChefProfileEntityDescriptor]

    static let empty = SpotlightIndexPayload(
        accountID: nil,
        scope: SpotlightIndexScope(accountID: "signed-out", environment: .production),
        documents: [],
        recipes: [],
        cookbooks: [],
        shoppingLists: [],
        shoppingItems: [],
        spoons: [],
        captureDrafts: [],
        chefProfiles: []
    )
}

#if canImport(AppIntents)
private extension View {
    func spoonjoyEntityActivity(_ entityIdentifier: EntityIdentifier?) -> some View {
        userActivity("app.spoonjoy.entity", isActive: entityIdentifier != nil) { activity in
            activity.appEntityIdentifier = entityIdentifier
        }
    }
}
#endif

private struct ActiveSearchSurfaceState: Equatable {
    let identity: String
    let viewModel: SearchSurfaceViewModel
}

private struct LiveSearchRequestMarker: Equatable {
    let identity: String
    let routeIdentifier: String
}

private struct ShellPlaceholderView: View {
    let title: String
    let systemImage: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: systemImage)
                .font(.title)
            Text(detail)
                .foregroundStyle(KitchenTableTheme.ink2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding()
    }
}

/// A short capsule over the page saying whether a recipe reached the shopping list.
private struct RecipeListAddNoticeView: View {
    let notice: RecipeListAddNotice

    var body: some View {
        Label(notice.message, systemImage: notice.isFailure ? "exclamationmark.triangle" : "checkmark.circle")
            .font(KitchenTableTheme.uiLabel)
            .foregroundStyle(notice.isFailure ? KitchenTableTheme.tomato : KitchenTableTheme.ink)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(minHeight: KitchenTableTheme.minimumTouchTarget)
            .background(KitchenTableTheme.raised, in: Capsule(style: .continuous))
            .overlay {
                Capsule(style: .continuous).strokeBorder(KitchenTableTheme.hairline, lineWidth: 1)
            }
            .shadow(color: KitchenTableTheme.photoCharcoal.opacity(0.12), radius: 12, y: 4)
            .accessibilityIdentifier("shell.listAddNotice")
    }
}

/// Gives a tab's scrolling pages room at the foot to scroll clear of the tab bar's floating accessory where the system
/// leaves it out of the safe area, as on the closed iPhone Duo, whose tabs stand in a rail at the side. Where the tab bar
/// runs along the bottom the safe area already ends above the accessory, so this adds nothing.
struct ClearsBottomAccessory: ViewModifier {
    let accessory: CGRect?
    @State private var visibleBottom: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .contentMargins(.bottom, overlap, for: .scrollContent)
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.frame(in: .global).maxY - proxy.safeAreaInsets.bottom
            } action: { bottom in
                visibleBottom = bottom
            }
    }

    private var overlap: CGFloat {
        guard let accessory, accessory.height > 0 else {
            return 0
        }
        return max(0, visibleBottom - accessory.minY + 12)
    }
}

#if os(iOS)
/// The tab bar's Cooking now switcher. Turning the accessory off per page needs iOS 26.1; the release archive targets
/// iOS 26.0, where the switcher is left off and the Kitchen strip still resumes every recipe.
private struct CookingNowTabAccessory<Accessory: View>: ViewModifier {
    let isEnabled: Bool
    @ViewBuilder let accessory: () -> Accessory

    func body(content: Content) -> some View {
        if #available(iOS 26.1, *) {
            content.tabViewBottomAccessory(isEnabled: isEnabled, content: accessory)
        } else {
            content
        }
    }
}
#endif

extension EnvironmentValues {
    /// The shopping list has changes it couldn't save, waiting on its Retry.
    @Entry var hasUnsavedShoppingChanges = false
}

#if os(iOS)
/// Where each recipe's Cook button sits on screen, so cook mode can grow out of it, and which button to hide while
/// cook mode stands in for it.
@Observable
final class CookLaunchSources {
    var frames: [String: CGRect] = [:]
    var hiddenRecipeID: String?
    /// How far cook mode is open: 0 is its button, 1 the whole screen.
    var progress: CGFloat = 0
    /// How far, in time, the button's ink has turned to the page's paper, and the page's words come in on it, on an
    /// open; 1 otherwise. A spring leaves the button so fast that a turn tied to progress alone would be over in a frame.
    var paper: CGFloat = 1
    var words: CGFloat = 1
    /// True from the start of a close until the card has gone; a second close meanwhile does nothing, and a drag that
    /// catches the card calls the close off.
    var closing = false
    /// Counts closes, so a close that finishes after cook mode was reopened or replaced changes nothing.
    @ObservationIgnored var closeToken = 0
}

extension EnvironmentValues {
    @Entry var cookLaunchSources: CookLaunchSources?
}

extension View {
    /// Marks this control as where the recipe's cook mode grows from and shrinks back into.
    func cookLaunchSource(recipeID: String) -> some View {
        modifier(CookLaunchSourceMarker(recipeID: recipeID))
    }
}

private struct CookLaunchSourceMarker: ViewModifier {
    @Environment(\.cookLaunchSources) private var sources
    @State private var lastFrame: CGRect?
    let recipeID: String

    func body(content: Content) -> some View {
        content
            // Cook mode is the button for as long as it is open: one object, never the button and its page at once.
            .opacity(sources?.hiddenRecipeID == recipeID ? 0 : 1)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                lastFrame = frame
                sources?.frames[recipeID] = frame
            }
            .onDisappear {
                // The same recipe can be open in another tab; leave its button's frame alone.
                if sources?.frames[recipeID] == lastFrame {
                    sources?.frames[recipeID] = nil
                }
            }
    }
}

/// Cook mode on the phone, while it is open or closing.
struct CookSheet {
    let route: AppRoute
    let recipeID: String?
    /// Where it grows from when the recipe's Cook button is not on screen, in global coordinates; nil for a pill just
    /// above the tab bar.
    let fallbackSource: CGRect?
}

/// Cook mode laid over the tabs. It reads how far open it is and where its button is from `sources`, so only this
/// layer, not the whole shell, updates as it moves; the button's frame is read live, so it lands wherever the button
/// is now.
private struct CookSheetLayer<Content: View>: View {
    let sheet: CookSheet
    let sources: CookLaunchSources
    let reduceMotion: Bool
    let onDrag: (CGFloat) -> Void
    let onDragEnd: (CGFloat, CGFloat) -> Void
    @ViewBuilder let content: () -> Content

    var body: some View {
        content()
            .modifier(CookSheetMorph(
                progress: sources.progress,
                paper: sources.paper,
                words: sources.words,
                source: sheet.recipeID.flatMap { sources.frames[$0] } ?? sheet.fallbackSource,
                reduceMotion: reduceMotion,
                onDrag: onDrag,
                onDragEnd: onDragEnd
            ))
    }
}

/// Grows cook mode out of its source and back. At 0 it is the Cook button (an ink capsule with its label); at 1 it is
/// the whole screen. In between it is one card: the capsule's ink and label give way to the cook page as it grows,
/// and the page rides the card's top edge at the card's scale. Under Reduce Motion it only crossfades.
struct CookSheetMorph: ViewModifier, Animatable {
    nonisolated var progress: CGFloat
    /// Not animated with the card: SwiftUI fades the paper and the words to these on their own clock.
    let paper: CGFloat
    let words: CGFloat
    let source: CGRect?
    let reduceMotion: Bool
    let onDrag: (CGFloat) -> Void
    let onDragEnd: (CGFloat, CGFloat) -> Void

    /// How far open cook mode was when the finger caught it; nil when no drag is under way.
    @State private var caughtAt: CGFloat?
    /// How far open it is on screen this frame, for the pan to read when a finger comes down.
    @State private var onScreen = OnScreenProgress()

    /// Animated in hundredths: a spring stops once it is within a small fixed distance of its target, and measured in
    /// whole screens that distance left the card a few points short of full size, so it covered them in one frame.
    nonisolated var animatableData: CGFloat {
        get { progress * 100 }
        set { progress = newValue / 100 }
    }

    /// Matches the display's own corners closely enough that the card meets them as it lands.
    private static let screenCornerRadius: CGFloat = 55
    /// Drags that start this far from the top, the bottom of cook mode's own bar with a little room, shrink it; lower
    /// down they belong to the page. The bar ends at 116 pt on a 6.3-inch iPhone; at 104 a pull on its lower edge did
    /// nothing (Ouro Feel's walk, 2026-11-07).
    private static let dragBand: CGFloat = 120

    func body(content: Content) -> some View {
        GeometryReader { window in
            // The page is laid out once, at full screen with the screen's own insets, and only drawn smaller. Left to
            // itself it would take its insets from where the card is on screen, which UIKit catches up with only
            // after the card has landed, so its bars and bottom panel would jump into place a beat later.
            let insets = window.safeAreaInsets
            GeometryReader { proxy in
                card(content.safeAreaPadding(insets).ignoresSafeArea(), proxy: proxy)
            }
            .ignoresSafeArea()
        }
    }

    @ViewBuilder private func card(_ content: some View, proxy: GeometryProxy) -> some View {
        let screen = CGRect(origin: .zero, size: proxy.size)
        let origin = proxy.frame(in: .global).origin
        let _ = onScreen.value = min(max(progress, 0), 1)
        ZStack(alignment: .topLeading) {
            // While cook mode is on screen, coming or going, the page under it takes no taps. Within a point of its
            // button it lets them through, so a close does not hold the tab bar and the button through the spring's last
            // invisible settling.
            Color.clear
                .contentShape(Rectangle())
                .allowsHitTesting(progress >= 0.005)
                .accessibilityHidden(true)
            if reduceMotion {
                content
                    .frame(width: screen.width, height: screen.height)
                    .opacity(Double(min(max(progress, 0), 1)))
                    .allowsHitTesting(progress >= 0.999)
            } else {
                morph(content, in: screen, origin: origin)
            }
        }
        .background(dismissDrag(in: screen, origin: origin))
    }

    @ViewBuilder private func morph(_ content: some View, in screen: CGRect, origin: CGPoint) -> some View {
        let p = min(max(progress, 0), 1)
        let start = startRect(in: screen, origin: origin)
        let card = cardRect(in: screen, origin: origin)
        let scale = card.width / screen.width
        // Capsule corners as the button, about the display's own corners on the way, and square as it settles, eased
        // rather than switched so the edge never changes in a single frame.
        let radius = min(start.height / 2 + (Self.screenCornerRadius - start.height / 2) * p, card.height / 2)
            * (1 - Self.ease(p, from: 0.9, to: 1))
        // The button, ink and label, lies under the page's paper, and the page's words lie on the paper. While the
        // card is about button-sized the ink turns to paper and then the words come in, or go and then the paper
        // turns back to ink, so no words ever sit half-lit on a grey card. Opening, each also takes its own short
        // time, as the spring is through that size in a frame.
        let sheet = Self.ease(p, from: 0.03, to: 0.09)
        let lettering = Self.ease(p, from: 0.07, to: 0.14)
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)

        ZStack(alignment: .topLeading) {
            // The page underneath recedes as cook mode rises over it.
            Color.black
                .opacity(0.3 * Double(p))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            ZStack(alignment: .top) {
                KitchenTableTheme.ink
                    .allowsHitTesting(false)
                // Gone once the page is open: nobody sees it behind the page, but Ouro Feel found it there, under the clock.
                if p < 0.999 {
                    Label("Cook", systemImage: "play.fill")
                        .font(.headline)
                        .foregroundStyle(KitchenTableTheme.onInk)
                        .frame(width: start.width, height: start.height)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                        .transition(.identity)
                }
                KitchenTableTheme.page
                    .opacity(sheet)
                    .opacity(paper)
                    .allowsHitTesting(false)
                content
                    .frame(width: screen.width, height: screen.height)
                    .scaleEffect(scale, anchor: .topLeading)
                    .frame(width: card.width, height: card.height, alignment: .topLeading)
                    .opacity(lettering)
                    .opacity(words)
                    // Its controls answer only once it has landed: UIKit's hit areas do not follow the scaling.
                    .allowsHitTesting(p >= 0.999)
            }
            .frame(width: card.width, height: card.height, alignment: .top)
            .clipShape(shape)
            // A soft lift while it travels, gone once it rests as the button or the screen. It is cast by a plain
            // shape behind the card: a shadow on the card itself would render the whole cook page off screen on every
            // frame of the flight.
            .background {
                // The action fill while the card is the button and paper once it is the page, so no other colour shows at its edge.
                shape
                    .fill(KitchenTableTheme.action)
                    .overlay(shape.fill(KitchenTableTheme.page).opacity(sheet).opacity(paper))
                    .shadow(color: .black.opacity(0.22 * Double(4 * p * (1 - p))), radius: 24, y: 8)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .offset(x: card.minX, y: card.minY)
        }
    }

    /// Where the card is at the current progress. It widens with the spring but gains height a little behind it, and
    /// grows up from the button's bottom edge, so on the way down it is pill-shaped before it is pill-sized and lands
    /// as the button, not a box.
    private func cardRect(in screen: CGRect, origin: CGPoint, at shown: CGFloat? = nil) -> CGRect {
        let p = min(max(shown ?? progress, 0), 1)
        let start = startRect(in: screen, origin: origin)
        let width = start.width + (screen.width - start.width) * p
        let height = start.height + (screen.height - start.height) * pow(p, 1.6)
        let bottom = start.maxY + (screen.maxY - start.maxY) * p
        return CGRect(x: start.midX + (screen.midX - start.midX) * p - width / 2, y: bottom - height, width: width, height: height)
    }

    /// The source in this view's coordinates, or a pill just above the tab bar when there is none.
    private func startRect(in screen: CGRect, origin: CGPoint) -> CGRect {
        if let source, source.width > 0, source.height > 0 {
            return source.offsetBy(dx: -origin.x, dy: -origin.y)
        }
        let width = min(screen.width - 64, 280)
        return CGRect(x: (screen.width - width) / 2, y: screen.height - 140, width: width, height: 46)
    }

    /// A pull down on the card's top shrinks it under the finger, from wherever it is, even mid-flight. It is a UIKit
    /// pan on the window, because the cook page's navigation bar and scroll view would keep the touches from a
    /// SwiftUI gesture here.
    private func dismissDrag(in screen: CGRect, origin: CGPoint) -> some View {
        CookSheetPan(
            shouldBegin: { point, scrolledDown in
                // Settled, only its top catches a pull, so the page below keeps its own scrolling; on the move, it
                // can be caught anywhere, as Music's player can.
                let shown = onScreen.value
                let card = cardRect(in: screen, origin: origin, at: shown)
                let y = point.y - origin.y
                // Settled, a pull on a list that is scrolled down scrolls it back up instead, as in Music.
                if shown >= 0.999, scrolledDown { return false }
                let band = shown < 0.999 ? card.height : max(Self.dragBand * card.width / screen.width, 44)
                return y >= card.minY - 8 && y <= card.minY + band
            },
            began: {
                caughtAt = onScreen.value
            },
            changed: { translation in
                guard let caughtAt else { return }
                onDrag(caughtAt - max(translation, 0) / screen.height)
            },
            ended: { translation, velocity in
                guard let caught = caughtAt else { return }
                caughtAt = nil
                // Where a flick would carry it, as a scroll view projects its deceleration.
                let predicted = translation + velocity * 0.2
                onDragEnd(caught - max(translation, 0) / screen.height, caught - max(predicted, 0) / screen.height)
            },
            cancelled: {
                // A drag the system takes away settles open rather than leave the card part-way.
                guard caughtAt != nil else { return }
                caughtAt = nil
                onDragEnd(1, 1)
            }
        )
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }

    /// 0 before `from`, 1 after `to`, eased between.
    static func ease(_ value: CGFloat, from: CGFloat, to: CGFloat) -> Double {
        let t = min(max((value - from) / (to - from), 0), 1)
        return Double(t * t * (3 - 2 * t))
    }
}

/// The progress cook mode is drawn at, written each frame and read outside rendering.
private final class OnScreenProgress {
    var value: CGFloat = 0
}

/// A downward pan anywhere on the window that `shouldBegin` accepts, reported in points along the screen's height.
private struct CookSheetPan: UIViewRepresentable {
    /// Where the finger came down, and whether it came down on a scroll view that is scrolled away from its top.
    let shouldBegin: (CGPoint, Bool) -> Bool
    let began: () -> Void
    let changed: (CGFloat) -> Void
    let ended: (CGFloat, CGFloat) -> Void
    let cancelled: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeUIView(context: Context) -> PanHost {
        let view = PanHost()
        view.coordinator = context.coordinator
        context.coordinator.pan.delegate = context.coordinator
        context.coordinator.pan.addTarget(context.coordinator, action: #selector(Coordinator.handle(_:)))
        context.coordinator.update(self)
        return view
    }

    func updateUIView(_ view: PanHost, context: Context) {
        context.coordinator.update(self)
    }

    static func dismantleUIView(_ view: PanHost, coordinator: Coordinator) {
        coordinator.pan.view?.removeGestureRecognizer(coordinator.pan)
    }

    final class PanHost: UIView {
        weak var coordinator: Coordinator?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            guard let coordinator else { return }
            coordinator.pan.view?.removeGestureRecognizer(coordinator.pan)
            window?.addGestureRecognizer(coordinator.pan)
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        let pan = UIPanGestureRecognizer()
        private var handlers: CookSheetPan?

        func update(_ pan: CookSheetPan) {
            handlers = pan
        }

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let handlers, let view = recognizer.view else { return false }
            let velocity = pan.velocity(in: view)
            // Where the finger came down, not where it has got to by the time the pan is recognised.
            let location = pan.location(in: view), moved = pan.translation(in: view)
            let start = CGPoint(x: location.x - moved.x, y: location.y - moved.y)
            guard velocity.y > abs(velocity.x) else { return false }
            return handlers.shouldBegin(start, Self.scrolledDown(view.hitTest(start, with: nil)))
        }

        /// The page's own scrolling and bars wait for this pan to fail, which it does at once unless the finger starts
        /// on the card's top and moves down; otherwise the page's scroll view would take the pull first.
        func gestureRecognizer(
            _ recognizer: UIGestureRecognizer,
            shouldBeRequiredToFailBy other: UIGestureRecognizer
        ) -> Bool {
            guard let window = recognizer.view, let view = other.view else { return false }
            // Only the page's own pans: a sheet or popover presented over cook mode keeps its pull to itself.
            let page = (window as? UIWindow)?.rootViewController?.view ?? window
            return other is UIPanGestureRecognizer && view.isDescendant(of: page)
        }

        private static func scrolledDown(_ view: UIView?) -> Bool {
            var view = view
            while let current = view {
                if let scroll = current as? UIScrollView, scroll.contentSize.height > scroll.bounds.height {
                    return scroll.contentOffset.y > -scroll.adjustedContentInset.top + 1
                }
                view = current.superview
            }
            return false
        }

        @objc func handle(_ recognizer: UIPanGestureRecognizer) {
            guard let handlers, let view = recognizer.view else { return }
            let translation = recognizer.translation(in: view).y
            switch recognizer.state {
            case .began:
                handlers.began()
                handlers.changed(translation)
            case .changed:
                handlers.changed(translation)
            case .ended:
                handlers.ended(translation, recognizer.velocity(in: view).y)
            case .cancelled, .failed:
                handlers.cancelled()
            default:
                break
            }
        }
    }
}
#endif

/// Makes a page that's pushed, and reads nothing itself: a pushed page that has an `@Environment` or an `@OuroKeptState` of
/// its own can freeze the app as it opens (ourostack/ouro-ui-apple#682). Ouro UI's `OuroPushedPage`, new in 1.26.0, does the same.
struct PushedPage<Page: View>: View {
    @ViewBuilder var page: () -> Page

    var body: some View { page() }
}
