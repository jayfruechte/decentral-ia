import SwiftUI

struct ChatScreen: View {
    @Environment(AppModel.self) private var model
    @State private var draft = ""
    @State private var confirmingPublic = false
    @State private var error: String?
    @State private var location = LocationProvider()
    /// Add the position to the next message only.
    @State private var once = false
    @FocusState private var writing: Bool
    @Environment(\.dynamicTypeSize) private var textSize

    private enum Entry: Identifiable {
        case heard(HeardMessage), mine(Outgoing)

        var id: String {
            switch self {
            case .heard(let m): "h\(m.from)-\(m.packet)"
            case .mine(let item): "m\(item.id)"
            }
        }
        var at: Date {
            switch self {
            case .heard(let m): m.at
            case .mine(let item): item.createdAt
            }
        }
    }

    /// This channel's messages, plus anything of ours still waiting on another one.
    private var entries: [Entry] {
        let mine = model.outgoing.filter { $0.kind == .chat && $0.state != .dismissed && ($0.channel == model.channel?.title || $0.state != .sent) }
        return (model.chat.map(Entry.heard) + mine.map(Entry.mine)).sorted { $0.at < $1.at }
    }

    var body: some View {
        NavigationStack {
            // A plain scroll view: a List doesn't stay at the newest message when the text is very large.
            ScrollViewReader { scroll in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if let problem = model.problem {
                            Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                        }
                        ForEach(entries) { entry in
                            row(entry).id(entry.id)
                            Divider()
                        }
                        Color.clear.frame(height: 1).id(Self.end)
                    }
                    .padding(.horizontal).padding(.top, 8)
                }
                .defaultScrollAnchor(.bottom)
                .onChange(of: entries.last?.id) { scroll.scrollTo(Self.end, anchor: .bottom) }
            }
            .scrollDismissesKeyboard(.interactively)
            .overlay {
                if entries.isEmpty {
                    ContentUnavailableView("No messages yet", systemImage: "bubble.left.and.bubble.right",
                                           description: Text(model.channel == nil ? "Connect a radio to chat." : "Messages on your channel appear here."))
                }
            }
            // A short chat has nothing to scroll, so a tap puts the keyboard away too. It covers the tabs.
            .contentShape(Rectangle())
            .onTapGesture { writing = false }
            .safeAreaInset(edge: .bottom) { composer }
            .navigationTitle(model.channel?.title ?? "Chat")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if model.heardChannels.count > 1 {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu("Change channel", systemImage: "number") {
                            // Your main channel moves with it, so a new report goes where you're chatting.
                            Section("Chat and new reports go to") {
                                ForEach(model.heardChannels.sorted { $0.index < $1.index }) { channel in
                                    Button { model.listen(to: channel) } label: {
                                        if channel == model.channel { Label(channel.title, systemImage: "checkmark") } else { Text(channel.title) }
                                    }
                                }
                            }
                        }
                    }
                }
            }
            .alert("Send on a public channel?", isPresented: $confirmingPublic) {
                Button("Send") { send(publicConfirmed: true) }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Anyone can read \(model.channel?.title ?? "this channel")\(located ? ", including your location" : "").")
            }
        }
    }

    private static let end = "end"

    @ViewBuilder private func row(_ entry: Entry) -> some View {
        switch entry {
        case .heard(let message):
            VStack(alignment: .leading, spacing: 3) {
                heading {
                    Text(message.senderName).font(.subheadline.bold())
                    if !textSize.isAccessibilitySize { Spacer() }
                    Text(message.at, format: .dateTime.hour().minute()).font(.caption).foregroundStyle(.secondary)
                }
                Text(message.text)
            }
            .accessibilityElement(children: .combine)
        case .mine(let item):
            VStack(alignment: .leading, spacing: 3) {
                Text(item.channel == model.channel?.title ? "You" : "You, on \(item.channel)").font(.subheadline.bold())
                OutgoingRow(item: item)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Side by side normally, stacked when the text is very large.
    private var heading: AnyLayout {
        textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline))
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 4) {
            let row = textSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .trailing)) : AnyLayout(HStackLayout(alignment: .bottom))
            row {
                locationMenu
                TextField("Message", text: $draft, axis: .vertical).lineLimit(1...4).textFieldStyle(.roundedBorder).focused($writing)
                Button("Send") { send() }.buttonStyle(.borderedProminent)
                    .disabled(model.channel == nil || Compose.oneLine(draft).isEmpty || length > Compose.maxBytes)
            }
            TimelineView(.periodic(from: .now, by: 5)) { context in
                Text(error ?? status(at: context.date))
                    .font(.caption).foregroundStyle(error != nil || length > Compose.maxBytes ? .red : .secondary)
                    .onChange(of: context.date) { _, now in location.refreshIfAgeing(at: now) }
            }
        }
        .padding(.horizontal).padding(.vertical, 8)
        .background(.bar)
        .onChange(of: draft) { error = nil }
        .onChange(of: located, initial: true) { _, on in if on { location.start() } else { location.stop() } }
        .onDisappear { location.stop() }
        .onAppear { if located { location.start() } }
    }

    /// Chat has no map to pick a point on, so it says what can be done here.
    private var locationProblem: String {
        if location.authorization == .denied || location.authorization == .restricted || location.isApproximate {
            return "Precise location is off for this app. Turn it on in Settings, or don't add your location."
        }
        return "Waiting for a good position…"
    }

    private var channelName: String { model.channel?.title ?? "" }
    private var always: Bool { model.locatedChannels.contains(channelName) }
    private var located: Bool { once || always }

    /// Bytes as they'd be sent; a position not yet found still takes its room.
    private var length: Int {
        let place = located ? location.fix() ?? Coordinate(latitude: 41.00000, longitude: -93.00000) : nil
        return Compose.bytes(Compose.chat(draft, at: place))
    }

    private func status(at now: Date) -> String {
        if located, location.fix(at: now) == nil { return locationProblem }
        let what = !located ? "No location is attached." : always ? "Your location goes with every message here." : "Your location goes with this message."
        return Compose.oneLine(draft).isEmpty ? what : "\(what) \(length) of \(Compose.maxBytes) bytes"
    }

    private var locationMenu: some View {
        Menu {
            Button("Add my location to this message", systemImage: "location") { once = true }
            Button("Always add it on \(channelName)", systemImage: "location.fill") { model.setAlwaysLocated(true, channel: channelName) }
            Button("Don't add my location", systemImage: "location.slash") {
                once = false
                model.setAlwaysLocated(false, channel: channelName)
            }
        } label: {
            Image(systemName: located ? "location.fill" : "location.slash").frame(minWidth: 32, minHeight: 32)
        }
        .disabled(model.channel == nil)
        .accessibilityLabel(located ? "Location on" : "Location off")
    }

    private func send(publicConfirmed: Bool = false) {
        // Never send without the position when the person asked for it to be there.
        let place = located ? location.fix() : nil
        if located, place == nil { return error = locationProblem }
        do {
            try model.sendChat(draft, at: place, publicConfirmed: publicConfirmed)
            draft = ""
            once = false
        } catch is Outbox.NeedsPublicConfirmation {
            confirmingPublic = true
        } catch let problem as Compose.Problem {
            error = problem.message
        } catch {
            self.error = "It couldn't be queued. (\(error))"
        }
    }
}
