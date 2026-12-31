import OuroHX
import SpoonjoyCore
import SwiftUI

#if canImport(CoreSpotlight)
import CoreSpotlight
#endif

#if canImport(Network)
import Network
#endif

#if os(iOS)
import UIKit
#endif

struct SpoonjoyRootView: View {
    @State private var navigation = AppNavigationState()
    @State private var search = SearchState()
    /// The shared list this window's Shopping shows, or nil for the cook's own. A new window starts on the one chosen last.
    @State private var chosenSharedList = UserDefaults.standard.string(forKey: Self.chosenSharedListKey).flatMap(SharedShoppingList.ID.init(rawValue:))
    private static let chosenSharedListKey = "shopping.sharedList"
    @State private var hasAppliedRestoredRoute = false
    @State private var showsReauthSheet = false
    @StateObject private var liveStore: NativeLiveAppStore
    @State private var moderation: ModerationController
    /// What the chef is part-way through; one list for every window.
    @State private var cookingNow: CookingNowCenter
    /// What someone with no account read and cooks on this device, and the pages they have open over the sign-in screen.
    @State private var guest: GuestRecipeStore
    @State private var guestPages = GuestPages()
    /// This window has shown an account, so once nobody is signed in it opens on the sign-in screen, not on a page.
    @State private var hasShownAccount = false
    /// They signed in here and the first sync failed: the page they are on is saved once a later one finds the account.
    @State private var pageAfterSignIn = PageAfterSignIn()
    /// Holds the page this window opened until the system names the window, as for the link that launched the app.
    @State private var pageRecorder = OpenedPageRecorder()
#if os(iOS)
    /// The system's name for this window, which outlives the app being killed; nil until the window is up.
    @State private var sceneID: String?
    @Environment(\.openWindow) private var openWindow
    @Environment(\.supportsMultipleWindows) private var supportsMultipleWindows
#endif

    @Environment(\.openURL) private var openURL

    private let router: DeepLinkRouter
    /// The page this window was opened for with "Open in New Window"; nil for a window the chef opened from Home.
    private let windowValue: WindowRoute?

    init(
        router: DeepLinkRouter = .spoonjoy,
        liveStore: NativeLiveAppStore = NativeLiveAppStore(dependencies: Self.defaultDependencies()),
        cookingNow: CookingNowCenter = CookingNowCenter(),
        windowValue: WindowRoute? = nil
    ) {
        self.router = router
        self.windowValue = windowValue
        _liveStore = StateObject(wrappedValue: liveStore)
        _cookingNow = State(initialValue: cookingNow)
        _guest = State(initialValue: GuestRecipeStore.onThisDevice(server: liveStore.bootstrapState.contentState.configuration.baseURL))
        _moderation = State(initialValue: ModerationController(
            store: ChefModerationLedgerStore(directoryURL: NativeAppStateLocation.defaultFileURL().deletingLastPathComponent()),
            send: { [weak liveStore] request, responseHandling in
                try await liveStore?.executeSettingsActionRequest(request, responseHandling: responseHandling)
            }
        ))
#if DEBUG
        if Self.shoppingUITestFixtureEnabled {
            _navigation = State(initialValue: AppNavigationState(route: .shoppingList))
        }
#endif
    }

#if DEBUG
    private static var shoppingUITestFixtureEnabled: Bool {
        truthy("SPOONJOY_SHOPPING_UI_TEST_FIXTURE", in: ProcessInfo.processInfo.environment)
    }

    private static var shoppingUITestState: ShoppingListState? {
        guard let encoded = ProcessInfo.processInfo.environment["SPOONJOY_SHOPPING_UI_TEST_STATE"] else {
            return nil
        }
        return try? JSONDecoder().decode(ShoppingListState.self, from: Data(encoded.utf8))
    }

    private static func shoppingUITestNavigationNoOp() {}

    @State private var shoppingUITestFeedback: ShoppingMutationFeedback?

    /// What the list is told when the server never answers.
    private static let unconfirmedShoppingUITestChange = ShoppingMutationFeedback(
        identity: ShoppingSurfaceMutationIdentity(kind: .setItemChecked, clientMutationID: "ui-test-unconfirmed", itemID: "item_lemons"),
        state: .recovering,
        title: "Spoonjoy tried to move lemons to Basket",
        message: "There's no answer yet, so it may not be saved. Retry to check.",
        retryIntent: .reconcileOnly(nil)
    )

    /// What the list is told when a change can't be saved on the device.
    private static let unsavedShoppingUITestChange = ShoppingMutationFeedback(
        identity: nil,
        state: .failed,
        title: "Couldn't save your shopping changes",
        message: "They're on this list but not saved yet. Retry before you close Spoonjoy.",
        retryIntent: .persistAlreadyAppliedBatch(["ui-test-unsaved"])
    )

    private var shoppingUITestFixture: some View {
        Group {
            if Self.truthy("SPOONJOY_SHOPPING_UI_TEST_PLATFORM", in: ProcessInfo.processInfo.environment),
               let shoppingList = Self.shoppingUITestState {
                // PlatformNavigationView runs its own foreground sync trigger as soon as it appears; a hermetic
                // coordinator keeps that a no-op instead of reaching the real sync backend (see the .task guard
                // above and CI run 36349596485).
                platformNavigation(
                    contentState: .debugShoppingFixture(shoppingList),
                    syncTriggerCoordinator: Self.hermeticShoppingUITestSyncTriggerCoordinator()
                )
            } else {
                NavigationStack {
                    ShoppingListView(
                        viewModel: ShoppingSurfaceViewModel(
                            shoppingList: Self.shoppingUITestState,
                            queuedMutations: [],
                            conflicts: [],
                            connectivity: Self.truthy("SPOONJOY_SHOPPING_UI_TEST_OFFLINE", in: ProcessInfo.processInfo.environment) ? .offline : .online,
                            now: { "2026-08-21T20:00:00.000Z" }
                        ),
                        actionDidPlan: { _ in
                            switch ProcessInfo.processInfo.environment["SPOONJOY_SHOPPING_UI_TEST_OUTCOME"] {
                            case "queued": return .queuedForSync
                            case "recovering":
                                shoppingUITestFeedback = Self.unconfirmedShoppingUITestChange
                                return .recovering
                            case "unsaved":
                                shoppingUITestFeedback = Self.unsavedShoppingUITestChange
                                throw ShoppingMutationCoordinatorError.unsaved
                            case "failed": throw ShoppingUITestError.forcedFailure
                            default: return .synced
                            }
                        },
                        shoppingMutationFeedback: shoppingUITestFeedback,
                        retryShoppingMutationRecovery: {
                            shoppingUITestFeedback = nil
                            return .synced
                        },
                        hasRecipes: !Self.truthy("SPOONJOY_SHOPPING_UI_TEST_NO_RECIPES", in: ProcessInfo.processInfo.environment),
                        pickRecipe: Self.shoppingUITestNavigationNoOp,
                        pickedRecipe: .constant(nil),
                        createRecipe: Self.shoppingUITestNavigationNoOp,
                        onDismissOfflineIndicator: Self.shoppingUITestNavigationNoOp
                    )
                    .navigationTitle("Shopping")
                }
            }
        }
        .accessibilityIdentifier("shopping.ui-test.root")
    }

    private enum ShoppingUITestError: Error {
        case forcedFailure
    }

    private static func hermeticShoppingUITestSyncTriggerCoordinator() -> NativeSyncTriggerCoordinator {
        NativeSyncTriggerCoordinator(
            runner: HermeticShoppingUITestSyncRunner(),
            configuration: .spoonjoyProduction
        )
    }
#endif

