import SwiftUI
import UIKit

// Invoices online (opsapi `routes/invoice-online.lua`, `lib/invoice-online.lua`). Bank transfer is the default way to
// pay; an invoice whose own payment method is a card method taking payments through the workspace's Stripe account
// gets a private link, printed on it as a QR code, where the customer views it, downloads it and pays by card.

/// `GET /api/v2/invoices/:uuid/online` (invoices.read) and `POST …/online/reset` (invoices.update).
struct InvoiceOnline: Decodable, Sendable, Equatable {
    /// nil: this invoice isn't paid by card online.
    var online: Block?
    var views: Int
    var lastViewedAt: Date?
    /// A card invoice with no link because the server's public address isn't set: what to tell the user.
    var notSetUp: String?

    /// `payment.online` as the invoice templates get it (`Online.block`).
    struct Block: Decodable, Sendable, Equatable {
        var url: URL
        var reference: String?
        var canPay: Bool
        /// "Pay £120.00 by card", when card payment is offered.
        var payLabel: String?
        var amountFormatted: String?
        var limitFormatted: String?
        /// Why card payment isn't offered ("Paid with thanks", over the limit, another currency).
        var note: String?
        /// The Stripe key is a test key: no real money moves.
        var testMode: Bool

        enum CodingKeys: String, CodingKey {
            case url, reference, canPay, payLabel, amountFormatted, limitFormatted, note, testMode
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            guard let raw = try? c.decodeIfPresent(String.self, forKey: .url), let url = URL(string: raw) else {
                throw DecodingError.keyNotFound(CodingKeys.url, .init(codingPath: c.codingPath, debugDescription: "No link"))
            }
            self.url = url
            reference = (try? c.decodeIfPresent(String.self, forKey: .reference))?.trimmedOrNil
            canPay = c.decodeFlexibleBool(forKey: .canPay) ?? false
            payLabel = (try? c.decodeIfPresent(String.self, forKey: .payLabel))?.trimmedOrNil
            amountFormatted = (try? c.decodeIfPresent(String.self, forKey: .amountFormatted))?.trimmedOrNil
            limitFormatted = (try? c.decodeIfPresent(String.self, forKey: .limitFormatted))?.trimmedOrNil
            note = (try? c.decodeIfPresent(String.self, forKey: .note))?.trimmedOrNil
            testMode = c.decodeFlexibleBool(forKey: .testMode) ?? false
        }
    }

