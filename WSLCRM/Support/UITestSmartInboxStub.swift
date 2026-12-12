#if DEBUG
import Foundation

/// Smart Inbox routes for the UI-test stub server (opsapi `routes/inbox.lua` shapes, phase 2): one enquiry from
/// Priya, waiting on us, in the Sales mailbox. A reply waits `undoSeconds` before it "goes"; until then Undo hands
/// back what it said. It records every send, undo and note and shows the tally in the "how it was sorted" line
/// ("Stub: sent 1, undone 1."), so a test can see that one tap sent one request.
///
/// Phase 3 adds two conversations of their own (Priya's stays as it was): Sam Lee's enquiry, late, with AutoPilot's
/// thank-you email waiting to go, and Parts Co's bill PC-9921 whose bank details changed (recording it needs the
/// "I've checked" tick). Next steps list those two and a quiet quote; there is a morning briefing for today, briefing
/// settings and the measures.
struct UITestSmartInboxStub {
    static let base = "/api/v2/inbox"
    static let threadUuid = "th000000-0000-4000-8000-000000000001"
    static let messageUuid = "ms000000-0000-4000-8000-000000000001"
    static let mailboxUuid = "mb000000-0000-4000-8000-000000000001"
    /// Long enough for a test to reach the Undo button, short enough to watch one go.
    static let undoSeconds = 12
    // Phase 3.
    static let enquiryUuid = "th000000-0000-4000-8000-000000000002"
    static let billThreadUuid = "th000000-0000-4000-8000-000000000003"
    static let billUuid = "bl000000-0000-4000-8000-000000000001"
    static let ackUuid = "ob000000-0000-4000-8000-0000000000a1"
    static let poUuid = "po000000-0000-4000-8000-000000000124"
    static let otherPoUuid = "po000000-0000-4000-8000-000000000125"
    static let briefingUuid = "br000000-0000-4000-8000-000000000001"
    static let quoteKey = "quote_quiet:qt000000-0000-4000-8000-000000000001"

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
    // Phase 3.
    private var hidden: Set<String> = []
    private var enquiryDone = false
    private var ackStopped = false
    private var billRecordedOn: String?
    private var briefingRead = false
    private var briefingPrefs: [String: Any] = Self.defaultPrefs

    private static var defaultPrefs: [String: Any] {
        ["enabled": true, "time": "07:30", "push": true, "email": false, "timezone": NSNull(), "zone": "Europe/London",
         "workspace_enabled": true]
    }

    mutating func reset() {
        queued = nil
        sent = []
        sends = 0
        undone = 0
        notes = []
        hidden = []
        enquiryDone = false
        ackStopped = false
        billRecordedOn = nil
        briefingRead = false
        briefingPrefs = Self.defaultPrefs
    }

