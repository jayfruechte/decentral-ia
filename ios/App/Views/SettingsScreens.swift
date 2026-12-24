import SwiftUI

struct FilterScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        @Bindable var model = model
        NavigationStack {
            Form {
                Section {
                    Picker("Keep on the map for", selection: $model.filter.keepHours) {
                        Text("Until declined").tag(0)
                        Text("6 hours").tag(6)
                        Text("1 day").tag(24)
                        Text("3 days").tag(72)
                    }
                    Toggle("Only signed by me and my contacts", isOn: $model.filter.signedOnly)
                } footer: {
                    Text("Contacts' reports count when signed. Nothing is deleted. Anything left out is listed under History in Reports. Distress messages are always shown.")
                }
                Section("Categories") {
                    ForEach(Category.allCases.filter { $0 != .sos }, id: \.self) { category in
                        Toggle(category.title, isOn: Binding(
                            get: { !model.filter.hidden.contains(category) },
                            set: { if $0 { model.filter.hidden.remove(category) } else { model.filter.hidden.insert(category) } }))
                    }
                }
                if model.filter.isOn { Section { Button("Show everything") { model.filter = ReportFilter() } } }
            }
            .navigationTitle("Filters")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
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
                    Text(String(format: "%.5f, %.5f. Only on this phone: notes are never sent.", note.place.latitude, note.place.longitude))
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
