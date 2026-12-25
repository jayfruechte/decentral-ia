import SwiftUI

/// Passing signed Bitcoin transactions along the mesh, from someone without internet to someone who has it.
struct BitcoinScreen: View {
    @Environment(AppModel.self) private var model
    @State private var sending = false

    private var received: [Relay] { model.relays.filter { $0.from != nil } }
    private var mine: [Relay] { model.relays.filter { $0.from == nil } }

    var body: some View {
        List {
            Section {
                Button("Send a signed transaction", systemImage: "paperplane") { sending = true }
            } footer: {
                Text("This carries a transaction your wallet has already signed to someone with internet, who submits it for you. Until they do, nothing is paid. This isn't a wallet: never type a seed phrase or private key here.")
            }
            if !model.partialRelays.isEmpty {
                Section("Arriving") {
                    ForEach(model.partialRelays) { partial in
                        VStack(alignment: .leading, spacing: 4) {
                            Text("From \(partial.senderName)")
                            ProgressView(value: Double(partial.have.count), total: Double(partial.count))
                                .accessibilityLabel("\(partial.have.count) of \(partial.count) parts")
                            Text("\(partial.have.count) of \(partial.count) parts are here. Missing part\(partial.missing.count == 1 ? "" : "s") \(partial.missing.map(String.init).joined(separator: ", ")).")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            if !received.isEmpty {
                Section {
                    ForEach(received) { row($0) }
                        .onDelete { offsets in offsets.map { received[$0] }.forEach(model.delete) }
                } header: {
                    Text("Received, to submit")
                }
            }
            if !mine.isEmpty {
                Section("Sent from this phone") {
                    ForEach(mine) { row($0) }
                        .onDelete { offsets in offsets.map { mine[$0] }.forEach(model.delete) }
                }
            }
        }
        .navigationTitle("Bitcoin transactions")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $sending) { RelayComposer() }
    }

    private func row(_ relay: Relay) -> some View {
        NavigationLink {
            RelayDetail(relay: relay)
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(relay.transaction.txid).font(.callout.monospaced()).lineLimit(1).truncationMode(.middle)
                Text([relay.from == nil ? relay.channel : "From \(relay.senderName)", relay.network == .main ? nil : relay.network.title,
                      relay.at.formatted(date: .abbreviated, time: .shortened)].compactMap { $0 }.joined(separator: " · "))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

/// What a transaction pays, as far as the transaction itself says.
private struct TransactionFacts: View {
    var transaction: BitcoinTransaction
    var network: BitcoinNetwork

    var body: some View {
        Section {
            VStack(alignment: .leading, spacing: 4) {
                Text("Transaction ID").font(.caption).foregroundStyle(.secondary)
                Text(transaction.txid).font(.callout.monospaced()).textSelection(.enabled)
            }
            ForEach(Array(transaction.outputs.enumerated()), id: \.offset) { _, output in
                VStack(alignment: .leading, spacing: 4) {
                    Text(output.bitcoin).font(.headline)
                    Text(output.address(on: network) ?? "No ordinary address").font(.callout.monospaced()).textSelection(.enabled)
                }
            }
        } header: {
            Text("What it says")
        } footer: {
            Text("One of these amounts is often change going back to the sender. The fee isn't shown, because the transaction doesn't say how much is being spent. The app hasn't checked the signatures or whether the coins are still unspent.")
        }
    }
}

struct RelayComposer: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var text = ""
    @State private var network = BitcoinNetwork.main
    @State private var scanning = false
    @State private var confirming = false
    @State private var error: String?

    private var result: Result<BitcoinTransaction, Error>? {
        text.allSatisfy(\.isWhitespace) ? nil : Result { try BitcoinTransaction(hex: text) }
    }

    var body: some View {
        let transaction = try? result?.get()
        NavigationStack {
            Form {
                Section {
                    TextField("Signed transaction, as hex", text: $text, axis: .vertical).lineLimit(3...6)
                        .font(.callout.monospaced()).textInputAutocapitalization(.never).autocorrectionDisabled()
                    PasteButton(payloadType: String.self) { strings in
                        if let first = strings.first { DispatchQueue.main.async { text = first } }
                    }
                    Button("Scan it from a wallet", systemImage: "qrcode.viewfinder") { scanning = true }
                    Picker("Network", selection: $network) { ForEach(BitcoinNetwork.allCases) { Text($0.title).tag($0) } }
                    if case .failure(let problem)? = result { Text(problem.localizedDescription).foregroundStyle(.red) }
                } footer: {
                    Text("Never paste a seed phrase or private key.")
                }
                if let transaction {
                    TransactionFacts(transaction: transaction, network: network)
                    Section {
                        Button("Send by radio…", systemImage: "paperplane") { confirming = true }
                            .disabled(model.channel?.isPrivate != true)
                        if let error { Text(error).foregroundStyle(.red) }
                    } footer: {
                        VStack(alignment: .leading, spacing: 4) {
                            let parts = RelayFrame.split(transaction, network: network).count
                            Text("\(parts) radio message\(parts == 1 ? "" : "s"), sent after any reports and chat.")
                            if let channel = model.channel {
                                Text(channel.isPrivate
                                    ? "Goes to \(channel.title). Everyone on it can see this transaction, submit it, and tell it came from your radio."
                                    : "\(channel.title) is public. Choose a private channel on the Radio tab first.")
                            } else {
                                Text("Connect a radio once to choose a channel.")
                            }
                        }
                    }
                }
            }
            .navigationTitle("Send a transaction")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .sheet(isPresented: $scanning) {
                ScanSheet(accepts: { (try? BitcoinTransaction(hex: $0)) != nil }) { code in
                    text = code
                    scanning = false
                }
            }
            .alert("Send this transaction?", isPresented: $confirming) {
                Button("Send by radio") { if let transaction { send(transaction) } }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Once it's out, anyone on the channel can submit it, and you can't take it back.")
            }
        }
    }

    private func send(_ transaction: BitcoinTransaction) {
        do {
            try model.send(transaction, network: network)
            dismiss()
        } catch {
            self.error = "It couldn't be queued. (\(error))"
        }
    }
}

struct RelayDetail: View {
    @Environment(AppModel.self) private var model
    var relay: Relay
    @State private var copied = false
    @State private var problem: String?

    private var hex: String { DIA1.hex(relay.transaction.raw) }

    var body: some View {
        List {
            if relay.from == nil { progress } else { submit }
            TransactionFacts(transaction: relay.transaction, network: relay.network)
        }
        .navigationTitle(relay.network == .main ? "Transaction" : "\(relay.network.title) transaction")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var submit: some View {
        Section {
            LabeledContent("From", value: relay.senderName)
            Button(copied ? "Copied" : "Copy the transaction", systemImage: copied ? "checkmark" : "doc.on.doc") {
                UIPasteboard.general.string = hex
                copied = true
            }
            ShareLink("Share it", item: hex)
            if relay.transaction.raw.count <= 500, let image = ContactsScreen.qr(hex) {
                Image(uiImage: image).interpolation(.none).resizable().scaledToFit().frame(maxWidth: 300)
                    .frame(maxWidth: .infinity).accessibilityLabel("The transaction as a QR code")
            }
        } header: {
            Text("Submit it for them")
        } footer: {
            Text("Nothing is paid until someone submits this to the Bitcoin network. When you have internet, paste this into a wallet or node that can broadcast a raw transaction. This app doesn't do it for you. Then tell the sender in chat, because their app can't know.")
        }
    }

    private var progress: some View {
        let parts = model.parts(of: relay), count = RelayFrame.split(relay.transaction, network: relay.network).count
        return Section {
            ForEach(0..<count, id: \.self) { i in
                VStack(alignment: .leading, spacing: 4) {
                    LabeledContent("Part \(i + 1) of \(count)", value: parts[i]?.state.label ?? "Not queued")
                    if let item = parts[i], item.state == .waiting, let why = model.holdReason(item) {
                        Text(why).font(.caption).foregroundStyle(.secondary)
                    }
                    if parts[i] == nil || parts[i]?.state != .sending && (parts[i]?.state != .waiting || parts[i]?.isStale(at: model.now) == true) {
                        Button("Send this part again") { send([i]) }.font(.subheadline).buttonStyle(.borderless)
                    }
                }
            }
            Button("Send all of it again", systemImage: "arrow.clockwise") { send(nil) }
            if let problem { Text(problem).foregroundStyle(.red) }
        } header: {
            Text("Sending on \(relay.channel)")
        } footer: {
            Text("“Sent to radio” doesn't mean anyone received it, and nothing is paid until someone submits it to the Bitcoin network. If someone says a part is missing, send that part again.")
        }
    }

    private func send(_ parts: Set<Int>?) {
        do {
            try model.send(relay.transaction, network: relay.network, parts: parts, channel: relay.channel)
            problem = nil
        } catch {
            problem = "It couldn't be queued. Connect a radio that has this private channel."
        }
    }
}
