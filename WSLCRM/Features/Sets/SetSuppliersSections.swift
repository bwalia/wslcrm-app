import SwiftUI

/// What each supplier would charge us for a Set, what they say, and turning it into the customer's price. Only staff see any of it.
struct SetSuppliersSections: View {
    let set: CustomerSet
    let data: SetSuppliers
    let canEdit: Bool
    let action: SetAction
    let onData: (SetSuppliers) -> Void
    let onSet: (CustomerSet) -> Void

    var body: some View {
        Section {
            if data.asked.isEmpty { Text("Nobody has been asked yet.").foregroundStyle(.secondaryText) }
            ForEach(data.asked) { sent in
                NavigationLink {
                    SetSupplierView(sentId: sent.uuid, set: set, start: data, canEdit: canEdit, onData: onData, onSet: onSet)
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(sent.supplierName).font(.wsHeadline)
                            Spacer(minLength: 12)
                            let cost = sent.cost(of: set.lines)
                            if cost.missing < set.lines.count { Text(ShopMoney.format(cost.total, currency: set.currency) ?? "").font(.wsHeadline).monospacedDigit() }
                        }
                        StatusBadge(text: sent.status.title, systemImage: sent.status.systemImage, tone: sent.status.tone)
                        Text(Self.summary(sent, set.lines)).font(.wsFootnote).foregroundStyle(.secondaryText)
                    }
                    .padding(.vertical, 2)
                }
                .accessibilityIdentifier("set.supplier.\(sent.supplierUuid)")
            }
            if canEdit {
                NavigationLink { AskSuppliersView(set: set, data: data, onAsked: onData) } label: { Label("Ask suppliers for prices", systemImage: "paperplane") }
                    .accessibilityIdentifier("set.askSuppliers")
            }
        } header: { Text("Suppliers") } footer: { Text("What it would cost us. The customer never sees suppliers or their prices.") }
    }

    static func summary(_ sent: SetSuppliers.Sent, _ lines: [CustomerSetLine]) -> String {
        let missing = sent.cost(of: lines).missing
        let waiting = (sent.offers ?? []).filter { $0.status == .sent }.count
        return [missing == 0 ? "Everything priced" : missing == lines.count ? "No prices yet" : "\(setCount(missing, "product")) not priced",
                sent.comments.isEmpty ? nil : setCount(sent.comments.count, "comment"),
                waiting > 0 ? "\(setCount(waiting, "Set")) of their own to look at" : nil].compactMap { $0 }.joined(separator: " · ")
    }
}

/// Choose who to ask, and what they'll see it called.
private struct AskSuppliersView: View {
    let set: CustomerSet
    let data: SetSuppliers
    let onAsked: (SetSuppliers) -> Void
    @Environment(\.services) private var services
    @Environment(\.dismiss) private var dismiss
    @State private var chosen: Set<String> = []
    @State private var title = ""
    @State private var brief = ""
    @State private var action = SetAction()
    @State private var answer: String?

    var body: some View {
        Form {
            Section("Who to ask") {
                if data.suppliers.isEmpty { Text("Add a supplier first, in Shop, Suppliers.") }
                ForEach(data.suppliers) { supplier in
                    Toggle(isOn: Binding(get: { chosen.contains(supplier.uuid) }, set: { if $0 { chosen.insert(supplier.uuid) } else { chosen.remove(supplier.uuid) } })) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(supplier.name)
                            if !supplier.inPortal || supplier.asked {
                                Text(supplier.inPortal ? "Asked before" : "Nobody there has a portal login yet, so they can’t see it until you add one")
                                    .font(.wsFootnote).foregroundStyle(.secondaryText)
                            }
                        }
                    }
                    .accessibilityIdentifier("ask.supplier.\(supplier.uuid)")
                }
            }
            Section {
                TextField("What they’ll see it called", text: $title).accessibilityIdentifier("ask.title")
                TextField("Message (optional)", text: $brief, axis: .vertical).lineLimit(2...6)
            } footer: { Text("They see the products, options, how many and the country. Not the customer, your notes or your prices.") }
            Section {
                if let error = action.error { InlineErrorRow(error: error) }
                Button { ask() } label: { if action.busy { ProgressView() } else { Label("Ask them", systemImage: "paperplane") } }
                    .buttonStyle(.large(fill: true))
                    .disabled(action.busy || chosen.isEmpty || title.trimmedOrNil == nil)
                    .accessibilityIdentifier("ask.send")
                    .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
            }
        }
        .navigationTitle("Ask suppliers")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { if title.isEmpty { title = data.asked.first?.title ?? "" } }
        .alert("Asked", isPresented: .init(get: { answer != nil }, set: { if !$0 { answer = nil } })) { Button("OK") { dismiss() } } message: { Text(answer ?? "") }
    }

    private func ask() {
        Task {
            await action.run {
                let now = try await services.shop.askSuppliers(set.uuid, suppliers: chosen.sorted(), title: title.trimmedOrNil ?? "", brief: brief.trimmedOrNil)
                onAsked(now)
                answer = (now.emailed ?? 0) > 0 ? "It’s in their portal, and \(setCount(now.emailed ?? 0, "email")) went." : "It’s in their portal. No email was sent."
            }
        }
    }
}

