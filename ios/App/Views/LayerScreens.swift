import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    static let layer = UTType(exportedAs: "com.jayfruechte.decentralia.layer", conformingTo: .json)
}

/// A layer file that has been read but not added yet.
struct OpenedLayer: Identifiable {
    let id = UUID()
    var signed: SharedLayer.Signed
    var news: LayerNews
}

extension SharedLayer {
    /// Where to put the map so everything fits.
    static func focus(_ items: [Item]) -> MapFocus? {
        let places = items.flatMap(\.coordinates)
        guard let south = places.map(\.latitude).min(), let north = places.map(\.latitude).max(),
              let west = places.map(\.longitude).min(), let east = places.map(\.longitude).max() else { return nil }
        let middle = Coordinate(latitude: (south + north) / 2, longitude: (west + east) / 2)
        let narrow = cos(middle.latitude * .pi / 180)
        // Meters for each point on the screen, leaving room around the edges.
        let scale = max((east - west) * 111_320 * narrow / 280, (north - south) * 111_320 / 380, 0.1)
        return MapFocus(place: middle, zoom: min(14.9, max(8, log2(40_075_017 * narrow / 512 / scale))))
    }
}

/// Layers from other people, and the ones the owner shares.
struct LayersScreen: View {
    @Environment(AppModel.self) private var model
    var showMap: () -> Void
    @State private var opening = false
    @State private var problem: String?

    var body: some View {
        List {
            Section {
                ForEach(model.layers) { held in
                    NavigationLink {
                        LayerDetail(id: held.id, showMap: showMap)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(held.layer.name + (held.isHidden ? " (hidden)" : ""))
                            Text("\(model.maker(of: held.publicKey)). \(held.layer.contents).").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                if model.layers.isEmpty { Text("None yet.").foregroundStyle(.secondary) }
                Button("Open a layer file", systemImage: "tray.and.arrow.down") { opening = true }
                if let problem { Text(problem).foregroundStyle(.red) }
            } header: {
                Text("From other people")
            } footer: {
                Text("Someone nearby can AirDrop you theirs. You'll see what's in it before anything is added.")
            }
            Section {
                ForEach(model.myLayers) { mine in
                    NavigationLink {
                        MakeLayerScreen(id: mine.id, name: mine.name, picks: Set(mine.picks))
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(mine.name)
                            Text("\(mine.picks.count) picked. File made \(mine.made.formatted(date: .abbreviated, time: .shortened)).")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                .onDelete { offsets in offsets.map { model.myLayers[$0] }.forEach(model.forget) }
                NavigationLink { MakeLayerScreen() } label: { Label("Share some of my map", systemImage: "square.and.arrow.up") }
            } header: {
                Text("Yours to share")
            } footer: {
                Text("You pick the notes, lines and areas. Everything else stays private. Deleting one here doesn't delete your drawings or copies other people have.")
            }
        }
        .navigationTitle("Shared map layers")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $opening, allowedContentTypes: [.layer]) { result in
            problem = nil
            guard case .success(let url) = result else { return }
            // Shown after the file browser has closed.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { problem = model.open(url) }
        }
    }
}

/// What's in a layer. Tapping one shows it on the map.
struct LayerItems: View {
    var items: [SharedLayer.Item]
    var tapped: ((SharedLayer.Item) -> Void)?

    var body: some View {
        ForEach(Array(items.enumerated()), id: \.offset) { _, item in
            let label = Label {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title)
                    Text(item.kindName).font(.caption).foregroundStyle(.secondary)
                }
            } icon: {
                Image(systemName: item.isNote ? "note.text" : item.isArea ? "skew" : "point.topleft.down.to.point.bottomright.curvepath")
            }
            if let tapped { Button { tapped(item) } label: { label.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle()) }.buttonStyle(.plain) } else { label }
        }
    }
}

struct LayerDetail: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var id: HeldLayer.ID
    var showMap: () -> Void
    @State private var removing = false

    var body: some View {
        List {
            if let held = model.layers.first(where: { $0.id == id }) {
                Section {
                    Text(model.maker(of: held.publicKey))
                    LabeledContent("Made", value: held.layer.made.formatted(date: .abbreviated, time: .shortened))
                    Toggle("Show on the map", isOn: Binding(get: { !held.isHidden }, set: { model.hide(held, !$0) }))
                    if !held.isHidden { Button("Go to it", systemImage: "map") { go(to: held.layer.items) } }
                }
                Section(held.layer.contents) { LayerItems(items: held.layer.items, tapped: held.isHidden ? nil : { go(to: [$0]) }) }
                Section { Button("Remove this layer", role: .destructive) { removing = true } }
                    .confirmationDialog("Remove this layer?", isPresented: $removing, titleVisibility: .visible) {
                        Button("Remove", role: .destructive) {
                            model.remove(held)
                            dismiss()
                        }
                    }
            } else {
                Text("This layer was removed.").foregroundStyle(.secondary)
            }
        }
        .navigationTitle(model.layers.first { $0.id == id }?.layer.name ?? "Layer")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func go(to items: [SharedLayer.Item]) {
        model.mapFocus = SharedLayer.focus(items)
        showMap()
    }
}

