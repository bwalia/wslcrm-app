import Foundation

// Smart Inbox phase 2 (opsapi docs/plans/SMART_INBOX_P2.md, routes/inbox.lua, lib/inbox/outbox.lua): answering from
// the app. An email waits `undo_seconds` before it goes (so it can be undone), then leaves from the conversation's own
// mailbox in the same Gmail or Outlook conversation. Plus who has a conversation, snoozing, notes for the team and the
// AI's reply draft. The app shows and writes email as plain text only: never HTML.

/// Someone in the workspace: an assignee, a note's writer, who sent an email from OpsAPI.
struct SmartInboxPerson: Decodable, Sendable, Equatable, Identifiable, Hashable {
    var uuid: String
    var name: String?
    var email: String?

    var id: String { uuid }
    var displayName: String { name?.trimmedOrNil ?? email?.trimmedOrNil ?? "Someone" }

    init(uuid: String, name: String? = nil, email: String? = nil) {
        self.uuid = uuid
        self.name = name
        self.email = email
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        uuid = c.decodeFlexibleString(forKey: .uuid) ?? ""
        name = c.decodeFlexibleString(forKey: .name)
        email = c.decodeFlexibleString(forKey: .email)
    }

    enum CodingKeys: String, CodingKey { case uuid, name, email }
}

/// A note for the team on a conversation: never sent to anyone outside.
struct SmartInboxNote: Decodable, Sendable, Equatable, Identifiable {
    var uuid: String
    var body: String
    var author: SmartInboxPerson?
    var at: Date?
    /// Written by the person looking (they can remove it; managers can remove any).
    var mine: Bool

    var id: String { uuid }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        uuid = try c.decode(String.self, forKey: .uuid)
        body = c.decodeFlexibleString(forKey: .body) ?? ""
        author = try? c.decodeIfPresent(SmartInboxPerson.self, forKey: .author)
        at = try? c.decodeIfPresent(Date.self, forKey: .at)
        mine = c.decodeFlexibleBool(forKey: .mine) ?? false
    }

    enum CodingKeys: String, CodingKey { case uuid, body, author, at, mine }

    static let limit = 5_000
}

enum SmartInboxSendMode: String, Sendable, CaseIterable, Identifiable {
    case reply, replyAll = "reply_all", forward, new

    var id: String { rawValue }

    var title: String {
        switch self {
        case .reply: "Reply"
        case .replyAll: "Reply all"
        case .forward: "Forward"
        case .new: "New email"
        }
    }

    var systemImage: String {
        switch self {
        case .reply: "arrowshape.turn.up.left"
        case .replyAll: "arrowshape.turn.up.left.2"
        case .forward: "arrowshape.turn.up.right"
        case .new: "square.and.pencil"
        }
    }
}

/// An email someone asked to send: waiting out the undo time, going, or failed.
struct SmartInboxOutboxItem: Decodable, Sendable, Equatable, Identifiable {
    var uuid: String
    /// queued | sending | sent | failed | cancelled
    var status: String
    var mode: SmartInboxSendMode
    var to: [String]
    var cc: [String]
    var subject: String?
    var sendAfter: Date?
    /// Plain words, when it failed.
    var error: String?
    /// The person looking asked to send it (also true for AutoPilot's, which anyone may stop).
    var mine: Bool
    /// Phase 3: AutoPilot's thank-you email. It isn't the person's own send: no undo bar, no text to edit.
    var autopilot: Bool

    var id: String { uuid }
    var isQueued: Bool { status == "queued" }
    var isFailed: Bool { status == "failed" }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        uuid = try c.decode(String.self, forKey: .uuid)
        status = c.decodeFlexibleString(forKey: .status) ?? "queued"
        mode = c.decodeFlexibleString(forKey: .mode).flatMap(SmartInboxSendMode.init(rawValue:)) ?? .reply
        to = c.decodeLossyArray(String.self, forKey: .to)
        cc = c.decodeLossyArray(String.self, forKey: .cc)
        subject = c.decodeFlexibleString(forKey: .subject)
        sendAfter = try? c.decodeIfPresent(Date.self, forKey: .sendAfter)
        error = c.decodeFlexibleString(forKey: .error)
        mine = c.decodeFlexibleBool(forKey: .mine) ?? false
        autopilot = c.decodeFlexibleBool(forKey: .autopilot) ?? false
    }

    enum CodingKeys: String, CodingKey { case uuid, status, mode, to, cc, subject, sendAfter, error, mine, autopilot }

    /// One the person sent themselves and may still undo (AutoPilot's isn't: it has its own row with "Stop it").
    var isMyQueuedSend: Bool { isQueued && mine && !autopilot }

    /// "priya@customer.test" / "priya@customer.test and 2 others".
    var recipients: String { SmartInboxCompose.recipientsLine(to + cc) }
}

