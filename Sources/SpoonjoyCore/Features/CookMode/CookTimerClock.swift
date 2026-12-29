import Foundation

/// The end date and pause state of each running step timer, keyed by AlarmKit alarm id.
///
/// `CookStepTimerRegistry` only knows which step owns which alarm. The Live Activity also needs when each timer ends
/// and how long it was, and a paused alarm's countdown no longer has an end date, so the app records them here.
public struct CookTimerClock: Codable, Equatable, Sendable {
    public struct Record: Codable, Equatable, Sendable {
        public let duration: TimeInterval
        public let endsAt: Date
        public let pausedRemaining: TimeInterval?

        public init(duration: TimeInterval, endsAt: Date, pausedRemaining: TimeInterval?) {
            self.duration = duration
            self.endsAt = endsAt
            self.pausedRemaining = pausedRemaining
        }
    }

    /// The cook a timer was started in. Starting a timer is cooking (`CookingNowBoard.timedCooks`), so this outlasts
    /// the timer's record when the timer ran to its end.
    public struct CookStart: Codable, Equatable, Sendable {
        public let owner: String
        public let recipeID: String
        /// The `startedAt` of the cook's progress, so a timer never counts towards the recipe's next cook.
        public let cook: String
        public let at: Date
        /// When the timer ran to its end; nil while it runs.
        public fileprivate(set) var rangAt: Date?

        public init(owner: String, recipeID: String, cook: String, at: Date, rangAt: Date? = nil) {
            self.owner = owner
            self.recipeID = recipeID
            self.cook = cook
            self.at = at
            self.rangAt = rangAt
        }
    }

    public private(set) var records: [String: Record]
    /// The cook each timer was started in, by alarm id, for timers that run and those that ran to their end.
    public private(set) var cookStarts: [String: CookStart]

    /// How far before its recorded end a timer may leave and still have run out: the end is recorded just after the
    /// alarm is set, so the alarm goes off a moment earlier.
    static let endAllowance: TimeInterval = 2

    public init(records: [String: Record] = [:], cookStarts: [String: CookStart] = [:]) {
        self.records = records
        self.cookStarts = cookStarts
    }

    private enum CodingKeys: String, CodingKey {
        case records, cookStarts
    }

    /// A clock saved before timers remembered their cook has no `cookStarts`; its timers run on.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        records = try container.decode([String: Record].self, forKey: .records)
        cookStarts = try container.decodeIfPresent([String: CookStart].self, forKey: .cookStarts) ?? [:]
    }

    /// Records a new alarm's end, and the cook it was started in. A cook whose timer ran out long enough ago to have
    /// left the kitchen's list is forgotten here.
    public mutating func start(alarmID: UUID, duration: TimeInterval, now: Date, startedIn cook: CookStart? = nil) {
        records[alarmID.uuidString] = Record(duration: duration, endsAt: now.addingTimeInterval(duration), pausedRemaining: nil)
        cookStarts = cookStarts.filter { records[$0.key] != nil || now.timeIntervalSince($0.value.at) < CookingNowBoard.staleInterval }
        cookStarts[alarmID.uuidString] = cook
    }

    /// Drops a timer that is gone. One that ran to its end leaves its cook started; one cancelled before that, or while
    /// paused, was a change of mind, so its start no longer counts.
    public mutating func end(alarmID: UUID, now: Date) {
        guard let record = records.removeValue(forKey: alarmID.uuidString) else {
            return
        }
        if record.pausedRemaining != nil || record.endsAt > now.addingTimeInterval(Self.endAllowance) {
            cookStarts[alarmID.uuidString] = nil
        } else {
            cookStarts[alarmID.uuidString]?.rangAt = record.endsAt
        }
    }

    public mutating func pause(alarmID: UUID, now: Date) {
        guard let record = records[alarmID.uuidString], record.pausedRemaining == nil else {
            return
        }
        let remaining = max(0, record.endsAt.timeIntervalSince(now))
        records[alarmID.uuidString] = Record(duration: record.duration, endsAt: record.endsAt, pausedRemaining: remaining)
    }

    public mutating func resume(alarmID: UUID, now: Date) {
        guard let record = records[alarmID.uuidString], let remaining = record.pausedRemaining else {
            return
        }
        records[alarmID.uuidString] = Record(duration: record.duration, endsAt: now.addingTimeInterval(remaining), pausedRemaining: nil)
    }

    /// When a timer rings, or rang. A paused one would ring its remaining time after `now`.
    func ringsAt(alarmID: String, now: Date) -> Date? {
        guard let record = records[alarmID] else {
            return cookStarts[alarmID]?.rangAt
        }
        return record.pausedRemaining.map(now.addingTimeInterval) ?? record.endsAt
    }

    /// The timers still running at `now`: paused ones, and those that have not reached their end. An in-app timer (the
    /// Mac's) has no system alarm list to follow, so after a relaunch this is what is still running.
    public func liveAlarmIDs(at now: Date) -> Set<UUID> {
        Set(records.compactMap { key, record in
            record.pausedRemaining != nil || record.endsAt > now ? UUID(uuidString: key) : nil
        })
    }

    /// `owner` logged a cook of the recipe, or ended it on another device, so the cook their timers were started in is over. Timers still running go on
    /// counting down, and one started after this counts again.
    public mutating func cookLogged(recipeID: String, owner: String) {
        cookStarts = cookStarts.filter { $0.value.recipeID != recipeID || $0.value.owner != owner }
    }

    /// `from`'s timers became `to`'s (`CookStepTimerRegistry.takeOver`), so the cooks they were started in did too. One the
    /// registry stopped instead, because `to` already timed that step, is dropped as `end(alarmID:now:)` does.
    public mutating func takeOver(from: String, to: String, runningAlarmIDs: Set<UUID>, now: Date) {
        for (id, start) in cookStarts where start.owner == from {
            cookStarts[id] = CookStart(owner: to, recipeID: start.recipeID, cook: start.cook, at: start.at, rangAt: start.rangAt)
            if let alarmID = UUID(uuidString: id), !runningAlarmIDs.contains(alarmID) {
                end(alarmID: alarmID, now: now)
            }
        }
    }

    /// Drops the timers whose alarms the system no longer has, each as `end(alarmID:now:)` does.
    public mutating func retain(activeAlarmIDs: Set<UUID>, now: Date) {
        for alarmID in records.keys.compactMap(UUID.init(uuidString:)) where !activeAlarmIDs.contains(alarmID) {
            end(alarmID: alarmID, now: now)
        }
    }

    /// `owner`'s timers running for one recipe's steps; with no owner, none. Another account's timers, and those no
    /// account owns, are left out, and so is a step whose alarm has no record, because without an end date there is
    /// nothing honest to count down.
    public func board(recipe: Recipe, alarmIDsByStep: [String: UUID], owner: String?) -> CookTimerBoard {
        guard let owner else {
            return CookTimerBoard(timers: [])
        }
        let entries = recipe.steps.enumerated().compactMap { index, step -> CookTimerEntry? in
            let key = CookStepTimerRegistry.stepKey(owner: owner, recipeID: recipe.id, stepID: step.id)
            guard let alarmID = alarmIDsByStep[key], let record = records[alarmID.uuidString] else {
                return nil
            }
            return CookTimerEntry(
                id: key,
                stepNumber: index + 1,
                label: step.stepTitle ?? "Step \(index + 1)",
                endsAt: record.endsAt,
                isPaused: record.pausedRemaining != nil,
                duration: record.duration,
                pausedRemaining: record.pausedRemaining
            )
        }
        return CookTimerBoard(timers: entries)
    }
}
