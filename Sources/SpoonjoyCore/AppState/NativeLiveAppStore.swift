import Combine
import Foundation
#if canImport(OSLog)
import OSLog
#endif

public typealias NativeSettingsSurfaceFetchOperation = @Sendable (
    _ accountID: String,
    _ environment: NativeCacheEnvironment,
    _ configuration: APIClientConfiguration,
    _ cache: NativeDurableCache,
    _ grantedScopes: Set<String>
) async throws -> SettingsSurfaceResult

public struct NativeShoppingEntityIndexPurgeRequest: Equatable, Sendable {
    public let identifiers: [String]
    public let domainIdentifiers: [String]
    public let accountID: String?
    public let environment: NativeCacheEnvironment?

    public init(
        identifiers: [String],
        domainIdentifiers: [String],
        accountID: String? = nil,
        environment: NativeCacheEnvironment? = nil
    ) {
        self.identifiers = identifiers
        self.domainIdentifiers = domainIdentifiers
        self.accountID = accountID
        self.environment = environment
    }

    public var isEmpty: Bool {
        identifiers.isEmpty && domainIdentifiers.isEmpty
    }
}

public typealias NativeShoppingEntityIndexPurgeOperation = @Sendable (_ request: NativeShoppingEntityIndexPurgeRequest) async -> Void

public struct NativeSpoonEntityIndexPurgeRequest: Equatable, Sendable {
    public let identifiers: [String]
    public let domainIdentifiers: [String]
    public let accountID: String?
    public let environment: NativeCacheEnvironment?

    public init(
        identifiers: [String],
        domainIdentifiers: [String],
        accountID: String? = nil,
        environment: NativeCacheEnvironment? = nil
    ) {
        self.identifiers = identifiers
        self.domainIdentifiers = domainIdentifiers
        self.accountID = accountID
        self.environment = environment
    }

    public var isEmpty: Bool {
        identifiers.isEmpty && domainIdentifiers.isEmpty
    }
}

public typealias NativeSpoonEntityIndexPurgeOperation = @Sendable (_ request: NativeSpoonEntityIndexPurgeRequest) async -> Void

public struct NativeCaptureDraftEntityIndexPurgeRequest: Equatable, Sendable {
    public let identifiers: [String]
    public let domainIdentifiers: [String]
    public let accountID: String?
    public let environment: NativeCacheEnvironment?

    public init(
        identifiers: [String],
        domainIdentifiers: [String],
        accountID: String? = nil,
        environment: NativeCacheEnvironment? = nil
    ) {
        self.identifiers = identifiers
        self.domainIdentifiers = domainIdentifiers
        self.accountID = accountID
        self.environment = environment
    }

    public var isEmpty: Bool {
        identifiers.isEmpty && domainIdentifiers.isEmpty
    }
}

public typealias NativeCaptureDraftEntityIndexPurgeOperation = @Sendable (_ request: NativeCaptureDraftEntityIndexPurgeRequest) async -> Void

public struct NativeChefProfileEntityIndexPurgeRequest: Equatable, Sendable {
    public let identifiers: [String]
    public let domainIdentifiers: [String]
    public let accountID: String?
    public let environment: NativeCacheEnvironment?

    public init(
        identifiers: [String],
        domainIdentifiers: [String],
        accountID: String? = nil,
        environment: NativeCacheEnvironment? = nil
    ) {
        self.identifiers = identifiers
        self.domainIdentifiers = domainIdentifiers
        self.accountID = accountID
        self.environment = environment
    }

    public var isEmpty: Bool {
        identifiers.isEmpty && domainIdentifiers.isEmpty
    }
}

public typealias NativeChefProfileEntityIndexPurgeOperation = @Sendable (_ request: NativeChefProfileEntityIndexPurgeRequest) async -> Void

public struct NativeRecipeCookbookEntityIndexPurgeRequest: Equatable, Sendable {
    public let identifiers: [String]
    public let domainIdentifiers: [String]
    public let accountID: String?
    public let environment: NativeCacheEnvironment?

    public init(
        identifiers: [String],
        domainIdentifiers: [String],
        accountID: String? = nil,
        environment: NativeCacheEnvironment? = nil
    ) {
        self.identifiers = identifiers
        self.domainIdentifiers = domainIdentifiers
        self.accountID = accountID
        self.environment = environment
    }

    public var isEmpty: Bool {
        identifiers.isEmpty && domainIdentifiers.isEmpty
    }
}

public typealias NativeRecipeCookbookEntityIndexPurgeOperation = @Sendable (_ request: NativeRecipeCookbookEntityIndexPurgeRequest) async -> Void
/// Removes everything this app has in Spotlight, whoever it belonged to.
public typealias NativeSpotlightClearOperation = @Sendable () async -> Void
public typealias NativeTelemetryReportOperation = @Sendable (_ event: NativeTelemetryEvent, _ configuration: APIClientConfiguration) async -> Void

public enum NativeLiveAppBootstrapMode: Equatable, Sendable {
    case liveFirst
    case restoreCacheOnly
}

public struct NativeLiveAppStoreDependencies {
    public let authSessionRepository: NativeAuthSessionRepository
    public let cacheStore: NativeDurableCacheStore
    public let syncStore: any NativeSyncStore
    public let syncEngine: NativeSyncEngine
    public let syncTriggerCoordinator: NativeSyncTriggerCoordinator
    public let appStateStoreProvider: @MainActor () -> NativeAppStateStore?
    public let configuration: APIClientConfiguration
    public let cacheEnvironment: NativeCacheEnvironment
    public let fixtureFallbackPolicy: NativeFixtureFallbackPolicy
    public let recipeEditorAPITransport: @Sendable (any APIAuthenticationRefresher) -> any SpoonjoyAPITransport
    public let settingsSurfaceFetch: NativeSettingsSurfaceFetchOperation?
    /// Reads the cook's Saved after each sync. Without it, Saved is what this device knows is in their cookbooks.
    public let savedRecipesFetch: NativeSavedRecipesFetchOperation?
    public let stagedMediaDirectory: NativeStagedMediaDirectory?
    public let shoppingEntityIndexPurge: NativeShoppingEntityIndexPurgeOperation
    public let spoonEntityIndexPurge: NativeSpoonEntityIndexPurgeOperation
    public let captureDraftEntityIndexPurge: NativeCaptureDraftEntityIndexPurgeOperation
    public let chefProfileEntityIndexPurge: NativeChefProfileEntityIndexPurgeOperation
    public let recipeCookbookEntityIndexPurge: NativeRecipeCookbookEntityIndexPurgeOperation
    public let spotlightClear: NativeSpotlightClearOperation
    public let nativeTelemetryReport: NativeTelemetryReportOperation
    public let nativeTelemetryMetadata: NativeTelemetryAppMetadata
    public let bootstrapMode: NativeLiveAppBootstrapMode
    /// Makes the client that exchanges cook progress with the server, for a signed-in configuration.
    public let cookSessionClient: @Sendable (APIClientConfiguration) -> any CookSessionClient
    /// How long a change to cook progress waits for more changes before a sync is requested.
    public let cookSessionPushDelay: Duration
    /// The app's pause: a tap on an ingredient, then another, then a step go together.
    public static let standardCookSessionPushDelay: Duration = .milliseconds(800)
    /// Makes the transport that reads the meal plan, with a refresher for an expired session. Nil reads no plan.
    public let mealPlanTransport: (@Sendable (any APIAuthenticationRefresher) -> any SpoonjoyAPITransport)?
    /// The same for the cook's households. Nil reads none.
    public let householdTransport: (@Sendable (any APIAuthenticationRefresher) -> any SpoonjoyAPITransport)?
    /// Makes the transport that reads and saves the cook's layout choices. Nil keeps them on this device.
    public let recipeLayoutTransport: (@Sendable (any APIAuthenticationRefresher) -> any SpoonjoyAPITransport)?
    /// The features the server has switched off (`NativeKillSwitchCenter.current`), read each time a feature starts.
    public let killSwitches: @Sendable () -> NativeKillSwitches
    /// This device's registration with Apple, shared by every store in the app. Nil where there is no device to register.
    public let deviceNotifications: NativeDeviceNotifications?
    /// Waits out an add's time limit (`ShoppingMutationCoordinator.addTimeout`). Nil waits in real time.
    public let shoppingAddLimit: ShoppingMutationCoordinator.Sleep?
    /// Who this device was told to forget, shared by every window that saves to the same files.
    public let forgottenPeople: NativeForgottenPeople
    public let now: @Sendable () -> Date

    public init(
        authSessionRepository: NativeAuthSessionRepository,
        cacheStore: NativeDurableCacheStore,
        syncStore: any NativeSyncStore,
        syncEngine: NativeSyncEngine,
        syncTriggerCoordinator: NativeSyncTriggerCoordinator,
        appStateStoreProvider: @escaping @MainActor () -> NativeAppStateStore?,
        configuration: APIClientConfiguration,
        cacheEnvironment: NativeCacheEnvironment,
        fixtureFallbackPolicy: NativeFixtureFallbackPolicy = .disabledInProduction,
        recipeEditorAPITransport: @escaping @Sendable (any APIAuthenticationRefresher) -> any SpoonjoyAPITransport = { refresher in
            URLSessionAPITransport(authenticationRefresher: refresher)
        },
        settingsSurfaceFetch: NativeSettingsSurfaceFetchOperation? = nil,
        savedRecipesFetch: NativeSavedRecipesFetchOperation? = nil,
        stagedMediaDirectory: NativeStagedMediaDirectory? = nil,
        shoppingEntityIndexPurge: @escaping NativeShoppingEntityIndexPurgeOperation = { _ in },
        spoonEntityIndexPurge: @escaping NativeSpoonEntityIndexPurgeOperation = { _ in },
        captureDraftEntityIndexPurge: @escaping NativeCaptureDraftEntityIndexPurgeOperation = { _ in },
        chefProfileEntityIndexPurge: @escaping NativeChefProfileEntityIndexPurgeOperation = { _ in },
        recipeCookbookEntityIndexPurge: @escaping NativeRecipeCookbookEntityIndexPurgeOperation = { _ in },
        spotlightClear: @escaping NativeSpotlightClearOperation = {},
        nativeTelemetryReport: @escaping NativeTelemetryReportOperation = { _, _ in },
        nativeTelemetryMetadata: NativeTelemetryAppMetadata = .unknown,
        bootstrapMode: NativeLiveAppBootstrapMode = .liveFirst,
        cookSessionClient: @escaping @Sendable (APIClientConfiguration) -> any CookSessionClient = { configuration in
            URLSessionCookSessionClient(configuration: configuration)
        },
        cookSessionPushDelay: Duration = NativeLiveAppStoreDependencies.standardCookSessionPushDelay,
        mealPlanTransport: (@Sendable (any APIAuthenticationRefresher) -> any SpoonjoyAPITransport)? = nil,
        householdTransport: (@Sendable (any APIAuthenticationRefresher) -> any SpoonjoyAPITransport)? = nil,
        recipeLayoutTransport: (@Sendable (any APIAuthenticationRefresher) -> any SpoonjoyAPITransport)? = nil,
        killSwitches: @escaping @Sendable () -> NativeKillSwitches = { .allOn },
        deviceNotifications: NativeDeviceNotifications? = nil,
        shoppingAddLimit: ShoppingMutationCoordinator.Sleep? = nil,
        forgottenPeople: NativeForgottenPeople = NativeForgottenPeople(),
        now: @escaping @Sendable () -> Date
    ) {
        self.authSessionRepository = authSessionRepository
        self.cacheStore = cacheStore
        self.syncStore = syncStore
        self.syncEngine = syncEngine
        self.syncTriggerCoordinator = syncTriggerCoordinator
        self.appStateStoreProvider = appStateStoreProvider
        self.configuration = configuration
        self.cacheEnvironment = cacheEnvironment
        self.fixtureFallbackPolicy = fixtureFallbackPolicy
        self.recipeEditorAPITransport = recipeEditorAPITransport
        self.settingsSurfaceFetch = settingsSurfaceFetch
        self.savedRecipesFetch = savedRecipesFetch
        self.stagedMediaDirectory = stagedMediaDirectory
        self.shoppingEntityIndexPurge = shoppingEntityIndexPurge
        self.spoonEntityIndexPurge = spoonEntityIndexPurge
        self.captureDraftEntityIndexPurge = captureDraftEntityIndexPurge
        self.chefProfileEntityIndexPurge = chefProfileEntityIndexPurge
        self.recipeCookbookEntityIndexPurge = recipeCookbookEntityIndexPurge
        self.spotlightClear = spotlightClear
        self.nativeTelemetryReport = nativeTelemetryReport
        self.nativeTelemetryMetadata = nativeTelemetryMetadata
        self.bootstrapMode = bootstrapMode
        self.cookSessionClient = cookSessionClient
        self.cookSessionPushDelay = cookSessionPushDelay
        self.mealPlanTransport = mealPlanTransport
        self.householdTransport = householdTransport
        self.recipeLayoutTransport = recipeLayoutTransport
        self.killSwitches = killSwitches
        self.deviceNotifications = deviceNotifications
        self.shoppingAddLimit = shoppingAddLimit
        self.forgottenPeople = forgottenPeople
        self.now = now
    }
}

public struct NativeQueuedMutationBatchResult: Equatable, Sendable {
    public let submittedClientMutationIDs: [String]
    public let drainedClientMutationIDs: [String]
    public let remainingSubmittedClientMutationIDs: [String]
    public let submittedConflicts: [NativeSyncConflict]
    /// What each submitted `planShop` the server took came to, by `clientMutationID`.
    public let planShopAnswers: [String: MealPlanShopAnswer]

    public init(
        submittedClientMutationIDs: [String],
        drainedClientMutationIDs: [String],
        remainingSubmittedClientMutationIDs: [String],
        submittedConflicts: [NativeSyncConflict],
        planShopAnswers: [String: MealPlanShopAnswer] = [:]
    ) {
        self.submittedClientMutationIDs = submittedClientMutationIDs
        self.drainedClientMutationIDs = drainedClientMutationIDs
        self.remainingSubmittedClientMutationIDs = remainingSubmittedClientMutationIDs
        self.submittedConflicts = submittedConflicts
        self.planShopAnswers = planShopAnswers
    }

    /// True when a submitted recipe edit is held because the recipe was changed elsewhere too. The recipe
    /// page's banner shows both versions for the cook to choose, and the edits queued behind it wait there.
    public var holdsRecipeEditChoice: Bool {
        submittedConflicts.contains { conflict in
            if case .recipeEdit = conflict.kind {
                return true
            }
            return false
        }
    }
}

public enum NativeAppBootstrapState {
    case signedOut(NativeShellContentState)
    case restoringCache(NativeShellContentState)
    case liveSynced(NativeShellContentState)
    case offlineStale(NativeShellContentState)
    case queuedWork(NativeShellContentState)
    case conflict(NativeShellContentState)
    case blocker(NativeShellContentState)
    case destructiveConfirmation(NativeShellContentState)
    case syncFailed(NativeShellContentState, message: String)

    public var contentState: NativeShellContentState {
        switch self {
        case .signedOut(let contentState),
             .restoringCache(let contentState),
             .liveSynced(let contentState),
             .offlineStale(let contentState),
             .queuedWork(let contentState),
             .conflict(let contentState),
             .blocker(let contentState),
             .destructiveConfirmation(let contentState):
            contentState
        case .syncFailed(let contentState, _):
            contentState
        }
    }

    public func replacingContent(_ contentState: NativeShellContentState) -> NativeAppBootstrapState {
        switch self {
        case .signedOut:
            .signedOut(contentState)
        case .restoringCache:
            .restoringCache(contentState)
        case .liveSynced:
            .liveSynced(contentState)
        case .offlineStale:
            .offlineStale(contentState)
        case .queuedWork:
            .queuedWork(contentState)
        case .conflict:
            .conflict(contentState)
        case .blocker:
            .blocker(contentState)
        case .destructiveConfirmation:
            .destructiveConfirmation(contentState)
        case .syncFailed(_, let message):
            .syncFailed(contentState, message: message)
        }
    }

    /// Settings for the page outside the kitchen. On the sign-in screen a refused session can still be on this device:
    /// no account request would be accepted, so that page offers signing out of it and nothing else of the account's.
    public var settingsSurfaceViewModel: SettingsSurfaceViewModel {
        if case .signedOut(let contentState) = self, contentState.authSessionState != .signedOut {
            return contentState.settingsWithoutAccount(sessionEnded: true, now: Date.init)
        }
        return contentState.settingsSurfaceViewModel
    }
}

public struct NativeCachedProfile: Equatable, Sendable {
    public let profile: ProfileSummary
    public let source: ProfileSurfaceDataSource

    public init(profile: ProfileSummary, source: ProfileSurfaceDataSource) {
        self.profile = profile
        self.source = source
    }
}

public struct NativeShellContentState {
    public let recipes: [Recipe]
    public let cookbooks: [Cookbook]
    /// The cook's Saved with the changes waiting to be sent, or nil when the server has never sent it (one from before
    /// Saved had an API, or a first launch).
    public let savedRecipes: SavedRecipes?
    /// The server answered that it has no Saved, so the cook's cookbooks are all there is.
    public let serverHasNoSavedRecipes: Bool
    /// A sync that will ask for Saved is running, and nothing is known of it yet.
    public let isReadingSavedRecipes: Bool
    public let cachedProfiles: [NativeCachedProfile]
    /// The cook's tags, categories and tools. Nil until they are first read, and on a server that has none.
    public let organizers: KitchenOrganizers?
    public let kitchen: KitchenFixtureState
    public let shoppingList: ShoppingListState?
    /// The meal plan with the changes still queued made to it. Nil until it was read or something was planned here.
    public let mealPlan: MealPlan?
    /// The cook's households with the changes still queued made to their lists. Nil until they were read.
    public let households: Households?
    public let captureDraft: CaptureDraft?
    /// How many captures wait behind `captureDraft`.
    public let waitingCaptureCount: Int
    /// Changes on this device that aren't this person's, as far as the app can tell. Settings says they are here.
    public let unclaimedChanges: NativeUnclaimedChanges
    public let cookProgressByRecipeID: [String: CookModeProgress]
    public let spoonCookLogDraftsByRecipeID: [String: SpoonCookLogDraftState]
    public let queuedMutations: [NativeQueuedMutation]
    public let syncConflicts: [NativeSyncConflict]
    public let searchResultsByScope: [SearchScope: [String]]
    public let searchSurfaceSnapshots: [SearchSurfaceCacheSnapshot]
    public let authSessionState: NativeAuthSessionState
    public let environment: NativeCacheEnvironment
    public let configuration: APIClientConfiguration
    public let offlineIndicatorState: OfflineIndicatorState
    public let settingsSurfaceData: SettingsSurfaceData?
    public let notificationAPNsSurfaceData: NotificationAPNsSurfaceData?
    /// When the app last finished a real sync with the server, or nil if it never has. Surfaces that have no
    /// per-record freshness of their own derive "out of date" from this, not from a placeholder.
    public let lastSyncedAt: Date?
    /// True while the server has refused the stored session for good. The cached kitchen and its unsynced
    /// work stay in place under the same account (`authSessionState` keeps the stored session); only syncing
    /// stops, until the chef signs in again.
    public let isSessionExpired: Bool
    /// True when the file of changes the server hadn't had yet was damaged, until the person has seen that said.
    public let unsentChangesMayBeMissing: Bool
    public static let unsentChangesNotice = "Some changes that hadn't synced may be missing. The file they were saved in is damaged. Spoonjoy kept a copy."

    public func recipe(id: String) -> Recipe? {
        recipes.first { $0.id == id }
    }

    public var currentChefID: String? {
        trustedAccountID
    }

    /// My Recipes with `filter`, before any search.
    public func myRecipesCatalog(filteredBy filter: OrganizerFilter) -> RecipeCatalogPage {
        let page = myRecipesCatalog
        return organizers.map { personalRecipeCatalogPage(rows: filter.applied(to: page.rows, organizers: $0)) } ?? page
    }

    public var myRecipesCatalog: RecipeCatalogPage {
        guard let currentChefID else {
            return personalRecipeCatalogPage(rows: [])
        }

        return personalRecipeCatalogPage(
            rows: recipes
                .filter { $0.chef.id == currentChefID }
                .map(RecipeSummary.init(recipe:))
        )
    }

    /// The cookbooks, each with the recipes this device knows are in it.
    public var cookbooksWithKnownRecipes: [Cookbook] {
        cookbooks.withKnownRecipes(from: recipes, saved: savedRecipes)
    }

    public var savedRecipesCatalog: RecipeCatalogPage {
        guard let currentChefID else {
            // A new sign-in has no account ID until its first sync, so what the cook saved isn't known yet.
            return personalRecipeCatalogPage(rows: [], whileIncomplete: authSessionState == .signedOut
                ? nil
                : whileSavedIsIncomplete(cookbooksHoldRecipes: false, knowsEveryRecipeInCookbooks: false))
        }

        if let savedRecipes {
            return personalRecipeCatalogPage(rows: savedRecipes.recipes.map(\.summary))
        }

        // Without the server's list, show what this device knows.
        let shelves = cookbooksWithKnownRecipes.filter { $0.chef.id == currentChefID }
        var seenRecipeIDs = Set<String>()
        return personalRecipeCatalogPage(
            rows: shelves.flatMap(\.recipes).filter { seenRecipeIDs.insert($0.id).inserted },
            whileIncomplete: whileSavedIsIncomplete(
                cookbooksHoldRecipes: shelves.contains { $0.recipeCount > 0 || !$0.recipes.isEmpty },
                knowsEveryRecipeInCookbooks: shelves.allSatisfy { $0.recipes.count >= $0.recipeCount }
            )
        )
    }

    /// A recipe can be kept in Saved and in no cookbook, so cookbooks are the whole of it only on a server without Saved.
    private func whileSavedIsIncomplete(cookbooksHoldRecipes: Bool, knowsEveryRecipeInCookbooks: Bool) -> RecipeCatalogEmptyState? {
        if serverHasNoSavedRecipes, knowsEveryRecipeInCookbooks {
            return nil
        }
        if isReadingSavedRecipes {
            return .loadingSaved
        }
        return cookbooksHoldRecipes ? .savedNotLoaded : .savedNotLoadedAndCookbooksEmpty
    }

    private func personalRecipeCatalogPage(rows: [RecipeSummary], whileIncomplete: RecipeCatalogEmptyState? = nil) -> RecipeCatalogPage {
        RecipeCatalogPage(
            query: nil,
            limit: max(48, rows.count),
            cursor: nil,
            nextCursor: nil,
            hasMore: false,
            whileIncomplete: whileIncomplete,
            rows: rows,
            source: recipeCatalogSource
        )
    }

    public var settingsViewModel: SettingsViewModel {
        SettingsViewModel(
            settings: SettingsState(
                auth: authState,
                environment: spoonjoyEnvironment,
                offline: offlineState,
                preferredCookModeTextSize: .large
            ),
            offlineIndicatorDisplay: offlineIndicatorState.display,
            authSessionState: authSessionState,
            environmentSwitcher: environment,
            dismissOfflineIndicator: OfflineIndicatorDismissCommand(
                id: "dismiss-\(environment.rawValue)",
                title: "Hide offline status"
            )
        )
    }

    public var settingsSurfaceViewModel: SettingsSurfaceViewModel {
        settingsSurfaceViewModel(now: Date.init)
    }

    /// Settings as of `now`, which judges how old the saved kitchen is. Tests pass a fixed clock.
    public func settingsSurfaceViewModel(now: @escaping @Sendable () -> Date) -> SettingsSurfaceViewModel {
        if let settingsSurfaceData {
            return SettingsSurfaceViewModel(
                data: settingsSurfaceData,
                queuedMutations: queuedMutations,
                conflicts: syncConflicts,
                connectivity: offlineIndicatorState.display == .offline ? .offline : .online,
                secureHandoffRoutes: SettingsSecureHandoffRoutes(baseURL: configuration.baseURL),
                now: now,
                unclaimedChanges: unclaimedChanges
            )
        }

        // A new session has no account ID until its first sync ends, and is signed in all the same.
        guard authSessionState != .signedOut else {
            return SettingsSurfaceViewModel.signedOut(
                environment: environment,
                offline: offlineState,
                secureHandoffRoutes: SettingsSecureHandoffRoutes(baseURL: configuration.baseURL),
                unclaimedChanges: unclaimedChanges
            )
        }

        return settingsWithoutAccount(sessionEnded: isSessionExpired, now: now)
    }

    fileprivate func settingsWithoutAccount(sessionEnded: Bool, now: @escaping @Sendable () -> Date) -> SettingsSurfaceViewModel {
        let data = SettingsSurfaceData(
            account: nil,
            notifications: nil,
            apiTokens: [],
            oauthConnections: [],
            environment: environment,
            offline: .unavailable,
            source: .cache(lastValidatedAt: lastSyncedAt ?? .distantPast)
        )
        return SettingsSurfaceViewModel(
            data: data,
            queuedMutations: queuedMutations,
            conflicts: syncConflicts,
            connectivity: offlineIndicatorState.display == .offline ? .offline : .online,
            secureHandoffRoutes: SettingsSecureHandoffRoutes(baseURL: configuration.baseURL),
            now: now,
            accountNotLoaded: true,
            sessionEnded: sessionEnded,
            unclaimedChanges: unclaimedChanges,
            unnamedSession: authSessionState.session.flatMap { $0.accountID == nil ? $0 : nil },
            hasDrafts: captureDraft != nil || !spoonCookLogDraftsByRecipeID.isEmpty
        )
    }

    public var notificationAPNsSurfaceViewModel: NotificationAPNsSurfaceViewModel? {
        guard let data = notificationAPNsSurfaceData else {
            return nil
        }
        return NotificationAPNsSurfaceViewModel(
            data: data,
            queuedMutations: queuedMutations,
            connectivity: offlineIndicatorState.display == .offline ? .offline : .online,
            now: Date.init
        )
    }

    public var searchSurfaceViewModel: SearchSurfaceViewModel {
        performSearch(SearchState())
    }

    public func performSearch(_ state: SearchState) -> SearchSurfaceViewModel {
        let page = searchSurfacePage(for: state)
        return SearchSurfaceViewModel(
            page: page,
            state: state,
            context: searchSurfaceContext,
            offlineIndicator: searchSurfaceSevereOfflineIndicator ?? page.offlineIndicator(now: Date())
        )
    }

    public func performSearch(
        page: SearchSurfacePage,
        state: SearchState
    ) -> SearchSurfaceViewModel {
        SearchSurfaceViewModel(
            page: page,
            state: state,
            context: searchSurfaceContext,
            offlineIndicator: searchSurfaceSevereOfflineIndicator ?? page.offlineIndicator(now: Date())
        )
    }

    public func performSearch(
        error: SearchSurfaceRepositoryError,
        state: SearchState,
        cachedPage: SearchSurfacePage?
    ) -> SearchSurfaceViewModel {
        return SearchSurfaceViewModel(
            error: error,
            state: state,
            cachedPage: cachedPage,
            context: searchSurfaceContext,
            offlineIndicator: searchSurfaceSevereOfflineIndicator,
            now: Date.init
        )
    }

    public var searchSurfaceIdentity: String {
        "\(environment.rawValue)|\(searchSurfaceAccountID)|\(searchSurfaceContext.isAuthenticated)|\(searchSurfaceContext.canReadShoppingList)|\(searchSurfaceSeverityIdentity)"
    }

    public var spotlightIndexScope: SpotlightIndexScope? {
        trustedAccountID.map { SpotlightIndexScope(accountID: $0, environment: environment) }
    }

    public var profileGraphRepository: (any ProfileChefGraphSurfaceRepository)? {
        guard let profileResult = firstProfileSurfaceResult else {
            return nil
        }
        return SnapshotProfileChefGraphSurfaceRepository(
            profileResult: profileResult,
            graphPages: profileGraphPages(profileResult: profileResult)
        )
    }

    public func profileGraphPages(profileResult result: ProfileSurfaceResult) -> [ProfileGraphPage] {
        let graphProfile = ProfileGraphProfile(
            id: result.data.profile.id,
            username: result.data.profile.username,
            href: result.data.profile.href,
            canonicalURL: result.data.profile.canonicalURL
        )
        let fellowChefs = fellowChefRows(chefID: result.data.profile.id)
        let kitchenVisitors = kitchenVisitorRows(chefID: result.data.profile.id)
        return [
            ProfileGraphPage(
                profile: graphProfile,
                direction: .fellowChefs,
                page: 1,
                pageSize: 50,
                total: fellowChefs.count,
                nextCursor: nil,
                rows: fellowChefs,
                source: result.source,
                emptyState: fellowChefs.isEmpty ? ProfileGraphPage.emptyState(for: .fellowChefs) : nil
            ),
            ProfileGraphPage(
                profile: graphProfile,
                direction: .kitchenVisitors,
                page: 1,
                pageSize: 50,
                total: kitchenVisitors.count,
                nextCursor: nil,
                rows: kitchenVisitors,
                source: result.source,
                emptyState: kitchenVisitors.isEmpty ? ProfileGraphPage.emptyState(for: .kitchenVisitors) : nil
            )
        ]
    }

    private func fellowChefRows(chefID: String) -> [ProfileGraphRow] {
        let aggregates = recipes.reduce(into: [String: NativeProfileGraphAggregate]()) { partial, recipe in
            guard recipe.chef.id != chefID else {
                return
            }
            recipe.recentSpoons.forEach { spoon in
                guard spoon.chef.id == chefID, spoon.deletedAt == nil else {
                    return
                }
                partial.recordSpoon(for: recipe.chef, at: Self.profileRecentSpoonSortKey(spoon))
            }
        }
        return graphRows(from: aggregates)
    }

    private func kitchenVisitorRows(chefID: String) -> [ProfileGraphRow] {
        let aggregates = recipes
            .filter { $0.chef.id == chefID }
            .reduce(into: [String: NativeProfileGraphAggregate]()) { partial, recipe in
                recipe.recentSpoons.forEach { spoon in
                    guard spoon.chef.id != chefID, spoon.deletedAt == nil else {
                        return
                    }
                    partial.recordSpoon(for: spoon.chef, at: Self.profileRecentSpoonSortKey(spoon))
                }
            }
        return graphRows(from: aggregates)
    }

    private func graphRows(from aggregates: [String: NativeProfileGraphAggregate]) -> [ProfileGraphRow] {
        aggregates.values
            .sorted { lhs, rhs in
                if lhs.latestInteractionAt != rhs.latestInteractionAt {
                    return lhs.latestInteractionAt > rhs.latestInteractionAt
                }
                return lhs.chef.id > rhs.chef.id
            }
            .map(profileGraphRow)
    }

    private func profileGraphRow(aggregate: NativeProfileGraphAggregate) -> ProfileGraphRow {
        let link = Self.profileLink(username: aggregate.chef.username)
        return ProfileGraphRow(
            chefID: aggregate.chef.id,
            username: aggregate.chef.username,
            photoURL: aggregate.chef.photoURL,
            href: link.href,
            canonicalURL: link.canonicalURL,
            interactionCounts: ProfileGraphInteractionCounts(spoons: aggregate.spoons, forks: 0, cookbookSaves: 0),
            latestInteractionAt: aggregate.latestInteractionAt
        )
    }

    public var profileSurfaceViewModel: ProfileViewModel? {
        guard let profileResult = firstProfileSurfaceResult else {
            return nil
        }
        return ProfileViewModel(
            result: profileResult,
            context: ProfileSurfaceContext(currentChefID: trustedAccountID),
            queuedMutations: queuedMutations,
            conflicts: syncConflicts,
            connectivity: offlineIndicatorState.display == .offline ? .offline : .online,
            now: Date.init
        )
    }

    public var recipeCatalog: RecipeCatalogPage {
        RecipeCatalogPage(
            query: nil,
            limit: max(48, recipes.count),
            cursor: nil,
            nextCursor: nil,
            hasMore: false,
            rows: recipes.map(RecipeSummary.init(recipe:)),
            source: recipeCatalogSource
        )
    }

    private var firstProfileSurfaceResult: ProfileSurfaceResult? {
        guard let profile = firstProfileCandidate else {
            return nil
        }
        return profileSurfaceResult(identifier: profile.profile.id)
    }

    public var searchSurfaceContext: SearchSurfaceContext {
        switch authSessionState {
        case .signedOut:
            return SearchSurfaceContext(isAuthenticated: false, canReadShoppingList: false)
        case .authenticated(let session), .refreshRequired(let session):
            let scopes = Set(session.scope.split(separator: " ").map(String.init))
            let shoppingReadScopes: Set<String> = ["shopping_list:read", "kitchen:read"]
            return SearchSurfaceContext(
                isAuthenticated: true,
                canReadShoppingList: !scopes.isDisjoint(with: shoppingReadScopes)
            )
        }
    }

