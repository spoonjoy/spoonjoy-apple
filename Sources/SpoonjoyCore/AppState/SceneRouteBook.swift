import Foundation

/// The page a window was asked to open on: the value `openWindow(value:)` hands a new window, which the system also
/// keeps with the window for state restoration. Asking for a value that has a window brings that window forward, wherever
/// it has gone since, so each window has a value of its own (`SceneRouteBook.value(toOpen:pagesNow:)`).
public struct WindowRoute: Codable, Hashable, Sendable {
    public let stateIdentifier: String
    /// `SceneRouteBook.visit` when the window was asked for.
    public let visit: String?
    /// Nil in a window opened before windows had one.
    public let window: String?

    public init(_ route: AppRoute, visit: String? = nil, window: String? = nil) {
        stateIdentifier = route.stateIdentifier
        self.visit = visit
        self.window = window
    }

    public var route: AppRoute? {
        AppRoute(stateIdentifier: stateIdentifier)
    }
}

/// Where each window of the app last was, by the system's identifier for that window, so every window reopens on its
/// own recipe, mode and step after the app is closed or killed. The step itself lives with the recipe's cook progress;
/// the book keeps the page (`recipe-cook:<id>` reopens cook mode on the saved step).
public struct SceneRouteBook: Codable, Equatable, Sendable {
    public struct Page: Codable, Equatable, Sendable {
        public let route: String
        public let savedAt: Date
        /// What the window was opened for, if another window asked for it.
        public let openedFor: WindowRoute?

        public init(route: String, savedAt: Date, openedFor: WindowRoute? = nil) {
            self.route = route
            self.savedAt = savedAt
            self.openedFor = openedFor
        }
    }

    /// The most windows the book remembers; the oldest page goes first. The system discards closed windows, and
    /// `forget(scenes:)` drops them, so this only bounds a book whose discards were missed.
    public static let capacity = 12

    public private(set) var pages: [String: Page]
    /// Whose pages these are; nil until an account is known, and once it has signed out.
    public private(set) var account: String?
    /// Names the time since the last sign-out or change of account. Nil in a book saved before it did, while the person
    /// who was signed in then still is.
    public private(set) var visit: String?

    public init(pages: [String: Page] = [:]) {
        self.pages = pages
    }

    public func route(forScene scene: String) -> AppRoute? {
        pages[scene].flatMap { AppRoute(stateIdentifier: $0.route) }
    }

    public mutating func record(_ route: AppRoute, scene: String, openedFor: WindowRoute? = nil, at date: Date) {
        pages[scene] = Page(route: route.stateIdentifier, savedAt: date, openedFor: openedFor)
        let overflow = pages.count - Self.capacity
        guard overflow > 0 else {
            return
        }
        let oldest = pages.sorted { lhs, rhs in
            lhs.value.savedAt == rhs.value.savedAt ? lhs.key < rhs.key : lhs.value.savedAt < rhs.value.savedAt
        }
        for (key, _) in oldest.prefix(overflow) {
            pages[key] = nil
        }
    }

    /// The page a window was opened for, unless somebody signed out since. A window's own page can be missing from the
    /// book, which holds only so many.
    public func openingPage(of value: WindowRoute?) -> AppRoute? {
        value.flatMap { $0.visit == visit ? $0.route : nil }
    }

    /// What to ask the system for so that a window shows `route`: the window that has it already, or a new one. A window
    /// that was opened for it and has gone elsewhere stays where it is, since it may hold changes not saved yet.
    /// `pagesNow` has the pages of the windows that are loaded, those the book doesn't keep included. A window that isn't
    /// reopens on the page it was opened for when it can't show its last one, so both have to be `route`.
    public func value(toOpen route: AppRoute, pagesNow: [String: AppRoute], window: String = UUID().uuidString) -> WindowRoute {
        pages.sorted { $0.key < $1.key }.first { scene, page in
            guard let openedFor = page.openedFor else {
                return false
            }
            let shown: [AppRoute?] = pagesNow[scene].map { [$0] } ?? [self.route(forScene: scene), openingPage(of: openedFor)]
            return shown.allSatisfy { $0?.shows(route) == true }
        }?.value.openedFor ?? WindowRoute(route, visit: visit, window: window)
    }

    /// Turns every window's page to the kitchen when the account they belong to signs out or gives way to another, and
    /// says whether it did. A book that never named an account does so too when nobody is signed in: its pages are those
    /// of somebody who signed out before.
    @discardableResult
    public mutating func belong(to newAccount: String?, at date: Date, newVisit: String = UUID().uuidString) -> Bool {
        let startsOver = account == nil ? newAccount == nil && visit == nil : newAccount != account
        account = newAccount
        guard startsOver else {
            return false
        }
        visit = newVisit
        pages = pages.mapValues { _ in Page(route: AppRoute.kitchen.stateIdentifier, savedAt: date) }
        return true
    }

    public mutating func forget<Scenes: Sequence>(scenes: Scenes) where Scenes.Element == String {
        for scene in scenes {
            pages[scene] = nil
        }
    }
}

/// Picks the page a window opens on at launch.
public enum SceneRestoration {
    /// The window's own last page wins, then the page it was opened for, and only a lone window falls back to the
    /// app's last page: a second window someone opens fresh starts on the kitchen instead of copying the first.
    public static func route(
        scenePage: AppRoute?,
        windowValue: AppRoute?,
        appLastRoute: AppRoute?,
        isOnlyWindow: Bool
    ) -> AppRoute? {
        scenePage ?? windowValue ?? (isOnlyWindow ? appLastRoute : nil)
    }

    /// The launch environment that opens on the kitchen, reopening no page. UI checks that relaunch the app to replay a
    /// path (Ouro Feel's walk) set it, so every launch starts from the same place.
    public static let skipEnvironmentKey = "SPOONJOY_LAUNCH_ON_KITCHEN"

    /// Whether this launch skips restoring a page.
    public static func isSkipped(environment: [String: String]) -> Bool {
        switch environment[skipEnvironmentKey]?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "1", "true", "yes":
            true
        default:
            false
        }
    }

    /// The pages worth reopening on: places to read or cook. A search, an editor, capture or settings is a task the
    /// chef finishes in one sitting, so a relaunch goes back to the page they came from instead.
    public static func remembers(_ route: AppRoute) -> Bool {
        switch route {
        case .kitchen, .recipes, .savedRecipes, .everyoneRecipes, .recipeDetail, .cookbooks, .cookbookDetail, .chefs,
             .profile, .plan(week: nil), .shoppingList:
            true
        // Another week of the plan is a look around too; a relaunch days later would open on a week long over.
        case .recipeEditor, .recipeCoverControls, .profileGraph, .plan, .search, .capture, .settings, .unknownLink:
            false
        }
    }
}

/// Keeps the book in the app's state directory, next to the cache, so the journey launch reset clears it too.
public struct SceneRouteBookStore {
    public static let fileName = "scene-routes.json"
    private let store: JSONFileStore<SceneRouteBook>

    public init(directory: URL) {
        store = JSONFileStore(fileURL: directory.appendingPathComponent(Self.fileName))
    }

    /// The saved book, or an empty one when there is none or it cannot be read.
    public func load() -> SceneRouteBook {
        (try? store.load())?.value ?? SceneRouteBook()
    }

    @discardableResult
    public func update<Result>(_ change: (inout SceneRouteBook) -> Result) -> Result {
        var book = load()
        let result = change(&book)
        try? store.save(book)
        return result
    }
}
