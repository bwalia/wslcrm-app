#if DAYBOOK
import XCTest
@testable import WSLCRM

/// The Daybook edition (scheme `Daybook`): its brand, its demos and its videos.
final class DaybookTests: XCTestCase {
    @MainActor
    func testBrand() {
        XCTAssertEqual(Brand.house.name, "Daybook")
        XCTAssertEqual(Bundle.main.bundleIdentifier, "uk.co.daybook.app")
        XCTAssertEqual(ThemeAccent.workstation.name, "Daybook")
        XCTAssertEqual(AppIconChoice.all.count, 1)
        XCTAssertEqual(Palette.tileColors.count, 8, "shared screens index up to 7")
        for name in ["", "-Fill", "-Text"] { XCTAssertNotNil(UIColor(named: Brand.house.accentColorName + name)) }
        XCTAssertNotNil(UIImage(named: Brand.house.markImageName ?? ""))
        for face in BrandFont.Face.allCases { XCTAssertTrue(BrandFont.isAvailable(face), face.rawValue) }
    }

    func testBundledDemosHaveStepsThisAppCanOpenAndNoPassword() {
        let list = DemoList.bundled()
        XCTAssertEqual(list.demos.count, 10)
        XCTAssertNil(list.password)
        for demo in list.demos {
            let steps = DemoStep.steps(for: demo)
            XCTAssertGreaterThanOrEqual(steps.count, 2, demo.slug)
            for step in steps {
                XCTAssertNotNil(step.opens.flatMap { NativeModules.destination(forKey: $0) }, "\(demo.slug): \(step.text)")
            }
        }
    }

    func testListPointingAtAnotherServerIsRefused() {
        let json = #"{"version":1,"api":"https://example.com","resetMinutes":30,"password":"x","demos":[{"slug":"a","title":"a","short":"a","workspace":"a","namespace":"a","login":"a","tour":["a"]}]}"#
        XCTAssertThrowsError(try DemoList.decode(Data(json.utf8)))
        XCTAssertNoThrow(try DemoList.decode(Data(json.replacingOccurrences(of: "example.com", with: "demo-api.daybook.co.uk").utf8)))
    }

    func testDemoCannotFileOrChangeAnything() async throws {
        XCTAssertTrue(DemoGuard.allows(method: "GET", path: "/api/v2/tax/transactions"))
        for (method, path) in [("PUT", "/api/v2/tax/transactions/1"), ("DELETE", "/api/v2/tax/bank-accounts/1"),
                               ("POST", "/api/v2/tax/hmrc/submit-final-declaration"), ("POST", "/api/v2/tax/hmrc/final-calculation"),
                               ("POST", "/api/v2/vat/returns/1/submit"), ("PUT", "/auth/login")] {
            XCTAssertFalse(DemoGuard.allows(method: method, path: path), "\(method) \(path)")
        }
        var request = URLRequest(url: DemoList.server.appendingPathComponent("api/v2/vat/returns/1/submit"))
        request.httpMethod = "POST"
        let (data, response) = try await DemoGuard.session().data(for: request)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 403)
        XCTAssertTrue(String(decoding: data, as: UTF8.self).contains("This is a demo"))
    }

    func testVideos() {
        let library = VideoLibrary.bundled()
        let videos = library.groups.flatMap(\.videos)
        XCTAssertEqual(Set(videos.map(\.id)).count, videos.count)
        XCTAssertTrue(videos.allSatisfy { $0.file != nil || $0.youtubeURL != nil })
        XCTAssertTrue(videos.compactMap(\.file).allSatisfy { $0.host() == "daybook.co.uk" })
        let first = library.groups[0].videos.map(\.title)
        XCTAssertTrue(first.contains("Landlord VAT return under Making Tax Digital"))
        XCTAssertTrue(first.contains("Landlord Self Assessment, filed with HMRC"))
    }

    func testCaptions() {
        let cues = Cue.parse("WEBVTT\n\n1\n00:00:01.000 --> 00:00:02.500 align:start\nHello\nthere\n\n01:02.000 --> 01:03.000\n<v Ann>Bye</v>\n")
        XCTAssertEqual(cues, [Cue(from: 1, to: 2.5, text: "Hello there"), Cue(from: 62, to: 63, text: "Bye")])
    }

    /// Opens every published demo on the real demo service, and checks each step's screen is on its menu.
    @MainActor
    func testEveryLiveDemoOpens() async throws {
        guard let list = try? await DemoList.fetch(), let password = list.usablePassword else {
            throw XCTSkip("The published list of demos couldn't be read")
        }
        XCTAssertEqual(list.demos.count, 10)
        for demo in list.demos {
            let opened = DemoSession(demo: demo, password: password, resetMinutes: list.resetMinutes)
            await opened.open()
            guard case .open = opened.phase else { XCTFail("\(demo.slug) didn't open: \(opened.phase)"); continue }
            XCTAssertEqual(opened.session.workspace?.slug, demo.namespace)
            let catalog = AppCatalog(menu: opened.session.menu)
            for step in DemoStep.steps(for: demo) {
                XCTAssertNotNil(step.opens.flatMap { catalog.entry(forKey: $0) }, "\(demo.slug): \(step.opens ?? "-") isn't on the menu")
            }
            opened.close()
        }
    }
}
#endif
