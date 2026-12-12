import SwiftUI

// Smart Inbox phase 3 on screen: every next step (Home's "Your next steps" and its own screen) and the morning
// briefing (Home's card, its own screen, and each person's briefing settings). Code decides what's on the list; a
// tap is kept by the server as feedback. Nothing here sends an email.

// MARK: - Loading and the one-tap actions

/// The person's next steps and briefing, for Home and the steps screen. Every part is optional: an older server,
/// or a part the person can't see, just leaves it out.
@MainActor
@Observable
final class SmartInboxDayModel {
    /// The one-tap actions on a step.
    enum Act: Hashable, Sendable {
        case done, tomorrow, notRelevant, called

        var title: String {
            switch self {
            case .done: "Done"
            case .tomorrow: "Tomorrow"
            case .notRelevant: "Not relevant"
            case .called: "Call"
            }
        }

        var systemImage: String {
            switch self {
            case .done: "checkmark.circle"
            case .tomorrow: "sunrise"
            case .notRelevant: "hand.thumbsdown"
            case .called: "phone"
            }
        }
    }

    private(set) var steps: SmartInboxMySteps?
    private(set) var briefing: SmartInboxBriefingAnswer?
    private(set) var hasLoaded = false
    private(set) var loadError: APIError?
    private(set) var busy: String?
    var feedback: Feedback = .none
    /// Done here: off the list at once (the server agrees on the next load).
    private var gone: Set<String> = []

    var rows: [SmartInboxMySteps.Row] { (steps?.rows ?? []).filter { !gone.contains($0.id) } }
    var meetings: [SmartInboxMySteps.Leads.Meeting] { steps?.leads?.meetings ?? [] }

    func load(services: Services, briefing wanted: Bool) async {
        let day = services.dayAPI()
        feedback = .none
        async let fresh = day.steps()
        async let answer = Self.briefing(day, wanted)
        do {
            steps = try await fresh
            gone = []
            loadError = nil
        } catch {
            let apiError = error.asAPIError
            if case .cancelled = apiError {} else { loadError = apiError }
        }
        briefing = await answer
        hasLoaded = true
    }

    private static func briefing(_ day: SmartInboxDayAPI, _ wanted: Bool) async -> SmartInboxBriefingAnswer? {
        guard wanted else { return nil }
        return try? await day.briefing(preview: true)
    }

    /// The actions a row offers. A conversation waiting on you is done or snoozed in the Inbox (`inbox` update); a
    /// follow-up only offers what the server lists for it; a lead's step is changed on the lead; a bill is recorded
    /// on its conversation.
    static func acts(for row: SmartInboxMySteps.Row, canUpdateInbox: Bool) -> [Act] {
        switch row {
        case .lead(let lead):
            return lead.phone?.trimmedOrNil == nil ? [] : [.called]
        case .step(let step):
            switch step.kind {
            case "waiting": return canUpdateInbox ? [.done, .tomorrow] : []
            case "bill": return []
            default:
                var out: [Act] = []
                if step.allows(.done) { out.append(.done) }
                if step.allows(.snooze) { out.append(.tomorrow) }
                if step.allows(.called), step.contact?.phone?.trimmedOrNil != nil { out.append(.called) }
                if step.allows(.notRelevant) { out.append(.notRelevant) }
                return out
            }
        }
    }

    /// What the person hears after an action.
    static func message(_ act: Act, waiting: Bool) -> String? {
        switch act {
        case .done: waiting ? "Marked as done." : "Done. It’s off the list for everyone."
        case .tomorrow: "It comes back tomorrow morning."
        case .notRelevant: "Taken off the list. It won’t come back."
        case .called: nil
        }
    }

