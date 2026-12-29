public protocol TokenVault: Sendable {
    func loadClientID() async throws -> String?
    func saveClientID(_ clientID: String) async throws
    func clearClientID() async throws
    func loadSession() async throws -> AuthSession?
    func saveSession(_ session: AuthSession) async throws
    /// Saves `session` only while the stored one still has `refreshToken`, and says whether it did. The check and the save
    /// are one step: nothing may be awaited between them, or a sign-out in that moment would be undone.
    func replaceSession(withRefreshToken refreshToken: String, by session: AuthSession) async throws -> Bool
    func clearSession() async throws
    /// Clears the session only while the stored one still has `refreshToken`, and says whether it did. The check and the
    /// clear are one step: nothing may be awaited between them, or a sign-in in that moment would be lost.
    func clearSession(withRefreshToken refreshToken: String) async throws -> Bool
}