/// The AI's reply draft for a conversation.
struct SmartInboxDraft: Decodable, Sendable, Equatable {
    /// queued | running | ready | failed
    var status: String
    var text: String?
    /// "Check these figures: £45.00, 37.", "We couldn't confirm who sent this email…".
    var warnings: [String]
    /// Plain words, when it failed.
    var error: String?
    var instructions: String?
    var at: Date?

    var isWorking: Bool { status == "queued" || status == "running" }
    var isReady: Bool { status == "ready" && text?.trimmedOrNil != nil }
    var isFailed: Bool { status == "failed" }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        status = c.decodeFlexibleString(forKey: .status) ?? "queued"
        text = c.decodeFlexibleString(forKey: .text)
        // A sentence, or (older shapes) an object carrying one.
        let raw = (try? c.decodeIfPresent([JSONValue].self, forKey: .warnings)) ?? []
        warnings = raw.compactMap { item in
            if let text = item.stringValue?.trimmedOrNil { return text }
            return (item["message"]?.stringValue ?? item["text"]?.stringValue)?.trimmedOrNil
        }
        error = c.decodeFlexibleString(forKey: .error)
        instructions = c.decodeFlexibleString(forKey: .instructions)
        at = try? c.decodeIfPresent(Date.self, forKey: .at)
    }

    enum CodingKeys: String, CodingKey { case status, text, warnings, error, instructions, at }
}

struct SmartInboxRecipients: Decodable, Sendable, Equatable {
    var to: [String] = []
    var cc: [String] = []

    init(to: [String] = [], cc: [String] = []) {
        self.to = to
        self.cc = cc
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        to = c.decodeLossyArray(String.self, forKey: .to)
        cc = c.decodeLossyArray(String.self, forKey: .cc)
    }

    enum CodingKeys: String, CodingKey { case to, cc }
}

/// How a reply would go: from which mailbox, to whom, with which subject; or why it can't.
struct SmartInboxReplyInfo: Decodable, Sendable, Equatable {
    /// The mailbox it is sent from (`uuid` is the mail account's).
    var from: SmartInboxPerson?
    var reply: SmartInboxRecipients
    var replyAll: SmartInboxRecipients
    var subjectReply: String?
    var subjectForward: String?
    var canSend: Bool
    /// Plain words, when it can't.
    var whyNot: String?
    /// The server adds "-- " and this under the text.
    var signature: String?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        from = try? c.decodeIfPresent(SmartInboxPerson.self, forKey: .from)
        reply = (try? c.decodeIfPresent(SmartInboxRecipients.self, forKey: .reply)) ?? SmartInboxRecipients()
        replyAll = (try? c.decodeIfPresent(SmartInboxRecipients.self, forKey: .replyAll)) ?? SmartInboxRecipients()
        subjectReply = c.decodeFlexibleString(forKey: .subjectReply)
        subjectForward = c.decodeFlexibleString(forKey: .subjectForward)
        canSend = c.decodeFlexibleBool(forKey: .canSend) ?? false
        whyNot = c.decodeFlexibleString(forKey: .whyNot)
        signature = c.decodeFlexibleString(forKey: .signature)
    }

    enum CodingKeys: String, CodingKey { case from, reply, replyAll, subjectReply, subjectForward, canSend, whyNot, signature }

    /// Reply all reaches someone a plain reply doesn't.
    var replyAllAddsPeople: Bool {
        let plain = Set((reply.to + reply.cc).map(SmartInboxCompose.normalised))
        return (replyAll.to + replyAll.cc).contains { !plain.contains(SmartInboxCompose.normalised($0)) }
    }
}

/// 202: queued. It goes at `send_after` unless undone first.
struct SmartInboxQueued: Decodable, Sendable, Equatable {
    var uuid: String
    var sendAfter: Date?
    var undoSeconds: Int
    /// A new email: the conversation made for it.
    var threadUuid: String?
    /// Set here, not by the server: when Send was pressed, which the undo countdown runs from.
    var askedAt: Date?

