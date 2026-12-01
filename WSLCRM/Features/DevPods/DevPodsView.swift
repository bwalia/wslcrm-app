import SwiftUI
import UIKit

/// The three parts of Dev Pods (web: the tabs under its header).
enum DevPodsTab: String, CaseIterable, Identifiable, Sendable {
    case projects, sessions, time
    var id: String { rawValue }
    var label: String {
        switch self {
        case .projects: "Projects"
        case .sessions: "My sessions"
        case .time: "Time drafts"
        }
    }
}

/// Dev Pods (web `/dashboard/dev-pods`, `/sessions`, `/time`): the projects you can use, your terminal sessions and the
/// time drafted from them. The editor and terminals themselves are web pages on a computer, so the app says where they
/// open and lets you copy the address; it never opens them.
struct DevPodsView: View {
    @State var tab: DevPodsTab

    var body: some View {
        Group {
            switch tab {
            case .projects: DevPodProjectsList()
            case .sessions: DevPodSessionsList()
            case .time: DevPodTimeList()
            }
        }
        .navigationTitle("Dev Pods")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .top, spacing: 0) {
            Picker("Show", selection: $tab) {
                ForEach(DevPodsTab.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.segmented)
            .frame(maxWidth: 520)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
            .background(.bar, ignoresSafeAreaEdges: [])
            .accessibilityIdentifier("devpods.tab")
        }
    }

    /// Where a project's editor and terminals open, in plain words (no button: they're web pages).
    nonisolated static let whereTerminalsOpen = "Editors and terminals open in a web browser on a computer, at the project’s address."
}

// MARK: - Projects

private struct DevPodProjectsList: View {
    @Environment(\.services) private var services
    @State private var state: LoadState<[DevPod]> = .idle
    @State private var feedback: Feedback = .none
    @State private var busy: String?
    /// devpods.create (the server's `meta.can_create`): New project shows.
    @State private var canCreate = false
    @State private var creating = false

    private var api: DevPodsAPI { DevPodsAPI(services) }

    var body: some View {
        List {
            Section {
                Text("A development environment per project, on a volume that’s kept when it stops. "
                     + DevPodsView.whereTerminalsOpen + " Copy it from the project’s menu.")
                    .font(.wsSubheadline).foregroundStyle(.secondaryText)
            }
            FeedbackSection(feedback: feedback)
            switch state {
            case .idle, .loading:
                Section { ForEach(0..<3, id: \.self) { _ in SkeletonRow() } }
            case .failed(let error):
                Section { InlineErrorRow(error: error) { Task { await load() } } }
            case .loaded(let pods) where pods.isEmpty:
                Section {
                    ContentUnavailableView {
                        Label("No dev projects yet", systemImage: "chevron.left.forwardslash.chevron.right")
                    } description: {
                        // What they can do: make one (devpods.create), or be added to one.
                        Text(canCreate ? "Make one with New project: you’ll be its owner, and it appears here."
                             : "You see the projects you’re a member of. Ask a project’s owner to add you to it: it then appears here.")
                    } actions: {
                        if canCreate {
                            Button("New project", systemImage: "plus") { creating = true }
                                .buttonStyle(.borderedProminent)
                                .accessibilityIdentifier("devpods.new.empty")
                        }
                    }
                }
            case .loaded(let pods):
                Section { ForEach(pods) { row($0) } }
            }
        }
        .wsDetailList()
        .wsRefreshable { await load() }
        .toolbar {
            if canCreate {
                ToolbarItem(placement: .primaryAction) {
                    Button("New project", systemImage: "plus") { creating = true }.accessibilityIdentifier("devpods.new")
                }
            }
        }
        .sheet(isPresented: $creating) {
            DevPodCreateSheet(api: api) { name, started in
                feedback = .done(started ? "\(name) made, and starting: it’s ready in a minute or two. You’re its owner."
                                 : "\(name) made. You’re its owner: Start it when you need it.")
                Task { await load() }
            }
        }
        .task {
            await load()
            // Follow the controller as it starts or stops a pod, as the web's page does.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(10))
                if Task.isCancelled { break }
                await load()
            }
        }
    }

    private func row(_ pod: DevPod) -> some View {
        let state = pod.state
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(pod.name).font(.wsHeadline)
                StatusBadge(text: state.label, systemImage: state.systemImage, tone: state.tone)
                Spacer(minLength: 0)
                if let address = pod.address {
                    Menu {
                        Button { copy(address) } label: { Label("Copy the address", systemImage: "doc.on.doc") }
                        ShareLink(item: address) { Label("Share the address", systemImage: "square.and.arrow.up") }
                    } label: {
                        Image(systemName: "ellipsis.circle").font(.title3).frame(minWidth: 36, minHeight: 36)
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .accessibilityLabel("More for \(pod.name)")
                }
            }
            if let address = pod.address {
                Text(address).font(.wsFootnote.monospaced()).foregroundStyle(.secondaryText).textSelection(.enabled)
            }
            Text(pod.summary).font(.wsFootnote).foregroundStyle(.secondaryText)
            if let message = pod.observedMessage {
                Text(message).font(.wsFootnote).foregroundStyle(.secondaryText).fixedSize(horizontal: false, vertical: true)
            }
            if !pod.isArchived {
                Button { Task { await run(pod, start: !pod.isOn) } } label: {
                    if busy == pod.id { ProgressView() } else { Text(pod.isOn ? "Stop" : "Start").frame(minWidth: 60) }
                }
                .buttonStyle(.bordered)
                .tint(pod.isOn ? .secondary : .accentColor)
                .disabled(busy != nil)
                .accessibilityIdentifier("devpods.run.\(pod.slug)")
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("devpods.project.\(pod.slug)")
    }

    private func copy(_ address: String) {
        UIPasteboard.general.string = address
        feedback = .done("Address copied. Open it in a web browser on a computer.")
    }

    private func load() async {
        if state.value == nil { state = .loading }
        do {
            let loaded = try await api.projects()
            canCreate = loaded.canCreate
            state = .loaded(loaded.pods)
        } catch {
            let apiError = error.asAPIError
            if case .cancelled = apiError { return }
            if state.value == nil { state = .failed(apiError) } else { feedback = .failed(apiError) }
        }
    }

    private func run(_ pod: DevPod, start: Bool) async {
        busy = pod.id
        defer { busy = nil }
        let done = start ? "Starting \(pod.name). It’s ready in a minute or two." : "Stopping \(pod.name). Its files are kept."
        if await perform($feedback, done: done, { try await api.run(pod, start: start) }) { await load() }
    }
}

