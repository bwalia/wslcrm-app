import XCTest
@testable import WSLCRM

/// Dev Pods (opsapi #1064, #1066, #1072): `lapis/routes/devpods.lua` with `DevpodQueries.list`, `DevpodSessionQueries.mine`,
/// `attaches`, `tasks` and `drafts`. The JSON below has those queries' columns (a NULL column is left out by lapis).
final class DevPodsTests: XCTestCase {
    static let projectsJSON = """
    {"success":true,"data":[
      {"id":3,"uuid":"pod-1","namespace_id":1,"controller_id":1,"slug":"opsapi","name":"OpsAPI","repos":[],"size":"M",
       "storage_gi":20,"desired_state":"running","observed_state":"running","idle_timeout_minutes":60,
       "last_activity_at":"2026-11-30 09:00:00","controller_name":"k3s1","member_count":3,"my_role":"owner",
       "url":"https://opsapi.dev.workstation.co.uk","created_at":"2026-11-26 10:00:00"},
      {"id":4,"uuid":"pod-2","slug":"web","name":"Website","repos":{},"size":"S","desired_state":"stopped",
       "stop_reason":"idle","observed_state":"stopped","idle_timeout_minutes":0,"member_count":1,
       "url":"https://web.dev.workstation.co.uk"}
    ],"meta":{"can_create":false,"can_manage_controllers":false,"controllers":{},"sizes":{}}}
    """

    static let sessionsJSON = """
    {"success":true,"data":[
      {"uuid":"s-1","name":"api","title":"Fix login","cwd":"/data/workspace/opsapi","windows":2,"attached":1,"viewers":2,
       "writer_device":"iPhone","state":"running","last_activity_at":"2026-11-30 09:58:00","created_at":"2026-11-30 08:00:00",
       "devpod_uuid":"pod-1","devpod_slug":"opsapi","devpod_name":"OpsAPI","devpod_state":"running","devpod_desired":"running",
       "task_uuid":"t-9","task_title":"Login fails on Safari","task_number":42,"pending_commands":0,
       "url":"https://opsapi.dev.workstation.co.uk"},
      {"uuid":"s-2","name":"my work","windows":1,"attached":0,"viewers":0,"state":"saved","created_at":"2026-11-29 08:00:00",
       "devpod_uuid":"pod-2","devpod_slug":"web","devpod_name":"Website","devpod_state":"stopped","pending_commands":"1",
       "url":"https://web.dev.workstation.co.uk"}
    ]}
    """

    static let draftsJSON = """
    {"success":true,"data":[
      {"uuid":"d-1","work_date":"2026-11-30","minutes":65,"active_minutes":40,"sessions":"api, web","description":null,
       "status":"draft","edited":false,"devpod_uuid":"pod-1","devpod_slug":"opsapi","devpod_name":"OpsAPI",
       "task_uuid":"t-9","task_title":"Login fails on Safari","task_number":42},
      {"uuid":"d-2","work_date":"2026-11-30","minutes":30,"active_minutes":30,"status":"dismissed","edited":true,
       "devpod_uuid":"pod-2","devpod_slug":"web","devpod_name":"Website"},
      {"uuid":"d-3","work_date":"2026-11-29","minutes":5,"active_minutes":1,"description":"Reviewed the PR","status":"confirmed",
       "edited":true,"timesheet_uuid":"ts-1","devpod_uuid":"pod-1","devpod_slug":"opsapi","devpod_name":"OpsAPI"}
    ]}
    """