    public func searchSurfacePage(for state: SearchState) -> SearchSurfacePage {
        if let snapshot = restoreSearchSurfaceSnapshot(state: state) {
            return snapshot.page(
                context: searchSurfaceContext,
                currentAccountID: trustedAccountID,
                source: .cache(serverRevision: snapshot.serverRevision, lastValidatedAt: snapshot.lastValidatedAt)
            )
        }

        let snapshot = SearchSurfaceCacheSnapshot(
            accountID: searchSurfaceAccountID,
            environment: environment,
            query: state.query,
            scope: state.scope,
            limit: 20,
            results: searchSurfaceResults(for: state),
            recentSearches: state.hasQuery ? [SearchSurfaceRecentQuery(query: state.query, scope: state.scope, lastSearchedAt: Date())] : [],
            serverRevision: latestSearchRevision,
            lastValidatedAt: Date()
        )
        return SearchSurfacePage(
            query: snapshot.query,
            scope: snapshot.scope,
            limit: snapshot.limit,
            isAuthenticated: searchSurfaceContext.isAuthenticated,
            results: snapshot.results,
            source: offlineIndicatorState.display == .synced
                ? .live(requestID: "native-shell-search", validatedAt: snapshot.lastValidatedAt)
                : .cache(serverRevision: snapshot.serverRevision, lastValidatedAt: snapshot.lastValidatedAt)
        )
    }

    private func restoreSearchSurfaceSnapshot(state: SearchState) -> SearchSurfaceCacheSnapshot? {
        guard state.hasQuery else {
            return nil
        }
        return searchSurfaceSnapshots.first { snapshot in
            snapshot.environment == environment &&
                snapshot.query == state.query &&
                snapshot.scope == state.scope &&
                snapshot.accountID == searchSurfaceAccountID
        }
    }

    private var searchSurfaceAccountID: String {
        switch authSessionState {
        case .signedOut:
            return "signed-out"
        case .authenticated(let session), .refreshRequired(let session):
            return session.savedWorkOwner
        }
    }

    private var searchSurfaceSevereOfflineIndicator: OfflineIndicatorState? {
        switch offlineIndicatorState.display {
        case .queuedWork, .syncFailure, .conflict, .blocker, .destructiveConfirmation:
            return offlineIndicatorState
        case .synced, .offline, .stale, .dismissed:
            return nil
        }
    }

    private var searchSurfaceSeverityIdentity: String {
        switch offlineIndicatorState.display {
        case .queuedWork(let count, let oldestClientMutationID):
            return "queued:\(count):\(oldestClientMutationID ?? "")"
        case .syncFailure(let errorID, let retryAfter):
            return "sync-failure:\(errorID):\(String(describing: retryAfter))"
        case .conflict(let recordID, let mutationID):
            return "conflict:\(recordID):\(mutationID)"
        case .blocker(let blocker):
            return "blocker:\(String(describing: blocker))"
        case .destructiveConfirmation(let actionID):
            return "destructive:\(actionID)"
        case .synced, .offline, .stale, .dismissed:
            return "informational"
        }
    }

    private var latestSearchRevision: NativeCacheServerRevision? {
        (recipes.map(\.updatedAt) + cookbooks.map(\.updatedAt) + [shoppingList?.updatedAt].compactMap { $0 })
            .max()
            .map(NativeCacheServerRevision.updatedAt)
    }

    private func searchSurfaceResults(for state: SearchState) -> [SearchSurfaceResult] {
        let chefRows = searchSurfaceChefResults()
        let shoppingRows = searchSurfaceContext.canReadShoppingList
            ? (shoppingList?.activeItems ?? []).map { item in Self.searchResult(item: item, chef: shoppingList?.chef) }
            : []
        let allRows = recipes.map(Self.searchResult(recipe:)) +
            cookbooks.map(Self.searchResult(cookbook:)) +
            chefRows +
            shoppingRows
        return allRows.filter { result in
            Self.searchResult(result, isVisibleIn: state.scope) &&
                Self.searchResult(result, matches: state.query)
        }
    }

    private func searchSurfaceChefResults() -> [SearchSurfaceResult] {
        let allChefs = recipes.map(\.chef) + cookbooks.map(\.chef) + [shoppingList?.chef].compactMap { $0 }
        var seenChefIDs = Set<String>()
        return allChefs.compactMap { chef in
            guard seenChefIDs.insert(chef.id).inserted else {
                return nil
            }
            return Self.searchResult(chef: chef)
        }
    }

    private static func searchResult(recipe: Recipe) -> SearchSurfaceResult {
        SearchSurfaceResult(
            type: .recipe,
            id: recipe.id,
            ownerID: recipe.chef.id,
            ownerUsername: recipe.chef.username,
            title: recipe.title,
            subtitle: recipe.description ?? "Recipe by \(recipe.chef.username)",
            snippet: recipe.servings,
            href: recipe.href,
            canonicalURL: recipe.canonicalURL,
            imageURL: recipe.coverImageURL,
            score: 0,
            metadata: [
                "chefUsername": .string(recipe.chef.username),
                "updatedAt": .string(recipe.updatedAt)
            ]
        )
    }

    private static func searchResult(cookbook: Cookbook) -> SearchSurfaceResult {
        SearchSurfaceResult(
            type: .cookbook,
            id: cookbook.id,
            ownerID: cookbook.chef.id,
            ownerUsername: cookbook.chef.username,
            title: cookbook.title,
            subtitle: "\(cookbook.recipeCount) \(cookbook.recipeCount == 1 ? "recipe" : "recipes")",
            snippet: "Cookbook by \(cookbook.chef.username)",
            href: cookbook.href,
            canonicalURL: cookbook.canonicalURL,
            imageURL: cookbook.cover.primaryImageURL,
            score: 0,
            metadata: [
                "chefUsername": .string(cookbook.chef.username),
                "recipeCount": .number(Double(cookbook.recipeCount)),
                "updatedAt": .string(cookbook.updatedAt)
            ]
        )
    }

    private static func searchResult(chef: ChefSummary) -> SearchSurfaceResult {
        let link = profileLink(username: chef.username)
        return SearchSurfaceResult(
            type: .chef,
            id: chef.id,
            ownerID: chef.id,
            ownerUsername: chef.username,
            title: chef.username,
            subtitle: "Chef",
            snippet: nil,
            href: link.href,
            canonicalURL: link.canonicalURL,
            imageURL: chef.photoURL,
            score: 0,
            metadata: [:]
        )
    }

    private static func searchResult(item: ShoppingListItem, chef: ChefSummary?) -> SearchSurfaceResult {
        SearchSurfaceResult(
            type: .shoppingListItem,
            id: item.id,
            ownerID: chef?.id,
            ownerUsername: chef?.username,
            title: item.name,
            subtitle: item.displayQuantity.isEmpty ? "Shopping list" : item.displayQuantity,
            snippet: item.categoryKey,
            href: "/shopping-list",
            canonicalURL: URL(string: "https://spoonjoy.app/shopping-list")!,
            imageURL: nil,
            score: 0,
            metadata: [
                "checked": .bool(item.checked),
                "categoryKey": item.categoryKey.map(JSONValue.string) ?? .null
            ]
        )
    }

    private static func searchResult(_ result: SearchSurfaceResult, isVisibleIn scope: SearchScope) -> Bool {
        switch (scope, result.type) {
        case (.all, _), (.recipes, .recipe), (.cookbooks, .cookbook), (.chefs, .chef), (.shoppingList, .shoppingListItem):
            return true
        default:
            return false
        }
    }

    private static func searchResult(_ result: SearchSurfaceResult, matches query: String) -> Bool {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else {
            return true
        }
        let searchableText = [
            result.title,
            result.subtitle,
            result.snippet,
            result.ownerUsername
        ]
            .compactMap { $0 }
            .joined(separator: " ")
        return searchableText.range(of: query, options: [.caseInsensitive, .diacriticInsensitive]) != nil
    }

    public func profileSurfaceResult(identifier: String) -> ProfileSurfaceResult? {
        guard let profile = profileCandidate(identifier: identifier) else {
            return nil
        }
        let chefID = profile.profile.id
        let chefRecipes = recipes.filter { $0.chef.id == chefID }
        let chefCookbooks = cookbooks.filter { $0.chef.id == chefID }
        let fellowChefs = fellowChefRows(chefID: chefID)
        let kitchenVisitors = kitchenVisitorRows(chefID: chefID)
        return ProfileSurfaceResult(
            data: ProfileSurfaceData(
                profile: profile.profile,
                isOwner: trustedAccountID == chefID,
                recipes: chefRecipes.map(profileRecipeSummary),
                cookbooks: chefCookbooks.map(profileCookbookSummary),
                recentSpoons: profileRecentSpoons(chefID: chefID),
                fellowChefsCount: fellowChefs.count,
                kitchenVisitorsCount: kitchenVisitors.count
            ),
            source: profile.source
        )
    }

    public func profileRecentSpoons(chefID: String) -> [ProfileRecentSpoon] {
        let matches: [(recipe: Recipe, spoon: RecipeDetailRecentSpoon)] = recipes.flatMap { recipe in
            recipe.recentSpoons.compactMap { spoon -> (recipe: Recipe, spoon: RecipeDetailRecentSpoon)? in
                guard spoon.chef.id == chefID, spoon.deletedAt == nil else {
                    return nil
                }
                return (recipe, spoon)
            }
        }
        return matches
            .sorted { lhs, rhs in
                let lhsKey = Self.profileRecentSpoonSortKey(lhs.spoon)
                let rhsKey = Self.profileRecentSpoonSortKey(rhs.spoon)
                if lhsKey != rhsKey {
                    return lhsKey > rhsKey
                }
                return lhs.spoon.id > rhs.spoon.id
            }
            .prefix(Self.profileRecentSpoonLimit)
            .map { recipe, spoon in
                ProfileRecentSpoon(
                    id: spoon.id,
                    cookedAt: spoon.cookedAt,
                    photoURL: spoon.photoURL,
                    note: spoon.note,
                    nextTime: spoon.nextTime,
                    chef: spoon.chef,
                    recipe: ProfileRecentSpoonRecipe(id: recipe.id, title: recipe.title, chefID: recipe.chef.id),
                    coverImageURL: recipe.coverImageURL,
                    coverProvenanceLabel: recipe.coverProvenanceLabel
                )
            }
    }

    private static let profileRecentSpoonLimit = 10

    private static func profileRecentSpoonSortKey(_ spoon: RecipeDetailRecentSpoon) -> String {
        if let cookedAt = spoon.cookedAt {
            return cookedAt
        }
        return spoon.createdAt
    }

    private var firstProfileCandidate: NativeCachedProfile? {
        if let trustedAccountID,
           let profile = profileCandidate(identifier: trustedAccountID) {
            return profile
        }
        return cachedProfiles.first ?? (recipes.first?.chef ?? cookbooks.first?.chef).map(profileCandidate(chef:))
    }

    private func profileCandidate(identifier: String) -> NativeCachedProfile? {
        let trimmed = identifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return nil
        }
        if let profile = cachedProfiles.first(where: { $0.profile.id == trimmed || $0.profile.username == trimmed }) {
            return profile
        }
        if let chef = profileChef(identifier: trimmed) {
            return profileCandidate(chef: chef)
        }
        return nil
    }

    private func profileCandidate(chef: ChefSummary) -> NativeCachedProfile {
        NativeCachedProfile(
            profile: Self.profileSummary(chef: chef),
            source: profileSurfaceSource
        )
    }

    private func profileChef(identifier: String) -> ChefSummary? {
        let chefs = recipes.map(\.chef) + cookbooks.map(\.chef)
        return chefs.first { $0.id == identifier || $0.username == identifier }
    }

    private func profileRecipeSummary(recipe: Recipe) -> ProfileRecipeSummary {
        ProfileRecipeSummary(
            id: recipe.id,
            title: recipe.title,
            description: recipe.description,
            servings: recipe.servings,
            coverImageURL: recipe.coverImageURL,
            coverProvenanceLabel: recipe.coverProvenanceLabel,
            href: recipe.href,
            canonicalURL: recipe.canonicalURL
        )
    }

    private func profileCookbookSummary(cookbook: Cookbook) -> ProfileCookbookSummary {
        ProfileCookbookSummary(
            id: cookbook.id,
            title: cookbook.title,
            recipeCount: cookbook.recipeCount,
            recipePreviews: cookbook.recipes.prefix(4).map { recipe in
                ProfileCookbookRecipePreview(
                    id: recipe.id,
                    title: recipe.title,
                    coverImageURL: recipe.coverImageURL,
                    coverProvenanceLabel: recipe.coverProvenanceLabel,
                    href: recipe.href,
                    canonicalURL: recipe.canonicalURL
                )
            },
            href: cookbook.href,
            canonicalURL: cookbook.canonicalURL
        )
    }

    private static func profileSummary(chef: ChefSummary) -> ProfileSummary {
        let link = profileLink(username: chef.username)
        return ProfileSummary(
            id: chef.id,
            username: chef.username,
            photoURL: chef.photoURL,
            joinedLabel: "Joined Spoonjoy",
            href: link.href,
            canonicalURL: link.canonicalURL
        )
    }

    private static func profileSummary(id: String, username: String, photoURL: URL? = nil, joinedLabel: String = "Joined Spoonjoy") -> ProfileSummary {
        let link = profileLink(username: username)
        return ProfileSummary(
            id: id,
            username: username,
            photoURL: photoURL,
            joinedLabel: joinedLabel,
            href: link.href,
            canonicalURL: link.canonicalURL
        )
    }

    private static func profileLink(username: String) -> (href: String, canonicalURL: URL) {
        ProfileSurfaceLinks.link(username: username)
    }

    /// The signed-in account, also while its session waits for a refresh.
    public var trustedAccountID: String? {
        switch authSessionState {
        case .authenticated(let session), .refreshRequired(let session):
            session.accountID
        case .signedOut:
            nil
        }
    }

    private var profileSurfaceSource: ProfileSurfaceDataSource {
        .cache(serverRevision: latestProfileRevision, lastValidatedAt: .distantPast)
    }

    private var latestProfileRevision: NativeCacheServerRevision? {
        (recipes.map(\.updatedAt) + cookbooks.map(\.updatedAt))
            .max()
            .map(NativeCacheServerRevision.updatedAt)
    }

    public func cookProgress(for recipeID: String) -> CookModeProgress? {
        cookProgressByRecipeID[recipeID]
    }

    public func spoonCookLogDraft(recipeID: String) -> SpoonCookLogDraftState? {
        spoonCookLogDraftsByRecipeID[recipeID]
    }

    func copy(
        recipes: [Recipe]? = nil,
        cookbooks: [Cookbook]? = nil,
        savedRecipes: SavedRecipes?? = nil,
        serverHasNoSavedRecipes: Bool? = nil,
        isReadingSavedRecipes: Bool? = nil,
        cachedProfiles: [NativeCachedProfile]? = nil,
        organizers: KitchenOrganizers? = nil,
        shoppingList: ShoppingListState? = nil,
        mealPlan: MealPlan? = nil,
        households: Households? = nil,
        captureDraft: CaptureDraft?? = nil,
        waitingCaptureCount: Int? = nil,
        unclaimedChanges: NativeUnclaimedChanges? = nil,
        cookProgressByRecipeID: [String: CookModeProgress]? = nil,
        spoonCookLogDraftsByRecipeID: [String: SpoonCookLogDraftState]? = nil,
        queuedMutations: [NativeQueuedMutation]? = nil,
        syncConflicts: [NativeSyncConflict]? = nil,
        searchSurfaceSnapshots: [SearchSurfaceCacheSnapshot]? = nil,
        environment: NativeCacheEnvironment? = nil,
        configuration: APIClientConfiguration? = nil,
        offlineIndicatorState: OfflineIndicatorState? = nil,
        settingsSurfaceData: SettingsSurfaceData?? = nil,
        notificationAPNsSurfaceData: NotificationAPNsSurfaceData?? = nil,
        authSessionState: NativeAuthSessionState? = nil,
        lastSyncedAt: Date?? = nil,
        isSessionExpired: Bool? = nil,
        unsentChangesMayBeMissing: Bool? = nil
    ) -> NativeShellContentState {
        NativeShellContentState(
            recipes: recipes ?? self.recipes,
            cookbooks: cookbooks ?? self.cookbooks,
            savedRecipes: savedRecipes ?? self.savedRecipes,
            serverHasNoSavedRecipes: serverHasNoSavedRecipes ?? self.serverHasNoSavedRecipes,
            isReadingSavedRecipes: isReadingSavedRecipes ?? self.isReadingSavedRecipes,
            cachedProfiles: cachedProfiles ?? self.cachedProfiles,
            organizers: organizers ?? self.organizers,
            kitchen: kitchen,
            shoppingList: shoppingList ?? self.shoppingList,
            mealPlan: mealPlan ?? self.mealPlan,
            households: households ?? self.households,
            captureDraft: captureDraft ?? self.captureDraft,
            waitingCaptureCount: waitingCaptureCount ?? self.waitingCaptureCount,
            unclaimedChanges: unclaimedChanges ?? self.unclaimedChanges,
            cookProgressByRecipeID: cookProgressByRecipeID ?? self.cookProgressByRecipeID,
            spoonCookLogDraftsByRecipeID: spoonCookLogDraftsByRecipeID ?? self.spoonCookLogDraftsByRecipeID,
            queuedMutations: queuedMutations ?? self.queuedMutations,
            syncConflicts: syncConflicts ?? self.syncConflicts,
            searchSurfaceSnapshots: searchSurfaceSnapshots ?? self.searchSurfaceSnapshots,
            authSessionState: authSessionState ?? self.authSessionState,
            environment: environment ?? self.environment,
            configuration: configuration ?? self.configuration,
            offlineIndicatorState: offlineIndicatorState ?? self.offlineIndicatorState,
            settingsSurfaceData: settingsSurfaceData ?? self.settingsSurfaceData,
            notificationAPNsSurfaceData: notificationAPNsSurfaceData ?? self.notificationAPNsSurfaceData,
            lastSyncedAt: lastSyncedAt ?? self.lastSyncedAt,
            isSessionExpired: isSessionExpired ?? self.isSessionExpired,
            unsentChangesMayBeMissing: unsentChangesMayBeMissing ?? self.unsentChangesMayBeMissing
        )
    }

#if DEBUG
    public func debugApplyingNotificationAPNsSurfaceData(
        _ notificationAPNsSurfaceData: NotificationAPNsSurfaceData
    ) -> NativeShellContentState {
        copy(notificationAPNsSurfaceData: .some(notificationAPNsSurfaceData))
    }

    public func debugApplyingSyncOverlay(
        conflicts: [NativeSyncConflict],
        conflictMutationID: String
    ) -> NativeShellContentState {
        let offlineIndicatorState = OfflineIndicatorState(
            display: .conflict(recordID: conflictMutationID, mutationID: conflictMutationID),
            dismissal: nil
        )
        return copy(syncConflicts: conflicts, offlineIndicatorState: offlineIndicatorState)
    }
#endif

    static func empty(
        authSessionState: NativeAuthSessionState,
        environment: NativeCacheEnvironment,
        configuration: APIClientConfiguration,
        offlineIndicatorState: OfflineIndicatorState
    ) -> NativeShellContentState {
        NativeShellContentState(
            recipes: [],
            cookbooks: [],
            cachedProfiles: [],
            organizers: nil,
            kitchen: KitchenFixtureState(
                status: .bootstrap,
                leadObject: .recipe(id: "live-empty", title: "Spoonjoy"),
                primaryAction: .startCookMode(recipeID: "live-empty"),
                counts: KitchenCounts(recipes: 0, cookbooks: 0, shoppingItems: 0),
                offlineRestore: OfflineRestoreMetadata(snapshotID: "live-empty", includesShoppingList: false)
            ),
            shoppingList: nil,
            captureDraft: nil,
            cookProgressByRecipeID: [:],
            spoonCookLogDraftsByRecipeID: [:],
            queuedMutations: [],
            syncConflicts: [],
            searchSurfaceSnapshots: [],
            authSessionState: authSessionState,
            environment: environment,
            configuration: configuration,
            offlineIndicatorState: offlineIndicatorState,
            settingsSurfaceData: nil,
            notificationAPNsSurfaceData: nil
        )
    }

#if DEBUG
    public static func debugShoppingFixture(_ shoppingList: ShoppingListState) -> NativeShellContentState {
        empty(
            authSessionState: .signedOut,
            environment: .production,
            configuration: .spoonjoyProduction,
            offlineIndicatorState: OfflineIndicatorState(display: .synced, dismissal: nil)
        ).copy(shoppingList: shoppingList)
    }