/// New project (web: the "New dev project" dialog). The person becomes its owner.
private struct DevPodCreateSheet: View {
    let api: DevPodsAPI
    let made: (_ name: String, _ started: Bool) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var new = NewDevPod()
    @State private var saving = false
    @State private var feedback: Feedback = .none
    @State private var tried = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name, e.g. OpsAPI", text: $new.name).accessibilityIdentifier("devpods.new.name")
                } footer: {
                    Text("One pod per project, with its own storage. Each member gets their own editor, terminal and home in it.")
                }
                Section {
                    TextField("Made from the name", text: $new.slug)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                } header: {
                    Text("Web address (optional)")
                } footer: {
                    Text("The first part of the project’s address. It can’t change later, and is never used again.")
                }
                Section {
                    TextField("https://github.com/your-org/your-repo", text: $new.repos, axis: .vertical)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .lineLimit(2...5)
                } header: {
                    Text("Repositories (optional)")
                } footer: {
                    Text("One address a line, starting with https:// or git@.")
                }
                Section {
                    Picker("Size for each member", selection: $new.size) {
                        ForEach(NewDevPod.sizes, id: \.code) { Text($0.label).tag($0.code) }
                    }
                    LabeledContent("Stop when idle for") {
                        HStack {
                            TextField("60", text: $new.idleMinutes)
                                .keyboardType(.numberPad)
                                .multilineTextAlignment(.trailing)
                                .frame(maxWidth: 90)
                            Text("minutes").foregroundStyle(.secondaryText)
                        }
                    }
                    Toggle("Start it now", isOn: $new.start)
                } footer: {
                    Text("0 minutes: it never stops by itself.")
                }
                if tried, let problem = new.problem {
                    Section { Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(Tone.danger.textColor) }
                }
                FeedbackSection(feedback: feedback)
            }
            .navigationTitle("New project")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .wsCancel) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button { Task { await save() } } label: { if saving { ProgressView() } else { Text("Create") } }
                        .disabled(saving || new.name.trimmedOrNil == nil)
                        .accessibilityIdentifier("devpods.new.create")
                }
            }
            .interactiveDismissDisabled(saving)
        }
        .wsMacSheetSize(width: 560, height: 640)
    }

    private func save() async {
        tried = true
        guard new.problem == nil else { return }
        saving = true
        defer { saving = false }
        if await perform($feedback, done: "", { try await api.create(new) }) {
            made(new.name.trimmingCharacters(in: .whitespacesAndNewlines), new.start)
            dismiss()
        }
    }
}

