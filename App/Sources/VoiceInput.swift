import AVFoundation
import ETCore
import Observation
import Speech
import UIKit

/// One-tap dictation with on-device speech recognition (SPEC §6.3). Audio
/// never leaves the device. Partial text is published live; `stop()`
/// returns the final text.
///
/// Apple's recognizer ends a recognition after a pause or roughly 30–60 s
/// of speech, and may start its next transcript from scratch. Like the
/// system dictation, this keeps everything: finished stretches are kept in
/// `committed`, and a new recognition task is started on the same audio
/// stream whenever one ends while the user is still dictating.
///
/// A call, Siri or another app that takes the microphone stops it, and the
/// words go to the owner. Another microphone (AirPods come or go) stops
/// the engine too: it listens again in the new format.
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

    /// Text from finished recognitions.
    @ObservationIgnored private var committed = ""
    /// The live transcript of the current recognition.
    @ObservationIgnored private var current = ""
    @ObservationIgnored private var recognizer: SFSpeechRecognizer?
    @ObservationIgnored private var contextualStrings: [String] = []
    @ObservationIgnored private var languageModel: SFSpeechLanguageModel.Configuration?
    @ObservationIgnored private var engine: AVAudioEngine?
    /// The request the audio tap feeds; swapped when a recognition restarts.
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

    /// The language dictation uses (the custom name model is built for it).
    static var locale: Locale {
        SFSpeechRecognizer(locale: Locale.current) != nil ? Locale.current : Locale(identifier: "en-US")
    }

    /// `languageModel`: the custom name model (Vocabulary), if built.
    /// `handOver`: gets the words when the mic stops without a tap: the
    /// time limit on a forgotten mic, or `finish()`. Hand them over as after
    /// a tap on stop.
    func start(contextualStrings: [String], languageModel: SFSpeechLanguageModel.Configuration?,
               handOver: @escaping @MainActor (String) async -> Void) async {
        guard state == .idle else { return }
        error = nil
        text = ""
        committed = ""
        current = ""
        restarts = RecognitionRestarts()
        guard await Self.requestPermissions() else {
            error = "E.T. needs Microphone and Speech Recognition access. Turn them on in Settings → E.T."
            return
        }
        guard let recognizer = SFSpeechRecognizer(locale: Self.locale),
              recognizer.supportsOnDeviceRecognition else {
            error = "On-device dictation isn't available for this language. Use the keyboard's mic instead."
            return
        }
        self.recognizer = recognizer
        self.contextualStrings = contextualStrings
        self.languageModel = languageModel
        Vocabulary.shared.permissionGranted()

        let engine = AVAudioEngine()
        do {
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .measurement, options: .duckOthers)
            try session.setActive(true, options: .notifyOthersOnDeactivation)
            let input = engine.inputNode
            let format = input.outputFormat(forBus: 0)
            // No sound comes in: a call has the microphone, or there is none
            // (a simulator). A tap on such an input ends the app.
            guard format.sampleRate > 0, format.channelCount > 0 else {
                error = "No microphone now. Does a call or another app use it?"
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
        // Long dictation shouldn't let the screen auto-lock and cut it off.
        UIApplication.shared.isIdleTimerDisabled = true
        startRecognition()

        // Cap a forgotten mic. Its words still go to the owner.
        safetyStop = Task {
            try? await Task.sleep(for: .seconds(600))
            guard !Task.isCancelled else { return }
            await self.finish()
        }
    }

    /// Stops listening, as a tap on stop would, and hands the words to the
    /// owner. For when its screen goes away: the stop button goes with it.
    func finish() async {
        guard state == .listening, let handOver else { return }
        await handOver(await stop())
    }

    /// What stops the engine from outside: an interruption (a call, Siri,
    /// another app takes the microphone) or a new input format.
    private func watch(_ engine: AVAudioEngine) {
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: AVAudioSession.interruptionNotification, object: AVAudioSession.sharedInstance(),
                               queue: .main, using: Self.onInterruption { [weak self] in
                Task { @MainActor in await self?.finish() }
            }),
            center.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine,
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

    /// Starts a recognition task fed by the running audio tap.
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
            // Ended by a pause or the length limit; keep listening.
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
        UIApplication.shared.isIdleTimerDisabled = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    // The audio tap and recognizer callbacks run on background threads.
    // Closures written inside this @MainActor class would inherit main-actor
    // isolation and trap there, so they are built in nonisolated helpers.

    nonisolated private static func tapBlock(_ sink: RequestSink) -> AVAudioNodeTapBlock {
        { buffer, _ in sink.append(buffer) }
    }

    nonisolated private static func onNotification(_ act: @escaping @Sendable () -> Void) -> @Sendable (Notification) -> Void {
        { _ in act() }
    }

    nonisolated private static func onInterruption(_ began: @escaping @Sendable () -> Void) -> @Sendable (Notification) -> Void {
        { note in
            let type = (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt).flatMap(AVAudioSession.InterruptionType.init)
            if type == .began { began() }
        }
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
        return await AVAudioApplication.requestRecordPermission()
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
