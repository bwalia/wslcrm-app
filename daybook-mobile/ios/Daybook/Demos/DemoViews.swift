import SwiftUI

/// Every live demo, one tap each: no sign-in screen and nothing to type.
struct DemoListView: View {
    @Environment(DemoStore.self) private var demos

    var body: some View {
        List {
            if let problem = demos.problem {
                Section { TaxCallout(tone: .warning, systemImage: "wifi.slash") { Text(problem) } }
            }
            Section {
                ForEach(demos.list.demos) { demo in
                    Button { Task { await demos.open(demo) } } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(demo.title).font(.wsHeadline).foregroundStyle(.primary)
                                Text(demo.short).font(.wsSubheadline).foregroundStyle(.secondaryText)
                                    .multilineTextAlignment(.leading)
                            }
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").foregroundStyle(.secondaryText).accessibilityHidden(true)
                        }
                        .padding(.vertical, 6)
                    }
                    .accessibilityIdentifier("demo.\(demo.slug)")
                }
            } footer: {
                Text("Fictional people and businesses. You can look at everything and change nothing. "
                     + "The figures go back to the start every \(demos.list.resetMinutes) minutes.")
            }
        }
        .scrollContentBackground(.hidden)
        .brandCanvas()
        .navigationTitle("Explore a demo")
        .refreshable { await demos.refresh() }
    }
}

struct DemoRootView: View {
    let demo: DemoSession
    @Environment(DemoStore.self) private var demos

    var body: some View {
        VStack(spacing: 0) {
            StandingNotice(text: "Demo: nothing reaches HMRC’s live records", systemImage: "eyes") {
                Button("Leave") { demos.leave() }
                    .font(.wsFootnote.weight(.semibold))
                    .frame(minWidth: 44, minHeight: 44)
                    .accessibilityLabel("Leave the demo")
                    .accessibilityIdentifier("demo.leave")
            }
            switch demo.phase {
            case .opening:
                ProgressView("Opening \(demo.demo.title)…").controlSize(.large)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let error):
                VStack { InlineErrorRow(error: error) { Task { await demo.open() } }.brandCard(); Spacer() }
                    .padding()
            case .open:
                DaybookTabs().id(demo.generation)
            }
        }
        .background(Palette.canvas.ignoresSafeArea())
        .environment(\.demo, demo)
        .environment(\.services, demo.services)
        .environment(demo.session)
        .environment(demo.sync)
        .environment(demo.connectivity)
        .environment(demo.overview)
        .onChange(of: demo.session.phase) { _, phase in
            if phase == .signedOut { Task { await demo.reopenIfReset() } }
        }
    }
}

/// The demo's tour: one step at a time on Home, so it never covers the figures it is about.
struct DemoTourCard: View {
    let demo: Demo
    @State private var step = 0
    @State private var hidden = false

    var body: some View {
        if !hidden, demo.tour.indices.contains(step) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Step \(step + 1) of \(demo.tour.count)").font(.brandCaption).foregroundStyle(Palette.gold)
                    Spacer()
                    Button("Hide", systemImage: "xmark") { hidden = true }
                        .labelStyle(.iconOnly)
                        .frame(width: 44, height: 44)
                        .accessibilityLabel("Hide the tour")
                }
                Text(demo.tour[step]).font(.wsBody).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("tour.step")
                HStack {
                    if step > 0 { Button("Back") { step -= 1 }.frame(minHeight: 44) }
                    Spacer()
                    Button(step + 1 < demo.tour.count ? "Next" : "Done") {
                        if step + 1 < demo.tour.count { step += 1 } else { hidden = true }
                    }
                    .font(.wsHeadline)
                    .frame(minWidth: 44, minHeight: 44)
                    .accessibilityIdentifier("tour.next")
                }
            }
            .brandCard()
        }
    }
}
