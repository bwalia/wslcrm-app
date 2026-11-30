import SwiftUI

// MARK: - List

@MainActor
@Observable
final class ServiceRequestsListViewModel {
    enum Filter: String, CaseIterable, Identifiable {
        case open, all, new, triaged, assigned
        case inProgress = "in_progress"
        case onHold = "on_hold"
        case resolved, closed, rejected, duplicate

        var id: String { rawValue }
        var title: String { self == .open ? "Open" : self == .all ? "All" : Formatters.humanize(rawValue) }
    }

    var filter: Filter = .open
    var search = ""
    /// low / normal / high / urgent; nil: any.
    var priority: String?
    /// Only requests that missed their response or fix target.
    var slaBreached = false
    private(set) var items: [ServiceRequest] = []
    private(set) var state: LoadState<Void> = .idle
    private(set) var lastPage: Page<ServiceRequest>?
    private(set) var pageError: APIError?
    private(set) var isLoadingMore = false
    private let api: FieldServiceAPI

    init(api: FieldServiceAPI) {
        self.api = api
    }

    func load() async {
        if items.isEmpty { state = .loading }
        do {
            let page = try await api.serviceRequests(status: filter.rawValue, search: search, page: 1,
                                                     priority: priority, slaBreached: slaBreached)
            items = page.items
            lastPage = page
            pageError = nil
            state = .loaded(())
        } catch {
            let apiError = error.asAPIError
            if case .cancelled = apiError { return }
            if items.isEmpty { state = .failed(apiError) } else { pageError = apiError }
        }
    }

    func remove(_ uuid: String) {
        items.removeAll { $0.uuid == uuid }
    }

    func loadMoreIfNeeded(_ item: ServiceRequest) async {
        guard let lastPage, lastPage.hasMore, !isLoadingMore, item.id == items.last?.id else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        do {
            let page = try await api.serviceRequests(status: filter.rawValue, search: search, page: lastPage.page + 1,
                                                     priority: priority, slaBreached: slaBreached)
            let known = Set(items.map(\.id))
            items += page.items.filter { !known.contains($0.id) }
            self.lastPage = page
        } catch {
            pageError = error.asAPIError
        }
    }
}

struct ServiceRequestsListView: View {
    @Environment(\.services) private var services
    @Environment(SessionStore.self) private var session
    @State private var model: ServiceRequestsListViewModel?
    @State private var creating = false
    @State private var deleting: ServiceRequest?
    @State private var notice: String?
    @State private var deleteError: APIError?
    /// The Mac's open request, beside the list.
    @State private var macSelection: String?

