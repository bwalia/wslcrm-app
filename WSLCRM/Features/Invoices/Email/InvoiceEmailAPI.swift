import Foundation

/// Emailing an invoice and email signatures (opsapi `routes/invoice-emails.lua`). Sending, checking and previewing are
/// never queued for later: an email mustn't go out behind the person's back, so offline they simply fail and say so.
/// Writes are never retried by `APIClient`, so a lost answer can't send an email twice.
extension InvoicesAPI {
    /// The compose sheet's starting point. `template`: "builtin", a saved template's uuid, or nil for the default.
    func emailDraft(_ uuid: String, template: String? = nil) async throws -> InvoiceEmailDraft {
        var q = QueryBuilder()
        q.add("template", template)
        return try await envelope(.get("\(Self.base)/\(uuid)/email/draft", query: q.items))
    }

    func emailPreview(_ uuid: String, _ body: InvoiceEmailRequest) async throws -> InvoiceEmailPreview {
        try await envelope(.post("\(Self.base)/\(uuid)/email/preview", json: body))
    }

    /// The exact checks, the posted PDF and the AI review (which stops itself after about 22 s; reading the PDF takes
    /// 10 s at most), so it gets a minute.
    /// With AI not allowed (`AIConsent`) only the exact checks run (`ai: false`), so sending never waits on that choice.
    func emailCheck(_ uuid: String, _ body: InvoiceEmailRequest) async throws -> InvoiceEmailCheck {
        var body = body
        if !AIConsent.isAllowed { body.ai = false }
        var endpoint = Endpoint.post("\(Self.base)/\(uuid)/email/check", json: body)
        endpoint.timeout = 60
        return try await envelope(endpoint)
    }

    /// Needs invoices.update. A PDF can take a while to upload on a slow connection.
    func emailSend(_ uuid: String, _ body: InvoiceEmailRequest) async throws -> InvoiceEmailSent {
        var endpoint = Endpoint.post("\(Self.base)/\(uuid)/email/send", json: body)
        endpoint.timeout = 90
        return try await envelope(endpoint)
    }

    /// Every email of this invoice, newest first.
    func emailHistory(_ uuid: String) async throws -> [InvoiceEmailHistoryItem] {
        let list: LossyArray<InvoiceEmailHistoryItem> = try await envelope(.get("\(Self.base)/\(uuid)/emails"))
        return list.elements
    }

    /// Sends a failed email again, as it was written. `pdfBase64`: the PDF now (else the copy kept of the one that failed).
    func emailRetry(_ uuid: String, emailUuid: String, pdfBase64: String?) async throws -> InvoiceEmailSent {
        struct Body: Encodable, Sendable { let pdfBase64: String? }
        var endpoint = Endpoint.post("\(Self.base)/\(uuid)/emails/\(emailUuid)/retry", json: Body(pdfBase64: pdfBase64))
        endpoint.timeout = 90
        return try await envelope(endpoint)
    }

    /// The PDF an email attached, exactly as the customer got it (the copy kept in file storage).
    func emailCopy(_ uuid: String, emailUuid: String) async throws -> Data {
        var endpoint = Endpoint.get("\(Self.base)/\(uuid)/emails/\(emailUuid)/pdf")
        endpoint.headers["Accept"] = "application/pdf"
        let (data, _) = try await client.sendRaw(endpoint)
        guard data.starts(with: Data("%PDF".utf8)) else {
            throw ResourceService.problem(0, "The PDF couldn't be opened just now. Try again in a minute.")
        }
        return data
    }

    /// Saves this text as your signature (overrides the workspace's), or the workspace's (needs namespace.update).
    func saveEmailSignature(_ body: String, forWorkspace: Bool) async throws -> InvoiceEmailSignatures {
        struct Body: Encodable, Sendable { let body: String }
        return try await envelope(.put("/api/v2/email-signatures/\(forWorkspace ? "namespace" : "me")", json: Body(body: body)))
    }

    private func envelope<T: Decodable & Sendable>(_ endpoint: Endpoint) async throws -> T {
        try await client.send(endpoint, as: Envelope.Standard<T>.self).data
    }
}
