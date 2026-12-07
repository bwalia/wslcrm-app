import SwiftUI
import UIKit

/// Workforce (`/dashboard/workforce`): rotas, shifts, punching in and out on site, cover, swaps and holiday.
/// One screen, with tabs by what the person may do: **My shift** for anyone on the rota, **Now** and **Inbox** for
/// supervisors and managers, **Rota** for planners and **Reports** for managers. The server decides every rule
/// (rest between shifts, skills, VIP sites, site scope) and says why when it refuses.
struct WorkforceHomeView: View {
    @Environment(\.services) private var services
    @Environment(SessionStore.self) private var session
    @State private var me: LoadState<Record> = .idle
    @State private var tab: WorkforceTab?

    var body: some View {
        Group {
            switch me {
            case .loaded(let me):
                let rights = WorkforceRights(session, onRota: me.object("staff") != nil)
                let tabs = rights.tabs
                if tabs.isEmpty {
                    ContentUnavailableView("Nothing here for you yet", systemImage: "calendar.badge.clock",
                                           description: Text("Ask your manager to add you to the rota or give you a Workforce role."))
                } else {
                    VStack(spacing: 0) {
                        if tabs.count > 1 {
                            Picker("Show", selection: Binding(get: { tab ?? tabs[0] }, set: { tab = $0 })) {
                                ForEach(tabs) { Text($0.title).tag($0) }
                            }
                            .pickerStyle(.segmented)
                            .padding(.horizontal)
                            .padding(.vertical, 8)
                            .accessibilityIdentifier("workforce.tabs")
                        }
                        switch tab ?? tabs[0] {
                        case .myShift: MyShiftView()
                        case .now: WorkforceNowView(rights: rights)
                        case .inbox: WorkforceInboxView(rights: rights)
                        case .rota: WorkforceRotaView()
                        case .reports: WorkforceReportsView()
                        }
                    }
                }
            case .failed(let error):
                List { InlineErrorRow(error: error) { Task { await load() } } }
            default:
                List { HStack { ProgressView(); Text("Loading…") } }
            }
        }
        .navigationTitle("Workforce")
        .task { if me.value == nil { await load() } }
    }

    private func load() async {
        me = .loading
        do { me = .loaded(try await services.workforceAPI().me()) } catch { me = .failed(error.asAPIError) }
    }
}

// MARK: - My shift

/// The phone screen of someone on the rota: the shift now with a big Punch button, its tasks, cover offers, open
/// shifts to pick up, the coming week (with swaps) and holiday.
struct MyShiftView: View {
    @Environment(\.services) private var services
    @State private var today: LoadState<Record> = .idle
    @State private var notice: TaxNotice?
    @State private var busy = false
    @State private var askingCode = false
    @State private var code = ""
    @State private var swapping: Record?
    @State private var requestingLeave = false
    /// Why the last punch had no usable location, with a way to fix it.
    @State private var locationProblem: LocationProblem?
    private let location = LocationProvider()
    /// The reason iOS shows when it asks for Precise Location just for a punch (Info.plist).
    static let precisePurpose = "WorkforcePunch"

