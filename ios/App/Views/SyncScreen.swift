import SwiftUI

/// Copies reviews and the private map to and from the owner's own desktop station.
struct SyncScreen: View {
    @Environment(AppModel.self) private var model
    @State private var scanning = false
    @State private var pasted = ""
    @State private var unpairing = false
    @State private var choices: [Sync.Conflict: Sync.Side] = [:]

    var body: some View {
        List {
            if model.isPairedForSync { pairedSection } else { pairingSection }
            if let problem = model.syncProblem {
                Section { Text(problem).foregroundStyle(.red) }
            }
            if let outcome = model.syncOutcome {
                if !outcome.conflicts.isEmpty { conflictSection(outcome.conflicts) }
                resultSection(outcome)
            }
            Section("What it copies") {
                Text("Your reviews, moved pins and time on the map, for reports both devices have. Also your private notes, lines and areas, and anything you delete from them.")
                Text("Keys, contacts, chat and Bitcoin transactions aren't copied. Reports aren't either: use Share and catch up for those.")
            }
            .font(.footnote).foregroundStyle(.secondary)
        }
        .navigationTitle("Sync with your desktop")
        .navigationBarTitleDisplayMode(.inline)
        .disabled(model.isSyncing)
        .onAppear { model.checkSyncPairing() }
        .sheet(isPresented: $scanning) {
            ScanSheet(accepts: { $0.hasPrefix(SyncPairing.prefix) }) { code in
                scanning = false
                start(code)
            }
        }
        .confirmationDialog("Unpair your desktop?", isPresented: $unpairing, titleVisibility: .visible) {
            Button("Unpair", role: .destructive) { Task { await model.unpairSync() } }
        } message: {
            Text("Nothing is deleted on either one.")
        }
    }

    private func start(_ code: String? = nil) {
        Task {
            await model.sync(code: code, choices: choices)
            if model.syncProblem == nil {
                pasted = ""
                choices = [:]
            }
        }
    }

    private var pairingSection: some View {
        Section {
            Button { scanning = true } label: { busyLabel("Scan your desktop's code", "qrcode.viewfinder") }
            TextField("Or paste a code", text: $pasted).textInputAutocapitalization(.never).autocorrectionDisabled()
            if !pasted.isEmpty { Button("Use this code") { start(pasted) } }
        } header: {
            Text("Pair")
        } footer: {
            Text("On your own desktop, open Station details, then Sync with your iPhone. Both must be on the same Wi-Fi. It's encrypted, and never goes by radio or over the internet.")
        }
    }

    private var pairedSection: some View {
        Section {
            Button { start() } label: { busyLabel("Sync now", "arrow.triangle.2.circlepath") }
            LabeledContent("Last synced", value: model.lastSynced?.formatted(date: .abbreviated, time: .shortened) ?? "Not yet")
            Button("Scan a new code", systemImage: "qrcode.viewfinder") { scanning = true }
            Button("Unpair", role: .destructive) { unpairing = true }
        } footer: {
            Text("Turn on sync on your desktop first. It turns off when that app closes.")
        }
    }

    private func busyLabel(_ title: String, _ image: String) -> some View {
        HStack {
            Label(model.isSyncing ? "Syncing…" : title, systemImage: image)
            if model.isSyncing {
                Spacer()
                ProgressView()
            }
        }
    }

    private func resultSection(_ outcome: Sync.Outcome) -> some View {
        Section("This sync") {
            LabeledContent("Changed on this iPhone", value: "\(outcome.toPhone)")
            LabeledContent("Changed on the desktop", value: "\(outcome.toDesktop)")
            if outcome.waitingHere > 0 {
                Text("\(outcome.waitingHere) of your reviews here \(outcome.waitingHere == 1 ? "is" : "are") waiting: the desktop doesn't have \(outcome.waitingHere == 1 ? "that report" : "those reports").")
            }
            if outcome.waitingThere > 0 {
                Text("\(outcome.waitingThere) of your reviews on the desktop \(outcome.waitingThere == 1 ? "is" : "are") waiting: this iPhone doesn't have \(outcome.waitingThere == 1 ? "that report" : "those reports").")
            }
            if !outcome.skipped.isEmpty {
                Text("Couldn't be copied, and left as it was: " + outcome.skipped.joined(separator: "; ")).foregroundStyle(.orange)
            }
        }
    }

    @ViewBuilder private func conflictSection(_ conflicts: [Sync.Conflict]) -> some View {
        ForEach(conflicts) { conflict in
            Section {
                Picker("Keep", selection: Binding(get: { choices[conflict] }, set: { choices[conflict] = $0 })) {
                    Text("This iPhone: \(words(conflict.phone, conflict.part))").tag(Sync.Side?.some(.phone))
                    Text("Desktop: \(words(conflict.desktop, conflict.part))").tag(Sync.Side?.some(.desktop))
                }
                .pickerStyle(.inline).labelsHidden()
            } header: {
                Text("You changed this on both")
            } footer: {
                Text(model.reports.first { $0.id == conflict.report }?.displayText ?? "")
            }
        }
        Section {
            Button("Save my choices") { start() }.disabled(!conflicts.contains { choices[$0] != nil })
        } footer: {
            Text("Until you choose, each device keeps its own.")
        }
    }

    private func words(_ review: Sync.Review, _ part: Sync.Part) -> String {
        switch part {
        case .decision:
            let verdict = switch review.verdict.flatMap(Verdict.init) {
            case .accepted: "Accepted, not verified"
            case .verified: "Verified"
            case .declined: "Declined"
            case nil: "Not reviewed"
            }
            return review.note.isEmpty ? verdict : "\(verdict). “\(review.note)”"
        case .pin:
            guard let moved = review.moved else { return "Pin where it was received" }
            let place = Sync.place(moved)
            return String(format: "Pin at %.5f, %.5f", place.latitude, place.longitude)
        case .time:
            guard let keep = review.keep else { return "The usual time on the map" }
            return keep == 0 ? "Stays on the map" : "On the map until \(Date(timeIntervalSince1970: Double(keep)).formatted(date: .abbreviated, time: .shortened))"
        }
    }
}
