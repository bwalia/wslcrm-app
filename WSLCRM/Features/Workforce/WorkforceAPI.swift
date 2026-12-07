import Foundation
import SwiftUI

/// Calls for Workforce (`lapis/routes/workforce.lua`, docs/WORKFORCE.md in OpsAPI): rotas, shifts, punches, cover,
/// swaps, leave and site tasks. Every route reads a JSON body and answers `{success, data}`; errors are
/// `{success: false, error}`, and the server words them for people ("Less than 11 hours' rest …").
///
/// RBAC is the server's (`wf_*` modules) plus a per-site scope it applies to every list and action: the app
/// shows what `/me` and the permissions allow and never decides who may work a shift.
struct WorkforceAPI: Sendable {
    static let base = "/api/v2/workforce"
    /// The server's menu key, and the screen it opens (`ModuleGroup.workforce`).
    static let menuKey = "workforce"
    static let screen = "workforce.home"
    let api: TaxAPI

    init(client: APIClient) { api = TaxAPI(client: client) }

    // MARK: Everyone on the rota

    func me() async throws -> Record { try await api.get("\(Self.base)/me").payload.record }
    func today() async throws -> Record { try await api.get("\(Self.base)/today").payload.record }

    /// A punch with the phone's location (or a site code, or for someone else). The key makes a punch sent again
    /// after a lost reply count once.
    func punch(_ body: [String: JSONValue], key: String = UUID().uuidString) async throws -> Record {
        var endpoint = Endpoint(.post, "\(Self.base)/punch")
            .withRawBody(try JSONEncoder.sorted.encode(JSONValue.object(body)))
            .withIdempotencyKey(key)
        endpoint.requiresNamespace = true
        let (data, _) = try await api.client.sendRaw(endpoint)
        return ((try? JSONDecoder().decode(JSONValue.self, from: data)) ?? .null).payload.record
    }

    func claim(shift: String) async throws -> Record {
        try await api.json(.post, "\(Self.base)/shifts/\(shift)/claim").payload.record
    }

    func candidates(shift: String) async throws -> [Record] {
        try await api.get("\(Self.base)/shifts/\(shift)/candidates").payload.recordList
    }

    func swap(shift: String, to staff: String?, reason: String) async throws -> Record {
        var body: [String: JSONValue] = ["shift": .string(shift), "reason": .string(reason)]
        if let staff { body["to_staff"] = .string(staff) }
        return try await api.json(.post, "\(Self.base)/swaps", body).payload.record
    }

    func requestLeave(kind: String, from: String, to: String, note: String) async throws -> Record {
        try await api.json(.post, "\(Self.base)/leave", ["kind": .string(kind), "from_date": .string(from),
                                                         "to_date": .string(to), "note": .string(note)]).payload.record
    }

    func answerCover(_ cover: String, accept: Bool) async throws -> Record {
        try await api.json(.post, "\(Self.base)/covers/\(cover)/answer", ["accept": .bool(accept)]).payload.record
    }

    func tickTask(_ id: String) async throws {
        try await api.json(.post, "\(Self.base)/tasks/\(id)/done")
    }

    // MARK: Supervisors and managers

    func now() async throws -> Record { try await api.get("\(Self.base)/now").payload.record }
    func inbox() async throws -> Record { try await api.get("\(Self.base)/inbox").payload.record }
    func sites() async throws -> [Record] { try await api.get("\(Self.base)/sites").payload.recordList }

    func siteCode(_ site: String) async throws -> Record {
        try await api.get("\(Self.base)/sites/\(site)/code").payload.record
    }

    func askCover(shift: String, reason: String, note: String) async throws -> Record {
        try await api.json(.post, "\(Self.base)/covers", ["shift": .string(shift), "reason": .string(reason),
                                                          "note": .string(note)]).payload.record
    }

    func offerCover(_ cover: String, staff: String?, agency: Bool = false) async throws -> Record {
        var body: [String: JSONValue] = ["agency": .bool(agency)]
        if let staff { body["staff"] = .string(staff) }
        return try await api.json(.post, "\(Self.base)/covers/\(cover)/offer", body).payload.record
    }

    func decideSwap(_ swap: String, approve: Bool, to staff: String? = nil) async throws -> Record {
        var body: [String: JSONValue] = ["approve": .bool(approve)]
        if let staff { body["to_staff"] = .string(staff) }
        return try await api.json(.post, "\(Self.base)/swaps/\(swap)/decide", body).payload.record
    }

    func decideLeave(_ leave: String, approve: Bool) async throws -> Record {
        try await api.json(.post, "\(Self.base)/leave/\(leave)/decide", ["approve": .bool(approve)]).payload.record
    }

    func reviewPunch(_ punch: String, approve: Bool) async throws -> Record {
        try await api.json(.post, "\(Self.base)/punches/\(punch)/review", ["approve": .bool(approve)]).payload.record
    }

