import SwiftUI

struct SetProjectRoute: Hashable { let uuid: String }
struct CustomerSetRoute: Hashable { let project: String, set: String }

/// Customers' projects, each with its Sets: the products a customer is choosing between.
struct SetProjectsView: View {
    @Environment(\.services) private var services
    @Environment(SessionStore.self) private var session
    @State private var enabled: Bool?
    @State private var action = SetAction()
    @State private var adding = false
    @State private var opened: SetProjectRoute?

    var body: some View {
        Group {
            if enabled == false { off } else {
                ModelHost(make: { [shop = services.shop] in
                    PagedListModel<SetProjectRow> { search, page in try await shop.setProjects(search: search, page: page) }
                }) { model in
                    PagedList(model: model, searchPrompt: "Customer, project, Set or tag", emptyTitle: "No Sets yet", emptySystemImage: "square.stack.3d.up",
                              emptyDescription: "A Set is a group of products for one customer, with its own prices.",
                              emptyActionTitle: session.shopPolicy.canCreate ? "Make a Set" : nil,
                              emptyAction: session.shopPolicy.canCreate ? { adding = true } : nil,
                              destination: { SetProjectView(uuid: $0.uuid) }) { row($0) }
                    .sheet(isPresented: $adding, onDismiss: { Task { await model.load() } }) {
                        NewSetProjectSheet { opened = SetProjectRoute(uuid: $0.uuid) }
                    }
                }
            }
        }
        .navigationTitle("Sets")
        .toolbar {
            if enabled != false, session.shopPolicy.canCreate {
                ToolbarItem(placement: .primaryAction) {
                    Button("New", systemImage: "plus") { adding = true }.accessibilityIdentifier("sets.new")
                }
            }
        }
        .navigationDestination(item: $opened) { SetProjectView(uuid: $0.uuid) }
        // Without an answer the list says what's wrong.
        .task { if enabled == nil { enabled = try? await services.shop.setsSettings().enabled } }
    }

    private var off: some View {
        ContentUnavailableView {
            Label("Sets are off", systemImage: "square.stack.3d.up")
        } description: {
            Text(session.shopPolicy.canManage ? "Turn them on to build products and prices for one customer and share them."
                 : "Ask somebody who manages the shop to turn them on.")
            if let error = action.error { InlineErrorRow(error: error) }
        } actions: {
            if session.shopPolicy.canManage {
                Button("Turn on Sets") { Task { await action.run { enabled = try await services.shop.turnOnSets().enabled } } }
                    .buttonStyle(.large()).disabled(action.busy)
            }
        }
    }

    private func row(_ project: SetProjectRow) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(project.account.name).font(.wsHeadline)
            Text([project.name, project.location].compactMap { $0?.trimmedOrNil }.joined(separator: " · ")).font(.wsSubheadline)
            Text([setCount(project.lists, "Set"), setCount(project.products, "product"), Formatters.relative(project.updatedAt)].compactMap { $0 }.joined(separator: " · "))
                .font(.wsFootnote).foregroundStyle(.secondaryText)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("sets.project.\(project.uuid)")
    }
}

