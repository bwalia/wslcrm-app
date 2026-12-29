import XCTest
@testable import WSLCRM

/// Leads: every lead on one screen. The fixtures are responses from a throwaway OpsAPI on the leads-one-screen
/// branch (made-up people): the Today list, a lead's conversation at each point (new, prices from a supplier, a reply
/// waiting to go, won), a reply and its Undo, a price checked and sent, a supplier's prices used, one email to several
/// suppliers, and a Smart Inbox conversation that has a lead.
final class LeadsOneScreenTests: XCTestCase {

    // MARK: Decoding

    func testTodayListsEachLeadWithItsOneNextStep() throws {
        let today = try Fixture.decode(Envelope.Standard<LeadToday>.self, from: "lead_today").data
        XCTAssertEqual(today.todo.count, 1)
        XCTAssertTrue(today.waiting.isEmpty)
        XCTAssertTrue(today.won.isEmpty)
        XCTAssertEqual(today.counts.todo, 1)
        XCTAssertEqual(today.count(.todo), 1)
        XCTAssertEqual(today.counts.closed, 0)
        XCTAssertEqual(today.currency, "GBP")
        XCTAssertFalse(today.more)

        let row = try XCTUnwrap(today.rows(.todo).first)
        XCTAssertEqual(row.name, "Jane Doe")
        XCTAssertEqual(row.companyName, "Acme Robotics")
        XCTAssertEqual(row.stageLabel, "New")
        XCTAssertEqual(row.sourceLabel, "Website")
        XCTAssertEqual(row.ownerName, "Sam Seller")
        XCTAssertNil(row.estimatedValue, "null value stays unknown")
        XCTAssertNotNil(row.since)
        let now = try XCTUnwrap(row.now)
        XCTAssertEqual(now.key, "answer")
        XCTAssertEqual(now.group, "todo")
        XCTAssertEqual(now.title, "Answer Jane")
        XCTAssertEqual(now.button, "Answer Jane")
        XCTAssertEqual(now.tab, .reply)
        XCTAssertFalse(now.late)
        XCTAssertEqual(now.quote, "Can you price two NVIDIA DGX Spark and a rack kit? We need them by March.")
    }

    func testTodayWaitingHasNoButtonAndAWonLeadOpensItsOrder() throws {
        let today = try Fixture.decode(Envelope.Standard<LeadToday>.self, from: "lead_today_won").data
        XCTAssertEqual(today.counts.waiting, 1)
        XCTAssertEqual(today.counts.won, 1)

        let waiting = try XCTUnwrap(today.waiting.first)
        XCTAssertEqual(waiting.name, "Bob Chairs")
        XCTAssertNil(waiting.companyName)
        XCTAssertNil(waiting.now?.button, "nothing to press while waiting for the customer")
        XCTAssertNil(waiting.now?.tab)
        XCTAssertEqual(waiting.now?.title, "Waiting for Bob")

        let won = try XCTUnwrap(today.won.first)
        XCTAssertEqual(won.now?.key, "order")
        XCTAssertEqual(won.now?.action, "order")
        XCTAssertEqual(won.now?.tab, .order, "the order card, where the order email lives")
        XCTAssertEqual(won.now?.button, "Email the order")
        XCTAssertEqual(won.estimatedValue, 7550)
    }

    func testEveryActionOpensItsTab() {
        XCTAssertEqual(LeadDeskTab(action: "reply"), .reply)
        XCTAssertEqual(LeadDeskTab(action: "price"), .price)
        XCTAssertEqual(LeadDeskTab(action: "supplier"), .suppliers, "asking suppliers for prices")
        XCTAssertEqual(LeadDeskTab(action: "pass"), .passOn)
        XCTAssertEqual(LeadDeskTab(action: "call"), .call)
        XCTAssertEqual(LeadDeskTab(action: "order"), .order)
        XCTAssertNil(LeadDeskTab(action: "dance"))
        XCTAssertEqual(LeadDeskTab.allCases.map(\.label), ["Reply", "Price", "Suppliers", "Pass on", "Call", "Order"])
    }

