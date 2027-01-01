import Foundation

public enum TokenRefreshError: Error, Equatable, Sendable {
    case missingSession
    /// The server refused the refresh token for good (an `invalid_grant` or `invalid_client` OAuth error). The
    /// session cannot recover without a new sign-in.
    case sessionExpired
    /// The server refused the refresh token and said the chef revoked the session on purpose. The device must
    /// forget the account's private data, not just ask for a new sign-in.
    case sessionRevoked
    /// Other writers kept rotating the refresh token while this one tried to refresh, and the session it
    /// ended with still needs a refresh. Nothing is wrong with the session; trying again later settles it.
    case refreshInconclusive

    /// True when a refresh failure means the stored session can never refresh: the server answered with an
    /// OAuth `invalid_grant` or `invalid_client` error. Everything else is transient and keeps the session:
    /// network failures, timeouts, rate limits, 5xx answers, and 4xx answers that are not an OAuth refusal
    /// (a proxy's HTML 403, a 404, a 413).
    static func isPermanent(_ error: Error) -> Bool {
        OAuthErrorResponse.isPermanentRefusal(error)
    }
}

public typealias OAuthRefreshOperation = @Sendable (_ clientID: String, _ refreshToken: String) async throws -> OAuthTokenResponse

/// Serializes refreshes between coordinators that share one Keychain in one process: the app's sync and each App
/// Intent (App Intents run in the app's process) build their own coordinator, and the server revokes a refresh token the moment it is used, so two of
/// them sending the same token at once sign the loser out. A coordinator holding the lock re-reads the vault first
/// and uses a session another coordinator already stored.
public actor RefreshLock {
    /// The lock for the app's Keychain session.
    public static let keychain = RefreshLock()

    private var isHeld = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    public init() {}

    public func withLock<Value: Sendable>(_ body: @Sendable () async throws -> Value) async throws -> Value {
        await acquire()
        defer { release() }
        return try await body()
    }

    private func acquire() async {
        guard isHeld else {
            isHeld = true
            return
        }
        await withCheckedContinuation { waiters.append($0) }
    }

    private func release() {
        guard !waiters.isEmpty else {
            isHeld = false
            return
        }
        waiters.removeFirst().resume()
    }
}