/// Who it's for, what the project is called, and its first Set.
private struct NewSetProjectSheet: View {
    let onMade: (SetProject) -> Void
    @Environment(\.services) private var services
    @Environment(\.dismiss) private var dismiss
    @State private var customer: SetCustomerAccount?
    @State private var choosing = false
    @State private var name = ""
    @State private var place = ""
    @State private var first = "Option A"
    @State private var action = SetAction()

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Button { choosing = true } label: {
                        LabeledContent("Customer") { Text(customer?.name ?? "Choose") }
                    }
                    .foregroundStyle(.primary)
                    .accessibilityIdentifier("sets.new.customer")
                    TextField("Project, e.g. New data centre", text: $name).accessibilityIdentifier("sets.new.name")
                    TextField("Where (optional), e.g. Leeds", text: $place)
                    TextField("First Set", text: $first).accessibilityIdentifier("sets.new.first")
                } footer: { Text("The customer sees nothing until you give it to them.") }
                Section {
                    if let error = action.error { InlineErrorRow(error: error) }
                    Button { make() } label: { if action.busy { ProgressView() } else { Text("Make it") } }
                        .buttonStyle(.large(fill: true))
                        .disabled(action.busy || customer == nil || name.trimmedOrNil == nil || first.trimmedOrNil == nil)
                        .accessibilityIdentifier("sets.new.make")
                        .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                }
            }
            .navigationTitle("New Set")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .wsCancel) { Button("Cancel") { dismiss() }.disabled(action.busy) } }
            .navigationDestination(isPresented: $choosing) {
                ModelHost(make: { [shop = services.shop] in
                    PagedListModel<SetCustomerAccount> { search, page in try await shop.setCustomers(search: search, page: page) }
                }) { model in
                    PagedList(model: model, searchPrompt: "Customer’s name", emptyTitle: "No customers with an account", emptySystemImage: "building.2",
                              emptyDescription: "A Set belongs to a customer’s business account in the shop.") { account in
                        Button { customer = account; choosing = false } label: {
                            Text(account.name).frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("sets.customer.\(account.uuid)")
                    }
                }
                .navigationTitle("Customer")
                .navigationBarTitleDisplayMode(.inline)
            }
        }
        .interactiveDismissDisabled(action.busy)
    }

    private func make() {
        guard let customer, let name = name.trimmedOrNil, let first = first.trimmedOrNil else { return }
        Task {
            await action.run {
                let made = try await services.shop.createSetProject(account: customer.uuid, name: name, location: place.trimmedOrNil, firstSet: first)
                dismiss()
                onMade(made)
            }
        }
    }
}

/// One project: its Sets, and what the customer asked for.
struct SetProjectView: View {
    let uuid: String
    @Environment(\.services) private var services
    @Environment(SessionStore.self) private var session
    @State private var state: LoadState<SetProject> = .idle
    @State private var activity: SetActivity?
    @State private var action = SetAction()
    @State private var naming = false
    @State private var newName = ""

    var body: some View {
        Group {
            switch state {
            case .idle, .loading: SkeletonList(rows: 4)
            case .failed(let error): RecordUnavailableView(noun: "project", systemImage: "square.stack.3d.up", error: error) { Task { await load() } }
            case .loaded(let project): page(project)
            }
        }
        .navigationTitle("Project")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { Task { await load() } }
        .wsRefreshable { await load() }
        .alert("New Set", isPresented: $naming) {
            TextField("Name, e.g. Option B", text: $newName)
            Button("Add") {
                guard let name = newName.trimmedOrNil else { return }
                newName = ""
                Task {
                    await action.run {
                        _ = try await services.shop.addSet(to: uuid, name: name)
                        state = .loaded(try await services.shop.setProject(uuid))
                    }
                }
            }
            Button("Cancel", role: .cancel) { newName = "" }
        }
    }

