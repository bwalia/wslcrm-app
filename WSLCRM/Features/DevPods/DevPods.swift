import Foundation

// Dev Pods (`lapis/routes/devpods.lua`, `queries/DevpodQueries.lua`, `queries/DevpodSessionQueries.lua`): one development
// environment per project. Its editor and terminals are web pages on a computer, so the app shows the projects, the
// person's own sessions and their time drafts, and never opens a terminal.

/// One project (`GET /api/v2/devpods`): the ones the person is a member of, or every one with devpods.read.
struct DevPod: Identifiable, Hashable, Sendable {
    let record: Record
    init(_ record: Record) { self.record = record }
    var id: String { record.string("uuid") ?? record.id }
    var name: String { record.string("name") ?? slug }
    var slug: String { record.string("slug") ?? "" }
    /// Where its editor and terminals open in a browser (`https://<slug>.<domain>`).
    var address: String? { record.string("url") }
    var size: String? { record.string("size") }
    var desiredState: String { record.string("desired_state") ?? "stopped" }
    var observedState: String { record.string("observed_state") ?? "unknown" }
    var stopReason: String? { record.string("stop_reason") }
    var isArchived: Bool { record.string("archived_at") != nil }
    var memberCount: Int { record.int("member_count") ?? 0 }
    var myRole: String? { record.string("my_role") }
    var idleTimeout: Int { record.int("idle_timeout_minutes") ?? 0 }
    var lastActivityAt: Date? { record.date("last_activity_at") }
    var observedMessage: String? { record.string("observed_message") }

    /// Asked to run (Stop is offered), as opposed to stopped (Start is).
    var isOn: Bool { desiredState == "running" }

    /// What people see (web `displayState`): what's running, or what's on its way.
    var state: (label: String, systemImage: String, tone: Tone) {
        if isArchived { return ("Archived", "archivebox", .neutral) }
        if observedState == "error" { return ("Error", "exclamationmark.triangle.fill", .danger) }
        if isOn { return observedState == "running" ? ("Running", "play.circle.fill", .success) : ("Starting…", "hourglass", .info) }
        if observedState == "running" || observedState == "stopping" { return ("Stopping…", "hourglass", .warning) }
        return (stopReason == "idle" ? "Stopped (idle)" : "Stopped", "stop.circle", .neutral)
    }

    /// "Size M · 3 members · stops after 60 min idle · last active …"
    var summary: String {
        var parts: [String] = []
        if let myRole { parts.append(myRole == "owner" ? "You own it" : "You’re a \(myRole)") }
        if let size { parts.append("Size \(size)") }
        parts.append("\(memberCount) member\(memberCount == 1 ? "" : "s")")
        parts.append(idleTimeout > 0 ? "stops after \(idleTimeout) min idle" : "never stops when idle")
        if let last = Formatters.relative(lastActivityAt) { parts.append("last active \(last)") }
        return parts.joined(separator: " · ")
    }
}

/// One of the person's terminal sessions (`GET /api/v2/devpod-sessions`).
struct DevPodSession: Identifiable, Hashable, Sendable {
    let record: Record
    init(_ record: Record) { self.record = record }
    var id: String { record.string("uuid") ?? record.id }
    /// The tmux session's name in the pod.
    var name: String { record.string("name") ?? "session" }
    var title: String? { record.string("title") }
    var shownName: String { title ?? name }
    var cwd: String? { record.string("cwd") }
    var attached: Int { record.int("attached") ?? 0 }
    var viewers: Int { record.int("viewers") ?? 0 }
    var writerDevice: String? { record.string("writer_device") }
    var stateKey: String { record.string("state") ?? "ended" }
    var lastActivityAt: Date? { record.date("last_activity_at") }
    var isEnded: Bool { record.string("ended_at") != nil }
    var projectName: String { record.string("devpod_name") ?? record.string("devpod_slug") ?? "Project" }
    var projectAddress: String? { record.string("url") }
    var taskUUID: String? { record.string("task_uuid") }
    var taskTitle: String? { record.string("task_title") }
    var taskNumber: Int? { record.int("task_number") }
    var pendingCommands: Int { record.int("pending_commands") ?? 0 }

    /// web `sessionStateLabel`.
    var state: (label: String, tone: Tone) {
        switch stateKey {
        case "running": ("Open", .success)
        case "detached": ("Running, detached", .info)
        case "restarted": ("Restored after restart", .warning)
        case "saved": ("Saved (pod stopped)", .neutral)
        default: ("Ended", .neutral)
        }
    }

