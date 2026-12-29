import Foundation

/// The cook's Print and layout choices as this device keeps them: what their account last answered, and the changes made
/// here that it hasn't taken yet. A change shows at once and is sent when there is a connection. The server keeps the
/// newest change of each choice, so each goes with how long ago it was made. It takes two made within five seconds of
/// each other as made together, and keeps the one that arrives last: a change sent again after a lost answer can undo
/// one made elsewhere in those seconds.
public struct RecipeLayoutRecord: Codable, Equatable, Sendable {
    public struct Change: Codable, Equatable, Sendable {
        public let on: Bool
        public let madeAt: Date
    }

    /// What the account last answered. Until it has, what a cook who chose nothing gets.
    public private(set) var account: RecipeLayout
    /// The last change made here of each choice, by its name, until the account has taken it.
    public private(set) var changes: [String: Change]

    public init(account: RecipeLayout = .standard) {
        self.account = account
        changes = [:]
    }

    /// The layout to show.
    public var layout: RecipeLayout {
        var layout = account
        for (name, change) in changes {
            if let choice = RecipeLayoutChoice(rawValue: name) {
                layout[choice] = change.on
            }
        }
        return layout
    }

    /// Every choice that differs from `layout` was just made. The others keep the time they were made.
    public func choosing(_ layout: RecipeLayout, at now: Date) -> RecipeLayoutRecord {
        var record = self
        for choice in RecipeLayoutChoice.allCases where layout[choice] != self.layout[choice] {
            record.changes[choice.rawValue] = Change(on: layout[choice], madeAt: now)
        }
        return record
    }

    /// The oldest changes still to send. Those made in one go are sent together.
    public var nextToSend: [String: Change] {
        guard let oldest = changes.values.map(\.madeAt).min() else {
            return [:]
        }
        return changes.filter { $0.value.madeAt == oldest }
    }

    /// The account answered. It has taken `sent`, unless the cook changed the same choice again meanwhile.
    public func answered(_ account: RecipeLayout, to sent: [String: Change] = [:]) -> RecipeLayoutRecord {
        var record = self
        record.account = account
        for (name, change) in sent where record.changes[name] == change {
            record.changes[name] = nil
        }
        return record
    }

    /// The account refused `sent` for good, so what it holds stands again, unless the cook changed the choice meanwhile.
    public func refused(_ sent: [String: Change]) -> RecipeLayoutRecord {
        answered(account, to: sent)
    }
}

/// `/api/v1/me/recipe-layout`: the layout choices on the cook's account, which the website shows too.
public enum RecipeLayoutRequests {
    static let path = ["api", "v1", "me", "recipe-layout"]

    public static func read() -> APIRequestBuilder {
        APIRequestSupport.privateRead(pathComponents: path)
    }

    /// `changes` were all made at the same time. A clock set back since then counts as no time at all.
    public static func save(_ changes: [String: RecipeLayoutRecord.Change], at now: Date) throws -> APIRequestBuilder {
        var body: [String: Any] = changes.mapValues { $0.on }
        body["changedSecondsAgo"] = max(0, changes.values.map { now.timeIntervalSince($0.madeAt) }.max() ?? 0)
        return try APIRequestSupport.privateJSON(method: .patch, pathComponents: path, body: body)
    }

    /// What Spoonjoy said when it refused a change for good. Nil when sending it again later can work: no connection, an
    /// error page from something in between, a busy server, a session to renew, or a server from before the layout was
    /// kept on the account.
    static func refusal(in error: any Error) -> String? {
        guard let error = error as? APITransportError, error.kind == .apiError, error.retryDecision == .doNotRetry,
              let answer = error.apiError,
              (400..<500).contains(answer.status), ![404, 405, 408].contains(answer.status) else {
            return nil
        }
        return answer.message
    }
}

/// What reading and saving both answer: all four choices as they now stand.
public struct RecipeLayoutData: Decodable, Equatable, Sendable {
    public let layout: RecipeLayout
}
