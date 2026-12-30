import XCTest

/// The AI in the middle of the bottom bar, as a first-time user finds it (stub server, `-UITestAssistant`): the large
/// button sits between the shortcuts, opens the assistant on whichever tab is in front, goes away with the bar while the
/// chat is open, and Back returns to that tab.
@MainActor
final class AssistantTabUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws { continueAfterFailure = false }

    private func launch(_ arguments: [String]) {
        app = XCUIApplication()
        app.launchArguments = ["-UITestStubServer", "-UITestRole", "manager"] + arguments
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
        XCTAssertTrue(app.tabBars.buttons["Home"].waitForExistence(timeout: 30))
    }

    private var ai: XCUIElement { app.tabBars.buttons["Ask AI"] }
    private var composer: XCUIElement { app.descendants(matching: .any).matching(identifier: "assistant.composer").firstMatch }

    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    func testTheAIIsInTheMiddleAndOpensOnTheTabInFront() {
        launch(["-UITestAssistant"])
        sleep(2)
        shot("ai-tab-home")
        let labels = app.tabBars.buttons.allElementsBoundByIndex.map(\.label)
        XCTAssertEqual(labels.count, 5, "\(labels)")
        XCTAssertEqual(labels.first, "Home")
        XCTAssertEqual(labels[2], "Ask AI", "in the middle: \(labels)")
        XCTAssertEqual(labels.last, "Apps")
        XCTAssertEqual(ai.frame.midX, app.frame.midX, accuracy: 12, "its own tab is under the round button")
        // From iOS 26 tabs overlap when space is short: more than this and Home's highlight colours the next name.
        let home = app.tabBars.buttons["Home"].frame, apps = app.tabBars.buttons["Apps"].frame, beside = app.shortcutTabs.map(\.frame)
        XCTAssertLessThan(home.maxX - beside[0].minX, 18.5, "the name after Home is clear of its highlight")
        XCTAssertLessThan(beside[1].maxX - apps.minX, 18.5, "the name before Apps is clear of its highlight")

        // From a work area: the assistant opens on it, and Back is that work area again.
        let hub = app.shortcutTabs[0]
        let name = hub.label
        hub.tap()
        sleep(1)
        shot("ai-tab-hub")
        ai.tap()
        XCTAssertTrue(composer.waitForExistence(timeout: 15), "the assistant opened")
        sleep(1)
        XCTAssertFalse(app.tabBars.firstMatch.exists && app.tabBars.firstMatch.isHittable, "the chat has the whole screen")
        shot("ai-tab-chat")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.tabBars.buttons[name].waitForExistence(timeout: 10))
        XCTAssertTrue(app.tabBars.buttons[name].isSelected, "back on \(name)")
        sleep(1)
        shot("ai-tab-back")

        // The raised part of the button, above the bar, works too.
        app.tabBars.buttons["Apps"].tap()
        app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: app.frame.midX, dy: app.tabBars.firstMatch.frame.minY - 4)).tap()
        XCTAssertTrue(composer.waitForExistence(timeout: 15), "the top of the round button opens it")
    }

    func testWithoutTheAITheBarKeepsItsShortcuts() {
        launch([])
        XCTAssertFalse(ai.exists, "not in their menu, not on the bar")
        XCTAssertEqual(app.shortcutTabs.count, 3)
        shot("ai-tab-without")
    }
}
