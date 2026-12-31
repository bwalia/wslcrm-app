#if DEBUG
import Foundation

/// Speech for the UI tests (`-UITestSpeech <kind>`): a simulator has no voice to hear and no speech files.
struct UITestSpeechStub: SpeechService {
    static let launchArgument = "-UITestSpeech"

    enum Kind: String {
        /// Hears "Show me today's leads".
        case works
        /// The files are still on their way.
        case downloading
        /// This device has no English speech and nothing to download.
        case notSetUp
        /// The person said no to the microphone.
        case notAllowed
    }

    let kind: Kind

    static var fromLaunchArguments: UITestSpeechStub? {
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: launchArgument), index + 1 < arguments.count,
              let kind = Kind(rawValue: arguments[index + 1]) else { return nil }
        return UITestSpeechStub(kind: kind)
    }

    func isAllowed() async -> Bool { kind != .notAllowed }

    func sessions() async -> [any SpeechSession] { kind == .works ? [Session()] : [] }

    func download() async throws -> Bool {
        if kind == .downloading { try await Task.sleep(for: .seconds(600)) }
        return false
    }

    private final class Session: SpeechSession {
        func start(heard: @escaping @Sendable (String) -> Void, ended: @escaping @Sendable () -> Void) async throws {
            heard("Show me today's")
        }

        func finish() async -> String { "Show me today's leads" }
        func cancel() {}
    }
}
#endif