    @ViewBuilder
    var body: some View {
        Group {
#if DEBUG
            if let fixture = LayoutAuditFixture.requested {
                LayoutAuditFixtureView(fixture: fixture)
            } else if Self.shoppingUITestFixtureEnabled {
                shoppingUITestFixture
            } else {
                rootContent
            }
#else
            rootContent
#endif
        }
#if DEBUG
            .overlay(alignment: .top) { journeySyncLog }
#endif
            .environment(\.moderation, moderation)
            // Ouro UI's components draw in Spoonjoy's own Cookbook theme: brass, tomato and paper instead of Pearl's blue.
            .ouroTheme(.cookbook)
            // A solid primary button, the screen's main action, is charcoal by day and amber at night, as on web.
            .environment(\.ouroAction, KitchenTableTheme.ouroAction)
            .onChange(of: liveStore.bootstrapState.whoIsHere, initial: true) { _, here in
                moderation.useAccount(liveStore.bootstrapState.contentState.trustedAccountID)
                // Step timers are the signed-in account's, or a guest's: another account on this device neither sees nor
                // stops them.
                CookModeSessionCenter.shared.setOwner(here.timerOwner)
                // The next person to sign in here starts on their own shopping list.
                if here.isGuest {
                    chosenSharedList = nil
                    UserDefaults.standard.removeObject(forKey: Self.chosenSharedListKey)
                }
                guest.follow(
                    liveStore.bootstrapState,
                    timers: CookModeSessionCenter.shared.stepTimers,
                    clock: CookModeSessionCenter.shared.timerClock,
                    updateClock: CookModeSessionCenter.shared.updateTimerClock,
                    cancelAlarm: CookModeSessionCenter.alarms.cancel
                )
                followAccountOnGuestPages()
            }
            .onChange(of: chosenSharedList) { _, chosen in
                UserDefaults.standard.set(chosen?.rawValue, forKey: Self.chosenSharedListKey)
            }
            .onChange(of: guestPages) { old, pages in
                guard liveStore.bootstrapState.isGuest, pages.route != old.route else {
                    return
                }
                if let route = pages.route { guest.showing(route) } else { guest.closed(old.route) }
                navigation.navigate(to: pages.shellRoute(replacing: old, on: navigation.route))
            }
            .task {
#if DEBUG
                // The shopping UI test fixture supplies its own fabricated content state and must stay
                // hermetic: bootstrapping the live store here would restore an auth session and, once
                // rendered through platformNavigation, reach the real sync backend (evidence: CI run
                // 36349596485 logged native_sync_bootstrap_started while the fixture was on screen).
                guard !Self.shoppingUITestFixtureEnabled, LayoutAuditFixture.requested == nil else { return }
#endif
                await liveStore.bootstrap()
                applyRestoredRouteIfNeeded()
#if DEBUG
                // The Duo tour opens a link at launch: `simctl openurl` stops at the "Open in Spoonjoy?" prompt.
                if let rawURL = ProcessInfo.processInfo.environment["SPOONJOY_LAUNCH_URL"],
                   let url = URL(string: rawURL) {
                    applyURL(url)
                }
#endif
                // The shell is up, so this is off the launch path: crash and hang reports waiting from an earlier
                // launch go out now, with the token the store just restored.
                Task { await SpoonjoyDiagnosticsReporter.shared.attach(liveStore) }
                await reportLaunchCompletedWhenSettled()
            }
            .task {
#if DEBUG
                guard !Self.shoppingUITestFixtureEnabled, LayoutAuditFixture.requested == nil else { return }
#endif
                await syncWhenNetworkRecovers()
            }
            .onChange(of: navigation.route) { _, route in
                rememberWindowPage(route)
            }
            .onChange(of: liveStore.restoredRoute) { _, _ in
                applyRestoredRouteIfNeeded()
            }
            .onChange(of: CookingNowInputs(liveStore.bootstrapState.contentState), initial: true) {
                cookingNow.update(contentState: liveStore.bootstrapState.contentState)
            }
            .onReceive(CookModeSessionCenter.shared.$timerClock) { timerClock in
                cookingNow.update(timerClock: timerClock)
            }
            .environment(cookingNow)
#if os(iOS)
            .readingSceneIdentifier($sceneID)
            .onChange(of: sceneID) { _, sceneID in
                if let sceneID {
                    saveWindowPage(pageRecorder.sceneIdentified(sceneID))
                }
                applyRestoredRouteIfNeeded()
            }
            .environment(\.openInNewWindow, openInNewWindowAction)
#endif
            .onOpenURL { url in
                applyURL(url)
            }
#if os(macOS)
            // The app menu's Settings… item (⌘,) opens the same Settings screen as the sidebar.
            .onReceive(NotificationCenter.default.publisher(for: .spoonjoyOpenSettings)) { _ in
                navigation.navigate(to: .settings)
            }
#endif
            .onContinueUserActivity(NSUserActivityTypeBrowsingWeb) { userActivity in
                if let url = userActivity.webpageURL {
                    applyURL(url)
                }
            }
#if canImport(CoreSpotlight)
            .onContinueUserActivity(CSSearchableItemActionType) { userActivity in
                if let uniqueIdentifier = userActivity.userInfo?[CSSearchableItemActivityIdentifier] as? String {
                    applySpotlightIdentifier(uniqueIdentifier)
                }
            }
#endif
    }

#if DEBUG
    /// Journey runs only: a one-pixel element that carries the recent sync requests and the server's answers, so a
    /// failed journey can say which request was turned down. Reading `bootstrapState` re-renders it after each sync.
    @ViewBuilder private var journeySyncLog: some View {
        if NativeSyncDiagnostics.isRequested(environment: ProcessInfo.processInfo.environment) {
            let _ = NativeSyncDiagnostics.shared.enable()
            let _ = liveStore.bootstrapState
            Color.clear
                .frame(width: 1, height: 1)
                .accessibilityElement()
                .accessibilityIdentifier("journey.syncLog")
                .accessibilityValue(NativeSyncDiagnostics.shared.summary)
                .allowsHitTesting(false)
            Color.clear
                .frame(width: 1, height: 1)
                .accessibilityElement()
                .accessibilityIdentifier("journey.cookingNow")
                .accessibilityValue(cookingNow.journeySummary)
                .allowsHitTesting(false)
#if os(iOS)
            // Which recipe this window shows and under what name, so a journey can tell two windows apart.
            Color.clear
                .frame(width: 1, height: 1)
                .accessibilityElement()
                .accessibilityIdentifier("journey.window")
                .accessibilityValue("\(sceneID ?? "unnamed") \(navigation.route.stateIdentifier)")
                .allowsHitTesting(false)
#endif
        }
        // The self-hosted server journey only: counts and yes-or-no answers about the kitchen sync's reads.
        if NativeSyncReadDiagnostics.isRequested(environment: ProcessInfo.processInfo.environment) {
            let _ = NativeSyncReadDiagnostics.shared.enable()
            let _ = liveStore.bootstrapState
            Color.clear
                .frame(width: 1, height: 1)
                .accessibilityElement()
                .accessibilityIdentifier("journey.syncReads")
                .accessibilityValue(NativeSyncReadDiagnostics.shared.summary)
                .allowsHitTesting(false)
        }
    }
#endif

    /// `launch_completed`, once per process, after the shell has stayed up for `NativeLaunchSettlement.settleDelay`.
    /// Launch safe mode (spoonjoy-apple#365) can count a launch as finished from the same `NativeLaunchSettlement`.
    private func reportLaunchCompletedWhenSettled() async {
        try? await Task.sleep(for: NativeLaunchSettlement.settleDelay)
        guard !Task.isCancelled, NativeLaunchSettlement.process.markSettled() else { return }
        await liveStore.reportLaunchCompleted()
    }

    /// The sign-in banner and sheet sit at the root, so they work in every state that shows the saved kitchen
    /// (offline, queued work, a conflict, a failed sync), not only one of them.
    @ViewBuilder private var rootContent: some View {
        bootstrapContent
            .safeAreaInset(edge: .top, spacing: 0) {
                VStack(spacing: 0) {
                    sessionExpiredBanner(contentState: liveStore.bootstrapState.contentState)
                    unsentChangesNotice(contentState: liveStore.bootstrapState.contentState)
                    // Each draws nothing unless a timer of its recipe's is running.
                    if liveStore.bootstrapState.isFindingAccount {
                        ForEach(guest.recipes, id: \.id) {
                            RecipePageTimerTray(recipe: $0) { liveStore.bootstrapState.timerOwner }
                        }
                    }
                }
            }
            .sheet(isPresented: $showsReauthSheet) {
                reauthSheet
            }
    }

    /// Every state with a kitchen to show goes through the one `platformNavigation` call below, so a sync that moves
    /// the app between those states updates the shell in place instead of rebuilding it.
    @ViewBuilder private var bootstrapContent: some View {
        let bootstrapState = liveStore.bootstrapState
        let contentState = bootstrapState.contentState
        let presentation = bootstrapState.shellPresentation(isShowingSettings: navigation.route == .settings)
        if presentation == .kitchen {
            platformNavigation(contentState: contentState)
        } else {
            switch presentation {
            case .signedOut:
                signedOutContent(contentState: contentState)
            case .kitchen:
                // Handled above; listed so the switch stays exhaustive without hiding a kitchen state here.
                EmptyView()
            case .restoring:
                restoringCacheView(contentState: contentState)
            case .settingsAfterSyncFailure(let message):
                settingsContent(contentState: contentState, syncFailureMessage: message)
            case .syncFailed(let message):
                syncFailedView(contentState: contentState, message: message)
            }
        }
    }

