import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    static let reports = UTType(exportedAs: "com.jayfruechte.decentralia.reports", conformingTo: .json)
}

/// Hands reports to someone nearby, or takes in theirs. No radio or internet involved.
struct CatchUpScreen: View {
    @Environment(AppModel.self) private var model
    @State private var channel = ""
    @State private var hours = 24
    @State private var opening = false
    @State private var problem: String?
    @State private var made: (url: URL, count: Int)?

    private var channels: [String] { model.channelsWithReports }

    var body: some View {
        List {
            Section {
                if channels.isEmpty {
                    Text("There are no reports to share yet.").foregroundStyle(.secondary)
                } else {
                    Picker("Channel", selection: $channel) { ForEach(channels, id: \.self) { Text($0).tag($0) } }
                    Picker("Heard in the last", selection: $hours) {
                        Text("6 hours").tag(6)
                        Text("Day").tag(24)
                        Text("3 days").tag(72)
                        Text("Week").tag(168)
                    }
                    if let made {
                        ShareLink(item: made.url) {
                            Label("Share \(made.count) message\(made.count == 1 ? "" : "s")", systemImage: "square.and.arrow.up")
                        }
                    } else {
                        Text("Nothing to share from that time.").foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text("Share what you've heard")
            } footer: {
                Text("Anyone with the file can read these reports and their locations. It leaves out chat, your decisions, notes, drawings and contacts. It also leaves out reports you declined, and unsigned ones that came from a file.")
            }
            Section {
                Button("Open a reports file", systemImage: "tray.and.arrow.down") { opening = true }
                if let problem { Text(problem).foregroundStyle(.red) }
            } header: {
                Text("Catch up")
            } footer: {
                Text("Someone nearby can AirDrop you theirs. Only a signature shows a report wasn't changed on the way.")
            }
        }
        .navigationTitle("Share and catch up")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            if !channels.contains(channel) { channel = channels.first { $0 == model.channel?.title } ?? channels.first ?? "" }
            prepare()
        }
        .onChange(of: channel) { prepare() }
        .onChange(of: hours) { prepare() }
        .onChange(of: model.reports.count) { prepare() }
        .fileImporter(isPresented: $opening, allowedContentTypes: [.reports, .json, .data]) { result in
            problem = nil
            guard case .success(let url) = result else { return }
            // Shown after the file browser has closed.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { problem = model.open(url) }
        }
    }

    private func prepare() {
        do {
            made = channel.isEmpty ? nil : try model.makeReportsFile(channel: channel, hours: hours)
        } catch {
            made = nil
            problem = "The file couldn't be made. (\(error.localizedDescription))"
        }
    }
}

/// A file that has been read but not added to anything yet.
struct OpenedReports: Identifiable {
    let id = UUID()
    var file: ReportsFile
}

/// Says what's in a file and asks before adding it.
struct ImportScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var opened: OpenedReports
    @State private var channel = ""
    @State private var outcome: ReportsFile.Outcome?
    @State private var problem: String?

    private var file: ReportsFile { opened.file }
    /// This phone's channels. Someone who has never connected a radio can use the file's own name.
    private var choices: [String] {
        let mine = Set(model.channels.map(\.title) + model.channelsWithReports).sorted()
        return mine.isEmpty ? [file.channel.isEmpty ? "Reports" : file.channel] : mine
    }

    var body: some View {
        NavigationStack {
            Form {
                if let outcome {
                    Section {
                        Label("Added \(outcome.added)", systemImage: "checkmark.circle")
                        if outcome.added > 0 { LabeledContent("With a valid signature", value: "\(outcome.signed)") }
                        if outcome.alreadyHere > 0 { LabeledContent("Already here", value: "\(outcome.alreadyHere)") }
                        if outcome.skipped > 0 { LabeledContent("Couldn't be used", value: "\(outcome.skipped)") }
                    } footer: {
                        Text("Unsigned ones are marked as coming from a file. Older reports may be under History in Reports.")
                    }
                } else {
                    Section {
                        LabeledContent("Messages", value: "\(file.messages.count)")
                        LabeledContent("Made", value: file.made.formatted(date: .abbreviated, time: .shortened))
                        if !file.channel.isEmpty { LabeledContent("Their channel", value: file.channel) }
                        Picker("Add to", selection: $channel) { ForEach(choices, id: \.self) { Text($0).tag($0) } }
                    } footer: {
                        Text("Whoever made this file could have written or changed anything in it that isn't signed. Add it only if it came from someone you trust. Nothing in it goes out over your radio.")
                    }
                    Section {
                        Button("Add these reports") { add() }.disabled(file.messages.isEmpty)
                        if let problem { Text(problem).foregroundStyle(.red) }
                    }
                }
            }
            .navigationTitle("Reports file")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(outcome == nil ? "Cancel" : "Done") { dismiss() } } }
            .onAppear {
                channel = choices.first { $0 == file.channel } ?? choices.first { $0 == model.channel?.title } ?? choices[0]
            }
        }
    }

    private func add() {
        do {
            outcome = try model.add(file, channel: channel)
        } catch {
            problem = "They couldn't be added. (\(error))"
        }
    }
}
