// Daybook is for accountants and has no leads, so it offers no lead commands.
#if !DAYBOOK
import AppIntents
import UIKit

/// "Hey Siri, who's waiting for me in Workstation CRM?": three lead commands, by voice (and in Shortcuts).
/// Nothing is saved until the person has heard it read back and said yes. Sending emails, prices or contracts is
/// deliberately not here: these are used while driving.
enum SiriSession {
    /// The running app's own objects, set as it starts. Siri shares its API client: a second one would refresh the
    /// sign-in separately and the two would sign each other out.
    @MainActor static var environment: AppEnvironment?

    /// The lead calls, once this person may use them by voice; throws what to say instead.
    @MainActor static func leads() async throws -> SiriLeads {
        guard let environment else { throw SiriProblem.failed("Open the app once, then ask again.") }
        let workspace = environment.session.workspace?.uuid ?? SessionStore.savedWorkspaceUuid()
        let refusal = SiriAccess.saved().refusal(isLocked: !UIApplication.shared.isProtectedDataAvailable,
                                                 isSignedIn: await environment.client.hasTokens,
                                                 hasWorkspace: workspace != nil)
        if let refusal { throw refusal }
        guard let workspace else { throw SiriProblem.noWorkspace }
        return SiriLeads(client: environment.client, workspaceUuid: workspace)
    }
}

extension SiriProblem: CustomLocalizedStringResourceConvertible {
    var localizedStringResource: LocalizedStringResource { "\(words)" }
}

struct WhoIsWaitingIntent: AppIntent {
    static let title: LocalizedStringResource = "Who's waiting for me?"
    static let description = IntentDescription("Says which leads are waiting for an answer.")
    static let openAppWhenRun = false
    /// `SiriAccess` decides instead: the person chooses whether it works while the device is locked.
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let today = try await SiriSession.leads().today()
        return .result(dialog: "\(SiriWords.waiting(today))")
    }
}

struct RemindToCallIntent: AppIntent {
    static let title: LocalizedStringResource = "Remind me to call a lead"
    static let description = IntentDescription("Plans a call on a lead, after reading it back to you.")
    static let openAppWhenRun = false
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    @Parameter(title: "Who")
    var person: String?

    @Parameter(title: "When")
    var when: Date?

    static var parameterSummary: some ParameterSummary { Summary("Remind me to call \(\.$person) at \(\.$when)") }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        // Checked before asking anything: no point answering questions to be told to sign in.
        let leads = try await SiriSession.leads()
        let name = try await SiriAsk.text(person, $person, "Who do you want to call?")
        let lead = try await SiriAsk.lead(name, $person, leads, openOnly: true)
        let date: Date
        if let when { date = when } else { date = try SiriAsk.given(await $when.requestValue("When should I remind you?")) }
        guard date > Date() else { throw SiriProblem.inThePast }

        let time = SiriWords.when(date)
        try await requestConfirmation(result: .result(dialog: "Remind you to call \(SiriWords.who(lead)) \(time)?"))
        try await leads.remindToCall(lead, at: date)
        return .result(dialog: "Done. I'll remind you to call \(lead.name) \(time).")
    }
}

struct AddLeadNoteIntent: AppIntent {
    static let title: LocalizedStringResource = "Add a note to a lead"
    static let description = IntentDescription("Saves a note on a lead, after reading it back to you. Your team can see it.")
    static let openAppWhenRun = false
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    @Parameter(title: "Who")
    var person: String?

    @Parameter(title: "Note")
    var note: String?

    static var parameterSummary: some ParameterSummary { Summary("Add \(\.$note) to \(\.$person)") }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let leads = try await SiriSession.leads()
        let name = try await SiriAsk.text(person, $person, "Who is the note about?")
        let lead = try await SiriAsk.lead(name, $person, leads, openOnly: false)
        let text = try await SiriAsk.text(note, $note, "What should the note say?")

        try await requestConfirmation(result: .result(dialog: "Add this note to \(SiriWords.who(lead)): \(text)?"))
        try await leads.addNote(text, to: lead)
        return .result(dialog: "Done. The note is on \(lead.name).")
    }
}

/// The questions the commands ask on the way.
private enum SiriAsk {
    static func given<T>(_ value: T?) throws -> T {
        guard let value else { throw SiriProblem.empty }
        return value
    }

    static func text(_ value: String?, _ parameter: IntentParameter<String?>, _ question: IntentDialog) async throws -> String {
        if let value = value?.trimmedOrNil { return value }
        let answer: String? = try await parameter.requestValue(question)
        return try given(answer?.trimmedOrNil)
    }

    /// The lead meant by a name, asking which when several match.
    static func lead(_ name: String, _ parameter: IntentParameter<String?>, _ leads: SiriLeads,
                     openOnly: Bool) async throws -> LeadCard {
        let found = try await leads.find(name)
        guard !found.isEmpty else { throw SiriProblem.notFound(name) }
        let usable = openOnly ? found.filter { LeadStage.open.contains($0.stage) } : found
        guard let first = usable.first else { throw SiriProblem.closed(found[0].name) }
        if usable.count == 1 { return first }
        // More than a few can't be told apart by ear.
        guard usable.count <= 5 else { throw SiriProblem.tooMany(name) }
        let choices = SiriWords.choices(usable)
        let chosen: String? = try await parameter.requestDisambiguation(among: choices, dialog: "Which one?")
        guard let index = choices.firstIndex(where: { $0 == chosen }) else { throw SiriProblem.empty }
        return usable[index]
    }
}

/// The phrases that work straight after installing, with no set-up. Apple requires the app's name in each.
struct WorkstationShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: WhoIsWaitingIntent(),
                    phrases: ["Who's waiting for me in \(.applicationName)",
                              "Who is waiting for me in \(.applicationName)",
                              "Ask \(.applicationName) who's waiting for me",
                              "Who's waiting in \(.applicationName)",
                              "Which leads are waiting in \(.applicationName)",
                              "What do I have to do in \(.applicationName)"],
                    shortTitle: "Who's waiting?", systemImageName: "person.wave.2")
        AppShortcut(intent: RemindToCallIntent(),
                    phrases: ["Set a call reminder in \(.applicationName)",
                              "Add a call reminder in \(.applicationName)",
                              "Plan a call in \(.applicationName)",
                              "Remind me to call a lead in \(.applicationName)",
                              "Remind me to call someone in \(.applicationName)"],
                    shortTitle: "Call reminder", systemImageName: "phone.badge.clock")
        AppShortcut(intent: AddLeadNoteIntent(),
                    phrases: ["Add a note in \(.applicationName)",
                              "Add a lead note in \(.applicationName)",
                              "Take a note in \(.applicationName)",
                              "Add a note to a lead in \(.applicationName)"],
                    shortTitle: "Add a note", systemImageName: "note.text.badge.plus")
    }
}
#endif