    func act(_ act: Act, on row: SmartInboxMySteps.Row, services: Services) async {
        busy = row.id
        defer { busy = nil }
        let day = services.dayAPI()
        do {
            switch row {
            case .lead(let lead):
                // Only "called" is offered: a lead's next step is changed on the lead itself.
                try? await day.feedback(lead.key, .called)
                return
            case .step(let step):
                if step.kind == "waiting", let uuid = step.conversationUuid {
                    // The conversation itself is done or snoozed; the feedback only helps the list learn.
                    switch act {
                    case .done: _ = try await services.inboxAPI().done(uuid)
                    case .tomorrow: _ = try await services.inboxAPI().snooze(uuid, preset: .tomorrow)
                    case .notRelevant, .called: break
                    }
                    try? await day.feedback(step.key, Self.feedbackAction(act), preset: act == .tomorrow ? .tomorrow : nil)
                } else {
                    try await day.feedback(step.key, Self.feedbackAction(act), preset: act == .tomorrow ? .tomorrow : nil)
                }
                if act != .called { gone.insert(row.id) }
                if let text = Self.message(act, waiting: step.kind == "waiting") { feedback = .done(text) }
            }
        } catch {
            feedback = .failed(error.asAPIError)
        }
    }

    static func feedbackAction(_ act: Act) -> SmartInboxStepAction {
        switch act {
        case .done: .done
        case .tomorrow: .snooze
        case .notRelevant: .notRelevant
        case .called: .called
        }
    }
}

extension SmartInboxMySteps.Row {
    /// Late: a reply or a lead step past its time.
    var isLate: Bool {
        switch self {
        case .step(let s): s.kind == "waiting" && s.overdue
        case .lead(let l): l.overdue
        }
    }

    /// Which heading it sits under on the steps screen.
    var group: String {
        if isLate { return "Late" }
        switch self {
        case .lead: return "Lead steps"
        case .step(let s):
            switch s.kind {
            case "waiting": return "Waiting on you"
            case "bill": return "Bills"
            default: return "Follow-ups"
            }
        }
    }

    static let groupOrder = ["Late", "Waiting on you", "Lead steps", "Follow-ups", "Bills"]

    /// It has a screen to open (`SmartInboxStepLink`): a conversation, a lead, a quote or an order.
    var opensSomething: Bool {
        switch self {
        case .lead: return true
        case .step(let s):
            if s.conversationUuid != nil { return true }
            guard s.link?.uuid?.trimmedOrNil != nil else { return false }
            return ["lead", "quote", "order"].contains(s.link?.type ?? "")
        }
    }

    var phone: String? {
        switch self {
        case .step(let s): s.contact?.phone?.trimmedOrNil
        case .lead(let l): l.phone?.trimmedOrNil
        }
    }

    var email: String? {
        switch self {
        case .step(let s): s.kind == "waiting" || s.kind == "bill" ? nil : s.contact?.email?.trimmedOrNil
        case .lead: nil
        }
    }
}

// MARK: - One step

