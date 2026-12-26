import XCTest

/// Taps through real demos and keeps a picture of every tab.
final class DemoUITests: XCTestCase {
    @MainActor
    func testFirstScreenListsTheDemosBeforeSignIn() {
        let app = launch()
        XCTAssertTrue(app.buttons["welcome.signIn"].waitForExistence(timeout: 30))
        picture(app, "welcome")
        app.buttons["welcome.demos"].tap()
        XCTAssertTrue(app.buttons["demo.plumbers"].waitForExistence(timeout: 10))
        picture(app, "demos")
    }

    @MainActor func testPlumber() throws { try walk("plumbers") }
    @MainActor func testPractice() throws { try walk("practice") }
    @MainActor func testPayroll() throws { try walk("payroll") }
    @MainActor func testCompanies() throws { try walk("companies") }

    @MainActor
    private func walk(_ slug: String) throws {
        let app = launch()
        XCTAssertTrue(app.buttons["welcome.demos"].waitForExistence(timeout: 30))
        app.buttons["welcome.demos"].tap()
        let row = app.buttons["demo.\(slug)"]
        for _ in 0..<6 where !row.isHittable { app.swipeUp() }
        row.tap()
        let home = app.tabBars.buttons["Home"]
        if !home.waitForExistence(timeout: 60) {
            if app.staticTexts["Opening a demo needs an internet connection. Check yours and try again."].exists {
                throw XCTSkip("No demo password: /demos.json isn't published yet")
            }
            picture(app, "\(slug)-failed")
            return XCTFail("\(slug) didn't open")
        }
        XCTAssertTrue(app.staticTexts["tour.step"].waitForExistence(timeout: 10))
        for tab in ["Home", "Books", "AI", "Returns", "More"] {
            app.tabBars.buttons[tab].tap()
            XCTAssertTrue(app.staticTexts["notice.hmrc"].exists || app.descendants(matching: .any)["notice.hmrc"].exists, tab)
            Thread.sleep(forTimeInterval: 1)
            picture(app, "\(slug)-\(tab.lowercased())")
        }
        app.tabBars.buttons["Books"].tap()
        app.descendants(matching: .any)["row.tax.transactions"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars.staticTexts["Transactions"].waitForExistence(timeout: 20))
        Thread.sleep(forTimeInterval: 2)
        picture(app, "\(slug)-transactions")
        app.buttons["demo.leave"].tap()
        XCTAssertTrue(app.buttons["welcome.signIn"].waitForExistence(timeout: 10))
    }

    @MainActor
    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        if let password = ProcessInfo.processInfo.environment["DAYBOOK_DEMO_PASSWORD"] {
            app.launchEnvironment["DAYBOOK_DEMO_PASSWORD"] = password
        }
        app.launch()
        return app
    }

    @MainActor
    private func picture(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
