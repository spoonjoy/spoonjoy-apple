import Foundation

/// What a household's page shows.
public enum HouseholdPage: Equatable, Sendable {
    case loading
    case couldNotRead
    /// It was deleted, or the cook is no longer in it.
    case gone
    /// The cook's own leaving is on its way, so the page says nothing about it being gone.
    case leaving
    case open(Household)

    public init(id: String, households: Households?, reading: HouseholdReading, form: HouseholdForm) {
        if form.isLeaving {
            self = .leaving
        } else if let household = households?.household(id: id) {
            self = .open(household)
        } else if households != nil {
            self = .gone
        } else {
            self = reading == .answered ? .loading : .couldNotRead
        }
    }
}

/// How the last read of the cook's households went, for a page that has no copy of them yet.
public enum HouseholdReading: Equatable, Sendable {
    case answered
    case failed
    /// A self-hosted server from before households.
    case unsupported

    /// Leaving the page stops its read, which says nothing: `isCancelled` keeps what was known.
    public mutating func record(_ error: (any Error)?, isCancelled: Bool = false) {
        guard !isCancelled else {
            return
        }
        guard let error else {
            self = .answered
            return
        }
        self = (error as? APITransportError)?.statusCode == 404 ? .unsupported : .failed
    }
}

/// Cook together, on Kitchen.
public enum CookTogether: Equatable, Sendable {
    /// Nothing is known yet, or this server has no households.
    case hidden
    case couldNotRead
    case households([Household])

    public init(households: Households?, reading: HouseholdReading) {
        if let households {
            self = .households(households.all)
        } else {
            self = reading == .failed ? .couldNotRead : .hidden
        }
    }
}

extension HouseholdRole {
    public static let everyRole: [HouseholdRole] = [.owner, .member, .viewer]
    /// What an invite link can let someone in as.
    public static let invitable: [HouseholdRole] = [.member, .viewer]

    public var title: String {
        switch self {
        case .owner: "Owner"
        case .member: "Member"
        case .viewer: "View-only"
        }
    }

    /// "make sam an owner".
    var asSomeone: String {
        switch self {
        case .owner: "an owner"
        case .member: "a member"
        case .viewer: "view-only"
        }
    }

    public var meaning: String {
        switch self {
        case .owner: "Runs the household: who’s in it, what each person can do, and its name."
        case .member: "Adds to the shared lists and checks things off."
        case .viewer: "Sees what the household shares, without changing it."
        }
    }
}

extension Household {
    /// What leaving would do, or why the cook can't.
    public enum Leaving: Equatable, Sendable {
        /// Nobody else is in it, so it goes with them.
        case alone
        case withOthersIn
        /// Its only owner, with others in it.
        case needsAnotherOwner
    }

    public var isOwner: Bool { myRole == .owner }

    public var peopleCount: String {
        members.count == 1 ? "Just you" : "\(members.count) people"
    }

    func username(of userID: String) -> String? {
        members.first { $0.id == userID }?.username
    }

    public var leaving: Leaving {
        guard members.count > 1 else {
            return .alone
        }
        return isOwner && members.filter { $0.role == .owner }.count == 1 ? .needsAnotherOwner : .withOthersIn
    }

    /// As much of what was typed as a name can hold, for a household or a list.
    public static func fittingName(_ text: String) -> String {
        var text = text
        while text.utf16.count > 80 {
            text.removeLast()
        }
        return text
    }

    /// Nil when there is nothing but spaces.
    static func name(typed text: String) -> String? {
        let name = fittingName(text.trimmingCharacters(in: .whitespacesAndNewlines))
        return name.isEmpty ? nil : name
    }
}

extension Household.List {
    /// "3 to buy", under the list's name.
    public var summary: String {
        let left = items.filter { !$0.checked }.count
        return items.isEmpty ? "Nothing on it yet" : left == 0 ? "Everything is checked off" : "\(left) to buy"
    }
}

extension Household.Invite {
    public var expiry: Date? {
        CookingNowBoard.date(expiresAt)
    }
}
