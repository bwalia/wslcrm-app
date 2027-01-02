import SwiftUI

struct SupplierSetRoute: Hashable { let uuid: String }

/// The Sets a supplier was asked to price.
struct SupplierSetsView: View {
    let identity: SupplierIdentity
    @Environment(\.services) private var services
    @State private var state: LoadState<[PortalSetRow]> = .idle

    var body: some View {
        List {
            switch state {
            case .idle, .loading: SkeletonRow(); SkeletonRow()
            case .failed(let error): InlineErrorRow(error: error) { Task { await load() } }
            case .loaded(let sets):
                if sets.isEmpty {
                    ContentUnavailableView("Nothing to price yet", systemImage: "square.stack.3d.up",
                                           description: Text("When \(identity.buyerName == "us" ? "we need" : "\(identity.buyerName) needs") your prices, it appears here."))
                        .listRowBackground(Color.clear)
                } else {
                    ForEach(sets) { set in
                        NavigationLink(value: SupplierSetRoute(uuid: set.uuid)) { row(set) }
                            .accessibilityIdentifier("supplier.set.\(set.uuid)")
                    }
                }
            }
        }
        .accessibilityIdentifier("supplier.sets")
        .navigationDestination(for: SupplierSetRoute.self) { SupplierSetView(uuid: $0.uuid, identity: identity) }
        .onAppear { Task { await load() } }
        .wsRefreshable { await load() }
    }

    private func row(_ set: PortalSetRow) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(set.title).font(.wsHeadline)
            if set.status == .sent {
                StatusBadge(text: set.new == true ? "New" : set.toPrice > 0 ? "\(setCount(set.toPrice, "price")) to give" : "Priced",
                            systemImage: set.toPrice > 0 ? "sterlingsign.circle" : "checkmark.circle", tone: set.toPrice > 0 ? .warning : .success)
            } else {
                StatusBadge(text: set.status.title, systemImage: set.status.systemImage, tone: set.status.tone)
            }
            Text([setCount(set.products, "product"), Formatters.day(set.sentAt).map { "sent \($0)" }].compactMap { $0 }.joined(separator: " · "))
                .font(.wsFootnote).foregroundStyle(.secondaryText)
        }
        .padding(.vertical, 4)
    }

    private func load() async {
        if state.value == nil { state = .loading }
        do {
            state = .loaded(try await services.supplierPortal.sets())
        } catch {
            let problem = error.asAPIError
            if case .cancelled = problem { return }
            if state.value == nil { state = .failed(problem) }
        }
    }
}

/// One Set to price: a price for each product, what they'd change, claiming it, and a Set of their own.
struct SupplierSetView: View {
    let uuid: String
    let identity: SupplierIdentity
    @Environment(\.services) private var services
    @State private var state: LoadState<PortalSet> = .idle
    @State private var action = SetAction()
    @State private var drafts: [String: Draft] = [:]
    @State private var problem: String?
    @State private var asking: Question?
    @State private var making = false
    @State private var kind = SetSuggestionKind.comment
    @State private var about = ""
    @State private var words = ""
    @State private var preview: PDFPreviewItem?

    struct Draft: Equatable { var price = "", days = "", note = "" }
    private enum Question: String, Identifiable { case claim, decline; var id: String { rawValue } }

    private var api: SupplierPortalAPI { services.supplierPortal }
    private var buyer: String { identity.buyerName }