    /// "Task #12 Fix the login" or nil when it isn't linked.
    var task: String? {
        guard taskUUID != nil else { return nil }
        return "Task " + [taskNumber.map { "#\($0)" }, taskTitle].compactMap { $0 }.joined(separator: " ")
    }

    /// Where it is and who's on it: "OpsAPI · ~/src · last activity 5 min ago · 2 watching, keyboard: iPhone · 1 terminal tab".
    var details: String {
        var parts = [projectName]
        if let cwd { parts.append(cwd) }
        parts.append("last activity " + (Formatters.relative(lastActivityAt) ?? "—"))
        if viewers > 0 { parts.append("\(viewers) watching" + (writerDevice.map { ", keyboard: \($0)" } ?? "")) }
        if attached > 0 { parts.append("\(attached) terminal tab\(attached == 1 ? "" : "s")") }
        return parts.joined(separator: " · ")
    }

    /// The session's terminal in a browser (web: Open), to copy: the app never opens it.
    var terminalAddress: String? {
        guard let projectAddress else { return nil }
        let escaped = name.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? name
        return "\(projectAddress)/devpod/term?s=\(escaped)"
    }
}

/// A device that opened one of the person's sessions (`/api/v2/devpod-attaches`, `…/sessions/:uuid/attaches`).
struct DevPodAttach: Identifiable, Hashable, Sendable {
    let record: Record
    init(_ record: Record) { self.record = record }
    var id: String { record.id }
    var session: String { "\(record.string("devpod_slug") ?? "")/\(record.string("session_name") ?? "")" }
    var device: String { record.string("device") ?? "A device" }
    var address: String? { record.string("ip") }
    /// Typing or only watching.
    var watching: Bool { record.string("mode") == "view" }
    var startedAt: Date? { record.date("started_at") }
    var endedAt: Date? { record.date("ended_at") }
}

/// A kanban task a session can be linked to (`GET /api/v2/devpod-tasks?q=`).
struct DevPodTaskOption: Identifiable, Hashable, Sendable {
    let record: Record
    init(_ record: Record) { self.record = record }
    var id: String { record.string("uuid") ?? record.id }
    var title: String { record.string("title") ?? "Task" }
    var number: Int? { record.int("task_number") }
    var project: String? { record.string("project_name") }
    var label: String { [number.map { "#\($0)" }, title].compactMap { $0 }.joined(separator: " ") }
}

/// Active time in a project, for one task and day (`GET /api/v2/devpod-time-drafts`).
struct DevPodTimeDraft: Identifiable, Hashable, Sendable {
    let record: Record
    init(_ record: Record) { self.record = record }
    var id: String { record.string("uuid") ?? record.id }
    /// "2026-11-30" (UTC).
    var day: String { String((record.string("work_date") ?? "").prefix(10)) }
    var minutes: Int { record.int("minutes") ?? 0 }
    var activeMinutes: Int { record.int("active_minutes") ?? 0 }
    var sessions: String? { record.string("sessions") }
    var description: String { record["description"]?.stringValue ?? "" }
    /// draft, confirmed or dismissed.
    var status: String { record.string("status") ?? "draft" }
    var isDraft: Bool { status == "draft" }
    var edited: Bool { record.bool("edited") == true }
    var projectName: String { record.string("devpod_name") ?? record.string("devpod_slug") ?? "Project" }
    var task: String? {
        guard record.string("task_uuid") != nil else { return nil }
        return [record.int("task_number").map { "#\($0)" }, record.string("task_title")].compactMap { $0 }.joined(separator: " ")
    }

    /// "12 active minutes → 1 h 05 min with short gaps bridged · sessions: api, web"
    var counted: String {
        "\(activeMinutes) active minute\(activeMinutes == 1 ? "" : "s") → \(Self.hoursAndMinutes(minutes)) with short gaps bridged"
            + (sessions.map { " · sessions: \($0)" } ?? "")
    }

    /// web `hm`: "1 h 05 min".
    static func hoursAndMinutes(_ m: Int) -> String { "\(m / 60) h \(String(format: "%02d", m % 60)) min" }

    /// Drafts by day, newest first, with each day's time (dismissed ones don't count).
    static func days(_ drafts: [DevPodTimeDraft]) -> [(day: String, minutes: Int, drafts: [DevPodTimeDraft])] {
        Dictionary(grouping: drafts, by: \.day).sorted { $0.key > $1.key }.map { day, list in
            (day, list.filter { $0.status != "dismissed" }.reduce(0) { $0 + $1.minutes }, list)
        }
    }