    /// Shown over the saved kitchen when the server refused the stored session for good. The saved kitchen
    /// stays readable; this is the one place the chef is told why syncing stopped and offered a way back.
    @ViewBuilder private func sessionExpiredBanner(contentState: NativeShellContentState) -> some View {
        if contentState.isSessionExpired, !isShowingSignedOutScreen {
            HStack(spacing: 12) {
                Text("You're signed out. Sign in to sync your kitchen.")
                    .font(KitchenTableTheme.bodyNote)
                    .foregroundStyle(KitchenTableTheme.ink)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("Sign In") {
                    showsReauthSheet = true
                }
                .buttonStyle(.ouro(.solid, fullWidth: true))
                .accessibilityIdentifier("session.signIn")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(KitchenTableTheme.page)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("session.signedOutBanner")
        }
    }

    /// The file of changes that hadn't synced was damaged. Nothing can bring them back here, so this only says so.
    @ViewBuilder private func unsentChangesNotice(contentState: NativeShellContentState) -> some View {
        if contentState.unsentChangesMayBeMissing {
            HStack(spacing: 12) {
                Text(NativeShellContentState.unsentChangesNotice)
                    .font(KitchenTableTheme.bodyNote)
                    .foregroundStyle(KitchenTableTheme.ink)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("OK") {
                    Task { await liveStore.dismissUnsentChangesNotice() }
                }
                .buttonStyle(.ouro(.outline, tone: .secondary))
                .accessibilityIdentifier("unsentChanges.ok")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(KitchenTableTheme.page)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("unsentChanges.notice")
        }
    }

    private var isShowingSignedOutScreen: Bool {
        if case .signedOut = liveStore.bootstrapState {
            return true
        }
        return false
    }

    private var reauthSheet: some View {
        SignedOutSetupView(
            authRepository: liveStore.authSessionRepository,
            pendingRoute: navigation.route,
            openSettings: {
                showsReauthSheet = false
                navigation.navigate(to: .settings)
            },
            appleSignInTelemetry: Self.defaultAppleSignInTelemetryClient(),
            onSignedIn: {
                showsReauthSheet = false
                await liveStore.bootstrap()
                applyRestoredRouteIfNeeded()
            },
            beforeServerChange: { await liveStore.keepWaitingShoppingChanges() },
            onDisconnect: { await liveStore.forgetHouseholds() }
        )
    }

    @ViewBuilder private func signedOutContent(contentState: NativeShellContentState) -> some View {
        if navigation.route == .settings {
            settingsContent(contentState: contentState)
        } else if liveStore.bootstrapState.isGuest {
            GuestPagesView(pages: $guestPages, store: guest, server: contentState.configuration.baseURL) { isHome in
                signedOutSetup(continueCooking: isHome ? guestCookToContinue : nil)
            }
        } else {
            signedOutSetup()
        }
    }

    private func signedOutSetup(continueCooking: SignedOutSetupView.ContinueCooking? = nil) -> some View {
        SignedOutSetupView(
            authRepository: liveStore.authSessionRepository,
            pendingRoute: navigation.route,
            openSettings: { navigation.navigate(to: .settings) },
            appleSignInTelemetry: Self.defaultAppleSignInTelemetryClient(),
            onSignedIn: { await signedIn() },
            beforeServerChange: { await liveStore.keepWaitingShoppingChanges() },
            onDisconnect: { await liveStore.forgetHouseholds() },
            continueCooking: continueCooking
        )
    }

    private var guestCookToContinue: SignedOutSetupView.ContinueCooking? {
        guest.unfinishedCook.map { cook in
            SignedOutSetupView.ContinueCooking(title: cook.recipe.title) {
                guestPages.show(.recipeDetail(id: cook.recipe.id, presentation: .cook))
            }
        }
    }

    /// Signing in from a recipe a guest is reading or cooking brings their cook of it along; the sign-in screen brings nothing,
    /// since whoever signs in there need not be whoever was cooking.
    private func signedIn() async {
        guest.signingIn(from: guestPages.recipeSigningInFrom)
        await liveStore.bootstrap()
        applyRestoredRouteIfNeeded()
        guard !liveStore.bootstrapState.isGuest else {
            return
        }
        guestPages = GuestPages()
        pageAfterSignIn.signedIn()
        rememberPageAfterSignIn()
    }

    /// Now, or once a later sync has found the account (`followAccountOnGuestPages`).
    private func rememberPageAfterSignIn() {
        guard pageAfterSignIn.isReady(for: liveStore.bootstrapState) else {
            return
        }
        applyRestoredRouteIfNeeded()
        rememberWindowPage(navigation.route)
    }

    private func followAccountOnGuestPages() {
        if liveStore.bootstrapState.hasOpenedAccount {
            hasShownAccount = true
            guestPages = GuestPages()
            // At once, so the recipe page opens in the account with the cook on it; after a first sync that failed, when a
            // later one finds the account.
            guest.handOver(to: liveStore, clock: CookModeSessionCenter.shared.timerClock)
            rememberPageAfterSignIn()
        } else if liveStore.bootstrapState.isGuest {
            // A sign-in that came to nothing: whoever signs in next says for themselves where from.
            guest.signingIn(from: nil)
            rememberPageAfterSignIn()
            if hasShownAccount {
                hasShownAccount = false
                guestPages = GuestPages()
            } else {
                openGuestPageAtLaunch()
            }
        }
    }

    /// Once the app knows nobody is signed in: the recipe a link asked for, or the one they had open when it closed.
    private func openGuestPageAtLaunch() {
        guard liveStore.bootstrapState.isGuest else {
            return
        }
        if case .recipeDetail = navigation.route {
            guestPages.show(navigation.route)
        } else if navigation.route == .kitchen, reopensGuestPage, let page = guest.lastPage {
            guestPages.show(page)
        }
    }

    private var reopensGuestPage: Bool {
        guard !SceneRestoration.isSkipped(environment: ProcessInfo.processInfo.environment) else {
            return false
        }
#if os(iOS)
        return SceneWindowCount.isOnlyWindow
#else
        return true
#endif
    }

    private func settingsContent(contentState: NativeShellContentState, syncFailureMessage: String? = nil) -> some View {
        NavigationStack {
            SettingsView(
                viewModel: contentState.settingsViewModel,
                settingsSurfaceViewModel: liveStore.bootstrapState.settingsSurfaceViewModel,
                performSettingsAction: { plan in
                    try await liveStore.performSettingsAction(plan) { openURL($0) }
                },
                notificationAPNsSettingsContent: nil,
                openSignIn: { openSignInFromStandaloneSettings() },
                shellOfflineIndicatorState: contentState.offlineIndicatorState,
                syncFailureDiagnosticText: syncFailureMessage.flatMap(syncFailureDiagnosticText),
                onRetrySync: {
                    await liveStore.bootstrap()
                    applyRestoredRouteIfNeeded()
                },
                onDismissOfflineIndicator: liveStore.dismissOfflineIndicator
            )
            // The page header already says "Settings"; a bar title would stack a second one over it.
#if os(macOS)
            .navigationTitle("Settings")
#else
            .navigationBarTitleDisplayMode(.inline)
#endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button {
                        openKitchenFromStandaloneSettings()
                    } label: {
                        // With nobody signed in, the page behind this one is the sign-in screen.
                        Label(syncFailureMessage == nil ? "Back" : "Kitchen", systemImage: "chevron.left")
                    }
                    .accessibilityIdentifier("settings.close")
                }
                // On the sign-in screen there is no sync to retry.
                if syncFailureMessage != nil {
                    ToolbarItem(placement: .primaryAction) {
                        Button {
                            Task {
                                await liveStore.bootstrap()
                                applyRestoredRouteIfNeeded()
                            }
                        } label: {
                            Label("Retry", systemImage: "arrow.clockwise")
                        }
                    }
                }
            }
        }
    }

    /// Sends edits made with no signal as soon as the network is usable again, instead of waiting for the next
    /// launch or foreground. Runs for the life of the root view.
    private func syncWhenNetworkRecovers() async {
#if canImport(Network)
        let store = liveStore
        let monitor = NativeNetworkRecoveryMonitor(onRecovered: {
            await MainActor.run {
                _ = store.requestSync(trigger: .networkRecovered)
            }
        })
        for await path in NWPathMonitor() {
            await monitor.observe(isNetworkUsable: path.status == .satisfied)
        }
        await monitor.cancel()
#endif
    }

    private var liveStoreSyncRequest: @MainActor @Sendable () async -> Void {
        { [liveStore] in
            liveStore.requestSync(trigger: .foreground)
            await liveStore.waitForSync()
        }
    }

    private func platformNavigation(
        contentState: NativeShellContentState,
        syncTriggerCoordinator overrideSyncTriggerCoordinator: NativeSyncTriggerCoordinator? = nil
    ) -> some View {
        let visibleContentState = Self.screenshotAugmentedContentState(contentState)
        return PlatformNavigationView(
            navigation: $navigation,
            search: $search,
            chosenSharedList: $chosenSharedList,
            contentState: visibleContentState,
            offlineIndicatorState: Self.screenshotAugmentedOfflineIndicatorState(
                visibleContentState,
                fallback: liveStore.offlineIndicatorState
            ),
            dismissOfflineIndicator: liveStore.dismissOfflineIndicator,
            queueMutation: { mutation in
                try await liveStore.queueMutation(mutation)
            },
            queueMutations: { mutations, drainImmediately in
                try await liveStore.queueMutations(mutations, drainImmediately: drainImmediately)
            },
            discardQueuedMutation: { clientMutationID in
                try await liveStore.discardQueuedMutation(clientMutationID: clientMutationID)
            },
            serverHasMealPlanner: liveStore.serverHasMealPlanner,
            refreshMealPlan: { days in
                try await liveStore.refreshMealPlan(showing: days)
            },
            removeFromMealPlan: { entryID, clientMutationID in
                try await liveStore.removeFromMealPlan(entryID: entryID, clientMutationID: clientMutationID)
            },
            retryHeldChanges: {
                await liveStore.retryHeldChanges()
            },
            resolveRecipeEditConflict: { clientMutationID, choice in
                try await liveStore.resolveRecipeEditConflict(clientMutationID: clientMutationID, keeping: choice)
            },
            requestSync: overrideSyncTriggerCoordinator == nil ? liveStoreSyncRequest : nil,
            executeRecipeEditorRequest: { request, change in
                try await liveStore.executeRecipeEditorRequest(request, making: change)
            },
            recordSentChanges: { changes in
                try await liveStore.recordSentChanges(changes)
            },
            executeRecipeCreateRequest: { request, changes in
                try await liveStore.executeRecipeCreateRequest(request, making: changes)
            },
            executeSettingsActionRequest: { request, responseHandling, change in
                try await liveStore.executeSettingsActionRequest(request, responseHandling: responseHandling, making: change)
            },
            executeCaptureImportRequest: { request in
                try await liveStore.executeCaptureImportRequest(request)
            },
            performShoppingMutation: { plan in
                try await liveStore.performShoppingMutation(plan)
            },
            refreshSharedLists: { try await liveStore.refreshSharedLists() },
            householdActions: HouseholdActions(
                refresh: { try await liveStore.refreshHouseholds() },
                change: { try await liveStore.changeHousehold($0, clientMutationID: $1) },
                invite: { try await liveStore.inviteToHousehold(id: $0, as: $1, clientMutationID: $2) }
            ),
            shoppingMutationFeedback: liveStore.shoppingMutationFeedback,
            retryShoppingMutationRecovery: liveStore.retryShoppingMutationRecovery,
            performSettingsSessionOperation: { operation in
                try await liveStore.performSettingsSessionOperation(operation)
            },
            retrySync: {
                await liveStore.bootstrap()
                applyRestoredRouteIfNeeded()
            },
            checkNotificationPermission: {
#if DEBUG
                if let staged = Self.screenshotAPNsPermissionState(environment: ProcessInfo.processInfo.environment) {
                    return staged
                }
#endif
                return await NotificationAPNsDeviceBridge.shared.currentPermission()
            },
            requestNotificationPermission: {
                try await NotificationAPNsDeviceBridge.shared.requestPermission()
            },
            requestDeviceRegistrationAction: { clientMutationID in
                try await liveStore.requestDeviceRegistration {
                    try await NotificationAPNsDeviceBridge.shared.registrationAction(clientMutationID: clientMutationID)
                }
            },
            openNotificationSettings: {
                NotificationAPNsDeviceBridge.shared.openNotificationSettings()
            },
            changeDeviceNotifications: { plan in
                try await liveStore.changeDeviceNotifications(plan)
            },
            recordNotificationAPNsBlocker: liveStore.recordNotificationAPNsBlocker,
            recordShoppingList: liveStore.recordShoppingList,
            recordCookProgress: liveStore.recordCookProgress,
            savedCookProgress: { [liveStore] in liveStore.bootstrapState.contentState.cookProgress(for: $0) },
            cookModeOpened: liveStore.cookModeOpened(recipeID:),
            appLeavingForeground: { [liveStore] in
                AppLeavingForegroundWork.finish(liveStore.appLeavingForeground())
            },
            recordCaptureDraft: liveStore.recordCaptureDraft,
            discardCaptureDraft: liveStore.discardCaptureDraft,
            recordCaptureImportRetry: liveStore.recordCaptureImportRetry,
            recordCaptureImportBlocker: liveStore.recordCaptureImportBlocker,
            recordSpoonCookLogDraft: liveStore.recordSpoonCookLogDraft,
            finishSpoonCookLogDraft: liveStore.finishSpoonCookLogDraft,
            recordSearchSurfacePage: { page, identity in
                try liveStore.recordSearchSurfacePage(page, expectedIdentity: identity)
            },
            searchSurfaceRepository: { context in
                liveStore.searchSurfaceRepository(context: context)
            },
            syncTriggerCoordinator: overrideSyncTriggerCoordinator ?? liveStore.syncTriggerCoordinator,
            isSignedIn: { [repository = liveStore.authSessionRepository] accountID in
                await repository.isSignedIn(accountID: accountID)
            },
            purgeShoppingEntityIndexes: { request in
                await liveStore.purgeShoppingEntityIdentifiers(
                    request.identifiers,
                    domainIdentifiers: request.domainIdentifiers,
                    accountID: request.accountID,
                    environment: request.environment
                )
            },
            purgeSpoonEntityIndexes: { request in
                await liveStore.purgeSpoonEntityIdentifiers(
                    request.identifiers,
                    domainIdentifiers: request.domainIdentifiers,
                    accountID: request.accountID,
                    environment: request.environment
                )
            },
            purgeCaptureDraftEntityIndexes: { request in
                await liveStore.purgeCaptureDraftEntityIdentifiers(
                    request.identifiers,
                    domainIdentifiers: request.domainIdentifiers,
                    accountID: request.accountID,
                    environment: request.environment
                )
            },
            purgeChefProfileEntityIndexes: { request in
                await liveStore.purgeChefProfileEntityIdentifiers(
                    request.identifiers,
                    domainIdentifiers: request.domainIdentifiers,
                    accountID: request.accountID,
                    environment: request.environment
                )
            },
            purgeRecipeCookbookEntityIndexes: { request in
                await liveStore.purgeRecipeCookbookEntityIdentifiers(
                    request.identifiers,
                    domainIdentifiers: request.domainIdentifiers,
                    accountID: request.accountID,
                    environment: request.environment
                )
            }
        )
    }

    private static func screenshotAugmentedContentState(_ contentState: NativeShellContentState) -> NativeShellContentState {
#if DEBUG
        let environment = ProcessInfo.processInfo.environment
        var augmentedContentState = contentState
        if let notificationAPNsSurfaceData = contentState.notificationAPNsSurfaceData,
           let screenshotAPNsSurfaceData = screenshotNotificationAPNsSurfaceData(
            notificationAPNsSurfaceData,
            environment: environment
           ) {
            augmentedContentState = augmentedContentState.debugApplyingNotificationAPNsSurfaceData(screenshotAPNsSurfaceData)
        }

        guard let mutationID = environment["SPOONJOY_SCREENSHOT_SHOPPING_CONFLICT_CLIENT_MUTATION_ID"]?.trimmingCharacters(in: .whitespacesAndNewlines),
              !mutationID.isEmpty,
              augmentedContentState.queuedMutations.contains(where: { $0.clientMutationID == mutationID }) else {
            return augmentedContentState
        }
        let conflict = NativeSyncConflict(
            clientMutationID: mutationID,
            kind: .validation,
            serverRevision: .updatedAt("screenshot-shopping-conflict"),
            message: "Spoonjoy found a newer version of this receipt."
        )
        return augmentedContentState.debugApplyingSyncOverlay(
            conflicts: [conflict],
            conflictMutationID: mutationID
        )
#else
        contentState
#endif
    }