    func testANewLeadsConversationHasTheJourneyAndTheAIsFirstEmail() throws {
        let conversation = try Fixture.decode(Envelope.Standard<LeadConversation>.self, from: "lead_conversation_new").data
        XCTAssertEqual(conversation.journey.map(\.label), ["Asked", "Answered", "Price", "Won", "Ordered", "Delivered", "Paid"])
        XCTAssertEqual(conversation.journey.filter(\.isDone).map(\.key), ["asked"])
        XCTAssertEqual(conversation.journey.first(where: \.isNow)?.key, "answered")
        XCTAssertEqual(LeadJourneyStrip.spoken(conversation.journey), "Done: Asked. Now: Answered")

        XCTAssertEqual(conversation.items.count, 1)
        let asked = try XCTUnwrap(conversation.items.first)
        XCTAssertEqual(asked.side, "them")
        XCTAssertEqual(asked.channelLabel, "Website")
        XCTAssertFalse(asked.isEvent)

        let reply = try XCTUnwrap(conversation.reply)
        XCTAssertEqual(reply.via, "email")
        XCTAssertTrue(reply.canSend)
        XCTAssertEqual(reply.to, "jane@l1s-buyer.net")
        XCTAssertEqual(reply.subject, "Your enquiry with Harbour Studio Ltd")
        let draft = try XCTUnwrap(reply.draft)
        XCTAssertEqual(draft.source, "first")
        XCTAssertTrue(draft.isReady)
        XCTAssertEqual(draft.subject, "Your GPU servers")

        XCTAssertEqual(conversation.now?.tab, .reply)
        XCTAssertTrue(conversation.passOn.partners)
        XCTAssertFalse(conversation.passOn.portal)
        XCTAssertTrue(conversation.canWork)
        XCTAssertFalse(conversation.draftRunning)
    }

    func testASuppliersAnswerCarriesItsPricesPrivately() throws {
        let conversation = try Fixture.decode(Envelope.Standard<LeadConversation>.self, from: "lead_conversation_prices").data
        let supplier = try XCTUnwrap(conversation.items.first { $0.side == "supplier" })
        XCTAssertTrue(supplier.isPrivate, "only the team sees a supplier's email")
        XCTAssertEqual(supplier.who, "Boston Ltd")
        let prices = try XCTUnwrap(supplier.supplierPrices)
        XCTAssertTrue(prices.isReady)
        XCTAssertFalse(prices.isUsed)
        XCTAssertEqual(prices.supplierName, "Boston Ltd")
        XCTAssertEqual(prices.dropped, 1)
        XCTAssertEqual(prices.prices.map(\.name), ["NVIDIA DGX Spark", "Rack kit"])
        XCTAssertEqual(prices.prices.first?.unitPrice, 3650)
        XCTAssertEqual(prices.prices.first?.qty, 2)
        XCTAssertEqual(prices.prices.first?.quote, "2 in stock at 3,650 each")
        XCTAssertEqual(LeadSupplierPricesView.each(prices.prices[0], currency: "GBP"),
                       "2 × \(try XCTUnwrap(Formatters.money(3650, currency: "GBP"))) each", "the supplier's figures as given")

        XCTAssertEqual(conversation.supplierPrices.map(\.uuid), [prices.uuid])
        XCTAssertFalse(conversation.pricesReading)
        XCTAssertEqual(conversation.now?.tab, .price)
        XCTAssertEqual(conversation.now?.button, "Send the price")

        let toSuppliers = conversation.items.filter { $0.side == "us" && $0.isPrivate }
        XCTAssertEqual(toSuppliers.compactMap(\.toName).sorted(), ["Boston Ltd", "Delta Partners"])
    }

    func testAReplyWaitingToGoCanBeUndone() throws {
        let conversation = try Fixture.decode(Envelope.Standard<LeadConversation>.self, from: "lead_conversation_inbox").data
        let reply = try XCTUnwrap(conversation.reply)
        XCTAssertEqual(reply.via, "inbox")
        XCTAssertEqual(reply.from, "sales@l1s-sink.net")
        XCTAssertEqual(reply.undoSeconds, 10)
        XCTAssertEqual(reply.threadUuid, "thr-bob")
        XCTAssertEqual(reply.draft?.isRunning, true, "the AI is still writing")
        XCTAssertTrue(conversation.draftRunning)

        let waiting = try XCTUnwrap(conversation.items.first)
        XCTAssertEqual(waiting.status, "queued")
        XCTAssertTrue(waiting.canUndo)
        XCTAssertEqual(waiting.outboxUuid, "4aff0606-4a97-477f-b253-f45c5a7cb1bd")
        XCTAssertEqual(waiting.sendAfter, ISO8601DateFormatter().date(from: "2026-12-18T09:01:53Z"))
        XCTAssertEqual(waiting.side, "us")
    }

