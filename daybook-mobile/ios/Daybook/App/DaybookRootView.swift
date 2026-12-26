import SwiftUI

/// Chooses between an open demo and the person's own session, locks after five minutes away, and
/// covers the screen whenever the app isn't in front, so figures don't show in the app switcher.
struct DaybookRootView: View {
    static let lockAfter: TimeInterval = 300

    @Environment(DemoStore.self) private var demos
    @Environment(SessionStore.self) private var session
    @Environment(\.scenePhase) private var scenePhase
    @State private var leftAt: Date?

    var body: some View {
        ZStack {
            if let demo = demos.current {
                DemoRootView(demo: demo)
            } else {
                ownSession
            }
            if scenePhase != .active { PrivacyCover() }
        }
        .task { await session.restore() }
        .task { await demos.refresh() }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .background: leftAt = Date()
            case .active:
                if Self.shouldLock(leftAt: leftAt) { session.lockIfEnabled() }
                leftAt = nil
                if let demo = demos.current { Task { await demo.reopenIfReset() } }
            default: break
            }
        }
    }

    static func shouldLock(leftAt: Date?, now: Date = Date()) -> Bool {
        leftAt.map { now.timeIntervalSince($0) >= lockAfter } ?? false
    }

    @ViewBuilder private var ownSession: some View {
        switch session.phase {
        case .restoring: ProgressView("Loading…").controlSize(.large)
        case .signedOut: WelcomeView()
        case .twoFactor(let challenge): TwoFactorView(challenge: challenge)
        case .locked: LockedView()
        case .choosingWorkspace: NavigationStack { WorkspacePickerView(isInitialChoice: true) }
        case .signedIn: OwnWorkspaceView().id(session.workspaceGeneration)
        case .unreachable: UnreachableView()
        }
    }
}

private struct PrivacyCover: View {
    var body: some View {
        Palette.navy.ignoresSafeArea()
            .overlay { BrandMark(size: 72) }
            .accessibilityHidden(true)
    }
}

/// The signed-in person's own workspace.
private struct OwnWorkspaceView: View {
    @Environment(SessionStore.self) private var session
    @Environment(\.services) private var services
    @State private var overview = Overview()

    var body: some View {
        VStack(spacing: 0) {
            if overview.hmrcIsTest {
                StandingNotice(text: "Test: nothing reaches HMRC’s live records", systemImage: "testtube.2")
            }
            DaybookTabs()
        }
        .environment(overview)
        .task { await overview.load(services: services, session: session) }
    }
}

/// The strip that stays at the top of every screen while nothing can reach HMRC's live records.
struct StandingNotice<Trailing: View>: View {
    let text: String
    let systemImage: String
    @ViewBuilder var trailing: Trailing

    init(text: String, systemImage: String, @ViewBuilder trailing: () -> Trailing) {
        self.text = text
        self.systemImage = systemImage
        self.trailing = trailing()
    }

    var body: some View {
        HStack(spacing: 10) {
            Label(text, systemImage: systemImage)
                .font(.wsFootnote)
                .foregroundStyle(Palette.gold)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("notice.hmrc")
            trailing
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 6)
        .background(Palette.goldTint.ignoresSafeArea(edges: .top))
    }
}

extension StandingNotice where Trailing == EmptyView {
    init(text: String, systemImage: String) { self.init(text: text, systemImage: systemImage) { EmptyView() } }
}
