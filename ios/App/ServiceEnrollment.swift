import CryptoKit
import DeviceCheck
import Foundation

/// Enrollment is host-only. The keyboard renews 12-hour access using an installation key in the shared Keychain.
actor ServiceEnrollment {
    private static let shared = ServiceEnrollment()
    private var pending: Task<Void, Error>?
    static func prepare() async throws { try await shared.enroll() }
    private func enroll() async throws {
        guard ServiceSession.baseURL != nil else { return }
        if ServiceSession.isEnrolled {
            await ProSubscription.shared.refresh()
            try await ServiceSession.shared.prepare()
            return
        }
        if let pending { return try await pending.value }
        let task = Task {
            let attest = DCAppAttestService.shared
            guard attest.isSupported else { throw URLError(.userAuthenticationRequired) }
            struct Challenge: Decodable { var challenge: String }
            let challenge: Challenge = try await ServiceSession.post("v1/challenge", body: [:])
            let key = P256.Signing.PrivateKey()
            let publicKey = key.publicKey.derRepresentation.base64EncodedString()
            let binding = "vvhisper-enroll-v3:" + challenge.challenge + ":" + publicKey
            let keyID = try await attest.generateKey()
            let proof = try await attest.attestKey(keyID, clientDataHash: Data(SHA256.hash(data: Data(binding.utf8))))
            let grant: ServiceSession.Grant = try await ServiceSession.post("v1/enroll", body: ["mode": "metered", "challenge": challenge.challenge, "keyId": keyID, "publicKey": publicKey, "attestation": proof.base64EncodedString()])
            try ServiceSession.store(grant, key: key)
            await ProSubscription.shared.refresh()
            try await ServiceSession.shared.prepare()
        }
        pending = task; defer { pending = nil }
        try await task.value
    }
}
