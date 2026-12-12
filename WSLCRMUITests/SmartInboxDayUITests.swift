import XCTest

/// Smart Inbox phase 3 against the stub server (`UITestSmartInboxStub`): Home's next steps and briefing, Tomorrow on
/// a follow-up, recording a bill whose bank details changed (the "I've checked" tick first), stopping AutoPilot's
/// thank-you email, briefing settings and the measures.
@MainActor
final class SmartInboxDayUITests: XCTestCase {
    private var app: XCUIApplication!
    private let enquiry = "th000000-0000-4000-8000-000000000002"
    private let bill = "bl000000-0000-4000-8000-000000000001"
    private let quoteKey = "quote_quiet:qt000000-0000-4000-8000-000000000001"

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-UITestStubServer", "-UITestRole", "inbox"]
        app.launch()
        let identifier = app.textFields["login.identifier"]
        XCTAssertTrue(identifier.waitForExistence(timeout: 10))
        identifier.tap()
        identifier.typeText("nia@example.com\n")
        app.typeText("correct-horse\n")
        let code = app.textFields["twofactor.code"]
        XCTAssertTrue(code.waitForExistence(timeout: 10))
        code.tap()
        code.typeText("123456")
        let verify = app.buttons["twofactor.submit"]
        if verify.waitForExistence(timeout: 3), verify.isHittable { verify.tap() }
        XCTAssertTrue(element("home.dashboard").waitForExistence(timeout: 20), "signed in to Home")
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func text(containing words: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
    }

    @discardableResult
    private func scrollTo(_ identifier: String, timeout: TimeInterval = 10) -> XCUIElement {
        let target = element(identifier)
        _ = target.waitForExistence(timeout: timeout)
        let middle = app.windows.firstMatch.frame.midY
        // Swipe towards it: a row half under the top bar needs pulling down, not pushing further up.
        for _ in 0..<8 where !(target.exists && target.isHittable) {
            if target.exists, target.frame.midY < middle { app.swipeDown() } else { app.swipeUp() }
        }
        if !(target.exists && target.isHittable) {
            let tree = XCTAttachment(string: app.debugDescription)
            tree.name = "screen when \(identifier) couldn't be reached"
            tree.lifetime = .keepAlways
            add(tree)
        }
        XCTAssertTrue(target.exists && target.isHittable, "can't reach \(identifier)")
        return target
    }

    private func waitGone(_ element: XCUIElement, timeout: TimeInterval = 10) {
        expectation(for: NSPredicate(format: "exists == false"), evaluatedWith: element)
        waitForExpectations(timeout: timeout)
    }

    private func shoot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func openSteps() {
        scrollTo("home.steps.all", timeout: 15).tap()
        XCTAssertTrue(app.navigationBars["Next steps"].waitForExistence(timeout: 10))
    }

    /// Home lists the steps, late first; Tomorrow takes the quiet quote off the list, and it stays off.
    func testHomeListsTheStepsAndTomorrowTakesOneOff() {
        XCTAssertTrue(scrollTo("steps.row.waiting:\(enquiry)", timeout: 15).exists, "Sam's late enquiry is on Home")
        shoot("home next steps")
        openSteps()
        XCTAssertTrue(element("steps.row.bill:\(bill)").waitForExistence(timeout: 10), "the bill is a step too")
        let tomorrow = scrollTo("steps.act.tomorrow.\(quoteKey)")
        shoot("steps screen")
        tomorrow.tap()
        waitGone(element("steps.row.\(quoteKey)"))
        XCTAssertTrue(text(containing: "It comes back tomorrow morning.").waitForExistence(timeout: 5))

        app.navigationBars.buttons.element(boundBy: 0).tap()
        openSteps()
        XCTAssertTrue(element("steps.row.waiting:\(enquiry)").waitForExistence(timeout: 10))
        XCTAssertFalse(element("steps.row.\(quoteKey)").exists, "the server keeps it off the list")
    }

    /// A bill whose bank details changed can't be recorded until the person ticks that they checked by phone.
    func testRecordingABillWithChangedBankDetailsNeedsTheTick() {
        openSteps()
        scrollTo("steps.row.bill:\(bill)").tap()
        XCTAssertTrue(element("inbox.bill.serious").waitForExistence(timeout: 15), "the bank change is shown in red")
        XCTAssertTrue(text(containing: "Record PC-9921 (£300.00) on PO-000124?").exists)
        scrollTo("inbox.bill.record").tap()
        let problem = element("inbox.bill.problem")
        XCTAssertTrue(problem.waitForExistence(timeout: 5))
        XCTAssertTrue(problem.label.contains("Tick the box"), problem.label)
        shoot("bill needs the tick")

        let tick = scrollTo("inbox.bill.confirm")
        let toggle = tick.switches.firstMatch.exists ? tick.switches.firstMatch : tick
        toggle.tap()
        scrollTo("inbox.bill.record").tap()
        XCTAssertTrue(element("inbox.bill.recorded").waitForExistence(timeout: 10), "recorded on the purchase order")
        XCTAssertTrue(text(containing: "Recorded PC-9921 on PO-000124").exists)
        shoot("bill recorded")
    }

    /// AutoPilot's thank-you email waits in the conversation, and anyone can stop it.
    func testStoppingAutoPilotsThankYou() {
        openSteps()
        scrollTo("steps.row.waiting:\(enquiry)").tap()
        let stop = app.buttons["inbox.ack.stop"]
        XCTAssertTrue(stop.waitForExistence(timeout: 15), "AutoPilot's thank-you is waiting")
        XCTAssertTrue(text(containing: "AutoPilot will thank Sam at").exists)
        XCTAssertFalse(app.buttons["inbox.undoSend"].exists, "it isn't Nia's own send: no undo bar")
        shoot("autopilot thank-you")
        stop.tap()
        waitGone(stop)
        XCTAssertTrue(text(containing: "Stopped. AutoPilot won’t send it").waitForExistence(timeout: 5))
    }

    /// Home's briefing opens today's briefing; its settings save in plain words.
    func testTheBriefingFromHomeAndItsSettings() {
        scrollTo("home.briefing.open", timeout: 15).tap()
        XCTAssertTrue(text(containing: "1 follow-up: Chase quote Q-1 for Harbour VFX.").waitForExistence(timeout: 10))
        XCTAssertTrue(text(containing: "Straight from your records.").exists)
        shoot("briefing")
        scrollTo("briefing.settings").tap()
        let email = app.switches["An email"].firstMatch
        XCTAssertTrue(email.waitForExistence(timeout: 10))
        email.switches.firstMatch.exists ? email.switches.firstMatch.tap() : email.tap()
        app.buttons["briefing.settings.save"].tap()
        XCTAssertTrue(text(containing: "Saved. Your briefing comes at 07:30").waitForExistence(timeout: 10))
        shoot("briefing settings")
    }

    /// The measures open from the week's scorecard in the Inbox.
    func testTheMeasuresFromTheInbox() {
        app.openApp("inbox")
        scrollTo("inbox.scorecard.measures", timeout: 15).tap()
        XCTAssertTrue(text(containing: "3 of 4 replies were sent from OpsAPI.").waitForExistence(timeout: 10))
        XCTAssertTrue(text(containing: "5 min").exists)
        XCTAssertTrue(scrollTo("inbox.measures.lost.\(enquiry)").exists, "a lost enquiry opens its conversation")
        shoot("measures")
    }
}
