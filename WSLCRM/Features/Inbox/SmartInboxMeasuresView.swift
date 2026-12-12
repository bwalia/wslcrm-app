import Charts
import SwiftUI

/// How well the inbox is doing (opsapi lib/inbox/measures.lua): how much business mail is answered from OpsAPI,
/// how fast the first reply goes, enquiries lost to no reply (the target is none), how often people agreed with the
/// sorting, and what the AI cost. `inbox` read.
struct SmartInboxMeasuresView: View {
    @Environment(\.services) private var services
    @State private var days = 30
    @State private var measures: SmartInboxMeasures?
    @State private var loadError: APIError?

    var body: some View {
        List {
            Section {
                Picker("Over the last", selection: $days) {
                    Text("7 days").tag(7)
                    Text("30 days").tag(30)
                    Text("90 days").tag(90)
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("inbox.measures.days")
            }
            if let loadError, measures == nil {
                Section { InlineErrorRow(error: loadError) { Task { await load() } } }
            }
            if let m = measures {
                coverage(m)
                firstReply(m)
                lost(m)
                accuracy(m)
                cost(m)
            }
        }
        .overlay { if measures == nil, loadError == nil { SkeletonList(rows: 5) } }
        .navigationTitle("How the inbox is doing")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: days) { await load() }
        .wsRefreshable { await load() }
        .accessibilityIdentifier("inbox.measures")
    }

    // MARK: Sections

    private func coverage(_ m: SmartInboxMeasures) -> some View {
        Section {
            figure(SmartInboxMeasures.percent(m.coverage.rate) ?? "No replies yet",
                   m.coverage.replies == 0 ? "Nothing was answered in this time."
                       : "\(m.coverage.fromOpsapi) of \(m.coverage.replies) replies were sent from OpsAPI.")
        } header: {
            Text("Answered from OpsAPI")
        } footer: {
            Text("Replies sent straight from Gmail or Outlook count too, so this shows how much of the work happens here.")
        }
    }

    private func firstReply(_ m: SmartInboxMeasures) -> some View {
        Section {
            figure(m.firstReply.medianText?.trimmedOrNil ?? "No replies yet",
                   m.firstReply.count == 0 ? "No first replies in this time."
                       : "Half of first replies went quicker than this. \(m.firstReply.onTime) of \(m.firstReply.count) "
                           + "\(m.firstReply.onTime == 1 ? "was" : "were") on time.")
        } header: {
            Text("First reply")
        } footer: {
            if let target = m.firstReply.targetMinutes {
                Text("On time means within \(SmartInboxSettingsView.targetLabel(target)) for an enquiry, counting your working hours.")
            }
        }
    }

    @ViewBuilder
    private func lost(_ m: SmartInboxMeasures) -> some View {
        Section {
            figure(m.lost.count == 0 ? "None" : "\(m.lost.count)",
                   // Only the ones older than the cut-off count, so newer ones may still be waiting.
                   m.lost.count == 0 ? "None left without a reply for more than \(m.lost.afterDays) days."
                       : "\(m.lost.count == 1 ? "An enquiry" : "Enquiries") with no reply after \(m.lost.afterDays) days.",
                   tone: m.lost.count == 0 ? .success : .danger)
            ForEach(m.lost.examples) { example in
                NavigationLink(value: NativeScreenRoute(SmartInboxAPI.threadScreen(example.uuid))) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(example.subject?.trimmedOrNil ?? "An enquiry").font(.wsSubheadline)
                        Text([example.from?.trimmedOrNil, Formatters.relative(example.createdAt)].compactMap { $0 }
                            .joined(separator: " · "))
                            .font(.wsFootnote).foregroundStyle(.secondaryText)
                    }
                }
                .accessibilityIdentifier("inbox.measures.lost.\(example.uuid)")
            }
        } header: {
            Text("Enquiries lost to no reply")
        } footer: {
            Text(m.lost.count == 0 ? "The target is none." : "The target is none. Open one to answer it now.")
        }
    }

    private func accuracy(_ m: SmartInboxMeasures) -> some View {
        Section {
            figure(SmartInboxMeasures.percent(m.accuracy.rate) ?? "Not enough checked yet",
                   "People agreed with \(m.accuracy.agreed) and changed \(m.accuracy.changed) of the emails they checked.")
        } header: {
            Text("Sorting right")
        }
    }

    @ViewBuilder
    private func cost(_ m: SmartInboxMeasures) -> some View {
        Section {
            figure(SmartInboxMeasures.dollars(m.cost.total),
                   "\(m.cost.calls) AI \(m.cost.calls == 1 ? "call" : "calls"), \(m.cost.averagePerDay >= 0.01 ? "about " : "")"
                       + "\(SmartInboxMeasures.dollars(m.cost.averagePerDay)) a day.")
            let points = m.cost.perDay.compactMap { day in day.date.map { (date: $0, cost: day.cost, id: day.id) } }
            if !points.isEmpty {
                Chart(points, id: \.id) { point in
                    BarMark(x: .value("Day", point.date, unit: .day), y: .value("Cost ($)", point.cost))
                        .foregroundStyle(Color.accentColor)
                }
                .chartYAxis { AxisMarks(format: .currency(code: "USD").precision(.fractionLength(2))) }
                // The whole period chosen, in days: one day's spend alone would otherwise stretch into hours.
                .chartXScale(domain: chartDomain)
                .chartXAxis {
                    AxisMarks(values: chartTicks) { _ in
                        AxisGridLine()
                        AxisValueLabel(format: .dateTime.day().month(.abbreviated))
                    }
                }
                .frame(height: 160)
                .accessibilityLabel("AI cost each day")
            }
        } header: {
            Text("AI cost")
        } footer: {
            Text(m.cost.dailyCap > 0
                 ? "The daily budget is \(SmartInboxMeasures.dollars(m.cost.dailyCap)). After that, new emails wait for a person."
                 : "There’s no daily budget. Set one in Inbox settings.")
        }
    }

    /// From the first day of the chosen period to the end of today.
    private var chartDomain: ClosedRange<Date> {
        let calendar = Calendar.current
        let end = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: Date())) ?? Date()
        let start = calendar.date(byAdding: .day, value: -days, to: end) ?? end
        return start...end
    }

    /// A few dates inside the period, counting back from today (not today: its label sits on the edge and is cut off).
    private var chartTicks: [Date] {
        let calendar = Calendar.current
        let step = days <= 7 ? 2 : (days <= 30 ? 7 : 30)
        let last = calendar.startOfDay(for: Date())
        return stride(from: step, to: days, by: step).compactMap { calendar.date(byAdding: .day, value: -$0, to: last) }.reversed()
    }

    private func figure(_ value: String, _ text: String, tone: Tone? = nil) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(value)
                .font(.brandTitle)
                .foregroundStyle(tone?.textColor ?? Color(.label))
                .monospacedDigit()
            Text(text).font(.wsSubheadline).foregroundStyle(.secondaryText)
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .combine)
    }

    private func load() async {
        do {
            measures = try await services.inboxAPI().measures(days: days)
            loadError = nil
        } catch {
            let apiError = error.asAPIError
            if case .cancelled = apiError { return }
            loadError = apiError
        }
    }
}
