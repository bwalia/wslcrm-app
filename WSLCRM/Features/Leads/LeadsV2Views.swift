import SwiftUI

// Leads v2 screens (OpsAPI leads plan phases 1-3), native like the rest of the app and the same as the web's
// `components/leads/HealthBar.tsx`, `SuggestionBar.tsx`, `EnquiriesPanel.tsx` and `IntakeCard.tsx`.

// MARK: - Health bar (top of Leads)

/// One green line when everything that feeds the Leads page works; otherwise the worst problem in one sentence,
/// with what to do about it. "All checks" opens the full list.
struct LeadsHealthSection: View {
    let health: LeadHealth
    /// May open the workspace's AI models (the fix for "No AI model"). A member who can't is told who can.
    var canSetUpAI = false
    @State private var showAll = false

    var body: some View {
        Section {
            if let worst = health.worst {
                VStack(alignment: .leading, spacing: 4) {
                    Label(worst.title, systemImage: worst.status.systemImage)
                        .font(.wsHeadline)
                        .foregroundStyle(worst.status.tone.textColor)
                    if let detail = worst.detail { Text(detail).font(.wsCaption).foregroundStyle(.secondaryText) }
                    if let fix = worst.fixLabel { fixLink(fix, href: worst.fixHref) }
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("leads.health.problem")
            } else {
                Label("Leads are flowing: everything is working", systemImage: "checkmark.circle.fill")
                    .foregroundStyle(Tone.success.textColor)
                    .accessibilityIdentifier("leads.health.ok")
            }
            DisclosureGroup("All checks", isExpanded: $showAll) {
                ForEach(health.checks) { check in
                    VStack(alignment: .leading, spacing: 2) {
                        Label(check.title, systemImage: check.status.systemImage)
                            .foregroundStyle(check.status.tone.textColor)
                        if let detail = check.detail { Text(detail).font(.wsCaption).foregroundStyle(.secondaryText) }
                    }
                }
            }
            .font(.wsCaption)
        }
    }

    /// Where to fix it, as a native screen when the app has one; otherwise what to do, in words.
    @ViewBuilder
    private func fixLink(_ label: String, href: String?) -> some View {
        if href == "/dashboard/namespace/ai" {
            if canSetUpAI {
                NavigationLink(label) { WorkspaceAIProvidersView() }.font(.wsCaption)
            } else {
                Text("Ask whoever runs your workspace to set one up. Until then, leads still arrive; only the AI's reading of them waits.")
                    .font(.wsCaption).foregroundStyle(.secondaryText)
            }
        } else if let href, href.hasPrefix("/dashboard/leads/"), !href.contains("?") {
            // "Open Tom Price": the one lead waiting for first contact.
            NavigationLink(label) { LeadDetailView(leadUuid: String(href.dropFirst("/dashboard/leads/".count))) }
                .font(.wsCaption)
        } else if let href, href.hasPrefix("/dashboard/leads?") {
            // "Show them" filters the web's list; here the leads are on this same screen, below.
            EmptyView()
        } else {
            Text(label).font(.wsCaption).foregroundStyle(.secondaryText)
        }
    }
}

// MARK: - Suggestions (lead detail)

/// “The AI suggests: move to Qualified, because…” with Accept and No. Shown only when the workspace's front door
/// is on; a person decides, the server checks the lead hasn't changed since.
struct LeadSuggestionsSection: View {
    let suggestions: [LeadSuggestion]
    let stageLabel: (LeadStage) -> String
    let canWork: Bool
    let decide: (LeadSuggestion, Bool) async -> Void
    @State private var busy: String?

