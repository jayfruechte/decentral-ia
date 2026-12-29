import SwiftUI

/// Who organizes the group on this channel and, when it's you, what each contact does.
struct RolesScreen: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        List {
            if let channel = model.channel, channel.isPrivate, channel.tag != nil {
                organizerSection(channel)
                if model.isOrganizer { giving } else if model.organizer != nil { given(channel) }
            } else {
                Text(model.channel?.isPrivate == true
                     ? "Connect your radio once so the app can recognize this channel."
                     : "Roles need a private channel. Pick one on the Radio tab.")
            }
        }
        .navigationTitle("Group roles")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var myKey: Data? { model.identity?.key.publicKey.rawRepresentation }
    private var active: [ContactEntry] { model.contacts.filter { !$0.revoked } }
    /// The chosen key can't be used any more: it was revoked, or it was yours and you replaced it.
    private var isLost: Bool { model.organizer.map { key in key != myKey && !active.contains { $0.publicKey == key } } ?? false }

    private func organizerSection(_ channel: RadioChannel) -> some View {
        Section {
            Picker("Organizer", selection: Binding(get: { model.organizer }, set: { model.chooseOrganizer($0) })) {
                Text("Nobody").tag(Data?.none)
                if let myKey { Text("Me").tag(Data?.some(myKey)) }
                ForEach(active) { Text($0.callsign).tag(Data?.some($0.publicKey)) }
                if isLost { Text("A revoked key").tag(model.organizer) }
            }
            if isLost { Text("This organizer's key was revoked, so none of their roles show.").font(.footnote) }
        } header: {
            Text(channel.title)
        } footer: {
            Text("An organizer says who sends reports, adds follow-ups or checks reports. You'll see it beside what those people sign.")
        }
    }

    @ViewBuilder private var giving: some View {
        Section {
            if active.isEmpty { Text("Add a contact first: Radio tab, Signing and contacts.") }
            ForEach(active) { contact in
                NavigationLink { RoleEditor(contact: contact) } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(contact.callsign)
                        Text(model.givenRoles[contact.publicKey].map { $0.rights.isEmpty ? "Role taken back" : $0.rights.summary } ?? "No role")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        } header: {
            Text("Contacts")
        } footer: {
            Text("Roles are labels, not locks. Anyone with the channel key can still read and send everything. To remove someone, change the channel key. People see your roles only if they have you as a contact and chose you.")
        }
    }

    @ViewBuilder private func given(_ channel: RadioChannel) -> some View {
        if !isLost {
            let members = (model.groupRoles[channel.title]?.members ?? [:]).map { (key: $0.key, name: name($0.key), rights: $0.value) }
                .sorted { ($0.name ?? "~", $0.key.hexString) < ($1.name ?? "~", $1.key.hexString) }
            Section("Their roles") {
                if members.isEmpty { Text("Nothing heard from them yet. Ask them to send the roles again.") }
                ForEach(members, id: \.key) { member in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(member.name ?? "Unknown key")
                        if member.name == nil { Text(DIA1.readable(member.key)).font(.caption.monospaced()).foregroundStyle(.secondary) }
                        Text(member.rights.summary).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func name(_ key: Data) -> String? { key == myKey ? "You" : active.first { $0.publicKey == key }?.callsign }
}

/// What one contact does, and telling the group.
private struct RoleEditor: View {
    @Environment(AppModel.self) private var model
    var contact: ContactEntry
    @State private var rights: MemberRole.Rights?
    @State private var problem: String?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let given = model.givenRoles[contact.publicKey], chosen = rights ?? given?.rights ?? []
            let changed = chosen != (given?.rights ?? [])
            Form {
                Section {
                    ForEach(MemberRole.Rights.named, id: \.title) { one in
                        Toggle(one.title, isOn: Binding(get: { chosen.contains(one.rights) }, set: { on in
                            rights = on ? chosen.union(one.rights) : chosen.subtracting(one.rights)
                        }))
                    }
                }
                Section {
                    if let given {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(given.rights.isEmpty ? "You took their role back" : "You told the group: \(given.rights.summary)")
                            Text(delivery(given, at: context.date)).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    if changed {
                        Button(chosen.isEmpty ? "Take back their role" : "Send to the group", systemImage: "person.2") { send(chosen) }
                    } else if let given, canRepeat(given, at: context.date) {
                        Button("Send again", systemImage: "arrow.clockwise") { send(given.rights) }
                    }
                    if let problem { Text(problem).font(.footnote).foregroundStyle(.red) }
                } footer: {
                    Text("Everyone on the channel can see your key, theirs and this role. Nobody confirms getting it. Send it again when someone joins or was out of range.")
                }
            }
        }
        .navigationTitle(contact.callsign)
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Not while one is still on its way.
    private func canRepeat(_ given: GivenRole, at now: Date) -> Bool {
        guard let item = given.item else { return true }
        return item.state != .sending && (item.state != .waiting || item.isStale(at: now))
    }

    private func delivery(_ given: GivenRole, at now: Date) -> String {
        guard let item = given.item else { return "From your other device" }
        if item.state == .waiting, item.isStale(at: now) { return "Not sent. More than 15 minutes old" }
        return item.state == .waiting ? [item.state.label, model.holdReason(item)].compactMap { $0 }.joined(separator: ". ") : item.state.label
    }

    private func send(_ chosen: MemberRole.Rights) {
        do {
            try model.give(chosen, to: contact.publicKey)
            (rights, problem) = (nil, nil)
        } catch {
            problem = "It couldn't be sent."
        }
    }
}

private extension Data {
    var hexString: String { map { String(format: "%02x", $0) }.joined() }
}
