import SwiftUI
import UniformTypeIdentifiers

struct CertificatesView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(CertificateStore.self) private var store
    @Environment(ImportCoordinator.self) private var importer
    @Environment(PurchaseManager.self) private var purchases

    @State private var importKind: ImportFileKind?

    var body: some View {
        NavigationStack {
            List {
                if store.lockedCount > 0 {
                    Section {
                        Label("Pro is not active. Only one client certificate and one custom CA are used. The others stay stored and are unlocked again with Pro.", systemImage: "lock")
                        Button("Unlock Pro") { importer.paywall = .clientCertificates }
                    }
                }
                Section {
                    if store.softwareIdentities.isEmpty {
                        Text("No client certificates. Import a .p12 or .pfx file.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(store.softwareIdentities) { identity in
                        NavigationLink {
                            IdentityDetailView(identityID: identity.id)
                        } label: {
                            IdentityRow(identity: identity, locked: !store.isUsable(identity))
                        }
                    }
                } header: {
                    Text("Client Certificates")
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Stored in this app's keychain on this device only. They are not synced or shared with other apps.")
                        if !purchases.isPro && store.lockedCount == 0 {
                            Text("Free version: \(store.softwareIdentities.count) of \(ProLimit.clientCertificates.freeAllowance) used.")
                        }
                    }
                }

                HardwareKeysSection()

                Section {
                    if store.trustAnchors.isEmpty {
                        Text("No additional CAs. System CAs are always trusted.")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(store.trustAnchors) { anchor in
                        NavigationLink {
                            TrustAnchorDetailView(anchorID: anchor.id)
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                HStack {
                                    Text(anchor.certificate.subject.shortDisplay).font(.headline)
                                    if !store.isUsable(anchor) { LockedBadge() }
                                }
                                ExpiryText(certificate: anchor.certificate)
                                    .font(.caption)
                            }
                        }
                    }
                } header: {
                    Text("Trusted CAs")
                } footer: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Server certificates issued by these CAs are trusted in this app, in addition to the system CAs.")
                        if !purchases.isPro && store.lockedCount == 0 {
                            Text("Free version: \(store.trustAnchors.count) of \(ProLimit.trustAnchors.freeAllowance) used.")
                        }
                    }
                }

                if let error = store.lastError {
                    Section {
                        Text(error).foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("Certificates")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { dismiss() }
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        Button {
                            if importer.requestCapacity(for: .clientCertificates) { importKind = .pkcs12 }
                        } label: {
                            Label("Client Certificate (.p12/.pfx)", systemImage: "person.badge.key")
                        }
                        Button {
                            if importer.requestCapacity(for: .trustAnchors) { importKind = .certificate }
                        } label: {
                            Label("CA Certificate (.pem/.cer/.crt)", systemImage: "checkmark.seal")
                        }
                    } label: {
                        Label("Import", systemImage: "plus")
                    }
                }
            }
            .fileImporter(isPresented: Binding(get: { importKind != nil }, set: { if !$0 { importKind = nil } }),
                          allowedContentTypes: allowedTypes) { result in
                let kind = importKind
                importKind = nil
                switch result {
                case .success(let url):
                    if ImportFileKind(url: url) == nil, kind == .pkcs12 {
                        // Unknown extension but user asked for PKCS#12.
                        let accessing = url.startAccessingSecurityScopedResource()
                        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
                        if let data = try? Data(contentsOf: url) {
                            importer.handle(data: data, filename: url.lastPathComponent, kind: .pkcs12)
                        }
                    } else {
                        importer.handle(url: url)
                    }
                case .failure(let error):
                    importer.resultMessage = error.localizedDescription
                }
            }
            .refreshable { store.reload() }
        }
    }

    private var allowedTypes: [UTType] {
        switch importKind {
        case .pkcs12: return ImportFileKind.pkcs12Types + [.data]
        case .certificate, nil: return ImportFileKind.certificateTypes + [.data]
        }
    }
}

