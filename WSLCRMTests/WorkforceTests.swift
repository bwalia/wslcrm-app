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
}