    func testAWonLeadsConversationGoesOnToTheOrder() throws {
        let conversation = try Fixture.decode(Envelope.Standard<LeadConversation>.self, from: "lead_conversation_won").data
        let event = try XCTUnwrap(conversation.shown.first { $0.id == "stage-3" })
        XCTAssertTrue(event.isEvent)
        XCTAssertEqual(event.title, "Won")
        XCTAssertEqual(event.text, "Now a deal: Acme Robotics — GPU servers")
        XCTAssertFalse(conversation.shown.contains(where: \.isEmptyNote))

        XCTAssertTrue(conversation.items.contains { $0.kind == "price" })
        XCTAssertEqual(conversation.supplierPrices.first?.isUsed, true)
        XCTAssertEqual(conversation.now?.key, "order")
        XCTAssertEqual(conversation.now?.action, "order")
        XCTAssertEqual(conversation.now?.tab, .order)
        XCTAssertEqual(conversation.journey.first(where: \.isNow)?.key, "ordered")
        XCTAssertTrue(conversation.journey.contains { $0.key == "won" && $0.isDone })
    }

    func testANoteWithNoWordsIsNotShown() throws {
        // A "Won" note logged beside the "Won" event (lib/crm/lead-desk.lua): the event says it once.
        let json = #"{"items":[{"kind":"note","id":"n-1","side":"us","title":"Won","text":null,"at":"2026-12-18T08:35:35Z"},"#
            + #"{"kind":"event","id":"stage-3","side":"system","title":"Won","text":"Now a deal"},"#
            + #"{"kind":"note","id":"n-2","side":"us","text":"Wants delivery before March"}],"journey":[],"can_work":true}"#
        let conversation = try JSONDecoder.opsAPI().decode(LeadConversation.self, from: Data(json.utf8))
        XCTAssertEqual(conversation.items.count, 3)
        XCTAssertTrue(conversation.items[0].isEmptyNote)
        XCTAssertEqual(conversation.shown.map(\.id), ["stage-3", "n-2"])
        XCTAssertEqual(conversation.passOn.partners, false, "missing pass_on: nothing offered")
        XCTAssertNil(conversation.reply)
    }

    func testReplyAnswers() throws {
        let inbox = try Fixture.decode(Envelope.Standard<LeadReplyResult>.self, from: "lead_reply_inbox").data
        XCTAssertTrue(inbox.isQueued)
        XCTAssertEqual(inbox.undoSeconds, 10)
        XCTAssertEqual(inbox.to, "bob@l1s-buyer.net")
        XCTAssertNotNil(inbox.sendAfter)

        let email = try Fixture.decode(Envelope.Standard<LeadReplyResult>.self, from: "lead_reply_email").data
        XCTAssertEqual(email.via, "email")
        XCTAssertFalse(email.isQueued)
        XCTAssertEqual(email.to, "jane@l1s-buyer.net")

        let undone = try Fixture.decode(Envelope.Standard<LeadReplyUndone>.self, from: "lead_reply_undo").data
        XCTAssertEqual(undone.message, "Hi Bob, yes we can. Prices tomorrow.")
        XCTAssertEqual(undone.subject, "Re: Chairs for our office")
    }

    func testPriceStartsFromTheItemsAndTheServerDoesTheSums() throws {
        let defaults = try Fixture.decode(Envelope.Standard<LeadPriceDefaults>.self, from: "lead_price_defaults").data
        XCTAssertEqual(defaults.via, "email")
        XCTAssertFalse(defaults.quotePossible)
        XCTAssertEqual(defaults.quoteWhyNot, "You need permission to make shop quotes")
        XCTAssertEqual(defaults.vat, .add)
        XCTAssertEqual(defaults.validDays, 14)
        XCTAssertEqual(defaults.missingPrices, 0)
        XCTAssertEqual(defaults.currency, "GBP")
        XCTAssertEqual(defaults.items.map(\.name), ["NVIDIA DGX Spark", "Rack kit"])
        XCTAssertEqual(defaults.items.first?.quantity, 2)
        XCTAssertEqual(defaults.items.first?.unitPrice, 3650)
        XCTAssertEqual(defaults.items.first?.priceNote, "From Boston Ltd's answer: 2 in stock at 3,650 each")
        XCTAssertFalse(defaults.subject.isEmpty)
        XCTAssertTrue(defaults.message.hasPrefix("Hi Jane"))

        let preview = try Fixture.decode(Envelope.Standard<LeadPriceResult>.self, from: "lead_price_preview").data
        XCTAssertTrue(preview.preview)
        XCTAssertFalse(preview.sent)
        XCTAssertEqual(preview.lines.count, 2)
        XCTAssertEqual(preview.lines.first?.each, 3650)
        XCTAssertEqual(preview.lines.first?.total, 7300)
        XCTAssertEqual(preview.netText, "£7,550.00")
        XCTAssertEqual(preview.vatText, "£1,510.00")
        XCTAssertEqual(preview.totalText, "£9,060.00")
        XCTAssertEqual(preview.validUntil, "2027-01-01")

        let sent = try Fixture.decode(Envelope.Standard<LeadPriceResult>.self, from: "lead_price_sent").data
        XCTAssertTrue(sent.sent)
        XCTAssertEqual(sent.to, "jane@l1s-buyer.net")
        XCTAssertEqual(sent.totalText, "£9,060.00")
        XCTAssertNil(sent.quote, "sent by email, not as a shop quote")
    }

