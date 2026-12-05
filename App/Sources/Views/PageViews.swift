import SwiftData
import SwiftUI

struct StartPageView: View {
    @Environment(BrowserModel.self) private var browser
    @Environment(CertificateStore.self) private var store
    @Query(sort: \Bookmark.createdAt, order: .reverse) private var bookmarks: [Bookmark]
    let showCertificates: () -> Void

    private let columns = [GridItem(.adaptive(minimum: 88), spacing: 16)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                ForEach(store.expiringIdentities()) { identity in
                    ExpiryBanner(identity: identity, action: showCertificates)
                }

                if store.identities.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("No client certificates yet", systemImage: "person.badge.key")
                            .font(.headline)
                        Text("Import a .p12/.pfx file to sign in to sites that require a client certificate.")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        Button("Import certificate", action: showCertificates)
                            .buttonStyle(.bordered)
                    }
                    .padding()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
                }

                if !bookmarks.isEmpty {
                    Text("Bookmarks")
                        .font(.title3.bold())
                    LazyVGrid(columns: columns, spacing: 16) {
                        ForEach(bookmarks) { bookmark in
                            Button {
                                if let url = bookmark.url { browser.open(url) }
                            } label: {
                                VStack(spacing: 6) {
                                    Text(String((bookmark.title.isEmpty ? (bookmark.url?.host ?? "?") : bookmark.title).prefix(1)).uppercased())
                                        .font(.title2.bold())
                                        .frame(width: 56, height: 56)
                                        .background(.tint.opacity(0.15), in: RoundedRectangle(cornerRadius: 12))
                                    Text(bookmark.title.isEmpty ? (bookmark.url?.host ?? bookmark.urlString) : bookmark.title)
                                        .font(.caption)
                                        .lineLimit(2)
                                        .multilineTextAlignment(.center)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(20)
        }
        .background(Color(.systemBackground))
    }
}

struct ExpiryBanner: View {
    let identity: ClientIdentity
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(identity.certificate.isValid() ? Color.orange : Color.red)
                VStack(alignment: .leading, spacing: 4) {
                    Text(identity.displayName).font(.headline)
                    ExpiryText(certificate: identity.certificate)
                        .font(.subheadline)
                }
                Spacer()
            }
            .padding()
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 12))
        }
        .buttonStyle(.plain)
    }
}

struct ErrorPageView: View {
    @Environment(CertificateStore.self) private var store
    @Environment(AuthenticationHandler.self) private var auth
    let tab: BrowserTab
    let error: LoadError
    let showCertificates: () -> Void

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                Image(systemName: icon)
                    .font(.system(size: 48))
                    .foregroundStyle(.secondary)
                    .padding(.top, 48)
                Text(title)
                    .font(.title2.bold())
                    .multilineTextAlignment(.center)
                if let host = error.url?.host {
                    Text(host).font(.headline).foregroundStyle(.secondary)
                }
                Text(error.message)
                    .multilineTextAlignment(.center)
                if let hint {
                    Text(hint)
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                }
                Button("Try Again") { tab.reload() }
                    .buttonStyle(.borderedProminent)
                if error.isClientCertificateProblem, let hostKey = error.url.flatMap(HostKey.make(url:)) {
                    Button("Choose Another Certificate") {
                        store.removeBinding(host: hostKey)
                        auth.resetSession(forHost: hostKey)
                        tab.reload()
                    }
                    .buttonStyle(.bordered)
                }
                if error.kind == .serverUntrusted || error.isClientCertificateProblem {
                    Button("Manage Certificates", action: showCertificates)
                }
                Text(verbatim: "\(error.domain) \(error.code)")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .padding(24)
            .frame(maxWidth: 520)
            .frame(maxWidth: .infinity)
        }
        .background(Color(.systemBackground))
    }

    private var icon: String {
        switch error.kind {
        case .clientCertificateRequired, .clientCertificateRejected: return "person.badge.key"
        case .serverUntrusted: return "exclamationmark.lock"
        case .offline: return "wifi.exclamationmark"
        case .other: return "exclamationmark.triangle"
        }
    }

    private var title: String {
        switch error.kind {
        case .clientCertificateRequired: return String(localized: "Client certificate required")
        case .clientCertificateRejected: return String(localized: "Client certificate rejected")
        case .serverUntrusted: return String(localized: "Connection not secure")
        case .offline: return String(localized: "Server not reachable")
        case .other: return String(localized: "Page could not be loaded")
        }
    }

    private var hint: String? {
        switch error.kind {
        case .clientCertificateRequired:
            return String(localized: "The server only accepts connections with a client certificate. Import a suitable certificate or choose another one.")
        case .clientCertificateRejected:
            return String(localized: "The server did not accept the selected certificate. It may be expired, revoked or issued by a CA the server does not trust.")
        case .serverUntrusted:
            return String(localized: "The server's certificate is not trusted. If it was issued by your own CA, import the CA certificate under Certificates → Trusted CAs.")
        case .offline, .other:
            return nil
        }
    }
}

struct SiteInfoView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(CertificateStore.self) private var store
    @Environment(AuthenticationHandler.self) private var auth
    let tab: BrowserTab
    let showCertificates: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Host", value: tab.url?.host ?? "–")
                    LabeledContent("Connection") {
                        if tab.url?.scheme == "https" {
                            Label(tab.hasOnlySecureContent ? LocalizedStringKey("Encrypted") : LocalizedStringKey("Encrypted (mixed content)"),
                                  systemImage: "lock.fill")
                        } else {
                            Label("Not encrypted", systemImage: "lock.open.fill").foregroundStyle(.orange)
                        }
                    }
                }
                Section("Client certificate") {
                    if let identity = presentedIdentity {
                        LabeledContent("Certificate", value: identity.displayName)
                        LabeledContent("Subject", value: identity.certificate.subject.shortDisplay)
                        LabeledContent("Issuer", value: identity.certificate.issuer.shortDisplay)
                        LabeledContent("Remembered") {
                            Text(isBound ? LocalizedStringKey("Yes") : LocalizedStringKey("This session only"))
                        }
                    } else {
                        Text("No client certificate was sent to this site.")
                            .foregroundStyle(.secondary)
                    }
                    if let hostKey = tab.hostKey, presentedIdentity != nil || isBound {
                        Button("Choose Another Certificate") {
                            store.removeBinding(host: hostKey)
                            auth.resetSession(forHost: hostKey)
                            tab.reload()
                            dismiss()
                        }
                    }
                }
                Section {
                    Button("Manage Certificates") {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { showCertificates() }
                    }
                }
            }
            .navigationTitle("Site Information")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var presentedIdentity: ClientIdentity? {
        guard let hostKey = tab.hostKey else { return nil }
        return auth.presentedIdentities[hostKey].flatMap(store.identity(withFingerprint:))
    }

    private var isBound: Bool {
        guard let hostKey = tab.hostKey else { return false }
        return store.bindings[hostKey] != nil
    }
}
