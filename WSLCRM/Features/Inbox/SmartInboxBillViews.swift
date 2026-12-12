import SwiftUI

/// A supplier's bill read from a PDF attachment (opsapi lib/inbox/bills.lua): what was read, the purchase order it
/// matches ("Record INV-77 (£1,488.00) on PO-000123?") and its warnings. A person records it: the PDF goes on the
/// purchase order as its invoice, never shown to the supplier. Changed bank details or a lookalike sender need a tick
/// first: "I've checked this with the supplier". Nothing is ever recorded by itself.
struct SmartInboxBillCard: View {
    let bill: SmartInboxBill
    /// `inbox` update: dismiss, try again.
    let canUpdate: Bool
    /// `inbox` update and `purchase_orders` update.
    let canRecord: Bool
    let canOpenPO: Bool
    /// Each answers with nothing; the conversation reloads afterwards.
    let record: (SmartInboxRecordBillBody) async throws -> Void
    let dismiss: () async throws -> Void
    let retry: () async throws -> Void

    @State private var po: String
    @State private var checked = false
    @State private var editing = false
    @State private var edit: SmartInboxBillEdit
    @State private var problem: String?
    @State private var busy: String?

    init(bill: SmartInboxBill, canUpdate: Bool, canRecord: Bool, canOpenPO: Bool,
         record: @escaping (SmartInboxRecordBillBody) async throws -> Void,
         dismiss: @escaping () async throws -> Void, retry: @escaping () async throws -> Void) {
        self.bill = bill
        self.canUpdate = canUpdate
        self.canRecord = canRecord
        self.canOpenPO = canOpenPO
        self.record = record
        self.dismiss = dismiss
        self.retry = retry
        _po = State(initialValue: bill.purchaseOrder?.uuid ?? (bill.choices.count == 1 ? bill.choices[0].uuid : ""))
        _edit = State(initialValue: SmartInboxBillEdit(bill.fields))
    }

