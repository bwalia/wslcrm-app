import SwiftUI

// Leads: every lead on one screen. The lead page's journey strip, "What to do now", the conversation (oldest first)
// and "Do it here" (Reply, Price, Suppliers, Pass on, Call, Order). The words of each step come from the server;
// money (lines, VAT, totals) is shown exactly as the server's preview gives it. Nothing is sent until a person
// presses Send.

// MARK: - Journey

/// Asked → Answered → Price → Won → Ordered → Delivered → Paid: the done ones ticked, the one now marked.
struct LeadJourneyStrip: View {
    let steps: [LeadJourneyStep]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(Array(steps.enumerated()), id: \.element.id) { index, step in
                    HStack(spacing: 3) {
                        if step.isDone { Image(systemName: "checkmark.circle.fill").font(.wsCaption) }
                        Text(step.label).font(.wsCaption.weight(step.isNow ? .bold : .regular))
                    }
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .foregroundStyle(step.isNow ? Tone.brand.textColor : step.isDone ? Tone.success.textColor : Color.secondaryText)
                    .background(step.isNow ? Tone.brand.color.opacity(0.15) : Color.clear, in: Capsule())
                    if index < steps.count - 1 {
                        Image(systemName: "chevron.right").font(.wsCaption).foregroundStyle(.secondaryText)
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Self.spoken(steps))
        .accessibilityIdentifier("lead.journey")
    }

    /// "Done: Asked, Answered. Now: Price".
    nonisolated static func spoken(_ steps: [LeadJourneyStep]) -> String {
        let done = steps.filter(\.isDone).map(\.label)
        var parts: [String] = []
        if !done.isEmpty { parts.append("Done: " + done.joined(separator: ", ")) }
        if let now = steps.first(where: \.isNow)?.label { parts.append("Now: \(now)") }
        return parts.isEmpty ? "Nothing done yet" : parts.joined(separator: ". ")
    }
}

// MARK: - What to do now

/// The one next step in the server's words, and the button that opens the tab to do it.
struct LeadNowCard: View {
    /// "Jane said yes": offered once they've been answered and until the lead is won.
    struct SaidYes {
        let title: String
        /// May make the deal (crm_deals); otherwise a manager is asked.
        let allowed: Bool
        let firstName: String
        let press: () -> Void
    }

    let now: LeadNow
    let canWork: Bool
    let open: (LeadDeskTab) -> Void
    var saidYes: SaidYes?
    /// Plan a reminder (a step with a time); nil when there's nothing to remind about.
    var remind: (() -> Void)?

    /// The card's heading, by where the lead is (as on the web).
    private var heading: String {
        switch now.group {
        case "waiting": "Nothing to do yet"
        case "won": "They said yes"
        case "closed": "Not going ahead"
        default: "What to do now"
        }
    }

    var body: some View {
        DetailSection(heading, systemImage: now.group == "won" ? "hand.thumbsup.fill" : "flag.fill") {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(now.title).font(.wsTitle3.weight(.semibold)).fixedSize(horizontal: false, vertical: true)
                    if now.late { StatusBadge(text: "Late", systemImage: "exclamationmark.circle.fill", tone: .danger) }
                }
                if let detail = now.detail {
                    Text(detail).font(.wsSubheadline)
                        .foregroundStyle(now.late ? Tone.danger.textColor : Color.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let quote = now.quote { LeadQuoteBlock(text: quote) }
            }
            .padding(.vertical, 4)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("lead.now")
            if canWork, let tab = now.tab, let button = now.button {
                LeadDeskMainButton(title: button, systemImage: tab.systemImage) { open(tab) }
                    .listRowSeparator(.hidden)
                    .accessibilityIdentifier("lead.now.button")
            }
            if canWork, let saidYes {
                if saidYes.allowed {
                    Button { saidYes.press() } label: { Label(saidYes.title, systemImage: "hand.thumbsup") }
                        .buttonStyle(.action)
                        .accessibilityIdentifier("lead.now.won")
                } else {
                    Text("When \(saidYes.firstName) says yes, ask a manager to mark it won.")
                        .font(.wsCaption).foregroundStyle(.secondaryText)
                }
            }
            if canWork, let remind, now.group == "todo" || now.group == "waiting" {
                Button { remind() } label: { Label("Remind me", systemImage: "alarm") }
                    .buttonStyle(.borderless)
                    .font(.wsSubheadline)
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("lead.now.remind")
            }
        }
    }
}

/// The customer's own words, quoted.
struct LeadQuoteBlock: View {
    let text: String
    var lineLimit = 6
    @Environment(\.detailLayout) private var layout

