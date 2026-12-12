import SwiftUI

// The phase 2 parts of a conversation: whose turn it is and by when, the AI's reply draft, emails on their way or
// failed, notes for the team, and snoozing to a time of your choosing.

extension SmartInboxThread {
    /// "Overdue: a reply was due 2 hours ago" / "Waiting on you · reply by 14:00" / "Waiting on them" /
    /// "Snoozed until Tue 9:00". Nil when there's nothing to say (open, done).
    func stateLine(now: Date = Date(), calendar: Calendar = .current) -> (text: String, tone: Tone, systemImage: String)? {
        switch state {
        case "waiting_us":
            if let due = replyDueAt {
                if overdue || due < now {
                    return ("Overdue: a reply was due \(Self.when(due, now: now, calendar: calendar))", .danger, "exclamationmark.circle.fill")
                }
                return ("Waiting on you · reply by \(Self.when(due, now: now, calendar: calendar))", .warning, "clock")
            }
            return ("Waiting on you", .warning, "clock")
        case "waiting_them":
            return ("Waiting on them: you’ve replied", .neutral, "checkmark.bubble")
        case "snoozed":
            guard let back = snoozedUntil else { return ("Snoozed", .info, "moon.zzz") }
            return ("Snoozed until \(Self.when(back, now: now, calendar: calendar))", .info, "moon.zzz")
        default:
            return nil
        }
    }

    /// The short chip on a list row.
    func stateChip(now: Date = Date(), calendar: Calendar = .current) -> (text: String, tone: Tone)? {
        switch state {
        case "waiting_us":
            guard let due = replyDueAt else { return nil }
            if overdue || due < now { return ("Overdue", .danger) }
            return ("Reply by \(Self.when(due, now: now, calendar: calendar))", .warning)
        case "snoozed":
            return ("Snoozed until \(Self.when(snoozedUntil, now: now, calendar: calendar))", .info)
        default:
            return nil
        }
    }

    /// "14:00" today, "tomorrow 9:00", "Tue 9:00" this week, else "12 Dec 9:00". "2 hours ago" for the past.
    static func when(_ date: Date?, now: Date = Date(), calendar: Calendar = .current) -> String {
        guard let date else { return "later" }
        if date < now { return Formatters.relative(date) ?? "earlier" }
        let time = date.formatted(date: .omitted, time: .shortened)
        if calendar.isDate(date, inSameDayAs: now) { return time }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) {
            return "tomorrow \(time)"
        }
        if let week = calendar.date(byAdding: .day, value: 6, to: now), date < week {
            return "\(date.formatted(.dateTime.weekday(.abbreviated))) \(time)"
        }
        return "\(date.formatted(.dateTime.day().month(.abbreviated))) \(time)"
    }
}

/// The AI's reply draft: ask for one (with an optional steer), watch it being written, use it, or ask again.
/// The draft is only words to start from: the person reads it, changes it and presses Send themselves.
struct SmartInboxDraftCard: View {
    let draft: SmartInboxDraft?
    let canAsk: Bool
    let asking: Bool
    let ask: (String?) -> Void
    let use: () -> Void
    @State private var instructions = ""
    @State private var steering = false

    var body: some View {
        if let draft, draft.isWorking {
            HStack(spacing: 10) {
                ProgressView()
                VStack(alignment: .leading, spacing: 2) {
                    Text("Writing a draft…").font(.wsSubheadline.weight(.semibold))
                    Text("From your own records: products, prices, orders. It shows here in a moment.")
                        .font(.wsFootnote).foregroundStyle(.secondaryText)
                }
            }
            .frame(minHeight: 44)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("inbox.draft.working")
        } else if let draft, draft.isReady, let text = draft.text {
            VStack(alignment: .leading, spacing: 8) {
                Text(text)
                    .font(.wsBody)
                    .textSelection(.enabled)
                    .accessibilityIdentifier("inbox.draft.text")
                ForEach(draft.warnings, id: \.self) { warning in
                    Label(warning, systemImage: "exclamationmark.triangle.fill")
                        .font(.wsFootnote)
                        .foregroundStyle(Tone.warning.textColor)
                }
                Text("Written by the AI. Read it and change anything before you send.")
                    .font(.wsCaption).foregroundStyle(.secondaryText)
            }
            .padding(.vertical, 2)
            if canAsk {
                Button(action: use) { Label("Reply with this draft", systemImage: "arrowshape.turn.up.left") }
                    .frame(minHeight: 44)
                    .accessibilityIdentifier("inbox.draft.use")
                askAgain(label: "Write a different one")
            }
        } else {
            if let draft, draft.isFailed {
                Label(draft.error?.trimmedOrNil ?? "The AI couldn’t write a draft this time.", systemImage: "exclamationmark.triangle")
                    .font(.wsSubheadline)
                    .foregroundStyle(Tone.warning.textColor)
            } else {
                Text("The AI can write a first reply from your own records (products, prices, stock, orders). "
                    + "Nothing is sent: you check it and send it yourself.")
                    .font(.wsFootnote).foregroundStyle(.secondaryText)
            }
            if canAsk { askAgain(label: draft?.isFailed == true ? "Try again" : "Write a draft for me") }
        }
    }

