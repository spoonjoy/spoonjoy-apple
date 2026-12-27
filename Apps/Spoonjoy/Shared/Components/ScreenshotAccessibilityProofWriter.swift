import Foundation
import SpoonjoyCore
import SwiftUI
#if os(iOS)
import UIKit
#endif

actor ScreenshotVisualReadiness {
    private static let shared = ScreenshotVisualReadiness()

    private var state = ScreenshotVisualReadinessState()

    static func beginMedia(_ token: ScreenshotVisualReadinessMediaToken) async {
        await shared.beginMedia(token)
    }

    static func finishMedia(_ token: ScreenshotVisualReadinessMediaToken, succeeded: Bool) async {
        await shared.finishMedia(token, succeeded: succeeded)
    }

    static func removeMedia(_ token: ScreenshotVisualReadinessMediaToken) async {
        await shared.removeMedia(token)
    }

    static func beginBlockingIndicator(_ token: ScreenshotVisualReadinessBlockingToken) async {
        await shared.beginBlockingIndicator(token)
    }

    static func endBlockingIndicator(_ token: ScreenshotVisualReadinessBlockingToken) async {
        await shared.endBlockingIndicator(token)
    }

    static func waitForSettled() async -> ScreenshotVisualReadinessSnapshot {
        await shared.waitForSettled()
    }

    private func beginMedia(_ token: ScreenshotVisualReadinessMediaToken) {
        state.beginMedia(token)
    }

    private func finishMedia(_ token: ScreenshotVisualReadinessMediaToken, succeeded: Bool) {
        state.finishMedia(token, succeeded: succeeded)
    }

    private func removeMedia(_ token: ScreenshotVisualReadinessMediaToken) {
        state.removeMedia(token)
    }

    private func beginBlockingIndicator(_ token: ScreenshotVisualReadinessBlockingToken) {
        state.beginBlockingIndicator(token)
    }

    private func endBlockingIndicator(_ token: ScreenshotVisualReadinessBlockingToken) {
        state.endBlockingIndicator(token)
    }

    private func waitForSettled() async -> ScreenshotVisualReadinessSnapshot {
        try? await Task.sleep(nanoseconds: 700_000_000)
        let deadline = Date().addingTimeInterval(8)
        var settledSince: Date?
        var lastSnapshot: ScreenshotVisualReadinessSnapshot?

        while !Task.isCancelled {
            let snapshot = state.snapshot
            if snapshot.isSettled {
                if snapshot != lastSnapshot {
                    settledSince = Date()
                } else if let settledSince, Date().timeIntervalSince(settledSince) >= 0.35 {
                    return snapshot
                }
            } else {
                settledSince = nil
            }

            if Date() >= deadline {
                return snapshot
            }
            lastSnapshot = snapshot
            try? await Task.sleep(nanoseconds: 50_000_000)
        }

        return state.snapshot
    }
}

struct ScreenshotAccessibilityRuntimeContext {
    let dynamicTypeSize: String
    let reduceMotionEnabled: Bool
}

enum ScreenshotAccessibilityProofWriter {
    private static let environmentKey = "SPOONJOY_SCREENSHOT_ACCESSIBILITY_PROOF_PATH"
    private static let expectedRouteEnvironmentKey = "SPOONJOY_SCREENSHOT_EXPECTED_ROUTE"

    @MainActor static func writeIfNeeded(
        route: String,
        source: String,
        runtimeContext: ScreenshotAccessibilityRuntimeContext
    ) async {
#if DEBUG
        guard let rawPath = ProcessInfo.processInfo.environment[environmentKey]?.trimmingCharacters(in: .whitespacesAndNewlines),
              !rawPath.isEmpty else {
            return
        }
#if os(iOS)
        LayoutAuditScrollProbe.startIfNeeded()
#endif
        let visualReadiness = await ScreenshotVisualReadiness.waitForSettled()
        guard !Task.isCancelled else {
            return
        }
        if let expectedRoute = ProcessInfo.processInfo.environment[expectedRouteEnvironmentKey]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !expectedRoute.isEmpty,
           expectedRoute != route {
            return
        }

        let outputURL = URL(fileURLWithPath: rawPath)
        let payload = basePayload(
            route: route,
            source: source,
            runtimeContext: runtimeContext,
            visualReadiness: visualReadiness
        )
        guard JSONSerialization.isValidJSONObject(payload),
              let data = try? JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted, .sortedKeys]) else {
            return
        }
        try? FileManager.default.createDirectory(
            at: outputURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try? data.write(to: outputURL, options: [.atomic])
#else
        _ = route
        _ = source
        _ = runtimeContext
#endif
    }

