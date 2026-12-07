import SwiftUI
import UIKit

// MARK: - Tones

/// Semantic colours. Every use is paired with an icon and text, never colour alone.
/// `brand` is the build's own accent (Workstation pink, DBS blue) for primary actions.
enum Tone: Sendable {
    case brand, neutral, info, progress, success, warning, danger

    /// Fills, borders and glyphs. Use `textColor` for anything a person has to read:
    /// the system greens and oranges are well under 4.5:1 against a light background.
    var color: Color {
        switch self {
        case .brand: .accentColor
        case .neutral: .secondary
        case .info: .blue
        case .progress: .indigo
        case .success: .green
        case .warning: .orange
        case .danger: .red
        }
    }

    /// Fill for a solid button or chip with white text on top: dark enough for 4.5:1 in both
    /// appearances, unlike the system greens/oranges (white on `.green` is about 1.9:1).
    var solidColor: Color {
        // The person's theme colour (Settings › Appearance), resolved when drawn.
        if self == .brand { return Color(uiColor: UIColor { ThemeAccent.current.fillUIColor($0) }) }
        return Color(uiColor: UIColor { traits in
            let dark = traits.userInterfaceStyle == .dark
            switch self {
            case .brand: return .tintColor
            case .neutral: return dark ? UIColor(white: 0.32, alpha: 1) : UIColor(white: 0.26, alpha: 1)
            case .info: return dark ? UIColor(red: 0.04, green: 0.36, blue: 0.80, alpha: 1)
                                    : UIColor(red: 0.00, green: 0.31, blue: 0.72, alpha: 1)
            case .progress: return dark ? UIColor(red: 0.31, green: 0.24, blue: 0.78, alpha: 1)
                                        : UIColor(red: 0.25, green: 0.18, blue: 0.69, alpha: 1)
            case .success: return dark ? UIColor(red: 0.07, green: 0.47, blue: 0.24, alpha: 1)
                                       : UIColor(red: 0.02, green: 0.39, blue: 0.18, alpha: 1)
            case .warning: return dark ? UIColor(red: 0.53, green: 0.33, blue: 0.00, alpha: 1)
                                       : UIColor(red: 0.45, green: 0.28, blue: 0.00, alpha: 1)
            case .danger: return dark ? UIColor(red: 0.70, green: 0.10, blue: 0.10, alpha: 1)
                                      : UIColor(red: 0.61, green: 0.07, blue: 0.07, alpha: 1)
            }
        })
    }

    /// The readable version of `color`: at least 4.5:1 against this tone's tinted card in
    /// both light and dark appearance (checked by the accessibility audit in the UI tests).
    var textColor: Color {
        if self == .brand { return Color(uiColor: UIColor { ThemeAccent.current.textUIColor($0) }) }
        return Color(uiColor: UIColor { traits in
            let dark = traits.userInterfaceStyle == .dark
            switch self {
            case .brand: return .tintColor
            case .neutral: return dark ? UIColor(white: 0.84, alpha: 1) : UIColor(white: 0.28, alpha: 1)
            case .info: return dark ? UIColor(red: 0.45, green: 0.72, blue: 1.00, alpha: 1)
                                    : UIColor(red: 0.00, green: 0.31, blue: 0.72, alpha: 1)
            case .progress: return dark ? UIColor(red: 0.70, green: 0.67, blue: 1.00, alpha: 1)
                                        : UIColor(red: 0.25, green: 0.18, blue: 0.69, alpha: 1)
            case .success: return dark ? UIColor(red: 0.44, green: 0.85, blue: 0.55, alpha: 1)
                                       : UIColor(red: 0.02, green: 0.39, blue: 0.18, alpha: 1)
            case .warning: return dark ? UIColor(red: 1.00, green: 0.78, blue: 0.38, alpha: 1)
                                       : UIColor(red: 0.45, green: 0.28, blue: 0.00, alpha: 1)
            case .danger: return dark ? UIColor(red: 1.00, green: 0.58, blue: 0.55, alpha: 1)
                                      : UIColor(red: 0.61, green: 0.07, blue: 0.07, alpha: 1)
            }
        })
    }
}

extension ShapeStyle where Self == Color {
    /// Supporting text. `.secondary` is 60% of the label colour, which lands just under the
    /// contrast threshold on our cards, so supporting text uses this instead.
    static var secondaryText: Color {
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 0.78, alpha: 1)
                                                                : UIColor(white: 0.30, alpha: 1) })
    }
}

