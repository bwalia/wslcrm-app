import SwiftUI
import XCTest
@testable import WSLCRM

/// Smart Inbox (bwalia/opsapi#1159). The fixtures are the server's own answers, saved from `lapis/spec/inbox-e2e`
/// (synthetic mail): the list, a complaint CoPilot left for a person, a lead, a lookalike bill, an undone lead, the
/// summary, settings and learned rules.
final class SmartInboxTests: XCTestCase {
    // MARK: Decoding the server

    func testTheListDecodesEveryConversation() throws {
        let page = try Fixture.decode(Envelope.Standard<LossyArray<SmartInboxThread>>.self, from: "inbox_threads")
        let threads = page.data.elements
        XCTAssertEqual(threads.count, 12)
        let first = try XCTUnwrap(threads.first)
        XCTAssertEqual(first.uuid, "00000000-0000-4000-8000-000000000033")
        XCTAssertEqual(first.senderName, "Max")
        XCTAssertTrue(first.flags.budgetOut, "out of AI budget: not sorted, waits for a person")
        XCTAssertNil(first.route)
        XCTAssertTrue(first.unread)
        XCTAssertNotNil(first.lastInAt, "times are ISO 8601")
        XCTAssertEqual(first.mailbox?.email, "sales@ws.test")
    }

    func testAComplaintSaysWhyAPersonDecides() throws {
        let detail = try Fixture.decode(Envelope.Standard<SmartInboxThreadDetail>.self, from: "inbox_thread_complaint").data
        XCTAssertEqual(detail.thread.route, .enquiry)
        XCTAssertEqual(detail.thread.mode, "pilot")
        XCTAssertEqual(detail.thread.modeReasons.first?.key, "complaint")
        XCTAssertEqual(detail.thread.modeReasons.first?.message, "Sensitive (complaint): a person decides.")
        XCTAssertEqual(detail.thread.flags.warnings, [.complaint])
        XCTAssertEqual(detail.messages.count, 1)
        XCTAssertNotNil(detail.messages.first?.receivedAt)
        // lua-cjson sends {} for an empty list or object: still decodes.
        XCTAssertEqual(detail.thread.details?.wants?.products ?? [], [])
        XCTAssertTrue(detail.thread.details?.contact?.isEmpty ?? true)
    }

    func testALeadThreadLinksTheLeadAndKeepsTheEmailsInOrder() throws {
        let detail = try Fixture.decode(Envelope.Standard<SmartInboxThreadDetail>.self, from: "inbox_thread_lead").data
        XCTAssertEqual(detail.thread.lead?.uuid, "00000000-0000-4000-8000-000000000021")
        XCTAssertEqual(detail.thread.nextStep?.text, "Send a quote")
        XCTAssertEqual(detail.thread.nextStep?.why, "could you quote 50 double-wall boxes by Friday")
        XCTAssertEqual(detail.messages.map(\.bodyText), ["Hi, could you quote 50 double-wall boxes by Friday? Call me on "
            + "07700 900123. Sarah, NewCo", "Also 20 small ones please."])
        XCTAssertTrue(detail.links.contains { $0.type == "lead" })
        XCTAssertFalse(detail.leadMadeByCoPilot, "a person made this lead")
    }

    func testALookalikeSenderIsNamed() throws {
        let detail = try Fixture.decode(Envelope.Standard<SmartInboxThreadDetail>.self, from: "inbox_thread_lookalike").data
        XCTAssertEqual(detail.thread.flags.lookalike, "acme-suppl1es.test (looks like acme-supplies.test)")
        XCTAssertEqual(detail.thread.nextStep?.action, "record_bill")
    }

    func testAnUndoneCoPilotLeadCanNotBeUndoneAgain() throws {
        let detail = try Fixture.decode(Envelope.Standard<SmartInboxThreadDetail>.self, from: "inbox_thread_undone").data
        XCTAssertEqual(detail.decisions.map(\.outcome), ["reverse", "auto"], "newest first")
        XCTAssertFalse(detail.leadMadeByCoPilot)
    }