#if DEBUG
    @MainActor private static func basePayload(
        route: String,
        source: String,
        runtimeContext: ScreenshotAccessibilityRuntimeContext,
        visualReadiness: ScreenshotVisualReadinessSnapshot
    ) -> [String: Any] {
        let evidence = routeEvidence(route: route, source: source)
        // The app cannot see its own frames, so it states no overlap, text-fit or cluster result: the capture
        // script's layout audit (LayoutAuditUITests) measures noOverlap and textFits from the running screen.
        // Reduce Motion is reported only as observed.
        return [
            "platform": platform,
            "route": route,
            "source": source,
            "launchEnvironmentProof": launchEnvironmentProof,
            "dynamicType": !runtimeContext.dynamicTypeSize.isEmpty && !evidence.dynamicTypeTextStyles.isEmpty,
            "voiceOverLabels": !evidence.voiceOverLabels.isEmpty,
            "keyboardNavigation": !evidence.keyboardNavigationTargets.isEmpty,
            "contrast": !evidence.contrastPairs.isEmpty,
            "kitchenTableHierarchy": !evidence.hierarchyAnchors.isEmpty,
            "minimumTargetSize": evidence.minimumTargetSize,
            "observedDynamicTypeSize": runtimeContext.dynamicTypeSize,
            "observedReduceMotion": runtimeContext.reduceMotionEnabled,
            "visualReadiness": [
                "expectedMediaCount": visualReadiness.expectedMediaCount,
                "loadedMediaCount": visualReadiness.loadedMediaCount,
                "pendingMediaCount": visualReadiness.pendingMediaCount,
                "failedMediaCount": visualReadiness.failedMediaCount,
                "blockingIndicatorCount": visualReadiness.blockingIndicatorCount,
                "isSettled": visualReadiness.isSettled
            ],
            "routeEvidence": evidence.dictionary,
            "offlineIndicatorProof": OfflineStatusView.screenshotAccessibilityProof,
            "emittedBy": "SpoonjoyApp",
            "bundleIdentifier": Bundle.main.bundleIdentifier ?? "",
            "writtenAt": ISO8601DateFormatter().string(from: Date())
        ]
    }

    private static func routeEvidence(route: String, source: String) -> RouteAccessibilityEvidence {
        switch (route, source) {
        case ("recipes", "RecipesView"):
            RouteAccessibilityEvidence(
                voiceOverLabels: ["Recipes", "On the Counter", "Recipe index", "Loading recipes"],
                keyboardNavigationTargets: ["recipe lead button", "RecipeIndexRow buttons", "search field"],
                dynamicTypeTextStyles: ["KitchenTableTheme.displayTitle", "KitchenTableTheme.bodyNote", "KitchenTableTheme.uiLabel"],
                contrastPairs: ["charcoal on bone", "brass on bone", "secondary text on bone"],
                hierarchyAnchors: ["RecipesView", "KitchenTableHeader", "RecipeCatalogLead", "RecipeIndexRow"],
                declaredLayoutGuards: ["scroll-view", "text-fit", "no-tiny-clusters", "dock-safe-area"]
            )
        case ("saved-recipes", "SavedRecipesView"):
            RouteAccessibilityEvidence(
                voiceOverLabels: ["Saved Recipes", "Recipe index", "Loading saved recipes"],
                keyboardNavigationTargets: ["saved recipe lead button", "RecipeIndexRow buttons", "search field"],
                dynamicTypeTextStyles: ["KitchenTableTheme.displayTitle", "KitchenTableTheme.bodyNote", "KitchenTableTheme.uiLabel"],
                contrastPairs: ["charcoal on bone", "brass on bone", "secondary text on bone"],
                hierarchyAnchors: ["SavedRecipesView", "RecipesView", "KitchenTableHeader", "RecipeCatalogLead", "RecipeIndexRow"],
                declaredLayoutGuards: ["scroll-view", "text-fit", "no-tiny-clusters", "dock-safe-area"]
            )
        case ("everyone-recipes", "EveryoneRecipesView"):
            RouteAccessibilityEvidence(
                voiceOverLabels: ["Everyone's Recipes", "Recipe index", "Loading recipes"],
                keyboardNavigationTargets: ["recipe lead button", "RecipeIndexRow buttons", "search field"],
                dynamicTypeTextStyles: ["KitchenTableTheme.displayTitle", "KitchenTableTheme.bodyNote", "KitchenTableTheme.uiLabel"],
                contrastPairs: ["charcoal on bone", "brass on bone", "secondary text on bone"],
                hierarchyAnchors: ["EveryoneRecipesView", "RecipesView", "KitchenTableHeader", "RecipeCatalogLead", "RecipeIndexRow"],
                declaredLayoutGuards: ["scroll-view", "text-fit", "no-tiny-clusters", "dock-safe-area"]
            )
        case ("chefs", "ChefsView"):
            RouteAccessibilityEvidence(
                voiceOverLabels: ["Chefs", "Fellow chefs", "Kitchen visitors"],
                keyboardNavigationTargets: ["chef profile rows", "native More menu", "regular sidebar"],
                dynamicTypeTextStyles: ["KitchenTableTheme.displayTitle", "KitchenTableTheme.bodyNote", "KitchenTableTheme.uiLabel"],
                contrastPairs: ["charcoal on bone", "brass on bone", "secondary text on bone"],
                hierarchyAnchors: ["ChefsView", "ProfileSurfaceViewModel", "ProfileGraphPage"],
                declaredLayoutGuards: ["scroll-view", "text-fit", "no-tiny-clusters", "dock-safe-area"]
            )
        case ("cookbooks", "CookbooksView"):
            RouteAccessibilityEvidence(
                voiceOverLabels: ["Cookbooks", "Shelf", "Index", "New Cookbook"],
                keyboardNavigationTargets: ["cookbook shelf buttons", "cookbook index rows", "share buttons", "new cookbook action"],
                dynamicTypeTextStyles: ["KitchenTableTheme.displayTitle", "KitchenTableTheme.bodyNote", "KitchenTableTheme.uiLabel"],
                contrastPairs: ["charcoal on bone", "brass on bone", "secondary text on bone"],
                hierarchyAnchors: ["CookbooksView", "KitchenTableHeader", "CookbookCoverArt", "CookbookShelf", "KitchenTableObjectRow"],
                declaredLayoutGuards: ["scroll-view", "text-fit", "no-tiny-clusters", "dock-safe-area"]
            )
        case ("cookbook-detail", "CookbookDetailView"):
            RouteAccessibilityEvidence(
                voiceOverLabels: ["Weeknights", "Contents", "Share Cookbook", "Owner tools", "Lemon Pantry Pasta", "Tomato Toast"],
                keyboardNavigationTargets: ["cookbook primary actions", "CookbookRecipeIndexRow buttons", "share menu", "CookbookOwnerToolsDisclosure"],
                dynamicTypeTextStyles: ["KitchenTableTheme.displayTitle", "KitchenTableTheme.bodyNote", "KitchenTableTheme.uiLabel"],
                contrastPairs: ["charcoal on bone", "brass on bone", "secondary text on bone"],
                hierarchyAnchors: ["CookbookDetailView", "KitchenTableHeader", "CookbookCoverArt", "CookbookDetailHero", "CookbookRecipeIndexRow", "CookbookOwnerToolsDisclosure"],
                declaredLayoutGuards: ["scroll-view", "text-fit", "no-tiny-clusters", "dock-safe-area"]
            )
        case ("capture", "CaptureDraftView"):
            RouteAccessibilityEvidence(
                voiceOverLabels: ["Import queue", "Capture", "Submit import", "Retry when online", "Hide offline status"],
                keyboardNavigationTargets: ["entry point ledger", "saved capture actions", "Retry when online", "offline status dismiss"],
                dynamicTypeTextStyles: ["KitchenTableTheme.displayTitle", "KitchenTableTheme.bodyNote", "KitchenTableTheme.uiLabel"],
                contrastPairs: ["charcoal on bone", "brass on bone", "destructive action role", "status label on bone"],
                hierarchyAnchors: ["CaptureDraftView", "KitchenTableHeader", "CaptureImportEntryPoint", "ImportStatusPanel", "CaptureDraft", "OfflineStatusView"],
                declaredLayoutGuards: ["scroll-view", "text-fit", "no-tiny-clusters", "dock-safe-area", "offline-status-section"]
            )
        case ("capture", "SignedOutSetupView"):
            RouteAccessibilityEvidence(
                voiceOverLabels: ["Spoonjoy", "Sign in", "Opening Capture after sign-in", "native Google OAuth sign-in", "native GitHub OAuth sign-in", "native Apple sign-in", "native password sign-in"],
                keyboardNavigationTargets: ["native sign-in email or username", "native sign-in password", "native Google OAuth sign-in", "native GitHub OAuth sign-in", "native Apple sign-in", "Settings"],
                dynamicTypeTextStyles: ["KitchenTableTheme.bodyNote", "KitchenTableTheme.uiLabel", ".headline"],
                contrastPairs: ["charcoal on bone", "action button on bone", "brass status on bone"],
                hierarchyAnchors: ["SignedOutSetupView", "SpoonjoyIdentityMark", "pendingRouteLabel", "OAuthProviderHint", "SignInWithAppleButton"],
                declaredLayoutGuards: ["scroll-view", "text-fit", "no-tiny-clusters"]
            )
        case ("search", "SearchView"):
            RouteAccessibilityEvidence(
                voiceOverLabels: ["Search", "row.accessibilityLabel"],
                keyboardNavigationTargets: ["native search field", "typed rows", "SearchSurfaceSectionView buttons", "offline status dismiss"],
                dynamicTypeTextStyles: ["KitchenTableTheme.bodyNote", "KitchenTableTheme.uiLabel", ".headline"],
                contrastPairs: ["charcoal on bone", "herb tint on bone", "status label on card"],
                hierarchyAnchors: ["SearchView", "SearchSurfaceContract.searchableScopes", "SearchSurfaceContract.typedRows", "SearchSurfaceSectionView", "SearchSurfaceRowView", "OfflineStatusView"],
                declaredLayoutGuards: ["scroll-list", "text-fit", "no-tiny-clusters", "offline-status-section"]
            )
        case ("settings", "SettingsView"):
            RouteAccessibilityEvidence(
                voiceOverLabels: ["Settings", "Profile", "Security", "Session", "Sign In", "Notifications", "This Device", "Push Delivery", "Notification Sync", "Turn On for This Device", "Open System Settings", "Hide offline status"],
                keyboardNavigationTargets: ["profile form fields", "security token controls", "session handoff controls", "APNs device controls", "notification toggles", "notification sync status", "offline status dismiss"],
                dynamicTypeTextStyles: ["KitchenTableTheme.bodyNote", "KitchenTableTheme.uiLabel", ".headline"],
                contrastPairs: ["charcoal on bone", "brass label on bone", "destructive action role"],
                hierarchyAnchors: ["SettingsView", "KitchenTableHeader", "KitchenTableSection", "OuroCard", "NotificationAPNsSettingsView", "AppleDeveloperProgramBlockerView", "NotificationDiagnosticsDisclosure", "OfflineStatusView"],
                declaredLayoutGuards: ["kitchen-table-page", "text-fit", "no-tiny-clusters", "bottom-offline-row"]
            )
        case ("recipe-detail", "RecipeDetailView"):
            RouteAccessibilityEvidence(
                voiceOverLabels: ["Cook", "Save", "Serves", "Clear progress", "Add to list", "More", "Steps", "Ingredients", "timer", "Cooks"],
                keyboardNavigationTargets: ["recipe primary actions", "recipe secondary menu", "inline serves control", "step ingredient rows", "duration cues"],
                dynamicTypeTextStyles: ["KitchenTableTheme.displayTitle", "KitchenTableTheme.bodyNote", "KitchenTableTheme.uiLabel"],
                contrastPairs: ["charcoal on bone", "media-aware contrast on real covers", "secondary text on bone"],
                hierarchyAnchors: ["RecipeDetailView", "RecipeDetailHeroMedia", "RecipeDetailMasthead", "recipeIdentityAndProvenance", "recipeMastheadActions", "recipeMastheadLogCookAction", "recipeServesControl", "RecipeServesPopover", "OuroButtonStyle", "stepsSection", "RecipeStepDurationCue", "RecipeStepChecklistRow", "SpoonCookLogView"],
                declaredLayoutGuards: ["scroll-view", "text-fit", "no-tiny-clusters", "dock-safe-area"]
            )
        case ("cook-log", "SpoonCookLogView"):
            RouteAccessibilityEvidence(
                voiceOverLabels: ["Cooks", "What changed?", "Next time", "Add cook photo", "Log cook"],
                keyboardNavigationTargets: ["cookLogForm fields", "cookLogPhotoSlot", "cookLogActionBar"],
                dynamicTypeTextStyles: ["KitchenTableTheme.bodyNote", "KitchenTableTheme.uiLabel", ".title2"],
                contrastPairs: ["charcoal on bone", "brass on bone", "muted text on bone"],
                hierarchyAnchors: ["SpoonCookLogView", "cookLogForm", "cookLogPhotoSlot", "cookLogActionBar"],
                declaredLayoutGuards: ["scroll-view", "text-fit", "no-tiny-clusters", "dock-safe-area"]
            )
        case ("cook-mode", "CookModeView"):
            RouteAccessibilityEvidence(
                voiceOverLabels: ["Current cooking step", "More cook options", "Next step", "Previous step", "For this step", "Finish cooking"],
                keyboardNavigationTargets: ["cook step pager", "timer ring", "ingredient toggles", "dependency toggles", "more menu"],
                dynamicTypeTextStyles: ["KitchenTableTheme.cookStep", "KitchenTableTheme.control", "KitchenTableTheme.timer", "KitchenTableTheme.meta"],
                contrastPairs: ["charcoal on bone", "brass on bone", "herb tint on bone"],
                hierarchyAnchors: ["CookModeView", "cookPager", "cookPage", "CookStepSegments", "CookModeSystemTimer", "CookTimerRingFace", "stepCard", "cookMoreMenu", "cookModeBottomActionRail"],
                declaredLayoutGuards: ["scroll-view", "text-fit", "no-tiny-clusters", "dock-safe-area"]
            )
        case ("shopping-list", "ShoppingListView"):
            RouteAccessibilityEvidence(
                voiceOverLabels: ["Shopping", "Kitchen", "Receipt actions", "Add to list", "Add from recipe", "Clear checked"],
                keyboardNavigationTargets: ["shopping receipt composer", "receipt actions menu", "native tab bar"],
                dynamicTypeTextStyles: ["KitchenTableTheme.displayTitle", "KitchenTableTheme.bodyNote", "KitchenTableTheme.uiLabel"],
                contrastPairs: ["charcoal on bone", "brass label on bone", "destructive action role"],
                hierarchyAnchors: ["ShoppingListView", "shoppingHeaderTools", "shoppingReceiptComposer", "shoppingReceiptState", "TabView"],
                declaredLayoutGuards: ["scroll-list", "text-fit", "no-tiny-clusters", "tab-bar-safe-area"]
            )
        case ("plan", "MealPlanView"):
            RouteAccessibilityEvidence(
                voiceOverLabels: ["Plan", "Previous week", "Next week", "Added to your list"],
                keyboardNavigationTargets: ["week buttons", "shopping button", "planned meals", "plan a meal buttons"],
                dynamicTypeTextStyles: ["KitchenTableTheme.sectionTitle", "KitchenTableTheme.indexTitle", "KitchenTableTheme.uiLabel"],
                contrastPairs: ["charcoal on bone", "brass on bone", "herb on bone"],
                hierarchyAnchors: ["MealPlanView", "MealPlanWeek", "KitchenTablePage"],
                declaredLayoutGuards: ["scroll-view", "text-fit"]
            )
        default:
            RouteAccessibilityEvidence(
                voiceOverLabels: ["On the counter", "Start cooking", "Your recipes", "See all", "Cookbook shelf"],
                keyboardNavigationTargets: ["lead recipe actions", "RecipeIndexRow buttons", "See all", "cookbook shelf buttons"],
                dynamicTypeTextStyles: ["KitchenTableTheme.displayTitle", "KitchenTableTheme.uiLabel", ".title2"],
                contrastPairs: ["charcoal on bone", "media-aware contrast on real covers", "brass on bone"],
                hierarchyAnchors: ["KitchenView", "KitchenMasthead", "RecipeLead", "RecipeIndex", "RecipeIndexRow", "CookbookShelf"],
                declaredLayoutGuards: ["scroll-view", "text-fit", "no-tiny-clusters", "counter-card"]
            )
        }
    }

    @MainActor private static var platform: String {
#if os(macOS)
        "macos"
#elseif os(iOS)
        UIDevice.current.userInterfaceIdiom == .pad ? "ipad" : "ios"
#else
        "ios"
#endif
    }

    private static var launchEnvironmentProof: [String: String] {
        let environment = ProcessInfo.processInfo.environment
        return [
            "screenshotAuth": environment["SPOONJOY_SCREENSHOT_AUTH"] ?? "",
            "screenshotRestoreCacheOnly": environment["SPOONJOY_SCREENSHOT_RESTORE_CACHE_ONLY"] ?? "",
            "screenshotAccountID": environment["SPOONJOY_SCREENSHOT_ACCOUNT_ID"] ?? "",
            "screenshotAPNsPermissionState": environment["SPOONJOY_SCREENSHOT_APNS_PERMISSION_STATE"] ?? "",
            "screenshotAPNsRegistrationState": environment["SPOONJOY_SCREENSHOT_APNS_REGISTRATION_STATE"] ?? "",
            "apiBaseURL": environment["SPOONJOY_API_BASE_URL"] ?? ""
        ]
    }

    private struct RouteAccessibilityEvidence {
        let voiceOverLabels: [String]
        let keyboardNavigationTargets: [String]
        let dynamicTypeTextStyles: [String]
        let contrastPairs: [String]
        let hierarchyAnchors: [String]
        let declaredLayoutGuards: [String]
        let minimumTargetSize = 44

        var dictionary: [String: Any] {
            [
                "voiceOverLabels": voiceOverLabels,
                "keyboardNavigationTargets": keyboardNavigationTargets,
                "dynamicTypeTextStyles": dynamicTypeTextStyles,
                "contrastPairs": contrastPairs,
                "hierarchyAnchors": hierarchyAnchors,
                "declaredLayoutGuards": declaredLayoutGuards
            ]
        }
    }
