import Foundation

// The assistant's conversation shape, the same one the website draws (OpsAPI docs/ai-actions/conversation.md and
// $defs.conversation in docs/ai-actions/v1.schema.json): what a reply opened or offers, what it created or changed,
// and the steps waiting for the person's OK. The server has already resolved every action against the catalogue and
// the person's access; the app checks it again (a safe dashboard path, a page in this person's menu) and ignores what
// it doesn't know. Every place opens as a native screen, never a web page.

// MARK: - Actions

/// A resolved AI action, version 1: open a page or record (`navigate`), open a form filled in (`prefill`, opened here
/// as its page), or offer 2–4 choices.
struct AIAction: Decodable, Hashable, Sendable {
    enum Kind: String, Sendable { case navigate, prefill, choices }

    struct Choice: Decodable, Hashable, Sendable {
        let label: String
        let action: AIAction

        enum CodingKeys: String, CodingKey { case label, action }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            let label = try c.decode(String.self, forKey: .label)
            let action = try c.decode(AIAction.self, forKey: .action)
            guard AIAction.isLabel(label, max: 120), action.kind != .choices else { throw AIAction.Invalid() }
            self.label = label
            self.action = action
        }
    }

    struct Invalid: Error {}

    static let version = 1

    let kind: Kind
    /// What the button says (a page title, or the record's name).
    let label: String
    let subtitle: String?
    /// The dashboard path it stands for (`/dashboard/leads/<uuid>`): the app finds its native screen from it.
    let web: String
    /// The menu page it lands on (`crm_leads`): offered only when this person's menu has it.
    let page: String
    /// A choice's question, and its options.
    let prompt: String?
    let choices: [Choice]

    enum CodingKeys: String, CodingKey { case v, type, label, subtitle, web, app, target, prompt, options, form, values }
    private enum AppKeys: String, CodingKey { case page }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard (try? c.decode(Int.self, forKey: .v)) == Self.version,
              let kind = (try? c.decode(String.self, forKey: .type)).flatMap(Kind.init(rawValue:)) else { throw Invalid() }
        self.kind = kind
        if kind == .choices {
            // One option the app can't read makes the whole choice unreadable, as on the website.
            let options = try c.decode([Choice].self, forKey: .options)
            let prompt = try c.decodeIfPresent(String.self, forKey: .prompt)
            guard (2...4).contains(options.count), (prompt?.count ?? 0) <= 200 else { throw Invalid() }
            self.prompt = prompt
            choices = options
            label = prompt ?? ""
            subtitle = nil
            web = ""
            page = ""
            return
        }
        let label = try c.decode(String.self, forKey: .label)
        let web = try c.decode(String.self, forKey: .web)
        let page = try c.nestedContainer(keyedBy: AppKeys.self, forKey: .app).decode(String.self, forKey: .page)
        let subtitle = try c.decodeIfPresent(String.self, forKey: .subtitle)
        guard Self.isLabel(label, max: 200), Self.isSafeWebPath(web), Self.isPageKey(page),
              (subtitle?.count ?? 0) <= 300 else { throw Invalid() }
        switch kind {
        case .navigate: guard c.contains(.target) else { throw Invalid() }
        case .prefill: guard c.contains(.form), c.contains(.values) else { throw Invalid() }
        case .choices: break
        }
        self.label = label
        self.web = web
        self.page = page
        self.subtitle = subtitle?.trimmedOrNil
        prompt = nil
        choices = []
    }

    static func isLabel(_ text: String, max: Int) -> Bool { !text.isEmpty && text.count <= max }

    static func isPageKey(_ key: String) -> Bool {
        key.range(of: #"^[A-Za-z0-9_:-]{1,100}$"#, options: .regularExpression) != nil
    }

    /// A path on the dashboard, never a site: the schema's `webPath` (and the website's `isSafeWebPath`).
    static func isSafeWebPath(_ path: String) -> Bool {
        guard path.count <= 500 else { return false }
        return path.range(of: safeWebPath, options: .regularExpression) != nil
    }

    private static let safeWebPath = #"^(?!.*//)(?!.*%(?:2[fF]|5[cC]))(?![^?#]*/\.\.?(?:[/?#]|$))/dashboard(?:/[^/\\\s\x00-\x1f\x7f][^\\\s\x00-\x1f\x7f]*|\?[^\\\s\x00-\x1f\x7f]*)?$"#
}

