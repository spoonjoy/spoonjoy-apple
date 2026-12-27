import Foundation

/// A calendar day with no time zone, the way the meal plan names days ("2026-06-02"). Good for the years 1 to 9999.
///
/// Today is the day it is where the cook is standing: `MealPlanDay(Date(), in: .current)`. The plan's own `timeZone` is
/// not used for that, because the server never sets it to the cook's.
public struct MealPlanDay: Hashable, Comparable, Codable, Sendable {
    /// Days since 1 January 1970.
    public let number: Int

    public init(number: Int) {
        self.number = number
    }

    /// Reads "YYYY-MM-DD". Nil for anything else, a day that doesn't exist included.
    public init?(_ text: String) {
        let parts = text.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.map(\.count) == [4, 2, 2],
              text.allSatisfy({ $0 == "-" || ("0"..."9").contains($0) }) else {
            return nil
        }
        let numbers = parts.compactMap { Int($0) }
        self.init(year: numbers[0], month: numbers[1], day: numbers[2])
        guard self.text == text else {
            return nil
        }
    }

    /// The day it is at `date` in `timeZone`.
    public init(_ date: Date, in timeZone: TimeZone) {
        let seconds = date.timeIntervalSince1970 + Double(timeZone.secondsFromGMT(for: date))
        self.init(number: Int((seconds / 86_400).rounded(.down)))
    }

    /// Today where the cook is.
    public static var current: MealPlanDay {
        MealPlanDay(.now, in: .current)
    }

    // Days are counted in years that start in March, so a leap day comes last and every month keeps its place.
    private init(year: Int, month: Int, day: Int) {
        let shiftedYear = month <= 2 ? year - 1 : year
        let era = shiftedYear / 400
        let yearOfEra = shiftedYear - era * 400
        let dayOfYear = (153 * ((month + 9) % 12) + 2) / 5 + day - 1
        number = era * 146_097 + yearOfEra * 365 + yearOfEra / 4 - yearOfEra / 100 + dayOfYear - 719_468
    }

    /// The day as the API writes it, "YYYY-MM-DD".
    public var text: String {
        let shifted = number + 719_468
        let era = shifted / 146_097
        let dayOfEra = shifted - era * 146_097
        let yearOfEra = (dayOfEra - dayOfEra / 1_460 + dayOfEra / 36_524 - dayOfEra / 146_096) / 365
        let dayOfYear = dayOfEra - (365 * yearOfEra + yearOfEra / 4 - yearOfEra / 100)
        let shiftedMonth = (5 * dayOfYear + 2) / 153
        let day = dayOfYear - (153 * shiftedMonth + 2) / 5 + 1
        let month = shiftedMonth < 10 ? shiftedMonth + 3 : shiftedMonth - 9
        let year = yearOfEra + era * 400 + (month <= 2 ? 1 : 0)
        return "\(Self.padded(year, to: 4))-\(Self.padded(month, to: 2))-\(Self.padded(day, to: 2))"
    }

    /// 0 for Sunday to 6 for Saturday, as the plan counts them.
    public var weekday: Int {
        ((number + 4) % 7 + 7) % 7
    }

    public func adding(days: Int) -> MealPlanDay {
        MealPlanDay(number: number + days)
    }

    /// The seven days of the week that holds this day, for weeks that start on `firstDayOfWeek` (0 is Sunday).
    public func week(startingOn firstDayOfWeek: Int) -> MealPlanDays {
        let start = adding(days: -((weekday - firstDayOfWeek + 7) % 7))
        return MealPlanDays(from: start, to: start.adding(days: 6))
    }

    public static func < (left: MealPlanDay, right: MealPlanDay) -> Bool {
        left.number < right.number
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        guard let day = MealPlanDay(try container.decode(String.self)) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Expected a day as YYYY-MM-DD.")
        }
        self = day
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(text)
    }

    private static func padded(_ value: Int, to length: Int) -> String {
        let digits = String(value)
        return String(repeating: "0", count: max(length - digits.count, 0)) + digits
    }
}

/// The days from one to another, both included. `to` is never before `from`.
public struct MealPlanDays: Hashable, Codable, Sendable {
    public let from: MealPlanDay
    public let to: MealPlanDay