    func testUsingASuppliersPricesSaysHowManyItemsTookThem() throws {
        let used = try Fixture.decode(Envelope.Standard<LeadUsePricesResult>.self, from: "lead_use_prices").data
        XCTAssertEqual(used.updated, 2)
    }

    func testOneEmailForSeveralSuppliersKeepsTheCustomerPrivate() throws {
        let compose = try Fixture.decode(Envelope.Standard<LeadCompose>.self, from: "lead_compose_many").data
        XCTAssertEqual(compose.audience, .supplier)
        XCTAssertEqual(compose.suppliers.count, 3)
        XCTAssertEqual(compose.suppliers.filter { $0.email == nil }.map(\.name), ["No Mail Ltd"])
        XCTAssertEqual(compose.templateUuid, "builtin:supplier:price_request")
        XCTAssertFalse(compose.sharesCustomer)
        XCTAssertTrue(compose.message.contains("{supplier}"))
        XCTAssertTrue(compose.signatures.isEmpty)
        XCTAssertEqual(compose.defaultSignature, "Sam Seller\nHarbour Studio Ltd", "no saved signature: name and company")

        let result = try Fixture.decode(Envelope.Standard<LeadEmailManyResult>.self, from: "lead_email_many").data
        XCTAssertEqual(result.sent.map(\.name), ["Boston Ltd", "Delta Partners"])
        XCTAssertEqual(result.sent.first?.to, "sam@l1s-sink.net")
        XCTAssertEqual(result.failed.map(\.name), ["No Mail Ltd"])
        XCTAssertEqual(result.failed.first?.message, "No Mail Ltd has no email address. Add one in Shop → Suppliers first.")
        XCTAssertEqual(LeadDeskModel.list(result.sent.map(\.name)), "Boston Ltd and Delta Partners")
        XCTAssertEqual(LeadDeskModel.list(["A", "B", "C"]), "A, B and C")
    }

    func testASmartInboxConversationNamesItsLeadsNextStep() throws {
        let detail = try Fixture.decode(Envelope.Standard<SmartInboxThreadDetail>.self, from: "inbox_thread_with_lead").data
        let lead = try XCTUnwrap(detail.thread.lead)
        XCTAssertEqual(lead.name, "Bob Chairs")
        XCTAssertEqual(lead.stageLabel, "New")
        XCTAssertEqual(lead.status, "new")
        let next = try XCTUnwrap(lead.next)
        XCTAssertEqual(next.title, "Waiting for Bob")
        XCTAssertEqual(next.group, "waiting")
        XCTAssertNil(next.button)
        XCTAssertNil(next.tab)
        XCTAssertFalse(next.late)
    }

    func testAnOlderInboxLeadStillDecodes() throws {
        let json = #"{"uuid":"lead-1","name":"Lee","status":"new","next":"soon"}"#
        let lead = try JSONDecoder.opsAPI().decode(SmartInboxLeadRef.self, from: Data(json.utf8))
        XCTAssertEqual(lead, SmartInboxLeadRef(uuid: "lead-1", name: "Lee", status: "new"))
    }

    // MARK: Wire

    private final class Requests: @unchecked Sendable {
        private let lock = NSLock()
        private var storage: [URLRequest] = []
        func add(_ request: URLRequest) { lock.withLock { storage.append(request) } }
        var all: [URLRequest] { lock.withLock { storage } }
        var last: URLRequest? { all.last }
    }

