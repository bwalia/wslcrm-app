import XCTest
@testable import Daybook

final class DemoTests: XCTestCase {
    func testBundledListHasEveryDemoAndNoPassword() throws {
        let list = DemoList.bundled()
        XCTAssertEqual(list.demos.count, 10)
        XCTAssertNil(list.password)
        XCTAssertTrue(list.demos.allSatisfy { !$0.login.isEmpty && !$0.namespace.isEmpty && $0.tour.count >= 3 })
    }

    func testListPointingAtAnotherServerIsRefused() {
        let json = #"{"version":1,"api":"https://example.com","resetMinutes":30,"password":"x","demos":[{"slug":"a","title":"a","short":"a","workspace":"a","namespace":"a","login":"a","tour":["a"]}]}"#
        XCTAssertThrowsError(try DemoList.decode(Data(json.utf8)))
        XCTAssertNoThrow(try DemoList.decode(Data(json.replacingOccurrences(of: "example.com", with: "demo-api.daybook.co.uk").utf8)))
    }

    func testDemoSendsOnlyReadsAndItsOwnSignIn() {
        XCTAssertTrue(DemoGuard.allows(method: "GET", path: "/api/v2/tax/transactions"))
        XCTAssertTrue(DemoGuard.allows(method: "POST", path: "/auth/login"))
        for (method, path) in [("PUT", "/api/v2/tax/transactions/1"), ("DELETE", "/api/v2/tax/bank-accounts/1"),
                               ("POST", "/api/v2/tax/hmrc/final-declaration"), ("POST", "/api/v2/vat/returns/1/submit"),
                               ("POST", "/api/v2/tax/agent/sessions"), ("PUT", "/auth/login")] {
            XCTAssertFalse(DemoGuard.allows(method: method, path: path), "\(method) \(path)")
        }
    }

    func testRefusedWriteExplainsItself() async throws {
        var request = URLRequest(url: DemoList.server.appendingPathComponent("api/v2/tax/transactions/1"))
        request.httpMethod = "PUT"
        let (data, response) = try await DemoGuard.session().data(for: request)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 403)
        XCTAssertTrue(String(decoding: data, as: UTF8.self).contains("This is a demo"))
    }

    @MainActor
    func testDemoIsSeparateFromTheSignedInSession() async throws {
        let own = KeychainTokenStore(keychain: KeychainStore(service: "uk.co.daybook.tests"))
        own.save(AuthTokens(accessToken: "own", refreshToken: "own"))
        defer { own.save(nil) }
        let demo = DemoSession(demo: DemoList.bundled().demos[0], password: "x", resetMinutes: 30)
        await demo.services.client.setTokens(AuthTokens(accessToken: "demo", refreshToken: "demo"))
        XCTAssertEqual(own.load()?.accessToken, "own")
        let server = await demo.services.client.currentBaseURL
        XCTAssertEqual(server, DemoList.server)
        demo.close()
    }

    @MainActor
    func testLocksAfterFiveMinutesAway() {
        let now = Date()
        XCTAssertFalse(DaybookRootView.shouldLock(leftAt: nil, now: now))
        XCTAssertFalse(DaybookRootView.shouldLock(leftAt: now.addingTimeInterval(-299), now: now))
        XCTAssertTrue(DaybookRootView.shouldLock(leftAt: now.addingTimeInterval(-300), now: now))
    }

    func testBrand() {
        XCTAssertEqual(Brand.house.name, "Daybook")
        for face in BrandFont.Face.allCases { XCTAssertTrue(BrandFont.isAvailable(face), face.rawValue) }
    }
}

/// Opens every published demo on the real demo service and checks each has something to show.
final class LiveDemosTests: XCTestCase {
    @MainActor
    func testEveryDemoOpensWithData() async throws {
        var list = DemoList.bundled()
        if let live = try? await DemoList.fetch() { list = live }
        guard let password = list.usablePassword else { throw XCTSkip("No demo password: /demos.json isn't published yet") }
        for demo in list.demos {
            let session = DemoSession(demo: demo, password: password, resetMinutes: list.resetMinutes)
            await session.open()
            guard case .open = session.phase else { XCTFail("\(demo.slug) didn't open: \(session.phase)"); continue }
            let overview = session.overview
            XCTAssertEqual(session.session.workspace?.slug, demo.namespace)
            XCTAssertTrue(overview.hasBooks, "\(demo.slug): no books")
            XCTAssertNotNil(overview.estimate, "\(demo.slug): no estimate")
            XCTAssertFalse(overview.flagged.isEmpty, "\(demo.slug): nothing for the AI tab")
            XCTAssertTrue(overview.hmrcIsTest, "\(demo.slug): not HMRC's test service")
            switch demo.slug {
            case "practice":
                XCTAssertFalse(overview.filingRequests.isEmpty)
                XCTAssertFalse(overview.vatClients.isEmpty)
            case "payroll":
                XCTAssertFalse(overview.employers.isEmpty)
                XCTAssertFalse(overview.openRuns.isEmpty)
                XCTAssertFalse(overview.payslips.isEmpty)
            case "companies": XCTAssertFalse(overview.companies.isEmpty)
            default: break
            }
            session.close()
        }
    }
}