struct LockedBadge: View {
    var body: some View {
        Label("Locked", systemImage: "lock.fill")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
    }
}

struct IdentityRow: View {
    let identity: ClientIdentity
    var locked = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                if identity.isHardware {
                    Image(systemName: "key.horizontal.fill")
                        .foregroundStyle(.tint)
                        .accessibilityLabel(Text("Hardware key"))
                }
                Text(identity.displayName).font(.headline)
                if locked { LockedBadge() }
            }
            Text(identity.certificate.issuer.shortDisplay)
                .font(.subheadline)
                .foregroundStyle(.secondary)
            ExpiryText(certificate: identity.certificate)
                .font(.caption)
        }
    }
}

/// "Valid until …" in green/orange/red depending on remaining validity.
struct ExpiryText: View {
    let certificate: X509Certificate

    var body: some View {
        let date = certificate.notAfter.formatted(date: .abbreviated, time: .omitted)
        let days = certificate.daysUntilExpiry()
        if !certificate.isValid() && Date() < certificate.notBefore {
            Text("Not valid before \(certificate.notBefore.formatted(date: .abbreviated, time: .omitted))")
                .foregroundStyle(.orange)
        } else if !certificate.isValid() {
            Text("Expired on \(date)").foregroundStyle(.red)
        } else if days <= 30 {
            Text("Expires in \(days) days (\(date))").foregroundStyle(.orange)
        } else {
            Text("Valid until \(date)").foregroundStyle(.secondary)
        }
    }
}

struct CertificateDetailsSection: View {
    let certificate: X509Certificate
    var keySize: Int?

    var body: some View {
        Section("Subject") {
            DNView(name: certificate.subject)
        }
        Section("Issuer") {
            DNView(name: certificate.issuer)
        }
        Section("Details") {
            LabeledContent("Valid from", value: certificate.notBefore.formatted(date: .abbreviated, time: .shortened))
            LabeledContent("Valid until", value: certificate.notAfter.formatted(date: .abbreviated, time: .shortened))
            LabeledContent("Key") {
                if let keySize {
                    Text(verbatim: "\(certificate.publicKeyAlgorithm.displayName) \(keySize) bit")
                } else {
                    Text(verbatim: certificate.publicKeyAlgorithm.displayName)
                }
            }
            LabeledContent("Client authentication") {
                Text(certificate.allowsClientAuth ? LocalizedStringKey("Allowed") : LocalizedStringKey("Not allowed"))
                    .foregroundStyle(certificate.allowsClientAuth ? Color.secondary : Color.red)
            }
            LabeledContent("CA certificate") {
                Text(certificate.isCA ? LocalizedStringKey("Yes") : LocalizedStringKey("No"))
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("Serial number").font(.caption).foregroundStyle(.secondary)
                Text(verbatim: certificate.serialNumberDisplay)
                    .font(.system(.footnote, design: .monospaced))
                    .textSelection(.enabled)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("SHA-256 fingerprint").font(.caption).foregroundStyle(.secondary)
                Text(verbatim: certificate.fingerprintDisplay)
                    .font(.system(.footnote, design: .monospaced))
                    .textSelection(.enabled)
            }
        }
        if !certificate.subjectAlternativeNames.isEmpty {
            Section("Alternative names") {
                ForEach(certificate.subjectAlternativeNames, id: \.self) { name in
                    Text(verbatim: name).font(.footnote)
                }
            }
        }
    }
}

struct DNView: View {
    let name: X509Name

    var body: some View {
        ForEach(Array(name.attributes.reversed().enumerated()), id: \.offset) { _, attribute in
            LabeledContent {
                Text(verbatim: attribute.value).textSelection(.enabled)
            } label: {
                Text(verbatim: attribute.shortName)
            }
        }
    }
}

