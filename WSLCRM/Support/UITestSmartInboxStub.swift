#if DEBUG
import Foundation

/// Smart Inbox routes for the UI-test stub server (opsapi `routes/inbox.lua` shapes, phase 2): one enquiry from
/// Priya, waiting on us, in the Sales mailbox. A reply waits `undoSeconds` before it "goes"; until then Undo hands
/// back what it said. It records every send, undo and note and shows the tally in the "how it was sorted" line
/// ("Stub: sent 1, undone 1."), so a test can see that one tap sent one request.
struct UITestSmartInboxStub {
    static let base = "/api/v2/inbox"
    static let threadUuid = "th000000-0000-4000-8000-000000000001"
    static let messageUuid = "ms000000-0000-4000-8000-000000000001"
    static let mailboxUuid = "mb000000-0000-4000-8000-000000000001"
    /// Long enough for a test to reach the Undo button, short enough to watch one go.
    static let undoSeconds = 12

    private struct Queued {
        var uuid: String
        var mode: String
        var to: [String]
        var subject: String
        var text: String
        var sendAfter: Date
    }

    private var queued: Queued?
    private var sent: [Queued] = []
    private var sends = 0
    private var undone = 0
    private var notes: [[String: Any]] = []

    mutating func reset() {
        queued = nil
        sent = []
        sends = 0
        undone = 0
        notes = []
    }

    mutating func route(method: String, path: String, query: String, json: [String: Any],
                        user: (uuid: String, name: String)) -> (Int, Any)? {
        guard path.hasPrefix(Self.base) else { return nil }
        settle()
        switch (method, String(path.dropFirst(Self.base.count))) {
        case ("GET", "/summary"):
            return ok(summary)
        case ("GET", "/threads"):
            let tab = URLComponents(string: "?" + query)?.queryItems?.first { $0.name == "tab" }?.value ?? "needs_you"
            let list: [[String: Any]] = ["needs_you", "waiting", "enquiry", "all"].contains(tab) ? [thread] : []
            return (200, ["success": true, "data": list,
                          "meta": ["total": list.count, "page": 1, "perPage": 30, "totalPages": 1]])
        case ("GET", "/threads/\(Self.threadUuid)"):
            return ok(detail(user: user))
        case ("GET", "/members"):
            return ok([["uuid": user.uuid, "name": user.name], ["uuid": "us000000-0000-4000-8000-000000000002", "name": "Sam Okafor"]])
        case ("POST", "/threads/\(Self.threadUuid)/send"):
            sends += 1
            let item = Queued(uuid: "ob000000-0000-4000-8000-\(String(format: "%012d", sends))",
                              mode: json["mode"] as? String ?? "reply", to: json["to"] as? [String] ?? [],
                              subject: json["subject"] as? String ?? "", text: json["text"] as? String ?? "",
                              sendAfter: Date().addingTimeInterval(TimeInterval(Self.undoSeconds)))
            queued = item
            return (202, ["success": true, "data": ["uuid": item.uuid, "send_after": iso(item.sendAfter),
                                                    "undo_seconds": Self.undoSeconds, "thread_uuid": Self.threadUuid]])
        case ("POST", let p) where p.hasPrefix("/outbox/") && p.hasSuffix("/undo"):
            guard let item = queued, p == "/outbox/\(item.uuid)/undo" else {
                return (409, ["success": false, "error": "It has already gone, so it can't be stopped."])
            }
            undone += 1
            queued = nil
            return ok(["mode": item.mode, "thread_uuid": Self.threadUuid, "account_uuid": Self.mailboxUuid,
                       "to": item.to, "cc": [String](), "bcc": [String](), "subject": item.subject, "text": item.text,
                       "attachments": [String](), "forward_attachments": [Int](), "draft": "none"])
        case ("POST", "/threads/\(Self.threadUuid)/notes"):
            let note: [String: Any] = ["uuid": "nt000000-0000-4000-8000-\(String(format: "%012d", notes.count + 1))",
                                       "body": json["body"] as? String ?? "", "at": iso(Date()), "mine": true,
                                       "author": ["uuid": user.uuid, "name": user.name]]
            notes.append(note)
            return (201, ["success": true, "data": note])
        default:
            return (404, ["success": false, "error": "Not in the Smart Inbox stub"])
        }
    }

    /// An email whose undo window is over has gone.
    private mutating func settle() {
        if let item = queued, item.sendAfter <= Date() {
            sent.append(item)
            queued = nil
        }
    }

