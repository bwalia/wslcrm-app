import XCTest
@testable import WSLCRM

/// Speaking to the assistant and into notes: what happens between the tap and the words, without a real microphone.
@MainActor
final class DictationTests: XCTestCase {

    // MARK: The usual way

    func testListensAndGivesTheLastWordsOnlyAfterStopping() async {
        let session = FakeSession(finalWords: " Add Jo Bloggs as a lead. ")
        let dictation = Dictation(service: FakeSpeech(ready: [[session]]))

        await dictation.start()
        XCTAssertEqual(dictation.state, .listening)
        session.hear("Add Jo")
        await until { dictation.transcript == "Add Jo" }

        let said = await dictation.finish()
        XCTAssertEqual(said, "Add Jo Bloggs as a lead.", "the words that came after the tap are kept")
        XCTAssertEqual(dictation.transcript, said)
        XCTAssertEqual(dictation.state, .idle)
    }

    func testTheNextWayIsTriedWhenTheFirstWontStart() async {
        let broken = FakeSession(startFails: true), working = FakeSession(finalWords: "Hello")
        let dictation = Dictation(service: FakeSpeech(ready: [[broken, working]]))
        await dictation.start()
        XCTAssertEqual(dictation.state, .listening)
        XCTAssertTrue(broken.isCancelled)
        let said = await dictation.finish()
        XCTAssertEqual(said, "Hello")
    }

    func testStoppingByItselfKeepsWhatWasSaid() async {
        let session = FakeSession(finalWords: "Call Priya")
        let dictation = Dictation(service: FakeSpeech(ready: [[session]]))
        await dictation.start()
        session.end()
        await until { dictation.state == .idle }
        XCTAssertEqual(dictation.transcript, "Call Priya")
    }

    func testAnEngineThatStopsAsItStartsIsntLeftListening() async {
        let dictation = Dictation(service: FakeSpeech(ready: [[FakeSession(endsAtOnce: true)]]))
        await dictation.start()
        await until { dictation.state == .unavailable(.heardNothing) }
    }

    // MARK: The phone hasn't got the speech files

    func testDownloadsTheFilesAndListensStraightAwayWhenThatWasQuick() async {
        let service = FakeSpeech(ready: [[], [FakeSession()]])
        let dictation = Dictation(service: service)
        await dictation.start()
        XCTAssertEqual(service.downloads, 1)
        XCTAssertEqual(dictation.state, .listening)
    }

    func testTheMicrophoneNeverComesOnByItselfAfterAWait() async {
        let session = FakeSession()
        let dictation = Dictation(service: FakeSpeech(ready: [[], [session], [session]]), shortWait: .zero)
        await dictation.start()
        XCTAssertEqual(dictation.state, .ready)
        XCTAssertFalse(session.isStarted)
        await dictation.start()
        XCTAssertEqual(dictation.state, .listening)
    }

    func testNotWaitingForTheDownloadLeavesTheMicrophoneOff() async {
        let gate = Gate(), session = FakeSession()
        let dictation = Dictation(service: FakeSpeech(ready: [[], [session]], download: { await gate.wait(); return true }))
        let starting = Task { await dictation.start() }
        await until { dictation.state == .downloading }
        dictation.cancel()
        XCTAssertEqual(dictation.state, .idle)
        await gate.open()
        await starting.value
        XCTAssertEqual(dictation.state, .idle)
        XCTAssertFalse(session.isStarted)
    }

    func testSaysWhatToDoWhenItCantWork() async {
        let offline = Dictation(service: FakeSpeech(ready: [[]], download: { throw URLError(.notConnectedToInternet) }))
        await offline.start()
        XCTAssertEqual(offline.state, .unavailable(.notDownloaded))

        let olderPhone = Dictation(service: FakeSpeech(ready: [[]], download: { false }))
        await olderPhone.start()
        XCTAssertEqual(olderPhone.state, .unavailable(.notSetUp))

        let refused = Dictation(service: FakeSpeech(allowed: false, ready: [[FakeSession()]]))
        await refused.start()
        XCTAssertEqual(refused.state, .unavailable(.notAllowed))

        let inACall = Dictation(service: FakeSpeech(ready: [[FakeSession(startFails: true)]]))
        await inACall.start()
        XCTAssertEqual(inACall.state, .unavailable(.noMicrophone))

        let silence = FakeSession(), quiet = Dictation(service: FakeSpeech(ready: [[silence]]))
        await quiet.start()
        silence.end()
        await until { quiet.state == .unavailable(.heardNothing) }
    }

    func testEveryProblemSaysWhatToDoInPlainWords() {
        let all: [SpeechProblem] = [.notAllowed, .notSetUp, .notDownloaded, .noMicrophone, .heardNothing]
        for problem in all {
            for words in [problem.words(isMac: false), problem.words(isMac: true)] {
                XCTAssertTrue(words.contains("type instead"), words)
                XCTAssertTrue(words.contains("again"), words)
            }
        }
        XCTAssertTrue(SpeechProblem.notSetUp.words(isMac: false).contains("Turn on Enable Dictation"))
        XCTAssertFalse(SpeechProblem.notSetUp.words(isMac: true).contains("phone"))
    }