    var body: some View {
        Group {
            switch state {
            case .idle, .loading: SkeletonList(rows: 4)
            case .failed(let error):
                if case .notFound = error {
                    ContentUnavailableView("Not in your portal any more", systemImage: "square.stack.3d.up.slash",
                                           description: Text("\(buyer == "us" ? "We" : buyer) took this back, or it was finished."))
                } else {
                    ErrorStateView(error: error) { Task { await load() } }
                }
            case .loaded(let set): page(set)
            }
        }
        .navigationTitle("Set to price")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .wsRefreshable { await load() }
        .safeAreaInset(edge: .bottom) { SetDoneBanner(action: action) }
        .alert(asking == .claim ? "Claim this?" : "Not for you?", isPresented: .init(get: { asking != nil }, set: { if !$0 { asking = nil } }), presenting: asking) { question in
            if question == .claim {
                Button("Claim it") { act("It’s yours") { try await api.claimSet(uuid) } }
            } else {
                Button("Pass on it", role: .destructive) { act("You passed on this") { try await api.declineSet(uuid) } }
            }
            Button("Cancel", role: .cancel) {}
        } message: { question in
            Text(question == .claim
                 ? "It tells \(buyer) you want to supply it. Only one supplier can claim it. You see who it’s for once the customer agrees."
                 : "\(buyer == "us" ? "We" : buyer) will ask somebody else. Your prices stay as they are.")
        }
        .sheet(isPresented: $making) {
            if let set = state.value { SupplierOwnSetSheet(set: set, buyer: buyer) { show($0, keepDrafts: true); action.done = "Your Set was sent" } }
        }
        .sheet(item: $preview) { PDFPreviewSheet(item: $0) }
    }

