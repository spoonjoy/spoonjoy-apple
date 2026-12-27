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

    /// Whether the cook is in Search: a page that appears then is the same visit, laid out anew.
    public var isVisiting: Bool {
        route != nil
    }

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

/// The caret that opening Search asks for: one request, however long the field takes to be drawn.
///
/// The first field to take the caret uses it up, and the cook typing, picking a scope or leaving ends it. Cancelling the
/// search or putting the keyboard away comes after a field has had the caret, so neither brings it back. A caret that moves
/// between layouts as a Duo folds is handed over by `ouroKeepsFocus` and is no part of this.
public struct SearchFocusRequest: Equatable, Sendable {
    /// Whether the caret is still wanted, so a field drawn now asks for it.
    public private(set) var isPending = false

    public init() {}

    /// A page built again during a visit, by a fold or a turn, asks for nothing new.
    public mutating func pageAppeared(isNewVisit: Bool, wantsCaret: Bool) {
        if isNewVisit {
            isPending = wantsCaret
        }
    }

    /// A field took the caret, or the cook went on to something else.
    public mutating func end() {
        isPending = false
    }
}