#endif

    static func restored(
        cacheSnapshot: NativeDurableCacheSnapshot,
        syncSnapshot: NativeSyncSnapshot,
        appSnapshot: NativeAppSnapshot?,
        authSessionState: NativeAuthSessionState,
        configuration: APIClientConfiguration,
        optimisticMutations: [NativeQueuedMutation] = [],
        offlineIndicatorState: OfflineIndicatorState
    ) -> NativeShellContentState {
        let cachedRecipes = restoredRecipes(cacheSnapshot: cacheSnapshot, syncSnapshot: syncSnapshot)
        let cachedCookbooks = restoredCookbooks(cacheSnapshot: cacheSnapshot, syncSnapshot: syncSnapshot)
        let (recipes, cookbooks) = (optimisticMutations + syncSnapshot.queue.mutations).applyingOptimistically(
            toRecipes: cachedRecipes,
            cookbooks: cachedCookbooks,
            saved: syncSnapshot.savedRecipes,
            fallbackChef: optimisticChef(authSessionState: authSessionState, recipes: cachedRecipes, cookbooks: cachedCookbooks)
        )
        let cachedProfiles = restoredProfiles(cacheSnapshot: cacheSnapshot, syncSnapshot: syncSnapshot)
        let shoppingList = restoredShoppingList(
            cacheSnapshot: cacheSnapshot,
            syncSnapshot: syncSnapshot,
            appSnapshot: appSnapshot,
            recipes: recipes,
            authSessionState: authSessionState,
            optimisticMutations: optimisticMutations
        )
        let captureDraft = restoredCaptureDraft(cacheSnapshot: cacheSnapshot, appSnapshot: appSnapshot)
        let cookProgressByRecipeID = restoredCookProgress(cacheSnapshot: cacheSnapshot, appSnapshot: appSnapshot)
        let spoonCookLogDraftsByRecipeID = appSnapshot?.spoonCookLogDraftsByRecipeID ?? [:]
        let settingsSurfaceData = restoredSettingsSurfaceData(cacheSnapshot: cacheSnapshot)
        let notificationAPNsSurfaceData = restoreNotificationAPNsSnapshot(cacheSnapshot: cacheSnapshot)
        let searchSurfaceSnapshots = restoredSearchSurfaceSnapshots(cacheSnapshot: cacheSnapshot)
        return NativeShellContentState(
            recipes: recipes,
            cookbooks: cookbooks,
            savedRecipes: syncSnapshot.savedRecipes?.applying(optimisticMutations + syncSnapshot.queue.mutations, known: recipes),
            serverHasNoSavedRecipes: syncSnapshot.serverHasNoSavedRecipes,
            cachedProfiles: cachedProfiles,
            organizers: KitchenOrganizers.cached(in: syncSnapshot.cachedRecords)?.applying(syncSnapshot.queue.mutations),
            kitchen: restoredKitchen(
                cacheSnapshot: cacheSnapshot,
                recipes: recipes,
                cookbooks: cookbooks,
                shoppingList: shoppingList
            ),
            shoppingList: shoppingList,
            mealPlan: MealPlanSync.shownPlan(in: syncSnapshot),
            households: HouseholdSync.shown(in: syncSnapshot),
            captureDraft: captureDraft,
            waitingCaptureCount: appSnapshot?.waitingCaptures.count ?? 0,
            cookProgressByRecipeID: cookProgressByRecipeID,
            spoonCookLogDraftsByRecipeID: spoonCookLogDraftsByRecipeID,
            queuedMutations: syncSnapshot.queue.mutations,
            syncConflicts: syncSnapshot.queue.heldConflicts,
            searchSurfaceSnapshots: searchSurfaceSnapshots,
            authSessionState: authSessionState,
            environment: cacheSnapshot.environment,
            configuration: configuration,
            offlineIndicatorState: offlineIndicatorState,
            settingsSurfaceData: settingsSurfaceData,
            notificationAPNsSurfaceData: notificationAPNsSurfaceData,
            lastSyncedAt: date(from: syncSnapshot.checkpoint?.updatedAt)
        )
    }

    private static func restoredRecipes(
        cacheSnapshot: NativeDurableCacheSnapshot,
        syncSnapshot: NativeSyncSnapshot
    ) -> [Recipe] {
        let decoded = syncSnapshot.cachedRecords
            .filter { $0.kind == .recipe }
            .compactMap { decodedPayload(Recipe.self, from: $0.payload) }
        let decodedIDs = Set(decoded.map(\.id))
        let placeholders = cacheSnapshot.records.compactMap { record -> Recipe? in
            guard case .recipeDetail(let id, let title) = record.payload, !decodedIDs.contains(id) else {
                return nil
            }
            return placeholderRecipe(id: id, title: title, date: record.metadata.lastValidatedAt)
        }
        let syncedSpoonsByRecipeID = Dictionary(
            grouping: syncSnapshot.cachedRecords
                .filter { $0.kind == .spoon }
                .compactMap { decodedPayload(RecipeDetailRecentSpoon.self, from: $0.payload) },
            by: \.recipeID
        )
        let tombstonedSpoonIDs = Set(syncSnapshot.tombstones.compactMap { tombstone in
            tombstone.resourceType == .spoon ? tombstone.resourceID : nil
        })
        return (decoded + placeholders)
            .map { recipe in
                let syncedSpoons = syncedSpoonsByRecipeID[recipe.id] ?? []
                guard !syncedSpoons.isEmpty || !tombstonedSpoonIDs.isEmpty else {
                    return recipe
                }
                let retainedSummarySpoons = recipe.recentSpoons.filter { !tombstonedSpoonIDs.contains($0.id) }
                let restoredSpoons = syncedSpoons
                    .filter { !tombstonedSpoonIDs.contains($0.id) }
                    .reduce(retainedSummarySpoons) { $0.upsertingRestoredRecentSpoon($1) }
                guard restoredSpoons != recipe.recentSpoons else {
                    return recipe
                }
                return recipe.replacingRestoredRecentSpoons(restoredSpoons)
            }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    private static func optimisticRecipeChef(authSessionState: NativeAuthSessionState, recipes: [Recipe]) -> ChefSummary {
        optimisticChef(authSessionState: authSessionState, recipes: recipes, cookbooks: [])
    }

    private static func restoredCookbooks(
        cacheSnapshot: NativeDurableCacheSnapshot,
        syncSnapshot: NativeSyncSnapshot
    ) -> [Cookbook] {
        let decoded = syncSnapshot.cachedRecords
            .filter { $0.kind == .cookbook }
            .compactMap { decodedPayload(Cookbook.self, from: $0.payload) }
        let decodedIDs = Set(decoded.map(\.id))
        let placeholders = cacheSnapshot.records.compactMap { record -> Cookbook? in
            guard case .cookbookDetail(let id, let title) = record.payload, !decodedIDs.contains(id) else {
                return nil
            }
            return placeholderCookbook(id: id, title: title, date: record.metadata.lastValidatedAt)
        }
        return (decoded + placeholders).sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    private static func restoredProfiles(
        cacheSnapshot: NativeDurableCacheSnapshot,
        syncSnapshot: NativeSyncSnapshot
    ) -> [NativeCachedProfile] {
        var profilesByID = [String: NativeCachedProfile]()
        cacheSnapshot.records
            .compactMap(restoredProfile(cacheRecord:))
            .forEach { profilesByID[$0.profile.id] = $0 }
        syncSnapshot.cachedRecords
            .filter { $0.kind == .profile }
            .compactMap { restoredProfile(syncRecord: $0, checkpoint: syncSnapshot.checkpoint) }
            .forEach { profilesByID[$0.profile.id] = $0 }
        return profilesByID.values.sorted {
            $0.profile.username.localizedCaseInsensitiveCompare($1.profile.username) == .orderedAscending
        }
    }

    private static func restoredProfile(cacheRecord record: NativeCacheRecord) -> NativeCachedProfile? {
        guard case .profile(let id, let username) = record.payload,
              !id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        return NativeCachedProfile(
            profile: profileSummary(id: id, username: username),
            source: .cache(
                serverRevision: record.metadata.serverRevision,
                lastValidatedAt: record.metadata.lastValidatedAt
            )
        )
    }

    private static func restoredProfile(syncRecord record: NativeSyncCachedRecord, checkpoint: NativeSyncCheckpoint?) -> NativeCachedProfile? {
        let profile = (decodedPayload(ProfileSurfaceResult.self, from: record.payload)?.data.profile
            ?? decodedPayload(ProfileSurfaceData.self, from: record.payload)?.profile
            ?? decodedPayload(ProfileSummary.self, from: record.payload)
            ?? profileSummary(resourceID: record.resourceID, payload: record.payload))?
            .withNormalizedProfileLink()
        guard let profile else {
            return nil
        }
        return NativeCachedProfile(
            profile: profile,
            source: .cache(
                serverRevision: cacheServerRevision(from: record.serverRevision),
                lastValidatedAt: date(from: checkpoint?.updatedAt) ?? .distantPast
            )
        )
    }

    private static func profileSummary(resourceID: String, payload: JSONValue) -> ProfileSummary? {
        guard case .object(let fields) = payload,
              case .string(let username)? = fields["username"],
              !resourceID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !username.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        let photoURL: URL?
        if case .string(let photoURLRaw)? = fields["photoUrl"] {
            photoURL = URL(string: photoURLRaw)
        } else {
            photoURL = nil
        }
        let joinedLabel: String
        if case .string(let rawJoinedLabel)? = fields["joinedLabel"], !rawJoinedLabel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            joinedLabel = rawJoinedLabel
        } else {
            joinedLabel = "Joined Spoonjoy"
        }
        return profileSummary(id: resourceID, username: username, photoURL: photoURL, joinedLabel: joinedLabel)
    }

    private static func cacheServerRevision(from revision: NativeServerRevision?) -> NativeCacheServerRevision? {
        switch revision {
        case .updatedAt(let value):
            return .updatedAt(value)
        case .etag(let value):
            return .etag(value)
        case .tombstone(let value):
            return .localRevision(value)
        case .optimistic(let value):
            return .localRevision("optimistic:\(value)")
        case nil:
            return nil
        }
    }

    static func date(from isoString: String?) -> Date? {
        guard let isoString else {
            return nil
        }
        let fractionalFormatter = ISO8601DateFormatter()
        fractionalFormatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = fractionalFormatter.date(from: isoString) {
            return date
        }
        return ISO8601DateFormatter().date(from: isoString)
    }

    private static func optimisticChef(
        authSessionState: NativeAuthSessionState,
        recipes: [Recipe],
        cookbooks: [Cookbook]
    ) -> ChefSummary {
        if let chef = recipes.first?.chef ?? cookbooks.first?.chef {
            return chef
        }

        switch authSessionState {
        case .authenticated(let session), .refreshRequired(let session):
            return ChefSummary(id: session.accountID ?? "signed-out", username: "Spoonjoy")
        case .signedOut:
            return ChefSummary(id: "signed-out", username: "Spoonjoy")
        }
    }

    private static func restoredShoppingList(
        cacheSnapshot: NativeDurableCacheSnapshot,
        syncSnapshot: NativeSyncSnapshot,
        appSnapshot: NativeAppSnapshot?,
        recipes: [Recipe],
        authSessionState: NativeAuthSessionState,
        optimisticMutations: [NativeQueuedMutation]
    ) -> ShoppingListState? {
        let decodedItems = syncSnapshot.cachedRecords
            .filter { $0.kind == .shoppingItem }
            .compactMap { decodedPayload(ShoppingListItem.self, from: $0.payload) }
        let decodedIDs = Set(decodedItems.map(\.id))
        let durableItemIDs = cacheSnapshot.records.compactMap { record -> [String]? in
            guard case .shoppingList(let itemIDs, _) = record.payload else {
                return nil
            }
            return itemIDs
        }.flatMap { $0 }
        let fallbackItems = durableItemIDs.enumerated().compactMap { index, id -> ShoppingListItem? in
            guard !decodedIDs.contains(id) else {
                return nil
            }
            return ShoppingListItem(
                id: id,
                name: id,
                quantity: nil,
                unit: nil,
                checked: false,
                checkedAt: nil,
                deletedAt: nil,
                categoryKey: nil,
                iconKey: nil,
                sortIndex: index,
                updatedAt: NativeLiveAppStoreClock.isoString(cacheSnapshot.createdAt)
            )
        }
        let items = (decodedItems + fallbackItems).sorted { left, right in
            if left.sortIndex == right.sortIndex {
                return left.id < right.id
            }
            return left.sortIndex < right.sortIndex
        }
        let chef = recipes.first?.chef ?? ChefSummary(id: cacheSnapshot.accountID, username: "Spoonjoy")
        let baseShoppingList: ShoppingListState?
        if items.isEmpty {
            if let appShoppingList = appSnapshot?.shoppingList {
                // The saved copy is the list the shopping screen showed, which may already hold items queued adds
                // made. Drop every item made on this device: one whose add is still queued comes back once when the
                // queue is replayed below, and one whose add was discarded no longer belongs in the list.
                baseShoppingList = ShoppingListState(
                    id: appShoppingList.id,
                    chef: appShoppingList.chef,
                    items: appShoppingList.items.filter { !$0.id.hasPrefix("item_local_") },
                    nextCursor: appShoppingList.nextCursor,
                    updatedAt: appShoppingList.updatedAt
                )
            } else if let checkpoint = syncSnapshot.checkpoint {
                baseShoppingList = ShoppingListState(
                    id: "native-shopping-list",
                    chef: chef,
                    items: [],
                    nextCursor: checkpoint.shoppingCursor?.rawValue ?? "",
                    updatedAt: checkpoint.updatedAt
                )
            } else {
                baseShoppingList = nil
            }
        } else {
            let cursor = syncSnapshot.checkpoint?.shoppingCursor?.rawValue ?? cacheSnapshot.records.compactMap { record -> String? in
                guard case .shoppingList(_, let syncCursor) = record.payload else {
                    return nil
                }
                return syncCursor
            }.first ?? ""
            baseShoppingList = ShoppingListState(
                id: "native-shopping-list",
                chef: chef,
                items: items,
                nextCursor: cursor,
                updatedAt: syncSnapshot.checkpoint?.updatedAt ?? NativeLiveAppStoreClock.isoString(cacheSnapshot.createdAt)
            )
        }
        let fallbackChef = optimisticRecipeChef(authSessionState: authSessionState, recipes: recipes)
        return (optimisticMutations + syncSnapshot.queue.mutations).reduce(baseShoppingList) { shoppingList, mutation in
            mutation.applyingOptimisticShoppingMutation(
                to: shoppingList,
                recipes: recipes,
                fallbackChef: fallbackChef,
                now: mutation.createdAt
            )
        }
    }

    private static func restoredCaptureDraft(cacheSnapshot: NativeDurableCacheSnapshot, appSnapshot: NativeAppSnapshot?) -> CaptureDraft? {
        if let captureDraft = appSnapshot?.captureDraft {
            return captureDraft
        }
        for record in cacheSnapshot.records {
            guard case .captureDraft(let id, let source) = record.payload else {
                continue
            }
            let createdAt = NativeLiveAppStoreClock.isoString(record.metadata.fetchedAt)
            switch source {
            case .shareSheetURL(let url), .text(let url):
                if let draft = try? CaptureDraft.localText(id: id, rawText: url, createdAt: createdAt) {
                    return draft
                }
            case .imageAsset:
                continue
            }
        }
        return nil
    }

    private static func restoredCookProgress(
        cacheSnapshot: NativeDurableCacheSnapshot,
        appSnapshot: NativeAppSnapshot?
    ) -> [String: CookModeProgress] {
        cacheSnapshot.records.reduce(into: appSnapshot?.cookProgressByRecipeID ?? [:]) { result, record in
            guard case .cookProgress(let recipeID, let completedStepIDs, let currentStepID) = record.payload else {
                return
            }
            guard result[recipeID] == nil else {
                return
            }
            result[recipeID] = CookModeProgress(
                recipeID: recipeID,
                completedStepIDs: completedStepIDs,
                currentStepID: currentStepID
            )
        }
    }

    private static func restoredSettingsSurfaceData(cacheSnapshot: NativeDurableCacheSnapshot) -> SettingsSurfaceData? {
        let settingsRecords = cacheSnapshot.records.filter { record in
            switch record.metadata.domain {
            case .settings, .notificationPreferences, .tokenMetadata, .connectionStatus:
                return true
            default:
                return false
            }
        }
        guard !settingsRecords.isEmpty else {
            return nil
        }

        let snapshot = SettingsSurfaceCacheSnapshot(
            accountID: cacheSnapshot.accountID,
            environment: cacheSnapshot.environment,
            records: settingsRecords
        )
        return try? SnapshotSettingsSurfaceRepository(snapshot: snapshot).fetchSettingsSurface().data
    }

    fileprivate static func restoreNotificationAPNsSnapshot(cacheSnapshot: NativeDurableCacheSnapshot) -> NotificationAPNsSurfaceData? {
        NotificationAPNsSurfaceData.restoredFromCacheSnapshot(cacheSnapshot, fallbackValidatedAt: cacheSnapshot.createdAt)
    }

    private static func restoredSearchSurfaceSnapshots(cacheSnapshot: NativeDurableCacheSnapshot) -> [SearchSurfaceCacheSnapshot] {
        cacheSnapshot.records.compactMap { record in
            guard case .searchResults(let snapshot) = record.payload,
                  snapshot.accountID == cacheSnapshot.accountID,
                  snapshot.environment == cacheSnapshot.environment,
                  record.metadata.domain == .searchResults(query: snapshot.query, scope: snapshot.scope) else {
                return nil
            }
            return snapshot
        }
    }

    private static func restoredKitchen(
        cacheSnapshot: NativeDurableCacheSnapshot,
        recipes: [Recipe],
        cookbooks: [Cookbook],
        shoppingList: ShoppingListState?
    ) -> KitchenFixtureState {
        // The kitchen leads with its first recipe in the web's order, whatever order the recipes are kept in here.
        let leadRecipe = KitchenRecipeOrder.sorted(recipes).first
        let leadID = leadRecipe?.id ?? "live-empty"
        let leadTitle = leadRecipe?.title ?? "Spoonjoy"
        return KitchenFixtureState(
            status: recipes.isEmpty && cookbooks.isEmpty && shoppingList == nil ? .bootstrap : .ready,
            leadObject: .recipe(id: leadID, title: leadTitle),
            primaryAction: .startCookMode(recipeID: leadID),
            counts: KitchenCounts(
                recipes: recipes.count,
                cookbooks: cookbooks.count,
                shoppingItems: shoppingList?.activeItems.count ?? 0
            ),
            offlineRestore: OfflineRestoreMetadata(
                snapshotID: "\(cacheSnapshot.accountID):\(cacheSnapshot.environment.rawValue)",
                includesShoppingList: shoppingList != nil
            )
        )
    }

    private static func decodedPayload<Value: Decodable>(_ type: Value.Type, from payload: JSONValue) -> Value? {
        try? JSONDecoder().decode(type, from: JSONEncoder().encode(payload))
    }

    fileprivate static func encodedPayload<Value: Encodable>(_ value: Value) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(value))
    }

    fileprivate static func shoppingCacheRecords(from shoppingList: ShoppingListState?) throws -> [NativeSyncCachedRecord] {
        guard let shoppingList else {
            return []
        }

        return try shoppingList.activeItems.map { item in
            NativeSyncCachedRecord(
                kind: .shoppingItem,
                resourceID: item.id,
                payload: try encodedPayload(item),
                serverRevision: .updatedAt(item.updatedAt)
            )
        }
    }

    private static func placeholderRecipe(id: String, title: String, date: Date) -> Recipe {
        let canonicalURL = URL(string: "https://spoonjoy.app/recipes/\(id)")!
        return Recipe(
            id: id,
            title: title,
            description: nil,
            servings: nil,
            chef: ChefSummary(id: "offline", username: "Spoonjoy"),
            coverImageURL: nil,
            coverProvenanceLabel: nil,
            coverSourceType: nil,
            coverVariant: nil,
            href: "/recipes/\(id)",
            canonicalURL: canonicalURL,
            attribution: RecipeAttribution(
                creditText: "Restored from Spoonjoy cache",
                canonicalURL: canonicalURL,
                sourceURLRaw: nil,
                sourceHost: nil,
                sourceRecipe: nil
            ),
            createdAt: NativeLiveAppStoreClock.isoString(date),
            updatedAt: NativeLiveAppStoreClock.isoString(date),
            steps: [],
            cookbooks: []
        )
    }

    private static func placeholderCookbook(id: String, title: String, date: Date) -> Cookbook {
        let canonicalURL = URL(string: "https://spoonjoy.app/cookbooks/\(id)")!
        return Cookbook(
            id: id,
            title: title,
            chef: ChefSummary(id: "offline", username: "Spoonjoy"),
            recipeCount: 0,
            cover: CookbookCover(imageURLs: []),
            href: "/cookbooks/\(id)",
            canonicalURL: canonicalURL,
            attribution: CookbookAttribution(creditText: "Restored from Spoonjoy cache", canonicalURL: canonicalURL),
            createdAt: NativeLiveAppStoreClock.isoString(date),
            updatedAt: NativeLiveAppStoreClock.isoString(date),
            recipes: []
        )
    }

    private init(
        recipes: [Recipe],
        cookbooks: [Cookbook],
        savedRecipes: SavedRecipes? = nil,
        serverHasNoSavedRecipes: Bool = false,
        isReadingSavedRecipes: Bool = false,
        cachedProfiles: [NativeCachedProfile],
        organizers: KitchenOrganizers?,
        kitchen: KitchenFixtureState,
        shoppingList: ShoppingListState?,
        mealPlan: MealPlan? = nil,
        households: Households? = nil,
        captureDraft: CaptureDraft?,
        waitingCaptureCount: Int = 0,
        unclaimedChanges: NativeUnclaimedChanges = .none,
        cookProgressByRecipeID: [String: CookModeProgress],
        spoonCookLogDraftsByRecipeID: [String: SpoonCookLogDraftState],
        queuedMutations: [NativeQueuedMutation],
        syncConflicts: [NativeSyncConflict],
        searchSurfaceSnapshots: [SearchSurfaceCacheSnapshot],
        authSessionState: NativeAuthSessionState,
        environment: NativeCacheEnvironment,
        configuration: APIClientConfiguration,
        offlineIndicatorState: OfflineIndicatorState,
        settingsSurfaceData: SettingsSurfaceData?,
        notificationAPNsSurfaceData: NotificationAPNsSurfaceData?,
        lastSyncedAt: Date? = nil,
        isSessionExpired: Bool = false,
        unsentChangesMayBeMissing: Bool = false
    ) {
        self.isSessionExpired = isSessionExpired
        self.unsentChangesMayBeMissing = unsentChangesMayBeMissing
        self.lastSyncedAt = lastSyncedAt
        self.recipes = recipes
        self.cookbooks = cookbooks
        self.savedRecipes = savedRecipes
        self.serverHasNoSavedRecipes = serverHasNoSavedRecipes
        self.isReadingSavedRecipes = isReadingSavedRecipes
        self.cachedProfiles = cachedProfiles
        self.organizers = organizers
        self.kitchen = kitchen
        self.shoppingList = shoppingList
        self.mealPlan = mealPlan
        self.households = households
        self.captureDraft = captureDraft
        self.waitingCaptureCount = waitingCaptureCount
        self.unclaimedChanges = unclaimedChanges
        self.cookProgressByRecipeID = cookProgressByRecipeID
        self.spoonCookLogDraftsByRecipeID = spoonCookLogDraftsByRecipeID
        self.queuedMutations = queuedMutations
        self.syncConflicts = syncConflicts
        self.searchSurfaceSnapshots = searchSurfaceSnapshots
        self.searchResultsByScope = Self.searchResultsByScope(
            recipes: recipes,
            cookbooks: cookbooks,
            shoppingList: shoppingList
        )
        self.authSessionState = authSessionState
        self.environment = environment
        self.configuration = configuration
        self.offlineIndicatorState = offlineIndicatorState
        self.settingsSurfaceData = settingsSurfaceData
        self.notificationAPNsSurfaceData = notificationAPNsSurfaceData
    }

    private var authState: AuthState {
        switch authSessionState {
        case .signedOut:
            .signedOut
        case .authenticated(let session), .refreshRequired(let session):
            .signedIn(
                username: "Spoonjoy",
                scopes: session.scope.split(separator: " ").map(String.init),
                tokenExpiresAt: NativeLiveAppStoreClock.isoString(session.expiresAt)
            )
        }
    }

    private var spoonjoyEnvironment: SpoonjoyEnvironment {
        switch environment {
        case .production:
            .production(baseURL: configuration.baseURL)
        case .preview, .previewHost:
            .preview(baseURL: configuration.baseURL)
        case .local:
            .local(baseURL: configuration.baseURL)
        }
    }

    private var offlineState: OfflineState {
        switch offlineIndicatorState.display {
        case .synced:
            .available(snapshotCount: max(1, recipes.count + cookbooks.count + (shoppingList?.activeItems.count ?? 0)), lastRestoredAt: nil)
        case .offline, .stale, .dismissed, .queuedWork, .syncFailure, .conflict, .blocker, .destructiveConfirmation:
            .unavailable
        }
    }

    private var recipeCatalogSource: RecipeCatalogDataSource {
        switch offlineIndicatorState.display {
        case .synced:
            .live(requestID: "native-shell", validatedAt: Date())
        case .offline, .stale, .dismissed, .queuedWork, .syncFailure, .conflict, .blocker, .destructiveConfirmation:
            .cache(serverRevision: latestRecipeRevision, lastValidatedAt: .distantPast)
        }
    }

    private var latestRecipeRevision: NativeCacheServerRevision? {
        recipes
            .map(\.updatedAt)
            .max()
            .map(NativeCacheServerRevision.updatedAt)
    }

    private static func searchResultsByScope(
        recipes: [Recipe],
        cookbooks: [Cookbook],
        shoppingList: ShoppingListState?
    ) -> [SearchScope: [String]] {
        SearchScope.allCases.reduce(into: [:]) { results, scope in
            switch scope {
            case .all:
                results[.all] = recipes.map(\.id) + cookbooks.map(\.id) + (shoppingList?.activeItems.map(\.id) ?? [])
            case .recipes:
                results[.recipes] = recipes.map(\.id)
            case .cookbooks:
                results[.cookbooks] = cookbooks.map(\.id)
            case .chefs:
                results[.chefs] = Array(Set((recipes.map(\.chef.id) + cookbooks.map(\.chef.id)))).sorted()
            case .shoppingList:
                results[.shoppingList] = shoppingList?.activeItems.map(\.id) ?? []
            }
        }
    }
}

@MainActor
public final class NativeLiveAppStore: ObservableObject {
    @Published public private(set) var bootstrapState: NativeAppBootstrapState
    @Published public private(set) var restoredRoute: AppRoute?
    @Published public private(set) var shoppingMutationFeedback: ShoppingMutationFeedback?
    /// False once the server has said it has no meal planner, until it answers with a plan. Every sync asks again. A
    /// store has one server for life, so on another server nothing is known yet.
    @Published public private(set) var serverHasMealPlanner = true
    /// The Print and layout choices on show, for every recipe: the signed-in cook's own, on this device and their account.
    /// Someone signed out has theirs while the app is open.
    @Published public private(set) var recipeLayout = RecipeLayout.standard
    /// Why the account refused the last layout change, in the server's words, until the cook changes the layout again.
    @Published public private(set) var recipeLayoutRefusal: String?
    /// Whose choices those are.
    private var recipeLayoutOwner: String?
    /// What this device keeps of them, saved with their kitchen. When it can't be saved, it still holds while the app is open.
    private var recipeLayoutRecord = RecipeLayoutRecord()

    private let dependencies: NativeLiveAppStoreDependencies
    private var configuration: APIClientConfiguration
    private var cacheEnvironment: NativeCacheEnvironment
    private var currentContentState: NativeShellContentState {
        didSet {
            let last = oldValue.authSessionState.session
            if let session = currentContentState.authSessionState.session, session != last {
                dependencies.forgottenPeople.meet(session)
            }
            // Shopping changes still waiting to be sent are the last person's, and are kept for them once they have left.
            // Someone whose session ran out is still on screen, so theirs wait for the same password or Apple sign-in. A
            // browser sign-in has no account until its first sync, so it counts as someone else until then.
            guard let last, !isOnScreen(last) else { return }
            let waiting = shoppingMutationCoordinator.resetScope()
            guard !waiting.isEmpty else { return }
            let environment = cacheEnvironment
            keepingWaiting = Task { await keep(waiting, for: last, in: environment, evenIfForgotten: true) }
        }
    }
    /// Saves the shopping changes of the last person to leave while some were still waiting.
    private var keepingWaiting: Task<Void, Never>?
    /// Set when the server refuses the stored session for good, cleared once a session refreshes or signs in.
    private var sessionExpired = false
    private var unsentChangesMayBeMissing = false
    private lazy var shoppingMutationCoordinator = ShoppingMutationCoordinator(
        persistAlreadyAppliedBatch: { [unowned self] mutations in
            try await self.persistAlreadyAppliedShoppingBatch(mutations)
        },
        executeRemote: { [unowned self] request in
            // Its maker can leave before the send begins, and it is kept for them then.
            try Task.checkCancellation()
            if await self.savesBeforeSending() { throw TokenRefreshError.missingSession }
            _ = try await self.deliver(request, decode: JSONValue.self, isKeptByCaller: true)
        },
        fetchShoppingList: { [unowned self] in
            return try await self.fetchShoppingListForReconciliation()
        },
        recordShoppingList: { [weak self] shoppingList in
            self?.recordShoppingList(shoppingList)
        },
        recordFeedback: { [weak self] feedback in
            self?.shoppingMutationFeedback = feedback
        },
        requestSync: { [weak self] in
            // Signing out syncs when it ends, and until then the change waits for its maker.
            guard let self, !isSigningOut else { return }
            queueVersion += 1
            requestSync()
        },
        canSend: Self.canSend(from: dependencies.syncStore),
        sleep: dependencies.shoppingAddLimit
    )

    private static func canSend(from syncStore: any NativeSyncStore) -> ShoppingMutationCoordinator.CanSend {
        { await syncStore.canSend($0) }
    }

    public var authSessionRepository: NativeAuthSessionRepository {
        dependencies.authSessionRepository
    }

    public var syncTriggerCoordinator: NativeSyncTriggerCoordinator {
        syncCoordinator(for: currentContentState.authSessionState)
    }

    /// A sync's token and the owner of the changes it sends come from the same session, so they are always one person's.
    private func syncCoordinator(
        for authSessionState: NativeAuthSessionState,
        holdingNewMeals holdsNewMeals: Bool = false
    ) -> NativeSyncTriggerCoordinator {
        var configuration = configuration
        if case .authenticated(let session) = authSessionState {
            configuration = APIClientConfiguration(baseURL: configuration.baseURL, session: session)
        }
        return dependencies.syncTriggerCoordinator.scoped(
            configuration: configuration,
            scope: NativeSyncExecutionScope(
                expectedAccountID: trustedAccountID(for: authSessionState),
                environment: cacheEnvironment,
                unnamedOwner: authSessionState.session?.unnamedQueueOwner,
                holdsNewMeals: holdsNewMeals
            )
        )
    }

    public var offlineIndicatorState: OfflineIndicatorState {
        currentContentState.offlineIndicatorState
    }

    public init(dependencies: NativeLiveAppStoreDependencies) {
        self.dependencies = dependencies
        self.configuration = dependencies.configuration
        self.cacheEnvironment = dependencies.cacheEnvironment
        let initialContent = NativeShellContentState.empty(
            authSessionState: .signedOut,
            environment: dependencies.cacheEnvironment,
            configuration: dependencies.configuration,
            offlineIndicatorState: OfflineIndicatorState(display: .offline, dismissal: nil)
        )
        self.currentContentState = initialContent
        self.bootstrapState = .restoringCache(initialContent)
        self.shoppingMutationFeedback = nil
        windowNumber = dependencies.forgottenPeople.addWindow(NativeForgottenPeople.Window(
            hasMet: { [weak self] in self?.takeUp($0) },
            // Nothing they made before that is sent or saved, so the shopping list has only what they make from now on.
            hasForgotten: { [weak self] cook in
                guard let self, isStillUsingApp(cook) else { return }
                shoppingMutationCoordinator.resetScope()
            },
            shown: { [weak self] in self?.currentContentState.authSessionState.session }
        ))
    }

    /// The one task that runs syncs and drains the queue. The store owns it, so no view can cancel a sync by
    /// going away: a screen change, a closed editor or a dismissed sheet only stops waiting for the result.
    private var activeSync: Task<Void, Never>?
    /// Counts edits added to the queue. A run goes again only when this changed while it was running, so a
    /// screen that asks for a sync each time it appears cannot keep the store syncing in a loop.
    private var queueVersion = 0
    /// Counts requests that joined a sync already running.
    private var joinedSyncRequests = 0
    /// Counts the requests now with the server whose maker's screen must stay up until it answers.
    private var requestsHoldingTheScreen = 0
    /// This window's number among those sharing `forgottenPeople`.
    private var windowNumber = 0
    /// The stored sign-in the latest sync pass couldn't sync for: nobody was signed in, their session had run out, or it
    /// was no longer theirs. Nil when the pass had one it could use.
    private var unusableSignIn: NativeAuthSessionState?
    /// Goes up on every sign-out. Each sync pass runs under the generation it started with, and a pass that
    /// started before a sign-out cannot put anything on screen, so the old account's kitchen never comes back.
    private var authGeneration = 0
    /// This device's ID, once for each Turn On the server is being asked for.
    private var devicesTurningOn: [String] = []
    /// How many times notifications were turned off for this device, so a renewal can tell that it was overtaken.
    private var deviceStopCount = 0
    /// The device registration a sync started, while it runs. Nothing waits for it: Apple can take seconds to answer.
    private(set) var deviceRenewal: Task<Void, Never>?
    /// Apple's token can arrive while signing out, and must not register the device again.
    private var isSigningOut = false
    @TaskLocal private static var syncPassAuthGeneration: Int?
    /// True inside a sync pass (and the tasks it starts) that began before the latest sign-out.
    private var isStaleSyncPass: Bool {
        Self.syncPassAuthGeneration.map { $0 != authGeneration } ?? false
    }
    /// Recipes whose cook progress should be read from the server at the next sync (a recipe was opened).
    private var cookPullRecipeIDs = Set<String>()
    // The store's scope is signed-out until the first sync reads the stored session. A link that cold-launches the
    // app records its route, and cook mode its progress, inside that window; saving then would replace the chef's
    // snapshot with an empty signed-out one. Those writes wait here and replay when the first sync ends.
    private var hasFinishedLaunchRestore = false
    private var routeAwaitingLaunchRestore: AppRoute?
    private var cookProgressAwaitingLaunchRestore: [CookModeProgress] = []
    /// Recipes the server would not take progress for (sync is off, access refused). They are not retried
    /// until the recipe is opened again.
    private var cookSyncOffRecipeIDs = Set<String>()
    /// The change that is waiting for more changes before it asks for a sync.
    var cookPushTask: Task<Void, Never>?
    /// The one task that runs cook-session exchanges on their own, without a full sync.
    private var activeCookSync: Task<Void, Never>?
    /// Counts cook requests; the run goes again only when this changed while it was running.
    private var cookQueueVersion = 0
    /// The last cook-session exchange started, from either kind of sync. A new exchange waits for it, so a
    /// full sync and a cook-only sync never send for the same recipe at the same time.
    private var cookExchangeTail: Task<Void, Never>?
    /// A sync is running that will ask for Saved and hasn't yet had its answer.
    private var isReadingSaved = false
    /// The one task that reads the households after a sync. The sync doesn't wait for it, so a slow answer holds up no
    /// change waiting to be sent.
    private var activeHouseholdRead: Task<Void, Never>?
    /// Counts the times the households were asked for; the read goes again only when this changed while it was running.
    private var householdReadVersion = 0
    private var sharedShoppingRetry = SharedShoppingRetry()
    /// A sync lost its connection, or a shared list couldn't be read, and no shared list has been read since.
    private var sharedShoppingLostConnection = false

    /// The one task that reads the meal plan after a sync. The sync doesn't wait for it, so a slow answer holds up no
    /// change waiting to be sent.
    private var activePlanRead: Task<Void, Never>?
    /// Counts the syncs that asked for the plan; the read goes again only when this changed while it was running.
    private var planReadVersion = 0
    /// Meals planned before the plan was ever read wait for one try at reading it (`NativeSyncExecutionScope.holdsNewMeals`).
    private var newMealsWaitForPlanRead = false
    /// The plan was asked for while they waited. Whatever came of it, the next sync sends them.
    private var hasTriedReadingPlan = false
    private var planShopAnswers: [String: MealPlanShopAnswer] = [:]
    /// The one task that sends the layout choices and reads them back.
    private var activeLayoutSync: Task<Void, Never>?
    /// Counts what asked for that; it goes again only when this changed while it was running.
    private var layoutSyncVersion = 0

    /// Asks the store to sync and drain the queue. If a sync is already running, this request joins it. The run
    /// goes once more if an edit was queued while it ran, so that edit is still sent. Views call this
    /// and never run the network work themselves. Await the returned task only to wait for the result;
    /// cancelling the waiter does not cancel the sync.
    @discardableResult
    public func requestSync(trigger: NativeSyncTriggerEvent = .foreground) -> Task<Void, Never> {
        if let activeSync {
            joinedSyncRequests += 1
            return activeSync
        }
        let task = Task { @MainActor [self] in
            var versionAtStart: Int
            repeat {
                versionAtStart = queueVersion
                let joinedAtStart = joinedSyncRequests
                unusableSignIn = nil
                await Self.$syncPassAuthGeneration.withValue(authGeneration) {
                    await performSync(trigger: trigger)
                }
                await shoppingMutationCoordinator.checkUnwrittenChanges()
                // Someone who signed in while this ran joined this sync, so it goes once more for them. They can also
                // sign in during this read, after it had its answer, so it reads again if anyone joined meanwhile. When a
                // session was lost and nobody joined, whoever signed in did so in another window: this one's next sync is theirs.
                var joinedAtRead = joinedSyncRequests
                while let unusable = unusableSignIn, unusable == .signedOut || joinedAtRead != joinedAtStart {
                    // A read that fails goes again too: the next pass shows what went wrong.
                    guard let stored = try? await dependencies.authSessionRepository.restoreState(),
                          stored.session?.refreshToken == unusable.session?.refreshToken else {
                        queueVersion += 1
                        break
                    }
                    if joinedSyncRequests == joinedAtRead { break }
                    joinedAtRead = joinedSyncRequests
                }
            } while queueVersion != versionAtStart
            activeSync = nil
            renewDeviceNotificationsIfNeeded()
        }
        activeSync = task
        return task
    }

    /// Waits for the sync that is running now, if any. Safe to await from a view task. The meal plan and the
    /// households are read after a sync and aren't waited for, so a slow answer holds up no other page: a page that needs
    /// one reads it itself (`refreshMealPlan`, `refreshHouseholds`).
    public func waitForSync() async {
        await activeSync?.value
        await activeCookSync?.value
    }

    /// Waits for the sync that is running now and the reading of the households that follows it.
    func waitForSyncAndHouseholds() async {
        await waitForSync()
        await activeHouseholdRead?.value
    }

    /// Waits for the sync that is running now and the reading of the plan that follows it.
    func waitForSyncAndMealPlan() async {
        await waitForSync()
        await activePlanRead?.value
        // Meals that waited for the plan to be read are being sent now.
        await activeSync?.value
        await activePlanRead?.value
    }

    /// Asks the store to exchange cook progress with the server and nothing else: no recipe, shopping or
    /// kitchen refresh. Joins a cook sync already running, which goes once more so this request is covered.
    /// Cancelling the waiter does not cancel the sync.
    @discardableResult
    public func requestCookSync() -> Task<Void, Never> {
        if let activeCookSync {
            cookQueueVersion += 1
            return activeCookSync
        }
        let task = Task { @MainActor [self] in
            var versionAtStart: Int
            repeat {
                versionAtStart = cookQueueVersion
                await Self.$syncPassAuthGeneration.withValue(authGeneration) {
                    await performCookSync()
                }
            } while cookQueueVersion != versionAtStart
            activeCookSync = nil
        }
        activeCookSync = task
        return task
    }

    private func performCookSync() async {
        guard case .authenticated = currentContentState.authSessionState,
              let session = try? await session(of: currentCook) else {
            return
        }
        await runCookExchange(session: session)
    }

    private func runCookExchange(session: AuthSession) async {
        let previous = cookExchangeTail
        let exchange = Task { @MainActor [self] in
            await previous?.value
            await syncCookSessions(session: session)
        }
        cookExchangeTail = exchange
        await exchange.value
    }

    public func bootstrap() async {
        await requestSync(trigger: .launch).value
    }

    /// True when the app is already showing content, so a sync can update it in place instead of covering the
    /// app with the cold-launch loading screen. A fresh account with an empty kitchen counts: it has loaded.
    private var isShowingLoadedContent: Bool {
        switch bootstrapState {
        case .restoringCache, .signedOut:
            return false
        case .syncFailed:
            // A failed first load has nothing to keep on screen: it shows the sync-failed screen with a retry,
            // and that retry shows the loading screen as feedback. A failure after content loaded keeps it.
            let content = currentContentState
            return !content.recipes.isEmpty || !content.cookbooks.isEmpty || !(content.shoppingList?.items.isEmpty ?? true) || content.households?.all.isEmpty == false
        default:
            return true
        }
    }

    private func performSync(trigger: NativeSyncTriggerEvent) async {
        defer { finishLaunchRestore() }
        setReadingSaved(dependencies.savedRecipesFetch != nil && dependencies.bootstrapMode != .restoreCacheOnly)
        defer { setReadingSaved(false) }
        // Set once the vault has been read, so a failure after that point can still show the cached kitchen
        // under the stored account instead of an empty signed-out scope.
        let authStateAtStart = currentContentState.authSessionState
        var restoredForRecovery = authStateAtStart
        do {
            guard !dependencies.fixtureFallbackPolicy.allowsProductionFallback() else {
                throw NativeLiveAppStoreError.fixtureFallbackEnabledInProduction
            }

            let restoredAuthState = try await dependencies.authSessionRepository.restoreState()
            restoredForRecovery = restoredAuthState
            if restoredAuthState == .signedOut, !isStaleSyncPass {
                // An app that quit during Sign Out can leave entries that nothing saved here names any more. This is
                // asked for before a sign-in can sync, so the new account's entries always go in after it.
                await dependencies.spotlightClear()
            }
            if dependencies.bootstrapMode == .restoreCacheOnly {
                configureForRestoredAuthState(restoredAuthState)
                let restoredContent = try await restoreFromCache(authSessionState: restoredAuthState)
                if case .signedOut = restoredAuthState {
                    apply(.signedOut(restoredContent.copy(
                        offlineIndicatorState: OfflineIndicatorState(display: .offline, dismissal: nil)
                    )))
                } else {
                    apply(Self.restoreCacheOnlyBootstrapState(for: restoredContent))
                }
                return
            }

            // A relaunch shows the kitchen saved on this device before anything touches the network: the token
            // check, the sync and the settings refresh used to run first, one after another, behind the spinner.
            let showedCachedKitchen = await showCachedKitchenIfAvailable(restoredAuthState: restoredAuthState)

            let authState = try await authorizedAuthState(from: restoredAuthState)
            guard case .authenticated(let session) = authState else {
                apply(.signedOut(await signedOutContent()))
                unusableSignIn = restoredAuthState
                // However they signed out: another window or a shortcut can end the session without this store.
                await forgetHouseholds()
                return
            }

            // The loading screen is for a cold launch with nothing cached. A sync that starts with content on
            // screen (the cached kitchen, a saved edit draining, the app becoming active) updates it in place.
            if !showedCachedKitchen && !(isShowingLoadedContent && currentContentState.authSessionState == authState) {
                apply(.restoringCache(emptyContent(authSessionState: authState, display: .synced)))
            }
            try await bootstrapFromLiveAPI(session: session, trigger: trigger)
        } catch let error as APITransportError where error.isOffline {
            sharedShoppingLostConnection = true
            NativeLiveAppStoreTelemetry.bootstrapOffline(
                stage: "launch",
                error: error,
                authState: currentContentState.authSessionState,
                environment: cacheEnvironment,
                route: restoredRoute,
                contentState: currentContentState
            )
            await reportNativeTelemetry(
                name: .bootstrapOffline,
                stage: "launch",
                error: error,
                authState: currentContentState.authSessionState,
                route: restoredRoute,
                contentState: currentContentState
            )
            restoredForRecovery = accountNamed(since: authStateAtStart) ?? restoredForRecovery
            let offlineContent = (try? await restoreFromCache(authSessionState: restoredForRecovery))
                ?? currentContentState.copy(authSessionState: restoredForRecovery)
            apply(.offlineStale(offlineContent.copy(offlineIndicatorState: OfflineIndicatorState(display: .offline, dismissal: nil))))
        } catch {
            // Its cook has left, so the failure isn't about whoever uses the app now.
            guard !isStaleSyncPass else { return }
            if case TokenRefreshError.sessionExpired = error {
                unusableSignIn = restoredForRecovery
                return await applySessionExpired(restoredAuthState: restoredForRecovery)
            }
            if case TokenRefreshError.sessionRevoked = error {
                return await applySessionRevoked(restoredAuthState: restoredForRecovery)
            }
            if error as? TokenRefreshError == .missingSession {
                unusableSignIn = restoredForRecovery
            }
            NativeLiveAppStoreTelemetry.bootstrapFailed(
                stage: "launch",
                error: error,
                authState: currentContentState.authSessionState,
                environment: cacheEnvironment,
                route: restoredRoute,
                contentState: currentContentState
            )
            await reportNativeTelemetry(
                name: .bootstrapFailed,
                stage: "launch",
                error: error,
                authState: currentContentState.authSessionState,
                route: restoredRoute,
                contentState: currentContentState
            )
            if !hasKitchenContent(currentContentState) {
                restoredForRecovery = accountNamed(since: authStateAtStart) ?? restoredForRecovery
                // With an unreadable cache the account is still signed in, and Settings must offer to sign it out.
                currentContentState = (try? await restoreFromCache(authSessionState: restoredForRecovery))
                    ?? currentContentState.copy(authSessionState: restoredForRecovery)
            }
            apply(.syncFailed(
                currentContentState.copy(offlineIndicatorState: OfflineIndicatorState(display: .syncFailure(errorID: "bootstrap", retryAfter: nil), dismissal: nil)),
                message: NativeLiveAppStoreTelemetry.failureMessage(for: error)
            ))
        }
    }