/// A step's words: what to do, why, and when.
struct SmartInboxStepLabel: View {
    let row: SmartInboxMySteps.Row
    var me: String?

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(urgent ? Tone.danger.textColor : Color.accentColor)
                .frame(width: 24)
                .padding(.top, 2)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(headline).font(.wsSubheadline.weight(.semibold)).foregroundStyle(Color(.label))
                    .multilineTextAlignment(.leading)
                if let suggestion {
                    Label(suggestion, systemImage: "sparkles")
                        .font(.wsFootnote).foregroundStyle(Tone.brand.textColor)
                        .multilineTextAlignment(.leading)
                }
                if let detail {
                    Text(detail).font(.wsFootnote).foregroundStyle(.secondaryText).lineLimit(3)
                        .multilineTextAlignment(.leading)
                }
                if !meta.isEmpty {
                    Text(meta.joined(separator: " · "))
                        .font(.wsCaption.weight(.medium))
                        .foregroundStyle(urgent ? Tone.danger.textColor : .secondaryText)
                }
            }
            Spacer(minLength: 4)
            if linked {
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondaryText)
                    .padding(.top, 4)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }

    private var linked: Bool { row.opensSomething }

    private var icon: String {
        switch row {
        case .step(let s): s.systemImage
        case .lead: "calendar.badge.clock"
        }
    }

    private var urgent: Bool {
        switch row {
        case .step(let s): s.urgent
        case .lead(let l): l.overdue
        }
    }

    private var headline: String {
        switch row {
        case .step(let s): s.headline
        case .lead(let l): l.headline
        }
    }

    private var suggestion: String? {
        guard case .lead(let l) = row, let label = l.nextBestAction?.label.trimmedOrNil else { return nil }
        return "AI suggests: \(label)"
    }

    private var detail: String? {
        switch row {
        case .step(let s):
            if s.kind == "bill", let warning = s.warnings.first(where: \.serious) ?? s.warnings.first { return warning.message }
            return s.detail
        case .lead(let l):
            return l.nextBestAction?.reason?.trimmedOrNil ?? l.companyName
        }
    }

    private var meta: [String] {
        var out: [String] = []
        switch row {
        case .step(let s):
            if let amount = s.amount?.trimmedOrNil { out.append(amount) }
            if s.kind == "waiting" {
                if s.overdue { out.append("Reply is late") } else if let due = Formatters.relative(s.dueAt) { out.append("Reply due \(due)") }
                if s.mine { out.append("Given to you") }
                if s.draftReady { out.append("AI draft ready") }
            } else if s.kind == "bill" {
                if let from = s.from?.trimmedOrNil { out.append("From \(from)") }
            } else if let name = s.contact?.name?.trimmedOrNil, !(s.title ?? "").contains(name) {
                out.append(name)
            }
        case .lead(let l):
            if let at = l.nextActionAt {
                out.append(l.overdue ? "Was due \(Formatters.relative(at) ?? "earlier")" : "Due \(Formatters.relative(at) ?? "today")")
            }
        }
        return out
    }
}

/// Where a step opens: the conversation, the lead, the quote or the order. A customer due to reorder has no
/// screen of its own; their row offers Call and Email instead.
struct SmartInboxStepLink<Label: View>: View {
    let row: SmartInboxMySteps.Row
    @ViewBuilder let label: Label

    var body: some View {
        switch row {
        case .lead(let l):
            NavigationLink(value: LeadRoute(uuid: l.uuid)) { label }
        case .step(let s):
            if let thread = s.conversationUuid {
                NavigationLink(value: NativeScreenRoute(SmartInboxAPI.threadScreen(thread))) { label }
            } else if let uuid = s.link?.uuid?.trimmedOrNil {
                switch s.link?.type {
                case "lead": NavigationLink(value: LeadRoute(uuid: uuid)) { label }
                case "quote": NavigationLink(value: ShopQuoteRoute(uuid: uuid)) { label }
                case "order": NavigationLink(value: ShopOrderRoute(uuid: uuid)) { label }
                default: label
                }
            } else {
                label
            }
        }
    }

}

/// A step with its buttons underneath (the steps screen), or without (Home, where touching and holding offers
/// them).
struct SmartInboxStepRow: View {
    let row: SmartInboxMySteps.Row
    let acts: [SmartInboxDayModel.Act]
    let busy: Bool
    var showsButtons = true
    let act: (SmartInboxDayModel.Act) -> Void
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SmartInboxStepLink(row: row) {
                SmartInboxStepLabel(row: row)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 9)
            }
            .buttonStyle(.panelRow)
            .accessibilityIdentifier("steps.row.\(row.id)")
            if showsButtons, !acts.isEmpty || row.email != nil {
                HStack(spacing: 8) {
                    ForEach(acts, id: \.self) { a in
                        Button { perform(a) } label: {
                            SwiftUI.Label(a.title, systemImage: a.systemImage)
                                .font(.wsFootnote.weight(.medium))
                                .frame(minHeight: 32)
                        }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("steps.act.\(a).\(row.id)")
                    }
                    if let email = row.email, let url = URL(string: "mailto:\(email)") {
                        Button { openURL(url) } label: {
                            SwiftUI.Label("Email", systemImage: "envelope").font(.wsFootnote.weight(.medium)).frame(minHeight: 32)
                        }
                        .buttonStyle(.bordered)
                    }
                    if busy { ProgressView() }
                }
                .disabled(busy)
                .padding(.leading, 46)
                .padding(.bottom, 6)
            }
        }
        .contextMenu {
            ForEach(acts, id: \.self) { a in
                Button { perform(a) } label: { SwiftUI.Label(a.title, systemImage: a.systemImage) }
            }
            if let email = row.email, let url = URL(string: "mailto:\(email)") {
                Button { openURL(url) } label: { SwiftUI.Label("Email \(email)", systemImage: "envelope") }
            }
        }
    }

    /// A call opens the phone app first; the rest go to the server.
    private func perform(_ a: SmartInboxDayModel.Act) {
        if a == .called, let phone = row.phone,
           let url = URL(string: "tel:\(phone.filter { $0.isNumber || $0 == "+" })") {
            openURL(url)
        }
        act(a)
    }
}

