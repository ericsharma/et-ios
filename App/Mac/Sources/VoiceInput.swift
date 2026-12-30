import AVFoundation
import ETCore
import Observation
import Speech

/// Dictation with the Mac's on-device speech recognition, as on iOS: audio
/// never leaves the Mac. Partial text is published live; `stop()` returns
/// the final text.
///
/// Apple's recognizer ends a recognition after a pause or roughly 30–60 s
/// of speech; finished stretches are kept in `committed` and a new
/// recognition is started on the same audio while the user still dictates.
/// Another microphone (AirPods come or go) stops the engine: it listens
/// again in the new format.
@MainActor @Observable
final class VoiceInput {
    enum State: Equatable {
        case idle
        case listening
        case stopping
    }

    private(set) var state: State = .idle
    /// Everything heard so far, updated as the user speaks.
    private(set) var text = ""
    /// Set when dictation can't start (permissions, no on-device model).
    var error: String?

    @ObservationIgnored private var committed = ""
    @ObservationIgnored private var current = ""
    @ObservationIgnored private var recognizer: SFSpeechRecognizer?
    @ObservationIgnored private var contextualStrings: [String] = []
    @ObservationIgnored private var languageModel: SFSpeechLanguageModel.Configuration?
    @ObservationIgnored private var engine: AVAudioEngine?
    @ObservationIgnored private let sink = RequestSink()
    @ObservationIgnored private var task: SFSpeechRecognitionTask?
    /// Bumped per recognition task, so late callbacks from an old task are ignored.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var restarts = RecognitionRestarts()
    @ObservationIgnored private var finalResult: CheckedContinuation<Void, Never>?
    @ObservationIgnored private var safetyStop: Task<Void, Never>?
    /// The owner's hand-over, from `start`, for a stop without a tap.
    @ObservationIgnored private var handOver: (@MainActor (String) async -> Void)?
    @ObservationIgnored private var observers: [any NSObjectProtocol] = []

    static var locale: Locale {
        SFSpeechRecognizer(locale: Locale.current) != nil ? Locale.current : Locale(identifier: "en-US")
    }

    /// `contextualStrings`: names the recognizer should prefer (sessions, machines).
    /// `languageModel`: the custom name model (Vocabulary), if built.
    /// `handOver`: gets the words when the mic stops without a click: the
    /// time limit on a forgotten mic, or `finish()`. Hand them over as after
    /// a click on stop.
    func start(contextualStrings: [String], languageModel: SFSpeechLanguageModel.Configuration?,
               handOver: @escaping @MainActor (String) async -> Void) async {
        guard state == .idle else { return }
        error = nil
        text = ""
        committed = ""
        current = ""
        restarts = RecognitionRestarts()
        guard await Self.requestPermissions() else {
            error = "E.T. needs Microphone and Speech Recognition access: System Settings → Privacy & Security."
            return
        }
        guard let recognizer = SFSpeechRecognizer(locale: Self.locale), recognizer.supportsOnDeviceRecognition else {
            error = "On-device dictation isn't available for this language."
            return
        }
        self.recognizer = recognizer
        self.contextualStrings = contextualStrings
        self.languageModel = languageModel
        Vocabulary.shared.permissionGranted()

        let engine = AVAudioEngine()
        do {
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            // A Mac mini has no microphone. A tap on such an input ends the app.
            guard format.sampleRate > 0, format.channelCount > 0 else {
                error = "No microphone. Connect one, or choose one in System Settings → Sound."
                cleanUp()
                return
            }
            input.installTap(onBus: 0, bufferSize: 1024, format: format, block: Self.tapBlock(sink))
            engine.prepare()
            try engine.start()
        } catch {
            self.error = "Couldn't start the microphone: \(error.localizedDescription)"
            cleanUp()
            return
        }
        self.engine = engine
        self.handOver = handOver
        watch(engine)
        state = .listening
        startRecognition()

        // Cap a forgotten mic. Its words still go to the owner.
        safetyStop = Task {
            try? await Task.sleep(for: .seconds(600))
            guard !Task.isCancelled else { return }
            await self.finish()
        }
    }

    /// Stops listening, as a click on stop would, and hands the words to the
    /// owner. For when its screen goes away: the stop button goes with it.
    func finish() async {
        guard state == .listening, let handOver else { return }
        await handOver(await stop())
    }

