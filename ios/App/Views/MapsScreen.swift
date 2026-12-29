import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    static let offlineMap = UTType(exportedAs: "com.jayfruechte.decentralia.map", conformingTo: .data)
}

/// The maps on this phone, and which town is home.
struct MapsScreen: View {
    @Environment(AppModel.self) private var model
    static let maker = URL(string: "https://jayfruechte.github.io/decentral-ia/maps/")!
    var show: () -> Void
    @State private var opening = false
    @State private var deleting: AddedMap?

    var body: some View {
        @Bindable var model = model
        List {
            Section("On this phone") {
                row("Des Moines area", detail: "Comes with the app", center: HomeArea.desMoines.center)
                ForEach(model.maps) { map in
                    VStack(alignment: .leading, spacing: 6) {
                        row(map.name, detail: [map.day, ByteCountFormatter.string(fromByteCount: Int64(map.bytes), countStyle: .file)]
                            .compactMap { $0 }.joined(separator: " · "), center: map.middle)
                        Button(role: .destructive) { deleting = map } label: {
                            Text("Delete").frame(minWidth: 60, minHeight: 44, alignment: .leading).contentShape(Rectangle())
                        }
                        .buttonStyle(.borderless).font(.subheadline)
                            .accessibilityLabel("Delete \(map.name)")
                    }
                }
            }
            Section {
                Button("Open a map file", systemImage: "plus") { opening = true }.disabled(model.addingMap)
                if model.addingMap { ProgressView("Checking the map…") }
            } footer: {
                Text("Someone can also AirDrop you one. Files end in .diamap.")
            }
            Section {
                Link(destination: Self.maker) { Label("Make a map of anywhere", systemImage: "globe") }
            } header: {
                Text("Somewhere else?")
            } footer: {
                Text("Opens the map maker in your browser, which needs the internet. Pick a box, download the file, then open it here. After that it works offline.")
            }
            if !model.maps.isEmpty {
                Section {
                    Picker("Home", selection: $model.homeMap) {
                        Text("Des Moines").tag(String?.none)
                        ForEach(model.maps) { Text($0.name).tag(Optional($0.id)) }
                    }
                    .pickerStyle(.navigationLink)
                } footer: {
                    Text("When a report names two streets that cross in several towns, home is the one it means. Corners found only on your other maps go to Needs a location, so nothing lands in the wrong town. Reports you already have don't move.")
                }
            }
        }
        .navigationTitle("Maps")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $opening, allowedContentTypes: [.offlineMap, .data]) { result in
            if case .success(let url) = result { model.addMap(url) }
        }
        .alert("Delete the \(deleting?.name ?? "") map?",
               isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { map in
            Button("Delete map", role: .destructive) { model.delete(map) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Reports stay, but the map behind them will be blank there.")
        }
    }

    private func row(_ name: String, detail: String, center: Coordinate) -> some View {
        Button {
            model.mapFocus = MapFocus(place: center, zoom: 11.5)
            show()
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(name).foregroundStyle(Color.primary)
                Text(detail).font(.caption).foregroundStyle(Color.secondary)
            }
            .multilineTextAlignment(.leading)
        }
        .buttonStyle(.borderless)
        .accessibilityHint("Shows it on the map")
    }
}