// MARK: - Every next step

/// Everything the person should do now, late first: replies waiting on them, their lead steps (with the AI's
/// suggestion), follow-ups the rules found (quotes going quiet, hot leads, paid orders not sent, customers due to
/// reorder) and bills to record. Done, Tomorrow and Not relevant under each.
struct SmartInboxStepsView: View {
    @Environment(SessionStore.self) private var session
    @Environment(\.services) private var services
    @State private var model = SmartInboxDayModel()
    @State private var hasAppeared = false

    private var canUpdateInbox: Bool { session.permissions.can(.update, moduleName: SmartInboxAPI.module) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let error = model.loadError, model.steps == nil {
                    InlineErrorRow(error: error) { Task { await load() } }
                        .brandCard(padding: 14, radius: 16)
                } else if model.hasLoaded {
                    if model.rows.isEmpty, model.meetings.isEmpty {
                        Label("Nothing to do right now. Nice work.", systemImage: "checkmark.circle.fill")
                            .font(.brandCallout)
                            .foregroundStyle(Tone.success.textColor)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .brandCard(padding: 14, radius: 16)
                            .accessibilityIdentifier("steps.allClear")
                    }
                    ForEach(groups, id: \.title) { group in
                        DashboardPanel(title: "\(group.title) (\(group.rows.count))") {
                            ForEach(group.rows) { row in
                                SmartInboxStepRow(row: row, acts: SmartInboxDayModel.acts(for: row, canUpdateInbox: canUpdateInbox),
                                                  busy: model.busy == row.id) { a in
                                    Task { await model.act(a, on: row, services: services) }
                                }
                            }
                        }
                    }
                    if !model.meetings.isEmpty { meetingsPanel }
                    Text("Done, Tomorrow and Not relevant take a follow-up off the list for everyone in your workspace. "
                        + "Late replies come first; then your lead steps, follow-ups and bills.")
                        .font(.wsFootnote)
                        .foregroundStyle(.secondaryText)
                        .padding(.horizontal, 4)
                }
            }
            .padding(16)
            .frame(maxWidth: 900)
            .frame(maxWidth: .infinity)
        }
        .brandCanvas()
        .overlay { if !model.hasLoaded { SkeletonList() } }
        .safeAreaInset(edge: .top, spacing: 0) { FeedbackBar(feedback: model.feedback) }
        .navigationTitle("Next steps")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .wsRefreshable { await load() }
        .onAppear {
            // Back from a conversation or a lead: it may have been answered or moved on.
            if hasAppeared { Task { await load() } }
            hasAppeared = true
        }
    }

    private struct Group { let title: String; let rows: [SmartInboxMySteps.Row] }

    private var groups: [Group] {
        let rows = model.rows
        return SmartInboxMySteps.Row.groupOrder.compactMap { title in
            let inGroup = rows.filter { $0.group == title }
            return inGroup.isEmpty ? nil : Group(title: title, rows: inGroup)
        }
    }

    private var meetingsPanel: some View {
        DashboardPanel(title: "Meetings today") {
            ForEach(model.meetings) { meeting in
                let title = meeting.subject?.trimmedOrNil ?? "Meeting"
                let when = meeting.startsAt.map { $0.formatted(date: .omitted, time: .shortened) }
                if let lead = meeting.leadUuid {
                    NavigationLink(value: LeadRoute(uuid: lead)) {
                        PanelRow(title: title, systemImage: "person.2", detail: when)
                    }
                    .buttonStyle(.panelRow)
                } else {
                    PanelRow(title: title, systemImage: "person.2", detail: when)
                }
            }
        }
    }

    private func load() async {
        await model.load(services: services, briefing: false)
    }
}