    private func page(_ project: SetProject) -> some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 4) {
                    Text(project.name).font(.wsTitle2.bold()).accessibilityAddTraits(.isHeader)
                    Text(project.account.name).font(.wsHeadline)
                    Text([project.location, SetCountry.name(project.answers?.country).map { "going to \($0)" }].compactMap { $0?.trimmedOrNil }.joined(separator: " · "))
                        .font(.wsSubheadline).foregroundStyle(.secondaryText)
                }
                if let error = action.error { InlineErrorRow(error: error) }
            }
            let waiting = activity?.requests.filter { $0.doneAt == nil } ?? []
            if !waiting.isEmpty {
                Section("Waiting for a quote") {
                    ForEach(waiting) { request in
                        VStack(alignment: .leading, spacing: 4) {
                            Text("\(request.name?.trimmedOrNil ?? request.email) asked about \(request.listName)").font(.wsHeadline)
                            if let note = request.note?.trimmedOrNil { Text("“\(note)”") }
                            Text(Formatters.dateTime(request.createdAt) ?? "").font(.wsFootnote).foregroundStyle(.secondaryText)
                        }
                    }
                }
            }
            Section("Sets") {
                ForEach(project.active) { set in
                    // Not by value: the Apps tab's own stack drops a value pushed from a screen it didn't push by value.
                    NavigationLink { CustomerSetView(route: CustomerSetRoute(project: uuid, set: set.uuid)) } label: { row(set) }
                        .accessibilityIdentifier("sets.set.\(set.uuid)")
                }
                if session.shopPolicy.canUpdate {
                    Button { naming = true } label: { Label("Add a Set", systemImage: "plus") }.disabled(action.busy).accessibilityIdentifier("sets.add")
                }
            }
        }
        .accessibilityIdentifier("sets.projectPage")
    }

    private func row(_ set: CustomerSet) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(set.name).font(.wsHeadline)
                Spacer(minLength: 12)
                if !set.lines.isEmpty { Text(ShopMoney.format(set.subtotalMinor, currency: set.currency) ?? "").font(.wsHeadline).monospacedDigit() }
            }
            SetStateBadge(set: set)
            Text([setCount(set.lines.count, "product"), set.toConfirm > 0 ? "\(setCount(set.toConfirm, "price")) to give" : nil, set.quote.map { "Quote \($0.quoteNumber)" }]
                .compactMap { $0 }.joined(separator: " · "))
                .font(.wsFootnote).foregroundStyle(.secondaryText)
        }
        .padding(.vertical, 4)
    }

    private func load() async {
        if state.value == nil { state = .loading }
        do {
            async let now = services.shop.setProject(uuid)
            async let what = try? services.shop.setActivity(uuid)
            state = .loaded(try await now)
            activity = await what ?? activity
        } catch {
            let problem = error.asAPIError
            if case .cancelled = problem { return }
            if state.value == nil { state = .failed(problem) } else { action.error = problem }
        }
    }
}

private struct SetStateBadge: View {
    let set: CustomerSet
    var body: some View {
        if set.madeBy != nil {
            StatusBadge(text: "Made by the customer", systemImage: "person.crop.circle", tone: .info)
        } else if set.sharedAt != nil {
            StatusBadge(text: "The customer can see it", systemImage: "eye", tone: .success)
        } else {
            StatusBadge(text: "Only staff see it", systemImage: "eye.slash", tone: .neutral)
        }
    }
}

/// One Set: its products and prices, giving it to the customer, a link for others, and what suppliers say.
struct CustomerSetView: View {
    let route: CustomerSetRoute
    @Environment(\.services) private var services
    @Environment(SessionStore.self) private var session
    @State private var project: LoadState<SetProject> = .idle
    @State private var set: CustomerSet?
    @State private var suppliers: SetSuppliers?
    @State private var links: [SetActivity.Link] = []
    @State private var action = SetAction()
    @State private var sheet: Sheet?

    enum Sheet: Identifiable {
        case pick, give, link, line(CustomerSetLine)
        var id: String {
            switch self {
            case .pick: "pick"
            case .give: "give"
            case .link: "link"
            case .line(let line): line.uuid
            }
        }
    }

    private var canEdit: Bool { session.shopPolicy.canUpdate }

