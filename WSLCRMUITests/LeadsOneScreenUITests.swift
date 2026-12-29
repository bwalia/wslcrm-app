import XCTest

/// Leads on one screen against the in-app stub server (the shopkeeper, Maya): Today, then Priya's lead opened from
/// her row's button on the Reply tab, with the AI's answer to check. Screenshots are attached (and written to
/// `$L1S_SHOTS` when set) for the review.
@MainActor
final class LeadsOneScreenUITests: XCTestCase {
    private var app: XCUIApplication!

    private func element(_ identifier: String, timeout: TimeInterval = 15,
                         file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let match = app.descendants(matching: .any).matching(identifier: identifier).firstMatch
        XCTAssertTrue(match.waitForExistence(timeout: timeout), "missing \(identifier)", file: file, line: line)
        return match
    }

    private func screenshot(_ base: String) {
        let name = UIDevice.current.userInterfaceIdiom == .pad ? "ipad-\(base)" : base
        let shot = app.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let folder = ProcessInfo.processInfo.environment["L1S_SHOTS"], !folder.isEmpty {
            try? shot.pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
        }
    }

    func testTodayThenTheLeadOnItsReplyTab() {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-UITestStubServer", "-UITestRole", "shop"]
        app.launch()
        let identifier = app.textFields["login.identifier"]
        XCTAssertTrue(identifier.waitForExistence(timeout: 15))
        identifier.tap()
        // Return moves to the password and Return there signs in (see SmartInboxUITests).
        identifier.typeText("someone\n")
        app.typeText("correct-horse\n")
        let code = app.textFields["twofactor.code"]
        XCTAssertTrue(code.waitForExistence(timeout: 15))
        code.tap()
        code.typeText("123456")
        let verify = app.buttons["twofactor.submit"]
        if verify.waitForExistence(timeout: 3), verify.isHittable { verify.tap() }
        if UIDevice.current.userInterfaceIdiom == .pad {
            // The iPad's tabs sit at the top, outside a tab bar: Apps, then Leads.
            let apps = app.buttons.matching(identifier: "square.grid.2x2").firstMatch
            XCTAssertTrue(apps.waitForExistence(timeout: 20))
            apps.tap()
            element("menu.item.crm_leads", timeout: 20).tap()
        } else {
            app.enterFirstHub()
            app.openApp("crm_leads")
        }

        XCTAssertTrue(element("leads.today.row.lead-priya").exists)
        XCTAssertTrue(app.staticTexts["Answer Priya"].firstMatch.exists)
        screenshot("l1s-01-today")

        element("leads.today.do.lead-priya").tap()

        // Opened from "Answer Priya": the page scrolls to Reply, with the AI's answer to check.
        XCTAssertTrue(element("lead.reply.fromAI").exists)
        XCTAssertTrue(element("lead.desk.tab.reply").isSelected)
        screenshot("l1s-03-lead-reply")

        // Above it: what to do now and the journey.
        let journey = app.descendants(matching: .any).matching(identifier: "lead.journey").firstMatch
        for _ in 0..<8 where !(journey.exists && journey.isHittable) { app.swipeDown() }
        XCTAssertTrue(element("lead.now").exists)
        XCTAssertTrue(element("lead.journey").exists)
        screenshot("l1s-02-lead-top")

        let price = app.descendants(matching: .any).matching(identifier: "lead.desk.tab.price").firstMatch
        for _ in 0..<8 where !(price.exists && price.isHittable) { app.swipeUp() }
        price.tap()
        _ = app.descendants(matching: .any).matching(identifier: "lead.prices.use").firstMatch.waitForExistence(timeout: 5)
        screenshot("l1s-04-lead-price")
    }
}
