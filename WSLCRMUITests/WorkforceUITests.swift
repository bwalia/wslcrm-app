import XCTest

/// Workforce against the stub server (`UITestWorkforceStub`). Each test taps ONE button in a List row that holds
/// several, then reads back what the server recorded: a SwiftUI List row with default-style buttons fires all of
/// them on one tap, which once gave a swap away and turned it down in the same tap (review of app #77).
@MainActor
final class WorkforceUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-UITestStubServer", "-UITestRole", "workforce"]
        app.launch()
        let identifier = app.textFields["login.identifier"]
        XCTAssertTrue(identifier.waitForExistence(timeout: 10))
        identifier.tap()
        // Return moves the focus to the password (LoginView's onSubmit), and Return there signs in. Tapping the
        // secure field instead often leaves it without keyboard focus on the simulator, and typing then fails.
        identifier.typeText("wes@example.com\n")
        app.typeText("correct-horse\n")
        let code = app.textFields["twofactor.code"]
        XCTAssertTrue(code.waitForExistence(timeout: 10))
        code.tap()
        code.typeText("123456")
        // The code usually sends itself once six digits are in; if the screen is still there, send it.
        let verify = app.buttons["twofactor.submit"]
        if verify.waitForExistence(timeout: 3), verify.isHittable { verify.tap() }
        app.openApp("workforce")
    }

    private func text(_ label: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    private func scrollTo(_ element: XCUIElement) {
        for _ in 0..<6 where !(element.exists && element.isHittable) { app.swipeUp() }
    }

    func testStartingABreakSendsOnlyTheBreak() {
        let breakButton = app.buttons["Start a break"].firstMatch
        XCTAssertTrue(breakButton.waitForExistence(timeout: 15), "Wes is in, so he can start a break")
        breakButton.tap()
        // The stub lists every punch it recorded on the shift: only the break.
        XCTAssertTrue(text("Break started at 10:00").waitForExistence(timeout: 10))
        sleep(2) // let any second request land before checking there wasn't one
        XCTAssertFalse(text("Punched out at 10:00").exists, "the Punch out button in the same row fired too")
        XCTAssertFalse(app.alerts["Site code"].exists, "the site-code button in the same row fired too")
        XCTAssertTrue(app.buttons["End break"].exists, "the next step is ending the break")
    }

    func testASwapOfferSaysWhoAsked() {
        let note = text("Sam asked to swap")
        scrollTo(note)
        XCTAssertTrue(note.waitForExistence(timeout: 10))
    }

    func testTurningDownASwapOnlyTurnsItDown() {
        let inbox = app.buttons["Inbox"].firstMatch
        XCTAssertTrue(inbox.waitForExistence(timeout: 15))
        inbox.tap()
        let turnDown = app.buttons["Turn down"].firstMatch
        XCTAssertTrue(turnDown.waitForExistence(timeout: 10))
        turnDown.tap()
        XCTAssertTrue(text("Decisions: turned down").waitForExistence(timeout: 10),
                      "the stub recorded more than the turn-down (it also gave the shift away)")
        sleep(2)
        XCTAssertTrue(text("Decisions: turned down").exists)
    }
}
