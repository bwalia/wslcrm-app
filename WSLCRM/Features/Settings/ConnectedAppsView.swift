import SwiftUI

/// Settings → Connected apps. Snazzy Pro (call notes on the Mac) is connected with a one-time code shown here, so
/// nobody types their password into it; its notes, next step and transcript then go onto the lead's meeting.
/// Each connected app can be disconnected (its key stops working at once).
struct ConnectedAppsView: View {
    @Environment(\.services) private var services
    @Environment(\.openURL) private var openURL
    @State private var apps: LoadState<[ConnectedApp]> = .idle
    @State private var code: AppLinkCode?
    @State private var codeIssuedAt = Date()
    @State private var making = false
    @State private var copied = false
    @State private var error: APIError?
    /// Plain words for something that isn't an error from the server (Snazzy Pro isn't on this device).
    @State private var hint: String?
    @State private var notice: String?
    /// The app asking "Disconnect it?" in its own row (no pop-up).
    @State private var confirming: String?
    @State private var removing: String?

    var body: some View {
        Form {
            Section {
                if let code {
                    codeCard(code)
                } else {
                    Button {
                        Task { await makeCode() }
                    } label: {
                        Label(making ? "Getting a code…" : "Connect Snazzy Pro", systemImage: "link.badge.plus")
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    }
                    .disabled(making)
                    .accessibilityIdentifier("connectedApps.connect")
                }
            } header: {
                Text("Snazzy Pro")
            } footer: {
                Text("Snazzy Pro takes notes in your calls. Connect it once, and the summary, the next step and the "
                     + "transcript go onto the lead's meeting by themselves. You never type your password into it.")
            }
            if let notice {
                Section {
                    Label(notice, systemImage: "checkmark.circle.fill").foregroundStyle(Tone.success.textColor)
                }
            }
            if let hint {
                Section {
                    Label(hint, systemImage: "info.circle").foregroundStyle(Tone.warning.textColor)
                }
            }
            if let error { Section { InlineErrorRow(error: error) } }
            Section {
                switch apps {
                case .idle, .loading:
                    ProgressView().frame(maxWidth: .infinity)
                case .failed(let failure):
                    InlineErrorRow(error: failure)
                    Button("Try again") { Task { await load() } }
                case .loaded(let list):
                    if list.isEmpty {
                        Text("Nothing is connected yet.").foregroundStyle(.secondaryText)
                    }
                    ForEach(list) { app in row(app) }
                }
            } header: {
                Text("Connected")
            } footer: {
                Text("Disconnecting stops that app straight away. You can connect it again with a new code.")
            }
        }
        .navigationTitle("Connected apps")
        .navigationBarTitleDisplayMode(.inline)
        .accessibilityIdentifier("connectedApps")
        .task { await load() }
        .refreshable { await load() }
        // While a code is showing, look for the app to appear, then say so.
        .task(id: code?.code) { await watchForConnection() }
    }

    // MARK: The code