    public init(from: MealPlanDay, to: MealPlanDay) {
        self.from = from
        self.to = max(from, to)
    }

    public var count: Int {
        to.number - from.number + 1
    }

    public var days: [MealPlanDay] {
        (from.number...to.number).map(MealPlanDay.init(number:))
    }

    public func contains(_ day: MealPlanDay) -> Bool {
        from <= day && day <= to
    }

    /// These days in pieces of at most `length` days, for a request that takes no more.
    func pieces(of length: Int) -> [MealPlanDays] {
        stride(from: from.number, through: to.number, by: length).map { start in
            MealPlanDays(from: MealPlanDay(number: start), to: min(MealPlanDay(number: start + length - 1), to))
        }
    }
}

/// The meals of a day, in the order the plan lists them.
public enum MealType: String, Codable, CaseIterable, Comparable, Sendable {
    case breakfast
    case lunch
    case dinner
    case side
    case snack
    case drink
    case dessert

    private var order: Int {
        Self.allCases.firstIndex(of: self)!
    }

    public static func < (left: MealType, right: MealType) -> Bool {
        left.order < right.order
    }
}

/// The recipe a planned meal cooks.
public struct MealPlanRecipe: Codable, Equatable, Sendable {
    public enum State: String, Codable, Sendable {
        case available
        case deleted
        /// Its cook no longer shares it.
        case unavailable
    }

    /// Nil once the recipe went with its cook's account.
    public let id: String?
    /// The recipe's title now, or the one it was planned with once it is gone.
    public let title: String
    public let coverImageURL: URL?
    public let state: State

    private enum CodingKeys: String, CodingKey {
        case id
        case title
        case coverImageURL = "coverImageUrl"
        case state
    }

    public init(id: String?, title: String, coverImageURL: URL? = nil, state: State = .available) {
        self.id = id
        self.title = title
        self.coverImageURL = coverImageURL
        self.state = state
    }
}

/// One planned meal: a recipe at a scale, or a note such as "Eating out".
public struct MealPlanEntry: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case recipe
        case note
    }

    public private(set) var id: String
    public private(set) var date: MealPlanDay
    public private(set) var mealType: MealType
    /// Its place among that day's meals of the same type.
    public private(set) var position: Int
    public let kind: Kind
    public let recipe: MealPlanRecipe?
    public let title: String
    public let note: String
    public let scaleFactor: Double
    /// True once the server has put this meal's ingredients on the shopping list.
    public private(set) var onShoppingList: Bool

    public init(
        id: String,
        date: MealPlanDay,
        mealType: MealType,
        position: Int,
        kind: Kind,
        recipe: MealPlanRecipe? = nil,
        title: String = "",
        note: String = "",
        scaleFactor: Double = 1,
        onShoppingList: Bool = false
    ) {
        self.id = id
        self.date = date
        self.mealType = mealType
        self.position = position
        self.kind = kind
        self.recipe = recipe
        self.title = title
        self.note = note
        self.scaleFactor = scaleFactor
        self.onShoppingList = onShoppingList
    }

    /// Whether its ingredients can still go on the shopping list.
    public var canGoOnShoppingList: Bool {
        recipe?.state == .available && !onShoppingList
    }

    /// Whether this plans the same thing as `other`, on whatever day. Nothing but a meal's day and type ever changes.
    func hasSameContents(as other: MealPlanEntry) -> Bool {
        recipe?.id == other.recipe?.id && title == other.title && note == other.note && scaleFactor == other.scaleFactor
    }

    func moved(to date: MealPlanDay, _ mealType: MealType, position: Int) -> MealPlanEntry {
        var copy = self
        copy.date = date
        copy.mealType = mealType
        copy.position = position
        return copy
    }

    func listed() -> MealPlanEntry {
        var copy = self
        copy.onShoppingList = true
        return copy
    }
}

