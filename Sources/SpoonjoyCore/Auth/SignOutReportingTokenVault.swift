/// A vault that says when the session leaves this device. Every way of signing out clears the vault's session: Settings,
/// the sign-in screen, Siri, choosing another server, and a session the server ended. A screen that only looks signed out
/// for a moment does not.
public struct SignOutReportingTokenVault: TokenVault {
    private let vault: any TokenVault
    private let onSignOut: @Sendable () async -> Void

    public init(_ vault: any TokenVault, onSignOut: @escaping @Sendable () async -> Void) {
        self.vault = vault
        self.onSignOut = onSignOut
    }

    public func loadClientID() async throws -> String? {
        try await vault.loadClientID()
    }

    public func saveClientID(_ clientID: String) async throws {
        try await vault.saveClientID(clientID)
    }

    public func clearClientID() async throws {
        try await vault.clearClientID()
    }

    public func loadSession() async throws -> AuthSession? {
        try await vault.loadSession()
    }

    public func saveSession(_ session: AuthSession) async throws {
        try await vault.saveSession(session)
    }

    public func replaceSession(withRefreshToken refreshToken: String, by session: AuthSession) async throws -> Bool {
        try await vault.replaceSession(withRefreshToken: refreshToken, by: session)
    }

    public func clearSession() async throws {
        try await vault.clearSession()
        await onSignOut()
    }

    public func clearSession(withRefreshToken refreshToken: String) async throws -> Bool {
        guard try await vault.clearSession(withRefreshToken: refreshToken) else {
            return false
        }
        await onSignOut()
        return true
    }
}
