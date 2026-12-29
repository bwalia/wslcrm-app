import Foundation

/// When Siri may use this person's leads (Settings › Siri). Kept on this device, and put back to the
/// default when they sign out, so the next person never inherits "even when locked".
enum SiriAccess: String, Sendable, CaseIterable, Identifiable {
    case off, unlocked, always

    static let key = "siri.access"
    static let standard: SiriAccess = .unlocked

    var id: String { rawValue }

    var label: String {
        switch self {
        case .off: "Never"
        case .unlocked: "When this device is unlocked"
        case .always: "Even when it's locked"
        }
    }

    static func saved(in defaults: UserDefaults = .standard) -> SiriAccess {
        defaults.string(forKey: key).flatMap(SiriAccess.init(rawValue:)) ?? standard
    }

    /// Why Siri can't help right now, or nil when it can.
    func refusal(isLocked: Bool, isSignedIn: Bool, hasWorkspace: Bool) -> SiriProblem? {
        if self == .off { return .turnedOff }
        if isLocked, self != .always { return .locked }
        if !isSignedIn { return .signedOut }
        if !hasWorkspace { return .noWorkspace }
        return nil
    }
}

/// What Siri says when a command can't be done. Always a plain sentence: it is read out loud.
enum SiriProblem: Error, Equatable, Sendable {
    case turnedOff, locked, signedOut, noWorkspace
    case notFound(String)
    case tooMany(String)
    case closed(String)
    case inThePast
    case empty
    /// The connection dropped after the save was sent: it may or may not have arrived.
    case maybeSaved(String)
    case failed(String)

    var words: String {
        switch self {
        case .turnedOff: "Siri is turned off for this app. You can turn it on in the app's settings."
        case .locked: "Your device is locked. Unlock it and ask again."
        case .signedOut: "You're signed out. Open the app and sign in first."
        case .noWorkspace: "Open the app and choose a workspace first."
        case .notFound(let name): "I couldn't find a lead called \(name)."
        case .tooMany(let name): "There are a lot of leads matching \(name). Ask again with their first and last name."
        case .closed(let name): "The lead for \(name) is closed. Reopen it in the app first."
        case .inThePast: "That time has already passed. Ask again with a later time."
        case .empty: "I didn't catch that. Please ask again."
        case .maybeSaved(let name): "I couldn't tell whether that was saved. Check \(name) in the app before you try again."
        case .failed(let message): message
        }
    }
}
