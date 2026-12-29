import SwiftUI

struct ReportDetail: View {
    @Environment(AppModel.self) private var model
    var report: Report
    @State private var note = ""
    @State private var picking = false
    @State private var grouping = false
    @State private var updating = false
    @State private var opened: Report?
    @Environment(\.dynamicTypeSize) private var textSize

    /// The sheet was opened with a copy; show what's saved now.
    private var current: Report { model.reports.first { $0.id == report.id } ?? report }

    var body: some View {
        let report = current
        List {
            Section {
                VStack(alignment: .leading, spacing: 8) {
                    // Beside the icon, the largest text sizes leave no room for a word like "Distress".
                    let heading = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4)) : AnyLayout(HStackLayout(spacing: 8))
                    heading {
                        Image(systemName: report.symbol).accessibilityHidden(true)
                        Text(report.title).fixedSize(horizontal: false, vertical: true)
                    }
                    .font(.title2.bold()).foregroundStyle(report.color)
                    Text(report.displayText).font(.body).textSelection(.enabled)
                }
                .padding(.vertical, 4)
                if report.category == .sos {
                    Text("This is an unverified message. This app can't summon help. In an emergency, call 911 or your local emergency number.").font(.callout.bold())
                }
            }
            if let alert = report.weatherAlert {
                // Other stations may have named more counties. A declined copy speaks only for itself.
                let all = report.isDeclined ? nil : model.weatherAlerts.first { $0.alert.key == alert.key }?.alert
                WeatherAlertSection(alert: all ?? alert)
            }
            FollowUpSection(report: report, writing: $updating)
            reviewSection(report)
            SharedCheckSection(report: report)
            Section {
                LabeledContent("Status", value: report.status)
                if !report.note.isEmpty, report.verdict == .verified || report.verdict == .accepted { LabeledContent("Your note", value: report.note) }
                if let delivery = report.delivery { LabeledContent("Delivery", value: delivery.label) }
                if model.showsChannels, !report.channel.isEmpty { LabeledContent("Channel", value: report.channel) }
                LabeledContent("Source", value: report.sourceLabel)
                if let signature = model.signature(of: report), signature.state != .sent,
                   let item = model.outgoing.first(where: { $0.id == signature.parent }) {
                    SignatureStatus(report: item, signature: signature)
                }
                if let signer = report.signerLabel { LabeledContent("Signed by", value: signer) }
                if let role = model.roleLabel(of: report) { Text(role).font(.callout) }
                if let key = report.signerKey {
                    Text("Key \(DIA1.readable(key))").font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                }
                if let signed = report.signedAt {
                    LabeledContent("Signer's time", value: signed.formatted(date: .abbreviated, time: .shortened))
                }
                LabeledContent(report.isMine ? "From" : "Radio", value: report.isMine ? "This phone" : report.fromFile ? "\(report.senderName), says the file" : report.senderName)
                if report.fromFile {
                    Text(report.signerKey == nil
                        ? "Someone gave you this in a file. Your radio didn't hear it, and the file's maker could have written or changed it."
                        : "Someone gave you this in a file. The signature proves the words. The file's maker chose the time it was heard.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                LabeledContent(report.isMine ? "Written" : "Heard",
                               value: report.observedAt.formatted(date: .abbreviated, time: .shortened))
                if let place = report.coordinate {
                    LabeledContent("Location", value: String(format: "%.5f, %.5f", place.latitude, place.longitude))
                } else if case .needsReview(let why) = report.placement {
                    LabeledContent("Location", value: why)
                }
                if report.movedTo != nil {
                    Text("You placed this pin. Other people don't see it.").font(.footnote).foregroundStyle(.secondary)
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
            groupSections(report)
            if report.category != .sos, !report.isDeclined { expirySection(report) }
        }
        .sheet(isPresented: $picking) {
            PointPicker(start: report.coordinate) { model.pin(report, at: $0) }
        }
        .sheet(isPresented: $grouping) { GroupPicker(report: report) }
        .sheet(isPresented: $updating) { FollowUpComposer(report: report) }
        .sheet(item: $opened) { ReportDetail(report: $0) }
    }

    @ViewBuilder private func reviewSection(_ report: Report) -> some View {
        Section {
            switch report.verdict {
            case nil:
                TextField("Note (optional)", text: $note)
                Button("Verify", systemImage: "checkmark.seal") { model.decide(report, .verified, note: note) }
                Button("Accept without verifying", systemImage: "hand.thumbsup") { model.decide(report, .accepted, note: note) }
                Button("Decline", systemImage: "archivebox", role: .destructive) { model.decide(report, .declined) }
            case .accepted:
                Button("Verify", systemImage: "checkmark.seal") { model.decide(report, .verified, note: report.note) }
                Button("Back to pending", systemImage: "arrow.uturn.backward") { model.decide(report, nil) }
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

    @ViewBuilder private func groupSections(_ report: Report) -> some View {
        let members = model.grouped(with: report)
        if !members.isEmpty {
            Section {
                ForEach(members) { other in
                    Button { opened = other } label: { ReportRow(report: other) }.buttonStyle(.plain)
                }
                Text(SourceCount([report] + members).label).font(.callout)
                Button("Take this report out of the group", systemImage: "arrow.uturn.backward") { model.ungroup(report) }
            } header: {
                Text("Same incident")
            } footer: {
                Text("You grouped these. Each keeps its own pin, review and source, and other phones don't see the group. Sources are keys and radios: one person can have several.")
            }
        }
        ForEach(model.suggestions[report.id] ?? []) { other in
            Section("Could be the same incident") {
                Button { opened = other } label: { ReportRow(report: other) }.buttonStyle(.plain)
                Text(report.apart(from: other)).font(.footnote).foregroundStyle(.secondary)
                Button("Group them", systemImage: "square.stack") { model.group(report, other) }
                Button("Not the same", systemImage: "xmark") { model.notSame(report, other) }
            }
        }
        if !model.groupable(with: report).isEmpty {
            Section { Button("Group with another report", systemImage: "square.stack.3d.up") { grouping = true } }
        }
    }

    private func expirySection(_ report: Report) -> some View {
        let end = model.lifetimes.end(of: report)
        return Section {
            LabeledContent(end.map { $0 < model.now } == true ? "Left the map" : "Leaves the map",
                           value: end?.formatted(date: .abbreviated, time: .shortened) ?? "When you decline it")
            Menu("Change", systemImage: "clock") {
                ForEach([1, 6, 24, 72], id: \.self) { hours in
                    Button("\(Lifetimes.label(hours)) from now") { model.keep(report, until: Date().addingTimeInterval(Double(hours) * 3600)) }
                }
                Button("Keep until I decline it") { model.keep(report, until: .distantFuture) }
                Button("Take off the map now") { model.keep(report, until: Date()) }
            }
            if report.keepUntil != nil {
                Button("Use the usual time", systemImage: "arrow.uturn.backward") { model.keep(report, until: nil) }
            }
        } header: {
            Text("Time on the map")
        } footer: {
            Text("Only for you. Expired reports are kept under History in Reports.")
        }
    }

    private func footer(_ report: Report) -> String {
        switch report.verdict {
        case .accepted: "You're going by this report, but you haven't checked it. Other people don't see your decision."
        case .verified: "You checked this yourself. Other people don't see your decision unless you tell them, and it doesn't change the source."
        case .declined: "Kept in your archive. Repeat copies stay hidden. Other people's maps don't change."
        case nil: report.signerKey == nil
            ? "Nobody has checked this report on this phone. Unsigned means the sender's name could be faked."
            : "Nobody has checked this report on this phone. A signature shows who holds a key, not that the report is true."
        }
    }
}

struct GroupPicker: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var report: Report

    var body: some View {
        NavigationStack {
            List(model.groupable(with: report)) { other in
                Button {
                    model.group(report, other)
                    dismiss()
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        ReportRow(report: other)
                        Text(report.apart(from: other)).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .buttonStyle(.plain)
            .navigationTitle("Same incident as…")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}

extension Report {
    /// Such as "0.12 mi and 14 minutes apart".
    func apart(from other: Report) -> String {
        let minutes = Int((abs(observedAt.timeIntervalSince(other.observedAt)) / 60).rounded())
        let time = minutes < 1 ? "less than a minute" : minutes < 120 ? "\(minutes) min" : "\(minutes / 60) hours"
        guard let here = coordinate, let there = other.coordinate else { return "\(time) apart" }
        return here == there ? "Same spot, \(time) apart" : "\(MapLine.length([here, there])) and \(time) apart"
    }

    var sourceLabel: String {
        if signerKey != nil { return "App-signed" }
        if fromFile { return "Unsigned, from a file" }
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
        case .accepted: "Accepted · Unverified"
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
