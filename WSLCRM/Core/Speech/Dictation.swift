import Foundation
import Observation

/// Speaking instead of typing, for the assistant and for notes. Speech is turned into text on the device and only the
/// text is kept: audio never goes to a server, ours or Apple's. The speech files that needs are Apple's, and iOS may
/// have to download them once (`DeviceSpeech`).
@MainActor
@Observable
final class Dictation {
    enum State: Equatable {
        case idle
        /// Asking for permission, or the microphone is starting.
        case starting
        /// The one-off download of the speech files is running.
        case downloading
        /// The download took a while and has finished. The microphone never comes on by itself after a wait.
        case ready
        case listening
        /// The microphone is off and the last words are on their way.
        case finishing
        case unavailable(SpeechProblem)
    }

    private(set) var state: State = .idle
    /// Everything heard so far.
    private(set) var transcript = ""

    @ObservationIgnored private let service: any SpeechService
    @ObservationIgnored private var session: (any SpeechSession)?
    /// Goes up with every start and cancel, so an answer to an earlier tap is ignored.
    @ObservationIgnored private var attempt = 0
    /// The engine stopped before `start` had finished with it.
    @ObservationIgnored private var endedEarly = false
    /// A download quicker than this isn't a wait: listening starts straight after it.
    @ObservationIgnored private let shortWait: Duration

    init(service: any SpeechService = Dictation.standardService, shortWait: Duration = .seconds(3)) {
        self.service = service
        self.shortWait = shortWait
    }

    var isListening: Bool { state == .listening }
    /// A tap on the microphone would do nothing useful.
    var isBusy: Bool { state == .starting || state == .finishing }

    func start() async {
        guard !isBusy, state != .downloading, state != .listening else { return }
        attempt += 1
        let mine = attempt
        transcript = ""
        state = .starting

        guard await service.isAllowed() else { return settle(.unavailable(.notAllowed), for: mine) }
        var sessions = await service.sessions()
        guard mine == attempt else { return }

        if sessions.isEmpty {
            state = .downloading
            let began = ContinuousClock.now
            do {
                guard try await service.download() else { return settle(.unavailable(.notSetUp), for: mine) }
            } catch {
                return settle(.unavailable(.notDownloaded), for: mine)
            }
            sessions = await service.sessions()
            guard mine == attempt else { return }
            guard !sessions.isEmpty else { return settle(.unavailable(.notSetUp), for: mine) }
            guard ContinuousClock.now - began < shortWait else { return settle(.ready, for: mine) }
            state = .starting
        }
        await listen(with: sessions, for: mine)
    }

    /// Stops listening and gives everything that was said, once the last words are in.
    func finish() async -> String {
        guard state == .listening, let session else { return "" }
        let mine = attempt
        state = .finishing
        let words = await session.finish().trimmingCharacters(in: .whitespacesAndNewlines)
        guard mine == attempt else { return "" }
        self.session = nil
        if !words.isEmpty { transcript = words }
        state = .idle
        return words
    }

    /// Stops whatever is going on and drops it: the screen is closing, or the person won't wait for the download
    /// (which iOS carries on with, so the next tap may find it done).
    func cancel() {
        attempt += 1
        // While finishing, the microphone is already off and the session ends by itself.
        if state != .finishing { session?.cancel() }
        session = nil
        state = .idle
    }

    /// Tries each way of listening in turn: the first is the best, the next is there in case it won't start.
    private func listen(with sessions: [any SpeechSession], for mine: Int) async {
        for session in sessions {
            endedEarly = false
            do {
                try await session.start { [weak self] words in
                    Task { @MainActor in self?.heard(words, for: mine) }
                } ended: { [weak self] in
                    Task { @MainActor in await self?.ended(mine) }
                }
            } catch {
                session.cancel()
                guard mine == attempt else { return }
                continue
            }
            guard mine == attempt else { return session.cancel() }
            self.session = session
            state = .listening
            if endedEarly { await ended(mine) }
            return
        }
        settle(.unavailable(.noMicrophone), for: mine)
    }

    private func heard(_ words: String, for mine: Int) {
        guard mine == attempt, state == .listening || state == .starting, !words.isEmpty else { return }
        transcript = words
    }

    /// The speech engine stopped by itself (a long silence, a fault). What was said stays.
    private func ended(_ mine: Int) async {
        guard mine == attempt else { return }
        if state == .starting { endedEarly = true }
        guard state == .listening else { return }
        let words = await finish()
        if words.isEmpty, transcript.isEmpty { settle(.unavailable(.heardNothing), for: mine) }
    }

    private func settle(_ state: State, for mine: Int) {
        if mine == attempt { self.state = state }
    }

