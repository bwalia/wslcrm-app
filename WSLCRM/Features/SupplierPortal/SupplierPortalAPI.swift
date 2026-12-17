import Foundation

/// `/api/v2/supplier-portal/*` (the only routes a supplier login may call) and the agreement's public signing
/// routes, whose only credential is the signing link's token. Nothing here goes to the offline queue: a claim, a
/// signature or an email to a customer must never be sent later behind the person's back.
struct SupplierPortalAPI: Sendable {
    let client: APIClient

    private static let base = "/api/v2/supplier-portal"
    private static func lead(_ id: String, _ action: String = "") -> String { "\(base)/leads/\(id)\(action)" }

    func whoami() async throws -> SupplierIdentity {
        try await client.send(.get("\(Self.base)/whoami"), as: Envelope.Standard<SupplierIdentity>.self).data
    }

    func leads(_ tab: SupplierLeadTab) async throws -> SupplierLeadList {
        try await client.send(.get("\(Self.base)/leads", query: [URLQueryItem(name: "tab", value: tab.rawValue)]),
                              as: Envelope.Standard<SupplierLeadList>.self).data
    }

    func lead(_ id: String) async throws -> SupplierLead {
        try await client.send(.get(Self.lead(id)), as: Envelope.Standard<SupplierLead>.self).data
    }

    /// Holds the lead and makes the agreement to sign.
    func claim(_ id: String, _ body: SupplierClaimBody) async throws -> SupplierSignLink {
        try await client.send(.post(Self.lead(id, "/claim"), json: body), as: Envelope.Standard<SupplierSignLink>.self).data
    }

    /// A fresh link to this person's side of the agreement (the old one stops working).
    func signLink(_ id: String) async throws -> SupplierSignLink {
        try await client.send(.post(Self.lead(id, "/sign-link"), json: EmptyBody()),
                              as: Envelope.Standard<SupplierSignLink>.self).data
    }

    func accept(_ id: String) async throws -> SupplierLead {
        try await post(id, "/accept", EmptyBody())
    }

    func decline(_ id: String, reason: String?) async throws -> SupplierLead {
        struct Body: Encodable, Sendable { let reason: String? }
        return try await post(id, "/decline", Body(reason: reason))
    }

    func report(_ id: String, _ body: SupplierOutcomeBody) async throws -> SupplierLead {
        try await post(id, "/outcome", body)
    }

    func emailCustomer(_ id: String, subject: String, message: String) async throws -> SupplierLead {
        struct Body: Encodable, Sendable { let subject: String, message: String }
        return try await post(id, "/email-customer", Body(subject: subject, message: message))
    }

    func messageUs(_ id: String, message: String) async throws -> SupplierLead {
        struct Body: Encodable, Sendable { let message: String }
        return try await post(id, "/message-us", Body(message: message))
    }

    private func post(_ id: String, _ action: String, _ body: some Encodable & Sendable) async throws -> SupplierLead {
        try await client.send(.post(Self.lead(id, action), json: body), as: Envelope.Standard<SupplierLead>.self).data
    }

    // MARK: The agreement

    private static func sign(_ token: String, _ action: String = "") -> String {
        "/api/v2/public/contracts/sign/\(token)\(action)"
    }

    func agreement(_ token: String) async throws -> AgreementSigning {
        try await client.send(Endpoint.get(Self.sign(token)).publicAPI, as: Envelope.Standard<AgreementSigning>.self).data
    }

    func signAgreement(_ token: String, _ body: AgreementSignBody) async throws -> AgreementSigning {
        try await client.send(Endpoint.post(Self.sign(token), json: body).publicAPI,
                              as: Envelope.Standard<AgreementSigning>.self).data
    }

    func sendAgreementCode(_ token: String) async throws -> AgreementCodeSent {
        try await client.send(Endpoint.post(Self.sign(token, "/otp"), json: EmptyBody()).publicAPI,
                              as: Envelope.Standard<AgreementCodeSent>.self).data
    }

    func verifyAgreementCode(_ token: String, code: String) async throws -> AgreementSigning {
        try await client.send(Endpoint.post(Self.sign(token, "/otp/verify"), json: ["code": code]).publicAPI,
                              as: Envelope.Standard<AgreementSigning>.self).data
    }

    func signedAgreementPDF(_ token: String) async throws -> Data {
        try await client.sendRaw(Endpoint.get(Self.sign(token, "/pdf")).publicAPI).0
    }
}
