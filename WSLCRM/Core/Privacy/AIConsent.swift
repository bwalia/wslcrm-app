import Foundation

/// Asks before anything goes to an AI model (App Review 5.1.2(i): say where personal data goes, including to a
/// third-party AI, and get permission first). One choice per device: the person allows it from the card on
/// an AI screen (`AIConsentCard`) or from Profile › Privacy policy, and can turn it off there.
/// `APIClient.sendRaw` checks it before every AI request, so a screen that forgets to ask still can't send.
enum AIConsent {
    static let storageKey = "privacy.aiAllowed"

    static let explanation = "AI can answer questions, draft text and sort your records. When you use it, what you "
        + "type and the records it needs are sent to the AI service your workspace uses (Workstation's own, or a "
        + "provider such as Anthropic, OpenAI, Google or Mistral) to work out the answer. Nothing is sent until "
        + "you allow it, and you can turn this off any time in Profile › Privacy policy."

    static var isAllowed: Bool {
        get {
            #if DEBUG
            // The UI-test stub server answers AI routes itself; a test that needs the card says so.
            let arguments = ProcessInfo.processInfo.arguments
            if arguments.contains(UITestSupport.launchArgument), !arguments.contains("-UITestAskAIConsent") { return true }
            #endif
            return UserDefaults.standard.bool(forKey: storageKey)
        }
        set { UserDefaults.standard.set(newValue, forKey: storageKey) }
    }

    /// True for a request that makes OpsAPI send the person's content to a model. Every one is a POST; a GET
    /// only reads results. The list was taken from the server's model-calling routes (opsapi `lib/agent/llm`
    /// callers and the plugin APIs); a new AI request needs a line here, or it goes out without asking.
    static func isAIRequest(_ endpoint: Endpoint) -> Bool {
        guard endpoint.method == .post,
              aiPaths.contains(where: { endpoint.path.range(of: $0, options: .regularExpression) != nil }) else { return false }
        // The same path without a model: a ledger import of parsed rows (only a raw CSV is mapped by AI), a
        // Corporation Tax suggestion that asks for the rules only, and an invoice email check without the AI review.
        let body = endpoint.body.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        if endpoint.path.hasSuffix("/bank-transactions/import") { return body?["csv_content"] != nil }
        if endpoint.path.hasSuffix("/adjustments/suggest") { return body?["ai"] as? Bool == true }
        // The invoice email check reviews with AI unless told `ai: false` (exact checks only).
        if endpoint.path.hasSuffix("/email/check") { return body?["ai"] as? Bool != false }
        return true
    }

    /// Anchored on purpose: bare suffixes such as `/approve` or `/analyse` are also non-AI routes elsewhere.
    static let aiPaths: [String] = {
        let segment = "[^/]+"
        return [
            "^/api/chat/agent$",
            "^/api/v2/tax/(agent/sessions/\(segment)/message|extract(/bank-details)?|statements/process)$",
            "^/api/v2/accounting/(ai/(categorize|suggest-vat|vat-suggest|query)|bank-transactions/import)$",
            "^/api/v2/vat/transactions/(classify|\(segment)/receipt)$",
            "^/api/v2/crm/leads/\(segment)/(analyse|reply-draft)$",
            "^/api/v2/inbox/threads/\(segment)/draft$",
            "^/api/v2/forms/(generate|\(segment)/summary)$",
            "^/api/v2/ats/(kits/generate|interviews/\(segment)/evaluate)$",
            "^/api/v2/corporation-tax/periods/\(segment)/adjustments/suggest$",
            "^/api/v2/invoices/\(segment)/email/check$",
            "^/api/v2/ai-runner/(tasks/\(segment)/runs|runs/\(segment)/(retry|approve|turns)|runs/\(segment)/requests/\(segment)/decide)$",
            "^/api/v2/opsapi-marketing/templates/ai$",
            "^/api/v2/property-deals/(tasks/\(segment)/agent-run|deals/\(segment)/research|leads/\(segment)/(replies|follow-up))$",
            "^/api/v2/property-pa/(ask|captures/start)$",
            "^/api/v2/(voice/transcribe|portfoliolab/calls/\(segment)/transcript)$",
        ]
    }()
}
