import Foundation

/// Why the meal plan couldn't be read.
public enum MealPlanReadFailure: Error, Equatable, Sendable {
    case signedOut
    case offline
    /// The server answers, but it is one without a meal planner, such as an older server of the cook's own.
    case noPlanner
    case failed

    /// Nil when the reading was only called off.
    public init?(_ error: any Error) {
        switch error {
        case let failure as MealPlanReadFailure:
            self = failure
        case is CancellationError:
            return nil
        case let error as APITransportError where error.isCancelled:
            return nil
        case let error as APITransportError where error.isOffline:
            self = .offline
        case let error as APITransportError where error.apiError?.code == "not_found":
            // Reading the plan names no meal, so what the server didn't find is the plan itself.
            self = .noPlanner
        case let error as NativeIntentActionError where error == .authRequired:
            self = .signedOut
        case let error as TokenRefreshError where error != .refreshInconclusive:
            self = .signedOut
        default:
            self = .failed
        }
    }

    public var message: String {
        switch self {
        case .signedOut: "Sign in to Spoonjoy to use your meal plan."
        case .offline: "You're offline, and that part of your plan isn't on this device yet. Connect and try again."
        case .noPlanner: "This server has no meal planner."
        case .failed: "Spoonjoy couldn't get your plan. Try again in a moment."
        }
    }
}

/// Siri and Shortcuts say this when an action that reads the plan stops.
extension MealPlanReadFailure: CustomLocalizedStringResourceConvertible {
    public var localizedStringResource: LocalizedStringResource {
        "\(message)"
    }
}
