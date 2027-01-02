import XCTest

/// Sets against the stub server: staff price one, share it and use a supplier's price; the supplier prices it, comments, claims it and
/// sends a Set of their own.
@MainActor
final class SetsUITests: XCTestCase {
    private var app: XCUIApplication!

    private func signIn(_ role: String) {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments = ["-UITestStubServer", "-UITestRole", role]
        app.launch()
        let identifier = app.textFields["login.identifier"]
        XCTAssertTrue(identifier.waitForExistence(timeout: 20))
        identifier.tap()
        identifier.typeText("someone\n")
        app.typeText("correct-horse\n")
        let code = app.textFields["twofactor.code"]
        XCTAssertTrue(code.waitForExistence(timeout: 20))
        code.tap()
        code.typeText("123456")
        let verify = app.buttons["twofactor.submit"]
        if verify.waitForExistence(timeout: 3), verify.isHittable { verify.tap() }
    }

    private func element(_ identifier: String) -> XCUIElement { app.descendants(matching: .any).matching(identifier: identifier).firstMatch }
    private func text(_ words: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
    }

    /// Scrolls to it. The keyboard, when up, hides the bottom of the screen.
    @discardableResult
    private func reach(_ identifier: String, line: UInt = #line) -> XCUIElement {
        let target = element(identifier)
        _ = target.waitForExistence(timeout: 5)
        // Within the top half: the keyboard, when it's up, has the rest.
        let (high, low) = (app.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.2)), app.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5)))
        for _ in 0..<20 where !(target.exists && target.isHittable) {
            low.press(forDuration: 0.02, thenDragTo: high)
        }
        XCTAssertTrue(target.exists && target.isHittable, "can't reach \(identifier)", line: line)
        return target
    }

    private func type(_ words: String, into identifier: String, line: UInt = #line) {
        let field = reach(identifier, line: line)
        field.tap()
        field.typeText(words)
    }

    private func shoot(_ name: String) {
        let shot = app.screenshot()
        let attachment = XCTAttachment(screenshot: shot)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        if let folder = ProcessInfo.processInfo.environment["SETS_SHOTS"], !folder.isEmpty {
            try? shot.pngRepresentation.write(to: URL(fileURLWithPath: folder).appendingPathComponent("\(name).png"))
        }
    }

    func testASupplierPricesAndClaimsASet() {
        signIn("supplier")
        XCTAssertTrue(element("supplier.leads").waitForExistence(timeout: 20))
        app.segmentedControls.buttons["Sets to price"].tap()
        XCTAssertTrue(element("supplier.set.sent-1").waitForExistence(timeout: 10))
        shoot("supplier-1-list")
        element("supplier.set.sent-1").tap()
        XCTAssertTrue(element("supplier.setPage").waitForExistence(timeout: 10))
        type("10000", into: "supplier.set.price.line-1")
        shoot("supplier-2-price")
        reach("supplier.set.sendPrices").tap()
        XCTAssertTrue(element("sets.done").waitForExistence(timeout: 10), "told the prices went")
        shoot("supplier-3-sent")

        reach("supplier.set.own").tap()
        type("One bigger switch", into: "ownSet.title")
        reach("ownSet.add").tap()
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap()
        search.typeText("switch")
        XCTAssertTrue(element("ownSet.product.sw64").waitForExistence(timeout: 10))
        element("ownSet.product.sw64").tap()
        type("700", into: "ownSet.price.sw64")
        shoot("supplier-4-own")
        reach("ownSet.send").tap()
        XCTAssertTrue(text("Waiting for an answer").waitForExistence(timeout: 10))

        type("Could they wait two weeks?", into: "supplier.set.words")
        reach("supplier.set.sendComment").tap()
        XCTAssertTrue(text("Alex Morgan").waitForExistence(timeout: 10))
        shoot("supplier-5-comment")
        reach("supplier.set.claim").tap()
        XCTAssertTrue(app.alerts.buttons["Claim it"].waitForExistence(timeout: 5))
        app.alerts.buttons["Claim it"].tap()
        XCTAssertTrue(text("It’s yours").waitForExistence(timeout: 10))
        let waiting = text("Waiting for the customer to agree")
        for _ in 0..<8 where !(waiting.exists && waiting.isHittable) { app.swipeDown() }
        XCTAssertTrue(waiting.exists, "told why the customer isn't shown yet")
        shoot("supplier-6-claimed")
    }

    func testStaffPriceShareAndUseASuppliersPrices() {
        signIn("shop")
        let apps = app.tabBars.buttons["Apps"].firstMatch
        XCTAssertTrue(apps.waitForExistence(timeout: 20))
        app.openApp("shop")
        reach("shop.sets").tap()
        XCTAssertTrue(text("Sample University").waitForExistence(timeout: 10))
        shoot("staff-1-projects")
        element("sets.new").tap()
        reach("sets.new.customer").tap()
        XCTAssertTrue(element("sets.customer.account-1").waitForExistence(timeout: 10))
        element("sets.customer.account-1").tap()
        type("New lab", into: "sets.new.name")
        shoot("staff-1b-new")
        reach("sets.new.make").tap()
        XCTAssertTrue(element("sets.projectPage").waitForExistence(timeout: 10), "the new project opens")
        reach("sets.set.set-1").tap()
        XCTAssertTrue(element("set.page").waitForExistence(timeout: 10))
        shoot("staff-2-set")

        element("set.line.line-1").tap()
        XCTAssertTrue(element("setLine.price").waitForExistence(timeout: 5))
        type("11500", into: "setLine.price")
        shoot("staff-3-line")
        element("setLine.save").tap()
        XCTAssertTrue(text("This customer’s own price").waitForExistence(timeout: 10))

        reach("set.link").tap()
        type("finance@sample-university.example", into: "link.emails")
        reach("link.make").tap()
        XCTAssertTrue(element("link.share").waitForExistence(timeout: 10))
        shoot("staff-4-link")
        app.buttons["Done"].firstMatch.tap()

        reach("set.supplier.supplier-1").tap()
        XCTAssertTrue(element("setSupplier.page").waitForExistence(timeout: 10))
        XCTAssertTrue(element("setSupplier.pays").waitForExistence(timeout: 5))
        shoot("staff-5-supplier")
        reach("setSupplier.use").tap()
        let confirm = app.buttons.matching(NSPredicate(format: "label == 'Use these prices'")).firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        confirm.tap()
        XCTAssertTrue(text("The customer’s prices are set").waitForExistence(timeout: 10))
        type("Could you do 14 days?", into: "setSupplier.message")
        reach("setSupplier.send").tap()
        XCTAssertTrue(text("Maya Collins").waitForExistence(timeout: 10))
        shoot("staff-6-used")
    }
}
