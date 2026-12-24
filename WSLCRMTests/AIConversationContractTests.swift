import XCTest
@testable import WSLCRM

/// The assistant's conversation as OpsAPI sends it, the shape the website draws too (opsapi
/// docs/ai-actions/conversation.md). The fixtures are copies of opsapi `docs/ai-actions/v1.live.json` (what the API
/// really sent, recorded by its e2e) and `v1.examples.json`; refresh them with `scripts/sync-ai-contract.sh`.
/// Every action the API sent is read, every refused or unsafe one is ignored, and every recorded conversation decodes
/// in full: steps waiting for an OK, done items, quick replies.
final class AIConversationContractTests: XCTestCase {
    private func fixture(_ name: String) throws -> [String: Any] {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: name, withExtension: "json"), "\(name).json")
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    private func decode<T: Decodable>(_ type: T.Type, _ value: Any) throws -> T {
        try JSONDecoder.opsAPI().decode(T.self, from: JSONSerialization.data(withJSONObject: value))
    }

    private func menu(_ keys: [(String, String)]) -> AppMenu {
        AppMenu(sections: [AppMenu.Section(key: nil, title: nil, items: keys.map {
            AppMenu.Item(key: $0.0, name: $0.0, icon: nil, path: $0.1)
        })], secondary: [])
    }

    // MARK: Actions

    func testEveryResolvedExampleIsRead() throws {
        let resolved = try XCTUnwrap(try fixture("ai_actions_v1_examples")["resolved"] as? [[String: Any]])
        XCTAssertFalse(resolved.isEmpty)
        for example in resolved {
            let json = try XCTUnwrap(example["action"] as? [String: Any])
            let action = try decode(AIAction.self, json)
            XCTAssertEqual(action.kind.rawValue, json["type"] as? String)
            if action.kind != .choices {
                XCTAssertEqual(action.web, json["web"] as? String)
                XCTAssertEqual(action.label, json["label"] as? String)
            } else {
                XCTAssertEqual(action.choices.count, (json["options"] as? [Any])?.count)
            }
        }
    }

    func testRefusedAndUnsafeActionsAreIgnored() throws {
        let examples = try fixture("ai_actions_v1_examples")
        for refused in try XCTUnwrap(examples["refused"] as? [[String: Any]]) {
            XCTAssertThrowsError(try decode(AIAction.self, refused["action"] as Any), "\(refused)")
        }
        let paths = try XCTUnwrap(examples["web_paths"] as? [String: [String]])
        for path in paths["safe"] ?? [] { XCTAssertTrue(AIAction.isSafeWebPath(path), path) }
        for path in (paths["unsafe"] ?? []) + ["/dashboard/../api", "/dashboard/a/./b", "/dashboard/a b", "/dashboard/a\nb",
                                                "/dashboard/%5c", "/dashboard/a//b", "/dashboard/", "https://x.example/dashboard",
                                                "/dashboard/" + String(repeating: "a", count: 600)] {
            XCTAssertFalse(AIAction.isSafeWebPath(path), path)
        }
        let nav: [String: Any] = ["v": 1, "type": "navigate", "target": ["page": "cms"], "label": "Content",
                                  "web": "/dashboard/cms", "app": ["page": "cms"]]
        XCTAssertNoThrow(try decode(AIAction.self, nav))
        for broken in [nav.merging(["v": 2]) { $1 }, nav.merging(["web": "//evil/dashboard"]) { $1 },
                       nav.merging(["label": ""]) { $1 }, nav.merging(["type": "teleport"]) { $1 },
                       nav.filter { $0.key != "app" }, nav.filter { $0.key != "target" }] {
            XCTAssertThrowsError(try decode(AIAction.self, broken), "\(broken)")
        }
    }

    func testEveryActionTheAPISentIsRead() throws {
        let live = try fixture("ai_actions_v1_live")
        var actions: [Any] = []
        for answer in live["fast_path"] as? [[String: Any]] ?? [] {
            if let action = (answer["data"] as? [String: Any])?["action"] { actions.append(action) }
        }
        for turn in live["turns"] as? [[String: Any]] ?? [] {
            if let action = (turn["turn"] as? [String: Any])?["action"] { actions.append(action) }
        }
        XCTAssertGreaterThanOrEqual(actions.count, 8)
        for action in actions { XCTAssertNoThrow(try decode(AIAction.self, action), "\(action)") }
    }

    // MARK: Conversations

    func testEveryRecordedConversationDecodesInFull() throws {
        let recorded = try XCTUnwrap(try fixture("ai_actions_v1_live")["conversations"] as? [[String: Any]])
        XCTAssertGreaterThanOrEqual(recorded.count, 4)
        var sawSteps = false, sawDone = false
        for entry in recorded {
            let said = entry["said"] as? String ?? "?"
            let json = try XCTUnwrap(entry["conversation"] as? [String: Any])
            let conversation = try decode(ChatAgentConversation.self, json)
            let turns = json["turns"] as? [[String: Any]] ?? []
            XCTAssertEqual(conversation.turns.count, turns.count, said)
            XCTAssertEqual(conversation.status.rawValue, json["status"] as? String, said)
            for (turn, raw) in zip(conversation.turns, turns) {
                XCTAssertEqual(turn.done.count, (raw["done"] as? [Any])?.count ?? 0, "\(said): every done item read")
                XCTAssertEqual(turn.quickReplies.count, (raw["quick_replies"] as? [Any])?.count ?? 0, said)
                XCTAssertEqual(turn.action == nil, raw["action"] == nil, "\(said): the action read")
                sawDone = sawDone || !turn.done.isEmpty
            }
            if let pending = json["pending"] as? [String: Any] {
                let card = try XCTUnwrap(conversation.pending, said)
                XCTAssertEqual(card.steps.count, (pending["steps"] as? [Any])?.count ?? 0, said)
                XCTAssertEqual(card.danger, pending["kind"] as? String != "action", said)
                sawSteps = sawSteps || card.steps.count > 1
            } else {
                XCTAssertNil(conversation.pending, said)
            }
        }
        XCTAssertTrue(sawSteps, "a recorded card with several steps")
        XCTAssertTrue(sawDone, "a recorded done item")
    }

    func testDoneItemsOpenTheRecordNativelyOnlyWhereThePersonCanGo() throws {
        let lead = "5f0c2a8e-1b7d-4c1e-9a2b-3c4d5e6f7a8b"
        let turn = try decode(ChatAgentTurn.self, ["role": "assistant", "content": "Added Jo.", "done": [
            ["v": 1, "type": "navigate", "done": "created", "target": ["record": "lead", "id": lead], "label": "Jo Bloggs",
             "subtitle": "Lead · new", "web": "/dashboard/leads/\(lead)", "app": ["page": "crm_leads", "route": "lead", "id": lead]],
            ["v": 1, "type": "navigate", "target": ["record": "lead", "id": lead], "label": "No verb",
             "web": "/dashboard/leads/\(lead)", "app": ["page": "crm_leads"]],
            ["v": 1, "type": "navigate", "done": "deleted", "target": ["record": "lead", "id": lead], "label": "Unknown verb",
             "web": "/dashboard/leads/\(lead)", "app": ["page": "crm_leads"]],
        ]])
        XCTAssertEqual(turn.done.count, 1, "an item without a known verb is left out")
        let item = try XCTUnwrap(turn.done.first)
        XCTAssertEqual(item.tag, "Created")
        XCTAssertEqual(ChatAgentRouting.target(for: item.action, menu: menu([("crm_leads", "/dashboard/leads")])),
                       .record(.lead(lead), title: "Jo Bloggs"))
        XCTAssertNil(ChatAgentRouting.target(for: item.action, menu: menu([("orders", "/dashboard/orders")])),
                     "not in this person's menu: not offered")
    }

    func testAPageActionOpensItsNativePage() throws {
        let action = try decode(AIAction.self, ["v": 1, "type": "navigate", "target": ["page": "crm_leads"], "label": "Leads",
                                                "web": "/dashboard/leads", "app": ["page": "crm_leads"]])
        guard case .menu(_, let title)? = ChatAgentRouting.target(for: action, menu: menu([("crm_leads", "/dashboard/leads")])) else {
            return XCTFail("a page in the menu opens natively")
        }
        XCTAssertEqual(title, "Leads")
    }

    func testTheCardWaitingForAnOK() throws {
        let several = try decode(ChatAgentPending.self, ["summary": "1. Delete lead A\n2. Delete lead B", "kind": "danger",
                                                         "steps": [["summary": "Delete lead A", "kind": "danger"],
                                                                   ["summary": "Delete lead B", "kind": "danger"]]])
        XCTAssertEqual(several.steps.map(\.summary), ["Delete lead A", "Delete lead B"])
        XCTAssertTrue(several.danger)
        XCTAssertEqual(several.confirmTitle, "Yes, do all 2")
        let email = try decode(ChatAgentPending.self, ["summary": "Email the lead's customer", "kind": "action"])
        XCTAssertFalse(email.danger)
        XCTAssertTrue(email.steps.isEmpty)
        XCTAssertEqual(email.confirmTitle, "Yes, do it")
        let unknown = try decode(ChatAgentPending.self, ["summary": "Void invoice 7", "kind": "mystery"])
        XCTAssertTrue(unknown.danger, "a kind the app doesn't know is shown as red, to be safe")
        XCTAssertEqual(unknown.confirmTitle, "Yes, delete it")
    }

    func testAReplyThatOpensAPlaceOpensItOnlyWhenItHasJustFinished() throws {
        let opens = try decode(ChatAgentTurn.self, ["role": "assistant", "content": "Opening Leads.", "open": true,
            "action": ["v": 1, "type": "navigate", "target": ["page": "crm_leads"], "label": "Leads",
                       "web": "/dashboard/leads", "app": ["page": "crm_leads"]],
            "quick_replies": ["Thanks", "", "Show new ones", "a", "b", "c"]])
        XCTAssertEqual(ChatAssistantModel.opened(by: [opens])?.label, "Leads")
        XCTAssertNil(ChatAssistantModel.opened(by: [opens, ChatAgentTurn(role: "user", content: "and now?")]))
        XCTAssertEqual(opens.quickReplies, ["Thanks", "Show new ones", "a", "b"], "empty ones dropped, four at most")
        let twice = try decode(ChatAgentTurn.self, ["role": "assistant", "content": "Done.",
            "quick_replies": ["Show leads", "show leads", "Yes"]])
        XCTAssertEqual(twice.quickReplies, ["Show leads", "Yes"], "the same answer twice is one chip")
    }

    func testTryAgainAsksWhatThePersonAskedLast() {
        let turns = [ChatAgentTurn(role: "user", content: "add a lead"),
                     ChatAgentTurn(role: "assistant", content: "The assistant isn't available right now.", server: true)]
        XCTAssertEqual(ChatAssistantModel.lastQuestion(in: turns), "add a lead")
    }
}