    var body: some View {
        Group {
            if let model {
                content(model)
            } else {
                SkeletonList()
            }
        }
        .navigationTitle("Service requests")
        .toolbar {
            if session.policy.canCreateServiceRequest {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("New request", systemImage: "plus") { creating = true }
                        .accessibilityIdentifier("requests.new")
                }
            }
        }
        .sheet(isPresented: $creating) {
            ServiceRequestFormSheet(request: nil) { _ in
                Task { await model?.load() }
            }
        }
        .onAppear {
            if model == nil { model = ServiceRequestsListViewModel(api: services.fieldService) }
        }
    }

    /// The requests: links on iPhone and iPad; on the Mac rows that select (the request opens beside the list).
    @ViewBuilder
    private func rows(_ model: ServiceRequestsListViewModel, selecting: Bool) -> some View {
        if let notice {
            Label(notice, systemImage: "checkmark.circle.fill").foregroundStyle(Tone.success.textColor)
        }
        if let deleteError { InlineErrorRow(error: deleteError) }
        ForEach(model.items) { request in
            Group {
                if selecting {
                    ServiceRequestRow(request: request).tag(request.uuid)
                } else {
                    NavigationLink(value: ServiceRequestRoute(uuid: request.uuid)) { ServiceRequestRow(request: request) }
                }
            }
            .accessibilityIdentifier("requests.row.\(request.title)")
            .task { await model.loadMoreIfNeeded(request) }
            .swipeActions(allowsFullSwipe: false) {
                if session.permissions.can(.delete, .fsServiceRequests) {
                    Button("Delete", role: .destructive) { deleting = request }
                }
            }
        }
        if model.isLoadingMore { HStack { Spacer(); ProgressView(); Spacer() } }
        if let error = model.pageError {
            InlineErrorRow(error: error) { Task { await model.load() } }
        }
    }

    private func content(_ model: ServiceRequestsListViewModel) -> some View {
        @Bindable var model = model
        return Group {
            if MacSupport.isMac {
                MacListDetail(selection: $macSelection, ids: model.items.map(\.uuid)) {
                    List(selection: $macSelection) { rows(model, selecting: true) }.listStyle(.plain)
                } pane: { ServiceRequestDetailView(requestUuid: $0) }
            } else {
                List { rows(model, selecting: false) }
            }
        }
        .listStyle(.plain)
        .overlay {
            switch model.state {
            case .idle:
                SkeletonList()
            case .loading where model.items.isEmpty:
                SkeletonList()
            case .failed(let error) where model.items.isEmpty:
                ErrorStateView(error: error) { Task { await model.load() } }
            case .loaded where model.items.isEmpty:
                ContentUnavailableView("No service requests", systemImage: "exclamationmark.bubble",
                                       description: Text(model.filter == .open ? "Nothing open right now." : "Try another filter."))
            default:
                EmptyView()
            }
        }
        .searchable(text: $model.search, prompt: "Number, title, customer")
        .wsRefreshable { await model.load() }
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Menu {
                    Picker("Status", selection: $model.filter) {
                        ForEach(ServiceRequestsListViewModel.Filter.allCases) { Text($0.title).tag($0) }
                    }
                    Picker("Priority", selection: $model.priority) {
                        Text("Any priority").tag(String?.none)
                        ForEach(ModuleCatalog.jobPriorityChoices) { Text($0.label).tag(Optional($0.value)) }
                    }
                    Toggle("Missed a target", isOn: $model.slaBreached)
                } label: {
                    Label("Filter", systemImage: model.filter == .open && model.priority == nil && !model.slaBreached
                          ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                }
                .accessibilityIdentifier("requests.filter")
            }
        }
        .confirmationDialog("Delete this request?", isPresented: .init(get: { deleting != nil },
                                                                      set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { request in
            Button("Delete “\(request.title)”", role: .destructive) {
                Task {
                    do {
                        try await services.fieldService.deleteServiceRequest(request.uuid)
                        model.remove(request.uuid)
                        notice = "Request deleted."
                        deleteError = nil
                    } catch {
                        deleteError = error.asAPIError
                    }
                }
            }
        } message: { _ in
            Text("This can't be undone. Close or reject it instead to keep a record.")
        }
        .task(id: "\(model.filter.rawValue)|\(model.search)|\(model.priority ?? "")|\(model.slaBreached)") {
            if !model.items.isEmpty { try? await Task.sleep(for: .milliseconds(350)) }
            guard !Task.isCancelled else { return }
            await model.load()
        }
    }
}