    init(uuid: String, sendAfter: Date? = nil, undoSeconds: Int, threadUuid: String? = nil) {
        self.uuid = uuid
        self.sendAfter = sendAfter
        self.undoSeconds = undoSeconds
        self.threadUuid = threadUuid
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        uuid = try c.decode(String.self, forKey: .uuid)
        sendAfter = try? c.decodeIfPresent(Date.self, forKey: .sendAfter)
        undoSeconds = max(0, c.decodeFlexibleInt(forKey: .undoSeconds) ?? 0)
        threadUuid = c.decodeFlexibleString(forKey: .threadUuid)
    }

    enum CodingKeys: String, CodingKey { case uuid, sendAfter, undoSeconds, threadUuid }
}

/// A file going out with an email (base64, as the server takes it).
struct SmartInboxOutgoingFile: Codable, Sendable, Equatable, Identifiable {
    var filename: String
    var contentType: String
    var contentB64: String
    /// Bytes (not sent: the server counts them itself).
    var size: Int

    var id: String { "\(filename)|\(size)|\(contentB64.prefix(24))" }

    init(filename: String, contentType: String, data: Data) {
        self.filename = filename
        self.contentType = contentType
        contentB64 = data.base64EncodedString()
        size = data.count
    }

    init(from decoder: Decoder) throws {
        // Answers are read through the snake_case strategy: `content_b64` arrives as `contentB64`.
        let c = try decoder.container(keyedBy: DecodingKeys.self)
        filename = c.decodeFlexibleString(forKey: .filename) ?? "file"
        contentType = c.decodeFlexibleString(forKey: .contentType) ?? "application/octet-stream"
        contentB64 = c.decodeFlexibleString(forKey: .contentB64) ?? ""
        size = c.decodeFlexibleInt(forKey: .size) ?? (contentB64.count * 3 / 4)
    }

    private enum DecodingKeys: String, CodingKey { case filename, contentType, contentB64, size }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(filename, forKey: .filename)
        try c.encode(contentType, forKey: .contentType)
        try c.encode(contentB64, forKey: .contentB64)
    }

    // Written snake_case so the encoder's snake_case strategy leaves them alone (`contentB64` would be a guess).
    enum CodingKeys: String, CodingKey {
        case filename, size
        case contentType = "content_type"
        case contentB64 = "content_b64"
    }
}

/// What an undone email said, to edit again.
struct SmartInboxUndone: Decodable, Sendable, Equatable {
    var mode: SmartInboxSendMode
    var to: [String]
    var cc: [String]
    var bcc: [String]
    var subject: String?
    var text: String?
    var attachments: [SmartInboxOutgoingFile]
    var forwardAttachments: [Int]
    /// "unchanged" | "edited": the AI draft it used.
    var draft: String?
    /// nil when an undone new email's empty conversation was removed.
    var threadUuid: String?
    var accountUuid: String?

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        mode = c.decodeFlexibleString(forKey: .mode).flatMap(SmartInboxSendMode.init(rawValue:)) ?? .reply
        to = c.decodeLossyArray(String.self, forKey: .to)
        cc = c.decodeLossyArray(String.self, forKey: .cc)
        bcc = c.decodeLossyArray(String.self, forKey: .bcc)
        subject = c.decodeFlexibleString(forKey: .subject)
        text = c.decodeFlexibleString(forKey: .text)
        attachments = c.decodeLossyArray(SmartInboxOutgoingFile.self, forKey: .attachments)
        forwardAttachments = c.decodeLossyArray(Int.self, forKey: .forwardAttachments)
        draft = c.decodeFlexibleString(forKey: .draft)
        threadUuid = c.decodeFlexibleString(forKey: .threadUuid)
        accountUuid = c.decodeFlexibleString(forKey: .accountUuid)
    }

    enum CodingKeys: String, CodingKey {
        case mode, to, cc, bcc, subject, text, attachments, forwardAttachments, draft, threadUuid, accountUuid
    }
}