    func testCoPilotsOwnLeadCanBeUndone() throws {
        var detail = try Fixture.decode(Envelope.Standard<SmartInboxThreadDetail>.self, from: "inbox_thread_undone").data
        detail.decisions.removeFirst()
        detail.thread.lead = SmartInboxLeadRef(uuid: "lead-1", name: "Lee", status: "new")
        XCTAssertTrue(detail.leadMadeByCoPilot)
        detail.thread.lead = nil
        XCTAssertFalse(detail.leadMadeByCoPilot, "no lead, nothing to undo")
    }

    func testTheSummaryHasCountsScorecardAndMailboxes() throws {
        let summary = try Fixture.decode(Envelope.Standard<SmartInboxSummary>.self, from: "inbox_summary").data
        XCTAssertEqual(summary.counts.needsYou, 6)
        XCTAssertEqual(summary.counts.enquiry, 6)
        XCTAssertEqual(summary.counts.unread, 11)
        XCTAssertTrue(summary.counts.anyMail)
        XCTAssertEqual(SmartInboxFolder.needsYou.count(in: summary.counts), 6)
        XCTAssertNotNil(summary.scorecard)
        let box = try XCTUnwrap(summary.mailboxes.first)
        XCTAssertEqual(box.provider, "google")
        XCTAssertTrue(box.capture)
        XCTAssertTrue(summary.capturing)
        XCTAssertEqual(box.importState?.status, "done")
        XCTAssertEqual(box.importState?.count, 1)
        XCTAssertFalse(box.importState?.isBusy ?? true)
    }

    func testSettingsAndModels() throws {
        let bundle = try Fixture.decode(Envelope.Standard<SmartInboxSettingsBundle>.self, from: "inbox_settings").data
        XCTAssertEqual(bundle.settings.mode, "copilot")
        XCTAssertNil(bundle.settings.aiProviderUuid)
        XCTAssertEqual(bundle.settings.aiDailyMax, 300)
        XCTAssertEqual(bundle.settings.retentionDays, 90)
        XCTAssertEqual(bundle.models.map(\.uuid), ["p-fast"])
        XCTAssertEqual(bundle.models.first?.isLocal, false)
        XCTAssertEqual(bundle.modes, ["pilot", "copilot"])
    }

    func testLearnedRulesSayWhoTheyCover() throws {
        let rules = try Fixture.decode(Envelope.Standard<LossyArray<SmartInboxMemoryRule>>.self, from: "inbox_memory").data.elements
        XCTAssertEqual(rules.count, 2)
        XCTAssertEqual(rules.first?.who, "Everyone at newco.test")
        XCTAssertEqual(rules.last?.route, .supplier)
        XCTAssertEqual(rules.last?.hits, 2)
    }

    // MARK: What the app sends

    func testFilingSendsTheRouteAndWhatToRemember() throws {
        let body = try json(SmartInboxRouteBody(route: "supplier", remember: SmartInboxRemember.domain.rawValue))
        XCTAssertEqual(body["route"] as? String, "supplier")
        XCTAssertEqual(body["remember"] as? String, "domain")
        let plain = try json(SmartInboxRouteBody(route: "other", remember: nil))
        XCTAssertNil(plain["remember"], "nothing to remember: the key is left out")
    }

    func testSettingsSendAutomaticModelAsNullAndKeepTheModeAllowed() throws {
        var settings = try Fixture.decode(Envelope.Standard<SmartInboxSettingsBundle>.self, from: "inbox_settings").data.settings
        settings.allowedModes = ["pilot"]
        let body = try json(SmartInboxSettingsBody(settings: settings))
        let sent = try XCTUnwrap(body["settings"] as? [String: Any])
        XCTAssertTrue(sent["ai_provider_uuid"] is NSNull, "Automatic is sent as null, so the server forgets the model")
        XCTAssertEqual(sent["mode"] as? String, "copilot")
        XCTAssertEqual(Set(sent["allowed_modes"] as? [String] ?? []), ["pilot", "copilot"],
                       "the chosen mode is always allowed, or the server would clamp it")
        XCTAssertEqual(sent["ai_daily_max"] as? Int, 300)
    }

