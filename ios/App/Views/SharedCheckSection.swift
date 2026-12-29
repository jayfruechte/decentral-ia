import SwiftUI

/// Who says they checked a report, and telling the group that you did.
struct SharedCheckSection: View {
    @Environment(AppModel.self) private var model
    var report: Report
    @State private var problem: String?

    var body: some View {
        let checks = report.checks, mine = checks.mine
        if !checks.contacts.isEmpty || checks.unknown > 0 || mine != nil || report.canShareCheck {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                Section {
                    if !checks.contacts.isEmpty {
                        LabeledContent("Contacts", value: checks.contacts.formatted(.list(type: .and)))
                    }
                    if checks.unknown > 0 {
                        LabeledContent("Keys you don't know", value: "\(checks.unknown)")
                    }
                    if let chosen = model.chosenCheckers(of: report) { Text(chosen).font(.callout) }
                    if let mine { status(mine, at: context.date) }
                    buttons(mine, at: context.date)
                    if let problem { Text(problem).font(.footnote).foregroundStyle(.red) }
                } header: {
                    Text("Who says they checked it")
                } footer: {
                    Text(footer(checks))
                }
            }
        }
    }

    @ViewBuilder private func status(_ mine: ReportChecks.Mine, at now: Date) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(mine.checked ? "You told the group you checked it" : "You took back that you checked it")
            Text(delivery(mine, at: now)).font(.caption).foregroundStyle(.secondary)
        }
        if mine.checked, report.verdict != .verified {
            Text("It's no longer verified here, but the group was told you checked it.").font(.footnote)
        }
    }

    private func delivery(_ mine: ReportChecks.Mine, at now: Date) -> String {
        guard let item = mine.item else { return "From your other device" }
        if item.state == .waiting, item.isStale(at: now) { return "Not sent. More than 15 minutes old" }
        return item.state == .waiting ? [item.state.label, model.holdReason(item)].compactMap { $0 }.joined(separator: ". ") : item.state.label
    }

    @ViewBuilder private func buttons(_ mine: ReportChecks.Mine?, at now: Date) -> some View {
        let unsure = mine?.item.map { $0.state == .failed || $0.state == .uncertain || $0.isStale(at: now) } ?? false
        if model.identity != nil {
            if report.canShareCheck, mine?.checked != true || unsure {
                Button(mine?.checked == true ? "Tell the group again" : "Tell the group you checked it", systemImage: "person.2") { share(true) }
            }
            if let mine, mine.checked || unsure {
                Button(mine.checked ? "Take it back" : "Take it back again", systemImage: "arrow.uturn.backward") { share(false) }
            }
        } else if report.canShareCheck {
            Text("To tell the group you checked it, make your key first: Radio tab, Signing and contacts.").font(.footnote).foregroundStyle(.secondary)
        }
    }

    private func share(_ checked: Bool) {
        do {
            try model.share(report, checked: checked)
            problem = nil
        } catch is Outbox.NeedsPrivateChannel {
            problem = "\(report.channel) is public. This is only sent on a private channel."
        } catch is AppModel.NoChannel {
            problem = "Your radio has no channel named \(report.channel)."
        } catch {
            problem = "It couldn't be sent."
        }
    }

    private func footer(_ checks: ReportChecks) -> String {
        if !checks.contacts.isEmpty || checks.unknown > 0 {
            return "This doesn't verify it on your map. Decide for yourself. One person can have several keys."
        }
        return checks.mine == nil && model.identity != nil
            ? "Everyone on \(report.channel) would see your key and that you checked this. Your note and any pin you moved stay here."
            : ""
    }
}
