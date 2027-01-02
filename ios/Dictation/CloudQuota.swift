import Foundation

/// One signed admission per hold, shared by live, refinement and retry. Only
/// identifiers and capped counts cross this boundary, never editor contents.
@MainActor enum CloudQuota {
    struct Request: Encodable {
        var action: String
        var id: String?
        var units: Int?
        var app: String?
        var subscription: String?
        var sandbox: Bool?
    }
    struct Snapshot: Codable {
        let used: Int
        let reset: Double
        let pro: Bool
        let allowed: Bool?
    }
    struct Pending: Codable { let id: String; var units: Int }
    static let snapshotKey = "voiceQuotaSnapshot.v1"
    private static let pendingName = "voice-quota-pending.json"
    private static var tail: Task<Void, Never>?

    @discardableResult static func send(_ input: Request) async throws -> Snapshot {
        let path = "v1/quota"
        let data = try JSONEncoder().encode(input)
        let proof = try await ServiceSession.shared.proof(path: path, body: data)
        let state: Snapshot = try await ServiceSession.send(path, data: data, token: proof)
        guard (0...500).contains(state.used) else { throw URLError(.badServerResponse) }
        VoiceConfiguration.defaults.set(try JSONEncoder().encode(state), forKey: snapshotKey)
        return state
    }

    private static func drain() async throws {
        guard let pending = VoiceIPC.read(pendingName, as: Pending.self) else { return }
        try await send(Request(action: "finish", id: pending.id, units: pending.units))
        VoiceIPC.remove(pendingName)
    }

    static func begin(_ uuid: UUID) -> Task<Void, Error> {
        let id = uuid.uuidString.lowercased().replacingOccurrences(of: "-", with: "")
        let previous = tail
        let admission = Task<Void, Error> {
            await previous?.value
            try await drain()
            try VoiceIPC.write(Pending(id: id, units: 0), to: pendingName)
            let result = try await send(Request(action: "begin", id: id))
            guard result.allowed == true else { throw ServiceSession.ServiceError.quota }
        }
        tail = Task { _ = await admission.result }
        return admission
    }

    static func finish(_ uuid: UUID, units: Int = 0) {
        guard ServiceSession.baseURL != nil else { return }
        let id = uuid.uuidString.lowercased().replacingOccurrences(of: "-", with: "")
        // Save completed usage synchronously before the extension can suspend.
        if let item = VoiceIPC.read(pendingName, as: Pending.self), item.id == id {
            try? VoiceIPC.write(Pending(id: id, units: min(500, max(0, units))), to: pendingName)
        }
        let previous = tail
        tail = Task {
            await previous?.value
            guard VoiceIPC.read(pendingName, as: Pending.self)?.id == id else { return }
            try? await drain()
        }
    }
}