    func testImportSendsTheDays() throws {
        XCTAssertEqual(try json(SmartInboxImportBody(days: 30))["days"] as? Int, 30)
    }

    func testTheSettingsFormChecksItsNumbers() {
        var s = SmartInboxSettings()
        XCTAssertNil(SmartInboxSettingsView.parse(budget: "0,50", dailyMax: "120", retention: "30",
                                                  blocked: "Spam@x.test; news@y.test\nads@z.test", into: &s))
        XCTAssertEqual(s.aiDailyCostUsd, 0.5)
        XCTAssertEqual(s.aiDailyMax, 120)
        XCTAssertEqual(s.retentionDays, 30)
        XCTAssertEqual(s.blockSenders, ["spam@x.test", "news@y.test", "ads@z.test"])
        XCTAssertNotNil(SmartInboxSettingsView.parse(budget: "-1", dailyMax: "1", retention: "30", blocked: "", into: &s))
        XCTAssertNotNil(SmartInboxSettingsView.parse(budget: "1", dailyMax: "1.5", retention: "30", blocked: "", into: &s))
        XCTAssertNotNil(SmartInboxSettingsView.parse(budget: "1", dailyMax: "1", retention: "6", blocked: "", into: &s))
        XCTAssertNotNil(SmartInboxSettingsView.parse(budget: "1", dailyMax: "1", retention: "3651", blocked: "", into: &s))
    }

    func testOnlyACompanyDomainCanBeRemembered() {
        XCTAssertEqual(SmartInboxDomains.business("Sarah <sarah@NewCo.co.uk>"), "newco.co.uk")
        XCTAssertNil(SmartInboxDomains.business("someone@gmail.com"))
        XCTAssertNil(SmartInboxDomains.business("someone@yahoo.fr"))
        XCTAssertNil(SmartInboxDomains.business("not an address"))
    }

    // MARK: Opening it

    func testTheMenuKeyOpensTheNativeScreen() {
        XCTAssertEqual(ModuleCatalog.screenKeys["inbox"], SmartInboxAPI.screen)
        XCTAssertTrue(NativeModules.serverKeys.contains("inbox"))
        XCTAssertFalse(NativeModules.notYetNative.contains("inbox"))
    }

    func testAConversationScreenIdRoundTrips() {
        let id = SmartInboxAPI.threadScreen("t-1")
        XCTAssertEqual(SmartInboxAPI.thread(inScreen: id), "t-1")
        XCTAssertNil(SmartInboxAPI.thread(inScreen: SmartInboxAPI.screen))
        XCTAssertNil(SmartInboxAPI.thread(inScreen: "\(SmartInboxAPI.screen)?t="))
    }

    func testANewEnquiryPushOpensItsConversation() {
        let link = AppDeepLink(userInfo: ["namespace_id": "ns-1", "route": "inbox", "uuid": "t-9", "event": "new_enquiry"])
        XCTAssertEqual(link?.target, .inbox("t-9"))
        XCTAssertEqual(link?.namespaceId, "ns-1")
        XCTAssertEqual(AppDeepLink(url: URL(string: "wslcrm://inbox/t-9?namespace_id=ns-1")!)?.target, .inbox("t-9"))
    }

