import XCTest
@testable import WSLCRM

/// App Review: nothing goes to an AI service before the person allows it (5.1.2(i)), and the privacy policy,
/// the permission strings and account deletion are in the app (5.1.1).
final class PrivacyTests: XCTestCase {
    override func tearDown() {
        UserDefaults.standard.removeObject(forKey: AIConsent.storageKey)
        super.tearDown()
    }

    private func post(_ path: String, _ body: [String: JSONValue]? = nil) -> Endpoint {
        var endpoint = Endpoint(.post, path)
        if let body { endpoint = endpoint.withJSON(JSONValue.object(body)) }
        return endpoint
    }

    func testEveryAIRequestIsRecognised() {
        let paths = [
            "/api/chat/agent",
            "/api/v2/tax/agent/sessions/s-1/message", "/api/v2/tax/extract", "/api/v2/tax/extract/bank-details",
            "/api/v2/tax/statements/process",
            "/api/v2/accounting/ai/categorize", "/api/v2/accounting/ai/suggest-vat", "/api/v2/accounting/ai/query",
            "/api/v2/vat/transactions/classify", "/api/v2/vat/transactions/t-1/receipt",
            "/api/v2/crm/leads/l-1/analyse", "/api/v2/crm/leads/l-1/reply-draft",
            "/api/v2/forms/generate", "/api/v2/forms/f-1/summary",
            "/api/v2/ats/kits/generate", "/api/v2/ats/interviews/i-1/evaluate",
            "/api/v2/invoices/inv-1/email/check",
            "/api/v2/ai-runner/tasks/t-1/runs", "/api/v2/ai-runner/runs/r-1/retry", "/api/v2/ai-runner/runs/r-1/approve",
            "/api/v2/ai-runner/runs/r-1/turns", "/api/v2/ai-runner/runs/r-1/requests/q-1/decide",
            "/api/v2/opsapi-marketing/templates/ai",
            "/api/v2/property-deals/tasks/t-1/agent-run", "/api/v2/property-deals/deals/d-1/research",
            "/api/v2/property-deals/leads/l-1/replies", "/api/v2/property-deals/leads/l-1/follow-up",
            "/api/v2/property-pa/ask", "/api/v2/property-pa/captures/start",
            "/api/v2/voice/transcribe", "/api/v2/portfoliolab/calls/c-1/transcript",
        ]
        for path in paths { XCTAssertTrue(AIConsent.isAIRequest(post(path)), path) }
        XCTAssertTrue(AIConsent.isAIRequest(post("/api/v2/accounting/bank-transactions/import", ["csv_content": .string("a,b")])))
        XCTAssertTrue(AIConsent.isAIRequest(post("/api/v2/corporation-tax/periods/p-1/adjustments/suggest", ["ai": .bool(true)])))
    }

    func testOtherRequestsAreNotAsked() {
        // Reads, AI settings, and routes that share a word with an AI route but call no model.
        XCTAssertFalse(AIConsent.isAIRequest(.get("/api/v2/accounting/ai/status")))
        XCTAssertFalse(AIConsent.isAIRequest(.get("/api/chat/agent/status")))
        for path in ["/api/v2/namespace/ai-providers", "/api/v2/namespace/ai-providers/p-1/test", "/api/v2/admin/ai-chain/test",
                     "/api/chat/agent/confirm", "/api/v2/tax/agent/sessions/s-1/confirm", "/api/v2/expenses/e-1/approve",
                     "/api/v2/opsapi-marketing/templates/analyse", "/api/v2/workforce/punch", "/auth/delete-account",
                     "/api/v2/ai-runner/runs/r-1/cancel", "/api/v2/crm/leads"] {
            XCTAssertFalse(AIConsent.isAIRequest(post(path)), path)
        }
        XCTAssertFalse(AIConsent.isAIRequest(post("/api/v2/accounting/bank-transactions/import", ["transactions": .array([])])),
                       "parsed rows: no model")
        XCTAssertFalse(AIConsent.isAIRequest(post("/api/v2/corporation-tax/periods/p-1/adjustments/suggest", ["ai": .bool(false)])),
                       "rules only: no model")
        XCTAssertFalse(AIConsent.isAIRequest(post("/api/v2/invoices/inv-1/email/check", ["ai": .bool(false)])),
                       "the exact checks alone: no model")
    }

    func testAnAIRequestIsNotSentUntilAllowed() async throws {
        let seen = Requests()
        let client = APIClient(baseURL: URL(string: "https://api.test")!, session: StubURLProtocol.session { request in
            seen.add(request)
            return .json(200, #"{"success":true,"data":{}}"#)
        }, tokenStore: InMemoryTokenStore(AuthTokens(accessToken: "a", refreshToken: "r")), sleep: { _ in })
        await client.setNamespace("ns")
        let ask = post("/api/v2/property-pa/ask", ["question": .string("Who owns 12 High St?")])

        AIConsent.isAllowed = false
        do {
            _ = try await client.sendRaw(ask)
            XCTFail("sent without permission")
        } catch let error as APIError {
            guard case .aiNotAllowed = error else { return XCTFail("\(error)") }
            XCTAssertTrue(error.localizedDescription.contains("nothing was sent"))
        }
        XCTAssertTrue(seen.all.isEmpty, "nothing left the phone")
        _ = try await client.sendRaw(.get("/api/v2/workforce/me"))
        XCTAssertEqual(seen.all.count, 1, "everything else still works")

        AIConsent.isAllowed = true
        _ = try await client.sendRaw(ask)
        XCTAssertEqual(seen.all.last?.url?.path, "/api/v2/property-pa/ask")
    }

    func testTheAppSaysWhatItCollectsAndWhereToDeleteTheAccount() throws {
        let info = Bundle.main.infoDictionary ?? [:]
        for key in ["NSCameraUsageDescription", "NSPhotoLibraryUsageDescription", "NSPhotoLibraryAddUsageDescription",
                    "NSMicrophoneUsageDescription", "NSSpeechRecognitionUsageDescription", "NSLocationWhenInUseUsageDescription"] {
            XCTAssertFalse((info[key] as? String ?? "").isEmpty, "\(key) missing: iOS closes the app when it's needed")
        }
        #if DAYBOOK
        let (policy, email) = ("daybook.co.uk/privacy/", "hello@daybook.co.uk")
        #else
        let (policy, email) = ("workstation.co.uk/en/privacy-policy", "privacy@workstation.co.uk")
        #endif
        XCTAssertEqual(Brand.house.privacyPolicy, policy)
        XCTAssertEqual(Brand.house.privacyEmail, email)
        XCTAssertTrue(AccountDeleteView.eraseAdvice.contains(email), "no dead-end \"contact support\"")

        let manifest = try XCTUnwrap(Bundle.main.url(forResource: "PrivacyInfo", withExtension: "xcprivacy"))
        let text = try String(contentsOf: manifest, encoding: .utf8)
        for kind in ["PreciseLocation", "DeviceID", "UserID", "AudioData", "OtherFinancialInfo", "Health", "ProductInteraction"] {
            XCTAssertTrue(text.contains("NSPrivacyCollectedDataType\(kind)<"), kind)
        }
    }
}