    var body: some View {
        Group {
            if let set { page(set) } else if let error = project.error {
                RecordUnavailableView(noun: "Set", systemImage: "square.stack.3d.up", error: error) { Task { await load() } }
            } else { SkeletonList(rows: 4) }
        }
        .navigationTitle(set?.name ?? "Set")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .wsRefreshable { await load() }
        .safeAreaInset(edge: .bottom) { SetDoneBanner(action: action) }
        .sheet(item: $sheet) { sheet in
            switch sheet {
            case .pick:
                NavigationStack { ShopProductPickerSheet { product in add(product.uuid) } }
            case .line(let line):
                if let set { CustomerSetLineSheet(line: line, currency: set.currency) { change(line, to: $0) } }
            case .give:
                if let set, let project = project.value { GiveSetSheet(project: project, set: set) { text in Task { await load(); action.done = text } } }
            case .link:
                if let set { ShareSetSheet(set: set, link: links.first { $0.listUuid == set.uuid }) { Task { await load() } } }
            }
        }
    }

    private func page(_ set: CustomerSet) -> some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 6) {
                    Text(set.name).font(.wsTitle2.bold()).accessibilityAddTraits(.isHeader)
                    if let account = project.value?.account.name { Text(account).font(.wsSubheadline) }
                    SetStateBadge(set: set)
                    if let note = set.note?.trimmedOrNil { Text(note).font(.wsSubheadline) }
                }
                if let error = action.error { InlineErrorRow(error: error) }
            }
            Section {
                ForEach(set.lines) { line in
                    if canEdit {
                        Button { sheet = .line(line) } label: { lineRow(line, set) }
                            .buttonStyle(.plain)
                            .accessibilityHint("Changes how many, the options or the price")
                            .accessibilityIdentifier("set.line.\(line.uuid)")
                    } else { lineRow(line, set) }
                }
                if canEdit {
                    Button { sheet = .pick } label: { Label("Add a product", systemImage: "plus") }.accessibilityIdentifier("set.addProduct")
                }
            } header: { Text("Products") }
            if !set.lines.isEmpty {
                Section {
                    LabeledContent("Total ex VAT") { Text(ShopMoney.format(set.subtotalMinor, currency: set.currency) ?? "").bold().monospacedDigit() }
                        .accessibilityIdentifier("set.total")
                    if set.toConfirm > 0 { Text("\(setCount(set.toConfirm, "product")) still need\(set.toConfirm == 1 ? "s" : "") a price").foregroundStyle(Tone.warning.textColor) }
                }
                if canEdit { shareSection(set) }
                if let suppliers {
                    SetSuppliersSections(set: set, data: suppliers, canEdit: canEdit, action: action) { self.suppliers = $0 } onSet: { changed in
                        self.set = changed
                        Task { self.suppliers = (try? await services.shop.setSuppliers(changed.uuid)) ?? self.suppliers }
                    }
                }
            }
        }
        .accessibilityIdentifier("set.page")
        .disabled(action.busy)
    }

    private func lineRow(_ line: CustomerSetLine, _ set: CustomerSet) -> some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(line.qty) × \(line.name)").font(.wsHeadline)
                if let options = SetOption.summary(line.options) { Text(options).font(.wsSubheadline) }
                if line.priceStatus == "agreed" { Text("This customer’s own price").font(.wsFootnote).foregroundStyle(.secondaryText) }
                if let note = line.note?.trimmedOrNil { Text(note).font(.wsFootnote).foregroundStyle(.secondaryText) }
                ForEach(line.problems, id: \.self) { Label($0, systemImage: "exclamationmark.triangle").font(.wsFootnote).foregroundStyle(Tone.danger.textColor) }
            }
            Spacer(minLength: 12)
            if let each = line.unitPriceMinor {
                VStack(alignment: .trailing, spacing: 2) {
                    Text(ShopMoney.format(line.lineTotalMinor, currency: set.currency) ?? "").font(.wsHeadline)
                    if line.qty > 1 { Text("\(ShopMoney.format(each, currency: set.currency) ?? "") each").font(.wsFootnote).foregroundStyle(.secondaryText) }
                }
                .monospacedDigit()
            } else {
                Text("Needs a price").font(.wsSubheadline).foregroundStyle(Tone.warning.textColor)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private func shareSection(_ set: CustomerSet) -> some View {
        Section {
            Button { sheet = .give } label: { Label("Give it to the customer", systemImage: "person.crop.circle.badge.checkmark") }
                .accessibilityIdentifier("set.give")
            Button { sheet = .link } label: { Label("A link for somebody else", systemImage: "link") }
                .accessibilityIdentifier("set.link")
            if let link = links.first(where: { $0.listUuid == set.uuid }) {
                Text(link.anyone == true ? "Anybody with its link can open it until \(Formatters.day(link.endsAt) ?? "it ends")."
                     : "\((link.people ?? []).formatted()) can open its link until \(Formatters.day(link.endsAt) ?? "it ends").")
                    .font(.wsFootnote).foregroundStyle(.secondaryText)
            }
        } header: { Text("Share") }
    }

    // MARK: Changing it

    private func add(_ product: String) {
        guard let set else { return }
        save(set.lines.map { SetLineDraft($0) } + [SetLineDraft(productUuid: product)], "Added")
    }

    private func change(_ line: CustomerSetLine, to draft: SetLineDraft?) {
        guard let set else { return }
        save(set.lines.compactMap { $0.uuid == line.uuid ? draft : SetLineDraft($0) }, draft == nil ? "Taken out" : "Saved")
    }

    private func save(_ lines: [SetLineDraft], _ saying: String) {
        guard let set else { return }
        Task {
            await action.run(saying) { self.set = try await services.shop.saveSet(set, lines: lines) }
            let problem = action.error
            // Saved by somebody else first: show what it is now, and say so.
            if case .validation = problem { await load(); action.error = problem } else if problem == nil { await loadSuppliers() }
        }
    }

    private func loadSuppliers() async {
        // An OpsAPI without them, or a slow answer, leaves the rest of the page as it is.
        if let now = try? await services.shop.setSuppliers(route.set) { suppliers = now }
    }

    private func load() async {
        do {
            let now = try await services.shop.setProject(route.project)
            project = .loaded(now)
            guard let mine = now.lists.first(where: { $0.uuid == route.set }) else {
                project = .failed(ResourceService.problem(404, "This Set isn’t there any more."))
                return
            }
            set = mine
            await loadSuppliers()
            links = (try? await services.shop.setActivity(route.project))?.links ?? []
        } catch {
            let problem = error.asAPIError
            if case .cancelled = problem { return }
            if set == nil { project = .failed(problem) } else { action.error = problem }
        }
    }
}

