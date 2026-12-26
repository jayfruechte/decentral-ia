import AVFoundation
import CoreImage.CIFilterBuiltins
import SwiftUI

/// This phone's signing identity, and the people whose signatures it recognizes.
struct ContactsScreen: View {
    @Environment(AppModel.self) private var model
    @State private var callsign = ""
    @State private var replacing = false
    @State private var scanning = false
    @State private var pasted = ""
    @State private var checking: DIA1.Contact?
    @State private var revoking: ContactEntry?
    @State private var problem: String?
    @State private var scanned: String?
    @State private var backingUp = false
    @State private var choosingBackup = false
    @State private var picked: PickedBackup?
    @State private var backupProblem: String?

    var body: some View {
        List {
            identitySection
            backupSection
            addSection
            if !model.contacts.isEmpty {
                Section("Contacts") {
                    ForEach(model.contacts) { contact in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(contact.callsign).font(.headline)
                            Text(DIA1.readable(contact.publicKey)).font(.caption.monospaced()).foregroundStyle(.secondary)
                            if contact.revoked {
                                Text("Revoked").font(.caption).foregroundStyle(.red)
                            } else {
                                Button("Revoke", role: .destructive) { revoking = contact }.buttonStyle(.borderless)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Signing and contacts")
        .navigationBarTitleDisplayMode(.inline)
        // The code is checked once the camera sheet has gone: a second sheet can't open while one is closing.
        .sheet(isPresented: $scanning, onDismiss: {
            if let code = scanned { check(code) }
            scanned = nil
        }) {
            ScanSheet { code in
                scanned = code
                scanning = false
            }
        }
        .sheet(isPresented: $backingUp) { BackupScreen() }
        .sheet(item: $picked) { RestoreScreen(picked: $0) }
        .fileImporter(isPresented: $choosingBackup, allowedContentTypes: [.data]) { result in
            do { picked = try PickedBackup(url: try result.get()) } catch { backupProblem = error.localizedDescription }
        }
        .sheet(item: $checking) { contact in ConfirmContact(contact: contact) }
        .confirmationDialog("Revoke \(revoking?.callsign ?? "")? Their signatures will be marked as revoked, and this can't be undone. It doesn't remove them from the radio channel.",
                            isPresented: Binding(get: { revoking != nil }, set: { if !$0 { revoking = nil } }),
                            titleVisibility: .visible, presenting: revoking) { contact in
            Button("Revoke \(contact.callsign)", role: .destructive) { model.revoke(contact) }
        }
    }

    @ViewBuilder private var identitySection: some View {
        Section {
            if model.identityUnreadable {
                Text("Your key couldn't be read just now. Close the app and open it again with the phone unlocked.")
            } else if let identity = model.identity, let code = model.contactCode, !replacing {
                Text(identity.callsign).font(.headline)
                if let image = Self.qr(code) {
                    Image(uiImage: image).interpolation(.none).resizable().scaledToFit().frame(maxWidth: 260)
                        .frame(maxWidth: .infinity).accessibilityLabel("Your contact code as a QR code")
                }
                Text(DIA1.readable(identity.key.publicKey.rawRepresentation)).font(.caption.monospaced()).textSelection(.enabled)
                ShareLink("Share code as text", item: code)
                Button("Replace my key…", role: .destructive) { replacing = true }
            } else {
                TextField("Callsign", text: $callsign).textInputAutocapitalization(.never).autocorrectionDisabled()
                Button(replacing ? "Make a new key" : "Create my identity") { create() }
                    .disabled(!DIA1.isCallsign(callsign))
                if replacing { Button("Keep the old one") { replacing = false } }
            }
        } header: {
            Text("You")
        } footer: {
            Text(replacing
                 ? "Your old key is destroyed, and this phone marks it as revoked, including on reports you already signed. Signed reports that haven't gone out are removed. People who have your code must revoke it and scan the new one. Change the channel key too if someone may have your phone."
                 : "1 to 24 letters, digits, - or _. The key stays on this phone unless you back it up. Show the code to people in person.")
        }
    }

    @ViewBuilder private var backupSection: some View {
        if !model.identityUnreadable, !replacing {
            Section {
                if model.identity != nil { Button("Back up my identity…", systemImage: "lock.doc") { backingUp = true } }
                Button("Restore from a backup…", systemImage: "arrow.down.doc") {
                    backupProblem = nil
                    choosingBackup = true
                }
                if let backupProblem { Text(backupProblem).font(.callout).foregroundStyle(.red) }
            } header: {
                Text("Backup")
            } footer: {
                Text("An encrypted file you save where you like. It lets you keep the same identity on a new phone.")
            }
        }
    }

    private var addSection: some View {
        Section {
            Button("Scan a code", systemImage: "qrcode.viewfinder") { scanning = true }
            TextField("Or paste a code", text: $pasted).textInputAutocapitalization(.never).autocorrectionDisabled()
                .onSubmit { check(pasted) }
            Button("Check pasted code") { check(pasted) }.disabled(pasted.isEmpty)
            if let problem { Text(problem).font(.callout).foregroundStyle(.red) }
        } header: {
            Text("Add a contact")
        }
    }

    private func create() {
        do {
            try model.createIdentity(callsign: callsign)
            replacing = false
            callsign = ""
        } catch {
            problem = "The key couldn't be saved. (\(error.localizedDescription))"
        }
    }

    private func check(_ code: String) {
        guard let contact = DIA1.contact(from: code.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            problem = "That isn't a contact code, or its signature is wrong."
            return
        }
        if let known = model.contacts.first(where: { $0.publicKey == contact.publicKey }) {
            problem = known.revoked ? "You revoked that key. It stays revoked." : "You already have that key, as \(known.callsign)."
        } else if model.isMyKey(contact.publicKey) {
            problem = "That's your own code."
        } else {
            problem = nil
            pasted = ""
            checking = contact
        }
    }

    static func qr(_ text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        guard let output = filter.outputImage?.transformed(by: .init(scaleX: 8, y: 8)),
              let image = CIContext().createCGImage(output, from: output.extent) else { return nil }
        // A white border, so it still scans in dark mode.
        let size = CGSize(width: image.width + 64, height: image.height + 64)
        return UIGraphicsImageRenderer(size: size).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: size))
            UIImage(cgImage: image).draw(at: CGPoint(x: 32, y: 32))
        }
    }
}

extension DIA1.Contact: Identifiable {
    var id: Data { publicKey }
}

/// A code only proves someone holds a key. The person has to say it's the right someone.
private struct ConfirmContact: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var contact: DIA1.Contact

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("Callsign", value: contact.callsign)
                    Text(DIA1.readable(contact.publicKey)).font(.body.monospaced()).textSelection(.enabled)
                } footer: {
                    Text("Compare the whole key with the one on their screen, in person. A callsign alone proves nothing.")
                }
                if model.contacts.contains(where: { $0.callsign.caseInsensitiveCompare(contact.callsign) == .orderedSame }) {
                    Section {
                        Label("You already have a contact called \(contact.callsign), with a different key. Make sure this is really them.",
                              systemImage: "exclamationmark.triangle.fill")
                    }
                }
                Section {
                    Button("The keys match. Add contact") {
                        model.add(contact)
                        dismiss()
                    }
                }
            }
            .navigationTitle("Check this contact")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}