    // MARK: Which English

    private func names(_ locales: [Locale]) -> [String] {
        locales.map { "\($0.language.languageCode?.identifier ?? "")-\($0.language.region?.identifier ?? "")" }
    }

    func testThePhonesOwnEnglishComesFirstThenTheUKs() {
        XCTAssertEqual(names(SpeechLanguage.candidates(preferred: ["en-IN", "hi-IN"], region: "GB")).prefix(3), ["en-IN", "en-GB", "en-US"])
        XCTAssertEqual(names(SpeechLanguage.candidates(preferred: ["pa-IN"], region: "IN")).prefix(2), ["en-IN", "en-GB"])
        XCTAssertEqual(names(SpeechLanguage.candidates(preferred: ["fr-FR"], region: "FR")).first, "en-GB")
        let all = names(SpeechLanguage.candidates(preferred: ["en-GB", "en-US"], region: "GB"))
        XCTAssertEqual(all.count, Set(all).count, "each once")
    }

    func testAnyEnglishThatIsThereWillDo() {
        let wanted = SpeechLanguage.candidates(preferred: ["en-GB"], region: "GB")
        XCTAssertEqual(SpeechLanguage.choose(wanted, from: [Locale(identifier: "de_DE"), Locale(identifier: "en_US")])?.identifier, "en_US")
        XCTAssertEqual(SpeechLanguage.choose(wanted, from: [Locale(identifier: "en_US"), Locale(identifier: "en_GB")])?.identifier, "en_GB")
        XCTAssertNil(SpeechLanguage.choose(wanted, from: [Locale(identifier: "de_DE")]))
        XCTAssertNil(SpeechLanguage.choose(wanted, from: []))
    }

    // MARK: Putting the words together

    func testSettledWordsStayAndTheLatestOnesMayChange() {
        var heard = HeardWords()
        heard.add("Add Joe", isFinal: false)
        heard.add("Add Jo Bloggs", isFinal: false)
        XCTAssertEqual(heard.text, "Add Jo Bloggs")
        heard.add("Add Jo Bloggs", isFinal: true)
        heard.add("as a", isFinal: false)
        XCTAssertEqual(heard.text, "Add Jo Bloggs as a")
        heard.add(" as a lead", isFinal: true)
        heard.add(".", isFinal: true)
        XCTAssertEqual(heard.text, "Add Jo Bloggs as a lead.")
    }

    // MARK: Stand-ins

    private func until(_ condition: () -> Bool, file: StaticString = #filePath, line: UInt = #line) async {
        for _ in 0..<200 {
            if condition() { return }
            try? await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("it never happened", file: file, line: line)
    }
}

private actor Gate {
    private var isOpen = false
    private var waiting: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        if isOpen { return }
        await withCheckedContinuation { waiting.append($0) }
    }

    func open() {
        isOpen = true
        waiting.forEach { $0.resume() }
        waiting = []
    }
}

/// `ready` is what can listen each time it's asked, the last answer repeating.
private final class FakeSpeech: SpeechService, @unchecked Sendable {
    private let allowed: Bool
    private let lock = NSLock()
    private var ready: [[any SpeechSession]]
    private var count = 0
    private let work: @Sendable () async throws -> Bool

    init(allowed: Bool = true, ready: [[any SpeechSession]], download: @escaping @Sendable () async throws -> Bool = { true }) {
        self.allowed = allowed
        self.ready = ready
        work = download
    }

    var downloads: Int { lock.withLock { count } }
    func isAllowed() async -> Bool { allowed }
    func sessions() async -> [any SpeechSession] {
        lock.withLock { ready.count > 1 ? ready.removeFirst() : ready[0] }
    }
    func download() async throws -> Bool {
        lock.withLock { count += 1 }
        return try await work()
    }
}

private final class FakeSession: SpeechSession, @unchecked Sendable {
    private let finalWords: String
    private let startFails: Bool
    private let endsAtOnce: Bool
    private let lock = NSLock()
    private var heard: (@Sendable (String) -> Void)?
    private var ended: (@Sendable () -> Void)?
    private var cancelled = false

    init(finalWords: String = "", startFails: Bool = false, endsAtOnce: Bool = false) {
        self.finalWords = finalWords
        self.endsAtOnce = endsAtOnce
        self.startFails = startFails
    }

    var isStarted: Bool { lock.withLock { heard != nil } }
    var isCancelled: Bool { lock.withLock { cancelled } }

    func start(heard: @escaping @Sendable (String) -> Void, ended: @escaping @Sendable () -> Void) async throws {
        if startFails { throw SpeechProblem.noMicrophone }
        lock.withLock { self.heard = heard; self.ended = ended }
        if endsAtOnce {
            ended()
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    func hear(_ words: String) {
        let heard = lock.withLock { self.heard }
        heard?(words)
    }

    func end() {
        let ended = lock.withLock { self.ended }
        ended?()
    }

    func finish() async -> String { finalWords }
    func cancel() { lock.withLock { cancelled = true } }
}
