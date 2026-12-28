import Foundation

/// Whether this device takes Spoonjoy's notifications from Apple. The app has one, because each of its windows, and
/// Siri, can sign the same device in or out.
@MainActor
public final class NativeDeviceNotifications {
    private let requestRegistration: @MainActor () async throws -> NotificationAPNsAction
    private let stopAccepting: @MainActor () -> Void
    /// The account this device was last set up for, since the app opened and since the last sign-out.
    private var upToDateAccountID: String?
    /// Tells a registration that someone signed out while it was on its way.
    private(set) var signOutCount = 0
    /// How many Turn Ons are being asked for or sent, from every window.
    private var turnOnsUnderWay = 0

    /// `register` asks Apple for this device's token; `stopAccepting` makes the device turn Spoonjoy's notifications
    /// away until it registers again, and does no harm when it already does.
    public init(
        register: @escaping @MainActor () async throws -> NotificationAPNsAction,
        stopAccepting: @escaping @MainActor () -> Void
    ) {
        self.requestRegistration = register
        self.stopAccepting = stopAccepting
    }

    /// Whether the device already takes this account's notifications, or none if it has them off, so no sync needs to
    /// set it up again. Someone can sign in over an expired session without anyone signing out, so it goes by account.
    func isUpToDate(for accountID: String) -> Bool {
        upToDateAccountID == accountID
    }

    func markUpToDate(for accountID: String) {
        upToDateAccountID = accountID
    }

    /// The next sync, in any window, sets this device up again for whoever is signed in.
    func needsSettingUp() {
        upToDateAccountID = nil
    }

    func turnOnStarted() { turnOnsUnderWay += 1 }
    func turnOnEnded() { turnOnsUnderWay -= 1 }

    /// While this is true a failed Turn On must not stop the device, because another one still needs it.
    var isTurningOn: Bool { turnOnsUnderWay > 0 }

    func stop() {
        stopAccepting()
    }

    /// Call when the session leaves this device. The server may not have heard, and would go on sending, so the device
    /// itself stops.
    public func signedOut() {
        upToDateAccountID = nil
        signOutCount += 1
        stopAccepting()
    }

    /// Fails when someone signed out while Apple made the token: it belongs to nobody now.
    func register() async throws -> NotificationAPNsAction {
        let count = signOutCount
        let action = try await requestRegistration()
        guard count == signOutCount else {
            throw NotificationAPNsNativeBridgeError.deviceTokenUnavailable
        }
        return action
    }
}
