import CryptoKit
import Foundation

public enum NativeAuthSessionError: Error, Equatable, Sendable {
    case missingClientID
    case missingAuthorizationCode
    case invalidCallbackURL(String)
    case stateMismatch(expected: String, actual: String?)
    /// The server sent the cook back with an OAuth `error` (for example `access_denied`) instead of a code.
    case authorizationFailed(String)
    case appleSignInUnavailable
    case passwordSignInUnavailable
}

public enum NativeAuthSessionState: Equatable, Sendable {
    case signedOut
    case authenticated(AuthSession)
    case refreshRequired(AuthSession)
}

extension NativeAuthSessionState {
    var session: AuthSession? {
        switch self {
        case .signedOut:
            nil
        case .authenticated(let session), .refreshRequired(let session):
            session
        }
    }

    /// The state a session that can no longer refresh (expired or revoked) is shown under. A stored session keeps
    /// its account, so every writer keeps using that account's snapshot and queue; with no stored session there
    /// is no account to keep.
    var keepingStoredScope: NativeAuthSessionState {
        switch self {
        case .signedOut:
            .signedOut
        case .authenticated(let session), .refreshRequired(let session):
            .refreshRequired(session)
        }
    }
}

public struct NativeAuthSignInStart: Equatable, Sendable {
    public let clientID: String
    public let redirectURI: URL
    public let authorizationURL: URL
    public let providerHint: OAuthProviderHint?
}

public enum NativeAuthSession {
    /// The same for the same person signing in the same way again, so what they saved before a sync named their account is
    /// theirs once more. It says how they signed in, and holds a hash of who, not what they typed.
    static func savedWorkID(_ method: String, _ name: String) -> String {
        "\(method)-" + SHA256.hash(data: Data("\(method):\(name)".utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// The server ignores case in an email address, and not in a username.
    static func savedWorkID(emailOrUsername: String) -> String {
        let name = emailOrUsername.trimmingCharacters(in: .whitespacesAndNewlines)
        return savedWorkID("password", name.contains("@") ? name.lowercased() : name)
    }

    /// The person in an Apple identity token, or a new ID when it can't be read. The server has already checked the token.
    static func savedWorkID(appleIdentityToken token: String) -> String {
        struct Claims: Decodable {
            let sub: String
        }
        let parts = token.split(separator: ".")
        var payload = parts.count == 3 ? parts[1].replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/") : ""
        payload += String(repeating: "=", count: (4 - payload.count % 4) % 4)
        guard let data = Data(base64Encoded: payload), let claims = try? JSONDecoder().decode(Claims.self, from: data) else {
            return UUID().uuidString
        }
        return savedWorkID("apple", claims.sub)
    }

    public static let redirectURI = URL(string: "https://spoonjoy.app/oauth/callback")!
    public static let localDogfoodRedirectURI = URL(string: "http://127.0.0.1:53123/callback")!
    public static let nativeAppClientID = "spoonjoy-apple-native"
    public static let nativeAppleClientID = nativeAppClientID
    /// The origin whose native client id is the plain `nativeAppClientID`. Every other server issues native
    /// tokens under `nativeAppClientID:<sha256 hex of its origin>` (spoonjoy-v2 `nativeAppleOAuthClientId`).
    public static let productionServerOrigin = "https://spoonjoy.app"

    /// The client id a server at `serverBaseURL` issues native sign-in tokens under, derived the way the
    /// server derives it. The sign-in response's own `client_id` is the better source; this covers sessions
    /// stored before the app kept that value.
    public static func nativeClientID(forServerBaseURL serverBaseURL: URL) -> String {
        let origin = canonicalOrigin(of: serverBaseURL)
        guard origin != productionServerOrigin else {
            return nativeAppClientID
        }
        let digest = SHA256.hash(data: Data(origin.utf8))
        return nativeAppClientID + ":" + digest.map { String(format: "%02x", $0) }.joined()
    }

    static func canonicalOrigin(of url: URL) -> String {
        let scheme = url.scheme?.lowercased() ?? ""
        let host = url.host(percentEncoded: false)?.lowercased() ?? ""
        var origin = "\(scheme)://\(host)"
        if let port = url.port, !(scheme == "https" && port == 443), !(scheme == "http" && port == 80) {
            origin += ":\(port)"
        }
        return origin
    }
    public static let requiredSessionScopes = [
        "kitchen:read",
        "kitchen:write",
        "shopping_list:read",
        "shopping_list:write",
        "account:read",
        "account:write"
    ]
    public static let tokenManagementScopes = [
        "tokens:read",
        "tokens:write"
    ]
    public static let defaultScopes = requiredSessionScopes
    public static let defaultScope = defaultScopes.joined(separator: " ")
    public static let firstPartyTokenScopes = requiredSessionScopes + tokenManagementScopes
    public static let firstPartyTokenScope = firstPartyTokenScopes.joined(separator: " ")
    public static let lifecycleOperations = ["startSignIn", "handleOAuthCallback", "restoreState", "revokeAndLogout"]
    public static let collaborators = ["OAuthRequests.exchangeCode", "OAuthRequests.revoke", "RefreshCoordinator"]

    public static func authorizationURL(
        clientID: String,
        redirectURI: URL,
        scope: String,
        state: OAuthState,
        codeChallenge: String,
        providerHint: OAuthProviderHint? = nil,
        serverBaseURL: URL = APIClientConfiguration.spoonjoyProduction.baseURL
    ) throws -> URL {
        let builder = try OAuthRequests.authorize(
            clientID: clientID,
            redirectURI: redirectURI,
            scope: scope,
            state: state,
            codeChallenge: codeChallenge,
            providerHint: providerHint
        )
        // The server the app signs in to shows the sign-in page; it sends the code back to the app's own callback.
        // The origin comes from the server's own URL, so an IPv6 host keeps its brackets.
        // A URL's own components always rebuild a URL once the path is absolute and the query is set.
        var components = URLComponents(url: serverBaseURL, resolvingAgainstBaseURL: false)!
        components.user = nil
        components.password = nil
        components.fragment = nil
        components.path = "/" + builder.pathComponents.joined(separator: "/")
        components.queryItems = builder.queryItems
        return components.url!
    }

    public static func code(
        from callbackURL: URL,
        expectedState: OAuthState,
        redirectURI: URL = Self.redirectURI
    ) throws -> String {
        _ = try OAuthRedirectValidator.validate(callbackURL)
        guard callbackURL.scheme?.lowercased() == redirectURI.scheme,
              callbackURL.host?.lowercased() == redirectURI.host,
              normalizedPort(for: callbackURL) == normalizedPort(for: redirectURI),
              callbackURL.path(percentEncoded: true) == redirectURI.path(percentEncoded: true) else {
            throw NativeAuthSessionError.invalidCallbackURL(callbackURL.absoluteString)
        }
        let components = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false)
        let returnedState = components?.queryItems?.first { $0.name == "state" }?.value
        guard expectedState.matches(returnedState: returnedState) else {
            throw NativeAuthSessionError.stateMismatch(expected: expectedState.rawValue, actual: returnedState)
        }
        if let error = components?.queryItems?.first(where: { $0.name == "error" })?.value {
            throw NativeAuthSessionError.authorizationFailed(error)
        }
        guard let code = components?.queryItems?.first(where: { $0.name == "code" })?.value,
              !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw NativeAuthSessionError.missingAuthorizationCode
        }

        return code
    }

    private static func normalizedPort(for url: URL) -> Int {
        if let port = url.port {
            return port
        }
        switch url.scheme?.lowercased() {
        case "http":
            return 80
        default:
            return 443
        }
    }
}
