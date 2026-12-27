import Foundation

/// The three ways a cook sorts recipes: tags, categories and tools.
public enum OrganizerKind: String, Codable, CaseIterable, Equatable, Hashable, Sendable {
    case tag
    case category
    case tool

    /// The section heading, and in lowercase the field the API takes this kind's names in.
    public var pluralTitle: String {
        switch self {
        case .tag: "Tags"
        case .category: "Categories"
        case .tool: "Tools"
        }
    }

    public var singular: String { rawValue }

    /// The Organize sheet's field: "Add a category".
    public var addTitle: String { "Add a \(singular)" }

    /// What the web's Organize page suggests in an empty field.
    public var examples: String {
        switch self {
        case .tag: "weeknight, vegetarian, spicy"
        case .category: "dinner, soup, dessert"
        case .tool: "Dutch oven, stand mixer"
        }
    }
}

/// The server's naming rules, so the app knows offline which names are the same one.
public enum OrganizerName {
    public static let maximumLength = 60

    /// A name as the server stores it: trimmed, with runs of spaces made one. Nil when it is empty or too long.
    public static func normalized(_ name: String) -> String? {
        let collapsed = name
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return collapsed.isEmpty || collapsed.utf16.count > maximumLength ? nil : collapsed
    }

    /// Lowercase letters and digits from any script joined by dashes, with accents dropped from Latin letters, so
    /// "Quick", "quick" and "quick!" are one name. A name with no letters or digits is spelled by its code points.
    /// The same rule as `organizerSlug` in spoonjoy-v2's app/domains/kitchen/model/organizer.ts.
    public static func slug(_ name: String) -> String {
        let slug = name
            .decomposedStringWithCompatibilityMapping
            .replacingOccurrences(of: "(\\p{Script=Latin})\\p{M}+", with: "$1", options: .regularExpression)
            .precomposedStringWithCanonicalMapping
            .lowercased()
            .replacingOccurrences(of: "[^\\p{L}\\p{N}\\p{M}]+", with: "-", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        if slug.range(of: "[\\p{L}\\p{N}]", options: .regularExpression) != nil {
            return slug
        }
        let codePoints = name.replacingOccurrences(of: "\\s+", with: "", options: .regularExpression)
            .unicodeScalars
            .map { String($0.value, radix: 16) }
        return "u\(codePoints.joined(separator: "-"))"
    }
}

/// One tag, category or tool of the cook's.
public struct Organizer: Codable, Equatable, Hashable, Identifiable, Sendable {
    /// Names a tag, category or tool whether or not the server has given it an id yet.
    public struct Key: Codable, Equatable, Hashable, Sendable {
        public let kind: OrganizerKind
        public let slug: String

        public init(kind: OrganizerKind, slug: String) {
            self.kind = kind
            self.slug = slug
        }
    }

    public let id: String
    public let kind: OrganizerKind
    public let name: String
    public let slug: String

    public var key: Key { Key(kind: kind, slug: slug) }

    /// True for one made on this device that the server hasn't seen.
    public var isLocal: Bool { id.hasPrefix(Self.localIDPrefix) }

    static let localIDPrefix = "organizer_local_"

    public init(id: String, kind: OrganizerKind, name: String, slug: String) {
        self.id = id
        self.kind = kind
        self.name = name
        self.slug = slug
    }

    /// One the cook just typed. Nil when the server would not take the name.
    public init?(typed name: String, kind: OrganizerKind) {
        guard let normalized = OrganizerName.normalized(name) else {
            return nil
        }
        let slug = OrganizerName.slug(normalized)
        self.init(id: "\(Self.localIDPrefix)\(kind.rawValue)_\(slug)", kind: kind, name: normalized, slug: slug)
    }

    static func areInOrder(_ left: Organizer, _ right: Organizer) -> Bool {
        left.name.localizedStandardCompare(right.name) == .orderedAscending
    }
}

/// What the cook changed on one recipe. Kept as adds and removes, not as the finished list, so a rename or another
/// change made elsewhere before this is sent stands.
public struct RecipeOrganizerChange: Codable, Equatable, Sendable {
    public let added: [Organizer]
    public let removed: [Organizer]