    private static func api(_ requests: Requests, answer: @escaping @Sendable (URLRequest) throws -> StubURLProtocol.Response)
        async -> LeadsAPI {
        let session = StubURLProtocol.session { request in
            requests.add(request)
            return try answer(request)
        }
        let client = APIClient(baseURL: URL(string: "https://api.test")!, session: session,
                               tokenStore: InMemoryTokenStore(AuthTokens(accessToken: "a", refreshToken: "r")))
        await client.setNamespace("ns")
        return LeadsAPI(client: client)
    }

    private static func fixture(_ name: String, status: Int = 200) throws -> StubURLProtocol.Response {
        StubURLProtocol.Response(status: status, body: try Fixture.data(name))
    }

    private func query(_ request: URLRequest?) -> [String: String] {
        let items = request.flatMap { URLComponents(url: $0.url!, resolvingAgainstBaseURL: false)?.queryItems } ?? []
        return Dictionary(items.map { ($0.name, $0.value ?? "") }) { a, _ in a }
    }

    func testTodayAsksForMineOnlyWhenTicked() async throws {
        let requests = Requests()
        let api = await Self.api(requests) { _ in try Self.fixture("lead_today") }
        _ = try await api.today(mineOnly: true)
        XCTAssertEqual(requests.last?.httpMethod, "GET")
        XCTAssertEqual(requests.last?.url?.path, "/api/v2/crm/leads/today")
        XCTAssertEqual(query(requests.last), ["owner": "me"])
        _ = try await api.today(mineOnly: false)
        XCTAssertEqual(query(requests.last), [:], "everyone's the person may see")
    }

    func testConversationAndPriceDefaultsAreReads() async throws {
        let requests = Requests()
        let api = await Self.api(requests) { request in
            request.url?.path.hasSuffix("/price") == true ? try Self.fixture("lead_price_defaults")
                : try Self.fixture("lead_conversation_new")
        }
        _ = try await api.conversation("lead-1")
        XCTAssertEqual(requests.last?.httpMethod, "GET")
        XCTAssertEqual(requests.last?.url?.path, "/api/v2/crm/leads/lead-1/conversation")
        _ = try await api.priceDefaults("lead-1")
        XCTAssertEqual(requests.last?.httpMethod, "GET")
        XCTAssertEqual(requests.last?.url?.path, "/api/v2/crm/leads/lead-1/price")
    }

    func testReplySendsTheWordsAndUndoNamesTheEmail() async throws {
        let requests = Requests()
        let api = await Self.api(requests) { request in
            request.url?.path.hasSuffix("/undo") == true ? try Self.fixture("lead_reply_undo")
                : try Self.fixture("lead_reply_inbox", status: 202)
        }
        let result = try await api.reply("lead-1", LeadReplyBody(message: "Hi Bob", subject: "Re: Chairs",
                                                                 signature: "Sam", ccMe: true))
        XCTAssertTrue(result.isQueued)
        let sent = try XCTUnwrap(requests.last)
        XCTAssertEqual(sent.httpMethod, "POST")
        XCTAssertEqual(sent.url?.path, "/api/v2/crm/leads/lead-1/reply")
        let body = try XCTUnwrap(sent.jsonBody)
        XCTAssertEqual(body["message"] as? String, "Hi Bob")
        XCTAssertEqual(body["subject"] as? String, "Re: Chairs")
        XCTAssertEqual(body["signature"] as? String, "Sam")
        XCTAssertEqual(body["cc_me"] as? Bool, true)

        _ = try await api.reply("lead-1", LeadReplyBody(message: "Just words"))
        let plain = try XCTUnwrap(requests.last?.jsonBody)
        XCTAssertEqual(plain.keys.sorted(), ["message"], "nothing else unless given")

        let undone = try await api.undoReply("lead-1", outboxUuid: "out-9")
        XCTAssertEqual(undone.message, "Hi Bob, yes we can. Prices tomorrow.")
        XCTAssertEqual(requests.last?.httpMethod, "POST")
        XCTAssertEqual(requests.last?.url?.path, "/api/v2/crm/leads/lead-1/reply/out-9/undo")
    }