    /// The session on screen, when a sync that then failed had named its account. It keeps that name, so its joined
    /// drafts stay on screen and the next person to sign in is seen as someone else.
    private func accountNamed(since authStateAtStart: NativeAuthSessionState) -> NativeAuthSessionState? {
        let shown = currentContentState
        return shown.trustedAccountID != nil && shown.authSessionState != authStateAtStart ? shown.authSessionState : nil
    }

    /// Empties every store that holds the account's data on disk: the sync queue, checkpoint and cached
    /// records, staged uploads, the durable cache file, and the app-state snapshot (drafts, routes, progress).
    /// Without this a revoked session would leave the chef's recipes and unsynced edits readable, and queued
    /// edits would drain to the server if the same chef signed back in.
    ///
    /// The files can be another cook's: someone who signed in since, on another server too, or who used the app before this
    /// one's first sync. What is known to be another cook's is kept for them.
    private func wipeLocalAccountStores(of authSessionState: NativeAuthSessionState) async {
        let session = authSessionState.session
        let signedOutScope = accountID(for: .signedOut)
        // Empty the account's own queue first, and what this sign-in made before a sync named it. Leaving a scope parks
        // its edits for a later sign-in (see `NativeMutationQueueParking`), so saving straight into the signed-out scope
        // would keep them. Anyone else's edits stay parked.
        var emptied: [NativeQueuedMutation] = []
        if let session {
            let served = try? await dependencies.syncStore.loadSnapshot()
            for owner in Set([session.savedWorkOwner, session.unnamedQueueOwner]) {
                for environment in Set([cacheEnvironment, served?.accountID == owner ? served?.environment : cacheEnvironment]) {
                    if let removed = try? await dependencies.syncStore.emptyQueue(accountID: owner, environment: environment) {
                        emptied += removed
                    }
                }
            }
        }
        try? await dependencies.syncStore.saveQueue(NativeMutationQueue(), accountID: nil, environment: nil, upsertingCachedRecords: [], deletingCachedRecordKeys: [])
        try? await dependencies.syncStore.clearCheckpoint()
        // Someone else who signed out offline keeps their notifications setting; this account's goes with the rest.
        // A file that can't be read is replaced with an empty one all the same.
        let emptyCache = try? NativeDurableCacheSnapshot(schemaVersion: NativeDurableCacheSnapshot.currentSchemaVersion, accountID: signedOutScope, environment: cacheEnvironment, createdAt: dependencies.now(), records: [], dismissedIndicators: [])
        if let emptyCache, let accountID = session?.accountID, let theirs = try? dependencies.cacheStore.loadOrRecover(fallback: emptyCache).value, isAnotherCook(theirs.accountID, than: accountID) {
            if let kept = try? theirs.forgettingDeviceNotifications(of: accountID) {
                try? dependencies.cacheStore.save(kept)
            }
        } else {
            let cache = try? loadOrCreateCacheSnapshot(authSessionState: currentContentState.authSessionState).value.withoutDeviceNotifications()
                .switchingAccount(to: signedOutScope, environment: cacheEnvironment, at: dependencies.now())
            if let nextCache = cache ?? emptyCache {
                try? dependencies.cacheStore.save(nextCache)
            }
        }
        await wipeSavedWork(of: [session?.savedWorkOwner, session?.unnamedWorkOwner, signedOutScope].compactMap(\.self), andPhotosOf: emptied)
    }

    /// True when a file saved for `owner` is known to be someone else's than `accountID`'s. One saved before its cook's
    /// account was known can be anyone's.
    private func isAnotherCook(_ owner: String?, than accountID: String) -> Bool {
        guard let owner, owner != self.accountID(for: .signedOut), !owner.hasPrefix("unbound:") else {
            return false
        }
        return owner != accountID
    }

    /// Deletes the photo files of changes and drafts that are gone from the stores. Every cook's profile photo has the same
    /// file name, so a file that a change still waiting needs stays.
    private func deletePhotos(of mutations: [NativeQueuedMutation]?, andDraftsIn saved: [NativeAppSnapshot] = []) async {
        guard let left = try? await dependencies.syncStore.loadSnapshot() else { return }
        let needed = (left.queue.mutations + left.parkedQueues.flatMap(\.queue.mutations)).flatMap(\.stagedMediaUploadStageIDs)
        let drafts = saved.flatMap { $0.waitingCookLogs + $0.spoonCookLogDraftsByRecipeID.values }
        let gone = Set([mutations].compactMap(\.self).joined().flatMap(\.stagedMediaUploadStageIDs) + drafts.compactMap { $0.stagedPhoto?.localStageID })
        for stageID in gone.subtracting(needed) {
            try? dependencies.stagedMediaDirectory?.delete(localStageID: stageID)
        }
    }

    /// Removes what the stores keep for one account, whoever uses the app now.
    private func wipeLocalStores(of accountID: String) async {
        let signedOutScope = self.accountID(for: .signedOut)
        let now = dependencies.now()
        let waiting = try? await dependencies.syncStore.forgetAccount(accountID, environment: cacheEnvironment)
        if let fallback = try? NativeDurableCacheSnapshot(schemaVersion: NativeDurableCacheSnapshot.currentSchemaVersion, accountID: signedOutScope, environment: cacheEnvironment, createdAt: now, records: [], dismissedIndicators: []),
           let cache = try? dependencies.cacheStore.loadOrRecover(fallback: fallback).value,
           let withoutThem = cache.accountID == accountID
               ? try? cache.withoutDeviceNotifications().switchingAccount(to: signedOutScope, environment: cacheEnvironment, at: now)
               : try? cache.forgettingDeviceNotifications(of: accountID),
           withoutThem != cache {
            try? dependencies.cacheStore.save(withoutThem)
        }
        await wipeSavedWork(of: [accountID], andPhotosOf: waiting?.mutations)
    }

    /// Forgets the drafts and cooks saved for `owners`, with their photos and those of `mutations`. Everyone else's stay.
    private func wipeSavedWork(of owners: [String], andPhotosOf mutations: [NativeQueuedMutation]?) async {
        let gone = try? dependencies.appStateStoreProvider()?.forget(Set(owners), in: cacheEnvironment, leaving: NativeAppSnapshot.bootstrap(
            shoppingList: nil,
            accountID: accountID(for: .signedOut),
            environment: cacheEnvironment,
            savedAt: NativeLiveAppStoreClock.isoString(dependencies.now())
        ))
        await deletePhotos(of: mutations, andDraftsIn: gone ?? [])
    }

    /// The server refused the stored refresh token for good. Syncing stops and a sign-in is offered, but the
    /// account scope does not change: the cached kitchen, the queued edits and every unsynced draft stay under
    /// the chef's own account, still readable and still editable. The expired session stays in the vault (a
    /// later sync tries it once more at launch), and a fresh sign-in replaces it.
    private func applySessionExpired(restoredAuthState: NativeAuthSessionState) async {
        sessionExpired = true
        configuration = APIClientConfiguration(baseURL: dependencies.configuration.baseURL)
        let scope = restoredAuthState.keepingStoredScope
        let cached = (try? await restoreFromCache(authSessionState: scope)) ?? emptyContent(authSessionState: scope, display: .stale(domain: .accountBootstrap))
        let content = cached.copy(
            offlineIndicatorState: OfflineIndicatorState(display: .stale(domain: .accountBootstrap), dismissal: nil),
            authSessionState: scope
        )
        currentContentState = content
        if hasKitchenContent(content) || hasUnsyncedWork(content) {
            apply(.offlineStale(content))
        } else {
            apply(.signedOut(content))
        }
    }

    /// The server said the chef revoked this session on purpose ("sign out everywhere", a password change,
    /// account deletion). Unlike an expiry, the device forgets the account: search indexes, the cached kitchen
    /// and its drafts, and the Keychain session. Someone who signs in meanwhile stays signed in, and a sync runs for them.
    private func applySessionRevoked(restoredAuthState: NativeAuthSessionState) async {
        // What waited for the launch restore was the last person's, so it goes with the rest, whoever is signed in by the end.
        // Last, because the screen is still theirs until then. A guest's cooks and pages are kept in `GuestRecipeStore`.
        defer { forgetPendingLaunchRecords() }
        let revokedRefreshToken = await dependencies.authSessionRepository.revokedRefreshToken()
        sessionExpired = false
        let scope = restoredAuthState.keepingStoredScope
        if let cached = try? await restoreFromCache(authSessionState: scope) {
            currentContentState = cached
        }
        // Their changes go with the account, so none is saved here from now on, even until the wipe.
        if let session = scope.session {
            dependencies.forgottenPeople.forget(SignedInCook(session), isDeleted: false)
        }
        let contentLeaving = currentContentState
        await wipeLocalAccountStores(of: scope)
        try? await dependencies.authSessionRepository.clearLocalSession(withRefreshToken: revokedRefreshToken)
        // Again, because a read that was on its way saves them for as long as the session is there.
        await forgetHouseholds(afterRevoking: revokedRefreshToken)
        // After the session is gone, when nothing can index this account again. A new sign-in can be on screen by now,
        // and only the account that left is purged.
        currentContentState = contentLeaving
        await purgeLocalAccountData()
        configuration = APIClientConfiguration(baseURL: dependencies.configuration.baseURL)
        // Asked before the signed-out restore, which purges whoever the cache is saved for, and again after it.
        guard await !startedNextSignIn(after: revokedRefreshToken) else {
            return
        }
        let content = await signedOutContent()
        if await !startedNextSignIn(after: revokedRefreshToken) {
            apply(.signedOut(content))
        }
    }

    /// Starts a sync for whoever signed in while the revoked session was being cleared. False when nobody did.
    private func startedNextSignIn(after revokedRefreshToken: String?) async -> Bool {
        guard let next = try? await dependencies.authSessionRepository.storedSession(), next.refreshToken != revokedRefreshToken else {
            return false
        }
        // The wipe forgot the saved notifications setting. When the same person signs back in, the device looks set up already.
        dependencies.deviceNotifications?.needsSettingUp()
        apply(.restoringCache(emptyContent(authSessionState: .authenticated(next), display: .synced)))
        dependencies.forgottenPeople.keepWorkAgain(of: SignedInCook(next))
        // Their sign-in joined the sync that is ending here, so that sync goes once more, or a new one starts.
        queueVersion += 1
        requestSync()
        return true
    }

    /// The sign-in screen needs nothing saved, so data that can't be read must not keep anyone from it. Changes an
    /// account hasn't sent are left in their file for when it can be read again.
    private func signedOutContent() async -> NativeShellContentState {
        if let content = try? await restoreFromCache(authSessionState: .signedOut) {
            return content
        }
        if !isStaleSyncPass {
            restoredRoute = nil
        }
        return emptyContent(authSessionState: .signedOut, display: .synced)
    }

    /// Work the chef made on this device that no server has seen yet. It must stay on screen, under the chef's
    /// own account, even when no recipe is cached.
    private func hasUnsyncedWork(_ content: NativeShellContentState) -> Bool {
        !content.queuedMutations.isEmpty || content.captureDraft != nil || !content.spoonCookLogDraftsByRecipeID.isEmpty
    }

    private func hasKitchenContent(_ content: NativeShellContentState) -> Bool {
        !content.recipes.isEmpty || !content.cookbooks.isEmpty || !(content.shoppingList?.activeItems.isEmpty ?? true) || content.households?.all.isEmpty == false
    }

    /// Shows the kitchen saved for the restored account when nothing is on screen yet. Returns true when it did.
    /// The account comes from the keychain, so this needs no network; the sync that follows updates it in place.
    /// It is only a head start: a cache saved for another account is left to the sync's own restore, which purges
    /// that account's search entries once, and a cache that cannot be read leaves the launch to the sync.
    private func showCachedKitchenIfAvailable(restoredAuthState: NativeAuthSessionState) async -> Bool {
        guard !isShowingLoadedContent else {
            return false
        }
        switch restoredAuthState {
        case .signedOut:
            return false
        case .authenticated, .refreshRequired:
            do {
                let restoredAccountID = accountID(for: restoredAuthState)
                let saved = try dependencies.cacheStore.loadOrRecover(fallback: NativeDurableCacheSnapshot(
                    schemaVersion: NativeDurableCacheSnapshot.currentSchemaVersion,
                    accountID: restoredAccountID,
                    environment: cacheEnvironment,
                    createdAt: dependencies.now(),
                    records: [],
                    dismissedIndicators: []
                )).value
                guard saved.accountID == restoredAccountID, saved.environment == cacheEnvironment else {
                    return false
                }
                let cached = try await restoreFromCache(authSessionState: restoredAuthState)
                guard !cached.recipes.isEmpty || !cached.cookbooks.isEmpty || !(cached.shoppingList?.items.isEmpty ?? true) || cached.households?.all.isEmpty == false else {
                    return false
                }
                apply(Self.cachedLaunchState(for: cached))
                return true
            } catch {
                NativeLiveAppStoreTelemetry.bootstrapFailed(
                    stage: "cachedLaunch",
                    error: error,
                    authState: restoredAuthState,
                    environment: cacheEnvironment,
                    route: restoredRoute,
                    contentState: currentContentState
                )
                return false
            }
        }
    }

    /// The state for a kitchen shown from the device's cache while the launch sync runs. Pending work keeps its own
    /// state; otherwise the cache is shown as it was saved, with no offline banner, because nothing has failed yet.
    nonisolated private static func cachedLaunchState(for content: NativeShellContentState) -> NativeAppBootstrapState {
        // A restore reports queued work, a blocker, a stale cache or offline; the first two keep their own state.
        switch content.offlineIndicatorState.display {
        case .queuedWork, .blocker:
            return restoreCacheOnlyBootstrapState(for: content)
        default:
            return .liveSynced(content.copy(offlineIndicatorState: OfflineIndicatorState(display: .synced, dismissal: nil)))
        }
    }

    public func switchEnvironment(_ environment: NativeCacheEnvironment) async {
        let waiting = shoppingMutationCoordinator.resetScope()
        let environmentLeft = cacheEnvironment
        cacheEnvironment = environment
        configuration = APIClientConfiguration(
            baseURL: configuration.baseURL, bearerToken: configuration.bearerToken, cook: configuration.cook
        )
        let authSessionState = currentContentState.authSessionState
        apply(.restoringCache(emptyContent(authSessionState: authSessionState, display: .stale(domain: .accountBootstrap))))
        await save(waiting, for: authSessionState.session, in: environmentLeft, evenIfForgotten: true)

        do {
            guard case .authenticated(let session) = authSessionState else {
                let content = try await restoreFromCache(authSessionState: authSessionState)
                apply(.signedOut(content))
                return
            }
            try await bootstrapFromLiveAPI(
                session: session,
                trigger: NativeSyncTriggerEvent.environmentChanged(environment)
            )
        } catch let error as APITransportError where error.isOffline {
            NativeLiveAppStoreTelemetry.bootstrapOffline(
                stage: "environment",
                error: error,
                authState: authSessionState,
                environment: cacheEnvironment,
                route: restoredRoute,
                contentState: currentContentState
            )
            await reportNativeTelemetry(
                name: .bootstrapOffline,
                stage: "environment",
                error: error,
                authState: authSessionState,
                route: restoredRoute,
                contentState: currentContentState
            )
            let offlineContent = (try? await restoreFromCache(authSessionState: authSessionState)) ?? currentContentState
            apply(.offlineStale(offlineContent.copy(offlineIndicatorState: OfflineIndicatorState(display: .offline, dismissal: nil))))
        } catch TokenRefreshError.sessionExpired {
            await applySessionExpired(restoredAuthState: authSessionState)
        } catch TokenRefreshError.sessionRevoked {
            await applySessionRevoked(restoredAuthState: authSessionState)
        } catch {
            NativeLiveAppStoreTelemetry.bootstrapFailed(
                stage: "environment",
                error: error,
                authState: authSessionState,
                environment: cacheEnvironment,
                route: restoredRoute,
                contentState: currentContentState
            )
            await reportNativeTelemetry(
                name: .bootstrapFailed,
                stage: "environment",
                error: error,
                authState: authSessionState,
                route: restoredRoute,
                contentState: currentContentState
            )
            apply(.syncFailed(
                currentContentState.copy(offlineIndicatorState: OfflineIndicatorState(display: .syncFailure(errorID: "environment", retryAfter: nil), dismissal: nil)),
                message: NativeLiveAppStoreTelemetry.failureMessage(for: error)
            ))
        }
    }

    /// The person has read that unsent changes may be missing. The damaged file stays on the device.
    public func dismissUnsentChangesNotice() async {
        try? await dependencies.syncStore.markDamagedFilesSeen()
        unsentChangesMayBeMissing = false
        apply(bootstrapState)
    }

    public func dismissOfflineIndicator() {
        let reducer = OfflineIndicatorReducer(accountID: accountID, environment: cacheEnvironment)
        let reduced = reducer.reduce(
            currentContentState.offlineIndicatorState,
            .dismissCurrentIndicator(at: dependencies.now(), cacheFingerprint: cacheFingerprint)
        )
        apply(stateMatchingCurrentSeverity(with: currentContentState.copy(offlineIndicatorState: reduced)))
    }

    public var currentSearchSurfaceIdentity: String {
        currentContentState.searchSurfaceIdentity
    }

    public func searchSurfaceRepository(context: SearchSurfaceContext) -> any SearchSurfaceRepository {
        let refresher = NativeAuthSessionAPIRefresher(
            authSessionRepository: dependencies.authSessionRepository,
            baseURL: dependencies.configuration.baseURL
        )
        return LiveSearchSurfaceRepository(
            transport: dependencies.recipeEditorAPITransport(refresher),
            configuration: configuration.belonging(to: trustedAccountID(for: currentContentState.authSessionState)),
            context: context
        )
    }

    public func recordSearchSurfacePage(_ page: SearchSurfacePage, expectedIdentity: String) throws {
        guard currentSearchSurfaceIdentity == expectedIdentity else {
            return
        }

        let snapshot = searchSurfaceCacheSnapshot(from: page)
        let domain = NativeCacheDomain.searchResults(query: snapshot.query, scope: snapshot.scope)
        let record = try NativeCacheRecord(
            id: domain.stableRecordID,
            metadata: NativeCacheRecordMetadata(
                accountID: snapshot.accountID,
                environment: snapshot.environment,
                schemaVersion: NativeDurableCacheSnapshot.currentSchemaVersion,
                domain: domain,
                fetchedAt: dependencies.now(),
                lastValidatedAt: snapshot.lastValidatedAt,
                sourceEndpoint: "/api/v1/search",
                serverRevision: snapshot.serverRevision
            ),
            payload: .searchResults(snapshot)
        )
        let fallbackSnapshot = try NativeDurableCacheSnapshot(
            schemaVersion: NativeDurableCacheSnapshot.currentSchemaVersion,
            accountID: snapshot.accountID,
            environment: snapshot.environment,
            createdAt: dependencies.now(),
            records: [],
            dismissedIndicators: []
        )
        let currentSnapshot = try dependencies.cacheStore.loadOrRecover(fallback: fallbackSnapshot)
        let canSaveDurableSnapshot = currentSnapshot.source != .file ||
            (currentSnapshot.value.accountID == snapshot.accountID && currentSnapshot.value.environment == snapshot.environment)
        if canSaveDurableSnapshot {
            let nextRecords = Self.keepingRecentSearches(
                in: currentSnapshot.value.records.filter { $0.id != record.id } + [record]
            )
            try dependencies.cacheStore.save(try currentSnapshot.value.copy(records: nextRecords))
        }

        let nextSearchSnapshots = Array((currentContentState.searchSurfaceSnapshots.filter { existing in
            existing.environment != snapshot.environment ||
                existing.accountID != snapshot.accountID ||
                existing.query != snapshot.query ||
                existing.scope != snapshot.scope
        } + [snapshot]).suffix(Self.maximumCachedSearches))
        apply(stateMatchingCurrentSeverity(with: currentContentState.copy(searchSurfaceSnapshots: nextSearchSnapshots)))
    }

    /// How many distinct searches stay cached. Each search is saved as its own record,
    /// so without a bound the cache file grows with every query a person ever types.
    static let maximumCachedSearches = 20

    /// Keeps every non-search record and only the most recently saved searches, in order.
    static func keepingRecentSearches(in records: [NativeCacheRecord]) -> [NativeCacheRecord] {
        let searchRecordIDs = records.compactMap { record -> String? in
            if case .searchResults = record.payload {
                return record.id
            }
            return nil
        }
        let evicted = Set(searchRecordIDs.dropLast(maximumCachedSearches))
        return records.filter { !evicted.contains($0.id) }
    }

    public func queueMutation(_ mutation: NativeQueuedMutation) async throws {
        try await queueMutations([mutation])
    }

    public func performShoppingMutation(_ plan: ShoppingSurfaceMutationPlan) async throws -> ShoppingSurfaceMutationOutcome {
        await takeUpStoredSignIn()
        if let maker = currentContentState.authSessionState.session, await ownerOfWork(by: maker) == nil {
            throw TokenRefreshError.missingSession
        }
        _ = try await loadedCook()
        Self.shoppingStores.removeAll { $0.store == nil || $0.store === self }
        Self.shoppingStores.append(ShoppingStore(store: self))
        return try await shoppingMutationCoordinator.submit(plan)
    }

    private struct ShoppingStore {
        weak var store: NativeLiveAppStore?
    }

    /// Every store a shopping change was made in. Each window on a Mac has its own.
    private static var shoppingStores: [ShoppingStore] = []

    /// Saves the shopping changes the app still has under way in `syncStore`'s queue, for `mutation`, which was made after
    /// them and is about to enter that queue another way, as Siri's changes and the meal plan's ingredients do. A clear
    /// that entered behind an add would remove it.
    public static func saveShoppingChangesUnderWay(before mutation: NativeQueuedMutation, in syncStore: any NativeSyncStore) async {
        guard mutation.changesShoppingList else { return }
        for store in shoppingStores.compactMap(\.store) where store.dependencies.syncStore === syncStore {
            await store.shoppingMutationCoordinator.saveChangesUnderWay()
        }
    }

    public func retryShoppingMutationRecovery() async throws -> ShoppingSurfaceMutationOutcome {
        _ = try await loadedCook()
        return try await shoppingMutationCoordinator.retryCurrentRecovery()
    }

    private func persistAlreadyAppliedShoppingBatch(_ mutations: [NativeQueuedMutation]) async throws {
        let maker = currentContentState.authSessionState.session
        let generation = authGeneration
        let environment = cacheEnvironment
        var scope = currentQueueScope()
        if let maker {
            scope.accountID = await ownerOfWork(by: maker)
            guard scope.accountID != nil else {
                shoppingMutationCoordinator.resetScope()
                throw CancellationError()
            }
        }
        for mutation in mutations {
            try mutation.saveStagedMedia(to: dependencies.stagedMediaDirectory)
        }
        // The shopping screen already shows this batch, so the list on screen is not a server list: cache nothing.
        // It stays in the queue even when it can't be written, so a sync sends it all the same, in its place. Saving it
        // again finds what is already there.
        let saved = try await dependencies.syncStore.updateQueue(accountID: scope.accountID, environment: scope.environment) { snapshot in
            let queued = Set(snapshot.queue.mutations.map(\.clientMutationID))
            return NativeQueueUpdate(
                queue: try snapshot.queue.appending(contentsOf: mutations.filter { !queued.contains($0.clientMutationID) })
            ).keptIfNotWritten()
        }
        // They are saved for their maker and the server they were made for, and don't belong on any other's screen.
        guard isOnScreen(maker), generation == authGeneration, environment == cacheEnvironment else { throw CancellationError() }
        let nextQueue = saved.queue
        guard saved.isWritten else { throw ShoppingChangesNotWritten(queued: Set(nextQueue.mutations.map(\.clientMutationID))) }
        // Only what was in the queue already has been written, so there is nothing new to show.
        guard !mutations.isEmpty else { return }
        let indicator = OfflineIndicatorState(
            display: .queuedWork(
                count: nextQueue.mutations.count,
                oldestClientMutationID: nextQueue.mutations.first?.clientMutationID
            ),
            dismissal: nil
        )
        apply(.queuedWork(currentContentState.copy(
            queuedMutations: nextQueue.mutations,
            offlineIndicatorState: indicator
        )))
    }

    @discardableResult
    public func queueMutations(_ mutations: [NativeQueuedMutation], drainImmediately: Bool = false) async throws -> NativeQueuedMutationBatchResult {
        let submittedClientMutationIDs = mutations.map(\.clientMutationID)
        guard !mutations.isEmpty else {
            return NativeQueuedMutationBatchResult(
                submittedClientMutationIDs: [],
                drainedClientMutationIDs: [],
                remainingSubmittedClientMutationIDs: [],
                submittedConflicts: []
            )
        }
        await takeUpStoredSignIn()
        let maker = currentContentState.authSessionState.session
        let wasForgotten = isForgotten(maker)
        let environment = cacheEnvironment
        let notSentYet = NativeQueuedMutationBatchResult(
            submittedClientMutationIDs: submittedClientMutationIDs,
            drainedClientMutationIDs: [],
            remainingSubmittedClientMutationIDs: submittedClientMutationIDs,
            submittedConflicts: []
        )
        if maker != nil, let change = mutations.first(where: \.changesShoppingList) {
            await Self.saveShoppingChangesUnderWay(before: change, in: dependencies.syncStore)
        }
        var owner: String?
        if let maker, isForgotten(maker) {
            // Forgotten while those were being saved, they made this before it.
            if wasForgotten { owner = await ownerOfWork(by: maker) }
            guard owner != nil else { throw TokenRefreshError.missingSession }
        }
        guard isOnScreen(maker), environment == cacheEnvironment else {
            // Their shopping changes still under way were made first.
            await keepingWaiting?.value
            await save(mutations, for: maker, in: environment, evenIfForgotten: wasForgotten)
            return notSentYet
        }

        do {
            // Saved before the app has loaded its cook, the change would belong to nobody and never be sent.
            _ = try await loadedCookIfSignedIn()
            var scope = currentQueueScope()
            if let owner { scope.accountID = owner }
            let baseShoppingCacheRecords = try NativeShellContentState.shoppingCacheRecords(from: currentContentState.shoppingList)
            for mutation in mutations {
                try mutation.saveStagedMedia(to: dependencies.stagedMediaDirectory)
            }
            let nextQueue = try await dependencies.syncStore.appendMutations(
                mutations,
                accountID: scope.accountID,
                environment: scope.environment,
                seedingShoppingRecords: baseShoppingCacheRecords
            )
            // They are saved for their maker and the server they were made for, and don't belong on any other's screen.
            guard isOnScreen(maker), environment == cacheEnvironment else { return notSentYet }
            let indicator = OfflineIndicatorState(
                display: .queuedWork(
                    count: nextQueue.mutations.count,
                    oldestClientMutationID: nextQueue.mutations.first?.clientMutationID
                ),
                dismissal: nil
            )
            let fallbackChef = optimisticRecipeChef
            let (optimisticRecipes, optimisticCookbooks) = mutations.applyingOptimistically(
                toRecipes: currentContentState.recipes,
                cookbooks: currentContentState.cookbooks,
                saved: currentContentState.savedRecipes,
                after: currentContentState.queuedMutations,
                fallbackChef: fallbackChef,
                recipesUpdatedAt: NativeLiveAppStoreClock.isoString(dependencies.now())
            )
            let optimisticShoppingList = mutations.reduce(currentContentState.shoppingList) { shoppingList, mutation in
                mutation.applyingOptimisticShoppingMutation(
                    to: shoppingList,
                    recipes: optimisticRecipes,
                    fallbackChef: fallbackChef,
                    now: mutation.createdAt
                )
            }
            queueVersion += 1
            apply(.queuedWork(currentContentState.copy(
                recipes: optimisticRecipes,
                cookbooks: optimisticCookbooks,
                savedRecipes: currentContentState.savedRecipes?.applying(mutations, known: optimisticRecipes),
                organizers: currentContentState.organizers.map { $0.applying(mutations) },
                shoppingList: optimisticShoppingList,
                mealPlan: mutations.reduce(currentContentState.mealPlan) { plan, mutation in mutation.applying(to: plan) },
                households: mutations.reduce(currentContentState.households) { households, mutation in households?.applying(mutation) },
                queuedMutations: nextQueue.mutations,
                offlineIndicatorState: indicator
            )))
            if drainImmediately {
                // The store's own sync task drains the queue, so the caller going away cannot cancel it.
                await requestSync(trigger: .foreground).value
            }
            return queuedMutationBatchResult(submittedClientMutationIDs: submittedClientMutationIDs)
        } catch {
            guard isOnScreen(maker), environment == cacheEnvironment else { throw error }
            apply(.syncFailed(
                currentContentState.copy(offlineIndicatorState: OfflineIndicatorState(display: .syncFailure(errorID: "queue", retryAfter: nil), dismissal: nil)),
                message: String(describing: error)
            ))
            throw error
        }
    }

    private func queuedMutationBatchResult(submittedClientMutationIDs: [String]) -> NativeQueuedMutationBatchResult {
        let submitted = Set(submittedClientMutationIDs)
        let remaining = currentContentState.queuedMutations
            .map(\.clientMutationID)
            .filter { submitted.contains($0) }
        let conflicts = currentContentState.syncConflicts
            .filter { submitted.contains($0.clientMutationID) }
        let blocked = Set(remaining).union(conflicts.map(\.clientMutationID))
        let drained = submittedClientMutationIDs.filter { !blocked.contains($0) }
        return NativeQueuedMutationBatchResult(
            submittedClientMutationIDs: submittedClientMutationIDs,
            drainedClientMutationIDs: drained,
            remainingSubmittedClientMutationIDs: remaining,
            submittedConflicts: conflicts,
            planShopAnswers: planShopAnswers.filter { submitted.contains($0.key) }
        )
    }

    public func discardQueuedMutation(clientMutationID: String) async throws {
        let trimmedClientMutationID = clientMutationID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedClientMutationID.isEmpty else {
            return
        }

        let scope = currentQueueScope()
        let snapshot = try await dependencies.syncStore.loadSnapshot()
        let storedQueue = snapshot.queue(accountID: scope.accountID, environment: scope.environment)
        guard storedQueue.mutations.contains(where: { $0.clientMutationID == trimmedClientMutationID }) else {
            return
        }

        let clientMutationIDsToDiscard = Self.clientMutationIDsToDiscard(
            from: storedQueue,
            startingAt: trimmedClientMutationID
        )
        try await dependencies.syncStore.removeMutations(
            clientMutationIDs: clientMutationIDsToDiscard,
            accountID: scope.accountID,
            environment: scope.environment
        )

        let content = try await restoreFromCache(authSessionState: currentContentState.authSessionState)
        if let conflict = content.syncConflicts.first {
            apply(.conflict(content.copy(
                offlineIndicatorState: OfflineIndicatorState(display: .conflict(recordID: conflict.clientMutationID, mutationID: conflict.clientMutationID), dismissal: nil)
            )))
        } else if !content.queuedMutations.isEmpty {
            apply(.queuedWork(content.copy(
                offlineIndicatorState: OfflineIndicatorState(
                    display: .queuedWork(count: content.queuedMutations.count, oldestClientMutationID: content.queuedMutations.first?.clientMutationID),
                    dismissal: nil
                )
            )))
        } else {
            apply(.offlineStale(content))
        }
    }

    /// Reads the meal plan's changes, and the days of `shown` when the device doesn't have them yet, then shows them.
    /// Throws what kept them from being read.
    public func refreshMealPlan(showing shown: MealPlanDays? = nil) async throws {
        guard let mealPlanTransport = dependencies.mealPlanTransport,
              let accountID = trustedAccountID(for: currentContentState.authSessionState) else {
            return
        }
        let session = try await self.session(of: currentCook)
        do {
            try await MealPlanSync(
                store: dependencies.syncStore,
                transport: mealPlanTransport(NativeAuthSessionAPIRefresher(
                    authSessionRepository: dependencies.authSessionRepository,
                    baseURL: dependencies.configuration.baseURL
                )),
                configuration: APIClientConfiguration(baseURL: dependencies.configuration.baseURL, session: session),
                accountID: accountID,
                environment: cacheEnvironment
            ).refresh(today: MealPlanDay(dependencies.now(), in: .current), showing: shown)
        } catch {
            if serverHasMealPlanner, MealPlanReadFailure(error) == .noPlanner { serverHasMealPlanner = false }
            throw error
        }
        var snapshot: NativeSyncSnapshot
        var queuedBefore: [NativeQueuedMutation]
        repeat {
            // Load again if the cook changed something meanwhile, or the change would leave the screen.
            queuedBefore = currentContentState.queuedMutations
            snapshot = try await dependencies.syncStore.loadSnapshot()
        } while queuedBefore != currentContentState.queuedMutations
        // Someone may have signed out while the server answered.
        if snapshot.accountID == trustedAccountID(for: currentContentState.authSessionState) {
            if !serverHasMealPlanner { serverHasMealPlanner = true }
            apply(stateMatchingCurrentSeverity(with: currentContentState.copy(mealPlan: MealPlanSync.shownPlan(in: snapshot))))
        }
    }

