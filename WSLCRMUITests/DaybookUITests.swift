#if DAYBOOK
import XCTest

/// Daybook as someone new sees it, on the live demo service: demos, the screens behind them, and videos.
final class DaybookUITests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    @MainActor
    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-WSLResetSession"]
        app.launch()
        return app
    }

    @MainActor
    private func shot(_ app: XCUIApplication, _ name: String) {
        let picture = XCTAttachment(screenshot: app.screenshot())
        picture.name = name
        picture.lifetime = .keepAlways
        add(picture)
    }

    @MainActor
    private func openDemo(_ slug: String, _ app: XCUIApplication) {
        let demos = app.buttons["welcome.demos"]
        XCTAssertTrue(demos.waitForExistence(timeout: 20))
        shot(app, "1-welcome")
        demos.tap()
        let row = app.buttons["demo.\(slug)"]
        for _ in 0..<8 where !(row.exists && row.isHittable) { app.swipeUp() }
        row.tap()
        XCTAssertTrue(app.buttons["tour.done"].waitForExistence(timeout: 40), "the demo didn't open")
        shot(app, "2-tour-\(slug)")
    }

    @MainActor
    func testDemoOpensWithTaxAndVATAndLeaves() {
        let app = launch()
        openDemo("practice", app)
        app.buttons["tour.done"].tap()
        XCTAssertTrue(app.staticTexts["demo.banner"].waitForExistence(timeout: 10))
        for (index, tab) in ["Home", "File My Tax", "VAT"].enumerated() {
            let button = app.tabBars.buttons[tab]
            XCTAssertTrue(button.waitForExistence(timeout: 20), "no \(tab) tab")
            button.tap()
            sleep(4)
            shot(app, "\(3 + index)-\(tab)")
        }
        XCTAssertTrue(app.staticTexts["demo.banner"].exists)
        app.buttons["demo.leave"].tap()
        XCTAssertTrue(app.buttons["welcome.demos"].waitForExistence(timeout: 10))
    }

    @MainActor
    func testTourStepOpensItsScreen() {
        let app = launch()
        openDemo("landlords", app)
        app.buttons["menu.item.tax_transactions"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars.buttons.firstMatch.waitForExistence(timeout: 20))
        sleep(4)
        shot(app, "3-transactions")
    }

    @MainActor
    func testVATReturnVideoPlays() {
        let app = launch()
        let videos = app.buttons["welcome.videos"]
        XCTAssertTrue(videos.waitForExistence(timeout: 20))
        videos.tap()
        let video = app.buttons["video.V03"]
        XCTAssertTrue(video.waitForExistence(timeout: 10))
        shot(app, "1-videos")
        video.tap()
        XCTAssertTrue(app.staticTexts["Landlord VAT return under Making Tax Digital"].waitForExistence(timeout: 10))
        sleep(12)
        XCTAssertFalse(app.staticTexts["This video didn't load. Check your connection and try again."].exists)
        shot(app, "2-video")
    }
}
#endif