#if DEBUG
    private static func screenshotNotificationAPNsSurfaceData(
        _ data: NotificationAPNsSurfaceData,
        environment: [String: String]
    ) -> NotificationAPNsSurfaceData? {
        let permissionState = screenshotAPNsPermissionState(environment: environment) ?? data.permissionState
        let registration = screenshotAPNsRegistration(
            existingRegistration: data.apnsRegistration,
            environment: environment
        )
        guard permissionState != data.permissionState || registration != data.apnsRegistration else {
            return nil
        }
        return NotificationAPNsSurfaceData(
            preferences: data.preferences,
            apnsRegistration: registration,
            permissionState: permissionState,
            deliveryCapability: data.deliveryCapability,
            source: data.source
        )
    }

    private static func screenshotAPNsPermissionState(environment: [String: String]) -> APNsPermissionState? {
        let checkedAt = Date(timeIntervalSince1970: 1_782_899_000)
        switch environment["SPOONJOY_SCREENSHOT_APNS_PERMISSION_STATE"]?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "not-determined", "not_determined", "unknown":
            return .notDetermined
        case "authorized", "granted":
            return .authorized(lastCheckedAt: checkedAt)
        case "denied":
            return .denied(lastCheckedAt: checkedAt)
        default:
            return nil
        }
    }

    private static func screenshotAPNsRegistration(
        existingRegistration: APNsRegistrationSummary?,
        environment: [String: String]
    ) -> APNsRegistrationSummary? {
        let rawState = environment["SPOONJOY_SCREENSHOT_APNS_REGISTRATION_STATE"]?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        guard let rawState, !rawState.isEmpty else {
            return existingRegistration
        }
        if rawState == "none" {
            return nil
        }
        let registrationState: NativeAPNSRegistrationState
        switch rawState {
        case "registered":
            registrationState = .registered
        case "unregistered":
            registrationState = .unregistered
        default:
            return existingRegistration
        }
        return APNsRegistrationSummary(
            deviceID: existingRegistration?.deviceID ?? "device_apns_screenshot",
            platform: existingRegistration?.platform ?? NativeAPNSRuntimeDefaults.currentPlatform,
            environment: existingRegistration?.environment ?? NativeAPNSRuntimeDefaults.currentEnvironment,
            registrationState: registrationState,
            lastValidatedAt: existingRegistration?.lastValidatedAt ?? Date(timeIntervalSince1970: 1_782_899_000)
        )
    }
