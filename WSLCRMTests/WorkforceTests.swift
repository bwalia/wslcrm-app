import SwiftUI
import XCTest
@testable import WSLCRM

/// Workforce (bwalia/opsapi#1105): the tabs each role gets, the week the server reads, and that the menu key opens
/// the native screen.
final class WorkforceTests: XCTestCase {
    func testAnOperativeSeesOnlyTheirShift() {
        XCTAssertEqual(WorkforceRights(onRota: true, punch: true).tabs, [.myShift])
    }

    func testASupervisorSeesTheBoardAndInbox() {
        XCTAssertEqual(WorkforceRights(onRota: true, punch: true, supervise: true, askCover: true).tabs, [.myShift, .now, .inbox])
    }

    func testAManagerOffTheRotaPlansAndReports() {
        let rights = WorkforceRights(onRota: false, supervise: true, plan: true, cover: true, approveSwaps: true,
                                     approveLeave: true, reports: true)
        XCTAssertEqual(rights.tabs, [.now, .inbox, .rota, .reports])
    }

    func testNoRightsNoTabs() {
        XCTAssertEqual(WorkforceRights().tabs, [])
    }

    func testTheWeekIsItsMonday() {
        var c = DateComponents()
        c.year = 2026; c.month = 12; c.day = 5; c.hour = 12   // a Saturday
        let saturday = Calendar(identifier: .gregorian).date(from: c)!
        XCTAssertEqual(WorkforceWords.week(from: saturday), "2026-11-30")
        XCTAssertEqual(WorkforceWords.week(offset: 7, from: saturday), "2026-12-07")
    }

    func testTheServersStatesHavePlainWords() {
        XCTAssertEqual(WorkforceWords.punchState("missing").0, "Not in yet")
        XCTAssertEqual(WorkforceWords.punchState("review").0, "Check location")
        XCTAssertEqual(WorkforceWords.coverReason("no_show"), "Didn't arrive")
    }

    func testTheMenuKeyOpensTheNativeScreen() {
        XCTAssertEqual(ModuleCatalog.screenKeys["workforce"], "workforce.home")
        XCTAssertTrue(NativeModules.serverKeys.contains("workforce"))
        XCTAssertFalse(NativeModules.notYetNative.contains("workforce"))
    }

    func testTodayParsesTheServersShape() {
        let json = """
        {"success":true,"data":{"now":"2026-12-05T20:47","current":{"uuid":"s1","site":"NGE-LDN1","site_name":"Northgate House",
         "day":"2026-12-05","start_time":"20:45","end_time":"23:59","line":"OOH","state":"not_in","punches":{},
         "tasks":[{"id":4,"area":"Washrooms","task":"Clean washrooms","frequency":"Daily"}]},
         "upcoming":{},"offers":[],"open_shifts":{},"balance":{"entitlement_h":168,"taken_h":100,"booked_h":0,"left_h":68},
         "leave":{},"swaps":{}}}
        """
        let value = try! JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
        let today = value.payload.record
        XCTAssertEqual(today.object("current")?.string("site_name"), "Northgate House")
        XCTAssertEqual(today.object("current")?.records("tasks").first?.string("task"), "Clean washrooms")
        XCTAssertEqual(today.records("upcoming").count, 0, "lua-cjson sends {} for an empty list")
        XCTAssertEqual(today.object("balance")?.int("left_h"), 68)
    }

    // MARK: Alerts and pushes (opsapi notify_people: route "workforce", the workspace uuid, no record uuid)

    func testAWorkforcePushOpensWorkforceInItsWorkspace() {
        XCTAssertEqual(AppDeepLink.target(route: "workforce", uuid: nil), .workforce)
        let link = AppDeepLink(userInfo: ["route": "workforce", "namespace_id": "ns-1"])
        XCTAssertEqual(link?.target, .workforce)
        XCTAssertEqual(link?.namespaceId, "ns-1", "a push from another workspace switches there first")
    }

    func testAWorkforceAlertInTheListOpensWorkforce() throws {
        let json = #"{"success":true,"data":{"uuid":"n1","type":"workforce","title":"Can you take a shift?","#
            + #""data":"{\"link\":\"/workforce\",\"route\":\"workforce\",\"namespace_id\":\"ns-1\"}"}}"#
        let row = try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8)).payload.record
        let alert = try XCTUnwrap(InboxNotification(alert: row))
        XCTAssertEqual(alert.record, .workforce)
        XCTAssertEqual(alert.systemImage, "calendar.badge.clock")
    }

    @MainActor
    func testItOpensForSomeoneWithWorkforceAndSaysWhyOtherwise() {
        XCTAssertTrue(RecordLinks.handles(.workforce))
        let worker = PermissionSet(isAdmin: false, isOwner: false, grants: ["wf_shifts": ["read"]], menuKeys: ["workforce"])
        var path = NavigationPath()
        XCTAssertTrue(RecordLinks.append(.workforce, to: &path, permissions: worker))
        XCTAssertEqual(path.count, 1)
        let other = PermissionSet(isAdmin: false, isOwner: false, grants: ["crm_leads": ["read"]], menuKeys: ["crm"])
        var none = NavigationPath()
        XCTAssertFalse(RecordLinks.append(.workforce, to: &none, permissions: other))
        XCTAssertEqual(RecordLinks.blockedMessage(.workforce),
                       "Your role doesn't include Workforce. Ask your manager if you need it.")
    }

    // MARK: Location

    func testEveryLocationProblemSaysWhereToFixIt() {
        for problem in [LocationProblem.servicesOff, .denied, .approximate] {
            XCTAssertTrue(problem.message.contains("Settings"), problem.message)
        }
    }

    /// Without this key iOS never asks for Precise Location, and every punch with it off goes to review.
    func testTheAppGivesItsReasonForPreciseLocation() {
        let reasons = Bundle.main.object(forInfoDictionaryKey: "NSLocationTemporaryUsageDescriptionDictionary") as? [String: String]
        XCTAssertFalse((reasons?[MyShiftView.precisePurpose] ?? "").isEmpty)
    }
}
