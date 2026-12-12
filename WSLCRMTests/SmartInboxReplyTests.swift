import XCTest
@testable import WSLCRM

/// Smart Inbox phase 2 (bwalia/opsapi#1169): answering from the app. The `inbox_p2_*` fixtures are the server's own
/// answers, saved from `lapis/spec/inbox-e2e/check-p2.lua` and `lapis/spec/inbox-draft-e2e` (synthetic mail): a reply
/// waiting out its undo time, a failed send, notes and an assignee, a snoozed conversation with files, AI drafts
/// (ready with a warning, queued, failed), the Waiting on you and Snoozed lists, the summary, members and an undo.
@MainActor
final class SmartInboxReplyTests: XCTestCase {
    private func detail(_ name: String) throws -> SmartInboxThreadDetail {
        try Fixture.decode(Envelope.Standard<SmartInboxThreadDetail>.self, from: name).data
    }

    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder.opsAPI().decode(T.self, from: Data(json.utf8))
    }

    private func encoded(_ value: some Encodable) throws -> [String: Any] {
        let data = try JSONEncoder.opsAPI().encode(value)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    // MARK: Decoding the server

    func testAQueuedReplyShowsWhoItGoesToAndTheUndoWindow() throws {
        let d = try detail("inbox_p2_thread_queued")
        XCTAssertEqual(d.thread.state, "waiting_us")
        XCTAssertTrue(d.thread.overdue)
        XCTAssertNotNil(d.thread.replyDueAt)
        XCTAssertFalse(d.thread.answered)
        let reply = try XCTUnwrap(d.reply)
        XCTAssertTrue(reply.canSend)
        XCTAssertNil(reply.whyNot)
        XCTAssertEqual(reply.from?.email, "sales@ws.test")
        XCTAssertEqual(reply.from?.uuid, "00000000-0000-4000-8000-000000000001", "the mail account sent from")
        XCTAssertEqual(reply.reply.to, ["priya@customer.test"])
        XCTAssertEqual(reply.subjectReply, "Re: your quote")
        XCTAssertEqual(reply.subjectForward, "Fwd: Re: your quote")
        XCTAssertEqual(reply.signature, "Tom Fletcher\nWorkstation")
        XCTAssertFalse(reply.replyAllAddsPeople, "reply all reaches nobody more here")
        let out = try XCTUnwrap(d.outbox.first)
        XCTAssertEqual(d.outbox.count, 1)
        XCTAssertTrue(out.isQueued)
        XCTAssertTrue(out.mine)
        XCTAssertEqual(out.mode, .reply)
        XCTAssertEqual(out.to, ["priya@customer.test"])
        XCTAssertNotNil(out.sendAfter)
        XCTAssertNil(d.draft, "the draft it used is spent")
        XCTAssertTrue(d.notes.isEmpty)
    }

    func testAFailedSendSaysWhyAndCanBeTriedAgain() throws {
        let d = try detail("inbox_p2_thread_failed")
        let out = try XCTUnwrap(d.outbox.first)
        XCTAssertTrue(out.isFailed)
        XCTAssertEqual(out.error, "Gmail send failed: BOOM")
        XCTAssertTrue(out.mine)
        XCTAssertEqual(d.thread.state, "waiting_them")
        XCTAssertEqual(d.thread.stateLine()?.text, "Waiting on them: you’ve replied")
    }

    func testNotesAndWhoHasIt() throws {
        let owner = try detail("inbox_p2_thread_notes")
        XCTAssertEqual(owner.thread.assignee?.uuid, "owner-uuid")
        XCTAssertEqual(owner.thread.assignee?.displayName, "Tom Fletcher")
        let note = try XCTUnwrap(owner.notes.first)
        XCTAssertEqual(note.body, "Called them: they'll pay Friday.")
        XCTAssertEqual(note.author?.displayName, "Ann Patel")
        XCTAssertFalse(note.mine, "the owner didn't write it")
        XCTAssertNotNil(note.at)
        let ann = try detail("inbox_p2_thread_notes_ann")
        XCTAssertTrue(try XCTUnwrap(ann.notes.first).mine, "Ann wrote it: she can remove it")
    }

    func testASnoozedConversationWithFilesAndRepliesSentFromOpsAPI() throws {
        let d = try detail("inbox_p2_thread_snoozed")
        XCTAssertTrue(d.thread.isSnoozed)
        XCTAssertNotNil(d.thread.snoozedUntil)
        XCTAssertTrue(d.thread.stateLine()?.text.hasPrefix("Snoozed until") ?? false)
        let withFiles = try XCTUnwrap(d.messages.first { !$0.attachments.isEmpty })
        XCTAssertEqual(withFiles.attachments.map(\.index), [0, 1])
        XCTAssertEqual(withFiles.attachments.map(\.title), ["delivery-note.pdf", "photo.jpg"])
        XCTAssertEqual(withFiles.attachments.first?.size, 42)
        let sent = try XCTUnwrap(d.messages.first { $0.isOutgoing })
        XCTAssertEqual(sent.sentBy?.displayName, "Tom Fletcher")
        XCTAssertEqual(d.answeredMessage?.uuid, withFiles.uuid, "replies and forwards answer the newest email from them")
    }

    func testAReadyDraftCarriesItsWarnings() throws {
        let draft = try XCTUnwrap(try detail("inbox_p2_thread_draft").draft)
        XCTAssertTrue(draft.isReady)
        XCTAssertFalse(draft.isWorking)
        XCTAssertEqual(draft.text, "Delivery is £45.00 and takes 37 days.")
        XCTAssertEqual(draft.warnings, ["Check these figures: £45.00, 37."])
        let queued = try XCTUnwrap(try detail("inbox_p2_thread_draft_queued").draft)
        XCTAssertTrue(queued.isWorking)
        XCTAssertFalse(queued.isReady)
        let failed = try XCTUnwrap(try detail("inbox_p2_thread_draft_failed").draft)
        XCTAssertTrue(failed.isFailed)
        XCTAssertEqual(failed.error, "The AI couldn't write a draft. The AI model wasn't available at the time.")
    }

    func testOlderDraftWarningShapesStillRead() throws {
        let draft = try decode(SmartInboxDraft.self,
                               #"{"status":"ready","text":"Hi","warnings":["A",{"message":"B"},{"text":"C"},{"figures":["1"]}]}"#)
        XCTAssertEqual(draft.warnings, ["A", "B", "C"])
    }

    func testTheWaitingAndSnoozedLists() throws {
        let waiting = try Fixture.decode(Envelope.Standard<LossyArray<SmartInboxThread>>.self, from: "inbox_p2_threads_waiting")
            .data.elements
        XCTAssertEqual(waiting.count, 4)
        XCTAssertEqual(waiting.first?.subject, "Your delivery", "the most overdue first")
        XCTAssertTrue(waiting.first?.overdue ?? false)
        XCTAssertEqual(waiting.first?.stateChip()?.text, "Overdue")
        XCTAssertEqual(waiting.first?.stateChip()?.tone, .danger)
        XCTAssertNil(waiting.last?.replyDueAt, "bills have no reply deadline")
        XCTAssertNil(waiting.last?.stateChip())
        let snoozed = try Fixture.decode(Envelope.Standard<LossyArray<SmartInboxThread>>.self, from: "inbox_p2_threads_snoozed")
            .data.elements
        XCTAssertEqual(snoozed.count, 1)
        XCTAssertNotNil(snoozed.first?.snoozedUntil)
        XCTAssertTrue(snoozed.first?.stateChip()?.text.hasPrefix("Snoozed until") ?? false)
        let mine = try Fixture.decode(Envelope.Standard<LossyArray<SmartInboxThread>>.self, from: "inbox_p2_threads_mine").data.elements
        XCTAssertTrue(mine.isEmpty, "lua-cjson's empty list decodes")
    }

    func testTheSummaryCountsWaitingOverdueMineAndSnoozed() throws {
        let summary = try Fixture.decode(Envelope.Standard<SmartInboxSummary>.self, from: "inbox_p2_summary").data
        XCTAssertEqual(summary.counts.waiting, 4)
        XCTAssertEqual(summary.counts.overdue, 1)
        XCTAssertEqual(summary.counts.mine, 0)
        XCTAssertEqual(summary.counts.snoozed, 0)
        XCTAssertEqual(summary.unansweredImported, 0)
        XCTAssertEqual(SmartInboxFolder.waiting.count(in: summary.counts), 4)
        XCTAssertEqual(SmartInboxFolder.mine.count(in: summary.counts), 0)
        XCTAssertNil(SmartInboxFolder.done.count(in: summary.counts))
        let box = try XCTUnwrap(summary.mailboxes.first { $0.provider == "google" })
        XCTAssertTrue(box.seesSent, "Gmail: replies sent there are noticed")
    }

    func testMembersAndAnUndoneEmail() throws {
        let members = try Fixture.decode(Envelope.Standard<LossyArray<SmartInboxPerson>>.self, from: "inbox_p2_members").data.elements
        XCTAssertEqual(members.map(\.displayName), ["Ann Patel", "Tom Fletcher"])
        let undone = try Fixture.decode(Envelope.Standard<SmartInboxUndone>.self, from: "inbox_p2_undone").data
        XCTAssertEqual(undone.mode, .reply)
        XCTAssertEqual(undone.to, ["priya@customer.test"])
        XCTAssertEqual(undone.text, "Tuesday works. See you then.")
        XCTAssertEqual(undone.draft, "edited")
        XCTAssertEqual(undone.threadUuid, "00000000-0000-4000-8000-000000000009")
        XCTAssertEqual(undone.accountUuid, "00000000-0000-4000-8000-000000000001")
        let state = SmartInboxCompose.restore(undone, threadUuid: nil)
        XCTAssertTrue(state.restored)
        XCTAssertEqual(state.toList, ["priya@customer.test"])
        XCTAssertEqual(state.threadUuid, "00000000-0000-4000-8000-000000000009")
        XCTAssertEqual(state.draftUse, "edited", "the server's verdict on the draft is kept for the next send")
    }

    func testAnUndoneEmailBringsItsFilesBack() throws {
        let undone = try decode(SmartInboxUndone.self, """
        {"mode":"new","to":["a@b.test"],"subject":"Hi","text":"See attached",
         "attachments":[{"filename":"q.pdf","content_type":"application/pdf","size":3,"content_b64":"YWJj"}],"thread_uuid":null}
        """)
        XCTAssertEqual(undone.mode, .new)
        let file = try XCTUnwrap(undone.attachments.first)
        XCTAssertEqual(file.filename, "q.pdf")
        XCTAssertEqual(file.contentType, "application/pdf")
        XCTAssertEqual(file.contentB64, "YWJj")
        XCTAssertEqual(file.size, 3)
        XCTAssertNil(undone.threadUuid)
        XCTAssertNil(SmartInboxCompose.restore(undone, threadUuid: "t-1").threadUuid, "a new email has no conversation yet")
    }

    func testAQueuedAnswer() throws {
        let q = try decode(SmartInboxQueued.self, #"{"uuid":"o-1","send_after":"2026-12-11T14:25:22Z","undo_seconds":10,"thread_uuid":"t-9"}"#)
        XCTAssertEqual(q.undoSeconds, 10)
        XCTAssertEqual(q.threadUuid, "t-9")
        let now = Date(timeIntervalSince1970: 1_000)
        var state = SmartInboxComposeState(mode: .reply, threadUuid: "t-1")
        state.to = "a@b.test, c@d.test"
        let pending = SmartInboxPendingSend(q, state: state, now: now)
        XCTAssertEqual(pending.deadline, now.addingTimeInterval(10), "counted from when the server answered, on this clock")
        XCTAssertEqual(pending.label, "To a@b.test and 1 other")
        XCTAssertEqual(pending.threadUuid, "t-9")

        // The composer stamps when Send was pressed: the server's window started then, not when its answer came back.
        var asked = q
        asked.askedAt = now.addingTimeInterval(-3)
        XCTAssertEqual(SmartInboxPendingSend(asked, state: state, now: now).deadline, now.addingTimeInterval(7))
    }

    func testAskedAboutAForgottenFile() {
        var state = SmartInboxComposeState(mode: .reply, threadUuid: "t-1")
        state.text = "Hi Sam, the quote is attached. Thanks"
        XCTAssertTrue(SmartInboxCompose.forgotFile(state))
        state.text = "Please see the ENCLOSED price list."
        XCTAssertTrue(SmartInboxCompose.forgotFile(state), "any case")
        state.text = "I've sent the attachments you asked for."
        XCTAssertTrue(SmartInboxCompose.forgotFile(state))
        state.text = "We're unattached to any one supplier." // a word that only contains it
        XCTAssertFalse(SmartInboxCompose.forgotFile(state))
        state.text = "Thanks, see you Friday."
        XCTAssertFalse(SmartInboxCompose.forgotFile(state))
        state.text = "The quote is attached."
        state.files = [SmartInboxOutgoingFile(filename: "quote.pdf", contentType: "application/pdf", data: Data([1]))]
        XCTAssertFalse(SmartInboxCompose.forgotFile(state), "a file is attached")
        var forward = SmartInboxComposeState(mode: .forward, threadUuid: "t-1")
        forward.text = "See the attached invoice below."
        XCTAssertFalse(SmartInboxCompose.forgotFile(forward), "a forward carries the other email's files")
    }

    func testANameShowingAnotherAddress() {
        XCTAssertTrue(SmartInboxMessage.nameShowsOtherDomain("accounts@kestrel-timber.co.uk", "billing@kestreltimber-pay.com"))
        XCTAssertTrue(SmartInboxMessage.nameShowsOtherDomain("HMRC (refunds@hmrc.gov.uk)", "x@mailer.example.net"))
        XCTAssertFalse(SmartInboxMessage.nameShowsOtherDomain("sam@acme.co.uk", "sam@acme.co.uk"), "the same address")
        XCTAssertFalse(SmartInboxMessage.nameShowsOtherDomain("Sales (sales@acme.co.uk)", "noreply@mail.acme.co.uk"),
                       "a subdomain of the same business")
        XCTAssertFalse(SmartInboxMessage.nameShowsOtherDomain("Sam Jones", "sam@gmail.com"), "no address in the name")
        XCTAssertFalse(SmartInboxMessage.nameShowsOtherDomain(nil, "sam@gmail.com"))
        XCTAssertFalse(SmartInboxMessage.nameShowsOtherDomain("a@b.co.uk", nil))
    }

    func testReplyAllOnlyWhenItReachesSomeoneElse() throws {
        let info = try decode(SmartInboxReplyInfo.self, """
        {"from":{"uuid":"acc","email":"sales@ws.test"},"reply":{"to":["Priya <priya@customer.test>"],"cc":[]},
         "reply_all":{"to":["priya@customer.test"],"cc":["Ann <ann@customer.test>"]},"can_send":true}
        """)
        XCTAssertTrue(info.replyAllAddsPeople)
        let cant = try decode(SmartInboxReplyInfo.self, #"{"can_send":false,"why_not":"Connect the mailbox again in Workspace › Email."}"#)
        XCTAssertFalse(cant.canSend)
        XCTAssertEqual(cant.whyNot, "Connect the mailbox again in Workspace › Email.")
        XCTAssertFalse(cant.replyAllAddsPeople)
    }

    // MARK: The composer's rules

    func testAddressesSplitAndCheck() {
        XCTAssertEqual(SmartInboxCompose.split("a@x.com, b@y.com; c@z.com\nd@w.com"), ["a@x.com", "b@y.com", "c@z.com", "d@w.com"])
        XCTAssertEqual(SmartInboxCompose.split("a@x.com b@y.com"), ["a@x.com", "b@y.com"], "pasted with spaces")
        XCTAssertEqual(SmartInboxCompose.split("Jane Smith <jane@acme.co.uk>"), ["Jane Smith <jane@acme.co.uk>"])
        XCTAssertEqual(SmartInboxCompose.address("Jane Smith <jane@acme.co.uk>"), "jane@acme.co.uk")
        for good in ["jane@acme.co.uk", "Jane <jane@acme.co.uk>", "a.b+c@x.io"] { XCTAssertTrue(SmartInboxCompose.valid(good), good) }
        for bad in ["jane", "jane@", "@acme.com", "jane@acme", "jane@acme.c", "ja ne@acme.com", "a@b@c.com", "jane@acme..com"] {
            XCTAssertFalse(SmartInboxCompose.valid(bad), bad)
        }
    }

    func testWhatMustBeFixedBeforeItGoes() {
        var d = SmartInboxComposeState(mode: .reply, threadUuid: "t")
        XCTAssertEqual(SmartInboxCompose.check(d, canSend: false, whyNot: "Sign in to the mailbox again.", needsMailbox: false)?.text,
                       "Sign in to the mailbox again.")
        XCTAssertEqual(SmartInboxCompose.check(d, canSend: true, whyNot: nil, needsMailbox: false)?.field, .to)
        d.to = "priya@customer.test, nope"
        let bad = SmartInboxCompose.check(d, canSend: true, whyNot: nil, needsMailbox: false)
        XCTAssertEqual(bad?.field, .to)
        XCTAssertTrue(bad?.text.contains("“nope”") ?? false)
        d.to = "priya@customer.test"
        d.bcc = "x@"
        XCTAssertEqual(SmartInboxCompose.check(d, canSend: true, whyNot: nil, needsMailbox: false)?.field, .bcc)
        d.bcc = ""
        XCTAssertEqual(SmartInboxCompose.check(d, canSend: true, whyNot: nil, needsMailbox: false)?.field, .text, "a reply needs words")
        d.text = "Thanks!"
        XCTAssertNil(SmartInboxCompose.check(d, canSend: true, whyNot: nil, needsMailbox: false))

        var forward = SmartInboxComposeState(mode: .forward, threadUuid: "t")
        forward.to = "accounts@acme.test"
        XCTAssertNil(SmartInboxCompose.check(forward, canSend: true, whyNot: nil, needsMailbox: false), "a forward may have no note")

        var new = SmartInboxComposeState(mode: .new)
        new.to = "a@b.test"
        new.text = "Hello"
        XCTAssertEqual(SmartInboxCompose.check(new, canSend: true, whyNot: nil, needsMailbox: true)?.field, .from)
        XCTAssertEqual(SmartInboxCompose.check(new, canSend: true, whyNot: nil, needsMailbox: false)?.field, .subject)

        d.to = (1...51).map { "p\($0)@x.test" }.joined(separator: ", ")
        XCTAssertEqual(SmartInboxCompose.check(d, canSend: true, whyNot: nil, needsMailbox: false)?.text,
                       "An email can go to 50 people at most.")
        d.to = "a@b.test"
        d.text = String(repeating: "x", count: SmartInboxCompose.maxText + 1)
        XCTAssertEqual(SmartInboxCompose.check(d, canSend: true, whyNot: nil, needsMailbox: false)?.field, .text)
        d.text = "ok"
        d.files = [SmartInboxOutgoingFile(filename: "big.bin", contentType: "application/octet-stream",
                                          data: Data(count: SmartInboxCompose.maxFilesBytes + 1))]
        XCTAssertEqual(SmartInboxCompose.check(d, canSend: true, whyNot: nil, needsMailbox: false)?.field, .files)
    }

    func testPrefillFollowsTheServer() throws {
        let d = try detail("inbox_p2_thread_snoozed")
        let reply = SmartInboxCompose.prefill(d, mode: .reply)
        XCTAssertEqual(reply.toList, ["orders@acme-supplies.test"])
        XCTAssertEqual(reply.subject, "Re: Your delivery")
        XCTAssertEqual(reply.messageUuid, d.answeredMessage?.uuid)
        XCTAssertTrue(reply.forward.isEmpty)
        let forward = SmartInboxCompose.prefill(d, mode: .forward)
        XCTAssertTrue(forward.toList.isEmpty, "a forward starts with nobody")
        XCTAssertEqual(forward.subject, "Fwd: Your delivery")
        XCTAssertEqual(forward.forward, [0, 1], "their files go too unless unticked")
    }

    func testDraftUse() {
        var s = SmartInboxComposeState(mode: .reply)
        XCTAssertNil(s.draftUse, "no draft used: nothing said")
        s.draftText = "Yes, Tuesday."
        s.text = "Yes, Tuesday.\n"
        XCTAssertEqual(s.draftUse, "unchanged")
        s.text = "Yes, Tuesday at 10."
        XCTAssertEqual(s.draftUse, "edited")
    }

    func testHasContentGuardsClosing() {
        var reply = SmartInboxCompose.prefill(try! detail("inbox_p2_thread_snoozed"), mode: .reply)
        XCTAssertFalse(reply.hasContent, "only the server's recipients and subject: nothing to lose")
        reply.text = "Hi"
        XCTAssertTrue(reply.hasContent)
        var new = SmartInboxComposeState(mode: .new)
        XCTAssertFalse(new.hasContent)
        new.subject = "Quote"
        XCTAssertTrue(new.hasContent)
    }

    // MARK: What goes to the server

    func testTheSendBody() throws {
        var s = SmartInboxComposeState(mode: .forward, threadUuid: "t", messageUuid: "m-1")
        s.to = "accounts@acme.test"
        s.subject = "  Fwd: Invoice  "
        s.text = "For you"
        s.forward = [1, 0]
        s.files = [SmartInboxOutgoingFile(filename: "note.txt", contentType: "text/plain", data: Data("hi".utf8))]
        let json = try encoded(s.sendBody())
        XCTAssertEqual(json["mode"] as? String, "forward")
        XCTAssertEqual(json["message_uuid"] as? String, "m-1")
        XCTAssertEqual(json["to"] as? [String], ["accounts@acme.test"])
        XCTAssertEqual(json["cc"] as? [String], [])
        XCTAssertEqual(json["subject"] as? String, "Fwd: Invoice")
        XCTAssertEqual(json["forward_attachments"] as? [Int], [0, 1])
        XCTAssertNil(json["draft"], "no draft used")
        let file = try XCTUnwrap((json["attachments"] as? [[String: Any]])?.first)
        XCTAssertEqual(file["filename"] as? String, "note.txt")
        XCTAssertEqual(file["content_type"] as? String, "text/plain")
        XCTAssertEqual(file["content_b64"] as? String, "aGk=")
        XCTAssertNil(file["size"], "the server counts the bytes itself")

        var r = SmartInboxComposeState(mode: .reply, threadUuid: "t")
        r.to = "a@b.test"
        r.text = "ok"
        r.draftText = "ok"
        let rj = try encoded(r.sendBody())
        XCTAssertEqual(rj["draft"] as? String, "unchanged")
        XCTAssertNil(rj["forward_attachments"], "only forwards carry the original's files")
        XCTAssertNil(rj["attachments"], "no empty file list")
        XCTAssertNil(rj["subject"], "an empty subject is left to the server")
    }

    func testTheComposeBody() throws {
        var s = SmartInboxComposeState(mode: .new, accountUuid: "acc-1")
        s.to = "a@b.test"
        s.cc = "c@d.test"
        s.subject = " Quote "
        s.text = "Hello"
        let json = try encoded(s.composeBody())
        XCTAssertEqual(json["account_uuid"] as? String, "acc-1")
        XCTAssertEqual(json["cc"] as? [String], ["c@d.test"])
        XCTAssertEqual(json["subject"] as? String, "Quote")
        XCTAssertNil(json["attachments"])
    }

    func testAssignSnoozeAndDraftBodies() throws {
        let nobody = String(decoding: try JSONEncoder.opsAPI().encode(SmartInboxAssignBody(userUuid: nil)), as: UTF8.self)
        XCTAssertEqual(nobody, #"{"user_uuid":null}"#, "nobody: the null is on the wire")
        XCTAssertEqual(try encoded(SmartInboxAssignBody(userUuid: "ann")) as NSDictionary, ["user_uuid": "ann"])
        XCTAssertEqual(try encoded(SmartInboxSnoozeBody(preset: "tomorrow")) as NSDictionary, ["preset": "tomorrow"])
        let until = SmartInboxAPI.iso(Date(timeIntervalSince1970: 1_765_530_000))
        XCTAssertEqual(until, "2025-12-12T09:00:00Z")
        XCTAssertEqual(try encoded(SmartInboxSnoozeBody(until: until)) as NSDictionary, ["until": until])
        XCTAssertEqual(try encoded(SmartInboxDraftRequestBody(instructions: nil)) as NSDictionary, [:])
        XCTAssertEqual(try encoded(SmartInboxDraftRequestBody(instructions: "Offer free delivery")) as NSDictionary,
                       ["instructions": "Offer free delivery"])
    }

    func testSettingsCarryTheReplyingChoices() throws {
        let s = try decode(SmartInboxSettings.self, """
        {"mode":"pilot","undo_seconds":5,"reply_targets":{"enquiry_minutes":60,"other_minutes":240},
         "drafts_enabled":false,"business_facts":"Open 9 to 5"}
        """)
        XCTAssertEqual(s.undoSeconds, 5)
        XCTAssertEqual(s.replyEnquiryMinutes, 60)
        XCTAssertEqual(s.replyOtherMinutes, 240)
        XCTAssertFalse(s.draftsEnabled)
        XCTAssertEqual(s.businessFacts, "Open 9 to 5")
        let defaults = try decode(SmartInboxSettings.self, #"{"mode":"pilot"}"#)
        XCTAssertEqual(defaults.undoSeconds, 10)
        XCTAssertEqual(defaults.replyEnquiryMinutes, 120)
        XCTAssertEqual(defaults.replyOtherMinutes, 0)
        XCTAssertTrue(defaults.draftsEnabled)
        let json = try encoded(s)
        XCTAssertEqual(json["undo_seconds"] as? Int, 5)
        XCTAssertEqual(json["reply_targets"] as? NSDictionary, ["enquiry_minutes": 60, "other_minutes": 240])
        XCTAssertEqual(json["drafts_enabled"] as? Bool, false)
        XCTAssertEqual(json["business_facts"] as? String, "Open 9 to 5")
    }

    func testReplyTimeChoices() {
        XCTAssertEqual(SmartInboxSettingsView.targetLabel(0), "1 working day")
        XCTAssertEqual(SmartInboxSettingsView.targetLabel(30), "30 minutes")
        XCTAssertEqual(SmartInboxSettingsView.targetLabel(60), "1 working hour")
        XCTAssertEqual(SmartInboxSettingsView.targetLabel(120), "2 working hours")
        XCTAssertEqual(SmartInboxSettingsView.targetLabel(90), "90 working minutes")
        XCTAssertEqual(SmartInboxSettingsView.targetChoices(including: 120, from: [30, 60, 120, 0]), [30, 60, 120, 0])
        XCTAssertEqual(SmartInboxSettingsView.targetChoices(including: 90, from: [30, 60, 120, 0]), [30, 60, 90, 120, 0])
    }

    // MARK: Words on screen

    func testWhoseTurnInWords() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-11T10:00:00Z"))
        var t = try XCTUnwrap(try Fixture.decode(Envelope.Standard<LossyArray<SmartInboxThread>>.self, from: "inbox_p2_threads_waiting")
            .data.elements.first)
        t.overdue = false
        t.replyDueAt = now.addingTimeInterval(4 * 3600)
        XCTAssertEqual(t.stateLine(now: now, calendar: cal)?.tone, .warning)
        XCTAssertTrue(t.stateLine(now: now, calendar: cal)?.text.hasPrefix("Waiting on you · reply by ") ?? false)
        XCTAssertEqual(SmartInboxThread.when(now.addingTimeInterval(86_400), now: now, calendar: cal).hasPrefix("tomorrow "), true)
        t.replyDueAt = now.addingTimeInterval(-60)
        XCTAssertEqual(t.stateLine(now: now, calendar: cal)?.tone, .danger, "past the deadline is overdue even before the server says")
        XCTAssertEqual(t.stateChip(now: now, calendar: cal)?.text, "Overdue")
        t.state = "open"
        XCTAssertNil(t.stateLine(now: now, calendar: cal))
    }

    func testSendErrorsInPlainWords() {
        func server(_ status: Int, _ message: String) -> ServerError {
            ServerError.parse(status: status, data: Data(#"{"error":"\#(message)"}"#.utf8))
        }
        let limit = APIError.from(status: 429, data: Data(#"{"error":"You've sent 60 emails in the last hour."}"#.utf8), headers: [:])
        XCTAssertEqual(SmartInboxComposer.sendErrorText(limit), "You've sent 60 emails in the last hour.",
                       "the server's own words, not a generic 'too many attempts'")
        XCTAssertEqual(SmartInboxComposer.sendErrorText(.validation(server(409, "Sign in to this mailbox again."))),
                       "Sign in to this mailbox again.")
        XCTAssertEqual(SmartInboxComposer.sendErrorText(.validation(server(422, "An email can carry 10 files at most."))),
                       "An email can carry 10 files at most.")
        XCTAssertEqual(SmartInboxComposer.sendErrorText(.forbidden(server(403, "The assistant can't send email."))),
                       "The assistant can't send email.")
        XCTAssertEqual(SmartInboxComposer.sendErrorText(.forbidden(server(403, "Permission denied"))), APIError.roleRefusal)
        let offline = SmartInboxComposer.sendErrorText(.offline(URLError(.notConnectedToInternet)))
        XCTAssertTrue(offline.hasSuffix("Your email is still here: send it again."))
        for text in [SmartInboxComposer.sendErrorText(limit), offline] {
            XCTAssertNil(text.range(of: #"\b[45]\d\d\b"#, options: .regularExpression), "no status codes: \(text)")
        }
    }

    func testFileNamesFromTheServerAndOnDisk() {
        XCTAssertEqual(SmartInboxAPI.fileName(fromDisposition: #"attachment; filename="delivery-note.pdf""#), "delivery-note.pdf")
        XCTAssertEqual(SmartInboxAPI.fileName(fromDisposition: "attachment; filename*=UTF-8''quote%20v2.pdf; filename=\"x.pdf\""),
                       "quote v2.pdf")
        XCTAssertNil(SmartInboxAPI.fileName(fromDisposition: "attachment"))
        XCTAssertEqual(SmartInboxFiles.safe("../../etc/passwd"), "-..-etc-passwd")
        XCTAssertEqual(SmartInboxFiles.safe("a/b:c.pdf"), "a-b-c.pdf")
        XCTAssertEqual(SmartInboxFiles.safe("..."), "file")
        XCTAssertEqual(SmartInboxCompose.size(500), "500 B")
        XCTAssertEqual(SmartInboxCompose.size(2048), "2 KB")
        XCTAssertEqual(SmartInboxCompose.size(1_572_864), "1.5 MB")
    }

    func testTheNewFoldersAndTheirServerNames() {
        XCTAssertEqual(SmartInboxFolder.allCases.map(\.rawValue),
                       ["needs_you", "waiting", "mine", "enquiry", "customer", "supplier", "bill", "other", "spam", "snoozed", "done"])
        XCTAssertEqual(SmartInboxFolder.waiting.label, "Waiting on you")
        for folder in SmartInboxFolder.allCases { XCTAssertFalse(folder.empty.isEmpty, folder.rawValue) }
    }

    func testAskingForADraftIsAnAIRequestAndSendingIsNot() {
        XCTAssertTrue(AIConsent.isAIRequest(.post("/api/v2/inbox/threads/t-1/draft", json: EmptyBody())))
        XCTAssertFalse(AIConsent.isAIRequest(.post("/api/v2/inbox/threads/t-1/send", json: EmptyBody())))
        XCTAssertFalse(AIConsent.isAIRequest(.post("/api/v2/inbox/compose", json: EmptyBody())))
    }

    func testCheckingForRepliesNamesTheRightMailApp() throws {
        let summary = try Fixture.decode(Envelope.Standard<SmartInboxSummary>.self, from: "inbox_p2_summary").data
        let google = summary.mailboxes.filter { $0.provider == "google" }
        XCTAssertEqual(SmartInboxHomeView.sentFrom(google), "Gmail")
    }
}
