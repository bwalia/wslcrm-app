import Foundation
import Observation

/// The lead page's "Do it here": the conversation, the tab that's open, and what is being written in each tab
/// (kept here so a reload of the lead never loses words someone is typing). Every action returns the words to tell
/// the person what happened; the page shows them and reloads the lead.
@MainActor
@Observable
final class LeadDeskModel {
    let leadUuid: String
    @ObservationIgnored private var api: LeadsAPI?

    private(set) var conversation: LeadConversation?
    private(set) var loadError: APIError?
    /// The server has no conversation for leads (an older OpsAPI): the page stays as it was.
    private(set) var unavailable = false
    var tab: LeadDeskTab = .reply
    @ObservationIgnored private var tabChosen = false

    init(leadUuid: String, initialTab: LeadDeskTab? = nil) {
        self.leadUuid = leadUuid
        if let initialTab {
            tab = initialTab
            tabChosen = true
        }
    }

    func connect(_ api: LeadsAPI) { self.api = api }

    /// A tab the person picked (or a button that opens one): later reloads leave it alone.
    func choose(_ tab: LeadDeskTab) {
        self.tab = tab
        tabChosen = true
    }

    func load() async {
        guard let api else { return }
        do {
            let fresh = try await api.conversation(leadUuid)
            conversation = fresh
            loadError = nil
            unavailable = false
            if !tabChosen {
                tab = fresh.now?.tab ?? .reply
                tabChosen = true
            }
            applyDraft(fresh.reply)
            if let pending = pendingReply, let until = pending.sendAfter, until < Date().addingTimeInterval(-30) {
                pendingReply = nil
            }
        } catch {
            let problem = error.asAPIError
            if case .notFound = problem, conversation == nil {
                unavailable = true
            } else if conversation == nil {
                loadError = problem
            }
        }
    }

    /// Something is still happening on the server (the AI writing, prices being read, an email waiting to go):
    /// the page checks back every few seconds.
    var needsChecking: Bool {
        guard let conversation else { return false }
        return conversation.draftRunning || conversation.pricesReading
            || conversation.items.contains { $0.status == "queued" || $0.status == "sending" }
    }

    // MARK: Reply

    var replySubject = ""
    var replyMessage = ""
    var replySignature = ""
    var replyCcMe = false
    /// The words are the AI's, untouched.
    private(set) var replyFromAI = false
    /// The person has typed in the editor: the AI's answer no longer replaces their words.
    var replyTouched = false
    @ObservationIgnored private var draftApplied: String?
    @ObservationIgnored private var signatureLoaded = false
    var replyBusy = false
    var replyError: APIError?
    /// The reply just sent through the inbox, waiting out its Undo time.
    private(set) var pendingReply: LeadReplyResult?

    func editReply(subject: String? = nil, message: String? = nil) {
        if let subject { replySubject = subject }
        if let message { replyMessage = message }
        replyTouched = true
        replyFromAI = false
    }

    /// Fills the editor with the AI's answer, unless the person has started writing.
    func applyDraft(_ reply: LeadReplyInfo?) {
        guard let reply, !replyTouched else { return }
        if let draft = reply.draft, draft.isReady, let body = draft.body {
            let key = draft.uuid ?? body
            guard key != draftApplied else { return }
            draftApplied = key
            replyMessage = body
            replySubject = draft.subject ?? reply.subject ?? replySubject
            replyFromAI = true
        } else if replySubject.isEmpty {
            replySubject = reply.subject ?? ""
        }
    }

    /// From the workspace's email (not the inbox), the email carries the person's signature: start with it.
    func prepareReplySignature() async {
        guard !signatureLoaded, let api, conversation?.reply?.via == "email" else { return }
        signatureLoaded = true
        if let compose = try? await api.compose(leadUuid, audience: .customer) {
            if replySignature.isEmpty { replySignature = compose.defaultSignature }
        }
    }

    var canSendReply: Bool {
        conversation?.reply?.canSend == true && replyMessage.trimmedOrNil != nil && !replyBusy
    }

    /// Sends the answer. Through the inbox it waits a few seconds (Undo); from the workspace's email it goes now.
    func sendReply() async -> String? {
        guard let api, let reply = conversation?.reply, reply.canSend, let message = replyMessage.trimmedOrNil else { return nil }
        replyBusy = true
        defer { replyBusy = false }
        let viaEmail = reply.via == "email"
        do {
            let result = try await api.reply(leadUuid, LeadReplyBody(
                message: message, subject: replySubject.trimmedOrNil,
                signature: viaEmail ? replySignature.trimmedOrNil : nil, ccMe: viaEmail && replyCcMe ? true : nil))
            replyError = nil
            replyMessage = ""
            replyTouched = false
            replyFromAI = false
            let to = result.to ?? reply.to ?? "them"
            let notice: String
            if result.isQueued {
                pendingReply = result
                let seconds = result.undoSeconds ?? reply.undoSeconds ?? 10
                notice = "Sending to \(to) in \(seconds) seconds. Tap Undo to stop it."
            } else {
                pendingReply = nil
                notice = "Sent to \(to). It's in the conversation."
            }
            await load()
            return notice
        } catch {
            replyError = error.asAPIError
            return nil
        }
    }