struct IdentityDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(CertificateStore.self) private var store
    let identityID: String

    @State private var name = ""
    @State private var confirmDelete = false

    var body: some View {
        if let identity = store.identity(withFingerprint: identityID) {
            Form {
                if identity.isHardware {
                    Section {
                        Label("Stored on a hardware key", systemImage: "key.horizontal.fill")
                    } footer: {
                        if Platform.isMac {
                            Text("The private key stays on the YubiKey or smart card. Connect it when a site asks for the certificate.")
                        } else {
                            Text("The private key stays on the YubiKey or smart card. Connect it or hold it to the NFC reader when a site asks for the certificate. Manage it in the app that provides the smart card extension, e.g. Yubico Authenticator.")
                        }
                    }
                } else if !store.isUsable(identity) {
                    Section {
                        Button("Use This Certificate in the Free Version") { store.useInFreeVersion(identity) }
                    } footer: {
                        Text("Without Pro only one client certificate is used. The one currently in use will be locked instead.")
                    }
                }
                if !identity.isHardware {
                    Section("Name") {
                        TextField("Name", text: $name)
                            .onSubmit { store.rename(identity, to: name) }
                            .submitLabel(.done)
                    }
                }
                CertificateDetailsSection(certificate: identity.certificate,
                                          keySize: IdentityKeychain.keySizeInBits(of: identity.identity))
                if !identity.isHardware {
                    KeySyncSection(identity: identity)
                }
                if !identity.chainCertificates.isEmpty {
                    Section("Certificate chain") {
                        ForEach(identity.chainCertificates, id: \.fingerprint) { certificate in
                            VStack(alignment: .leading) {
                                Text(certificate.subject.shortDisplay)
                                ExpiryText(certificate: certificate).font(.caption)
                            }
                        }
                    }
                }
                Section {
                    let hosts = store.hosts(boundTo: identity)
                    if hosts.isEmpty {
                        Text("Not assigned to any site yet.").foregroundStyle(.secondary)
                    }
                    ForEach(hosts, id: \.self) { host in
                        Text(verbatim: host)
                    }
                    .onDelete { offsets in
                        offsets.map { hosts[$0] }.forEach { store.removeBinding(host: $0) }
                    }
                } header: {
                    Text("Used for sites")
                } footer: {
                    Text("Swipe to remove an assignment. You will be asked again on the next visit.")
                }
                if !identity.isHardware {
                    Section {
                        Button("Delete Certificate", role: .destructive) { confirmDelete = true }
                    }
                }
            }
            .navigationTitle(identity.displayName)
            .navigationBarTitleDisplayMode(.inline)
            .onAppear { name = identity.displayName }
            .onDisappear {
                if name != identity.displayName { store.rename(identity, to: name) }
            }
            .confirmationDialog("Delete this certificate and its private key?", isPresented: $confirmDelete,
                                titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    store.delete(identity)
                    dismiss()
                }
            } message: {
                Text("This cannot be undone. Keep a backup of the .p12 file if you still need it.")
            }
        } else {
            ContentUnavailableView("Certificate not found", systemImage: "questionmark.circle")
        }
    }
}

struct TrustAnchorDetailView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(CertificateStore.self) private var store
    let anchorID: String
    @State private var confirmDelete = false

    var body: some View {
        if let anchor = store.trustAnchors.first(where: { $0.id == anchorID }) {
            Form {
                if !store.isUsable(anchor) {
                    Section {
                        Button("Use This CA in the Free Version") { store.useInFreeVersion(anchor) }
                    } footer: {
                        Text("Without Pro only one custom CA is used. The one currently in use will be locked instead.")
                    }
                }
                CertificateDetailsSection(certificate: anchor.certificate)
                Section {
                    Button("Remove CA", role: .destructive) { confirmDelete = true }
                }
            }
            .navigationTitle(anchor.certificate.subject.shortDisplay)
            .navigationBarTitleDisplayMode(.inline)
            .confirmationDialog("Stop trusting this CA?", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("Remove", role: .destructive) {
                    store.delete(anchor)
                    dismiss()
                }
            }
        } else {
            ContentUnavailableView("Certificate not found", systemImage: "questionmark.circle")
        }
    }
}
