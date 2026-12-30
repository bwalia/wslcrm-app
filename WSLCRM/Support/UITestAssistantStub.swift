#if DEBUG
import Foundation

/// The assistant's routes for the UI-test stub server (`-UITestAssistant`), in the shapes OpsAPI sends
/// (docs/ai-actions/conversation.md): asked from Home to add a lead and delete two old ones, it adds Jo Bloggs (a
/// done item), asks once for the two deletes (a card with two steps), and after the OK carries on by itself to a
/// last answer with an Open button and a suggested reply. Asked anything else, it repeats what it was sent and gives a
/// short answer. All data invented.
struct UITestAssistantStub {
    static let launchArgument = "-UITestAssistant"
    static let jo = "0f0c2a8e-1b7d-4c1e-9a2b-3c4d5e6f7a8b"

    private var stage = "idle"
    private var polls = 0
    /// What the person said, when it isn't the lead request above.
    private var said = ""

    private var other: [[String: Any]] {
        [["role": "user", "content": said],
         ["role": "assistant", "content": "You have 2 new leads today: Priya Shah and Tom Evans."]]
    }

    private static var scope: [String: Any] { ["key": "general", "title": "Assistant", "suggestions": [String]()] }

    private static var asked: [String: Any] {
        ["role": "user", "content": "Add Jo Bloggs as a lead and delete the two old test leads"]
    }

    private static var answer: [String: Any] {
        ["role": "assistant",
         "content": "I added Jo Bloggs. I'll do these 2 steps once you confirm:\n1. Delete lead Old Test A\n2. Delete lead Old Test B",
         "done": [["v": 1, "type": "navigate", "done": "created", "target": ["record": "lead", "id": jo], "label": "Jo Bloggs",
                   "subtitle": "Lead · new", "web": "/dashboard/leads/\(jo)",
                   "app": ["page": "crm_leads", "route": "lead", "id": jo]]]]
    }

    private static var confirmed: [[String: Any]] {
        [asked, answer, ["role": "user", "content": "Confirm"],
         ["role": "assistant", "content": "Done:\n1. Delete lead Old Test A\n2. Delete lead Old Test B"]]
    }

    private static var last: [String: Any] {
        ["role": "assistant", "content": "All done: Jo is added and the two old test leads are gone.",
         "action": ["v": 1, "type": "navigate", "target": ["page": "crm_leads"], "label": "Leads", "web": "/dashboard/leads",
                    "app": ["page": "crm_leads"]],
         "quick_replies": ["Show today's leads"]]
    }

    mutating func route(method: String, path: String, json: [String: Any]) -> (Int, Any)? {
        switch (method, path) {
        case ("GET", "/api/chat/agent/status"):
            return (200, ["success": true, "data": ["provider": "stub", "model": "stub", "status": "ok", "latency_ms": 900]])
        case ("GET", "/api/chat/agent/conversation"):
            switch stage {
            case "asked":
                return (200, ["status": "done", "run_uuid": "r1", "scope": Self.scope, "turns": [Self.asked, Self.answer],
                              "pending": ["summary": "1. Delete lead Old Test A\n2. Delete lead Old Test B", "kind": "danger",
                                          "steps": [["summary": "Delete lead Old Test A", "kind": "danger"],
                                                    ["summary": "Delete lead Old Test B", "kind": "danger"]]]])
            case "confirmed":
                // The carry-on is still working for one look, then answers.
                polls += 1
                if polls < 2 { return (200, ["status": "running", "run_uuid": "r2", "scope": Self.scope, "turns": Self.confirmed]) }
                return (200, ["status": "done", "run_uuid": "r2", "scope": Self.scope, "turns": Self.confirmed + [Self.last]])
            case "other":
                return (200, ["status": "done", "run_uuid": "r3", "scope": Self.scope, "turns": other])
            default:
                return (200, ["status": "idle", "scope": Self.scope, "turns": [Any]()])
            }
        case ("POST", "/api/chat/agent"):
            if let message = json["message"] as? String, !message.localizedCaseInsensitiveContains("old test leads") {
                said = message
                stage = "other"
                return (202, ["status": "running", "run_uuid": "r3", "scope": Self.scope, "turns": Array(other.prefix(1))])
            }
            stage = "asked"
            return (202, ["status": "running", "run_uuid": "r1", "scope": Self.scope, "turns": [Self.asked]])
        case ("POST", "/api/chat/agent/confirm"):
            guard json["approve"] as? Bool == true else {
                stage = "idle"
                return (200, ["status": "done", "scope": Self.scope, "turns": [Self.asked, Self.answer,
                    ["role": "user", "content": "Cancel"], ["role": "assistant", "content": "Cancelled — nothing was changed."]]])
            }
            stage = "confirmed"
            polls = 0
            return (200, ["status": "running", "run_uuid": "r2", "scope": Self.scope, "changed": true, "turns": Self.confirmed])
        case ("GET", "/api/v2/crm/leads/\(Self.jo)"):
            var lead = UITestStubServer.stubLead("omar", detail: true)
            lead["uuid"] = Self.jo
            lead["first_name"] = "Jo"
            lead["last_name"] = "Bloggs"
            lead["email"] = "jo@bloggs.example"
            lead["company_name"] = "Bloggs & Co"
            return (200, ["success": true, "data": lead])
        default:
            return nil
        }
    }
}
#endif
