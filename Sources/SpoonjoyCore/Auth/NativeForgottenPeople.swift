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
        var forgotten: [(cook: SignedInCook, place: Int, isDeleted: Bool)] = []
        /// What each window does once somebody comes on screen in any of them.
        var windows: [@MainActor @Sendable (AuthSession) -> Void] = []

        mutating func place(of cook: SignedInCook) -> Int {
            if let place = places[cook.signInID] { return place }
            return moveToTheEnd(cook)
        }

        mutating func moveToTheEnd(_ cook: SignedInCook) -> Int {
            lastPlace += 1
            places[cook.signInID] = lastPlace
            return lastPlace
        }

        mutating func contains(_ cook: SignedInCook) -> Bool {
            let place = place(of: cook)
            return forgotten.contains { $0.cook.isSame(as: cook) && place <= $0.place }
        }
    }

    private let people = Mutex(People())

    public init() {}

    /// Asks to hear of everyone who comes on screen from now on, in any window.
    func addWindow(_ window: @escaping @MainActor @Sendable (AuthSession) -> Void) {
        people.withLock { $0.windows.append(window) }
    }

    /// The person signed in with `session` came on screen.
    @MainActor
    func meet(_ session: AuthSession) {
        let windows = people.withLock { people in
            _ = people.place(of: SignedInCook(session))
            return people.windows
        }
        for window in windows { window(session) }
    }

    /// `cook` is still signed in after being forgotten, so what they make from now on is kept.
    func keepWorkAgain(of cook: SignedInCook) {
        people.withLock { _ = $0.moveToTheEnd(cook) }
    }

    func forget(_ cook: SignedInCook, isDeleted: Bool) {
        people.withLock { people in
            let place = people.place(of: cook)
            people.forgotten.append((cook, place, isDeleted))
        }
    }

    /// Whether `cook` was forgotten under this sign-in or a later one.
    func contains(_ cook: SignedInCook) -> Bool {
        people.withLock { $0.contains(cook) }
    }

    /// Whether `cook`, who was forgotten, has signed in to the same account again. A deleted account doesn't come back:
    /// signing in the same way makes a new one.
    func isBack(_ cook: SignedInCook) -> Bool {
        people.withLock { people in
            !people.contains(cook) && !people.forgotten.contains { $0.isDeleted && $0.cook.isSame(as: cook) }
        }
    }
}