    private var summary: [String: Any] {
        let waiting = sent.isEmpty
        return ["counts": ["needs_you": waiting ? 1 : 0, "waiting": waiting ? 1 : 0, "enquiry": 1, "customer": 0,
                           "supplier": 0, "bill": 0, "other": 0, "spam": 0, "unread": 1, "mine": 0, "snoozed": 0,
                           "overdue": 0],
                "mailboxes": [["uuid": Self.mailboxUuid, "name": "Sales", "email": "sales@dbs-limited.example",
                               "provider": "google", "reading": true, "capture": true, "push": true,
                               "needs_reconnect": false, "sees_sent": true, "addresses": [String](),
                               "signature": "Nia Patel\nDBS Limited"]],
                "scorecard": ["emails": 1, "enquiries": 1, "leads_made": 0, "sorted_free": 1, "sorted_ai": 0,
                              "agreed": 0, "changed": 0, "learned": 0, "failed": 0, "ai_calls_today": 0,
                              "ai_cost_today": 0, "enquiries_waiting": 1,
                              "autopilot": ["earned": false, "rate": 0, "needed": 50, "checked": 0]],
                "unanswered_imported": 0]
    }

    private var thread: [String: Any] {
        let answered = !sent.isEmpty
        return ["uuid": Self.threadUuid, "subject": "Paper for the Croydon office", "contact_name": "Priya Shah",
                "contact_email": "priya@harbourvfx.example", "route": "enquiry", "route_confidence": 0.95,
                "route_reason": "Stub: sent \(sends), undone \(undone).", "decided_by": "rules", "rule_key": "known_lead",
                "state": answered ? "waiting_them" : "waiting_us", "answered": answered, "overdue": false,
                "reply_due_at": iso(Date().addingTimeInterval(2 * 3600)), "message_count": 1 + sent.count,
                "snippet": "Can you do 40 boxes of A4 by Friday?", "last_in_at": iso(Date().addingTimeInterval(-600)),
                "unread": true, "needs_review": false, "mode": "pilot", "mode_reasons": [String](), "priority": 0,
                "flags": [String: Any](), "imported": false, "sorting": false, "created_at": iso(Date().addingTimeInterval(-600)),
                "mailbox": ["name": "Sales", "email": "sales@dbs-limited.example"]]
    }

    private func detail(user: (uuid: String, name: String)) -> [String: Any] {
        var d = thread
        let incoming: [String: Any] = [
            "uuid": Self.messageUuid, "direction": "in", "from_name": "Priya Shah",
            "from_address": "priya@harbourvfx.example", "to": "sales@dbs-limited.example",
            "subject": "Paper for the Croydon office", "received_at": iso(Date().addingTimeInterval(-600)),
            "body_text": "Hello, can you do 40 boxes of A4 by Friday? Delivery to our Croydon office please.\n\nThanks, Priya",
            "attachments": [String](), "sender_verified": true, "imported": false, "remote_images": false,
            "body_removed": false, "ai_status": "skipped"]
        let outgoing: [[String: Any]] = sent.enumerated().map { index, item in
            ["uuid": "ms000000-0000-4000-8000-\(String(format: "%012d", index + 2))", "direction": "out",
             "from_name": "Sales", "from_address": "sales@dbs-limited.example", "to": item.to.joined(separator: ", "),
             "subject": item.subject, "received_at": iso(item.sendAfter), "body_text": item.text,
             "attachments": [String](), "sender_verified": true, "imported": false, "remote_images": false,
             "body_removed": false, "ai_status": "skipped", "sent_by": ["uuid": user.uuid, "name": user.name]]
        }
        d["messages"] = [incoming] + outgoing
        d["links"] = [String]()
        d["decisions"] = [String]()
        d["notes"] = notes
        d["draft"] = NSNull()
        d["outbox"] = queued.map { item in
            [["uuid": item.uuid, "status": "queued", "mode": item.mode, "to": item.to, "cc": [String](),
              "subject": item.subject, "send_after": iso(item.sendAfter), "error": NSNull(), "mine": true]]
        } ?? [[String: Any]]()
        d["reply"] = ["can_send": true, "why_not": NSNull(), "signature": "Nia Patel\nDBS Limited",
                      "from": ["uuid": Self.mailboxUuid, "name": "DBS Limited Sales", "email": "sales@dbs-limited.example"],
                      "reply": ["to": ["priya@harbourvfx.example"], "cc": [String]()],
                      "reply_all": ["to": ["priya@harbourvfx.example"], "cc": [String]()],
                      "subject_reply": "Re: Paper for the Croydon office",
                      "subject_forward": "Fwd: Paper for the Croydon office"]
        return d
    }

    private func iso(_ date: Date) -> String { ISO8601DateFormatter().string(from: date) }
    private func ok(_ data: Any) -> (Int, Any) { (200, ["success": true, "data": data]) }
}
#endif