// MARK: - Home

/// Home's "Your next steps": the first few, late first, each opening where to deal with it (touch and hold for
/// Done and Tomorrow), and a link to them all.
struct HomeNextStepsPanel: View {
    let model: SmartInboxDayModel
    @Environment(SessionStore.self) private var session
    @Environment(\.services) private var services

    private static let limit = 5

    var body: some View {
        let rows = model.rows
        let canUpdateInbox = session.permissions.can(.update, moduleName: SmartInboxAPI.module)
        DashboardPanel(title: "Your next steps") {
            Text(guide(rows))
                .font(.wsFootnote)
                .foregroundStyle(.secondaryText)
                .padding(.horizontal, 10)
                .padding(.bottom, 4)
                .fixedSize(horizontal: false, vertical: true)
            if !model.feedback.isNone {
                FeedbackRow(feedback: model.feedback).padding(.horizontal, 10)
            }
            ForEach(rows.prefix(Self.limit)) { row in
                SmartInboxStepRow(row: row, acts: SmartInboxDayModel.acts(for: row, canUpdateInbox: canUpdateInbox),
                                  busy: model.busy == row.id, showsButtons: false) { a in
                    Task { await model.act(a, on: row, services: services) }
                }
            }
            NavigationLink(value: NativeScreenRoute(SmartInboxDayAPI.stepsScreen)) {
                PanelRow(title: rows.count > Self.limit ? "All \(rows.count) steps" : "Open the list", systemImage: "checklist",
                         detail: "With Done, Tomorrow and Not relevant")
            }
            .buttonStyle(.panelRow)
            .accessibilityIdentifier("home.steps.all")
        }
        // No identifier on the panel: on a stack it would replace the ids of every row inside it.
    }

    private func guide(_ rows: [SmartInboxMySteps.Row]) -> String {
        let late = rows.filter(\.isLate).count
        let things = rows.count == 1 ? "1 thing to do" : "\(rows.count) things to do"
        if late == 0 { return "\(things). Touch and hold one for Done or Tomorrow." }
        return "\(things), \(late) late. The late ones are first."
    }
}

/// Home's briefing card: this morning's briefing, or what it would say now when it hasn't come yet.
struct HomeBriefingPanel: View {
    let answer: SmartInboxBriefingAnswer

    var body: some View {
        let todays = answer.todays
        DashboardPanel(title: todays == nil ? "Today so far" : "Your morning briefing") {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(answer.lines.prefix(4).enumerated()), id: \.offset) { _, line in
                    SmartInboxBriefingLine(text: line)
                }
                if answer.lines.count > 4 {
                    Text("And \(answer.lines.count - 4) more.").font(.wsFootnote).foregroundStyle(.secondaryText)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            NavigationLink(value: NativeScreenRoute(SmartInboxDayAPI.briefingScreen(todays?.uuid))) {
                PanelRow(title: todays == nil ? "Open" : "Open the briefing", systemImage: "sun.max",
                         detail: todays == nil && !answer.settings.isOff ? "Your briefing comes at \(answer.settings.time)" : nil)
            }
            .buttonStyle(.panelRow)
            .accessibilityIdentifier("home.briefing.open")
        }
    }
}

struct SmartInboxBriefingLine: View {
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Circle().fill(Color.accentColor).frame(width: 6, height: 6).accessibilityHidden(true)
            Text(text).font(.wsSubheadline).foregroundStyle(Color(.label)).fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - The briefing

/// One morning briefing (a push opens it), or today's: what was sent and who worded it, and the plain facts behind
/// it when the AI worded it. Before it comes, what it would say now. Opening it marks it read.
struct SmartInboxBriefingView: View {
    /// nil: today's (or what it would say now).
    let uuid: String?
    @Environment(\.services) private var services
    @State private var answer: SmartInboxBriefingAnswer?
    @State private var one: SmartInboxBriefing?
    @State private var loadError: APIError?

