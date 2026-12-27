import Foundation

/// The filter on My Recipes: only recipes that have every one of some, and none of others.
public struct OrganizerFilter: Equatable, Sendable {
    public enum Choice: Equatable, Sendable {
        case has
        case leavesOut
    }

    /// One row of the Filter sheet.
    public struct Row: Equatable, Identifiable, Sendable {
        public let organizer: Organizer
        /// How many of the cook's recipes carry it, whatever else is filtered.
        public let recipeCount: Int
        public let choice: Choice?

        public var id: Organizer.Key { organizer.key }
        public var countLabel: String { recipeCount == 1 ? "1 recipe" : "\(recipeCount) recipes" }
    }

    public struct Section: Equatable, Identifiable, Sendable {
        public let kind: OrganizerKind
        public let rows: [Row]

        public var id: OrganizerKind { kind }
    }

    public private(set) var choices: [Organizer.Key: Choice] = [:]

    public init() {}

    public var isEmpty: Bool { choices.isEmpty }

    /// Sets `choice`, or clears it when it is already so.
    public mutating func toggle(_ choice: Choice, _ key: Organizer.Key) {
        choices[key] = choices[key] == choice ? nil : choice
    }

    public mutating func clear() {
        choices = [:]
    }

    /// The sections of the sheet: what `recipeIDs` carry, leaving out names on none of them and kinds with no names.
    public func sections(_ organizers: KitchenOrganizers, recipeIDs: [String]) -> [Section] {
        let recipeIDs = Set(recipeIDs)
        var counts: [String: Int] = [:]
        for assignment in organizers.recipes where recipeIDs.contains(assignment.recipeID) {
            for id in assignment.organizerIDs {
                counts[id, default: 0] += 1
            }
        }
        return OrganizerKind.allCases.compactMap { kind in
            let rows = organizers.organizers(of: kind).compactMap { organizer in
                counts[organizer.id].map { Row(organizer: organizer, recipeCount: $0, choice: choices[organizer.key]) }
            }
            return rows.isEmpty ? nil : Section(kind: kind, rows: rows)
        }
    }

    /// The rows the filter keeps. One that no recipe carries any more (renamed, merged or deleted elsewhere) no longer
    /// filters.
    public func applied(to rows: [RecipeSummary], organizers: KitchenOrganizers) -> [RecipeSummary] {
        let active = activeRows(organizers, recipeIDs: rows.map(\.id))
        guard !active.isEmpty else {
            return rows
        }
        let has = Set(active.filter { $0.choice == .has }.map(\.organizer.id))
        let leavesOut = Set(active.filter { $0.choice == .leavesOut }.map(\.organizer.id))
        let carried = Dictionary(organizers.recipes.map { ($0.recipeID, Set($0.organizerIDs)) }, uniquingKeysWith: { _, last in last })
        return rows.filter { row in
            let ids = carried[row.id] ?? []
            return has.isSubset(of: ids) && leavesOut.isDisjoint(with: ids)
        }
    }

    /// "with soup and weeknight, without spicy", or nil when nothing is filtered. Two of a name say which kind each is.
    public func summary(_ organizers: KitchenOrganizers, recipeIDs: [String]) -> String? {
        let active = activeRows(organizers, recipeIDs: recipeIDs)
        func names(_ choice: Choice) -> [String] {
            active.filter { $0.choice == choice }.map { row in
                let isShared = active.contains { $0.id != row.id && $0.organizer.slug == row.organizer.slug }
                return isShared ? "\(row.organizer.name) (\(row.organizer.kind.singular))" : row.organizer.name
            }
        }
        let parts = [("with", names(.has)), ("without", names(.leavesOut))].compactMap { word, names in
            names.isEmpty ? nil : "\(word) \(names.formatted(.list(type: word == "with" ? .and : .or).locale(Locale(identifier: "en_US"))))"
        }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    private func activeRows(_ organizers: KitchenOrganizers, recipeIDs: [String]) -> [Row] {
        isEmpty ? [] : sections(organizers, recipeIDs: recipeIDs).flatMap(\.rows).filter { $0.choice != nil }
    }
}