/// This device's copy of the cook's meal plan: the days it has read, their meals, and where to ask for changes from.
public struct MealPlan: Codable, Equatable, Sendable {
    /// 0 for Sunday to 6 for Saturday.
    public private(set) var firstDayOfWeek: Int
    /// The days this copy has read, in order, none touching the next. A day outside them may have meals nobody read.
    public private(set) var loadedDays: [MealPlanDays]
    public private(set) var entries: [MealPlanEntry]
    /// Where the next sync asks for changes from. It comes from the first read and moves only by syncing: a later read
    /// of more days brings a newer cursor, and taking it would skip changes to the days already here.
    public private(set) var cursor: MealPlanCursor?

    /// What the server calls the meals planned on this device, by the id each had here until then, for a page that was
    /// already open and a change it makes. Kept until the server says the meal is gone, also when it leaves this copy
    /// for a day nobody has read.
    private(set) var serverIDs: [String: String] = [:]
    /// What the server has said was changed since a change was sent that has no answer yet. Nil when all are answered.
    private(set) var whileUnanswered: ChangesWhileUnanswered?

    /// Tells a meal the server just made from ones that were there before, so the copy of an add whose answer was lost
    /// can be found among meals that look the same.
    struct ChangesWhileUnanswered: Codable, Equatable, Sendable {
        /// The meals this copy had before.
        let before: Set<String>
        /// The meals the server says have changed since.
        let changed: Set<String>

        func isNew(_ id: String) -> Bool {
            changed.contains(id) && !before.contains(id)
        }
    }

    /// Before anything was read. A meal planned offline still has somewhere to be.
    public static let unread = MealPlan(firstDayOfWeek: 1, loadedDays: [], entries: [], cursor: nil)

    init(firstDayOfWeek: Int, loadedDays: [MealPlanDays], entries: [MealPlanEntry], cursor: MealPlanCursor?) {
        self.firstDayOfWeek = firstDayOfWeek
        self.loadedDays = loadedDays
        self.entries = entries
        self.cursor = cursor
    }

    public func isLoaded(_ days: MealPlanDays) -> Bool {
        missingDays(in: days).isEmpty
    }

    /// The day's meals, in the order they are eaten.
    public func entries(on day: MealPlanDay) -> [MealPlanEntry] {
        entries.filter { $0.date == day }.sorted {
            ($0.mealType, $0.position, $0.id) < ($1.mealType, $1.position, $1.id)
        }
    }

    public func entry(id: String) -> MealPlanEntry? {
        entries.first { $0.id == id }
    }

    /// The days of a week still worth shopping for: today to its last day. Nil for a week that is over.
    public static func shoppingDays(of week: MealPlanDays, today: MealPlanDay) -> MealPlanDays? {
        guard today <= week.to else {
            return nil
        }
        return MealPlanDays(from: max(today, week.from), to: week.to)
    }

    /// The meals among `days` whose ingredients aren't on the shopping list yet.
    public func entriesToShopFor(in days: MealPlanDays) -> [MealPlanEntry] {
        entries.filter { days.contains($0.date) && $0.canGoOnShoppingList }
    }

    /// The parts of `days` this copy hasn't read.
    func missingDays(in days: MealPlanDays) -> [MealPlanDays] {
        var missing: [MealPlanDays] = []
        var next = days.from
        for loaded in loadedDays where loaded.to >= next && loaded.from <= days.to {
            if loaded.from > next {
                missing.append(MealPlanDays(from: next, to: loaded.from.adding(days: -1)))
            }
            next = loaded.to.adding(days: 1)
        }
        if next <= days.to {
            missing.append(MealPlanDays(from: next, to: days.to))
        }
        return missing
    }

    /// This copy with `days` as the server just answered them. The cursor stays the one this copy already has.
    func reading(_ days: MealPlanDays, from data: MealPlanReadData) -> MealPlan {
        let readIDs = Set(data.entries.map(\.id))
        var copy = self
        copy.firstDayOfWeek = data.firstDayOfWeek
        copy.loadedDays = Self.joined(loadedDays + [days])
        copy.entries = entries.filter { !days.contains($0.date) && !readIDs.contains($0.id) } + data.entries
        copy.cursor = cursor ?? data.syncCursor
        return copy
    }