    func testPriceSendsVATDaysAndHowAndPreviewOnlyWhenChecking() async throws {
        let requests = Requests()
        let api = await Self.api(requests) { request in
            (request.jsonBody?["preview"] as? Bool) == true ? try Self.fixture("lead_price_preview")
                : try Self.fixture("lead_price_sent", status: 201)
        }
        let preview = try await api.price("lead-1", LeadPriceBody(vat: "included", message: "Hi Jane", subject: "Your price",
                                                                  validDays: 30, via: "quote", preview: true))
        XCTAssertTrue(preview.preview)
        let checked = try XCTUnwrap(requests.last)
        XCTAssertEqual(checked.httpMethod, "POST")
        XCTAssertEqual(checked.url?.path, "/api/v2/crm/leads/lead-1/price")
        let body = try XCTUnwrap(checked.jsonBody)
        XCTAssertEqual(body["vat"] as? String, "included")
        XCTAssertEqual(body["message"] as? String, "Hi Jane")
        XCTAssertEqual(body["subject"] as? String, "Your price")
        XCTAssertEqual(body["valid_days"] as? Int, 30)
        XCTAssertEqual(body["via"] as? String, "quote")
        XCTAssertEqual(body["preview"] as? Bool, true)

        let sent = try await api.price("lead-1", LeadPriceBody(vat: "add", message: "Hi", subject: "S", validDays: 14,
                                                               via: "email", preview: nil))
        XCTAssertTrue(sent.sent)
        XCTAssertNil(requests.last?.jsonBody?["preview"], "a real send has no preview flag")
    }

    func testUsingPricesNamesTheSuppliersAnswer() async throws {
        let requests = Requests()
        let api = await Self.api(requests) { _ in try Self.fixture("lead_use_prices") }
        let result = try await api.useSupplierPrices("lead-1", priceUuid: "price-7")
        XCTAssertEqual(result.updated, 2)
        XCTAssertEqual(requests.last?.httpMethod, "POST")
        XCTAssertEqual(requests.last?.url?.path, "/api/v2/crm/leads/lead-1/supplier-prices/price-7/use")
    }

    func testComposeForSeveralSuppliersAndSendToThem() async throws {
        let requests = Requests()
        let api = await Self.api(requests) { request in
            request.httpMethod == "GET" ? try Self.fixture("lead_compose_many") : try Self.fixture("lead_email_many")
        }
        _ = try await api.composeForSuppliers("lead-1")
        XCTAssertEqual(requests.last?.httpMethod, "GET")
        XCTAssertEqual(requests.last?.url?.path, "/api/v2/crm/leads/lead-1/compose")
        XCTAssertEqual(query(requests.last), ["audience": "supplier", "many": "1"])
        _ = try await api.composeForSuppliers("lead-1", template: "builtin:supplier:introduce")
        XCTAssertEqual(query(requests.last), ["audience": "supplier", "many": "1", "template": "builtin:supplier:introduce"])

        let result = try await api.emailSuppliers("lead-1", LeadEmailManyBody(
            supplierUuids: ["s-1", "s-2"], subject: "Price request", message: "Hi {supplier}", signature: "Sam",
            consentConfirmed: true, templateUuid: "builtin:supplier:introduce"))
        XCTAssertEqual(result.sent.count, 2)
        let sent = try XCTUnwrap(requests.last)
        XCTAssertEqual(sent.httpMethod, "POST")
        XCTAssertEqual(sent.url?.path, "/api/v2/crm/leads/lead-1/email")
        let body = try XCTUnwrap(sent.jsonBody)
        XCTAssertEqual(body["audience"] as? String, "supplier")
        XCTAssertEqual(body["supplier_uuids"] as? [String], ["s-1", "s-2"])
        XCTAssertEqual(body["subject"] as? String, "Price request")
        XCTAssertEqual(body["message"] as? String, "Hi {supplier}")
        XCTAssertEqual(body["signature"] as? String, "Sam")
        XCTAssertEqual(body["consent_confirmed"] as? Bool, true)
        XCTAssertEqual(body["template_uuid"] as? String, "builtin:supplier:introduce")
        XCTAssertNil(body["cc_me"])
    }

    // MARK: The page's model

    private func jane() throws -> Lead {
        let json = #"{"uuid":"lead-1","status":"new","first_name":"Jane","last_name":"Doe","email":"jane@l1s-buyer.net","phone":"07700 900123"}"#
        return try JSONDecoder.opsAPI().decode(Lead.self, from: Data(json.utf8))
    }