// MARK: - My sessions

private enum SessionSheet: Identifiable {
    case rename(DevPodSession)
    case task(DevPodSession)
    case devices(DevPodSession?)

    var id: String {
        switch self {
        case .rename(let s): "rename-\(s.id)"
        case .task(let s): "task-\(s.id)"
        case .devices(let s): "devices-\(s?.id ?? "all")"
        }
    }
}

private struct DevPodSessionsList: View {
    @Environment(\.services) private var services
    @State private var state: LoadState<[DevPodSession]> = .idle
    @State private var feedback: Feedback = .none
    @State private var showEnded = false
    @State private var sheet: SessionSheet?
    @State private var ending: DevPodSession?

    private var api: DevPodsAPI { DevPodsAPI(services) }

    var body: some View {
        List {
            Section {
                Toggle("Show ended sessions", isOn: $showEnded).accessibilityIdentifier("devpods.showEnded")
            } footer: {
                Text("Your terminal sessions in your dev pods. They keep running when you close the browser; after a pod "
                     + "restarts they come back with their output. " + DevPodsView.whereTerminalsOpen
                     + " Copy a session’s address from its menu.")
            }
            FeedbackSection(feedback: feedback)
            switch state {
            case .idle, .loading:
                Section { ForEach(0..<3, id: \.self) { _ in SkeletonRow() } }
            case .failed(let error):
                Section { InlineErrorRow(error: error) { Task { await load() } } }
            case .loaded(let sessions) where sessions.isEmpty:
                Section {
                    ContentUnavailableView("No sessions yet", systemImage: "terminal",
                                           description: Text("Open one of your projects on a computer and start a terminal: it "
                                                             + "appears here within a minute. Not in a project yet? Ask its "
                                                             + "owner to add you."))
                }
            case .loaded(let sessions):
                Section { ForEach(sessions) { row($0) } }
            }
        }
        .wsDetailList()
        .wsRefreshable { await load() }
        .task(id: showEnded) { await load() }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { sheet = .devices(nil) } label: { Label("Where my sessions were opened", systemImage: "clock.arrow.circlepath") }
                    .help("Every device that opened one of your sessions")
                    .accessibilityIdentifier("devpods.attachHistory")
            }
        }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .rename(let session):
                DevPodRenameSheet(session: session) { title in
                    await perform($feedback, done: title.trimmedOrNil == nil ? "Title removed." : "Renamed to “\(title)”.") {
                        try await api.rename(session, title: title)
                    }
                } done: { Task { await load() } }
            case .task(let session):
                DevPodTaskPicker(session: session) { task in
                    let ok = await perform($feedback, done: task == nil ? "Unlinked from its task."
                                                                         : "Linked: its time now drafts against that task.") {
                        try await api.link(session, task: task?.id)
                    }
                    if ok { await load() }
                    return ok
                }
            case .devices(let session):
                DevPodAttachesSheet(session: session)
            }
        }
        .confirmationDialog("End \(ending?.shownName ?? "this session")?", isPresented: Binding(
            get: { ending != nil }, set: { if !$0 { ending = nil } }), titleVisibility: .visible, presenting: ending) { session in
            Button("End session", role: .destructive) { Task { await end(session) } }
        } message: { _ in
            Text("Everything running in it stops. Its output isn’t kept.")
        }
    }

    private func row(_ session: DevPodSession) -> some View {
        let state = session.state
        return HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(session.shownName).font(.wsHeadline)
                    if session.title != nil { Text(session.name).font(.wsCaption.monospaced()).foregroundStyle(.secondaryText) }
                }
                HStack(spacing: 6) {
                    StatusBadge(text: state.label, systemImage: "terminal", tone: state.tone)
                    if session.pendingCommands > 0 { StatusBadge(text: "Change on its way", systemImage: "hourglass", tone: .info) }
                }
                Text(session.details).font(.wsFootnote).foregroundStyle(.secondaryText).fixedSize(horizontal: false, vertical: true)
                Text(session.task ?? "Not linked to a task").font(.wsFootnote)
                    .foregroundStyle(session.task == nil ? .secondaryText : .primary)
            }
            Spacer(minLength: 0)
            if !session.isEnded {
                Menu { actions(session) } label: {
                    Image(systemName: "ellipsis.circle").font(.title3).frame(minWidth: 36, minHeight: 36)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("More for \(session.shownName)")
                .accessibilityIdentifier("devpods.session.more.\(session.name)")
            }
        }
        .padding(.vertical, 2)
        .contextMenu { if !session.isEnded { actions(session) } }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("devpods.session.\(session.name)")
    }

    @ViewBuilder
    private func actions(_ session: DevPodSession) -> some View {
        Button { sheet = .rename(session) } label: { Label("Rename", systemImage: "pencil") }
        Button { sheet = .task(session) } label: {
            Label(session.task == nil ? "Link to a task" : "Change its task", systemImage: "link")
        }
        Button { sheet = .devices(session) } label: { Label("Devices that opened it", systemImage: "laptopcomputer.and.iphone") }
        if let address = session.terminalAddress {
            Button {
                UIPasteboard.general.string = address
                feedback = .done("The terminal’s address is copied. Open it in a web browser on a computer.")
            } label: { Label("Copy the terminal’s address", systemImage: "doc.on.doc") }
        }
        Divider()
        Button(role: .destructive) { ending = session } label: { Label("End session", systemImage: "stop.circle") }
    }

    private func load() async {
        if state.value == nil { state = .loading }
        do {
            state = .loaded(try await api.sessions(ended: showEnded))
        } catch {
            let apiError = error.asAPIError
            if case .cancelled = apiError { return }
            if state.value == nil { state = .failed(apiError) } else { feedback = .failed(apiError) }
        }
    }

    private func end(_ session: DevPodSession) async {
        var note: String?
        if await perform($feedback, done: "Ending it.", { note = try await api.end(session) }) {
            if let note { feedback = .done(note) }
            await load()
        }
    }
}

