import Foundation

/// A household change that wasn't made, and where on the page it was asked for, so it is said there.
public struct HouseholdChangeFailure: Equatable, Sendable {
    public enum Place: Equatable, Sendable {
        /// Start a household, on Kitchen.
        case start
        /// The New list field, or a list that is gone by now.
        case lists
        case list(id: String)
        /// Someone who is gone by now, or something only an owner sees when the cook no longer is one.
        case people
        case person(id: String)
        case invite
        case name
        case leave
    }

    public let place: Place
    public let title: String
    public let message: String

    init(_ change: HouseholdChange, _ error: any Error, in household: Household?, isLeaving: Bool = false) {
        let conflict = Self.isConflict(error)
        var changed: (title: String, message: String)?
        let what: String
        switch change {
        case .start(let name):
            (place, what) = (.start, "start \(name)")
        case .join:
            (place, what) = (.start, "join that household")
        case .rename(_, let name, _):
            (place, what) = (.name, "rename it to \(name)")
            changed = ("Someone else renamed it first", "Their name is at the top. Save yours to use it instead.")
        case .setRole(_, let userID, let role, _):
            let who = household?.username(of: userID) ?? "them"
            (place, what) = (.person(id: userID), "make \(who) \(role.asSomeone)")
            changed = ("Someone else changed what \(who) can do first", "This is how it is now.")
        case .removeMember where isLeaving:
            (place, what) = (.leave, "leave \(household?.name ?? "the household")")
        case .removeMember(_, let userID):
            (place, what) = (.person(id: userID), "remove \(household?.username(of: userID) ?? "them")")
        case .invite:
            (place, what) = (.invite, "make an invite link")
        case .turnOffInvite:
            (place, what) = (.invite, "turn off that invite")
        case .addList(_, let name):
            (place, what) = (.lists, "add \(name)")
        case .deleteList(_, let listID, _):
            let name = household?.lists.first { $0.id == listID }?.name ?? "the list"
            (place, what) = (.list(id: listID), "delete \(name)")
            changed = ("Someone changed \(name), so it wasn’t deleted", "Look at what’s on it now before you delete it.")
        }
        let failure = ChangeFailure(
            "Couldn’t \(what)", reason: Self.reason(error), error: error, gone: "It’s no longer there. This is how it is now."
        )
        title = conflict ? changed?.title ?? failure.title : failure.title
        message = conflict ? changed?.message ?? failure.message : failure.message
    }

    static func isConflict(_ error: any Error) -> Bool {
        (error as? APITransportError)?.apiError?.code == "edit_conflict"
    }

    private static func reason(_ error: any Error) -> String? {
        if error as? HouseholdChangeError == .notSignedIn {
            return "Sign in again to change a household."
        }
        guard let error = error as? APITransportError else {
            return nil
        }
        if error.isOffline {
            return "Changing a household needs a connection. Try again once you’re back online."
        }
        return error.statusCode == 403 ? "What you can do in this household has changed. This is how it is now." : nil
    }
}