    var body: some View {
        List {
            if let notice { Section { TaxNoticeView(notice: notice) { self.notice = nil } } }
            if let locationProblem { Section { locationHelp(locationProblem) } }
            switch today {
            case .loaded(let t): content(t)
            case .failed(let error): Section { InlineErrorRow(error: error) { Task { await load() } } }
            default: Section { HStack { ProgressView(); Text("Loading your shifts…") } }
            }
        }
        .task { await load() }
        .wsRefreshable { await load() }
        .alert("Site code", isPresented: $askingCode) {
            TextField("6 digits", text: $code).keyboardType(.numberPad)
            Button("Punch") { Task { await punch(kind: nextKind ?? "in", method: "code") } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("No GPS? Enter the code your supervisor shows on site. It changes every 5 minutes.")
        }
        .sheet(item: $swapping) { shift in
            NavigationStack { ShiftSwapSheet(shift: shift) { notice = .success($0); Task { await load() } } }
        }
        .sheet(isPresented: $requestingLeave) {
            NavigationStack { LeaveRequestSheet { notice = .success($0); Task { await load() } } }
        }
    }

    private var current: Record? { today.value?.object("current") }

    /// What the button does next, from the last punch on the shift.
    private var nextKind: String? {
        switch current?.string("state") {
        case "not_in", nil: "in"
        case "in", "break_end": "out"
        case "break_start": "break_end"
        default: nil
        }
    }

    @ViewBuilder
    private func content(_ t: Record) -> some View {
        Section {
            if let c = current {
                VStack(alignment: .leading, spacing: 10) {
                    Text(c.string("site_name") ?? c.string("site") ?? "").font(.wsTitle3.weight(.semibold))
                    Text("\(c.string("start_time") ?? "")–\(c.string("end_time") ?? "") · \(c.string("line") ?? "")")
                        .foregroundStyle(.secondaryText)
                    ForEach(Array(c.records("punches").enumerated()), id: \.offset) { _, p in
                        Label("\(punchWord(p.string("kind"))) at \(p.string("at") ?? "")"
                              + (p.string("status") == "needs_review" ? " · your supervisor will confirm it" : ""),
                              systemImage: p.string("status") == "needs_review" ? "location.slash" : "checkmark.circle")
                            .font(.wsSubheadline)
                    }
                    if let kind = nextKind {
                        Button {
                            Task { await punch(kind: kind, method: "app") }
                        } label: {
                            Label(punchWord(kind, verb: true), systemImage: kind == "in" ? "arrow.right.circle.fill" : "arrow.left.circle.fill")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(LargeButtonStyle(tone: kind == "in" ? .brand : .neutral))
                        .disabled(busy)
                        .accessibilityIdentifier("workforce.punch")
                        if kind == "out" {
                            Button("Start a break") { Task { await punch(kind: "break_start", method: "app") } }.disabled(busy)
                        }
                        Button("No GPS? Use the site code") { code = ""; askingCode = true }
                            .font(.wsSubheadline)
                    } else {
                        Label("Shift done. Thank you.", systemImage: "checkmark.seal.fill").foregroundStyle(Tone.success.textColor)
                    }
                }
                .padding(.vertical, 6)
                // Several buttons in one List row: without a style, a tap anywhere fires them all.
                .buttonStyle(.borderless)
            } else {
                Text("No shift right now.").foregroundStyle(.secondaryText)
            }
        } header: { Text("Now") } footer: {
            Text("Your location is read only when you punch, to confirm you're at the site. It's never tracked in between.")
        }
        if let c = current, !c.records("tasks").isEmpty {
            Section("Tasks this shift") {
                ForEach(c.records("tasks")) { task in
                    Button { Task { await tick(task) } } label: {
                        HStack {
                            Image(systemName: task.string("done_at") != nil ? "checkmark.square.fill" : "square")
                            VStack(alignment: .leading) {
                                Text(task.string("task") ?? "")
                                Text([task.string("area"), task.string("frequency")].compactMap { $0 }.joined(separator: " · "))
                                    .font(.wsCaption).foregroundStyle(.secondaryText)
                            }
                        }
                    }
                    .disabled(task.string("done_at") != nil)
                }
            }
        }
        let offers = t.records("offers")
        if !offers.isEmpty {
            Section("Can you cover?") {
                ForEach(offers) { o in
                    VStack(alignment: .leading, spacing: 8) {
                        Text("\(o.string("site_name") ?? "") · \(o.string("day") ?? "") \(o.string("start_time") ?? "")–\(o.string("end_time") ?? "")")
                        // A swap: a colleague asked for you by name ("Sam asked to swap").
                        if o.object("offer")?.string("reason") == "swap" {
                            Label(o.object("offer")?.string("note") ?? "A colleague asked you to take this shift",
                                  systemImage: "arrow.left.arrow.right")
                                .font(.wsSubheadline).foregroundStyle(.secondaryText)
                        }
                        HStack {
                            Button("Accept") { Task { await answer(o, accept: true) } }.buttonStyle(.borderedProminent)
                            Button("Can't do it") { Task { await answer(o, accept: false) } }.buttonStyle(.bordered)
                        }
                    }
                }
            }
        }
        let open = t.records("open_shifts")
        if !open.isEmpty {
            Section("Open shifts you could take") {
                ForEach(open) { s in
                    HStack {
                        ShiftLine(shift: s)
                        Spacer()
                        Button("Take") { Task { await claim(s) } }.buttonStyle(.bordered)
                    }
                }
            }
        }
        Section("Coming up") {
            let upcoming = t.records("upcoming")
            if upcoming.isEmpty { Text("No other shifts booked.").foregroundStyle(.secondaryText) }
            ForEach(upcoming) { s in
                ShiftLine(shift: s)
                    .swipeActions { Button("Swap") { swapping = s }.tint(.orange) }
                    .contextMenu { Button("Swap or give up this shift", systemImage: "arrow.left.arrow.right") { swapping = s } }
            }
        }
        Section {
            if let b = t.object("balance") {
                LabeledContent("Holiday left", value: "\(hours(b.decimal("left_h"))) hours")
                LabeledContent("Taken · booked", value: "\(hours(b.decimal("taken_h"))) · \(hours(b.decimal("booked_h"))) hours")
            }
            ForEach(t.records("leave")) { l in
                HStack {
                    Text("\(l.string("from_date") ?? "") to \(l.string("to_date") ?? "")")
                    Spacer()
                    StatusBadge(text: (l.string("status") ?? "").capitalized, systemImage: "calendar",
                                tone: l.string("status") == "approved" ? .success : l.string("status") == "rejected" ? .danger : .warning)
                }
            }
            Button("Ask for time off", systemImage: "airplane") { requestingLeave = true }
        } header: { Text("Holiday") }
    }

    /// What went wrong with the location, and the two ways out: fix it in Settings, or use the site code.
    private func locationHelp(_ problem: LocationProblem) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(problem.message, systemImage: "location.slash")
                .font(.wsSubheadline)
                .fixedSize(horizontal: false, vertical: true)
            Button("Open Settings", systemImage: "gear") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
            .accessibilityIdentifier("workforce.openSettings")
            Button("Or use the site code") { code = ""; askingCode = true }
                .font(.wsSubheadline)
        }
        .padding(.vertical, 4)
        .buttonStyle(.borderless)
    }

