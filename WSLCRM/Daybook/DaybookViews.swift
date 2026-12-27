import SwiftUI

/// The usual tab bar: the two returns, then the first of these the workspace has.
enum DaybookTabs {
    static let usual: [TabPin] = ["tax_file", "tax_vat", "invoices", "accounting", "tax_transactions"].map { .app($0) }
}

/// The person's own session, or the demo they opened over it. Their session carries on underneath.
struct DaybookRootView: View {
    @State private var demos = DemoStore.shared
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        ZStack {
            // Kept alive under a demo, so it still locks after five minutes away.
            RootView()
                .opacity(demos.current == nil ? 1 : 0)
                .accessibilityHidden(demos.current != nil)
                .allowsHitTesting(demos.current == nil)
            if let demo = demos.current { DemoRootView(demo: demo) }
        }
        .task { await demos.refresh() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active, let demo = demos.current { Task { await demo.reopenIfReset() } }
        }
    }
}

// MARK: - Ways in

/// On the sign-in screen: look around before having an account.
struct DaybookExploreCard: View {
    @State private var showing: DaybookLearn?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("See how it works").font(.brandTitle).accessibilityAddTraits(.isHeader)
            Text("Fictional people and businesses with a full year of books. No account needed.")
                .font(.wsSubheadline).foregroundStyle(.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            Button { showing = .demos } label: { Label("Explore a demo", systemImage: "eyes") }
                .buttonStyle(.large(fill: true))
                .accessibilityIdentifier("welcome.demos")
            Button { showing = .videos } label: { Label("Watch the videos", systemImage: "play.rectangle") }
                .buttonStyle(.large(prominent: false, fill: true))
                .accessibilityIdentifier("welcome.videos")
        }
        .brandCard(padding: 22, radius: 26)
        .sheet(item: $showing) { DaybookLearnSheet(what: $0) }
    }
}

/// The same two, for someone already signed in (Home › your picture).
struct DaybookLearnSection: View {
    @State private var demos = DemoStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var showing: DaybookLearn?

    var body: some View {
        Section("See how it works") {
            if demos.current == nil {
                Button { showing = .demos } label: { Label("Explore a demo", systemImage: "eyes") }
                    .accessibilityIdentifier("more.demos")
            }
            Button { showing = .videos } label: { Label("Videos", systemImage: "play.rectangle") }
                .accessibilityIdentifier("more.videos")
        }
        .sheet(item: $showing) { DaybookLearnSheet(what: $0) }
        // A demo opens over everything: put the profile away too.
        .onChange(of: demos.current?.demo.slug) { _, slug in if slug != nil { dismiss() } }
    }
}

enum DaybookLearn: String, Identifiable {
    case demos, videos
    var id: String { rawValue }
}

struct DaybookLearnSheet: View {
    let what: DaybookLearn
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                switch what {
                case .demos: DemoListView()
                case .videos: VideoListView()
                }
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}

// MARK: - Demos

/// Every live demo, one tap each: no sign-in screen and nothing to type.
struct DemoListView: View {
    @State private var demos = DemoStore.shared
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            if let problem = demos.problem {
                Section { TaxCallout(tone: .warning, systemImage: "wifi.slash") { Text(problem) } }
            }
            Section {
                ForEach(demos.list.demos) { demo in
                    Button {
                        Task { await demos.open(demo) }
                    } label: {
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(demo.title).font(.wsHeadline).foregroundStyle(.primary)
                                Text(demo.short).font(.wsSubheadline).foregroundStyle(.secondaryText)
                            }
                            .multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                            Image(systemName: "chevron.right").foregroundStyle(.secondaryText).accessibilityHidden(true)
                        }
                        .padding(.vertical, 6)
                    }
                    .accessibilityIdentifier("demo.\(demo.slug)")
                }
            } footer: {
                Text("You can look at everything and change nothing. The figures go back to the start every "
                     + "\(demos.list.resetMinutes) minutes.")
            }
        }
        .scrollContentBackground(.hidden)
        .brandCanvas()
        .navigationTitle("Explore a demo")
        .navigationBarTitleDisplayMode(.inline)
        .refreshable { await demos.refresh() }
        // The demo opens over everything, so this sheet has done its job.
        .onChange(of: demos.current?.demo.slug) { _, slug in if slug != nil { dismiss() } }
    }
}