/// Something a reply created or changed: the record, to open.
struct AIDoneItem: Decodable, Hashable, Sendable {
    enum Verb: String, Sendable { case created, changed }

    let verb: Verb
    let action: AIAction

    private enum CodingKeys: String, CodingKey { case done }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard let verb = (try? c.decode(String.self, forKey: .done)).flatMap(Verb.init(rawValue:)) else {
            throw AIAction.Invalid()
        }
        let action = try AIAction(from: decoder)
        guard action.kind == .navigate else { throw AIAction.Invalid() }
        self.verb = verb
        self.action = action
    }

    var tag: String { verb == .created ? "Created" : "Changed" }
}

// MARK: - The card waiting for an OK

/// What the assistant wants to do, waiting for the person: one step, or several that one OK runs in order (stopping
/// at the first that fails). A delete, void, refund or cancel is `danger` (a red button); so is anything the app
/// can't read, to be safe.
struct ChatAgentPending: Decodable, Hashable, Sendable {
    struct Step: Decodable, Hashable, Sendable {
        let summary: String
        let danger: Bool

        private enum CodingKeys: String, CodingKey { case summary, kind }

        init(summary: String, danger: Bool) {
            self.summary = summary
            self.danger = danger
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            guard let summary = c.decodeFlexibleString(forKey: .summary)?.trimmedOrNil else { throw AIAction.Invalid() }
            self.summary = summary
            danger = c.decodeFlexibleString(forKey: .kind) != "action"
        }
    }

    let summary: String
    let danger: Bool
    /// Only when there are several.
    let steps: [Step]

    private enum CodingKeys: String, CodingKey { case summary, kind, steps }

    init(summary: String, danger: Bool = true, steps: [Step] = []) {
        self.summary = summary
        self.danger = danger
        self.steps = steps.count > 1 ? steps : []
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard let summary = c.decodeFlexibleString(forKey: .summary)?.trimmedOrNil else { throw AIAction.Invalid() }
        self.init(summary: summary, danger: c.decodeFlexibleString(forKey: .kind) != "action",
                  steps: c.decodeLossyArray(Step.self, forKey: .steps))
    }

    /// What the OK button says.
    var confirmTitle: String {
        if steps.count > 1 { return "Yes, do all \(steps.count)" }
        return danger ? "Yes, delete it" : "Yes, do it"
    }
}

// MARK: - Where it opens

enum ChatAgentRouting {
    /// The native screen an action or a done item opens, or nil when this person's menu doesn't have its page (it is
    /// then not offered at all). A choice has no screen of its own: each option is routed.
    static func target(for action: AIAction, menu: AppMenu) -> ChatLinkTarget? {
        guard action.kind != .choices, let item = item(action.page, in: menu) else { return nil }
        if let task = ChatLinks.taskUuid(in: action.web) { return .task(task) }
        let found = RecordSearchTarget.resolve(action.web, menu: menu)
        switch found {
        case .page?, nil: break
        case let record?: return .record(record, title: action.label)
        }
        // A page: the menu entry the server named (`app.page`), else the one its path falls under.
        if let destination = MenuDestination.of(item) { return .menu(destination, title: action.label) }
        if case .page(let destination)? = found { return .menu(destination, title: action.label) }
        return nil
    }

    static func item(_ key: String, in menu: AppMenu) -> AppMenu.Item? {
        (menu.sections.flatMap(\.items) + menu.secondary).first { $0.key == key }
    }
}
