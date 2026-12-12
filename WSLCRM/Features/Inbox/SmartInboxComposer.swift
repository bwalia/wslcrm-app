import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Writing an email: a reply, reply all, forward or a new email, as plain text. It goes from the conversation's own
/// mailbox (a new email: the mailbox chosen) with the mailbox's signature under it, and waits out the undo time
/// before it leaves. Nothing goes until the person presses Send.
struct SmartInboxComposer: View {
    @State var state: SmartInboxComposeState
    /// The conversation (not for a new email).
    let detail: SmartInboxThreadDetail?
    /// A new email picks one; their signatures are shown.
    let mailboxes: [SmartInboxMailbox]
    /// Queued: it goes in `undo_seconds` unless undone.
    let onQueued: (SmartInboxQueued, SmartInboxComposeState) -> Void
    @Environment(\.services) private var services
    @Environment(\.dismiss) private var dismiss
    @State private var sending = false
    @State private var problem: SmartInboxCompose.Problem?
    @State private var sendError: String?
    @State private var fileNote: String?
    @State private var showCopies = false
    @State private var pickingFiles = false
    @State private var photoItems: [PhotosPickerItem] = []
    @State private var confirmDiscard = false
    @State private var confirmUseDraft = false
    /// The message says "attached" but nothing is: asked once before it goes.
    @State private var askFile = false
    @FocusState private var focus: SmartInboxCompose.Field?

    private var reply: SmartInboxReplyInfo? { detail?.reply }
    private var isNew: Bool { state.mode == .new }
    private var canSend: Bool { isNew ? true : (reply?.canSend ?? false) }
    private var whyNot: String? {
        reply?.whyNot?.trimmedOrNil ?? (isNew ? nil : "This conversation can’t be answered from here yet.")
    }
    private var fromMailbox: SmartInboxMailbox? {
        let uuid = isNew ? state.accountUuid : reply?.from?.uuid
        return mailboxes.first { $0.uuid == uuid }
    }
    private var signature: String? {
        (isNew ? fromMailbox?.signature : (reply?.signature ?? fromMailbox?.signature))?.trimmedOrNil
    }
    /// The AI's ready draft for this conversation, offered while writing a reply.
    private var aiDraft: String? {
        guard state.mode == .reply || state.mode == .replyAll, let draft = detail?.draft, draft.isReady else { return nil }
        return draft.text?.trimmedOrNil
    }
    /// The email being forwarded, for its files.
    private var forwarded: SmartInboxMessage? {
        guard state.mode == .forward, let detail else { return nil }
        return detail.messages.first { $0.uuid == state.messageUuid } ?? detail.answeredMessage
    }