    private func page(_ set: PortalSet) -> some View {
        let open = set.status != .declined
        return List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Text(set.title).font(.wsTitle2.bold()).accessibilityAddTraits(.isHeader)
                    StatusBadge(text: set.status == .sent ? "To price" : set.status.title, systemImage: set.status.systemImage, tone: set.status.tone)
                        .accessibilityIdentifier("supplier.set.state")
                    if let country = SetCountry.name(set.country) { Text("Going to \(country)").font(.wsSubheadline).foregroundStyle(.secondaryText) }
                    if let brief = set.brief?.trimmedOrNil { Text(brief).font(.wsBody) }
                    if set.status == .sent, !set.claimable {
                        Text("Another supplier is taking this one on. You can still price it.").font(.wsSubheadline)
                    }
                }
                .padding(.vertical, 4)
                if let error = action.error { InlineErrorRow(error: error) }
            }
            if set.status == .claimed { customerSections(set) }
            ForEach(set.lines) { line in lineSection(line, set: set, open: open) }
            Section {
                LabeledContent("Total") { Text(ShopMoney.format(set.totalMinor, currency: set.currency) ?? "").bold().monospacedDigit() }
                if set.toPrice > 0 { Text("\(setCount(set.toPrice, "product")) not priced").font(.wsSubheadline).foregroundStyle(.secondaryText) }
                if let problem { Label(problem, systemImage: "exclamationmark.triangle").font(.wsSubheadline).foregroundStyle(Tone.danger.textColor).accessibilityIdentifier("supplier.set.problem") }
                if open {
                    Button { sendPrices(set) } label: { Label("Send prices", systemImage: "paperplane") }
                        .buttonStyle(.large())
                        .accessibilityIdentifier("supplier.set.sendPrices")
                }
            } footer: { Text("Only \(buyer) sees your prices. The customer never does.") }
            ownSection(set, open: open)
            commentSection(set, open: open)
            if open {
                Section {
                    if set.claimable {
                        Button { asking = .claim } label: { Label("Claim it", systemImage: "hand.raised.fill") }
                            .buttonStyle(.large())
                            .accessibilityIdentifier("supplier.set.claim")
                    }
                    Button("Not for us", role: .destructive) { asking = .decline }.frame(minHeight: 44)
                }
            }
        }
        .accessibilityIdentifier("supplier.setPage")
        .scrollDismissesKeyboard(.immediately)
        .disabled(action.busy)
    }

    private func lineSection(_ line: PortalSet.Line, set: PortalSet, open: Bool) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(line.qty) × \(line.name)").font(.wsHeadline)
                if let options = SetOption.summary(line.options) { Text(options).font(.wsSubheadline) }
                if let sku = line.sku?.trimmedOrNil { Text(sku).font(.wsFootnote).foregroundStyle(.secondaryText) }
                if line.price?.changed == true {
                    Label("This has changed since you priced it. Check your price and send it again.", systemImage: "exclamationmark.triangle")
                        .font(.wsSubheadline).foregroundStyle(Tone.warning.textColor)
                }
            }
            if open {
                SetNumberField(label: "Price each, ex VAT (\(set.currency))", prompt: "0.00", text: draft(line.uuid, \.price), id: "supplier.set.price.\(line.uuid)")
                SetNumberField(label: "Days to deliver", prompt: "Optional", text: draft(line.uuid, \.days), decimal: false, id: "supplier.set.days.\(line.uuid)")
                TextField("Note (optional)", text: draft(line.uuid, \.note), axis: .vertical)
            } else if let price = line.price {
                DetailRow(label: "Your price each", value: ShopMoney.format(price.unitPriceMinor, currency: set.currency))
            }
        }
    }

    @ViewBuilder
    private func customerSections(_ set: PortalSet) -> some View {
        if let customer = set.customer {
            Section("Who it’s for") {
                Text(customer.company).font(.wsHeadline)
                DetailRow(label: "Contact", value: customer.name)
                if let email = customer.email?.trimmedOrNil { EmailLinkRow(email: email) }
                DetailRow(label: "Going to", value: customer.address)
                DetailRow(label: "End user", value: customer.endUser)
            }
            .accessibilityIdentifier("supplier.set.customer")
            if !customer.forms.isEmpty {
                Section {
                    ForEach(customer.forms) { form in
                        if form.signed {
                            Button { open(form, of: set) } label: {
                                Label { formText(form) } icon: { Image(systemName: "doc.richtext") }
                            }
                            .accessibilityHint("Opens the PDF")
                            .accessibilityIdentifier("supplier.set.form.\(form.code)")
                        } else {
                            Label { formText(form) } icon: { Image(systemName: "hourglass") }
                        }
                    }
                } header: { Text("Export forms") } footer: { Text("Use them only for this order. We keep a record of who opens each one.") }
            }
        } else {
            Section {
                Label("Waiting for the customer to agree to share their details. Who it’s for and their signed forms appear here as soon as they do.", systemImage: "hourglass")
                    .font(.wsSubheadline)
            }
        }
    }

    private func formText(_ form: PortalSet.Customer.Form) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(form.title)
            Text(!form.signed ? "Not signed yet" : form.checked ? "Signed and checked" : "Signed, being checked").font(.wsFootnote).foregroundStyle(.secondaryText)
        }
    }

    @ViewBuilder
    private func ownSection(_ set: PortalSet, open: Bool) -> some View {
        let offers = set.offers ?? []
        if open || !offers.isEmpty {
            Section {
                ForEach(offers) { offer in
                    SetOfferSummary(offer: offer, totalLabel: "Your total")
                    if offer.status == .sent, open {
                        Button("Take it back", role: .destructive) { act("Taken back") { try await api.takeBackSet(uuid, offer: offer.uuid) } }
                            .frame(minHeight: 44)
                    }
                    if let url = offer.url.flatMap(URL.init(string:)) {
                        ShareLink(item: url) { Label("Share the customer’s link", systemImage: "square.and.arrow.up") }.frame(minHeight: 44)
                    }
                }
                if open {
                    Button { making = true } label: { Label("Make your own Set", systemImage: "plus.square.on.square") }
                        .frame(minHeight: 44)
                        .accessibilityIdentifier("supplier.set.own")
                }
            } header: { Text("Have a better idea?") } footer: {
                Text("Make a Set with other products or quantities. \(buyer == "us" ? "We check" : "\(buyer) checks") it, then show\(buyer == "us" ? "" : "s") it to the customer.")
            }
        }
    }

    private func commentSection(_ set: PortalSet, open: Bool) -> some View {
        Section {
            ForEach(set.comments) { SetCommentRow(comment: $0, fallbackName: $0.bySupplier ? "You" : buyer) }
            if open {
                Picker("What’s it about?", selection: $kind) { ForEach(SetSuggestionKind.allCases) { Text($0.title).tag($0) } }
                    .accessibilityIdentifier("supplier.set.kind")
                Picker("Which product?", selection: $about) {
                    Text(kind.needsProduct ? "Choose one" : "All of it").tag("")
                    ForEach(set.lines) { Text($0.name).tag($0.uuid) }
                }
                .accessibilityIdentifier("supplier.set.about")
                TextField("Your comment", text: $words, axis: .vertical).lineLimit(2...6).accessibilityIdentifier("supplier.set.words")
                Button { sendComment() } label: { Label("Send comment", systemImage: "paperplane") }
                    .frame(minHeight: 44)
                    .disabled(words.trimmedOrNil == nil || (kind.needsProduct && about.isEmpty))
                    .accessibilityIdentifier("supplier.set.sendComment")
            }
        } header: { Text("Comments and suggestions") } footer: {
            Text("You can’t change what’s in the Set. Say what to add, swap or leave out, and \(buyer == "us" ? "we" : buyer) can put it to the customer.")
        }
    }

    // MARK: Doing things

    private func draft(_ line: String, _ field: WritableKeyPath<Draft, String>) -> Binding<String> {
        Binding(get: { drafts[line, default: Draft()][keyPath: field] }, set: { drafts[line, default: Draft()][keyPath: field] = $0 })
    }

    static func drafts(of set: PortalSet) -> [String: Draft] {
        Dictionary(uniqueKeysWithValues: set.lines.map { line in
            (line.uuid, Draft(price: line.price.map { ShopMoney.plain($0.unitPriceMinor) } ?? "", days: line.price?.leadDays.map(String.init) ?? "", note: line.price?.note ?? ""))
        })
    }

    /// What to send: lines whose price is new, or was for how the product used to be. Or what's wrong, in words.
    static func prices(_ set: PortalSet, _ drafts: [String: Draft]) -> Result<[PortalPriceBody], SetProblem> {
        let before = Self.drafts(of: set)
        var out: [PortalPriceBody] = []
        for line in set.lines {
            guard let draft = drafts[line.uuid], draft != before[line.uuid] || line.price?.changed == true else { continue }
            guard let days = SetPricing.days(draft.days) else { return .failure(SetProblem("\(line.name): enter whole days, up to 730.")) }
            if draft.price.trimmedOrNil == nil {
                if line.price != nil { out.append(PortalPriceBody(lineUuid: line.uuid)) } else if days != nil || draft.note.trimmedOrNil != nil {
                    return .failure(SetProblem("\(line.name): enter a price too."))
                }
                continue
            }
            guard let price = SetPricing.price(draft.price) else { return .failure(SetProblem("\(line.name): enter a price like 1250.00.")) }
            out.append(PortalPriceBody(lineUuid: line.uuid, unitPriceMinor: price, leadDays: days, note: draft.note.trimmedOrNil))
        }
        return out.isEmpty ? .failure(SetProblem("There’s nothing new to send.")) : .success(out)
    }

    private func sendPrices(_ set: PortalSet) {
        switch Self.prices(set, drafts) {
        case .failure(let wrong): problem = wrong.text
        case .success(let prices):
            problem = nil
            act("Prices sent", keepDrafts: false) { try await api.priceSet(uuid, prices) }
        }
    }

    private func sendComment() {
        let (kind, line, text) = (kind, about.trimmedOrNil, words.trimmedOrNil ?? "")
        Task {
            if await action.run("Comment sent", { show(try await api.commentOnSet(uuid, kind: kind, body: text, line: line), keepDrafts: true) }) {
                words = ""
                about = ""
                self.kind = .comment
            }
        }
    }

    private func open(_ form: PortalSet.Customer.Form, of set: PortalSet) {
        Task {
            await action.run {
                let data = try await api.setForm(set.uuid, code: form.code)
                let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(form.code).pdf")
                try data.write(to: url, options: [.atomic, .completeFileProtection])
                preview = PDFPreviewItem(url: url, title: form.title)
            }
        }
    }

    /// Prices typed and not sent yet stay as they are after anything else.
    private func act(_ saying: String, keepDrafts: Bool = true, _ work: @escaping () async throws -> PortalSet) {
        Task {
            if !(await action.run(saying, { show(try await work(), keepDrafts: keepDrafts) })) {
                // It may have changed, or somebody else has it now.
                if case .validation = action.error, let now = try? await api.set(uuid) { show(now, keepDrafts: true) }
            }
        }
    }

    private func show(_ set: PortalSet, keepDrafts: Bool) {
        state = .loaded(set)
        if !keepDrafts || drafts.isEmpty { drafts = Self.drafts(of: set) }
    }

    private func load() async {
        if state.value == nil { state = .loading }
        do {
            show(try await api.set(uuid), keepDrafts: true)
        } catch {
            let problem = error.asAPIError
            if case .cancelled = problem { return }
            if state.value == nil { state = .failed(problem) } else { action.error = problem }
        }
    }
}