#endif

    private static func screenshotAugmentedOfflineIndicatorState(
        _ contentState: NativeShellContentState,
        fallback: OfflineIndicatorState
    ) -> OfflineIndicatorState {
#if DEBUG
        let environment = ProcessInfo.processInfo.environment
        guard let mutationID = environment["SPOONJOY_SCREENSHOT_SHOPPING_CONFLICT_CLIENT_MUTATION_ID"]?.trimmingCharacters(in: .whitespacesAndNewlines),
              !mutationID.isEmpty,
              contentState.syncConflicts.contains(where: { $0.clientMutationID == mutationID }) else {
            // Captures run from the saved kitchen with no server, so the shell would say "Saved copy" on every shot.
            return ScreenshotCaptureOptions.offlineIndicatorState(fallback, in: environment)
        }
        return contentState.offlineIndicatorState
#else
        fallback
#endif
    }

    private func restoringCacheView(contentState: NativeShellContentState) -> some View {
        return VStack(spacing: 18) {
            SpoonjoyIdentityMark()
                .frame(width: 70, height: 70)
                .accessibilityHidden(true)
            Text("Spoonjoy")
                .font(KitchenTableTheme.displayTitle)
                .foregroundStyle(KitchenTableTheme.ink)
            ProgressView {
                Text("Restoring your kitchen")
                    .font(KitchenTableTheme.bodyNote)
                    .foregroundStyle(KitchenTableTheme.ink)
            }
            .controlSize(.large)
            OfflineStatusView(display: contentState.offlineIndicatorState.display, onDismiss: liveStore.dismissOfflineIndicator)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        .padding(32)
        .background(KitchenTableTheme.page)
    }

    private func syncFailedView(contentState: NativeShellContentState, message failureMessage: String) -> some View {
        let bodyText = syncFailureBodyText(failureMessage)
        let diagnosticText = syncFailureDiagnosticText(failureMessage)

        return VStack(spacing: 18) {
            Image(systemName: "exclamationmark.arrow.trianglehead.2.clockwise.rotate.90")
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(KitchenTableTheme.tomato)
            Text("We couldn't load your kitchen")
                .font(KitchenTableTheme.sectionTitle)
                .foregroundStyle(KitchenTableTheme.ink)
            Text(bodyText)
                .font(KitchenTableTheme.bodyNote)
                .foregroundStyle(KitchenTableTheme.ink.opacity(0.78))
                .multilineTextAlignment(.center)
            if let diagnosticText {
                Text(diagnosticText)
                    .font(.caption.monospaced())
                    .foregroundStyle(KitchenTableTheme.ink.opacity(0.68))
                    .multilineTextAlignment(.center)
                    .textSelection(.enabled)
            }
            VStack(spacing: 10) {
                Button {
                    Task {
                        await liveStore.bootstrap()
                        applyRestoredRouteIfNeeded()
                    }
                } label: {
                    Label("Try Again", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.ouro(.solid, fullWidth: true))

                Button {
                    navigation.navigate(to: .settings)
                } label: {
                    Label("Settings", systemImage: "gearshape")
                }
                .buttonStyle(.ouro(.outline, tone: .secondary, fullWidth: true))
            }
            OfflineStatusView(display: contentState.offlineIndicatorState.display, onDismiss: liveStore.dismissOfflineIndicator)
        }
        .frame(maxWidth: 440)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        .padding(32)
        .background(KitchenTableTheme.page)
    }

    private func syncFailureBodyText(_ message: String) -> String {
        if message.hasPrefix("Spoonjoy could not finish syncing your account.") {
            return "Your Spoonjoy account is signed in, but Spoonjoy couldn't finish the first sync. The support code below lets us trace this exact attempt."
        }
        return "Your Spoonjoy account is signed in, but Spoonjoy couldn't finish the first sync. Try again, or open Settings to sign out and back in."
    }

    private func syncFailureDiagnosticText(_ message: String) -> String? {
        guard let supportRange = message.range(of: "Support code ") else {
            return nil
        }
        let supportText = message[supportRange.upperBound...]
            .split(separator: ".")
            .first
            .map(String.init)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let supportText, !supportText.isEmpty else {
            return nil
        }
        return "Support code: \(supportText)"
    }

    private func applyURL(_ url: URL) {
        let route = router.route(for: url)
        search.apply(route: route)
        navigation.navigate(to: route)
        openedFromOutside(route)
    }

    private func applySpotlightIdentifier(_ uniqueIdentifier: String) {
        let route: AppRoute
        if let scope = liveStore.bootstrapState.contentState.spotlightIndexScope {
            route = SpotlightIndexPlan.route(uniqueIdentifier: uniqueIdentifier, scope: scope)
        } else {
            route = .unknownLink
        }
        search.apply(route: route)
        navigation.navigate(to: route)
        openedFromOutside(route)
    }

    /// A link or Spotlight result wins over the page this window would reopen on, and becomes this window's page even
    /// when the window was already showing it.
    private func openedFromOutside(_ route: AppRoute) {
        // Links and Spotlight know only the cook's own shopping list.
        if route == .shoppingList {
            chosenSharedList = nil
        }
        hasAppliedRestoredRoute = true
        if liveStore.bootstrapState.isGuest {
            guestPages.show(route)
            return
        }
        liveStore.recordingOpenedRoute(route)
        saveWindowPage(pageRecorder.opened(route))
    }

    /// Over a guest's recipe or cook, sign-in opens as the next page, as the recipe's own sign-in line opens it.
    private func openSignInFromStandaloneSettings() {
        if liveStore.bootstrapState.isGuest, guestPages.route != nil {
            guestPages.open(.kitchen)
        }
        openKitchenFromStandaloneSettings()
    }

    private func openKitchenFromStandaloneSettings() {
        if liveStore.bootstrapState.isGuest, let route = guestPages.route {
            // Settings opened from a recipe's sign-in page closes back onto it.
            navigation.navigate(to: route)
            return
        }
        search.apply(route: .kitchen)
        navigation.navigate(to: .kitchen)
        liveStore.recordingOpenedRoute(.kitchen)
    }

    /// Reopens this window on the page it was on when the app was closed or killed: its own page first, then the
    /// page it was opened for, and for the app's only window the app's last page. Cook mode reopens on the saved step,
    /// which the recipe's cook progress keeps. It waits for the saved kitchen, so the page's recipe is known.
    private func applyRestoredRouteIfNeeded() {
        guard !hasAppliedRestoredRoute,
              !SceneRestoration.isSkipped(environment: ProcessInfo.processInfo.environment),
              navigation.route == .kitchen,
              liveStore.bootstrapState.shellPresentation(isShowingSettings: false) == .kitchen else {
            return
        }
#if os(iOS)
        guard let sceneID else {
            return
        }
        let content = liveStore.bootstrapState.contentState
        let scenePage = SceneRouteBookLocation.store.load().route(forScene: sceneID)?.restorable(
            recipeIDs: Set(content.recipes.map(\.id)),
            cookbookIDs: Set(content.cookbooks.map(\.id))
        )
        let restored = SceneRestoration.route(
            scenePage: scenePage,
            windowValue: windowValue?.route,
            appLastRoute: liveStore.restoredRoute,
            isOnlyWindow: SceneWindowCount.isOnlyWindow
        )
#else
        let restored = liveStore.restoredRoute
#endif
        guard let route = restored else {
            return
        }

        hasAppliedRestoredRoute = true
        search.apply(route: route)
        navigation.navigate(to: route)
    }

#if os(iOS)
    private var openInNewWindowAction: OpenInNewWindowAction? {
        guard supportsMultipleWindows else {
            return nil
        }
        let openWindow = openWindow
        return OpenInNewWindowAction(open: { route in
            openWindow(value: WindowRoute(route))
        })
    }
#endif

    /// Saves each page worth reopening on as the chef moves: as the app's last page, and as this window's own.
    private func rememberWindowPage(_ route: AppRoute) {
        // A guest's pages are kept with their recipes (`GuestRecipeStore.lastPage`), apart from any account's.
        guard SceneRestoration.remembers(route), !liveStore.bootstrapState.isGuest else {
            return
        }
        liveStore.recordingOpenedRoute(route)
        saveWindowPage(pageRecorder.opened(route))
    }

    private func saveWindowPage(_ page: OpenedPageRecorder.WindowPage?) {
#if os(iOS)
        guard let page else {
            return
        }
        SceneRouteBookLocation.store.update { book in
            book.record(page.route, scene: page.sceneID, at: Date())
        }
#else
        _ = page
#endif
    }

    static func defaultDependencies() -> NativeLiveAppStoreDependencies {
        let environment = ProcessInfo.processInfo.environment
#if DEBUG
        // Before the server is read: the reset clears the defaults, where a server an earlier journey chose is kept.
        _ = Self.journeyLaunchReset
#endif
        let configuration = Self.defaultAPIConfiguration(environment: environment)
        let appDirectory = NativeAppStateLocation.defaultFileURL().deletingLastPathComponent()
#if DEBUG
        let bootstrapMode: NativeLiveAppBootstrapMode = screenshotRestoreCacheOnlyEnabled(environment: environment)
            ? .restoreCacheOnly
            : .liveFirst
#else
        let bootstrapMode: NativeLiveAppBootstrapMode = .liveFirst
#endif
        let vault: any TokenVault = SpoonjoyAppTokenVault.current(environment: environment)
        let appleSignInTelemetry = Self.defaultAppleSignInTelemetryClient()
        let appProof = SpoonjoyAppProof.forServer(configuration.baseURL)
        let authRepository = NativeAuthSessionRepository(
            vault: vault,
            clientName: "Spoonjoy Apple",
            redirectURI: Self.defaultOAuthRedirectURI(environment: environment),
            registerClient: { clientName, redirectURI in
                let response: OAuthRegisterResponse = try await OAuthURLSessionSupport.sendDecoded(
                    try OAuthRequests.registerClient(clientName: clientName, redirectURIs: [redirectURI]),
                    configuration: configuration
                )
                return response.clientID
            },
            exchangeCode: { clientID, redirectURI, code, verifier in
                try await OAuthURLSessionSupport.sendDecoded(
                    try OAuthRequests.exchangeCode(
                        clientID: clientID,
                        redirectURI: redirectURI,
                        code: code,
                        codeVerifier: verifier
                    ),
                    configuration: configuration,
                    provingWith: appProof
                )
            },
            // The exchange that can carry a pending Apple link, so Google, GitHub or a passkey can connect Apple.
            exchangeAuthorizationCode: { grant in
                try await OAuthURLSessionSupport.sendDecoded(
                    try OAuthRequests.exchangeCode(grant),
                    configuration: configuration,
                    provingWith: appProof
                )
            },
            exchangeAppleCredential: { credential in
                NativeAppleSignInTelemetry.logPhase("backend_request_started")
                await appleSignInTelemetry.recordPhase("backend_request_started",
                    credentialPresent: true,
                    identityTokenPresent: !credential.identityToken.isEmpty,
                    rawNoncePresent: !credential.rawNonce.isEmpty,
                    emailPresent: credential.email?.isEmpty == false,
                    fullNamePresent: credential.fullName?.isEmpty == false
                )
                do {
                    let response: OAuthTokenResponse = try await OAuthURLSessionSupport.sendDecoded(
                        try NativeAppleSignInRequests.exchangeCredential(credential, client: Self.nativeTelemetryMetadata()),
                        configuration: configuration,
                        provingWith: appProof
                    )
                    NativeAppleSignInTelemetry.logPhase("backend_request_succeeded")
                    await appleSignInTelemetry.recordPhase("backend_request_succeeded",
                        outcome: .completed,
                        credentialPresent: true,
                        identityTokenPresent: !credential.identityToken.isEmpty,
                        rawNoncePresent: !credential.rawNonce.isEmpty,
                        emailPresent: credential.email?.isEmpty == false,
                        fullNamePresent: credential.fullName?.isEmpty == false,
                        sessionState: "authenticated"
                    )
                    return response
                } catch {
                    NativeAppleSignInTelemetry.logFailure(
                        phase: "backend_request_failed",
                        code: NativeAppleSignInTelemetry.diagnosticCode(for: error)
                    )
                    await appleSignInTelemetry.recordFailure(phase: "backend_request_failed",
                        code: NativeAppleSignInTelemetry.diagnosticCode(for: error),
                        credential: credential,
                        error: error
                    )
                    throw error
                }
            },
            exchangePasswordCredential: { credential in
                try await OAuthURLSessionSupport.sendDecoded(
                    try NativePasswordSignInRequests.exchangeCredential(credential, client: Self.nativeTelemetryMetadata()),
                    configuration: configuration,
                    provingWith: appProof
                )
            },
            refresh: { clientID, refreshToken in
                try await OAuthURLSessionSupport.sendDecoded(
                    OAuthRequests.refreshToken(clientID: clientID, refreshToken: refreshToken),
                    configuration: configuration
                )
            },
            revoke: { refreshToken, clientID in
                _ = try await OAuthURLSessionSupport.send(
                    OAuthRequests.revoke(refreshToken: refreshToken, clientID: clientID),
                    configuration: configuration
                )
            },
            reusesSavedClientID: Self.reusesSavedOAuthClientID(environment: environment),
            serverBaseURL: configuration.baseURL,
            isChosenServer: { SpoonjoyAppServer.configuration(environment: environment).baseURL == configuration.baseURL },
            refreshLock: .keychain,
            onPendingAppleLinkEvent: { event in
                // Diagnostic only: never hold a sign-in request back for the telemetry round trip.
                Task.detached { await appleSignInTelemetry.recordPendingAppleLink(event) }
            }
        )
        let cacheStore = NativeDurableCacheStore(
            fileURL: appDirectory.appendingPathComponent("native-durable-cache.json")
        )
        let stagedMediaDirectory = NativeProcessSyncStore.stagedMediaDirectory(appDirectory: appDirectory)
        // The same store instance the App Intents use, so neither overwrites the other's queue.
        let syncStore = NativeProcessSyncStore.shared(appDirectory: appDirectory)
        let syncEngine = NativeSyncEngine(
            store: syncStore,
            transport: URLSessionNativeSyncTransport.refreshing(authRepository, baseURL: configuration.baseURL)
        )
        let syncTriggerCoordinator = NativeSyncTriggerCoordinator(runner: syncEngine, configuration: configuration)
        // Reads the saved switches now, then fetches the server's in the background; nothing here waits for the
        // network. The shell refreshes them again when the app comes to the foreground.
        let killSwitches = SpoonjoyKillSwitches.center
        killSwitches.refreshInBackgroundIfDue()
        return NativeLiveAppStoreDependencies(
            authSessionRepository: authRepository,
            cacheStore: cacheStore,
            syncStore: syncStore,
            syncEngine: syncEngine,
            syncTriggerCoordinator: syncTriggerCoordinator,
            appStateStoreProvider: {
                NativeAppStateStore(fileURL: NativeAppStateLocation.defaultFileURL())
            },
            configuration: configuration,
            cacheEnvironment: Self.defaultCacheEnvironment(configuration: configuration),
            settingsSurfaceFetch: { accountID, environment, configuration, cache, grantedScopes in
                try await LiveSettingsSurfaceRepository(
                    cache: cache,
                    configuration: configuration
                ).fetchSettingsSurface(
                    accountID: accountID,
                    environment: environment,
                    grantedScopes: grantedScopes
                )
            },
            savedRecipesFetch: SavedRecipesRequests.fetch(),
            stagedMediaDirectory: stagedMediaDirectory,
            shoppingEntityIndexPurge: { request in
                await Self.purgeShoppingEntityIdentifiersIfAvailable(request)
            },
            spoonEntityIndexPurge: { request in
                await Self.purgeSpoonEntityIdentifiersIfAvailable(request)
            },
            captureDraftEntityIndexPurge: { request in
                await Self.purgeCaptureDraftEntityIdentifiersIfAvailable(request)
            },
            chefProfileEntityIndexPurge: { request in
                await Self.purgeChefProfileEntityIdentifiersIfAvailable(request)
            },
            recipeCookbookEntityIndexPurge: { request in
                await Self.purgeRecipeCookbookEntityIdentifiersIfAvailable(request)
            },
            spotlightClear: {
                await Self.clearSpotlightIfAvailable()
            },
            nativeTelemetryReport: { event, configuration in
                do {
                    _ = try await URLSessionAPITransport().send(
                        try NativeTelemetryRequests.recordEvent(event),
                        configuration: configuration,
                        decode: NativeTelemetryResponse.self
                    )
                } catch {
                    // Telemetry must never block app bootstrap or recovery.
                }
            },
            nativeTelemetryMetadata: Self.nativeTelemetryMetadata(),
            bootstrapMode: bootstrapMode,
            mealPlanTransport: { URLSessionAPITransport(authenticationRefresher: $0) },
            householdTransport: { URLSessionAPITransport(authenticationRefresher: $0) },
            killSwitches: { killSwitches.current },
            deviceNotifications: NotificationAPNsDeviceBridge.deviceNotifications,
            forgottenPeople: NativeProcessSyncStore.forgottenPeople,
            now: Date.init
        )
    }

    static func defaultAppleSignInTelemetryClient() -> NativeAppleSignInTelemetry.Client {
        let environment = ProcessInfo.processInfo.environment
        let configuration = Self.defaultAPIConfiguration(environment: environment)
        return NativeAppleSignInTelemetry.Client(
            environment: Self.defaultCacheEnvironment(configuration: configuration).rawValue,
            metadata: Self.nativeTelemetryMetadata(),
            configuration: configuration
        )
    }

    static func nativeTelemetryMetadata() -> NativeTelemetryAppMetadata {
        let info = Bundle.main.infoDictionary
        return NativeTelemetryAppMetadata(
            platform: nativeTelemetryPlatform(),
            appVersion: nonblankInfoString(info?["CFBundleShortVersionString"]) ?? "0.0.0",
            buildNumber: nonblankInfoString(info?["CFBundleVersion"]) ?? "0",
            installID: NativeInstallID.current()
        )
    }

    private static func nonblankInfoString(_ value: Any?) -> String? {
        guard let string = value as? String else {
            return nil
        }
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func nativeTelemetryPlatform() -> String? {
#if os(iOS)
        "ios"
#elseif os(macOS)
        "macos"
#else
        nil
#endif
    }

    private static func defaultAPIConfiguration(environment: [String: String]) -> APIClientConfiguration {
        SpoonjoyAppServer.configuration(environment: environment)
    }

    private static func defaultOAuthRedirectURI(environment: [String: String]) -> URL {
#if os(macOS) && DEBUG
        if environment["SPOONJOY_FORCE_HTTPS_OAUTH"] == "1" {
            return NativeAuthSession.redirectURI
        }
        return NativeAuthSession.localDogfoodRedirectURI
#else
        return NativeAuthSession.redirectURI
#endif
    }

    /// The environment the app talks to, for reports made before the shell's store is up.
    static func appCacheEnvironment() -> NativeCacheEnvironment {
        defaultCacheEnvironment(configuration: SpoonjoyAppServer.configuration())
    }

    private static func defaultCacheEnvironment(configuration: APIClientConfiguration) -> NativeCacheEnvironment {
        // A server the cook chose keeps its own cache, keyed by its whole address, so two servers on one host
        // (or one on this Mac beside local development) never share recipes or parked changes.
        if let chosen = SpoonjoyAppServer.chosen(), chosen.baseURL == configuration.baseURL {
            // Letters, digits, dots and dashes only: the name is also a folder for staged photos.
            let key = String(chosen.baseURL.absoluteString.lowercased().map { $0.isLetter || $0.isNumber || $0 == "." ? $0 : "-" })
            return .preview(host: key)
        }
        let host = configuration.baseURL.host(percentEncoded: false)?.lowercased() ?? ""
        if host == "localhost" || host == "127.0.0.1" || host == "::1" {
            return .local
        }
        if host == "spoonjoy.app" || host == "www.spoonjoy.app" {
            return .production
        }
        return .preview(host: host)
    }

    private static func reusesSavedOAuthClientID(environment: [String: String]) -> Bool {
#if os(macOS) && DEBUG
        environment["SPOONJOY_FORCE_HTTPS_OAUTH"] == "1"
#else
        true
#endif
    }

    private static func clearSpotlightIfAvailable() async {
#if canImport(CoreSpotlight)
        await SpotlightMaintenanceQueue.shared.enqueue {
            if #available(iOS 27.0, macOS 27.0, *) {
                await SpoonjoySpotlightIndexer().deleteEverything()
            }
        }
#endif
    }

    private static func purgeShoppingEntityIdentifiersIfAvailable(_ request: NativeShoppingEntityIndexPurgeRequest) async {
#if canImport(CoreSpotlight)
        // Index maintenance runs in the background so a slow Spotlight service never holds the kitchen on its
        // loading screen. The queue keeps purges in the order they were requested.
        await SpotlightMaintenanceQueue.shared.enqueue {
            if #available(iOS 27.0, macOS 27.0, *) {
                try? await SpoonjoySpotlightIndexer().delete(
                    identifiers: request.identifiers,
                    domainIdentifiers: request.domainIdentifiers,
                    accountID: request.accountID,
                    environment: request.environment
                )
            }
        }
#endif
    }

    private static func purgeSpoonEntityIdentifiersIfAvailable(_ request: NativeSpoonEntityIndexPurgeRequest) async {
#if canImport(CoreSpotlight)
        // Index maintenance runs in the background so a slow Spotlight service never holds the kitchen on its
        // loading screen. The queue keeps purges in the order they were requested.
        await SpotlightMaintenanceQueue.shared.enqueue {
            if #available(iOS 27.0, macOS 27.0, *) {
                try? await SpoonjoySpotlightIndexer().delete(
                    identifiers: request.identifiers,
                    domainIdentifiers: request.domainIdentifiers,
                    accountID: request.accountID,
                    environment: request.environment
                )
            }
        }
#endif
    }

    private static func purgeCaptureDraftEntityIdentifiersIfAvailable(_ request: NativeCaptureDraftEntityIndexPurgeRequest) async {
#if canImport(CoreSpotlight)
        // Index maintenance runs in the background so a slow Spotlight service never holds the kitchen on its
        // loading screen. The queue keeps purges in the order they were requested.
        await SpotlightMaintenanceQueue.shared.enqueue {
            if #available(iOS 27.0, macOS 27.0, *) {
                try? await SpoonjoySpotlightIndexer().delete(
                    identifiers: request.identifiers,
                    domainIdentifiers: request.domainIdentifiers,
                    accountID: request.accountID,
                    environment: request.environment
                )
            }
        }