    var body: some View {
        Form {
            if state.restored {
                Section {
                    Label("Sending was stopped. Change what you need and send it again, or cancel to throw it away.",
                          systemImage: "arrow.uturn.backward.circle")
                        .font(.wsSubheadline)
                }
            }
            fromSection
            recipientsSection
            messageSection
            if let forwarded, !forwarded.attachments.isEmpty { forwardFilesSection(forwarded) }
            filesSection
            if let sendError {
                Section {
                    Label(sendError, systemImage: "exclamationmark.triangle.fill")
                        .font(.wsSubheadline)
                        .foregroundStyle(Tone.danger.textColor)
                        .accessibilityIdentifier("inbox.compose.error")
                }
            }
        }
        .navigationTitle(state.mode.title)
        .navigationBarTitleDisplayMode(.inline)
        .interactiveDismissDisabled(state.hasContent || sending)
        .disabled(sending)
        .toolbar {
            ToolbarItem(placement: .wsCancel) {
                Button("Cancel") { if state.hasContent { confirmDiscard = true } else { dismiss() } }
                    .accessibilityIdentifier("inbox.compose.cancel")
            }
            ToolbarItem(placement: .confirmationAction) {
                Button { Task { await send(checkFiles: true) } } label: {
                    if sending { ProgressView() } else { Label("Send", systemImage: "paperplane.fill").labelStyle(.titleAndIcon) }
                }
                .disabled(sending)
                .accessibilityIdentifier("inbox.compose.send")
            }
        }
        .confirmationDialog("Throw this email away?", isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button("Throw it away", role: .destructive) { dismiss() }
            Button("Keep writing", role: .cancel) {}
        } message: {
            Text("What you’ve written will be lost. It hasn’t been sent.")
        }
        .confirmationDialog("Nothing is attached", isPresented: $askFile, titleVisibility: .visible) {
            Button("Attach files") { pickingFiles = true }
            Button("Send without it") { Task { await send(checkFiles: false) } }
            Button("Keep writing", role: .cancel) {}
        } message: {
            Text("Your message mentions an attachment, but nothing is attached.")
        }
        .confirmationDialog("Use the AI’s draft?", isPresented: $confirmUseDraft, titleVisibility: .visible) {
            Button("Use the draft") { useDraft() }
            Button("Keep mine", role: .cancel) {}
        } message: {
            Text("It replaces what you’ve written in the message.")
        }
        .fileImporter(isPresented: $pickingFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): addFiles(urls)
            case .failure: fileNote = "That file couldn’t be opened. Try choosing it again."
            }
        }
        .onChange(of: photoItems) {
            let items = photoItems
            guard !items.isEmpty else { return }
            photoItems = []
            Task { await addPhotos(items) }
        }
        .onAppear {
            if isNew, state.accountUuid == nil { state.accountUuid = mailboxes.first?.uuid }
            showCopies = !state.cc.isEmpty || !state.bcc.isEmpty
            if focus == nil { focus = state.to.isEmpty ? .to : .text }
        }
        .accessibilityIdentifier("inbox.compose")
    }

    // MARK: Sections

    @ViewBuilder
    private var fromSection: some View {
        Section {
            if isNew {
                if mailboxes.isEmpty {
                    Text("It goes from your workspace’s main email address.").font(.wsSubheadline).foregroundStyle(.secondaryText)
                } else if mailboxes.count == 1, let box = mailboxes.first {
                    LabeledContent("From", value: box.fromLine)
                } else {
                    Picker("From", selection: Binding(get: { state.accountUuid ?? "" }, set: { state.accountUuid = $0.trimmedOrNil })) {
                        ForEach(mailboxes) { box in Text(box.fromLine).tag(box.uuid) }
                    }
                    .accessibilityIdentifier("inbox.compose.from")
                }
            } else {
                if let from = reply?.from {
                    LabeledContent("From", value: fromText(from))
                }
                if !canSend, let whyNot {
                    Label(whyNot, systemImage: "exclamationmark.triangle").font(.wsFootnote).foregroundStyle(Tone.warning.textColor)
                }
                if let detail, (detail.reply?.replyAllAddsPeople ?? false) || state.mode == .forward || state.mode == .replyAll {
                    Picker("Answer as", selection: Binding(get: { state.mode }, set: { switchMode($0, detail) })) {
                        Text("Reply").tag(SmartInboxSendMode.reply)
                        if detail.reply?.replyAllAddsPeople ?? false { Text("Reply all").tag(SmartInboxSendMode.replyAll) }
                        Text("Forward").tag(SmartInboxSendMode.forward)
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("inbox.compose.mode")
                } else if detail != nil, state.mode == .reply {
                    Button { if let detail { switchMode(.forward, detail) } } label: {
                        Label("Forward it instead", systemImage: SmartInboxSendMode.forward.systemImage)
                    }
                }
            }
            problemText(.from)
        }
    }

    private var recipientsSection: some View {
        Section {
            addressField("To", text: $state.to, field: .to)
            if showCopies {
                addressField("Copy to", text: $state.cc, field: .cc)
                addressField("Hidden copy to", text: $state.bcc, field: .bcc)
            } else {
                Button { showCopies = true } label: { Label("Add copies (Cc, Bcc)", systemImage: "person.2") }
                    .accessibilityIdentifier("inbox.compose.copies")
            }
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                fieldLabel("Subject")
                TextField("What it’s about", text: $state.subject)
                    .focused($focus, equals: .subject)
                    .accessibilityLabel("Subject")
                    .accessibilityIdentifier("inbox.compose.subject")
            }
            problemText(.subject)
        } footer: {
            Text("Separate several addresses with commas.")
        }
    }

    private var messageSection: some View {
        Section {
            if let aiDraft, state.text.trimmingCharacters(in: .whitespacesAndNewlines) != aiDraft {
                Button {
                    if state.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { useDraft() } else { confirmUseDraft = true }
                } label: {
                    Label("Use the AI’s draft", systemImage: "sparkles")
                }
                .accessibilityIdentifier("inbox.compose.useDraft")
            }
            TextEditor(text: $state.text)
                .frame(minHeight: 180)
                .focused($focus, equals: .text)
                .overlay(alignment: .topLeading) {
                    if state.text.isEmpty {
                        Text(state.mode == .forward ? "Add a note above the email (optional)" : "Write your message")
                            .foregroundStyle(.secondaryText)
                            .padding(.top, 8)
                            .padding(.leading, 5)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .accessibilityLabel("Message")
                .accessibilityIdentifier("inbox.compose.text")
            problemText(.text)
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                if let signature {
                    Text("Your signature goes under it:\n\(signature)")
                } else if state.mode != .forward {
                    Text("No signature is added from this mailbox, so end with your name. An owner can add one in "
                         + "Inbox settings, under the mailbox.")
                        .accessibilityIdentifier("inbox.compose.noSignature")
                }
                if state.mode == .forward {
                    Text("The email you’re forwarding goes under your message.")
                } else if state.mode != .new {
                    Text("Their email is quoted under yours, as in Gmail or Outlook.")
                }
            }
        }
    }

    private func forwardFilesSection(_ message: SmartInboxMessage) -> some View {
        Section {
            ForEach(Array(message.attachments.enumerated()), id: \.offset) { offset, file in
                let index = file.index ?? offset
                Toggle(isOn: Binding(get: { state.forward.contains(index) },
                                     set: { on in if on { state.forward.insert(index) } else { state.forward.remove(index) } })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(file.title).lineLimit(1)
                        if let size = file.size, size > 0 {
                            Text(SmartInboxCompose.size(size)).font(.wsFootnote).foregroundStyle(.secondaryText)
                        }
                    }
                }
            }
        } header: {
            Text("Their files to send on")
        } footer: {
            Text("They’re fetched from the mailbox as the email goes.")
        }
    }

    private var filesSection: some View {
        Section {
            ForEach(state.files) { file in
                HStack {
                    Label {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(file.filename).lineLimit(1)
                            Text(SmartInboxCompose.size(file.size)).font(.wsFootnote).foregroundStyle(.secondaryText)
                        }
                    } icon: { Image(systemName: "paperclip") }
                    Spacer()
                    Button("Remove", systemImage: "xmark.circle.fill") {
                        state.files.removeAll { $0.id == file.id }
                        fileNote = nil
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondaryText)
                    .frame(minWidth: 44, minHeight: 44)
                    .accessibilityLabel("Remove \(file.filename)")
                }
            }
            Button { pickingFiles = true } label: { Label("Attach a file", systemImage: "paperclip") }
                .accessibilityIdentifier("inbox.compose.attach")
            PhotosPicker(selection: $photoItems, maxSelectionCount: 5, matching: .images) {
                Label("Attach a photo", systemImage: "photo")
            }
            if let fileNote {
                Text(fileNote).font(.wsFootnote).foregroundStyle(Tone.warning.textColor)
            }
            problemText(.files)
        } header: {
            Text("Files")
        } footer: {
            if !state.files.isEmpty {
                Text("\(SmartInboxCompose.size(state.filesBytes)) of 10 MB")
            }
        }
    }

    private func addressField(_ title: String, text: Binding<String>, field: SmartInboxCompose.Field) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            // A visible label: the placeholder goes once the field is filled, and "priya@…" alone says nothing.
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                fieldLabel(title)
                TextField("name@example.com", text: text, axis: .vertical)
                    .lineLimit(1...4)
                    .keyboardType(.emailAddress)
                    .textContentType(.emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .focused($focus, equals: field)
                    .accessibilityLabel(title)
                    .accessibilityIdentifier("inbox.compose.\(field)")
            }
            problemText(field)
        }
    }

    private func fieldLabel(_ title: String) -> some View {
        Text(title)
            .foregroundStyle(.secondaryText)
            .fixedSize()
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private func problemText(_ field: SmartInboxCompose.Field) -> some View {
        if let problem, problem.field == field {
            Text(problem.text)
                .font(.wsFootnote)
                .foregroundStyle(Tone.danger.textColor)
                .accessibilityIdentifier("inbox.compose.problem")
        }
    }

    private func fromText(_ from: SmartInboxPerson) -> String {
        guard let email = from.email?.trimmedOrNil else { return from.displayName }
        guard let name = from.name?.trimmedOrNil, name != email else { return email }
        return "\(name) <\(email)>"
    }

    // MARK: Actions

    private func switchMode(_ mode: SmartInboxSendMode, _ detail: SmartInboxThreadDetail) {
        guard mode != state.mode else { return }
        var next = SmartInboxCompose.prefill(detail, mode: mode)
        // What's written stays; who it goes to and the subject follow the choice.
        next.text = state.text
        next.files = state.files
        next.draftText = state.draftText
        state = next
        problem = nil
    }

    private func useDraft() {
        guard let aiDraft else { return }
        state.text = aiDraft
        state.draftText = aiDraft
        focus = .text
    }

    private func addFiles(_ urls: [URL]) {
        fileNote = nil
        var skipped: [String] = []
        for url in urls {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            guard let data = try? Data(contentsOf: url) else {
                skipped.append(url.lastPathComponent)
                continue
            }
            let type = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
            if !add(SmartInboxOutgoingFile(filename: url.lastPathComponent, contentType: type, data: data)) {
                skipped.append(url.lastPathComponent)
            }
        }
        if !skipped.isEmpty { fileNote = Self.skippedNote(skipped) }
    }

    private func addPhotos(_ items: [PhotosPickerItem]) async {
        fileNote = nil
        var skipped: [String] = []
        for item in items {
            guard let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data),
                  let jpeg = ChatFiles.jpeg(from: image) else {
                fileNote = "One of those photos couldn’t be read. Try choosing it again."
                continue
            }
            let name = ChatFiles.photoName()
            if !add(SmartInboxOutgoingFile(filename: name, contentType: "image/jpeg", data: jpeg)) { skipped.append(name) }
        }
        if !skipped.isEmpty { fileNote = Self.skippedNote(skipped) }
    }

    /// Adds a file while the email stays inside 10 files and 10 MB.
    private func add(_ file: SmartInboxOutgoingFile) -> Bool {
        guard state.files.count < SmartInboxCompose.maxFiles,
              state.filesBytes + file.size <= SmartInboxCompose.maxFilesBytes else { return false }
        state.files.append(file)
        return true
    }

    static func skippedNote(_ names: [String]) -> String {
        "\(names.joined(separator: ", ")) \(names.count == 1 ? "wasn’t" : "weren’t") added: an email can carry 10 files "
            + "and 10 MB in all."
    }

    private func send(checkFiles: Bool) async {
        guard !sending else { return }
        sendError = nil
        let needsMailbox = isNew && !mailboxes.isEmpty && state.accountUuid == nil
        if let found = SmartInboxCompose.check(state, canSend: canSend, whyNot: whyNot, needsMailbox: needsMailbox) {
            problem = found
            if found.field == .cc || found.field == .bcc { showCopies = true }
            if found.field != .from, found.field != .files { focus = found.field }
            return
        }
        problem = nil
        if checkFiles, SmartInboxCompose.forgotFile(state) {
            askFile = true
            return
        }
        sending = true
        defer { sending = false }
        // The server's undo window starts when it gets the email, so count down from the press, not the answer.
        let asked = Date()
        do {
            var queued: SmartInboxQueued
            if isNew || detail == nil {
                queued = try await services.inboxAPI().compose(state.composeBody())
            } else if let uuid = detail?.thread.uuid {
                queued = try await services.inboxAPI().send(uuid, state.sendBody())
            } else {
                return
            }
            queued.askedAt = asked
            onQueued(queued, state)
            dismiss()
        } catch {
            sendError = Self.sendErrorText(error.asAPIError)
        }
    }

    /// The server's own words where it gave some: 409 the mailbox can't send, 429 the hourly limit, 422 what to fix.
    static func sendErrorText(_ error: APIError) -> String {
        switch error {
        case .rateLimited(let e, _):
            return e.message.trimmedOrNil ?? "You’ve sent a lot of emails in the last hour. Wait a little, then try again."
        case .validation(let e) where e.status == 409:
            return e.message.trimmedOrNil ?? "This mailbox can’t send right now. Check it in Workspace › Email."
        case .forbidden(let e) where !e.message.isEmpty && e.message != "Permission denied" && e.message != "Forbidden":
            return e.message
        case .offline, .transport:
            return (error.errorDescription ?? "The connection didn’t work.") + " Your email is still here: send it again."
        default:
            return error.plainMessage
        }
    }
}

