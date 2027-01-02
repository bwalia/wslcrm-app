import SwiftUI

/// What one supplier and staff said about a Set, in order. actions: what staff may do with one.
struct SetCommentRow<Actions: View>: View {
    let comment: SetComment
    let fallbackName: String
    @ViewBuilder var actions: Actions

    init(comment: SetComment, fallbackName: String, @ViewBuilder actions: () -> Actions = { EmptyView() }) {
        self.comment = comment
        self.fallbackName = fallbackName
        self.actions = actions()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text([comment.by?.trimmedOrNil ?? fallbackName, Formatters.dateTime(comment.at)].compactMap { $0 }.joined(separator: ", "))
                .font(.wsFootnote).foregroundStyle(.secondaryText)
            if comment.kind != .comment || comment.product != nil {
                Text([comment.kind == .comment ? nil : comment.kind.title, comment.product].compactMap { $0 }.joined(separator: " · "))
                    .font(.wsFootnote.weight(.semibold))
            }
            Text(comment.body).font(.wsBody)
            if let shown = comment.shownText {
                Text("The customer reads: “\(shown)” \(comment.answer.map { "They said \($0)." } ?? "No answer yet.")")
                    .font(.wsFootnote).foregroundStyle(.secondaryText)
            }
            actions
        }
        .padding(.vertical, 2)
    }
}

/// A Set a supplier made, with what it has in it. total: what the amount is called.
struct SetOfferSummary: View {
    let offer: SetOffer
    let totalLabel: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(offer.title).font(.wsHeadline)
            StatusBadge(text: offer.status.title, systemImage: offer.status.systemImage, tone: offer.status.tone)
            if let note = offer.note?.trimmedOrNil { Text(note).font(.wsSubheadline) }
            ForEach(Array(offer.lines.enumerated()), id: \.offset) { _, line in
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(line.qty) × \(line.name)").font(.wsSubheadline)
                        if let options = SetOption.summary(line.options) { Text(options).font(.wsFootnote).foregroundStyle(.secondaryText) }
                    }
                    Spacer(minLength: 12)
                    Text(ShopMoney.format(line.unitPriceMinor, currency: offer.currency) ?? "").font(.wsSubheadline).monospacedDigit()
                }
            }
            LabeledContent(totalLabel) { Text(ShopMoney.format(offer.totalMinor, currency: offer.currency) ?? "").monospacedDigit().bold() }
                .font(.wsSubheadline)
        }
        .padding(.vertical, 4)
    }
}

/// A labelled field in a form's row, for a number a person types.
struct SetNumberField: View {
    let label: String
    let prompt: String
    @Binding var text: String
    var decimal = true
    let id: String

    var body: some View {
        HStack(spacing: 12) {
            Text(label).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            TextField(prompt, text: $text)
                .frame(maxWidth: 130)
                .keyboardType(decimal ? .decimalPad : .numberPad)
                .multilineTextAlignment(.trailing)
                .accessibilityLabel(label)
                .accessibilityIdentifier(id)
        }
    }
}

/// Runs one change at a time and keeps what went wrong, for a screen's buttons.
@MainActor
@Observable
final class SetAction {
    private(set) var busy = false
    var error: APIError?
    var done: String?

    /// True when it worked.
    @discardableResult
    func run(_ saying: String? = nil, _ work: () async throws -> Void) async -> Bool {
        guard !busy else { return false }
        busy = true
        error = nil
        done = nil
        defer { busy = false }
        do {
            try await work()
            done = saying
            return true
        } catch {
            let problem = error.asAPIError
            if case .cancelled = problem { return false }
            self.error = problem
            return false
        }
    }
}

/// "Prices sent", above the bottom edge, until the next thing happens or a few seconds pass.
struct SetDoneBanner: View {
    let action: SetAction

    var body: some View {
        if let done = action.done {
            Label(done, systemImage: "checkmark.circle.fill")
                .font(.wsSubheadline.weight(.semibold))
                .foregroundStyle(Tone.success.textColor)
                .padding(.horizontal, 16).padding(.vertical, 10)
                .background(.regularMaterial, in: Capsule())
                .padding(.bottom, 8)
                .allowsHitTesting(false)
                .accessibilityIdentifier("sets.done")
                .task(id: done) {
                    AccessibilityNotification.Announcement(done).post()
                    try? await Task.sleep(for: .seconds(4))
                    if !Task.isCancelled { action.done = nil }
                }
        }
    }
}