    public init(added: [Organizer], removed: [Organizer]) {
        self.added = added
        self.removed = removed
    }

    public var isEmpty: Bool { added.isEmpty && removed.isEmpty }
}

/// The cook's tags, categories and tools, and which of their recipes carry them: `GET /api/v1/organizers`.
public struct KitchenOrganizers: Codable, Equatable, Sendable {
    /// What one recipe carries. The server leaves out a recipe that carries none.
    public struct Assignment: Codable, Equatable, Sendable {
        public let recipeID: String
        public let version: String
        public let organizerIDs: [String]

        private enum CodingKeys: String, CodingKey {
            case recipeID = "recipeId"
            case version
            case organizerIDs = "organizerIds"
        }

        public init(recipeID: String, version: String, organizerIDs: [String]) {
            self.recipeID = recipeID
            self.version = version
            self.organizerIDs = organizerIDs
        }
    }

    /// The version a recipe that carries nothing has.
    public static let emptyRecipeVersion = "none"

    /// Names this answer, so the next read can ask whether anything changed. Empty once the copy has a change of its own.
    public let version: String
    public let organizers: [Organizer]
    public let recipes: [Assignment]

    public init(version: String, organizers: [Organizer], recipes: [Assignment]) {
        self.version = version
        self.organizers = organizers
        self.recipes = recipes
    }

    private struct AnsweredOrganizer: Decodable {
        let id: String
        let kind: String
        let name: String
        let slug: String
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decode(String.self, forKey: .version)
        recipes = try container.decode([Assignment].self, forKey: .recipes)
        // A kind this build doesn't know is left out rather than failing the whole answer.
        organizers = try container.decode([AnsweredOrganizer].self, forKey: .organizers).compactMap { answered in
            OrganizerKind(rawValue: answered.kind).map { Organizer(id: answered.id, kind: $0, name: answered.name, slug: answered.slug) }
        }
    }

    public func organizers(of kind: OrganizerKind) -> [Organizer] {
        organizers.filter { $0.kind == kind }.sorted(by: Organizer.areInOrder)
    }

    /// What a recipe carries: tags, then categories, then tools, each in name order.
    public func organizers(on recipeID: String) -> [Organizer] {
        let ids = Set(recipes.first { $0.recipeID == recipeID }?.organizerIDs ?? [])
        return OrganizerKind.allCases.flatMap { kind in organizers(of: kind).filter { ids.contains($0.id) } }
    }

    /// The recipe page's line: "weeknight · Soup · Dutch oven". Nil when the recipe carries none.
    public func line(on recipeID: String) -> String? {
        let names = organizers(on: recipeID).map(\.name)
        return names.isEmpty ? nil : names.joined(separator: " · ")
    }

    /// What VoiceOver reads for the line: "Tags: weeknight. Categories: Soup."
    public func spokenLine(on recipeID: String) -> String {
        let carried = organizers(on: recipeID)
        return OrganizerKind.allCases.compactMap { kind in
            let names = carried.filter { $0.kind == kind }.map(\.name)
            return names.isEmpty ? nil : "\(kind.pluralTitle): \(names.joined(separator: ", "))."
        }.joined(separator: " ")
    }

    func applying(_ change: RecipeOrganizerChange, to recipeID: String) -> KitchenOrganizers {
        var organizers = organizers
        let current = recipes.first { $0.recipeID == recipeID }
        var ids = current?.organizerIDs ?? []

        let removed = Set(change.removed.compactMap { Self.match($0, in: organizers)?.id })
        ids.removeAll { removed.contains($0) }
        for added in change.added {
            let organizer = Self.match(added, in: organizers) ?? added
            if !organizers.contains(where: { $0.id == organizer.id }) {
                organizers.append(organizer)
            }
            if !ids.contains(organizer.id) {
                ids.append(organizer.id)
            }
        }
        var recipes = recipes.filter { $0.recipeID != recipeID }
        if !ids.isEmpty {
            recipes.append(Assignment(recipeID: recipeID, version: current?.version ?? Self.emptyRecipeVersion, organizerIDs: ids))
        }
        return KitchenOrganizers(version: "", organizers: organizers, recipes: recipes)
    }

