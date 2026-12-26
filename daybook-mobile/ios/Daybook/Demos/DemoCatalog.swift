import Foundation

/// One live demo, as published at https://daybook.co.uk/demos.json.
struct Demo: Codable, Hashable, Identifiable, Sendable {
    let slug: String
    let title: String
    let short: String
    let workspace: String
    /// The workspace's slug on the server: three demos share one sign-in, so the app opens the right one.
    let namespace: String
    let login: String
    let tour: [String]
    var id: String { slug }
}

/// The published list. The bundled copy has no password: this repository is public.
struct DemoList: Codable, Sendable {
    let version: Int
    let api: URL
    let resetMinutes: Int
    let password: String?
    let demos: [Demo]

    static let address = URL(string: "https://daybook.co.uk/demos.json")!
    /// The only server a demo may use, whatever the list says.
    static let server = URL(string: "https://demo-api.daybook.co.uk")!

    static func decode(_ data: Data) throws -> DemoList {
        let list = try JSONDecoder().decode(DemoList.self, from: data)
        guard list.version == 1, list.api.host() == server.host(), !list.demos.isEmpty else {
            throw URLError(.cannotParseResponse)
        }
        return list
    }

    static func bundled(_ bundle: Bundle = .main) -> DemoList {
        guard let url = bundle.url(forResource: "demos-offline", withExtension: "json"),
              let data = try? Data(contentsOf: url), let list = try? decode(data) else {
            preconditionFailure("demos-offline.json is missing or broken")
        }
        return list
    }

    static func fetch() async throws -> DemoList {
        var request = URLRequest(url: address, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try decode(data)
    }

    /// The published password: from the list, or handed to a test run.
    var usablePassword: String? {
        #if DEBUG
        if let given = ProcessInfo.processInfo.environment["DAYBOOK_DEMO_PASSWORD"], !given.isEmpty { return given }
        #endif
        return password
    }
}