/// Section title for the sheets engineers fill in on site.
///
/// A `Form` section *header* renders in the system grey (about 2.7:1 on a grouped background)
/// and ignores `foregroundStyle`, so the title is the section's first row instead.
struct SheetSectionTitle: View {
    let title: String

    init(_ title: String) {
        self.title = title
    }

    var body: some View {
        Text(title)
            .font(.wsSubheadline.weight(.semibold))
            .foregroundStyle(.secondaryText)
            .listRowSeparator(.hidden)
            .accessibilityAddTraits(.isHeader)
    }
}

// MARK: - Status badge

/// A status pill: icon + label + tinted background. Readable without colour perception.
struct StatusBadge: View {
    let text: String
    let systemImage: String
    let tone: Tone
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        // Not a `Label`: in a phone's list row a label's icon gets the row's wide icon column, which left a gap
        // inside the pill.
        HStack(spacing: 5) {
            Image(systemName: systemImage)
                .imageScale(.small)
            Text(text)
                .font(.wsSubheadline.weight(.semibold))
                // At accessibility sizes the pill wraps rather than truncating to "On…".
                .lineLimit(typeSize.isAccessibilitySize ? 3 : 1)
                .minimumScaleFactor(0.75)
                .allowsTightening(true)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .foregroundStyle(tone.textColor)
        .background(tone.color.opacity(0.14), in: Capsule())
        .overlay(Capsule().strokeBorder(tone.color.opacity(0.35), lineWidth: 1))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Status: \(text)")
    }
}

// MARK: - Buttons

/// Large, high-contrast button for one-handed/gloved use. Minimum 56pt tall. On the Mac it is a desktop button:
/// 40pt tall, as wide as its words (up to 360pt) rather than the whole window, and it brightens under the pointer.
struct LargeButtonStyle: ButtonStyle {
    var tone: Tone = .brand
    var prominent = true
    /// As wide as the fields above it (a form's main button), on a Mac too.
    var fill = false

    func makeBody(configuration: Configuration) -> some View {
        LargeButtonBody(configuration: configuration, tone: tone, prominent: prominent, fill: fill)
    }

    private struct LargeButtonBody: View {
        let configuration: Configuration
        let tone: Tone
        let prominent: Bool
        let fill: Bool
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovering = false

        private var radius: CGFloat { MacSupport.isMac ? 10 : 14 }

        var body: some View {
            configuration.label
                .font(.wsHeadline)
                .frame(minWidth: MacSupport.isMac ? 200 : nil, maxWidth: MacSupport.isMac && !fill ? 360 : .infinity,
                       minHeight: MacSupport.isMac ? (fill ? 46 : 40) : 56)
                .padding(.horizontal, MacSupport.isMac ? 20 : 16)
                .foregroundStyle(prominent ? Color.white : tone.textColor)
                .background {
                    RoundedRectangle(cornerRadius: radius, style: .continuous)
                        .fill(prominent ? tone.solidColor : tone.color.opacity(hovering ? 0.18 : 0.12))
                }
                .overlay {
                    if !prominent {
                        RoundedRectangle(cornerRadius: radius, style: .continuous)
                            .strokeBorder(tone.textColor, lineWidth: MacSupport.isMac ? 1.5 : 2)
                    }
                }
                .brightness(prominent && hovering && isEnabled ? 0.06 : 0)
                .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.45)
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
                .animation(.easeOut(duration: 0.12), value: hovering)
        }
    }
}

extension ButtonStyle where Self == LargeButtonStyle {
    static func large(_ tone: Tone = .brand, prominent: Bool = true, fill: Bool = false) -> LargeButtonStyle {
        LargeButtonStyle(tone: tone, prominent: prominent, fill: fill)
    }
}

/// A button in a record's action bar: the same height for every button (34pt on a Mac, 44pt on a phone), an icon and
/// its words. The one primary action is filled with the theme colour (`prominent`); the others are bordered and
/// neutral, so the accent marks only what matters most.
struct ActionButtonStyle: ButtonStyle {
    var prominent = false
    var tone: Tone = .brand

    func makeBody(configuration: Configuration) -> some View {
        ActionButtonBody(configuration: configuration, prominent: prominent, tone: tone)
    }

    private struct ActionButtonBody: View {
        let configuration: Configuration
        let prominent: Bool
        let tone: Tone
        @Environment(\.isEnabled) private var isEnabled
        @State private var hovering = false

