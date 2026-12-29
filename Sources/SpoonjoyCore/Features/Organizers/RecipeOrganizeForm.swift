import Foundation

/// The Organize sheet: what one recipe is filed under, picked from what the cook already uses or typed.
public struct RecipeOrganizeForm: Equatable, Sendable {
    public let recipeID: String
    private let original: [Organizer]
    /// Every row of the sheet. What the recipe had when the sheet opened comes first, so it is seen at once; checking a
    /// row doesn't move it.
    public private(set) var choices: [OrganizerKind: [Organizer]]
    public private(set) var chosen: Set<Organizer.Key>
    /// What is typed in each kind's field.
    public var typed: [OrganizerKind: String] = [:]
    /// Why the sheet is still open after Save.
    public private(set) var saveFailure: SaveFailure?

    /// The change couldn't be saved on this device. Anything the server turns down is told on the recipe instead.
    public struct SaveFailure: Equatable, Sendable {
        public let title: String
        public let message: String
    }

    public init(recipeID: String, organizers: KitchenOrganizers) {
        self.recipeID = recipeID
        original = organizers.organizers(on: recipeID)
        let carried = Set(original.map(\.key))
        chosen = carried
        choices = Dictionary(uniqueKeysWithValues: OrganizerKind.allCases.map { kind in
            let all = organizers.organizers(of: kind)
            return (kind, all.filter { carried.contains($0.key) } + all.filter { !carried.contains($0.key) })
        })
    }

    public mutating func saveFailed(recipeTitle: String) {
        saveFailure = SaveFailure(title: "Couldn't organize \(recipeTitle)", message: "Your choices are still here. Try again in a moment.")
    }

    public mutating func saveStarted() {
        saveFailure = nil
    }

    public func isChosen(_ organizer: Organizer) -> Bool {
        chosen.contains(organizer.key)
    }

    public mutating func toggle(_ organizer: Organizer) {
        if chosen.remove(organizer.key) == nil {
            chosen.insert(organizer.key)
        }
    }

    /// Files the recipe under what is typed for `kind`: the one the cook already has by that name, or a new one.
    /// Several names can be typed at once with commas between them. A name that is too long stays in the field.
    public mutating func addTyped(_ kind: OrganizerKind) {
        var kept: [String] = []
        for part in (typed[kind] ?? "").split(separator: ",").map(String.init) {
            guard let organizer = Organizer(typed: part, kind: kind) else {
                if !part.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    kept.append(part)
                }
                continue
            }
            if choices[kind]?.contains(where: { $0.key == organizer.key }) == false {
                choices[kind]?.insert(organizer, at: 0)
            }
            chosen.insert(organizer.key)
        }
        typed[kind] = kept.joined(separator: ",")
    }

    /// Why what is typed for `kind` can't be added, or nil.
    public func problem(_ kind: OrganizerKind) -> String? {
        let isTooLong = typed[kind]?.split(separator: ",").contains { part in
            !part.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && OrganizerName.normalized(String(part)) == nil
        }
        if isTooLong == true {
            return "Use \(OrganizerName.maximumLength) characters or fewer."
        }
        let isOverfull = choices[kind].map { $0.filter(isChosen).count > Self.maximumPerKind } == true
        return isOverfull ? "A recipe can have \(Self.maximumPerKind) \(kind.pluralTitle.lowercased()) at most." : nil
    }

    /// The most of one kind the server takes on a recipe.
    static let maximumPerKind = 50

    /// What Save sends, with anything still typed added first. Nil while something typed can't be added.
    public func change() -> RecipeOrganizerChange? {
        var form = self
        for kind in OrganizerKind.allCases {
            form.addTyped(kind)
        }
        guard OrganizerKind.allCases.allSatisfy({ form.problem($0) == nil }) else {
            return nil
        }
        let before = Set(original.map(\.key))
        let picked = OrganizerKind.allCases.compactMap { form.choices[$0] }.joined().filter(form.isChosen)
        return RecipeOrganizerChange(
            added: picked.filter { !before.contains($0.key) },
            removed: original.filter { !form.isChosen($0) }
        )
    }

    /// True when closing the sheet would lose something.
    public var hasChanges: Bool {
        change().map { !$0.isEmpty } ?? true
    }
}