struct ScanSheet: View {
    /// Codes for something else are ignored, and the camera keeps looking.
    var accepts: (String) -> Bool = { $0.hasPrefix("DIA1:") }
    var found: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var access = AVCaptureDevice.authorizationStatus(for: .video)

    /// The simulator has no camera. -fakeScan CODE stands in for one in Debug builds.
    private static var fakeScan: String? {
        #if DEBUG
        UserDefaults.standard.string(forKey: "fakeScan")
        #else
        nil
        #endif
    }

    var body: some View {
        NavigationStack {
            Group {
                if let fake = Self.fakeScan {
                    Button("Use the test code") { found(fake) }
                } else if AVCaptureDevice.default(for: .video) == nil {
                    ContentUnavailableView("No camera here", systemImage: "camera", description: Text("Paste the code instead."))
                } else if access == .authorized {
                    Scanner(accepts: accepts, found: found).ignoresSafeArea(edges: .bottom)
                } else if access == .notDetermined {
                    ProgressView()
                        .task {
                            _ = await AVCaptureDevice.requestAccess(for: .video)
                            access = AVCaptureDevice.authorizationStatus(for: .video)
                        }
                } else {
                    ContentUnavailableView("Camera access is off", systemImage: "camera",
                                           description: Text("Turn it on in Settings, or paste the code instead."))
                }
            }
            .navigationTitle("Scan a code")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}

private struct Scanner: UIViewRepresentable {
    var accepts: (String) -> Bool
    var found: (String) -> Void

    final class Preview: UIView, AVCaptureMetadataOutputObjectsDelegate {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        let session = AVCaptureSession()
        var accepts: ((String) -> Bool)?
        var found: ((String) -> Void)?
        private let queue = DispatchQueue(label: "scanner")

        func start() {
            guard let camera = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: camera),
                  session.canAddInput(input) else { return }
            session.addInput(input)
            let output = AVCaptureMetadataOutput()
            guard session.canAddOutput(output) else { return }
            session.addOutput(output)
            output.setMetadataObjectsDelegate(self, queue: .main)
            output.metadataObjectTypes = [.qr]
            (layer as? AVCaptureVideoPreviewLayer)?.session = session
            (layer as? AVCaptureVideoPreviewLayer)?.videoGravity = .resizeAspectFill
            queue.async { [session] in session.startRunning() }
        }

        func stop() { queue.async { [session] in session.stopRunning() } }

        func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject],
                            from connection: AVCaptureConnection) {
            guard let code = (objects.first as? AVMetadataMachineReadableCodeObject)?.stringValue,
                  accepts?(code) == true, let found else { return }
            self.found = nil // once is enough
            found(code)
        }
    }

    func makeUIView(context: Context) -> Preview {
        let view = Preview()
        view.accepts = accepts
        view.found = found
        view.start()
        return view
    }
    func updateUIView(_ view: Preview, context: Context) {}
    static func dismantleUIView(_ view: Preview, coordinator: ()) { view.stop() }
}