        private var foreground: Color {
            if prominent { return .white }
            return configuration.role == .destructive ? Tone.danger.textColor : Color(.label)
        }

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: MacSupport.isMac ? 8 : 10, style: .continuous)
            configuration.label
                .font(.wsSubheadline.weight(.semibold))
                .lineLimit(1)
                .foregroundStyle(foreground)
                .padding(.horizontal, MacSupport.isMac ? 12 : 14)
                .frame(minHeight: MacSupport.isMac ? 34 : 44)
                .background {
                    if prominent {
                        shape.fill(tone.solidColor)
                    } else {
                        shape.fill(Palette.card)
                        shape.fill(Color(.label).opacity(configuration.isPressed ? 0.10 : hovering ? 0.05 : 0))
                    }
                }
                .overlay { if !prominent { shape.strokeBorder(Color(.separator), lineWidth: 1) } }
                .brightness(prominent && hovering && isEnabled ? 0.06 : 0)
                .opacity(isEnabled ? (prominent && configuration.isPressed ? 0.8 : 1) : 0.45)
                .contentShape(shape)
                .onHover { hovering = $0 }
                .animation(.easeOut(duration: 0.12), value: hovering)
        }
    }
}

extension ButtonStyle where Self == ActionButtonStyle {
    /// A secondary action in a record's action bar.
    static var action: ActionButtonStyle { ActionButtonStyle() }
    /// The record's one primary action.
    static func action(prominent: Bool, tone: Tone = .brand) -> ActionButtonStyle {
        ActionButtonStyle(prominent: prominent, tone: tone)
    }
}

// MARK: - Loading skeleton

/// Placeholder rows shown while a list loads for the first time.
struct SkeletonList: View {
    var rows = 6

    var body: some View {
        List {
            ForEach(0..<rows, id: \.self) { _ in
                SkeletonRow()
            }
        }
        .listStyle(.insetGrouped)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Loading")
    }
}

struct SkeletonRow: View {
    @State private var pulse = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            RoundedRectangle(cornerRadius: 4).frame(width: 180, height: 16)
            RoundedRectangle(cornerRadius: 4).frame(width: 240, height: 12)
            RoundedRectangle(cornerRadius: 4).frame(width: 120, height: 12)
        }
        .foregroundStyle(Color.secondary.opacity(pulse ? 0.18 : 0.30))
        .padding(.vertical, 6)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { pulse = true }
        }
    }
}

// MARK: - Errors

/// Inline error with a retry action and a link to technical details (correlation id).
struct InlineErrorRow: View {
    let error: APIError
    var retry: (() -> Void)?
    @State private var showingDetails = false
    @State private var aiAllowedNow = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label {
                Text(error.localizedDescription)
                    .font(.wsBody)
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: error.isConnectivityProblem ? "wifi.slash" : "exclamationmark.triangle.fill")
                    .foregroundStyle(Tone.danger.textColor)
            }
            if case .aiNotAllowed = error {
                // Any AI screen: decide here, without hunting for the setting.
                Text(AIConsent.explanation)
                    .font(.wsSubheadline)
                    .foregroundStyle(.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                Button(aiAllowedNow ? "Allowed. Try again." : "Allow AI features", systemImage: "sparkles") {
                    AIConsent.isAllowed = true
                    aiAllowedNow = true
                    retry?()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(aiAllowedNow)
                .accessibilityIdentifier("aiConsent.allowFromError")
            }
            HStack(spacing: 12) {
                if let retry {
                    Button("Try again", systemImage: "arrow.clockwise", action: retry)
                        .buttonStyle(.bordered)
                        .controlSize(.large)
                }
                if error.serverError != nil || isDecoding {
                    Button("Details") { showingDetails = true }
                        .buttonStyle(.borderless)
                        .controlSize(.large)
                        .accessibilityHint("Shows technical details you can copy for support")
                }
            }
        }
        .padding(.vertical, 8)
        .sheet(isPresented: $showingDetails) {
            ErrorDetailsView(error: error)
        }
    }

    private var isDecoding: Bool {
        if case .decoding = error { return true }
        return false
    }
}

/// Full-screen error state for when a screen has nothing to show.
/// A record opened from a link (a push, an alert, a notification) that couldn't be loaded: "not found"
/// (deleted, or not in this workspace) in plain words, or the error with Try again. Instead of an empty
/// record with its actions.
struct RecordUnavailableView: View {
    let noun: String
    let systemImage: String
    let error: APIError
    let retry: () -> Void

