import SwiftUI

private let antennaCaution = "This is where each radio says it is. It isn't a report, and nothing here is saved or shared."

/// Turns antennas on and off, and leads to the list.
struct AntennaSection: View {
    @Environment(AppModel.self) private var model
    var close: () -> Void

    var body: some View {
        @Bindable var model = model
        let count = model.antennas.all.count
        Section {
            Toggle(isOn: $model.showingAntennas) { Label("Radio antennas", systemImage: "antenna.radiowaves.left.and.right") }
            if count > 0 {
                NavigationLink { AntennaList(close: close) } label: { LabeledContent("All radios", value: "\(count)") }
            }
        } header: {
            Text("Antennas")
        } footer: {
            Text(count > 0 ? antennaCaution
                 : "Radios appear once they share a location. One without GPS needs a fixed position set in the Meshtastic app.")
        }
    }
}

/// Every radio, or only those with these numbers.
struct AntennaList: View {
    @Environment(AppModel.self) private var model
    var ids: [UInt32]?
    var close: () -> Void

    var body: some View {
        let antennas = model.antennas.all.filter { ids?.contains($0.id) ?? true }
        List {
            Section {
                ForEach(antennas) { antenna in
                    NavigationLink {
                        AntennaDetail(id: antenna.id, close: close)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(antenna.title + (antenna.id == model.antennas.mine ? " (yours)" : ""))
                            Text("\(antenna.accuracy). \(antenna.age(at: model.now)).").font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
            } footer: {
                Text(antennaCaution)
            }
        }
        .navigationTitle(ids == nil ? "Antennas" : "\(antennas.count) radios here")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct AntennaDetail: View {
    @Environment(AppModel.self) private var model
    var id: UInt32
    var close: () -> Void

    var body: some View {
        List {
            if let antenna = model.antennas.all.first(where: { $0.id == id }) {
                Section {
                    Label(antenna.title, systemImage: "antenna.radiowaves.left.and.right").font(.headline)
                    if id == model.antennas.mine { Text("This is your radio") }
                    Text(antenna.accuracy)
                    Text(antenna.age(at: model.now))
                    if antenna.position.isSetByHand { Text("Location set by hand by its owner") }
                    if antenna.isRelay { Text("Set up to pass messages along") }
                    if antenna.viaInternet { Text("Heard over the internet, not by radio") }
                    LabeledContent("Location", value: String(format: "%.5f, %.5f", antenna.coordinate.latitude, antenna.coordinate.longitude)).textSelection(.enabled)
                    Button("Show on the map", systemImage: "map") {
                        model.showingAntennas = true
                        model.ringedAntenna = id
                        model.mapFocus = MapFocus(place: antenna.coordinate, zoom: antenna.zoom)
                        close()
                    }
                } footer: {
                    Text(antennaCaution)
                }
            } else {
                Text("This radio is no longer listed.").foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Antenna")
        .navigationBarTitleDisplayMode(.inline)
        // Its area shows behind the sheet when it was opened from the map.
        .onAppear { if !model.openAntennas.isEmpty { model.ringedAntenna = id } }
    }
}

/// What a tap on the map found.
struct AntennasHereScreen: View {
    @Environment(\.dismiss) private var dismiss
    var ids: [UInt32]

    var body: some View {
        NavigationStack {
            Group {
                if ids.count == 1 { AntennaDetail(id: ids[0]) { dismiss() } } else { AntennaList(ids: ids) { dismiss() } }
            }
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}
