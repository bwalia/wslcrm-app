#if DAYBOOK
import XCTest

/// Films one Daybook use case: follows a script from `daybook-mobile/videos/scenes` through a live demo.
/// `daybook-mobile/videos/record-iphone.sh` runs it while recording the Simulator. Skipped otherwise.
final class DaybookVideoUITests: XCTestCase {
    private struct Script: Decodable {
        let slug: String
        let scenes: [Scene]
    }

    private struct Scene: Decodable {
        let only: String?
        /// How long the spoken words last, so the screen stays up for them.
        let seconds: Double?
        let ios: [Step]?
    }

    /// One thing to do. Exactly one of these is set.
    private struct Step: Decodable {
        let demo: String?
        let open: String?
        let tab: String?
        let search: String?
        let text: String?
        let id: String?
        let scroll: Int?
        let sleep: Double?
    }

    private struct Mark: Encodable {
        let start: Double
        let end: Double
    }

    /// The stretches worth keeping in each scene, and when the app came up and closed, which lines them up with the recording.
    private struct Film: Encodable {
        let scenes: [[Mark]]
        let opened: Double
        let closed: Double
    }

    private var kept: [Mark] = []
    private var began = Date()

    override func setUp() { continueAfterFailure = false }

    /// If filming stops, leave what was on screen in the log. Only fictional demo data is ever shown.
    override func tearDown() {
        guard let run = testRun, !run.hasSucceeded else { return }
        MainActor.assumeIsolated { print("ON SCREEN WHEN IT STOPPED\n" + XCUIApplication().debugDescription) }
    }

    @MainActor
    func testFilm() throws {
        guard let json = ProcessInfo.processInfo.environment["DAYBOOK_VIDEO"] else {
            throw XCTSkip("Only for filming: see daybook-mobile/videos/README.md")
        }
        let script = try JSONDecoder().decode(Script.self, from: Data(json.utf8))
        let app = XCUIApplication()
        app.launchArguments = ["-WSLResetSession"]
        app.launch()
        let demos = app.buttons["welcome.demos"]
        XCTAssertTrue(demos.waitForExistence(timeout: 30))
        demos.tap()
        let row = app.buttons["demo.\(script.slug)"]
        for _ in 0..<10 where !(row.exists && row.isHittable) { app.swipeUp(velocity: .slow) }

        // Go out to the Home Screen and back: a moment that is easy to find in the recording, just before the film starts.
        XCUIDevice.shared.press(.home)
        pause(6)
        let opened = Date().timeIntervalSince1970
        app.activate()
        XCTAssertTrue(row.waitForExistence(timeout: 10), "the list of demos didn't come back")
        pause(2)

        var scenes: [[Mark]] = []
        for scene in script.scenes where scene.only == nil || scene.only == "ios" {
            kept = []
            began = Date()
            for step in scene.ios ?? [] { perform(step, app) }
            // Long enough for the words, and never less than a moment on the last screen.
            let shown = kept.reduce(0) { $0 + $1.end - $1.start } + Date().timeIntervalSince(began)
            pause(max(2.5, (scene.seconds ?? 5) + 0.5 - shown))
            keep()
            scenes.append(kept)
        }
        pause(3)   // so the last scene can't run into the app closing
        let closed = Date().timeIntervalSince1970
        app.terminate()
        pause(2)
        let attachment = XCTAttachment(data: try JSONEncoder().encode(Film(scenes: scenes, opened: opened, closed: closed)), uniformTypeIdentifier: "public.json")
        attachment.name = "daybook-marks"
        attachment.lifetime = .keepAlways
        add(attachment)
    }

    private func keep() {
        kept.append(Mark(start: began.timeIntervalSince1970, end: Date().timeIntervalSince1970))
    }

    /// Do something that isn't worth watching, such as going back: it is left out of the film.
    @MainActor
    private func offCamera(_ work: @MainActor () -> Void) {
        keep()
        work()
        began = Date()
    }

    @MainActor
    private func perform(_ step: Step, _ app: XCUIApplication) {
        if let slug = step.demo {
            pause(1)
            app.buttons["demo.\(slug)"].tap()
            XCTAssertTrue(app.buttons["tour.done"].waitForExistence(timeout: 60), "the demo didn't open")
        }
        if let key = step.open {
            offCamera { backToTour(app) }
            tap(app.buttons["menu.item.\(key)"].firstMatch, "the tour has no \(key)", app)
        }
        if let name = step.tab {
            offCamera { backToTour(app) }
            app.buttons["tour.done"].tap()
            tap(app.tabBars.buttons[name].firstMatch, "no \(name) tab", app)
        }
        if let words = step.search {
            let field = app.searchFields.firstMatch
            offCamera { for _ in 0..<6 where !(field.exists && field.isHittable) { app.swipeDown() } }
            XCTAssertTrue(field.waitForExistence(timeout: 10), "nowhere to search")
            field.tap()
            field.typeText(words + "\n")
        }
        if let words = step.text {
            // Rows can be buttons or plain text, and the search box holds the same words.
            let match = NSPredicate(format: "label CONTAINS[c] %@", words)
            let button = app.buttons.matching(match).firstMatch
            let text = app.staticTexts.matching(match).firstMatch
            _ = text.waitForExistence(timeout: 12)
            tap(button.exists ? button : text, "\(words) isn't on screen", app)
        }
        if let prefix = step.id {
            tap(app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", prefix)).firstMatch,
                "nothing called \(prefix)", app)
        }
        for _ in 0..<(step.scroll ?? 0) {
            app.swipeUp(velocity: 700)
            pause(0.8)
        }
        if let seconds = step.sleep { pause(seconds) }
    }

    /// The tour is a sheet with its own screens. Get back to its list, opening it again if it was closed.
    @MainActor
    private func backToTour(_ app: XCUIApplication) {
        let done = app.buttons["tour.done"]
        let cancel = app.navigationBars.buttons.matching(NSPredicate(format: "label IN {'Done', 'Close', 'Cancel'}")).firstMatch
        // An open search hides the bar's own buttons, and its close button isn't always in the bar.
        let endSearch = app.buttons.matching(NSPredicate(format: "label ==[c] 'close' OR label ==[c] 'cancel'")).firstMatch
        let back = app.navigationBars.buttons.firstMatch
        for _ in 0..<6 where !done.exists {
            if cancel.exists, cancel.isHittable { cancel.tap() }
            else if app.buttons["demo.tour"].exists, app.buttons["demo.tour"].isHittable { app.buttons["demo.tour"].tap() }
            else if back.exists, back.isHittable { back.tap() }
            else if endSearch.exists, endSearch.isHittable { endSearch.tap() }
            else { app.swipeDown() }
            _ = done.waitForExistence(timeout: 3)
        }
        XCTAssertTrue(done.waitForExistence(timeout: 10), "couldn't get back to the tour")
    }

    @MainActor
    private func tap(_ element: XCUIElement, _ problem: String, _ app: XCUIApplication) {
        _ = element.waitForExistence(timeout: 15)
        for _ in 0..<8 where !(element.exists && element.isHittable) { app.swipeUp(velocity: 700) }
        XCTAssertTrue(element.exists && element.isHittable, problem)
        element.tap()
        pause(1)
    }

    private func pause(_ seconds: Double) {
        if seconds > 0 { Thread.sleep(forTimeInterval: seconds) }
    }
}
#endif