    /// Stops an email still waiting to go and puts its words back in the Reply tab.
    func undoReply(_ outboxUuid: String) async -> String? {
        guard let api else { return nil }
        replyBusy = true
        defer { replyBusy = false }
        do {
            let back = try await api.undoReply(leadUuid, outboxUuid: outboxUuid)
            if let subject = back.subject { replySubject = subject }
            replyMessage = back.message ?? replyMessage
            replyTouched = true
            replyFromAI = false
            replyError = nil
            if pendingReply?.outboxUuid == outboxUuid { pendingReply = nil }
            choose(.reply)
            await load()
            return "Stopped. Nothing was sent. Your words are back in Reply to change or send."
        } catch {
            replyError = error.asAPIError
            return nil
        }
    }

    // MARK: Price

    private(set) var price: LeadPriceDefaults?
    var priceVat: LeadPriceVAT = .add
    var priceDays = 14
    var priceSubject = ""
    var priceMessage = ""
    /// quote | email.
    var priceVia = "email"
    private(set) var pricePreview: LeadPriceResult?
    @ObservationIgnored private var previewFor: LeadPriceBody?
    /// What is running: "load", "preview", "send", or "use-<uuid>".
    var priceBusy: String?
    var priceError: APIError?

    private func priceBody(preview: Bool) -> LeadPriceBody {
        LeadPriceBody(vat: priceVat.rawValue, message: priceMessage, subject: priceSubject.trimmingCharacters(in: .whitespaces),
                      validDays: priceDays, via: priceVia, preview: preview ? true : nil)
    }

    /// The checked price still matches what's on screen (changing anything asks for a new check).
    var previewIsCurrent: Bool {
        guard pricePreview != nil, let previewFor else { return false }
        return previewFor == priceBody(preview: true)
    }

    var canCheckPrice: Bool {
        guard let price else { return false }
        return !price.items.isEmpty && price.missingPrices == 0 && price.to != nil && priceBusy == nil
    }

    /// The items and their prices, VAT, how long it's good for and the message, from the server.
    func loadPrice(force: Bool = false) async {
        guard let api, force || price == nil else { return }
        priceBusy = "load"
        defer { priceBusy = nil }
        do {
            let fresh = try await api.priceDefaults(leadUuid)
            let first = price == nil
            price = fresh
            if first {
                priceVat = fresh.vat
                priceDays = fresh.validDays
                priceSubject = fresh.subject
                priceMessage = fresh.message
                priceVia = fresh.quotePossible ? fresh.via : "email"
            } else if !fresh.quotePossible {
                priceVia = "email"
            }
            pricePreview = nil
            previewFor = nil
            priceError = nil
        } catch {
            priceError = error.asAPIError
        }
    }

    /// The server works the price out (lines, VAT, total) without sending anything.
    func previewPrice() async {
        guard let api else { return }
        priceBusy = "preview"
        defer { priceBusy = nil }
        let body = priceBody(preview: true)
        do {
            pricePreview = try await api.price(leadUuid, body)
            previewFor = body
            priceError = nil
        } catch {
            priceError = error.asAPIError
        }
    }

    func sendPrice(firstName: String) async -> String? {
        guard let api, previewIsCurrent else { return nil }
        priceBusy = "send"
        defer { priceBusy = nil }
        do {
            let sent = try await api.price(leadUuid, priceBody(preview: false))
            priceError = nil
            pricePreview = nil
            previewFor = nil
            await load()
            if let number = sent.quote?.number {
                return "Quote \(number) sent to \(firstName). \(firstName) can accept it online."
            }
            return "Price sent to \(sent.to ?? firstName). It's in the conversation."
        } catch {
            priceError = error.asAPIError
            return nil
        }
    }

    /// The lead's items take this supplier's prices.
    func usePrices(_ prices: LeadSupplierPrices) async -> String? {
        guard let api else { return nil }
        priceBusy = "use-\(prices.uuid)"
        defer { priceBusy = nil }
        do {
            let result = try await api.useSupplierPrices(leadUuid, priceUuid: prices.uuid)
            priceError = nil
            await load()
            if price != nil {
                priceBusy = nil
                await loadPrice(force: true)
            }
            let who = prices.supplierName ?? "The supplier"
            return result.updated == 1 ? "\(who)'s price is on 1 item now." : "\(who)'s prices are on \(result.updated) items now."
        } catch {
            priceError = error.asAPIError
            return nil
        }
    }