struct ServiceRequestRow: View {
    let request: ServiceRequest

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(request.requestNumber)
                    .font(.wsSubheadline.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.secondaryText)
                if request.priority == .urgent || request.priority == .high {
                    request.priority.badge
                }
                Spacer()
                request.status.badge
            }
            Text(request.title).font(.wsHeadline).lineLimit(2)
            if let customer = request.customerName {
                Label(customer, systemImage: "person").font(.wsSubheadline)
            }
            HStack(spacing: 12) {
                Label(Formatters.humanize(request.channel), systemImage: "phone.arrow.down.left")
                if request.slaBreached {
                    Label("Missed its target", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(Tone.danger.textColor)
                }
                if let created = request.createdAt {
                    Text(Formatters.relative(created) ?? "")
                }
            }
            .font(.wsFootnote)
            .foregroundStyle(.secondaryText)
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Detail

@MainActor
@Observable
final class ServiceRequestDetailViewModel {
    let uuid: String
    private(set) var state: LoadState<ServiceRequestDetail> = .idle
    private(set) var busy = false
    var actionError: APIError?
    var convertedJobUuid: String?
    /// The job was made but the request's site couldn't be put on it: offered again before opening the job.
    var unlinkedSite: (job: String, site: String, error: APIError)?
    private let api: FieldServiceAPI

    init(uuid: String, api: FieldServiceAPI) {
        self.uuid = uuid
        self.api = api
    }

    func load() async {
        if state.value == nil { state = .loading }
        do {
            state = .loaded(try await api.serviceRequest(uuid))
        } catch {
            let apiError = error.asAPIError
            if case .cancelled = apiError { return }
            if state.value == nil { state = .failed(apiError) } else { actionError = apiError }
        }
    }

    func setStatus(_ status: ServiceRequestStatus, resolutionNotes: String?) async {
        busy = true
        defer { busy = false }
        do {
            state = .loaded(try await api.setServiceRequestStatus(uuid, body: ServiceRequestStatusBody(
                status: status.rawValue, resolutionNotes: resolutionNotes?.isEmpty == false ? resolutionNotes : nil)))
        } catch {
            actionError = error.asAPIError
        }
    }

    func convert(_ body: ConvertToJobBody) async -> ConvertToJobResult? {
        busy = true
        defer { busy = false }
        do {
            let result = try await api.convertToJob(uuid, body: body, siteUuid: state.value?.request.siteUuid)
            await load()
            if let error = result.siteLinkError, let site = state.value?.request.siteUuid {
                unlinkedSite = (result.jobUuid, site, error)
            } else {
                convertedJobUuid = result.jobUuid
            }
            return result
        } catch {
            actionError = error.asAPIError
            return nil
        }
    }

    /// "Try again" on the site link; the job opens either way afterwards.
    func retrySiteLink() async {
        guard let pending = unlinkedSite else { return }
        unlinkedSite = nil
        busy = true
        defer { busy = false }
        do {
            try await api.setJobSite(pending.job, siteUuid: pending.site)
            convertedJobUuid = pending.job
        } catch {
            unlinkedSite = (pending.job, pending.site, error.asAPIError)
        }
    }

    func openJobWithoutSite() {
        convertedJobUuid = unlinkedSite?.job
        unlinkedSite = nil
    }

    func replace(_ detail: ServiceRequestDetail) {
        state = .loaded(detail)
    }
}

struct ServiceRequestDetailView: View {
    let requestUuid: String
    @Environment(\.services) private var services
    @State private var model: ServiceRequestDetailViewModel?

    var body: some View {
        Group {
            if let model {
                ServiceRequestDetailContent(model: model)
            } else {
                SkeletonList(rows: 3)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .shortLinkAction("/dashboard/field-service/requests/\(requestUuid)", title: "Service request")
        .onAppear {
            if model == nil { model = ServiceRequestDetailViewModel(uuid: requestUuid, api: services.fieldService) }
        }
    }
}

private struct ServiceRequestDetailContent: View {
    @Bindable var model: ServiceRequestDetailViewModel
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(SessionStore.self) private var session
    @Environment(\.services) private var services
    @State private var pendingStatus: ServiceRequestStatus?
    @State private var resolutionNotes = ""
    @State private var showingConvert = false
    @State private var editing = false
    @State private var openJob: JobRoute?
    @State private var confirmingDelete = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        Group {
            switch model.state {
            case .idle, .loading:
                SkeletonList(rows: 3)
            case .failed(let error):
                ErrorStateView(error: error) { Task { await model.load() } }
            case .loaded(let detail):
                loaded(detail)
            }
        }
        .navigationTitle(model.state.value?.request.requestNumber ?? "Request")
        .task { await model.load() }
        .wsRefreshable { await model.load() }
        .alert("Couldn't update the request", isPresented: .init(get: { model.actionError != nil }, set: { if !$0 { model.actionError = nil } }),
               presenting: model.actionError) { _ in
            Button("OK", role: .cancel) {}
        } message: { error in
            Text(error.localizedDescription)
        }
        .alert(pendingStatus?.actionTitle ?? "", isPresented: .init(get: { pendingStatus != nil }, set: { if !$0 { pendingStatus = nil } }),
               presenting: pendingStatus) { status in
            TextField("Resolution notes (optional)", text: $resolutionNotes)
            Button(status.actionTitle) {
                let notes = resolutionNotes
                resolutionNotes = ""
                Task { await model.setStatus(status, resolutionNotes: notes) }
            }
            Button("Cancel", role: .cancel) {}
        }
        .sheet(isPresented: $showingConvert) {
            if let detail = model.state.value {
                AssignConvertToJobSheet(request: detail.request) { body in await model.convert(body) }
            }
        }
        .alert("The job was made, but its site wasn't set",
               isPresented: .init(get: { model.unlinkedSite != nil && !showingConvert }, set: { _ in }),
               presenting: model.unlinkedSite?.error) { _ in
            Button("Try again") { Task { await model.retrySiteLink() } }
            Button("Open the job", role: .cancel) { model.openJobWithoutSite() }
        } message: { error in
            Text("\(error.plainMessage) You can also set the site later from the job (Edit job details).")
        }
        .sheet(isPresented: $editing) {
            if let detail = model.state.value {
                ServiceRequestFormSheet(request: detail.request) { updated in model.replace(updated) }
            }
        }
        .toolbar {
            if session.policy.canUpdateServiceRequests, model.state.value != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Edit") { editing = true }
                        .accessibilityIdentifier("request.edit")
                }
            }
            if session.permissions.can(.delete, .fsServiceRequests), model.state.value != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(role: .destructive) { confirmingDelete = true } label: { Label("Delete", systemImage: "trash") }
                        .accessibilityIdentifier("request.delete")
                }
            }
        }
        .confirmationDialog("Delete this request?", isPresented: $confirmingDelete, titleVisibility: .visible) {
            Button("Delete request", role: .destructive) {
                Task {
                    do {
                        try await services.fieldService.deleteServiceRequest(model.uuid)
                        dismiss()
                    } catch {
                        model.actionError = error.asAPIError
                    }
                }
            }
        } message: {
            Text("This can't be undone. Jobs made from it stay. Close or reject it instead to keep a record.")
        }
        .onChange(of: model.convertedJobUuid) { _, uuid in
            if let uuid { openJob = JobRoute(uuid: uuid) }
        }
        .navigationDestination(item: $openJob) { route in
            JobDetailView(jobUuid: route.uuid)
        }
    }

    private func loaded(_ detail: ServiceRequestDetail) -> some View {
        let request = detail.request
        let policy = session.policy
        let canConvert = policy.canConvertServiceRequests && request.status.canConvertToJob
        let canChange = policy.canUpdateServiceRequests && !detail.allowedTransitions.isEmpty
        let wide = sizeClass != .compact
        return DetailPage {
            DetailHeader(request.title, subtitle: request.customerName,
                         avatar: .icon("exclamationmark.bubble.fill", Palette.tile(for: "field_service_requests"))) {
                DetailChips {
                    request.status.badge
                    if request.priority != .normal { request.priority.badge }
                    if request.slaBreached {
                        StatusBadge(text: "Missed its target", systemImage: "exclamationmark.triangle.fill", tone: .danger)
                    }
                }
                if let description = request.description {
                    Text(description).wsParagraph().foregroundStyle(.secondaryText)
                }
            } actions: {
                if wide, canConvert || canChange {
                    RecordActionBar(showsMore: false) {
                        if canConvert { convertButton(detail).buttonStyle(.action(prominent: true)) }
                        if canChange {
                            statusMenu(detail)
                                .menuStyle(.button)
                                .menuIndicator(.hidden)
                                .fixedSize()
                        }
                    } more: { EmptyView() }
                }
            }
        } main: {
            if !wide, canConvert || canChange {
                DetailSection {
                    if canConvert {
                        convertButton(detail)
                            .buttonStyle(.large(.progress))
                            .listRowSeparator(.hidden)
                    }
                    if canChange { statusMenu(detail) }
                } header: {
                    Text("Actions")
                }
            }

            if !detail.jobs.isEmpty {
                DetailSection("Jobs", systemImage: "wrench.and.screwdriver") {
                    ForEach(detail.jobs) { job in
                        NavigationLink(value: JobRoute(uuid: job.uuid)) {
                            HStack {
                                VStack(alignment: .leading) {
                                    Text(job.jobNumber ?? "Job").font(.wsHeadline).foregroundStyle(Color(.label))
                                        .accessibilityIdentifier("request.job")
                                    Text(job.title ?? "").font(.wsSubheadline).foregroundStyle(.secondaryText)
                                }
                                Spacer()
                                JobStatus(api: job.status).badge
                            }
                        }
                    }
                }
            }

            DetailSection("Customer & site", systemImage: "person.crop.circle") {
                DetailRow(label: "Name", value: request.customerName, systemImage: "person")
                DetailRow(label: "Site", value: request.siteName, systemImage: "building.2")
                if let phone = request.customerPhone {
                    PhoneLinkRow(name: request.customerName, phone: phone)
                }
                DetailRow(label: "Email", value: request.customerEmail, systemImage: "envelope")
                if let address = request.fullAddress {
                    MapsLinkRow(address: address)
                }
                DetailRow(label: "Reported by", value: request.reportedBy)
                DetailRow(label: "Channel", value: Formatters.humanize(request.channel))
                DetailRow(label: "Category", value: request.faultCategory)
                DetailRow(label: "Unit", value: [request.productName, request.productRef].compactMap { $0 }.joined(separator: " · "),
                          systemImage: "wrench.adjustable")
            }
            if !wide { handling(request) }
        } side: {
            if wide { handling(request) }
        }
    }

    /// Who handles it and by when, and what happened when.
    @ViewBuilder
    private func handling(_ request: ServiceRequest) -> some View {
            DetailSection("Handling", systemImage: "person.badge.clock") {
                // Read-only: #611 dropped the separate "assign a manager" step — the engineer is
                // assigned when the request becomes a job.
                DetailRow(label: "Manager", value: request.assignedManagerName ?? "Unassigned")
                DetailRow(label: "Respond by", value: Formatters.dateTime(request.slaResponseDueAt))
                DetailRow(label: "Resolve by", value: Formatters.dateTime(request.slaResolveDueAt))
                DetailRow(label: "Resolution", value: request.resolutionNotes)
            }

            DetailSection("Timeline", systemImage: "clock") {
                DetailRow(label: "Logged", value: Formatters.dateTime(request.createdAt))
                DetailRow(label: "First response", value: Formatters.dateTime(request.firstResponseAt) ?? "Not yet")
                if let resolved = request.resolvedAt {
                    DetailRow(label: "Resolved", value: Formatters.dateTime(resolved))
                }
                if let closed = request.closedAt {
                    DetailRow(label: "Closed", value: Formatters.dateTime(closed))
                }
            }
    }

    private func convertButton(_ detail: ServiceRequestDetail) -> some View {
        Button {
            showingConvert = true
        } label: {
            Label(detail.jobs.isEmpty ? "Convert to job" : "Create another job", systemImage: "arrow.right.doc.on.clipboard")
        }
        .disabled(model.busy)
        .accessibilityIdentifier("request.convert")
    }

    private func statusMenu(_ detail: ServiceRequestDetail) -> some View {
        Menu {
            ForEach(detail.allowedTransitions, id: \.self) { status in
                Button(status.actionTitle, systemImage: status.systemImage) {
                    if status == .resolved || status == .closed {
                        pendingStatus = status
                    } else {
                        Task { await model.setStatus(status, resolutionNotes: nil) }
                    }
                }
            }
        } label: {
            Label("Change status", systemImage: "arrow.triangle.swap")
                .frame(maxWidth: sizeClass == .compact ? .infinity : nil, minHeight: sizeClass == .compact ? 44 : nil,
                       alignment: .leading)
        }
        .disabled(model.busy)
        .accessibilityIdentifier("request.changeStatus")
    }
}

