import XCTest

/// App Review 5.1.1: the privacy policy is in the app signed in or out, and anyone, whatever their role, can
/// reach Delete my account. Runs as Wes (Workforce only, no admin rights) against the stub server.
@MainActor
final class PrivacyUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-UITestStubServer", "-UITestRole", "workforce", "-UITestAskAIConsent"]
        app.launch()
    }

    private func any(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func reveal(_ element: XCUIElement) {
        for _ in 0..<6 where !(element.exists && element.isHittable) { app.swipeUp() }
    }

    private func shot(_ name: String) {
        let attachment = XCTAttachment(screenshot: app.screenshot())
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func explainsLocation() -> Bool {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH %@", "Your location, only at a punch or check-in")).firstMatch
            .waitForExistence(timeout: 5)
    }

    func testThePolicyIsOnTheSignInScreen() {
        let link = any("login.privacy")
        XCTAssertTrue(link.waitForExistence(timeout: 10))
        reveal(link)
        link.tap()
        XCTAssertTrue(explainsLocation())
        XCTAssertFalse(any("privacy.deleteAccount").exists, "signed out there is no account to delete")
        shot("privacy-signed-out")
    }

    func testAMemberWithoutAdminRightsFindsThePolicyAndDeleteMyAccount() {
        let identifier = app.textFields["login.identifier"]
        XCTAssertTrue(identifier.waitForExistence(timeout: 10))
        identifier.tap()
        identifier.typeText("wes@example.com\n")
        app.typeText("correct-horse\n")
        let code = app.textFields["twofactor.code"]
        XCTAssertTrue(code.waitForExistence(timeout: 10))
        code.tap()
        code.typeText("123456")
        // The code usually sends itself once six digits are in; if the screen is still there, send it.
        let verify = app.buttons["twofactor.submit"]
        if verify.waitForExistence(timeout: 3), verify.isHittable { verify.tap() }

        app.openProfile()
        let row = any("more.privacy")
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        reveal(row)
        row.tap()
        XCTAssertTrue(explainsLocation())
        let ai = app.switches["privacy.aiAllowed"]
        reveal(ai)
        XCTAssertEqual(ai.value as? String, "0", "AI is off until the person allows it")
        shot("privacy-signed-in")

        let delete = any("privacy.deleteAccount")
        reveal(delete)
        delete.tap()
        XCTAssertTrue(app.secureTextFields["deleteAccount.password"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS %@", "privacy@workstation.co.uk")).firstMatch.exists,
                      "says where to ask for the data to be erased")
        shot("delete-account")
    }
}