    var body: some View {
        ExpandableText(text: text, lineLimit: lineLimit, font: .wsSubheadline)
            .padding(.vertical, 10).padding(.leading, 14).padding(.trailing, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(layout == .list ? Color(.secondarySystemBackground) : Palette.canvas,
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(alignment: .leading) {
                Capsule().fill(Color.accentColor.opacity(0.6)).frame(width: 3).padding(.vertical, 8).padding(.leading, 4)
            }
    }
}

/// The main button of a card: big and full width on a phone, a desktop button on an iPad or a Mac.
struct LeadDeskMainButton: View {
    let title: String
    var systemImage: String?
    var busy = false
    var tone: Tone = .brand
    let action: () -> Void
    @Environment(\.detailLayout) private var layout

    var body: some View {
        let button = Button(action: action) {
            HStack(spacing: 8) {
                if busy { ProgressView().tint(.white) }
                if let systemImage { Label(title, systemImage: systemImage) } else { Text(title) }
            }
        }
        if layout == .list {
            button.buttonStyle(.large(tone))
        } else {
            button.buttonStyle(.action(prominent: true, tone: tone))
        }
    }
}

private struct LeadDeskField: ViewModifier {
    @Environment(\.detailLayout) private var layout

    func body(content: Content) -> some View {
        if layout == .cards {
            content.textFieldStyle(.roundedBorder)
        } else {
            content
        }
    }
}

extension View {
    /// A text field of the lead page: the list's own row on a phone, a bordered box on a card.
    func leadDeskField() -> some View { modifier(LeadDeskField()) }
}

// MARK: - Conversation

/// Everything said on the lead, oldest first: the customer on one side, the team on the other, suppliers marked as
/// private, events in the middle. The newest few show; the rest are one tap away.
struct LeadConversationSection: View {
    let items: [LeadConversationItem]
    let firstName: String
    let currency: String
    let canWork: Bool
    let model: LeadDeskModel
    /// Tell the page what happened ("Stopped. Nothing was sent…").
    let notice: (String) -> Void
    let changed: () async -> Void
    @State private var showAll = false

    static let preview = 6

    private var visible: [LeadConversationItem] {
        showAll || items.count <= Self.preview ? items : Array(items.suffix(Self.preview))
    }

    var body: some View {
        DetailSection("Conversation", systemImage: "bubble.left.and.bubble.right") {
            if items.isEmpty {
                Text("Nothing said yet.").font(.wsSubheadline).foregroundStyle(.secondaryText)
            }
            if !showAll, items.count > Self.preview {
                Button("Show \(items.count - Self.preview) earlier") { showAll = true }
                    .buttonStyle(.borderless)
                    .font(.wsSubheadline)
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("lead.conversation.earlier")
            }
            ForEach(visible) { item in
                LeadConversationRow(item: item, firstName: firstName, currency: currency, canWork: canWork,
                                    busy: model.replyBusy ? "undo" : model.priceBusy,
                                    use: { prices in
                                        Task {
                                            if let text = await model.usePrices(prices) {
                                                notice(text)
                                                await changed()
                                            }
                                        }
                                    },
                                    undo: { outbox in
                                        Task {
                                            if let text = await model.undoReply(outbox) { notice(text) }
                                        }
                                    })
                    .listRowSeparator(.hidden)
            }
            if let error = model.priceError, model.tab != .price {
                InlineErrorRow(error: error)
            }
        }
    }
}

/// One thing said or done: a message, a call, a note, a price, or an event.
struct LeadConversationRow: View {
    let item: LeadConversationItem
    let firstName: String
    let currency: String
    let canWork: Bool
    /// What is running ("use-<uuid>", "undo"), so its button waits.
    let busy: String?
    let use: (LeadSupplierPrices) -> Void
    let undo: (String) -> Void
    @Environment(\.detailLayout) private var layout

    var body: some View {
        if item.isEvent {
            event
        } else {
            bubble
        }
    }

    private var event: some View {
        VStack(spacing: 2) {
            Label(item.title ?? item.text ?? "Something happened", systemImage: "flag.fill")
                .font(.wsCaption.weight(.semibold))
            if item.title != nil, let text = item.text { Text(text).font(.wsCaption) }
            if let at = Formatters.dateTime(item.at) { Text(at).font(.wsCaption) }
        }
        .foregroundStyle(.secondaryText)
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private var ours: Bool { item.side == "us" }

    private var who: String {
        switch item.side {
        case "them": item.who ?? firstName
        case "us": item.who ?? "You"
        case "supplier": item.who ?? "A supplier"
        default: item.who ?? ""
        }
    }

    private var symbol: String {
        switch item.kind {
        case "call": "phone.fill"
        case "note": "note.text"
        case "price": "sterlingsign.circle.fill"
        default:
            switch item.channel {
            case "whatsapp": "message.fill"
            case "website", "form", "web": "globe"
            case "chat": "bubble.left.fill"
            default: "envelope.fill"
            }
        }
    }

    private var fill: Color {
        if ours { return Tone.brand.color.opacity(0.12) }
        if item.side == "supplier" { return Tone.warning.color.opacity(0.10) }
        return layout == .list ? Color(.secondarySystemBackground) : Palette.canvas
    }

    private var meta: String {
        var parts = [who]
        if ours, let to = item.toName { parts[0] = "\(who) to \(to)" }
        if let channel = item.channelLabel { parts.append(channel) }
        if let at = Formatters.dateTime(item.at) { parts.append(at) }
        return parts.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private var bubble: some View {
        HStack(alignment: .top, spacing: 0) {
            if ours { Spacer(minLength: 32) }
            VStack(alignment: .leading, spacing: 6) {
                Label(meta, systemImage: symbol)
                    .font(.wsCaption)
                    .foregroundStyle(.secondaryText)
                badges
                if let subject = item.subject { Text(subject).font(.wsSubheadline.weight(.semibold)) }
                if item.kind == "call" {
                    Text(item.title ?? "Call").font(.wsSubheadline.weight(.semibold))
                    if let outcome = item.outcomeLabel { Text(outcome).font(.wsSubheadline) }
                }
                if let text = item.text {
                    ExpandableText(text: text, lineLimit: 6, font: .wsSubheadline)
                        .textSelection(.enabled)
                }
                if let prices = item.supplierPrices {
                    LeadSupplierPricesView(prices: prices, currency: currency, canUse: canWork,
                                           busy: busy == "use-\(prices.uuid)") { use(prices) }
                }
                sending
            }
            .padding(10)
            .frame(maxWidth: 560, alignment: .leading)
            .background(fill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                if item.isPrivate {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Tone.warning.color.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                }
            }
            if !ours { Spacer(minLength: 32) }
        }
        .padding(.vertical, 2)
        .accessibilityIdentifier("lead.conversation.\(item.id)")
    }

    @ViewBuilder
    private var badges: some View {
        let shown = item.isPrivate || item.automatic || item.unverified || item.typedByTeam || item.kind == "price"
        if shown {
            DetailChips {
                if item.isPrivate {
                    StatusBadge(text: "Only your team sees this", systemImage: "lock.fill", tone: .warning)
                }
                if item.automatic {
                    StatusBadge(text: "Automatic reply", systemImage: "wand.and.stars", tone: .info)
                }
                if item.unverified {
                    StatusBadge(text: "Not verified", systemImage: "questionmark.circle", tone: .warning)
                }
                if item.typedByTeam {
                    StatusBadge(text: "Typed in by your team", systemImage: "keyboard", tone: .neutral)
                }
                if item.kind == "price" {
                    StatusBadge(text: item.quoteUuid != nil ? "Quote they can accept online" : "Price",
                                systemImage: "sterlingsign.circle", tone: .success)
                }
            }
        }
    }

    /// An email waiting to go: the seconds left and Undo; one that failed says why.
    @ViewBuilder
    private var sending: some View {
        switch item.status {
        case "queued":
            if item.canUndo, let until = item.sendAfter, let outbox = item.outboxUuid, canWork {
                LeadSendCountdown(until: until, busy: busy == "undo") { undo(outbox) }
            } else {
                Label("Waiting to go", systemImage: "clock").font(.wsCaption).foregroundStyle(.secondaryText)
            }
        case "sending":
            Label("Sending now", systemImage: "paperplane").font(.wsCaption).foregroundStyle(.secondaryText)
        case "failed":
            Label(item.error ?? "This email didn't go. Try sending it again.", systemImage: "exclamationmark.triangle")
                .font(.wsCaption).foregroundStyle(Tone.danger.textColor)
        default:
            EmptyView()
        }
    }
}

/// "Sending in 7 seconds" with Undo, counting down to `until`.
struct LeadSendCountdown: View {
    let until: Date
    var busy = false
    let undo: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let left = max(0, Int(until.timeIntervalSince(context.date).rounded(.up)))
            HStack(spacing: 10) {
                if left > 0 {
                    Label("Sending in \(left) second\(left == 1 ? "" : "s")", systemImage: "clock")
                        .font(.wsSubheadline.weight(.semibold))
                        .monospacedDigit()
                    Spacer(minLength: 8)
                    Button { undo() } label: {
                        HStack(spacing: 6) {
                            if busy { ProgressView() }
                            Label("Undo", systemImage: "arrow.uturn.backward")
                        }
                    }
                    .buttonStyle(.action)
                    .disabled(busy)
                    .accessibilityIdentifier("lead.reply.undo")
                } else {
                    Label("Sending now", systemImage: "paperplane").font(.wsSubheadline)
                }
            }
        }
    }
}

/// The prices the AI read from a supplier's email, each with the supplier's own words, and "Use these prices".
struct LeadSupplierPricesView: View {
    let prices: LeadSupplierPrices
    let currency: String
    let canUse: Bool
    var busy = false
    let use: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if prices.isReading {
                Label("Reading the prices in this email…", systemImage: "sparkles")
                    .font(.wsSubheadline).foregroundStyle(.secondaryText)
            } else if prices.status == "failed" || (prices.prices.isEmpty && !prices.isUsed) {
                Label(prices.error ?? "No prices could be read from this email. Put them on the items yourself.",
                      systemImage: "exclamationmark.triangle")
                    .font(.wsCaption).foregroundStyle(.secondaryText)
            } else {
                Text(prices.isUsed ? "Prices from this email, now on the lead" : "Prices in this email")
                    .font(.wsCaption.weight(.semibold))
                ForEach(prices.prices) { price in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(price.name).font(.wsSubheadline)
                            Spacer(minLength: 8)
                            Text(Self.each(price, currency: currency)).font(.wsSubheadline).monospacedDigit()
                        }
                        if let quote = price.quote {
                            Text("“\(quote)”").font(.wsCaption).italic().foregroundStyle(.secondaryText)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
                if prices.dropped > 0 {
                    Text(prices.dropped == 1
                         ? "1 more price was left out: it didn't match the email's words. Check the email."
                         : "\(prices.dropped) more prices were left out: they didn't match the email's words. Check the email.")
                        .font(.wsCaption).foregroundStyle(.secondaryText)
                }
                if prices.isReady, canUse {
                    Button(action: use) {
                        HStack(spacing: 6) {
                            if busy { ProgressView().tint(.white) }
                            Label("Use these prices", systemImage: "checkmark.circle")
                        }
                    }
                    .buttonStyle(.action(prominent: true))
                    .disabled(busy)
                    .accessibilityIdentifier("lead.prices.use")
                } else if prices.isUsed {
                    Label("Used\(prices.usedAt.flatMap { " " + (Formatters.dateTime($0) ?? "") } ?? "")",
                          systemImage: "checkmark.circle.fill")
                        .font(.wsCaption).foregroundStyle(Tone.success.textColor)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.card.opacity(0.7), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    /// "2 × £3,650.00 each" (the supplier's figures, not worked out here).
    nonisolated static func each(_ price: LeadSupplierPrices.Price, currency: String) -> String {
        let money = price.unitPrice.flatMap { Formatters.money($0, currency: currency) } ?? "no price"
        guard let qty = price.qty else { return "\(money) each" }
        return "\(LeadDeskText.quantity(qty)) × \(money) each"
    }
}

enum LeadDeskText {
    /// The id of "Do it here"'s tab row, to scroll the page to it.
    static let deskAnchor = "lead.desk"

    /// 2, 1.5: a quantity as people write it.
    static func quantity(_ value: Decimal) -> String { NSDecimalNumber(decimal: value).stringValue }
}

// MARK: - Do it here

/// What the tabs need from the lead page: its windows (edit the lead, the items, log a call, an introduction, pass
/// to a partner), a call, the notice, and a reload once something has gone.
struct LeadDeskActions {
    /// Opens the lead's form to add an email address or a phone number; nil when they may not edit it.
    var editLead: (() -> Void)?
    var editItems: () -> Void
    var call: () -> Void
    var logCall: () -> Void
    /// An email introducing the customer to a supplier (the customer's agreement is confirmed in it).
    var introduce: () -> Void
    /// Pass the lead to a partner; nil when they may not.
    var refer: (() -> Void)?
    var notice: (String) -> Void
    var changed: () async -> Void
}

/// "Do it here": a row of tabs and the open tab's work.
struct LeadDeskSection<Order: View>: View {
    let model: LeadDeskModel
    let lead: Lead
    let tabs: [LeadDeskTab]
    let actions: LeadDeskActions
    let order: Order

    var body: some View {
        let current = tabs.contains(model.tab) ? model.tab : (tabs.first ?? .reply)
        DetailSection("Do it here", systemImage: "hand.tap") {
            LeadDeskTabBar(tabs: tabs, selected: current) { model.choose($0) }
                .id(LeadDeskText.deskAnchor)
            switch current {
            case .reply: LeadReplyPane(model: model, lead: lead, actions: actions)
            case .price: LeadPricePane(model: model, lead: lead, actions: actions)
            case .suppliers: LeadSuppliersPane(model: model, lead: lead, actions: actions)
            case .passOn: LeadPassOnPane(model: model, lead: lead, actions: actions)
            case .call: LeadCallPane(lead: lead, actions: actions)
            case .order: order
            }
        }
    }
}

/// The tabs, as a row of buttons that scrolls sideways when it doesn't fit (six don't on a small phone).
struct LeadDeskTabBar: View {
    let tabs: [LeadDeskTab]
    let selected: LeadDeskTab
    let pick: (LeadDeskTab) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(tabs) { tab in
                    let on = tab == selected
                    Button { pick(tab) } label: {
                        Label(tab.label, systemImage: tab.systemImage)
                            .font(.wsSubheadline.weight(on ? .semibold : .regular))
                            .lineLimit(1)
                            .padding(.horizontal, 12)
                            .frame(minHeight: MacSupport.isMac ? 30 : 38)
                            .foregroundStyle(on ? Color.white : Color(.label))
                            .background(on ? Tone.brand.solidColor : Color(.tertiarySystemFill), in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(on ? .isSelected : [])
                    .accessibilityIdentifier("lead.desk.tab.\(tab.rawValue)")
                }
            }
            .padding(.vertical, 2)
        }
    }
}

/// Conversation on the left, "Do it here" on the right, on a wide window; one above the other otherwise.
struct LeadDeskSplit<Left: View, Right: View>: View {
    @ViewBuilder let left: Left
    @ViewBuilder let right: Right
    @State private var width: CGFloat = 0

    var body: some View {
        Group {
            if width >= 820 {
                HStack(alignment: .top, spacing: DetailMetrics.gap) {
                    VStack(alignment: .leading, spacing: DetailMetrics.gap) { left }
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                    VStack(alignment: .leading, spacing: DetailMetrics.gap) { right }
                        .frame(width: min(460, width * 0.46))
                }
            } else {
                VStack(alignment: .leading, spacing: DetailMetrics.gap) {
                    left
                    right
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }
}

// MARK: Reply

private struct LeadReplyPane: View {
    @Bindable var model: LeadDeskModel
    let lead: Lead
    let actions: LeadDeskActions

    private var first: String { lead.firstName.nonEmpty ?? "the customer" }

    var body: some View {
        if let reply = model.conversation?.reply {
            if reply.canSend {
                form(reply)
            } else {
                Label(reply.whyNot ?? "Add an email address for \(first) to answer here.", systemImage: "envelope.badge")
                    .font(.wsSubheadline).foregroundStyle(Tone.warning.textColor)
                    .accessibilityIdentifier("lead.reply.whyNot")
                if let edit = actions.editLead {
                    Button { edit() } label: { Label("Add an email address", systemImage: "plus.circle") }
                        .buttonStyle(.action(prominent: true))
                        .accessibilityIdentifier("lead.reply.addEmail")
                }
                if lead.phone != nil {
                    Button { model.choose(.call) } label: { Label("Call \(first) instead", systemImage: "phone") }
                        .buttonStyle(.action)
                }
            }
        } else {
            Text("Getting the conversation…").font(.wsSubheadline).foregroundStyle(.secondaryText)
        }
    }

    @ViewBuilder
    private func form(_ reply: LeadReplyInfo) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("To: \(reply.to ?? first)").font(.wsSubheadline)
            if let from = reply.from { Text("From: \(from)").font(.wsCaption).foregroundStyle(.secondaryText) }
            if let note = reply.inboxNote { Text(note).font(.wsCaption).foregroundStyle(.secondaryText) }
        }
        if let pending = model.pendingReply, let until = pending.sendAfter, let outbox = pending.outboxUuid, until > Date() {
            LeadSendCountdown(until: until, busy: model.replyBusy) {
                Task { if let text = await model.undoReply(outbox) { actions.notice(text) } }
            }
        }
        if model.replyFromAI {
            Label("Written by the AI. Check it before you send.", systemImage: "sparkles")
                .font(.wsSubheadline).foregroundStyle(Tone.info.textColor)
                .accessibilityIdentifier("lead.reply.fromAI")
        } else if reply.draft?.isRunning == true, model.replyMessage.isEmpty {
            Label("The AI is still writing an answer. You can type your own while you wait.", systemImage: "sparkles")
                .font(.wsSubheadline).foregroundStyle(.secondaryText)
                .accessibilityIdentifier("lead.reply.writing")
        }
        TextField("Subject", text: Binding(get: { model.replySubject }, set: { model.editReply(subject: $0) }))
            .leadDeskField()
            .accessibilityIdentifier("lead.reply.subject")
        TextField("Your answer", text: Binding(get: { model.replyMessage }, set: { model.editReply(message: $0) }),
                  axis: .vertical)
            .lineLimit(5...16)
            .leadDeskField()
            .accessibilityIdentifier("lead.reply.message")
        if reply.via == "email" {
            TextField("Signature", text: $model.replySignature, axis: .vertical)
                .lineLimit(2...5)
                .leadDeskField()
            Toggle("Send me a copy", isOn: $model.replyCcMe)
                .frame(maxWidth: .infinity)
        }
        if let error = model.replyError { InlineErrorRow(error: error) }
        LeadDeskMainButton(title: "Send to \(first)", systemImage: "paperplane.fill", busy: model.replyBusy) {
            Task {
                if let text = await model.sendReply() {
                    actions.notice(text)
                    await actions.changed()
                }
            }
        }
        .disabled(!model.canSendReply)
        .listRowSeparator(.hidden)
        .accessibilityIdentifier("lead.reply.send")
        Text(reply.via == "inbox"
             ? "It waits \(reply.undoSeconds ?? 10) seconds before it goes, so you can stop it."
             : "Sent from your workspace's email account, straight away. Their answer comes back to this lead.")
            .font(.wsCaption).foregroundStyle(.secondaryText)
    }
}

// MARK: Price

private struct LeadPricePane: View {
    @Bindable var model: LeadDeskModel
    let lead: Lead
    let actions: LeadDeskActions

    private var first: String { lead.firstName.nonEmpty ?? "the customer" }

    var body: some View {
        if let price = model.price {
            content(price)
        } else if let error = model.priceError {
            InlineErrorRow(error: error) { Task { await model.loadPrice(force: true) } }
        } else {
            HStack(spacing: 8) {
                ProgressView()
                Text("Getting the items and their prices…").font(.wsSubheadline).foregroundStyle(.secondaryText)
            }
        }
    }

    @ViewBuilder
    private func content(_ price: LeadPriceDefaults) -> some View {
        ForEach(model.conversation?.supplierPrices.filter(\.isReady) ?? []) { ready in
            HStack(spacing: 10) {
                Label("\(ready.supplierName ?? "A supplier") sent prices", systemImage: "tag")
                    .font(.wsSubheadline)
                Spacer(minLength: 8)
                Button {
                    Task {
                        if let text = await model.usePrices(ready) {
                            actions.notice(text)
                            await actions.changed()
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        if model.priceBusy == "use-\(ready.uuid)" { ProgressView() }
                        Text("Use these prices")
                    }
                }
                .buttonStyle(.action)
                .disabled(model.priceBusy != nil)
            }
        }
        if price.items.isEmpty {
            Text("This lead has no items yet. Add what \(first) wants, with a price for each.")
                .font(.wsSubheadline).foregroundStyle(.secondaryText)
            Button { actions.editItems() } label: { Label("Add the items", systemImage: "list.bullet") }
                .buttonStyle(.action(prominent: true))
                .accessibilityIdentifier("lead.price.addItems")
        } else {
            ForEach(price.items) { item in
                LeadPriceItemRow(item: item, currency: price.currency)
            }
            if price.missingPrices > 0 {
                Label(price.missingPrices == 1 ? "1 item needs a price before you can send it."
                                               : "\(price.missingPrices) items need a price before you can send it.",
                      systemImage: "exclamationmark.triangle")
                    .font(.wsSubheadline).foregroundStyle(Tone.warning.textColor)
                    .accessibilityIdentifier("lead.price.missing")
                HStack(spacing: 8) {
                    Button { actions.editItems() } label: { Label("Add the prices", systemImage: "pencil") }
                        .buttonStyle(.action(prominent: true))
                    Button { model.choose(.suppliers) } label: { Label("Ask suppliers", systemImage: "building.2") }
                        .buttonStyle(.action)
                }
            } else {
                Button { actions.editItems() } label: { Label("Change the items", systemImage: "list.bullet") }
                    .buttonStyle(.borderless)
                    .font(.wsSubheadline)
            }
        }
        Picker("VAT", selection: $model.priceVat) {
            ForEach(LeadPriceVAT.allCases) { Text($0.label).tag($0) }
        }
        .pickerStyle(.segmented)
        .accessibilityIdentifier("lead.price.vat")
        Stepper("Good for \(model.priceDays) day\(model.priceDays == 1 ? "" : "s")", value: $model.priceDays, in: 1...90)
            .font(.wsSubheadline)
        if price.quotePossible {
            VStack(alignment: .leading, spacing: 4) {
                Text("Send it as").font(.wsCaption.weight(.semibold)).foregroundStyle(.secondaryText)
                choice("Shop quote (they can accept online)", value: "quote")
                choice("Email", value: "email")
            }
        } else if let why = price.quoteWhyNot {
            Text(why).font(.wsCaption).foregroundStyle(.secondaryText)
        }
        if let to = price.to {
            Text("To: \(to)").font(.wsSubheadline)
        } else {
            Label("\(first) has no email address yet, so the price can't be sent.", systemImage: "envelope.badge")
                .font(.wsSubheadline).foregroundStyle(Tone.warning.textColor)
            if let edit = actions.editLead {
                Button { edit() } label: { Label("Add an email address", systemImage: "plus.circle") }
                    .buttonStyle(.action)
            }
        }
        TextField("Subject", text: $model.priceSubject)
            .leadDeskField()
            .accessibilityIdentifier("lead.price.subject")
        TextField("Message", text: $model.priceMessage, axis: .vertical)
            .lineLimit(4...12)
            .leadDeskField()
            .accessibilityIdentifier("lead.price.message")
        if let error = model.priceError { InlineErrorRow(error: error) }
        if model.previewIsCurrent, let preview = model.pricePreview {
            LeadPricePreviewView(preview: preview, currency: price.currency, firstName: first)
            LeadDeskMainButton(title: model.priceVia == "quote" ? "Send the quote to \(first)" : "Send the price to \(first)",
                               systemImage: "paperplane.fill", busy: model.priceBusy == "send") {
                Task {
                    if let text = await model.sendPrice(firstName: first) {
                        actions.notice(text)
                        await actions.changed()
                    }
                }
            }
            .disabled(model.priceBusy != nil)
            .listRowSeparator(.hidden)
            .accessibilityIdentifier("lead.price.send")
        } else {
            if model.pricePreview != nil {
                Text("You changed something. Check the price again before you send it.")
                    .font(.wsCaption).foregroundStyle(Tone.warning.textColor)
            }
            Button { Task { await model.previewPrice() } } label: {
                HStack(spacing: 6) {
                    if model.priceBusy == "preview" { ProgressView() }
                    Label("Check the price", systemImage: "checkmark.circle")
                }
            }
            .buttonStyle(.action(prominent: true))
            .disabled(!model.canCheckPrice)
            .accessibilityIdentifier("lead.price.check")
            Text("Nothing is sent until you've checked it and pressed Send.")
                .font(.wsCaption).foregroundStyle(.secondaryText)
        }
        Text(model.priceVia == "quote"
             ? "\(first) gets an Accept button. When \(first) accepts, the lead is won by itself."
             : "When \(first) says yes, press “\(lead.firstName.nonEmpty ?? "They") said yes” at the top.")
            .font(.wsCaption).foregroundStyle(.secondaryText)
    }

    private func choice(_ title: String, value: String) -> some View {
        Button { model.priceVia = value } label: {
            Label(title, systemImage: model.priceVia == value ? "largecircle.fill.circle" : "circle")
                .font(.wsSubheadline)
                .foregroundStyle(Color(.label))
                .frame(minHeight: 36)
        }
        .buttonStyle(.borderless)
        .accessibilityAddTraits(model.priceVia == value ? .isSelected : [])
        .accessibilityIdentifier("lead.price.via.\(value)")
    }
}

/// An item and its price (or that it needs one), with where the price came from.
private struct LeadPriceItemRow: View {
    let item: LeadPriceDefaults.Item
    let currency: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline) {
                Text(item.name).font(.wsSubheadline.weight(.semibold))
                Spacer(minLength: 8)
                if let each = item.unitPrice.flatMap({ Formatters.money($0, currency: currency) }) {
                    Text("\(LeadDeskText.quantity(item.quantity)) × \(each) each").font(.wsSubheadline).monospacedDigit()
                } else {
                    Text("\(LeadDeskText.quantity(item.quantity)) · needs a price")
                        .font(.wsSubheadline).foregroundStyle(Tone.warning.textColor)
                }
            }
            if let note = item.priceNote { Text(note).font(.wsCaption).foregroundStyle(.secondaryText) }
        }
        .accessibilityElement(children: .combine)
    }
}

/// The server's sums, as it worked them out.
private struct LeadPricePreviewView: View {
    let preview: LeadPriceResult
    let currency: String
    let firstName: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("What \(firstName) will see").font(.wsSubheadline.weight(.semibold))
            ForEach(Array(preview.lines.enumerated()), id: \.offset) { _, line in
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text(line.name).font(.wsSubheadline)
                        if let each = line.each.flatMap({ Formatters.money($0, currency: preview.currency ?? currency) }) {
                            Text("\(LeadDeskText.quantity(line.quantity)) × \(each)").font(.wsCaption).foregroundStyle(.secondaryText)
                        }
                    }
                    Spacer(minLength: 8)
                    Text(line.total.flatMap { Formatters.money($0, currency: preview.currency ?? currency) } ?? "")
                        .font(.wsSubheadline).monospacedDigit()
                }
            }
            Divider()
            sum("Before VAT", preview.netText)
            sum("VAT", preview.vatText)
            sum("Total", preview.totalText, bold: true)
            if let until = preview.validUntil {
                Text("Good until \(CalendarDay(string: until).flatMap { Formatters.day($0.date()) } ?? until)")
                    .font(.wsCaption).foregroundStyle(.secondaryText)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Tone.success.color.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityIdentifier("lead.price.preview")
    }

    @ViewBuilder
    private func sum(_ label: String, _ value: String?, bold: Bool = false) -> some View {
        if let value {
            HStack {
                Text(label)
                Spacer()
                Text(value).monospacedDigit()
            }
            .font(bold ? .wsSubheadline.weight(.bold) : .wsSubheadline)
        }
    }
}

// MARK: Suppliers

private struct LeadSuppliersPane: View {
    @Bindable var model: LeadDeskModel
    let lead: Lead
    let actions: LeadDeskActions