    private func punchWord(_ kind: String?, verb: Bool = false) -> String {
        switch kind {
        case "in": verb ? "Punch in" : "Punched in"
        case "out": verb ? "Punch out" : "Punched out"
        case "break_start": verb ? "Start a break" : "Break started"
        case "break_end": verb ? "End break" : "Break ended"
        default: kind ?? ""
        }
    }

    private func hours(_ value: Decimal?) -> String {
        let n = NSDecimalNumber(decimal: value ?? 0).doubleValue
        return n == n.rounded() ? String(Int(n)) : String(format: "%.1f", n)
    }

    private func load() async {
        do { today = .loaded(try await services.workforceAPI().today()) } catch { today = .failed(error.asAPIError) }
    }

    private func punch(kind: String, method: String) async {
        busy = true
        defer { busy = false }
        var body: [String: JSONValue] = ["kind": .string(kind), "method": .string(method), "device": .string(Self.deviceID)]
        if method == "code" {
            body["code"] = .string(code.trimmingCharacters(in: .whitespaces))
        } else if let fix = await location.currentFix(precisePurpose: Self.precisePurpose) {
            body["lat"] = .number(fix.coordinates.latitude)
            body["lng"] = .number(fix.coordinates.longitude)
            if let accuracy = fix.accuracy { body["accuracy"] = .number(accuracy) }
        }
        locationProblem = method == "code" ? nil : location.problem
        do {
            let r = try await services.workforceAPI().punch(body)
            let text = r.string("text") ?? "Done."
            notice = r.string("status") == "needs_review" ? .warning(text) : .success(text)
            await load()
        } catch {
            notice = .error(error)
        }
    }

    private func tick(_ task: Record) async {
        do { try await services.workforceAPI().tickTask(task.id); await load() } catch { notice = .error(error) }
    }

    private func answer(_ offer: Record, accept: Bool) async {
        guard let cover = offer.string("cover") else { return }
        do {
            _ = try await services.workforceAPI().answerCover(cover, accept: accept)
            notice = .success(accept ? "It's yours. It's on your week now." : "Thanks for letting us know.")
            await load()
        } catch { notice = .error(error) }
    }

    private func claim(_ shift: Record) async {
        guard let uuid = shift.string("uuid") else { return }
        do {
            let r = try await services.workforceAPI().claim(shift: uuid)
            notice = .success(r.string("text") ?? "It's yours.")
            await load()
        } catch { notice = .error(error) }
    }

    /// One id per install, so a manager can see punches come from the person's own phone.
    static var deviceID: String {
        let key = "workforce.deviceID"
        if let id = UserDefaults.standard.string(forKey: key) { return id }
        let id = UIDevice.current.identifierForVendor?.uuidString ?? UUID().uuidString
        UserDefaults.standard.set(id, forKey: key)
        return id
    }
}

/// "Mon 7 Dec · 18:00–22:00 · Northgate House"
struct ShiftLine: View {
    let shift: Record

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(Self.day(shift.string("day"))) · \(shift.string("start_time") ?? "")–\(shift.string("end_time") ?? "")")
                .font(.wsBody.weight(.medium))
            Text([shift.string("site_name") ?? shift.string("site"), shift.string("line"), shift.string("note")]
                    .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                .font(.wsCaption).foregroundStyle(.secondaryText)
        }
    }

    static func day(_ iso: String?) -> String {
        guard let iso, let d = CalendarDay(string: iso) else { return iso ?? "" }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_GB")
        f.dateFormat = "EEE d MMM"
        return f.string(from: d.date())
    }
}