    /// This copy while a change has no answer: to be synced from `cursor` again next time, or read afresh when it is
    /// nil, and knowing that `changed` came since `saved` was read.
    func unanswered(since saved: MealPlan?, from cursor: MealPlanCursor?, changed: Set<String>) -> MealPlan {
        var copy = self
        copy.cursor = cursor
        copy.whileUnanswered = ChangesWhileUnanswered(
            before: saved?.whileUnanswered?.before ?? Set((saved?.entries ?? []).map(\.id)),
            changed: changed
        )
        return copy
    }

    func answered() -> MealPlan {
        var copy = self
        copy.whileUnanswered = nil
        return copy
    }

    /// Nothing read, but still knowing what the server calls the meals planned here.
    func forgettingDays() -> MealPlan {
        var copy = MealPlan.unread
        copy.serverIDs = serverIDs
        return copy
    }

    /// This copy knowing which meal the server calls `serverID`.
    func naming(_ localID: String, _ serverID: String) -> MealPlan {
        var copy = self
        copy.serverIDs[localID] = serverID
        return copy
    }

    /// This copy with one page of changes. A meal that went to a day this copy hasn't read leaves it: that day would
    /// otherwise look read, with only that meal on it.
    func applying(_ page: MealPlanSyncData) -> MealPlan {
        var copy = self
        for change in page.changes {
            copy.entries.removeAll { $0.id == change.id }
            if change.entry == nil {
                copy.serverIDs = copy.serverIDs.filter { $0.value != change.id }
            }
            if let entry = change.entry, loadedDays.contains(where: { $0.contains(entry.date) }) {
                copy.entries.append(entry)
            }
        }
        copy.cursor = page.nextCursor
        return copy
    }

    func adding(_ entry: MealPlanEntry) -> MealPlan {
        var copy = self
        copy.entries.removeAll { $0.id == entry.id }
        copy.entries.append(entry)
        return copy
    }

    /// The place after the day's last meal of this type.
    func nextPosition(on date: MealPlanDay, _ mealType: MealType) -> Int {
        (entries.filter { $0.date == date && $0.mealType == mealType }.map(\.position).max() ?? -1) + 1
    }

    /// A meal sent to another day or type goes last there, as on the server; one that stays where it is doesn't change.
    func moving(id: String, to date: MealPlanDay, _ mealType: MealType) -> MealPlan {
        replacingEntries { entry in
            guard entry.id == id, (entry.date, entry.mealType) != (date, mealType) else {
                return entry
            }
            return entry.moved(to: date, mealType, position: nextPosition(on: date, mealType))
        }
    }

    /// This copy without the server's copy of `meal`, whose add has no answer yet: the same meal, wherever another
    /// device may have moved it, among those `whileUnanswered` says are new. One still in its place goes first.
    func hidingServerCopy(of meal: MealPlanEntry) -> MealPlan {
        let named = Set(serverIDs.values)
        let copies = entries.filter { entry in
            whileUnanswered?.isNew(entry.id) == true && !named.contains(entry.id) && entry.hasSameContents(as: meal)
        }
        let copy = copies.first { ($0.date, $0.mealType) == (meal.date, meal.mealType) } ?? copies.first
        return copy.map { removing(id: $0.id) } ?? self
    }

    func removing(id: String) -> MealPlan {
        replacingEntries { $0.id == id ? nil : $0 }
    }

    /// The server put these days' recipes on the shopping list.
    func listing(_ days: MealPlanDays) -> MealPlan {
        replacingEntries { days.contains($0.date) && $0.canGoOnShoppingList ? $0.listed() : $0 }
    }

    private func replacingEntries(_ change: (MealPlanEntry) -> MealPlanEntry?) -> MealPlan {
        var copy = self
        copy.entries = entries.compactMap(change)
        return copy
    }

    /// `days` in order, with the ones that overlap or touch made one.
    private static func joined(_ days: [MealPlanDays]) -> [MealPlanDays] {
        days.sorted { $0.from < $1.from }.reduce(into: []) { joined, next in
            if let last = joined.last, next.from <= last.to.adding(days: 1) {
                joined[joined.count - 1] = MealPlanDays(from: last.from, to: max(last.to, next.to))
            } else {
                joined.append(next)
            }
        }
    }
}
