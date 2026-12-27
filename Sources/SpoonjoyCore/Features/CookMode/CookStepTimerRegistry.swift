import Combine
import Foundation

/// What happened when cook mode, Siri or Shortcuts asked to start a step's timer.
public enum CookStepTimerStartOutcome: Equatable, Sendable {
    public static let alreadyRunningMessage = "A timer is already running for this step."

    /// A new system alarm now runs for the step.
    case started(UUID)
    /// The step already has a system alarm, so no second one was set.
    case alreadyRunning(UUID)
    /// Another request for the step is still setting its alarm, so this one was ignored.
    case alreadyStarting

    /// The sentence the app shows, or Siri speaks, for this outcome.
    public func message(startedMessage: String) -> String {
        switch self {
        case .started:
            return startedMessage
        case .alreadyRunning, .alreadyStarting:
            return Self.alreadyRunningMessage
        }
    }
}

/// Why a step timer could not be started for anyone.
public enum CookStepTimerOwnershipError: Error, Equatable, Sendable {
    /// No account is signed in, so no one could own the timer.
    case noTrustedOwner
}

/// Remembers the system alarm that runs for each cook step, so a step has at most one timer per account and that timer can
/// be cancelled. AlarmKit owns the countdown; this registry only keeps the alarm ID per step. Steps are keyed by the
/// account that started the timer, the recipe and the step (`stepKey(owner:recipeID:stepID:)`), because a timer keeps
/// running after the cook leaves cook mode, and after they sign out, and must be found again only by them.
///
/// A key saved before timers had owners (`recipe#step`) has no owner. Its alarm keeps ringing, but no account sees it,
/// stops it or is held back by it; it leaves when the system no longer has the alarm.
@MainActor
public final class CookStepTimerRegistry: ObservableObject {
    @Published public private(set) var alarmIDsByStep: [String: UUID]
    private var startingSteps: Set<String> = []
    private let persist: ([String: String]) -> Void

    /// - Parameters:
    ///   - persisted: The value last handed to `persist`, so timers survive an app relaunch.
    ///   - persist: Saves the step-to-alarm map whenever it changes.
    public init(persisted: [String: String] = [:], persist: @escaping ([String: String]) -> Void = { _ in }) {
        alarmIDsByStep = persisted.compactMapValues(UUID.init(uuidString:))
        self.persist = persist
    }

    nonisolated private static let ownedPrefix = "owned/"

    /// Each part percent-encoded to letters and digits, so no account, recipe or step can contain the separator or the
    /// unowned key's `#`, and no two different triples share a key.
    nonisolated private static func encoded(_ part: String) -> String {
        part.utf8.map { byte in
            (byte >= 0x30 && byte <= 0x39) || (byte >= 0x41 && byte <= 0x5A) || (byte >= 0x61 && byte <= 0x7A)
                ? String(UnicodeScalar(byte)) : String(format: "%%%02X", byte)
        }.joined()
    }

    /// The key of the timer `owner` runs for a recipe's step.
    nonisolated public static func stepKey(owner: String, recipeID: String, stepID: String) -> String {
        "\(ownedPrefix)\(encoded(owner))/\(encoded(recipeID))/\(encoded(stepID))"
    }

    /// The account that owns the timer under `key`, or nil for a key saved before timers had owners.
    nonisolated public static func owner(ofKey key: String) -> String? {
        let parts = key.split(separator: "/", omittingEmptySubsequences: false)
        guard key.hasPrefix(ownedPrefix), !key.contains("#"), parts.count == 4 else {
            return nil
        }
        return parts[1].removingPercentEncoding
    }

    /// The account whose timer the alarm is, or nil when no account owns it.
    public func owner(ofAlarm alarmID: UUID) -> String? {
        alarmIDsByStep.first { $0.value == alarmID }.flatMap { Self.owner(ofKey: $0.key) }
    }

    /// The bare step ids with a timer of `owner`'s running for one recipe, ready for `CookAutoTimerPolicy`. With no owner,
    /// none: an unowned timer is never anyone's.
    public func runningStepIDs(forRecipe recipeID: String, owner: String?) -> Set<String> {
        guard let owner else {
            return []
        }
        let prefix = Self.stepKey(owner: owner, recipeID: recipeID, stepID: "")
        return Set(alarmIDsByStep.keys.filter { $0.hasPrefix(prefix) }.compactMap { String($0.dropFirst(prefix.count)).removingPercentEncoding })
    }

    public func alarmID(forStep step: String) -> UUID? {
        alarmIDsByStep[step]
    }

    /// Starts the step's timer unless one already runs or is being set. `schedule` sets the system alarm and returns its ID.
    public func start(step: String, schedule: () async throws -> UUID) async throws -> CookStepTimerStartOutcome {
        if let running = alarmIDsByStep[step] {
            return .alreadyRunning(running)
        }
        guard startingSteps.insert(step).inserted else {
            return .alreadyStarting
        }
        defer { startingSteps.remove(step) }

        let alarmID = try await schedule()
        update { $0[step] = alarmID }
        return .started(alarmID)
    }

    /// Cancels the step's alarm. Returns false when the step has no timer. If the system refuses, the step keeps its alarm
    /// so the cook can try again, and the system's next alarm list clears it if the alarm had already ended.
    @discardableResult
    public func cancel(step: String, cancelAlarm: (UUID) throws -> Void) throws -> Bool {
        guard let alarmID = alarmIDsByStep[step] else {
            return false
        }
        try cancelAlarm(alarmID)
        forget(alarmID: alarmID)
        return true
    }

    /// Drops an alarm that ended outside cook mode, for example from the Live Activity.
    public func forget(alarmID: UUID) {
        update { map in
            map = map.filter { $0.value != alarmID }
        }
    }

    /// The cook of one recipe signed in: the timers they started before that are theirs under the account. A step the
    /// account already times keeps that timer.
    public func transfer(recipeID: String, from: String, to: String) {
        let steps = runningStepIDs(forRecipe: recipeID, owner: from)
        update { map in
            for step in steps {
                let key = Self.stepKey(owner: to, recipeID: recipeID, stepID: step)
                if map[key] == nil {
                    map[key] = map.removeValue(forKey: Self.stepKey(owner: from, recipeID: recipeID, stepID: step))
                }
            }
        }
    }

    /// Takes `owner`'s timers out of reach of whoever has that name next: they still ring, but no one sees or stops them here.
    public func retire(owner: String) {
        let prefix = "\(Self.ownedPrefix)\(Self.encoded(owner))/"
        let retired = "\(Self.ownedPrefix)\(Self.encoded("\(owner) \(UUID().uuidString)"))/"
        update { map in
            map = Dictionary(uniqueKeysWithValues: map.map { key, alarm in
                (key.hasPrefix(prefix) ? retired + key.dropFirst(prefix.count) : key, alarm)
            })
        }
    }

    /// Keeps only the alarms the system still has, so a finished or dismissed timer frees its step.
    public func reconcile(activeAlarmIDs: Set<UUID>) {
        update { map in
            map = map.filter { activeAlarmIDs.contains($0.value) }
        }
    }

    private func update(_ change: (inout [String: UUID]) -> Void) {
        var next = alarmIDsByStep
        change(&next)
        guard next != alarmIDsByStep else {
            return
        }
        alarmIDsByStep = next
        persist(next.mapValues(\.uuidString))
    }
}