/// Offer a shift to a colleague (it goes straight through when no rule is broken) or give it up for a manager.
struct ShiftSwapSheet: View {
    let shift: Record
    var done: (String) -> Void
    @Environment(\.services) private var services
    @Environment(\.dismiss) private var dismiss
    @State private var people: LoadState<[Record]> = .idle
    @State private var reason = ""
    @State private var error: APIError?

    var body: some View {
        List {
            Section { ShiftLine(shift: shift) }
            Section("Why (optional)") { TextField("e.g. hospital appointment", text: $reason) }
            if let error { Section { InlineErrorRow(error: error) } }
            Section {
                switch people {
                case .loaded(let rows):
                    if rows.isEmpty { Text("Nobody is free without breaking a rule. Give it up and your manager will find someone.") }
                    ForEach(rows) { p in
                        Button { Task { await send(p.string("staff_uuid")) } } label: {
                            VStack(alignment: .leading) {
                                Text(p.string("name") ?? "")
                                Text(p.array("why").compactMap(\.stringValue).joined(separator: " · ")).font(.wsCaption).foregroundStyle(.secondaryText)
                            }
                        }
                    }
                case .failed(let e): InlineErrorRow(error: e)
                default: ProgressView()
                }
            } header: { Text("Swap with") } footer: { Text("Everyone here can work it without breaking a rule.") }
            Section { Button("Give it up: my manager will find cover", role: .destructive) { Task { await send(nil) } } }
        }
        .navigationTitle("Swap shift")
        .toolbar { ToolbarItem(placement: .wsCancel) { Button("Cancel") { dismiss() } } }
        .task {
            guard let uuid = shift.string("uuid") else { return }
            do { people = .loaded(try await services.workforceAPI().candidates(shift: uuid)) } catch { people = .failed(error.asAPIError) }
        }
    }

    private func send(_ staff: String?) async {
        guard let uuid = shift.string("uuid") else { return }
        do {
            let r = try await services.workforceAPI().swap(shift: uuid, to: staff, reason: reason)
            done(r.string("text") ?? "Sent.")
            dismiss()
        } catch { self.error = error.asAPIError }
    }
}

struct LeaveRequestSheet: View {
    var done: (String) -> Void
    @Environment(\.services) private var services
    @Environment(\.dismiss) private var dismiss
    @State private var kind = "holiday"
    @State private var from = Date.now.addingTimeInterval(7 * 86_400)
    @State private var to = Date.now.addingTimeInterval(7 * 86_400)
    @State private var note = ""
    @State private var error: APIError?
    @State private var saving = false

    var body: some View {
        Form {
            Picker("Type", selection: $kind) {
                Text("Holiday").tag("holiday")
                Text("Unpaid").tag("unpaid")
                Text("Other").tag("other")
            }
            DatePicker("From", selection: $from, displayedComponents: .date)
            DatePicker("To", selection: $to, in: from..., displayedComponents: .date)
            TextField("Note (optional)", text: $note)
            if let error { InlineErrorRow(error: error) }
        }
        .navigationTitle("Time off")
        .toolbar {
            ToolbarItem(placement: .wsCancel) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button("Ask") { Task { await save() } }.disabled(saving)
            }
        }
    }

    private func save() async {
        saving = true
        defer { saving = false }
        do {
            let r = try await services.workforceAPI().requestLeave(kind: kind, from: CalendarDay(date: from).isoString,
                                                                    to: CalendarDay(date: max(from, to)).isoString, note: note)
            done(r.string("text") ?? "Asked.")
            dismiss()
        } catch { self.error = error.asAPIError }
    }
}

// MARK: - Now (supervisors and managers)

struct WorkforceNowView: View {
    let rights: WorkforceRights
    @Environment(\.services) private var services
    @State private var board: LoadState<Record> = .idle
    @State private var notice: TaxNotice?
    @State private var siteCode: Record?