    /// A new input format stops the engine from outside.
    private func watch(_ engine: AVAudioEngine) {
        observers = [
            NotificationCenter.default.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine,
                                                   queue: .main, using: Self.onNotification { [weak self] in
                Task { @MainActor in self?.restartInput() }
            }),
        ]
    }

    /// Another microphone: the engine stopped itself. Listen again in the new
    /// format, in a new recognition (the old one had the old format); with
    /// no microphone now, stop and hand the words over.
    private func restartInput() {
        guard state == .listening, let engine else { return }
        engine.stop()
        let input = engine.inputNode
        input.removeTap(onBus: 0)
        commit()
        task?.cancel()
        startRecognition()
        let format = input.outputFormat(forBus: 0)
        if format.sampleRate > 0, format.channelCount > 0 {
            input.installTap(onBus: 0, bufferSize: 1024, format: format, block: Self.tapBlock(sink))
            engine.prepare()
            if (try? engine.start()) != nil { return }
        }
        Task { await finish() }
    }

    private func startRecognition() {
        guard let recognizer else { return }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
        request.contextualStrings = contextualStrings
        if let languageModel { request.customizedLanguageModel = languageModel }
        sink.set(request)
        generation += 1
        let generation = generation
        restarts.start(at: Date())
        task = recognizer.recognitionTask(with: request, resultHandler: Self.resultHandler { [weak self] transcript, isFinal, failure in
            Task { @MainActor in
                self?.update(generation: generation, transcript: transcript, isFinal: isFinal, failure: failure)
            }
        })
    }

    /// `failure`: the recognition ended with this error.
    private func update(generation: Int, transcript: String?, isFinal: Bool, failure: String?) {
        guard generation == self.generation else { return }
        if let transcript {
            if !transcript.isEmpty { restarts.heard() }
            // The recognizer sometimes starts over within one task after a
            // pause; keep what it had instead of letting it vanish.
            if !current.isEmpty, transcript.count < current.count / 2,
               !transcript.lowercased().hasPrefix(current.lowercased().prefix(transcript.count)) {
                commit()
            }
            current = transcript
        }
        if isFinal { commit() }
        text = [committed, current].filter { !$0.isEmpty }.joined(separator: " ")

        guard isFinal || failure != nil else { return }
        switch state {
        case .listening:
            commit()
            if restarts.ended(at: Date()) { return startRecognition() }
            gaveUp(failure)
        case .stopping:
            finalResult?.resume()
            finalResult = nil
        case .idle:
            break
        }
    }

    /// Each recognition ends at once with no words (RecognitionRestarts):
    /// stop with the words heard so far, and say why.
    private func gaveUp(_ failure: String?) {
        error = "Dictation stopped: speech recognition doesn't work now" + (failure.map { " (\($0))" } ?? "") + ". Try again later."
        Task { await finish() }
    }

    private func commit() {
        let piece = current.trimmingCharacters(in: .whitespaces)
        if !piece.isEmpty { committed = committed.isEmpty ? piece : committed + " " + piece }
        current = ""
    }

    /// Stops listening and returns the final text (empty if nothing heard).
    func stop() async -> String {
        guard state == .listening else { return "" }
        state = .stopping
        safetyStop?.cancel()
        engine?.stop()
        engine?.inputNode.removeTap(onBus: 0)
        sink.endAudio()
        // Wait briefly for the recognizer's final pass over the last words.
        await withCheckedContinuation { continuation in
            finalResult = continuation
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                self.finalResult?.resume()
                self.finalResult = nil
            }
        }
        commit()
        let result = committed
        cleanUp()
        return result
    }

    private func cleanUp() {
        task?.cancel()
        task = nil
        sink.set(nil)
        engine = nil
        recognizer = nil
        handOver = nil
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        generation += 1
        state = .idle
    }

    // The audio tap and recognizer callbacks run on background threads, so
    // their closures are built in nonisolated helpers (see the iOS version).

    nonisolated private static func tapBlock(_ sink: RequestSink) -> AVAudioNodeTapBlock {
        { buffer, _ in sink.append(buffer) }
    }

    nonisolated private static func onNotification(_ act: @escaping @Sendable () -> Void) -> @Sendable (Notification) -> Void {
        { _ in act() }
    }

    nonisolated private static func resultHandler(
        _ update: @escaping @Sendable (_ transcript: String?, _ isFinal: Bool, _ failure: String?) -> Void
    ) -> (SFSpeechRecognitionResult?, (any Error)?) -> Void {
        { result, error in
            update(result?.bestTranscription.formattedString, result?.isFinal == true, error?.localizedDescription)
        }
    }

    nonisolated private static func requestPermissions() async -> Bool {
        let speech = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0 == .authorized) }
        }
        guard speech else { return false }
        return await AVCaptureDevice.requestAccess(for: .audio)
    }
}

/// Holds the current recognition request for the audio thread.
private final class RequestSink: @unchecked Sendable {
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?

    func set(_ request: SFSpeechAudioBufferRecognitionRequest?) {
        let old = lock.withLock { () -> SFSpeechAudioBufferRecognitionRequest? in
            defer { self.request = request }
            return self.request
        }
        old?.endAudio()
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        lock.withLock { request }?.append(buffer)
    }

    func endAudio() {
        lock.withLock { request }?.endAudio()
    }
}