#endif
    }

    private static func purgeChefProfileEntityIdentifiersIfAvailable(_ request: NativeChefProfileEntityIndexPurgeRequest) async {
#if canImport(CoreSpotlight)
        // Index maintenance runs in the background so a slow Spotlight service never holds the kitchen on its
        // loading screen. The queue keeps purges in the order they were requested.
        await SpotlightMaintenanceQueue.shared.enqueue {
            if #available(iOS 27.0, macOS 27.0, *) {
                try? await SpoonjoySpotlightIndexer().delete(
                    identifiers: request.identifiers,
                    domainIdentifiers: request.domainIdentifiers,
                    accountID: request.accountID,
                    environment: request.environment
                )
            }
        }
#endif
    }

    private static func purgeRecipeCookbookEntityIdentifiersIfAvailable(_ request: NativeRecipeCookbookEntityIndexPurgeRequest) async {
#if canImport(CoreSpotlight)
        // Index maintenance runs in the background so a slow Spotlight service never holds the kitchen on its
        // loading screen. The queue keeps purges in the order they were requested.
        await SpotlightMaintenanceQueue.shared.enqueue {
            if #available(iOS 27.0, macOS 27.0, *) {
                try? await SpoonjoySpotlightIndexer().delete(
                    identifiers: request.identifiers,
                    domainIdentifiers: request.domainIdentifiers,
                    accountID: request.accountID,
                    environment: request.environment
                )
            }
        }
