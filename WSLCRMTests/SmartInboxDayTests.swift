import SwiftUI
import XCTest
@testable import WSLCRM

/// Smart Inbox phase 3 (bwalia/opsapi#1185): bills recorded on purchase orders, next steps, the morning briefing,
/// earned AutoPilot and the measures. The `inbox_p3_*` fixtures are the server's own answers, saved from
/// `lapis/spec/inbox-p3-e2e` (synthetic mail and records).
@MainActor
final class SmartInboxDayTests: XCTestCase {
    private func data<T: Decodable & Sendable>(_ type: T.Type, _ fixture: String) throws -> T {
        try Fixture.decode(Envelope.Standard<T>.self, from: fixture).data
    }

    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder.opsAPI().decode(T.self, from: Data(json.utf8))
    }

    private func encoded(_ value: some Encodable) throws -> [String: Any] {
        let data = try JSONEncoder.opsAPI().encode(value)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func bills() throws -> [SmartInboxBill] { try data(LossyArray<SmartInboxBill>.self, "inbox_p3_bills").elements }

    private func bill(_ filename: String) throws -> SmartInboxBill {
        try XCTUnwrap(bills().first { $0.filename == filename })
    }

    private func steps() throws -> SmartInboxMySteps { try data(SmartInboxMySteps.self, "inbox_p3_steps") }

    // MARK: Bills

    func testBillsReadFromTheServer() throws {
        let all = try bills()
        XCTAssertEqual(all.count, 4)

        let plain = try bill("INV-77.pdf")
        XCTAssertTrue(plain.isReady)
        XCTAssertFalse(plain.needsConfirm)
        XCTAssertTrue(plain.warnings.isEmpty)
        XCTAssertEqual(plain.fields?.number, "INV-77")
        XCTAssertEqual(plain.purchaseOrder?.number, "PO-000123")
        XCTAssertEqual(plain.choices.first?.uuid, plain.purchaseOrder?.uuid, "the matched order comes first")
        XCTAssertEqual(plain.suggestion, "Record INV-77 (£1,488.00) on PO-000123?")
        XCTAssertEqual(plain.matchHow, "number")

        let bank = try bill("bill-2.pdf")
        XCTAssertTrue(bank.needsConfirm)
        XCTAssertEqual(bank.serious.map(\.code), ["bank_changed"])
        XCTAssertTrue(bank.aiHelped)

        let lookalike = try bill("LK-1.pdf")
        XCTAssertTrue(lookalike.needsConfirm)
        XCTAssertTrue(lookalike.serious.contains { $0.code == "lookalike" })
        XCTAssertEqual(lookalike.choices.map(\.number), ["PO-000124"], "no other open orders: just the matched one")

        let failed = try bill("scan.pdf")
        XCTAssertTrue(failed.isFailed)
        XCTAssertEqual(failed.error, "This file isn't a PDF, so it can't be read.")
        XCTAssertNil(failed.fields)
    }

    func testARecordedBillSaysWhereItWent() throws {
        let recorded = try data(SmartInboxBill.self, "inbox_p3_bill_recorded")
        XCTAssertTrue(recorded.isRecorded)
        XCTAssertNotNil(recorded.recordedPoUuid)
        XCTAssertNotNil(recorded.decidedAt)
    }

    func testRecordingChecksFirstAndSendsOnlyWhatChanged() throws {
        let bank = try bill("bill-2.pdf")
        let po = try XCTUnwrap(bank.purchaseOrder?.uuid)
        let untouched = SmartInboxBillEdit(bank.fields)

        XCTAssertEqual(SmartInboxBillCard.recordProblem(bill: bank, po: "", checked: true, editing: false, edit: untouched),
                       "Pick the purchase order this bill is for.")
        XCTAssertEqual(SmartInboxBillCard.recordProblem(bill: bank, po: po, checked: false, editing: false, edit: untouched),
                       "Tick the box to say you’ve checked it with the supplier.")
        XCTAssertNil(SmartInboxBillCard.recordProblem(bill: bank, po: po, checked: true, editing: false, edit: untouched))

        let plainBody = try encoded(SmartInboxBillCard.body(bill: bank, po: po, editing: false, edit: untouched))
        XCTAssertEqual(plainBody["po_uuid"] as? String, po)
        XCTAssertEqual(plainBody["confirm_risk"] as? Bool, true)
        XCTAssertNil(plainBody["fields"], "nothing changed: no fields")

        var changed = untouched
        changed.total = "1,500.00"
        changed.dueDate = ""
        let body = try encoded(SmartInboxBillCard.body(bill: bank, po: po, editing: true, edit: changed))
        let fields = try XCTUnwrap(body["fields"] as? [String: Any])
        XCTAssertEqual(fields["total"] as? Double, 1500)
        if bank.fields?.dueDate != nil { XCTAssertTrue(fields["due_date"] is NSNull, "a cleared field is sent as null") }
        XCTAssertNil(fields["number"], "the number wasn't changed")

        let plain = try bill("INV-77.pdf")
        let noRisk = try encoded(SmartInboxBillCard.body(bill: plain, po: "x", editing: false, edit: SmartInboxBillEdit(plain.fields)))
        XCTAssertNil(noRisk["confirm_risk"], "no serious warning: no confirmation sent")
    }

    func testTheBillEditorSaysWhatsWrongInPlainWords() {
        var edit = SmartInboxBillEdit()
        XCTAssertEqual(edit.problem, "Fill in the bill’s number.")
        edit.number = "INV-1"
        XCTAssertEqual(edit.problem, "Fill in the bill’s date.")
        edit.invoiceDate = "2026-12-01"
        XCTAssertEqual(edit.problem, "Fill in the bill’s total.")
        edit.total = "twelve"
        XCTAssertEqual(edit.problem, "Amounts are numbers, like 1240.00.")
        edit.total = "£1,240"
        XCTAssertNil(edit.problem)
        edit.dueDate = "next week"
        XCTAssertEqual(edit.problem, "The due date needs a whole date.")
        XCTAssertEqual(SmartInboxBillEdit.parse("£1,240.50"), Decimal(string: "1240.50"))
        XCTAssertEqual(SmartInboxBillEdit.amount(1240), "1240.00")
    }

    // MARK: Next steps

    func testStepsComeLateFirstThenEverythingElse() throws {
        let s = try steps()
        XCTAssertEqual(s.waiting.count, 4)
        XCTAssertEqual(s.followups.count, 7)
        XCTAssertEqual(s.bills.count, 1)
        let rows = s.rows
        XCTAssertEqual(rows.count, 13, "no row twice")
        guard case .step(let first) = rows[0] else { return XCTFail("a late reply first") }
        XCTAssertEqual(first.kind, "waiting")
        XCTAssertTrue(first.overdue)
        XCTAssertTrue(first.mine)
        guard case .lead(let lead) = rows[1] else { return XCTFail("then the late lead step") }
        XCTAssertEqual(lead.uuid, "l-step")
        XCTAssertEqual(lead.headline, "Call Sarah Step")
        XCTAssertEqual(lead.nextBestAction?.label, "Call Sarah about the quote")
        XCTAssertEqual(rows.last?.id, s.bills.first?.key, "bills last")
        XCTAssertEqual(rows.filter { $0.group == "Late" }.count, 2)
    }

    func testEachStepOffersOnlyWhatFitsIt() throws {
        let s = try steps()
        let waiting = SmartInboxMySteps.Row.step(try XCTUnwrap(s.waiting.first))
        XCTAssertEqual(SmartInboxDayModel.acts(for: waiting, canUpdateInbox: true), [.done, .tomorrow])
        XCTAssertEqual(SmartInboxDayModel.acts(for: waiting, canUpdateInbox: false), [], "read-only: just open it")

        let expiring = try XCTUnwrap(s.followups.first { $0.kind == "quote_expiring" })
        XCTAssertEqual(SmartInboxDayModel.acts(for: .step(expiring), canUpdateInbox: false), [.done, .tomorrow, .notRelevant],
                       "no phone number: no Call")
        XCTAssertTrue(SmartInboxMySteps.Row.step(expiring).opensSomething)
        XCTAssertEqual(SmartInboxMySteps.Row.step(expiring).email, "exp@cust.test")

        let reorder = try XCTUnwrap(s.followups.first { $0.kind == "reorder" })
        XCTAssertFalse(SmartInboxMySteps.Row.step(reorder).opensSomething, "a customer due to reorder has no screen")
        XCTAssertEqual(reorder.headline, "reg@cust.test usually orders about now")

        let bill = try XCTUnwrap(s.bills.first)
        XCTAssertEqual(SmartInboxDayModel.acts(for: .step(bill), canUpdateInbox: true), [], "a bill is recorded on its conversation")
        XCTAssertEqual(bill.conversationUuid, bill.threadUuid)
        XCTAssertEqual(bill.headline, "A bill from accounts@parts.test couldn’t be read")
        XCTAssertEqual(bill.detail, "This file isn't a PDF, so it can't be read.")

        let lead = try XCTUnwrap(s.leads?.overdue.first)
        XCTAssertEqual(SmartInboxDayModel.acts(for: .lead(lead), canUpdateInbox: true), [], "no phone: nothing to tap but the lead")

        XCTAssertEqual(SmartInboxDayModel.feedbackAction(.tomorrow), .snooze)
        XCTAssertEqual(SmartInboxDayModel.message(.done, waiting: true), "Marked as done.")
        XCTAssertNil(SmartInboxDayModel.message(.called, waiting: false))
    }

    func testStepFeedbackBody() throws {
        let body = try encoded(SmartInboxStepFeedbackBody(key: "quote_quiet:q-1", action: SmartInboxStepAction.snooze.rawValue,
                                                          preset: SmartInboxSnoozePreset.tomorrow.rawValue))
        XCTAssertEqual(body["key"] as? String, "quote_quiet:q-1")
        XCTAssertEqual(body["action"] as? String, "snooze")
        XCTAssertEqual(body["preset"] as? String, "tomorrow")
        XCTAssertEqual(SmartInboxStepAction.notRelevant.rawValue, "not_relevant")
    }

    // MARK: The morning briefing

    func testTheBriefingAndItsSettings() throws {
        let answer = try data(SmartInboxBriefingAnswer.self, "inbox_p3_briefing")
        let latest = try XCTUnwrap(answer.latest)
        XCTAssertEqual(latest.status, "sent")
        XCTAssertEqual(latest.lines.count, 4)
        XCTAssertFalse(latest.wordedByAI)
        XCTAssertTrue(latest.read)
        XCTAssertEqual(latest.date, "2026-12-12")
        XCTAssertEqual(answer.settings.time, "10:08")
        XCTAssertEqual(answer.settings.zone, "Europe/London")
        XCTAssertNil(answer.settings.timezone)
        XCTAssertTrue(answer.settings.email)
        XCTAssertFalse(answer.settings.isOff)
        XCTAssertEqual(answer.preview?.lines.count, 4)

        let none = try data(SmartInboxBriefingAnswer.self, "inbox_p3_briefing_none")
        XCTAssertNil(none.latest)
        XCTAssertNil(none.todays)
        XCTAssertEqual(none.lines, none.preview?.lines, "before it comes: what it would say now")
        XCTAssertFalse(none.isEmpty)
        XCTAssertEqual(none.settings.time, "07:30")

        let one = try data(SmartInboxBriefing.self, "inbox_p3_briefing_one")
        XCTAssertEqual(one.uuid, latest.uuid)
        XCTAssertEqual(SmartInboxBriefingView.title(one), "Saturday 12 December")
    }

    func testTodayIsTheDayInThePersonsOwnZone() throws {
        let lateEvening = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-12T23:30:00Z"))
        XCTAssertEqual(SmartInboxBriefing.today(in: "Europe/London", now: lateEvening), "2026-12-12")
        XCTAssertEqual(SmartInboxBriefing.today(in: "Asia/Tokyo", now: lateEvening), "2026-12-13")
    }

    func testBriefingSettingsSendOnlyWhatAPersonCanChange() throws {
        var prefs = try decode(SmartInboxBriefingPrefs.self,
                               #"{"enabled":true,"time":"07:30","push":true,"email":false,"timezone":null,"zone":"Europe/London","workspace_enabled":false}"#)
        XCTAssertTrue(prefs.isOff, "switched off for the workspace")
        var body = try encoded(prefs)
        XCTAssertEqual(Set(body.keys), ["enabled", "time", "push", "email", "timezone"])
        XCTAssertTrue(body["timezone"] is NSNull, "null: the workspace's zone")
        prefs.timezone = "Asia/Tokyo"
        body = try encoded(prefs)
        XCTAssertEqual(body["timezone"] as? String, "Asia/Tokyo")
        XCTAssertEqual(SmartInboxBriefingPrefs.hhmm(prefs.timeAsDate), "07:30")
        XCTAssertTrue(SmartInboxBriefingView.when(prefs).contains("switched off for this workspace"))
    }

    // MARK: AutoPilot

    func testAutoPilotProgressInPlainWords() throws {
        let earned = try data(SmartInboxAutopilotProgress.self, "inbox_p3_autopilot")
        XCTAssertTrue(earned.earned)
        XCTAssertTrue(earned.text.hasPrefix("AutoPilot is earned"))
        let notYet = try data(SmartInboxAutopilotProgress.self, "inbox_p3_autopilot_not_earned")
        XCTAssertFalse(notYet.earned)
        XCTAssertTrue(notYet.text.contains("So far: \(notYet.checked) of \(notYet.needed)"), notYet.text)
    }

    func testAutoPilotIsOfferedOnlyOnceEarned() throws {
        func bundle(earned: Bool, mode: String) throws -> SmartInboxSettingsBundle {
            try decode(SmartInboxSettingsBundle.self, """
            {"settings":{"mode":"\(mode)"},"models":[],"modes":["pilot","copilot","autopilot"],
             "autopilot":{"earned":\(earned),"checked":3,"needed":50,"rate":1,"declines":0,"reversals":0}}
            """)
        }
        XCTAssertEqual(try bundle(earned: false, mode: "copilot").openModes, ["pilot", "copilot"])
        XCTAssertEqual(try bundle(earned: true, mode: "copilot").openModes, ["pilot", "copilot", "autopilot"])
        XCTAssertEqual(try bundle(earned: false, mode: "autopilot").openModes, ["pilot", "copilot", "autopilot"],
                       "kept on screen while it is on, so it can be switched off")
        XCTAssertEqual(SmartInboxSettingsView.modeName("autopilot"), "AutoPilot")
    }

    func testTheThankYouEmailIsChecked() {
        let standard = SmartInboxSettings().ackText
        XCTAssertNil(SmartInboxAck.problem(standard))
        XCTAssertEqual(SmartInboxAck.preview(standard),
                       "Hi Sarah,\n\nThank you for your email. We've got your enquiry and will reply by 2pm today.")
        XCTAssertEqual(SmartInboxAck.problem("  "), "The thank-you email can’t be empty.")
        XCTAssertEqual(SmartInboxAck.problem("Thanks!"), "Say when you’ll reply: keep {reply_by} in the thank-you email.")
        XCTAssertNotNil(SmartInboxAck.problem("See www.example.com, we reply by {reply_by}"))
        XCTAssertEqual(SmartInboxAck.problem("Hi {name}, by {reply_by}"), "Only {first_name} and {reply_by} can be filled in.")
        XCTAssertNotNil(SmartInboxAck.problem(String(repeating: "a", count: 1_001) + "{reply_by}"))
    }

    func testAutoPilotsThankYouIsNotThePersonsOwnSend() throws {
        let items = try data(LossyArray<SmartInboxOutboxItem>.self, "inbox_p3_outbox_ack").elements
        let ack = try XCTUnwrap(items.first)
        XCTAssertTrue(ack.autopilot)
        XCTAssertTrue(ack.isQueued)
        XCTAssertTrue(ack.mine, "anyone may stop it")
        XCTAssertFalse(ack.isMyQueuedSend, "so it never shows in the undo bar, nor opens in the composer")
        let before = try XCTUnwrap(ack.sendAfter).addingTimeInterval(-60)
        let line = SmartInboxThreadView.ackLine(ack, name: "Sarah Lead", now: before)
        XCTAssertTrue(line.hasPrefix("AutoPilot will thank Sarah at "), line)
        XCTAssertEqual(SmartInboxThreadView.ackLine(ack, name: nil, now: Date.distantFuture),
                       "AutoPilot will thank them in a moment, and say when you’ll reply.")
    }

    // MARK: Measures

    func testMeasuresFromTheServer() throws {
        let m = try data(SmartInboxMeasures.self, "inbox_p3_measures")
        XCTAssertEqual(m.days, 30)
        XCTAssertEqual(m.coverage.replies, 4)
        XCTAssertEqual(m.coverage.fromOpsapi, 3)
        XCTAssertEqual(m.coverage.rate, 0.75)
        XCTAssertEqual(m.firstReply.medianText, "5 min")
        XCTAssertEqual(m.firstReply.onTime, 2)
        XCTAssertEqual(m.firstReply.count, 3)
        XCTAssertEqual(m.firstReply.targetMinutes, 120)
        XCTAssertEqual(m.lost.count, 2)
        XCTAssertEqual(m.lost.afterDays, 2)
        XCTAssertEqual(m.lost.examples.count, 2)
        XCTAssertNotNil(m.lost.examples.first?.createdAt, "a database timestamp still reads")
        XCTAssertEqual(m.accuracy.agreed, 3)
        XCTAssertEqual(m.accuracy.changed, 1)
        XCTAssertEqual(m.cost.calls, 7)
        XCTAssertEqual(m.cost.total, 0.034, accuracy: 0.0001)
        XCTAssertEqual(m.cost.perDay.count, 2)
        XCTAssertNotNil(m.cost.perDay.first?.date)
        XCTAssertEqual(m.cost.dailyCap, 2)
        XCTAssertEqual(SmartInboxMeasures.percent(0.75), "75%")
        XCTAssertEqual(SmartInboxMeasures.dollars(0.034), "$0.03")
        XCTAssertEqual(SmartInboxMeasures.dollars(0.001), "under $0.01")
        XCTAssertEqual(SmartInboxMeasures.dollars(0), "$0.00")
    }

    // MARK: Opening it

    func testABriefingPushOpensTheBriefing() throws {
        XCTAssertEqual(AppDeepLink.target(route: "briefing", uuid: "b-1"), .briefing("b-1"))
        XCTAssertEqual(AppDeepLink(url: try XCTUnwrap(URL(string: "wslcrm://briefing/b-2")))?.target, .briefing("b-2"))
        XCTAssertEqual(AppDeepLink(userInfo: ["route": "briefing", "uuid": "b-3"])?.target, .briefing("b-3"))
        XCTAssertTrue(RecordLinks.handles(.briefing("b-1")))

        let reader = PermissionSet(isAdmin: false, isOwner: false, grants: ["inbox": ["read"]], menuKeys: ["inbox"])
        var path = NavigationPath()
        XCTAssertTrue(RecordLinks.append(.briefing("b-1"), to: &path, permissions: reader))
        XCTAssertEqual(path.count, 1)

        let other = PermissionSet(isAdmin: false, isOwner: false, grants: ["crm_leads": ["read"]], menuKeys: [])
        var none = NavigationPath()
        XCTAssertFalse(RecordLinks.append(.briefing("b-1"), to: &none, permissions: other))
        XCTAssertTrue(RecordLinks.blockedMessage(.briefing("b-1")).contains("Inbox"))
    }

    func testTheNewScreensResolve() {
        XCTAssertEqual(SmartInboxDayAPI.briefing(inScreen: "inbox.briefing"), .some(nil))
        XCTAssertEqual(SmartInboxDayAPI.briefing(inScreen: SmartInboxDayAPI.briefingScreen("b-9")), .some("b-9"))
        XCTAssertTrue(SmartInboxDayAPI.briefing(inScreen: SmartInboxAPI.screen) == .none, "not the briefing")
        XCTAssertNotNil(ModuleCatalog.screen(SmartInboxDayAPI.briefingScreen(nil)))
        XCTAssertNotNil(ModuleCatalog.screen(SmartInboxDayAPI.briefingScreen("b-9")))
        XCTAssertNotNil(ModuleCatalog.screen(SmartInboxDayAPI.stepsScreen))
        XCTAssertNotNil(ModuleCatalog.screen(SmartInboxAPI.measuresScreen))
    }
}
