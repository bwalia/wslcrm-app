import SwiftUI
import UIKit

// MARK: - Short links

/// The workspace's short links (web `/dashboard/short-links`): your own, or everyone's with the Short links permission,
/// with how often each was opened; copy, share or delete one, or shorten a link by hand.
struct ShortLinksView: View {
    @Environment(\.services) private var services
    @Environment(SessionStore.self) private var session
    @State private var state: LoadState<ShortLinksPage> = .idle
    @State private var search = ""
    @State private var feedback: Feedback = .none
    @State private var dashboard: URL?
    @State private var creating = false
    @State private var deleting: ShortLink?

    private var api: ShortLinksAPI { ShortLinksAPI(services) }

    var body: some View {
        List {
            FeedbackSection(feedback: feedback)
            switch state {
            case .idle, .loading:
                Section { ForEach(0..<4, id: \.self) { _ in ShortLinkRowSkeleton() } }
            case .failed(let error):
                Section { InlineErrorRow(error: error) { Task { await load() } } }
            case .loaded(let page) where page.links.isEmpty:
                Section { empty }
                if !page.everyone { Section { scopeNote } }
            case .loaded(let page):
                Section {
                    ForEach(page.links) { row($0) }
                } header: {
                    Text(Self.count(page))
                } footer: {
                    if !page.everyone { scopeNote }
                }
            }
        }
        .wsDetailList()
        .navigationTitle("Short links")
        .searchable(text: $search, prompt: "Search links")
        .wsRefreshable { await load() }
        .task(id: search) {
            if !search.isEmpty { try? await Task.sleep(for: .milliseconds(300)) }
            guard !Task.isCancelled else { return }
            if dashboard == nil { dashboard = DashboardURL.forAPI(await services.client.currentBaseURL) }
            await load()
        }
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { creating = true } label: { Label("Shorten a link", systemImage: "plus") }
                    .help("Make a short link to a form, a booking or billing page, or a dashboard page")
                    .accessibilityIdentifier("shortLinks.add")
            }
        }
        .sheet(isPresented: $creating) {
            ShortLinkCreateSheet(dashboard: dashboard) { made in
                feedback = .done("Short link copied: \(made.shownURL(dashboard: dashboard))")
                Task { await load() }
            }
        }
        .confirmationDialog("Delete \(deleting?.shownURL(dashboard: dashboard) ?? "this short link")?",
                            isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
                            titleVisibility: .visible, presenting: deleting) { link in
            Button("Delete short link", role: .destructive) { Task { await delete(link) } }
        } message: { _ in
            Text("It stops working for anyone who has it. The page it points to isn’t affected.")
        }
    }

    // MARK: Parts

    private var empty: some View {
        ContentUnavailableView {
            Label(search.isEmpty ? "No short links yet" : "No links match", systemImage: "link")
        } description: {
            Text(search.isEmpty
                 ? "A short link is an easy-to-share address for a long one, like a form, a booking or billing page, or a "
                    + "page here such as an invoice. Paste a link with Shorten a link, or use Copy short link on a record."
                 : "Try another search.")
        } actions: {
            if search.isEmpty {
                Button("Shorten a link", systemImage: "plus") { creating = true }.buttonStyle(.borderedProminent)
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var scopeNote: some View {
        Text("You see the short links you made. To see everyone’s, ask your workspace admin for the Short links permission.")
    }

    private func row(_ link: ShortLink) -> some View {
        let url = link.url(dashboard: dashboard)
        let canDelete = ShortLinkAccess.canDelete(link, me: session.user?.uuid, session.permissions)
        return HStack(alignment: .top, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(link.shownURL(dashboard: dashboard)).font(.wsHeadline.monospaced()).textSelection(.enabled)
                if let title = link.title { Text(title).font(.wsSubheadline).foregroundStyle(.secondaryText).lineLimit(2) }
                Label(link.shownTarget(dashboard: dashboard), systemImage: "arrow.turn.down.right")
                    .font(.wsFootnote.monospaced()).foregroundStyle(.secondaryText).lineLimit(2)
                Text(Self.opened(link)).font(.wsFootnote).foregroundStyle(.secondaryText)
            }
            Spacer(minLength: 0)
            Menu { actions(link, url: url, canDelete: canDelete) } label: {
                Image(systemName: "ellipsis.circle").font(.title3).frame(minWidth: 36, minHeight: 36)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Copy, share or delete")
            .accessibilityLabel("More for \(link.code)")
            .accessibilityIdentifier("shortLinks.more.\(link.code)")
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .contain)
        .contextMenu { actions(link, url: url, canDelete: canDelete) }
        .swipeActions(edge: .trailing) {
            if canDelete { Button("Delete", systemImage: "trash", role: .destructive) { deleting = link } }
            Button("Copy", systemImage: "doc.on.doc") { copy(link) }.tint(.accentColor)
        }
        .accessibilityIdentifier("shortLinks.row.\(link.code)")
    }

    @ViewBuilder
    private func actions(_ link: ShortLink, url: String, canDelete: Bool) -> some View {
        Button { copy(link) } label: { Label("Copy short link", systemImage: "doc.on.doc") }
        ShareLink(item: url) { Label("Share", systemImage: "square.and.arrow.up") }
        if canDelete {
            Divider()
            Button(role: .destructive) { deleting = link } label: { Label("Delete", systemImage: "trash") }
        }
    }

    nonisolated static func count(_ page: ShortLinksPage) -> String {
        "\(page.total) \(page.everyone ? "" : "of your ")link\(page.total == 1 ? "" : "s")"
    }

    nonisolated static func opened(_ link: ShortLink) -> String {
        let times = link.clicks == 1 ? "Opened once" : "Opened \(link.clicks) times"
        return times + " · last opened " + (Formatters.dateTime(link.lastClickedAt) ?? "never")
    }

    // MARK: Server

    private func load() async {
        if state.value == nil { state = .loading }
        do {
            state = .loaded(try await api.list(search: search))
        } catch {
            let apiError = error.asAPIError
            if case .cancelled = apiError { return }
            if state.value == nil { state = .failed(apiError) } else { feedback = .failed(apiError) }
        }
    }

    private func copy(_ link: ShortLink) {
        UIPasteboard.general.string = link.url(dashboard: dashboard)
        feedback = .done(dashboard == nil ? "Copied \(link.shortPath). Put your dashboard’s address in front of it to share it."
                                          : "Short link copied: \(link.shownURL(dashboard: dashboard))")
    }

    private func delete(_ link: ShortLink) async {
        if await perform($feedback, done: "Short link deleted.", { try await api.delete(link.id) }) { await load() }
    }
}

private struct ShortLinkRowSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("int-opsapi-ui/s/abc-defg").font(.wsHeadline)
            Text("/dashboard/invoices/0000").font(.wsFootnote)
            Text("Opened 0 times · last opened never").font(.wsFootnote)
        }
        .redacted(reason: .placeholder)
    }
}

