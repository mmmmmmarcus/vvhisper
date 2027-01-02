import Foundation

@MainActor protocol KeyboardSpeechStream: AnyObject {
    func start(_ request: URLRequest, appID: String, context: String?, removeFillers: Bool, twoPass: Bool)
    var waitingForKeys: Bool { get }
    var requiresActivation: Bool { get }
    func appendPCM16(_ pcm: Data)
    func finish()
    func cancel()
}
extension KeyboardSpeechStream {
    var waitingForKeys: Bool { false }
    var requiresActivation: Bool { false }
}
extension SeedStreamingSession: KeyboardSpeechStream {}

/// Cloud recognition lives in the keyboard, without a host recording session.
/// The controller still owns document validation and committing marked text.
@MainActor final class KeyboardVoiceSession {
    struct Configuration {
        var seedKey: String
        // Build 36 control for comparison tests. All three shipped modes use one live stream.
        var parallelBaseline = false
        var twoPass: Bool { !parallelBaseline && polish.mode != .fastest }
        var appID = ""
        var arkKey: String?
        var polish = DictationPolishSettings()
        var output = DictationOutputSettings()
        var publicService = false
        static func load() -> Self? {
            if ServiceSession.baseURL != nil {
                return Self(seedKey: "", appID: "", arkKey: "", polish: .load(), output: .load(), publicService: true)
            }
            #if DEBUG
            guard let seed = SeedKeychain.read(), !seed.isEmpty else {
                return Self(seedKey: "", polish: .load(), output: .load(), publicService: true)
            }
            return Self(seedKey: seed, arkKey: ArkPolishKeychain.read(), polish: .load(), output: .load())
            #else
            return nil
            #endif
        }
    }
    /// "Text first, better later" (2026-11-25): short fixed budgets after release.
    enum Budget {
        /// Release → wait for the accurate nostream final, then use the live final or latest partial.
        static let refinement: TimeInterval = 1.5
        /// Release → longest wait when neither stream has produced any usable text.
        static let recognition: TimeInterval = 5
        /// One retry of the buffered utterance on a fresh nostream session.
        static let retry: TimeInterval = 6
        /// Ordinary polishing; past this the unpolished text commits and the late result is dropped.
        static let polish: TimeInterval = 3
        /// 120 s (the hold limit) of 16 kHz mono PCM16, kept in memory for the retry only.
        static let audioBytes = 3_840_000
    }
    typealias StreamFactory = (@escaping @Sendable (SeedStreamingSession.Event) -> Void) -> KeyboardSpeechStream
    private enum Source { case live, refined, retry }
    private let capture: KeyboardAudioCapture
    private let configuration: () -> Configuration?
    var admission: Task<Void, Error>?
    private let factory: StreamFactory
    private func makeStream(_ onEvent: @escaping @Sendable (SeedStreamingSession.Event) -> Void) -> KeyboardSpeechStream {
        let stream = factory(onEvent)
        (stream as? DirectSpeechStream)?.admission = admission
        return stream
    }
    private let cloudAvailable: () -> Bool
    private let polishLoad: @Sendable (URLRequest) async throws -> (Data, URLResponse)
    private let recents: DictationRecentStore
    private let timings: DictationTimingStore
    private let clock: () -> Date
    private let polisher = DictationPolishSession()
    private var settings: Configuration?
    private(set) var activeID: UUID?
    private var handledID: UUID?
    private var translating = false
    private var finishing = false
    private var polishing = false
    private var receivedAudio = false
    private var lastFrameAt: Date?
    private var hasNonzeroPCM = false
    private var signalBytes = 0
    private static let signalThreshold = 3200 // 100 ms of frames above approximately -50 dBFS
    private var retried = false
    private var liveRestarted = false
    private var liveGeneration = UUID()
    private var startedAt = Date.distantPast
    private var releasedAt: Date?
    private var refinementDeadline = Date.distantFuture
    private var recognitionDeadline = Date.distantFuture
    private var polishDeadline = Date.distantFuture
    private var polishStartedAt: Date?
    private var polishSource = ""
    private var stream: KeyboardSpeechStream?
    private var refinement: KeyboardSpeechStream?
    private var retry: KeyboardSpeechStream?
    private var latest = "", latestRefined = "", latestRetry = ""
    private var liveFinal: String?, refinedFinal: String?
    private var needsActivation = false
    private var failure: DictationFailureKind?
    /// This utterance's PCM, only for a retry after both streams failed. Never persisted.
    private var audioBuffer = Data()
    private var audioOverflow = false
    private var timing: DictationTiming?
    /// A delivered final's metrics wait for the keyboard's commit acknowledgement.
    private var deliveredTiming: (id: UUID, record: DictationTiming, releasedAt: Date?)?
    /// Coalesced delivery on the next main turn avoids reentrancy into command/commit.
    var onReplyAvailable: (() -> Void)?
    private var notificationPending = false
    private var pendingReply: VoiceReply? {
        didSet {
            guard pendingReply != nil, !notificationPending else { return }
            notificationPending = true
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.notificationPending = false
                guard let reply = self.pendingReply, let notify = self.onReplyAvailable else { return }
                notify()
                // Remote editors often acknowledge insertText one frame later.
                // Recheck only this unacknowledged final, then leave slow hosts
                // to the regular watchdog. Never force a commit on a timer.
                guard reply.isFinal, self.pendingReply != nil else { return }
                for _ in 0..<2 {
                    try? await Task.sleep(for: .milliseconds(16))
                    guard self.pendingReply?.id == reply.id,
                          self.pendingReply?.updatedAt == reply.updatedAt else { return }
                    self.onReplyAvailable?()
                }
            }
        }
    }
    private var speculativeSource: String?
    private var speculativeResult: DictationPolisher.Result?
    private var speculativeStartedAt: Date?
    private var speculativeCompletedAt: Date?
    private var speculativeAttempted = false
    private(set) var level: VoiceLevel?

    init(capture: KeyboardAudioCapture, configuration: @escaping () -> Configuration? = { .load() },
         makeStream: @escaping StreamFactory = {
             if ServiceSession.baseURL != nil { return DirectSpeechStream(onEvent: $0) }
             return SeedStreamingSession(onEvent: $0)
         },
         cloudAvailable: @escaping () -> Bool = { ServiceSession.isEnrolled },
         polishLoad: @escaping @Sendable (URLRequest) async throws -> (Data, URLResponse) = { try await DictationPolisher.session.data(for: $0) },
         recents: DictationRecentStore = .init(fileURL: nil), timings: DictationTimingStore = .init(fileURL: nil),
         clock: @escaping () -> Date = { Date() }) {
        self.capture = capture; self.configuration = configuration; self.factory = makeStream; self.polishLoad = polishLoad
        self.cloudAvailable = cloudAvailable
        self.recents = recents; self.timings = timings; self.clock = clock
        capture.onAudio = { [weak self] id, data, rms in self?.audio(id: id, data: data, rms: rms) }
        capture.onFailure = { [weak self] id, message in
            DiagnosticLog.record(.captureFailed)
            self?.fail(id: id, message: message) }
    }
    func command(_ command: VoiceCommand, translate: Bool = false, at time: Date? = nil) {
        let now = time ?? clock()
        switch command.phase {
        case .recording:
            if handledID == command.id { return }
            cancel(); handledID = command.id
            guard let settings = configuration() else {
                pendingReply = VoiceReply(id: command.id, text: "", isFinal: true, error: "Speech recognition is unavailable in this build."); return
            }
            guard !settings.publicService || cloudAvailable() else {
                pendingReply = VoiceReply(id: command.id, text: "", isFinal: true,
                                          error: "Open vvhisper to activate voice input.", requiresActivation: true); return
            }
            self.settings = settings; activeID = command.id; startedAt = now
            timing = DictationTiming(date: now)
            timing?.packetMilliseconds = SeedStreamFrame.audioPacketBytes / 32
            // Dispatch to WebKit before building requests. Its messages arrive
            // on the main actor, but a detached view can fail synchronously.
            DiagnosticLog.record(.captureStarted)
            capture.start(id: command.id)
            guard activeID == command.id else { return }
            openStreams(id: command.id, settings: settings)
            self.settings?.seedKey = ""
        case .finish:
            guard activeID == command.id, !finishing else { return }
            translating = translate
            capture.stop(); level = nil; finishing = true
            releasedAt = now
            timing?.captureStopped = Self.seconds(clock(), since: now)
            refinementDeadline = now.addingTimeInterval(Budget.refinement)
            // Keep the original buffered live stream through cold renewal, including
            // short holds. Leave room for one replay and polish within finalWait.
            let waiting = stream?.waitingForKeys == true || refinement?.waitingForKeys == true
            if waiting { DiagnosticLog.record(.waitingForKeys) }
            recognitionDeadline = now.addingTimeInterval(waiting ? 12 : Budget.recognition)
            timing?.hold = Self.seconds(now, since: startedAt)
            guard receivedAudio else {
                DiagnosticLog.record(.noAudio)
                let notice = now.timeIntervalSince(startedAt) >= 1 ? "Microphone did not start. Reopen the keyboard and try again." : nil
                finishReply(text: "", notice: notice, empty: true); return
            }
            if let lastFrameAt, now.timeIntervalSince(lastFrameAt) >= 1 { DiagnosticLog.record(.inputStalled) }
            if !hasNonzeroPCM { DiagnosticLog.record(.silentInput) }
            stream?.finish(); refinement?.finish()
            speculate(at: now)
            resolve(at: now)
        case .cancel:
            if activeID == command.id || pendingReply?.id == command.id { cancel() }
        }
    }
    func tick(at time: Date? = nil) {
        let now = time ?? clock()
        guard let id = activeID else { return }
        if !finishing {
            restartLiveIfNeeded(id: id)
            if now.timeIntervalSince(startedAt) > 120 { fail(id: id, message: "Dictation reached its two-minute limit.") }
        } else if polishing {
            guard now >= polishDeadline else { return }
            // Commit the unpolished text now; the cancelled request can never replace it.
            DiagnosticLog.record(.polishTimeout)
            polisher.cancel()
            timing?.polish = .timedOut; timing?.polishDuration = polishStartedAt.map { Self.seconds(now, since: $0) }
            finishReply(text: settings?.output.finalize(polishSource) ?? polishSource, notice: translating ? "Translation timed out. Kept the transcript." : nil)
        } else { resolve(at: now) }
    }
    // The remote editor may acknowledge a write on a later run-loop turn.
    // Keep the final reply available until DictationTextSession finishes its commit.
    var reply: VoiceReply? { pendingReply }
    func acknowledge(_ reply: VoiceReply) {
        guard pendingReply?.id == reply.id, pendingReply?.updatedAt == reply.updatedAt else { return }
        pendingReply = nil
        if reply.isFinal, var delivered = deliveredTiming, delivered.id == reply.id {
            if let releasedAt = delivered.releasedAt { delivered.record.committed = Self.seconds(clock(), since: releasedAt) }
            deliveredTiming = nil; timings.append(delivered.record)
        }
    }
    private func openStreams(id: UUID, settings: Configuration) {
        let live = makeLiveStream(id: id)
        stream = live
        live.start(SeedStreamingSession.request(accessKey: settings.seedKey, appID: settings.appID, resourceID: ""), appID: settings.appID, context: nil, removeFillers: true, twoPass: settings.twoPass)
        guard settings.parallelBaseline else {
            switch settings.polish.mode {
            case .fastest: DiagnosticLog.record(.modeFastest)
            case .balanced: DiagnosticLog.record(.modeBalanced)
            case .polished: DiagnosticLog.record(.modePolished)
            }
            return
        }
        let accurate = makeStream { [weak self] event in Task { @MainActor in self?.event(event, id: id, source: .refined) } }
        refinement = accurate
        accurate.start(SeedStreamingSession.request(accessKey: settings.seedKey, appID: settings.appID, resourceID: "", endpoint: SeedStreamFrame.nostreamEndpoint), appID: settings.appID, context: nil, removeFillers: true, twoPass: settings.twoPass)
    }
    private func makeLiveStream(id: UUID) -> KeyboardSpeechStream {
        let generation = UUID()
        liveGeneration = generation
        return makeStream { [weak self] event in
            Task { @MainActor in
                guard let self, self.liveGeneration == generation else { return }
                self.event(event, id: id, source: .live)
            }
        }
    }
    /// A failed live socket must not leave an otherwise healthy hold final-only.
    /// Retry once while held, replaying this hold's PCM so results remain cumulative.
    /// If both sockets failed, retain the existing bounded retry after release.
    private func restartLiveIfNeeded(id: UUID) {
        guard stream == nil, !liveRestarted,
              failure?.retryable == true, !audioOverflow, !audioBuffer.isEmpty,
              let settings, let key = configuration()?.seedKey, settings.publicService || !key.isEmpty else { return }
        liveRestarted = true
        if !settings.parallelBaseline { failure = nil }
        let fresh = makeLiveStream(id: id)
        stream = fresh; liveFinal = nil
        fresh.start(SeedStreamingSession.request(accessKey: key, appID: settings.appID, resourceID: ""),
                    appID: settings.appID, context: nil, removeFillers: true, twoPass: settings.twoPass)
        var offset = 0
        while offset < audioBuffer.count {
            let end = min(offset + SeedStreamFrame.audioPacketBytes, audioBuffer.count)
            fresh.appendPCM16(audioBuffer.subdata(in: offset..<end))
            offset = end
        }
    }
    private func audio(id: UUID, data: Data, rms: Double) {
        guard activeID == id, !finishing, !data.isEmpty, data.count <= 16384, data.count.isMultiple(of: 2), rms.isFinite else { return }
        let now = clock()
        if !receivedAudio { DiagnosticLog.record(.firstAudio); receivedAudio = true; timing?.micLive = Self.seconds(now, since: startedAt) }
        lastFrameAt = now
        if !hasNonzeroPCM { hasNonzeroPCM = data.contains { $0 != 0 } }
        if hasNonzeroPCM, rms >= 0.0032, signalBytes < Self.signalThreshold {
            signalBytes += data.count
            if signalBytes >= Self.signalThreshold { DiagnosticLog.record(.signalDetected) }
        }
        if !audioOverflow {
            if audioBuffer.count + data.count <= Budget.audioBytes { audioBuffer.append(data) }
            else { audioOverflow = true; audioBuffer = Data() }
        }
        stream?.appendPCM16(data); refinement?.appendPCM16(data)
        if level == nil || now.timeIntervalSince(level!.updatedAt) >= 0.05 {
            level = VoiceLevel(id: id, value: VoiceLevel.normalizedRMS(rms), updatedAt: now)
        }
    }
    private func event(_ event: SeedStreamingSession.Event, id: UUID, source: Source) {
        guard activeID == id, !polishing else { return }
        let now = clock()
        switch event {
        case .partial(let result):
            guard result.text.nonempty != nil else { return }
            switch source {
            case .live:
                if latest.isEmpty { DiagnosticLog.record(.liveFirstText) }
                if timing?.firstText == nil, !result.text.isEmpty { timing?.firstText = Self.seconds(now, since: startedAt) }
                latest = result.text; pendingReply = VoiceReply(id: id, text: result.text, isFinal: false)
            case .refined: latestRefined = result.text
            case .retry: latestRetry = result.text
            }
        case .final(let result):
            let empty = result?.text.nonempty == nil
            switch source {
            case .live: DiagnosticLog.record(empty ? .liveEmpty : .liveFinal)
            case .refined: DiagnosticLog.record(empty ? .refinedEmpty : .refinedFinal)
            case .retry: DiagnosticLog.record(empty ? .retryEmpty : .retryFinal)
            }
            if timing?.firstText == nil, let result, !result.text.isEmpty { timing?.firstText = Self.seconds(now, since: startedAt) }
            let elapsed = releasedAt.map { Self.seconds(now, since: $0) }
            switch source {
            case .live: liveFinal = result?.text.nonempty ?? latest; timing?.liveFinal = elapsed
            case .refined: refinedFinal = result?.text.nonempty ?? latestRefined; timing?.refinedFinal = elapsed
            case .retry: retry = nil; complete(result?.text.nonempty ?? latestRetry.nonempty ?? bestRecognized ?? "", path: .retry, at: now); return
            }
            if finishing { speculate(at: now); resolve(at: now) }
        case .failed(let kind):
            // Provider auth/quota errors cannot be repaired by opening the app.
            let failedStream = source == .live ? stream : (source == .refined ? refinement : retry)
            if kind == .auth && failedStream?.requiresActivation == true { needsActivation = true }
            switch source {
            case .live: DiagnosticLog.record(.liveFailed, failure: kind)
            case .refined: DiagnosticLog.record(.refinedFailed, failure: kind)
            case .retry: DiagnosticLog.record(.retryFailed, failure: kind)
            }
            // Keep the most specific class; transport noise must not hide a key or quota error.
            if failure == nil || failure == .other { failure = kind }
            switch source {
            case .live: stream?.cancel(); stream = nil
            case .refined: refinement?.cancel(); refinement = nil
            case .retry: retry = nil; giveUp(kind); return
            }
            if finishing { speculate(at: now); resolve(at: now) }
            else if stream == nil, refinement == nil, let failure, !failure.retryable { fail(id: id, message: failure.recognitionMessage, kind: failure) }
            // Otherwise keep recording: the buffered utterance is retried after release.
        }
    }
    /// Chooses the recognized text after release. Called on stream events and ticks.
    private func resolve(at now: Date) {
        guard activeID != nil, finishing, !polishing else { return }
        if let retry {
            if now >= recognitionDeadline { retry.cancel(); self.retry = nil; giveUp(.timeout) }
            return
        }
        // An empty final ends its own stream only. The other stream may still have text in flight.
        if let text = refinedFinal?.nonempty { complete(text, path: .refined, at: now); return }
        if refinedFinal != nil || refinement == nil {
            if let text = liveFinal?.nonempty { complete(text, path: .live, at: now); return }
            if liveFinal != nil || (stream == nil && refinedFinal != nil) {
                if let text = bestRecognized { complete(text, path: .partial, at: now) }
                else if let failure { giveUp(failure) }
                else if signalBytes >= Self.signalThreshold, !audioOverflow, !retried {
                    // Successful but blank finals bypass the transport failure path.
                    recover(at: now, emptyFinals: true)
                } else { complete("", path: .live, at: now) }
                return
            }
        }
        let streamsDead = stream == nil && refinement == nil
        if !streamsDead, now < refinementDeadline { return }
        if refinement != nil && refinedFinal == nil { timing?.refinedTimedOut = true }
        if let text = liveFinal?.nonempty { complete(text, path: .live, at: now); return }
        if stream != nil, let text = latest.nonempty { complete(text, path: .partial, at: now); return }
        // The live stream died or is silent: wait a little longer for anything usable,
        // then resend the full buffer rather than keep a truncated partial.
        if !streamsDead, now < recognitionDeadline { return }
        recover(at: now)
    }
    /// Both streams failed or stalled: resend the buffered utterance once to a fresh nostream session.
    private func recover(at now: Date, emptyFinals: Bool = false) {
        let kind = failure ?? .timeout
        guard let id = activeID, !retried, kind.retryable, !audioOverflow, !audioBuffer.isEmpty, let settings,
              let key = configuration()?.seedKey, settings.publicService || !key.isEmpty else { giveUp(kind); return }
        DiagnosticLog.record(.retryStarted)
        retried = true; timing?.retried = true; timing?.error = failure
        stream?.cancel(); refinement?.cancel(); stream = nil; refinement = nil
        let fresh = makeStream { [weak self] event in Task { @MainActor in self?.event(event, id: id, source: .retry) } }
        retry = fresh
        fresh.start(SeedStreamingSession.request(accessKey: key, appID: settings.appID, resourceID: "", endpoint: SeedStreamFrame.nostreamEndpoint),
                    appID: settings.appID, context: nil, removeFillers: !emptyFinals, twoPass: false)
        var offset = 0
        while offset < audioBuffer.count {
            let end = min(offset + SeedStreamFrame.audioPacketBytes, audioBuffer.count)
            fresh.appendPCM16(audioBuffer.subdata(in: offset..<end)); offset = end
        }
        fresh.finish()
        audioBuffer = Data()
        recognitionDeadline = now.addingTimeInterval(Budget.retry)
    }
    /// Keep the best text heard so far; only a hold with no text at all shows a classified error.
    private func giveUp(_ kind: DictationFailureKind) {
        guard let id = activeID else { return }
        if failure == nil || failure == .other { failure = kind }
        timing?.error = failure
        if let text = bestRecognized { complete(text, path: .partial, at: clock()) }
        else { fail(id: id, message: (failure ?? kind).recognitionMessage, kind: failure ?? kind) }
    }
    private var bestRecognized: String? {
        refinedFinal?.nonempty ?? liveFinal?.nonempty ?? latest.nonempty ?? latestRefined.nonempty ?? latestRetry.nonempty
    }
    private func complete(_ text: String, path: DictationTiming.Path, at now: Date) {
        guard activeID != nil, finishing, !polishing, let settings else { return }
        stream?.cancel(); refinement?.cancel(); retry?.cancel(); stream = nil; refinement = nil; retry = nil
        audioBuffer = Data()
        timing?.path = path
        if let releasedAt { timing?.recognition = Self.seconds(now, since: releasedAt) }
        let clean = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else {
            let stalled = lastFrameAt.map { (releasedAt ?? now).timeIntervalSince($0) >= 1 } ?? false
            let notice = stalled || !hasNonzeroPCM
                ? "No microphone signal. Reopen the keyboard and check your audio input."
                : "No speech recognized. Try again."
            finishReply(text: "", notice: notice, empty: true); return
        }
        polishing = true; polishSource = clean
        if !translating {
            let skip: DictationTiming.Polish? = !settings.polish.enabled ? .disabled
                : (settings.polish.dictionary.isEmpty && DictationShortText.skipsPolishing(clean)) ? .skippedShort : nil
            if let skip { timing?.polish = skip; finishReply(text: settings.output.finalize(clean)); return }
        }
        guard let id = activeID else { return }
        pendingReply = VoiceReply(id: id, text: clean, isFinal: false, polishing: true)
        if speculativeSource == clean {
            polishStartedAt = speculativeStartedAt
            polishDeadline = (speculativeStartedAt ?? now).addingTimeInterval(Budget.polish)
            timing?.speculation = "reused"
            if let result = speculativeResult { acceptPolish(result, completedAt: speculativeCompletedAt) }
            else { tick(at: now) }
        } else {
            if speculativeSource != nil { timing?.speculation = "discarded" }
            polisher.cancel(); speculativeSource = nil; speculativeResult = nil
            polishStartedAt = now
            polishDeadline = now.addingTimeInterval(Budget.polish)
            startPolish(clean, id: id, settings: settings)
        }
    }
    /// At most one speculative request, only after release and on a live final.
    /// The result stays private until recognition selects exactly the same source.
    private func speculate(at now: Date) {
        guard settings?.parallelBaseline == true, finishing, !translating, !polishing, !speculativeAttempted, refinedFinal == nil,
              let id = activeID, let settings, let final = liveFinal else { return }
        let clean = final.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty, settings.polish.enabled && (!settings.polish.dictionary.isEmpty || !DictationShortText.skipsPolishing(clean)),
              settings.publicService || settings.arkKey?.isEmpty == false else { return }
        speculativeAttempted = true; speculativeSource = clean; speculativeStartedAt = now
        timing?.speculation = "started"
        startPolish(clean, id: id, settings: settings)
    }
    private func startPolish(_ text: String, id: UUID, settings: Configuration) {
        DiagnosticLog.record(.polishStarted)
        polisher.start(text: text, settings: settings.polish, key: settings.arkKey, publicService: settings.publicService, translate: translating, load: polishLoad) { [weak self] result in
            guard let self, self.activeID == id, self.finishing else { return }
            if self.polishing { self.acceptPolish(result) }
            else { self.speculativeResult = result; self.speculativeCompletedAt = self.clock() }
        }
    }
    private func acceptPolish(_ result: DictationPolisher.Result, completedAt: Date? = nil) {
        guard polishing, let settings else { return }
        let now = clock()
        // A completion queued at the deadline must not beat the budget watchdog.
        let completed = completedAt ?? now
        guard completed < polishDeadline else { tick(at: now); return }
        if let polishStartedAt { timing?.polishDuration = Self.seconds(completed, since: polishStartedAt) }
        DiagnosticLog.record(.polishFinished, failure: result.failure)
        timing?.polish = result.failure != nil ? .failed : .polished
        if let failure = result.failure, timing?.error == nil { timing?.error = failure }
        finishReply(text: translating && result.failure == nil ? result.text : settings.output.finalize(result.text), notice: result.notice)
    }
    private func finishReply(text: String, notice: String? = nil, empty: Bool = false) {
        guard let id = activeID else { return }
        let now = clock()
        if !text.isEmpty { DiagnosticLog.record(.textReady, path: timing?.path); recents.record(text, at: now) }
        else if receivedAudio { DiagnosticLog.record(.noSpeech) }
        if var record = timing {
            if empty { record.path = .empty }
            if let releasedAt { record.textReady = Self.seconds(now, since: releasedAt) }
            deliveredTiming = (id, record, releasedAt)
            timing = nil
        }
        let units = text.isEmpty ? 0 : WeeklyDictation.units(polishSource)
        reset(); pendingReply = VoiceReply(id: id, text: text, isFinal: true, notice: notice, sourceUnits: units)
    }
    private func fail(id: UUID, message: String, kind: DictationFailureKind? = nil) {
        guard activeID == id else { return }
        if var record = timing {
            DiagnosticLog.record(.failed, failure: kind)
            record.path = .failed; record.error = kind ?? record.error
            timing = nil; timings.append(record)
        }
        let denied = needsActivation || (capture as? WebAudioCapture)?.permissionDenied == true
        reset(); pendingReply = VoiceReply(id: id, text: "", isFinal: true, error: message,
                                           requiresActivation: denied ? true : nil)
    }
    /// Cancellation after release (dismissal, field change, typing, IPC timeout) keeps
    /// the best in-flight text in recent results. A cancel while still recording discards.
    func cancel() {
        if activeID != nil, finishing, let settings, let text = (polishing ? polishSource.nonempty : nil) ?? bestRecognized {
            recents.record(settings.output.finalize(text), at: clock())
        }
        if activeID != nil, var record = timing { record.path = .cancelled; timings.append(record) }
        timing = nil
        if let delivered = deliveredTiming { deliveredTiming = nil; timings.append(delivered.record) }
        reset()
    }
    private func reset() {
        // Invalidate before stopping; synchronous stop callbacks cannot resurrect this hold.
        needsActivation = false
        activeID = nil; capture.stop(); stream?.cancel(); refinement?.cancel(); retry?.cancel(); polisher.cancel()
        stream = nil; refinement = nil; retry = nil; settings = nil; pendingReply = nil; level = nil
        translating = false; finishing = false; polishing = false; receivedAudio = false; retried = false
        lastFrameAt = nil; hasNonzeroPCM = false; signalBytes = 0
        liveRestarted = false; liveGeneration = UUID()
        latest = ""; latestRefined = ""; latestRetry = ""; liveFinal = nil; refinedFinal = nil; failure = nil
        audioBuffer = Data(); audioOverflow = false; timing = nil
        releasedAt = nil; polishStartedAt = nil; polishSource = ""
        speculativeSource = nil; speculativeResult = nil; speculativeStartedAt = nil; speculativeCompletedAt = nil; speculativeAttempted = false
        refinementDeadline = .distantFuture; recognitionDeadline = .distantFuture; polishDeadline = .distantFuture
    }
    private static func seconds(_ now: Date, since start: Date) -> Double {
        (max(0, now.timeIntervalSince(start)) * 1000).rounded() / 1000
    }
    isolated deinit { capture.stop(); stream?.cancel(); refinement?.cancel(); retry?.cancel(); polisher.cancel() }
}
private extension String { var nonempty: String? { trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : self } }
