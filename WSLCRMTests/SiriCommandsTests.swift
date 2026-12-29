import XCTest
@testable import WSLCRM

/// The Siri lead commands. Payloads are shaped as `lapis/lib/crm/lead-desk.lua` (today), `lapis/routes/crm-leads.lua`
/// (list, steps) and `lapis/routes/record-notes.lua` return them.
final class SiriCommandsTests: XCTestCase {
    private let tokens = AuthTokens(accessToken: "a", refreshToken: "r")

    private func leads(_ handler: @escaping StubURLProtocol.Handler) -> SiriLeads {
        let client = APIClient(baseURL: URL(string: "https://api.test")!, session: StubURLProtocol.session(handler: handler),
                               tokenStore: InMemoryTokenStore(tokens), retryPolicy: .none)
        return SiriLeads(client: client, workspaceUuid: "ws-1")
    }

    private static func query(_ request: URLRequest, _ name: String) -> String? {
        URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == name }?.value
    }

    private func today(_ json: String) throws -> SiriLeads.Today {
        try JSONDecoder.opsAPI().decode(SiriLeads.Today.self, from: Data(json.utf8))
    }

    private func card(_ first: String, _ last: String, company: String? = nil, stage: String = "new") throws -> LeadCard {
        var json: [String: Any] = ["uuid": UUID().uuidString, "first_name": first, "last_name": last, "status": stage]
        json["company_name"] = company
        return try JSONDecoder.opsAPI().decode(LeadCard.self, from: JSONSerialization.data(withJSONObject: json))
    }

    private func problem(_ work: () async throws -> Void) async -> SiriProblem? {
        do { try await work(); return nil } catch { return error as? SiriProblem }
    }

    // MARK: Who may ask

    func testAccessRules() {
        func refusal(_ access: SiriAccess, locked: Bool = false, signedIn: Bool = true, workspace: Bool = true) -> SiriProblem? {
            access.refusal(isLocked: locked, isSignedIn: signedIn, hasWorkspace: workspace)
        }
        XCTAssertNil(refusal(.unlocked))
        XCTAssertEqual(refusal(.unlocked, locked: true), .locked)
        XCTAssertNil(refusal(.always, locked: true))
        XCTAssertEqual(refusal(.off), .turnedOff)
        XCTAssertEqual(refusal(.always, signedIn: false), .signedOut)
        XCTAssertEqual(refusal(.always, workspace: false), .noWorkspace)
        // Locked is said first: a stranger isn't told whether anyone is signed in.
        XCTAssertEqual(refusal(.unlocked, locked: true, signedIn: false), .locked)
    }

    func testAccessStartsAsUnlockedOnly() throws {
        let name = "siri-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        XCTAssertEqual(SiriAccess.saved(in: defaults), .unlocked)
        defaults.set("always", forKey: SiriAccess.key)
        XCTAssertEqual(SiriAccess.saved(in: defaults), .always)
        defaults.set("something new", forKey: SiriAccess.key)
        XCTAssertEqual(SiriAccess.saved(in: defaults), .unlocked)
    }

    // MARK: Who's waiting

    func testTodayNamesTheWorkspaceWithoutOneOpen() async throws {
        let siri = leads { request in
            XCTAssertEqual(request.url?.path, "/api/v2/crm/leads/today")
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Namespace-Id"), "ws-1")
            return .json(200, #"""
            {"success":true,"data":{"todo":[
              {"uuid":"l-1","name":"Norris Hills","now":{"key":"answer","group":"todo","title":"Answer Norris","late":true}},
              {"uuid":"l-2","name":"Omar Aziz","now":{"key":"first_contact","group":"todo","title":"Email Omar","late":false}}],
              "waiting":[],"won":{},"counts":{"todo":2},"more":false}}
            """#)
        }
        let words = SiriWords.waiting(try await siri.today())
        XCTAssertEqual(words, "1 lead is waiting for an answer: Norris Hills. There is 1 other thing to do on your leads.")
    }

    func testWaitingWords() throws {
        func row(_ name: String, _ key: String = "answer") -> String { #"{"name":"\#(name)","now":{"key":"\#(key)"}}"# }
        XCTAssertEqual(SiriWords.waiting(try today(#"{"todo":{},"more":false}"#)), "Nobody is waiting for an answer.")
        XCTAssertEqual(SiriWords.waiting(try today("{\"todo\":[\(row("Ann")),\(row("Bo"))]}")),
                       "2 leads are waiting for an answer: Ann and Bo.")
        let five = ["Ann", "Bo", "Cy", "Di", "Ed"].map { row($0) }.joined(separator: ",")
        XCTAssertEqual(SiriWords.waiting(try today("{\"todo\":[\(five),\(row("F", "order")),\(row("G", "order"))],\"more\":true}")),
                       "At least 5 leads are waiting for an answer. The first three are Ann, Bo and Cy. "
                        + "There are at least 2 other things to do on your leads.")
    }

    // MARK: Finding the lead

    /// The server looks inside one field at a time, so a first and last name together find nothing there.
    func testFindsAFullNameTheServerCannot() async throws {
        let siri = leads { request in
            Self.query(request, "search") == "Norris"
                ? .json(200, #"""
                {"success":true,"data":[{"uuid":"l-1","first_name":"Norris","last_name":"Hills","status":"new"},
                  {"uuid":"l-2","first_name":"Norris","last_name":"Green","status":"new"}],"meta":{"total":2}}
                """#)
                : .json(200, #"{"success":true,"data":[],"meta":{"total":0}}"#)
        }
        let found = try await siri.find("Norris Hills")
        XCTAssertEqual(found.map(\.uuid), ["l-1"])
        let nobody = try await siri.find("Doris")
        XCTAssertTrue(nobody.isEmpty)
    }

    /// The server tells "José" from "jose", so each word is asked for with its accents.
    func testAccentsReachTheServer() async throws {
        let siri = leads { request in
            Self.query(request, "search") == "José"
                ? .json(200, #"{"success":true,"data":[{"uuid":"l-3","first_name":"José","last_name":"Paz","status":"new"}]}"#)
                : .json(200, #"{"success":true,"data":[]}"#)
        }
        let found = try await siri.find("José Paz")
        XCTAssertEqual(found.map(\.uuid), ["l-3"])
    }

    func testMatchingAndExactNames() throws {
        let ann = try card("Ann", "Lee"), annabel = try card("Annabel", "Lee"), jose = try card("José", "Díaz", company: "Acme Ltd")
        XCTAssertTrue(SiriLeads.matches(annabel, ["ann"]))
        XCTAssertEqual(SiriLeads.best([annabel, ann], ["ann"]), [ann])
        XCTAssertTrue(SiriLeads.matches(jose, SiriLeads.words("jose acme")))
        // Found by email or phone only: not the person who was named.
        XCTAssertFalse(SiriLeads.matches(ann, ["doris"]))
    }

    func testChoicesAreAlwaysDifferent() throws {
        let same = [try card("Sam", "Fox"), try card("Sam", "Fox"), try card("Sam", "Fox", company: "Acme")]
        XCTAssertEqual(SiriWords.choices(same), ["Sam Fox", "Sam Fox, number 2", "Sam Fox from Acme"])
    }

    // MARK: Saving

    func testReminderAndNoteBodies() async throws {
        let lead = try card("Norris", "Hills")
        let siri = leads { request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Namespace-Id"), "ws-1")
            let body = try XCTUnwrap(request.jsonBody)
            if request.url?.path == "/api/v2/record-notes" {
                XCTAssertEqual(body["subject_type"] as? String, "lead")
                XCTAssertEqual(body["subject_uuid"] as? String, lead.uuid)
                XCTAssertEqual(body["body"] as? String, "Wants a quote")
                XCTAssertEqual(body["kind"] as? String, "note")
            } else {
                XCTAssertEqual(request.url?.path, "/api/v2/crm/leads/\(lead.uuid)/steps")
                XCTAssertEqual(body["type"] as? String, "call")
                XCTAssertTrue((body["due_at"] as? String)?.hasPrefix("2026-12-30T11:00:00") == true)
            }
            return .json(201, #"{"success":true,"data":{}}"#)
        }
        try await siri.remindToCall(lead, at: Date(timeIntervalSince1970: 1_798_628_400))
        try await siri.addNote("Wants a quote", to: lead)
    }

    /// A save that lost its answer may have arrived: Siri must not say it failed, or it's saved twice.
    func testALostAnswerIsNotCalledAFailure() async throws {
        let lead = try card("Norris", "Hills")
        let lost = leads { _ in throw URLError(.timedOut) }
        let lostProblem = await problem { try await lost.addNote("x", to: lead) }
        XCTAssertEqual(lostProblem, .maybeSaved("Norris Hills"))
        let offline = leads { _ in throw URLError(.notConnectedToInternet) }
        let offlineProblem = await problem { try await offline.addNote("x", to: lead) }
        XCTAssertEqual(offlineProblem, .failed("You're offline. Check your connection and try again."))
    }

    func testRefusalsArePlainWords() async throws {
        let lead = try card("Norris", "Hills")
        let refused = leads { _ in .json(403, #"{"error":"Permission denied","required":{"module":"crm_leads","action":"update"}}"#) }
        let refusedProblem = await problem { try await refused.remindToCall(lead, at: Date()) }
        XCTAssertEqual(refusedProblem, .failed(APIError.roleRefusal))
        let missing = leads { _ in .json(404, #"{"error":"Not Found"}"#) }
        let missingProblem = await problem { _ = try await missing.today() }
        XCTAssertEqual(missingProblem, .failed("Leads aren't available in this workspace."))
    }

    // MARK: Saying when

    func testWhenAlwaysSaysTheDay() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Europe/London"))
        let locale = Locale(identifier: "en_GB")
        func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int) throws -> Date {
            try XCTUnwrap(calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h)))
        }
        let now = try at(2026, 12, 29, 17)
        XCTAssertEqual(SiriWords.when(try at(2026, 12, 29, 18), now: now, calendar: calendar, locale: locale), "today at 18:00")
        XCTAssertEqual(SiriWords.when(try at(2026, 12, 30, 11), now: now, calendar: calendar, locale: locale), "tomorrow at 11:00")
        let friday = SiriWords.when(try at(2027, 1, 1, 14), now: now, calendar: calendar, locale: locale)
        XCTAssertTrue(friday.contains("Friday") && friday.contains("1 January") && friday.hasSuffix("at 14:00"), friday)
    }
}
