import Foundation
import CryptoKit

/// Provider credentials never enter the app. Only revocable, installation-scoped service sessions do.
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
    static var isEnrolled: Bool { saved() != nil }
    func prepare() async throws { _ = try await credentials() }
    private func credentials() async throws -> Saved {
        guard let saved = Self.saved() else { throw URLError(.userAuthenticationRequired) }
        if saved.grant.signed == true, saved.grant.expiresAt > Date().timeIntervalSince1970 + 30 { return saved }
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
        case "v1/enroll": DiagnosticLog.record(.enrollment, http: status)
        case "v1/session/renew": DiagnosticLog.record(.renewal, http: status)
        default: break
        }
        guard let response = response as? HTTPURLResponse, response.statusCode == 200, data.count <= 100_000 else {
            if (response as? HTTPURLResponse)?.statusCode == 401 { throw URLError(.userAuthenticationRequired) }
            throw URLError(.badServerResponse)
        }
        return try JSONDecoder().decode(T.self, from: data)
    }
    private struct PolishBody: Encodable { var text: String; var dictionary: [String]; var operation: String }
    static func polish(_ text: String, enabled: Bool, dictionary: [String] = [], translate: Bool = false) async -> DictationPolisher.Result {
        guard enabled else { return .init(text: text, notice: nil) }
        do {
            let data = try JSONEncoder().encode(PolishBody(text: text, dictionary: translate ? [] : dictionary,
                                                          operation: translate ? "translate" : "polish"))
            let token = try await shared.proof(path: "v1/polish", body: data)
            try Task.checkCancellation()
            struct Reply: Decodable { var text: String }
            let reply: Reply = try await send("v1/polish", data: data, token: token)
            try Task.checkCancellation()
            guard !reply.text.isEmpty, reply.text.count <= max(text.count * (translate ? 8 : 3), text.count + 100) else { throw URLError(.cannotParseResponse) }
            return .init(text: reply.text, notice: nil)
        } catch {
            return .init(text: text, notice: translate ? "Translation is unavailable. Kept the transcript." : "Polishing is unavailable. Kept the transcript.", failure: .other)
        }
    }
}

@MainActor final class BrokerSpeechStream: KeyboardSpeechStream {
    private let onEvent: @Sendable (SeedStreamingSession.Event) -> Void
    private var task: Task<Void, Never>?
    private var stream: SeedStreamingSession?
    private var buffer = Data()
    private var ended = false
    private var generation = UUID()
    init(onEvent: @escaping @Sendable (SeedStreamingSession.Event) -> Void) { self.onEvent = onEvent }
    func start(_ providerRequest: URLRequest, appID: String, context: String?, removeFillers: Bool, sentenceSilence: Int?) {
        cancel(); ended = false
        let generation = generation
        let refined = providerRequest.url?.lastPathComponent == "bigmodel_nostream"
        task = Task { [weak self] in
            guard let self else { return }
            do {
                let path = refined ? "v1/asr/refined" : "v1/asr/live"
                let token = try await ServiceSession.shared.proof(path: path)
                try Task.checkCancellation()
                guard self.generation == generation, let base = ServiceSession.baseURL,
                      var components = URLComponents(url: base.appendingPathComponent(path), resolvingAgainstBaseURL: false) else { return }
                components.scheme = "wss"
                guard let url = components.url else { throw URLError(.badURL) }
                var request = URLRequest(url: url, timeoutInterval: 8)
                request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                let stream = SeedStreamingSession(onEvent: self.onEvent); self.stream = stream
                DiagnosticLog.record(refined ? .refinedConnecting : .liveConnecting)
                stream.start(request, appID: "", context: context, removeFillers: removeFillers, sentenceSilence: nil)
                for offset in stride(from: 0, to: self.buffer.count, by: 3200) { stream.appendPCM16(self.buffer.subdata(in: offset..<min(offset + 3200, self.buffer.count))) }
                self.buffer = Data()
                if self.ended { stream.finish() }
            } catch {
                guard !Task.isCancelled, self.generation == generation else { return }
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