    private var shown: SmartInboxBriefing? { one ?? answer?.todays }

    var body: some View {
        List {
            if let loadError, shown == nil, answer == nil {
                Section {
                    if case .notFound = loadError {
                        Text("This briefing isn’t here any more.").foregroundStyle(.secondaryText)
                    } else {
                        InlineErrorRow(error: loadError) { Task { await load() } }
                    }
                }
            }
            if let briefing = shown {
                briefingSections(briefing)
            } else if let answer {
                previewSection(answer)
            }
            if shown != nil || answer != nil {
                Section {
                    NavigationLink(value: NativeScreenRoute(SmartInboxDayAPI.stepsScreen)) {
                        Label("All your next steps", systemImage: "checklist").frame(minHeight: 36)
                    }
                    .accessibilityIdentifier("briefing.steps")
                    NavigationLink { SmartInboxBriefingSettingsView() } label: {
                        Label("Briefing settings", systemImage: "gearshape").frame(minHeight: 36)
                    }
                    .accessibilityIdentifier("briefing.settings")
                }
            }
        }
        .overlay { if shown == nil, answer == nil, loadError == nil { SkeletonList(rows: 4) } }
        .navigationTitle("Morning briefing")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .wsRefreshable { await load() }
        .accessibilityIdentifier("briefing.screen")
    }

    @ViewBuilder
    private func briefingSections(_ b: SmartInboxBriefing) -> some View {
        Section {
            if b.lines.isEmpty {
                Text("Nothing needed you that morning.").foregroundStyle(.secondaryText)
            }
            ForEach(Array(b.lines.enumerated()), id: \.offset) { _, line in
                SmartInboxBriefingLine(text: line).padding(.vertical, 2)
            }
        } header: {
            Text(Self.title(b))
        } footer: {
            Text(b.wordedByAI
                 ? "Worded by the AI. Every number in it was checked against the facts below."
                 : "Straight from your records.")
        }
        if b.wordedByAI, !b.factsLines.isEmpty, b.factsLines != b.lines {
            Section("The facts it was written from") {
                ForEach(Array(b.factsLines.enumerated()), id: \.offset) { _, line in
                    Text(line).font(.wsFootnote)
                }
            }
        }
    }

    @ViewBuilder
    private func previewSection(_ a: SmartInboxBriefingAnswer) -> some View {
        Section {
            if a.isEmpty {
                Text("Nothing needs you yet today.").foregroundStyle(.secondaryText)
            }
            ForEach(Array(a.lines.enumerated()), id: \.offset) { _, line in
                SmartInboxBriefingLine(text: line).padding(.vertical, 2)
            }
        } header: {
            Text("Today so far")
        } footer: {
            Text(Self.when(a.settings))
        }
    }

    /// "Saturday 12 December".
    static func title(_ b: SmartInboxBriefing) -> String {
        guard let day = b.day else { return "Your briefing" }
        return day.formatted(Date.FormatStyle(locale: Locale(identifier: "en_GB"), timeZone: .gmt)
            .weekday(.wide).day().month(.wide))
    }

    /// When the next one comes, or why it won't.
    static func when(_ s: SmartInboxBriefingPrefs) -> String {
        if !s.workspaceEnabled { return "Morning briefings are switched off for this workspace by an owner or admin." }
        if !s.enabled { return "Your morning briefing is off. Turn it on in Briefing settings." }
        return "This is what it would say now. Your briefing comes at \(s.time) (\(s.zone)) on days with something to say."
    }

