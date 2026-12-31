import XCTest

/// Speaking to the assistant, as a first-time user finds it (stub server, `-UITestSpeech`: a simulator has no voice to
/// hear). What the real speech engine does can only be checked on a real iPhone.
@MainActor
final class DictationUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws { continueAfterFailure = false }

    private func openAssistant(speech: String) {
        app = XCUIApplication()
        app.launchArguments = ["-UITestStubServer", "-UITestRole", "manager", "-UITestAssistant", "-UITestSpeech", speech]
        app.launch()
        let identifier = app.textFields["login.identifier"]
        XCTAssertTrue(identifier.waitForExistence(timeout: 30))
        identifier.tap()
        identifier.typeText("claire.donnelly@dbs-limited.example\n")
        app.typeText("correct-horse\n")
        let code = app.textFields["twofactor.code"]
        XCTAssertTrue(code.waitForExistence(timeout: 15))
        code.tap()
        code.typeText("123456")
        let verify = app.buttons["twofactor.submit"]
        if verify.waitForExistence(timeout: 3), verify.isHittable { verify.tap() }
        let ai = app.tabBars.buttons["Ask AI"]
        XCTAssertTrue(ai.waitForExistence(timeout: 30))
        ai.tap()
        XCTAssertTrue(mic.waitForExistence(timeout: 15))
    }

    private var mic: XCUIElement { app.buttons["assistant.mic"] }
    private var status: XCUIElement { app.descendants(matching: .any).matching(identifier: "dictation.status").firstMatch }

    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testWhatIsSaidIsTypedAndSentWithItsLastWords() {
        openAssistant(speech: "works")
        mic.tap()
        XCTAssertTrue(status.waitForExistence(timeout: 5))
        XCTAssertTrue(status.label.contains("Listening"), status.label)
        let composer = app.descendants(matching: .any).matching(identifier: "assistant.composer").firstMatch
        XCTAssertEqual(composer.value as? String, "Show me today's", "it is typed as it is heard")
        shot("mic-listening")
        mic.tap()
        // The server repeats what it was sent, and answers.
        let answer = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "2 new leads today")).firstMatch
        XCTAssertTrue(answer.waitForExistence(timeout: 20), "answered")
        let sent = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "Show me today's leads")).firstMatch
        XCTAssertTrue(sent.exists, "sent with the last word")
        shot("mic-sent")
    }

    func testTheDownloadCanBeLeftAlone() {
        openAssistant(speech: "downloading")
        mic.tap()
        XCTAssertTrue(status.waitForExistence(timeout: 5))
        XCTAssertTrue(status.label.contains("one-off download from Apple"), status.label)
        shot("mic-downloading")
        XCTAssertEqual(mic.label, "Stop waiting for speech")
        mic.tap()
        XCTAssertTrue(status.waitForNonExistence(timeout: 5))
        XCTAssertEqual(mic.label, "Speak to the assistant")
    }

    func testSaysHowToSetThePhoneUp() {
        openAssistant(speech: "notSetUp")
        mic.tap()
        XCTAssertTrue(status.waitForExistence(timeout: 5))
        XCTAssertTrue(status.label.contains("Turn on Enable Dictation"), status.label)
        shot("mic-not-set-up")
    }

    func testSaysHowToAllowTheMicrophone() {
        openAssistant(speech: "notAllowed")
        mic.tap()
        XCTAssertTrue(app.buttons["dictation.openSettings"].waitForExistence(timeout: 5))
        shot("mic-not-allowed")
    }
}
