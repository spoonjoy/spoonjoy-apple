import Foundation

public actor FileBackedTokenVault: TokenVault {
    private struct Snapshot: Codable, Equatable {
        var clientID: String?
        var session: AuthSession?
    }

    /// The app, each window and Siri make vaults of their own on the one file, so an actor alone doesn't keep them apart.
    private static let changeLock = NSLock()

    private let fileURL: URL
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    public init(fileURL: URL) {
        self.fileURL = fileURL
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
    }

    public func loadClientID() async throws -> String? {
        try snapshot().clientID
    }

    public func saveClientID(_ clientID: String) async throws {
        try change { $0.clientID = clientID }
    }

    public func clearClientID() async throws {
        try change { $0.clientID = nil }
    }

    public func loadSession() async throws -> AuthSession? {
        try snapshot().session
    }

    public func saveSession(_ session: AuthSession) async throws {
        try change { $0.session = session }
    }

    public func replaceSession(withRefreshToken refreshToken: String, by session: AuthSession) async throws -> Bool {
        try Self.changeLock.withLock {
            var stored = try snapshot()
            guard stored.session?.refreshToken == refreshToken else {
                return false
            }
            stored.session = session
            try save(stored)
            return true
        }
    }

    public func clearSession() async throws {
        try change { $0.session = nil }
    }

    /// Every change rewrites the whole file, so saving a client ID could bring back a session cleared meanwhile.
    private func change(_ edit: (inout Snapshot) -> Void) throws {
        try Self.changeLock.withLock {
            var stored = try snapshot()
            edit(&stored)
            try save(stored)
        }
    }

    private func snapshot() throws -> Snapshot {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return Snapshot()
        }
        let data = try Data(contentsOf: fileURL)
        if data.isEmpty {
            return Snapshot()
        }
        return try decoder.decode(Snapshot.self, from: data)
    }

    private func save(_ snapshot: Snapshot) throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let data = try encoder.encode(snapshot)
        try data.write(to: fileURL, options: [.atomic, .completeFileProtection])
    }

    public func clearSession(withRefreshToken refreshToken: String) async throws -> Bool {
        try Self.changeLock.withLock {
            var stored = try snapshot()
            guard stored.session?.refreshToken == refreshToken else {
                return false
            }
            stored.session = nil
            try save(stored)
            return true
        }
    }
}