/// Snooze until a set time of the workspace's working day.
enum SmartInboxSnoozePreset: String, CaseIterable, Sendable, Identifiable {
    case laterToday = "later_today", tomorrow, nextWeek = "next_week"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .laterToday: "In 3 hours"
        case .tomorrow: "Tomorrow morning"
        case .nextWeek: "Next week"
        }
    }

    var systemImage: String {
        switch self {
        case .laterToday: "clock"
        case .tomorrow: "sunrise"
        case .nextWeek: "calendar"
        }
    }
}

// MARK: - Request bodies

/// Reply, reply all or forward (`POST /api/v2/inbox/threads/:uuid/send`).
struct SmartInboxSendBody: Encodable, Sendable, Equatable {
    var mode: SmartInboxSendMode
    var messageUuid: String?
    var to: [String]
    var cc: [String]
    var bcc: [String]
    var subject: String?
    var text: String
    var attachments: [SmartInboxOutgoingFile]
    var forwardAttachments: [Int]?
    var draft: String?

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(mode.rawValue, forKey: .mode)
        try c.encodeIfPresent(messageUuid, forKey: .messageUuid)
        try c.encode(to, forKey: .to)
        try c.encode(cc, forKey: .cc)
        try c.encode(bcc, forKey: .bcc)
        try c.encodeIfPresent(subject, forKey: .subject)
        try c.encode(text, forKey: .text)
        if !attachments.isEmpty { try c.encode(attachments, forKey: .attachments) }
        try c.encodeIfPresent(forwardAttachments, forKey: .forwardAttachments)
        try c.encodeIfPresent(draft, forKey: .draft)
    }

    enum CodingKeys: String, CodingKey {
        case mode, to, cc, bcc, subject, text, attachments, draft
        case messageUuid = "message_uuid"
        case forwardAttachments = "forward_attachments"
    }
}

/// A new email (`POST /api/v2/inbox/compose`): its own conversation.
struct SmartInboxComposeBody: Encodable, Sendable, Equatable {
    var accountUuid: String?
    var to: [String]
    var cc: [String]
    var bcc: [String]
    var subject: String
    var text: String
    var attachments: [SmartInboxOutgoingFile]

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(accountUuid, forKey: .accountUuid)
        try c.encode(to, forKey: .to)
        try c.encode(cc, forKey: .cc)
        try c.encode(bcc, forKey: .bcc)
        try c.encode(subject, forKey: .subject)
        try c.encode(text, forKey: .text)
        if !attachments.isEmpty { try c.encode(attachments, forKey: .attachments) }
    }

    enum CodingKeys: String, CodingKey {
        case to, cc, bcc, subject, text, attachments
        case accountUuid = "account_uuid"
    }
}

/// `{user_uuid: "…"}`, or `{user_uuid: null}` for nobody (the null has to be on the wire).
struct SmartInboxAssignBody: Encodable, Sendable {
    let userUuid: String?

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        if let userUuid { try c.encode(userUuid, forKey: .userUuid) } else { try c.encodeNil(forKey: .userUuid) }
    }

    enum CodingKeys: String, CodingKey { case userUuid = "user_uuid" }
}

struct SmartInboxSnoozeBody: Encodable, Sendable {
    var preset: String?
    var until: String?

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(preset, forKey: .preset)
        try c.encodeIfPresent(until, forKey: .until)
    }

    enum CodingKeys: String, CodingKey { case preset, until }
}

struct SmartInboxNoteBody: Encodable, Sendable { let body: String }

struct SmartInboxDraftRequestBody: Encodable, Sendable {
    let instructions: String?

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(instructions, forKey: .instructions)
    }

    enum CodingKeys: String, CodingKey { case instructions }
}

struct SmartInboxSignatureBody: Encodable, Sendable { let signature: String }

// MARK: - The composer's rules (the same as the web composer's)

/// What is being written: who it goes to, the subject, the text, the files. Checked before it goes.
struct SmartInboxComposeState: Equatable, Sendable {
    var mode: SmartInboxSendMode
    var threadUuid: String?
    /// The email answered or forwarded.
    var messageUuid: String?
    /// A new email: the mailbox it goes from.
    var accountUuid: String?
    var to = ""
    var cc = ""
    var bcc = ""
    var subject = ""
    var text = ""
    var files: [SmartInboxOutgoingFile] = []
    /// Forward: which of the email's own files go too (0-based, as the server counts them).
    var forward: Set<Int> = []
    /// The AI draft put in the text, to tell the server whether it was used as it was.
    var draftText: String?
    /// Brought back by Undo: "Sending was stopped".
    var restored = false

