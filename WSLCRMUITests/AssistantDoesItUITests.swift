import XCTest

/// "Do it for me" from Home, as a first-time user would (stub server, `-UITestAssistant`; the same conversation shape
/// the website draws, opsapi docs/ai-actions/conversation.md): Maya types a request in Home's box, the assistant adds
/// a lead (shown as a done item to open), asks once for two deletes (one card, two numbered steps), and after the OK
/// carries on by itself to a last answer with an Open button and a suggested reply. The done item opens the lead's
/// own screen, not a web page.
@MainActor
final class AssistantDoesItUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-UITestStubServer", "-UITestRole", "shop", "-UITestAssistant"]
        app.launch()
    }

    private func any(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func text(containing words: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
    }

    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func signIn() {
        let identifier = app.textFields["login.identifier"]
        XCTAssertTrue(identifier.waitForExistence(timeout: 15))
        identifier.tap()
        identifier.typeText("maya.collins@dbs-limited.example\n")
        app.typeText("correct-horse\n")
        let code = app.textFields["twofactor.code"]
        XCTAssertTrue(code.waitForExistence(timeout: 10))
        code.tap()
        code.typeText("123456")
        let verify = app.buttons["twofactor.submit"]
        if verify.waitForExistence(timeout: 3), verify.isHittable { verify.tap() }
    }

    func testAskOnceFromHomeAndItGetsItDone() {
        signIn()
        let box = any("home.command.field")
        XCTAssertTrue(box.waitForExistence(timeout: 20), "Home's ask box")
        box.tap()
        box.typeText("Add Jo Bloggs as a lead and delete the two old test leads")
        any("home.command.go").tap()

        // What it did, and what it needs an OK for, in one look.
        let done = any("assistant.done")
        XCTAssertTrue(done.waitForExistence(timeout: 20), "the new lead comes back as something to open")
        XCTAssertTrue(done.label.contains("Created") && done.label.contains("Jo Bloggs"), done.label)
        let steps = app.descendants(matching: .any).matching(identifier: "assistant.step")
        XCTAssertTrue(steps.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(steps.count, 2, "two deletes, one card")
        XCTAssertTrue(steps.element(boundBy: 0).label.hasPrefix("1. Delete lead Old Test A"))
        let confirm = app.buttons["assistant.confirm"]
        XCTAssertEqual(confirm.label, "Yes, do all 2")
        shot("assistant-steps")

        confirm.tap()
        XCTAssertTrue(text(containing: "All done: Jo is added").waitForExistence(timeout: 30),
                      "after the OK it carries on by itself to the last answer")
        XCTAssertFalse(app.buttons["assistant.confirm"].exists, "nothing left to confirm")
        XCTAssertTrue(any("assistant.offer").exists, "the place it worked in, as a button")
        XCTAssertTrue(any("assistant.quickReply").exists, "a suggested reply to tap")
        shot("assistant-done")

        // The done item opens the lead's own screen.
        let item = any("assistant.done")
        for _ in 0..<6 where !item.isHittable { app.swipeDown() }
        item.tap()
        XCTAssertTrue(text(containing: "Bloggs").waitForExistence(timeout: 15), "the lead's screen")
        shot("assistant-opened-lead")
    }
}
