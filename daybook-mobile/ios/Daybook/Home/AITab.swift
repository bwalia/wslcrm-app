import SwiftUI

/// The AI Accountant. Nothing is sent to the AI until the person has read who it goes to and agreed.
struct AITab: View {
    @Environment(\.demo) private var demo
    @AppStorage(AIConsent.storageKey) private var allowed = false

    var body: some View {
        if demo != nil {
            DemoAIView()
        } else if allowed {
            TaxAgentChatView()
        } else {
            AIConsentView()
        }
    }
}

struct AIConsentView: View {
    @AppStorage(AIConsent.storageKey) private var allowed = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("Before you use the AI").font(.brandTitle).accessibilityAddTraits(.isHeader)
                Text("Daybook’s AI uses Google Gemini. When you ask it something, or have it sort your statements, what you type "
                     + "and the records it needs are sent to Google to work out the answer.")
                Text("It suggests and explains. It can’t file a return or send anything to HMRC: only you can sign.")
                Text("You can turn this off at any time in More.")
                Button("Agree and continue") { allowed = true }
                    .buttonStyle(.large(fill: true))
                    .accessibilityIdentifier("ai.agree")
                Text("If you’d rather not, the rest of Daybook works without it.")
                    .font(.wsFootnote).foregroundStyle(.secondaryText)
            }
            .font(.wsBody)
            .padding(20)
        }
        .brandCanvas()
        .navigationTitle("AI Accountant")
    }
}

/// In a demo the sign-in is shared, so a chat would be read by the next visitor. This shows what
/// the AI has already done to these books instead.
private struct DemoAIView: View {
    @Environment(Overview.self) private var overview

    var body: some View {
        List {
            if let books = overview.books {
                Section("What the AI did") {
                    TaxAmountRow(label: "Lines sorted", value: books.string("classified_transactions") ?? "0")
                    TaxAmountRow(label: "Left for a person to check", value: "\(overview.flagged.count)")
                }
            }
            Section("Lines it wasn’t sure about") { FlaggedLines(rows: overview.flagged) }
            Section {
                ScreenRow("tax.transactions", "Every line and its reason", "All the AI’s choices for these books", "sparkles")
            } footer: {
                Text("Everyone looking at this demo shares one sign-in, so asking your own questions needs your own account.")
            }
        }
        .daybookList("AI Accountant")
    }
}
