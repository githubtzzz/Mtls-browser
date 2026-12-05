import SwiftUI

struct ImportSheet: View {
    @Environment(ImportCoordinator.self) private var importer
    let pending: ImportCoordinator.Pending

    var body: some View {
        NavigationStack {
            switch pending {
            case .pkcs12(_, let filename):
                PKCS12ImportForm(filename: filename)
            case .trustAnchors(_, let filename, let certificates):
                TrustAnchorImportForm(filename: filename, certificates: certificates)
            }
        }
    }
}

private struct PKCS12ImportForm: View {
    @Environment(ImportCoordinator.self) private var importer
    let filename: String

    @State private var password = ""
    @State private var displayName = ""
    @State private var error: String?
    @FocusState private var passwordFocused: Bool

    var body: some View {
        Form {
            Section {
                LabeledContent("File") { Text(verbatim: filename).lineLimit(1).truncationMode(.middle) }
                SecureField("Password", text: $password)
                    .textContentType(.password)
                    .focused($passwordFocused)
                    .submitLabel(.done)
                    .onSubmit(importFile)
                TextField("Name (optional)", text: $displayName)
            } footer: {
                Text("The private key is stored in this app's keychain on this device only.")
            }
            if let error {
                Section {
                    Text(error).foregroundStyle(.red)
                }
            }
        }
        .navigationTitle("Import Client Certificate")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { importer.cancel() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Import", action: importFile)
            }
        }
        .onAppear { passwordFocused = true }
    }

    private func importFile() {
        do {
            try importer.importPKCS12(password: password, displayName: displayName)
        } catch {
            self.error = error.localizedDescription
            password = ""
            passwordFocused = true
        }
    }
}

private struct TrustAnchorImportForm: View {
    @Environment(ImportCoordinator.self) private var importer
    let filename: String
    let certificates: [X509Certificate]

    var body: some View {
        Form {
            Section {
                Text("Server certificates issued by these CAs will be trusted in this app. Only add CAs you know and control.")
                    .font(.subheadline)
            }
            ForEach(certificates, id: \.fingerprint) { certificate in
                Section {
                    LabeledContent("Subject", value: certificate.subject.shortDisplay)
                    LabeledContent("Issuer", value: certificate.issuer.shortDisplay)
                    ExpiryText(certificate: certificate)
                    if !certificate.isCA {
                        Label("This is not a CA certificate.", systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.orange)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text("SHA-256 fingerprint").font(.caption).foregroundStyle(.secondary)
                        Text(verbatim: certificate.fingerprintDisplay)
                            .font(.system(.caption, design: .monospaced))
                    }
                }
            }
        }
        .navigationTitle("Trust CA Certificate")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { importer.cancel() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button("Trust") { importer.confirmTrustAnchors() }
            }
        }
    }
}