    private var fields: SmartInboxBillFields { bill.fields ?? SmartInboxBillFields() }
    private var chosen: SmartInboxBillPO? { bill.choices.first { $0.uuid == po } }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            switch bill.status {
            case "queued", "reading":
                Label { Text("Reading the bill…") } icon: { ProgressView() }
                    .font(.wsSubheadline).foregroundStyle(.secondaryText)
            case "failed": failed
            case "recorded": recorded
            case "dismissed":
                Text("Marked as not a bill to record.").font(.wsSubheadline).foregroundStyle(.secondaryText)
            default: ready
            }
        }
        .padding(.vertical, 4)
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "doc.text").foregroundStyle(.secondaryText).accessibilityHidden(true)
            Text(bill.title).font(.wsSubheadline.weight(.medium)).lineLimit(2)
                .accessibilityIdentifier("inbox.bill.\(bill.uuid)")
            if bill.aiHelped, bill.isReady {
                Text("AI helped")
                    .font(.wsCaption.weight(.medium))
                    .padding(.horizontal, 6).padding(.vertical, 1)
                    .background(Color(.tertiarySystemFill), in: Capsule())
                    .accessibilityLabel("Some details were read by the AI")
            }
        }
    }

    // MARK: States

    @ViewBuilder
    private var failed: some View {
        Text(bill.error?.trimmedOrNil ?? "We couldn’t read this bill.")
            .font(.wsSubheadline).foregroundStyle(Tone.warning.textColor)
        if canUpdate {
            HStack(spacing: 10) {
                Button { Task { await run("retry", retry) } } label: {
                    busyLabel("retry", "Try again", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("inbox.bill.retry")
                Button { Task { await run("dismiss", dismiss) } } label: {
                    busyLabel("dismiss", "Not a bill", systemImage: "xmark")
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("inbox.bill.dismiss")
            }
            .disabled(busy != nil)
            problemText
        }
    }

    /// "INV-77 is recorded on PO-2041." Names the order only when it's the one we know it went on.
    private var recordedText: String {
        let id = bill.recordedPoUuid ?? bill.purchaseOrder?.uuid
        let order = bill.purchaseOrder.flatMap { po in po.uuid == id ? po.poNumber?.trimmedOrNil : nil } ?? "the purchase order"
        return "\(fields.number.map { "\($0) is" } ?? "This bill is") recorded on \(order)."
    }

    @ViewBuilder
    private var recorded: some View {
        Label(recordedText, systemImage: "checkmark.circle.fill")
            .font(.wsSubheadline).foregroundStyle(Tone.success.textColor)
            .accessibilityIdentifier("inbox.bill.recorded")
        if canOpenPO, let id = bill.recordedPoUuid ?? bill.purchaseOrder?.uuid {
            NavigationLink(value: PurchaseOrderRoute(uuid: id)) {
                Label("Open the purchase order", systemImage: "shippingbox")
            }
        }
    }

    @ViewBuilder
    private var ready: some View {
        if let suggestion = bill.suggestion?.trimmedOrNil {
            Text(suggestion).font(.wsHeadline).accessibilityIdentifier("inbox.bill.suggestion")
        }
        if !bill.serious.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(bill.serious, id: \.code) { warning in
                    Label(warning.message, systemImage: "exclamationmark.triangle.fill")
                        .font(.wsSubheadline.weight(.semibold))
                }
            }
            .foregroundStyle(Tone.danger.textColor)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Tone.danger.color.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
            .accessibilityIdentifier("inbox.bill.serious")
        }
        ForEach(bill.others, id: \.code) { warning in
            Label(warning.message, systemImage: "exclamationmark.circle")
                .font(.wsFootnote).foregroundStyle(Tone.warning.textColor)
        }
        if editing { editor } else { facts }
        if canRecord {
            recordControls
        } else if canUpdate {
            Text("Someone who can update purchase orders records bills.").font(.wsFootnote).foregroundStyle(.secondaryText)
            Button { Task { await run("dismiss", dismiss) } } label: {
                busyLabel("dismiss", "Not a bill to record", systemImage: "xmark")
            }
            .buttonStyle(.bordered)
            .disabled(busy != nil)
        }
    }

    /// What was read, in two columns.
    private var facts: some View {
        let rows: [(String, String?)] = [
            ("What", fields.kindLabel), ("Number", fields.number), ("Date", Self.day(fields.invoiceDate)),
            ("Due", Self.day(fields.dueDate)), ("Net", fields.money(fields.net)), ("VAT", fields.money(fields.vat)),
            ("Total", fields.money(fields.total)),
        ]
        return LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)],
                         alignment: .leading, spacing: 6) {
            ForEach(rows.filter { $0.1?.trimmedOrNil != nil }, id: \.0) { label, value in
                VStack(alignment: .leading, spacing: 1) {
                    Text(label).font(.wsCaption).foregroundStyle(.secondaryText)
                    Text(value ?? "").font(label == "Total" ? .wsSubheadline.weight(.semibold) : .wsSubheadline)
                }
                .accessibilityElement(children: .combine)
            }
        }
    }

    private var editor: some View {
        VStack(alignment: .leading, spacing: 8) {
            field("Number", text: $edit.number, id: "number")
            field("Date (YYYY-MM-DD)", text: $edit.invoiceDate, id: "date", keyboard: .numbersAndPunctuation)
            field("Due date (optional)", text: $edit.dueDate, id: "due", keyboard: .numbersAndPunctuation)
            field("Net (optional)", text: $edit.net, id: "net", keyboard: .decimalPad)
            field("VAT (optional)", text: $edit.vat, id: "vat", keyboard: .decimalPad)
            field("Total", text: $edit.total, id: "total", keyboard: .decimalPad)
        }
    }

    private func field(_ label: String, text: Binding<String>, id: String, keyboard: UIKeyboardType = .default) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.wsCaption).foregroundStyle(.secondaryText)
            TextField(label, text: text)
                .keyboardType(keyboard)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("inbox.bill.edit.\(id)")
        }
    }

    @ViewBuilder
    private var recordControls: some View {
        if bill.choices.isEmpty {
            Text("There’s no open purchase order from this supplier. Raise one first in Purchase orders, then record the bill here.")
                .font(.wsFootnote).foregroundStyle(.secondaryText)
        } else {
            Picker("Purchase order", selection: $po) {
                Text("Pick one…").tag("")
                ForEach(bill.choices) { order in Text(order.label).tag(order.uuid) }
            }
            .pickerStyle(.menu)
            .accessibilityIdentifier("inbox.bill.po")
        }
        if bill.needsConfirm {
            Toggle(isOn: $checked) {
                Text("I’ve checked this bill with the supplier, on a phone number we already had (not one from this email).")
                    .font(.wsSubheadline)
            }
            .accessibilityIdentifier("inbox.bill.confirm")
        }
        problemText
        HStack(spacing: 10) {
            Button { Task { await doRecord() } } label: {
                busyLabel("record", chosen.map { "Record on \($0.number)" } ?? "Record it", systemImage: "checkmark")
            }
            .buttonStyle(.borderedProminent)
            .disabled(busy != nil || bill.choices.isEmpty)
            .accessibilityIdentifier("inbox.bill.record")
            Menu {
                Button {
                    if editing { edit = SmartInboxBillEdit(bill.fields) }
                    editing.toggle()
                    problem = nil
                } label: {
                    Label(editing ? "Keep what was read" : "Change the details", systemImage: editing ? "xmark" : "pencil")
                }
                Button(role: .destructive) { Task { await run("dismiss", dismiss) } } label: {
                    Label("Not a bill to record", systemImage: "nosign")
                }
            } label: {
                Label("More", systemImage: "ellipsis.circle").labelStyle(.iconOnly).frame(minWidth: 44, minHeight: 44)
            }
            .disabled(busy != nil)
            .accessibilityLabel("More for this bill")
            .accessibilityIdentifier("inbox.bill.more")
        }
    }

    @ViewBuilder
    private var problemText: some View {
        if let problem {
            Text(problem).font(.wsFootnote).foregroundStyle(Tone.danger.textColor).accessibilityIdentifier("inbox.bill.problem")
        }
    }

    private func busyLabel(_ key: String, _ title: String, systemImage: String) -> some View {
        HStack(spacing: 6) {
            if busy == key { ProgressView() } else { Image(systemName: systemImage) }
            Text(title)
        }
        .frame(minHeight: 36)
    }

    // MARK: Actions

    /// Checks here first (the same as the server), so the person hears about it before anything is sent.
    static func recordProblem(bill: SmartInboxBill, po: String, checked: Bool, editing: Bool, edit: SmartInboxBillEdit) -> String? {
        if po.isEmpty { return "Pick the purchase order this bill is for." }
        if bill.needsConfirm, !checked { return "Tick the box to say you’ve checked it with the supplier." }
        if editing, let problem = edit.problem { return problem }
        return nil
    }

    static func body(bill: SmartInboxBill, po: String, editing: Bool, edit: SmartInboxBillEdit) -> SmartInboxRecordBillBody {
        SmartInboxRecordBillBody(poUuid: po, fields: editing ? edit.changes(from: bill.fields) : nil,
                                 confirmRisk: bill.needsConfirm ? true : nil)
    }

    private func doRecord() async {
        problem = Self.recordProblem(bill: bill, po: po, checked: checked, editing: editing, edit: edit)
        guard problem == nil else { return }
        await run("record") { try await record(Self.body(bill: bill, po: po, editing: editing, edit: edit)) }
    }

    private func run(_ key: String, _ call: () async throws -> Void) async {
        busy = key
        problem = nil
        defer { busy = nil }
        do {
            try await call()
        } catch {
            problem = error.asAPIError.plainMessage
        }
    }

    /// "2026-11-28" → "28 Nov 2026".
    static func day(_ text: String?) -> String? {
        guard let text = text?.trimmedOrNil else { return nil }
        guard let date = APIDate.parse(text) else { return text }
        return date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: Locale(identifier: "en_GB"),
                                               timeZone: .gmt))
    }
}
