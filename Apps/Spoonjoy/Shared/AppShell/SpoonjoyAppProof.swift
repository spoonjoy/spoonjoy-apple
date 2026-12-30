import DeviceCheck
import Foundation
import SpoonjoyCore
import Synchronization

/// One `AppProof` per server, shared by the sign-in screen, which gets it ready, and the sign-ins, which send it.
enum SpoonjoyAppProof {
    private static let made = Mutex<[URL: AppProof]>([:])

    static func forServer(_ baseURL: URL) -> AppProof {
        made.withLock { made in
            if let proof = made[baseURL] {
                return proof
            }
            let proof = AppProof(baseURL: baseURL, attester: SystemAppAttester())
            made[baseURL] = proof
            return proof
        }
    }
}

private struct SystemAppAttester: AppAttester {
    var isSupported: Bool { DCAppAttestService.shared.isSupported }

    func makeKey() async throws -> String {
        try await DCAppAttestService.shared.generateKey()
    }

    func attest(_ key: String, hash: Data) async throws -> Data {
        try await DCAppAttestService.shared.attestKey(key, clientDataHash: hash)
    }

    func sign(_ key: String, hash: Data) async throws -> Data {
        try await DCAppAttestService.shared.generateAssertion(key, clientDataHash: hash)
    }
}