    enum CodingKeys: String, CodingKey { case online, views, lastViewedAt, notSetUp }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        online = try? c.decodeIfPresent(Block.self, forKey: .online)
        views = c.decodeFlexibleInt(forKey: .views) ?? 0
        lastViewedAt = c.decodeDate(forKey: .lastViewedAt)
        notSetUp = (try? c.decodeIfPresent(String.self, forKey: .notSetUp))?.trimmedOrNil
    }

    /// Whether the customer can pay this invoice online, and why not.
    enum Status: Equatable {
        /// The link is live and offers card payment ("Pay £120.00 by card").
        case payable(String)
        /// The link is live for viewing and downloading only; why card payment isn't offered.
        case viewOnly(String)
        /// It should be online, but this server can't make links yet (the message says what to do).
        case notSetUp(String)
        /// Its payment method doesn't take cards online (bank transfer, the default).
        case off
    }

    var status: Status {
        if let online {
            if online.canPay { return .payable(online.payLabel ?? "Pay \(online.amountFormatted ?? "what's owed") by card") }
            return .viewOnly(online.note ?? "Card payment isn't offered for this invoice.")
        }
        if let notSetUp { return .notSetUp(notSetUp) }
        return .off
    }

    /// How often the customer opened the link.
    var viewsText: String {
        guard views > 0 else { return "Not opened by the customer yet" }
        let times = views == 1 ? "once" : "\(views) times"
        return "Opened \(times)" + (Formatters.dateTime(lastViewedAt).map { ", last on \($0)" } ?? "")
    }

    /// Under "How to pay" when the invoice isn't online.
    static let offNote = "Card payment online is off for this invoice. To add a link, a QR code and Pay by card, choose a "
        + "card method that takes payments with Stripe (set one up in Workspace › Getting paid)."

    static let resetWarning = "The current link and the QR code on invoices already sent will stop working. "
        + "Send the customer the invoice again afterwards."
}

extension InvoicesAPI {
    func online(_ uuid: String) async throws -> InvoiceOnline {
        let envelope: Envelope.Standard<InvoiceOnline> = try await client.send(.get("\(Self.base)/\(uuid)/online"))
        return envelope.data
    }

    /// A new link: the old link and every printed QR code stop working.
    func resetOnlineLink(_ uuid: String) async throws -> InvoiceOnline {
        let envelope: Envelope.Standard<InvoiceOnline> = try await client.send(Endpoint(.post, "\(Self.base)/\(uuid)/online/reset"))
        return envelope.data
    }
}

/// "Online invoice" on the invoice's page: the QR code printed on it (tap for a bigger one), the link to copy or share,
/// whether the customer can pay by card, how often they opened it, and Reset link. The page hosts the QR sheet and
/// the reset confirmation (never on a list section).
struct InvoiceOnlineSection: View {
    let online: InvoiceOnline
    let canReset: Bool
    let showQR: () -> Void
    let reset: () -> Void
    @State private var qr: UIImage?

    var body: some View {
        DetailSection {
            switch online.status {
            case .payable(let text), .viewOnly(let text):
                if let block = online.online { live(block, text: text) }
            case .notSetUp(let message):
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(Tone.warning.textColor)
            case .off:
                EmptyView()
            }
        } header: {
            DetailSectionTitle("Online invoice", systemImage: "creditcard") {
                if online.online?.testMode == true {
                    StatusBadge(text: "Stripe test mode", systemImage: "testtube.2", tone: .warning)
                }
            }
        } footer: {
            if online.online != nil {
                Text(online.online?.testMode == true
                     ? "Test mode: card payments on this link are Stripe test payments, not real ones."
                     : "The QR code and link on the invoice open it online, where the customer can download it"
                        + (online.online?.canPay == true ? " and pay by card." : "."))
            }
        }
    }

    @ViewBuilder
    private func live(_ block: InvoiceOnline.Block, text: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Button(action: showQR) {
                Group {
                    if let qr { Image(uiImage: qr).interpolation(.none).resizable() } else { Color.white }
                }
                .frame(width: 88, height: 88)
                .padding(4)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Palette.hairline))
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("QR code printed on the invoice")
            .accessibilityHint("Shows it bigger")
            .accessibilityIdentifier("invoice.online.qr")
            VStack(alignment: .leading, spacing: 4) {
                Text(block.canPay ? "The customer can pay by card" : "View and download only").font(.wsHeadline)
                Text(text).font(.wsSubheadline).foregroundStyle(.secondaryText)
                Label(online.viewsText, systemImage: "eye").font(.wsFootnote).foregroundStyle(.secondaryText)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 4)
        .task(id: block.url) { qr = WebFormQRCode(text: block.url.absoluteString)?.image(size: 240) }
        CopyableRow(label: "Link (tap to copy)", value: block.url.absoluteString)
            .accessibilityIdentifier("invoice.online.copy")
        ShareLink(item: block.url, subject: Text("Invoice \(block.reference ?? "")")) {
            Label("Share link", systemImage: "square.and.arrow.up")
        }
        .frame(minHeight: 44)
        .accessibilityIdentifier("invoice.online.share")
        if canReset {
            Button("Reset link", systemImage: "arrow.clockwise", role: .destructive, action: reset)
                .frame(minHeight: 44)
                .help("Make a new link: the old one and printed QR codes stop working")
                .accessibilityIdentifier("invoice.online.reset")
        }
    }
}

/// The invoice's QR code, big enough to scan from the screen.
struct InvoiceQRSheet: View {
    let url: URL
    let number: String
    @Environment(\.dismiss) private var dismiss
    @State private var qr: UIImage?

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                Group {
                    if let qr { Image(uiImage: qr).interpolation(.none).resizable() } else { ProgressView() }
                }
                .frame(width: 260, height: 260)
                .padding(12)
                .background(Color.white, in: RoundedRectangle(cornerRadius: 10))
                .accessibilityLabel("QR code of invoice \(number)")
                Text("A phone camera pointed at this opens invoice \(number) online.")
                    .font(.wsSubheadline).foregroundStyle(.secondaryText).multilineTextAlignment(.center)
                Text(url.absoluteString).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                    .multilineTextAlignment(.center)
                ShareLink(item: url) { Label("Share link", systemImage: "square.and.arrow.up") }
                    .buttonStyle(.bordered)
            }
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .navigationTitle("QR code")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task { qr = WebFormQRCode(text: url.absoluteString)?.image(size: 600) }
        }
        .presentationDetents([.large])
        .wsMacSheetSize(width: 440, height: 560)
    }
}