struct SetProblem: Error, Equatable {
    let text: String
    init(_ text: String) { self.text = text }
}

/// A supplier's own Set: from what was asked for, and products from the shop, with their prices.
struct SupplierOwnSetSheet: View {
    let set: PortalSet
    let buyer: String
    let onSent: (PortalSet) -> Void
    @Environment(\.services) private var services
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var note = ""
    @State private var rows: [Row]
    @State private var action = SetAction()
    @State private var problem: String?
    @State private var finding = false

    struct Row: Identifiable, Equatable {
        var id: String
        var fromShop: Bool
        var name: String
        var options: String?
        var qty = "1"
        var price = ""
        var days = ""
    }

    init(set: PortalSet, buyer: String, onSent: @escaping (PortalSet) -> Void) {
        self.set = set
        self.buyer = buyer
        self.onSent = onSent
        _rows = State(initialValue: Self.rows(of: set))
    }

    static func rows(of set: PortalSet) -> [Row] {
        set.lines.map { line in
            let price = line.price?.changed == false ? line.price : nil
            return Row(id: line.uuid, fromShop: false, name: line.name, options: SetOption.summary(line.options), qty: String(line.qty),
                       price: price.map { ShopMoney.plain($0.unitPriceMinor) } ?? "", days: price?.leadDays.map(String.init) ?? "")
        }
    }

