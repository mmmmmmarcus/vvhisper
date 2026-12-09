import CryptoKit
import DeviceCheck
import Foundation

/// Enrollment is host-only. Extensions receive a revocable service refresh token through Keychain.
actor ServiceEnrollment {
    private static let shared = ServiceEnrollment()
    private var pending: Task<Void, Error>?
    static func prepare() async throws { try await shared.enroll() }
    private func enroll() async throws {
        guard ServiceSession.baseURL != nil else { return }
        if ServiceSession.isEnrolled {
            do { _ = try await ServiceSession.shared.token(); return }
            catch let error as URLError where error.code == .userAuthenticationRequired { try ServiceSession.forgetSession() }
        }
        if let pending { return try await pending.value }
        let task = Task {
            let attest = DCAppAttestService.shared
            guard attest.isSupported else { throw URLError(.userAuthenticationRequired) }
            struct Challenge: Decodable { var challenge: String }
            let challenge: Challenge = try await ServiceSession.post("v1/challenge", body: [:])
            let keyID = try await attest.generateKey()
            let proof = try await attest.attestKey(keyID, clientDataHash: Data(SHA256.hash(data: Data(challenge.challenge.utf8))))
            let grant: ServiceSession.Grant = try await ServiceSession.post("v1/enroll", body: ["challenge": challenge.challenge, "keyId": keyID, "attestation": proof.base64EncodedString()])
            try ServiceSession.store(grant)
        }
        pending = task; defer { pending = nil }
        try await task.value
    }
}
