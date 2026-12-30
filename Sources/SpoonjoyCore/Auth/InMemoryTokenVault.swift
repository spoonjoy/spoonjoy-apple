import Foundation

public actor InMemoryTokenVault: TokenVault {
    private var clientID: String?
    private var session: AuthSession?

    public init() {}

    public func loadClientID() async throws -> String? {
        clientID
    }

    public func saveClientID(_ clientID: String) async throws {
        let clientID = clientID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clientID.isEmpty else {
            throw AuthSessionError.invalidClientID
        }

        self.clientID = clientID
    }

    public func clearClientID() async throws {
        clientID = nil
    }

    public func loadSession() async throws -> AuthSession? {
        session
    }

    public func saveSession(_ session: AuthSession) async throws {
        self.session = session
    }

    public func replaceSession(withRefreshToken refreshToken: String, by session: AuthSession) async throws -> Bool {
        guard self.session?.refreshToken == refreshToken else {
            return false
        }
        self.session = session
        return true
    }

    public func clearSession() async throws {
        session = nil
    }

    public func clearSession(withRefreshToken refreshToken: String) async throws -> Bool {
        guard session?.refreshToken == refreshToken else {
            return false
        }
        session = nil
        return true
    }
}