    /// True until the plan was ever read. A meal planned by then, or while the sync runs, is sent only after trying to
    /// read the plan: if its answer is then lost, the server's copy can be told from meals that were already there.
    /// Everything else goes without waiting.
    private func newMealsShouldWait() async -> Bool {
        guard dependencies.mealPlanTransport != nil, !hasTriedReadingPlan,
              let snapshot = try? await dependencies.syncStore.loadSnapshot() else {
            return false
        }
        return snapshot.holdsNewMeals
    }

    /// Reads the plan on its own, after a sync. A failed read leaves the saved plan on screen; the next sync asks again
    /// from the same place.
    private func requestPlanRead() {
        planReadVersion += 1
        guard activePlanRead == nil else {
            return
        }
        activePlanRead = Task { @MainActor [self] in
            var versionAtStart: Int
            repeat {
                versionAtStart = planReadVersion
                await Self.$syncPassAuthGeneration.withValue(authGeneration) {
                    try? await refreshMealPlan()
                }
            } while planReadVersion != versionAtStart
            activePlanRead = nil
            if newMealsWaitForPlanRead, currentContentState.queuedMutations.contains(where: \.isNewMeal) {
                hasTriedReadingPlan = true
                queueVersion += 1
                requestSync()
            }
            newMealsWaitForPlanRead = false
        }
    }

    /// The cook changed their layout. It shows at once, and is sent to their account when there is a connection.
    public func chooseRecipeLayout(_ layout: RecipeLayout) {
        recipeLayoutRefusal = nil
        guard recipeLayoutOwner != nil else {
            recipeLayout = layout
            return
        }
        keepRecipeLayout(recipeLayoutRecord.choosing(layout, at: dependencies.now()))
        requestRecipeLayoutSync()
    }

    /// Someone signed in or out, or the launch found out who is here: show their choices, never the last cook's.
    private func showRecipeLayoutOfWhoIsHere() {
        let owner = currentContentState.trustedAccountID
        guard owner != recipeLayoutOwner else {
            return
        }
        recipeLayoutOwner = owner
        recipeLayoutRefusal = nil
        recipeLayoutRecord = owner.flatMap { _ in
            loadAppSnapshot(
                authSessionState: currentContentState.authSessionState,
                savedAt: NativeLiveAppStoreClock.isoString(dependencies.now())
            )?.recipeLayout
        } ?? RecipeLayoutRecord()
        recipeLayout = recipeLayoutRecord.layout
    }

    /// Shows the signed-in cook's choices and saves them with their kitchen. One that can't be saved now is saved with
    /// the next change or answer.
    private func keepRecipeLayout(_ record: RecipeLayoutRecord) {
        recipeLayoutRecord = record
        if recipeLayout != record.layout {
            recipeLayout = record.layout
        }
        guard !isForgettingWhoeverIsOnScreen, let appStateStore = dependencies.appStateStoreProvider(),
              let snapshot = try? scopedAppSnapshot(appStateStore), snapshot.recipeLayout != record else {
            return
        }
        let savedAt = NativeLiveAppStoreClock.isoString(dependencies.now())
        try? appStateStore.save(snapshot.completingFirstRun(savedAt: savedAt).updatingRecipeLayout(record, savedAt: savedAt))
    }

    /// Sends the layout changes made here, then takes what the account holds. Runs on its own after each sync and each
    /// change; what fails goes with the next one.
    @discardableResult
    func requestRecipeLayoutSync() -> Task<Void, Never>? {
        layoutSyncVersion += 1
        guard activeLayoutSync == nil else {
            return activeLayoutSync
        }
        guard dependencies.bootstrapMode == .liveFirst, let makeTransport = dependencies.recipeLayoutTransport else {
            return nil
        }
        let task = Task { @MainActor [self] in
            var versionAtStart: Int
            repeat {
                versionAtStart = layoutSyncVersion
                await Self.$syncPassAuthGeneration.withValue(authGeneration) {
                    try? await syncRecipeLayout(over: makeTransport)
                }
            } while layoutSyncVersion != versionAtStart
            activeLayoutSync = nil
        }
        activeLayoutSync = task
        return task
    }

    private func syncRecipeLayout(
        over makeTransport: @Sendable (any APIAuthenticationRefresher) -> any SpoonjoyAPITransport
    ) async throws {
        guard let owner = recipeLayoutOwner else {
            return
        }
        // Someone else may sign in while the token or an answer is on its way. A choice goes only to the account of the
        // cook who made it, so each session is checked, a renewed one too.
        let session = try await dependencies.authSessionRepository.validSession()
        guard session.accountID == owner, !isStaleSyncPass, owner == recipeLayoutOwner else {
            return
        }
        let transport = makeTransport(NativeAuthSessionAPIRefresher(
            authSessionRepository: dependencies.authSessionRepository,
            baseURL: dependencies.configuration.baseURL
        ))
        let configuration = APIClientConfiguration(baseURL: dependencies.configuration.baseURL, session: session)
        var hasAnswer = false
        repeat {
            let sent = recipeLayoutRecord.nextToSend
            let request = sent.isEmpty ? RecipeLayoutRequests.read() : try RecipeLayoutRequests.save(sent, at: dependencies.now())
            let answer: RecipeLayout?
            var refusal: String?
            do {
                answer = try await transport.send(request, configuration: configuration, decode: RecipeLayoutData.self).data.layout
            } catch {
                guard !sent.isEmpty, let message = RecipeLayoutRequests.refusal(in: error) else {
                    throw error
                }
                answer = nil
                refusal = message
            }
            guard !isStaleSyncPass, owner == recipeLayoutOwner else {
                return
            }
            if let answer {
                keepRecipeLayout(recipeLayoutRecord.answered(answer, to: sent))
                hasAnswer = true
            } else {
                // If the cook has changed the same choice again since, that one is still to be answered.
                let stands = sent.contains { recipeLayoutRecord.changes[$0.key] == $0.value }
                keepRecipeLayout(recipeLayoutRecord.refused(sent))
                if stands {
                    recipeLayoutRefusal = refusal
                }
            }
        } while !hasAnswer || !recipeLayoutRecord.nextToSend.isEmpty
    }

    /// Takes a meal off the plan. One the server refused, or one planned on a server with no planner, was never on it, so
    /// its add is dropped instead, with every change that waits for it.
    public func removeFromMealPlan(entryID: String, clientMutationID: String) async throws {
        let neverPlanned = currentContentState.queuedMutations.first { mutation in
            mutation.queueableKind == .planAddEntry && mutation.plannedEntryID == entryID
                && (mutation.refusal != nil || !serverHasMealPlanner)
        }
        if let neverPlanned {
            try await discardQueuedMutation(clientMutationID: neverPlanned.clientMutationID)
            return
        }
        try await queueMutations([.planRemoveEntry(
            id: entryID,
            clientMutationID: clientMutationID,
            createdAt: NativeLiveAppStoreClock.isoString(dependencies.now())
        )])
    }

    /// Reads the households again if anything in them changed, then shows them. Throws what kept them from being read.
    public func refreshHouseholds() async throws {
        guard let sync = try await householdSync() else {
            return
        }
        try await sync.refresh()
        try await showSavedHouseholds()
    }

    /// Takes the households off this device, because they hold what other people wrote, unless someone is signed in.
    /// The session just revoked doesn't count as someone. A session that has only expired does: its cook comes back to
    /// the kitchen they left.
    public func forgetHouseholds(afterRevoking revokedRefreshToken: String? = nil) async {
        let sessions = dependencies.authSessionRepository
        try? await HouseholdSync.forget(on: dependencies.syncStore) {
            let session = try await sessions.storedSession()
            return session == nil || session?.refreshToken == revokedRefreshToken
        }
    }

    /// Keeps an open shared list up to date both ways: sends again what didn't get through, once its wait has passed, then
    /// reads what others changed.
    public func refreshSharedLists() async throws {
        let scope = currentQueueScope()
        // The queue as it is saved: after a sync that failed, the screen may not have the time of the next try yet.
        let queue = try await dependencies.syncStore.queuedMutations(accountID: scope.accountID, environment: scope.environment)
        if sharedShoppingRetry.isDue(queue, at: dependencies.now()) {
            await requestSync().value
        }
        do {
            try await refreshHouseholds()
        } catch {
            sharedShoppingLostConnection = true
            throw error
        }
        // The connection is back, so the waits that grew without it end. They stay when only the sync fails with an answer
        // from the server, which would otherwise be asked again every few seconds.
        if sharedShoppingLostConnection {
            sharedShoppingLostConnection = false
            sharedShoppingRetry = SharedShoppingRetry()
        }
    }

    /// Makes a change that needs a connection, and shows the household as it is afterwards. Throws the server's reason
    /// when it refuses, with the household read again so the page shows how it is now.
    ///
    /// Trying again after an error, pass the same `clientMutationID`: if the first try arrived after all, the change
    /// isn't made twice.
    @discardableResult
    public func changeHousehold(_ change: HouseholdChange, clientMutationID: String) async throws -> HouseholdAnswer {
        try await sendHouseholdChange { try await $0.send(change, clientMutationID: clientMutationID) }
    }

    /// Makes a link that lets one person in, for 14 days.
    public func inviteToHousehold(id: String, as role: HouseholdRole, clientMutationID: String) async throws -> URL {
        try await sendHouseholdChange { try await $0.invite(to: id, as: role, clientMutationID: clientMutationID) }
    }

    private func sendHouseholdChange<Answer: Sendable>(_ send: (HouseholdSync) async throws -> Answer) async throws -> Answer {
        guard let sync = try await householdSync() else {
            throw HouseholdChangeError.notSignedIn
        }
        // The answer is one household; this reads the rest, and what the server has now when it refused.
        defer { requestHouseholdRead() }
        let answer = try await send(sync)
        try await showSavedHouseholds()
        return answer
    }

    private func householdSync() async throws -> HouseholdSync? {
        guard let householdTransport = dependencies.householdTransport,
              let reader = currentContentState.authSessionState.session,
              let accountID = reader.accountID else {
            return nil
        }
        let session = try await dependencies.authSessionRepository.validSession()
        // Someone else may have signed in from another window. Their households must not be saved as this person's.
        guard SignedInCook(reader).isSame(as: SignedInCook(session)) else {
            return nil
        }
        return HouseholdSync(
            store: dependencies.syncStore,
            transport: householdTransport(NativeAuthSessionAPIRefresher(
                authSessionRepository: dependencies.authSessionRepository,
                baseURL: dependencies.configuration.baseURL
            )),
            configuration: APIClientConfiguration(baseURL: dependencies.configuration.baseURL, session: session),
            accountID: accountID,
            environment: cacheEnvironment,
            isSignedIn: { @MainActor [self] in
                (try? await dependencies.authSessionRepository.restoreState())?.session.map { SignedInCook($0).isSame(as: SignedInCook(reader)) } == true
            }
        )
    }

    private func showSavedHouseholds() async throws {
        var snapshot: NativeSyncSnapshot
        var queuedBefore: [NativeQueuedMutation]
        repeat {
            // Load again if the cook changed something meanwhile, or the change would leave the screen.
            queuedBefore = currentContentState.queuedMutations
            snapshot = try await dependencies.syncStore.loadSnapshot()
        } while queuedBefore != currentContentState.queuedMutations
        // Someone may have signed out while the server answered.
        guard snapshot.accountID == trustedAccountID(for: currentContentState.authSessionState) else {
            return
        }
        let households = HouseholdSync.shown(in: snapshot)
        guard households != currentContentState.households || snapshot.queue.mutations != queuedBefore else {
            return
        }
        apply(stateMatchingCurrentSeverity(with: currentContentState.copy(
            households: households,
            queuedMutations: snapshot.queue.mutations
        )))
        let waiting = { (queue: [NativeQueuedMutation]) in queue.filter { $0.householdChange != nil } }
        if waiting(snapshot.queue.mutations) != waiting(queuedBefore) {
            // Deleting a list or leaving drops what waited for it. A sync counts again what is waiting and was refused.
            queueVersion += 1
            requestSync()
        }
    }

    /// Reads the households on their own, after a sync. A failed read leaves the saved copy on screen; the next sync
    /// asks again.
    private func requestHouseholdRead() {
        householdReadVersion += 1
        guard activeHouseholdRead == nil else {
            return
        }
        activeHouseholdRead = Task { @MainActor [self] in
            var versionAtStart: Int
            repeat {
                versionAtStart = householdReadVersion
                await Self.$syncPassAuthGeneration.withValue(authGeneration) {
                    try? await refreshHouseholds()
                }
            } while householdReadVersion != versionAtStart
            activeHouseholdRead = nil
        }
    }

    /// Sends held changes to the server again. A change the server turned down stays in the queue with its
    /// message; this runs another sync so it is submitted once more. If the server still turns it down it
    /// returns to the held state with the new message.
    public func retryHeldChanges() async {
        await bootstrap()
    }

    /// Settles a recipe edit held because the recipe was changed elsewhere too. Keeping the cook's edit sends
    /// it again on top of the current version; keeping the other version sends its values for the conflicting
    /// fields and still sends the cook's other changes. A change made elsewhere since the cook saw the two versions is
    /// caught again, unless it put back the value the cook started from. Where the cook chose the saved version, it stands.
    public func resolveRecipeEditConflict(clientMutationID: String, keeping choice: NativeRecipeEditChoice) async throws {
        guard let conflict = currentContentState.syncConflicts.first(where: { $0.clientMutationID == clientMutationID }),
              case .recipeEdit(let editConflict) = conflict.kind,
              let held = currentContentState.queuedMutations.first(where: { $0.clientMutationID == clientMutationID }),
              let recipeID = held.recipeID else {
            return
        }
        guard !isForgettingWhoeverIsOnScreen else {
            throw TokenRefreshError.missingSession
        }
        let resolved = editConflict.resolved(keeping: choice)
        let settledID = "settled-recipe-edit-\(UUID().uuidString.lowercased())"
        let scope = currentQueueScope()
        try await dependencies.syncStore.updateQueue(accountID: scope.accountID, environment: scope.environment) { snapshot in
            NativeQueueUpdate(queue: try NativeMutationQueue(mutations: NativeQueuedMutation.settlingRecipeEdit(
                held,
                of: recipeID,
                with: resolved,
                clientMutationID: settledID,
                in: snapshot.queue.mutations
            ))).takenBackIfNotWritten()
        }
        // A sync already running goes once more, to send the choice.
        queueVersion += 1
        apply(.queuedWork(currentContentState.copy(
            syncConflicts: currentContentState.syncConflicts.filter { $0.clientMutationID != clientMutationID }
        )))
        await bootstrap()
    }

    /// Sends a change made online. `change` is the same change as the queue would hold it.
    public func executeRecipeEditorRequest(_ request: APIRequestBuilder, making change: NativeQueuedMutation? = nil) async throws {
        _ = try await send(request, decode: JSONValue.self, making: change.map { [$0] } ?? [])
        // The change is made, so a failed cache write must not report it as failed.
        try? await recordSentChanges(change.map { [$0] } ?? [])
        await bootstrap()
    }

    /// Makes changes the server already has in this device's copies too. Account sync never brings a changed cook, so
    /// without this a deleted one comes back from the recipe's copy; a new cook is left out, as only the server knows its
    /// ID. A recipe saved or taken out of Saved shows at once, and stays if the list can't be read again yet.
    public func recordSentChanges(_ changes: [NativeQueuedMutation]) async throws {
        let changes = changes.filter { [.spoonUpdate, .spoonDelete, .savedRecipeKeep, .savedRecipeRemove].contains($0.queueableKind) }
        guard !changes.isEmpty, !isForgettingWhoeverIsOnScreen else {
            return
        }
        let scope = currentQueueScope()
        try await dependencies.syncStore.updateQueue(accountID: scope.accountID, environment: scope.environment) { snapshot in
            let cachePatch = try NativeSyncEngine.drainedCachePatch(drainedMutations: changes, snapshot: snapshot, accountID: scope.accountID)
            return NativeQueueUpdate(
                queue: snapshot.queue,
                upsertingCachedRecords: cachePatch.upserting,
                deletingCachedRecordKeys: cachePatch.deletingCacheKeys
            )
        }
        // Someone else may have signed in meanwhile, and these aren't theirs to see.
        guard currentQueueScope() == scope else { return }
        let fallbackChef = optimisticRecipeChef
        let recipes = changes.reduce(currentContentState.recipes) { recipes, change in
            change.applyingOptimisticRecipeMutation(to: recipes, fallbackChef: fallbackChef, now: change.createdAt)
        }
        apply(stateMatchingCurrentSeverity(with: currentContentState.copy(
            recipes: recipes,
            savedRecipes: currentContentState.savedRecipes?.applying(changes, known: recipes)
        )))
    }

    /// Sends a create-recipe request and returns the new recipe's ID, so a photo chosen in the editor can
    /// be uploaded to it. `changes` is the recipe and its photo as the queue would hold them. Without them the answer is nil
    /// once someone else uses the app, because the upload would go out as them.
    public func executeRecipeCreateRequest(_ request: APIRequestBuilder, making changes: [NativeQueuedMutation] = []) async throws -> String? {
        let sent = try await deliver(request, decode: JSONValue.self, making: changes)
        let recipeID = RecipeCreateResponse.recipeID(from: sent.answer)
        if await bootstrap(for: sent.maker) {
            return recipeID
        }
        guard !changes.isEmpty else {
            return nil
        }
        // Once the recipe is made its photo isn't sent yet, and whoever is on screen by then must not send it.
        await keep(changes.compactMap { change in
            guard change.queueableKind == .coverUpload, let unsentID = change.recipeID, let recipeID else { return nil }
            return change.replacingResourceIDs([unsentID: recipeID])
        }, for: sent.maker)
        throw TokenRefreshError.missingSession
    }

    /// Shows what `maker`'s request did. False when someone else uses the app before or after that, so the answer isn't theirs.
    private func bootstrap(for maker: AuthSession?) async -> Bool {
        guard isOnScreen(maker) else {
            return false
        }
        await bootstrap()
        return isOnScreen(maker)
    }

    /// The cook using the app now.
    private var currentCook: SignedInCook? {
        Self.cook(in: currentContentState.authSessionState)
    }

    private static func cook(in state: NativeAuthSessionState) -> SignedInCook? {
        switch state {
        case .signedOut: nil
        case .authenticated(let session), .refreshRequired(let session): SignedInCook(session)
        }
    }

    /// The cook using the app now. A change made before the app has loaded anyone takes on whoever is signed in on this
    /// device first, so its answer, its retries and its place in the queue all belong to the cook who made it. This never
    /// renews their token: that can take long enough for someone else to sign in.
    private func loadedCook() async throws -> SignedInCook {
        guard let cook = try await loadedCookIfSignedIn() else { throw TokenRefreshError.missingSession }
        return cook
    }

    /// Nil when nobody is signed in on this device.
    private func loadedCookIfSignedIn() async throws -> SignedInCook? {
        if let currentCook { return currentCook }
        let generation = authGeneration
        let stored = try await dependencies.authSessionRepository.storedSession()
        let cook = stored.map { SignedInCook($0) }
        guard generation == authGeneration, currentCook == nil || cook.map({ isStillUsingApp($0) }) != false else {
            throw TokenRefreshError.missingSession
        }
        guard let session = stored else { return currentCook }
        if let currentCook { return currentCook }
        currentContentState = currentContentState.copy(authSessionState: .refreshRequired(session))
        return SignedInCook(session)
    }

    private func isStillUsingApp(_ cook: SignedInCook) -> Bool {
        guard let currentCook else { return false }
        return cook.isSame(as: currentCook)
    }

    /// The stored session, which has to be `cook`'s.
    private func session(of cook: SignedInCook?) async throws -> AuthSession {
        let session = try await dependencies.authSessionRepository.validSession()
        guard let cook, cook.isSame(as: SignedInCook(session)) else {
            throw TokenRefreshError.missingSession
        }
        return session
    }

    /// Sends a request to the account of the cook using the app now, and to nobody else's. Someone else can sign in, in this
    /// window or another, before it goes out or while the server answers. A failure then ends as `missingSession`, so nobody
    /// queues an offline copy in their name. `changes` is what the request makes, as the queue would hold it: unless the
    /// server took it or turned it down, it waits for its maker. The shopping list keeps its own changes (`isKeptByCaller`), so
    /// while their maker is on screen it hears that no answer came, even as they sign out.
    private func deliver<Value: Decodable & Equatable & Sendable>(
        _ request: APIRequestBuilder,
        decode valueType: Value.Type,
        making changes: [NativeQueuedMutation] = [],
        isKeptByCaller: Bool = false
    ) async throws -> (answer: Value, maker: AuthSession?, session: AuthSession) {
        let sender = try await loadedCook()
        var maker = currentContentState.authSessionState.session
        // What they make once forgotten can still be kept, if they have signed in again. What was out by then can't.
        var wasForgotten = isForgotten(maker)
        let generation = authGeneration
        // Taking up a later sign-in empties the screen, and the editor holds what was typed until the server has taken it.
        // The shopping list never takes one up here: that would drop the very change being sent.
        let holdsTheScreen = isKeptByCaller ? 0 : 1
        requestsHoldingTheScreen += holdsTheScreen
        do {
            let session = try await self.session(of: sender)
            // A change made after its maker signed in again elsewhere goes out under that sign-in, and is kept under it too.
            if !isKeptByCaller, canTakeUp(session) {
                maker = session
                wasForgotten = false
            }
            configuration = APIClientConfiguration(baseURL: dependencies.configuration.baseURL, session: session)
            let transport = dependencies.recipeEditorAPITransport(NativeAuthSessionAPIRefresher(
                authSessionRepository: dependencies.authSessionRepository,
                baseURL: dependencies.configuration.baseURL
            ))
            let answer = try await transport.send(request, configuration: configuration, decode: valueType).data
            requestsHoldingTheScreen -= holdsTheScreen
            if !isKeptByCaller { await takeUpStoredSignIn() }
            return (answer, maker, session)
        } catch {
            requestsHoldingTheScreen -= holdsTheScreen
            // Signing out ends the request while its maker is still on screen. `missingSession`: another window signed
            // them out, or signed someone else in. Someone forgotten isn't told to try again, as the screens would queue it.
            let hasBeenForgotten = !wasForgotten && isForgotten(maker)
            let isLeaving = isSigningOut || generation != authGeneration || error as? TokenRefreshError == .missingSession
                || hasBeenForgotten
            let failure = error as? APITransportError
            // Nothing is kept of a change the server turned down, so its maker hears why if they are still here, or back.
            let isRefused = failure?.turnedTheChangeDown == true
            // Nor of one that came without its copy for the queue, so a maker who is back can still save it. Before the
            // account is known, nobody can tell that it is them.
            let canBeSaved = failure?.isOffline == true && changes.isEmpty && sender.accountID != nil && !isSigningOut && !hasBeenForgotten
            let isUnanswered = failure?.isOffline == true || failure?.isIndeterminate == true
            guard !isStillUsingApp(sender) || (isLeaving && !isRefused && !canBeSaved && !(isKeptByCaller && isUnanswered)) else {
                throw error
            }
            await keep(isRefused ? [] : changes, for: maker, evenIfForgotten: wasForgotten)
            throw TokenRefreshError.missingSession
        }
    }

    /// Delivers a request, and gives its answer only to the person who made it. Anyone else gets `missingSession`.
    private func send<Value: Decodable & Equatable & Sendable>(
        _ request: APIRequestBuilder,
        decode valueType: Value.Type,
        making changes: [NativeQueuedMutation] = []
    ) async throws -> Value {
        let sent = try await deliver(request, decode: valueType, making: changes)
        guard isOnScreen(sent.maker) else {
            throw TokenRefreshError.missingSession
        }
        return sent.answer
    }

    private func send(_ request: APIRequestBuilder, making change: NativeQueuedMutation? = nil) async throws {
        _ = try await send(request, decode: JSONValue.self, making: change.map { [$0] } ?? [])
    }

    /// True for nil too: nobody else is known to be on screen.
    private func isOnScreen(_ session: AuthSession?) -> Bool {
        session.map { isStillUsingApp(SignedInCook($0)) } != false
    }

    /// Whether this device was told, in any window, to forget `maker` under this sign-in.
    private func isForgotten(_ maker: AuthSession?) -> Bool {
        maker.map { dependencies.forgottenPeople.contains(SignedInCook($0)) } == true
    }

    /// Whoever uses this window can be signed out everywhere and sign in again, both in another window, before this one has
    /// synced. True when `later` is that sign-in.
    private func canTakeUp(_ later: AuthSession) -> Bool {
        isForgettingWhoeverIsOnScreen && isOnScreen(later) && !isSigningOut && dependencies.forgottenPeople.isBack(SignedInCook(later))
    }

    /// Takes up their `later` sign-in, if it is that, so what they make here is kept as it is there.
    private func takeUp(_ later: AuthSession) {
        guard requestsHoldingTheScreen == 0, canTakeUp(later), let forgotten = currentContentState.authSessionState.session else {
            return
        }
        // This can run inside another window's sync, whose count of sign-outs says nothing about this window.
        Self.$syncPassAuthGeneration.withValue(nil) {
            // What is on screen is from before and went with that sign-in, except what they have made since.
            giveSavedWork(of: forgotten.returningWorkOwner, to: later)
            currentContentState = emptyContent(authSessionState: .authenticated(later), display: .synced)
            showWhoseSessionThisIs(.authenticated(later))
            apply(.restoringCache(currentContentState))
            queueVersion += 1
            requestSync()
        }
    }

    /// Looks for that later sign-in where every window keeps it, as nothing may have shown it yet.
    private func takeUpStoredSignIn() async {
        guard isForgettingWhoeverIsOnScreen, let stored = try? await dependencies.authSessionRepository.storedSession() else {
            return
        }
        takeUp(stored)
    }

    /// Whose name `maker`'s new work is saved under. Nil when none of it may be: this device was told to forget them, and
    /// nobody is signed in who is them or could be.
    private func ownerOfWork(by maker: AuthSession) async -> String? {
        guard isForgotten(maker) else { return maker.savedWorkOwner }
        let cook = SignedInCook(maker)
        guard !dependencies.forgottenPeople.isDeleted(cook) else { return nil }
        // While the Keychain can't be read nobody can tell, so the work waits for that.
        guard let read = try? await [dependencies.authSessionRepository.storedSession()] else { return maker.returningWorkOwner }
        guard let stored = read[0], !isForgotten(stored) else { return nil }
        let next = SignedInCook(stored)
        if next.isSame(as: cook) {
            return dependencies.forgottenPeople.isBack(next) ? stored.savedWorkOwner : nil
        }
        return next.accountID == nil && cook.accountID != nil ? maker.returningWorkOwner : nil
    }

    /// Whether a shopping change is only saved for now: nobody can tell yet if its maker is signed in, or changes made
    /// before anyone could are still to go out first.
    private func savesBeforeSending() async -> Bool {
        let maker = currentContentState.authSessionState.session
        if let maker, isForgotten(maker), await ownerOfWork(by: maker) == maker.returningWorkOwner { return true }
        return (try? await dependencies.syncStore.loadSnapshot().returningOwners(in: cacheEnvironment).isEmpty) == false
    }

    /// Whose name drafts and cooking progress are saved under, without waiting for the Keychain. `settleWorkOnScreen` has to
    /// follow, as nobody may be signed in who could be them. Nil when their account was deleted.
    private var ownerOfWorkOnScreen: String? {
        guard let session = currentContentState.authSessionState.session, isForgotten(session) else { return accountID }
        return dependencies.forgottenPeople.isDeleted(SignedInCook(session)) ? nil : session.returningWorkOwner
    }

    private func settleWorkOnScreen() {
        guard isForgettingWhoeverIsOnScreen else { return }
        Self.$syncPassAuthGeneration.withValue(nil) {
            _ = Task {
                await takeUpStoredSignIn()
                await settleReturningWork(besides: nil)
            }
        }
    }

    /// Once this device knows whose account is signed in, gives that account what its person made while they were forgotten,
    /// and deletes everyone else's such work. While the new sign-in has no account yet, all of it waits. `window` is about to
    /// show whoever is signed in.
    private func settleReturningWork(besides window: Int?) async {
        guard let edited = try? await dependencies.syncStore.loadSnapshot().returningOwners(in: cacheEnvironment),
              let drafted = try? dependencies.appStateStoreProvider()?.returningOwners(in: cacheEnvironment) ?? [],
              !edited.isEmpty || !drafted.isEmpty,
              let read = try? await [dependencies.authSessionRepository.storedSession()] else {
            return
        }
        var gone = edited.union(drafted)
        if let stored = read[0], !isForgotten(stored) {
            guard let accountID = stored.accountID else { return }
            for owner in Set([stored.returningWorkOwner, AuthSession.returningOwner(of: stored.unnamedQueueOwner)]) {
                gone.remove(owner)
                try? await dependencies.syncStore.giveEdits(of: owner, to: accountID, environment: cacheEnvironment)
                // A window that still shows them writes there. It hands the work over itself (`takeUp`).
                if !dependencies.forgottenPeople.forgottenOnScreen(besides: window).contains(where: { $0.returningWorkOwner == owner }) {
                    giveSavedWork(of: owner, to: stored)
                }
            }
        }
        guard !gone.isEmpty else { return }
        var changes: [NativeQueuedMutation] = []
        for owner in gone {
            changes += (try? await dependencies.syncStore.emptyQueue(accountID: owner, environment: cacheEnvironment)) ?? []
        }
        await wipeSavedWork(of: Array(gone), andPhotosOf: changes)
    }

    /// Until the sign-in screen is up, someone whose account was deleted or signed out everywhere can still cook and write.
    /// What the server or the app itself puts on their screen isn't saved, and what they make is only if `ownerOfWork` says so.
    private var isForgettingWhoeverIsOnScreen: Bool {
        isForgotten(currentContentState.authSessionState.session)
    }

    /// Saves changes for the person who made them, who is no longer signed in here, and shows whoever is.
    private func keep(
        _ changes: [NativeQueuedMutation], for maker: AuthSession?, in environment: NativeCacheEnvironment? = nil, evenIfForgotten: Bool = false
    ) async {
        await save(changes, for: maker, in: environment ?? cacheEnvironment, evenIfForgotten: evenIfForgotten)
        // Signing out, even when it fails, ends with a sync of its own, and so does forgetting someone. One started here
        // would still be for the account that is leaving. Nor is one needed when nothing was saved and someone else is on
        // screen already.
        guard !isSigningOut, evenIfForgotten || !isForgotten(maker), !changes.isEmpty || isOnScreen(maker) else {
            return
        }
        queueVersion += 1
        requestSync(trigger: .foreground)
    }

    private func fetchShoppingListForReconciliation() async throws -> ShoppingListState {
        ShoppingListState(readData: try await deliver(ShoppingListRequests.readShoppingList(), decode: ShoppingListReadData.self).answer)
    }

    /// Saves changes where their maker's next sync in `environment` finds them. One of them may be saved there already.
    /// Someone this device was told to forget leaves nothing, except changes made after that (`evenIfForgotten`) that
    /// `ownerOfWork` keeps.
    private func save(
        _ changes: [NativeQueuedMutation], for maker: AuthSession?, in environment: NativeCacheEnvironment, evenIfForgotten: Bool = false
    ) async {
        guard let maker, !changes.isEmpty, evenIfForgotten || !isForgotten(maker), let owner = await ownerOfWork(by: maker) else {
            return
        }
        for change in changes {
            try? change.saveStagedMedia(to: dependencies.stagedMediaDirectory)
        }
        do {
            _ = try await dependencies.syncStore.updateQueue(accountID: owner, environment: environment) { snapshot in
                let queued = Set(snapshot.queue.mutations.map(\.clientMutationID))
                return NativeQueueUpdate(queue: try snapshot.queue.appending(contentsOf: changes.filter { !queued.contains($0.clientMutationID) }))
            }
        } catch {
            // Nothing would ever send or remove them.
            await deletePhotos(of: changes)
        }
    }

    /// Saves the shopping changes still waiting to be sent for the person who made them. Call it before this store goes
    /// away, as it does when the person moves to another server.
    public func keepWaitingShoppingChanges() async {
        let maker = currentContentState.authSessionState.session
        await save(shoppingMutationCoordinator.resetScope(), for: maker, in: cacheEnvironment, evenIfForgotten: true)
    }

