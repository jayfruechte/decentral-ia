import SwiftUI

struct ComposeReport: View {
    private enum Source: Hashable { case gps, map, none }

    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var category = Category.road
    @State private var description = ""
    @State private var source = Source.gps
    @State private var point: Coordinate?
    @State private var picking = false
    @State private var confirmingPublic = false
    @State private var error: String?
    @State private var location = LocationProvider()

    var body: some View {
        NavigationStack {
            TimelineView(.periodic(from: .now, by: 5)) { context in
                form(now: context.date)
                    .onChange(of: context.date) { _, now in if location.fix(at: now.addingTimeInterval(20)) == nil { location.refresh() } }
            }
            .navigationTitle("New report")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Send") { send() }.disabled(!ready) }
            }
            .sheet(isPresented: $picking) {
                PointPicker(start: point ?? location.fix()) { point = $0 }
            }
            .confirmationDialog("\(model.channel?.title ?? "This channel") is public: anyone can read it\(source == .none ? "" : ", including the location"). Send anyway?",
                                isPresented: $confirmingPublic, titleVisibility: .visible) {
                Button("Send on the public channel") { send(publicConfirmed: true) }
            }
            .onAppear { location.start() }
            .onDisappear { location.stop() }
        }
    }

    private var place: Coordinate? {
        switch source {
        case .gps: location.fix()
        case .map: point
        case .none: nil
        }
    }

    private var ready: Bool {
        model.channel != nil && !Compose.oneLine(description).isEmpty && (source == .none || place != nil)
            && Compose.bytes(text) <= Compose.maxBytes
    }

    private var text: String { Compose.report(category, description: description, at: place) }

    private func form(now: Date) -> some View {
        Form {
            Section {
                Picker("Category", selection: $category) {
                    ForEach(Compose.categories, id: \.self) { Label($0.title, systemImage: $0.symbol).tag($0) }
                }
                .pickerStyle(.navigationLink) // room for long names at large text sizes
                TextField("What's happening? Keep it short.", text: $description, axis: .vertical).lineLimit(2...5)
            }
            Section("Location") {
                Picker("Location", selection: $source) {
                    Text("My position").tag(Source.gps)
                    Text("On the map").tag(Source.map)
                    Text("None").tag(Source.none)
                }
                .pickerStyle(.segmented)
                switch source {
                case .gps:
                    if let fix = location.fix(at: now) {
                        Text(String(format: "%.5f, %.5f", fix.latitude, fix.longitude))
                    } else {
                        Text(location.problem).foregroundStyle(.secondary)
                    }
                case .map:
                    if let point { Text(String(format: "%.5f, %.5f", point.latitude, point.longitude)) }
                    Button(point == nil ? "Choose a point" : "Change point") { picking = true }
                case .none:
                    Text("No location will be sent.").foregroundStyle(.secondary)
                }
            }
            Section {
                if source == .none || place != nil {
                    Text(text).font(.callout.monospaced())
                }
            } header: {
                Text("What will be sent")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(Compose.bytes(text)) of \(Compose.maxBytes) bytes")
                        .foregroundStyle(Compose.bytes(text) > Compose.maxBytes ? .red : .secondary)
                    if let channel = model.channel {
                        Text("Goes to \(channel.title) (\(channel.isPrivate ? "private key" : "public")). It isn't signed, and nothing confirms anyone received it.")
                    } else {
                        Text("Connect a radio once to choose a channel.")
                    }
                    if !model.isConnected { Text("No radio connected. It will wait, and you'll be asked if it gets more than 15 minutes old.") }
                    Text("This app can't summon help. In an emergency, call 911.")
                    if let error { Text(error).foregroundStyle(.red) }
                }
            }
        }
    }

    private func send(publicConfirmed: Bool = false) {
        // Read the position again now: the one on screen may have aged out.
        let place = place
        if source != .none, place == nil { return error = "There's no current position to send." }
        do {
            try model.sendReport(category, description: description, at: place, publicConfirmed: publicConfirmed)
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
