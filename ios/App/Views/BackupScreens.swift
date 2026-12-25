import SwiftUI
import UniformTypeIdentifiers

/// Holds the encrypted file on its way to wherever the person saves it.
struct BackupFile: FileDocument {
    static let readableContentTypes: [UTType] = [.data]
    var data: Data

    init(data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws { data = configuration.file.regularFileContents ?? Data() }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper { FileWrapper(regularFileWithContents: data) }
}

/// Makes an encrypted copy of this phone's signing key.
struct BackupScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var passphrase = ""
    @State private var again = ""
    @State private var working = false
    @State private var saving = false
    @State private var file: BackupFile?
    @State private var problem: String?
    @State private var saved = false

    var body: some View {
        NavigationStack {
            Form {
                if saved {
                    Section {
                        Label("Backup saved", systemImage: "checkmark.circle")
                    } footer: {
                        Text("Keep the passphrase somewhere else. If you replace your key later, this backup stops working on this phone.")
                    }
                } else {
                    Section {
                        SecureField("Passphrase", text: $passphrase).textContentType(.newPassword)
                        SecureField("Passphrase again", text: $again).textContentType(.newPassword)
                    } footer: {
                        Text("At least 12 characters. Several unrelated words work well. Nobody can recover it if you forget it.")
                    }
                    Section {
                        Button { make() } label: {
                            HStack {
                                Text("Make the backup")
                                if working { Spacer(); ProgressView() }
                            }
                        }
                        .disabled(working || !IdentityBackup.isLongEnough(passphrase) || passphrase != again)
                        if !again.isEmpty, passphrase != again { Text("The two don't match yet.").font(.callout) }
                        if let problem { Text(problem).font(.callout).foregroundStyle(.red) }
                    } footer: {
                        Text("Anyone with this file and its passphrase can sign reports as you. It holds your key and callsign only: no contacts, channels, reports or chat.")
                    }
                }
            }
            .navigationTitle("Back up my identity")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(saved ? "Done" : "Cancel") { dismiss() } } }
            .interactiveDismissDisabled(working)
            .fileExporter(isPresented: $saving, document: file, contentType: .data, defaultFilename: IdentityBackup.fileName) { result in
                file = nil
                switch result {
                case .success:
                    passphrase = ""
                    again = ""
                    saved = true
                case .failure(let error): problem = "The backup couldn't be saved. (\(error.localizedDescription))"
                }
            }
        }
    }

    private func make() {
        problem = nil
        working = true
        Task {
            do {
                file = BackupFile(data: try await model.backUpIdentity(passphrase: passphrase))
                saving = true
            } catch {
                problem = error.localizedDescription
            }
            working = false
        }
    }
}

/// A file the person picked, read but not yet opened.
struct PickedBackup: Identifiable {
    let id = UUID()
    var data: Data

    init(url: URL) throws {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        // One byte past the limit is enough to know it's too big.
        data = try handle.read(upToCount: IdentityBackup.sizes.upperBound + 1) ?? Data()
        guard IdentityBackup.looksRight(data) else { throw IdentityBackup.Failure.notABackup }
    }
}

/// Opens a backup, shows whose key it is, and asks before using it.
struct RestoreScreen: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var picked: PickedBackup
    @State private var passphrase = ""
    @State private var working = false
    @State private var contents: IdentityBackup.Contents?
    @State private var problem: String?

    var body: some View {
        NavigationStack {
            Form {
                if let contents {
                    let publicKey = contents.key.publicKey.rawRepresentation
                    Section {
                        LabeledContent("Callsign", value: contents.callsign)
                        Text(DIA1.readable(publicKey)).font(.body.monospaced()).textSelection(.enabled)
                    } header: {
                        Text("In this backup")
                    }
                    Section {
                        if model.isCurrentKey(publicKey) {
                            Text("This phone already uses this key.")
                        } else if model.isRevoked(publicKey) {
                            Text("This key is marked revoked on this phone, so it can't be used again.")
                        } else {
                            Button(model.identity == nil ? "Use this identity" : "Replace my key with this one",
                                   role: model.identity == nil ? nil : .destructive) { restore(contents) }
                        }
                        if let problem { Text(problem).font(.callout).foregroundStyle(.red) }
                    } footer: {
                        if !model.isCurrentKey(publicKey), !model.isRevoked(publicKey) {
                            Text((model.identity == nil ? "" : "The key on this phone now is destroyed, and signed reports that haven't gone out are removed. ")
                                 + "If someone else may have this key, make a new one instead. Your contacts aren't in the backup, so confirm them again.")
                        }
                    }
                } else {
                    Section {
                        SecureField("Passphrase", text: $passphrase).textContentType(.password).onSubmit(open)
                            .onChange(of: passphrase) { if !passphrase.isEmpty { problem = nil } } // it was about the last try
                        Button(action: open) {
                            HStack {
                                Text("Open the backup")
                                if working { Spacer(); ProgressView() }
                            }
                        }
                        .disabled(working || passphrase.isEmpty)
                        if let problem { Text(problem).font(.callout).foregroundStyle(.red) }
                    } footer: {
                        Text("Nothing changes until you've seen whose key it is.")
                    }
                }
            }
            .navigationTitle("Restore my identity")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }

    private func open() {
        guard !working, !passphrase.isEmpty else { return }
        problem = nil
        working = true
        let file = picked.data, phrase = passphrase
        Task {
            do {
                contents = try await Task.detached { try IdentityBackup.open(file, passphrase: phrase) }.value
                passphrase = ""
            } catch {
                problem = error.localizedDescription
            }
            working = false
        }
    }

    private func restore(_ contents: IdentityBackup.Contents) {
        do {
            try model.restoreIdentity(contents)
            dismiss()
        } catch {
            problem = "The key couldn't be saved. (\(error.localizedDescription))"
        }
    }
}