    private var first: String { lead.firstName.nonEmpty ?? "the customer" }

    var body: some View {
        if let compose = model.compose {
            content(compose)
        } else if let error = model.supplierError {
            InlineErrorRow(error: error) { Task { await model.loadSuppliers(force: true) } }
        } else {
            HStack(spacing: 8) {
                ProgressView()
                Text("Getting your suppliers…").font(.wsSubheadline).foregroundStyle(.secondaryText)
            }
        }
    }

    @ViewBuilder
    private func content(_ compose: LeadCompose) -> some View {
        if let result = model.supplierResult { outcome(result) }
        if model.suppliers.isEmpty {
            Text("You have no suppliers yet. Add them in Shop, under Suppliers, with an email address for each.")
                .font(.wsSubheadline).foregroundStyle(.secondaryText)
        } else {
            Text("Pick up to \(LeadDeskModel.maxSuppliers). Each one gets their own email.")
                .font(.wsSubheadline).foregroundStyle(.secondaryText)
            ForEach(model.suppliers) { supplier in supplierRow(supplier) }
            Text("\(model.chosenSuppliers.count) of \(LeadDeskModel.maxSuppliers) picked")
                .font(.wsCaption).foregroundStyle(.secondaryText)
            let templates = compose.templates.filter { $0.audience == .supplier }
            if templates.count > 1 {
                Picker("Wording", selection: Binding(get: { compose.templateUuid },
                                                     set: { uuid in Task { await model.loadSuppliers(template: uuid) } })) {
                    ForEach(templates) { Text($0.name).tag(Optional($0.uuid)) }
                }
                .accessibilityIdentifier("lead.suppliers.template")
            }
            TextField("Subject", text: Binding(get: { model.supplierSubject }, set: { model.editSuppliers(subject: $0) }))
                .leadDeskField()
                .accessibilityIdentifier("lead.suppliers.subject")
            TextField("Message", text: Binding(get: { model.supplierMessage }, set: { model.editSuppliers(message: $0) }),
                      axis: .vertical)
                .lineLimit(5...14)
                .leadDeskField()
                .accessibilityIdentifier("lead.suppliers.message")
            Text("Where it says {supplier}, each supplier sees their own name.")
                .font(.wsCaption).foregroundStyle(.secondaryText)
            privacy
            TextField("Signature", text: $model.supplierSignature, axis: .vertical)
                .lineLimit(2...5)
                .leadDeskField()
            if let error = model.supplierError { InlineErrorRow(error: error) }
            let count = model.chosenSuppliers.count
            LeadDeskMainButton(title: count <= 1 ? "Send to the supplier" : "Send to \(count) suppliers",
                               systemImage: "paperplane.fill", busy: model.supplierBusy) {
                Task {
                    if let text = await model.sendToSuppliers(lead) {
                        actions.notice(text)
                        await actions.changed()
                    }
                }
            }
            .disabled(!model.canSendToSuppliers(lead))
            .listRowSeparator(.hidden)
            .accessibilityIdentifier("lead.suppliers.send")
            if count == 0 {
                Text("Pick at least one supplier to send it.").font(.wsCaption).foregroundStyle(.secondaryText)
            }
        }
    }