public actor RefreshCoordinator {
    private let vault: any TokenVault
    private let refresh: OAuthRefreshOperation
    private var inFlightRefresh: Task<AuthSession, Error>?
    private var inFlightRefreshID = 0
    private var refreshGeneration = 0
    private var rejectedRefreshToken: String?
    private var rejectionWasRevocation = false
    private let alternateClientID: @Sendable (AuthSession) -> String?
    private let serverBaseURL: URL?
    private let isChosenServer: @Sendable () -> Bool
    private let refreshLock: RefreshLock?
    private let rotationSettleDelays: [UInt64]
    private let sleep: (@Sendable (UInt64) async throws -> Void)?
    private let keepRunning: (@Sendable (Task<Void, Never>) -> Void)?

    /// `alternateClientID` names a second client id to try once, with the same refresh token, when the server
    /// refuses the stored one. It is for sessions stored before the app kept the server-issued id: those may
    /// carry a guessed id that only works on some servers. Only the id that works is ever saved.
    ///
    /// `serverBaseURL` names the server this coordinator talks to: a stored session another server issued counts as
    /// missing, so its tokens never reach this one. `isChosenServer` says whether the person still has the app on that
    /// server; it is checked just before anything saved is changed. `refreshLock` serializes refreshes with other coordinators on the
    /// same Keychain. After the server refuses a refresh token, the coordinator re-reads the vault once per
    /// `rotationSettleDelays` entry (nanoseconds) before it ends the session, because a writer outside this lock (a
    /// coordinator built without it, or another process on the Keychain) that won the rotation may still be writing.
    ///
    /// `keepRunning` gets work that ends once a refresh has been stored or has failed. Callers can stop waiting before
    /// then, so an app the system may suspend asks for time to finish it.
    public init(
        vault: any TokenVault,
        refresh: @escaping OAuthRefreshOperation,
        alternateClientID: @escaping @Sendable (AuthSession) -> String? = { _ in nil },
        serverBaseURL: URL? = nil,
        isChosenServer: @escaping @Sendable () -> Bool = { true },
        refreshLock: RefreshLock? = nil,
        rotationSettleDelays: [UInt64] = [150_000_000, 350_000_000],
        sleep: (@Sendable (UInt64) async throws -> Void)? = nil,
        keepRunning: (@Sendable (Task<Void, Never>) -> Void)? = nil
    ) {
        self.vault = vault
        self.refresh = refresh
        self.alternateClientID = alternateClientID
        self.serverBaseURL = serverBaseURL
        self.isChosenServer = isChosenServer
        self.refreshLock = refreshLock
        self.rotationSettleDelays = rotationSettleDelays
        self.sleep = sleep
        self.keepRunning = keepRunning
    }

    /// The stored session, unless another server issued it. Every read that may hand back or adopt a session goes
    /// through here, so another server's session never counts.
    func storedSession() async throws -> AuthSession? {
        guard let session = try await vault.loadSession() else {
            return nil
        }
        if let serverBaseURL, session.wasIssued(elsewhereThan: serverBaseURL) {
            return nil
        }
        return session
    }

    /// False once the person has chosen another server, or signed in there: what is stored isn't this server's to clear.
    /// The choice is checked last, because it is made well before the new server's session can be saved.
    private func mayClearSession() async -> Bool {
        if let serverBaseURL, let session = try? await vault.loadSession(), session.wasIssued(elsewhereThan: serverBaseURL) {
            return false
        }
        return isChosenServer()
    }

    nonisolated func isOnChosenServer() -> Bool {
        isChosenServer()
    }

    /// False when the vault can't say.
    private func isSignedOut() async -> Bool {
        do {
            return try await vault.loadSession() == nil
        } catch {
            return false
        }
    }

    public func sessionState(at date: Date) async throws -> AuthSessionState {
        guard let session = try await storedSession() else {
            return .signedOut
        }

        return session.state(at: date)
    }

    /// The stored session, refreshed first when it has expired. A caller that is cancelled stops waiting at once with
    /// `CancellationError`; the refresh still finishes and is stored, because the server retires a refresh token once it
    /// is used.
    public func validSession(at date: Date) async throws -> AuthSession {
        try await validSession(at: date, rejectedAccessToken: nil, rotationRetriesLeft: 1)
    }

    /// The session to retry with after the server answered 401 to `rejectedAccessToken`. The server may have
    /// revoked that token before its stored expiry, so it is refreshed even when it still looks valid. When the
    /// stored token already differs, another caller has replaced it, and that session is used without a second
    /// refresh; callers that hit 401 together share one refresh.
    ///
    /// `cook` is who the refused request was made for. When someone else has signed in since, there is no session for it.
    public func sessionAfterRejecting(
        accessToken rejectedAccessToken: String?,
        of cook: SignedInCook? = nil,
        at date: Date
    ) async throws -> AuthSession {
        try await validSession(at: date, rejectedAccessToken: rejectedAccessToken, of: cook, rotationRetriesLeft: 1)
    }

    /// A refresh that loses a rotation race hands back the newer stored session, which may itself need a
    /// refresh, so look again (a bounded number of times) instead of trusting the first answer.
    private func validSession(
        at date: Date,
        rejectedAccessToken: String?,
        of cook: SignedInCook? = nil,
        rotationRetriesLeft: Int
    ) async throws -> AuthSession {
        let isTheirs = { (session: AuthSession) in cook?.isSame(as: SignedInCook(session)) ?? true }
        guard let session = try await storedSession(), isTheirs(session) else {
            throw TokenRefreshError.missingSession
        }

        if session.accessToken != rejectedAccessToken, case .authenticated = session.state(at: date) {
            return session
        }

        if session.refreshToken == rejectedRefreshToken {
            throw rejectionWasRevocation ? TokenRefreshError.sessionRevoked : TokenRefreshError.sessionExpired
        }

        let refreshed = try await refreshedSession(from: session, at: date)
        // The refresh can hand back a session stored meanwhile, by whoever signed in.
        guard isTheirs(refreshed) else {
            throw TokenRefreshError.missingSession
        }
        if case .authenticated = refreshed.state(at: date) {
            return refreshed
        }
        guard rotationRetriesLeft > 0 else {
            throw TokenRefreshError.refreshInconclusive
        }
        return try await validSession(
            at: date,
            rejectedAccessToken: rejectedAccessToken,
            of: cook,
            rotationRetriesLeft: rotationRetriesLeft - 1
        )
    }

    /// Tells the server, then forgets the session on this device, even when the server can't be told. A session another
    /// server issued is neither sent nor forgotten, including one that is stored while this waits.
    public func signOut(revoking revoke: NativeRevokeOperation) async throws {
        if let session = try? await storedSession() {
            try? await revoke(session.refreshToken, session.clientID)
        }
        try await disconnect()
    }

    /// Forgets the session on this device, unless another server issued it.
    public func disconnect() async throws {
        refreshGeneration += 1
        rejectedRefreshToken = nil
        rejectionWasRevocation = false
        inFlightRefresh?.cancel()
        inFlightRefresh = nil
        inFlightRefreshID += 1
        guard await mayClearSession() else {
            return
        }
        try await vault.clearSession()
        try await vault.clearClientID()
    }

    /// The refresh token the server said was revoked, until the session is cleared or another token is refused.
    var revokedRefreshToken: String? {
        rejectionWasRevocation ? rejectedRefreshToken : nil
    }

    /// Forgets the session only while the stored one still has `refreshToken` and its server is still the chosen one, and
    /// says whether it did. A refresh in flight is left running, because it may be for a sign-in that came after. One for
    /// this session can't store its answer.
    func disconnect(refreshToken: String) async throws -> Bool {
        rejectedRefreshToken = nil
        rejectionWasRevocation = false
        guard isChosenServer(), try await vault.clearSession(withRefreshToken: refreshToken) else {
            return false
        }
        try await vault.clearClientID()
        return true
    }

    private func refreshedSession(from session: AuthSession, at date: Date) async throws -> AuthSession {
        let generation = refreshGeneration
        let refreshed = try await Self.value(of: inFlightRefresh ?? startRefresh(from: session, at: date))
        try ensureCurrentRefreshGeneration(generation)
        return refreshed
    }

    /// Starts the one refresh every caller waits for. It stores its own answer and retires itself, so it needs no caller
    /// to stay until the end.
    private func startRefresh(from session: AuthSession, at date: Date) -> Task<AuthSession, Error> {
        inFlightRefreshID += 1
        let id = inFlightRefreshID
        let generation = refreshGeneration
        let task = Task<AuthSession, Error> {
            // Retired before anyone hears the answer, so no later caller joins a refresh that already ended.
            defer { retireRefresh(id) }
            return try await finishRefresh(from: session, at: date, generation: generation)
        }
        inFlightRefresh = task
        keepRunning?(Task { _ = await task.result })
        return task
    }

    private func retireRefresh(_ id: Int) {
        if inFlightRefreshID == id {
            inFlightRefresh = nil
        }
    }

    private func finishRefresh(from session: AuthSession, at date: Date, generation: Int) async throws -> AuthSession {
        do {
            guard let refreshLock else {
                return try await sendAndStore(session, at: date, generation: generation)
            }
            // Store before releasing the lock, so the next coordinator to take it reads the rotated session.
            return try await refreshLock.withLock {
                // Another coordinator on this Keychain may have rotated while this one waited for the lock. Its session
                // is already stored, and writing it back could overwrite a newer one.
                if let stored = try await self.storedSession(), stored.refreshToken != session.refreshToken {
                    return stored
                }
                return try await self.sendAndStore(session, at: date, generation: generation)
            }
        } catch {
            guard TokenRefreshError.isPermanent(error), generation == refreshGeneration else {
                throw error
            }
            // The server revokes a refresh token the moment it is used. A writer the lock doesn't cover (a
            // coordinator built without it, or another process on this Keychain) may have rotated it first; if
            // the vault holds, or shortly holds, a different token, that session is the live one.
            if let stored = try await sessionRotatedElsewhere(than: session.refreshToken) {
                return stored
            }
            try ensureCurrentRefreshGeneration(generation)
            rejectedRefreshToken = session.refreshToken
            rejectionWasRevocation = OAuthErrorResponse.isUserRevocation(error)
            throw rejectionWasRevocation ? TokenRefreshError.sessionRevoked : TokenRefreshError.sessionExpired
        }
    }

    private func sendAndStore(_ session: AuthSession, at date: Date, generation: Int) async throws -> AuthSession {
        let refreshed = try await send(session, at: date)
        return try await store(refreshed, replacing: session.refreshToken, generation: generation)
    }

    private func send(_ session: AuthSession, at date: Date) async throws -> AuthSession {
        do {
            let response = try await refresh(session.clientID, session.refreshToken)
            return try session.rotated(with: response, receivedAt: date)
        } catch {
            // The stored client id may have been a guess. Try the other candidate once; only a success is kept.
            guard TokenRefreshError.isPermanent(error), let candidate = alternateClientID(session) else {
                throw error
            }
            let response = try await refresh(candidate, session.refreshToken)
            return try session.replacingClientID(candidate).rotated(with: response, receivedAt: date)
        }
    }

    /// Waits for `task` only as long as the caller isn't cancelled. `task.value` alone would keep a cancelled caller
    /// until the refresh ends.
    private static func value(of task: Task<AuthSession, Error>) async throws -> AuthSession {
        let (answers, answer) = AsyncThrowingStream.makeStream(of: AuthSession.self)
        Task { answer.yield(with: await task.result) }
        for try await session in answers {
            return session
        }
        throw CancellationError()
    }

    /// Stores the renewed session and returns it. A sign-out, another sign-in or a move to another server since
    /// `sentToken` was sent stands: then nothing is stored.
    private func store(_ session: AuthSession, replacing sentToken: String, generation: Int) async throws -> AuthSession {
        try ensureCurrentRefreshGeneration(generation)
        guard try await replaceStoredSession(with: session, madeFrom: sentToken, generation: generation) else {
            if await isSignedOut() {
                throw TokenRefreshError.missingSession
            }
            if isChosenServer(), let stored = try? await storedSession(), stored.refreshToken != sentToken {
                return stored
            }
            // They moved to another server, so this session is only good for the work under way.
            return session
        }
        try ensureCurrentRefreshGeneration(generation)
        try await vault.saveClientID(session.clientID)
        try ensureCurrentRefreshGeneration(generation)
        return session
    }

    /// False when Siri, another window or another server's sign-in has changed what is stored since `refreshToken` was read,
    /// or when the person has chosen another server.
    private func replaceStoredSession(with session: AuthSession, madeFrom refreshToken: String, generation: Int) async throws -> Bool {
        guard isChosenServer() else {
            return false
        }
        do {
            return try await vault.replaceSession(withRefreshToken: refreshToken, by: session)
        } catch {
            do {
                guard try await vault.loadSession()?.refreshToken == refreshToken else {
                    return false
                }
            } catch {
                // Nobody can say what is stored, so save below.
            }
            try ensureCurrentRefreshGeneration(generation)
            guard isChosenServer() else {
                return false
            }
            // The server has used the old token up, so not saving the new one would end the session.
            try await vault.saveSession(session)
            return true
        }
    }

    /// The session another writer stored in place of `sentToken`, waiting briefly for a write still in progress.
    private func sessionRotatedElsewhere(than sentToken: String) async throws -> AuthSession? {
        for attempt in 0...rotationSettleDelays.count {
            if attempt > 0 {
                let delay = rotationSettleDelays[attempt - 1]
                // Production sleeps directly: on Xcode 26, awaiting a defaulted stored sleep closure here aborted the
                // test process ("freed pointer was not the last allocation"). Tests pass their own.
                // Repro (suspected compiler bug, not confirmed or reported): Xcode 26.6 on macOS 26.6.2, CI runs
                // 41182776634 and 41184479923; an actor method that awaits a stored `@Sendable` async closure with a
                // default value inside a loop crashed `swift test --parallel` with signal 6. Untested on newer Xcode.
                if let sleep {
                    try await sleep(delay)
                } else {
                    try await Task.sleep(nanoseconds: delay)
                }
            }
            if let stored = try await storedSession(), stored.refreshToken != sentToken {
                return stored
            }
        }
        return nil
    }

    private func ensureCurrentRefreshGeneration(_ generation: Int) throws {
        guard generation == refreshGeneration else {
            throw CancellationError()
        }
    }
}