    func testOnlyPlainIdsOpen() {
        // Ids go into API paths: a crafted link must not reach another endpoint.
        XCTAssertNil(AppDeepLink(url: URL(string: "wslcrm://inbox/a%2F..%2Fsettings")!))
        XCTAssertNil(AppDeepLink(userInfo: ["route": "inbox", "uuid": "../settings"]))
        XCTAssertNil(AppDeepLink(userInfo: ["route": "lead", "uuid": "l 1"]))
        XCTAssertNil(AppDeepLink(userInfo: ["type": "chat_message", "channel_uuid": "c/1"]))
        XCTAssertNil(AppDeepLink.target(route: "order", uuid: String(repeating: "a", count: 65)))
        XCTAssertEqual(AppDeepLink.target(route: "inbox", uuid: "6f1c2a9e-0b7d-4c3e-9a51-2f8e7d6c5b4a"),
                       .inbox("6f1c2a9e-0b7d-4c3e-9a51-2f8e7d6c5b4a"))
    }

    func testAnUnconfirmedSenderIsFlagged() throws {
        let flags = try JSONDecoder().decode(SmartInboxFlags.self,
                                             from: Data(#"{"unverified_sender":"accounts@acme-supplies.test","relayed":true}"#.utf8))
        XCTAssertEqual(flags.unverifiedSender, "accounts@acme-supplies.test")
        XCTAssertTrue(flags.on.contains("relayed"))
        XCTAssertNil(try JSONDecoder().decode(SmartInboxFlags.self, from: Data(#"{"unverified_sender":" "}"#.utf8)).unverifiedSender)
    }

    func testAStoppedMailboxAlertDoesNotOpenAConversation() {
        // Its uuid is the mailbox's, not a conversation's.
        let link = AppDeepLink(userInfo: ["route": "inbox", "uuid": "mailbox-1", "event": "inbox_stopped"])
        XCTAssertEqual(link?.target, .mailStopped)
        XCTAssertEqual(AppDeepLink.target(route: "inbox", uuid: "mailbox-1", event: "inbox_stopped"), .mailStopped)
    }

    @MainActor
    func testWhoCanOpenAnInboxLink() {
        let reader = PermissionSet(isAdmin: false, isOwner: false, grants: ["inbox": ["read"]], menuKeys: ["inbox"])
        var path = NavigationPath()
        XCTAssertTrue(RecordLinks.handles(.inbox("t-1")))
        XCTAssertTrue(RecordLinks.append(.inbox("t-1"), to: &path, permissions: reader))
        XCTAssertEqual(path.count, 1)

        let salesRep = PermissionSet(isAdmin: false, isOwner: false, grants: ["crm_leads": ["read"]], menuKeys: [])
        var none = NavigationPath()
        XCTAssertFalse(RecordLinks.append(.inbox("t-1"), to: &none, permissions: salesRep))
        XCTAssertEqual(RecordLinks.blockedMessage(.inbox("t-1")),
                       "Your role doesn't include the Inbox. Ask your manager if you need it.")
    }

    @MainActor
    func testAStoppedMailboxOpensEmailSettingsForWhoeverCanFixIt() {
        let admin = PermissionSet(isAdmin: false, isOwner: false, grants: ["namespace": ["update"], "inbox": ["read"]],
                                  menuKeys: [])
        var path = NavigationPath()
        XCTAssertTrue(RecordLinks.append(.mailStopped, to: &path, permissions: admin))
        XCTAssertEqual(path.count, 1)

        let reader = PermissionSet(isAdmin: false, isOwner: false, grants: ["inbox": ["read"]], menuKeys: [])
        var inbox = NavigationPath()
        XCTAssertTrue(RecordLinks.append(.mailStopped, to: &inbox, permissions: reader), "the Inbox shows the notice")

        let nobody = PermissionSet(isAdmin: false, isOwner: false, grants: [:], menuKeys: [])
        var none = NavigationPath()
        XCTAssertFalse(RecordLinks.append(.mailStopped, to: &none, permissions: nobody))
        XCTAssertTrue(RecordLinks.blockedMessage(.mailStopped).contains("Workspace › Email"))
    }

    // MARK: Connecting Google Workspace

    func testGoogleConnectAsksToKeepMailForANewMailboxOnly() {
        let new = MailRouting.googleConnectQuery(account: nil, importDays: 30)
        XCTAssertEqual(new["return_url"] ?? nil, "wslcrm://mail-connected")
        XCTAssertEqual(new["capture"] ?? nil, "1")
        XCTAssertEqual(new["import_days"] ?? nil, "30")
        XCTAssertEqual(new["name"] ?? nil, "Google Workspace")
        XCTAssertNil(MailRouting.googleConnectQuery(account: nil, importDays: nil)["import_days"] ?? nil)

        let again = MailRouting.googleConnectQuery(account: "acct-1", importDays: nil)
        XCTAssertEqual(again["account"] ?? nil, "acct-1")
        XCTAssertNil(again["capture"] ?? nil, "signing in again keeps the account's Inbox settings")
    }

    func testGoogleSendsThePersonBackWithTheOutcome() {
        // The server connects nothing until the app finishes the sign-in as the person who started it.
        XCTAssertEqual(MailRouting.googleOutcome(URL(string: "wslcrm://mail-connected?google=finish&code=c%2F1&state=s.2")!),
                       .finish(code: "c/1", state: "s.2"))
        XCTAssertEqual(MailRouting.googleOutcome(URL(string: "wslcrm://mail-connected?google=finish&code=c1")!),
                       .failed("Google didn’t finish the sign-in, so nothing was connected. Try again."), "no state")
        XCTAssertEqual(MailRouting.googleOutcome(URL(string: "wslcrm://mail-connected?google=connected&account=a1")!),
                       .connected, "a server from before the finish step")
        XCTAssertEqual(MailRouting.googleOutcome(URL(string: "wslcrm://mail-connected?google=error&reason=denied")!),
                       .failed("Access wasn’t allowed, so nothing was connected."))
        // Text in the link is never shown: anyone can send someone a wslcrm:// link.
        XCTAssertEqual(MailRouting.googleOutcome(URL(string: "wslcrm://mail-connected?google=error&reason=Call%20us%20now")!),
                       .failed("Google didn’t finish the sign-in, so nothing was connected. Try again."))
        XCTAssertEqual(MailRouting.googleOutcome(URL(string: "wslcrm://mail-connected?microsoft=finish&code=c&state=s")!),
                       .failed("Google didn’t finish the sign-in, so nothing was connected. Try again."), "another provider's")
    }

    func testFinishingASignInPostsTheCodeAndState() {
        XCTAssertEqual(MailRouting.finishPath("google"), "/api/v2/namespace/mail-accounts/google/finish")
        XCTAssertEqual(MailRouting.finishPath("microsoft"), "/api/v2/namespace/mail-accounts/microsoft/finish")
        XCTAssertEqual(MailRouting.finishBody(code: "c1", state: "s1"), .object(["code": .string("c1"), "state": .string("s1")]))
    }

    func testAGoogleAccountIsNeverOfferedMicrosoftsSignIn() {
        let google = record(["provider": .string("google"), "needs_reconnect": .bool(true)])
        XCTAssertNil(MailRouting.microsoftAction(google))
        XCTAssertTrue(MailRouting.googleNeedsSignIn(google))
        let smtp = record(["provider": .string("smtp"), "needs_reconnect": .bool(true)])
        XCTAssertFalse(MailRouting.googleNeedsSignIn(smtp))
    }

    func testImportProgressShowsWhileOlderMailComesIn() {
        let running = record(["inbox_capture": .bool(true),
                              "import_state": .object(["status": .string("running"), "days": .number(30), "count": .number(12)])])
        XCTAssertEqual(MailRouting.importProgress(running), "Bringing in the last 30 days of email for the Inbox: 12 so far…")
        let done = record(["inbox_capture": .bool(true), "import_state": .object(["status": .string("done")])])
        XCTAssertNil(MailRouting.importProgress(done))
    }

    // MARK: Helpers

    private func json<T: Encodable>(_ value: T) throws -> [String: Any] {
        let data = try JSONEncoder.opsAPI().encode(value)
        return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    }

    private func record(_ fields: [String: JSONValue]) -> Record {
        WorkspaceAPI.object(.object(fields))
    }
}
