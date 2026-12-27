import Foundation

/// Refuses, on the phone, anything a demo would change. The demo sign-ins are shared by everyone
/// looking at Daybook, so a demo sends reads, its own sign-in, and the few requests that change nothing in it.
final class DemoGuard: URLProtocol, @unchecked Sendable {
    static let message = "This is a demo, so nothing can be changed. Start your own to do this."

    private static let allowedWrites: Set<String> = [
        "/auth/login", "/auth/refresh", "/auth/logout",
        "/api/v2/tax/reports/tax-calculation",
        "/api/chat/agent", // Ask the assistant: it reads the demo and answers.
        "/api/v2/hmrc/sandbox/create-test-user", // A made-up person from HMRC's sandbox.
    ]

    static func allows(method: String, path: String) -> Bool {
        ["GET", "HEAD"].contains(method.uppercased()) || (method.uppercased() == "POST" && allowedWrites.contains(path))
    }

    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 30
        configuration.protocolClasses = [DemoGuard.self] + (configuration.protocolClasses ?? [])
        return URLSession(configuration: configuration)
    }

    override class func canInit(with request: URLRequest) -> Bool {
        !allows(method: request.httpMethod ?? "GET", path: request.url?.path ?? "")
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let body = try? JSONSerialization.data(withJSONObject: ["error": Self.message])
        let response = HTTPURLResponse(url: request.url ?? DemoList.server, statusCode: 403, httpVersion: "HTTP/1.1",
                                       headerFields: ["Content-Type": "application/json"])
        if let response { client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed) }
        client?.urlProtocol(self, didLoad: body ?? Data())
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
