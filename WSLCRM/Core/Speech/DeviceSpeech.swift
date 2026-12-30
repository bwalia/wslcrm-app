import AVFoundation
import os
import Speech

/// Apple's speech recognition, on the device only.
///
/// - iOS 26 and later: `SpeechAnalyzer` with the dictation model. The app can download that model itself.
/// - Before that, and as the second choice: `SFSpeechRecognizer`, which works offline only once the person's keyboard
///   dictation has brought the files. It is never allowed to use Apple's servers.
///
/// Nothing here belongs to the main actor: Apple calls back on its own threads.
struct DeviceSpeech: SpeechService {
    func isAllowed() async -> Bool {
        guard await AVAudioApplication.requestRecordPermission() else { return false }
        return await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { @Sendable status in
                continuation.resume(returning: status == .authorized)
            }
        }
    }

    func sessions() async -> [any SpeechSession] {
        let wanted = SpeechLanguage.candidates()
        var found: [any SpeechSession] = []
        if #available(iOS 26.0, *), let session = await AnalyzerSession.ready(for: wanted) { found.append(session) }
        if let session = RecognizerSession.ready(for: wanted) { found.append(session) }
        return found
    }

    func download() async throws -> Bool {
        guard #available(iOS 26.0, *) else { return false }
        return try await AnalyzerSession.download(for: SpeechLanguage.candidates())
    }
}

// MARK: - iOS 26 and later

@available(iOS 26.0, *)
final class AnalyzerSession: SpeechSession, @unchecked Sendable {
    private let transcriber: DictationTranscriber
    private let analyzer: SpeechAnalyzer
    private let source: any SpeechSource
    private let progress = SpeechProgress()
    private var input: AsyncStream<AnalyzerInput>.Continuation?
    private var results: Task<Void, Never>?

    init(locale: Locale, source: any SpeechSource = Microphone()) {
        transcriber = Self.transcriber(for: locale)
        analyzer = SpeechAnalyzer(modules: [transcriber])
        self.source = source
    }

    private static func transcriber(for locale: Locale) -> DictationTranscriber {
        DictationTranscriber(locale: locale, preset: .progressiveLongDictation)
    }

    /// A session in the best English that is already on the device, or nil. The status decides: the list of installed
    /// languages also names ones this app hasn't asked for yet, and may not name one that has only just arrived.
    static func ready(for wanted: [Locale]) async -> AnalyzerSession? {
        let installed = SpeechLanguage.choose(wanted, from: await DictationTranscriber.installedLocales)
        let offered = SpeechLanguage.choose(wanted, from: await DictationTranscriber.supportedLocales)
        for locale in [installed, offered].compactMap({ $0 }) {
            if await AssetInventory.status(forModules: [transcriber(for: locale)]) == .installed {
                return AnalyzerSession(locale: locale)
            }
        }
        return nil
    }

    /// Downloads the best English there is for this device. The files come from Apple and are shared by every app.
    static func download(for wanted: [Locale]) async throws -> Bool {
        guard let locale = SpeechLanguage.choose(wanted, from: await DictationTranscriber.supportedLocales) else {
            return false
        }
        // An app may hold only a few languages: let go of one the person has moved on from.
        for held in await AssetInventory.reservedLocales where !SpeechLanguage.isSame(held, locale) {
            _ = await AssetInventory.release(reservedLocale: held)
        }
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber(for: locale)]) {
            try await request.downloadAndInstall()
        }
        return true
    }

    func start(heard: @escaping @Sendable (String) -> Void, ended: @escaping @Sendable () -> Void) async throws {
        guard let format = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [transcriber]) else {
            throw SpeechProblem.notSetUp
        }
        let (audio, input) = AsyncStream<AnalyzerInput>.makeStream()
        self.input = input
        results = Task { [transcriber, progress] in
            do {
                for try await result in transcriber.results {
                    heard(progress.add(String(result.text.characters), isFinal: result.isFinal))
                }
            } catch {
                // What was heard before the fault is kept; `ended` tells the screen.
            }
            progress.finish()
            ended()
        }
        try await analyzer.start(inputSequence: audio)
        try source.start(as: format) { input.yield(AnalyzerInput(buffer: $0)) }
    }

    func finish() async -> String {
        source.stop()
        input?.finish()
        let closing = Task { [analyzer] in try? await analyzer.finalizeAndFinishThroughEndOfInput() }
        if await !progress.isFinished(within: .seconds(3)) {
            closing.cancel()
            await analyzer.cancelAndFinishNow()
        }
        results?.cancel()
        return progress.text
    }

    func cancel() {
        source.stop()
        input?.finish()
        results?.cancel()
        Task { [analyzer] in await analyzer.cancelAndFinishNow() }
    }
}

// MARK: - Before iOS 26

final class RecognizerSession: SpeechSession, @unchecked Sendable {
    private let recognizer: SFSpeechRecognizer
    private let request = SFSpeechAudioBufferRecognitionRequest()
    private let source: any SpeechSource
    private let progress = SpeechProgress()
    private var task: SFSpeechRecognitionTask?

    init(recognizer: SFSpeechRecognizer, source: any SpeechSource = Microphone()) {
        self.recognizer = recognizer
        self.source = source
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.addsPunctuation = true
    }