struct DemoRootView: View {
    let demo: DemoSession
    @State private var showingTour = false

    var body: some View {
        VStack(spacing: 0) {
            banner
            switch demo.phase {
            case .opening:
                ProgressView("Opening \(demo.demo.title)…").controlSize(.large)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            case .failed(let error):
                VStack { InlineErrorRow(error: error) { Task { await demo.open() } }.brandCard(); Spacer() }
                    .padding()
            case .open:
                MainTabView().id("\(demo.generation).\(demo.session.workspaceGeneration)")
            }
        }
        .background(Palette.canvas.ignoresSafeArea())
        .sheet(isPresented: $showingTour) { DemoTourView(demo: demo.demo).modifier(DemoEnvironment(demo: demo)) }
        .modifier(DemoEnvironment(demo: demo))
        .onChange(of: demo.generation) { _, generation in if generation == 1 { showingTour = true } }
        .onChange(of: demo.session.phase) { _, phase in
            guard phase == .signedOut else { return }
            // Signed out by the half-hourly reset: open it again. Signed out on purpose: that's leaving.
            if demo.session.signedOutReason == nil { DemoStore.shared.leave() } else { Task { await demo.reopenIfReset() } }
        }
    }

    /// Always at the top while a demo is open.
    private var banner: some View {
        HStack(spacing: 4) {
            Label("Demo: nothing reaches HMRC’s live records", systemImage: "eyes")
                .font(.wsFootnote.weight(.semibold))
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("demo.banner")
            Button("Tour") { showingTour = true }
                .frame(minWidth: 52, minHeight: 44)
                .accessibilityLabel("What to look at in this demo")
                .accessibilityIdentifier("demo.tour")
            Button("Leave") { DemoStore.shared.leave() }
                .frame(minWidth: 52, minHeight: 44)
                .accessibilityLabel("Leave the demo")
                .accessibilityIdentifier("demo.leave")
        }
        .font(.wsFootnote.weight(.semibold))
        .foregroundStyle(Palette.gold)
        .tint(Palette.gold)
        .padding(.horizontal, 16)
        .background(Palette.goldTint.ignoresSafeArea(edges: .top))
    }
}

/// Points the shared screens at the demo's own sign-in and server.
private struct DemoEnvironment: ViewModifier {
    let demo: DemoSession

    func body(content: Content) -> some View {
        content
            .environment(\.services, demo.services)
            .environment(demo.session)
            .environment(demo.sync)
            .environment(demo.connectivity)
    }
}

/// What to look at in this demo. Each step opens the app's own screen for it.
struct DemoTourView: View {
    let demo: Demo
    @Environment(SessionStore.self) private var session
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let catalog = AppCatalog(menu: session.menu)
        NavigationStack {
            List {
                Section {
                    Text(demo.short).font(.wsBody)
                }
                Section("What to look at") {
                    ForEach(Array(DemoStep.steps(for: demo).enumerated()), id: \.offset) { index, step in
                        if let entry = step.opens.flatMap({ catalog.entry(forKey: $0) }) {
                            AppEntryLink(entry: entry) { row(index, step.text, entry.name) }
                        } else {
                            row(index, step.text, nil)
                        }
                    }
                }
                Section {
                    NavigationLink("Watch the videos") { VideoListView() }
                        .accessibilityIdentifier("tour.videos")
                }
            }
            .scrollContentBackground(.hidden)
            .brandCanvas()
            .withAppDestinations()
            .navigationTitle(demo.workspace)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Look around") { dismiss() }.accessibilityIdentifier("tour.done")
                }
            }
        }
    }

    private func row(_ index: Int, _ text: String, _ screen: String?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(index + 1). \(text)").font(.wsBody).foregroundStyle(.primary)
            if let screen { Text("Open \(screen)").font(.brandCaption).foregroundStyle(.tint) }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 4)
    }
}