    private func load() async {
        let day = services.dayAPI()
        do {
            if let uuid {
                one = try await day.briefing(uuid)
            } else {
                let fresh = try await day.briefing(preview: true)
                answer = fresh
                // Showing today's counts as reading it.
                if let todays = fresh.todays, !todays.read { _ = try? await day.briefing(todays.uuid) }
            }
            loadError = nil
        } catch {
            let apiError = error.asAPIError
            if case .cancelled = apiError { return }
            loadError = apiError
        }
    }
}

// MARK: - Briefing settings

/// The person's own briefing: on or off, the time, the time zone (the workspace's or this device's), and how it
/// reaches them. It always shows on Home and in notifications.
struct SmartInboxBriefingSettingsView: View {
    @Environment(\.services) private var services
    @State private var form: SmartInboxBriefingPrefs?
    @State private var time = Date()
    @State private var loadError: APIError?
    @State private var feedback: Feedback = .none
    @State private var saving = false

    private static let device = TimeZone.current.identifier

    var body: some View {
        Form {
            if let loadError, form == nil {
                Section { InlineErrorRow(error: loadError) { Task { await load() } } }
            }
            if !feedback.isNone { Section { FeedbackRow(feedback: feedback) } }
            if let current = form {
                if !current.workspaceEnabled {
                    Section {
                        Label("An owner or admin has switched morning briefings off for this workspace, so none are sent. "
                              + "Your choices are kept for when they’re back on.", systemImage: "moon.zzz")
                            .font(.wsFootnote)
                    }
                }
                Section {
                    Toggle("Send me a morning briefing", isOn: binding(\.enabled))
                        .accessibilityIdentifier("briefing.settings.enabled")
                    DatePicker("At", selection: $time, displayedComponents: .hourAndMinute)
                        .disabled(!current.enabled)
                        .accessibilityIdentifier("briefing.settings.time")
                    Picker("Time zone", selection: zoneBinding) {
                        Text(current.timezone == nil ? "The workspace’s (\(current.zone))" : "The workspace’s").tag("")
                        Text("This device’s (\(Self.device))").tag(Self.device)
                        if let other = current.timezone, other != Self.device { Text(other).tag(other) }
                    }
                    .disabled(!current.enabled)
                } footer: {
                    Text("It comes once a day, after that time, on days with something to say: replies waiting on you, "
                        + "today’s steps, follow-ups and bills.")
                }
                Section {
                    Toggle("A notification on my phone", isOn: binding(\.push))
                    Toggle("An email", isOn: binding(\.email))
                } header: {
                    Text("How it reaches you")
                } footer: {
                    Text("It always shows on Home and in your notifications.")
                }
                .disabled(!current.enabled)
            }
        }
        .overlay { if form == nil, loadError == nil { SkeletonList(rows: 3) } }
        .disabled(saving)
        .navigationTitle("Briefing settings")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button { Task { await save() } } label: { if saving { ProgressView() } else { Text("Save") } }
                    .disabled(form == nil || saving)
                    .accessibilityIdentifier("briefing.settings.save")
            }
        }
    }

    private func binding(_ key: WritableKeyPath<SmartInboxBriefingPrefs, Bool>) -> Binding<Bool> {
        Binding(get: { form?[keyPath: key] ?? false }, set: { form?[keyPath: key] = $0 })
    }

    private var zoneBinding: Binding<String> {
        Binding(get: { form?.timezone ?? "" }, set: { form?.timezone = $0.isEmpty ? nil : $0 })
    }

    private func load() async {
        do {
            let loaded = try await services.dayAPI().briefingSettings()
            form = loaded
            time = loaded.timeAsDate
            loadError = nil
        } catch {
            let apiError = error.asAPIError
            if case .cancelled = apiError { return }
            loadError = apiError
        }
    }

    private func save() async {
        guard var f = form else { return }
        f.time = SmartInboxBriefingPrefs.hhmm(time)
        saving = true
        defer { saving = false }
        do {
            let saved = try await services.dayAPI().saveBriefingSettings(f)
            form = saved
            time = saved.timeAsDate
            feedback = .done(saved.enabled ? "Saved. Your briefing comes at \(saved.time) (\(saved.zone))." : "Saved. Your morning briefing is off.")
        } catch {
            feedback = .failed(error.asAPIError)
        }
    }
}
