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
            .safeAreaInset(edge: .bottom) { composer }
            .navigationTitle(model.channel?.title ?? "Chat")
            .navigationBarTitleDisplayMode(.inline)
            .confirmationDialog("\(model.channel?.title ?? "This channel") is public: anyone can read it. Send anyway?",
                                isPresented: $confirmingPublic, titleVisibility: .visible) {
                Button("Send on the public channel") { send(publicConfirmed: true) }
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