    /// A session in the first English this device can turn into text by itself, or nil. The recognizer is made afresh
    /// each time: one made before the files arrived goes on saying it can't.
    static func ready(for wanted: [Locale]) -> RecognizerSession? {
        for locale in wanted {
            if let recognizer = SFSpeechRecognizer(locale: locale), recognizer.supportsOnDeviceRecognition,
               recognizer.isAvailable {
                return RecognizerSession(recognizer: recognizer)
            }
        }
        return nil
    }

    func start(heard: @escaping @Sendable (String) -> Void, ended: @escaping @Sendable () -> Void) async throws {
        try source.start(as: nil) { [weak self] in self?.request.append($0) }
        task = recognizer.recognitionTask(with: request) { @Sendable [progress] result, error in
            if let result {
                // Each result is the whole text so far.
                heard(progress.replace(with: result.bestTranscription.formattedString))
            }
            if error != nil || result?.isFinal == true {
                progress.finish()
                ended()
            }
        }
    }

    func finish() async -> String {
        source.stop()
        request.endAudio()
        if await !progress.isFinished(within: .seconds(2)) { task?.finish() }
        return progress.text
    }

    func cancel() {
        source.stop()
        request.endAudio()
        task?.cancel()
    }
}

/// What a session has heard, shared between Apple's threads and ours.
private final class SpeechProgress: Sendable {
    private let state = OSAllocatedUnfairLock(initialState: (words: HeardWords(), isFinished: false))

    var text: String { state.withLock { $0.words.text } }

    func add(_ words: String, isFinal: Bool) -> String {
        state.withLock {
            $0.words.add(words, isFinal: isFinal)
            return $0.words.text
        }
    }

    func replace(with words: String) -> String { add(words, isFinal: false) }

    func finish() { state.withLock { $0.isFinished = true } }

    func isFinished(within limit: Duration) async -> Bool {
        let end = ContinuousClock.now + limit
        while ContinuousClock.now < end {
            if state.withLock({ $0.isFinished }) { return true }
            try? await Task.sleep(for: .milliseconds(30))
        }
        return state.withLock { $0.isFinished }
    }
}

// MARK: - Sound

/// Where the sound comes from: the microphone, or a recording in a test.
protocol SpeechSource: AnyObject, Sendable {
    /// Starts giving sound, as `format` (or as it comes, when nil).
    func start(as format: AVAudioFormat?, onAudio: @escaping @Sendable (AVAudioPCMBuffer) -> Void) throws
    func stop()
}

final class Microphone: SpeechSource, @unchecked Sendable {
    private let engine = AVAudioEngine()
    private var isOn = false

    func start(as format: AVAudioFormat?, onAudio: @escaping @Sendable (AVAudioPCMBuffer) -> Void) throws {
        let audio = AVAudioSession.sharedInstance()
        // `.notifyOthersOnDeactivation` is only valid when deactivating (OSStatus -50 otherwise).
        try audio.setCategory(.playAndRecord, mode: .measurement, options: [.defaultToSpeaker, .allowBluetoothHFP])
        try audio.setActive(true)
        isOn = true
        let input = engine.inputNode
        let from = input.outputFormat(forBus: 0)
        // With no microphone to use the format is empty, and a tap on it would crash the app.
        guard from.sampleRate > 0, from.channelCount > 0, let shaper = SoundShaper(from: from, to: format ?? from) else {
            throw SpeechProblem.noMicrophone
        }
        input.installTap(onBus: 0, bufferSize: 1024, format: from) { @Sendable buffer, _ in
            if let shaped = shaper.shape(buffer) { onAudio(shaped) }
        }
        engine.prepare()
        try engine.start()
    }

    func stop() {
        guard isOn else { return }
        isOn = false
        engine.stop()
        engine.inputNode.removeTap(onBus: 0)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

/// Turns sound into the format the speech model asks for. Used from one thread at a time: the microphone's.
final class SoundShaper: @unchecked Sendable {
    private let converter: AVAudioConverter?
    private let target: AVAudioFormat

    init?(from: AVAudioFormat, to target: AVAudioFormat) {
        self.target = target
        if from == target {
            converter = nil
        } else {
            guard let converter = AVAudioConverter(from: from, to: target) else { return nil }
            // No silence padded onto each piece: it would make the words drift.
            converter.primeMethod = .none
            self.converter = converter
        }
    }

    func shape(_ buffer: AVAudioPCMBuffer) -> AVAudioPCMBuffer? {
        guard let converter else { return buffer }
        let ratio = target.sampleRate / buffer.format.sampleRate
        let room = AVAudioFrameCount((Double(buffer.frameLength) * ratio).rounded(.up)) + 1
        guard let shaped = AVAudioPCMBuffer(pcmFormat: target, frameCapacity: room) else { return nil }
        nonisolated(unsafe) let source = buffer
        nonisolated(unsafe) var isGiven = false
        var fault: NSError?
        let status = converter.convert(to: shaped, error: &fault) { _, answer in
            guard !isGiven else {
                answer.pointee = .noDataNow
                return nil
            }
            isGiven = true
            answer.pointee = .haveData
            return source
        }
        return status == .error || shaped.frameLength == 0 ? nil : shaped
    }
}
