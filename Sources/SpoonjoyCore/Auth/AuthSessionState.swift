import CryptoKit
import Foundation

public enum AuthSessionError: Error, Equatable, Sendable {
    case invalidClientID
    case invalidAccessToken
    case invalidRefreshToken
    case invalidTokenType
    case invalidScope
    case invalidExpiration
}

public enum AuthSessionState: Equatable, Sendable {
    case signedOut
    case authenticated(accessToken: String, expiresAt: Date)
    case refreshRequired(refreshToken: String)
}

public struct AuthSession: Equatable, Codable, Sendable {
    private static let bearerTokenType = "Bearer"
    private static let requiredScopes: Set<String> = Set(NativeAuthSession.requiredSessionScopes)

    public let clientID: String
    public let accessToken: String
    public let refreshToken: String
    public let tokenType: String
    public let expiresAt: Date
    public let scope: String
    public let accountID: String?
    /// The origin of the server that issued these tokens (`https://spoonjoy.app`). Nil for a session stored before
    /// the app kept it.
    public let serverOrigin: String?
    /// Kept once the tokens this session signed in with have been renewed. Nil until then.
    private let keptSignInID: String?

    /// Names the sign-in this session came from. It stays the same when the tokens are renewed, and a new sign-in, by the
    /// same cook too, has another.
    public var signInID: String {
        keptSignInID ?? SHA256.hash(data: Data(refreshToken.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// Who signed in, as far as the sign-in itself tells (`NativeAuthSession.savedWorkID`). Unlike the client id, which
    /// everyone using the app shares, it tells one person from the next on the same device. Nil for a session stored
    /// before the app kept it.
    public let savedWorkID: String?

    /// Whose saved work this is: the account, or this sign-in until a sync has named the account.
    public var savedWorkOwner: String {
        accountID ?? unnamedQueueOwner
    }

    static let unnamedOwnerPrefix = "unbound:"

    /// What this sign-in's queued edits are filed under until a sync names the account. A session stored before the app
    /// kept `savedWorkID` uses the client id: only that one session has none, as every later sign-in gets its own.
    var unnamedQueueOwner: String {
        unnamedWorkOwner ?? "\(Self.unnamedOwnerPrefix)\(clientID)"
    }

    /// Whether signing in again can lead back to `owner`: a password or Apple sign-in gives one person the same ID each
    /// time, and a browser sign-in gives a new one.
    static func canSignInAgain(asOwner owner: String?) -> Bool {
        ["password-", "apple-"].contains { owner?.hasPrefix(unnamedOwnerPrefix + $0) == true }
    }

    /// Who owns the work saved after this sign-in and before a sync named the account. Nil when nothing tells this
    /// sign-in's work from someone else's.
    var unnamedWorkOwner: String? {
        SignedInCook(self).unnamedWorkOwner
    }

    private static let returningOwnerPrefix = "\(unnamedOwnerPrefix)returning-"

    static func isReturningOwner(_ owner: String?) -> Bool {
        owner?.hasPrefix(returningOwnerPrefix) == true
    }

    /// Whose name work waits under when `owner` made it after being signed out everywhere, in a window that still shows them.
    /// If the next account this device knows is signed in is theirs, it gets the work. Otherwise the work is deleted.
    static func returningOwner(of owner: String) -> String {
        returningOwnerPrefix + (owner.hasPrefix(unnamedOwnerPrefix) ? String(owner.dropFirst(unnamedOwnerPrefix.count)) : owner)
    }

    var returningWorkOwner: String {
        Self.returningOwner(of: savedWorkOwner)
    }

    public var authorizationHeader: String {
        "\(tokenType) \(accessToken)"
    }

    public init(
        clientID: String,
        accessToken: String,
        refreshToken: String,
        tokenType: String,
        expiresAt: Date,
        scope: String,
        accountID: String? = nil,
        serverOrigin: String? = nil,
        savedWorkID: String? = nil
    ) throws {
        try self.init(
            clientID: clientID,
            accessToken: accessToken,
            refreshToken: refreshToken,
            tokenType: tokenType,
            expiresAt: expiresAt,
            scope: scope,
            accountID: accountID,
            serverOrigin: serverOrigin,
            savedWorkID: savedWorkID,
            keptSignInID: nil
        )
    }

    private init(
        clientID: String,
        accessToken: String,
        refreshToken: String,
        tokenType: String,
        expiresAt: Date,
        scope: String,
        accountID: String?,
        serverOrigin: String?,
        savedWorkID: String?,
        keptSignInID: String?
    ) throws {
        let clientID = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        let accessToken = accessToken.trimmingCharacters(in: .whitespacesAndNewlines)
        let refreshToken = refreshToken.trimmingCharacters(in: .whitespacesAndNewlines)
        let tokenType = tokenType.trimmingCharacters(in: .whitespacesAndNewlines)
        let scope = scope.trimmingCharacters(in: .whitespacesAndNewlines)
        let accountID = accountID?.trimmingCharacters(in: .whitespacesAndNewlines)

        guard !clientID.isEmpty else {
            throw AuthSessionError.invalidClientID
        }
        guard !accessToken.isEmpty else {
            throw AuthSessionError.invalidAccessToken
        }
        guard !refreshToken.isEmpty else {
            throw AuthSessionError.invalidRefreshToken
        }
        guard !tokenType.isEmpty else {
            throw AuthSessionError.invalidTokenType
        }
        guard tokenType.caseInsensitiveCompare(Self.bearerTokenType) == .orderedSame else {
            throw AuthSessionError.invalidTokenType
        }
        guard !scope.isEmpty else {
            throw AuthSessionError.invalidScope
        }
        guard Self.requiredScopes.isSubset(of: Set(scope.split(separator: " ").map(String.init))) else {
            throw AuthSessionError.invalidScope
        }

        self.clientID = clientID
        self.accessToken = accessToken
        self.refreshToken = refreshToken
        self.tokenType = Self.bearerTokenType
        self.expiresAt = expiresAt
        self.scope = scope
        self.accountID = accountID?.isEmpty == true ? nil : accountID
        self.serverOrigin = serverOrigin
        self.savedWorkID = savedWorkID
        self.keptSignInID = keptSignInID
    }

    /// True when another server issued this session than the one at `serverBaseURL`. A session without a stored
    /// origin names its server only through a derived client id (`spoonjoy-apple-native:<digest>`); the plain id is
    /// ambiguous and counts as a match.
    public func wasIssued(elsewhereThan serverBaseURL: URL) -> Bool {
        if let serverOrigin {
            return serverOrigin != NativeAuthSession.canonicalOrigin(of: serverBaseURL)
        }
        guard clientID.hasPrefix(NativeAuthSession.nativeAppClientID + ":") else {
            return false
        }
        return clientID != NativeAuthSession.nativeClientID(forServerBaseURL: serverBaseURL)
    }

    /// How long before `expiresAt` the access token is treated as expired, so a request never leaves with a
    /// token that runs out in flight or on a server whose clock is slightly ahead.
    public static let expiryMargin: TimeInterval = 60

    public func state(at date: Date) -> AuthSessionState {
        if expiresAt > date.addingTimeInterval(Self.expiryMargin) {
            return .authenticated(accessToken: accessToken, expiresAt: expiresAt)
        }

        return .refreshRequired(refreshToken: refreshToken)
    }

    public func rotated(with response: OAuthTokenResponse, receivedAt: Date) throws -> AuthSession {
        guard response.expiresIn > 0 else {
            throw AuthSessionError.invalidExpiration
        }

        return try AuthSession(
            clientID: response.clientID ?? clientID,
            accessToken: response.accessToken,
            refreshToken: response.refreshToken,
            tokenType: response.tokenType,
            expiresAt: receivedAt.addingTimeInterval(TimeInterval(response.expiresIn)),
            scope: response.scope,
            accountID: accountID,
            serverOrigin: serverOrigin,
            savedWorkID: savedWorkID,
            keptSignInID: signInID
        )
    }

    public func replacingClientID(_ clientID: String) throws -> AuthSession {
        try AuthSession(
            clientID: clientID,
            accessToken: accessToken,
            refreshToken: refreshToken,
            tokenType: tokenType,
            expiresAt: expiresAt,
            scope: scope,
            accountID: accountID,
            serverOrigin: serverOrigin,
            savedWorkID: savedWorkID,
            keptSignInID: keptSignInID
        )
    }

    public func bindingAccountID(_ accountID: String) throws -> AuthSession {
        try AuthSession(
            clientID: clientID,
            accessToken: accessToken,
            refreshToken: refreshToken,
            tokenType: tokenType,
            expiresAt: expiresAt,
            scope: scope,
            accountID: accountID,
            serverOrigin: serverOrigin,
            savedWorkID: savedWorkID,
            keptSignInID: keptSignInID
        )
    }
}

/// Whoever is signed in, so that what they start can be kept from the next cook. Right after signing in the account isn't
/// known yet, and only the sign-in tells one cook from another.
public struct SignedInCook: Equatable, Sendable {
    public let accountID: String?
    public let signInID: String?
    /// The same each time one person signs in with their password or with Apple (`AuthSession.savedWorkID`).
    public let savedWorkID: String?

    public init(accountID: String?, signInID: String? = nil, savedWorkID: String? = nil) {
        self.accountID = accountID
        self.signInID = signInID
        self.savedWorkID = savedWorkID
    }

    public init(_ session: AuthSession) {
        self.init(accountID: session.accountID, signInID: session.signInID, savedWorkID: session.savedWorkID)
    }

    /// Whose name their work is saved under until a sync has named the account.
    var unnamedWorkOwner: String? {
        savedWorkID.map { "\(AuthSession.unnamedOwnerPrefix)\($0)" }
    }

    /// True when both hold the same account for certain. Once an account is deleted, its person can sign in the same way
    /// again and get a new one, so `savedWorkID` doesn't count here.
    func isSameAccount(as other: SignedInCook) -> Bool {
        if let accountID, let otherAccountID = other.accountID {
            return accountID == otherAccountID
        }
        return signInID != nil && signInID == other.signInID
    }

    /// Whether this sign-in could turn out to be `other`'s, whose account is known, once a sync names its own.
    func couldBe(_ other: SignedInCook) -> Bool {
        accountID == nil && other.accountID != nil
    }

    /// False when nothing says whether they are the same.
    public func isSame(as other: SignedInCook) -> Bool {
        if let accountID, let otherAccountID = other.accountID {
            return accountID == otherAccountID
        }
        // One sign-in keeps both of its IDs for good, so two that differ in `savedWorkID` are never the same one.
        guard savedWorkID == other.savedWorkID else {
            return false
        }
        return savedWorkID != nil || (signInID != nil && signInID == other.signInID)
    }
}