    var body: some View {
        if case .notFound = error {
            ContentUnavailableView {
                Label("\(noun.prefix(1).uppercased() + noun.dropFirst()) not found", systemImage: systemImage)
            } description: {
                Text("It may have been deleted, or it belongs to another workspace. Switch workspace, or ask "
                     + "whoever sent it.")
            }
            .accessibilityIdentifier("record.notFound")
        } else {
            ErrorStateView(error: error, retry: retry)
        }
    }
}

struct ErrorStateView: View {
    let error: APIError
    let retry: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Image(systemName: error.isConnectivityProblem ? "wifi.slash" : "exclamationmark.triangle")
                    .font(.system(size: 44))
                    .foregroundStyle(.secondaryText)
                    .accessibilityHidden(true)
                InlineErrorRow(error: error, retry: retry)
                    .frame(maxWidth: 420)
            }
            .padding(24)
            .frame(maxWidth: .infinity)
        }
    }
}

/// Copyable technical details. Support asks for the correlation id.
struct ErrorDetailsView: View {
    let error: APIError
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                if let server = error.serverError {
                    if let correlation = server.correlationId {
                        CopyableRow(label: "Correlation ID", value: correlation)
                    }
                    CopyableRow(label: "HTTP status", value: String(server.status))
                    if let code = server.code { CopyableRow(label: "Error code", value: code) }
                    if let title = server.title { CopyableRow(label: "Title", value: title) }
                    CopyableRow(label: "Message", value: server.message)
                    if let reason = server.reason { CopyableRow(label: "Reason", value: reason) }
                    if let occurrence = server.occurrenceUuid { CopyableRow(label: "Occurrence", value: occurrence) }
                    if let required = server.requiredPermission {
                        CopyableRow(label: "Required permission", value: "\(required.module).\(required.action)")
                    }
                    if !server.rawBody.isEmpty {
                        Section("Response") {
                            Text(server.rawBody).font(.wsCaption.monospaced()).textSelection(.enabled)
                        }
                    }
                }
                if case .decoding(let endpoint, let description, let body) = error {
                    CopyableRow(label: "Endpoint", value: endpoint)
                    CopyableRow(label: "Problem", value: description)
                    Section("Response") {
                        Text(body).font(.wsCaption.monospaced()).textSelection(.enabled)
                    }
                }
            }
            .navigationTitle("Error details")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .topBarLeading) {
                    Button("Copy all", systemImage: "doc.on.doc") {
                        UIPasteboard.general.string = summary
                    }
                }
            }
        }
    }

    private var summary: String {
        var lines: [String] = []
        if let server = error.serverError {
            lines.append("status=\(server.status)")
            if let c = server.correlationId { lines.append("correlation_id=\(c)") }
            if let c = server.code { lines.append("code=\(c)") }
            lines.append("message=\(server.message)")
        }
        if case .decoding(let endpoint, let description, _) = error {
            lines.append("endpoint=\(endpoint)")
            lines.append("decoding=\(description)")
        }
        return lines.joined(separator: "\n")
    }
}

struct CopyableRow: View {
    let label: String
    let value: String
    @State private var copied = false

    var body: some View {
        Button {
            UIPasteboard.general.string = value
            copied = true
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(label).font(.wsCaption).foregroundStyle(.secondaryText)
                HStack {
                    Text(value).font(.wsBody.monospaced()).foregroundStyle(.primary).textSelection(.enabled)
                    Spacer()
                    Image(systemName: copied ? "checkmark" : "doc.on.doc")
                        .foregroundStyle(.secondaryText)
                        .accessibilityHidden(true)
                }
            }
        }
        .accessibilityLabel("\(label): \(value)")
        .accessibilityHint(copied ? "Copied" : "Double tap to copy")
    }
}

// MARK: - Rows

/// A label/value row used on detail screens. Nothing is shown when there is no value. On a phone's list the value sits
/// at the right; in a card or a wide list it sits next to its label (`detailFactStyle`).
struct DetailRow: View {
    let label: String
    let value: String?
    var systemImage: String?
    /// Money and other numbers: digits the same width, so amounts line up.
    var monospacedDigits = false
    @Environment(\.detailFactStyle) private var factStyle

