import SwiftUI

/// Which places to show on the map, and the closest ones.
struct UsefulPlacesScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var center: Coordinate?

    var body: some View {
        let kinds = model.shownPlaces.isEmpty ? Set(UsefulPlace.Kind.allCases) : model.shownPlaces
        NavigationStack {
            List {
                AntennaSection { dismiss() }
                KnownAntennaSection { dismiss() }
                Section {
                    ForEach(UsefulPlace.Kind.allCases) { kind in
                        Toggle(isOn: Binding(get: { model.shownPlaces.contains(kind) },
                                             set: { if $0 { model.shownPlaces.insert(kind) } else { model.shownPlaces.remove(kind) } })) {
                            Label(kind.plural, systemImage: kind.symbol)
                        }
                    }
                } header: {
                    Text("Useful places")
                } footer: {
                    Text("From OpenStreetMap. This doesn't mean a place is open, and some may be missing. They aren't reports.")
                }
                Section(model.shownPlaces.isEmpty ? "Closest to the middle of the map, all kinds" : "Closest to the middle of the map") {
                    ForEach(model.places.nearest(to: center ?? model.mapCenter, kinds).prefix(25), id: \.place) { place, miles in
                        NavigationLink {
                            UsefulPlaceDetail(place: place) { dismiss() }
                        } label: {
                            Label {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(place.title)
                                    Text([String(format: "%.1f miles", miles), place.address].compactMap { $0 }.joined(separator: " · "))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            } icon: {
                                Image(systemName: place.kind.symbol)
                            }
                        }
                    }
                }
            }
            .navigationTitle("Places and antennas")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        // The list shouldn't reorder if the map settles while it's open.
        .onAppear { if center == nil { center = model.mapCenter } }
    }
}

struct UsefulPlaceDetail: View {
    @Environment(AppModel.self) private var model
    var place: UsefulPlace
    var close: () -> Void

    var body: some View {
        List {
            Section {
                Label(place.title, systemImage: place.kind.symbol).font(.headline)
                if place.name != nil { LabeledContent("Kind", value: place.kind.title) }
                if let address = place.address { LabeledContent("Address", value: address).textSelection(.enabled) }
                if let phone = place.phone {
                    if let link = place.phoneLink { Link("Call \(phone)", destination: link) } else { LabeledContent("Phone", value: phone) }
                }
                LabeledContent("Location", value: String(format: "%.5f, %.5f", place.lat, place.lon)).textSelection(.enabled)
                Button("Show on the map", systemImage: "map") {
                    model.shownPlaces.insert(place.kind)
                    model.mapFocus = MapFocus(place: place.coordinate)
                    close()
                }
            } footer: {
                Text("\(place.kind.caution) \(place.source)")
            }
        }
        .navigationTitle(place.kind.title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

extension UsefulPlace {
    var source: String {
        "From OpenStreetMap" + (date.map { ", \($0)" } ?? "") + ". This doesn't mean it's open. It isn't a report."
    }
}
