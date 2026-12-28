import Foundation

public struct APIClientConfiguration: Equatable, Sendable {
    public let baseURL: URL
    public let bearerToken: String?
    /// Whose token it is, when it comes from a sign-in. A request the server refuses is sent again only as them, never
    /// as someone who signed in meanwhile.
    public let person: SignedInPerson?

    public init(baseURL: URL, bearerToken: String? = nil) {
        self.init(baseURL: baseURL, bearerToken: bearerToken, person: nil)
    }

    public init(baseURL: URL, session: AuthSession) {
        self.init(baseURL: baseURL, bearerToken: session.accessToken, person: session.person)
    }

    private init(baseURL: URL, bearerToken: String?, person: SignedInPerson?) {
        self.baseURL = baseURL
        self.bearerToken = bearerToken
        self.person = person
    }

    /// The same person's configuration with the token a request carried.
    func carrying(_ bearerToken: String) -> APIClientConfiguration {
        APIClientConfiguration(baseURL: baseURL, bearerToken: bearerToken, person: person)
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