    static func body(title: String, note: String, rows: [Row]) -> Result<PortalOfferBody, SetProblem> {
        guard let title = title.trimmedOrNil else { return .failure(SetProblem("Give your Set a name.")) }
        guard !rows.isEmpty else { return .failure(SetProblem("Put at least one product in it.")) }
        var lines: [PortalOfferBody.Line] = []
        for row in rows {
            guard let qty = Int(row.qty.trimmingCharacters(in: .whitespaces)), (1...1000).contains(qty) else { return .failure(SetProblem("\(row.name): how many, from 1 to 1,000?")) }
            guard let price = SetPricing.price(row.price) else { return .failure(SetProblem("\(row.name): enter a price like 1250.00.")) }
            guard let days = SetPricing.days(row.days) else { return .failure(SetProblem("\(row.name): enter whole days, up to 730.")) }
            lines.append(.init(lineUuid: row.fromShop ? nil : row.id, productUuid: row.fromShop ? row.id : nil, qty: qty, unitPriceMinor: price, leadDays: days))
        }
        return .success(PortalOfferBody(title: title, note: note.trimmedOrNil, lines: lines))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name, e.g. Same servers, one bigger switch", text: $title).accessibilityIdentifier("ownSet.title")
                    TextField("Why it’s better (optional)", text: $note, axis: .vertical).lineLimit(2...5)
                } footer: { Text("\(buyer == "us" ? "We check" : "\(buyer) checks") it before the customer sees it. Don’t put your company’s name in it.") }
                ForEach($rows) { $row in
                    Section {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(row.name).font(.wsHeadline)
                            if let options = row.options { Text(options).font(.wsSubheadline).foregroundStyle(.secondaryText) }
                        }
                        SetNumberField(label: "How many", prompt: "1", text: $row.qty, decimal: false, id: "ownSet.qty.\(row.id)")
                        SetNumberField(label: "Price each, ex VAT (\(set.currency))", prompt: "0.00", text: $row.price, id: "ownSet.price.\(row.id)")
                        SetNumberField(label: "Days to deliver", prompt: "Optional", text: $row.days, decimal: false, id: "ownSet.days.\(row.id)")
                        Button("Leave out", role: .destructive) { rows.removeAll { $0.id == row.id } }
                            .accessibilityLabel("Leave out \(row.name)")
                            .accessibilityIdentifier("ownSet.leaveOut.\(row.id)")
                    }
                }
                Section {
                    Button { finding = true } label: { Label("Add a product", systemImage: "plus") }.accessibilityIdentifier("ownSet.add")
                }
                Section {
                    if let problem { Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(Tone.danger.textColor).accessibilityIdentifier("ownSet.problem") }
                    if let error = action.error { InlineErrorRow(error: error) }
                    Button { send() } label: { if action.busy { ProgressView() } else { Label("Send your Set", systemImage: "paperplane") } }
                        .buttonStyle(.large(fill: true))
                        .disabled(action.busy)
                        .accessibilityIdentifier("ownSet.send")
                        .listRowBackground(Color.clear)
                        .listRowInsets(EdgeInsets())
                }
            }
            .scrollDismissesKeyboard(.immediately)
            .navigationTitle("Your own Set")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .wsCancel) { Button("Cancel") { dismiss() }.disabled(action.busy) } }
            .navigationDestination(isPresented: $finding) {
                SupplierProductSearch(set: set.uuid) { product in
                    if !rows.contains(where: { $0.id == product.uuid }) { rows.append(Row(id: product.uuid, fromShop: true, name: product.name)) }
                    finding = false
                }
            }
        }
        .interactiveDismissDisabled(action.busy || title.trimmedOrNil != nil)
    }

    private func send() {
        switch Self.body(title: title, note: note, rows: rows) {
        case .failure(let wrong): problem = wrong.text
        case .success(let body):
            problem = nil
            Task {
                await action.run {
                    let now = try await services.supplierPortal.offerSet(set.uuid, body)
                    dismiss()
                    onSent(now)
                }
            }
        }
    }
}