    @ViewBuilder
    private func codeCard(_ code: AppLinkCode) -> some View {
        VStack(spacing: 12) {
            // The same steps, in the same words, as the web page and Snazzy Pro itself.
            Text("On your Mac, open Snazzy Pro, then Settings → WSL CRM. Type this code and press Connect.")
                .font(.wsSubheadline)
                .foregroundStyle(.secondaryText)
                .multilineTextAlignment(.center)
            Text(code.code)
                .font(.system(size: 40, weight: .bold, design: .monospaced))
                .minimumScaleFactor(0.5)
                .lineLimit(1)
                .textSelection(.enabled)
                .accessibilityLabel("Code \(code.code.map(String.init).joined(separator: " "))")
                .accessibilityIdentifier("connectedApps.code")
            TimelineView(.periodic(from: .now, by: 15)) { context in
                Text(Self.expiryText(code.expiresAt, now: context.date))
                    .font(.wsCaption)
                    .foregroundStyle(.secondaryText)
            }
            HStack(spacing: 12) {
                Button(copied ? "Copied" : "Copy the code", systemImage: copied ? "checkmark" : "doc.on.doc") {
                    UIPasteboard.general.string = code.code
                    copied = true
                }
                .accessibilityIdentifier("connectedApps.copy")
                if let link = code.link {
                    Button("Open Snazzy Pro", systemImage: "arrow.up.forward.app") { open(link) }
                        .accessibilityIdentifier("connectedApps.open")
                }
            }
            .buttonStyle(.bordered)
            Button("Get a new code") { Task { await makeCode() } }
                .buttonStyle(.borderless)
                .font(.wsSubheadline)
                .disabled(making)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
    }

    /// "Works for 9 more minutes, once." / "This code has run out. Get a new one."
    static func expiryText(_ expiresAt: Date?, now: Date = Date()) -> String {
        guard let expiresAt else { return "Works once, for 10 minutes." }
        let seconds = expiresAt.timeIntervalSince(now)
        if seconds <= 0 { return "This code has run out. Get a new one." }
        let minutes = Int((seconds / 60).rounded(.up))
        return minutes <= 1 ? "Works for about a minute more, once." : "Works for \(minutes) more minutes, once."
    }

    private func open(_ link: URL) {
        hint = nil
        openURL(link) { opened in
            if !opened {
                hint = "Snazzy Pro isn't on this device. Open it on your Mac and type the code there."
            }
        }
    }

    // MARK: The list

    @ViewBuilder
    private func row(_ app: ConnectedApp) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(app.name, systemImage: app.app == "snazzy" ? "waveform" : "app.connected.to.app.below.fill")
                .font(.wsBody)
            Text(Self.usedText(app)).font(.wsCaption).foregroundStyle(.secondaryText)
            if confirming == app.uuid {
                Text("Disconnect it? It stops sending notes straight away.").font(.wsSubheadline)
                HStack(spacing: 16) {
                    Button(removing == app.uuid ? "Disconnecting…" : "Disconnect", role: .destructive) {
                        Task { await disconnect(app) }
                    }
                    .disabled(removing != nil)
                    .accessibilityIdentifier("connectedApps.confirmDisconnect")
                    Button("Keep it") { confirming = nil }
                }
                .buttonStyle(.borderless)
                .frame(minHeight: 36)
            } else {
                Button("Disconnect", role: .destructive) { confirming = app.uuid }
                    .buttonStyle(.borderless)
                    .frame(minHeight: 36)
                    .accessibilityIdentifier("connectedApps.disconnect.\(app.uuid)")
            }
        }
        .padding(.vertical, 2)
    }

    static func usedText(_ app: ConnectedApp) -> String {
        let used = app.lastUsedAt.flatMap { Formatters.day($0) }.map { "Last used \($0)" } ?? "Not used yet"
        let since = app.createdAt.flatMap { Formatters.day($0) }.map { " · connected \($0)" } ?? ""
        return used + since
    }

    // MARK: Work

    private func load() async {
        if apps.value == nil { apps = .loading }
        do {
            apps = .loaded(try await services.leads.appLinks())
        } catch {
            if apps.value == nil { apps = .failed(error.asAPIError) } else { self.error = error.asAPIError }
        }
    }

    private func makeCode() async {
        making = true
        defer { making = false }
        error = nil
        hint = nil
        notice = nil
        do {
            code = try await services.leads.createAppLink(app: "snazzy")
            codeIssuedAt = Date()
            copied = false
        } catch {
            self.error = error.asAPIError
        }
    }

    private func disconnect(_ app: ConnectedApp) async {
        removing = app.uuid
        defer { removing = nil }
        do {
            try await services.leads.deleteAppLink(app.uuid)
            confirming = nil
            error = nil
            notice = "\(app.name) is disconnected."
            if case .loaded(let list) = apps { apps = .loaded(list.filter { $0.uuid != app.uuid }) }
            await load()
        } catch {
            self.error = error.asAPIError
        }
    }

    /// Every 5 seconds while the code works: once Snazzy Pro has used it, the code goes and the app shows in the list.
    private func watchForConnection() async {
        // Without the list as it was, an app already connected would look new.
        guard let code, let before = apps.value else { return }
        let known = Set(before.map(\.uuid))
        let since = codeIssuedAt.addingTimeInterval(-60)
        while !Task.isCancelled, (code.expiresAt ?? .distantFuture) > Date() {
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled, let list = try? await services.leads.appLinks() else { continue }
            apps = .loaded(list)
            if let new = Self.newlyConnected(list, known: known, since: since) {
                self.code = nil
                notice = "\(new.name) is connected. Its notes will show on your leads' meetings."
                return
            }
        }
    }

    /// The app that used the code: one not in the list before, or one connected again since the code was made.
    static func newlyConnected(_ list: [ConnectedApp], known: Set<String>, since: Date) -> ConnectedApp? {
        list.first { !known.contains($0.uuid) || ($0.createdAt ?? .distantPast) > since }
    }
}