#endif
    }

#if DEBUG
    private static func screenshotRestoreCacheOnlyEnabled(environment: [String: String]) -> Bool {
        truthy("SPOONJOY_SCREENSHOT_RESTORE_CACHE_ONLY", in: environment)
    }

    /// Journeys launch with SPOONJOY_JOURNEY_RESET_STATE=1 to start from a clean install. The reset runs once per
    /// process, before any store reads the app directory, so a re-created root view never wipes a new session.
    private static let journeyLaunchReset: Void = {
        let environment = ProcessInfo.processInfo.environment
        guard NativeJourneyLaunchReset.isRequested(environment: environment) else {
            return
        }
        do {
            try NativeJourneyLaunchReset.resetIfRequested(
                environment: environment,
                appDirectory: NativeAppStateLocation.defaultFileURL().deletingLastPathComponent()
            )
        } catch {
            fatalError("Journey state reset failed: \(error)")
        }
        UserDefaults.standard.removePersistentDomain(forName: Bundle.main.bundleIdentifier ?? "app.spoonjoy")
    }()

    private static func truthy(_ key: String, in environment: [String: String]) -> Bool {
        switch environment[key]?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "1", "true", "yes":
            true
        default:
            false
        }
    }
#endif
}

#if DEBUG
/// Satisfies `NativeSyncTriggerRunning` without touching the network, cache, or keychain. Used only to back the
/// shopping UI test platform fixture's `PlatformNavigationView`, whose own foreground-sync `.task` would otherwise
/// call the real sync engine as soon as the fixture appears (evidence: CI run 36349596485 logged
/// native_sync_bootstrap_started against scope_environment=preview:spoonjoy-v2-qa while the fixture was on screen).
private struct HermeticShoppingUITestSyncRunner: NativeSyncTriggerRunning {
    func bootstrapAndDrain(
        configuration: APIClientConfiguration,
        trigger: NativeCacheRevalidationTrigger,
        scope: NativeSyncExecutionScope
    ) async throws -> NativeSyncReport {
        NativeSyncReport(
            trigger: trigger,
            bootstrapCursor: nil,
            drainedClientMutationIDs: [],
            conflicts: [],
            pausedReason: nil,
            retryAfterSeconds: nil
        )
    }
}
#endif

