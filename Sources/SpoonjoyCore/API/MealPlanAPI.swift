import Foundation

public struct MealPlanCursor: RawRepresentable, Codable, Equatable, Sendable {
    public let rawValue: String

    public init?(rawValue: String) {
        guard !rawValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        self.rawValue = rawValue
    }
}

/// `GET /api/v1/plan`: the planned meals of the days asked for.
public struct MealPlanReadData: Decodable, Equatable, Sendable {
    public let firstDayOfWeek: Int
    public let entries: [MealPlanEntry]
    public let syncCursor: MealPlanCursor
}

/// `GET /api/v1/plan/sync`: what changed anywhere in the plan since a cursor, oldest first.
public struct MealPlanSyncData: Decodable, Equatable, Sendable {
    public struct Change: Decodable, Equatable, Sendable {
        public let id: String
        /// Nil when the meal was removed.
        public let entry: MealPlanEntry?
    }

    public let changes: [Change]
    public let nextCursor: MealPlanCursor
    public let hasMore: Bool
}

/// Reads of the cook's own plan. The writes go through the queue: `NativeQueuedMutation.planAddEntry` and the rest.
public enum MealPlanRequests {
    /// The most days one read takes.
    static let longestRead = 92
    /// The most days one shopping-list call takes.
    static let longestShop = 7
    /// The most changes the server puts on a page.
    static let syncPageSize = 50

    public static func read(_ days: MealPlanDays) -> APIRequestBuilder {
        APIRequestSupport.privateRead(
            pathComponents: ["api", "v1", "plan"],
            queryItems: [
                URLQueryItem(name: "from", value: days.from.text),
                URLQueryItem(name: "to", value: days.to.text)
            ]
        )
    }

    public static func sync(since cursor: MealPlanCursor) -> APIRequestBuilder {
        APIRequestSupport.privateRead(
            pathComponents: ["api", "v1", "plan", "sync"],
            queryItems: [
                URLQueryItem(name: "limit", value: String(syncPageSize)),
                URLQueryItem(name: "cursor", value: cursor.rawValue)
            ]
        )
    }
}
