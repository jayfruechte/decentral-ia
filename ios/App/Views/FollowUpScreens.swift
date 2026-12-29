import SwiftUI

/// What people have added to a report since, and a way to add to it.
struct FollowUpSection: View {
    @Environment(AppModel.self) private var model
    var report: Report
    @Binding var writing: Bool

    /// Ours that the list below doesn't show yet.
    private var unsent: [Outgoing] {
        let shown = Set(report.followUps.map(\.key))
        return model.outgoing.filter { item in
            guard item.kind == .followUp, item.state != .dismissed, item.channel == report.channel,
                  !shown.contains(ReportKey(from: item.from ?? 0, packet: item.packet)),
                  let followUp = FollowUp(DIA1.split(item.text).body) else { return false }
            switch followUp.target {
            case .report(let id): return report.reportID?.hasPrefix(id) == true
            case .transmission(let key): return key == report.key || report.repeats.contains(key)
            }
        }
    }

    var body: some View {
        if !report.followUps.isEmpty || !unsent.isEmpty || report.takesFollowUps {
            Section {
                ForEach(report.followUps) { FollowUpRow(report: report, entry: $0) }
                ForEach(unsent) { OutgoingRow(item: $0) }
                if report.saidEnded, !report.isDeclined, !model.lifetimes.isExpired(report, at: model.now) {
                    Button("Take it off the map", systemImage: "mappin.slash") { model.keep(report, until: Date()) }
                }
                if report.takesFollowUps {
                    Button("Add an update", systemImage: "plus.bubble") { writing = true }
                }
            } header: {
                Text("Updates")
            } footer: {
                if !report.followUps.isEmpty {
                    Text("These are what people say, not checked facts. They don't move the pin, change your review or take the report off your map.")
                }
            }
        }
    }
}

struct FollowUpRow: View {
    @Environment(AppModel.self) private var model
    var report: Report
    var entry: FollowUp.Entry

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if entry.followUp.word == .ended {
                Label("Reported over", systemImage: "flag.checkered").font(.subheadline.bold())
            }
            Text(entry.followUp.details).textSelection(.enabled)
            Text("\(report.author(of: entry))\(entry.signerKey != nil && report.author(of: entry) == "You" ? ", signed" : "") · \(entry.at.formatted(date: .abbreviated, time: .shortened))")
                .font(.caption).foregroundStyle(.secondary)
            if let role = model.roleLabel(of: entry) { Text(role).font(.caption).foregroundStyle(.secondary) }
            if let item = model.outgoing.first(where: { $0.packet == entry.key.packet && $0.from == entry.key.from }) {
                if item.state != .sent { Text(item.state.label).font(.caption).foregroundStyle(.secondary) }
                if let signature = model.signature(of: item), signature.state != .sent {
                    SignatureStatus(report: item, signature: signature)
                }
            }
        }
        .padding(.vertical, 2)
    }
}

struct FollowUpComposer: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var report: Report
    @State private var word = FollowUp.Word.update
    @State private var details = ""
    @State private var sign = true
    @State private var confirmingPublic = false
    @State private var error: String?

    private var signing: Bool { sign && model.identity != nil }
    private var limit: Int { signing ? Compose.maxBytes - DIA1.suffixBytes : Compose.maxBytes }
    private var followUp: FollowUp { FollowUp(word, on: report, details: details) }
    private var channel: RadioChannel? { model.channels.first { $0.title == report.channel } }

    var body: some View {
        let text = followUp.text, bytes = Compose.bytes(text)
        NavigationStack {
            Form {
                Section {
                    Text(report.displayText).foregroundStyle(.secondary)
                    Picker("What's new", selection: $word) {
                        Text("Update").tag(FollowUp.Word.update)
                        Text("It's over").tag(FollowUp.Word.ended)
                    }
                    .pickerStyle(.segmented)
                    TextField(word == .ended ? "Such as: fire's out" : "Such as: one lane open", text: $details, axis: .vertical)
                        .lineLimit(2...5)
                } footer: {
                    Text(word == .ended ? "Other people decide for themselves whether to take it off their maps." : "This adds to the report. It doesn't change it.")
                }
                if model.identity != nil {
                    Section {
                        Toggle("Sign this update", isOn: $sign)
                    } footer: {
                        Text("It takes a second radio message.")
                    }
                }
                Section {
                    if !followUp.details.isEmpty { Text(text).font(.callout.monospaced()) }
                } header: {
                    Text("What will be sent")
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(bytes) of \(limit) bytes").foregroundStyle(bytes > limit ? .red : .secondary)
                        if let channel {
                            Text("Goes to \(channel.title) (\(channel.isPrivate ? "private key" : "public")). No location is added. Nothing confirms anyone received it.")
                        } else {
                            Text("Your radio has no channel named \(report.channel), where this report came from.")
                        }
                        Text("This app can't summon help. In an emergency, call 911 or your local emergency number.")
                        if let error { Text(error).foregroundStyle(.red) }
                    }
                }
            }
            .navigationTitle("Add an update")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Send") { send() }.disabled(channel == nil || followUp.details.isEmpty || bytes > limit)
                }
            }
            .alert("Send on a public channel?", isPresented: $confirmingPublic) {
                Button("Send") { send(publicConfirmed: true) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Anyone can read \(report.channel).")
            }
        }
    }

    private func send(publicConfirmed: Bool = false) {
        do {
            try model.sendFollowUp(followUp, on: report, sign: signing, publicConfirmed: publicConfirmed)
            dismiss()
        } catch is Outbox.NeedsPublicConfirmation {
            confirmingPublic = true
        } catch let problem as Compose.Problem {
            error = problem.message
        } catch {
            self.error = "It couldn't be queued. (\(error))"
        }
    }
}
