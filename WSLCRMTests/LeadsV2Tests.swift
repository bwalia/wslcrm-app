import XCTest
@testable import WSLCRM

/// Leads v2 (OpsAPI leads plan phases 1-3). Payloads are shaped as `lapis/routes/crm-leads.lua`,
/// `lib/crm/lead-health.lua`, `lib/leads/compare.lua` and `lib/leads/stage-engine.lua` return them.
final class LeadsV2Tests: XCTestCase {
    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder.opsAPI().decode(type, from: Data(json.utf8))
    }

    func testHealthPicksTheWorstCheckAndItsFix() throws {
        let health = try decode(LeadHealth.self, #"""
        {"status":"bad","checked_at":"2026-12-17 08:00:00","checks":[
          {"key":"slack","status":"warn","title":"Slack posts are failing"},
          {"key":"ai","status":"bad","title":"No AI model is set up","detail":"Leads wait.",
           "fix":{"label":"Set up an AI model","href":"/dashboard/namespace/ai"}},
          {"key":"processing","status":"ok","title":"Leads are processed on time"}]}
        """#)
        XCTAssertEqual(health.status, .bad)
        XCTAssertEqual(health.checks.count, 3)
        XCTAssertEqual(health.worst?.key, "ai")
        XCTAssertEqual(health.worst?.fixHref, "/dashboard/namespace/ai")
        let fine = try decode(LeadHealth.self, #"{"status":"ok","checks":[{"key":"ai","status":"ok","title":"AI is working"}]}"#)
        XCTAssertNil(fine.worst)
    }

    func testEnquiriesDecodeTrustAndOtherLeads() throws {
        let rows = try decode([LeadEnquiry].self, #"""
        [{"uuid":"e-1","channel":"whatsapp","channel_label":"WhatsApp","trust":"verified","body":"Is it still free?",
          "received_at":"2026-12-17 08:01:02.123456","lead_uuid":"l-1","this_lead":true},
         {"uuid":"e-2","channel":"shop_chat","trust":"unverified","body":null,"lead_uuid":"l-9","this_lead":false}]
        """#)
        XCTAssertEqual(rows[0].trust, .verified)
        XCTAssertEqual(rows[0].channelLabel, "WhatsApp")
        XCTAssertNotNil(rows[0].receivedAt)
        XCTAssertTrue(rows[0].thisLead)
        XCTAssertEqual(rows[1].trust, .unverified)
        XCTAssertEqual(rows[1].channelLabel, "Shop Chat")
        XCTAssertFalse(rows[1].thisLead)
    }

    func testSuggestionReadsProposalAndEvidence() throws {
        let s = try decode(LeadSuggestion.self, #"""
        {"uuid":"s-1","kind":"move:qualified","source":"ai","proposal":{"to":"qualified","confidence":91},
         "reason":"They confirmed the budget","evidence":{"trust":"verified","quote":"We have £20k set aside"},
         "created_at":"2026-12-17 08:00:00"}
        """#)
        XCTAssertEqual(s.to, .qualified)
        XCTAssertEqual(s.confidence, 91)
        XCTAssertTrue(s.fromAI)
        XCTAssertEqual(s.quote, "We have £20k set aside")
        XCTAssertEqual(s.sentence(stageLabel: "Qualified"),
                       "The AI suggests: move to Qualified, because they confirmed the budget")
        let rule = try decode(LeadSuggestion.self, #"{"uuid":"s-2","kind":"move:meeting","source":"rule","proposal":{"to":"meeting"}}"#)
        XCTAssertEqual(rule.sentence(stageLabel: "Meeting"), "Suggested: move to Meeting")
    }

    func testTimelineStageMoveCarriesUndo() throws {
        let item = try decode(LeadTimelineItem.self, #"""
        {"kind":"stage","at":"2026-12-17 08:00:00","title":"Moved to Qualified","by":"A rule",
         "moved_by":"rule","history_id":42,"can_undo":true}
        """#)
        XCTAssertTrue(item.isAutomaticMove)
        XCTAssertEqual(item.historyId, 42)
        XCTAssertTrue(item.canUndo)
        let person = try decode(LeadTimelineItem.self, #"{"kind":"stage","title":"Moved","moved_by":"person","history_id":"7"}"#)
        XCTAssertFalse(person.isAutomaticMove)
        XCTAssertFalse(person.canUndo)
        XCTAssertEqual(person.historyId, 7)
    }

    func testSourceLabelOnLeadAndCard() throws {
        let lead = try decode(Lead.self, #"{"uuid":"l-1","status":"new","source":"shop_chat","source_label":"Shop AI advisor chat"}"#)
        XCTAssertEqual(lead.sourceLabel, "Shop AI advisor chat")
        let card = try decode(LeadCard.self, #"{"uuid":"l-1","status":"new","source":"web_form","source_label":"Website form"}"#)
        XCTAssertEqual(card.sourceLabel, "Website form")
    }

    func testIntakeReportWithStages() throws {
        let report = try decode(LeadIntakeReport.self, #"""
        {"engine":"shadow","phone_country_code":"44","people":12,"enquiries":30,"events":80,"leads":15,"backfill_left":3,
         "differences":[{"kind":"split_person","n":"2","label":"One person, two open leads"}],"recent":[],
         "stages":{"counts":{"would_apply":4,"held":"1"},"recent":[{"outcome":"would_apply","to_status":"qualified",
           "reason":"We sent them quote Q-1","at":"2026-12-17 08:00:00","lead_uuid":"l-1","lead_name":"Wren Hale"}],
           "auto_moves":0,"undone":0,"stopped_everywhere":false}}
        """#)
        XCTAssertEqual(report.engine, .shadow)
        XCTAssertEqual(report.backfillLeft, 3)
        XCTAssertEqual(report.differences.first?.n, 2)
        XCTAssertEqual(report.stages?.counts["would_apply"], 4)
        XCTAssertEqual(report.stages?.counts["held"], 1)
        XCTAssertEqual(report.stages?.recent.first?.leadName, "Wren Hale")
        // An empty Lua table arrives as [] - still decodes.
        let empty = try decode(LeadIntakeReport.self, #"{"engine":"dual","differences":[],"stages":{"counts":[],"recent":[]}}"#)
        XCTAssertEqual(empty.stages?.counts.isEmpty, true)
    }

    func testSettingsRoundTripTheFrontDoorAndStages() throws {
        let json = #"""
        {"intake":{"engine":"on","phone_country_code":"353"},
         "stages":{"ai_mode":"copilot","paused":true,"quiet_days":21,"quiet_attempts":4}}
        """#
        var settings = try decode(LeadSettings.self, json)
        XCTAssertEqual(settings.intake?.engine, .on)
        XCTAssertEqual(settings.intake?.phoneCountryCode, "353")
        XCTAssertEqual(settings.stages?.aiMode, .copilot)
        XCTAssertEqual(settings.stages?.paused, true)
        settings.stages?.quietDays = 30
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder.opsAPI().encode(settings)) as? [String: Any])
        let intake = try XCTUnwrap(body["intake"] as? [String: Any])
        XCTAssertEqual(intake["engine"] as? String, "on")
        XCTAssertEqual(intake["phone_country_code"] as? String, "353")
        let stages = try XCTUnwrap(body["stages"] as? [String: Any])
        XCTAssertEqual(stages["ai_mode"] as? String, "copilot")
        XCTAssertEqual(stages["quiet_days"] as? Int, 30)
        XCTAssertEqual(stages["quiet_attempts"] as? Int, 4)
        XCTAssertEqual(stages["paused"] as? Bool, true)

        // A server without the front door: nothing about it is sent back.
        let old = try decode(LeadSettings.self, #"{"first_response_minutes":60}"#)
        let oldBody = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder.opsAPI().encode(old)) as? [String: Any])
        XCTAssertNil(oldBody["intake"])
        XCTAssertNil(oldBody["stages"])
    }

    func testStagePushOpensTheLead() {
        let link = AppDeepLink.target(route: "lead", uuid: "0b6c1f7e-1111-2222-3333-444455556666", event: "stage_suggested")
        if case .lead(let id) = link {
            XCTAssertEqual(id, "0b6c1f7e-1111-2222-3333-444455556666")
        } else {
            XCTFail("a stage push should open the lead, got \(String(describing: link))")
        }
    }

    func testCardsSayWhenASuggestionWaits() throws {
        let cards = try decode([LeadCard].self, #"""
        [{"uuid":"l-1","first_name":"Tom","last_name":"Price","status":"contacting","pending_suggestions":1},
         {"uuid":"l-2","first_name":"Nina","status":"nurture","pending_suggestions":"0"},
         {"uuid":"l-3","first_name":"Old","status":"new"}]
        """#)
        XCTAssertEqual(cards.map(\.pendingSuggestions), [1, 0, 0])
    }

    func testOnlyAnUndoableRuleOrAIMoveIsAnAutomaticMove() throws {
        let items = try decode([LeadTimelineItem].self, #"""
        [{"kind":"stage","title":"Moved to Qualified","detail":"We sent them quote Q-1077","moved_by":"rule",
          "history_id":42,"can_undo":true,"at":"2026-12-17 10:51:00"},
         {"kind":"stage","title":"Moved to Contacting","moved_by":"person","history_id":41,"can_undo":false},
         {"kind":"call","title":"Called them"}]
        """#)
        XCTAssertTrue(items[0].isAutomaticMove)
        XCTAssertTrue(items[0].canUndo)
        XCTAssertEqual(items[0].historyId, 42)
        XCTAssertFalse(items[1].isAutomaticMove)
        XCTAssertFalse(items[2].isAutomaticMove)
    }
}
