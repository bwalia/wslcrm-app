import Foundation

/// The lead calls behind the Siri commands. The same server routes and permissions as the Leads screens; no AI.
/// Siri can start the app in the background, where no workspace has been opened yet, so every call names it.
struct SiriLeads: Sendable {
    let client: APIClient
    let workspaceUuid: String

    /// The part of `GET /api/v2/crm/leads/today` that is read out (OpsAPI lib/crm/lead-desk.lua).
    struct Today: Decodable, Sendable {
        struct Row: Decodable, Sendable {
            struct Step: Decodable, Sendable { let key: String? }
            let name: String?
            let now: Step?
        }

        let todo: [Row]
        /// The server stopped at its limit, so there may be more.
        let more: Bool

        enum CodingKeys: String, CodingKey { case todo, more }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            todo = c.decodeLossyArray(Row.self, forKey: .todo)
            more = c.decodeFlexibleBool(forKey: .more) ?? false
        }
    }

    // MARK: Reads

    func today() async throws -> Today {
        do {
            let envelope: Envelope.Standard<Today> = try await client.send(read("\(LeadsAPI.base)/today"))
            return envelope.data
        } catch {
            throw Self.problem(error)
        }
    }

    /// Leads whose name or company has every word said. The server looks for the whole text inside one field, so
    /// "Norris Hills" (a first and a last name) finds nothing there: each word is then asked for on its own.
    func find(_ spoken: String) async throws -> [LeadCard] {
        let words = Self.words(spoken)
        guard !words.isEmpty else { throw SiriProblem.empty }
        let whole = try await search(spoken).filter { Self.matches($0, words) }
        if !whole.isEmpty { return Self.best(whole, words) }
        guard words.count > 1 else { return [] }
        // The longest word is the rarest, so it leaves the fewest to look through. Asked for as it was said: the
        // server tells "José" from "jose".
        for word in Self.split(spoken).sorted(by: { $0.count > $1.count }).prefix(2) {
            let found = try await search(word).filter { Self.matches($0, words) }
            if !found.isEmpty { return Self.best(found, words) }
        }
        return []
    }

    private func search(_ text: String) async throws -> [LeadCard] {
        var q = QueryBuilder()
        q.add("search", text.trimmingCharacters(in: .whitespacesAndNewlines))
        q.add("per_page", 50)
        do {
            let envelope: Envelope.Standard<LossyArray<LeadCard>> = try await client.send(read(LeadsAPI.base, q.items))
            return envelope.data.elements
        } catch {
            throw Self.problem(error)
        }
    }

    // MARK: Writes

    func remindToCall(_ lead: LeadCard, at date: Date) async throws {
        let body = LeadStepBody(type: LeadStepType.call.rawValue, dueAt: date, note: nil)
        try await save(.post("\(LeadsAPI.base)/\(lead.uuid)/steps", json: body), for: lead)
    }

    func addNote(_ text: String, to lead: LeadCard) async throws {
        let body = NewRecordNote(subjectType: .lead, subjectUUID: lead.uuid, body: text, kind: .note, tag: nil,
                                 assigneeUUID: nil, dueDate: nil)
        try await save(.post(RecordNotesAPI.base, json: body), for: lead)
    }

    private func save(_ endpoint: Endpoint, for lead: LeadCard) async throws {
        var endpoint = endpoint
        endpoint.namespaceOverride = workspaceUuid
        // Siri gives up on a command that takes too long.
        endpoint.timeout = 15
        do {
            try await client.sendDiscardingBody(endpoint)
        } catch {
            throw Self.problem(error, saving: lead.name)
        }
    }

    private func read(_ path: String, _ query: [URLQueryItem] = []) -> Endpoint {
        var endpoint = Endpoint.get(path, query: query)
        endpoint.namespaceOverride = workspaceUuid
        endpoint.timeout = 8
        return endpoint
    }

    // MARK: Rules

    static func words(_ text: String) -> [String] {
        split(text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_GB")))
    }

    private static func split(_ text: String) -> [String] {
        text.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
    }

    static func matches(_ lead: LeadCard, _ spoken: [String]) -> Bool {
        let own = words([lead.name, lead.companyName ?? ""].joined(separator: " "))
        return spoken.allSatisfy { word in own.contains { $0.hasPrefix(word) } }
    }

    /// Someone called exactly that ahead of longer names that start the same ("Ann" before "Annabel").
    static func best(_ leads: [LeadCard], _ spoken: [String]) -> [LeadCard] {
        let exact = leads.filter { lead in
            let own = words([lead.name, lead.companyName ?? ""].joined(separator: " "))
            return spoken.allSatisfy(own.contains)
        }
        return exact.isEmpty ? leads : exact
    }

    /// A refusal or failure as something Siri can say. `saving` is the lead's name when it was a save.
    static func problem(_ error: Error, saving name: String? = nil) -> SiriProblem {
        if let already = error as? SiriProblem { return already }
        guard let api = error as? APIError else { return .failed("Something went wrong. Try again.") }
        if let name {
            switch api {
            case .offline(let e) where e.code == .timedOut || e.code == .networkConnectionLost: return .maybeSaved(name)
            case .transport, .server, .cancelled: return .maybeSaved(name)
            default: break
            }
        }
        switch api {
        case .unauthorized: return .signedOut
        case .missingNamespace: return .noWorkspace
        case .notFound where name == nil: return .failed("Leads aren't available in this workspace.")
        default: return .failed(api.errorDescription ?? "Something went wrong. Try again.")
        }
    }
}