    @ViewBuilder
    private func askAgain(label: String) -> some View {
        if steering {
            TextField("Anything it should say? For example: offer free delivery", text: $instructions, axis: .vertical)
                .lineLimit(1...4)
                .accessibilityIdentifier("inbox.draft.instructions")
        }
        HStack {
            Button { ask(instructions.trimmedOrNil) } label: {
                HStack {
                    Label(label, systemImage: "sparkles")
                    if asking { Spacer(); ProgressView() }
                }
                .frame(minHeight: 44)
            }
            .disabled(asking)
            .buttonStyle(.borderless)
            .accessibilityIdentifier("inbox.draft.ask")
            if !steering {
                Spacer()
                Button("Add a steer") { steering = true }
                    .buttonStyle(.borderless)
                    .font(.wsFootnote)
                    .frame(minHeight: 44)
            }
        }
    }
}

/// An email on its way or failed. Queued ones from this person show in the sending bar instead.
struct SmartInboxOutboxRow: View {
    let item: SmartInboxOutboxItem
    let canAct: Bool
    let busy: Bool
    let retry: () -> Void
    let remove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.wsSubheadline.weight(.semibold))
                    Text("\(item.mode.title) to \(item.recipients)").font(.wsFootnote).foregroundStyle(.secondaryText).lineLimit(2)
                    if item.isFailed, let error = item.error?.trimmedOrNil {
                        Text(error).font(.wsFootnote).foregroundStyle(Tone.danger.textColor)
                    }
                }
            } icon: {
                Image(systemName: item.isFailed ? "exclamationmark.triangle.fill" : "paperplane")
                    .foregroundStyle(item.isFailed ? Tone.danger.textColor : Color.accentColor)
            }
            if item.isFailed, canAct {
                HStack(spacing: 12) {
                    Button(action: retry) {
                        if busy { ProgressView() } else { Label("Try again", systemImage: "arrow.clockwise") }
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("inbox.outbox.retry")
                    Button(role: .destructive, action: remove) { Label("Remove", systemImage: "trash") }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("inbox.outbox.remove")
                }
                .disabled(busy)
                .frame(minHeight: 44)
            }
        }
        .padding(.vertical, 2)
    }

    private var title: String {
        switch item.status {
        case "failed": "Not sent"
        case "sending": "Sending now…"
        default: item.mine ? "About to go" : "Someone’s email is about to go"
        }
    }
}

/// A note for the team: who wrote it, when, what it says.
struct SmartInboxNoteRow: View {
    let note: SmartInboxNote

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .firstTextBaseline) {
                Text(note.mine ? "You" : (note.author?.displayName ?? "Someone")).font(.wsSubheadline.weight(.semibold))
                Spacer()
                if let at = Formatters.relative(note.at) { Text(at).font(.wsCaption).foregroundStyle(.secondaryText) }
            }
            Text(note.body).font(.wsBody).textSelection(.enabled)
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .combine)
    }
}

/// Snooze until a day and time of the person's choosing (up to a year ahead).
struct SmartInboxSnoozeSheet: View {
    let save: (Date) async -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var date = Calendar.current.date(byAdding: .day, value: 1, to: Date()) ?? Date()
    @State private var saving = false

    private var range: ClosedRange<Date> {
        let start = Date().addingTimeInterval(5 * 60)
        return start...(Calendar.current.date(byAdding: .day, value: 365, to: start) ?? start)
    }

    var body: some View {
        Form {
            Section {
                DatePicker("Bring it back", selection: $date, in: range)
                    .datePickerStyle(.graphical)
                    .accessibilityIdentifier("inbox.snooze.date")
            } footer: {
                Text("It leaves your inbox and comes back by itself then, or sooner if they email again.")
            }
        }
        .navigationTitle("Snooze until…")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .wsCancel) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) {
                Button {
                    saving = true
                    Task {
                        await save(date)
                        saving = false
                    }
                } label: { if saving { ProgressView() } else { Text("Snooze") } }
                .disabled(saving)
                .accessibilityIdentifier("inbox.snooze.save")
            }
        }
    }
}

/// Files fetched from a mailbox, saved where Quick Look can open them (never shown as a web page).
enum SmartInboxFiles {
    static func save(_ data: Data, name: String?, fallback: String, message: String) throws -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("inbox-files", isDirectory: true)
            .appendingPathComponent(safe(message), isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(safe(name?.trimmedOrNil ?? fallback))
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        return url
    }

    /// A name that stays inside its folder.
    static func safe(_ name: String) -> String {
        let cleaned = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
            .replacingOccurrences(of: "\\", with: "-").trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmed = cleaned.trimmingCharacters(in: CharacterSet(charactersIn: "."))
        return trimmed.isEmpty ? "file" : String(trimmed.prefix(120))
    }
}