private struct SupplierProductSearch: View {
    let set: String
    let onPick: (PortalSetProduct) -> Void
    @Environment(\.services) private var services
    @State private var search = ""
    @State private var found: [PortalSetProduct]?
    @State private var error: APIError?

    var body: some View {
        List {
            if let error { InlineErrorRow(error: error) }
            ForEach(found ?? []) { product in
                Button { onPick(product) } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(product.name).foregroundStyle(.primary)
                        if let sku = product.sku?.trimmedOrNil { Text(sku).font(.wsFootnote).foregroundStyle(.secondaryText) }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("ownSet.product.\(product.uuid)")
            }
        }
        .overlay {
            if found?.isEmpty == true {
                ContentUnavailableView("Nothing found", systemImage: "magnifyingglass", description: Text("Tell us about it in a comment instead."))
            } else if found == nil, error == nil {
                ContentUnavailableView("Search the shop", systemImage: "magnifyingglass", description: Text("Type a product’s name or code."))
            }
        }
        .navigationTitle("Add a product")
        .navigationBarTitleDisplayMode(.inline)
        .wsSheetSearchable(text: $search, prompt: "Name or code")
        .task(id: search) {
            guard let words = search.trimmedOrNil, words.count > 1 else { found = nil; return }
            try? await Task.sleep(for: .milliseconds(300))
            if Task.isCancelled { return }
            do {
                found = try await services.supplierPortal.productsForSet(set, search: words)
                error = nil
            } catch {
                let problem = error.asAPIError
                if case .cancelled = problem { return }
                self.error = problem
            }
        }
    }
}