/// The sentences Siri says. Kept apart from the commands so they can be tested.
enum SiriWords {
    static func waiting(_ today: SiriLeads.Today) -> String {
        let answers = today.todo.filter { $0.now?.key == "answer" }
        let others = today.todo.count - answers.count
        let atLeast = today.more ? "at least " : ""
        var parts: [String] = []
        if answers.isEmpty {
            parts.append("Nobody is waiting for an answer.")
        } else {
            let names = answers.prefix(3).map { $0.name?.trimmedOrNil ?? "Someone" }
            let verb = answers.count == 1 ? "lead is" : "leads are"
            let intro = "\(atLeast)\(answers.count) \(verb) waiting for an answer".capitalizedFirst
            parts.append(answers.count <= 3 ? "\(intro): \(list(names))." : "\(intro). The first three are \(list(names)).")
        }
        if others > 0 {
            let (verb, noun) = others == 1 ? ("is", "thing") : ("are", "things")
            parts.append("There \(verb) \(atLeast)\(others) other \(noun) to do on your leads.")
        }
        return parts.joined(separator: " ")
    }

    static func list(_ names: [String]) -> String {
        guard let last = names.last, names.count > 1 else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " and " + last
    }

    /// "Norris Hills from Acme", so two people with one name can be told apart by ear.
    static func who(_ lead: LeadCard) -> String {
        guard let company = lead.companyName?.trimmedOrNil, company != lead.name else { return lead.name }
        return "\(lead.name) from \(company)"
    }

    /// Different words for each lead, so the choice made is the lead meant.
    static func choices(_ leads: [LeadCard]) -> [String] {
        var seen: [String: Int] = [:]
        return leads.map { lead in
            let label = who(lead)
            let count = (seen[label] ?? 0) + 1
            seen[label] = count
            return count == 1 ? label : "\(label), number \(count)"
        }
    }

    /// "tomorrow at 11:00", "Friday 1 January at 14:00": the day is always said, so a wrong one is heard.
    static func when(_ date: Date, now: Date = Date(), calendar: Calendar = .current, locale: Locale = .current) -> String {
        let time = DateFormatter()
        time.calendar = calendar
        time.timeZone = calendar.timeZone
        time.locale = locale
        time.dateStyle = .none
        time.timeStyle = .short
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: date)).day ?? 0
        let day: String
        switch days {
        case 0: day = "today"
        case 1: day = "tomorrow"
        default:
            let words = DateFormatter()
            words.calendar = calendar
            words.timeZone = calendar.timeZone
            words.locale = locale
            words.setLocalizedDateFormatFromTemplate(days < 300 ? "EEEEdMMMM" : "EEEEdMMMMyyyy")
            day = words.string(from: date)
        }
        return "\(day) at \(time.string(from: date))"
    }
}
