import SwiftUI

struct FilterScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var location = LocationProvider()

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            Form {
                Section {
                    NavigationLink { LifetimesScreen() } label: {
                        LabeledContent("Keep on the map for", value: Lifetimes.label(model.lifetimes.hours)
                                       + (model.lifetimes.byCategory.isEmpty ? "" : ", or by category"))
                    }
                    Toggle("Only signed by me and my contacts", isOn: $model.filter.signedOnly)
                } footer: {
                    Text("Contacts' reports count when signed. Nothing is deleted. Anything left out is listed under History in Reports. Distress messages are always shown.")
                }
                Section {
                    Picker("Only within", selection: $model.filter.miles) {
                        Text("Anywhere").tag(0)
                        ForEach([1, 2, 5, 10], id: \.self) { Text($0 == 1 ? "1 mile" : "\($0) miles").tag($0) }
                    }
                    .onChange(of: model.filter.miles) { _, miles in
                        if miles > 0, model.filter.center == nil { model.filter.center = model.mapCenter }
                    }
                    if model.filter.miles > 0 {
                        Button("Measure from the middle of the map") { model.filter.center = model.mapCenter }
                        if let place = location.fix() {
                            Button("Measure from where I am now") { model.filter.center = place }
                        }
                    }
                } footer: {
                    if model.filter.miles > 0, let center = model.filter.center {
                        Text(String(format: "Measured from %.4f, %.4f. It doesn't follow you. Reports without a location are still listed.",
                                    center.latitude, center.longitude))
                    }
                }
                let channels = Set(model.reportChannels).union(model.filter.hiddenChannels).sorted()
                if channels.count > 1 || !model.filter.hiddenChannels.isEmpty {
                    Section("Channels") {
                        ForEach(channels, id: \.self) { channel in
                            Toggle(channel, isOn: Binding(
                                get: { !model.filter.hiddenChannels.contains(channel) },
                                set: { if $0 { model.filter.hiddenChannels.remove(channel) } else { model.filter.hiddenChannels.insert(channel) } }))
                        }
                    }
                }
                Section("Categories") {
                    ForEach(CategoryChoice.all(model.customCategories)) { category in
                        Toggle(category.title, isOn: Binding(
                            get: { !model.filter.hidden.contains(category.id) },
                            set: { if $0 { model.filter.hidden.remove(category.id) } else { model.filter.hidden.insert(category.id) } }))
                    }
                }
                if model.filter.isOn { Section { Button("Turn off filters") { model.filter = ReportFilter() } } }
            }
            // Only ask for the position once a distance is wanted.
            .onChange(of: model.filter.miles > 0, initial: true) { _, on in if on { location.start() } }
            .onDisappear { location.stop() }
            .navigationTitle("Filters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }
}

struct LifetimesScreen: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                Picker("All reports", selection: $model.lifetimes.hours) { choices }
            } footer: {
                Text("Counted from when your radio heard the report. Expired reports leave the map and are kept under History. Distress messages never expire.")
            }
            Section("Different for a category") {
                ForEach(CategoryChoice.all(model.customCategories)) { category in
                    Picker(category.title, selection: Binding(
                        get: { model.lifetimes.byCategory[category.id] ?? -1 },
                        set: { model.lifetimes.byCategory[category.id] = $0 < 0 ? nil : $0 })) {
                            Text("Same as all").tag(-1)
                            choices
                        }
                }
            }
        }
        .navigationTitle("Time on the map")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var choices: some View {
        ForEach([0] + Lifetimes.choices, id: \.self) { Text(Lifetimes.label($0)).tag($0) }
    }
}

struct LimitsScreen: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        Form {
            Section {
                Picker("No older than", selection: $model.hereLimits.seconds) {
                    ForEach(HereLimits.ages, id: \.self) { Text($0 < 60 ? "\($0) seconds" : "\($0 / 60) min").tag($0) }
                }
                Picker("Accurate within", selection: $model.hereLimits.meters) {
                    ForEach(HereLimits.distances, id: \.self) { Text("\($0) m").tag($0) }
                }
            } footer: {
                Text("When someone types “HERE”, their radio's position must be this recent and this exact to make a pin. Otherwise the report waits for review. Looser limits can put pins in the wrong place. Your own reports aren't affected.")
            }
        }
        .navigationTitle("“HERE” reports")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct NoteEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var note: MapNote

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Note", text: $note.text, axis: .vertical).lineLimit(2...6)
                } footer: {
                    Text(String(format: "%.5f, %.5f. Private: never sent by radio. It only goes to your own desktop if you sync.", note.place.latitude, note.place.longitude))
                }
                if note.id != 0 {
                    Button("Delete note", role: .destructive) {
                        model.delete(note)
                        dismiss()
                    }
                }
            }
            .navigationTitle(note.id == 0 ? "New note" : "Your note")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        model.save(note)
                        dismiss()
                    }
                    .disabled(note.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}
