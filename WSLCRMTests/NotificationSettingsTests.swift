import UserNotifications
import XCTest
@testable import WSLCRM

/// Settings › Notifications: what each permission state says and offers, on the Mac and on iPhone.
final class NotificationSettingsTests: XCTestCase {
    private func ui(_ status: UNAuthorizationStatus, mac: Bool) -> NotificationPermissionUI {
        NotificationPermissionUI.make(status, isMac: mac, appName: "Workstation")
    }

    func testNotAskedYetOffersToTurnThemOn() {
        for mac in [true, false] {
            let state = ui(.notDetermined, mac: mac)
            XCTAssertEqual(state.title, "Notifications aren't on yet")
            XCTAssertEqual(state.action, .turnOn)
            XCTAssertEqual(state.actionTitle, "Turn on notifications")
            XCTAssertFalse(state.choicesEnabled, "the switches wait until notifications are on")
            XCTAssertEqual(state.choicesNote, "Turn on notifications first, then choose what they're about.")
        }
    }

    func testOffOpensSystemSettingsOnTheMacAndSettingsOnIPhone() {
        let mac = ui(.denied, mac: true)
        XCTAssertEqual(mac.title, "Notifications are off")
        XCTAssertEqual(mac.action, .openSettings)
        XCTAssertEqual(mac.actionTitle, "Open System Settings")
        XCTAssertEqual(mac.detail, "They're turned off for Workstation on this Mac. To get them, turn on Allow notifications in "
                       + "System Settings › Notifications › Workstation.")
        XCTAssertFalse(mac.choicesEnabled)
        XCTAssertEqual(mac.choicesNote, "These work once notifications are on in System Settings.")

        let phone = ui(.denied, mac: false)
        XCTAssertEqual(phone.actionTitle, "Open Settings")
        XCTAssertTrue(phone.detail.contains("in Settings › Notifications › Workstation"))
        XCTAssertFalse(phone.detail.contains("iPhone Settings"), "never the iPhone's name on a Mac or iPad")
        XCTAssertFalse(mac.detail.contains("iPhone"))
    }

    func testOnKeepsTheChoices() {
        let state = ui(.authorized, mac: true)
        XCTAssertEqual(state.title, "Notifications are on")
        XCTAssertNil(state.action)
        XCTAssertTrue(state.choicesEnabled)
        XCTAssertNil(state.choicesNote)
        XCTAssertEqual(state.tone, .success)
    }

    func testQuietAndTemporaryPermissionStillAllowTheChoices() {
        let quiet = ui(.provisional, mac: false)
        XCTAssertEqual(quiet.title, "Notifications arrive quietly")
        XCTAssertEqual(quiet.action, .openSettings, "banners and sounds are turned on in Settings")
        XCTAssertTrue(quiet.choicesEnabled)

        let temporary = ui(.ephemeral, mac: false)
        XCTAssertEqual(temporary.title, "Notifications are on for now")
        XCTAssertNil(temporary.action)
        XCTAssertTrue(temporary.choicesEnabled)
    }

    func testTheTokenIsSentAgainOnlyWhenNotificationsAreTurnedOnLater() {
        XCTAssertTrue(PushCenter.shouldRegister(wasAllowed: false, isAllowed: true, firstRead: false, signedIn: true),
                      "turned on in System Settings, then back in the app")
        XCTAssertFalse(PushCenter.shouldRegister(wasAllowed: false, isAllowed: true, firstRead: true, signedIn: true),
                       "the first read at launch: sign-in registers")
        XCTAssertFalse(PushCenter.shouldRegister(wasAllowed: true, isAllowed: true, firstRead: false, signedIn: true))
        XCTAssertFalse(PushCenter.shouldRegister(wasAllowed: false, isAllowed: false, firstRead: false, signedIn: true))
        XCTAssertFalse(PushCenter.shouldRegister(wasAllowed: false, isAllowed: true, firstRead: false, signedIn: false))
    }

    @MainActor
    func testTheSettingsLinkIsTheAppsNotificationSettings() {
        XCTAssertEqual(PushCenter.notificationSettingsURL?.absoluteString, UIApplication.openNotificationSettingsURLString)
        XCTAssertNotNil(PushCenter.notificationSettingsURL)
    }
}