// MARK: - Shorten a link

/// A long link (and, if they like, their own code) shortened and copied (web: the box at the top of Short links).
struct ShortLinkCreateSheet: View {
    let dashboard: URL?
    let made: (ShortLink) -> Void
    @Environment(\.services) private var services
    @Environment(\.dismiss) private var dismiss
    @State private var target = ""
    @State private var code = ""
    @State private var saving = false
    @State private var feedback: Feedback = .none

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("A link to one of this workspace’s forms or pages", text: $target, axis: .vertical)
                        .keyboardType(.URL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("shortLinks.target")
                } header: {
                    Text("Long link")
                } footer: {
                    // The server's rule (lib/short-links.lua `normalise`): only the workspace's own pages, never another site.
                    Text("Only this workspace’s own pages can be shortened: its public forms, booking and billing pages, "
                         + "and dashboard pages, or a form on its own web address. Links to other websites can’t be. "
                         + "Campaign tags such as utm_campaign are kept; personal click IDs such as gclid and fbclid are "
                         + "left off. Private links that carry a token (invoice, signing and invitation links) can’t be shortened.")
                }
                Section {
                    TextField("e.g. spring-sale", text: $code)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .accessibilityIdentifier("shortLinks.code")
                } header: {
                    Text("Your own code (optional)")
                } footer: {
                    Text("3 to 40 letters, numbers or dashes. Leave it empty and one is made up for you.")
                }
                FeedbackSection(feedback: feedback)
            }
            .navigationTitle("Shorten a link")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .wsCancel) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button { Task { await save() } } label: { if saving { ProgressView() } else { Text("Shorten and copy") } }
                        .disabled(saving || target.trimmedOrNil == nil)
                        .accessibilityIdentifier("shortLinks.save")
                }
            }
        }
        .wsMacSheetSize(width: 520, height: 440)
    }

    private func save() async {
        saving = true
        defer { saving = false }
        do {
            let link = try await ShortLinksAPI(services).create(target: target, code: code)
            UIPasteboard.general.string = link.url(dashboard: dashboard)
            made(link)
            dismiss()
        } catch {
            let apiError = error.asAPIError
            if case .cancelled = apiError { return }
            feedback = .failed(apiError)
        }
    }
}