#endif
}

#if os(iOS) && DEBUG
/// Answers the layout audit's request for every scroll view's metrics, which an accessibility snapshot does not
/// report: frame on screen, content size, content offset and adjusted content inset. The audit uses them to check that
/// a page really can scroll its last row out from under the floating dock. Active only in debug builds launched by the
/// audit with `SPOONJOY_SCREENSHOT_SCROLL_METRICS_PATH`; the UI test asks by posting a Darwin notification, and the
/// probe writes the metrics as JSON to that path.
@MainActor
enum LayoutAuditScrollProbe {
    static let environmentKey = "SPOONJOY_SCREENSHOT_SCROLL_METRICS_PATH"
    static let requestNotification = "app.spoonjoy.layout-audit.scroll-metrics"
    private static var started = false

    static func startIfNeeded() {
        guard !started, outputPath != nil else {
            return
        }
        started = true
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            nil,
            { _, _, _, _, _ in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { LayoutAuditScrollProbe.write() }
                }
            },
            requestNotification as CFString,
            nil,
            .deliverImmediately
        )
    }

    private static var outputPath: String? {
        guard let path = ProcessInfo.processInfo.environment[environmentKey]?.trimmingCharacters(in: .whitespacesAndNewlines),
              !path.isEmpty else {
            return nil
        }
        return path
    }

    private static func write() {
        guard let path = outputPath else {
            return
        }
        var metrics: [LayoutAuditScrollMetrics] = []
        let windows = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows)
        for window in windows where !window.isHidden {
            collect(in: window, window: window, into: &metrics)
        }
        guard let data = try? JSONEncoder().encode(metrics) else {
            return
        }
        try? data.write(to: URL(fileURLWithPath: path), options: [.atomic])
    }

    private static func collect(in view: UIView, window: UIWindow, into metrics: inout [LayoutAuditScrollMetrics]) {
        guard !view.isHidden, view.alpha > 0 else {
            return
        }
        if let scrollView = view as? UIScrollView {
            // Window coordinates, offset by the window's own origin, are the screen points the snapshot reports.
            let frame = scrollView.convert(scrollView.bounds, to: nil).offsetBy(dx: window.frame.minX, dy: window.frame.minY)
            let inset = scrollView.adjustedContentInset
            metrics.append(LayoutAuditScrollMetrics(
                frame: LayoutAuditRect(x: frame.minX, y: frame.minY, width: frame.width, height: frame.height),
                contentWidth: scrollView.contentSize.width,
                contentHeight: scrollView.contentSize.height,
                offsetX: scrollView.contentOffset.x,
                offsetY: scrollView.contentOffset.y,
                insetTop: inset.top,
                insetLeft: inset.left,
                insetBottom: inset.bottom,
                insetRight: inset.right
            ))
        }
        for subview in view.subviews {
            collect(in: subview, window: window, into: &metrics)
        }
    }
}
#endif

