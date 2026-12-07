#if DEBUG
import Foundation

/// Workforce routes for the UI-test stub server (opsapi `routes/workforce.lua` shapes): Wes is in on a day shift,
/// a colleague's swap is offered to him, and a swap waits for his decision as supervisor. It records every punch
/// and decision and shows them back ("Recorded: …"), so a test can see that one tap sent exactly one request.
struct UITestWorkforceStub {
    static let base = "/api/v2/workforce"
    static let swapUuid = "sw000000-0000-4000-8000-000000000001"

    var punches: [String] = []
    var decisions: [String] = []

    mutating func reset() {
        punches = []
        decisions = []
    }

    mutating func route(method: String, path: String, json: [String: Any]) -> (Int, Any)? {
        guard path.hasPrefix(Self.base) else { return nil }
        switch (method, String(path.dropFirst(Self.base.count))) {
        case ("GET", "/me"):
            return ok(["name": "Wes Ward", "staff": ["uuid": "st-wes", "name": "Wes Ward", "kind": "employee"],
                       "sites": [["code": "NGE-LDN1", "name": "Northgate House"]],
                       "permissions": ["wf_shifts.read", "wf_attendance.create", "wf_attendance.update", "wf_swaps.update"]])
        case ("GET", "/today"):
            let state = punches.last ?? "in"
            // Every punch the stub recorded, so a test sees whether one tap sent one or several.
            let recorded = punches.map { ["kind": $0, "at": "10:00", "status": "ok"] }
            var current: [String: Any] = ["uuid": "sh-now", "site": "NGE-LDN1", "site_name": "Northgate House",
                                          "day": "2026-12-07", "start_time": "08:00", "end_time": "16:00", "line": "DAY",
                                          "state": state, "punches": [["kind": "in", "at": "08:01", "status": "ok"]] + recorded,
                                          "tasks": [String]()]
            current["hours"] = 8
            return ok(["current": current, "upcoming": [String](), "open_shifts": [String](), "leave": [String](),
                       "offers": [["uuid": "sh-swap", "cover": "cv-swap", "site_name": "Northgate House", "day": "2026-12-09",
                                   "start_time": "08:00", "end_time": "16:00", "offer": ["reason": "swap", "note": "Sam asked to swap"]]],
                       "balance": ["entitlement_h": 168, "taken_h": 40, "booked_h": 0, "left_h": 128]])
        case ("POST", "/punch"):
            punches.append(json["kind"] as? String ?? "?")
            return (201, ["success": true, "data": ["status": "ok", "text": "Recorded: " + punches.joined(separator: ", ")]])
        case ("GET", "/now"):
            return ok(["totals": ["expected": 0, "in": 0, "late": 0, "missing": 0, "review": 0, "open_24h": 0],
                       "sites": [String](), "alerts": [String]()])
        case ("GET", "/inbox"):
            var swap: [String: Any] = ["uuid": Self.swapUuid, "from": "Sam Okafor", "reason": "Dentist",
                                       "shift": ["day": "2026-12-10", "start_time": "08:00", "end_time": "16:00",
                                                 "site_name": "Northgate House"],
                                       "suggested": [["staff_uuid": "st-ana", "name": "Ana Lopes"],
                                                     ["staff_uuid": "st-ben", "name": "Ben Carter"]]]
            swap["checks"] = decisions.isEmpty ? [String]() : ["Decisions: " + decisions.joined(separator: ", ")]
            return ok(["covers": [String](), "swaps": [swap], "leave": [String](), "punches": [String]()])
        case ("POST", "/swaps/\(Self.swapUuid)/decide"):
            let approve = json["approve"] as? Bool == true
            let to = json["to_staff"] as? String == "st-ana" ? "Ana Lopes" : "Ben Carter"
            decisions.append(approve ? "given to \(to)" : "turned down")
            return ok(["status": approve ? "approved" : "rejected", "text": approve ? "Given to \(to)." : "Turned down."])
        default:
            return (404, ["success": false, "error": "Not in the Workforce stub"])
        }
    }

    private func ok(_ data: Any) -> (Int, Any) { (200, ["success": true, "data": data]) }
}
#endif