    var body: some View {
        List {
            if let notice { Section { TaxNoticeView(notice: notice) { self.notice = nil } } }
            switch board {
            case .loaded(let b): content(b)
            case .failed(let error): Section { InlineErrorRow(error: error) { Task { await load() } } }
            default: Section { HStack { ProgressView(); Text("Checking who's in…") } }
            }
        }
        .task { await load() }
        .wsRefreshable { await load() }
        .alert("Site code", isPresented: Binding(get: { siteCode != nil }, set: { if !$0 { siteCode = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("\(siteCode?.string("code") ?? "")\n\nStaff without GPS enter this to punch. It changes every 5 minutes.")
        }
    }

    @ViewBuilder
    private func content(_ b: Record) -> some View {
        let t = b.object("totals")
        Section {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 110), spacing: 10)], spacing: 10) {
                MetricCard(title: "In", value: "\(t?.int("in") ?? 0) of \(t?.int("expected") ?? 0)", systemImage: "person.fill.checkmark",
                           tone: .success, compact: true)
                MetricCard(title: "Not in", value: "\(t?.int("missing") ?? 0)", systemImage: "person.fill.xmark",
                           tone: (t?.int("missing") ?? 0) > 0 ? .danger : .neutral, compact: true)
                MetricCard(title: "Late", value: "\(t?.int("late") ?? 0)", systemImage: "clock", tone: .warning, compact: true)
                MetricCard(title: "Check location", value: "\(t?.int("review") ?? 0)", systemImage: "location.slash",
                           tone: .warning, compact: true)
                MetricCard(title: "Open, next 24 h", value: "\(t?.int("open_24h") ?? 0)", systemImage: "calendar.badge.exclamationmark",
                           tone: .info, compact: true)
            }
            .listRowInsets(EdgeInsets())
            .listRowBackground(Color.clear)
        }
        let alerts = b.records("alerts")
        if !alerts.isEmpty {
            Section("Alerts") {
                ForEach(Array(alerts.enumerated()), id: \.offset) { _, a in
                    Label(a.string("body") ?? "", systemImage: a.string("kind") == "noshow" ? "exclamationmark.triangle.fill" : "location.slash")
                }
            }
        }
        ForEach(b.records("sites", idKeys: ["site"])) { s in
            Section {
                let people = s.records("people", idKeys: ["staff", "shift"])
                if people.isEmpty { Text("Nobody due on shift now.").foregroundStyle(.secondaryText) }
                ForEach(Array(people.enumerated()), id: \.offset) { _, p in
                    let (word, icon, tone) = WorkforceWords.punchState(p.string("state"))
                    HStack {
                        VStack(alignment: .leading) {
                            Text(p.string("name") ?? "")
                            Text(p.string("label") ?? "").font(.wsCaption).foregroundStyle(.secondaryText)
                        }
                        Spacer()
                        StatusBadge(text: word, systemImage: icon, tone: tone)
                    }
                    .swipeActions {
                        if rights.supervise, p.string("state") == "missing" || p.string("state") == "due", let staff = p.string("staff") {
                            Button("Punch in for them") { Task { await punchFor(staff) } }.tint(.green)
                        }
                    }
                }
                if rights.supervise {
                    Button("Show the site code", systemImage: "number") { Task { await showCode(s.string("site") ?? "") } }
                }
            } header: {
                HStack {
                    Text(s.string("name") ?? "")
                    if s.bool("vip") == true { StatusBadge(text: "VIP", systemImage: "star.fill", tone: .info) }
                }
            }
        }
    }

    private func load() async {
        do { board = .loaded(try await services.workforceAPI().now()) } catch { board = .failed(error.asAPIError) }
    }

    private func punchFor(_ staff: String) async {
        do {
            let r = try await services.workforceAPI().punch(["kind": .string("in"), "for_staff": .string(staff)])
            notice = .success(r.string("text") ?? "Punched in.")
            await load()
        } catch { notice = .error(error) }
    }

    private func showCode(_ site: String) async {
        do { siteCode = try await services.workforceAPI().siteCode(site) } catch { notice = .error(error) }
    }
}

// MARK: - Inbox

/// Everything waiting for a supervisor or manager: cover (with the AI's ranked plan), swaps, holiday and punches
/// outside a site.
struct WorkforceInboxView: View {
    let rights: WorkforceRights
    @Environment(\.services) private var services
    @State private var inbox: LoadState<Record> = .idle
    @State private var notice: TaxNotice?

    var body: some View {
        List {
            if let notice { Section { TaxNoticeView(notice: notice) { self.notice = nil } } }
            switch inbox {
            case .loaded(let i): content(i)
            case .failed(let error): Section { InlineErrorRow(error: error) { Task { await load() } } }
            default: Section { HStack { ProgressView(); Text("Loading…") } }
            }
        }
        .task { await load() }
        .wsRefreshable { await load() }
    }

