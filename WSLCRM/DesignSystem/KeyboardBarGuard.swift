import ObjectiveC
import OSLog
import UIKit

/// Keeps the app open through a fault in iPadOS (seen on 27.2) that closes any app with a text box.
///
/// With a keyboard attached to the iPad, or the on-screen one made small, only a short bar is left at the foot of the
/// screen (its "Passwords" button, the microphone). SwiftUI's text boxes also bring an empty strip that sits above it.
/// As the bar comes and goes (a box gets the cursor; a password manager, another app or a sheet covers it), iPadOS can
/// put the strip in before the bar. It then ties the strip's edges to the edges of nothing, and layout stops the app.
///
/// So "tie this edge to nothing" gives back a tie that does nothing, instead of closing the app; the bar is put in place
/// a moment later. Swift can't make that call at all (the other edge isn't optional), so nothing changes for our own
/// layouts, and nothing changes where iPadOS gets it right. Only public calls are used. Remove it once the oldest
/// iPadOS we support has this mended.
enum KeyboardBarGuard {
    /// How often it has kept the app open since launch.
    nonisolated(unsafe) private(set) static var saves = 0
    @MainActor private static var installed = false

    /// Only iPads have the bar.
    @MainActor static func installIfNeeded() {
        guard !MacSupport.isMac, UIDevice.current.userInterfaceIdiom == .pad, #available(iOS 26, *) else { return }
        install()
    }

    @MainActor static func install() {
        guard !installed else { return }
        installed = true
        for edge in [NSLayoutXAxisAnchor.self, NSLayoutYAxisAnchor.self] as [AnyClass] { guardTies(of: edge) }
    }

    private nonisolated static func guardTies(of edge: AnyClass) {
        typealias Tie = @convention(c) (AnyObject, Selector, AnyObject?) -> AnyObject?
        let selector = NSSelectorFromString("constraintEqualToAnchor:")
        guard let method = class_getInstanceMethod(edge, selector) else { return }
        let tie = unsafeBitCast(method_getImplementation(method), to: Tie.self)
        let guarded: @convention(block) (AnyObject, AnyObject?) -> AnyObject? = { edge, other in
            if let other { return tie(edge, selector, other) }
            saves += 1
            Logger(subsystem: Bundle.main.bundleIdentifier ?? "WSLCRM", category: "keyboard")
                .notice("The keyboard's bar was missing: kept the app open")
            return tie(edge, selector, edge)
        }
        class_replaceMethod(edge, selector, imp_implementationWithBlock(guarded), method_getTypeEncoding(method))
    }
}
