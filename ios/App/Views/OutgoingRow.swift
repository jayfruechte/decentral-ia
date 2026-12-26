import SwiftUI

/// A message this phone is sending, with what can be done about it.
struct OutgoingRow: View {
    @Environment(AppModel.self) private var model
    var item: Outgoing
    @State private var confirm: Confirmation?

    private enum Confirmation { case stale, publicChannel }

    var body: some View {
        // Redrawn now and then so an old message shows as old.
        TimelineView(.periodic(from: .now, by: 30)) { context in
            let stale = item.isStale(at: context.date)
            VStack(alignment: .leading, spacing: 4) {
                if let followUp = FollowUp(DIA1.split(item.text).body) {
                    Text("\(followUp.word == .ended ? "It's over" : "Update"): \(followUp.details)")
                } else {
                    Text(DIA1.split(item.text).body)
                }
                HStack(alignment: .firstTextBaseline) {
                    // One that was never handed over is plainly "not sent". An uncertain one may have gone.
                    Label(stale && item.state == .waiting ? "Not sent" : item.state.label,
                          systemImage: symbol(stale: stale && item.state == .waiting))
                    Spacer()
                    Text(item.createdAt, format: .dateTime.hour().minute())
                }
                .font(.caption).foregroundStyle(.secondary)
                if item.state == .waiting || stale, let why = model.holdReason(item) {
                    Text(why).font(.caption).foregroundStyle(.secondary)
                }
                buttons(stale: stale)
                if item.kind == .report || item.kind == .followUp, let signature = model.signature(of: item), signature.state != .sent {
                    SignatureStatus(report: item, signature: signature)
                }
            }
        }
        .confirmationDialog(question, isPresented: Binding(get: { confirm != nil }, set: { if !$0 { confirm = nil } }),
                            titleVisibility: .visible, presenting: confirm) { kind in
            Button("Send anyway") { send(publicConfirmed: kind == .publicChannel) }
        }
    }

    @ViewBuilder private func buttons(stale: Bool) -> some View {
        let needsPublic = model.channels.first { $0.title == item.channel }.map { !$0.isPrivate && !item.publicOK } ?? false
        let canRetry = stale || needsPublic || item.state == .failed || item.state == .uncertain
        // Once it may have left the phone, removing it here wouldn't take it back.
        let canRemove = item.state == .waiting || item.state == .failed
        let canDismiss = item.state == .uncertain
        if canDismiss {
            Text("It may already have gone out.").font(.caption).foregroundStyle(.secondary)
        }
        if canRetry || canRemove {
            HStack(spacing: 20) {
                if canRetry {
                    Button(stale || needsPublic ? "Send…" : "Try again") {
                        if stale { confirm = .stale } else { send(publicConfirmed: false) }
                    }
                }
                if canRemove { Button("Delete", role: .destructive) { model.remove(item) } }
                if canDismiss { Button("Remove from list") { model.dismiss(item) } }
            }
            .font(.subheadline)
            .buttonStyle(.borderless)
        }
    }

    private var question: String {
        switch confirm {
        case .publicChannel: "\(item.channel) is public: anyone can read it. Send anyway?"
        default: "This was written more than 15 minutes ago. Is it still true?"
        }
    }

    private func send(publicConfirmed: Bool) {
        do {
            try model.retry(item, publicConfirmed: publicConfirmed)
        } catch is Outbox.NeedsPublicConfirmation {
            // Asked on the next turn of the run loop, after any dialog that's closing.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { confirm = .publicChannel }
        } catch {}
    }

    private func symbol(stale: Bool) -> String {
        if stale { return "clock.badge.exclamationmark" }
        return switch item.state {
        case .waiting: "clock"
        case .sending: "arrow.up.circle"
        case .sent: "antenna.radiowaves.left.and.right"
        case .uncertain: "questionmark.circle"
        case .failed: "xmark.circle"
        case .dismissed: "questionmark.circle"
        }
    }
}

/// The second message of a signed report. Without it, others see the report as unsigned.
struct SignatureStatus: View {
    @Environment(AppModel.self) private var model
    var report: Outgoing
    var signature: Outgoing

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { context in
            // While the report itself hasn't gone, its own buttons look after both.
            let reportGone = report.state == .sent
            let stuck = reportGone && (signature.state == .failed || signature.state == .uncertain || signature.isStale(at: context.date))
            VStack(alignment: .leading, spacing: 4) {
                Label("Signature: \(signature.state == .waiting && stuck ? "not sent" : signature.state.label.lowercased())",
                      systemImage: "signature")
                    .font(.caption).foregroundStyle(.secondary)
                if reportGone && signature.state != .sending && signature.state != .sent {
                    HStack(spacing: 20) {
                        if stuck { Button("Send signature") { try? model.retry(signature, publicConfirmed: report.publicOK) } }
                        Button("Leave unsigned") { model.skipSignature(of: report) }
                    }
                    .font(.subheadline).buttonStyle(.borderless)
                }
            }
        }
    }
}