    mutating func route(method: String, path: String, query: String, json: [String: Any],
                        user: (uuid: String, name: String)) -> (Int, Any)? {
        if path.hasPrefix("/api/v2/me/steps") || path.hasPrefix("/api/v2/me/briefing") {
            return day(method: method, path: path, json: json)
        }
        guard path.hasPrefix(Self.base) else { return nil }
        settle()
        switch (method, String(path.dropFirst(Self.base.count))) {
        // Phase 3 first: its own conversations, the bill, AutoPilot's thank-you and the measures.
        case ("GET", "/threads/\(Self.enquiryUuid)"):
            return ok(enquiryDetail)
        case ("GET", "/threads/\(Self.billThreadUuid)"):
            return ok(billDetail)
        case ("POST", "/threads/\(Self.enquiryUuid)/done"):
            enquiryDone = true
            return ok(enquiryDetail)
        case ("POST", "/outbox/\(Self.ackUuid)/undo"):
            guard !ackStopped else { return (409, ["success": false, "error": "It has already gone, so it can't be stopped."]) }
            ackStopped = true
            return ok(["stopped": true])
        case ("POST", "/bills/\(Self.billUuid)/record"):
            guard json["confirm_risk"] as? Bool == true else {
                return (422, ["success": false, "error": "The bank details changed. Tick the box to say you've checked it with the supplier."])
            }
            guard let po = json["po_uuid"] as? String, [Self.poUuid, Self.otherPoUuid].contains(po) else {
                return (422, ["success": false, "error": "Pick the purchase order this bill is for."])
            }
            billRecordedOn = po
            return ok(bill)
        case ("GET", "/measures"):
            return ok(measures)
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

    // MARK: Phase 3

    private mutating func day(method: String, path: String, json: [String: Any]) -> (Int, Any) {
        switch (method, path) {
        case ("GET", "/api/v2/me/steps"):
            return ok(steps)
        case ("POST", "/api/v2/me/steps/feedback"):
            guard let key = json["key"] as? String, let action = json["action"] as? String else {
                return (422, ["success": false, "error": "Say which step and what you did."])
            }
            // Like the server: only follow-ups are hidden by feedback.
            if ["done", "snooze", "not_relevant"].contains(action), !key.hasPrefix("waiting:"), !key.hasPrefix("bill:") {
                hidden.insert(key)
            }
            return ok(["key": key, "action": action])
        case ("GET", "/api/v2/me/briefing"):
            return ok(["latest": briefing, "settings": briefingPrefs, "preview": ["lines": briefingLines, "empty": false]])
        case ("GET", "/api/v2/me/briefings/\(Self.briefingUuid)"):
            briefingRead = true
            return ok(briefing)
        case ("GET", "/api/v2/me/briefing/settings"):
            return ok(briefingPrefs)
        case ("PUT", "/api/v2/me/briefing/settings"):
            for key in ["enabled", "push", "email"] { if let value = json[key] as? Bool { briefingPrefs[key] = value } }
            if let time = json["time"] as? String { briefingPrefs["time"] = time }
            briefingPrefs["timezone"] = json["timezone"] as? String ?? NSNull()
            briefingPrefs["zone"] = json["timezone"] as? String ?? "Europe/London"
            return ok(briefingPrefs)
        default:
            return (404, ["success": false, "error": "Not in the Smart Inbox stub"])
        }
    }

    private var steps: [String: Any] {
        var waiting: [[String: Any]] = []
        if !enquiryDone {
            waiting.append(["key": "waiting:\(Self.enquiryUuid)", "kind": "waiting", "uuid": Self.enquiryUuid,
                            "title": "Sam Lee: 20 chairs for the new office", "summary": "Wants 20 office chairs by the 20th.",
                            "overdue": true, "mine": true, "draft_ready": false, "route": "enquiry",
                            "due_at": iso(Date().addingTimeInterval(-1800)),
                            "link": ["type": "inbox_thread", "uuid": Self.enquiryUuid],
                            "actions": ["opened", "sent_draft", "snooze", "done"]])
        }
        var followups: [[String: Any]] = []
        if !hidden.contains(Self.quoteKey) {
            followups.append(["key": Self.quoteKey, "kind": "quote_quiet", "title": "Chase quote Q-1 for Harbour VFX",
                              "why": "Sent 5 days ago, and nothing from them since.", "amount": "£1,200.00",
                              "due_at": iso(Date().addingTimeInterval(3600)),
                              "link": ["type": "quote", "uuid": "qt000000-0000-4000-8000-000000000001"],
                              "contact": ["name": "Priya Shah", "email": "priya@harbourvfx.example", "phone": NSNull()],
                              "actions": ["opened", "called", "done", "snooze", "not_relevant"]])
        }
        var bills: [[String: Any]] = []
        if billRecordedOn == nil {
            var step = bill
            step["key"] = "bill:\(Self.billUuid)"
            step["kind"] = "bill"
            step["thread_uuid"] = Self.billThreadUuid
            step["from"] = "accounts@partsco.example"
            step["link"] = ["type": "inbox_thread", "uuid": Self.billThreadUuid]
            bills.append(step)
        }
        return ["waiting": waiting, "followups": followups, "bills": bills,
                "counts": ["total": waiting.count + followups.count + bills.count]]
    }

    private var briefingLines: [String] {
        ["1 conversation waits on you, past the reply time: Sam Lee: 20 chairs for the new office.",
         "1 follow-up: Chase quote Q-1 for Harbour VFX.",
         "1 bill to record: PC-9921 from Parts Co. Its bank details changed, so phone them first."]
    }

    private var briefing: [String: Any] {
        ["uuid": Self.briefingUuid, "date": SmartInboxBriefing.today(in: "Europe/London"), "status": "sent",
         "lines": briefingLines, "facts_lines": briefingLines, "worded_by": "plain", "read": briefingRead,
         "sent_at": iso(Date().addingTimeInterval(-3600)), "channels": ["in_app": true, "push": true, "email": false]]
    }

    private func po(_ uuid: String, _ number: String, _ total: Double) -> [String: Any] {
        ["uuid": uuid, "po_number": number, "total": total, "currency": "GBP", "supplier_name": "Parts Co",
         "issue_date": "2026-11-20", "status": "sent"]
    }

    private var bill: [String: Any] {
        ["uuid": Self.billUuid, "status": billRecordedOn == nil ? "ready" : "recorded", "filename": "PC-9921.pdf",
         "message_uuid": "ms000000-0000-4000-8000-000000000031", "attachment_index": 0, "error": NSNull(),
         "fields": ["kind": "invoice", "number": "PC-9921", "invoice_date": "2026-12-01", "due_date": "2026-12-31",
                    "net": 250, "vat": 50, "total": 300, "currency": "GBP"],
         "read_by": "code", "purchase_order": po(Self.poUuid, "PO-000124", 300), "match_how": "number",
         "candidates": [po(Self.poUuid, "PO-000124", 300), po(Self.otherPoUuid, "PO-000125", 80)],
         "warnings": [["code": "bank_changed", "serious": true,
                       "message": "The bank details are different from Parts Co’s last bill. Phone them on a number you already have before paying."]],
         "suggestion": "Record PC-9921 (£300.00) on PO-000124?", "needs_confirm": true,
         "recorded_po_uuid": billRecordedOn ?? NSNull(), "decided_at": billRecordedOn == nil ? NSNull() : iso(Date())]
    }

    private func p3Thread(_ uuid: String, subject: String, name: String, email: String, route: String,
                          state: String, overdue: Bool) -> [String: Any] {
        ["uuid": uuid, "subject": subject, "contact_name": name, "contact_email": email, "route": route,
         "route_confidence": 0.95, "route_reason": "Stub: phase 3.", "decided_by": "rules", "state": state,
         "answered": false, "overdue": overdue, "reply_due_at": iso(Date().addingTimeInterval(overdue ? -1800 : 7200)),
         "message_count": 1, "snippet": subject, "last_in_at": iso(Date().addingTimeInterval(-7200)), "unread": false,
         "needs_review": false, "mode": "autopilot", "mode_reasons": [String](), "priority": 0, "flags": [String: Any](),
         "imported": false, "sorting": false, "created_at": iso(Date().addingTimeInterval(-7200)),
         "mailbox": ["name": "Sales", "email": "sales@dbs-limited.example"]]
    }

    private func p3Detail(_ thread: [String: Any], message: [String: Any], outbox: [[String: Any]],
                          bills: [[String: Any]]) -> [String: Any] {
        var d = thread
        d["messages"] = [message]
        d["links"] = [String]()
        d["decisions"] = [String]()
        d["notes"] = [String]()
        d["draft"] = NSNull()
        d["outbox"] = outbox
        d["bills"] = bills
        let to = thread["contact_email"] as? String ?? ""
        let subject = thread["subject"] as? String ?? ""
        d["reply"] = ["can_send": true, "why_not": NSNull(), "signature": "Nia Patel\nDBS Limited",
                      "from": ["uuid": Self.mailboxUuid, "name": "DBS Limited Sales", "email": "sales@dbs-limited.example"],
                      "reply": ["to": [to], "cc": [String]()], "reply_all": ["to": [to], "cc": [String]()],
                      "subject_reply": "Re: \(subject)", "subject_forward": "Fwd: \(subject)"]
        return d
    }

    private var enquiryDetail: [String: Any] {
        let thread = p3Thread(Self.enquiryUuid, subject: "20 chairs for the new office", name: "Sam Lee",
                              email: "sam@leedesign.example", route: "enquiry", state: enquiryDone ? "done" : "waiting_us",
                              overdue: !enquiryDone)
        let message: [String: Any] = [
            "uuid": "ms000000-0000-4000-8000-000000000021", "direction": "in", "from_name": "Sam Lee",
            "from_address": "sam@leedesign.example", "to": "sales@dbs-limited.example", "subject": "20 chairs for the new office",
            "received_at": iso(Date().addingTimeInterval(-7200)),
            "body_text": "Hi, could you quote for 20 office chairs, delivered by the 20th?\n\nSam",
            "attachments": [String](), "sender_verified": true, "imported": false, "remote_images": false,
            "body_removed": false, "ai_status": "done"]
        let ack: [[String: Any]] = ackStopped ? [] : [[
            "uuid": Self.ackUuid, "status": "queued", "mode": "reply", "to": ["sam@leedesign.example"], "cc": [String](),
            "subject": "Re: 20 chairs for the new office", "send_after": iso(Date().addingTimeInterval(300)),
            "error": NSNull(), "mine": true, "autopilot": true]]
        return p3Detail(thread, message: message, outbox: ack, bills: [])
    }

    private var billDetail: [String: Any] {
        let thread = p3Thread(Self.billThreadUuid, subject: "Invoice PC-9921", name: "Parts Co",
                              email: "accounts@partsco.example", route: "bill", state: "waiting_us", overdue: false)
        let message: [String: Any] = [
            "uuid": "ms000000-0000-4000-8000-000000000031", "direction": "in", "from_name": "Parts Co",
            "from_address": "accounts@partsco.example", "to": "sales@dbs-limited.example", "subject": "Invoice PC-9921",
            "received_at": iso(Date().addingTimeInterval(-7200)),
            "body_text": "Please find our invoice attached. Note our new bank details.",
            "attachments": [["index": 0, "name": "PC-9921.pdf", "type": "application/pdf", "size": 48_000]],
            "sender_verified": true, "imported": false, "remote_images": false, "body_removed": false, "ai_status": "done"]
        return p3Detail(thread, message: message, outbox: [], bills: [bill])
    }

    private var measures: [String: Any] {
        ["days": 30,
         "coverage": ["replies": 4, "from_opsapi": 3, "from_mailbox": 1, "rate": 0.75],
         "first_reply": ["count": 3, "median_minutes": 5, "median_text": "5 min", "on_time": 2, "on_time_rate": 0.67,
                         "target_minutes": 120],
         "lost": ["count": 1, "target": 0, "after_days": 2,
                  "examples": [["uuid": Self.enquiryUuid, "subject": "20 chairs for the new office", "from": "Sam Lee",
                                "created_at": iso(Date().addingTimeInterval(-3 * 86400))]]],
         "accuracy": ["agreed": 3, "changed": 1, "rate": 0.75],
         "cost": ["total": 0.034, "calls": 7, "average_per_day": 0.0011, "daily_cap": 2,
                  "per_day": [["day": "2026-12-11", "cost": 0.005, "calls": 1], ["day": "2026-12-12", "cost": 0.029, "calls": 6]]]]
    }

    private func iso(_ date: Date) -> String { ISO8601DateFormatter().string(from: date) }
    private func ok(_ data: Any) -> (Int, Any) { (200, ["success": true, "data": data]) }
}
#endif