    /// Nil when there is nothing to show. An answer that comes once someone else uses the app throws `missingSession`.
    /// `change` is the same change as the queue would hold it, for a request that has one.
    public func executeSettingsActionRequest(
        _ request: APIRequestBuilder,
        responseHandling: SettingsActionResponseHandling,
        making change: NativeQueuedMutation? = nil
    ) async throws -> SettingsActionOutcome? {
        switch responseHandling {
        case .refreshOnly:
            try await send(request, making: change)
            await bootstrap()
            return nil
        case .refreshInBackground:
            try await send(request, making: change)
            _ = requestSync(trigger: .launch)
            return nil
        case .captureCreatedAPIToken:
            let sent = try await deliver(request, decode: SettingsCreatedAPIToken.self)
            // Nobody else may see it.
            guard await bootstrap(for: sent.maker) else {
                throw TokenRefreshError.missingSession
            }
            return .createdAPIToken(sent.answer)
        case .captureAccountExport(let username):
            let export = try await send(request, decode: JSONValue.self)
            return .exportedAccountData(try AccountExportFile(
                username: username,
                exportedAt: dependencies.now(),
                export: export
            ))
        case .deleteAccountThenSignOutLocally:
            let cook = try await loadedCook()
            let sent = try await deliver(request, decode: AccountDeletionResult.self)
            let isStillTheirs = isOnScreen(sent.maker)
            // The stored session can know the account before the screen does.
            let hasSignedOut = try await leaveDeletedAccount(of: cook.accountID == nil ? SignedInCook(sent.session) : cook)
            guard isStillTheirs else {
                throw TokenRefreshError.missingSession
            }
            return hasSignedOut ? .deletedAccount(sent.answer) : nil
        case .captureChefBlocks:
            return .chefBlocks(try await send(request, decode: ChefBlockListResponse.self).blocks)
        }
    }

    /// Throws once someone else uses the app, because the screen opens the recipe this returns.
    public func executeCaptureImportRequest(_ request: APIRequestBuilder) async throws -> RecipeImportResponse {
        let answer = try await send(request, decode: RecipeImportResponse.self)
        if let recipe = answer.recipe {
            var recipes = currentContentState.recipes.filter { $0.id != recipe.id }
            recipes.insert(recipe, at: 0)
            apply(stateMatchingCurrentSeverity(with: currentContentState.copy(recipes: recipes)))
        }
        return answer
    }

    /// Removes the signed-in account's private data from the system search and entity indexes on this device.
    private func purgeLocalAccountData() async {
        await keepWaitingShoppingChanges()
        let currentAccountID = accountID
        let shoppingItemIDs = currentContentState.shoppingList?.activeItems.map(\.id) ?? []
        let makePurgePlan = ShoppingEntityIndexPurgePlan.accountScopePurge(accountID:environment:shoppingItemIDs:)
        let purgePlan = makePurgePlan(currentAccountID, cacheEnvironment, shoppingItemIDs)
        await purgeShoppingEntityIdentifiers(ShoppingEntityCatalog.purgeEntityIdentifiers(
            accountID: currentAccountID,
            environment: cacheEnvironment,
            plan: purgePlan
        ), domainIdentifiers: ShoppingEntityCatalog.purgeDomainIdentifiers(
            accountID: currentAccountID,
            environment: cacheEnvironment,
            plan: purgePlan
        ), accountID: currentAccountID, environment: cacheEnvironment)
        let spoonIDs = currentContentState.recipes.flatMap { recipe in
            recipe.recentSpoons.compactMap { spoon in
                spoon.deletedAt == nil ? spoon.id : nil
            }
        }
        let spoonPurgePlan = SpoonEntityIndexPurgePlan.accountScopePurge(
            accountID: currentAccountID,
            environment: cacheEnvironment,
            spoonIDs: spoonIDs
        )
        await purgeSpoonEntityIdentifiers(SpoonEntityCatalog.purgeEntityIdentifiers(
            accountID: currentAccountID,
            environment: cacheEnvironment,
            plan: spoonPurgePlan
        ), domainIdentifiers: SpoonEntityCatalog.purgeDomainIdentifiers(
            accountID: currentAccountID,
            environment: cacheEnvironment,
            plan: spoonPurgePlan
        ), accountID: currentAccountID, environment: cacheEnvironment)
        let savedAt = NativeLiveAppStoreClock.isoString(dependencies.now())
        let captureDraftSnapshot = currentContentState.captureDraft.map { draft in
            NativeAppSnapshot.bootstrap(
                shoppingList: currentContentState.shoppingList,
                accountID: currentAccountID,
                environment: cacheEnvironment,
                savedAt: savedAt
            ).recordingCaptureDraft(draft, savedAt: savedAt)
        }
        let captureDraftPurgePlan = CaptureDraftEntityIndexPurgePlan.accountScopePurge(
            appSnapshot: captureDraftSnapshot,
            cacheSnapshot: nil,
            accountID: currentAccountID,
            environment: cacheEnvironment
        )
        await purgeCaptureDraftEntityIdentifiers(CaptureDraftEntityCatalog.purgeEntityIdentifiers(
            accountID: currentAccountID,
            environment: cacheEnvironment,
            plan: captureDraftPurgePlan
        ), domainIdentifiers: CaptureDraftEntityCatalog.purgeDomainIdentifiers(
            accountID: currentAccountID,
            environment: cacheEnvironment,
            plan: captureDraftPurgePlan
        ), accountID: currentAccountID, environment: cacheEnvironment)
        let chefProfileIDs = currentContentState.cachedProfiles.map(\.profile.id)
        let chefProfilePurgePlan = ChefProfileEntityIndexPurgePlan.accountScopePurge(
            accountID: currentAccountID,
            environment: cacheEnvironment,
            profileIDs: chefProfileIDs
        )
        await purgeChefProfileEntityIdentifiers(ChefProfileEntityCatalog.purgeEntityIdentifiers(
            accountID: currentAccountID,
            environment: cacheEnvironment,
            plan: chefProfilePurgePlan
        ), domainIdentifiers: ChefProfileEntityCatalog.purgeDomainIdentifiers(
            accountID: currentAccountID,
            environment: cacheEnvironment,
            plan: chefProfilePurgePlan
        ), accountID: currentAccountID, environment: cacheEnvironment)
        let recipeCookbookPurgePlan = RecipeCookbookEntityIndexPurgePlan.accountScopePurge(
            accountID: currentAccountID,
            environment: cacheEnvironment,
            recipeIDs: currentContentState.recipes.map(\.id),
            cookbookIDs: currentContentState.cookbooks.map(\.id)
        )
        await purgeRecipeCookbookEntityIdentifiers(RecipeCookbookEntityCatalog.purgeEntityIdentifiers(
            accountID: currentAccountID,
            environment: cacheEnvironment,
            plan: recipeCookbookPurgePlan
        ), domainIdentifiers: RecipeCookbookEntityCatalog.purgeDomainIdentifiers(
            accountID: currentAccountID,
            environment: cacheEnvironment,
            plan: recipeCookbookPurgePlan
        ), accountID: currentAccountID, environment: cacheEnvironment)
    }

    public func performSettingsSessionOperation(_ operation: SettingsSessionOperation) async throws {
        try await endSession(by: operation)
    }

    /// Given who is `leaving` and what was on their screen, ends only their session: someone who signed in since stays.
    private func endSession(by operation: SettingsSessionOperation, leaving: (cook: SignedInCook, content: NativeShellContentState)? = nil) async throws {
        switch operation {
        case .logout, .revokeAndLogout, .signOutLocally:
            isSigningOut = true
            var hasSignedOut = false
            defer {
                isSigningOut = false
                // The sync at the end isn't reached when this throws, and a change may have been kept for it meanwhile.
                if !hasSignedOut {
                    queueVersion += 1
                    requestSync(trigger: .foreground)
                }
            }
            // This goes first, while the account is still signed in. One being turned on right now counts too. If the
            // server can't be told, it keeps sending, so signing back in still shows them as on, with a way to stop.
            if operation != .signOutLocally,
               let deviceID = deviceNotifications?.apnsRegistration?.deviceID ?? devicesTurningOn.last,
               await stopDeviceNotifications(deviceID: deviceID) {
                await forgetDeviceNotifications()
            }
            // A sync that is already running belongs to the account signing out: drop whatever it finishes, and
            // make it run one more pass, which finds no session and shows the signed-out screen.
            authGeneration += 1
            queueVersion += 1
            let contentLeaving = leaving?.content ?? currentContentState
            await keepWaitingShoppingChanges()
            var failure: (any Error)?
            do {
                if let leaving {
                    // A sync can renew their token meanwhile, so this looks again until the session isn't theirs. One that
                    // stays as it was isn't this server's to clear any more, because another server was chosen.
                    var asked: String?
                    while let session = try await dependencies.authSessionRepository.storedSession(), session.refreshToken != asked, leaving.cook.isSameAccount(as: SignedInCook(session)) {
                        asked = session.refreshToken
                        try await dependencies.authSessionRepository.clearLocalSession(withRefreshToken: session.refreshToken)
                    }
                } else if operation == .signOutLocally {
                    try await dependencies.authSessionRepository.clearLocalSession()
                } else {
                    try await dependencies.authSessionRepository.revokeAndLogout()
                }
            } catch {
                // The session can be gone all the same, so the purge still runs.
                failure = error
            }
            // A sync that began while the server was told still had the session, so it is dropped the same way.
            authGeneration += 1
            queueVersion += 1
            // The purge waits until the session is gone: a sync can finish while the server answers, and the app then
            // indexes this account again. If that sync already found nobody signed in, purge the account that was.
            // Someone who signed in while a deleted account was cleared away can be on screen by now, and keeps their entries.
            if leaving != nil || currentCook == nil {
                currentContentState = contentLeaving
            }
            await purgeLocalAccountData()
            // They hold what other people wrote. After the session is gone, so a read still on its way saves nothing. A
            // deleted account's went with `forgetAccount`, and what is there by now is someone else's.
            if leaving == nil {
                try? await HouseholdSync.forget(on: dependencies.syncStore)
            }
            if let failure {
                throw failure
            }
            hasSignedOut = true
        }
        await bootstrap()
    }

    /// Asks for this device's token when someone turns notifications on. Fails if they signed out before they answered
    /// the system's question, which on the Mac doesn't block the app.
    public func requestDeviceRegistration(
        _ request: @MainActor () async throws -> NotificationAPNsAction
    ) async throws -> NotificationAPNsAction {
        let signOutCount = dependencies.deviceNotifications?.signOutCount
        guard await isStillSignedIn(), signOutCount == dependencies.deviceNotifications?.signOutCount else {
            throw NotificationAPNsNativeBridgeError.deviceTokenUnavailable
        }
        // From here a sync leaves the device alone, so it can't stop what is being turned on.
        markDeviceUpToDate()
        dependencies.deviceNotifications?.turnOnStarted()
        do {
            let action = try await request()
            dependencies.deviceNotifications?.turnOnEnded()
            return action
        } catch {
            dependencies.deviceNotifications?.turnOnEnded()
            await stopDeviceAfterFailedTurnOn()
            throw error
        }
    }

    private func markDeviceUpToDate() {
        if let accountID = trustedAccountID(for: currentContentState.authSessionState) {
            dependencies.deviceNotifications?.markUpToDate(for: accountID)
        }
    }

    /// Whether this store's account is the one signed in on this device. Siri or another window may have signed it out,
    /// and this store only finds out at its next sync.
    private func isStillSignedIn() async -> Bool {
        let accountID = trustedAccountID(for: currentContentState.authSessionState)
        let stored = try? await dependencies.authSessionRepository.storedSession()
        return accountID != nil && stored?.accountID == accountID
    }

    /// Turns notifications on or off for this device: sends the change, or queues it when there is no connection. Then it
    /// remembers the answer, because the server never tells the app which devices it sends to.
    public func changeDeviceNotifications(_ plan: NotificationAPNsActionPlan) async throws {
        guard let change = plan.deviceChange, !isSigningOut else {
            return
        }
        guard change.isOn else {
            try await sendDeviceChange(change, plan: plan)
            return
        }
        devicesTurningOn.append(change.deviceID)
        dependencies.deviceNotifications?.turnOnStarted()
        let result: Result<Bool, any Error>
        do {
            result = .success(try await sendDeviceChange(change, plan: plan))
        } catch {
            result = .failure(error)
        }
        devicesTurningOn.removeLast()
        dependencies.deviceNotifications?.turnOnEnded()
        if (try? result.get()) != true {
            await stopDeviceAfterFailedTurnOn()
        }
        _ = try result.get()
    }

    /// True once the change is made and remembered.
    @discardableResult
    private func sendDeviceChange(_ change: APNsDeviceChange, plan: NotificationAPNsActionPlan) async throws -> Bool {
        let generation = authGeneration
        let signOutCount = dependencies.deviceNotifications?.signOutCount
        // When someone signs out while it is sent, the answer belongs to the account that left.
        do {
            guard try await submitDeviceNotifications(plan), generation == authGeneration else {
                return false
            }
        } catch TokenRefreshError.missingSession where generation != authGeneration {
            return false
        }
        if !change.isOn {
            deviceStopCount += 1
        } else if signOutCount == dependencies.deviceNotifications?.signOutCount {
            // Otherwise Siri or another window signed out meanwhile, so signing back in has to register again.
            markDeviceUpToDate()
        }
        do {
            try rememberDeviceNotifications(change)
        } catch where !change.isOn {
            // They are off, so a failed cache write must not report otherwise. One that can't be remembered as on is
            // stopped again, so that has to be reported.
        }
        return true
    }

    /// Asking Apple for a token makes the device take notifications again, so one that led nowhere has to stop it: but
    /// not while another Turn On needs it, nor when someone else has signed in since. The next sync checks again.
    private func stopDeviceAfterFailedTurnOn() async {
        let isStillSignedIn = await isStillSignedIn()
        guard let device = dependencies.deviceNotifications, !device.isTurningOn else {
            return
        }
        if !isStillSignedIn || !stopDeviceIfSavedAsOff() {
            device.needsSettingUp()
        }
    }

    /// False when the server turned the change down.
    private func submitDeviceNotifications(_ plan: NotificationAPNsActionPlan) async throws -> Bool {
        if case .queueMutation(let mutation, let drainImmediately)? = plan.queuePreflightDecision(queuedMutations: currentContentState.queuedMutations) {
            return try await queueMutations([mutation], drainImmediately: drainImmediately).submittedConflicts.isEmpty
        }
        if let request = plan.remoteRequestBuilder {
            do {
                // Nothing is kept for someone who signs out meanwhile: signing out turns notifications off on this device.
                try await send(request)
            } catch let error as APITransportError where error.isOffline {
                try await queueMutations([plan.offlineFallbackMutation].compactMap(\.self))
            }
        }
        return true
    }

    /// Runs after every sync, and sets this device up once per launch and once after each sign-in. It registers again if
    /// the account has notifications on, because Apple can change its token at any time and signing out made it turn them
    /// away. If the account has them off, it stops any that someone else left coming. A try that fails goes again after
    /// the next sync.
    func renewDeviceNotificationsIfNeeded() {
        guard let device = dependencies.deviceNotifications, deviceRenewal == nil, !sessionExpired,
              let accountID = trustedAccountID(for: currentContentState.authSessionState), !device.isUpToDate(for: accountID) else {
            return
        }
        deviceRenewal = Task { @MainActor [self] in
            let signOutCount = device.signOutCount
            var isDone = false
            // Checked again after the session is read, because someone can sign out or turn them on during the read.
            if await isStillSignedIn(), signOutCount == device.signOutCount, !device.isUpToDate(for: accountID) {
                if deviceNotifications != nil {
                    isDone = await renewDeviceNotifications(device.register)
                } else {
                    isDone = stopDeviceIfSavedAsOff()
                }
            }
            deviceRenewal = nil
            if signOutCount == device.signOutCount, isDone {
                device.markUpToDate(for: accountID)
            }
            if signOutCount != device.signOutCount || accountID != trustedAccountID(for: currentContentState.authSessionState) {
                // Someone signed out or in meanwhile, while this was in the way.
                renewDeviceNotificationsIfNeeded()
            }
        }
    }

    /// Registers this device again if notifications are on for it. False when it should be tried again.
    @discardableResult
    func renewDeviceNotifications(_ registration: @MainActor () async throws -> NotificationAPNsAction) async -> Bool {
        guard !isSigningOut, !sessionExpired, deviceNotifications?.connectivity == .online, let action = try? await registration(),
              // Asking Apple for the token takes a moment, and they may have been turned off meanwhile.
              !isSigningOut, let viewModel = deviceNotifications, let device = viewModel.apnsRegistration,
              let plan = try? viewModel.actionPlanner.plan(action) else {
            return false
        }
        let stopCount = deviceStopCount
        let answer = try? await submitDeviceNotifications(plan)
        // Turned off while this was sent: the server may have handled this one last, so tell it to stop again.
        if deviceStopCount != stopCount {
            await stopDeviceNotifications(deviceID: device.deviceID)
        }
        return answer != nil
    }

    /// Nil when notifications are off for this device.
    private var deviceNotifications: NotificationAPNsSurfaceViewModel? {
        currentContentState.notificationAPNsSurfaceViewModel.flatMap { $0.isRegistered ? $0 : nil }
    }

    /// When this account has notifications off, any the device still takes are someone else's, so it stops: after a sync,
    /// and after a Turn On that failed. It reads the saved answer, because the screen can be empty for a moment while a
    /// sync has trouble. When that can't be read they may be someone else's too, so it stops, but the answer is false, as
    /// it is when they are on: the device has to be set up again once it can.
    private func stopDeviceIfSavedAsOff() -> Bool {
        let saved = try? loadOrCreateCacheSnapshot(authSessionState: currentContentState.authSessionState).value
        guard saved?.record(for: .apnsStatus) == nil else {
            return false
        }
        dependencies.deviceNotifications?.stop()
        return saved != nil
    }

    /// The server keeps sending to a device after it signs out, so whoever uses it next would see this account's
    /// notifications. False when the server could not be told; signing out goes ahead all the same.
    @discardableResult
    private func stopDeviceNotifications(deviceID: String) async -> Bool {
        let stopped: Void? = try? await send(PrivateAccountRequests.revokeAPNSDevice(
            deviceID: deviceID,
            clientMutationID: "cm_apns_stop_\(UUID().uuidString)"
        ))
        return stopped != nil
    }

    /// The server has stopped, so signing back in must not show this device as on, nor send a change still waiting to
    /// turn it on.
    private func forgetDeviceNotifications() async {
        let scope = currentQueueScope()
        try? await dependencies.syncStore.removeDeviceRegistrations(accountID: scope.accountID, environment: scope.environment)
        guard let snapshot = try? loadOrCreateCacheSnapshot(authSessionState: currentContentState.authSessionState).value,
              snapshot.record(for: .apnsStatus) != nil else {
            return
        }
        try? dependencies.cacheStore.save(snapshot.withoutDeviceNotifications())
    }

    private func rememberDeviceNotifications(_ change: APNsDeviceChange) throws {
        let snapshot = try loadOrCreateCacheSnapshot(authSessionState: currentContentState.authSessionState).value
        let domain = NativeCacheDomain.apnsStatus
        var records = try snapshot.withoutDeviceNotifications().records
        if change.isOn {
            records.append(try NativeCacheRecord(
                id: domain.stableRecordID,
                metadata: NativeCacheRecordMetadata(
                    accountID: snapshot.accountID,
                    environment: snapshot.environment,
                    schemaVersion: NativeDurableCacheSnapshot.currentSchemaVersion,
                    domain: domain,
                    fetchedAt: dependencies.now(),
                    lastValidatedAt: dependencies.now(),
                    sourceEndpoint: "/api/v1/me/apns-devices",
                    serverRevision: nil
                ),
                payload: .apnsStatus(deviceID: change.deviceID, registrationState: .registered)
            ))
        }
        let nextSnapshot = try snapshot.copy(records: records)
        try dependencies.cacheStore.save(nextSnapshot)
        apply(stateMatchingCurrentSeverity(with: currentContentState.copy(
            notificationAPNsSurfaceData: .some(NativeShellContentState.restoreNotificationAPNsSnapshot(cacheSnapshot: nextSnapshot))
        )))
    }

    /// The server has deleted `cook`'s account. False when they no longer use the app: then only what is theirs goes, and
    /// whoever does use it stays signed in with everything they have.
    private func leaveDeletedAccount(of cook: SignedInCook) async throws -> Bool {
        // Changes not sent yet go with the account. Saved from now on, they would come back after the wipe.
        dependencies.forgottenPeople.forget(cook, isDeleted: true)
        // A sign-out that is already running ends the session itself. A second one could end the next cook's.
        if await isStoredSession(of: cook), isStillUsingApp(cook), !isSigningOut {
            try await signOutLocallyAfterAccountDeletion(of: cook)
            return (try? await dependencies.authSessionRepository.storedSession()) == nil
        }
        let usesApp = isStillUsingApp(cook)
        let isOnScreen = usesApp && !isSigningOut
        if usesApp {
            // Drop whatever a running sync finishes for the deleted account.
            authGeneration += 1
            queueVersion += 1
        }
        if isOnScreen {
            await purgeLocalAccountData()
        }
        if let accountID = cook.accountID {
            await wipeLocalStores(of: accountID)
        }
        // Someone who signs in the same way again saves under the same name, so what is there by now can be the new account's.
        let stored = (try? await dependencies.authSessionRepository.storedSession()).map { SignedInCook($0) }
        let isSharedWithNextCook = stored.map { $0.unnamedWorkOwner == cook.unnamedWorkOwner && !cook.isSameAccount(as: $0) } ?? false
        if let unnamedWorkOwner = cook.unnamedWorkOwner, !isSharedWithNextCook {
            let waiting = try? await dependencies.syncStore.emptyQueue(accountID: unnamedWorkOwner, environment: cacheEnvironment)
            await wipeSavedWork(of: [unnamedWorkOwner], andPhotosOf: waiting)
        }
        if isOnScreen {
            // Show the cook whose session this is now.
            await bootstrap()
        }
        return false
    }

    /// True when the session kept on this device is `cook`'s, or there is none.
    private func isStoredSession(of cook: SignedInCook?) async -> Bool {
        let stored = (try? await dependencies.authSessionRepository.storedSession()).map { SignedInCook($0) }
        return stored.map { cook?.isSameAccount(as: $0) == true } ?? true
    }

    /// After DELETE /api/v1/me succeeds the account, and every token it held, is gone on the server, so a revoke
    /// has nothing left to do. Wipe what this device kept for the account (the queue of changes waiting to sync,
    /// which can never be sent now, the durable cache and the app-state snapshot), then sign out locally, which
    /// also clears the system search index.
    private func signOutLocallyAfterAccountDeletion(of cook: SignedInCook) async throws {
        sessionExpired = false
        // Drop whatever a sync already running finishes, so it cannot write the deleted account back after the wipe.
        authGeneration += 1
        queueVersion += 1
        let content = currentContentState
        await wipeLocalAccountStores(of: content.authSessionState)
        if let accountID = cook.accountID {
            let waiting = try? await dependencies.syncStore.forgetAccount(accountID, environment: cacheEnvironment)
            await deletePhotos(of: waiting?.mutations)
        }
        try await endSession(by: .signOutLocally, leaving: (cook, content))
    }

    public func purgeShoppingEntityIdentifiers(
        _ identifiers: [String],
        domainIdentifiers: [String] = [],
        accountID: String? = nil,
        environment: NativeCacheEnvironment? = nil
    ) async {
        let uniqueIdentifiers = Self.uniquePreservingOrder(identifiers)
        let uniqueDomainIdentifiers = Self.uniquePreservingOrder(domainIdentifiers)
        let request = NativeShoppingEntityIndexPurgeRequest(
            identifiers: uniqueIdentifiers,
            domainIdentifiers: uniqueDomainIdentifiers,
            accountID: accountID ?? self.accountID,
            environment: environment ?? cacheEnvironment
        )
        guard !request.isEmpty else {
            return
        }

        await dependencies.shoppingEntityIndexPurge(request)
    }

    public func purgeSpoonEntityIdentifiers(
        _ identifiers: [String],
        domainIdentifiers: [String] = [],
        accountID: String? = nil,
        environment: NativeCacheEnvironment? = nil
    ) async {
        let uniqueIdentifiers = Self.uniquePreservingOrder(identifiers)
        let uniqueDomainIdentifiers = Self.uniquePreservingOrder(domainIdentifiers)
        let request = NativeSpoonEntityIndexPurgeRequest(
            identifiers: uniqueIdentifiers,
            domainIdentifiers: uniqueDomainIdentifiers,
            accountID: accountID ?? self.accountID,
            environment: environment ?? cacheEnvironment
        )
        guard !request.isEmpty else {
            return
        }

        await dependencies.spoonEntityIndexPurge(request)
    }

    public func purgeCaptureDraftEntityIdentifiers(
        _ identifiers: [String],
        domainIdentifiers: [String] = [],
        accountID: String? = nil,
        environment: NativeCacheEnvironment? = nil
    ) async {
        let uniqueIdentifiers = Self.uniquePreservingOrder(identifiers)
        let uniqueDomainIdentifiers = Self.uniquePreservingOrder(domainIdentifiers)
        let request = NativeCaptureDraftEntityIndexPurgeRequest(
            identifiers: uniqueIdentifiers,
            domainIdentifiers: uniqueDomainIdentifiers,
            accountID: accountID ?? self.accountID,
            environment: environment ?? cacheEnvironment
        )
        guard !request.isEmpty else {
            return
        }

        await dependencies.captureDraftEntityIndexPurge(request)
    }

    public func purgeChefProfileEntityIdentifiers(
        _ identifiers: [String],
        domainIdentifiers: [String] = [],
        accountID: String? = nil,
        environment: NativeCacheEnvironment? = nil
    ) async {
        let uniqueIdentifiers = Self.uniquePreservingOrder(identifiers)
        let uniqueDomainIdentifiers = Self.uniquePreservingOrder(domainIdentifiers)
        let request = NativeChefProfileEntityIndexPurgeRequest(
            identifiers: uniqueIdentifiers,
            domainIdentifiers: uniqueDomainIdentifiers,
            accountID: accountID ?? self.accountID,
            environment: environment ?? cacheEnvironment
        )
        guard !request.isEmpty else {
            return
        }

        await dependencies.chefProfileEntityIndexPurge(request)
    }

    public func purgeRecipeCookbookEntityIdentifiers(
        _ identifiers: [String],
        domainIdentifiers: [String] = [],
        accountID: String? = nil,
        environment: NativeCacheEnvironment? = nil
    ) async {
        let uniqueIdentifiers = Self.uniquePreservingOrder(identifiers)
        let uniqueDomainIdentifiers = Self.uniquePreservingOrder(domainIdentifiers)
        let request = NativeRecipeCookbookEntityIndexPurgeRequest(
            identifiers: uniqueIdentifiers,
            domainIdentifiers: uniqueDomainIdentifiers,
            accountID: accountID ?? self.accountID,
            environment: environment ?? cacheEnvironment
        )
        guard !request.isEmpty else {
            return
        }

        await dependencies.recipeCookbookEntityIndexPurge(request)
    }

    private var optimisticRecipeChef: ChefSummary {
        currentContentState.recipes.first?.chef ?? currentContentState.cookbooks.first?.chef ?? ChefSummary(id: accountID, username: "Spoonjoy")
    }

    private static func clientMutationIDsToDiscard(
        from queue: NativeMutationQueue,
        startingAt clientMutationID: String
    ) -> Set<String> {
        // The discarded edit, and every edit that names something it created on this device (and so on, in queue
        // order). Other edits to the same recipe or list are kept: they do not need the discarded one.
        var discarded: Set<String> = [clientMutationID]
        for mutation in queue.mutations where discarded.contains(where: { mutation.referencesLocalIDs(createdBy: $0) }) {
            discarded.insert(mutation.clientMutationID)
        }
        return discarded
    }

    /// Whose queue a change made now goes into: the account's, or this sign-in's until a sync has named the account.
    /// Signed out, there is no session at all, so edits get no scope and never join whichever account signs in next.
    private func currentQueueScope() -> (accountID: String?, environment: NativeCacheEnvironment?) {
        guard let session = currentContentState.authSessionState.session else {
            return (nil, nil)
        }
        return (session.savedWorkOwner, cacheEnvironment)
    }

    private func finishLaunchRestore() {
        guard !hasFinishedLaunchRestore else {
            return
        }
        hasFinishedLaunchRestore = true
        let appStateStore = dependencies.appStateStoreProvider()
        // The file holds this launch's records too (each was written as it arrived), plus any from a launch that was
        // killed before its restore. Memory covers a write that failed.
        let persisted = appStateStore?.loadPendingLaunchRecords() ?? NativeLaunchPendingRecords()
        let pending = NativeLaunchPendingRecords(
            cookProgress: persisted.cookProgress + cookProgressAwaitingLaunchRestore.filter { !persisted.cookProgress.contains($0) }
        )
        let progress = pending.progressToReplay(over: currentContentState.cookProgressByRecipeID, at: dependencies.now())
        let route = routeAwaitingLaunchRestore ?? persisted.routeStateIdentifier.flatMap(AppRoute.init(stateIdentifier:))
        // If this clear fails, the next launch's replay skips what this one stores (or what has gone stale).
        forgetPendingLaunchRecords()
        progress.forEach(recordCookProgress)
        if let route {
            recordingOpenedRoute(route)
        }
    }

    private func forgetPendingLaunchRecords() {
        cookProgressAwaitingLaunchRestore = []
        routeAwaitingLaunchRestore = nil
        try? dependencies.appStateStoreProvider()?.clearPendingLaunchRecords()
    }

    private func persistPendingLaunchRecords(_ appStateStore: NativeAppStateStore, update: (inout NativeLaunchPendingRecords) -> Void) {
        var records = appStateStore.loadPendingLaunchRecords()
        update(&records)
        try? appStateStore.savePendingLaunchRecords(records)
    }

    public func recordingOpenedRoute(_ route: AppRoute) {
        guard !isForgettingWhoeverIsOnScreen, let appStateStore = dependencies.appStateStoreProvider() else {
            return
        }

        do {
            let savedAt = NativeLiveAppStoreClock.isoString(dependencies.now())
            let fallback = NativeAppSnapshot.bootstrap(
                shoppingList: currentContentState.shoppingList,
                accountID: accountID,
                environment: cacheEnvironment,
                savedAt: savedAt
            )
            let record = try appStateStore.loadOrCreate(fallback: fallback)
            let isScoped = record.value.isScoped(accountID: accountID, environment: cacheEnvironment)
            guard isScoped || hasFinishedLaunchRestore else {
                routeAwaitingLaunchRestore = route
                persistPendingLaunchRecords(appStateStore) { $0.routeStateIdentifier = route.stateIdentifier }
                return
            }
            // Until a sync names the account, the chef may be the one whose drafts these are: opening a page, such as
            // closing Settings over the sign-in screen, must not replace them.
            guard isScoped || trustedAccountID(for: currentContentState.authSessionState) != nil else {
                return
            }
            let baseSnapshot = try appStateStore.loadOwn(fallback: fallback)
            try appStateStore.save(
                baseSnapshot
                    .completingFirstRun(savedAt: savedAt)
                    .recordingOpenedRoute(route, savedAt: savedAt)
            )
        } catch {
            return
        }
    }

    public func recordCookProgress(_ progress: CookModeProgress) {
        guard let owner = ownerOfWorkOnScreen, let appStateStore = dependencies.appStateStoreProvider() else {
            return
        }
        defer { settleWorkOnScreen() }

        do {
            let savedAt = NativeLiveAppStoreClock.isoString(dependencies.now())
            let fallback = emptyAppSnapshot(of: owner, savedAt: savedAt)
            let record = try appStateStore.loadOrCreate(fallback: fallback)
            let isScoped = record.value.isScoped(accountID: owner, environment: cacheEnvironment)
            guard isScoped || hasFinishedLaunchRestore else {
                cookProgressAwaitingLaunchRestore.append(progress)
                persistPendingLaunchRecords(appStateStore) { $0.cookProgress.append(progress) }
                return
            }
            let baseSnapshot = try appStateStore.loadOwn(fallback: fallback)
            try appStateStore.save(
                baseSnapshot
                    .completingFirstRun(savedAt: savedAt)
                    .updatingCookProgress(progress, savedAt: savedAt)
            )

            var nextProgress = currentContentState.cookProgressByRecipeID
            nextProgress[progress.recipeID] = progress
            apply(stateMatchingCurrentSeverity(with: currentContentState.copy(cookProgressByRecipeID: nextProgress)))
            scheduleCookSessionPush(recipeID: progress.recipeID)
        } catch {
            return
        }
    }

    /// A recipe was opened in cook mode: read its progress from the server at the next sync, so a step or
    /// checked ingredient from another device shows up. Returns at once; the store's sync does the network work.
    public func cookModeOpened(recipeID: String) {
        guard case .authenticated = currentContentState.authSessionState else {
            return
        }
        cookPullRecipeIDs.insert(recipeID)
        cookSyncOffRecipeIDs.remove(recipeID)
        requestCookSync()
    }

    /// The app is leaving the foreground: cook changes still waiting for their pause go now, before the app is
    /// suspended. Sends nothing when the server has everything. Nil when signed out.
    @discardableResult
    public func appLeavingForeground() -> Task<Void, Never>? {
        guard case .authenticated = currentContentState.authSessionState else {
            return nil
        }
        cookPushTask?.cancel()
        return requestCookSync()
    }

