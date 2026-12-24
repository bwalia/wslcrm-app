import XCTest
@testable import WSLCRM

/// Meetings with Zoom and notes from Snazzy Pro (opsapi docs/MEETINGS.md): the new meeting fields, the ways to meet
/// in the settings, Meet now, Start, notes and transcripts, and connecting Snazzy Pro with a code. Older servers send
/// none of the new fields, and their answers must still decode.
@MainActor
final class MeetingsTests: XCTestCase {

    // MARK: Decoding

    func testAnOlderServersMeetingStillDecodes() throws {
        let lead = try Fixture.decode(Envelope.Standard<Lead>.self, from: "lead_detail").data
        let meeting = try XCTUnwrap(lead.meetings.first)
        XCTAssertEqual(meeting.subject, "Rendering workstation demo")
        XCTAssertNil(meeting.provider)
        XCTAssertNil(meeting.providerLabel)
        XCTAssertFalse(meeting.audioOnly)
        XCTAssertFalse(meeting.canStart, "no Start button without the server saying so")
        XCTAssertFalse(meeting.isMadeByProvider)
        XCTAssertTrue(meeting.notes.isEmpty)
        XCTAssertNil(meeting.hostUrl)
        XCTAssertEqual(meeting.meetingUrl, "https://meet.example.com/park-demo", "Join still works")
    }

    func testMeetingsListDecodesZoomAudioCallsNotesAndTheirLeads() throws {
        let list = try Fixture.decode(Envelope.Standard<LossyArray<LeadMeetingListItem>>.self, from: "meetings_list").data.elements
        XCTAssertEqual(list.map(\.id), ["m-zoom-1", "m-link-2", "m-zoom-3"])

        let audio = list[0]
        XCTAssertEqual(audio.leadUuid, "lead-1")
        XCTAssertEqual(audio.leadName, "Chloe Park")
        XCTAssertEqual(audio.leadCompany, "Park & Co Architects")
        XCTAssertTrue(audio.meeting.isMadeByProvider)
        XCTAssertEqual(audio.meeting.providerLabel, "Zoom")
        XCTAssertTrue(audio.meeting.audioOnly)
        XCTAssertEqual(audio.meeting.typeLabel, "Audio call")
        XCTAssertFalse(audio.meeting.canStart, "a held meeting can't be started")
        XCTAssertEqual(audio.meeting.notes.count, 1, "a note the app can't read is skipped, not fatal")
        let note = try XCTUnwrap(audio.meeting.notes.first)
        XCTAssertTrue(note.isFromSnazzy)
        XCTAssertEqual(note.sourceLabel, "Snazzy Pro")
        XCTAssertEqual(note.summary, "Wants 2 servers in March; budget £40k.")
        XCTAssertEqual(note.nextStep, "Send the quote")
        XCTAssertTrue(note.hasTranscript)
        XCTAssertNil(note.transcript, "the list never carries the transcript")
        XCTAssertEqual(note.durationText, "21 min")
        XCTAssertEqual(note.authorName, "Ravi Rep")
        XCTAssertNotNil(note.updatedAt)

        let link = list[1].meeting
        XCTAssertEqual(link.provider, "link")
        XCTAssertFalse(link.isMadeByProvider)
        XCTAssertTrue(link.canStart)
        XCTAssertEqual(link.durationMinutes, 45, "a number sent as text")
        XCTAssertTrue(link.notes.isEmpty, "lua-cjson's {} is an empty list")
        XCTAssertNil(list[1].leadCompany)
        XCTAssertNotNil(link.startsAt, "zone-less timestamp")

        XCTAssertNil(list[2].leadUuid, "a meeting without its lead still shows")
        XCTAssertTrue(list[2].meeting.canStart)
    }