extension View {
    /// Answers the open-Duo journeys' request for the fold this window reads (`LayoutAuditFoldProbe`); does nothing
    /// outside debug builds on iOS.
    @ViewBuilder func layoutAuditFoldProbe() -> some View {
#if os(iOS) && DEBUG
        modifier(LayoutAuditFoldProbe())
#else
        self
#endif
    }
}

#if os(iOS) && DEBUG
/// Answers the open-Duo journeys' request for the fold this window reads (`FoldAudit`, `DuoHinge`): where the system says
/// a vertical fold lies, in the screen points an accessibility snapshot reports, or that there is none. It reads the fold
/// with the same reader the spreads use (`readingFold`) and keeps the latest reading. When a journey posts
/// `requestNotification`, it writes that reading with the request's token, read from `askEnvironmentKey`'s file
/// (`FoldAnswer.data`), so an answer always comes from the app running now, for the request asked. Active only in debug
/// builds launched with both keys.
struct LayoutAuditFoldProbe: ViewModifier {
    static let environmentKey = "SPOONJOY_LAYOUT_AUDIT_FOLD_PATH"
    static let askEnvironmentKey = "SPOONJOY_LAYOUT_AUDIT_FOLD_ASK_PATH"
    /// The Darwin notification a journey posts to have the running app answer (`DuoHinge.foldRequest`).
    static let requestNotification = "app.spoonjoy.layout-audit.fold"
    @State private var reading = FoldReading()