/// One supplier's prices, suggestions and own Sets.
private struct SetSupplierView: View {
    let sentId: String
    @State var set: CustomerSet
    let canEdit: Bool
    let onData: (SetSuppliers) -> Void
    let onSet: (CustomerSet) -> Void
    @Environment(\.services) private var services
    @Environment(\.dismiss) private var dismiss
    @State private var data: SetSuppliers
    @State private var action = SetAction()
    @State private var add = "10"
    @State private var message = ""
    @State private var using = false
    @State private var takingBack = false
    @State private var showing: SetComment?
    @State private var approving: SetOffer?
    @State private var refusing: SetOffer?

    init(sentId: String, set: CustomerSet, start: SetSuppliers, canEdit: Bool, onData: @escaping (SetSuppliers) -> Void, onSet: @escaping (CustomerSet) -> Void) {
        self.sentId = sentId
        _set = State(initialValue: set)
        _data = State(initialValue: start)
        self.canEdit = canEdit
        self.onData = onData
        self.onSet = onSet
    }

    private var api: ShopAPI { services.shop }
    private var sent: SetSuppliers.Sent? { data.asked.first { $0.uuid == sentId } }

    var body: some View {
        Group { if let sent { page(sent) } else { ContentUnavailableView("Taken back", systemImage: "tray", description: Text("This isn’t with the supplier any more.")) } }
            .navigationTitle(sent?.supplierName ?? "Supplier")
            .navigationBarTitleDisplayMode(.inline)
            .safeAreaInset(edge: .bottom) { SetDoneBanner(action: action) }
            .sheet(item: $showing) { comment in
                SetWordsSheet(title: "Show to the customer", start: comment.body, button: "Show it",
                              note: "They can say yes or no. It changes nothing by itself, and doesn’t say which supplier it came from.") { words in
                    try await api.showSuggestion(sentId, comment: comment.uuid, text: words)
                } onDone: { keep($0); action.done = "The customer can see it" }
            }
            .sheet(item: $approving) { offer in
                ApproveOfferSheet(sentId: sentId, offer: offer) { keep($0); action.done = "It’s in the customer’s project" }
            }
            .alert("Say no to this?", isPresented: .init(get: { refusing != nil }, set: { if !$0 { refusing = nil } }), presenting: refusing) { offer in
                Button("Say no", role: .destructive) { act("Done") { try await api.refuseOffer(sentId, offer: offer.uuid) } }
                Button("Cancel", role: .cancel) {}
            } message: { _ in Text("The customer never sees it. The supplier sees that it wasn’t used.") }
    }

    private func page(_ sent: SetSuppliers.Sent) -> some View {
        List {
            Section {
                StatusBadge(text: sent.status.title, systemImage: sent.status.systemImage, tone: sent.status.tone)
                Text("They see it as “\(sent.title)”. \(sent.openedAt.flatMap { Formatters.dateTime($0) }.map { "Opened \($0)." } ?? "Not opened yet.")").font(.wsSubheadline)
                if sent.status == .claimed {
                    Text(data.customerOk == true ? "The customer agreed, so they can see who it’s for and the signed forms."
                         : "They can’t see who it’s for or any forms: the customer hasn’t agreed yet.").font(.wsSubheadline)
                }
                if let error = action.error { InlineErrorRow(error: error) }
            }
            pricesSection(sent)
            if let offers = sent.offers, !offers.isEmpty {
                Section("Sets they suggest") {
                    ForEach(offers) { offer in
                        SetOfferSummary(offer: offer, totalLabel: "Costs us")
                        if canEdit, offer.status == .sent {
                            Button { approving = offer } label: { Label("Give it to the customer", systemImage: "checkmark.circle") }
                                .frame(minHeight: 44).accessibilityIdentifier("offer.approve.\(offer.uuid)")
                            Button("Say no", role: .destructive) { refusing = offer }.frame(minHeight: 44)
                        }
                        if let url = offer.url.flatMap(URL.init(string:)) {
                            ShareLink(item: url) { Label("Share the customer’s link", systemImage: "square.and.arrow.up") }.frame(minHeight: 44)
                        }
                    }
                }
            }
            commentsSection(sent)
            if let opens = sent.opens, !opens.isEmpty {
                Section("What they’ve opened") {
                    ForEach(Array(opens.enumerated()), id: \.offset) { _, open in
                        LabeledContent(open.what == "details" ? "The customer’s details" : open.what + ((open.revision ?? 1) > 1 ? ", version \(open.revision ?? 1)" : "")) {
                            Text([Formatters.dateTime(open.at), open.by].compactMap { $0 }.joined(separator: ", "))
                        }
                    }
                }
            }
            if canEdit {
                Section {
                    Button("Take this back from them", role: .destructive) { takingBack = true }
                        .confirmationDialog("Take this back from \(sent.supplierName)?", isPresented: $takingBack, titleVisibility: .visible) {
                            Button("Take it back", role: .destructive) { Task { if await action.run(nil, { keep(try await api.takeBackFromSupplier(sentId)) }) { dismiss() } } }
                        } message: { Text("It leaves their portal. What they said stays here, and you can ask them again.") }
                }
            }
        }
        .accessibilityIdentifier("setSupplier.page")
        .scrollDismissesKeyboard(.immediately)
        .disabled(action.busy)
    }

