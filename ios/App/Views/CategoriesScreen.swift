import SwiftUI

/// Categories the owner named, and the code that hands them to other people.
struct CategoriesScreen: View {
    @Environment(AppModel.self) private var model
    @State private var editing: CustomCategory?
    @State private var adding = false
    @State private var scanning = false
    @State private var scanned: String?
    @State private var pasted = ""
    @State private var problem: String?
    @State private var incoming: Incoming?

    struct Incoming: Identifiable {
        let id = UUID()
        var categories: [CustomCategory]
    }

    var body: some View {
        List {
            Section {
                ForEach(model.customCategories) { category in
                    Button { editing = category } label: { CategoryRow(category: category) }.foregroundStyle(.primary)
                }
                .onDelete { model.customCategories.remove(atOffsets: $0) }
                Button("Add a category", systemImage: "plus") { adding = true }
                    .disabled(model.customCategories.count >= CustomCategory.limit)
            } footer: {
                Text("Name what matters to your group, like a community garden or a potluck. You can have up to \(CustomCategory.limit). People without your category still get the report, shown by its tag.")
            }
            if !model.customCategories.isEmpty {
                let code = CustomCategory.code(model.customCategories)
                Section {
                    if let image = ContactsScreen.qr(code) {
                        Image(uiImage: image).interpolation(.none).resizable().scaledToFit().frame(maxWidth: 300)
                            .frame(maxWidth: .infinity).accessibilityLabel("Your categories as a QR code")
                    }
                    ShareLink("Share code as text", item: code)
                } header: {
                    Text("Share with your group")
                } footer: {
                    Text("The code holds the names, tags, icons and colors above, and nothing about you. It isn't sent by radio.")
                }
            }
            Section("Add from a code") {
                Button("Scan a code", systemImage: "qrcode.viewfinder") { scanning = true }
                TextField("Or paste a code", text: $pasted).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .onSubmit { check(pasted) }
                Button("Check pasted code") { check(pasted) }.disabled(pasted.isEmpty)
                if let problem { Text(problem).font(.callout).foregroundStyle(.red) }
            }
        }
        .navigationTitle("Your categories")
        .navigationBarTitleDisplayMode(.inline)
        // The code is checked once the camera sheet has gone: a second sheet can't open while one is closing.
        .sheet(isPresented: $scanning, onDismiss: {
            if let code = scanned { check(code) }
            scanned = nil
        }) {
            ScanSheet(accepts: { $0.hasPrefix(CustomCategory.prefix) }) { code in
                scanned = code
                scanning = false
            }
        }
        .sheet(isPresented: $adding) { CategoryEditor(category: CustomCategory(tag: "", name: ""), isNew: true) }
        .sheet(item: $editing) { CategoryEditor(category: $0, isNew: false) }
        .sheet(item: $incoming) { ImportCategories(incoming: $0.categories) }
    }

    private func check(_ code: String) {
        guard let found = CustomCategory.read(code) else {
            problem = "That isn't a category code, or part of it is missing."
            return
        }
        problem = nil
        pasted = ""
        incoming = Incoming(categories: found)
    }
}

struct CategoryRow: View {
    var category: CustomCategory

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: category.symbol).font(.system(size: 14, weight: .bold)).foregroundStyle(.white)
                .frame(width: 32, height: 32).background(category.tint, in: Circle()).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(category.name)
                Text("#\(category.tag)").font(.caption.monospaced()).foregroundStyle(.secondary)
            }
        }
    }
}