    // A tap on an ingredient, then another, then a step: the exchange waits for a short pause so they go together.
    private func scheduleCookSessionPush(recipeID: String) {
        guard case .authenticated = currentContentState.authSessionState else {
            return
        }
        cookSyncOffRecipeIDs.remove(recipeID)
        cookPushTask?.cancel()
        let delay = dependencies.cookSessionPushDelay
        cookPushTask = Task { @MainActor [self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else {
                return
            }
            await requestCookSync().value
        }
    }

    /// Exchanges cook progress with the server for recipes with changes the server has not seen and for
    /// recipes just opened. Runs as part of the store's full sync and on its own through `requestCookSync`. Nothing here shows an error: when the server will
    /// not take progress (sync off, 403) or cannot be reached, progress stays on the device and goes later.
    private func syncCookSessions(session: AuthSession) async {
        // Switched off by the server (NativeFeature.cookSessionSync): progress stays on the device, as when the
        // server will not take it, and goes once the switch is back on.
        let cook = SignedInCook(session)
        guard !isStaleSyncPass,
              isStillUsingApp(cook),
              dependencies.bootstrapMode == .liveFirst,
              dependencies.killSwitches().allows(.cookSessionSync),
              let appStateStore = dependencies.appStateStoreProvider() else {
            return
        }
        let reconciler = CookSessionReconciler(client: dependencies.cookSessionClient(
            APIClientConfiguration(baseURL: configuration.baseURL, session: session)
        ))
        // Someone else may sign in while the server answers, or this account may end. Progress is read, sent and saved for
        // one person only, and for nobody once they are forgotten.
        let isStillTheirs = { [self] in isStillUsingApp(cook) && !isForgotten(session) }
        guard isStillTheirs() else { return }
        let pulls = cookPullRecipeIDs
        var recipeIDs = pulls
        if let snapshot = try? scopedAppSnapshot(appStateStore) {
            for (recipeID, progress) in snapshot.cookProgressByRecipeID
            where !cookSyncOffRecipeIDs.contains(recipeID) &&
                (snapshot.cookEndsByRecipeID[recipeID] != nil ||
                    !progress.syncProgress.isSame(as: snapshot.cookSessionServerByRecipeID[recipeID]?.progress ?? .initial)) {
                recipeIDs.insert(recipeID)
            }
        }

        for recipeID in recipeIDs.sorted() {
            guard let snapshot = try? scopedAppSnapshot(appStateStore),
                  let progress = snapshot.cookProgress(for: recipeID) ?? startingCookProgress(recipeID: recipeID),
                  !progress.stepIDs.isEmpty else {
                cookPullRecipeIDs.remove(recipeID)
                continue
            }
            let sent = progress.syncProgress
            let endedAt = snapshot.cookEndsByRecipeID[recipeID]
            let result = await reconciler.reconcile(
                recipeID: recipeID,
                local: sent,
                known: snapshot.cookSessionServerByRecipeID[recipeID],
                endedAt: endedAt,
                pull: pulls.contains(recipeID),
                bounds: progress.syncBounds
            )
            // The cook signed out, or another signed in, so what is stored now can be the next cook's.
            guard !isStaleSyncPass, isStillTheirs() else { return }

            switch result.outcome {
            case .synced:
                cookPullRecipeIDs.remove(recipeID)
                applyCookSyncResult(result, sent: sent, heardEnd: endedAt, recipeID: recipeID, appStateStore: appStateStore)
            case .off:
                cookPullRecipeIDs.remove(recipeID)
                cookSyncOffRecipeIDs.insert(recipeID)
            case .retryLater, .signedOut:
                return
            }
        }
    }

    private func startingCookProgress(recipeID: String) -> CookModeProgress? {
        currentContentState.recipes.first { $0.id == recipeID }.map {
            CookModeProgress.starting(recipe: $0, startedAt: NativeLiveAppStoreClock.isoString(dependencies.now()))
        }
    }

    // Saves the exchange's result. Changes made on this device while the exchange was running are replayed on
    // top of the server's progress so they are not lost; they go out at the next sync.
    private func applyCookSyncResult(
        _ result: CookSyncReconciliation,
        sent: CookSyncProgress,
        heardEnd: String?,
        recipeID: String,
        appStateStore: NativeAppStateStore
    ) {
        do {
            let savedAt = NativeLiveAppStoreClock.isoString(dependencies.now())
            let snapshot = try scopedAppSnapshot(appStateStore)
            let existing = snapshot.cookProgress(for: recipeID) ?? startingCookProgress(recipeID: recipeID)
            var next = existing
            // Finish cooking came while this exchange was under way: what it read belongs to the finished cook, and the next
            // exchange clears it.
            let pendingEnd = snapshot.cookEndsByRecipeID[recipeID]
            let endedMeanwhile = pendingEnd != nil && pendingEnd != heardEnd
            if let existing, !endedMeanwhile {
                let merged = CookSyncProgress.merge(base: sent, local: existing.syncProgress, remote: result.progress)
                    .normalized(to: existing.syncBounds)
                if !merged.isSame(as: existing.syncProgress) {
                    next = existing.applyingSyncProgress(merged, updatedAt: savedAt)
                }
            }
            let keepsRecord = snapshot.cookProgress(for: recipeID) != nil || next != existing ||
                result.server != nil
            try appStateStore.save(
                snapshot
                    .completingFirstRun(savedAt: savedAt)
                    .updatingCookSync(
                        progress: keepsRecord ? next : nil,
                        server: result.server,
                        heardEnd: heardEnd,
                        recipeID: recipeID,
                        savedAt: savedAt
                    )
            )
            if keepsRecord, let next {
                var nextProgress = currentContentState.cookProgressByRecipeID
                nextProgress[recipeID] = next
                apply(stateMatchingCurrentSeverity(with: currentContentState.copy(cookProgressByRecipeID: nextProgress)))
            }
        } catch {
            return
        }
    }

    private func scopedAppSnapshot(_ appStateStore: NativeAppStateStore, of owner: String? = nil) throws -> NativeAppSnapshot {
        try appStateStore.loadOwn(fallback: emptyAppSnapshot(of: owner ?? accountID, savedAt: NativeLiveAppStoreClock.isoString(dependencies.now())))
    }

    /// What `owner` starts from with nothing saved. The list on screen is from before they were forgotten, if they were.
    private func emptyAppSnapshot(of owner: String, savedAt: String) -> NativeAppSnapshot {
        NativeAppSnapshot.bootstrap(
            shoppingList: isForgettingWhoeverIsOnScreen ? nil : currentContentState.shoppingList,
            accountID: owner,
            environment: cacheEnvironment,
            savedAt: savedAt
        )
    }

    public func recordShoppingList(_ shoppingList: ShoppingListState) {
        let savedAt = NativeLiveAppStoreClock.isoString(dependencies.now())
        if !isForgettingWhoeverIsOnScreen, let appStateStore = dependencies.appStateStoreProvider() {
            do {
                let fallback = NativeAppSnapshot.bootstrap(
                    shoppingList: currentContentState.shoppingList,
                    accountID: accountID,
                    environment: cacheEnvironment,
                    savedAt: savedAt
                )
                let baseSnapshot = try appStateStore.loadOwn(fallback: fallback)
                try appStateStore.save(
                    try baseSnapshot
                        .completingFirstRun(savedAt: savedAt)
                        .updatingShoppingList(shoppingList, queuedMutation: nil, savedAt: savedAt)
                )
            } catch {
                // Keep the live app responsive even if the optional app snapshot write fails.
            }
        }

        apply(stateMatchingCurrentSeverity(with: currentContentState.copy(shoppingList: shoppingList)))
    }

    public func recordCaptureDraft(_ draft: CaptureDraft) {
        guard let owner = ownerOfWorkOnScreen else { return }
        defer { settleWorkOnScreen() }
        let savedAt = NativeLiveAppStoreClock.isoString(dependencies.now())
        if let appStateStore = dependencies.appStateStoreProvider() {
            do {
                let baseSnapshot = try scopedAppSnapshot(appStateStore, of: owner)
                try appStateStore.save(
                    baseSnapshot
                        .completingFirstRun(savedAt: savedAt)
                        .recordingCaptureDraft(draft, savedAt: savedAt)
                )
            } catch {
                apply(.syncFailed(
                    currentContentState.copy(offlineIndicatorState: OfflineIndicatorState(display: .syncFailure(errorID: "capture-draft", retryAfter: nil), dismissal: nil)),
                    message: "Capture draft could not be saved offline."
                ))
                return
            }
        }

        let cacheDeletePlan = CaptureDraftEntityIndexPurgePlan.cacheDeletePurge(
            deletedRecordDomains: [.captureDraft(id: draft.id)],
            accountID: accountID,
            environment: cacheEnvironment
        )
        Task {
            await purgeCaptureDraftEntityIdentifiers(CaptureDraftEntityCatalog.purgeEntityIdentifiers(
                accountID: accountID,
                environment: cacheEnvironment,
                plan: cacheDeletePlan
            ))
        }
        apply(stateMatchingCurrentSeverity(with: currentContentState.copy(captureDraft: .some(draft))))
    }

    public func discardCaptureDraft(id draftID: String) {
        guard currentContentState.captureDraft?.id == draftID, let owner = ownerOfWorkOnScreen else {
            return
        }
        defer { settleWorkOnScreen() }

        let savedAt = NativeLiveAppStoreClock.isoString(dependencies.now())
        var saved: NativeAppSnapshot?
        if let appStateStore = dependencies.appStateStoreProvider() {
            do {
                let next = try scopedAppSnapshot(appStateStore, of: owner)
                    .completingFirstRun(savedAt: savedAt)
                    .discardingCaptureDraft(id: draftID, savedAt: savedAt)
                try appStateStore.save(next)
                saved = next
            } catch {
                return
            }
        }

        let discardPlan = CaptureDraftEntityIndexPurgePlan.draftDiscardPurge(
            draftID: draftID,
            accountID: accountID,
            environment: cacheEnvironment
        )
        Task {
            await purgeCaptureDraftEntityIdentifiers(CaptureDraftEntityCatalog.purgeEntityIdentifiers(
                accountID: accountID,
                environment: cacheEnvironment,
                plan: discardPlan
            ))
        }
        apply(stateMatchingCurrentSeverity(with: currentContentState.copy(
            captureDraft: .some(saved?.captureDraft),
            waitingCaptureCount: saved?.waitingCaptures.count
        )))
    }

    public func recordCaptureImportRetry(_ mutation: NativeQueuedMutation) {
        guard mutation.queueableKind == .recipeImportSubmit, !isForgettingWhoeverIsOnScreen,
              let appStateStore = dependencies.appStateStoreProvider() else {
            return
        }

        do {
            let savedAt = NativeLiveAppStoreClock.isoString(dependencies.now())
            let fallback = NativeAppSnapshot.bootstrap(
                shoppingList: currentContentState.shoppingList,
                accountID: accountID,
                environment: cacheEnvironment,
                savedAt: savedAt
            )
            let baseSnapshot = try appStateStore.loadOwn(fallback: fallback)
            try appStateStore.save(
                baseSnapshot
                    .completingFirstRun(savedAt: savedAt)
                    .recordingCaptureImportRetry(mutation, savedAt: savedAt)
            )
        } catch {
            return
        }
    }

    public func recordCaptureImportBlocker(_ blocker: CaptureImportBlocker) {
        let resourceID: String
        switch blocker {
        case .providerSecret:
            resourceID = "recipe-import"
        }

        if let appStateStore = dependencies.appStateStoreProvider() {
            do {
                try persistCaptureImportProviderBlocker(
                    resourceID: resourceID,
                    authSessionState: currentContentState.authSessionState,
                    appStateStore: appStateStore
                )
            } catch {
                apply(.syncFailed(
                    currentContentState.copy(offlineIndicatorState: OfflineIndicatorState(display: .syncFailure(errorID: "capture-import-blocker", retryAfter: nil), dismissal: nil)),
                    message: "Capture import blocker could not be saved offline."
                ))
                return
            }
        }

        apply(.blocker(currentContentState.copy(offlineIndicatorState: OfflineIndicatorState(
            display: .blocker(.providerSecret(resourceID: resourceID)),
            dismissal: nil
        ))))
    }

    public func recordNotificationAPNsBlocker(_ blocker: AppleDeveloperProgramBlocker) {
        apply(.blocker(currentContentState.copy(offlineIndicatorState: OfflineIndicatorState(
            display: .blocker(.appleDeveloperProgram(capability: blocker.capability)),
            dismissal: nil
        ))))
    }

    private func persistCaptureImportProviderBlocker(
        resourceID: String,
        authSessionState: NativeAuthSessionState,
        appStateStore: NativeAppStateStore? = nil
    ) throws {
        let savedAt = NativeLiveAppStoreClock.isoString(dependencies.now())
        let scopedAccountID = accountID(for: authSessionState)
        let store = appStateStore ?? dependencies.appStateStoreProvider()
        guard let store, !isForgettingWhoeverIsOnScreen else {
            return
        }
        let fallback = NativeAppSnapshot.bootstrap(
            shoppingList: currentContentState.shoppingList,
            accountID: scopedAccountID,
            environment: cacheEnvironment,
            savedAt: savedAt
        )
        let baseSnapshot = try store.loadOwn(fallback: fallback)
        try store.save(
            baseSnapshot
                .completingFirstRun(savedAt: savedAt)
                .recordingCaptureImportProviderBlocker(resourceID: resourceID, savedAt: savedAt)
        )
    }

    /// Takes a logged cook out of the saved draft, and returns what is left for the form to show.
    @discardableResult
    public func finishSpoonCookLogDraft(_ logged: SpoonCookLogDraftState?, forRecipeID recipeID: String) -> SpoonCookLogDraftState? {
        let saved = currentContentState.spoonCookLogDraft(recipeID: recipeID)
        let rest = logged.map { saved?.removing($0) } ?? saved
        recordSpoonCookLogDraft(rest, forRecipeID: recipeID)
        return rest
    }

    public func recordSpoonCookLogDraft(_ draft: SpoonCookLogDraftState?, forRecipeID recipeID: String) {
        let trimmedRecipeID = recipeID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedRecipeID.isEmpty, let owner = ownerOfWorkOnScreen else {
            return
        }
        defer { settleWorkOnScreen() }

        let savedAt = NativeLiveAppStoreClock.isoString(dependencies.now())
        let nextPersistableDraft = draft?.persistable
        let previousDraft = currentContentState.spoonCookLogDraft(recipeID: trimmedRecipeID)
        var previousStoredDraft = previousDraft
        if let appStateStore = dependencies.appStateStoreProvider() {
            var newlySavedStagedPhoto: NativeStagedMediaUpload?
            do {
                if let stagedPhoto = draft?.stagedPhoto, !stagedPhoto.data.isEmpty {
                    try dependencies.stagedMediaDirectory?.save(stagedPhoto)
                    if previousDraft?.stagedPhoto?.localStageID != stagedPhoto.localStageID {
                        newlySavedStagedPhoto = stagedPhoto
                    }
                }
                let baseSnapshot = try scopedAppSnapshot(appStateStore, of: owner)
                previousStoredDraft = baseSnapshot.spoonCookLogDraft(for: trimmedRecipeID) ?? previousDraft
                try appStateStore.save(
                    baseSnapshot
                        .completingFirstRun(savedAt: savedAt)
                        .updatingSpoonCookLogDraft(draft, forRecipeID: trimmedRecipeID, savedAt: savedAt)
                )
            } catch {
                if let newlySavedStagedPhoto {
                    deleteSpoonDraftMediaIfUnqueued(newlySavedStagedPhoto)
                }
                apply(.syncFailed(
                    currentContentState.copy(offlineIndicatorState: OfflineIndicatorState(display: .syncFailure(errorID: "spoon-draft", retryAfter: nil), dismissal: nil)),
                    message: "Cook log draft could not be saved offline."
                ))
                return
            }
        }
        deleteSupersededSpoonDraftMedia(
            previous: previousStoredDraft?.stagedPhoto,
            next: nextPersistableDraft?.stagedPhoto
        )

        var nextDrafts = currentContentState.spoonCookLogDraftsByRecipeID
        if let draft = nextPersistableDraft {
            nextDrafts[draft.recipeID] = draft
        } else {
            nextDrafts.removeValue(forKey: trimmedRecipeID)
        }
        apply(stateMatchingCurrentSeverity(with: currentContentState.copy(spoonCookLogDraftsByRecipeID: nextDrafts)))
    }

    private func deleteSupersededSpoonDraftMedia(
        previous: NativeStagedMediaUpload?,
        next: NativeStagedMediaUpload?
    ) {
        guard let previous, previous.localStageID != next?.localStageID else {
            return
        }
        deleteSpoonDraftMediaIfUnqueued(previous)
    }

    private func deleteSpoonDraftMediaIfUnqueued(_ upload: NativeStagedMediaUpload) {
        guard !currentContentState.queuedMutations.contains(where: { $0.stagedMediaUploadStageIDs.contains(upload.localStageID) }) else {
            return
        }
        try? dependencies.stagedMediaDirectory?.delete(upload)
    }

    private func restoreFromCache(
        authSessionState: NativeAuthSessionState,
        optimisticMutations: [NativeQueuedMutation] = []
    ) async throws -> NativeShellContentState {
        let savedAt = NativeLiveAppStoreClock.isoString(dependencies.now())
        let preFilterCacheFallback = try NativeDurableCacheSnapshot(
            schemaVersion: NativeDurableCacheSnapshot.currentSchemaVersion,
            accountID: accountID(for: authSessionState),
            environment: cacheEnvironment,
            createdAt: dependencies.now(),
            records: [],
            dismissedIndicators: []
        )
        let preFilterCacheRecord = try dependencies.cacheStore.loadOrRecover(fallback: preFilterCacheFallback)
        let previousCacheSnapshot = preFilterCacheRecord.value
        if previousCacheSnapshot.accountID != accountID(for: authSessionState) ||
            previousCacheSnapshot.environment != cacheEnvironment {
            let captureDraftPurgePlan = CaptureDraftEntityIndexPurgePlan.accountScopePurge(
                appSnapshot: nil,
                cacheSnapshot: previousCacheSnapshot,
                accountID: previousCacheSnapshot.accountID,
                environment: previousCacheSnapshot.environment
            )
            await purgeCaptureDraftEntityIdentifiers(CaptureDraftEntityCatalog.purgeEntityIdentifiers(
                accountID: previousCacheSnapshot.accountID,
                environment: previousCacheSnapshot.environment,
                plan: captureDraftPurgePlan
            ), domainIdentifiers: CaptureDraftEntityCatalog.purgeDomainIdentifiers(
                accountID: previousCacheSnapshot.accountID,
                environment: previousCacheSnapshot.environment,
                plan: captureDraftPurgePlan
            ), accountID: previousCacheSnapshot.accountID, environment: previousCacheSnapshot.environment)
            let profileIDs = previousCacheSnapshot.records.compactMap { record -> String? in
                guard case NativeCacheDomain.profile(let id) = record.metadata.domain else {
                    return nil
                }
                return id
            }
            let chefProfilePurgePlan = ChefProfileEntityIndexPurgePlan.accountScopePurge(
                accountID: previousCacheSnapshot.accountID,
                environment: previousCacheSnapshot.environment,
                profileIDs: profileIDs
            )
            await purgeChefProfileEntityIdentifiers(ChefProfileEntityCatalog.purgeEntityIdentifiers(
                accountID: previousCacheSnapshot.accountID,
                environment: previousCacheSnapshot.environment,
                plan: chefProfilePurgePlan
            ), domainIdentifiers: ChefProfileEntityCatalog.purgeDomainIdentifiers(
                accountID: previousCacheSnapshot.accountID,
                environment: previousCacheSnapshot.environment,
                plan: chefProfilePurgePlan
            ), accountID: previousCacheSnapshot.accountID, environment: previousCacheSnapshot.environment)
            let recipeIDs = previousCacheSnapshot.records.flatMap { record -> [String] in
                switch record.payload {
                case .recipeCatalog(let recipeIDs):
                    return recipeIDs
                case .recipeDetail(let id, _):
                    return [id]
                default:
                    return []
                }
            }
            let cookbookIDs = previousCacheSnapshot.records.flatMap { record -> [String] in
                switch record.payload {
                case .cookbookList(let cookbookIDs):
                    return cookbookIDs
                case .cookbookDetail(let id, _):
                    return [id]
                default:
                    return []
                }
            }
            let recipeCookbookPurgePlan = RecipeCookbookEntityIndexPurgePlan.accountScopePurge(
                accountID: previousCacheSnapshot.accountID,
                environment: previousCacheSnapshot.environment,
                recipeIDs: Self.uniquePreservingOrder(recipeIDs),
                cookbookIDs: Self.uniquePreservingOrder(cookbookIDs)
            )
            await purgeRecipeCookbookEntityIdentifiers(RecipeCookbookEntityCatalog.purgeEntityIdentifiers(
                accountID: previousCacheSnapshot.accountID,
                environment: previousCacheSnapshot.environment,
                plan: recipeCookbookPurgePlan
            ), domainIdentifiers: RecipeCookbookEntityCatalog.purgeDomainIdentifiers(
                accountID: previousCacheSnapshot.accountID,
                environment: previousCacheSnapshot.environment,
                plan: recipeCookbookPurgePlan
            ), accountID: previousCacheSnapshot.accountID, environment: previousCacheSnapshot.environment)
            // The domain covers every shopping item and cook of the account, so these need no ids.
            let previousScope = SpotlightIndexScope(
                accountID: previousCacheSnapshot.accountID,
                environment: previousCacheSnapshot.environment
            )
            await purgeShoppingEntityIdentifiers(
                [],
                domainIdentifiers: [SpotlightIndexPlan.shoppingListItemDomainIdentifier(scope: previousScope)],
                accountID: previousScope.accountID,
                environment: previousScope.environment
            )
            await purgeSpoonEntityIdentifiers(
                [],
                domainIdentifiers: [SpotlightIndexPlan.spoonDomainIdentifier(scope: previousScope)],
                accountID: previousScope.accountID,
                environment: previousScope.environment
            )
        }

        if let appStateStore = dependencies.appStateStoreProvider() {
            let preFilterAppStateFallback = NativeAppSnapshot.bootstrap(
                shoppingList: nil,
                accountID: accountID(for: authSessionState),
                environment: cacheEnvironment,
                savedAt: savedAt
            )
            if let preFilterAppStateRecord = try? appStateStore.loadOrCreate(fallback: preFilterAppStateFallback) {
                let previousAppSnapshot = preFilterAppStateRecord.value
                if previousAppSnapshot.accountID != accountID(for: authSessionState) ||
                    previousAppSnapshot.environment != cacheEnvironment {
                    let captureDraftPurgePlan = CaptureDraftEntityIndexPurgePlan.accountScopePurge(
                        appSnapshot: previousAppSnapshot,
                        cacheSnapshot: nil,
                        accountID: previousAppSnapshot.accountID,
                        environment: previousAppSnapshot.environment
                    )
                    let previousAccountID = previousAppSnapshot.accountID ?? ""
                    let previousEnvironment = previousAppSnapshot.environment ?? cacheEnvironment
                    await purgeCaptureDraftEntityIdentifiers(CaptureDraftEntityCatalog.purgeEntityIdentifiers(
                        accountID: previousAccountID,
                        environment: previousEnvironment,
                        plan: captureDraftPurgePlan
                    ), domainIdentifiers: CaptureDraftEntityCatalog.purgeDomainIdentifiers(
                        accountID: previousAccountID,
                        environment: previousEnvironment,
                        plan: captureDraftPurgePlan
                    ), accountID: previousAppSnapshot.accountID, environment: previousAppSnapshot.environment)
                }
            }
        }

        let record = try loadOrCreateCacheSnapshot(authSessionState: authSessionState)
        await settleReturningWork(besides: windowNumber)
        // A change made while the first sync was finishing is still under the sign-in's name.
        if let session = authSessionState.session, let accountID = session.accountID {
            try? await dependencies.syncStore.giveEdits(of: session.unnamedQueueOwner, to: accountID, environment: cacheEnvironment)
        }
        let syncSnapshot = try await scopedSyncSnapshot(authSessionState: authSessionState)
        let unclaimedChanges = try await dependencies.syncStore.loadSnapshot()
            .unclaimedChanges(besides: authSessionState.session, environment: cacheEnvironment)
        unsentChangesMayBeMissing = await dependencies.syncStore.hasUnseenDamagedFile()
        let appSnapshot = loadAppSnapshot(
            authSessionState: authSessionState,
            savedAt: savedAt
        )
        let display: OfflineIndicatorDisplay
        if !syncSnapshot.queue.mutations.isEmpty {
            display = .queuedWork(
                count: syncSnapshot.queue.mutations.count,
                oldestClientMutationID: syncSnapshot.queue.mutations.first?.clientMutationID
            )
        } else if let resourceID = appSnapshot?.captureImportProviderBlocker {
            display = .blocker(.providerSecret(resourceID: resourceID))
        } else if record.source == .file || syncSnapshot.checkpoint != nil || !syncSnapshot.cachedRecords.isEmpty {
            display = .stale(domain: .accountBootstrap)
        } else {
            display = .offline
        }
        let content = NativeShellContentState.restored(
            cacheSnapshot: record.value,
            syncSnapshot: syncSnapshot,
            appSnapshot: appSnapshot,
            authSessionState: authSessionState,
            configuration: configuration,
            optimisticMutations: optimisticMutations,
            offlineIndicatorState: OfflineIndicatorState(display: display, dismissal: record.value.dismissedIndicators.first)
        ).copy(unclaimedChanges: unclaimedChanges)
        if !isStaleSyncPass {
            restoredRoute = appSnapshot?.lastOpenedRoute
                .flatMap(AppRoute.init(stateIdentifier:))?
                .restorable(recipeIDs: Set(content.recipes.map(\.id)), cookbookIDs: Set(content.cookbooks.map(\.id)))
            currentContentState = content
        }
        return content
    }

    private func loadOrCreateCacheSnapshot(authSessionState: NativeAuthSessionState) throws -> NativeDurableCacheStoreRecord {
        let fallback = try NativeDurableCacheSnapshot(
            schemaVersion: NativeDurableCacheSnapshot.currentSchemaVersion,
            accountID: accountID(for: authSessionState),
            environment: cacheEnvironment,
            createdAt: dependencies.now(),
            records: [],
            dismissedIndicators: []
        )
        let record = try dependencies.cacheStore.loadOrRecover(fallback: fallback)
        guard record.value.accountID == fallback.accountID,
              record.value.environment == fallback.environment else {
            return NativeDurableCacheStoreRecord(
                value: try record.value.switchingAccount(to: fallback.accountID, environment: fallback.environment, at: fallback.createdAt),
                source: .fallback,
                recovery: record.recovery
            )
        }
        return record
    }

    private func scopedSyncSnapshot(authSessionState: NativeAuthSessionState) async throws -> NativeSyncSnapshot {
        let snapshot = try await dependencies.syncStore.loadSnapshot()
        NativeSyncReadDiagnostics.shared.recordStoredKitchen(
            accountID: snapshot.accountID,
            environment: snapshot.environment,
            expectedAccountID: trustedAccountID(for: authSessionState),
            expectedEnvironment: cacheEnvironment
        )
        if let session = authSessionState.session, session.accountID == nil {
            // No saved kitchen can be shown before a sync names the account, but this sign-in's own changes can.
            let queue = snapshot.queue(accountID: session.savedWorkOwner, environment: cacheEnvironment)
            return NativeSyncSnapshot(checkpoint: nil, queue: try dependencies.stagedMediaDirectory.map(queue.resolvingStagedMedia(using:)) ?? queue)
        }
        guard let expectedAccountID = trustedAccountID(for: authSessionState),
              snapshot.accountID == expectedAccountID,
              snapshot.environment == cacheEnvironment else {
            return .empty
        }
        return NativeSyncSnapshot(
            accountID: snapshot.accountID,
            environment: snapshot.environment,
            checkpoint: snapshot.checkpoint,
            queue: try await dependencies.syncStore.loadQueue(),
            cachedRecords: snapshot.cachedRecords,
            tombstones: snapshot.tombstones
        )
    }

    private func loadAppSnapshot(authSessionState: NativeAuthSessionState, savedAt: String) -> NativeAppSnapshot? {
        guard let appStateStore = dependencies.appStateStoreProvider() else {
            return nil
        }
        let scopedAccountID = accountID(for: authSessionState)
        let fallback = NativeAppSnapshot.bootstrap(
            shoppingList: nil,
            accountID: scopedAccountID,
            environment: cacheEnvironment,
            savedAt: savedAt
        )
        giveUnnamedWorkToItsAccount(authSessionState)
        guard let own = try? appStateStore.loadOwn(fallback: fallback) else {
            return nil
        }
        let next = own.showingWaitingCookLogs()
        guard next != own else {
            return own
        }
        return (try? appStateStore.save(next)) == nil ? own : next
    }

    /// Once a sync has named the account, what was saved since signing in is this account's. The session remembers its
    /// sign-in, so if the app is closed before this, the next launch does it.
    private func giveUnnamedWorkToItsAccount(_ authSessionState: NativeAuthSessionState) {
        guard let session = authSessionState.session, session.accountID != nil, let unnamedWorkOwner = session.unnamedWorkOwner else {
            return
        }
        giveSavedWork(of: unnamedWorkOwner, to: session)
    }

    private func giveSavedWork(of owner: String, to session: AuthSession) {
        try? dependencies.appStateStoreProvider()?.giveWork(of: owner, to: NativeAppSnapshot.bootstrap(
            shoppingList: nil,
            accountID: session.savedWorkOwner,
            environment: cacheEnvironment,
            savedAt: NativeLiveAppStoreClock.isoString(dependencies.now())
        ))
    }

    /// Whose session it is stays known even when their saved kitchen can't be read. Their name and their joined work are
    /// shown together: a change saved under their name from a screen without that work would replace it.
    private func showWhoseSessionThisIs(_ authSessionState: NativeAuthSessionState) {
        currentContentState = currentContentState.copy(authSessionState: authSessionState)
        if let saved = loadAppSnapshot(authSessionState: authSessionState, savedAt: NativeLiveAppStoreClock.isoString(dependencies.now())) {
            currentContentState = currentContentState.copy(
                captureDraft: .some(saved.captureDraft),
                waitingCaptureCount: saved.waitingCaptures.count,
                cookProgressByRecipeID: saved.cookProgressByRecipeID,
                spoonCookLogDraftsByRecipeID: saved.spoonCookLogDraftsByRecipeID
            )
        }
    }

    private func bootstrapFromLiveAPI(
        session: AuthSession,
        trigger: NativeSyncTriggerEvent
    ) async throws {
        do {
        let holdsNewMeals = await newMealsShouldWait()
        let syncTriggerCoordinator = syncCoordinator(for: .authenticated(session), holdingNewMeals: holdsNewMeals)
        let report = try await syncTriggerCoordinator.handle(trigger)
        newMealsWaitForPlanRead = holdsNewMeals
        hasTriedReadingPlan = false
        for request in report.shoppingEntityPurgeRequests {
            await purgeShoppingEntityIdentifiers(
                request.identifiers,
                domainIdentifiers: request.domainIdentifiers,
                accountID: request.accountID,
                environment: request.environment
            )
        }
        for request in report.spoonEntityPurgeRequests {
            await purgeSpoonEntityIdentifiers(
                request.identifiers,
                domainIdentifiers: request.domainIdentifiers,
                accountID: request.accountID,
                environment: request.environment
            )
        }
        for request in report.captureDraftEntityPurgeRequests {
            await purgeCaptureDraftEntityIdentifiers(
                request.identifiers,
                domainIdentifiers: request.domainIdentifiers,
                accountID: request.accountID,
                environment: request.environment
            )
        }
        for request in report.chefProfileEntityPurgeRequests {
            await purgeChefProfileEntityIdentifiers(
                request.identifiers,
                domainIdentifiers: request.domainIdentifiers,
                accountID: request.accountID,
                environment: request.environment
            )
        }
        for request in report.recipeCookbookEntityPurgeRequests {
            await purgeRecipeCookbookEntityIdentifiers(
                request.identifiers,
                domainIdentifiers: request.domainIdentifiers,
                accountID: request.accountID,
                environment: request.environment
            )
        }
        // A file that couldn't be written still names their photos, and can't be opened without them.
        if report.isWritten { dependencies.stagedMediaDirectory?.deleteMedia(ofDrained: report.drainedMutations) }
        for (id, answer) in report.planShopAnswers {
            planShopAnswers[id] = answer
        }
        let boundAuthState = try await authSessionStateByBindingReport(report, session: session)
        // The work this sign-in saved before the sync named it is still under its own name: `loadAppSnapshot` gives it
        // to the account just before the screen shows that account, so nothing written in between is added twice.
        for owner in Self.uniquePreservingOrder([session.savedWorkOwner, accountID(for: boundAuthState)]) where !isForgotten(session) {
            clearDrainedCaptureImports(
                Set(report.drainedMutations.filter { $0.queueableKind == .recipeImportSubmit }.map(\.clientMutationID)),
                savedFor: owner
            )
        }
        let drainedOverlayMutations = report.drainedMutations.filter {
            !$0.mutatesRecipeCache && !$0.mutatesShoppingCache && !$0.mutatesCookbookCache && !$0.mutatesMealPlan && !$0.mutatesOrganizersCache
                && !$0.mutatesSavedRecipesCache && $0.householdChange == nil
        }
        let restoredContent: NativeShellContentState
        do {
            restoredContent = try await restoreFromCache(
                authSessionState: boundAuthState,
                optimisticMutations: drainedOverlayMutations
            )
        } catch {
            if !isStaleSyncPass, currentContentState.authSessionState == .authenticated(session) {
                showWhoseSessionThisIs(boundAuthState)
            }
            throw error
        }
        NativeSyncReadDiagnostics.shared.recordKitchenShown(restoredContent)
        let shouldPreserveRestoredBlocker: Bool
        if case .blocker = restoredContent.offlineIndicatorState.display {
            shouldPreserveRestoredBlocker = true
        } else {
            shouldPreserveRestoredBlocker = false
        }
        let content = restoredContent.copy(
            offlineIndicatorState: shouldPreserveRestoredBlocker
                ? restoredContent.offlineIndicatorState
                : OfflineIndicatorState.synced(lastSyncedAt: dependencies.now()),
            lastSyncedAt: dependencies.now()
        )

        let providerSecretResourceID = report.blockers.first.map { blocker -> String in
            switch blocker {
            case .providerSecret(let resourceID):
                return resourceID
            }
        }

        var settingsRefreshCanReportFailure = false
        // The queue has every held change, so one settled or discarded while the sync ran leaves nothing to review.
        let reported = Set(report.conflicts.map(\.clientMutationID))
        if let conflict = content.syncConflicts.first(where: { reported.contains($0.clientMutationID) }) {
            apply(.conflict(content.copy(
                offlineIndicatorState: OfflineIndicatorState(display: .conflict(recordID: conflict.clientMutationID, mutationID: conflict.clientMutationID), dismissal: nil)
            )))
        } else if case .authRequired? = report.pausedReason {
            apply(.blocker(content.copy(offlineIndicatorState: OfflineIndicatorState(display: .blocker(.signInRequired), dismissal: nil))))
        } else if let providerSecretResourceID {
            try? persistCaptureImportProviderBlocker(resourceID: providerSecretResourceID, authSessionState: boundAuthState)
            apply(.blocker(content.copy(offlineIndicatorState: OfflineIndicatorState(display: .blocker(.providerSecret(resourceID: providerSecretResourceID)), dismissal: nil))))
        } else if report.isHeldForSpace {
            apply(.blocker(content.copy(offlineIndicatorState: OfflineIndicatorState(display: .blocker(.storageFull), dismissal: nil))))
        } else if let retryAfterSeconds = report.retryAfterSeconds {
            apply(.syncFailed(
                content.copy(offlineIndicatorState: OfflineIndicatorState(display: .syncFailure(errorID: "sync", retryAfter: .seconds(retryAfterSeconds)), dismissal: nil)),
                message: "Sync will retry."
            ))
        } else {
            if !content.queuedMutations.isEmpty {
                apply(.queuedWork(content.copy(offlineIndicatorState: OfflineIndicatorState(display: .queuedWork(count: content.queuedMutations.count, oldestClientMutationID: content.queuedMutations.first?.clientMutationID), dismissal: nil))))
            } else if case .blocker = content.offlineIndicatorState.display {
                apply(.blocker(content))
            } else {
                apply(.liveSynced(content))
            }
            settingsRefreshCanReportFailure = true
        }

        requestPlanRead()
        requestRecipeLayoutSync()
        requestHouseholdRead()
        // The kitchen is on screen. Cook progress and the settings page refresh now, side by side, and each
        // updates what is shown when it answers; a settings failure still surfaces as a sync failure.
        let cookExchange = Task { @MainActor [self] in
            await runCookExchange(session: session)
        }
        let savedRefresh = Task { @MainActor [self] in
            await refreshSavedRecipes()
        }
        let organizers = Task { @MainActor [self] in
            await refreshOrganizers()
        }
        await refreshSettingsAfterSync(authSessionState: boundAuthState, canReportFailure: settingsRefreshCanReportFailure)
        await cookExchange.value
        await organizers.value
        if report.drainedMutations.contains(where: { $0.queueableKind == .planShop }) {
            // The server put the planned meals' ingredients on the shopping list after this sync had read the list.
            try await bootstrapFromLiveAPI(session: session, trigger: trigger)
        }
        await savedRefresh.value
        } catch {
            NativeLiveAppStoreTelemetry.bootstrapFailed(
                stage: "liveAPI:\(String(describing: trigger))",
                error: error,
                authState: currentContentState.authSessionState,
                environment: cacheEnvironment,
                route: restoredRoute,
                contentState: currentContentState
            )
            throw error
        }
    }

    /// Reads the cook's Saved from the server and shows it with the changes still waiting here. When the server can't be
    /// reached the last list stays; the next sync asks again.
    private func refreshSavedRecipes() async {
        defer { setReadingSaved(false) }
        let scope = currentQueueScope()
        let environment = cacheEnvironment
        // Read as the person on screen: `configuration` can already hold the session of someone who signed in from
        // another window, and their Saved must not be kept as this person's.
        guard let savedRecipesFetch = dependencies.savedRecipesFetch,
              let session = currentContentState.authSessionState.session, let accountID = session.accountID else {
            return
        }
        let isTheirs = { (snapshot: NativeSyncSnapshot) in snapshot.accountID == accountID && snapshot.environment == environment }
        do {
            let before = try await dependencies.syncStore.loadSnapshot()
            let known = before.savedRecipes
            let configuration = APIClientConfiguration(baseURL: dependencies.configuration.baseURL, session: session)
            // Someone else may sign in while the server answers.
            guard isTheirs(before),
                  case let answer = try await savedRecipesFetch(configuration, known?.version), answer != .unchanged,
                  isTheirs(try await dependencies.syncStore.loadSnapshot()), !isStaleSyncPass else {
                return
            }
            try await dependencies.syncStore.updateQueue(accountID: accountID, environment: environment) { snapshot in
                // A change the server took while it was answering isn't in this answer. The sync after that change asks again.
                guard snapshot.savedRecipes == known else {
                    return NativeQueueUpdate(queue: snapshot.queue)
                }
                guard case .list(let saved) = answer else {
                    return NativeQueueUpdate(queue: snapshot.queue, upsertingCachedRecords: [.noSavedRecipesOnServer])
                }
                return NativeQueueUpdate(queue: snapshot.queue, upsertingCachedRecords: [try .savedRecipes(saved)])
            }
            let after = try await dependencies.syncStore.loadSnapshot()
            if currentQueueScope() == scope {
                apply(stateMatchingCurrentSeverity(with: currentContentState.copy(
                    savedRecipes: .some(after.savedRecipes?.applying(currentContentState.queuedMutations, known: currentContentState.recipes)),
                    serverHasNoSavedRecipes: after.serverHasNoSavedRecipes
                )))
            }
        } catch {
            // Being offline is no news, and a failure after its cook left isn't about whoever uses the app now. Anything
            // else would keep an old list without a word.
            guard !isStaleSyncPass, !((error as? APITransportError).map { $0.urlErrorCode != nil || $0.kind == .cancelled } ?? (error is CancellationError || error is URLError)) else {
                return
            }
            await reportNativeTelemetry(
                name: .syncFailed,
                stage: "savedRecipes",
                error: error,
                authState: currentContentState.authSessionState,
                route: restoredRoute,
                contentState: currentContentState
            )
        }
    }

    /// Refreshes the settings page after the kitchen is on screen, then updates what is shown. When the sync itself
    /// ended cleanly (`canReportFailure`), a settings failure turns it into a sync failure, as it did when this ran
    /// before the kitchen appeared; after a conflict, a blocker or a retry, those states stay.
    private func refreshSettingsAfterSync(authSessionState: NativeAuthSessionState, canReportFailure: Bool) async {
        let result: SettingsSurfaceResult?
        do {
            result = try await refreshSettingsSurfaceCache(authSessionState: authSessionState)
        } catch {
            NativeLiveAppStoreTelemetry.settingsRefreshFailed(error)
            await reportNativeTelemetry(
                name: .settingsRefreshFailed,
                stage: "settings",
                error: error,
                authState: authSessionState,
                route: restoredRoute,
                contentState: currentContentState
            )
            // A held change, a blocker or a sync retry already explains the screen; it stays.
            guard canReportFailure else {
                return
            }
            apply(.syncFailed(
                currentContentState.copy(offlineIndicatorState: OfflineIndicatorState(
                    display: .syncFailure(
                        errorID: "settings",
                        retryAfter: NativeLiveAppStoreTelemetry.retryAfterSeconds(for: error).map(OfflineIndicatorRetryAfter.seconds)
                    ),
                    dismissal: nil
                )),
                message: NativeLiveAppStoreTelemetry.failureMessage(for: error)
            ))
            return
        }
        guard let result else {
            return
        }
        // Right after signing in, the notification settings arrive with this refresh, so show them now, not next launch.
        let snapshot = try? loadOrCreateCacheSnapshot(authSessionState: authSessionState).value
        apply(stateMatchingCurrentSeverity(with: currentContentState.copy(
            settingsSurfaceData: result.data,
            notificationAPNsSurfaceData: snapshot.map(NativeShellContentState.restoreNotificationAPNsSnapshot(cacheSnapshot:))
        )))
        for partialFailure in result.data.partialFailures {
            NativeLiveAppStoreTelemetry.settingsRefreshPartiallyFailed(partialFailure)
            await reportNativeTelemetry(
                name: .settingsRefreshFailed,
                stage: "settings.\(partialFailure.component.rawValue)",
                diagnostic: partialFailure.diagnostic,
                authState: authSessionState,
                route: restoredRoute,
                contentState: currentContentState
            )
        }
    }

    /// Reads the cook's tags, categories and tools after the kitchen is on screen, then updates what is shown. A failure
    /// keeps the saved copy, and the next sync reads again.
    private func refreshOrganizers() async {
        let scope = currentQueueScope()
        // Read as the person on screen: `configuration` can already hold the session of someone who signed in from
        // another window, and their names must not be saved as this person's.
        guard let session = currentContentState.authSessionState.session, let accountID = session.accountID,
              let organizers = try? await dependencies.syncEngine.refreshOrganizers(
                  configuration: APIClientConfiguration(baseURL: dependencies.configuration.baseURL, session: session),
                  accountID: accountID,
                  environment: cacheEnvironment
              ),
              currentQueueScope() == scope else {
            return
        }
        apply(stateMatchingCurrentSeverity(with: currentContentState.copy(organizers: organizers)))
    }

    private func refreshSettingsSurfaceCache(authSessionState: NativeAuthSessionState) async throws -> SettingsSurfaceResult? {
        guard let session = authSessionState.session,
              let accountID = session.accountID,
              let settingsSurfaceFetch = dependencies.settingsSurfaceFetch else {
            return nil
        }

        let currentSnapshot = try loadOrCreateCacheSnapshot(authSessionState: authSessionState).value
        let result = try await settingsSurfaceFetch(
            accountID,
            cacheEnvironment,
            APIClientConfiguration(baseURL: configuration.baseURL, session: session),
            NativeDurableCache(records: currentSnapshot.records),
            grantedScopes(for: authSessionState)
        )
        // The account may be signed out or deleted by now, and saving would bring its cache back.
        guard !isStaleSyncPass else {
            return nil
        }
        let recordIDs = Set(result.persistedRecords.map(\.id))
        // Read again: something else, such as turning notifications on, may have saved a record while this waited.
        let latestSnapshot = try loadOrCreateCacheSnapshot(authSessionState: authSessionState).value
        let nextRecords = latestSnapshot.records.filter { !recordIDs.contains($0.id) } + result.persistedRecords
        try dependencies.cacheStore.save(try latestSnapshot.copy(records: nextRecords))
        return result
    }

    /// The configuration telemetry leaves with: the server, and the signed-in token when there is one. MetricKit
    /// crash and hang reports go out with it too, so they are sent exactly like this store's own telemetry.
    public var telemetryConfiguration: APIClientConfiguration {
        configuration
    }

    public var telemetryEnvironment: NativeCacheEnvironment {
        cacheEnvironment
    }

    /// `launch_completed`. Once per process is the caller's job: send it when `NativeLaunchSettlement.markSettled()`
    /// says true.
    public func reportLaunchCompleted() async {
        await dependencies.nativeTelemetryReport(NativeTelemetryEvent(
            name: .launchCompleted,
            stage: "launch",
            environment: cacheEnvironment.rawValue,
            metadata: dependencies.nativeTelemetryMetadata,
            accountBound: bootstrapState.contentState.trustedAccountID != nil
        ), configuration)
    }

    private func reportNativeTelemetry(
        name: NativeTelemetryEvent.Name,
        stage: String,
        error: Error,
        authState: NativeAuthSessionState,
        route: AppRoute?,
        contentState: NativeShellContentState
    ) async {
        let diagnostic = NativeLiveAppStoreTelemetry.diagnosticContext(for: error)
        let hasRenderableContent = !contentState.recipes.isEmpty ||
            !contentState.cookbooks.isEmpty ||
            !(contentState.shoppingList?.activeItems.isEmpty ?? true)
        await dependencies.nativeTelemetryReport(NativeTelemetryEvent(
            name: name,
            stage: stage,
            environment: cacheEnvironment.rawValue,
            metadata: dependencies.nativeTelemetryMetadata,
            route: route?.stateIdentifier,
            errorType: diagnostic.type,
            requestID: diagnostic.requestID,
            status: diagnostic.status,
            apiCode: diagnostic.code,
            retry: diagnostic.retry,
            accountBound: trustedAccountID(for: authState) != nil,
            hasRenderableCacheContent: hasRenderableContent,
            recipes: contentState.recipes.count,
            cookbooks: contentState.cookbooks.count,
            shoppingItems: contentState.shoppingList?.activeItems.count ?? 0,
            queuedMutations: contentState.queuedMutations.count
        ), configuration)
    }

    private func reportNativeTelemetry(
        name: NativeTelemetryEvent.Name,
        stage: String,
        diagnostic: SettingsSurfaceFailureDiagnostic,
        authState: NativeAuthSessionState,
        route: AppRoute?,
        contentState: NativeShellContentState
    ) async {
        let hasRenderableContent = !contentState.recipes.isEmpty ||
            !contentState.cookbooks.isEmpty ||
            !(contentState.shoppingList?.activeItems.isEmpty ?? true)
        await dependencies.nativeTelemetryReport(NativeTelemetryEvent(
            name: name,
            stage: stage,
            environment: cacheEnvironment.rawValue,
            metadata: dependencies.nativeTelemetryMetadata,
            route: route?.stateIdentifier,
            errorType: diagnostic.errorType,
            requestID: diagnostic.requestID,
            status: diagnostic.status,
            apiCode: diagnostic.apiCode,
            retry: diagnostic.retry,
            accountBound: trustedAccountID(for: authState) != nil,
            hasRenderableCacheContent: hasRenderableContent,
            recipes: contentState.recipes.count,
            cookbooks: contentState.cookbooks.count,
            shoppingItems: contentState.shoppingList?.activeItems.count ?? 0,
            queuedMutations: contentState.queuedMutations.count
        ), configuration)
    }

    private func clearDrainedCaptureImports(_ clientMutationIDs: Set<String>, savedFor owner: String) {
        guard !clientMutationIDs.isEmpty,
              let appStateStore = dependencies.appStateStoreProvider() else {
            return
        }

        do {
            let savedAt = NativeLiveAppStoreClock.isoString(dependencies.now())
            let fallback = NativeAppSnapshot.bootstrap(
                shoppingList: currentContentState.shoppingList,
                accountID: owner,
                environment: cacheEnvironment,
                savedAt: savedAt
            )
            let baseSnapshot = try appStateStore.loadOwn(fallback: fallback)
            try appStateStore.save(
                baseSnapshot
                    .completingFirstRun(savedAt: savedAt)
                    .clearingDrainedCaptureImport(clientMutationIDs: clientMutationIDs, savedAt: savedAt)
            )
        } catch {
            return
        }
    }

    private func apply(_ state: NativeAppBootstrapState) {
        guard !isStaleSyncPass else {
            return
        }
        var state = state
        if state.contentState.isSessionExpired != sessionExpired || state.contentState.unsentChangesMayBeMissing != unsentChangesMayBeMissing {
            state = state.replacingContent(state.contentState.copy(
                isSessionExpired: sessionExpired,
                unsentChangesMayBeMissing: unsentChangesMayBeMissing
            ))
        }
        if state.contentState.isReadingSavedRecipes != isReadingSaved(for: state.contentState) {
            state = state.replacingContent(state.contentState.copy(isReadingSavedRecipes: isReadingSaved(for: state.contentState)))
        }
        currentContentState = state.contentState
        bootstrapState = state
        showRecipeLayoutOfWhoIsHere()
    }

    /// Only for a cook whose Saved isn't known: a list already here stays on screen while a newer one is read.
    private func isReadingSaved(for content: NativeShellContentState) -> Bool {
        isReadingSaved && content.authSessionState != .signedOut && content.savedRecipes == nil && !content.serverHasNoSavedRecipes
    }

    private func setReadingSaved(_ isReading: Bool) {
        // A sync from before a sign-out says nothing about the one running now.
        guard !isStaleSyncPass else {
            return
        }
        isReadingSaved = isReading
        if currentContentState.isReadingSavedRecipes != isReadingSaved(for: currentContentState) {
            apply(stateMatchingCurrentSeverity(with: currentContentState))
        }
    }

    private func stateMatchingCurrentSeverity(with content: NativeShellContentState) -> NativeAppBootstrapState {
        bootstrapState.replacingContent(content)
    }

    #if DEBUG
    nonisolated public static func debugRestoreCacheOnlyBootstrapState(for content: NativeShellContentState) -> NativeAppBootstrapState {
        restoreCacheOnlyBootstrapState(for: content)
    }
    #endif

    nonisolated private static func restoreCacheOnlyBootstrapState(for content: NativeShellContentState) -> NativeAppBootstrapState {
        switch content.offlineIndicatorState.display {
        case .queuedWork:
            return .queuedWork(content)
        case .conflict:
            return .conflict(content)
        case .blocker:
            return .blocker(content)
        case .destructiveConfirmation:
            return .destructiveConfirmation(content)
        case .syncFailure:
            return .syncFailed(content, message: "Spoonjoy could not finish syncing your account.")
        case .synced, .offline, .stale, .dismissed:
            return .offlineStale(content.copy(
                offlineIndicatorState: OfflineIndicatorState(display: .offline, dismissal: nil)
            ))
        }
    }

    private static func uniquePreservingOrder(_ values: [String]) -> [String] {
        var seen = Set<String>()
        return values.filter { seen.insert($0).inserted }
    }

    private var accountID: String {
        accountID(for: currentContentState.authSessionState)
    }

    private func accountID(for authSessionState: NativeAuthSessionState) -> String {
        switch authSessionState {
        case .signedOut:
            "signed-out"
        case .authenticated(let session), .refreshRequired(let session):
            session.savedWorkOwner
        }
    }

    private func searchSurfaceCacheSnapshot(from page: SearchSurfacePage) -> SearchSurfaceCacheSnapshot {
        let serverRevision: NativeCacheServerRevision?
        let lastValidatedAt: Date
        switch page.source {
        case .live(let requestID, let validatedAt):
            serverRevision = .localRevision("search:\(requestID)")
            lastValidatedAt = validatedAt
        case .cache(let revision, let validatedAt), .offlineCache(let revision, let validatedAt):
            serverRevision = revision
            lastValidatedAt = validatedAt
        }

        let context = currentContentState.searchSurfaceContext
        let currentAccountID = trustedAccountID(for: currentContentState.authSessionState)
        let persistedResults = page.results.filter { result in
            guard result.type == .shoppingListItem else {
                return true
            }
            return context.isAuthenticated &&
                context.canReadShoppingList &&
                currentAccountID != nil &&
                result.ownerID == currentAccountID
        }

        return SearchSurfaceCacheSnapshot(
            accountID: accountID,
            environment: cacheEnvironment,
            query: page.query,
            scope: page.scope,
            limit: page.limit,
            results: persistedResults,
            recentSearches: page.query.isEmpty ? [] : [
                SearchSurfaceRecentQuery(query: page.query, scope: page.scope, lastSearchedAt: lastValidatedAt)
            ],
            serverRevision: serverRevision,
            lastValidatedAt: lastValidatedAt
        )
    }

    private func trustedAccountID(for authSessionState: NativeAuthSessionState) -> String? {
        switch authSessionState {
        case .signedOut:
            nil
        case .authenticated(let session), .refreshRequired(let session):
            session.accountID
        }
    }

    private func grantedScopes(for authSessionState: NativeAuthSessionState) -> Set<String> {
        nativeGrantedScopes(for: authSessionState)
    }

    private func authSessionStateByBindingReport(
        _ report: NativeSyncReport,
        session: AuthSession
    ) async throws -> NativeAuthSessionState {
        guard let accountID = report.accountID else {
            return .authenticated(session)
        }

        if session.accountID == accountID {
            return .authenticated(session)
        }

        // The cook this report is for has signed out, so the stored session isn't theirs any more.
        guard !isStaleSyncPass else {
            return .authenticated(try session.bindingAccountID(accountID))
        }

        let boundSession = try await dependencies.authSessionRepository.bindAccountID(accountID, to: session)
        configuration = APIClientConfiguration(baseURL: dependencies.configuration.baseURL, session: boundSession)
        return .authenticated(boundSession)
    }

    private func configureForRestoredAuthState(_ restoredAuthState: NativeAuthSessionState) {
        switch restoredAuthState {
        case .signedOut:
            configuration = APIClientConfiguration(baseURL: dependencies.configuration.baseURL)
        case .authenticated(let session), .refreshRequired(let session):
            configuration = APIClientConfiguration(baseURL: dependencies.configuration.baseURL, session: session)
        }
    }

    private func authorizedAuthState(from restoredAuthState: NativeAuthSessionState) async throws -> NativeAuthSessionState {
        switch restoredAuthState {
        case .signedOut:
            // Signing out of an expired session leaves no session to call expired.
            sessionExpired = false
            configuration = APIClientConfiguration(baseURL: dependencies.configuration.baseURL)
            return .signedOut
        case .authenticated, .refreshRequired:
            let session = try await dependencies.authSessionRepository.validSession()
            sessionExpired = false
            configuration = APIClientConfiguration(baseURL: dependencies.configuration.baseURL, session: session)
            return .authenticated(session)
        }
    }

    private var cacheFingerprint: String {
        "\(cacheEnvironment.rawValue)-\(currentContentState.recipes.count)-\(currentContentState.cookbooks.count)-\(currentContentState.queuedMutations.count)"
    }

    private func emptyContent(authSessionState: NativeAuthSessionState, display: OfflineIndicatorDisplay) -> NativeShellContentState {
        NativeShellContentState.empty(
            authSessionState: authSessionState,
            environment: cacheEnvironment,
            configuration: configuration,
            offlineIndicatorState: OfflineIndicatorState(display: display, dismissal: nil)
        )
    }
}

public enum NativeLiveAppStoreError: Error, Equatable, Sendable {
    case fixtureFallbackEnabledInProduction
}

func nativeGrantedScopes(for authSessionState: NativeAuthSessionState) -> Set<String> {
    switch authSessionState {
    case .signedOut:
        []
    case .authenticated(let session), .refreshRequired(let session):
        Set(session.scope.split(separator: " ").map(String.init))
    }
}

private enum NativeLiveAppStoreTelemetry {
#if canImport(OSLog)
    private static let logger = Logger(subsystem: "app.spoonjoy", category: "app.bootstrap")
#endif