    nonisolated static var standardService: any SpeechService {
        #if DEBUG
        if let stub = UITestSpeechStub.fromLaunchArguments { return stub }
        #endif
        return DeviceSpeech()
    }
}

/// How the device turns speech into text. `DeviceSpeech` in the app, a stand-in in tests.
protocol SpeechService: Sendable {
    /// Whether the person lets the app listen, asking them the first time.
    func isAllowed() async -> Bool
    /// The ways of listening that work right now, best first. Empty until the speech files are on the device.
    func sessions() async -> [any SpeechSession]
    /// Downloads the speech files. False when this device has none to download.
    func download() async throws -> Bool
}

/// One stretch of listening.
protocol SpeechSession: AnyObject, Sendable {
    /// Turns the microphone on. `heard` gets everything said so far each time it changes; `ended` is called when
    /// listening stops, whoever stopped it.
    func start(heard: @escaping @Sendable (String) -> Void, ended: @escaping @Sendable () -> Void) async throws
    /// Turns the microphone off, waits a moment for the last words and returns everything that was said.
    func finish() async -> String
    func cancel()
}

/// Why speaking isn't possible, and what to do about it.
enum SpeechProblem: Error, Equatable, Sendable {
    case notAllowed, notSetUp, notDownloaded, noMicrophone, heardNothing

    var words: String { words(isMac: MacSupport.isMac) }

    func words(isMac: Bool) -> String {
        let device = isMac ? "This Mac" : "This phone"
        switch self {
        case .notAllowed:
            return "Allow the microphone and speech recognition for this app in Settings, then tap the mic again. "
                + "You can type instead."
        case .notSetUp:
            let steps = isMac
                ? "In System Settings, open Keyboard, turn on Dictation and add English."
                : "In the Settings app, open General, then Keyboard. Turn on Enable Dictation and add an English keyboard."
            return "\(device) isn't set up for English speech yet. \(steps) Stay on Wi-Fi for a few minutes, then tap the "
                + "mic again. You can type instead."
        case .notDownloaded:
            return "\(device) needs a one-off download from Apple to turn speech into text, and it didn't finish. Check "
                + "you're online, then tap the mic again. You can type instead."
        case .noMicrophone:
            return "The microphone didn't start. A call or another app may be using it. Try again, or type instead."
        case .heardNothing:
            return "I didn't catch that. Tap the mic and try again, or type instead."
        }
    }

    /// The app's page in Settings is where this is put right. (A Mac has no such page to open.)
    var isFixedInAppSettings: Bool { self == .notAllowed }
}

/// Which kind of English to listen for. Any will do: people are understood in all of them, and a phone often has only
/// one on it.
enum SpeechLanguage {
    private static let regions = ["GB", "US", "IN", "AU", "IE", "CA", "NZ", "ZA", "SG"]

    /// The person's own English first (their languages, then their region's), then the UK's, then the rest.
    static func candidates(preferred: [String] = Locale.preferredLanguages,
                           region: String? = Locale.current.region?.identifier) -> [Locale] {
        var wanted = preferred.map { Locale(identifier: $0) }
            .filter { $0.language.languageCode == .english }
            .compactMap { $0.language.region?.identifier }
        if let region, regions.contains(region) { wanted.append(region) }
        var seen = Set<String>()
        return (wanted + regions).filter { seen.insert($0).inserted }.map { Locale(identifier: "en-\($0)") }
    }

    /// The first of `candidates` that is in `offered`, as the system names it.
    static func choose(_ candidates: [Locale], from offered: [Locale]) -> Locale? {
        for candidate in candidates {
            if let match = offered.first(where: { isSame($0, candidate) }) { return match }
        }
        return nil
    }

    /// "en_GB" and "en-GB" are the same English.
    static func isSame(_ one: Locale, _ other: Locale) -> Bool {
        one.language.languageCode == other.language.languageCode && one.language.region == other.language.region
    }
}

/// What has been heard: the words that are settled, and the latest ones, which the engine may still change.
struct HeardWords: Equatable, Sendable {
    private(set) var settled = ""
    private(set) var latest = ""

    var text: String { Self.join(settled, latest) }

    mutating func add(_ words: String, isFinal: Bool) {
        if isFinal {
            settled = Self.join(settled, words)
            latest = ""
        } else {
            latest = words
        }
    }

    /// Phrases may arrive with or without the space between them.
    private static func join(_ one: String, _ other: String) -> String {
        guard let last = one.last, let first = other.first else { return one + other }
        let needsSpace = !last.isWhitespace && !first.isWhitespace && !".,!?;:".contains(first)
        return one + (needsSpace ? " " : "") + other
    }
}