    private func records(_ json: String) throws -> [Record] {
        WorkspaceAPI.records(try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8)))
    }

    func testProjectsParseAndSayWhatTheyreDoing() throws {
        let pods = try records(Self.projectsJSON).map(DevPod.init)
        XCTAssertEqual(pods.map(\.id), ["pod-1", "pod-2"])
        let running = pods[0]
        XCTAssertEqual(running.state.label, "Running")
        XCTAssertTrue(running.isOn)
        XCTAssertEqual(running.address, "https://opsapi.dev.workstation.co.uk")
        XCTAssertEqual(running.myRole, "owner")
        XCTAssertTrue(running.summary.hasPrefix("You own it · Size M · 3 members · stops after 60 min idle · last active "))
        let idle = pods[1]
        XCTAssertEqual(idle.state.label, "Stopped (idle)")
        XCTAssertFalse(idle.isOn)
        XCTAssertNil(idle.myRole, "seen with devpods.read, not a member")
        XCTAssertEqual(idle.summary, "Size S · 1 member · never stops when idle")

        func pod(_ fields: [String: JSONValue]) -> DevPod { DevPod(Record(fields.merging(["uuid": .string("p")]) { a, _ in a })) }
        XCTAssertEqual(pod(["desired_state": .string("running"), "observed_state": .string("starting")]).state.label, "Starting…")
        XCTAssertEqual(pod(["desired_state": .string("stopped"), "observed_state": .string("stopping")]).state.label, "Stopping…")
        XCTAssertEqual(pod(["desired_state": .string("running"), "observed_state": .string("error")]).state.label, "Error")
        XCTAssertEqual(pod(["archived_at": .string("2026-11-30 10:00:00"), "observed_state": .string("error")]).state.label, "Archived")
        XCTAssertEqual(pod(["desired_state": .string("stopped"), "observed_state": .string("stopped"),
                            "stop_reason": .string("user")]).state.label, "Stopped")
    }

    func testSessionsParseWithTheirDevicesAndTask() throws {
        let sessions = try records(Self.sessionsJSON).map(DevPodSession.init)
        let open = sessions[0]
        XCTAssertEqual(open.shownName, "Fix login")
        XCTAssertEqual(open.state.label, "Open")
        XCTAssertEqual(open.task, "Task #42 Login fails on Safari")
        XCTAssertTrue(open.details.hasPrefix("OpsAPI · /data/workspace/opsapi · last activity "))
        XCTAssertTrue(open.details.hasSuffix(" · 2 watching, keyboard: iPhone · 1 terminal tab"))
        XCTAssertEqual(open.terminalAddress, "https://opsapi.dev.workstation.co.uk/devpod/term?s=api")
        XCTAssertFalse(open.isEnded)
        let saved = sessions[1]
        XCTAssertEqual(saved.shownName, "my work")
        XCTAssertEqual(saved.state.label, "Saved (pod stopped)")
        XCTAssertNil(saved.task)
        XCTAssertEqual(saved.pendingCommands, 1, "a count Postgres sent as text")
        XCTAssertEqual(saved.terminalAddress, "https://web.dev.workstation.co.uk/devpod/term?s=my%20work")

        let labels = ["detached": "Running, detached", "restarted": "Restored after restart", "ended": "Ended"]
        for (key, label) in labels {
            XCTAssertEqual(DevPodSession(Record(["uuid": .string("s"), "state": .string(key)])).state.label, label)
        }
    }

    func testAttachesAndTasksParse() throws {
        let attaches = try records("""
        {"success":true,"data":[{"session_name":"api","device":"MacBook","ip":"81.2.69.160","user_agent":"Mozilla/5.0",
          "mode":"view","started_at":"2026-11-30 09:00:00","devpod_slug":"opsapi","devpod_name":"OpsAPI"}]}
        """).map(DevPodAttach.init)
        XCTAssertEqual(attaches.first?.session, "opsapi/api")
        XCTAssertEqual(attaches.first?.device, "MacBook")
        XCTAssertTrue(attaches.first?.watching == true)
        XCTAssertNil(attaches.first?.endedAt, "still open")

        let tasks = try records(#"{"success":true,"data":[{"uuid":"t-9","title":"Login fails","task_number":42,"project_name":"OpsAPI","status":"todo"}]}"#)
            .map(DevPodTaskOption.init)
        XCTAssertEqual(tasks.first?.label, "#42 Login fails")
        XCTAssertEqual(tasks.first?.project, "OpsAPI")
        XCTAssertTrue(try records(#"{"success":true,"data":{}}"#).isEmpty, "Kanban off: lua-cjson's empty list")
    }

    func testTimeDraftsGroupByDayAndCountWhatGoesOnTheTimesheet() throws {
        let drafts = try records(Self.draftsJSON).map(DevPodTimeDraft.init)
        let first = drafts[0]
        XCTAssertTrue(first.isDraft)
        XCTAssertEqual(first.description, "", "a null description")
        XCTAssertEqual(first.task, "#42 Login fails on Safari")
        XCTAssertEqual(first.counted, "40 active minutes → 1 h 05 min with short gaps bridged · sessions: api, web")
        XCTAssertNil(drafts[1].task)

        let days = DevPodTimeDraft.days(drafts)
        XCTAssertEqual(days.map(\.day), ["2026-11-30", "2026-11-29"], "newest first")
        XCTAssertEqual(days[0].minutes, 65, "a dismissed draft doesn't count")
        XCTAssertEqual(days[1].minutes, 5, "a confirmed one does")
        XCTAssertEqual(DevPodTimeDraft.hoursAndMinutes(65), "1 h 05 min")
        XCTAssertEqual(DevPodTimeDraft.hoursAndMinutes(600), "10 h 00 min")

        XCTAssertEqual(DevPodTimeDraft.minutes(" 90 "), 90)
        XCTAssertEqual(DevPodTimeDraft.minutes("0"), 0)
        XCTAssertNil(DevPodTimeDraft.minutes("1441"))
        XCTAssertNil(DevPodTimeDraft.minutes("-1"))
        XCTAssertNil(DevPodTimeDraft.minutes("1.5"))
        XCTAssertNil(DevPodTimeDraft.minutes(""))
    }

    func testTheCallsSendWhatTheServerReads() async throws {
        let seen = Requests()
        let client = APIClient(baseURL: URL(string: "https://api.test")!, session: StubURLProtocol.session { request in
            seen.add(request)
            switch (request.httpMethod ?? "", request.url?.path ?? "") {
            case ("GET", "/api/v2/devpods"): return .json(200, Self.projectsJSON)
            case ("POST", "/api/v2/devpods"):
                // routes/devpods.lua `fail(422, …, errs)`: the reasons are under `fields`.
                return .json(422, #"{"success":false,"error":"Check the highlighted fields","fields":{"slug":"that slug is taken (slugs are never reused, so the hostname and volume stay unique)"}}"#)
            case ("GET", "/api/v2/devpod-sessions"): return .json(200, Self.sessionsJSON)
            case ("GET", "/api/v2/devpod-time-drafts"): return .json(200, Self.draftsJSON)
            case ("POST", "/api/v2/devpod-sessions/s-1/end"):
                return .json(200, #"{"success":true,"data":{"queued":true,"note":"The session ends within a minute (when the pod is running)."}}"#)
            case ("POST", "/api/v2/devpod-time-drafts/d-1/confirm"):
                return .json(409, #"{"success":false,"error":"Timesheets aren't switched on for this workspace, so time drafts can't be confirmed into a timesheet"}"#)
            default: return .json(200, #"{"success":true,"data":{"updated":true}}"#)
            }
        }, tokenStore: InMemoryTokenStore(AuthTokens(accessToken: "a", refreshToken: "r")), sleep: { _ in })
        await client.setNamespace("ns")
        let api = DevPodsAPI(api: WorkspaceAPI(client: client))

        let loaded = try await api.projects()
        XCTAssertFalse(loaded.canCreate)
        let pods = loaded.pods
        try await api.run(pods[1], start: true)
        XCTAssertEqual(seen.all.last?.url?.path, "/api/v2/devpods/pod-2/start")
        XCTAssertEqual(seen.all.last?.httpMethod, "POST")

        let sessions = try await api.sessions(ended: true)
        XCTAssertEqual(seen.all.last?.url?.query, "ended=true")
        _ = try await api.sessions(ended: false)
        XCTAssertNil(seen.all.last?.url?.query, "open sessions only: no ended=")

        try await api.rename(sessions[0], title: "  New title ")
        XCTAssertEqual(seen.all.last?.httpMethod, "PUT")
        XCTAssertEqual(seen.all.last?.jsonBody?["title"] as? String, "New title")
        try await api.link(sessions[0], task: "t-9")
        XCTAssertEqual(seen.all.last?.jsonBody?["kanban_task_uuid"] as? String, "t-9")
        try await api.link(sessions[0], task: nil)
        XCTAssertEqual(seen.all.last?.jsonBody?["kanban_task_uuid"] as? String, "", "\"\" unlinks")

        let note = try await api.end(sessions[0])
        XCTAssertEqual(note, "The session ends within a minute (when the pod is running).")

        let drafts = try await api.drafts(all: true)
        XCTAssertEqual(seen.all.last?.url?.query, "all=true")
        do {
            try await api.confirm(drafts[0], minutes: 60, description: " Fixed it ")
            XCTFail("Timesheets are off")
        } catch {
            XCTAssertEqual(error.asAPIError.localizedDescription,
                           "Timesheets aren't switched on for this workspace, so time drafts can't be confirmed into a timesheet")
        }
        let body = try XCTUnwrap(seen.all.last?.jsonBody)
        XCTAssertEqual(body["minutes"] as? Int, 60)
        XCTAssertEqual(body["description"] as? String, "Fixed it")
        try await api.dismiss(drafts[0])
        XCTAssertEqual(seen.all.last?.url?.path, "/api/v2/devpod-time-drafts/d-1/dismiss")

        var new = NewDevPod()
        new.name = "OpsAPI"
        new.slug = "opsapi"
        do {
            try await api.create(new)
            XCTFail("the slug is taken")
        } catch {
            XCTAssertEqual(error.asAPIError.plainMessage, "That project couldn’t be made: that slug is taken (slugs are never "
                           + "reused, so the hostname and volume stay unique).", "the server's reason, not just \"the highlighted fields\"")
        }
        XCTAssertEqual(seen.all.last?.jsonBody?["name"] as? String, "OpsAPI")
    }

    // MARK: Live test 1 Dec 2026

    /// A sales rep with no devpods grant saw Dev Pods: the server lists it for every member (a project's members need no
    /// grant). The app shows it for a grant, or a place in a project.
    @MainActor
    func testDevPodsShowsForAGrantOrAProjectOnly() {
        func item(_ key: String) -> AppMenu.Item { AppMenu.Item(key: key, name: key, icon: nil, path: nil) }
        let menu = AppMenu(sections: [
            AppMenu.Section(key: nil, title: nil, items: [item("devpods"), item("devpods_sessions"), item("crm_leads")]),
            AppMenu.Section(key: "dev", title: "Dev", items: [item("devpods_time")]),
        ], secondary: [item("settings")])
        let rep = PermissionSet(isAdmin: false, isOwner: false, grants: ["crm_leads": ["read"]], menuKeys: [])
        let shown = DevPodsAccess.menu(menu, permissions: rep, inAProject: false)
        XCTAssertEqual(shown.sections.flatMap(\.items).map(\.key), ["crm_leads"])
        XCTAssertEqual(shown.sections.count, 1, "a group left empty goes")
        XCTAssertEqual(shown.secondary.map(\.key), ["settings"])
        XCTAssertTrue(DevPodsAccess.needsMembershipCheck(menu, permissions: rep))
        XCTAssertEqual(DevPodsAccess.menu(menu, permissions: rep, inAProject: true), menu, "a project's member sees it")

        let developer = PermissionSet(isAdmin: false, isOwner: false, grants: ["devpods": ["create"]], menuKeys: [])
        XCTAssertEqual(DevPodsAccess.menu(menu, permissions: developer, inAProject: false), menu)
        XCTAssertFalse(DevPodsAccess.needsMembershipCheck(menu, permissions: developer), "a grant: nothing to ask")
        let admin = PermissionSet(isAdmin: true, isOwner: false, grants: [:], menuKeys: [])
        XCTAssertEqual(DevPodsAccess.menu(menu, permissions: admin, inAProject: false), menu)
        XCTAssertFalse(DevPodsAccess.needsMembershipCheck(.empty, permissions: rep), "no Dev Pods on the menu: nothing to ask")
    }

    /// People who can create pods were told "Ask a project's owner": they get New project, checked as the server checks it.
    func testANewProjectIsCheckedAsTheServerChecksIt() throws {
        var new = NewDevPod()
        XCTAssertEqual(new.problem, "Give the project a name.")
        new.name = " OpsAPI "
        XCTAssertNil(new.problem, "the web address is made from the name")
        for bad in ["ops--api", "9ops", "o", "ops-"] {
            new.slug = bad
            XCTAssertNotNil(new.problem, bad)
        }
        new.slug = "Ops-API"
        XCTAssertNil(new.problem, "sent in lower case")
        new.repos = "https://github.com/acme/app\n\ngit@github.com:acme/web.git"
        XCTAssertNil(new.problem)
        new.repos = "github.com/acme/app"
        XCTAssertEqual(new.problem, "“github.com/acme/app” isn’t a repository address. Use one that starts with https:// or git@.")
        new.repos = "https://github.com/acme/app"
        new.idleMinutes = "10081"
        XCTAssertNotNil(new.problem)
        new.idleMinutes = "0"
        new.start = false
        XCTAssertNil(new.problem)
        XCTAssertEqual(new.body, .object([
            "name": .string("OpsAPI"), "slug": .string("ops-api"), "size": .string("M"), "start": .bool(false),
            "idle_timeout_minutes": .number(0), "repos": .array([.object(["url": .string("https://github.com/acme/app")])]),
        ]))
        let canCreate = try JSONDecoder.opsAPI().decode(JSONValue.self, from: Data(#"{"meta":{"can_create":true}}"#.utf8))
        XCTAssertEqual(canCreate["meta"]?["can_create"]?.boolValue, true)
    }

    @MainActor
    func testEachMenuItemOpensItsPart() {
        XCTAssertEqual(NativeModules.destination(forKey: "devpods"), .native(NativeScreenRoute("devpods.projects")))
        XCTAssertEqual(NativeModules.destination(forKey: "devpods_sessions"), .native(NativeScreenRoute("devpods.sessions")))
        XCTAssertEqual(NativeModules.destination(forKey: "devpods_time"), .native(NativeScreenRoute("devpods.time")))
        for id in ["devpods.projects", "devpods.sessions", "devpods.time"] { XCTAssertNotNil(ModuleCatalog.screen(id), id) }
        XCTAssertEqual(DevPodsTab.allCases.map(\.label), ["Projects", "My sessions", "Time drafts"])
        XCTAssertFalse(DevPodsView.whereTerminalsOpen.isEmpty)
    }
}