    func testANotesDurationReadsAsPlainWords() throws {
        func note(_ seconds: Int?) throws -> LeadMeetingNote {
            var json = #"{"uuid":"n","source":"person"}"#
            if let seconds { json = #"{"uuid":"n","source":"person","duration_seconds":\#(seconds)}"# }
            return try JSONDecoder.opsAPI().decode(LeadMeetingNote.self, from: Data(json.utf8))
        }
        XCTAssertNil(try note(nil).durationText)
        XCTAssertNil(try note(0).durationText)
        XCTAssertEqual(try note(20).durationText, "1 min")
        XCTAssertEqual(try note(3900).durationText, "1 h 5 min")
        let person = try note(nil)
        XCTAssertFalse(person.isFromSnazzy)
        XCTAssertEqual(person.sourceLabel, "Meeting notes", "a label when the server sends none")
        XCTAssertFalse(person.hasTranscript)
    }

    func testTheSettingsSayWhichWaysToMeetWork() throws {
        let bundle = try Fixture.decode(Envelope.Standard<LeadSettingsBundle>.self, from: "lead_settings_meetings").data
        let ways = try XCTUnwrap(bundle.meetingProviders)
        XCTAssertEqual(ways.defaultProvider, "zoom")
        XCTAssertEqual(ways.providers.map(\.key), ["zoom", "link"])
        XCTAssertEqual(ways.makers.map(\.key), ["zoom"])
        XCTAssertEqual(ways.preferred, "zoom")
        XCTAssertEqual(bundle.settings.meeting.defaultMinutes, 20)
        XCTAssertEqual(bundle.meetingTypes["video"], "Video call", "the other fields still decode")

        // An older server sends no `meeting_providers`: the booking screens stay as they were.
        let old = try JSONDecoder.opsAPI().decode(Envelope.Standard<LeadSettingsBundle>.self,
                                                  from: Data(EasyCRMTests.settings.utf8)).data
        XCTAssertNil(old.meetingProviders)
        XCTAssertEqual(old.settings.businessType, "Computers & IT")

        typealias Ways = LeadSettingsBundle.MeetingProviders
        let disconnected = Ways(defaultProvider: "zoom", providers: [.init(key: "zoom", label: "Zoom", connected: false),
                                                                    .init(key: "link", label: "Meeting link", connected: true)])
        XCTAssertTrue(disconnected.makers.isEmpty, "a disconnected Zoom makes no meetings")
        XCTAssertEqual(disconnected.preferred, "link", "Zoom isn't offered once it is disconnected")
        let linkFirst = Ways(defaultProvider: "link", providers: [.init(key: "zoom", label: "Zoom", connected: true),
                                                                 .init(key: "link", label: "Meeting link", connected: true)])
        XCTAssertEqual(linkFirst.preferred, "link", "the workspace's own choice wins")
        let unknownDefault = Ways(defaultProvider: nil, providers: [.init(key: "zoom", label: "Zoom", connected: true)])
        XCTAssertEqual(unknownDefault.preferred, "zoom")

        // Another provider the server adds later works with no app change: it makes meetings once connected.
        let other = Ways(defaultProvider: "link", providers: [.init(key: "link", label: "Meeting link", connected: true),
                                                             .init(key: "teams", label: "Teams", connected: true)])
        XCTAssertEqual(other.makers.map(\.label), ["Teams"])
        XCTAssertEqual(other.preferred, "link", "the default still wins for a booking")
        let onlyOther = Ways(defaultProvider: nil, providers: [.init(key: "teams", label: "Teams", connected: true)])
        XCTAssertEqual(onlyOther.preferred, "teams")

        // A garbled `meeting_providers` never breaks the settings.
        let garbled = EasyCRMTests.settings.replacingOccurrences(of: #""can_edit":true}"#,
                                                                 with: #""can_edit":true,"meeting_providers":"oops"}"#)
        XCTAssertNotEqual(garbled, EasyCRMTests.settings)
        let survived = try JSONDecoder.opsAPI().decode(Envelope.Standard<LeadSettingsBundle>.self, from: Data(garbled.utf8)).data
        XCTAssertNil(survived.meetingProviders)
        XCTAssertTrue(survived.canEdit)
    }

    // MARK: Request bodies

    private func object(_ body: some Encodable) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder.opsAPI().encode(body)) as? [String: Any])
    }

    private func book(kind: String = "video", link: String = "https://meet.example.com/me", isNew: Bool = true,
                      provider: String?, audioOnly: Bool?) throws -> [String: Any] {
        try object(BookMeetingSheet.body(kind: kind, start: Date(timeIntervalSince1970: 1_800_000_000), minutes: 30, place: "",
                                         link: link, title: "", agenda: "", guests: "", sendInvite: true, isNew: isNew,
                                         provider: provider, audioOnly: audioOnly))
    }

    func testBookingSendsTheWayToMeetAndAudioOnly() throws {
        let zoom = try book(provider: "zoom", audioOnly: true)
        XCTAssertEqual(zoom["provider"] as? String, "zoom")
        XCTAssertEqual(zoom["audio_only"] as? Bool, true)
        XCTAssertNil(zoom["meeting_url"], "Zoom makes the link; a typed one would be ignored")
        XCTAssertNil(zoom["now"])
        XCTAssertEqual(zoom["type"] as? String, "video")

        let link = try book(provider: "link", audioOnly: false)
        XCTAssertEqual(link["provider"] as? String, "link")
        XCTAssertEqual(link["meeting_url"] as? String, "https://meet.example.com/me")
        XCTAssertEqual(link["audio_only"] as? Bool, false)

        let moved = try book(isNew: false, provider: "zoom", audioOnly: false)
        XCTAssertNil(moved["provider"], "the way to meet can't change once booked, so it isn't sent")
        XCTAssertNil(moved["meeting_url"], "a Zoom meeting's link is Zoom's")
        XCTAssertNil(moved["send_invite"])

        let phone = try book(kind: "phone", provider: "zoom", audioOnly: true)
        XCTAssertNil(phone["provider"], "Zoom is for video and audio calls only")
        XCTAssertNil(phone["audio_only"])

        // An older server: nothing new is sent.
        let old = try book(provider: nil, audioOnly: nil)
        XCTAssertNil(old["provider"])
        XCTAssertNil(old["audio_only"])
        XCTAssertNil(old["now"])
        XCTAssertEqual(old["meeting_url"] as? String, "https://meet.example.com/me")
    }

    func testMeetNowStartsNowWithTheWorkspacesLength() throws {
        let body = try object(BookMeetingSheet.meetNowBody(provider: "zoom", audioOnly: true, minutes: 20))
        XCTAssertEqual(body["now"] as? Bool, true)
        XCTAssertEqual(body["type"] as? String, "video")
        XCTAssertEqual(body["provider"] as? String, "zoom")
        XCTAssertEqual(body["audio_only"] as? Bool, true)
        XCTAssertEqual(body["duration_minutes"] as? Int, 20)
        XCTAssertNil(body["meeting_url"])
        XCTAssertNil(body["send_invite"], "the workspace's invite setting decides")
        let fallback = try object(BookMeetingSheet.meetNowBody(provider: "link", audioOnly: false, minutes: nil))
        XCTAssertEqual(fallback["duration_minutes"] as? Int, 30)
        XCTAssertEqual(fallback["audio_only"] as? Bool, false)
    }

    // MARK: Calls

    private func api(_ handler: @escaping StubURLProtocol.Handler) async -> LeadsAPI {
        let store = InMemoryTokenStore(AuthTokens(accessToken: "access", refreshToken: "refresh"))
        let client = APIClient(baseURL: URL(string: "https://api.test")!, session: StubURLProtocol.session(handler: handler),
                               tokenStore: store, retryPolicy: .none)
        await client.setNamespace("ns-1")
        return LeadsAPI(client: client)
    }

    func testMeetNowBooksAndGetsTheHostsStartLink() async throws {
        let leads = await api { request in
            XCTAssertEqual(request.httpMethod, "POST")
            XCTAssertEqual(request.url?.path, "/api/v2/crm/leads/lead-1/meetings")
            let body = request.jsonBody ?? [:]
            XCTAssertEqual(body["now"] as? Bool, true)
            XCTAssertEqual(body["provider"] as? String, "zoom")
            XCTAssertEqual(body["audio_only"] as? Bool, false)
            return .json(201, """
            {"success":true,"data":{"uuid":"m-new","subject":"Video call with Chloe Park","status":"planned",
            "starts_at":"2026-12-24T11:00:00Z","duration_minutes":20,"meeting_url":"https://zoom.us/j/111?pwd=x",
            "type":"video","type_label":"Video call","provider":"zoom","provider_label":"Zoom","audio_only":false,
            "can_start":true,"notes":[],"host_url":"https://zoom.us/s/111?zak=host"}}
            """)
        }
        let meeting = try await leads.bookMeeting("lead-1", BookMeetingSheet.meetNowBody(provider: "zoom", audioOnly: false, minutes: 20))
        XCTAssertEqual(meeting.hostUrl, "https://zoom.us/s/111?zak=host", "opened at once for the person who booked it")
        XCTAssertEqual(meeting.meetingUrl, "https://zoom.us/j/111?pwd=x")
        XCTAssertTrue(meeting.canStart)
    }

    func testZoomNotConnectedIsSaidInTheServersOwnWords() async {
        let words = "Zoom isn't connected for this workspace. An admin connects it in Workspace settings → Meetings."
        let leads = await api { _ in
            .json(422, #"{"success":false,"error":"\#(words)","code":"MEETING_PROVIDER","details":{"provider":"connect Zoom"}}"#)
        }
        do {
            _ = try await leads.bookMeeting("lead-1", BookMeetingSheet.meetNowBody(provider: "zoom", audioOnly: false, minutes: nil))
            XCTFail("booking should fail")
        } catch {
            let message = error.asAPIError.localizedDescription
            XCTAssertEqual(message, words)
            XCTAssertFalse(message.contains("422"), "never a status code")
        }
    }

    func testStartAsksForAFreshHostLink() async throws {
        let counter = Counter()
        let leads = await api { request in
            counter.increment("calls")
            XCTAssertEqual(request.httpMethod, "GET")
            switch request.url?.path {
            case "/api/v2/crm/meetings/m-zoom-3/start":
                return .json(200, #"{"success":true,"data":{"url":"https://zoom.us/s/987654321?zak=fresh"}}"#)
            case "/api/v2/crm/meetings/m-empty/start":
                return .json(200, #"{"success":true,"data":{"url":""}}"#)
            default:
                return .json(409, #"{"success":false,"error":"There's nothing to start for this meeting.","code":"MEETING_NO_START"}"#)
            }
        }
        let url = try await leads.startMeeting("m-zoom-3")
        XCTAssertEqual(url.absoluteString, "https://zoom.us/s/987654321?zak=fresh")

        do {
            _ = try await leads.startMeeting("m-empty")
            XCTFail("an empty link can't be opened")
        } catch {
            XCTAssertEqual(error.asAPIError.localizedDescription,
                           "There is no link to start this meeting yet. Try again in a moment.")
        }
        do {
            _ = try await leads.startMeeting("m-phone")
            XCTFail("a phone call has nothing to start")
        } catch {
            XCTAssertEqual(error.asAPIError.localizedDescription, "There's nothing to start for this meeting.")
        }
        XCTAssertEqual(counter.value("calls"), 3)
    }

    func testListMeetingsAsksForTodaysOwnMeetings() async throws {
        let leads = await api { request in
            XCTAssertEqual(request.url?.path, "/api/v2/crm/meetings")
            let query = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
            XCTAssertEqual(query.first { $0.name == "when" }?.value, "today")
            XCTAssertEqual(query.first { $0.name == "whose" }?.value, "me")
            XCTAssertEqual(query.first { $0.name == "limit" }?.value, "20")
            return .init(status: 200, body: try Fixture.data("meetings_list"))
        }
        let list = try await leads.listMeetings(when: .today)
        XCTAssertEqual(list.count, 3)
        XCTAssertEqual(list.first?.leadName, "Chloe Park")
    }

    func testNotesAreSavedAndTheTranscriptReadOnDemand() async throws {
        let leads = await api { request in
            switch (request.httpMethod, request.url?.path) {
            case ("PUT", "/api/v2/crm/meetings/m-link-2/notes"):
                let body = request.jsonBody ?? [:]
                XCTAssertEqual(body["source"] as? String, "person")
                XCTAssertEqual(body["summary"] as? String, "Agreed a trial")
                XCTAssertEqual(body["next_step"] as? String, "Book the trial")
                XCTAssertEqual(body["held"] as? Bool, true)
                XCTAssertNil(body["transcript"])
                return .json(200, """
                {"success":true,"data":{"uuid":"m-link-2","subject":"Video call with Sam Lee","status":"completed",
                "outcome":"held","provider":"link","provider_label":"Meeting link","can_start":false,
                "notes":[{"uuid":"note-9","source":"person","source_label":"Meeting notes","summary":"Agreed a trial",
                "next_step":"Book the trial","has_transcript":false,"author_name":"Ravi Rep"}]}}
                """)
            case ("GET", "/api/v2/crm/meetings/m-zoom-1/notes/note-1"):
                return .json(200, """
                {"success":true,"data":{"uuid":"note-1","source":"snazzy","source_label":"Snazzy Pro",
                "summary":"Wants 2 servers in March","has_transcript":true,"transcript":"Ravi: Hello Chloe…"}}
                """)
            default:
                XCTFail("unexpected \(request.httpMethod ?? "") \(request.url?.path ?? "")")
                return .json(404, #"{"error":"Not Found"}"#)
            }
        }
        let meeting = try await leads.saveNotes("m-link-2", LeadMeetingNotesBody(summary: "Agreed a trial",
                                                                                  nextStep: "Book the trial", held: true))
        XCTAssertEqual(meeting.status, "completed")
        XCTAssertEqual(meeting.notes.first?.nextStep, "Book the trial")
        XCTAssertFalse(meeting.notes.first?.hasTranscript ?? true)

        let note = try await leads.meetingNote("m-zoom-1", noteUuid: "note-1")
        XCTAssertEqual(note.transcript, "Ravi: Hello Chloe…")
        XCTAssertTrue(note.hasTranscript)
    }

    // MARK: Connected apps

    func testConnectingSnazzyProGetsACodeListsAndDisconnects() async throws {
        let leads = await api { request in
            switch (request.httpMethod, request.url?.path) {
            case ("POST", "/api/v2/me/app-links"):
                XCTAssertEqual(request.jsonBody?["app"] as? String, "snazzy")
                return .json(201, """
                {"success":true,"data":{"code":"K7QM-4XPA","expires_at":"2026-12-24T12:10:00Z","expires_in":600,
                "app":"snazzy","app_label":"Snazzy Pro",
                "link":"snazzypro://connect?server=https%3A%2F%2Fapi.test&code=K7QM-4XPA"}}
                """)
            case ("GET", "/api/v2/me/app-links"):
                return .json(200, """
                {"success":true,"data":[{"uuid":"link-1","app":"snazzy","app_label":"Snazzy Pro",
                "name":"Snazzy Pro on Ravi's MacBook","last_used_at":"2026-12-24T12:05:00Z",
                "created_at":"2026-12-20T09:00:00Z","expires_at":"2027-12-20T09:00:00Z"},
                {"uuid":"link-2","app":"snazzy","created_at":"2026-12-24T12:01:00Z"}]}
                """)
            case ("DELETE", "/api/v2/me/app-links/link-1"):
                return .json(200, #"{"success":true,"data":{"disconnected":true}}"#)
            default:
                return .json(404, #"{"success":false,"error":"That app isn't connected"}"#)
            }
        }
        let code = try await leads.createAppLink()
        XCTAssertEqual(code.code, "K7QM-4XPA")
        XCTAssertEqual(code.appLabel, "Snazzy Pro")
        XCTAssertEqual(code.link?.scheme, "snazzypro")
        XCTAssertNotNil(code.expiresAt)

        let apps = try await leads.appLinks()
        XCTAssertEqual(apps.map(\.uuid), ["link-1", "link-2"])
        XCTAssertEqual(apps[0].name, "Snazzy Pro on Ravi's MacBook")
        XCTAssertNotNil(apps[0].lastUsedAt)
        XCTAssertEqual(apps[1].name, "Snazzy Pro", "a name when the server sends none")
        XCTAssertNil(apps[1].lastUsedAt)

        try await leads.deleteAppLink("link-1")
        do {
            try await leads.deleteAppLink("gone")
            XCTFail("an unknown app can't be disconnected")
        } catch {
            XCTAssertEqual(error.asAPIError.localizedDescription, "That app isn't connected")
        }
    }

    func testAPersonWhoCantWorkLeadsIsToldWhy() async {
        let words = "Only people who work leads can connect Snazzy Pro. Ask the workspace owner."
        let leads = await api { _ in .json(403, #"{"success":false,"error":"\#(words)","code":"APP_NOT_ALLOWED"}"#) }
        do {
            _ = try await leads.createAppLink()
            XCTFail("refused")
        } catch {
            XCTAssertEqual(error.asAPIError.localizedDescription, words, "the server's words, not the generic role refusal")
        }
    }

    func testTheCodeScreensWords() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(ConnectedAppsView.expiryText(now.addingTimeInterval(600), now: now), "Works for 10 more minutes, once.")
        XCTAssertEqual(ConnectedAppsView.expiryText(now.addingTimeInterval(61), now: now), "Works for 2 more minutes, once.")
        XCTAssertEqual(ConnectedAppsView.expiryText(now.addingTimeInterval(30), now: now), "Works for about a minute more, once.")
        XCTAssertEqual(ConnectedAppsView.expiryText(now.addingTimeInterval(-1), now: now), "This code has run out. Get a new one.")
        XCTAssertEqual(ConnectedAppsView.expiryText(nil, now: now), "Works once, for 10 minutes.")

        let old = ConnectedApp(uuid: "a", app: "snazzy", appLabel: "Snazzy Pro", name: "Snazzy Pro on Mac",
                               lastUsedAt: nil, createdAt: now.addingTimeInterval(-86_400 * 3), expiresAt: nil)
        let fresh = ConnectedApp(uuid: "b", app: "snazzy", appLabel: "Snazzy Pro", name: "Snazzy Pro on MacBook",
                                 lastUsedAt: nil, createdAt: now.addingTimeInterval(5), expiresAt: nil)
        XCTAssertTrue(ConnectedAppsView.usedText(old).hasPrefix("Not used yet · connected "))
        XCTAssertNil(ConnectedAppsView.newlyConnected([old], known: ["a"], since: now))
        XCTAssertEqual(ConnectedAppsView.newlyConnected([old, fresh], known: ["a"], since: now)?.uuid, "b", "a new app")
        XCTAssertEqual(ConnectedAppsView.newlyConnected([fresh], known: ["b"], since: now)?.uuid, "b",
                       "the same computer connected again")
    }
}