/// "Sending to priya@… in 8 s · Undo": the undo window for one email, counting down. When it runs out the email has
/// gone (or is going) and the bar says so until the screen catches up.
struct SmartInboxSendingBar: View {
    let label: String
    let deadline: Date
    let undoing: Bool
    let undo: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let left = Int(ceil(deadline.timeIntervalSince(context.date)))
            HStack(spacing: 10) {
                Image(systemName: "paperplane").foregroundStyle(Color.accentColor).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(left > 0 ? "Sending in \(left) s" : "Sending…").font(.wsSubheadline.weight(.semibold))
                    Text(label).font(.wsFootnote).foregroundStyle(.secondaryText).lineLimit(1)
                }
                // The words read as one; the Undo button stays its own control for VoiceOver.
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("inbox.sending")
                Spacer(minLength: 0)
                if left > 0 {
                    Button(action: undo) {
                        if undoing { ProgressView() } else { Text("Undo").fontWeight(.semibold) }
                    }
                    .buttonStyle(.bordered)
                    .frame(minHeight: 44)
                    .disabled(undoing)
                    .accessibilityLabel("Undo sending")
                    .accessibilityIdentifier("inbox.undoSend")
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
            .background(.bar)
        }
    }
}

/// An email just handed over: the undo window, and what it said (to put back in the composer if it's undone).
struct SmartInboxPendingSend: Identifiable, Equatable {
    let outboxUuid: String
    let threadUuid: String?
    let deadline: Date
    let label: String
    let snapshot: SmartInboxComposeState

    var id: String { outboxUuid }

    init(_ queued: SmartInboxQueued, state: SmartInboxComposeState, now: Date = Date()) {
        outboxUuid = queued.uuid
        threadUuid = queued.threadUuid ?? state.threadUuid
        deadline = (queued.askedAt ?? now).addingTimeInterval(TimeInterval(queued.undoSeconds))
        label = "To \(SmartInboxCompose.recipientsLine(state.toList + state.ccList + state.bccList))"
        snapshot = state
    }
}