private enum OAuthURLSessionSupport {
    /// A sign-in passes `appProof`, so the server can tell the request comes from the real app.
    static func sendDecoded<Value: Decodable & Equatable>(
        _ builder: APIRequestBuilder,
        configuration: APIClientConfiguration,
        provingWith appProof: AppProof? = nil
    ) async throws -> Value {
        guard let appProof else {
            return try decoded(await send(builder, configuration: configuration))
        }
        let data = try await send(try await appProof.proving(builder), configuration: configuration) { response in
            await appProof.heard(response.value(forHTTPHeaderField: AppProof.header))
        }
        await appProof.signedIn()
        return try decoded(data)
    }

    private static func decoded<Value: Decodable & Equatable>(_ data: Data) throws -> Value {
        if let envelope = try? APIEnvelope<Value>.decode(data) {
            return envelope.data
        }

        return try JSONDecoder().decode(Value.self, from: data)
    }

    static func send(
        _ builder: APIRequestBuilder,
        configuration: APIClientConfiguration,
        onResponse: (HTTPURLResponse) async -> Void = { _ in }
    ) async throws -> Data {
        let request = try builder.urlRequest(configuration: configuration)
        guard let url = url(from: request.url, queryItems: request.queryItems) else {
            throw URLError(.badURL)
        }
        var urlRequest = URLRequest(url: url)
        urlRequest.timeoutInterval = request.timeoutInterval
        urlRequest.httpMethod = request.method.rawValue
        urlRequest.httpBody = request.body
        for (name, value) in request.headers {
            urlRequest.setValue(value, forHTTPHeaderField: name)
        }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await URLSession.shared.data(for: urlRequest)
        } catch let error as URLError {
            // No usable network is an offline answer, not a refusal: the caller keeps the session.
            throw OAuthErrorResponse.offlineError(for: error) ?? error
        }
        guard let httpResponse = response as? HTTPURLResponse else {
            throw APITransportError(
                kind: .nonHTTPResponse,
                requestID: nil,
                statusCode: nil,
                apiError: nil,
                retryDecision: .doNotRetry
            )
        }

        await onResponse(httpResponse)

        guard 200...299 ~= httpResponse.statusCode else {
            throw httpError(data: data, response: httpResponse)
        }

        if !data.isEmpty && !isJSONResponse(httpResponse) {
            throw APITransportError(
                kind: .nonJSONResponse,
                requestID: requestID(from: httpResponse),
                statusCode: httpResponse.statusCode,
                apiError: nil,
                retryDecision: .doNotRetry
            )
        }
        return data
    }

    private static func url(from requestURL: APIRequestURL, queryItems: [URLQueryItem]) -> URL? {
        guard var components = URLComponents(url: requestURL.baseURL, resolvingAgainstBaseURL: false) else {
            return nil
        }
        components.path = requestURL.path
        components.queryItems = queryItems.isEmpty ? nil : queryItems
        return components.url
    }

    private static func httpError(data: Data, response: HTTPURLResponse) -> APITransportError {
        let retryAfterSeconds = retryAfterSeconds(from: response)
        // The OAuth endpoints answer with an RFC 6749 body ({"error": ..., "error_description": ...}). Only that
        // body can say the refresh token itself was refused; a proxy's HTML 403 or a 404 cannot.
        if let oauthError = OAuthErrorResponse.transportError(
            statusCode: response.statusCode,
            isJSON: isJSONResponse(response),
            data: data,
            requestID: requestID(from: response),
            retryAfterSeconds: retryAfterSeconds
        ) {
            return oauthError
        }
        let apiError: APIError
        if isJSONResponse(response),
           let decoded = try? APIEnvelope<JSONValue>.decodeResult(data),
           case .failure(let decodedError) = decoded {
            apiError = APIError(
                requestID: decodedError.requestID,
                code: decodedError.code,
                message: decodedError.message,
                status: decodedError.status,
                retryAfterSeconds: retryAfterSeconds ?? decodedError.retryAfterSeconds,
                details: decodedError.details
            )
        } else {
            apiError = APIError(
                requestID: requestID(from: response) ?? "unknown",
                code: "oauth_http_status_\(response.statusCode)",
                message: "OAuth request failed with HTTP \(response.statusCode).",
                status: response.statusCode,
                retryAfterSeconds: retryAfterSeconds
            )
        }

        return APITransportError(
            kind: isJSONResponse(response) ? .apiError : .nonJSONResponse,
            requestID: apiError.requestID,
            statusCode: response.statusCode,
            apiError: apiError,
            retryDecision: APIRetryPolicy.decision(for: apiError)
        )
    }

    private static func isJSONResponse(_ response: HTTPURLResponse) -> Bool {
        guard let contentType = headerValue("Content-Type", in: response) else {
            return false
        }
        let lowercased = contentType.lowercased()
        return lowercased.contains("application/json") || lowercased.contains("+json")
    }

    private static func requestID(from response: HTTPURLResponse) -> String? {
        headerValue("X-Request-Id", in: response)
    }

    private static func retryAfterSeconds(from response: HTTPURLResponse) -> Int? {
        guard let value = headerValue("Retry-After", in: response)?
            .trimmingCharacters(in: .whitespacesAndNewlines),
              !value.isEmpty else {
            return nil
        }
        return Int(value).flatMap { $0 >= 0 ? $0 : nil }
    }

    private static func headerValue(_ name: String, in response: HTTPURLResponse) -> String? {
        let lowercasedName = name.lowercased()
        for (key, value) in response.allHeaderFields {
            guard String(describing: key).lowercased() == lowercasedName else {
                continue
            }
            return String(describing: value)
        }
        return nil
    }
}

#if os(macOS)
extension Notification.Name {
    /// Posted by the Mac app menu's Settings… command.
    static let spoonjoyOpenSettings = Notification.Name("app.spoonjoy.openSettings")
}
#endif