// MARK: - Copy short link (on a record)

extension View {
    /// "Copy short link" in the page's toolbar for a record's dashboard page (`/dashboard/invoices/<uuid>`), like the link
    /// button in the web's top bar. It makes (or reuses) the person's short link, copies it and shows it with Share.
    /// Shown where the server has short links. The app never opens the page itself.
    func shortLinkAction(_ path: String, title: String? = nil) -> some View {
        modifier(ShortLinkAction(path: path, title: title))
    }
}

private struct ShortLinkAction: ViewModifier {
    let path: String
    let title: String?
    @Environment(SessionStore.self) private var session
    @State private var showing = false

    func body(content: Content) -> some View {
        content
            .toolbar {
                if ShortLinkAccess.available(session.permissions) {
                    ToolbarItem(placement: .secondaryAction) {
                        Button { showing = true } label: { Label("Copy short link", systemImage: "link") }
                            .help("Copy a short link to this page")
                            .accessibilityIdentifier("record.shortLink")
                    }
                }
            }
            .sheet(isPresented: $showing) { ShortLinkSheet(target: path, title: title) }
    }
}

/// Makes the short link for a page, copies it, and shows it to share; or says why it couldn't.
struct ShortLinkSheet: View {
    let target: String
    var title: String?
    @Environment(\.services) private var services
    @Environment(\.dismiss) private var dismiss
    @State private var state: LoadState<ShortLink> = .idle
    @State private var dashboard: URL?

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 16) {
                switch state {
                case .idle, .loading:
                    ProgressView("Making the short link…").frame(maxWidth: .infinity, maxHeight: .infinity)
                case .failed(let error):
                    InlineErrorRow(error: error) { Task { await make() } }
                    Spacer()
                case .loaded(let link):
                    made(link)
                }
            }
            .padding(20)
            .navigationTitle("Short link")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.medium])
        .wsMacSheetSize(width: 480, height: 320)
        .task { if state.value == nil { await make() } }
    }

    @ViewBuilder
    private func made(_ link: ShortLink) -> some View {
        let url = link.url(dashboard: dashboard)
        Label(dashboard == nil ? "Your short link" : "Copied", systemImage: "checkmark.circle.fill")
            .font(.wsHeadline).foregroundStyle(Tone.success.textColor)
        Text(link.shownURL(dashboard: dashboard))
            .font(.wsTitle3.monospaced()).textSelection(.enabled)
            .accessibilityIdentifier("shortLink.url")
        Text(dashboard == nil
             ? "Put your dashboard’s address in front of it to share it. People still sign in to see this page."
             : "Paste it anywhere. People still sign in to see this page; anyone with the link can see where it goes.")
            .font(.wsSubheadline).foregroundStyle(.secondaryText).fixedSize(horizontal: false, vertical: true)
        HStack(spacing: 10) {
            Button("Copy again", systemImage: "doc.on.doc") { UIPasteboard.general.string = url }
                .buttonStyle(.bordered)
            ShareLink(item: url) { Label("Share", systemImage: "square.and.arrow.up") }
                .buttonStyle(.borderedProminent)
        }
        .controlSize(.large)
        Spacer()
    }

    private func make() async {
        state = .loading
        if dashboard == nil { dashboard = DashboardURL.forAPI(await services.client.currentBaseURL) }
        do {
            let link = try await ShortLinksAPI(services).create(target: target, title: title)
            UIPasteboard.general.string = link.url(dashboard: dashboard)
            state = .loaded(link)
        } catch {
            let apiError = error.asAPIError
            if case .cancelled = apiError { return }
            state = .failed(apiError)
        }
    }
}