/// How many, the options and this customer's price for one product.
private struct CustomerSetLineSheet: View {
    let line: CustomerSetLine
    let currency: String
    /// Nil: take it out.
    let onSave: (SetLineDraft?) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var draft: SetLineDraft
    @State private var price: String
    @State private var options: String?
    @State private var choosing = false
    @State private var problem: String?
    private let startPrice: String

    init(line: CustomerSetLine, currency: String, onSave: @escaping (SetLineDraft?) -> Void) {
        self.line = line
        self.currency = currency
        self.onSave = onSave
        startPrice = line.priceStatus == "agreed" ? line.unitPriceMinor.map(ShopMoney.plain) ?? "" : ""
        _draft = State(initialValue: SetLineDraft(line))
        _price = State(initialValue: startPrice)
        _options = State(initialValue: SetOption.summary(line.options))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(line.name).font(.wsHeadline)
                    Stepper("How many: \(draft.qty)", value: $draft.qty, in: 1...1000).accessibilityIdentifier("setLine.qty")
                    if line.hasOptions == true {
                        Button { choosing = true } label: { LabeledContent("Options") { Text(options ?? "As it comes") } }.foregroundStyle(.primary)
                    }
                    TextField("Note the customer sees (optional)", text: Binding(get: { draft.note ?? "" }, set: { draft.note = $0.trimmedOrNil == nil ? nil : $0 }), axis: .vertical)
                }
                Section {
                    SetNumberField(label: "Price each, ex VAT (\(currency))", prompt: ShopMoney.plain(line.shopPriceMinor ?? 0), text: $price, id: "setLine.price")
                } footer: {
                    Text(line.shopPriceMinor.map { "Leave it empty to use the shop’s price, \(ShopMoney.format($0, currency: currency) ?? "")." } ?? "The shop has no price for this, so give one here.")
                }
                Section {
                    if let problem { Text(problem).foregroundStyle(Tone.danger.textColor) }
                    Button("Take it out", role: .destructive) { onSave(nil); dismiss() }.accessibilityIdentifier("setLine.remove")
                }
            }
            .navigationTitle("Product")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .wsCancel) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save() }.accessibilityIdentifier("setLine.save") }
            }
            .sheet(isPresented: $choosing) {
                NavigationStack {
                    ShopConfigureOptionsSheet(productUuid: line.productUuid, productName: line.name, selections: draft.selections ?? .object([:])) { chosen, words in
                        draft.selections = chosen
                        options = words.trimmedOrNil
                    }
                }
            }
        }
    }

    private func save() {
        if price != startPrice {
            if price.trimmedOrNil == nil { draft.price = .shop } else if let minor = SetPricing.price(price) { draft.price = .own(minor) } else {
                problem = "Enter a price like 1250.00."
                return
            }
        }
        onSave(draft)
        dismiss()
    }
}

