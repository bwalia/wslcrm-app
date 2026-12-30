import SwiftUI
import UIKit

/// The AI's place on the tab bar: always the middle, between the person's shortcuts, for everyone whose menu has it.
///
/// On an iPhone it is a large, highlighted, slightly raised button. The bar keeps an ordinary tab under it, which holds
/// the space and is what VoiceOver reads; the round button is drawn over that. An iPad, whose tabs may sit at the top
/// of the screen, shows the ordinary tab. The Mac has no tab bar: "Ask AI" stays in each area's toolbar there.
///
/// It isn't a place of its own: it opens the assistant on top of the area in front, which it then knows about, and Back
/// returns there.
@MainActor
enum AssistantTab {
    static let title = "Ask AI"
    static let systemImage = "sparkles"

    static var isRaised: Bool { UIDevice.current.userInterfaceIdiom == .phone }

    /// The tab under the round button: no picture or words of its own there, only its name for VoiceOver.
    @ViewBuilder
    static var label: some View {
        if isRaised {
            Image(uiImage: blank).accessibilityLabel(title)
        } else {
            Label(title, systemImage: systemImage)
        }
    }

    private static let blank = UIGraphicsImageRenderer(size: CGSize(width: 24, height: 24)).image { _ in }
        .withRenderingMode(.alwaysOriginal)
}

// MARK: - The names beside it

/// The names of the two shortcuts beside the AI, on an iPhone. From iOS 26 a tab is as wide as its name, and tabs
/// overlap when they don't all fit: "Field Service" on one side and "Tasks" on the other leaves uneven gaps around the
/// round button, and a long name runs under it, or under the highlight of the tab next to it.
@MainActor
enum TabName {
    /// What the bar shows for the two names. VoiceOver keeps reading the names themselves.
    static func beside(_ names: [String], screenWidth: CGFloat) -> [String] {
        // Before iOS 26 every tab has the same width, and the system cuts a name that doesn't fit it.
        guard #available(iOS 26, *), names.count == 2 else { return names }
        return balanced(names, screenWidth: screenWidth)
    }

    // How iOS 26.5 lays the bar out, measured: 25 pt at each end; a tab is its name and 33 pt more, never under 74; what
    // doesn't fit is taken from four equal overlaps.
    private static let narrowestName: CGFloat = 41
    /// Both names together: tabs overlap by 18 pt at most, or Home's highlight would colour the start of the next name.
    private static func roomForBoth(_ screenWidth: CGFloat) -> CGFloat { screenWidth - 266 }
    /// One name: it ends before the round button.
    private static func roomForOne(_ screenWidth: CGFloat) -> CGFloat { screenWidth / 3 - 61 }

    /// Cuts a name there is no room for, then widens the shorter one towards the other's width, as far as there is room.
    static func balanced(_ names: [String], screenWidth: CGFloat) -> [String] {
        let both = roomForBoth(screenWidth), one = roomForOne(screenWidth)
        func room(_ name: String) -> CGFloat { max(narrowestName, min(width(name), one)) }
        var shown = [fitted(names[0], to: min(one, max(both / 2, both - room(names[1])))),
                     fitted(names[1], to: min(one, max(both / 2, both - room(names[0]))))]
        let taken = shown.map { room($0) }
        let shorter = taken[0] < taken[1] ? 0 : 1
        // Two points an overlap kept back, so a widened name costs its neighbour nothing.
        let spare = max(0, both - 8 - taken[0] - taken[1])
        shown[shorter] = padded(shown[shorter], to: min(taken[1 - shorter], taken[shorter] + spare))
        return shown
    }

    /// The name, or as much of it as fits, ending in "…".
    static func fitted(_ name: String, to room: CGFloat) -> String {
        guard width(name) > room else { return name }
        var start = name
        while start.count > 1, width(start + "…") > room {
            start = String(start.dropLast()).trimmingCharacters(in: .whitespaces)
        }
        return start + "…"
    }

    /// The name with the same blank space each side, as close to `room` wide as whole spaces come.
    private static func padded(_ name: String, to room: CGFloat) -> String {
        guard room > narrowestName else { return name }
        let spaces = max(0, Int(((room - width(name)) / (2 * width(space))).rounded()))
        let side = String(repeating: space, count: spaces)
        return side + name + side
    }

    static func width(_ text: String) -> CGFloat {
        (text as NSString).size(withAttributes: [.font: font]).width
    }

    /// The bar's own from iOS 26, whatever `UITabBarItem` is given.
    private static let font = UIFont.systemFont(ofSize: 10, weight: .medium)
    /// One the system doesn't trim.
    private static let space = "\u{00A0}"
}

// MARK: - The round button

/// The raised button, drawn over the middle of the bottom bar. Lay it over the whole `TabView`.
struct AssistantBarButton: View {
    /// False while the screen in front has no bottom bar (a chat, notes).
    let isShown: Bool
    let action: () -> Void

