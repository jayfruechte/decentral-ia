import SwiftUI

struct ReportDetail: View {
    @Environment(AppModel.self) private var model
    var report: Report
    @State private var note = ""
    @State private var picking = false

    /// The sheet was opened with a copy; show what's saved now.
    private var current: Report { model.reports.first { $0.id == report.id } ?? report }

    var body: some View {
        let report = current
        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    Label(report.title, systemImage: report.category.symbol).font(.title2.bold())
                        .foregroundStyle(report.category.color)
                    Text(report.displayText).font(.body).textSelection(.enabled)
                }
                .padding(.vertical, 4)
                if report.category == .sos {
                    Text("This is an unverified message. This app can't summon help. In an emergency, call 911.").font(.callout.bold())
                }
            }
            reviewSection(report)
            Section {
                LabeledContent("Status", value: report.status)
                if !report.note.isEmpty, report.verdict == .verified { LabeledContent("Your note", value: report.note) }
                if let delivery = report.delivery { LabeledContent("Delivery", value: delivery.label) }
                LabeledContent("Source", value: report.sourceLabel)
                if let signature = model.signature(of: report), signature.state != .sent,
                   let item = model.outgoing.first(where: { $0.id == signature.parent }) {
                    SignatureStatus(report: item, signature: signature)
                }
                if let signer = report.signerLabel { LabeledContent("Signed by", value: signer) }
                if let key = report.signerKey {
                    Text("Key \(DIA1.hex(key))").font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                }
                if let signed = report.signedAt {
                    LabeledContent("Signer's time", value: signed.formatted(date: .abbreviated, time: .shortened))
                }
                LabeledContent(report.isMine ? "From" : "Radio", value: report.isMine ? "This phone" : report.senderName)
                LabeledContent(report.isMine ? "Written" : "Heard",
                               value: report.observedAt.formatted(date: .abbreviated, time: .shortened))
                if let place = report.coordinate {
                    LabeledContent("Location", value: String(format: "%.5f, %.5f", place.latitude, place.longitude))
                } else if case .needsReview(let why) = report.placement {
                    LabeledContent("Location", value: why)
                }
                if report.movedTo != nil {
                    Text("You placed this pin. It's only on this phone.").font(.footnote).foregroundStyle(.secondary)
                } else if let note = report.placeNote {
                    Text(note).font(.footnote).foregroundStyle(.secondary)
                }
                Button(report.coordinate == nil ? "Place pin" : "Move pin", systemImage: "mappin.and.ellipse") { picking = true }
                if report.movedTo != nil {
                    Button("Undo my pin", systemImage: "arrow.uturn.backward") { model.pin(report, at: nil) }
                }
            } footer: {
                Text(footer(report))
            }
        }
        .sheet(isPresented: $picking) {
            PointPicker(start: report.coordinate) { model.pin(report, at: $0) }
        }
    }

    @ViewBuilder private func reviewSection(_ report: Report) -> some View {
        Section {
            switch report.verdict {
            case nil:
                TextField("Note (optional)", text: $note)
                Button("Verify", systemImage: "checkmark.seal") { model.decide(report, .verified, note: note) }
                Button("Decline", systemImage: "archivebox", role: .destructive) { model.decide(report, .declined) }
            case .verified:
                Button("Remove my verification", systemImage: "arrow.uturn.backward") { model.decide(report, nil) }
                Button("Decline", systemImage: "archivebox", role: .destructive) { model.decide(report, .declined) }
            case .declined:
                Button("Restore", systemImage: "arrow.uturn.backward") { model.decide(report, nil) }
            }
        } header: {
            Text("Your review")
        }
    }

    private func footer(_ report: Report) -> String {
        switch report.verdict {
        case .verified: "You checked this yourself. Your decision stays on this phone and doesn't change the source."
        case .declined: "Kept in your archive. Repeat copies stay hidden. Other people's maps don't change."
        case nil: report.signerKey == nil
            ? "Nobody has checked this report on this phone. Unsigned means the sender's name could be faked."
            : "Nobody has checked this report on this phone. A signature shows who holds a key, not that the report is true."
        }
    }
}

extension Report {
    var sourceLabel: String {
        if signerKey != nil { return "App-signed" }
        return source == .radioSigned ? "Radio-signed" : "Unsigned"
    }

    /// Who signed, for a signed report. A callsign only ever comes from a contact you added for that exact key.
    var signerLabel: String? {
        switch signer {
        case nil: nil
        case .me: "You"
        case .contact(let name): name
        case .unknown: "Unknown signer"
        case .revoked(let name): "Revoked key (was \(name))"
        }
    }

    var status: String {
        switch verdict {
        case .verified: "Verified by you"
        case .declined: "Declined by you"
        case nil: "Pending · Unverified"
        }
    }
}

extension OutgoingState {
    /// Never "delivered": a radio taking a message says nothing about anyone receiving it.
    var label: String {
        switch self {
        case .waiting: "Waiting to send"
        case .sending: "Handing to radio…"
        case .sent: "Sent to radio"
        case .uncertain: "May not have reached the radio"
        case .failed: "The radio refused it"
        case .dismissed: "May not have reached the radio"
        }
    }
}