/// Lets the customer's own people see the Set in their account, with an email or a link to send yourself.
private struct GiveSetSheet: View {
    let project: SetProject
    let set: CustomerSet
    let onGiven: (String) -> Void
    @Environment(\.services) private var services
    @Environment(\.dismiss) private var dismiss
    @State private var people: LoadState<[SetCustomerPeople.Person]> = .idle
    @State private var chosen: Set<String> = []
    @State private var message = ""
    @State private var action = SetAction()
    @State private var link: URL?

    var body: some View {
        NavigationStack {
            Form {
                if let link {
                    Section {
                        ShareLink(item: link) { Label("Share the link", systemImage: "square.and.arrow.up") }.accessibilityIdentifier("give.share")
                        CopyableRow(label: "Link", value: link.absoluteString)
                    } footer: { Text("They can see the Set now. The link opens it once they sign in with a code sent to their email. No email was sent.") }
                } else {
                    Section {
                        switch people {
                        case .idle, .loading: SkeletonRow()
                        case .failed(let error): InlineErrorRow(error: error) { Task { await load() } }
                        case .loaded(let list):
                            if list.isEmpty { Text("Nobody is on \(project.account.name)’s account yet. Add a person to it in the shop’s business accounts first.") }
                            ForEach(list) { person in
                                Toggle(isOn: Binding(get: { chosen.contains(person.uuid) }, set: { if $0 { chosen.insert(person.uuid) } else { chosen.remove(person.uuid) } })) {
                                    VStack(alignment: .leading) { Text(person.name); Text(person.email).font(.wsFootnote).foregroundStyle(.secondaryText) }
                                }
                                .accessibilityIdentifier("give.person.\(person.uuid)")
                            }
                        }
                    } header: { Text("Who’s it for?") } footer: { Text("They see the products and prices in “\(set.name)”. Never costs or suppliers.") }
                    Section { TextField("Message in the email (optional)", text: $message, axis: .vertical).lineLimit(2...6) }
                    Section {
                        if set.toConfirm > 0 { Label("\(setCount(set.toConfirm, "product")) will show without a price.", systemImage: "exclamationmark.triangle").foregroundStyle(Tone.warning.textColor) }
                        if let error = action.error { InlineErrorRow(error: error) }
                        Button { give(email: true) } label: { if action.busy { ProgressView() } else { Label("Email it to them", systemImage: "envelope") } }
                            .disabled(chosen.isEmpty || action.busy).accessibilityIdentifier("give.email")
                        Button { give(email: false) } label: { Label("Get a link to send myself", systemImage: "link") }
                            .disabled(chosen.isEmpty || action.busy).accessibilityIdentifier("give.link")
                    }
                }
            }
            .navigationTitle("Give to the customer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .wsCancel) { Button(link == nil ? "Cancel" : "Done") { dismiss() }.disabled(action.busy) } }
            .task { await load() }
        }
        .interactiveDismissDisabled(action.busy)
    }

    private func load() async {
        people = .loading
        do {
            let list = try await services.shop.setPeople(account: project.account.uuid)
            people = .loaded(list)
            if list.count == 1 { chosen = [list[0].uuid] }
        } catch { people = .failed(error.asAPIError) }
    }

    private func give(email: Bool) {
        Task {
            await action.run {
                let result = try await services.shop.giveSets(project: project.uuid, sets: [set.uuid], people: chosen.sorted(), message: message.trimmedOrNil, email: email)
                onGiven(email ? "Emailed to \(result.sent.formatted())" : "The customer can see it")
                if email { dismiss() } else { link = URL(string: result.url) }
            }
        }
    }
}

/// A read-only link for named people, or anybody who has it.
private struct ShareSetSheet: View {
    let set: CustomerSet
    let link: SetActivity.Link?
    let onChanged: () -> Void
    @Environment(\.services) private var services
    @Environment(\.dismiss) private var dismiss
    @State private var emails = ""
    @State private var anyone = false
    @State private var made: URL?
    @State private var action = SetAction()
    @State private var stopping = false