    @State private var barTop: CGFloat?
    @State private var taps = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// More than twice the other icons.
    static let size: CGFloat = 58
    /// How far it stands above the bar. Kept small: screens pin their own buttons (Save, Send) just above the bar.
    static let rise: CGFloat = 10

    var body: some View {
        GeometryReader { screen in
            BottomBarReader { barTop = $0 }
                .allowsHitTesting(false)
            if let barTop, isShown {
                button
                    .position(x: screen.size.width / 2,
                              y: barTop - screen.frame(in: .global).minY - Self.rise + Self.size / 2)
                    .transition(.scale(scale: 0.7).combined(with: .opacity))
            }
        }
        // The whole screen, and never pushed up by the keyboard: the bar stays behind it too.
        .ignoresSafeArea()
        .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: isShown)
        .sensoryFeedback(.impact(weight: .light), trigger: taps)
        // The tab underneath is the one VoiceOver reads and opens.
        .accessibilityHidden(true)
    }

    private var button: some View {
        Button {
            taps += 1
            action()
        } label: {
            VStack(spacing: 1) {
                Image(systemName: AssistantTab.systemImage).font(.system(size: 22, weight: .semibold))
                Text("AI").font(.system(size: 12, weight: .bold))
            }
            .foregroundStyle(.white)
            .frame(width: Self.size, height: Self.size)
            .background(LinearGradient(colors: [Tone.brand.solidColor, Palette.tileColors[1]],
                                       startPoint: .topLeading, endPoint: .bottomTrailing), in: Circle())
            .overlay(Circle().strokeBorder(.white.opacity(0.25)))
            .background(Color(.systemBackground), in: Circle().inset(by: -3))
            .contentShape(Circle())
        }
        .buttonStyle(PressedSmaller())
        .shadow(color: Tone.brand.color.opacity(0.35), radius: 8, y: 3)
    }
}

private struct PressedSmaller: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1)
            .animation(.snappy(duration: 0.15), value: configuration.isPressed)
    }
}

/// Where the system put the bottom bar (its top edge, in the window): it differs between iPhones and iOS versions.
private struct BottomBarReader: UIViewRepresentable {
    let onChange: @MainActor (CGFloat) -> Void

    func makeUIView(context: Context) -> Reader {
        let view = Reader()
        view.isUserInteractionEnabled = false
        view.onChange = onChange
        return view
    }

    func updateUIView(_ view: Reader, context: Context) {
        view.onChange = onChange
        view.read()
    }

    final class Reader: UIView {
        /// A standard bar's height, until (or if ever) the real one can't be read.
        private static let usualHeight: CGFloat = 49
        var onChange: (@MainActor (CGFloat) -> Void)?
        private var last: CGFloat?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            read()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            read()
        }

        /// Reads it once this layout pass is over, when the bar is in its place.
        func read() {
            Task { @MainActor [weak self] in
                guard let self, let window = self.window else { return }
                let top = self.barTop(in: window) ?? self.last
                    ?? window.bounds.height - window.safeAreaInsets.bottom - Self.usualHeight
                guard top != self.last else { return }
                self.last = top
                self.onChange?(top)
            }
        }

        /// Nil while the bar is hidden or away from the bottom of the screen.
        private func barTop(in window: UIWindow) -> CGFloat? {
            guard let bar = nearestTabs()?.tabBar, !bar.isHidden, bar.window === window else { return nil }
            let frame = bar.convert(bar.bounds, to: window)
            guard frame.height > 0, frame.minY > window.bounds.midY, frame.minY < window.bounds.maxY - 20 else { return nil }
            return frame.minY
        }

        private func nearestTabs() -> UITabBarController? {
            var responder = next
            while let current = responder {
                if let controller = current as? UIViewController, let tabs = Self.tabs(under: controller) { return tabs }
                responder = current.next
            }
            return nil
        }

        private static func tabs(under controller: UIViewController) -> UITabBarController? {
            if let tabs = controller as? UITabBarController { return tabs }
            for child in controller.children {
                if let tabs = tabs(under: child) { return tabs }
            }
            return nil
        }
    }
}

// MARK: - Screens without the bottom bar

/// Whether the screen in front hides the bottom bar, so the round button goes with it.
@MainActor
@Observable
final class BottomBarState {
    private var hiding: Set<UUID> = []
    var isHidden: Bool { !hiding.isEmpty }

    func hide(_ screen: UUID) { hiding.insert(screen) }
    func show(_ screen: UUID) { hiding.remove(screen) }
}

extension View {
    /// Hides the bottom bar, and the AI button on it, while this screen is in front. Use it instead of
    /// `.toolbar(.hidden, for: .tabBar)`, which would leave the button floating.
    func hidesBottomBar() -> some View { modifier(HidesBottomBar()) }
}

private struct HidesBottomBar: ViewModifier {
    @Environment(BottomBarState.self) private var bar: BottomBarState?
    @State private var screen = UUID()

    func body(content: Content) -> some View {
        content
            .toolbar(.hidden, for: .tabBar)
            .onAppear { bar?.hide(screen) }
            .onDisappear { bar?.show(screen) }
    }
}
