import XCTest

/// A supplier's own login works a lead from start to finish: claim it, read and sign the agreement in the app, see
/// the customer, write to them and report the sale.
///
/// Against the stub server; or against a local OPSAPI's demo with `TEST_RUNNER_SUPPLIER_EMAIL`, `_PASSWORD` and
/// `_CODE_FILE` (a file on this Mac that always holds the newest sign-in code) set.
@MainActor
final class SupplierPortalUITests: XCTestCase {
    private var app: XCUIApplication!
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        let email = env["SUPPLIER_EMAIL"]
        app.launchArguments = email == nil ? ["-UITestStubServer", "-UITestRole", "supplier"] : []
        app.launch()
        let identifier = app.textFields["login.identifier"]
        XCTAssertTrue(identifier.waitForExistence(timeout: 20))
        let before = codeFromFile()
        identifier.tap()
        identifier.typeText("\(email ?? "alex@sample-supplier.example")\n")
        app.typeText("\(env["SUPPLIER_PASSWORD"] ?? "correct-horse")\n")
        let code = app.textFields["twofactor.code"]
        XCTAssertTrue(code.waitForExistence(timeout: 20))
        var digits = "123456"
        if email != nil {
            let deadline = Date().addingTimeInterval(20)
            while codeFromFile() == before, Date() < deadline { try await Task.sleep(for: .seconds(1)) }
            digits = try XCTUnwrap(codeFromFile())
        }
        code.tap()
        code.typeText(digits)
        let verify = app.buttons["twofactor.submit"]
        if verify.waitForExistence(timeout: 3), verify.isHittable { verify.tap() }
        XCTAssertTrue(element("supplier.leads").waitForExistence(timeout: 20), "a supplier's login opens on their leads")
    }

    private func codeFromFile() -> String? {
        env["SUPPLIER_CODE_FILE"].flatMap { try? String(contentsOfFile: $0, encoding: .utf8) }?
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func text(_ words: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
    }

    private func reach(_ target: XCUIElement, _ name: String) -> XCUIElement {
        _ = target.waitForExistence(timeout: 8)
        for _ in 0..<12 where !(target.exists && target.isHittable) { app.swipeUp() }
        XCTAssertTrue(target.exists && target.isHittable, "can't reach \(name)")
        return target
    }

    private func reach(_ identifier: String) -> XCUIElement { reach(element(identifier), identifier) }

    private func shoot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testASupplierWorksALeadFromClaimToSale() {
        XCTAssertFalse(app.tabBars.firstMatch.exists, "none of the workspace's own screens")
        let row = element("supplier.lead.LO-00004")
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        shoot("1 new leads")
        row.tap()
        XCTAssertTrue(element("supplier.claim").waitForExistence(timeout: 10))
        XCTAssertFalse(text("Taylor Brooks").exists, "the customer stays hidden until the lead is theirs")
        shoot("2 a new lead")
        reach("supplier.claim").tap()
        XCTAssertTrue(element("supplier.claim.confirm").waitForExistence(timeout: 5))
        shoot("3 claim")
        reach("supplier.claim.confirm").tap()

        XCTAssertTrue(element("agreement.skip").waitForExistence(timeout: 15), "the agreement opens in the app")
        XCTAssertTrue(text("Lead Introduction and Commission Agreement").exists)
        shoot("4 agreement")
        element("agreement.skip").tap()
        let consent = reach(app.switches["agreement.consent"].firstMatch, "consent")
        consent.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        shoot("5 sign")
        reach("agreement.sign").tap()
        XCTAssertTrue(element("agreement.status").waitForExistence(timeout: 15), "signed")
        shoot("6 signed")
        app.buttons["agreement.close"].tap()

        XCTAssertTrue(text("Taylor Brooks").waitForExistence(timeout: 15), "the customer shows once the lead is theirs")
        shoot("7 the lead is yours")
        reach("supplier.emailCustomer").tap()
        let message = app.descendants(matching: .any)["supplier.compose.message"].firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 5))
        message.tap()
        message.typeText("Hello Taylor, when is a good time to call?")
        shoot("8 email")
        element("supplier.compose.send").tap()
        XCTAssertTrue(element("supplier.banner").waitForExistence(timeout: 20), "told it was sent")
        shoot("9 sent")

        reach("supplier.report").tap()
        element("supplier.outcome.won").tap()
        let value = element("supplier.outcome.value")
        XCTAssertTrue(value.waitForExistence(timeout: 5))
        value.tap()
        value.typeText("61500")
        shoot("10 outcome")
        element("supplier.outcome.save").tap()
        XCTAssertTrue(app.alerts.buttons["Report it"].waitForExistence(timeout: 5))
        shoot("11 confirm")
        app.alerts.buttons["Report it"].tap()
        let notice = text("You reported this lead as won")
        for _ in 0..<8 where !(notice.exists && notice.isHittable) { app.swipeDown() }
        // "£61,500.00", or "£ 61.500,00": the simulator follows the Mac's region.
        XCTAssertTrue(notice.label.contains("61,500") || notice.label.contains("61.500"), notice.label)
        shoot("12 won")

        app.navigationBars.buttons.element(boundBy: 0).tap()
        element("supplier.account").tap()
        XCTAssertTrue(element("supplier.signOut").waitForExistence(timeout: 5))
        shoot("13 account")
        element("supplier.signOut").tap()
        app.buttons.matching(NSPredicate(format: "label == 'Sign out' AND identifier != 'supplier.signOut'")).firstMatch.tap()
        XCTAssertTrue(app.textFields["login.identifier"].waitForExistence(timeout: 20), "signed out")
    }
}