    // MARK: Suppliers

    static let maxSuppliers = 10

    private(set) var compose: LeadCompose?
    var chosenSuppliers: [String] = []
    var supplierSubject = ""
    var supplierMessage = ""
    var supplierSignature = ""
    var supplierConsent = false
    /// The person changed the template's words.
    var supplierEdited = false
    var supplierBusy = false
    var supplierError: APIError?
    private(set) var supplierResult: LeadEmailManyResult?

    /// Suppliers to choose from, the ones on this lead's items first.
    var suppliers: [LeadCompose.Supplier] {
        (compose?.suppliers ?? []).sorted {
            ($0.onLead ? 0 : 1, $0.name.lowercased()) < ($1.onLead ? 0 : 1, $1.name.lowercased())
        }
    }

    func isChosen(_ uuid: String) -> Bool { chosenSuppliers.contains(uuid) }

    func toggleSupplier(_ uuid: String) {
        if let index = chosenSuppliers.firstIndex(of: uuid) {
            chosenSuppliers.remove(at: index)
        } else if chosenSuppliers.count < Self.maxSuppliers {
            chosenSuppliers.append(uuid)
        }
    }

    func editSuppliers(subject: String? = nil, message: String? = nil) {
        if let subject { supplierSubject = subject }
        if let message { supplierMessage = message }
        supplierEdited = true
    }

    /// The suppliers, the template's words with "{supplier}" for each one's name, and the signature.
    func loadSuppliers(template: String? = nil, force: Bool = false) async {
        guard let api, force || compose == nil || template != nil else { return }
        supplierBusy = true
        defer { supplierBusy = false }
        do {
            let fresh = try await api.composeForSuppliers(leadUuid, template: template)
            let first = compose == nil
            compose = fresh
            if first || template != nil {
                supplierSubject = fresh.subject
                supplierMessage = fresh.message
                supplierEdited = false
                supplierConsent = false
            }
            if supplierSignature.isEmpty { supplierSignature = fresh.defaultSignature }
            let known = Set(fresh.suppliers.filter { $0.email != nil }.map(\.uuid))
            chosenSuppliers = chosenSuppliers.filter(known.contains)
            supplierError = nil
        } catch {
            supplierError = error.asAPIError
        }
    }

    /// The email would tell the suppliers who the customer is (name, email or phone), as the server checks.
    func sharesCustomer(_ lead: Lead) -> Bool {
        if !supplierEdited, compose?.sharesCustomer == true { return true }
        return LeadConsent.sharesCustomer(supplierSubject + "\n" + supplierMessage, email: lead.email, phone: lead.phone,
                                          firstName: lead.firstName, lastName: lead.lastName)
    }

    func canSendToSuppliers(_ lead: Lead) -> Bool {
        !chosenSuppliers.isEmpty && supplierSubject.trimmedOrNil != nil && supplierMessage.trimmedOrNil != nil
            && !supplierBusy && (!sharesCustomer(lead) || supplierConsent)
    }

    func supplierBody(_ lead: Lead) -> LeadEmailManyBody {
        LeadEmailManyBody(supplierUuids: chosenSuppliers, subject: supplierSubject.trimmingCharacters(in: .whitespaces),
                          message: supplierMessage, signature: supplierSignature.trimmedOrNil,
                          consentConfirmed: sharesCustomer(lead) ? supplierConsent : nil,
                          templateUuid: compose?.templateUuid)
    }

    func sendToSuppliers(_ lead: Lead) async -> String? {
        guard let api, canSendToSuppliers(lead) else { return nil }
        supplierBusy = true
        defer { supplierBusy = false }
        do {
            let result = try await api.emailSuppliers(leadUuid, supplierBody(lead))
            supplierResult = result
            supplierError = nil
            let failed = Set(result.failed.compactMap(\.supplierUuid))
            chosenSuppliers = chosenSuppliers.filter(failed.contains)
            await load()
            let names = result.sent.map(\.name)
            if names.isEmpty { return nil }
            return "Sent to \(Self.list(names)). Their answers come back to this lead."
        } catch {
            supplierError = error.asAPIError
            return nil
        }
    }

    /// "Boston Ltd", "Boston Ltd and Dell Partners", "A, B and C".
    nonisolated static func list(_ names: [String]) -> String {
        switch names.count {
        case 0: ""
        case 1: names[0]
        default: names.dropLast().joined(separator: ", ") + " and " + (names.last ?? "")
        }
    }
}
