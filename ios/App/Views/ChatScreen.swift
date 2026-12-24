import SwiftUI

struct ChatScreen: View {
    @Environment(AppModel.self) private var model
    @State private var draft = ""
    @State private var confirmingPublic = false
    @State private var error: String?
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
        let mine = model.outgoing.filter { $0.kind == .chat && ($0.channel == model.channel?.title || $0.state != .sent) }
        return (model.chat.map(Entry.heard) + mine.map(Entry.mine)).sorted { $0.at < $1.at }
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { scroll in
                List {
                    if let problem = model.problem {
                        Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                    }
                    ForEach(entries) { entry in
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
                        }
                    }
                }
                .onAppear { scroll.scrollTo(entries.last?.id, anchor: .bottom) }
                .onChange(of: entries.last?.id) { _, last in scroll.scrollTo(last, anchor: .bottom) }
            }
            .listStyle(.plain)
            .defaultScrollAnchor(.bottom)
            .scrollDismissesKeyboard(.interactively)
            .overlay {
                if entries.isEmpty {
                    ContentUnavailableView("No messages yet", systemImage: "bubble.left.and.bubble.right",
                                           description: Text(model.channel == nil ? "Connect a radio to chat." : "Messages on your channel appear here."))
                }
            }
            .safeAreaInset(edge: .bottom) { composer }
            .navigationTitle(model.channel?.title ?? "Chat")
            .navigationBarTitleDisplayMode(.inline)
            .confirmationDialog("\(model.channel?.title ?? "This channel") is public: anyone can read it. Send anyway?",
                                isPresented: $confirmingPublic, titleVisibility: .visible) {
                Button("Send on the public channel") { send(publicConfirmed: true) }
            }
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
                TextField("Message", text: $draft, axis: .vertical).lineLimit(1...4).textFieldStyle(.roundedBorder)
                Button("Send") { send() }.buttonStyle(.borderedProminent)
                    .disabled(model.channel == nil || Compose.oneLine(draft).isEmpty || Compose.bytes(Compose.oneLine(draft)) > Compose.maxBytes)
            }
            let bytes = Compose.bytes(Compose.oneLine(draft))
            Text(error ?? (bytes == 0 ? "No location is attached." : "\(bytes) of \(Compose.maxBytes) bytes"))
                .font(.caption).foregroundStyle(error != nil || bytes > Compose.maxBytes ? .red : .secondary)
        }
        .padding(.horizontal).padding(.vertical, 8)
        .background(.bar)
        .onChange(of: draft) { error = nil }
    }

    private func send(publicConfirmed: Bool = false) {
        do {
            try model.sendChat(draft, publicConfirmed: publicConfirmed)
            draft = ""
        } catch is Outbox.NeedsPublicConfirmation {
            confirmingPublic = true
        } catch let problem as Compose.Problem {
            error = problem.message
        } catch {
            self.error = "It couldn't be queued. (\(error))"
        }
    }
}