    func rota(site: String, week: String) async throws -> Record {
        try await api.get("\(Self.base)/rota", query: ["site": site, "week": week]).payload.record
    }

    func fillWeek(site: String, week: String) async throws -> Record {
        try await api.json(.post, "\(Self.base)/rota/fill", ["site": .string(site), "week": .string(week)]).payload.record
    }

    func publishWeek(site: String, week: String) async throws -> Record {
        try await api.json(.post, "\(Self.base)/rota/publish", ["site": .string(site), "week": .string(week)]).payload.record
    }

    func assign(shift: String, staff: String) async throws -> Record {
        try await api.json(.post, "\(Self.base)/shifts/\(shift)/assign", ["staff": .string(staff)]).payload.record
    }

    func budget(week: String) async throws -> [Record] {
        try await api.get("\(Self.base)/reports/budget", query: ["week": week]).payload.recordList
    }

    func leaderboard() async throws -> [Record] {
        try await api.get("\(Self.base)/reports/leaderboard").payload.recordList
    }

    func timesheet(week: String) async throws -> [Record] {
        try await api.get("\(Self.base)/reports/timesheet", query: ["week": week]).payload.recordList
    }
}

extension Services {
    func workforceAPI() -> WorkforceAPI { WorkforceAPI(client: client) }
}

/// What the signed-in person may do in Workforce (`wf_*`, as the server checks it; owners and admins pass).
struct WorkforceRights: Equatable, Sendable {
    var onRota = false        // has their own shifts (a staff record linked to their login)
    var punch = false         // wf_attendance.create
    var supervise = false     // wf_attendance.update: the board, the site code, checking punches
    var plan = false          // wf_rota.update: fill, publish, assign
    var cover = false         // wf_cover.update: send offers
    var askCover = false      // wf_cover.create
    var approveSwaps = false  // wf_swaps.update
    var approveLeave = false  // wf_leave.update
    var reports = false       // wf_reports.read

    @MainActor
    init(_ session: SessionStore, onRota: Bool) {
        self.onRota = onRota
        punch = session.allows(.create, "wf_attendance")
        supervise = session.allows(.update, "wf_attendance")
        plan = session.allows(.update, "wf_rota")
        cover = session.allows(.update, "wf_cover")
        askCover = session.allows(.create, "wf_cover")
        approveSwaps = session.allows(.update, "wf_swaps")
        approveLeave = session.allows(.update, "wf_leave")
        reports = session.allows(.read, "wf_reports")
    }

    init(onRota: Bool = false, punch: Bool = false, supervise: Bool = false, plan: Bool = false, cover: Bool = false,
         askCover: Bool = false, approveSwaps: Bool = false, approveLeave: Bool = false, reports: Bool = false) {
        self.onRota = onRota
        self.punch = punch
        self.supervise = supervise
        self.plan = plan
        self.cover = cover
        self.askCover = askCover
        self.approveSwaps = approveSwaps
        self.approveLeave = approveLeave
        self.reports = reports
    }

    /// The tabs of the Workforce screen, in order.
    var tabs: [WorkforceTab] {
        var out: [WorkforceTab] = []
        if onRota { out.append(.myShift) }
        if supervise || reports { out.append(.now) }
        if cover || approveSwaps || approveLeave || supervise { out.append(.inbox) }
        if plan { out.append(.rota) }
        if reports { out.append(.reports) }
        return out
    }
}

enum WorkforceTab: String, CaseIterable, Identifiable, Sendable {
    case myShift, now, inbox, rota, reports
    var id: String { rawValue }

    var title: String {
        switch self {
        case .myShift: "My shift"
        case .now: "Now"
        case .inbox: "Inbox"
        case .rota: "Rota"
        case .reports: "Reports"
        }
    }
}

/// Plain words for the server's states.
enum WorkforceWords {
    static func punchState(_ state: String?) -> (String, String, Tone) {
        switch state {
        case "in": ("In", "checkmark.circle.fill", .success)
        case "late": ("In, late", "clock.badge.exclamationmark", .warning)
        case "review": ("Check location", "location.slash", .warning)
        case "missing": ("Not in yet", "exclamationmark.triangle.fill", .danger)
        default: ("Due", "clock", .neutral)
        }
    }

    static func coverReason(_ reason: String?) -> String {
        switch reason {
        case "no_show": "Didn't arrive"
        case "sick": "Off sick"
        case "leave": "On leave"
        default: "Needs cover"
        }
    }

    /// Monday of the week `days` from today, as the server reads weeks (`YYYY-MM-DD`).
    static func week(offset days: Int = 0, from date: Date = .now) -> String {
        var calendar = Calendar(identifier: .iso8601)
        calendar.timeZone = TimeZone(identifier: "Europe/London") ?? .current
        let shifted = calendar.date(byAdding: .day, value: days, to: date) ?? date
        let monday = calendar.dateInterval(of: .weekOfYear, for: shifted)?.start ?? shifted
        return CalendarDay(date: monday, calendar: calendar).isoString
    }
}
