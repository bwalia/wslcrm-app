import SwiftUI

/// How a meeting is held, under its title: "Zoom", "Meeting link", "Audio only".
struct LeadMeetingBadges: View {
    let meeting: LeadMeeting

    var body: some View {
        if meeting.providerLabel != nil || meeting.audioOnly {
            HStack(spacing: 6) {
                if let label = meeting.providerLabel {
                    Pill(text: label, systemImage: meeting.isMadeByProvider ? "video.fill" : "link")
                }
                if meeting.audioOnly { Pill(text: "Audio only", systemImage: "phone.fill") }
            }
            .accessibilityElement(children: .combine)
        }
    }
}

/// A note on a meeting: who wrote it (Snazzy Pro or a person), the summary, the next step, and the transcript
/// when there is one (loaded only when asked for).
struct LeadMeetingNoteRow: View {
    let note: LeadMeetingNote
    let showTranscript: () -> Void

    private var heading: String {
        if note.isFromSnazzy { return "From Snazzy Pro" }
        return [note.sourceLabel, note.authorName].compactMap { $0 }.joined(separator: " · ")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Label(heading, systemImage: note.isFromSnazzy ? "waveform" : "note.text")
                    .font(.wsCaption.weight(.semibold))
                    .foregroundStyle(.secondaryText)
                if let duration = note.durationText {
                    Text("· \(duration) call").font(.wsCaption).foregroundStyle(.secondaryText)
                }
            }
            if let summary = note.summary {
                Text(summary).font(.wsSubheadline).fixedSize(horizontal: false, vertical: true)
            }
            if let next = note.nextStep {
                Label("Next step: \(next)", systemImage: "arrow.forward.circle")
                    .font(.wsSubheadline)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if note.hasTranscript {
                Button("Read the transcript", systemImage: "text.quote", action: showTranscript)
                    .buttonStyle(.borderless)
                    .font(.wsSubheadline)
                    .frame(minHeight: 36)
                    .accessibilityIdentifier("lead.meetingNote.transcript.\(note.uuid)")
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 10))
        .accessibilityIdentifier("lead.meetingNote.\(note.uuid)")
    }
}

/// The call's transcript, fetched when opened (it can be long, so the meeting's notes don't carry it).
struct MeetingTranscriptSheet: View {
    let meetingUuid: String
    let note: LeadMeetingNote
    @Environment(\.services) private var services
    @Environment(\.dismiss) private var dismiss
    @State private var state: LoadState<LeadMeetingNote> = .idle
    @State private var copied = false

    var body: some View {
        NavigationStack {
            Group {
                switch state {
                case .idle, .loading:
                    ProgressView("Getting the transcript…").frame(maxWidth: .infinity, maxHeight: .infinity)
                case .failed(let error):
                    ErrorStateView(error: error) { Task { await load() } }
                case .loaded(let full):
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            if let summary = full.summary {
                                Text(summary).font(.wsBody.weight(.semibold))
                            }
                            Text(full.transcript ?? "No transcript came with these notes.")
                                .font(.wsBody)
                                .textSelection(.enabled)
                                .accessibilityIdentifier("meetingTranscript.text")
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                    }
                }
            }
            .navigationTitle(note.isFromSnazzy ? "Transcript from Snazzy Pro" : "Transcript")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .wsCancel) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc") {
                        UIPasteboard.general.string = state.value?.transcript
                        copied = true
                    }
                    .disabled(state.value?.transcript == nil)
                }
            }
        }
        .task { await load() }
    }

    private func load() async {
        state = .loading
        do {
            state = .loaded(try await services.leads.meetingNote(meetingUuid, noteUuid: note.uuid))
        } catch {
            state = .failed(error.asAPIError)
        }
    }
}