    private func pricesSection(_ sent: SetSuppliers.Sent) -> some View {
        let cost = sent.cost(of: set.lines)
        return Section {
            ForEach(set.lines) { line in
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(line.qty) × \(line.name)")
                        if let price = sent.prices[line.uuid] {
                            let words = [price.changed ? "Priced before it changed" : nil, price.leadDays.map { setCount($0, "day") }, price.note?.trimmedOrNil].compactMap { $0 }.joined(separator: " · ")
                            if !words.isEmpty { Text(words).font(.wsFootnote).foregroundStyle(.secondaryText) }
                        }
                    }
                    Spacer(minLength: 12)
                    if let price = sent.prices[line.uuid] {
                        Text(ShopMoney.format(price.unitPriceMinor, currency: set.currency) ?? "").monospacedDigit().strikethrough(price.changed)
                    } else { Text("No price yet").foregroundStyle(.secondaryText) }
                }
            }
            if cost.missing < set.lines.count {
                LabeledContent("Our cost") { Text(ShopMoney.format(cost.total, currency: set.currency) ?? "").bold().monospacedDigit() }
                if canEdit {
                    SetNumberField(label: "Add to it (%)", prompt: "10", text: $add, id: "setSupplier.add")
                    if let percent = SetPricing.percent(add) {
                        let pays = ShopMoney.format(sent.customerPays(for: set.lines, adding: percent), currency: set.currency) ?? ""
                        LabeledContent("Customer pays, ex VAT") { Text(pays).bold().monospacedDigit() }.accessibilityIdentifier("setSupplier.pays")
                        Button { using = true } label: { Label("Use for the customer", systemImage: "checkmark.circle") }
                            .frame(minHeight: 44)
                            .accessibilityIdentifier("setSupplier.use")
                            .confirmationDialog("Use these prices?", isPresented: $using, titleVisibility: .visible) {
                                Button("Use these prices") { use(percent) }
                            } message: {
                                Text("The customer pays \(pays) ex VAT for what’s priced." + (cost.missing > 0 ? " The rest keeps its price." : "")
                                     + (set.customerSees ? " They see the new prices straight away." : ""))
                            }
                    } else { Text("From 0 to 500.").foregroundStyle(Tone.danger.textColor) }
                }
            }
        } header: { Text("What they’d charge us, each, ex VAT") }
    }

    private func commentsSection(_ sent: SetSuppliers.Sent) -> some View {
        Section("Comments") {
            ForEach(sent.comments) { comment in
                SetCommentRow(comment: comment, fallbackName: comment.bySupplier ? sent.supplierName : "We wrote") {
                    if canEdit, comment.bySupplier, comment.answer == nil {
                        if comment.shownText != nil {
                            Button("Hide from the customer") { act("Hidden") { try await api.showSuggestion(sentId, comment: comment.uuid, text: nil) } }
                                .buttonStyle(.borderless).frame(minHeight: 44)
                        } else if set.customerSees {
                            Button("Show to the customer") { showing = comment }.buttonStyle(.borderless).frame(minHeight: 44)
                                .accessibilityIdentifier("comment.show.\(comment.uuid)")
                        } else {
                            Text("Give this Set to the customer first to show them this.").font(.wsFootnote).foregroundStyle(.secondaryText)
                        }
                    }
                }
            }
            if canEdit {
                TextField("Write to \(sent.supplierName)", text: $message, axis: .vertical).lineLimit(1...5).accessibilityIdentifier("setSupplier.message")
                Button { write() } label: { Label("Send", systemImage: "paperplane") }.disabled(message.trimmedOrNil == nil).accessibilityIdentifier("setSupplier.send")
            }
        }
    }

    private func keep(_ now: SetSuppliers) {
        data = now
        onData(now)
    }

    private func act(_ saying: String, _ work: @escaping () async throws -> SetSuppliers) { Task { await action.run(saying) { keep(try await work()) } } }

    private func write() {
        guard let words = message.trimmedOrNil else { return }
        Task { if await action.run("Sent", { keep(try await api.writeToSetSupplier(sentId, words)) }) { message = "" } }
    }

    private func use(_ percent: Double) {
        Task {
            await action.run {
                let used = try await api.useSupplierPrices(sentId, version: set.version, adding: percent)
                set = used.list
                onSet(used.list)
                action.done = nil
            }
            if action.error == nil { action.done = "The customer’s prices are set" }
        }
    }
}

