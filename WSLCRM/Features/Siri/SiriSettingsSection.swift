#if !DAYBOOK
import AppIntents
import SwiftUI

/// Settings › Siri: when Siri may use the leads, and what to say.
struct SiriSettingsSection: View {
    @AppStorage(SiriAccess.key) private var access = SiriAccess.standard

    var body: some View {
        Section {
            Picker("Siri can use my leads", selection: $access) {
                ForEach(SiriAccess.allCases) { Text($0.label).tag($0) }
            }
            .accessibilityIdentifier("settings.siri")
            if access != .off {
                ForEach(["Who's waiting for me in \(appName)", "Set a call reminder in \(appName)",
                         "Add a note in \(appName)"], id: \.self) { phrase in
                    Text("“Hey Siri, \(phrase.prefix(1).lowercased() + phrase.dropFirst())”")
                        .foregroundStyle(.secondaryText)
                }
                // iOS keeps a Siri switch for each app in Shortcuts. While it's off, Siri answers every phrase with "hasn't
                // added support for that" (developer.apple.com/forums/thread/794162). An app can't read or change it.
                VStack(alignment: .leading, spacing: 10) {
                    Text("If Siri says \(appName) hasn't added support, tap below. In Shortcuts, tap \(appName), then ⓘ, "
                         + "and turn Siri on. Then say one of the lines above, word for word.")
                        .foregroundStyle(.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    ShortcutsLink()
                        .shortcutsLinkStyle(.automaticOutline)
                        .accessibilityIdentifier("settings.siri.shortcuts")
                }
            }
        } header: {
            Text("Siri")
        } footer: {
            Text(access == .always
                 ? "Anyone near this device can ask Siri about your leads and hear customers' names, even while it's "
                    + "locked. Useful when you're driving."
                 : "Siri reads a reminder or note back and saves it only after you say yes. It doesn't ask for "
                    + "\(BiometricGate().displayName) first, even if the app does.")
        }
    }

    private var appName: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? Brand.current.name
    }
}
#endif
