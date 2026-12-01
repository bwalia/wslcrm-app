import XCTest
@testable import WSLCRM

private let unauthorized = #"{"error":"Invalid or expired token"}"#

/// Only the server saying no to the refresh token signs the person out; a saved sign-in that couldn't be read at
/// launch is read when it can be; the last email is filled in on the sign-in screen.
final class StaySignedInTests: XCTestCase {
    private func makeClient(store: TokenStore = InMemoryTokenStore(AuthTokens(accessToken: "old", refreshToken: "r1")),
                            handler: @escaping StubURLProtocol.Handler) async -> APIClient {
        let client = APIClient(baseURL: URL(string: "https://api.test")!, session: StubURLProtocol.session(handler: handler),
                               tokenStore: store, retryPolicy: .none)
        await client.setNamespace("ns-1")
        return client
    }

    private func refreshFails(with response: StubURLProtocol.Response) async throws {
        let store = InMemoryTokenStore(AuthTokens(accessToken: "old", refreshToken: "r1"))
        let client = await makeClient(store: store) { request in
            request.url?.path == "/auth/refresh" ? response : .json(401, unauthorized)
        }
        do {
            _ = try await client.sendRaw(.get("/api/v2/crm/accounts"))
            XCTFail("Expected the request to fail")
        } catch {}
        XCTAssertEqual(store.load()?.refreshToken, "r1", "The session must be kept")
        let hasTokens = await client.hasTokens
        XCTAssertTrue(hasTokens)
    }

    func testAProxyPageDuringARefreshKeepsTheSession() async throws {
        // While a release rolls out the edge can answer 404 with an HTML page.
        try await refreshFails(with: .init(status: 404, body: Data("<html>Not Found</html>".utf8),
                                           headers: ["Content-Type": "text/html"]))
    }

    func testARefreshReplyThatDoesntDecodeKeepsTheSession() async throws {
        try await refreshFails(with: .init(status: 200, body: Data("<html>ok</html>".utf8),
                                           headers: ["Content-Type": "text/html"]))
    }

    func testARefusedRefreshTokenStillSignsOut() async throws {
        let store = InMemoryTokenStore(AuthTokens(accessToken: "old", refreshToken: "r1"))
        let client = await makeClient(store: store) { request in
            request.url?.path == "/auth/refresh" ? .json(401, #"{"error":"Invalid refresh token"}"#) : .json(401, unauthorized)
        }
        do {
            _ = try await client.sendRaw(.get("/api/v2/crm/accounts"))
            XCTFail("Expected unauthorized")
        } catch let error as APIError {
            guard case .unauthorized = error else { return XCTFail("Got \(error)") }
        }
        XCTAssertNil(store.load())
    }

    /// Launched in the background before the first unlock after a restart, the Keychain can't be read yet.
    func testASavedSignInUnreadableAtLaunchIsUsedOnceItCanBeRead() async throws {
        let store = LockedUntilUnlockStore(AuthTokens(accessToken: "access", refreshToken: "r1"))
        let client = await makeClient(store: store) { request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer access")
            return .json(200, #"{"success":true,"data":[]}"#)
        }
        var hasTokens = await client.hasTokens
        XCTAssertFalse(hasTokens, "Still locked")
        store.unlock()
        hasTokens = await client.hasTokens
        XCTAssertTrue(hasTokens, "Read once the phone is unlocked")
        _ = try await client.sendRaw(.get("/api/v2/crm/accounts"))
    }

    @MainActor
    func testTheSignInScreenGetsTheLastEmail() async throws {
        let client = APIClient(baseURL: URL(string: "https://api.test")!, session: StubURLProtocol.session { _ in
            .json(200, #"{"requires_2fa":true,"session_token":"s1","email":"sam@example.invalid"}"#)
        }, tokenStore: InMemoryTokenStore(), retryPolicy: .none)
        let defaults = UserDefaults(suiteName: "stay-signed-in-\(UUID().uuidString)")!
        let cache = ResponseCache(directory: FileManager.default.temporaryDirectory
            .appendingPathComponent("stay-signed-in-\(UUID().uuidString)"))
        let session = SessionStore(auth: AuthAPI(client: client), client: client, cache: cache,
                                   environmentName: "Test", defaults: defaults)
        XCTAssertEqual(session.lastIdentifier, "")
        try await session.signIn(identifier: "sam@example.invalid", password: "right")
        XCTAssertEqual(session.lastIdentifier, "sam@example.invalid")
    }
}

/// A Keychain that can't be read until the device is unlocked.
private final class LockedUntilUnlockStore: TokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var locked = true
    private let tokens: AuthTokens

    init(_ tokens: AuthTokens) { self.tokens = tokens }

    func unlock() { lock.withLock { locked = false } }
    func load() -> AuthTokens? { lock.withLock { locked ? nil : tokens } }
    func save(_ tokens: AuthTokens?) {}
}
