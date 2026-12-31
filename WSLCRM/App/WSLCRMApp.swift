import SwiftUI

@main
struct WSLCRMApp: App {
    @UIApplicationDelegateAdaptor private var appDelegate: AppDelegate
    @State private var environment: AppEnvironment

    init() {
        let environment = AppEnvironment.live()
        _environment = State(initialValue: environment)
        #if !DAYBOOK
        // Siri can start the app with no window: the commands use this same environment.
        SiriSession.environment = environment
        #endif
        BrandFont.register()
        KeyboardBarGuard.installIfNeeded()
    }

    var body: some Scene {
        let environment = environment
        let appDelegate = appDelegate
        WindowGroup {
            AppRoot()
                .modifier(BrandBodyFont())
                .modifier(ThemeModifier())
                .environment(appDelegate.router)
                .environment(environment.push)
                .onAppear { appDelegate.push = environment.push }
                .environment(environment.session)
                .environment(environment.sync)
                .environment(environment.connectivity)
                .environment(environment.endpoint)
                .environment(\.services, environment.services)
        }
        .backgroundTask(.appRefresh(MyWorkRefresh.taskIdentifier)) {
            await environment.refreshMyWorkInBackground()
        }
        #if targetEnvironment(macCatalyst)
        .commands { MacCommands() }
        #endif
    }
}

/// The person's own session, or in Daybook the demo they opened over it.
private struct AppRoot: View {
    var body: some View {
        #if DAYBOOK
        DaybookRootView()
        #else
        RootView()
        #endif
    }
}

/// The brand's body face for every screen; styles that need another face set their own. With Bold
/// Text on (Settings › Accessibility) it steps up a weight, as the system font would.
private struct BrandBodyFont: ViewModifier {
    @Environment(\.legibilityWeight) private var legibilityWeight

    func body(content: Content) -> some View {
        content.font(legibilityWeight == .bold ? BrandFont.font(.semibold, size: 16, relativeTo: .body) : .brandBody)
    }
}