    static func failureMessage(for error: Error) -> String {
        guard let transportError = error as? APITransportError else {
            return String(describing: error)
        }
        let context = errorContext(transportError)
        var parts = ["Spoonjoy could not finish syncing your account."]
        if context.requestID != "none" {
            parts.append("Support code \(context.requestID).")
        }
        if context.code != "none" {
            parts.append("Reason \(context.code).")
        }
        if context.status != "none" {
            parts.append("HTTP \(context.status).")
        }
        return parts.joined(separator: " ")
    }

    static func bootstrapFailed(
        stage: String,
        error: Error,
        authState: NativeAuthSessionState,
        environment: NativeCacheEnvironment,
        route: AppRoute?,
        contentState: NativeShellContentState
    ) {
#if canImport(OSLog)
        let context = errorContext(error)
        logger.error(
            "native_app_bootstrap_failed stage=\(stage, privacy: .public) error_type=\(context.type, privacy: .public) request_id=\(context.requestID, privacy: .public) status=\(context.status, privacy: .public) code=\(context.code, privacy: .public) retry=\(context.retry, privacy: .public) account_bound=\(accountBound(authState), privacy: .public) environment=\(environment.rawValue, privacy: .public) route=\(route?.stateIdentifier ?? "none", privacy: .public) has_cache_content=\(hasRenderableCacheContent(contentState), privacy: .public) recipes=\(contentState.recipes.count, privacy: .public) cookbooks=\(contentState.cookbooks.count, privacy: .public) shopping_items=\(contentState.shoppingList?.activeItems.count ?? 0, privacy: .public) queued=\(contentState.queuedMutations.count, privacy: .public)"
        )
#endif
    }

    static func bootstrapOffline(
        stage: String,
        error: APITransportError,
        authState: NativeAuthSessionState,
        environment: NativeCacheEnvironment,
        route: AppRoute?,
        contentState: NativeShellContentState
    ) {
#if canImport(OSLog)
        let context = errorContext(error)
        logger.info(
            "native_app_bootstrap_offline stage=\(stage, privacy: .public) error_type=\(context.type, privacy: .public) retry=\(context.retry, privacy: .public) account_bound=\(accountBound(authState), privacy: .public) environment=\(environment.rawValue, privacy: .public) route=\(route?.stateIdentifier ?? "none", privacy: .public) has_cache_content=\(hasRenderableCacheContent(contentState), privacy: .public) recipes=\(contentState.recipes.count, privacy: .public) cookbooks=\(contentState.cookbooks.count, privacy: .public) shopping_items=\(contentState.shoppingList?.activeItems.count ?? 0, privacy: .public) queued=\(contentState.queuedMutations.count, privacy: .public)"
        )
#endif
    }

    static func settingsRefreshFailed(_ error: Error) {
#if canImport(OSLog)
        let type = String(describing: Swift.type(of: error))
        if let transportError = error as? APITransportError {
            logger.error(
                "native_settings_refresh_failed error_type=\(type, privacy: .public) request_id=\(transportError.requestID ?? "none", privacy: .public) status=\(transportError.statusCode.map(String.init) ?? "none", privacy: .public) code=\(transportError.apiError?.code ?? "none", privacy: .public)"
            )
        } else {
            logger.error("native_settings_refresh_failed error_type=\(type, privacy: .public)")
        }
#endif
    }

    static func settingsRefreshPartiallyFailed(_ failure: SettingsSurfacePartialFailure) {
#if canImport(OSLog)
        logger.error(
            "native_settings_refresh_partial_failed component=\(failure.component.rawValue, privacy: .public) error_type=\(failure.diagnostic.errorType, privacy: .public) request_id=\(failure.diagnostic.requestID ?? "none", privacy: .public) status=\(failure.diagnostic.status.map(String.init) ?? "none", privacy: .public) code=\(failure.diagnostic.apiCode ?? "none", privacy: .public)"
        )
#endif
    }

    static func diagnosticContext(for error: Error) -> (type: String, requestID: String?, status: Int?, code: String?, retry: String?) {
        let type = String(describing: Swift.type(of: error))
        guard let transportError = error as? APITransportError else {
            return (type, nil, nil, nil, nil)
        }
        return (
            type,
            transportError.requestID ?? transportError.apiError?.requestID,
            transportError.statusCode ?? transportError.apiError?.status,
            transportError.apiError?.code,
            retryDescription(transportError.retryDecision)
        )
    }

    static func retryAfterSeconds(for error: Error) -> Int? {
        guard let transportError = error as? APITransportError else {
            return nil
        }
        switch transportError.retryDecision {
        case .retrySameRequest(let seconds):
            return seconds
        case .refreshAuthentication, .doNotRetry:
            return nil
        }
    }

    private static func errorContext(_ error: Error) -> (type: String, requestID: String, status: String, code: String, retry: String) {
        let type = String(describing: Swift.type(of: error))
        guard let transportError = error as? APITransportError else {
            return (type, "none", "none", "none", "none")
        }
        return errorContext(transportError)
    }

    private static func errorContext(_ transportError: APITransportError) -> (type: String, requestID: String, status: String, code: String, retry: String) {
        (
            String(describing: Swift.type(of: transportError)),
            transportError.requestID ?? transportError.apiError?.requestID ?? "none",
            transportError.statusCode.map(String.init) ?? transportError.apiError?.status.description ?? "none",
            transportError.apiError?.code ?? "none",
            retryDescription(transportError.retryDecision)
        )
    }

    private static func retryDescription(_ decision: APIRetryDecision) -> String {
        switch decision {
        case .retrySameRequest(let seconds):
            "retry_same_request:\(seconds.map(String.init) ?? "unspecified")"
        case .refreshAuthentication:
            "refresh_authentication"
        case .doNotRetry:
            "do_not_retry"
        }
    }

    private static func accountBound(_ authState: NativeAuthSessionState) -> Bool {
        if case .authenticated = authState {
            return true
        }
        return false
    }

    private static func hasRenderableCacheContent(_ contentState: NativeShellContentState) -> Bool {
        !contentState.recipes.isEmpty ||
            !contentState.cookbooks.isEmpty ||
            !(contentState.shoppingList?.activeItems.isEmpty ?? true)
    }
}

extension URLSessionNativeSyncTransport {
    /// The app's sync transport: a 401 refreshes the stored session once and replays the request, and a refresh the
    /// server refuses signs the app out.
    public static func refreshing(
        _ authSessionRepository: NativeAuthSessionRepository,
        baseURL: URL,
        session: any URLSessionPerforming = URLSession.shared
    ) -> URLSessionNativeSyncTransport {
        URLSessionNativeSyncTransport(apiTransport: URLSessionAPITransport(
            session: session,
            authenticationRefresher: NativeAuthSessionAPIRefresher(authSessionRepository: authSessionRepository, baseURL: baseURL)
        ))
    }
}

/// Answers a 401 by refreshing the stored session and replaying the request with the new access token. A refresh the
/// server refuses for good throws `TokenRefreshError.sessionExpired` or `.sessionRevoked`, which sign the app out.
public struct NativeAuthSessionAPIRefresher: APIAuthenticationRefresher {
    let authSessionRepository: NativeAuthSessionRepository
    let baseURL: URL

    public init(authSessionRepository: NativeAuthSessionRepository, baseURL: URL) {
        self.authSessionRepository = authSessionRepository
        self.baseURL = baseURL
    }

    public func refreshedConfiguration(
        after _: APIError,
        configuration: APIClientConfiguration
    ) async throws -> APIClientConfiguration {
        let session = try await authSessionRepository.sessionAfterRejecting(accessToken: configuration.bearerToken, of: configuration.cook)
        return try APIClientConfiguration(baseURL: baseURL, cook: configuration.cook).renewed(by: session)
    }
}

enum NativeLiveAppStoreClock {
    static func isoString(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }
}

private extension Recipe {
    func replacingRestoredRecentSpoons(_ recentSpoons: [RecipeDetailRecentSpoon]) -> Recipe {
        Recipe(
            id: id,
            title: title,
            description: description,
            servings: servings,
            chef: chef,
            coverImageURL: coverImageURL,
            coverProvenanceLabel: coverProvenanceLabel,
            coverSourceType: coverSourceType,
            coverVariant: coverVariant,
            href: href,
            canonicalURL: canonicalURL,
            attribution: attribution,
            createdAt: createdAt,
            updatedAt: updatedAt,
            steps: steps,
            cookbooks: cookbooks,
            recentSpoons: recentSpoons
        )
    }
}

private extension Array where Element == RecipeDetailRecentSpoon {
    func upsertingRestoredRecentSpoon(_ spoon: RecipeDetailRecentSpoon) -> [RecipeDetailRecentSpoon] {
        var remaining = filter { $0.id != spoon.id }
        remaining.insert(spoon, at: 0)
        return remaining.sorted {
            let lhsKey = $0.cookedAt ?? $0.createdAt
            let rhsKey = $1.cookedAt ?? $1.createdAt
            if lhsKey != rhsKey {
                return lhsKey > rhsKey
            }
            return $0.id > $1.id
        }
    }
}

private struct NativeProfileGraphAggregate: Equatable {
    var chef: ChefSummary
    var spoons: Int
    var latestInteractionAt: String

    init(chef: ChefSummary, latestInteractionAt: String) {
        self.chef = chef
        self.spoons = 1
        self.latestInteractionAt = latestInteractionAt
    }

    mutating func recordSpoon(chef: ChefSummary, at interactionAt: String) {
        spoons += 1
        if interactionAt > latestInteractionAt {
            self.chef = chef
            latestInteractionAt = interactionAt
        }
    }
}

private extension Dictionary where Key == String, Value == NativeProfileGraphAggregate {
    mutating func recordSpoon(for chef: ChefSummary, at interactionAt: String) {
        if var aggregate = self[chef.id] {
            aggregate.recordSpoon(chef: chef, at: interactionAt)
            self[chef.id] = aggregate
        } else {
            self[chef.id] = NativeProfileGraphAggregate(chef: chef, latestInteractionAt: interactionAt)
        }
    }
}