private struct CategoryEditor: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State var category: CustomCategory
    var isNew: Bool
    @State private var problem: String?
    @State private var deleting = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name, like Community garden", text: $category.name, axis: .vertical)
                    if isNew {
                        TextField("Tag, like GARDEN", text: $category.tag).textInputAutocapitalization(.characters).autocorrectionDisabled()
                    } else {
                        LabeledContent("Tag", value: "#\(category.tag)")
                    }
                    if let problem { Text(problem).font(.callout).foregroundStyle(.red) }
                } footer: {
                    Text(isNew ? "The tag is what goes over the radio, so keep it short. Everyone in your group needs the same one."
                         : "The tag can't change, because it's how reports are matched.")
                }
                Section("Icon") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 48))], spacing: 8) {
                        ForEach(CustomCategory.icons, id: \.name) { icon in
                            choice(icon.name, isOn: category.icon == icon.name) {
                                Image(systemName: icon.symbol).font(.system(size: 18, weight: .bold))
                                    .foregroundStyle(category.icon == icon.name ? .white : .primary)
                                    .frame(width: 40, height: 40)
                                    .background(category.icon == icon.name ? category.tint : Color(.tertiarySystemFill), in: Circle())
                            } pick: { category.icon = icon.name }
                        }
                    }
                }
                Section("Color") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 48))], spacing: 8) {
                        ForEach(CustomCategory.colors, id: \.name) { color in
                            choice(color.name, isOn: category.color == color.name) {
                                Circle().fill(CustomCategory.tint(color.name)).frame(width: 40, height: 40)
                                    .overlay { if category.color == color.name { Image(systemName: "checkmark").bold().foregroundStyle(.white) } }
                            } pick: { category.color = color.name }
                        }
                    }
                }
                if !isNew {
                    Button("Delete category", role: .destructive) { deleting = true }
                        .confirmationDialog("Delete \(category.name)?", isPresented: $deleting, titleVisibility: .visible) {
                            Button("Delete", role: .destructive) {
                                model.customCategories.removeAll { $0.tag == category.tag }
                                dismiss()
                            }
                        } message: { Text("Its reports stay, shown as #\(category.tag).") }
                }
            }
            .navigationTitle(isNew ? "New category" : "Edit category")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Save") { save() } }
            }
        }
    }

    private func choice(_ name: String, isOn: Bool, @ViewBuilder label: () -> some View, pick: @escaping () -> Void) -> some View {
        Button(action: pick, label: label).buttonStyle(.plain).frame(minWidth: 44, minHeight: 44)
            .accessibilityLabel(name).accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private func save() {
        var draft = category
        draft.name = draft.name.trimmingCharacters(in: .whitespacesAndNewlines)
        draft.tag = draft.tag.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        do {
            let ready = try draft.checked()
            if isNew, model.customCategories.contains(where: { $0.tag == ready.tag }) { throw CustomCategory.Problem.taken(ready.tag) }
            model.customCategories = try CustomCategory.merge([ready], into: model.customCategories, replacing: [ready.tag])
            dismiss()
        } catch let found as CustomCategory.Problem {
            problem = found.message
        } catch {
            problem = "It couldn't be saved. (\(error))"
        }
    }
}

private struct ImportCategories: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var incoming: [CustomCategory]
    @State private var replacing: Set<String> = []
    @State private var problem: String?

    private func mine(_ category: CustomCategory) -> CustomCategory? { model.customCategories.first { $0.tag == category.tag } }
    private var changes: Bool { incoming.contains { mine($0) == nil || replacing.contains($0.tag) } }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(incoming) { category in
                        VStack(alignment: .leading, spacing: 6) {
                            CategoryRow(category: category)
                            if let old = mine(category) {
                                if old == category {
                                    Text("You already have this one.").font(.caption).foregroundStyle(.secondary)
                                } else {
                                    Toggle("Replace yours, \(old.name)", isOn: Binding(
                                        get: { replacing.contains(category.tag) },
                                        set: { if $0 { replacing.insert(category.tag) } else { replacing.remove(category.tag) } })).font(.callout)
                                }
                            }
                        }
                    }
                } footer: {
                    Text("Only add codes from someone you know. The code doesn't say who made it.")
                }
                if let problem { Text(problem).foregroundStyle(.red) }
            }
            .navigationTitle("Add categories")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("Add") { add() }.disabled(!changes) }
            }
        }
    }

    private func add() {
        do {
            model.customCategories = try CustomCategory.merge(incoming, into: model.customCategories, replacing: replacing)
            dismiss()
        } catch {
            problem = (error as? CustomCategory.Problem)?.message
        }
    }
}