/// Words to check before somebody else reads them.
private struct SetWordsSheet: View {
    let title: String
    let start: String
    let button: String
    let note: String
    let send: (String) async throws -> SetSuppliers
    let onDone: (SetSuppliers) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var words = ""
    @State private var action = SetAction()

    var body: some View {
        NavigationStack {
            Form {
                Section { TextField("What they’ll read", text: $words, axis: .vertical).lineLimit(3...10).accessibilityIdentifier("words.text") } footer: { Text(note) }
                if let error = action.error { Section { InlineErrorRow(error: error) } }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .wsCancel) { Button("Cancel") { dismiss() }.disabled(action.busy) }
                ToolbarItem(placement: .confirmationAction) {
                    Button(button) { Task { await action.run { let now = try await send(words.trimmedOrNil ?? ""); dismiss(); onDone(now) } } }
                        .disabled(action.busy || words.trimmedOrNil == nil).accessibilityIdentifier("words.send")
                }
            }
            .onAppear { if words.isEmpty { words = start } }
        }
    }
}

/// A supplier's own Set becomes the customer's: its name, its note and how much we add.
private struct ApproveOfferSheet: View {
    let sentId: String
    let offer: SetOffer
    let onDone: (SetSuppliers) -> Void
    @Environment(\.services) private var services
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var note = ""
    @State private var add = "10"
    @State private var action = SetAction()

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name they’ll see", text: $title).accessibilityIdentifier("approve.title")
                    TextField("Note they’ll see (optional)", text: $note, axis: .vertical).lineLimit(2...6)
                } footer: { Text("It’s added to their project beside what’s there. They aren’t told it came from a supplier, and no email is sent.") }
                Section {
                    LabeledContent("Costs us") { Text(ShopMoney.format(offer.totalMinor, currency: offer.currency) ?? "").monospacedDigit() }
                    SetNumberField(label: "Add to it (%)", prompt: "10", text: $add, id: "approve.add")
                    if let percent = SetPricing.percent(add) {
                        LabeledContent("Customer pays, ex VAT") { Text(ShopMoney.format(offer.customerPays(adding: percent), currency: offer.currency) ?? "").bold().monospacedDigit() }
                            .accessibilityIdentifier("approve.pays")
                    } else { Text("From 0 to 500.").foregroundStyle(Tone.danger.textColor) }
                }
                Section {
                    if let error = action.error { InlineErrorRow(error: error) }
                    Button { approve() } label: { if action.busy { ProgressView() } else { Text("Give it to them") } }
                        .buttonStyle(.large(fill: true))
                        .disabled(action.busy || SetPricing.percent(add) == nil || title.trimmedOrNil == nil)
                        .accessibilityIdentifier("approve.give")
                        .listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                }
            }
            .scrollDismissesKeyboard(.immediately)
            .navigationTitle("Give to the customer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .wsCancel) { Button("Cancel") { dismiss() }.disabled(action.busy) } }
            .onAppear { if title.isEmpty { title = offer.title; note = offer.note ?? "" } }
        }
        .interactiveDismissDisabled(action.busy)
    }

    private func approve() {
        guard let percent = SetPricing.percent(add), let title = title.trimmedOrNil else { return }
        Task {
            await action.run {
                let now = try await services.shop.approveOffer(sentId, offer: offer.uuid, adding: percent, title: title, note: note.trimmedOrNil ?? "")
                dismiss()
                onDone(now)
            }
        }
    }
}