    var toList: [String] { SmartInboxCompose.split(to) }
    var ccList: [String] { SmartInboxCompose.split(cc) }
    var bccList: [String] { SmartInboxCompose.split(bcc) }
    var filesBytes: Int { files.reduce(0) { $0 + $1.size } }

    /// "unchanged" / "edited" when the AI's draft was used; nil otherwise.
    var draftUse: String? {
        guard let draftText else { return nil }
        return text.trimmingCharacters(in: .whitespacesAndNewlines) == draftText.trimmingCharacters(in: .whitespacesAndNewlines)
            ? "unchanged" : "edited"
    }

    /// Something is written that would be lost by closing.
    var hasContent: Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !files.isEmpty
            || (mode == .new && (!to.trimmingCharacters(in: .whitespaces).isEmpty || !subject.trimmingCharacters(in: .whitespaces).isEmpty))
            || (mode == .forward && !to.trimmingCharacters(in: .whitespaces).isEmpty)
    }

    func sendBody() -> SmartInboxSendBody {
        SmartInboxSendBody(mode: mode, messageUuid: messageUuid, to: toList, cc: ccList, bcc: bccList,
                           subject: subject.trimmingCharacters(in: .whitespacesAndNewlines).trimmedOrNil, text: text,
                           attachments: files, forwardAttachments: mode == .forward ? forward.sorted() : nil, draft: draftUse)
    }

    func composeBody() -> SmartInboxComposeBody {
        SmartInboxComposeBody(accountUuid: accountUuid, to: toList, cc: ccList, bcc: bccList,
                              subject: subject.trimmingCharacters(in: .whitespacesAndNewlines), text: text, attachments: files)
    }
}

enum SmartInboxCompose {
    static let maxRecipients = 50
    static let maxText = 50_000
    static let maxFiles = 10
    static let maxFilesBytes = 10 * 1024 * 1024

    /// The box a problem is in, so the screen can point at it.
    enum Field: Sendable, Equatable { case from, to, cc, bcc, subject, text, files }

    struct Problem: Sendable, Equatable {
        let field: Field
        let text: String
    }

    /// "a@x.com, b@y.com; c@z.com" or several lines → each one. Bare addresses pasted with spaces split too.
    static func split(_ raw: String) -> [String] {
        raw.components(separatedBy: CharacterSet(charactersIn: ",;\n")).flatMap { part -> [String] in
            let p = part.trimmingCharacters(in: .whitespaces)
            guard !p.isEmpty else { return [] }
            if !p.contains("<"), p.contains(" ") { return p.split(separator: " ").map(String.init) }
            return [p]
        }
    }

    /// The address part of "Jane Smith <jane@acme.co.uk>".
    static func address(_ s: String) -> String {
        let trimmed = s.trimmingCharacters(in: .whitespaces)
        if trimmed.hasSuffix(">"), let open = trimmed.lastIndex(of: "<") {
            return String(trimmed[trimmed.index(after: open)..<trimmed.index(before: trimmed.endIndex)])
                .trimmingCharacters(in: .whitespaces)
        }
        return trimmed
    }

    static func normalised(_ s: String) -> String { address(s).lowercased() }

