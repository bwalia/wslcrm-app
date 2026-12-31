import UIKit
import XCTest
@testable import WSLCRM

/// The iPad's keyboard bar closing the app (KeyboardBarGuard): iPadOS ties a strip's edges to a bar that isn't there.
@MainActor
final class KeyboardBarGuardTests: XCTestCase {
    /// The call as iPadOS makes it. Swift won't let us pass nothing as the other edge.
    private func tie(_ edge: AnyObject, to other: AnyObject?) -> NSLayoutConstraint? {
        edge.perform(NSSelectorFromString("constraintEqualToAnchor:"), with: other)?.takeUnretainedValue() as? NSLayoutConstraint
    }

    func testTyingToAMissingBarKeepsTheAppOpen() throws {
        KeyboardBarGuard.install()
        let screen = UIView(frame: CGRect(x: 0, y: 0, width: 400, height: 300)), strip = UIView()
        strip.translatesAutoresizingMaskIntoConstraints = false
        screen.addSubview(strip)
        let before = KeyboardBarGuard.saves
        let edges: [AnyObject] = [strip.leadingAnchor, strip.trailingAnchor, strip.topAnchor, strip.bottomAnchor]
        let ties = try edges.map { try XCTUnwrap(tie($0, to: nil)) }
        XCTAssertEqual(KeyboardBarGuard.saves, before + 4)

        // They can be used like any other, and hold nothing: the strip still goes where the rest of its layout says.
        NSLayoutConstraint.activate(ties + [
            strip.leadingAnchor.constraint(equalTo: screen.leadingAnchor, constant: 20),
            strip.topAnchor.constraint(equalTo: screen.topAnchor, constant: 30),
            strip.widthAnchor.constraint(equalToConstant: 100), strip.heightAnchor.constraint(equalToConstant: 50),
        ])
        screen.layoutIfNeeded()
        XCTAssertEqual(strip.frame, CGRect(x: 20, y: 30, width: 100, height: 50))
    }

    func testOrdinaryLayoutIsUntouched() throws {
        KeyboardBarGuard.install()
        KeyboardBarGuard.install() // twice is once
        let screen = UIView(frame: CGRect(x: 0, y: 0, width: 400, height: 300)), box = UIView()
        box.translatesAutoresizingMaskIntoConstraints = false
        screen.addSubview(box)
        let before = KeyboardBarGuard.saves
        let leading = try XCTUnwrap(tie(box.leadingAnchor, to: screen.leadingAnchor))
        XCTAssertTrue(leading.firstItem === box)
        XCTAssertTrue(leading.secondItem === screen)
        NSLayoutConstraint.activate([
            leading, box.trailingAnchor.constraint(equalTo: screen.trailingAnchor),
            box.topAnchor.constraint(equalTo: screen.topAnchor), box.bottomAnchor.constraint(equalTo: screen.bottomAnchor),
        ])
        screen.layoutIfNeeded()
        XCTAssertEqual(box.frame, screen.bounds)
        XCTAssertEqual(KeyboardBarGuard.saves, before)
    }
}
