import Foundation
import Observation

/// One open demo: its own server, sign-in, cache and settings, all apart from the person's own
/// session and none of it kept. Opening or leaving a demo never signs anyone out.
@MainActor
@Observable
final class DemoSession: Identifiable {
    enum Phase {
        case opening, open
        case failed(APIError)
    }

    let demo: Demo
    let services: Services
    let session: SessionStore
    let sync: SyncCenter
    let connectivity: ConnectivityMonitor
    private(set) var phase: Phase = .opening
    /// Changes when the demo is opened again, so every screen reads the fresh data.
    private(set) var generation = 0

    @ObservationIgnored private let password: String
    @ObservationIgnored private let resetAfter: TimeInterval
    @ObservationIgnored private var openedAt = Date.distantPast
    @ObservationIgnored private let folder: URL
    @ObservationIgnored private let defaultsName: String
    @ObservationIgnored private var opening = false

    init(demo: Demo, password: String, resetMinutes: Int, urlSession: URLSession = DemoGuard.session()) {
        self.demo = demo
        self.password = password
        resetAfter = TimeInterval(resetMinutes * 60)
        let run = UUID().uuidString
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("demo-\(run)", isDirectory: true)
        defaultsName = "demo-\(run)"
        let defaults = UserDefaults(suiteName: defaultsName) ?? .standard
        let client = APIClient(baseURL: DemoList.server, session: urlSession, tokenStore: InMemoryTokenStore())
        let cache = ResponseCache(directory: folder.appendingPathComponent("cache", isDirectory: true))
        services = Services(client: client, cache: cache)
        connectivity = ConnectivityMonitor()
        sync = SyncCenter(queue: MutationQueue(fileURL: folder.appendingPathComponent("queue.json"), sender: client),
                          client: client, connectivity: connectivity)
        session = SessionStore(auth: AuthAPI(client: client), client: client, cache: cache,
                               environmentName: "Demo", defaults: defaults)
    }

    func open() async {
        guard !opening else { return }
        opening = true
        defer { opening = false }
        phase = .opening
        // Signing in turns the app lock on. That is for the person's own session: put back what they chose.
        let lock = BiometricGate()
        let locked = lock.isEnabled
        defer { lock.isEnabled = locked }
        do {
            try await session.signIn(identifier: demo.login, password: password)
            guard let workspace = session.workspaces.first(where: { $0.slug == demo.namespace }) else {
                throw session.unreachableError ?? Self.missing
            }
            // The server isn't told: "last used" belongs to everyone who shares this sign-in.
            if session.workspace?.uuid != workspace.uuid { await session.select(workspace, notifyServer: false) }
            guard session.phase == .signedIn, session.permissionsError == nil else {
                throw session.permissionsError ?? Self.missing
            }
            openedAt = Date()
            generation += 1
            phase = .open
        } catch {
            phase = .failed(error.asAPIError)
        }
    }

    /// The demo's data goes back to the start every half hour. Coming back after that, or being
    /// signed out by it, opens the demo again without a word.
    func reopenIfReset(now: Date = Date()) async {
        guard case .open = phase else { return }
        if session.phase == .signedOut || now.timeIntervalSince(openedAt) > resetAfter { await open() }
    }

    func close() {
        try? FileManager.default.removeItem(at: folder)
        UserDefaults.standard.removePersistentDomain(forName: defaultsName)
    }

    private static let missing = APIError.server(ServerError(
        status: 0, message: "This demo isn't available right now. Try another one, or try again later.",
        fieldErrors: [:], rawBody: ""))
}

/// The published demos and the one that is open, if any.
@MainActor
@Observable
final class DemoStore {
    static let shared = DemoStore()

    private(set) var list = DemoList.bundled()
    private(set) var current: DemoSession?
    /// Why a demo couldn't be opened, in the person's words.
    var problem: String?

    func refresh() async {
        if let fresh = try? await DemoList.fetch() { list = fresh }
    }

    func open(_ demo: Demo) async {
        problem = nil
        if list.usablePassword == nil { await refresh() }
        guard let password = list.usablePassword else {
            problem = "Opening a demo needs an internet connection. Check yours and try again."
            return
        }
        let opened = DemoSession(demo: list.demos.first { $0.slug == demo.slug } ?? demo,
                                 password: password, resetMinutes: list.resetMinutes)
        current = opened
        await opened.open()
    }

    func leave() {
        current?.close()
        current = nil
    }
}

/// One thing to look at in a demo, and the screen (a server menu key) it is on.
struct DemoStep: Codable, Hashable {
    let text: String
    var opens: String?

    /// This app's own steps for the demo; for a demo published after this build, its website steps.
    static func steps(for demo: Demo, bundle: Bundle = .main) -> [DemoStep] {
        guard let url = bundle.url(forResource: "demo-tours", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let tours = try? JSONDecoder().decode([String: [DemoStep]].self, from: data),
              let steps = tours[demo.slug] else { return demo.tour.map { DemoStep(text: $0) } }
        return steps
    }
}