    @ViewBuilder
    private func content(_ i: Record) -> some View {
        let covers = i.records("covers", idKeys: ["cover"])
        let swaps = i.records("swaps")
        let leave = i.records("leave")
        let punches = i.records("punches")
        if covers.isEmpty && swaps.isEmpty && leave.isEmpty && punches.isEmpty {
            Section { Label("Nothing waiting. Everything's covered.", systemImage: "checkmark.seal") }
        }
        if !covers.isEmpty {
            Section {
                ForEach(covers) { c in coverRow(c) }
            } header: { Text("Cover needed") } footer: { Text("Best first. Everyone listed can work it without breaking a rule.") }
        }
        if !swaps.isEmpty {
            Section("Swaps") {
                ForEach(swaps) { w in
                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(w.string("from") ?? "") wants to swap").font(.wsBody.weight(.medium))
                        if let shift = w.object("shift") { ShiftLine(shift: shift) }
                        if let reason = w.string("reason") { Text(reason).font(.wsCaption) }
                        ForEach(w.array("checks").compactMap(\.stringValue), id: \.self) {
                            Label($0, systemImage: "exclamationmark.triangle").font(.wsCaption).foregroundStyle(Tone.warning.textColor)
                        }
                        if rights.approveSwaps {
                            ForEach(w.records("suggested", idKeys: ["staff_uuid"]).prefix(3)) { p in
                                Button("Give it to \(p.string("name") ?? "")") {
                                    Task { await act { try await services.workforceAPI().decideSwap(w.id, approve: true, to: p.string("staff_uuid")) } }
                                }
                            }
                            Button("Turn down", role: .destructive) {
                                Task { await act { try await services.workforceAPI().decideSwap(w.id, approve: false) } }
                            }
                        }
                    }
                    // Several buttons in one List row: without a style, one tap gave it away AND turned it down.
                    .buttonStyle(.borderless)
                }
            }
        }
        if !leave.isEmpty {
            Section("Holiday requests") {
                ForEach(leave) { l in
                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(l.string("name") ?? ""): \(l.string("from_date") ?? "") to \(l.string("to_date") ?? "")")
                            .font(.wsBody.weight(.medium))
                        Text("\(l.string("hours") ?? "") hours · \(l.records("cover").count) shift(s) affected"
                             + (l.object("balance").map { " · \($0.string("left_h") ?? "") h left" } ?? ""))
                            .font(.wsCaption).foregroundStyle(.secondaryText)
                        ForEach(Array(l.records("cover").enumerated()), id: \.offset) { _, c in
                            if let s = c.object("shift") {
                                Text("\(ShiftLine.day(s.string("day"))) \(s.string("start_time") ?? ""): could cover "
                                     + c.records("suggested").compactMap { $0.string("name") }.joined(separator: ", "))
                                    .font(.wsCaption)
                            }
                        }
                        if rights.approveLeave {
                            HStack {
                                Button("Approve") { Task { await act { try await services.workforceAPI().decideLeave(l.id, approve: true) } } }
                                    .buttonStyle(.borderedProminent)
                                Button("Turn down") { Task { await act { try await services.workforceAPI().decideLeave(l.id, approve: false) } } }
                                    .buttonStyle(.bordered)
                            }
                        }
                    }
                }
            }
        }
        if !punches.isEmpty {
            Section("Punches outside a site") {
                ForEach(punches) { p in
                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(p.string("name") ?? "") · \(p.string("site_name") ?? "")").font(.wsBody.weight(.medium))
                        Text(p.string("reason") ?? "").font(.wsCaption)
                        Text(p.string("at") ?? "").font(.wsCaption).foregroundStyle(.secondaryText)
                        if rights.supervise {
                            HStack {
                                Button("They were on site") { Task { await act { try await services.workforceAPI().reviewPunch(p.id, approve: true) } } }
                                    .buttonStyle(.borderedProminent)
                                Button("Reject") { Task { await act { try await services.workforceAPI().reviewPunch(p.id, approve: false) } } }
                                    .buttonStyle(.bordered)
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func coverRow(_ c: Record) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(c.string("site") ?? "").font(.wsBody.weight(.medium))
                Spacer()
                StatusBadge(text: WorkforceWords.coverReason(c.string("reason")), systemImage: "person.fill.questionmark", tone: .warning)
            }
            if let shift = c.object("shift") { ShiftLine(shift: shift) }
            if let offered = c.string("offered_to") {
                Label("Offered to \(offered): waiting for them", systemImage: "hourglass").font(.wsCaption)
            }
            ForEach(Array(c.records("options").prefix(4).enumerated()), id: \.offset) { index, o in
                VStack(alignment: .leading, spacing: 2) {
                    HStack {
                        Text(o.string("name") ?? "").font(.wsSubheadline.weight(index == 0 ? .semibold : .regular))
                        if let cost = o.decimal("cost") { Text(Formatters.money(cost, currency: "GBP") ?? "").font(.wsCaption) }
                        Spacer()
                        if rights.cover {
                            Button(o.string("kind") == "agency" ? "Book" : "Offer") {
                                Task {
                                    await act {
                                        try await services.workforceAPI().offerCover(c.id, staff: o.string("staff_uuid"),
                                                                                     agency: o.string("kind") == "agency")
                                    }
                                }
                            }
                            .buttonStyle(.bordered)
                        }
                    }
                    Text(o.array("why").compactMap(\.stringValue).joined(separator: " · ")).font(.wsCaption).foregroundStyle(.secondaryText)
                }
            }
        }
    }

    private func load() async {
        do { inbox = .loaded(try await services.workforceAPI().inbox()) } catch { inbox = .failed(error.asAPIError) }
    }

    private func act(_ call: @escaping () async throws -> Record) async {
        do {
            let r = try await call()
            notice = .success(r.string("text") ?? "Done.")
            await load()
        } catch { notice = .error(error) }
    }
}

// MARK: - Rota

struct WorkforceRotaView: View {
    @Environment(\.services) private var services
    @State private var sites: [Record] = []
    @State private var site: String = ""
    @State private var weekOffset = 0
    @State private var rota: LoadState<Record> = .idle
    @State private var notice: TaxNotice?
    @State private var confirmingFill = false
    @State private var assigning: Record?

    private var week: String { WorkforceWords.week(offset: weekOffset * 7) }

    var body: some View {
        List {
            if let notice { Section { TaxNoticeView(notice: notice) { self.notice = nil } } }
            Section {
                Picker("Site", selection: $site) {
                    ForEach(sites) { Text($0.string("name") ?? "").tag($0.string("code") ?? "") }
                }
                Picker("Week", selection: $weekOffset) {
                    Text("This week").tag(0)
                    Text("Next week").tag(1)
                    Text("In 2 weeks").tag(2)
                }
                .pickerStyle(.segmented)
            }
            switch rota {
            case .loaded(let r): content(r)
            case .failed(let error): Section { InlineErrorRow(error: error) { Task { await load() } } }
            default: if !site.isEmpty { Section { ProgressView() } }
            }
        }
        .task {
            if sites.isEmpty, let rows = try? await services.workforceAPI().sites() {
                sites = rows
                site = rows.first?.string("code") ?? ""
            }
        }
        .task(id: "\(site)|\(weekOffset)") { await load() }
        .wsRefreshable { await load() }
        .confirmationDialog("Fill this week with AI?", isPresented: $confirmingFill, titleVisibility: .visible) {
            Button("Fill the week") { Task { await fill() } }
        } message: {
            Text("Makes any missing shifts from the site's templates and fills each with the best person who breaks no rule. "
                 + "Nothing is published until you publish it.")
        }
        .sheet(item: $assigning) { shift in
            NavigationStack { ShiftAssignSheet(shift: shift) { notice = .success($0); Task { await load() } } }
        }
    }

    @ViewBuilder
    private func content(_ r: Record) -> some View {
        Section {
            LabeledContent("Hours on the rota", value: "\(r.string("rota_h") ?? "0") of \(r.string("contracted_h") ?? "0") contracted")
            LabeledContent("Without anyone", value: "\(r.int("open") ?? 0) shift(s)")
            Button("Fill with AI", systemImage: "sparkles") { confirmingFill = true }
            if r.bool("published") != true {
                Button("Publish the week", systemImage: "paperplane") { Task { await publish() } }
            } else {
                Label("Published", systemImage: "checkmark.circle").foregroundStyle(Tone.success.textColor)
            }
        }
        let shifts = r.records("shifts")
        ForEach(r.array("days").compactMap(\.stringValue), id: \.self) { day in
            let mine = shifts.filter { $0.string("day") == day }
            if !mine.isEmpty {
                Section(ShiftLine.day(day)) {
                    ForEach(mine) { s in
                        let people = s.records("people").filter { $0.string("status") == "assigned" }
                        HStack {
                            VStack(alignment: .leading) {
                                Text("\(s.string("start_time") ?? "")–\(s.string("end_time") ?? "") · \(s.string("line") ?? "")")
                                Text(people.isEmpty ? "Nobody yet" : people.compactMap { $0.string("name") }.joined(separator: ", "))
                                    .font(.wsCaption).foregroundStyle(people.isEmpty ? Tone.danger.textColor : .secondaryText)
                            }
                            Spacer()
                            if s.bool("published") != true { StatusBadge(text: "Draft", systemImage: "pencil", tone: .neutral) }
                            if people.isEmpty { Button("Assign") { assigning = s }.buttonStyle(.bordered) }
                        }
                    }
                }
            }
        }
    }

    private func load() async {
        guard !site.isEmpty else { return }
        do { rota = .loaded(try await services.workforceAPI().rota(site: site, week: week)) } catch { rota = .failed(error.asAPIError) }
    }

    private func fill() async {
        do {
            let r = try await services.workforceAPI().fillWeek(site: site, week: week)
            notice = .success(r.string("text") ?? "Filled.")
            await load()
        } catch { notice = .error(error) }
    }

    private func publish() async {
        do {
            let r = try await services.workforceAPI().publishWeek(site: site, week: week)
            notice = .success(r.string("text") ?? "Published.")
            await load()
        } catch { notice = .error(error) }
    }
}

struct ShiftAssignSheet: View {
    let shift: Record
    var done: (String) -> Void
    @Environment(\.services) private var services
    @Environment(\.dismiss) private var dismiss
    @State private var people: LoadState<[Record]> = .idle
    @State private var error: APIError?

    var body: some View {
        List {
            Section { ShiftLine(shift: shift) }
            if let error { Section { InlineErrorRow(error: error) } }
            Section {
                switch people {
                case .loaded(let rows):
                    if rows.isEmpty { Text("Nobody is free without breaking a rule.") }
                    ForEach(rows) { p in
                        Button { Task { await assign(p) } } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(p.string("name") ?? "").font(.wsBody.weight(.medium))
                                Text(p.array("why").compactMap(\.stringValue).joined(separator: " · ")).font(.wsCaption).foregroundStyle(.secondaryText)
                            }
                        }
                    }
                case .failed(let e): InlineErrorRow(error: e)
                default: ProgressView()
                }
            } header: { Text("Best first") }
        }
        .navigationTitle("Who can work it")
        .toolbar { ToolbarItem(placement: .wsCancel) { Button("Cancel") { dismiss() } } }
        .task {
            guard let uuid = shift.string("uuid") else { return }
            do { people = .loaded(try await services.workforceAPI().candidates(shift: uuid)) } catch { people = .failed(error.asAPIError) }
        }
    }

    private func assign(_ person: Record) async {
        guard let shift = shift.string("uuid"), let staff = person.string("staff_uuid") else { return }
        do {
            _ = try await services.workforceAPI().assign(shift: shift, staff: staff)
            done("\(person.string("name") ?? "They") will work it.")
            dismiss()
        } catch { self.error = error.asAPIError }
    }
}