// MARK: - Sheets

struct EngineerPickerSheet: View {
    let title: String
    let onPick: (Engineer) -> Void
    @Environment(\.services) private var services
    @Environment(\.dismiss) private var dismiss
    @State private var search = ""
    @State private var state: LoadState<[Engineer]> = .idle

    var body: some View {
        NavigationStack {
            List {
                switch state {
                case .idle, .loading:
                    ProgressView()
                case .failed(let error):
                    InlineErrorRow(error: error) { Task { await load() } }
                case .loaded(let engineers):
                    ForEach(engineers) { engineer in
                        Button {
                            onPick(engineer)
                            dismiss()
                        } label: {
                            VStack(alignment: .leading) {
                                Text(engineer.displayName).font(.wsHeadline).foregroundStyle(.primary)
                                if let email = engineer.email { Text(email).font(.wsSubheadline).foregroundStyle(.secondaryText) }
                            }
                            .frame(minHeight: 44)
                        }
                    }
                }
            }
            .wsSheetSearchable(text: $search, prompt: "Find an engineer")
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .task(id: search) {
                try? await Task.sleep(for: .milliseconds(250))
                await load()
            }
        }
        .wsMacSheetSize()
    }

    private func load() async {
        do {
            state = .loaded(try await services.fieldService.engineers(search: search))
        } catch {
            state = .failed(error.asAPIError)
        }
    }
}