    /// The same organizer as this copy has it: by id, so a renamed one is still itself, and otherwise by name.
    private static func match(_ organizer: Organizer, in organizers: [Organizer]) -> Organizer? {
        organizers.first { $0.id == organizer.id } ?? organizers.first { $0.key == organizer.key }
    }

    /// The request that makes `change` on top of this copy, which must be the server's own. Nil when the recipe already
    /// carries just that.
    ///
    /// The API takes each kind's whole list, by name. Only the kinds that change are sent. The key names the version the
    /// request was built from: a retry after a lost answer finds the change made and sends nothing, and one built from
    /// another version is another request to the server.
    func request(making change: RecipeOrganizerChange, on recipeID: String, clientMutationID: String) throws -> APIRequestBuilder? {
        let before = organizers(on: recipeID)
        let after = applying(change, to: recipeID).organizers(on: recipeID)
        let changedKinds = OrganizerKind.allCases.filter { kind in
            Set(before.filter { $0.kind == kind }.map(\.id)) != Set(after.filter { $0.kind == kind }.map(\.id))
        }
        guard !changedKinds.isEmpty else {
            return nil
        }
        var body: [String: Any] = [
            "clientMutationId": "\(clientMutationID)-\(version)",
            "baseVersion": recipes.first { $0.recipeID == recipeID }?.version ?? Self.emptyRecipeVersion,
        ]
        for kind in changedKinds {
            body[kind.pluralTitle.lowercased()] = after.filter { $0.kind == kind }.map(\.name)
        }
        return try APIRequestSupport.privateJSON(method: .put, pathComponents: ["api", "v1", "recipes", recipeID, "organizers"], body: body)
    }

    /// Reads the cook's organizers. With `knownVersion`, the server answers only that nothing changed when that is so.
    public static func readRequest(knownVersion: String? = nil) -> APIRequestBuilder {
        let known = knownVersion.flatMap { $0.isEmpty ? nil : $0 }
        return APIRequestSupport.privateRead(
            pathComponents: ["api", "v1", "organizers"],
            queryItems: known.map { [URLQueryItem(name: "version", value: $0)] } ?? []
        )
    }
}

/// The answer to `KitchenOrganizers.readRequest`.
public enum KitchenOrganizersAnswer: Decodable, Equatable, Sendable {
    case unchanged
    case changed(KitchenOrganizers)

    private enum CodingKeys: String, CodingKey {
        case changed
    }

    public init(from decoder: Decoder) throws {
        let changed = try decoder.container(keyedBy: CodingKeys.self).decode(Bool.self, forKey: .changed)
        self = changed ? .changed(try KitchenOrganizers(from: decoder)) : .unchanged
    }
}

// MARK: - The saved copy

extension KitchenOrganizers {
    static let cachedResourceID = "me"

    static func cached(in records: [NativeSyncCachedRecord]) -> KitchenOrganizers? {
        records.first { $0.kind == .organizers }.flatMap { try? $0.payload.decoded(KitchenOrganizers.self) }
    }

    func cachedRecord() throws -> NativeSyncCachedRecord {
        NativeSyncCachedRecord(kind: .organizers, resourceID: Self.cachedResourceID, payload: try JSONValue.encoded(self), serverRevision: nil)
    }

    /// This copy with the changes waiting to be sent, as the cook sees it.
    func applying(_ mutations: [NativeQueuedMutation]) -> KitchenOrganizers {
        mutations.reduce(self) { copy, mutation in
            guard let recipeID = mutation.recipeID, let change = mutation.organizerChange else {
                return copy
            }
            return copy.applying(change, to: recipeID)
        }
    }
}