// MARK: - Reports

struct WorkforceReportsView: View {
    @Environment(\.services) private var services
    @State private var budget: LoadState<[Record]> = .idle
    @State private var board: [Record] = []
    @State private var timesheet: [Record] = []

    var body: some View {
        List {
            Section("This week: hours against contract") {
                switch budget {
                case .loaded(let rows):
                    ForEach(rows, id: \.id) { r in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(r.string("name") ?? "")
                                Spacer()
                                Text(r.int("fill_pct").map { "\($0)%" } ?? "—").font(.wsBody.weight(.semibold))
                            }
                            ProgressView(value: min(Double(r.int("fill_pct") ?? 0), 100), total: 100)
                                .tint((r.int("fill_pct") ?? 0) < 95 ? .orange : .green)
                            Text("\(r.string("filled_h") ?? "0") of \(r.string("contracted_h") ?? "0") h · \(r.int("open") ?? 0) open")
                                .font(.wsCaption).foregroundStyle(.secondaryText)
                        }
                    }
                case .failed(let e): InlineErrorRow(error: e)
                default: ProgressView()
                }
            }
            if !board.isEmpty {
                Section("Last 4 weeks, by area") {
                    ForEach(board, id: \.id) { r in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(r.string("area") ?? "").font(.wsBody.weight(.medium))
                            Text("\(r.string("on_time_pct") ?? "0")% on time · \(r.string("late_pct") ?? "0")% late · "
                                 + "\(r.string("noshow_pct") ?? "0")% no-show · \(r.string("self_punch_pct") ?? "0")% punched on their phone")
                                .font(.wsCaption).foregroundStyle(.secondaryText)
                        }
                    }
                }
            }
            if !timesheet.isEmpty {
                Section {
                    ForEach(timesheet, id: \.id) { r in
                        LabeledContent(r.string("name") ?? "",
                                       value: "\(r.string("scheduled_h") ?? "0") h rota · \(r.string("actual_h") ?? "0") h punched")
                    }
                } header: { Text("Timesheet this week") } footer: {
                    Text("Rota hours are what's paid; punched hours are what was worked. They're kept apart.")
                }
            }
        }
        .task { await load() }
        .wsRefreshable { await load() }
    }

    private func load() async {
        let api = services.workforceAPI()
        let week = WorkforceWords.week()
        do { budget = .loaded(try await api.budget(week: week)) } catch { budget = .failed(error.asAPIError) }
        board = (try? await api.leaderboard()) ?? []
        timesheet = (try? await api.timesheet(week: week)) ?? []
    }
}
