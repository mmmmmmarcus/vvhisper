import Foundation
import CryptoKit

enum VoiceRefreshSchedule {
    static let lifetime: TimeInterval = 12 * 3600

    // Global pool changes at 00:00 / 12:00 UTC (08:00 / 20:00 Beijing).
    static func window(at date: Date) -> (start: Date, next: Date) {
        let start = Date(timeIntervalSince1970: floor(date.timeIntervalSince1970 / lifetime) * lifetime)
        return (start, start.addingTimeInterval(lifetime))
    }
}

/// The Worker handles enrollment, usage and credentials. Media stays on provider sockets.
actor ServiceSession {
    static let shared = ServiceSession()
    static var baseURL: URL? {
        guard let text = Bundle.main.object(forInfoDictionaryKey: "VVServiceURL") as? String,
              let url = URL(string: text), url.scheme == "https", url.host != nil, url.path.isEmpty || url.path == "/",
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else { return nil }
        return url
    }
    struct Grant: Codable { var token: String; var expiresAt: Double; var signed: Bool? = nil }
    private struct Saved: Codable { var origin: String; var grant: Grant; var privateKey: Data }
    private var pending: Task<Saved, Error>?
    static let keychainService = "com.vvhisper.ios.service-session.v2"
    static let transport = URLSession(configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)
    final class NoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    }
    static func store(_ grant: Grant, key: P256.Signing.PrivateKey) throws {
        let now = Date().timeIntervalSince1970
        guard let baseURL, grant.signed == true, grant.token.utf8.count == 43, grant.expiresAt > now,
              grant.expiresAt <= now + 86520 else { throw URLError(.userAuthenticationRequired) }
        let saved = Saved(origin: baseURL.absoluteString, grant: grant, privateKey: key.rawRepresentation)
        try VoiceKeychain.save(String(decoding: JSONEncoder().encode(saved), as: UTF8.self), service: keychainService)
    }
    private static func saved() -> Saved? {
        guard let raw = VoiceKeychain.read(service: keychainService),
              let saved = try? JSONDecoder().decode(Saved.self, from: Data(raw.utf8)),
              saved.origin == baseURL?.absoluteString else { return nil }
        return saved
    }
    static var needsRenewal: Bool {
        get { VoiceConfiguration.defaults.bool(forKey: "voiceSessionRejected") }
        set { VoiceConfiguration.defaults.set(newValue, forKey: "voiceSessionRejected") }
    }
    static var isEnrolled: Bool { saved() != nil }
    func prepare() async throws { _ = try await directKeys(proactive: true) }
    private var lastWarmup = Date.distantPast
    func warmUp() async {
        let now = Date()
        guard Self.baseURL != nil, Self.isEnrolled,
              now.timeIntervalSince(lastWarmup) >= 30 || lastWarmup < VoiceRefreshSchedule.window(at: now).start ||
              lastWarmup > now else { return }
        lastWarmup = now
        do { try await prepare() }
        catch { DiagnosticLog.record(.warmupFailed, failure: .classify(error)) }
    }
    private func credentials(renewBefore: Double = 0) async throws -> Saved {
        guard let saved = Self.saved() else { throw URLError(.userAuthenticationRequired) }
        if !Self.needsRenewal, saved.grant.signed == true, saved.grant.expiresAt > max(renewBefore, Date().timeIntervalSince1970 + 30) { return saved }
        if let pending { return try await pending.value }
        let task = Task<Saved, Error> {
            struct Challenge: Decodable { let challenge: String }
            let key = try P256.Signing.PrivateKey(rawRepresentation: saved.privateKey)
            let value: Challenge = try await Self.post("v1/challenge", body: [:])
            let payload = Data(("vvhisper-renew-v2:" + value.challenge).utf8)
            let proof = try key.signature(for: payload).derRepresentation.base64EncodedString()
            let grant: Grant = try await Self.post("v1/session/renew", body: [
                "mode": "signed", "publicKey": key.publicKey.derRepresentation.base64EncodedString(),
                "challenge": value.challenge, "signature": proof])
            try Self.store(grant, key: key)
            return Saved(origin: saved.origin, grant: grant, privateKey: saved.privateKey)
        }
        pending = task
        defer { pending = nil }
        return try await task.value
    }
    static func sign(path: String, body: Data?, token: String, key: P256.Signing.PrivateKey) throws -> String {
        let timestamp = String(Int(Date().timeIntervalSince1970))
        let nonce = UUID().uuidString.replacingOccurrences(of: "-", with: "").lowercased()
        let hash = body.map { SHA256.hash(data: $0).map { String(format: "%02x", $0) }.joined() } ?? ""
        let payload = ["vvhisper-request-v2", token, timestamp, nonce, body == nil ? "GET" : "POST", "/" + path, hash]
            .joined(separator: "\n")
        let proof = try key.signature(for: Data(payload.utf8)).derRepresentation.base64EncodedString()
        return ["v2", token, timestamp, nonce, proof].joined(separator: ".")
    }
    func proof(path: String, body: Data? = nil) async throws -> String {
        let saved = try await credentials()
        try Task.checkCancellation()
        return try Self.sign(path: path, body: body, token: saved.grant.token, key: P256.Signing.PrivateKey(rawRepresentation: saved.privateKey))
    }
    static func post<T: Decodable>(_ path: String, body: [String: String], token: String? = nil) async throws -> T {
        try await send(path, data: JSONEncoder().encode(body), token: token)
    }
    static func send<T: Decodable>(_ path: String, data: Data, token: String? = nil) async throws -> T {
        guard let baseURL else { throw URLError(.unsupportedURL) }
        var request = URLRequest(url: baseURL.appendingPathComponent(path), timeoutInterval: 8)
        request.httpMethod = "POST"; request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        request.httpBody = data
        let (data, response) = try await transport.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode
        switch path {
        case "v1/direct-keys": DiagnosticLog.record(.leaseResponse, http: status)
        case "v1/enroll": DiagnosticLog.record(.enrollment, http: status)
        case "v1/session/renew": DiagnosticLog.record(.renewal, http: status)
        default: break
        }
        guard let response = response as? HTTPURLResponse, response.statusCode == 200, data.count <= 100_000 else {
            if status == 429 { throw ServiceError.quota }
            if status == 400 { throw ServiceError.invalidRequest }
            if status == 403 && path == "v1/quota" { throw URLError(.userAuthenticationRequired) }
            if status == 401 {
                if path == "v1/direct-keys" || path == "v1/session/renew" { needsRenewal = true }
                throw URLError(.userAuthenticationRequired)
            }
            throw URLError(.badServerResponse)
        }
        return try JSONDecoder().decode(T.self, from: data)
    }
    enum ServiceError: Error { case quota, invalidRequest }
    struct DirectKeys: Codable, Sendable {
        let seedKey: String
        let arkKey: String
        let expiresAt: Double
        func usable(at now: Double) -> Bool {
            // Cover a two-minute hold, its retry and polish without renewing mid-hold.
            expiresAt > now + 150 && expiresAt <= now + VoiceRefreshSchedule.lifetime + 30 &&
                [seedKey, arkKey].allSatisfy { !$0.isEmpty && $0.utf8.count <= 4096 &&
                    $0.utf8.allSatisfy { (33...126).contains($0) } }
        }
    }
    private struct CachedKeys: Codable {
        let origin: String
        let installation: Data
        let keys: DirectKeys
        var slot: Int?
    }
    private static let leaseService = "com.vvhisper.ios.direct-lease.v1"
    // Remember only a fingerprint. A late rejection of a retired shard cannot
    // invalidate a fresh key already written by the other process.
    private static func fingerprint(_ seed: String) -> Data { Data(SHA256.hash(data: Data(seed.utf8))) }
    static func rejected(_ seed: String) {
        VoiceConfiguration.defaults.set(fingerprint(seed), forKey: "rejectedSpeechKeyDigest")
    }
    private var fetching: Task<DirectKeys, Error>?
    func directKeys(proactive: Bool = false) async throws -> DirectKeys {
        guard let saved = Self.saved() else { throw URLError(.userAuthenticationRequired) }
        let installation = Data(SHA256.hash(data: saved.privateKey))
        let now = Date()
        let slot = Int(VoiceRefreshSchedule.window(at: now).start.timeIntervalSince1970)
        // A hold can start on a still-valid lease while the host or keyboard rotates it.
        if let raw = VoiceKeychain.read(service: Self.leaseService),
           let cache = try? JSONDecoder().decode(CachedKeys.self, from: Data(raw.utf8)),
           !Self.needsRenewal, cache.origin == saved.origin, cache.installation == installation,
           Self.fingerprint(cache.keys.seedKey) != VoiceConfiguration.defaults.data(forKey: "rejectedSpeechKeyDigest"),
           cache.keys.usable(at: now.timeIntervalSince1970), !proactive || cache.slot == slot {
            return cache.keys
        }
        if let fetching { return try await fetching.value }
        let task = Task {
            let current = try await credentials(renewBefore: Double(slot) + VoiceRefreshSchedule.lifetime - 1)
            guard current.privateKey == saved.privateKey else { throw CancellationError() }
            let key = try P256.Signing.PrivateKey(rawRepresentation: current.privateKey)
            func request(_ body: Data) async throws -> DirectKeys {
                let path = "v1/direct-keys"
                let proof = try Self.sign(path: path, body: body, token: current.grant.token, key: key)
                return try await Self.send(path, data: body, token: proof)
            }
            let keys: DirectKeys
            do { keys = try await request(JSONEncoder().encode(["slot": slot])) }
            catch ServiceError.invalidRequest {
                // Older Workers accept only an empty signed body.
                keys = try await request(Data("{}".utf8))
            }
            guard keys.usable(at: Date().timeIntervalSince1970) else { throw URLError(.badServerResponse) }
            let cache = CachedKeys(origin: current.origin, installation: installation, keys: keys, slot: slot)
            try VoiceKeychain.save(String(decoding: JSONEncoder().encode(cache), as: UTF8.self), service: Self.leaseService)
            if Self.needsRenewal { Self.needsRenewal = false }
            return keys
        }
        fetching = task
        defer { fetching = nil }
        return try await task.value
    }
    static func polish(_ text: String, enabled: Bool, dictionary: [String] = [], translate: Bool = false) async -> DictationPolisher.Result {
        do {
            let keys = try await shared.directKeys()
            try Task.checkCancellation()
            return await DictationPolisher.polish(text, enabled: enabled, key: keys.arkKey,
                                                   dictionary: dictionary, translate: translate)
        } catch {
            return .init(text: text, notice: translate ? "Translation is unavailable. Kept the transcript." : "Polishing is unavailable. Kept the transcript.", failure: .classify(error))
        }
    }
}