    static func addresses(_ text: String) -> [String] {
        text.components(separatedBy: CharacterSet(charactersIn: ",; \n")).compactMap(\.trimmedOrNil)
    }

    var body: some View {
        NavigationStack {
            Form {
                if let made {
                    Section {
                        ShareLink(item: made) { Label("Share the link", systemImage: "square.and.arrow.up") }.accessibilityIdentifier("link.share")
                        CopyableRow(label: "Link", value: made.absoluteString)
                    } footer: { Text("It works for 30 days. We can’t show it again, so send it now.") }
                } else {
                    Section {
                        Toggle("Anybody with the link", isOn: $anyone).accessibilityIdentifier("link.anyone")
                        if !anyone {
                            TextField("Their email addresses", text: $emails, axis: .vertical)
                                .keyboardType(.emailAddress).textInputAutocapitalization(.never).autocorrectionDisabled()
                                .accessibilityIdentifier("link.emails")
                        }
                    } footer: {
                        Text("Each person confirms their email with a code, then sees this Set and its prices, and can’t change it. "
                             + (anyone ? "If it’s forwarded, others can open it too." : "Nobody else can open it, even if it’s forwarded."))
                    }
                    Section {
                        if let error = action.error { InlineErrorRow(error: error) }
                        Button { make() } label: { if action.busy { ProgressView() } else { Label("Make the link", systemImage: "link") } }
                            .disabled(action.busy || (!anyone && Self.addresses(emails).isEmpty)).accessibilityIdentifier("link.make")
                        if link != nil { Button("Stop sharing its links", role: .destructive) { stopping = true }.disabled(action.busy) }
                    }
                }
            }
            .navigationTitle("Share “\(set.name)”")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .wsCancel) { Button(made == nil ? "Cancel" : "Done") { dismiss() }.disabled(action.busy) } }
            .confirmationDialog("Stop every link to this Set?", isPresented: $stopping, titleVisibility: .visible) {
                Button("Stop sharing", role: .destructive) {
                    Task { await action.run { try await services.shop.stopSharingSet(set.uuid); onChanged(); dismiss() } }
                }
            } message: { Text("The links stop working at once.") }
        }
        .interactiveDismissDisabled(action.busy)
    }

    private func make() {
        Task {
            await action.run {
                made = URL(string: try await services.shop.shareSet(set.uuid, emails: anyone ? nil : Self.addresses(emails)).url)
                onChanged()
            }
        }
    }
}