    /// Looks like an email address (the server checks again).
    static func valid(_ s: String) -> Bool {
        let a = address(s)
        let banned = CharacterSet(charactersIn: " \t@<>(),;:\"[]")
        let parts = a.split(separator: "@", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { return false }
        guard parts[0].unicodeScalars.allSatisfy({ !banned.contains($0) }),
              parts[1].unicodeScalars.allSatisfy({ !banned.contains($0) }) else { return false }
        let labels = parts[1].split(separator: ".", omittingEmptySubsequences: false)
        guard labels.count >= 2, labels.allSatisfy({ !$0.isEmpty }), let tld = labels.last, tld.count >= 2 else { return false }
        return true
    }

    /// The message says a file is attached ("attached", "enclosed") but none is: worth one question before it goes.
    /// Not for a forward, which carries the other email's files. The same words as the web composer.
    static func forgotFile(_ d: SmartInboxComposeState) -> Bool {
        guard d.mode != .forward, d.files.isEmpty else { return false }
        return d.text.range(of: #"\b(attached|attachments?|attaching|enclosed)\b"#,
                            options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Nil when it can go; else what to fix, in plain words.
    static func check(_ d: SmartInboxComposeState, canSend: Bool, whyNot: String?, needsMailbox: Bool) -> Problem? {
        if !canSend { return Problem(field: .from, text: whyNot?.trimmedOrNil ?? "This conversation can’t be answered from here.") }
        if needsMailbox { return Problem(field: .from, text: "Choose the mailbox it goes from.") }
        if d.toList.isEmpty { return Problem(field: .to, text: "Add who it goes to.") }
        for (field, list) in [(Field.to, d.toList), (.cc, d.ccList), (.bcc, d.bccList)] {
            if let bad = list.first(where: { !valid($0) }) {
                return Problem(field: field, text: "“\(bad)” doesn’t look like an email address. Check it and try again.")
            }
        }
        if d.toList.count + d.ccList.count + d.bccList.count > maxRecipients {
            return Problem(field: .to, text: "An email can go to \(maxRecipients) people at most.")
        }
        if d.mode == .new, d.subject.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return Problem(field: .subject, text: "Write a subject first.")
        }
        if d.mode != .forward, d.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return Problem(field: .text, text: "Write your message first.")
        }
        if d.text.count > maxText {
            return Problem(field: .text, text: "Your message is too long. Make it shorter, or attach it as a file.")
        }
        if d.files.count > maxFiles { return Problem(field: .files, text: "An email can carry \(maxFiles) files at most. Remove some.") }
        if d.filesBytes > maxFilesBytes { return Problem(field: .files, text: "The files are over 10 MB in all. Remove one or more.") }
        return nil
    }

    /// Recipients and subject for a reply, reply all or forward of this conversation.
    static func prefill(_ detail: SmartInboxThreadDetail, mode: SmartInboxSendMode) -> SmartInboxComposeState {
        let subject = detail.thread.subject?.trimmingCharacters(in: .whitespaces) ?? ""
        var state = SmartInboxComposeState(mode: mode, threadUuid: detail.thread.uuid, messageUuid: detail.answeredMessage?.uuid)
        let r = detail.reply
        switch mode {
        case .forward:
            state.subject = r?.subjectForward?.trimmedOrNil ?? (subject.lowercased().hasPrefix("fw") ? subject : "Fwd: \(subject)")
            state.forward = Set((detail.answeredMessage?.attachments ?? []).enumerated().map { $0.element.index ?? $0.offset })
        case .reply, .replyAll:
            let rec = mode == .replyAll ? r?.replyAll : r?.reply
            state.to = (rec?.to ?? []).joined(separator: ", ")
            state.cc = (rec?.cc ?? []).joined(separator: ", ")
            state.subject = r?.subjectReply?.trimmedOrNil ?? (subject.lowercased().hasPrefix("re:") ? subject : "Re: \(subject)")
        case .new:
            break
        }
        return state
    }

    /// An undone email, back in the composer to edit.
    static func restore(_ u: SmartInboxUndone, threadUuid: String?) -> SmartInboxComposeState {
        var state = SmartInboxComposeState(mode: u.mode, threadUuid: u.mode == .new ? nil : (u.threadUuid ?? threadUuid),
                                           accountUuid: u.accountUuid)
        state.to = u.to.joined(separator: ", ")
        state.cc = u.cc.joined(separator: ", ")
        state.bcc = u.bcc.joined(separator: ", ")
        state.subject = u.subject ?? ""
        state.text = u.text ?? ""
        state.files = u.attachments
        state.forward = Set(u.forwardAttachments)
        // The draft's own words are gone; keep the server's verdict for the next send.
        if u.draft == "unchanged" { state.draftText = u.text }
        if u.draft == "edited" { state.draftText = "" }
        state.restored = true
        return state
    }

    /// "priya@customer.test" / "priya@customer.test and 2 others".
    static func recipientsLine(_ list: [String]) -> String {
        guard let first = list.first else { return "nobody yet" }
        switch list.count {
        case 1: return first
        case 2: return "\(first) and 1 other"
        default: return "\(first) and \(list.count - 1) others"
        }
    }

    /// "1.2 MB", "340 KB".
    static func size(_ bytes: Int) -> String {
        if bytes < 1024 { return "\(bytes) B" }
        if bytes < 1024 * 1024 { return "\(bytes / 1024) KB" }
        return String(format: "%.1f MB", Double(bytes) / 1_048_576)
    }
}
