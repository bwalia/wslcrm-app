import SwiftUI

/// What the microphone is doing, in words, under or beside its button. Shows nothing while it's off.
struct DictationStatus: View {
    let dictation: Dictation
    /// Said while listening: what the person should do next.
    let listening: String

    var body: some View {
        if let words {
            VStack(alignment: .leading, spacing: 8) {
                // The picture says nothing the words don't, so VoiceOver reads only the words.
                Label { Text(words) } icon: { Image(systemName: symbol).accessibilityHidden(true) }
                    .foregroundStyle(dictation.isListening ? Tone.brand.textColor : .secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("dictation.status")
                if case .unavailable(let problem) = dictation.state, problem.isFixedInAppSettings, !MacSupport.isMac {
                    Button("Open Settings", systemImage: "gear") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    }
                    .buttonStyle(.borderless)
                    .accessibilityIdentifier("dictation.openSettings")
                }
            }
            .font(.wsFootnote)
        }
    }

    private var words: String? {
        switch dictation.state {
        case .idle, .starting: nil
        case .downloading:
            "Getting English speech ready on \(MacSupport.thisDevice). It's a one-off download from Apple and can take a "
                + "minute. You can type meanwhile."
        case .ready: "Speech is ready. Tap the mic and speak."
        case .listening: listening
        case .finishing: "Getting your last words…"
        case .unavailable(let problem): problem.words
        }
    }

    private var symbol: String {
        switch dictation.state {
        case .downloading: "arrow.down.circle"
        case .ready: "checkmark.circle"
        case .unavailable: "mic.slash"
        default: "waveform"
        }
    }
}
