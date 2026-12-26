import SwiftUI

@main
struct DaybookApp: App {
    @UIApplicationDelegateAdaptor private var appDelegate: AppDelegate
    @State private var environment = DaybookApp.makeEnvironment()
    @State private var demos = DemoStore()

    init() { BrandFont.register() }

    var body: some Scene {
        let environment = environment
        let router = appDelegate.router
        WindowGroup {
            DaybookRootView()
                .font(.brandBody)
                .modifier(ThemeModifier())
                .environment(demos)
                .environment(router)
                .environment(environment.push)
                .environment(environment.session)
                .environment(environment.sync)
                .environment(environment.connectivity)
                .environment(environment.endpoint)
                .environment(\.services, environment.services)
        }
    }

    /// The person's own session. Demos never use it (`DemoSession`).
    private static func makeEnvironment() -> AppEnvironment {
        AppEnvironment(config: .fromBundle(),
                       session: APIClient.makeSession(),
                       tokenStore: KeychainTokenStore(keychain: KeychainStore(service: "uk.co.daybook.app")),
                       cacheDirectory: ResponseCache.defaultDirectory(),
                       queueFile: MutationQueue.defaultFileURL(),
                       defaults: .standard,
                       monitorConnectivity: true)
    }
}