@MainActor final class DirectSpeechStream: KeyboardSpeechStream {
    var admission: Task<Void, Error>?
    private let loadKeys: @Sendable () async throws -> ServiceSession.DirectKeys
    private let onEvent: @Sendable (SeedStreamingSession.Event) -> Void
    private var task: Task<Void, Never>?
    private var stream: SeedStreamingSession?
    private var buffer = Data()
    private var ended = false
    private(set) var requiresActivation = false
    var waitingForKeys: Bool { task != nil && stream == nil }
    private var generation = UUID()
    init(onEvent: @escaping @Sendable (SeedStreamingSession.Event) -> Void,
         loadKeys: @escaping @Sendable () async throws -> ServiceSession.DirectKeys = { try await ServiceSession.shared.directKeys() }) {
        self.onEvent = onEvent; self.loadKeys = loadKeys
    }
    static func request(refined: Bool, key: String) -> URLRequest {
        SeedStreamingSession.request(accessKey: key, appID: "", resourceID: "volc.seedasr.sauc.duration",
            endpoint: refined ? SeedStreamFrame.nostreamEndpoint : SeedStreamFrame.endpoint)
    }
    func start(_ providerRequest: URLRequest, appID: String, context: String?, removeFillers: Bool, twoPass: Bool) {
        cancel(); ended = false; requiresActivation = false
        let generation = generation
        let refined = providerRequest.url?.lastPathComponent == "bigmodel_nostream"
        task = Task { [weak self] in
            guard let self else { return }
            do {
                guard let admission = self.admission else { throw ServiceSession.ServiceError.invalidRequest }
                try await admission.value
                try Task.checkCancellation()
                let keys = try await self.loadKeys()
                try Task.checkCancellation()
                guard self.generation == generation else { return }
                let request = Self.request(refined: refined, key: keys.seedKey)
                let stream = SeedStreamingSession { [onEvent = self.onEvent, seed = keys.seedKey] event in
                    if case .failed(.auth) = event { ServiceSession.rejected(seed) }
                    onEvent(event)
                }
                self.stream = stream
                DiagnosticLog.record(refined ? .refinedConnecting : .liveConnecting)
                stream.start(request, appID: "", context: context, removeFillers: removeFillers, twoPass: twoPass && !refined)
                for offset in stride(from: 0, to: self.buffer.count, by: 3200) { stream.appendPCM16(self.buffer.subdata(in: offset..<min(offset + 3200, self.buffer.count))) }
                self.buffer = Data()
                if self.ended { stream.finish() }
            } catch {
                guard !Task.isCancelled, self.generation == generation else { return }
                self.requiresActivation = DictationFailureKind.classify(error) == .auth
                DiagnosticLog.record(.authorizationFailed, failure: .classify(error))
                self.onEvent(.failed(DictationFailureKind.classify(error)))
            }
        }
    }
    func appendPCM16(_ pcm: Data) {
        guard !ended else { return }
        if let stream { stream.appendPCM16(pcm) }
        else if buffer.count + pcm.count <= KeyboardVoiceSession.Budget.audioBytes { buffer.append(pcm) }
        else { cancel(); onEvent(.failed(.other)) }
    }
    func finish() { ended = true; stream?.finish() }
    func cancel() { generation = UUID(); task?.cancel(); task = nil; stream?.cancel(); stream = nil; buffer = Data(); ended = true }
}