    var body: some View {
        DetailSection("Suggested", systemImage: "lightbulb") {
            ForEach(suggestions) { s in
                VStack(alignment: .leading, spacing: 8) {
                    Label(s.sentence(stageLabel: s.to.map(stageLabel) ?? "another stage"), systemImage: "lightbulb.fill")
                        .font(.wsBody)
                        .foregroundStyle(Tone.warning.textColor)
                    if let quote = s.quote {
                        Text("They wrote: “\(quote)”").font(.wsCaption).foregroundStyle(.secondaryText)
                    }
                    if canWork {
                        HStack {
                            Button("Accept") { run(s, true) }
                                .buttonStyle(.borderedProminent)
                                .accessibilityIdentifier("lead.suggestion.accept")
                            Button("No") { run(s, false) }
                                .buttonStyle(.bordered)
                                .accessibilityIdentifier("lead.suggestion.dismiss")
                            if busy == s.uuid { ProgressView() }
                        }
                        .disabled(busy != nil)
                        .controlSize(.large)
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    private func run(_ s: LeadSuggestion, _ accept: Bool) {
        busy = s.uuid
        Task {
            await decide(s, accept)
            busy = nil
        }
    }
}

// MARK: - An automatic move, at the top of the lead

/// "A rule moved this lead to Qualified: we sent them quote Q-1042" with Undo, near the top while it can still be
/// undone, so nobody has to find it at the bottom of the timeline.
struct LeadAutoMoveSection: View {
    let item: LeadTimelineItem
    let canUndo: Bool
    let busy: Bool
    let undo: () -> Void

    var body: some View {
        DetailSection(item.movedBy == "ai" ? "The AI moved this lead" : "Moved automatically", systemImage: "wand.and.stars",
                      footer: canUndo ? "If this is wrong, tap Undo and the lead goes back where it was." : nil) {
            VStack(alignment: .leading, spacing: 6) {
                Text(item.title).font(.wsHeadline)
                if let detail = item.detail?.trimmedOrNil {
                    Text("Because: \(detail)").font(.wsBody).foregroundStyle(.secondaryText)
                }
                if let at = item.at {
                    Text(Formatters.dateTime(at) ?? "").font(.wsCaption).foregroundStyle(.secondaryText)
                }
                if canUndo {
                    HStack {
                        Button("Undo this move", action: undo)
                            .buttonStyle(.bordered)
                            .controlSize(.large)
                            .disabled(busy)
                            .accessibilityIdentifier("lead.autoMove.undo")
                        if busy { ProgressView() }
                    }
                }
            }
            .padding(.vertical, 2)
        }
    }
}

// MARK: - Messages from the lead's person (lead detail)

/// Every message from this person, from any channel. Hidden while nothing is recorded.
struct LeadMessagesSection: View {
    let messages: [LeadEnquiry]

    var body: some View {
        DetailSection("Messages (\(messages.count))", systemImage: "bubble.left.and.bubble.right",
                      footer: "“Not verified” means anyone could have typed it: it never moves the lead by itself.") {
            ForEach(messages) { m in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(m.channelLabel).font(.wsHeadline)
                        StatusBadge(text: m.trust.label, systemImage: m.trust.systemImage, tone: m.trust.tone)
                        Spacer()
                        if let at = m.receivedAt {
                            Text(at, format: .dateTime.day().month().hour().minute())
                                .font(.wsCaption).foregroundStyle(.secondaryText)
                        }
                    }
                    if let body = m.body { Text(body).font(.wsBody) }
                    if !m.thisLead, let other = m.leadUuid {
                        NavigationLink("On another of their leads") { LeadDetailView(leadUuid: other) }.font(.wsCaption)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }
}

// MARK: - Settings: the front door and stages (lead settings)

struct LeadIntakeSettingsSections: View {
    @Binding var intake: LeadIntakeSettings
    @Binding var stages: LeadStageSettings
    let report: LeadIntakeReport?
    let canEdit: Bool
    let copyNow: () async -> Void
    @State private var copying = false

    var body: some View {
        Section {
            Picker("Front door", selection: $intake.engine) {
                ForEach(LeadIntakeEngine.allCases) { Text($0.label).tag($0) }
            }
            .accessibilityIdentifier("leadSettings.intakeEngine")
            LabeledContent("Country code for local numbers") {
                TextField("44", text: $intake.phoneCountryCode)
                    .keyboardType(.numberPad).multilineTextAlignment(.trailing).frame(maxWidth: 80)
            }
        } header: {
            Text("One front door")
        } footer: {
            Text(intake.engine == .on ? intake.engine.help
                 : intake.engine.help + " Try it first, check the differences for two weeks, then turn it on.")
        }

        if intake.engine.runsStages {
            Section {
                Picker("How much the AI may do", selection: $stages.aiMode) {
                    ForEach(LeadStageAIMode.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.navigationLink)
                .accessibilityIdentifier("leadSettings.aiMode")
                Stepper("Quiet after \(stages.quietAttempts) attempts", value: $stages.quietAttempts, in: 1...20)
                Stepper("…and no reply for \(stages.quietDays) days", value: $stages.quietDays, in: 1...365)
                Toggle("Pause automation", isOn: $stages.paused)
                    .accessibilityIdentifier("leadSettings.pause")
            } header: {
                Text("Stages that move by themselves")
            } footer: {
                Text("\(stages.aiMode.help) The AI never marks a lead Lost or Won and never contacts anyone. "
                     + "A quiet lead goes to Nurture, to be contacted again \(stages.quietDays) days later. "
                     + "Paused: every move waits for a person.")
            }
        }

        if let report, report.engine != .off {
            Section {
                Text("\(report.people) people, \(report.enquiries) messages recorded.")
                if report.backfillLeft > 0 {
                    Text("\(report.backfillLeft) of \(report.leads) leads still to copy in (done every hour).")
                        .foregroundStyle(.secondaryText)
                    if canEdit {
                        Button {
                            copying = true
                            Task { await copyNow(); copying = false }
                        } label: {
                            HStack { Text("Copy leads now"); if copying { Spacer(); ProgressView() } }
                        }
                        .disabled(copying)
                    }
                } else {
                    Text("Every lead is copied in.").foregroundStyle(.secondaryText)
                }
                if report.differences.isEmpty {
                    Label("No differences from today’s matching in 14 days", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(Tone.success.textColor)
                } else {
                    ForEach(report.differences) { d in
                        LabeledContent(d.label) { Text("\(d.n)").monospacedDigit() }
                    }
                }
                if let stages = report.stages {
                    if stages.stoppedEverywhere {
                        Text("Automation is stopped for every workspace on this server.").foregroundStyle(Tone.danger.textColor)
                    }
                    let counts = stages.counts.sorted { $0.key < $1.key }
                        .map { "\(LeadIntakeReport.outcomeLabels[$0.key] ?? $0.key) \($0.value)" }
                    Text("Stage moves, 14 days: " + (counts.isEmpty ? "nothing yet" : counts.joined(separator: " · ")))
                    if stages.autoMoves > 0 {
                        Text("\(stages.undone) of \(stages.autoMoves) automatic moves undone in 30 days.")
                            .foregroundStyle(.secondaryText)
                    }
                    // Each one opens its lead, to check it or undo the move there.
                    ForEach(stages.recent.prefix(10)) { r in
                        let row = VStack(alignment: .leading, spacing: 2) {
                            Text("\(LeadIntakeReport.outcomeLabels[r.outcome] ?? r.outcome): \(r.leadName ?? "Lead")"
                                 + (r.toStatus.map { " → \(LeadStage(rawValue: $0)?.label ?? $0)" } ?? ""))
                                .font(.wsCaption)
                            if let reason = r.reason { Text(reason).font(.wsCaption).foregroundStyle(.secondaryText) }
                        }
                        if let uuid = r.leadUuid {
                            NavigationLink { LeadDetailView(leadUuid: uuid) } label: { row }
                        } else {
                            row
                        }
                    }
                }
            } header: {
                Text("What the front door has done")
            }
        }
    }
}