/// A session's title (shown in My sessions and its time drafts).
private struct DevPodRenameSheet: View {
    let session: DevPodSession
    let save: (String) async -> Bool
    let done: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var saving = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField(session.name, text: $title).accessibilityIdentifier("devpods.rename.title")
                } footer: {
                    Text("Shown here and in your time drafts. The session keeps its name (\(session.name)) in the pod.")
                }
            }
            .navigationTitle("Session title")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .wsCancel) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        Task {
                            saving = true
                            let ok = await save(title)
                            saving = false
                            if ok { done(); dismiss() }
                        }
                    }
                    .disabled(saving || title.count > 120)
                }
            }
            .onAppear { title = session.title ?? "" }
        }
        .presentationDetents([.medium])
        .wsMacSheetSize(width: 460, height: 260)
    }
}

/// Link a session to a task (`/api/v2/devpod-tasks`: tasks in projects the person may see), or unlink it.
private struct DevPodTaskPicker: View {
    let session: DevPodSession
    let link: (DevPodTaskOption?) async -> Bool
    @Environment(\.services) private var services
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var state: LoadState<[DevPodTaskOption]> = .idle
    @State private var saving = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Time worked in this session goes into a draft timesheet entry for the task; you confirm it under Time drafts.")
                        .font(.wsSubheadline).foregroundStyle(.secondaryText)
                    if let task = session.task {
                        Button(role: .destructive) { Task { await choose(nil) } } label: {
                            Label("Unlink \(task)", systemImage: "link.badge.plus")
                        }
                        .disabled(saving)
                    }
                }
                switch state {
                case .idle, .loading:
                    Section { ProgressView().frame(maxWidth: .infinity) }
                case .failed(let error):
                    Section { InlineErrorRow(error: error) { Task { await load() } } }
                case .loaded(let tasks) where tasks.isEmpty:
                    Section {
                        ContentUnavailableView(search.isEmpty ? "No tasks to link" : "No tasks found", systemImage: "checklist",
                                               description: Text("You can link tasks in the projects you’re a member of."))
                    }
                case .loaded(let tasks):
                    Section("Tasks") {
                        ForEach(tasks) { task in
                            Button { Task { await choose(task) } } label: {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(task.label).font(.wsBody).foregroundStyle(.primary)
                                    if let project = task.project { Text(project).font(.wsFootnote).foregroundStyle(.secondaryText) }
                                }
                            }
                            .disabled(saving)
                        }
                    }
                }
            }
            .wsSheetSearchable(text: $search, prompt: "Title or number")
            .navigationTitle("Link to a task")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .wsCancel) { Button("Cancel") { dismiss() } } }
            .task(id: search) {
                if !search.isEmpty { try? await Task.sleep(for: .milliseconds(250)) }
                guard !Task.isCancelled else { return }
                await load()
            }
        }
        .wsMacSheetSize(width: 520, height: 560)
    }

    private func load() async {
        if state.value == nil { state = .loading }
        do {
            state = .loaded(try await DevPodsAPI(services).tasks(search))
        } catch {
            let apiError = error.asAPIError
            if case .cancelled = apiError { return }
            state = .failed(apiError)
        }
    }

    private func choose(_ task: DevPodTaskOption?) async {
        saving = true
        defer { saving = false }
        if await link(task) { dismiss() }
    }
}

