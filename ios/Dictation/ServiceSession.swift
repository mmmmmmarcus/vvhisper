import Foundation

/// Provider credentials never enter the app. Only revocable, installation-scoped service sessions do.
actor ServiceSession {
    static let shared = ServiceSession()
    static var baseURL: URL? {
        guard let text = Bundle.main.object(forInfoDictionaryKey: "VVServiceURL") as? String,
              let url = URL(string: text), url.scheme == "https", url.host != nil,
              url.user == nil, url.password == nil, url.query == nil, url.fragment == nil else { return nil }
        return url
    }
    struct Grant: Codable { var token: String; var expiresAt: Double; var refreshToken: String? }
    private struct Saved: Codable { var origin: String; var grant: Grant }
    private var pending: Task<String, Error>?
    static let keychainService = "com.vvhisper.ios.service-session.v1"
    static let transport = URLSession(configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)
    private final class NoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    }
    static func store(_ grant: Grant) throws {
        guard let baseURL, !grant.token.isEmpty, grant.token.count < 8192,
              grant.expiresAt > Date().timeIntervalSince1970, grant.expiresAt < Date().timeIntervalSince1970 + 3600,
              let refresh = grant.refreshToken, !refresh.isEmpty, refresh.count < 8192 else { throw URLError(.userAuthenticationRequired) }
        let saved = Saved(origin: baseURL.absoluteString, grant: grant)
        try VoiceKeychain.save(String(decoding: JSONEncoder().encode(saved), as: UTF8.self), service: keychainService)
    }
    private static func saved() -> Saved? {
        guard let raw = VoiceKeychain.read(service: keychainService), let saved = try? JSONDecoder().decode(Saved.self, from: Data(raw.utf8)),
              saved.origin == baseURL?.absoluteString else { return nil }
        return saved
    }
    static func forgetSession() throws { try VoiceKeychain.remove(service: keychainService) }
    static var isEnrolled: Bool { saved()?.grant.refreshToken != nil }
    func token() async throws -> String {
        if let saved = Self.saved(), saved.grant.expiresAt > Date().timeIntervalSince1970 + 30 { return saved.grant.token }
        if let pending { return try await pending.value }
        let task = Task<String, Error> {
            guard let saved = Self.saved(), let refresh = saved.grant.refreshToken else { throw URLError(.userAuthenticationRequired) }
            var grant: Grant = try await Self.post("v1/session/refresh", body: ["refreshToken": refresh])
            grant.refreshToken = refresh
            try Self.store(grant); return grant.token
        }
        pending = task
        defer { pending = nil }
        return try await task.value
    }
    static func post<T: Decodable>(_ path: String, body: [String: String], token: String? = nil) async throws -> T {
        try await postBody(path, body: body, token: token)
    }
    static func postBody<T: Decodable, Body: Encodable>(_ path: String, body: Body, token: String? = nil) async throws -> T {
        guard let baseURL else { throw URLError(.unsupportedURL) }
        var request = URLRequest(url: baseURL.appendingPathComponent(path), timeoutInterval: 8)
        request.httpMethod = "POST"; request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        request.httpBody = try JSONEncoder().encode(body)
        let (data, response) = try await transport.data(for: request)
        guard let response = response as? HTTPURLResponse, response.statusCode == 200, data.count <= 100_000 else {
            if (response as? HTTPURLResponse)?.statusCode == 401 { throw URLError(.userAuthenticationRequired) }
            throw URLError(.badServerResponse)
        }
        return try JSONDecoder().decode(T.self, from: data)
    }
    private struct PolishBody: Encodable { var text: String; var dictionary: [String]; var operation = "polish" }
    static func polish(_ text: String, enabled: Bool, dictionary: [String] = []) async -> DictationPolisher.Result {
        guard enabled else { return .init(text: text, notice: nil) }
        do {
            let token = try await shared.token()
            struct Reply: Decodable { var text: String }
            let reply: Reply = try await postBody("v1/polish", body: PolishBody(text: text, dictionary: dictionary), token: token)
            try Task.checkCancellation()
            guard !reply.text.isEmpty, reply.text.count <= max(text.count * 3, text.count + 100) else { throw URLError(.cannotParseResponse) }
            return .init(text: reply.text, notice: nil)
        } catch {
            return .init(text: text, notice: "Polishing is unavailable. Kept the transcript.", failure: .other)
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
                let token = try await ServiceSession.shared.token()
                try Task.checkCancellation()
                guard self.generation == generation, let base = ServiceSession.baseURL,
                      var components = URLComponents(url: base.appendingPathComponent(refined ? "v1/asr/refined" : "v1/asr/live"), resolvingAgainstBaseURL: false) else { return }
                components.scheme = "wss"
                guard let url = components.url else { throw URLError(.badURL) }
                var request = URLRequest(url: url, timeoutInterval: 8)
                request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                let stream = SeedStreamingSession(onEvent: self.onEvent); self.stream = stream
                stream.start(request, appID: "", context: context, removeFillers: removeFillers, sentenceSilence: nil)
                for offset in stride(from: 0, to: self.buffer.count, by: 3200) { stream.appendPCM16(self.buffer.subdata(in: offset..<min(offset + 3200, self.buffer.count))) }
                self.buffer = Data()
                if self.ended { stream.finish() }
            } catch {
                guard !Task.isCancelled, self.generation == generation else { return }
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
