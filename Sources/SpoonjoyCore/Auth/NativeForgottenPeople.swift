import Synchronization

/// Everyone this device was told to forget since launch, because their account was deleted or signed out everywhere. No
/// change they made under that sign-in is saved from then on.
///
/// Every window of the app shares one (`NativeProcessSyncStore.forgottenPeople`), because they share the files the changes
/// are saved in: one window can forget someone while another still has their request out.
public final class NativeForgottenPeople: Sendable {
    private struct People {
        /// The order the sign-ins came on screen in. The same person can sign in again after they were forgotten, and what
        /// they make under that later sign-in is kept.
        var places: [String?: Int] = [:]
        var lastPlace = 0
        var forgotten: [(cook: SignedInCook, place: Int)] = []

        mutating func place(of cook: SignedInCook) -> Int {
            if let place = places[cook.signInID] { return place }
            return moveToTheEnd(cook)
        }

        mutating func moveToTheEnd(_ cook: SignedInCook) -> Int {
            lastPlace += 1
            places[cook.signInID] = lastPlace
            return lastPlace
        }
    }

    private let people = Mutex(People())

    public init() {}

    /// `cook` came on screen.
    func meet(_ cook: SignedInCook) {
        people.withLock { _ = $0.place(of: cook) }
    }

    /// `cook` is still signed in after being forgotten, so what they make from now on is kept.
    func keepWorkAgain(of cook: SignedInCook) {
        people.withLock { _ = $0.moveToTheEnd(cook) }
    }

    func forget(_ cook: SignedInCook) {
        people.withLock { people in
            let place = people.place(of: cook)
            people.forgotten.append((cook, place))
        }
    }

    /// Whether `cook` was forgotten under this sign-in or a later one.
    func contains(_ cook: SignedInCook) -> Bool {
        people.withLock { people in
            let place = people.place(of: cook)
            return people.forgotten.contains { $0.cook.isSame(as: cook) && place <= $0.place }
        }
    }
}