/// The devices that opened a session (or any of the person's sessions): device, address, typing or watching, and when.
private struct DevPodAttachesSheet: View {
    let session: DevPodSession?
    @Environment(\.services) private var services
    @Environment(\.dismiss) private var dismiss
    @State private var state: LoadState<[DevPodAttach]> = .idle

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text("Every time a device opened \(session == nil ? "one of your sessions" : "this session"): the device, "
                         + "its address, typing or watching, and for how long.")
                        .font(.wsSubheadline).foregroundStyle(.secondaryText)
                }
                switch state {
                case .idle, .loading:
                    Section { ProgressView().frame(maxWidth: .infinity) }
                case .failed(let error):
                    Section { InlineErrorRow(error: error) { Task { await load() } } }
                case .loaded(let rows) where rows.isEmpty:
                    Section { Text("Nothing yet.").foregroundStyle(.secondaryText) }
                case .loaded(let rows):
                    Section {
                        ForEach(Array(rows.enumerated()), id: \.offset) { _, attach in
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Label(attach.device, systemImage: attach.watching ? "eye" : "keyboard").font(.wsHeadline)
                                    Spacer()
                                    Text(attach.watching ? "Watching" : "Typing").font(.wsCaption).foregroundStyle(.secondaryText)
                                }
                                Text([session == nil ? attach.session : nil, attach.address].compactMap { $0 }.joined(separator: " · "))
                                    .font(.wsFootnote.monospaced()).foregroundStyle(.secondaryText)
                                Text("\(Formatters.dateTime(attach.startedAt) ?? "—") until "
                                     + (attach.endedAt.flatMap(Formatters.dateTime) ?? "now (still open)"))
                                    .font(.wsFootnote).foregroundStyle(.secondaryText)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                }
            }
            .navigationTitle(session.map { "Devices that opened \($0.shownName)" } ?? "Where my sessions were opened")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task { await load() }
        }
        .wsMacSheetSize(width: 560, height: 560)
    }

    private func load() async {
        if state.value == nil { state = .loading }
        do {
            state = .loaded(try await DevPodsAPI(services).attaches(session))
        } catch {
            let apiError = error.asAPIError
            if case .cancelled = apiError { return }
            state = .failed(apiError)
        }
    }
}

// MARK: - Time drafts

private struct DevPodTimeList: View {
    @Environment(\.services) private var services
    @State private var state: LoadState<[DevPodTimeDraft]> = .idle
    @State private var feedback: Feedback = .none
    @State private var showDone = false

    private var api: DevPodsAPI { DevPodsAPI(services) }

    var body: some View {
        List {
            Section {
                Toggle("Show confirmed and dismissed", isOn: $showDone).accessibilityIdentifier("devpods.showDone")
            } footer: {
                Text("One draft per project, task and day. Counted: minutes in which you typed in a terminal, an agent in one of "
                     + "your sessions printed output, or you used the editor. Gaps shorter than 10 minutes count as work; longer "
                     + "ones don’t. What you type is never recorded. Confirm a draft to add it to your draft timesheet for that "
                     + "day; you submit timesheets yourself. Days are UTC.")
            }
            FeedbackSection(feedback: feedback)
            switch state {
            case .idle, .loading:
                Section { ForEach(0..<3, id: \.self) { _ in SkeletonRow() } }
            case .failed(let error):
                Section { InlineErrorRow(error: error) { Task { await load() } } }
            case .loaded(let drafts) where drafts.isEmpty:
                Section {
                    ContentUnavailableView("No time drafts", systemImage: "clock",
                                           description: Text("No time drafts in the last 14 days. They appear here after you work "
                                                             + "in one of your projects’ terminals or editor."))
                }
            case .loaded(let drafts):
                ForEach(DevPodTimeDraft.days(drafts), id: \.day) { day in
                    Section {
                        ForEach(day.drafts) { draft in
                            DevPodDraftRow(draft: draft, confirm: confirm, dismiss: dismiss)
                                .id("\(draft.id)-\(draft.status)-\(draft.minutes)-\(draft.description)")
                        }
                    } header: {
                        Text("\(Self.dayTitle(day.day)) · \(DevPodTimeDraft.hoursAndMinutes(day.minutes))")
                    }
                }
            }
        }
        .wsDetailList()
        .wsRefreshable { await load() }
        .task(id: showDone) { await load() }
    }