/// Says what's in a file and who signed it, and asks before adding it.
struct OpenedLayerScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var opened: OpenedLayer
    var show: (MapFocus?) -> Void
    @State private var problem: String?

    var body: some View {
        let layer = opened.signed.layer
        NavigationStack {
            List {
                Section {
                    Text(layer.name).font(.headline)
                    Text(model.maker(of: opened.signed.publicKey))
                    if model.isRevoked(opened.signed.publicKey), opened.news != .mine {
                        Text("You revoked this key, so someone else may have made this.").foregroundStyle(.red)
                    }
                    LabeledContent("Made", value: layer.made.formatted(date: .abbreviated, time: .shortened))
                    if let explanation = opened.news.explanation { Text(explanation) }
                    if opened.news.canAdd {
                        Button(opened.news == .new ? "Add to my map" : "Replace mine") { add() }
                    }
                    if let problem { Text(problem).foregroundStyle(.red) }
                } footer: {
                    Text("The signature shows the file wasn't changed. It doesn't show that what's in it is true.")
                }
                Section(layer.contents) { LayerItems(items: layer.items) }
            }
            .navigationTitle("Map layer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(opened.news.canAdd ? "Cancel" : "Done") { dismiss() } } }
        }
    }

    private func add() {
        do {
            try model.add(opened.signed)
            dismiss()
            show(SharedLayer.focus(opened.signed.layer.items))
        } catch {
            problem = error.localizedDescription
        }
    }
}

struct MakeLayerScreen: View {
    @Environment(AppModel.self) private var model
    @State var id: String?
    @State var name = ""
    @State var picks: Set<String> = []
    @State private var file: URL?
    @State private var problem: String?

    var body: some View {
        let marks = model.marks
        let picked = marks.filter { picks.contains($0.uid) }.map(item)
        Form {
            if model.identity == nil {
                Section {
                    NavigationLink("Signing and contacts") { ContactsScreen() }
                } footer: {
                    Text("Layers are signed, so make your signing key first.")
                }
            }
            Section("Layer name") { TextField("Such as Block party", text: $name) }
            Section {
                ForEach(marks, id: \.uid) { mark in
                    let item = item(mark)
                    Toggle(isOn: Binding(get: { picks.contains(mark.uid) }, set: { if $0 { picks.insert(mark.uid) } else { picks.remove(mark.uid) } })) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(mark.title)
                            Text(item.isUsable ? item.kindName : "Too long to share").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .disabled(!item.isUsable)
                }
                if marks.isEmpty { Text("Save a note or drawing on your map first.").foregroundStyle(.secondary) }
            } header: {
                Text(picked.isEmpty ? "Pick what to share" : "Picked: \(SharedLayer.contents(picked))")
            } footer: {
                Text("Everything you don't pick stays private.")
            }
            Section {
                if let file {
                    ShareLink(item: file) { Label("Share \(file.lastPathComponent)", systemImage: "square.and.arrow.up") }
                } else {
                    Button("Make the file", systemImage: "doc.badge.plus") { make(marks) }
                        .disabled(model.identity == nil || picked.isEmpty || name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
                if let problem { Text(problem).foregroundStyle(.red) }
            } footer: {
                Text("It isn't encrypted. Anyone with the file can read it, pass it on and see your public key. You can't take it back. Later changes reach nobody until you share a new file.")
            }
        }
        .navigationTitle("Share a layer")
        .navigationBarTitleDisplayMode(.inline)
        // The file must always match what's on screen.
        .onChange(of: name) { file = nil }
        .onChange(of: picks) { file = nil }
        .onChange(of: marks) { file = nil }
    }

    private func item(_ mark: Sync.Mark) -> SharedLayer.Item { .init(kind: mark.kind, title: mark.title, points: mark.points) }

    private func make(_ marks: [Sync.Mark]) {
        problem = nil
        do {
            guard let made = try model.makeLayer(id, name: name, picks: marks.map(\.uid).filter(picks.contains)) else { return }
            (id, file) = (made.id, made.url)
        } catch {
            problem = error.localizedDescription
        }
    }
}
