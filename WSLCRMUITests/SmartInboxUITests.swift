import XCTest

/// Smart Inbox phase 2 against the stub server (`UITestSmartInboxStub`): answering an email from the app, the undo
/// window, and a note for the team. The stub writes what it recorded into the "how it was sorted" line
/// ("Stub: sent 1, undone 1."), so a test sees that one tap sent exactly one request.
@MainActor
final class SmartInboxUITests: XCTestCase {
    private var app: XCUIApplication!
    private let thread = "th000000-0000-4000-8000-000000000001"

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-UITestStubServer", "-UITestRole", "inbox"]
        app.launch()
        let identifier = app.textFields["login.identifier"]
        XCTAssertTrue(identifier.waitForExistence(timeout: 10))
        identifier.tap()
        // Return moves to the password and Return there signs in (see WorkforceUITests).
        identifier.typeText("nia@example.com\n")
        app.typeText("correct-horse\n")
        let code = app.textFields["twofactor.code"]
        XCTAssertTrue(code.waitForExistence(timeout: 10))
        code.tap()
        code.typeText("123456")
        let verify = app.buttons["twofactor.submit"]
        if verify.waitForExistence(timeout: 3), verify.isHittable { verify.tap() }
        app.openApp("inbox")
        let row = element("inbox.thread.\(thread)")
        XCTAssertTrue(row.waitForExistence(timeout: 15), "Priya's enquiry waits under Needs you")
        row.tap()
        XCTAssertTrue(app.buttons["inbox.reply"].waitForExistence(timeout: 10), "the conversation can be answered")
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func text(_ label: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    private func scrollTo(_ element: XCUIElement) {
        for _ in 0..<8 where !(element.exists && element.isHittable) { app.swipeUp() }
    }

    private func value(_ element: XCUIElement) -> String { element.value as? String ?? "" }

    /// Kept with the results, so a reviewer can see the screens.
    private func shoot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    /// Reply: the composer opens as a reply, sends, and Undo puts the same words back in the composer.
    func testReplyThenUndoPutsTheEmailBack() {
        app.buttons["inbox.reply"].tap()
        let subject = element("inbox.compose.subject")
        XCTAssertTrue(subject.waitForExistence(timeout: 10))
        XCTAssertEqual(value(subject), "Re: Paper for the Croydon office", "Reply opened a reply (not a forward)")
        let body = element("inbox.compose.text")
        body.tap()
        body.typeText("Yes, 40 boxes by Friday is fine.")
        shoot("composer")
        app.buttons["inbox.compose.send"].tap()

        let undo = app.buttons["inbox.undoSend"]
        XCTAssertTrue(undo.waitForExistence(timeout: 10), "the undo window shows at the bottom")
        shoot("undo window")
        undo.tap()
        let restored = element("inbox.compose.text")
        XCTAssertTrue(restored.waitForExistence(timeout: 10), "Undo opens the email again")
        XCTAssertTrue(value(restored).contains("Yes, 40 boxes by Friday is fine."), "the words came back: \(value(restored))")
        XCTAssertEqual(value(element("inbox.compose.subject")), "Re: Paper for the Croydon office")

        // Put it away and check the server saw exactly one send and one undo.
        app.buttons["inbox.compose.cancel"].tap()
        let discard = app.buttons["Throw it away"].firstMatch
        if discard.waitForExistence(timeout: 5) { discard.tap() }
        let tally = text("Stub: sent 1, undone 1.")
        scrollTo(tally)
        XCTAssertTrue(tally.waitForExistence(timeout: 10), "one send and one undo reached the server")
    }

    /// The reply buttons share a row: Forward must open a forward only.
    func testForwardOpensAForward() {
        app.buttons["inbox.forward"].tap()
        let subject = element("inbox.compose.subject")
        XCTAssertTrue(subject.waitForExistence(timeout: 10))
        XCTAssertEqual(value(subject), "Fwd: Paper for the Croydon office", "Forward opened a forward")
        let to = element("inbox.compose.to")
        XCTAssertTrue(to.exists)
        XCTAssertFalse(value(to).contains("priya@"), "a forward starts with nobody in To: \(value(to))")
    }

    /// A note for the team shows on the conversation.
    func testANoteShowsOnTheConversation() {
        let field = element("inbox.note.text")
        scrollTo(field)
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText("Priya prefers a call before 10.")
        let add = app.buttons["inbox.note.add"]
        scrollTo(add)
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()
        let note = text("Priya prefers a call before 10.")
        XCTAssertTrue(note.waitForExistence(timeout: 10), "the note shows for the team")
    }

    /// Left alone, the reply goes: the bar goes away and the email shows as sent from the app.
    func testAReplyGoesWhenTheWindowEnds() {
        app.buttons["inbox.reply"].tap()
        let body = element("inbox.compose.text")
        XCTAssertTrue(body.waitForExistence(timeout: 10))
        body.tap()
        body.typeText("On its way Friday.")
        app.buttons["inbox.compose.send"].tap()
        XCTAssertTrue(app.buttons["inbox.undoSend"].waitForExistence(timeout: 10))
        // 12 s window, then the screen looks again 3 s later.
        let gone = NSPredicate(format: "exists == false")
        expectation(for: gone, evaluatedWith: element("inbox.sending"))
        waitForExpectations(timeout: 40)
        let sentBy = text("Sent from OpsAPI by Nia Patel")
        scrollTo(sentBy)
        XCTAssertTrue(sentBy.waitForExistence(timeout: 10), "the reply shows as sent from the app")
        shoot("sent")
    }
}