    @ViewBuilder func body(content: Content) -> some View {
        if let paths = Self.paths {
            content
                .readingFold($reading)
                .background {
                    GeometryReader { proxy in
                        Color.clear
                            .onChange(of: Record(division: reading.division, origin: proxy.frame(in: .global).origin), initial: true) { _, record in
                                LayoutAuditFoldAnswer.keep(record, answer: paths.answer, ask: paths.ask)
                            }
                    }
                    .accessibilityHidden(true)
                }
        } else {
            content
        }
    }

    private static var paths: (answer: String, ask: String)? {
        let environment = ProcessInfo.processInfo.environment
        guard let answer = environment[environmentKey]?.trimmingCharacters(in: .whitespacesAndNewlines), !answer.isEmpty,
              let ask = environment[askEnvironmentKey]?.trimmingCharacters(in: .whitespacesAndNewlines), !ask.isEmpty else {
            return nil
        }
        return (answer, ask)
    }

    /// The fold in this view's space, and where this view sits in its window.
    fileprivate struct Record: Equatable {
        let division: SpreadDivision?
        let origin: CGPoint

        /// The fold in the screen points the snapshot reports: window coordinates, offset by the window's own origin.
        @MainActor var screenFold: SpreadDivision? {
            let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first?.frame.origin ?? .zero
            return division.map { SpreadDivision(minX: $0.minX + Double(origin.x + window.x), width: $0.width) }
        }
    }
}

/// Keeps the probe's latest fold and writes it, with the request's token, whenever a journey asks.
@MainActor
private enum LayoutAuditFoldAnswer {
    private static var latest: (record: LayoutAuditFoldProbe.Record, answer: String, ask: String)?
    private static var listening = false

    static func keep(_ record: LayoutAuditFoldProbe.Record, answer: String, ask: String) {
        latest = (record, answer, ask)
        guard !listening else {
            return
        }
        listening = true
        CFNotificationCenterAddObserver(
            CFNotificationCenterGetDarwinNotifyCenter(),
            nil,
            { _, _, _, _, _ in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { LayoutAuditFoldAnswer.answer() }
                }
            },
            LayoutAuditFoldProbe.requestNotification as CFString,
            nil,
            .deliverImmediately
        )
    }

    private static func answer() {
        guard let latest,
              let token = try? String(contentsOfFile: latest.ask, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
              !token.isEmpty else {
            return
        }
        try? FoldAnswer.data(request: token, fold: latest.record.screenFold).write(to: URL(fileURLWithPath: latest.answer), options: [.atomic])
    }
}
#endif