    @MainActor
    func testTheAIsAnswerFillsReplyUntilThePersonTypes() async throws {
        let requests = Requests()
        let model = LeadDeskModel(leadUuid: "lead-1")
        model.connect(await Self.api(requests) { _ in try Self.fixture("lead_conversation_new") })
        await model.load()
        XCTAssertEqual(model.tab, .reply, "the next step's tab")
        XCTAssertTrue(model.replyFromAI)
        XCTAssertEqual(model.replySubject, "Your GPU servers")
        XCTAssertTrue(model.replyMessage.hasPrefix("Hi Jane"))
        XCTAssertTrue(model.canSendReply)

        model.editReply(message: "My own words")
        XCTAssertFalse(model.replyFromAI)
        await model.load()
        XCTAssertEqual(model.replyMessage, "My own words", "a reload never replaces what they typed")
    }

    @MainActor
    func testAnOpenedTabStaysOpen() async throws {
        let requests = Requests()
        let model = LeadDeskModel(leadUuid: "lead-1", initialTab: .call)
        model.connect(await Self.api(requests) { _ in try Self.fixture("lead_conversation_prices") })
        await model.load()
        XCTAssertEqual(model.tab, .call, "opened from Today on Call, not the next step's Price")
    }

    @MainActor
    func testAnOlderServerKeepsTheOldPage() async throws {
        let requests = Requests()
        let model = LeadDeskModel(leadUuid: "lead-1")
        model.connect(await Self.api(requests) { _ in .json(404, #"{"success":false,"error":"Not found"}"#) })
        await model.load()
        XCTAssertTrue(model.unavailable)
        XCTAssertNil(model.conversation)
        XCTAssertNil(model.loadError)
    }

    @MainActor
    func testAReplyThroughTheInboxWaitsAndUndoPutsTheWordsBack() async throws {
        let requests = Requests()
        let model = LeadDeskModel(leadUuid: "lead-1")
        // As routes/crm-leads.lua answers through the inbox: 202, ten seconds to stop it.
        let sendAfter = ISO8601DateFormatter().string(from: Date().addingTimeInterval(10))
        model.connect(await Self.api(requests) { request in
            let path = request.url?.path ?? ""
            if path.hasSuffix("/undo") { return try Self.fixture("lead_reply_undo") }
            if path.hasSuffix("/reply") {
                return .json(202, #"{"success":true,"data":{"outbox_uuid":"aa84a4be-4c1e-46f0-a84c-afdbdfadd8ad","#
                             + #""send_after":"\#(sendAfter)","via":"inbox","to":"bob@l1s-buyer.net","undo_seconds":10}}"#)
            }
            return try Self.fixture("lead_conversation_inbox")
        })
        await model.load()
        XCTAssertFalse(model.replyFromAI, "the AI is still writing")
        XCTAssertTrue(model.needsChecking, "checks back while the AI writes and an email waits")
        model.editReply(subject: "Re: Chairs for our office", message: "Hi Bob, yes we can. Prices tomorrow.")

        let sent = await model.sendReply()
        XCTAssertEqual(sent, "Sending to bob@l1s-buyer.net in 10 seconds. Tap Undo to stop it.")
        XCTAssertEqual(model.pendingReply?.outboxUuid, "aa84a4be-4c1e-46f0-a84c-afdbdfadd8ad")
        XCTAssertEqual(model.replyMessage, "", "the words have gone to the outbox")
        let body = try XCTUnwrap(requests.all.first { $0.url?.path.hasSuffix("/reply") == true }?.jsonBody)
        XCTAssertNil(body["signature"], "the inbox puts its own signature on")

        let undone = await model.undoReply("aa84a4be-4c1e-46f0-a84c-afdbdfadd8ad")
        XCTAssertEqual(undone, "Stopped. Nothing was sent. Your words are back in Reply to change or send.")
        XCTAssertEqual(model.replyMessage, "Hi Bob, yes we can. Prices tomorrow.")
        XCTAssertEqual(model.replySubject, "Re: Chairs for our office")
        XCTAssertNil(model.pendingReply)
        XCTAssertEqual(model.tab, .reply)
    }

    @MainActor
    func testThePriceMustBeCheckedAgainAfterAChange() async throws {
        let requests = Requests()
        let model = LeadDeskModel(leadUuid: "lead-1")
        model.connect(await Self.api(requests) { request in
            if request.httpMethod == "GET" {
                return try Self.fixture(request.url?.path.hasSuffix("/price") == true ? "lead_price_defaults"
                                                                                    : "lead_conversation_prices")
            }
            return (request.jsonBody?["preview"] as? Bool) == true ? try Self.fixture("lead_price_preview")
                : try Self.fixture("lead_price_sent", status: 201)
        })
        await model.loadPrice()
        XCTAssertEqual(model.priceVia, "email", "no shop quotes for this person")
        XCTAssertEqual(model.priceDays, 14)
        XCTAssertTrue(model.canCheckPrice)
        XCTAssertFalse(model.previewIsCurrent)
        let refused = await model.sendPrice(firstName: "Jane")
        XCTAssertNil(refused, "nothing goes before it's checked")

        await model.previewPrice()
        XCTAssertTrue(model.previewIsCurrent)
        XCTAssertEqual(model.pricePreview?.totalText, "£9,060.00")
        model.priceDays = 30
        XCTAssertFalse(model.previewIsCurrent, "changed: check again")
        await model.previewPrice()
        let notice = await model.sendPrice(firstName: "Jane")
        XCTAssertEqual(notice, "Price sent to jane@l1s-buyer.net. It's in the conversation.")
        let last = try XCTUnwrap(requests.all.last { $0.httpMethod == "POST" }?.jsonBody)
        XCTAssertEqual(last["valid_days"] as? Int, 30)
        XCTAssertNil(last["preview"])
    }

    @MainActor
    func testSuppliersAreKeptPrivateUnlessTheCustomerAgreed() async throws {
        let requests = Requests()
        let model = LeadDeskModel(leadUuid: "lead-1")
        model.connect(await Self.api(requests) { _ in try Self.fixture("lead_compose_many") })
        await model.loadSuppliers()
        let lead = try jane()
        XCTAssertEqual(model.supplierSignature, "Sam Seller\nHarbour Studio Ltd")
        XCTAssertFalse(model.sharesCustomer(lead), "the price request keeps the customer private")
        XCTAssertFalse(model.canSendToSuppliers(lead), "no supplier picked yet")

        let withEmail = model.suppliers.filter { $0.email != nil }.map(\.uuid)
        withEmail.forEach(model.toggleSupplier)
        XCTAssertTrue(model.canSendToSuppliers(lead))
        XCTAssertNil(model.supplierBody(lead).consentConfirmed, "nothing to agree to")
        XCTAssertEqual(model.supplierBody(lead).templateUuid, "builtin:supplier:price_request")

        model.editSuppliers(message: model.supplierMessage + "\nCustomer: jane@l1s-buyer.net")
        XCTAssertTrue(model.sharesCustomer(lead))
        XCTAssertFalse(model.canSendToSuppliers(lead), "the customer's agreement first")
        model.supplierConsent = true
        XCTAssertTrue(model.canSendToSuppliers(lead))
        XCTAssertEqual(model.supplierBody(lead).consentConfirmed, true)
    }

    @MainActor
    func testNoMoreThanTenSuppliers() {
        let model = LeadDeskModel(leadUuid: "lead-1")
        (1...12).forEach { model.toggleSupplier("s-\($0)") }
        XCTAssertEqual(model.chosenSuppliers.count, LeadDeskModel.maxSuppliers)
        model.toggleSupplier("s-1")
        XCTAssertFalse(model.isChosen("s-1"))
        XCTAssertEqual(model.chosenSuppliers.count, 9)
    }

    @MainActor
    func testSendingToSuppliersSaysWhoGotItAndKeepsTheOnesThatDidnt() async throws {
        let requests = Requests()
        let model = LeadDeskModel(leadUuid: "lead-1")
        model.connect(await Self.api(requests) { request in
            let path = request.url?.path ?? ""
            if path.hasSuffix("/compose") { return try Self.fixture("lead_compose_many") }
            if path.hasSuffix("/email") { return try Self.fixture("lead_email_many") }
            return try Self.fixture("lead_conversation_prices")
        })
        await model.loadSuppliers()
        model.chosenSuppliers = ["d7846ccc-6227-4e87-ab51-9b87cab3cf66", "c807aaa8-5af3-4443-9917-89e328c8f06f",
                                 "ff1bb1cd-d38e-4bf7-8a9e-6a08fed400a2"]
        let notice = await model.sendToSuppliers(try jane())
        XCTAssertEqual(notice, "Sent to Boston Ltd and Delta Partners. Their answers come back to this lead.")
        XCTAssertEqual(model.supplierResult?.failed.map(\.name), ["No Mail Ltd"])
        XCTAssertEqual(model.chosenSuppliers, ["ff1bb1cd-d38e-4bf7-8a9e-6a08fed400a2"], "the one that didn't go stays picked")
    }
}