    /// Minutes typed in a draft's box: a whole number, 0 to 1440 (what the server takes); nil otherwise.
    static func minutes(_ text: String) -> Int? {
        guard let n = Int(text.trimmingCharacters(in: .whitespaces)), (0...1440).contains(n) else { return nil }
        return n
    }
}

/// Who sees Dev Pods: a devpods grant (owners and admins have every grant), or a place in a project, since a project's
/// members need no grant. A sales rep with neither doesn't see it. Newer servers leave it off such a person's menu
/// themselves; older ones (prod 1.0.503) list it for every member (`always_show`, devpods migration 5), so the app
/// applies the same rule.
enum DevPodsAccess {
    static let menuKeys: Set<String> = ["devpods", "devpods_sessions", "devpods_time"]

    static func hasGrant(_ permissions: PermissionSet) -> Bool {
        permissions.can(.read, moduleName: "devpods") || permissions.grants["devpods"]?.isEmpty == false
    }

    /// Only someone without a grant whose menu has Dev Pods needs asking whether they're in a project.
    static func needsMembershipCheck(_ menu: AppMenu, permissions: PermissionSet) -> Bool {
        !hasGrant(permissions) && menu.sections.contains { $0.items.contains { menuKeys.contains($0.key) } }
    }

    /// The menu as the app shows it: without Dev Pods for someone with no grant and no project.
    static func menu(_ menu: AppMenu, permissions: PermissionSet, inAProject: Bool) -> AppMenu {
        guard !hasGrant(permissions), !inAProject else { return menu }
        let sections = menu.sections.compactMap { section -> AppMenu.Section? in
            let items = section.items.filter { !menuKeys.contains($0.key) }
            return items.isEmpty ? nil : AppMenu.Section(key: section.key, title: section.title, items: items)
        }
        return AppMenu(sections: sections, secondary: menu.secondary)
    }
}

/// The web's "New dev project" form (`CreateModal`), checked as the server checks it (`DevpodQueries.validate`,
/// `valid_slug`, `clean_repos`), so a mistake is said before anything is sent.
struct NewDevPod: Equatable {
    var name = ""
    /// Its web address: `<slug>.<domain>`. Empty: made from the name.
    var slug = ""
    /// One repository address a line.
    var repos = ""
    var size = "M"
    var idleMinutes = "60"
    var start = true

    static let sizes: [(code: String, label: String)] = [
        ("S", "Small: 1 CPU, 2 GiB, 10 GiB volume"), ("M", "Medium: 2 CPU, 4 GiB, 20 GiB volume"),
        ("L", "Large: 4 CPU, 8 GiB, 50 GiB volume"),
    ]

    private var repoList: [String] { repos.split(whereSeparator: \.isNewline).compactMap { String($0).trimmedOrNil } }

    /// What to fix, in plain words; nil when it can be made.
    var problem: String? {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if name.isEmpty { return "Give the project a name." }
        if name.utf8.count > 120 { return "The name is too long: 120 characters at most." }
        if let slug = slug.trimmedOrNil?.lowercased(),
           slug.count < 2 || slug.count > 40 || slug.contains("--") || slug.wholeMatch(of: /[a-z][a-z0-9-]*[a-z0-9]/) == nil {
            return "The web address can use a to z, 0 to 9 and single hyphens, starts with a letter, and is 2 to 40 "
                + "characters. Leave it empty to make it from the name."
        }
        if repoList.count > 10 { return "Ten repositories at most." }
        if let bad = repoList.first(where: { $0.count > 300 || ($0.wholeMatch(of: /https:\/\/[\w.\-]+\/[\w.\-\/]+/) == nil
                                                               && $0.wholeMatch(of: /git@[\w.\-]+:[\w.\-\/]+/) == nil) }) {
            return "“\(bad.prefix(60))” isn’t a repository address. Use one that starts with https:// or git@."
        }
        if idle == nil { return "Stop when idle: a whole number of minutes, from 0 (never) to 10080 (a week)." }
        return nil
    }

    private var idle: Int? { Int(idleMinutes.trimmingCharacters(in: .whitespaces)).flatMap { (0...10080).contains($0) ? $0 : nil } }

    /// `POST /api/v2/devpods`.
    var body: JSONValue {
        var fields: [String: JSONValue] = [
            "name": .string(name.trimmingCharacters(in: .whitespacesAndNewlines)), "size": .string(size),
            "start": .bool(start), "idle_timeout_minutes": .number(Double(idle ?? 60)),
            "repos": .array(repoList.map { .object(["url": .string($0)]) }),
        ]
        if let slug = slug.trimmedOrNil?.lowercased() { fields["slug"] = .string(slug) }
        return .object(fields)
    }
}