    static func dayTitle(_ day: String) -> String {
        CalendarDay(string: day).flatMap { Formatters.day($0.date()) } ?? day
    }

    private func load() async {
        if state.value == nil { state = .loading }
        do {
            state = .loaded(try await api.drafts(all: showDone))
        } catch {
            let apiError = error.asAPIError
            if case .cancelled = apiError { return }
            if state.value == nil { state = .failed(apiError) } else { feedback = .failed(apiError) }
        }
    }

    private func confirm(_ draft: DevPodTimeDraft, minutes: Int, description: String) async {
        if await perform($feedback, done: "Added to your draft timesheet for \(Self.dayTitle(draft.day)).", {
            try await api.confirm(draft, minutes: minutes, description: description)
        }) { await load() }
    }

    private func dismiss(_ draft: DevPodTimeDraft) async {
        if await perform($feedback, done: "Dismissed. It won’t go on your timesheet.", { try await api.dismiss(draft) }) {
            await load()
        }
    }
}

/// One draft: the project, task and what was counted; minutes and a description to check, then Confirm or Dismiss.
private struct DevPodDraftRow: View {
    let draft: DevPodTimeDraft
    let confirm: (DevPodTimeDraft, Int, String) async -> Void
    let dismiss: (DevPodTimeDraft) async -> Void
    @State private var minutes = ""
    @State private var description = ""
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(draft.projectName).font(.wsHeadline)
                switch draft.status {
                case "confirmed": StatusBadge(text: "Confirmed", systemImage: "checkmark.circle.fill", tone: .success)
                case "dismissed": StatusBadge(text: "Dismissed", systemImage: "xmark.circle", tone: .neutral)
                default: if draft.edited { StatusBadge(text: "Edited", systemImage: "pencil", tone: .info) }
                }
            }
            Text(draft.task ?? "No task").font(.wsSubheadline).foregroundStyle(draft.task == nil ? .secondaryText : .primary)
            Text(draft.counted).font(.wsFootnote).foregroundStyle(.secondaryText).fixedSize(horizontal: false, vertical: true)
            if draft.isDraft {
                LabeledContent("Minutes") {
                    TextField("Minutes", text: $minutes)
                        .keyboardType(.numberPad)
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 100)
                        .accessibilityIdentifier("devpods.draft.minutes")
                }
                TextField("What you worked on (optional)", text: $description, axis: .vertical)
                    .lineLimit(1...4)
                    .accessibilityIdentifier("devpods.draft.description")
                if DevPodTimeDraft.minutes(minutes) == nil {
                    Text("Minutes are a whole number from 0 to 1440.").font(.wsFootnote).foregroundStyle(Tone.warning.textColor)
                }
                HStack(spacing: 10) {
                    Button {
                        guard let n = DevPodTimeDraft.minutes(minutes) else { return }
                        Task { busy = true; await confirm(draft, n, description); busy = false }
                    } label: {
                        Text("Confirm").frame(minWidth: 70)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(busy || (DevPodTimeDraft.minutes(minutes) ?? 0) == 0)
                    .accessibilityIdentifier("devpods.draft.confirm")
                    Button {
                        Task { busy = true; await dismiss(draft); busy = false }
                    } label: {
                        Text("Dismiss")
                    }
                    .buttonStyle(.bordered)
                    .disabled(busy)
                    if busy { ProgressView() }
                }
            } else {
                Text(DevPodTimeDraft.hoursAndMinutes(draft.minutes) + (draft.status == "confirmed" ? " · on your timesheet" : ""))
                    .font(.wsFootnote).foregroundStyle(.secondaryText)
            }
        }
        .padding(.vertical, 4)
        .onAppear {
            minutes = String(draft.minutes)
            description = draft.description
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("devpods.draft.\(draft.id)")
    }
}