    private func supplierRow(_ supplier: LeadCompose.Supplier) -> some View {
        let chosen = model.isChosen(supplier.uuid)
        let full = !chosen && model.chosenSuppliers.count >= LeadDeskModel.maxSuppliers
        return Button { model.toggleSupplier(supplier.uuid) } label: {
            HStack(spacing: 12) {
                Image(systemName: chosen ? "checkmark.circle.fill" : "circle")
                    .font(.wsTitle3)
                    .foregroundStyle(chosen ? Tone.brand.color : Color.secondaryText)
                VStack(alignment: .leading, spacing: 1) {
                    Text(supplier.name + (supplier.onLead ? " · on this lead" : ""))
                        .font(.wsSubheadline.weight(.semibold)).foregroundStyle(Color(.label))
                    Text(supplier.email ?? "No email address. Add one in Shop, under Suppliers.")
                        .font(.wsCaption)
                        .foregroundStyle(supplier.email == nil ? Tone.warning.textColor : Color.secondaryText)
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(supplier.email == nil || full)
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .accessibilityIdentifier("lead.suppliers.pick.\(supplier.uuid)")
    }

    /// What the suppliers learn about the customer: nothing (the usual), or their details with the customer's say-so.
    @ViewBuilder
    private var privacy: some View {
        if model.sharesCustomer(lead) {
            Label("This email shares \(first)'s details with the suppliers.", systemImage: "person.crop.circle.badge.exclamationmark")
                .font(.wsSubheadline).foregroundStyle(Tone.warning.textColor)
            Toggle(isOn: $model.supplierConsent) {
                Text("\(lead.displayName) agreed to us passing their details to these suppliers.").font(.wsSubheadline)
            }
            .frame(maxWidth: .infinity)
            .accessibilityIdentifier("lead.suppliers.consent")
        } else {
            Label("Not shared: the customer's name, email, phone or company", systemImage: "lock.fill")
                .font(.wsSubheadline).foregroundStyle(Tone.success.textColor)
                .accessibilityIdentifier("lead.suppliers.private")
        }
    }

    @ViewBuilder
    private func outcome(_ result: LeadEmailManyResult) -> some View {
        if !result.sent.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Label("Sent to", systemImage: "checkmark.circle.fill")
                    .font(.wsSubheadline.weight(.semibold)).foregroundStyle(Tone.success.textColor)
                ForEach(result.sent) { sent in
                    Text("\(sent.name)\(sent.to.map { " (\($0))" } ?? "")").font(.wsSubheadline)
                }
            }
            .accessibilityIdentifier("lead.suppliers.sent")
        }
        if !result.failed.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Label("Not sent", systemImage: "exclamationmark.triangle.fill")
                    .font(.wsSubheadline.weight(.semibold)).foregroundStyle(Tone.warning.textColor)
                ForEach(result.failed) { failed in
                    Text(failed.message ?? "\(failed.name): it didn't go.").font(.wsSubheadline)
                }
                Text("They're still picked, so you can fix it and send again.").font(.wsCaption).foregroundStyle(.secondaryText)
            }
            .accessibilityIdentifier("lead.suppliers.failed")
        }
    }
}