/// The Dev Pods calls the app uses (`lapis/routes/devpods.lua`). Every body is JSON.
struct DevPodsAPI: Sendable {
    let api: WorkspaceAPI

    init(_ services: Services) { api = services.workspace() }
    init(api: WorkspaceAPI) { self.api = api }

    // MARK: Projects

    /// The projects, and whether the person may make one (`meta.can_create`: devpods.create).
    func projects() async throws -> (pods: [DevPod], canCreate: Bool) {
        let json = try await api.get("/api/v2/devpods")
        return (WorkspaceAPI.records(json).map(DevPod.init), json["meta"]?["can_create"]?.boolValue == true)
    }

    /// A new project; the person becomes its owner. The server's reasons for refusing (a web address that's taken, no
    /// controller to run it) come back in `fields`, and are added to its message.
    func create(_ new: NewDevPod) async throws {
        do {
            try await api.send(.post, "/api/v2/devpods", body: new.body)
        } catch {
            guard case .validation(var server) = error.asAPIError,
                  case .object(let fields)? = (try? JSONDecoder().decode(JSONValue.self, from: Data(server.rawBody.utf8)))?["fields"],
                  !fields.isEmpty else { throw error }
            server.message = "That project couldn’t be made: "
                + fields.values.compactMap(\.stringValue).sorted().joined(separator: "; ") + "."
            throw APIError.validation(server)
        }
    }

    /// Start (wake) or stop a project: its members, or devpods.update. The server says why when it can't.
    func run(_ pod: DevPod, start: Bool) async throws {
        try await api.send(.post, "/api/v2/devpods/\(pod.id)/\(start ? "start" : "stop")", body: .object([:]))
    }

    // MARK: My sessions

    func sessions(ended: Bool) async throws -> [DevPodSession] {
        WorkspaceAPI.records(try await api.get("/api/v2/devpod-sessions", query: ["ended": ended ? "true" : nil]))
            .map(DevPodSession.init)
    }

    /// A title shown here and in time drafts; empty clears it.
    func rename(_ session: DevPodSession, title: String) async throws {
        try await api.send(.put, "/api/v2/devpod-sessions/\(session.id)", body: .object(["title": .textOrEmpty(title)]))
    }

    /// Link to a task (its time then drafts against it), or unlink with nil.
    func link(_ session: DevPodSession, task: String?) async throws {
        try await api.send(.put, "/api/v2/devpod-sessions/\(session.id)", body: .object(["kanban_task_uuid": .string(task ?? "")]))
    }

    /// The controller ends it in the pod within a minute; the server's note says so.
    func end(_ session: DevPodSession) async throws -> String? {
        try await api.send(.post, "/api/v2/devpod-sessions/\(session.id)/end", body: .object([:]))["data"]?["note"]?.stringValue
    }

    /// The devices that opened one session, or all of the person's sessions.
    func attaches(_ session: DevPodSession?) async throws -> [DevPodAttach] {
        let path = session.map { "/api/v2/devpod-sessions/\($0.id)/attaches" } ?? "/api/v2/devpod-attaches"
        return WorkspaceAPI.records(try await api.get(path), idKeys: []).map(DevPodAttach.init)
    }

    func tasks(_ search: String) async throws -> [DevPodTaskOption] {
        WorkspaceAPI.records(try await api.get("/api/v2/devpod-tasks", query: ["q": search])).map(DevPodTaskOption.init)
    }

    // MARK: Time drafts

    func drafts(all: Bool) async throws -> [DevPodTimeDraft] {
        WorkspaceAPI.records(try await api.get("/api/v2/devpod-time-drafts", query: ["all": all ? "true" : nil]))
            .map(DevPodTimeDraft.init)
    }

    /// Into the person's draft timesheet for that day, with the minutes and description as they are now.
    func confirm(_ draft: DevPodTimeDraft, minutes: Int, description: String) async throws {
        try await api.send(.post, "/api/v2/devpod-time-drafts/\(draft.id)/confirm",
                           body: Self.confirmBody(minutes: minutes, description: description))
    }

    func dismiss(_ draft: DevPodTimeDraft) async throws {
        try await api.send(.post, "/api/v2/devpod-time-drafts/\(draft.id)/dismiss", body: .object([:]))
    }

    static func confirmBody(minutes: Int, description: String) -> JSONValue {
        .object(["minutes": .number(Double(minutes)), "description": .textOrEmpty(description)])
    }
}