    var body: some View {
        if let value, !value.isEmpty {
            LabeledContent {
                (monospacedDigits ? Text(value).monospacedDigit() : Text(value))
                    .multilineTextAlignment(factStyle == .automatic ? .trailing : .leading)
                    .textSelection(.enabled)
            } label: {
                if let systemImage {
                    Label(label, systemImage: systemImage)
                } else {
                    Text(label)
                }
            }
            .accessibilityElement(children: .combine)
        }
    }
}

/// Large tap target that dials a number.
struct PhoneLinkRow: View {
    let name: String?
    let phone: String

    var body: some View {
        if let url = URL(string: "tel:\(phone.filter { $0.isNumber || $0 == "+" })") {
            Link(destination: url) {
                HStack(spacing: 14) {
                    Image(systemName: "phone.fill")
                        .font(.wsTitle3)
                        .frame(width: 44, height: 44)
                        .background(Tone.success.color.opacity(0.15), in: Circle())
                        .foregroundStyle(Tone.success.color)
                    VStack(alignment: .leading) {
                        Text(name ?? "Call").font(.wsHeadline).foregroundStyle(.primary)
                        Text(phone).font(.wsSubheadline).foregroundStyle(.secondaryText)
                    }
                    Spacer()
                }
                .frame(minHeight: 56)
            }
            .accessibilityLabel("Call \(name ?? "") \(phone)")
        }
    }
}

/// Opens the address in Apple Maps.
struct MapsLinkRow: View {
    let address: String

    var body: some View {
        if let url = MapsLink.url(for: address) {
            Link(destination: url) {
                HStack(spacing: 14) {
                    Image(systemName: "map.fill")
                        .font(.wsTitle3)
                        .frame(width: 44, height: 44)
                        .background(Tone.info.color.opacity(0.15), in: Circle())
                        .foregroundStyle(Tone.info.color)
                    VStack(alignment: .leading) {
                        Text("Directions").font(.wsHeadline).foregroundStyle(.primary)
                        Text(address).font(.wsSubheadline).foregroundStyle(.secondaryText).multilineTextAlignment(.leading)
                    }
                    Spacer()
                }
                .frame(minHeight: 56)
            }
            .accessibilityLabel("Get directions to \(address)")
        }
    }
}

enum MapsLink {
    static func url(for address: String) -> URL? {
        var components = URLComponents(string: "https://maps.apple.com/")
        components?.queryItems = [URLQueryItem(name: "q", value: address)]
        return components?.url
    }
}

/// Banner for offline mode and unsynced writes.
struct SyncStatusBanner: View {
    let isOnline: Bool
    let pendingCount: Int
    let failedCount: Int
    /// Read here (not passed in) so every screen that shows the banner also says when unsent changes
    /// can't be saved on the phone.
    @Environment(SyncCenter.self) private var sync: SyncCenter?

    private var saveProblem: String? { sync?.saveProblem }

    var body: some View {
        if !isOnline || pendingCount > 0 || failedCount > 0 || saveProblem != nil {
            HStack(spacing: 10) {
                Image(systemName: icon)
                    .accessibilityHidden(true)
                Text(message)
                    .font(.wsSubheadline.weight(.semibold))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .foregroundStyle(.white)
            .background(failedCount > 0 || saveProblem != nil ? Tone.danger.color : (isOnline ? Tone.progress.color : Color.gray))
            .accessibilityElement(children: .combine)
        }
    }

    private var icon: String {
        if saveProblem != nil { return "exclamationmark.triangle.fill" }
        if failedCount > 0 { return "exclamationmark.icloud.fill" }
        return isOnline ? "arrow.triangle.2.circlepath.icloud" : "wifi.slash"
    }

    private var message: String {
        if let saveProblem { return saveProblem }
        var parts: [String] = []
        if !isOnline { parts.append("Offline") }
        if pendingCount > 0 { parts.append("\(pendingCount) change\(pendingCount == 1 ? "" : "s") waiting to sync") }
        if failedCount > 0 { parts.append("\(failedCount) failed — tap to review") }
        return parts.joined(separator: " · ")
    }
}

extension View {
    /// Applies the standard empty state when `isEmpty`.
    @ViewBuilder
    func emptyState(_ isEmpty: Bool, title: String, systemImage: String, description: String? = nil) -> some View {
        overlay {
            if isEmpty {
                ContentUnavailableView {
                    Label(title, systemImage: systemImage)
                } description: {
                    if let description { Text(description) }
                }
            }
        }
    }
}
