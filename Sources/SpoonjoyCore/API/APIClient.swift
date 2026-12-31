import Foundation

public struct APIClientConfiguration: Equatable, Sendable {
    public let baseURL: URL
    public let bearerToken: String?
    /// Who these requests belong to. A refused one is sent again only as them.
    public let cook: SignedInCook

    /// The account these requests belong to, when it's known.
    public var accountID: String? { cook.accountID }

    public init(baseURL: URL, bearerToken: String? = nil, cook: SignedInCook = SignedInCook(accountID: nil)) {
        self.baseURL = baseURL
        self.bearerToken = bearerToken
        self.cook = cook
    }

    public init(baseURL: URL, session: AuthSession) {
        self.init(baseURL: baseURL, bearerToken: session.accessToken, cook: SignedInCook(session))
    }

    /// The same requests, belonging to `accountID`.
    func belonging(to accountID: String?) -> APIClientConfiguration {
        APIClientConfiguration(baseURL: baseURL, bearerToken: bearerToken, cook: SignedInCook(
            accountID: accountID, signInID: cook.signInID, unnamedWorkOwner: cook.unnamedWorkOwner
        ))
    }

    /// The configuration to send a refused request again with, from the session stored now. Another cook may have signed
    /// in since it was sent, so this throws `TokenRefreshError.missingSession` unless the session is the same cook's.
    public func renewed(by session: AuthSession) throws -> APIClientConfiguration {
        guard cook.isSame(as: SignedInCook(session)) else {
            throw TokenRefreshError.missingSession
        }
        return APIClientConfiguration(baseURL: baseURL, session: session)
    }

    public static let spoonjoyProduction = APIClientConfiguration(
        baseURL: URL(string: "https://spoonjoy.app")!
    )
}

public enum APIAuthorizationPolicy: Equatable, Sendable {
    case omit
    case includeBearerToken
}

public enum APIRequestMethod: String, Equatable, Sendable {
    case get = "GET"
    case post = "POST"
    case patch = "PATCH"
    case put = "PUT"
    case delete = "DELETE"
}

public enum APIResponseCachePolicy: Equatable, Sendable {
    case publicCache(maxAgeSeconds: Int, staleWhileRevalidateSeconds: Int)
    case privateNoStore
}

public struct APIRequestURL: Equatable, Sendable {
    public let baseURL: URL
    public let path: String
    public let queryItems: [URLQueryItem]
}

public struct APIRequest: Equatable, Sendable {
    public let method: APIRequestMethod
    public let url: APIRequestURL
    public let queryItems: [URLQueryItem]
    public let headers: [String: String]
    public let body: Data?
    public let responseCachePolicy: APIResponseCachePolicy?
    /// How long the request may go without hearing from the server; see `APIRequestTimeout`.
    public let timeoutInterval: TimeInterval
}
