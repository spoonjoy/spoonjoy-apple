import Foundation

public struct SearchState: Equatable, Hashable, Sendable {
    /// Exactly what the person typed into the search field, including leading and trailing spaces.
    /// The field reads this back, so trimming it while typing would delete a space before the next word.
    public private(set) var text: String
    public private(set) var scope: SearchScope

    public init(query: String = "", scope: SearchScope = .all) {
        self.text = query
        self.scope = scope
    }

    /// The trimmed query that requests and routes use.
    public var query: String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var hasQuery: Bool {
        !query.isEmpty
    }

    public var route: AppRoute {
        .search(query: query, scope: scope)
    }

    public mutating func update(query: String, scope: SearchScope) {
        self.text = query
        self.scope = scope
    }

    /// Hydrates from a search route. When the route names the query already in the field, the field text is kept
    /// as typed, so a search that runs while someone is still typing does not remove their trailing space.
    @discardableResult
    public mutating func apply(route: AppRoute) -> Bool {
        guard case .search(let routeQuery, let scope) = route else {
            return false
        }

        let trimmedRouteQuery = routeQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        update(query: trimmedRouteQuery == query ? text : trimmedRouteQuery, scope: scope)
        return true
    }
}

/// Keeps the letters typed since the last search when the Search page is built again, as it is when a Duo folds.
///
/// A search runs a moment after the last letter, so for that moment the page's route is behind its field. A route the
/// field has already had is not put back over what was typed since; any other route, such as a link's, is.
public struct SearchFieldSync: Equatable, Sendable {
    private var route: AppRoute?

    public init() {}

    /// Whether a page that appears on `route` fills the field from it.
    public mutating func fills(from route: AppRoute) -> Bool {
        defer { self.route = route }
        return self.route != route
    }

    /// The field's own words were searched, as `route`.
    public mutating func searched(_ route: AppRoute) {
        self.route = route
    }

    /// Whether the field holds newer words than `route`, whose own search is on its way.
    public func isBehind(_ route: AppRoute, field: SearchState) -> Bool {
        self.route == route && field.route != route
    }

    /// The cook left Search: the next visit fills the field from its route.
    public mutating func leave() {
        route = nil
    }
}