// MARK: Pass on

private struct LeadPassOnPane: View {
    let model: LeadDeskModel
    let lead: Lead
    let actions: LeadDeskActions

    private var first: String { lead.firstName.nonEmpty ?? "the customer" }

    var body: some View {
        Text("Hand \(first) to someone who can do the work.").font(.wsSubheadline).foregroundStyle(.secondaryText)
        VStack(alignment: .leading, spacing: 4) {
            Button { actions.introduce() } label: {
                Label("Introduce \(first) to a supplier", systemImage: "person.2")
            }
            .buttonStyle(.action(prominent: actions.refer == nil))
            .accessibilityIdentifier("lead.passOn.introduce")
            Text("An email to the supplier with \(first)'s details. You confirm \(first) agreed before it goes.")
                .font(.wsCaption).foregroundStyle(.secondaryText)
        }
        if model.conversation?.passOn.partners == true, let refer = actions.refer {
            VStack(alignment: .leading, spacing: 4) {
                Button { refer() } label: { Label("Pass to a partner", systemImage: "arrowshape.turn.up.right") }
                    .buttonStyle(.action(prominent: true))
                    .accessibilityIdentifier("lead.passOn.partner")
                Text("They get a private link to accept or decline.").font(.wsCaption).foregroundStyle(.secondaryText)
            }
        }
    }
}

// MARK: Call

private struct LeadCallPane: View {
    let lead: Lead
    let actions: LeadDeskActions

    private var first: String { lead.firstName.nonEmpty ?? "the customer" }

    var body: some View {
        if let phone = lead.phone {
            LeadDeskMainButton(title: "Call \(first) on \(phone)", systemImage: "phone.fill", tone: .success) { actions.call() }
                .listRowSeparator(.hidden)
                .accessibilityIdentifier("lead.call.dial")
            Text("When you come back to the app, it asks how the call went.")
                .font(.wsCaption).foregroundStyle(.secondaryText)
        } else {
            Label("There's no phone number for \(first) yet.", systemImage: "phone.badge.plus")
                .font(.wsSubheadline).foregroundStyle(Tone.warning.textColor)
            if let edit = actions.editLead {
                Button { edit() } label: { Label("Add a phone number", systemImage: "plus.circle") }
                    .buttonStyle(.action(prominent: true))
                    .accessibilityIdentifier("lead.call.addPhone")
            }
        }
        if lead.stage != .converted {
            Button { actions.logCall() } label: { Label("Log a call", systemImage: "phone.badge.checkmark") }
                .buttonStyle(.action)
                .accessibilityIdentifier("lead.call.log")
        }
    }
}
